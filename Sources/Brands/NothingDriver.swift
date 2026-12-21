import Foundation
import IOBluetooth

/// Nothing and CMF earbuds and headphones. Everything is asked for, and only what they answer is
/// shown, so no model list is needed. Protocol facts from omarchy-nothing-ear and ear-web.
///
/// Frame: 55, control, command, length (2 bytes each, little endian), counter, payload, CRC.
/// C0xx reads, F0xx writes, 40xx and 70xx answer them, E0xx says something changed.
final class NothingDriver: BrandDriver {
    private enum Command {
        static let battery: UInt16 = 0xC007, batteryChanged: UInt16 = 0xE001
        static let noise: UInt16 = 0xC01E, noiseChanged: UInt16 = 0xE003, setNoise: UInt16 = 0xF00F
        static let firmware: UInt16 = 0xC042
        static let inEar: UInt16 = 0xC00E, setInEar: UInt16 = 0xF004
        static let latency: UInt16 = 0xC041, setLatency: UInt16 = 0xF040
        static let eq: UInt16 = 0xC01F, setEQ: UInt16 = 0xF010
        static let listening: UInt16 = 0xC050, setListening: UInt16 = 0xF01D
        static let customEQ: UInt16 = 0xC044, setCustomEQ: UInt16 = 0xF041
        static let bass: UInt16 = 0xC04E, setBass: UInt16 = 0xF051
        static let spatial: UInt16 = 0xC04F, setSpatial: UInt16 = 0xF052
        static let gestures: UInt16 = 0xC018, setGesture: UInt16 = 0xF003
        static let find: UInt16 = 0xF002

        static let reads = [firmware, battery, noise, inEar, latency, listening, eq, customEQ, bass, spatial, gestures]
    }

    override class var services: [String] { ["aeac4a03-dff5-498f-843a-34487cf133eb"] }
    override class var names: [String] { ["nothing ear", "nothing headphone", "cmf "] }

    /// CMF Buds 2 use 16 and CMF Headphone Pro 28, the rest 15.
    override class var fallbackChannels: [BluetoothRFCOMMChannelID] { [15, 16, 28] }

    /// Early models call themselves just "ear (1)" or "Ear (2)".
    override class func isNamed(_ name: String) -> Bool {
        names.contains { name.contains($0) } || ["ear (1)", "ear (2)", "ear (stick)", "ear (a)", "ear (open)"].contains(name)
    }

    private lazy var name = link.deviceName.lowercased()
    private var isHeadphone: Bool { state.single != nil || name.contains("headphone") }

    // MARK: The link

    private var buffer: [UInt8] = []
    private var counter: UInt8 = 0
    private lazy var queue = RequestQueue<(command: UInt16, payload: [UInt8])>(timeout: 1.5) { [weak self] request in
        guard let self else { return }
        self.counter &+= 1
        let count = UInt16(request.payload.count)
        let frame = [0x55, 0x60, 0x01, request.command.low, request.command.high, count.low, count.high, self.counter] + request.payload
        let crc = CRC.modbus(frame)
        self.link.write(frame + [crc.low, crc.high])
    }

    override func opened() { for command in Command.reads { send(command) } }

    override func closed() {
        buffer = []
        queue.clear()
        if state.findingBuds { state.findingBuds = false }
    }

    override func refresh() { send(Command.battery) }

    private func send(_ command: UInt16, _ payload: [UInt8] = []) { queue.add((command, payload)) }

    override func received(_ bytes: [UInt8]) {
        buffer += bytes
        while let start = buffer.firstIndex(of: 0x55) {
            buffer.removeFirst(start)
            guard buffer.count >= 8 else { return }
            let hasCRC = buffer[1] & 0x20 != 0
            let length = Int(UInt16(high: buffer[6], low: buffer[5]))
            guard length <= 1024 else { buffer.removeFirst(); continue }
            guard let frame = buffer.slice(0, 8 + length + (hasCRC ? 2 : 0)) else { return }
            if hasCRC, CRC.modbus(frame.dropLast(2)) != UInt16(high: frame[frame.count - 1], low: frame[frame.count - 2]) {
                buffer.removeFirst()
                continue
            }
            buffer.removeFirst(frame.count)
            let command = UInt16(high: frame[4], low: frame[3])
            // The low bits of the control field say whether a request worked.
            if command >= 0xE000 || frame[1] & 0x1F == 0 { handle(command | 0x8000, Array(frame[8..<(8 + length)])) }
            if command < 0x8000, queue.current?.command == command | 0x8000 { queue.answered() }
        }
        buffer = []
    }

    // MARK: Reading

