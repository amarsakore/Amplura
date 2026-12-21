import Foundation
import IOBluetooth

/// Xiaomi and Redmi Buds. Both sides first prove they know Xiaomi's login function (see
/// XiaomiLogin); after that the buds answer. Protocol facts from redmi-buds-linux and Gadgetbridge.
///
/// Frame: FE DC BA, flags, opcode, length (big endian), counter and data, EF. An answer has a
/// status byte before the counter.
final class XiaomiDriver: BrandDriver {
    private enum Opcode {
        static let info: UInt8 = 0x02, set: UInt8 = 0x08, runInfo: UInt8 = 0x09, status: UInt8 = 0x0E
        static let challenge: UInt8 = 0x50, loginResult: UInt8 = 0x51
        static let setConfig: UInt8 = 0xF2, getConfig: UInt8 = 0xF3, configChanged: UInt8 = 0xF4
    }

    private enum Config {
        static let gestures: UInt16 = 0x02, eq: UInt16 = 0x07, find: UInt16 = 0x09, noise: UInt16 = 0x0B
        static let lowLatency: UInt16 = 0x2F
        static let reads = [gestures, eq, noise, lowLatency]
    }

    override class var services: [String] { ["0000fd2d-0000-1000-8000-00805f9b34fb"] }
    override class var names: [String] { ["redmi buds", "xiaomi buds", "redmi airdots", "poco buds", "xiaomi openwear"] }

    // MARK: The link

    private var buffer: [UInt8] = []
    private var counter: UInt8 = 0
    private var myChallenge: [UInt8] = []
    private var loggedIn = false
    private lazy var queue = RequestQueue<(opcode: UInt8, data: [UInt8])>(timeout: 2) { [weak self] request in
        guard let self else { return }
        // C4: a request that wants an answer, for the earphone side of the buds.
        self.sendFrame(0xC4, request.opcode, [self.counter] + request.data)
        self.counter &+= 1
    }

    override func opened() {
        loggedIn = false
        myChallenge = (0..<16).map { _ in .random(in: 0...255) }
        queue.add((Opcode.challenge, [0x01] + myChallenge))
    }

    override func closed() {
        buffer = []
        loggedIn = false
        queue.clear()
        if state.findingBuds { state.findingBuds = false }
    }

    override func refresh() { if loggedIn { queue.add((Opcode.info, [0xFF, 0xFF, 0xFF, 0xFF])) } }

    private func sendFrame(_ flags: UInt8, _ opcode: UInt8, _ payload: [UInt8]) {
        let length = UInt16(payload.count)
        link.write([0xFE, 0xDC, 0xBA, flags, opcode, length.high, length.low] + payload + [0xEF])
    }

    override func received(_ bytes: [UInt8]) {
        buffer += bytes
        while let start = buffer.firstIndex(of: 0xFE) {
            buffer.removeFirst(start)
            guard buffer.count >= 7 else { return }
            let length = Int(UInt16(high: buffer[5], low: buffer[6]))
            guard buffer[1] == 0xDC, buffer[2] == 0xBA, length <= 2048 else { buffer.removeFirst(); continue }
            guard let frame = buffer.slice(0, length + 8) else { return }
            guard frame.last == 0xEF else { buffer.removeFirst(); continue }
            buffer.removeFirst(frame.count)
            let payload = Array(frame[7..<(length + 7)])
            if frame[3] & 0x80 != 0 {
                handleRequest(frame[3], frame[4], payload)
            } else {
                handleAnswer(frame[4], payload)
            }
        }
        buffer = []
    }

    /// Something the buds send on their own. Those that want an answer get one.
    private func handleRequest(_ flags: UInt8, _ opcode: UInt8, _ p: [UInt8]) {
        guard let number = p.first else { return }
        let data = Array(p.dropFirst())
        var answer: [UInt8] = []
        switch opcode {
        case Opcode.challenge:
            guard let challenge = data.slice(1, 16) else { return }
            answer = [0x01] + XiaomiLogin.answer(to: challenge)
        case Opcode.loginResult: answer = [0x01]
        case Opcode.status: readList(data) { type, value in
            if type == 0x00 { self.readBattery(value) }
            if type == 0x04 { self.readMode(value) }
        }
        case Opcode.configChanged: readConfig(data)
        default: break
        }
        if flags & 0x40 != 0 { sendFrame(flags & 0x3F, opcode, [0x00, number] + answer) }
    }

    private func handleAnswer(_ opcode: UInt8, _ p: [UInt8]) {
        defer { if queue.current?.opcode == opcode { queue.answered() } }
        guard p.count >= 2, p[0] == 0 else { return }
        let data = Array(p.dropFirst(2))
        switch opcode {
        case Opcode.challenge:
            guard data.slice(1, 16) == XiaomiLogin.answer(to: myChallenge) else { return }
            queue.add((Opcode.loginResult, [0x01, 0x00]))
        case Opcode.loginResult: readEverything()
        case Opcode.info: readList(data) { type, value in
            if type == 0x01, value.count >= 2 {
                self.state.firmware = value.prefix(2).flatMap { [$0 >> 4, $0 & 0x0F] }.map(String.init).joined(separator: ".")
            }
            if type == 0x07 { self.readBattery(value) }
        }
        case Opcode.runInfo: readList(data) { type, value in
            if type == 0x09 { self.readMode(value) }
            if type == 0x0A, let off = value.first { self.state.switches[.wearDetection] = off == 0 }
        }
        case Opcode.getConfig: readConfig(data)
        default: break
        }
    }

