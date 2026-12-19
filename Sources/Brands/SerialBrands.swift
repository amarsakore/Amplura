import Foundation
import IOBluetooth

// Single models with a small protocol of their own on the serial port. Protocol facts from
// Gadgetbridge.

/// 1MORE SonoFlow and SonoFlow SE headphones.
final class OneMoreDriver: BrandDriver {
    private enum Command { static let info: UInt8 = 0x4E, setMode: UInt8 = 0x5E, mode: UInt8 = 0x5F }

    override class var names: [String] { ["1more sonoflow"] }
    override class var usesSerialPort: Bool { true }

    private var buffer: [UInt8] = []
    private lazy var queue = RequestQueue<(command: UInt8, frame: [UInt8])>(timeout: 1) { [weak self] in self?.link.write($0.frame) }

    override func opened() { refresh() }

    override func closed() {
        buffer = []
        queue.clear()
    }

    override func refresh() {
        queue.add((Command.info, [0x11, 0x01, 0x00, Command.info, 0x00, 0x00, 0x00, 0x1C, 0x42]))
        queue.add((Command.mode, [0x11, 0x01, 0x00, Command.mode, 0x00, 0x00, 0x00, 0x0C, 0x43]))
    }

    override func received(_ bytes: [UInt8]) {
        buffer += bytes
        while let start = buffer.firstIndex(of: 0x01) {
            buffer.removeFirst(start)
            guard buffer.count >= 4 else { return }
            guard buffer[1] == 0x01, buffer[2] == 0x00 else { buffer.removeFirst(); continue }
            let command = buffer[3]
            switch command {
            case Command.info:
                guard let frame = buffer.slice(0, 19) else { return }
                state.firmware = frame[10...12].map(String.init).joined(separator: ".")
                state.single = .init(percent: frame[13])
                buffer.removeFirst(19)
            case Command.mode:
                guard let frame = buffer.slice(0, 10) else { return }
                if let mode = [0: NoiseMode.off, 1: .anc, 3: .transparency][frame[9]] {
                    state.mode = mode
                    link.driverRead(.noise)
                }
                buffer.removeFirst(10)
            default: buffer.removeFirst(4)
            }
            if queue.current?.command == command { queue.answered() }
        }
        buffer = []
    }

    override var noiseModes: [NoiseMode] { NoiseMode.allCases }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard state.mode != nil else { return false }
        state.mode = mode
        let code: UInt8 = mode == .off ? 0 : mode == .anc ? 1 : 3
        queue.add((Command.setMode, [0x11, 0x01, 0x00, Command.setMode, 0x00, 0x01, 0x00, 0x13, 0x5C, code]))
        return true
    }
}

/// UGREEN HiTune Max5c headphones.
///
/// Request: AA BB CC, command, length, data, CRC. Answer: DD EE FF, command, status, length, data,
/// CRC. Report: 85 86 87, a byte, command, data.
final class UgreenDriver: BrandDriver {
    private enum Command {
        static let version: UInt8 = 1, state: UInt8 = 4, eq: UInt8 = 5, game: UInt8 = 8, noise: UInt8 = 9, spatial: UInt8 = 18
    }

    override class var names: [String] { ["hitune max5c", "hitune max 5c"] }
    override class var usesSerialPort: Bool { true }
    override class var fallbackChannels: [BluetoothRFCOMMChannelID] { [1] }

    private var buffer: [UInt8] = []
    private lazy var queue = RequestQueue<(command: UInt8, value: UInt8)>(timeout: 1) { [weak self] request in
        let body = [request.command, 1, request.value]
        let crc = CRC.arc(body)
        self?.link.write([0xAA, 0xBB, 0xCC] + body + [crc.low, crc.high])
    }

    override func opened() {
        queue.add((Command.version, 0))
        queue.add((Command.state, 0))
    }

    override func closed() {
        buffer = []
        queue.clear()
    }

    override func refresh() { queue.add((Command.state, 0)) }

    override func received(_ bytes: [UInt8]) {
        buffer += bytes
        while let start = buffer.firstIndex(where: { $0 == 0xDD || $0 == 0x85 }) {
            buffer.removeFirst(start)
            guard buffer.count >= 6 else { return }
            if buffer.starts(with: [0x85, 0x86, 0x87]) {
                let length = [1: 3, 8: 0, 9: 2][buffer[4]] ?? 1
                guard let frame = buffer.slice(0, 5 + length) else { return }
                buffer.removeFirst(frame.count)
                report(frame[4], Array(frame[5...]))
            } else if buffer.starts(with: [0xDD, 0xEE, 0xFF]) {
                guard let frame = buffer.slice(0, 8 + Int(buffer[5])) else { return }
                guard CRC.arc(frame[3..<(frame.count - 2)]) == UInt16(high: frame[frame.count - 1], low: frame[frame.count - 2]) else {
                    buffer.removeFirst()
                    continue
                }
                buffer.removeFirst(frame.count)
                if frame[4] != 0 { read(frame[3], Array(frame[6..<(frame.count - 2)])) }
                if queue.current?.command == frame[3] { queue.answered() }
            } else {
                buffer.removeFirst()
            }
        }
        buffer = []
    }

    private func read(_ command: UInt8, _ p: [UInt8]) {
        guard command == Command.state, p.count >= 4 else { return }
        readBattery(p)
        readNoise(p[3])
        if let eq = p.at(4) { state.eqID = eq }
        if let game = p.at(6) {
            state.gameMode = game == 1
            link.driverRead(.lowLatency)
        }
        if let spatial = p.at(20) { state.switches[.spatialAudio] = spatial == 1 }
    }

