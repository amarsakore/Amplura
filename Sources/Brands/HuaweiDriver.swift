import Foundation
import IOBluetooth

/// Huawei FreeBuds, FreeClip and FreeLace Pro, and the Honor Earbuds built on them. Protocol facts
/// from OpenFreebuds.
///
/// Frame: 5A, length (big endian), 00, command (2 bytes), fields of type, length and value, CRC.
/// A read sends the types it wants with no value.
final class HuaweiDriver: BrandDriver {
    private enum Command {
        static let battery: UInt16 = 0x0108, batteryChanged: UInt16 = 0x0127, info: UInt16 = 0x0107
        static let noise: UInt16 = 0x2B2A, setNoise: UInt16 = 0x2B04, noiseOrWear: UInt16 = 0x2B03
        static let autoPause: UInt16 = 0x2B11, setAutoPause: UInt16 = 0x2B10
        static let lowLatency: UInt16 = 0x2B6C
        static let eq: UInt16 = 0x2B4A, setEQ: UInt16 = 0x2B49
    }

    // MARK: Finding the buds

    override class var names: [String] { ["huawei free", "freebuds", "freeclip", "freelace", "honor earbuds"] }
    override class var usesSerialPort: Bool { true }

    /// Models that take commands on channel 16; the others use 1.
    private static let onChannel16 = ["freebuds 4i", "freebuds 5i", "freebuds se", "honor earbuds 2", "freelace pro"]

    override class func controlChannels(on device: IOBluetoothDevice) -> [BluetoothRFCOMMChannelID] {
        let name = (device.name ?? "").lowercased()
        // The second and fourth SE, and the second FreeLace Pro, went back to 1.
        let newer = ["freebuds se 2", "freebuds se 4", "freelace pro 2"].contains { name.contains($0) }
        let usual: BluetoothRFCOMMChannelID = !newer && onChannel16.contains { name.contains($0) } ? 16 : 1
        return [usual] + super.controlChannels(on: device).filter { $0 != usual }
    }

    private lazy var name = link.deviceName.lowercased()
    private lazy var isOneBattery = name.contains("studio") || name.contains("freelace")

    // MARK: The link

    private var buffer: [UInt8] = []
    private lazy var queue = RequestQueue<(command: UInt16, frame: [UInt8])>(timeout: 2) { [weak self] in self?.link.write($0.frame) }

    override func opened() {
        // FreeLace Pro needs a moment after connecting.
        after(name.contains("freelace") ? 2 : 0.1) { [weak self] in
            guard let self else { return }
            self.read(Command.info, [3, 7, 15])
            self.read(Command.battery, [1, 2, 3])
            self.read(Command.noise, [1, 2])
            self.read(Command.autoPause, [1])
            self.read(Command.lowLatency, [2])
            self.read(Command.eq, Array(1...8))
        }
    }

    override func closed() {
        buffer = []
        queue.clear()
    }

    override func refresh() { read(Command.battery, [1, 2, 3]) }

    private func read(_ command: UInt16, _ types: [UInt8]) { send(command, types.map { ($0, []) }) }

    private func send(_ command: UInt16, _ fields: [(type: UInt8, value: [UInt8])]) {
        let body = [command.high, command.low] + fields.flatMap { [$0.type, UInt8($0.value.count)] + $0.value }
        let length = UInt16(body.count + 1)
        let frame = [0x5A, length.high, length.low, 0x00] + body
        let crc = CRC.xmodem(frame)
        queue.add((command, frame + [crc.high, crc.low]))
    }

    override func received(_ bytes: [UInt8]) {
        buffer += bytes
        while let start = buffer.firstIndex(of: 0x5A) {
            buffer.removeFirst(start)
            guard buffer.count >= 3 else { return }
            let length = Int(UInt16(high: buffer[1], low: buffer[2]))
            guard length >= 3, length <= 2048 else { buffer.removeFirst(); continue }
            guard let frame = buffer.slice(0, length + 5) else { return }
            guard CRC.xmodem(frame.dropLast(2)) == UInt16(high: frame[length + 3], low: frame[length + 4]) else {
                buffer.removeFirst()
                continue
            }
            buffer.removeFirst(frame.count)
            let command = UInt16(high: frame[4], low: frame[5])
            var fields: [UInt8: [UInt8]] = [:]
            var index = 6
            while let length = frame.at(index + 1), index + 2 + Int(length) <= frame.count - 2,
                  let value = frame.slice(index + 2, Int(length)) {
                fields[frame[index]] = value
                index += 2 + Int(length)
            }
            handle(command, fields)
            if queue.current?.command == command { queue.answered() }
        }
        buffer = []
    }

    // MARK: Reading