    private func handle(_ command: UInt16, _ p: [UInt8]) {
        switch command {
        case Command.battery, Command.batteryChanged: readBattery(p)
        case Command.noise, Command.noiseChanged: readNoise(p)
        case Command.firmware: if !p.isEmpty { state.firmware = p.text }
        case Command.inEar: if let on = p.at(2) { state.switches[.wearDetection] = on == 1 }
        case Command.latency:
            if let on = p.first {
                state.gameMode = on == 1
                link.driverRead(.lowLatency)
            }
        case Command.listening:
            guard let preset = p.first else { return }
            usesListening = true
            state.eqID = preset
        case Command.eq:
            // Newer models answer this too, but play the listening mode.
            guard !usesListening, let preset = p.first else { return }
            state.eqID = preset
        case Command.customEQ: readCustomEQ(p)
        case Command.bass:
            guard p.count >= 2 else { return }
            var new = state
            new.switches[.bassBoost] = p[0] == 1
            new.bassLevel = min(max(Int(p[1]) / 2, 1), 5)
            state = new
        case Command.spatial: if let mode = p.first { state.switches[.spatialAudio] = mode != 0 }
        case Command.gestures: readGestures(p)
        default: break
        }
    }

    private func readBattery(_ p: [UInt8]) {
        guard let count = p.first else { return }
        var levels: [UInt8: BudsState.Battery] = [:]
        for index in 0..<Int(count) {
            guard let part = p.at(1 + index * 2), let value = p.at(2 + index * 2) else { break }
            levels[part] = .init(flagged: value)
        }
        var new = state
        new.left = levels[2]
        new.right = levels[3]
        new.caseBattery = levels[4]
        new.single = levels[6]
        state = new
        if new.caseBattery != nil { link.driverRead(.caseBattery) }
    }

    // MARK: Noise control

    private static let levels: [(code: UInt8, level: ANCLevel)] = [(1, .max), (2, .moderate), (3, .mild), (4, .adaptive)]

    override var noiseModes: [NoiseMode] { NoiseMode.allCases }
    override var ancLevels: [ANCLevel] {
        name.contains("ear (1)") || name == "cmf buds" || name.contains("buds 2a") ? [] : Self.levels.map(\.level)
    }

