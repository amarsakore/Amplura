import Foundation

// Earbuds that take commands over Bluetooth LE instead of a serial port.

/// JBL Tune Buds 2 and Tune Flex 2. Protocol facts from Gadgetbridge.
///
/// Frame: AA, command, length, data. The length has two bytes (little endian) in command 06.
final class JBLDriver: BrandDriver {
    private enum Command {
        static let info: UInt8 = 0x06, battery: UInt8 = 0x25, find: UInt8 = 0x36, latency: UInt8 = 0x80, noise: UInt8 = 0x91
    }

    override class var lowEnergy: LowEnergyService? {
        LowEnergyService(service: "65786365-6c70-6f69-6e74-2e636f6d0000", write: "65786365-6c70-6f69-6e74-2e636f6d0002",
                         notify: "65786365-6c70-6f69-6e74-2e636f6d0001")
    }

    override class func isNamed(_ name: String) -> Bool { ["jbl tune buds 2", "jbl tune flex 2"].contains(name) }

    private func send(_ command: UInt8, _ data: [UInt8]) { link.write([0xAA, command, UInt8(data.count)] + data) }

    override func opened() {
        refresh()
        send(Command.latency, [1, 1])
    }

    override func closed() { if state.findingBuds { state.findingBuds = false } }

    override func refresh() {
        // Battery of the left bud, the right one and the case.
        link.write([0xAA, Command.info, 7, 0, 1, 0, 0x1A, 0, 0x1B, 0, 0x1C])
        send(Command.noise, [0x11])
    }

    /// Each notification is one whole frame.
    override func received(_ p: [UInt8]) {
        guard p.count >= 4, p[0] == 0xAA else { return }
        switch p[1] {
        case Command.info: readInfo(p)
        case Command.battery:
            guard p.count >= 10, p[3] == 1 else { return }
            show(left: (p[6], p[4]), right: (p[7], p[5]), caseLevel: (p[9], p[8]))
        case Command.noise:
            guard p[3] == 0x12 else { return }
            // Pairs of a mode and whether it's on.
            let on = stride(from: 4, to: min(p.count, 3 + Int(p[2])) - 1, by: 2).filter { p[$0 + 1] != 0 }.map { p[$0] }
            state.mode = on.contains(1) ? .anc : on.isEmpty ? .off : .transparency
            link.driverRead(.noise)
        case Command.latency:
            guard p.count >= 10 else { return }
            state.gameMode = UInt16(high: p[9], low: p[8]) <= 100
            link.driverRead(.lowLatency)
        default: break
        }
    }

    /// Entries of feature (2 bytes), length, data; for a battery that's charging and level.
    private func readInfo(_ p: [UInt8]) {
        guard p.count >= 6, p[4] == 0 || p[4] == 2 else { return }
        var parts: [UInt8: (level: UInt8, charging: UInt8)] = [:]
        var index = 5
        while let head = p.slice(index, 3), let data = p.slice(index + 3, Int(head[2])) {
            if head[0] == 0, data.count >= 2 { parts[head[1]] = (data[1], data[0]) }
            index += 3 + data.count
        }
        guard !parts.isEmpty else { return }
        show(left: parts[0x1A], right: parts[0x1B], caseLevel: parts[0x1C])
    }

    private func show(left: (level: UInt8, charging: UInt8)?, right: (level: UInt8, charging: UInt8)?,
                      caseLevel: (level: UInt8, charging: UInt8)?) {
        func battery(_ part: (level: UInt8, charging: UInt8)?) -> BudsState.Battery? {
            part.flatMap { $0.level == 0 ? nil : .init(percent: $0.level, charging: $0.charging != 0) }
        }
        var new = state
        new.left = battery(left)
        new.right = battery(right)
        new.caseBattery = battery(caseLevel)
        state = new
        if new.caseBattery != nil { link.driverRead(.caseBattery) }
    }

    override var noiseModes: [NoiseMode] { NoiseMode.allCases }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard state.mode != nil else { return false }
        state.mode = mode
        // Noise cancelling, ambient sound, and a third mode for talking.
        send(Command.noise, mode == .off ? [0x13] : [0x10, 1, mode == .anc ? 1 : 0, 2, mode == .anc ? 0 : 1, 3, 0])
        after(1) { [weak self] in self?.send(Command.noise, [0x11]) }
        return true
    }

    override func setGameMode(_ on: Bool) {
        guard state.gameMode != nil else { return }
        state.gameMode = on
        send(Command.latency, on ? [0, 0xC5, 0, 0x2E, 0, 0x50, 0, 0xFF, 0xFF] : [0, 0, 1, 0x2E, 0, 0x18, 1, 0xFF, 0xFF])
    }

    override func supports(_ feature: DeviceFeature) -> Bool {
        feature == .findBuds ? state.left != nil || state.right != nil : super.supports(feature)
    }

    override func findBuds(_ start: Bool) {
        state.findingBuds = start
        send(Command.find, [start ? 0x11 : 0x01])
        send(Command.find, [start ? 0x10 : 0x00])
        scheduleFindStop(start)
    }
}

/// boAt earbuds on Bluetrum chips, such as the Airdopes Plus line. boAt uses several chip makers,
/// so buds without this service get BasicDriver. Protocol facts from Boat-hearables-desktop.
///
/// Frame: counter, command, kind (1 request, 2 answer, 3 report), part, length, data.
final class BoatDriver: BrandDriver {
    private enum Command {
        static let eq: UInt8 = 0x20, latency: UInt8 = 0x25, info: UInt8 = 0x27, report: UInt8 = 0x28
        static let find: UInt8 = 0x2A, spatial: UInt8 = 0x32
    }