    private func readEverything() {
        guard !loggedIn else { return }
        loggedIn = true
        queue.add((Opcode.info, [0xFF, 0xFF, 0xFF, 0xFF]))
        queue.add((Opcode.runInfo, [0xFF, 0xFF, 0xFF, 0xFF]))
        for id in Config.reads { queue.add((Opcode.getConfig, [id.high, id.low])) }
    }

    private func setConfig(_ id: UInt16, _ value: [UInt8]) {
        queue.add((Opcode.setConfig, [UInt8(value.count + 2), id.high, id.low] + value))
    }

    // MARK: Reading

    /// Entries of length (with the type), type and value.
    private func readList(_ data: [UInt8], _ read: (UInt8, [UInt8]) -> Void) {
        var index = 0
        while let length = data.at(index), length > 0, let entry = data.slice(index + 1, Int(length)) {
            read(entry[0], Array(entry.dropFirst()))
            index += 1 + Int(length)
        }
    }

    private func readBattery(_ p: [UInt8]) {
        guard p.count >= 3 else { return }
        var new = state
        new.left = .init(flagged: p[0])
        new.right = .init(flagged: p[1])
        new.caseBattery = .init(flagged: p[2])
        state = new
        if new.caseBattery != nil { link.driverRead(.caseBattery) }
    }

    private func readConfig(_ data: [UInt8]) {
        var index = 0
        while let length = data.at(index), length >= 2, let entry = data.slice(index + 1, Int(length)) {
            index += 1 + Int(length)
            let value = Array(entry.dropFirst(2))
            guard let first = value.first else { continue }
            switch UInt16(high: entry[0], low: entry[1]) {
            case Config.gestures: readGestures(value)
            case Config.eq: state.eqID = first
            case Config.noise:
                guard value.count >= 2 else { continue }
                readMode([first])
                if first == 1 { state.level = Self.levels.first { $0.code == value[1] }?.level }
            case Config.lowLatency:
                state.gameMode = first == 1
                link.driverRead(.lowLatency)
            default: break
            }
        }
    }

    // MARK: Noise control

    private static let levels: [(code: UInt8, level: ANCLevel)] = [(3, .adaptive), (2, .max), (0, .moderate), (1, .mild)]

    override var noiseModes: [NoiseMode] { NoiseMode.allCases }
    override var ancLevels: [ANCLevel] { Self.levels.map(\.level) }

    private func readMode(_ p: [UInt8]) {
        guard let code = p.first, let mode = [UInt8(0): NoiseMode.off, 1: .anc, 2: .transparency][code] else { return }
        state.mode = mode
        link.driverRead(.noise)
    }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard state.mode != nil else { return false }
        let code: UInt8 = switch mode {
        case .off: 0
        case .anc: 1
        case .transparency: 2
        }
        var new = state
        new.mode = mode
        if mode == .anc { new.level = level }
        state = new
        // The level alone doesn't switch the mode, so that goes first.
        queue.add((Opcode.set, [0x02, 0x04, code]))
        if mode == .anc, let level, let levelCode = Self.levels.first(where: { $0.level == level })?.code {
            setConfig(Config.noise, [code, levelCode])
        }
        return true
    }

    // MARK: Equalizer and switches

    private static let presetNames: [UInt8: String] = [
        0x00: "Standard", 0x01: "Voice", 0x05: "Bass boost", 0x06: "Treble boost", 0x07: "Volume boost", 0x0A: "Custom",
        0x0B: "Classic", 0x0C: "Audiophile", 0x0D: "Less bass", 0x14: "Harman", 0x15: "Balanced",
    ]

    /// The presets every model has, and the one playing if it's another.
    override var eqPresets: [EQPreset] {
        var ids: [UInt8] = [0x00, 0x01, 0x05, 0x06, 0x07]
        if let id = state.eqID, !ids.contains(id) { ids.append(id) }
        return ids.compactMap { id in Self.presetNames[id].map { EQPreset(id: .buds(id), name: $0) } }
    }

    override func setEQ(_ id: UInt8) {
        guard state.eqID != nil else { return }
        state.eqID = id
        setConfig(Config.eq, [id])
    }

    override func setGameMode(_ on: Bool) {
        guard state.gameMode != nil else { return }
        state.gameMode = on
        setConfig(Config.lowLatency, [on ? 1 : 0])
    }

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard setting == .wearDetection, state.switches[setting] != nil else { return }
        state.switches[setting] = on
        queue.add((Opcode.set, [0x02, 0x06, on ? 0 : 1]))
    }

    // MARK: Find my earbuds

    override func supports(_ feature: DeviceFeature) -> Bool {
        feature == .findBuds ? state.left != nil || state.right != nil : super.supports(feature)
    }

    override func findBuds(_ start: Bool) {
        state.findingBuds = start
        setConfig(Config.find, [0, 3])
        if start { setConfig(Config.find, [1, 3]) }
        scheduleFindStop(start)
    }

    // MARK: Gestures

    override class var gestureTable: [(code: UInt8, action: GestureAction)] {
        [(8, .none), (1, .playPause), (2, .previous), (3, .next), (6, .noiseControl), (0, .assistant), (4, .volumeUp), (5, .volumeDown)]
    }

    private static let gestureKinds: [(code: UInt8, gesture: Gesture)] = [(4, .singleTap), (1, .doubleTap), (2, .tripleTap), (3, .hold)]

    /// Kind, left, right, for each.
    private func readGestures(_ p: [UInt8]) {
        var codes: [EarSide: [Gesture: UInt8]] = [:]
        for index in stride(from: 0, to: p.count - 2, by: 3) {
            guard let gesture = Self.gestureKinds.first(where: { $0.code == p[index] })?.gesture else { continue }
            codes[.left, default: [:]][gesture] = p[index + 1]
            codes[.right, default: [:]][gesture] = p[index + 2]
        }
        gestureCodes = codes
    }

    override func writeGesture(_ code: UInt8, for gesture: Gesture, side: EarSide) {
        guard let kind = Self.gestureKinds.first(where: { $0.gesture == gesture })?.code else { return }
        // FF leaves the other side alone.
        setConfig(Config.gestures, [kind, side == .left ? code : 0xFF, side == .right ? code : 0xFF])
    }
}

