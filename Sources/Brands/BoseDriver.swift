import Foundation
import IOBluetooth

/// Bose QuietComfort, Ultra and Noise Cancelling 700. Protocol facts from bosectl and Gadgetbridge.
///
/// Frame: block, function, operator, length, data. The buds answer with a status (3), a result (6)
/// or an error (4), and send a status on their own when something changes.
final class BoseDriver: BrandDriver {
    private struct Function: Equatable {
        var block: UInt8, number: UInt8

        static let hello = Function(block: 0, number: 1), firmware = Function(block: 0, number: 5)
        /// Noise cancelling in eleven steps, by name (QC35), or as listening modes (newer models).
        static let steps = Function(block: 1, number: 5), strength = Function(block: 1, number: 6)
        static let audioMode = Function(block: 31, number: 3)
        static let eq = Function(block: 1, number: 7), autoPause = Function(block: 1, number: 24)
        static let battery = Function(block: 2, number: 2), notify = Function(block: 9, number: 2)
    }

    private enum Operator { static let get: UInt8 = 1, set: UInt8 = 2, status: UInt8 = 3, error: UInt8 = 4, start: UInt8 = 5, result: UInt8 = 6 }

    override class var names: [String] { ["bose "] }
    override class var usesSerialPort: Bool { true }
    /// 8 is the channel of older models, 2 of the Ultra ones.
    override class var fallbackChannels: [BluetoothRFCOMMChannelID] { [8, 2] }

    private lazy var name = link.deviceName.lowercased()

    // MARK: The link

    private var buffer: [UInt8] = []
    private lazy var queue = RequestQueue<(function: Function, frame: [UInt8])>(timeout: 2) { [weak self] in self?.link.write($0.frame) }

    private func send(_ function: Function, _ op: UInt8 = Operator.get, _ data: [UInt8] = []) {
        queue.add((function, [function.block, function.number, op, UInt8(data.count)] + data))
    }

    override func opened() {
        send(.hello)
        // Without this the 700 doesn't report changes.
        if name.contains("700") { send(.notify, Operator.set, [1, 0, 5, 2, 0x37]) }
        for function in [Function.firmware, .battery, .strength, .audioMode, .steps, .eq, .autoPause] { send(function) }
    }

    override func closed() {
        buffer = []
        queue.clear()
    }

    override func refresh() {
        send(.battery)
        if let control { send(control) }
    }

    override func received(_ bytes: [UInt8]) {
        buffer += bytes
        while buffer.count >= 4 {
            // There's no start marker, so anything that can't be a frame means the stream is out of step.
            guard buffer[2] <= 7 else { buffer = []; return }
            guard let frame = buffer.slice(0, 4 + Int(buffer[3])) else { return }
            buffer.removeFirst(frame.count)
            let function = Function(block: frame[0], number: frame[1]), op = frame[2]
            if op == Operator.status || op == Operator.result { read(function, Array(frame[4...])) }
            if [Operator.status, Operator.error, Operator.result].contains(op), queue.current?.function == function { queue.answered() }
        }
    }

    private func read(_ function: Function, _ p: [UInt8]) {
        guard let first = p.first else { return }
        switch function {
        case .firmware: state.firmware = p.text.components(separatedBy: "+")[0]
        case .battery: readBattery(p)
        case .strength, .audioMode, .steps: readMode(function, p)
        case .eq: readEQ(p)
        case .autoPause: state.switches[.wearDetection] = first != 0
        default: break
        }
    }

    /// One level, or for earbuds a record for each part: level, two unknown bytes, part.
    private func readBattery(_ p: [UInt8]) {
        var parts: [UInt8: BudsState.Battery] = [:]
        var isEarbuds = false
        if p.count % 4 == 0 {
            for index in stride(from: 0, to: p.count, by: 4) {
                parts[p[index + 3]] = .init(percent: p[index])
                if (1...3).contains(p[index + 3]) { isEarbuds = true }
            }
        }
        var new = state
        new.right = isEarbuds ? parts[1] : nil
        new.left = isEarbuds ? parts[2] : nil
        new.caseBattery = isEarbuds ? parts[3] : nil
        new.single = isEarbuds ? nil : .init(percent: p[0])
        state = new
        if new.caseBattery != nil { link.driverRead(.caseBattery) }
    }