    private enum Info { static let battery: UInt8 = 0x01, latency: UInt8 = 0x08, spatial: UInt8 = 0x18, packetSize: UInt8 = 0xFF }

    override class var lowEnergy: LowEnergyService? {
        LowEnergyService(service: "0000fdb3-0000-1000-8000-00805f9b34fb", write: "0000ff17-0000-1000-8000-00805f9b34fb",
                         notify: "0000ff18-0000-1000-8000-00805f9b34fb")
    }

    override class var names: [String] { ["airdopes", "rockerz", "boat "] }

    // MARK: The link

    private var counter: UInt8 = 0
    /// The parts so far of a message that comes in several.
    private var parts: (command: UInt8, count: Int, data: [UInt8])?
    private lazy var queue = RequestQueue<(command: UInt8, data: [UInt8])>(timeout: 2) { [weak self] request in
        guard let self else { return }
        self.link.write([self.counter & 0x0F, request.command, 1, 0, UInt8(request.data.count)] + request.data)
        self.counter &+= 1
    }

    override func opened() {
        queue.add((Command.info, [Info.packetSize, 0]))
        for kind in [Info.battery, Info.latency, Info.spatial] { queue.add((Command.info, [kind, 0])) }
    }

    override func closed() {
        counter = 0
        parts = nil
        queue.clear()
        if state.findingBuds { state.findingBuds = false }
    }

    override func refresh() { queue.add((Command.info, [Info.battery, 0])) }

    /// A notification holds one or more whole frames.
    override func received(_ bytes: [UInt8]) {
        var index = 0
        while let head = bytes.slice(index, 5), let data = bytes.slice(index + 5, Int(head[4])) {
            index += 5 + data.count
            let part = Int(head[3] & 0x0F), count = Int(head[3] >> 4) + 1
            guard head[2] == 2 || head[2] == 3, part < count else { parts = nil; return }
            if part == 0 { parts = (head[1], 0, []) }
            guard var message = parts, message.command == head[1], message.count == part else { parts = nil; return }
            message.count += 1
            message.data += data
            parts = part == count - 1 ? nil : message
            if part == count - 1 { handle(head[1], isAnswer: head[2] == 2, message.data) }
        }
    }

    private func handle(_ command: UInt8, isAnswer: Bool, _ data: [UInt8]) {
        let request = isAnswer && queue.current?.command == command ? queue.current : nil
        defer { if request != nil { queue.answered() } }
        switch command {
        case Command.info, Command.report: readInfo(data)
        case Command.eq:
            // These buds don't say which EQ is on, only whether they took the new one.
            if request != nil, let code = data.first, code != 0 { state.eqID = Self.unknownEQ }
        default: break
        }
    }

    private func readInfo(_ data: [UInt8]) {
        var index = 0
        while let head = data.slice(index, 2), let value = data.slice(index + 2, Int(head[1])) {
            index += 2 + value.count
            switch (head[0], value.first) {
            case (Info.battery, _) where value.count >= 3:
                var new = state
                new.left = .init(flagged: value[0])
                new.right = .init(flagged: value[1])
                new.caseBattery = .init(flagged: value[2])
                if new.eqID == nil, !hasEQ { new.eqID = Self.unknownEQ }
                hasEQ = true
                state = new
                if new.caseBattery != nil { link.driverRead(.caseBattery) }
            case let (Info.latency, on?):
                state.gameMode = on == 1
                link.driverRead(.lowLatency)
            case let (Info.spatial, on?): state.switches[.spatialAudio] = on == 1
            default: break
            }
        }
    }

    // MARK: Equalizer and switches

    private var hasEQ = false
    /// Nothing is marked as playing until a preset is picked in the app.
    private static let unknownEQ: UInt8 = 0xFF
    private static let presets: [(name: String, gains: [Int8])] = [
        ("Signature", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]), ("Bass boost", [4, 4, 3, 1, 0, 0, 0, 1, 3, 4]),
        ("Balanced", [2, 1, 0, 0, 0, 0, 0, 0, 1, 2]), ("Pop", [1, 2, 3, 3, 2, 0, 1, 2, 3, 3]),
        ("Rock", [4, 2, 1, 0, -1, 0, 1, 2, 3, 4]), ("Vocal", [-2, -1, 1, 3, 4, 4, 3, 1, 0, -1]),
    ]

    override var eqPresets: [EQPreset] {
        Self.presets.enumerated().map { EQPreset(id: .buds(UInt8($0.offset)), name: $0.element.name) }
    }

    override func setEQ(_ id: UInt8) {
        guard state.eqID != nil, let preset = Self.presets.at(Int(id)) else { return }
        state.eqID = id
        queue.add((Command.eq, [10, 0x20] + preset.gains.map(UInt8.init(bitPattern:))))
    }

    override func setGameMode(_ on: Bool) {
        guard state.gameMode != nil else { return }
        state.gameMode = on
        queue.add((Command.latency, [on ? 1 : 0]))
        queue.add((Command.info, [Info.latency, 0]))
    }

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard setting == .spatialAudio, state.switches[setting] != nil else { return }
        state.switches[setting] = on
        queue.add((Command.spatial, [on ? 1 : 0]))
        queue.add((Command.info, [Info.spatial, 0]))
    }

    override func supports(_ feature: DeviceFeature) -> Bool {
        feature == .findBuds ? state.left != nil || state.right != nil : super.supports(feature)
    }

    override func findBuds(_ start: Bool) {
        state.findingBuds = start
        queue.add((Command.find, [start ? 1 : 0]))
        scheduleFindStop(start)
    }
}