/// The login function of Xiaomi's buds. redmi-buds-linux found it to be E21, the key function of
/// classic Bluetooth pairing, always with the address 11:22:33:33:22:11. This is E21 as the
/// Bluetooth Core Specification describes it, on the SAFER+ cipher.
enum XiaomiLogin {
    /// Powers of 45 modulo 257, and back.
    private static let exp: [UInt8] = {
        var value = 1
        return (0..<256).map { _ in
            defer { value = value * 45 % 257 }
            return UInt8(value & 0xFF)
        }
    }()
    private static let log: [UInt8] = {
        var table = [UInt8](repeating: 0, count: 256)
        for (index, value) in exp.enumerated() { table[Int(value)] = UInt8(index) }
        return table
    }()

    /// Bytes that are XORed with the key and go through `exp`; the rest are added and use `log`.
    private static func isXOR(_ index: Int) -> Bool { index % 4 == 0 || index % 4 == 3 }

    static func answer(to challenge: [UInt8]) -> [UInt8] {
        var key = challenge
        key[15] ^= 6
        let keys = schedule(key)
        let address: [UInt8] = [0x11, 0x22, 0x33, 0x33, 0x22, 0x11]
        let input = (0..<16).map { address[$0 % 6] }
        var block = input
        for round in 0..<8 {
            if round == 2 { block = mix(block, input) }
            block = mix(block, keys[round * 2])
            for i in 0..<16 { block[i] = isXOR(i) ? exp[Int(block[i])] : log[Int(block[i])] }
            for i in 0..<16 { block[i] = isXOR(i) ? block[i] &+ keys[round * 2 + 1][i] : block[i] ^ keys[round * 2 + 1][i] }
            block = spread(block)
        }
        return mix(block, keys[16])
    }

    private static func mix(_ block: [UInt8], _ other: [UInt8]) -> [UInt8] {
        (0..<16).map { isXOR($0) ? block[$0] ^ other[$0] : block[$0] &+ other[$0] }
    }

    /// Seventeen round keys from the key and the XOR of its bytes.
    private static func schedule(_ key: [UInt8]) -> [[UInt8]] {
        var register = key + [key.reduce(0, ^)]
        var keys = [key]
        for round in 1...16 {
            register = register.map { $0 << 3 | $0 >> 5 }
            keys.append((0..<16).map { i in
                register[(round + i) % 17] &+ exp[Int(exp[(17 * (round + 1) + i + 1) % 256])]
            })
        }
        return keys
    }

    /// The linear layer: pairs (a, b) become (2a + b, a + b), four times, shuffled in between.
    private static func spread(_ block: [UInt8]) -> [UInt8] {
        let shuffle = [8, 11, 12, 15, 2, 1, 6, 5, 10, 9, 14, 13, 0, 7, 4, 3]
        var block = block
        for layer in 0..<4 {
            for i in stride(from: 0, to: 16, by: 2) {
                let (a, b) = (block[i], block[i + 1])
                block[i] = a &+ a &+ b
                block[i + 1] = a &+ b
            }
            if layer < 3 { block = shuffle.map { block[$0] } }
        }
        return block
    }
}
