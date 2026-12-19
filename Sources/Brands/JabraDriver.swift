import Foundation

/// Jabra Evolve 65, Evolve2 55 and Evolve2 65 headsets. Protocol facts from Gadgetbridge.
///
/// Request: 04 09, counter, kind, feature (2 bytes, big endian), data. Answer: 09 04, the same
/// counter, kind, feature, data. The kind holds the length of the data on top of a fixed number.
final class JabraDriver: BrandDriver {
    private enum Feature {
        static let firmware: UInt16 = 0x0203, battery: UInt16 = 0x1202, anc: UInt16 = 0x13BE
        static let eqOn: UInt16 = 0x137E, eqCurve: UInt16 = 0x137D
        static let reports: UInt16 = 0x0D4C, keepAlive: UInt16 = 0xFC00
    }

    private static let get: UInt8 = 0x46, set: UInt8 = 0x86, answer: UInt8 = 0xC6

    override class var names: [String] { ["jabra evolve"] }
    override class var usesSerialPort: Bool { true }

    // MARK: The link

    private var buffer: [UInt8] = []
    private var counter: UInt8 = 0
    private lazy var queue = RequestQueue<(feature: UInt16, kind: UInt8, data: [UInt8])>(timeout: 1) { [weak self] request in
        guard let self else { return }
        self.counter &+= 1
        self.link.write([0x04, 0x09, self.counter, request.kind + UInt8(request.data.count),
                         request.feature.high, request.feature.low] + request.data)
    }

    private func ask(_ feature: UInt16, _ data: [UInt8] = []) { queue.add((feature, Self.get, data)) }
    private func change(_ feature: UInt16, _ data: [UInt8]) { queue.add((feature, Self.set, data)) }

    override func opened() {
        ask(Feature.firmware)
        ask(Feature.battery)
        ask(Feature.anc, [1])
        ask(Feature.eqOn)
        ask(Feature.eqCurve, [0])
        // Reports of changes made on the headset, switched on in the same three steps as Jabra's app.
        for mask: [UInt8] in [[0, 0, 0, 0], [0, 0, 0, 0x10], [0, 0, 2, 0x10]] { change(Feature.reports, mask) }
        keepAlive()
    }

    /// The headset drops a link that's quiet for longer.
    private func keepAlive() {
        after(15) { [weak self] in
            self?.ask(Feature.keepAlive)
            self?.keepAlive()
        }
    }

    override func closed() {
        buffer = []
        queue.clear()
    }

    override func refresh() { ask(Feature.battery) }

    override func received(_ bytes: [UInt8]) {
        buffer += bytes
        while let start = buffer.firstIndex(of: 0x09) {
            buffer.removeFirst(start)
            guard buffer.count >= 6 else { return }
            guard buffer[1] == 0x04 else { buffer.removeFirst(); continue }
            let kind = buffer[3], feature = UInt16(high: buffer[4], low: buffer[5])
            // In reports this byte is the length of the whole frame.
            let isReport = feature == Feature.reports && (6..<Self.answer).contains(kind)
            let isError = kind == Self.answer + 5
            let length = isReport ? Int(kind) : kind >= Self.answer && !isError ? 6 + Int(kind - Self.answer) : 6
            guard let frame = buffer.slice(0, length) else { return }
            buffer.removeFirst(length)
            let data = Array(frame[6...])
            if isReport {
                // 09: noise cancelling was switched on the headset.
                if data.first == 0x09 { ask(Feature.anc, [1]) }
                continue
            }
            if !isError, kind >= Self.answer { read(feature, data) }
            if queue.current?.feature == feature { queue.answered() }
        }
        buffer = []
    }

    private func read(_ feature: UInt16, _ p: [UInt8]) {
        guard let first = p.first else { return }
        switch feature {
        case Feature.firmware:
            // The text's length comes first.
            if let text = p.slice(1, Int(first)), !text.isEmpty { state.firmware = text.text }
        case Feature.battery: if let level = p.at(1) { state.single = .init(percent: level) }
        case Feature.anc:
            guard p.count == 1 || p.count >= 6 else { return }
            state.mode = (p.count == 1 ? first : p[3]) == 4 ? .anc : .off
            link.driverRead(.noise)
        case Feature.eqOn: isEQOn = first != 0
        case Feature.eqCurve: readCurve(p)
        default: break
        }
    }

    // MARK: Noise control

    override var noiseModes: [NoiseMode] { [.off, .anc] }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard state.mode != nil, mode != .transparency else { return false }
        state.mode = mode
        change(Feature.anc, [1, mode == .anc ? 4 : 1])
        return true
    }

    // MARK: Equalizer

    private var isEQOn = false
    /// What follows each band's gain. The EQ only shows if the headset has the same five bands.
    private static let bandData: [[UInt8]] = [
        [0x06, 0xC2, 0x02, 0xEE], [0x06, 0x76, 0x0B, 0xB8], [0x06, 0x29, 0x2E, 0xE0], [0x06, 0x3D, 0x59, 0x10], [0x08, 0x28],
    ]

    /// 450, 360, 360, 360 and 600 are the most the bands take.
    override class var gainUnits: [Int] { [75, 60, 60, 60, 100] }
    override class var gainPresets: [(name: String, gains: [Int])] {
        [("Neutral", [0, 0, 0, 0, 0]), ("Speech", [-270, 0, 0, 61, -120]), ("Bass boost", [270, -118, 0, 0, 0]),
         ("Treble boost", [-90, -118, 0, 118, 240]), ("Smooth", [0, 118, 0, -118, 0]), ("Energize", [180, 0, -118, -61, 180])]
    }

    private func readCurve(_ p: [UInt8]) {
        guard let marker = p.firstIndex(of: 0xB4) else { return }
        var index = marker + 1
        var gains: [Int] = []
        for data in Self.bandData {
            guard let gain = p.slice(index, 2), p.slice(index + 2, data.count) == data else { return }
            gains.append(Int(Int16(bitPattern: UInt16(high: gain[0], low: gain[1]))))
            index += 2 + data.count
        }
        if customSlot == nil { customSlot = (UInt8(Self.gainPresets.count), [60, 250, 1000, 4000, 7600], -6...6) }
        showGains(isEQOn ? gains : [0, 0, 0, 0, 0])
    }

    override func writeGains(_ gains: [Int]) {
        change(Feature.eqOn, [1])
        let bands = zip(gains, Self.bandData).flatMap { gain, data in
            let value = UInt16(bitPattern: Int16(clamping: gain))
            return [value.high, value.low] + data
        }
        change(Feature.eqCurve, [5, 0, 0, 0, 0, 0xB4] + bands)
        isEQOn = gains.contains { $0 != 0 }
        if !isEQOn { change(Feature.eqOn, [0]) }
    }
}