    private func readNoise(_ p: [UInt8]) {
        var new = state
        for index in stride(from: 0, to: p.count - 1, by: 3) {
            let known = Self.levels.first { $0.code == p[index + 1] }?.level
            switch (p[index], p[index + 1]) {
            case (1, 0), (1, 5): new.mode = .off
            case (1, 7), (1, 0xFE): new.mode = .transparency
            case (1, _): if let known { new.mode = .anc; new.level = ancLevels.isEmpty ? nil : known }
            case (2, _): if let known, new.mode != .anc, !ancLevels.isEmpty { new.level = known }
            default: break
            }
        }
        guard new.mode != nil else { return }
        state = new
        link.driverRead(.noise)
    }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard state.mode != nil else { return false }
        let code: UInt8 = switch mode {
        case .off: 5
        case .transparency: 7
        case .anc: level.flatMap { level in Self.levels.first { $0.level == level }?.code } ?? 1
        }
        var new = state
        new.mode = mode
        if mode == .anc { new.level = level }
        state = new
        send(Command.setNoise, [1, code, 0])
        send(Command.noise)
        return true
    }

    // MARK: Equalizer

    /// Newer models have listening modes in place of the equalizer presets.
    private var usesListening = false
    /// The custom EQ as the buds sent it, with the frequency and width of each band.
    private var customRaw: [UInt8] = []
    /// Bass, mid, treble: the buds keep them in another order.
    private static let bandOrder = [2, 0, 1]

    override var eqPresets: [EQPreset] {
        let names: [(UInt8, String)] = usesListening
            ? [(state.eqID == 7 ? 7 : 0, "Default"), (1, "Rock"), (2, "Electronic"), (3, "Pop"), (4, "Vocals"), (5, "Classical")]
            : [(0, "Balanced"), (3, "More bass"), (2, "More treble"), (1, "More voice")]
        return names.map { EQPreset(id: .buds($0.0), name: $0.1) }
    }

    private func readCustomEQ(_ p: [UInt8]) {
        // Count, total gain, then for each band: kind, gain, frequency, width (floats).
        guard p.first == 3, p.count >= 44, customSlot != nil || state.eqID != nil else { return }
        customRaw = p
        let hz = Self.bandOrder.map { Int(Self.float(p, at: 10 + $0 * 13)) }
        guard hz.allSatisfy({ (20...20000).contains($0) }) else { return }
        customSlot = (usesListening ? 6 : 5, hz, -6...6)
        showCustomEQ(Self.bandOrder.map { Int(Self.float(p, at: 6 + $0 * 13).rounded()) })
    }

    private static func float(_ p: [UInt8], at index: Int) -> Float {
        let value = Float(bitPattern: p[index..<(index + 4)].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        return value.isFinite ? min(max(value, -100_000), 100_000) : 0
    }

    private static func bytes(_ value: Float) -> [UInt8] {
        (0..<4).map { UInt8(value.bitPattern >> (8 * UInt32($0)) & 0xFF) }
    }

    override func setEQ(_ id: UInt8) {
        guard state.eqID != nil else { return }
        state.eqID = id
        send(usesListening ? Command.setListening : Command.setEQ, [id, 0])
        send(usesListening ? Command.listening : Command.eq)
    }

    override func writeCustomEQ(_ gains: [Int]) {
        guard customRaw.count >= 44, let slot = customSlot else { return }
        // Turned down by the highest band, so nothing clips.
        customRaw.replaceSubrange(1..<5, with: Self.bytes(-Float(max(gains.max() ?? 0, 0))))
        for (gain, band) in zip(gains, Self.bandOrder) {
            customRaw.replaceSubrange((6 + band * 13)..<(10 + band * 13), with: Self.bytes(Float(gain)))
        }
        send(Command.setCustomEQ, Array((customRaw + [UInt8](repeating: 0, count: 9)).prefix(53)))
        send(usesListening ? Command.setListening : Command.setEQ, [slot.id, 0])
    }

    // MARK: Switches

    override var bassRange: ClosedRange<Int> { 1...5 }

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard state.switches[setting] != nil else { return }
        state.switches[setting] = on
        let value: UInt8 = on ? 1 : 0
        switch setting {
        case .wearDetection: send(Command.setInEar, [1, 1, value])
        case .spatialAudio: send(Command.setSpatial, [value, 0])
        case .bassBoost: send(Command.setBass, [value, UInt8(state.bassLevel ?? 3) * 2])
        default: break
        }
    }

    override func setBassLevel(_ level: Int) {
        guard let on = state.switches[.bassBoost], bassRange.contains(level) else { return }
        state.bassLevel = level
        send(Command.setBass, [on ? 1 : 0, UInt8(level) * 2])
    }

    override func setGameMode(_ on: Bool) {
        guard state.gameMode != nil else { return }
        state.gameMode = on
        send(Command.setLatency, [on ? 1 : 2, 0])
    }

    // MARK: Find my earbuds

    override func supports(_ feature: DeviceFeature) -> Bool {
        feature == .findBuds ? state != BudsState() : super.supports(feature)
    }

    override func findBuds(_ start: Bool) {
        state.findingBuds = start
        let on: UInt8 = start ? 1 : 0
        if name.contains("ear (1)") {
            send(Command.find, [on])
        } else if isHeadphone {
            send(Command.find, [6, on])
        } else {
            send(Command.find, [2, on])
            send(Command.find, [3, on])
        }
        scheduleFindStop(start)
    }

    // MARK: Gestures

    override class var gestureTable: [(code: UInt8, action: GestureAction)] {
        [(0x01, .none), (0x02, .playPause), (0x08, .previous), (0x09, .next), (0x0A, .noiseControl), (0x14, .noiseControl),
         (0x15, .noiseControl), (0x16, .noiseControl), (0x0B, .assistant), (0x12, .volumeUp), (0x13, .volumeDown)]
    }

    private static let gestureKinds: [(code: UInt8, gesture: Gesture)] = [(2, .doubleTap), (3, .tripleTap), (7, .hold)]
    private static let sides: [(code: UInt8, side: EarSide)] = [(2, .left), (3, .right)]

    private func readGestures(_ p: [UInt8]) {
        guard let count = p.first else { return }
        var codes: [EarSide: [Gesture: UInt8]] = [:]
        for index in 0..<Int(count) {
            // Device (4 is the case), 1, kind, action.
            guard let entry = p.slice(1 + index * 4, 4) else { break }
            if let side = Self.sides.first(where: { $0.code == entry[0] })?.side,
               let gesture = Self.gestureKinds.first(where: { $0.code == entry[2] })?.gesture {
                codes[side, default: [:]][gesture] = entry[3]
            }
        }
        gestureCodes = codes
    }

    override func writeGesture(_ code: UInt8, for gesture: Gesture, side: EarSide) {
        guard let kind = Self.gestureKinds.first(where: { $0.gesture == gesture })?.code,
              let device = Self.sides.first(where: { $0.side == side })?.code else { return }
        send(Command.setGesture, [1, device, 1, kind, code])
    }
}