    // MARK: Noise control

    /// The way this model sets noise control, once one has answered.
    private var control: Function?
    private var steps: UInt8 = 11
    /// Open earbuds have listening modes too, but nothing to cancel noise with.
    private lazy var isOpen = name.contains("open")
    /// On later models only an app that's signed in may set the steps.
    private lazy var takesSteps = name.contains("700") || name.hasSuffix("qc earbuds") || name.hasSuffix("quietcomfort earbuds")

    override var noiseModes: [NoiseMode] {
        switch control {
        case .strength?: [.off, .anc]
        case .audioMode?, .steps?: [.transparency, .anc]
        default: []
        }
    }

    override var ancLevels: [ANCLevel] {
        switch control {
        case .strength?: [.max, .mild]
        case .steps?: [.max, .moderate, .mild]
        default: []
        }
    }

    /// From full noise cancelling (0) to hearing everything (the last step).
    private func step(for level: ANCLevel?) -> UInt8 {
        switch level {
        case .moderate: 3
        case .mild: 6
        default: 0
        }
    }

    private func readMode(_ function: Function, _ p: [UInt8]) {
        guard !isOpen, control == nil || control == function, function != .steps || takesSteps else { return }
        var new = state
        switch function {
        case .strength:
            // 0 off, 1 high, 2 wind, 3 low.
            new.mode = p[0] == 0 ? .off : .anc
            if p[0] != 0 { new.level = p[0] == 1 ? .max : p[0] == 3 ? .mild : nil }
        case .audioMode:
            // 0 Quiet, 1 Aware; the rest are the owner's own or have noise cancelling on.
            new.mode = p[0] == 1 ? .transparency : .anc
        default:
            guard p.count >= 2, p[0] > 1 else { return }
            steps = p[0]
            new.mode = p[1] >= steps - 1 ? .transparency : .anc
            if new.mode == .anc { new.level = p[1] < 2 ? .max : p[1] < 5 ? .moderate : .mild }
        }
        control = function
        state = new
        link.driverRead(.noise)
    }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard let control, state.mode != nil, noiseModes.contains(mode) else { return false }
        var new = state
        new.mode = mode
        if mode == .anc { new.level = level }
        state = new
        switch control {
        case .strength: send(.strength, Operator.set, [mode == .off ? 0 : level == .mild ? 3 : 1])
        case .audioMode: send(.audioMode, Operator.start, [mode == .transparency ? 1 : 0, 0])
        default:
            let data = [mode == .transparency ? steps - 1 : step(for: level), 1]
            // Switching noise cancelling on resets the step, so it's sent again.
            send(.steps, Operator.set, data)
            send(.steps, Operator.set, data)
        }
        return true
    }

    // MARK: Equalizer and auto pause

    override class var gainPresets: [(name: String, gains: [Int])] { [("Flat", [0, 0, 0])] }

    /// For each band: lowest, highest and current level, band.
    private func readEQ(_ p: [UInt8]) {
        guard p.count == 12, (0..<3).allSatisfy({ p[$0 * 4 + 3] == $0 }) else { return }
        let low = Int(Int8(bitPattern: p[0])), high = Int(Int8(bitPattern: p[1]))
        guard low < high else { return }
        let range = low...high
        guard range.contains(0) else { return }
        // Bose calls them bass, mid and treble; these are about where they sit.
        if customSlot == nil { customSlot = (1, [100, 1000, 8000], range) }
        showGains((0..<3).map { Int(Int8(bitPattern: p[$0 * 4 + 2])) })
    }

    override func writeGains(_ gains: [Int]) {
        for (band, gain) in gains.enumerated() {
            send(.eq, Operator.set, [UInt8(bitPattern: Int8(clamping: gain)), UInt8(band)])
        }
    }

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard setting == .wearDetection, state.switches[setting] != nil else { return }
        state.switches[setting] = on
        send(.autoPause, Operator.set, [on ? 1 : 0])
    }
}