    private func handle(_ command: UInt16, _ fields: [UInt8: [UInt8]]) {
        switch command {
        case Command.battery, Command.batteryChanged: readBattery(fields)
        case Command.info:
            var new = state
            if let firmware = fields[7]?.text, !firmware.isEmpty { new.firmware = firmware }
            if let model = fields[15]?.text, !model.isEmpty { new.productID = model }
            state = new
        case Command.noise:
            guard let value = fields[1], value.count == 2 else { return }
            let mode: NoiseMode? = [0: .off, 1: .anc, 2: .transparency][value[1]]
            guard let mode else { return }
            var new = state
            new.mode = mode
            if mode == .anc { new.level = hasLevels ? Self.levels.first { $0.code == value[0] }?.level : nil }
            state = new
            link.driverRead(.noise)
        case Command.noiseOrWear:
            // The mode was changed on the buds; this says so but not the level.
            if let value = fields[1], value.count == 1, value[0] <= 2 { read(Command.noise, [1, 2]) }
            var new = state
            for (type, side) in [(UInt8(8), EarSide.left), (9, .right)] {
                if let worn = fields[type]?.first { new.wear[side] = worn == 1 ? .inEar : .outOfEar }
            }
            state = new
        case Command.autoPause:
            if let on = fields[1]?.first { state.switches[.wearDetection] = on == 1 }
        case Command.lowLatency:
            if let on = fields[2]?.first {
                state.gameMode = on == 1
                link.driverRead(.lowLatency)
            }
        case Command.eq: readEQ(fields)
        default: break
        }
    }

    private func readBattery(_ fields: [UInt8: [UInt8]]) {
        var new = state
        if let levels = fields[2], levels.count >= 3, !isOneBattery {
            /// 0 stands for a bud, or case, that isn't connected.
            func battery(_ index: Int) -> BudsState.Battery? {
                levels[index] == 0 ? nil : .init(percent: levels[index], charging: fields[3]?.at(index) == 1)
            }
            new.left = battery(0)
            new.right = battery(1)
            new.caseBattery = battery(2)
            new.single = nil
        } else if let level = fields[1]?.first {
            new.single = .init(percent: level, charging: fields[3]?.contains(1) == true)
        }
        state = new
        if new.caseBattery != nil { link.driverRead(.caseBattery) }
    }

    // MARK: Noise control

    private static let levels: [(code: UInt8, level: ANCLevel)] = [(3, .smart), (2, .max), (0, .moderate), (1, .mild)]

    private var hasLevels: Bool { !name.contains("freebuds 4i") }
    override var noiseModes: [NoiseMode] { NoiseMode.allCases }

    override var ancLevels: [ANCLevel] {
        guard hasLevels else { return [] }
        // These two can't adjust the level to the surroundings.
        let noSmart = name.contains("freebuds pro 2") || name.contains("honor") || name.hasSuffix("freelace pro")
        return Self.levels.map(\.level).filter { $0 != .smart || !noSmart }
    }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard state.mode != nil else { return false }
        let value: [UInt8] = switch mode {
        case .off: [0, 0]
        case .transparency: [2, 0xFF]
        case .anc: [1, level.flatMap { level in Self.levels.first { $0.level == level }?.code } ?? 0xFF]
        }
        var new = state
        new.mode = mode
        if mode == .anc { new.level = level }
        state = new
        send(Command.setNoise, [(1, value)])
        read(Command.noise, [1, 2])
        return true
    }

    // MARK: Equalizer

    private static let presetNames: [UInt8: String] = [
        1: "Default", 2: "Bass boost", 3: "Treble boost", 5: "Balanced", 9: "Voices", 13: "Movie", 14: "Game",
        15: "Podcast", 16: "Sport", 17: "Adaptive", 18: "Tchaikovsky", 19: "Tchaikovsky Concert",
    ]
    private var presetIDs: [UInt8] = []
    /// EQs made in the phone's app. They're set with their bands and name.
    private var ownEQs: [(id: UInt8, name: String, gains: [UInt8])] = []

    override var eqPresets: [EQPreset] {
        presetIDs.compactMap { id in presetName(id).map { EQPreset(id: .buds(id), name: $0) } }
            + ownEQs.map { EQPreset(id: .buds($0.id), name: $0.name) }
    }

    private func presetName(_ id: UInt8) -> String? {
        // FreeBuds Pro 3 counts these differently.
        if name.contains("freebuds pro 3"), id == 1 || id == 2 { return id == 1 ? "Bass boost" : "Treble boost" }
        return Self.presetNames[id]
    }

    private func readEQ(_ fields: [UInt8: [UInt8]]) {
        if let ids = fields[3] { presetIDs = ids }
        if let list = fields[8] {
            ownEQs = stride(from: 0, to: list.count, by: 36).compactMap { start in
                guard let id = list.at(start), let count = list.at(start + 1), let gains = list.slice(start + 2, Int(count)),
                      let rest = list.slice(start + 2 + Int(count), min(34 - Int(count), list.count - start - 2 - Int(count)))
                else { return nil }
                return (id, rest.text, gains)
            }.filter { !$0.name.isEmpty }
        }
        if let id = fields[2]?.first { state.eqID = id }
        link.driverChanged()
    }

    override func setEQ(_ id: UInt8) {
        guard state.eqID != nil else { return }
        state.eqID = id
        if let own = ownEQs.first(where: { $0.id == id }) {
            send(Command.setEQ, [(1, [id]), (2, [UInt8(own.gains.count)]), (3, own.gains), (4, Array(own.name.utf8)), (5, [1])])
        } else {
            send(Command.setEQ, [(1, [id])])
        }
        read(Command.eq, Array(1...8))
    }

    // MARK: Switches

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard setting == .wearDetection, state.switches[setting] != nil else { return }
        state.switches[setting] = on
        send(Command.setAutoPause, [(1, [on ? 1 : 0])])
    }

    override func setGameMode(_ on: Bool) {
        guard state.gameMode != nil else { return }
        state.gameMode = on
        send(Command.lowLatency, [(1, [on ? 1 : 0])])
        after(1) { [weak self] in self?.read(Command.lowLatency, [2]) }
    }
}