    private func report(_ command: UInt8, _ p: [UInt8]) {
        guard let first = p.first else { return }
        switch command {
        case 1: readBattery(p)
        case 2: readNoise(first)
        case 4: if state.gameMode != nil { state.gameMode = first == 1 }
        case 5: state.eqID = first
        case 10: if state.switches[.spatialAudio] != nil { state.switches[.spatialAudio] = first == 1 }
        default: break
        }
    }

    /// Three levels, of which the headphones fill in one.
    private func readBattery(_ p: [UInt8]) {
        if let level = p.prefix(3).first(where: { $0 <= 100 }) { state.single = .init(percent: level) }
    }

    // MARK: Noise control

    /// The high half is the strength, which also goes with off (0) and transparency (2).
    private static let levels: [(code: UInt8, level: ANCLevel)] = [(0xD0, .adaptive), (0xA0, .max), (0xB0, .moderate), (0xC0, .mild)]
    private var strength: UInt8 = 0xD0

    override var noiseModes: [NoiseMode] { NoiseMode.allCases }
    override var ancLevels: [ANCLevel] { Self.levels.map(\.level) }

    private func readNoise(_ byte: UInt8) {
        guard let mode = [0: NoiseMode.off, 1: .anc, 2: .transparency][byte & 0x0F] else { return }
        var new = state
        new.mode = mode
        if let known = Self.levels.first(where: { $0.code == byte & 0xF0 }) {
            strength = known.code
            new.level = known.level
        }
        state = new
        link.driverRead(.noise)
    }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard state.mode != nil else { return false }
        if mode == .anc, let code = Self.levels.first(where: { $0.level == level })?.code { strength = code }
        var new = state
        new.mode = mode
        if mode == .anc { new.level = Self.levels.first { $0.code == strength }?.level }
        state = new
        queue.add((Command.noise, strength | (mode == .off ? 0 : mode == .anc ? 1 : 2)))
        return true
    }

    // MARK: Equalizer and switches

    override var eqPresets: [EQPreset] {
        let names: [(UInt8, String)] = [(0, "Classic"), (3, "Pop"), (6, "Bass"), (1, "Jazz"), (2, "Electronic"), (5, "Rock"), (7, "Treble"), (4, "Classical")]
        return names.map { EQPreset(id: .buds($0.0), name: $0.1) }
    }

    override func setEQ(_ id: UInt8) {
        guard state.eqID != nil else { return }
        state.eqID = id
        queue.add((Command.eq, id))
    }

    override func setGameMode(_ on: Bool) {
        guard state.gameMode != nil else { return }
        state.gameMode = on
        queue.add((Command.game, on ? 1 : 0))
    }

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard setting == .spatialAudio, state.switches[setting] != nil else { return }
        state.switches[setting] = on
        queue.add((Command.spatial, on ? 1 : 0))
    }
}

/// Baseus Bowie MC1 earbuds.
///
/// Request: BA, command, data. Answer or report: AA, command, data of a fixed length per command.
final class BaseusDriver: BrandDriver {
    private enum Command {
        static let everything: UInt8 = 0x01, battery: UInt8 = 0x02, caseLevel: UInt8 = 0x27
        static let latency: UInt8 = 0x23, setLatency: UInt8 = 0x24, bass: UInt8 = 0x53, setBass: UInt8 = 0x54
    }

    /// Whole lengths of what the buds send.
    private static let lengths: [UInt8: Int] = [
        0x02: 6, 0x19: 7, 0x21: 5, 0x23: 3, 0x24: 3, 0x27: 4, 0x30: 3, 0x31: 3, 0x36: 3, 0x42: 3, 0x53: 3, 0x54: 3,
    ]

    override class var usesSerialPort: Bool { true }
    override class var fallbackChannels: [BluetoothRFCOMMChannelID] { [1] }
    override class func isNamed(_ name: String) -> Bool { name.contains("bowie mc1") && !name.contains("mc1 pro") }

    private var buffer: [UInt8] = []

    override func opened() { link.write([0xBA, Command.everything]) }
    override func closed() { buffer = [] }
    override func refresh() { link.write([0xBA, Command.battery]) }

    override func received(_ bytes: [UInt8]) {
        buffer += bytes
        while let start = buffer.firstIndex(of: 0xAA) {
            buffer.removeFirst(start)
            guard buffer.count >= 2 else { return }
            // What follows an unknown command can't be told apart.
            guard let length = Self.lengths[buffer[1]] else { break }
            guard let frame = buffer.slice(0, length) else { return }
            buffer.removeFirst(length)
            read(frame)
        }
        buffer = []
    }

    private func read(_ frame: [UInt8]) {
        /// A bud in the closed case reports 0.
        func battery(_ byte: UInt8) -> BudsState.Battery? { byte == 0 ? nil : .init(percent: byte) }
        switch frame[1] {
        case Command.battery:
            var new = state
            new.left = battery(frame[2])
            new.right = battery(frame[4])
            state = new
        case Command.caseLevel:
            state.caseBattery = battery(frame[2])
            if state.caseBattery != nil { link.driverRead(.caseBattery) }
        case Command.latency:
            state.gameMode = frame[2] == 1
            link.driverRead(.lowLatency)
        case Command.bass: state.switches[.bassBoost] = frame[2] == 1
        default: break
        }
    }

    override func setGameMode(_ on: Bool) {
        guard state.gameMode != nil else { return }
        state.gameMode = on
        link.write([0xBA, Command.setLatency, on ? 1 : 0])
    }

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard setting == .bassBoost, state.switches[setting] != nil else { return }
        state.switches[setting] = on
        link.write([0xBA, Command.setBass, on ? 1 : 0])
    }
}
