import Foundation
import IOBluetooth

/// Sony WF, WH and WI models, LinkBuds and ULT WEAR. There are two versions of the protocol; the
/// answer to the first message says which, and a list of functions says what the model has, so no
/// model list is needed. Protocol facts from SonyHeadphonesClient (both) and Gadgetbridge.
///
/// Frame: 3E, type, sequence number, length (4 bytes, big endian), payload, checksum, 3C. Those two
/// markers and 3D are escaped in between.
final class SonyDriver: BrandDriver {
    private static let start: UInt8 = 0x3E, end: UInt8 = 0x3C, escape: UInt8 = 0x3D
    private static let ack: UInt8 = 0x01, command: UInt8 = 0x0C

    override class var services: [String] {
        ["956c7b26-d49a-4ba8-b03f-b17d393cb6e2", "96cc203e-5068-46ad-b32d-e316f5e069ba"]
    }

    /// Only at the start: "LE_WH-…" is the Bluetooth LE side, which takes no commands.
    override class func isNamed(_ name: String) -> Bool {
        ["wf-", "wh-", "wi-", "linkbuds", "ult wear"].contains { name.hasPrefix($0) }
    }

    // MARK: The link

    /// The second version, on models from about 2020 on.
    private var isV2 = true
    private var functions: Set<UInt8> = []
    private var buffer: [UInt8] = []
    private var overflowed = false
    private var sequence: UInt8 = 0
    private lazy var queue = RequestQueue<[UInt8]>(timeout: 1.5) { [weak self] payload in
        guard let self else { return }
        self.sendFrame(Self.command, self.sequence, payload)
    }

    override func opened() {
        sequence = 0
        functions = []
        queue.add([0x00, 0x00])
    }

    override func closed() {
        buffer = []
        overflowed = false
        noise = []
        queue.clear()
    }

    override func refresh() { readBatteries() }

    private func sendFrame(_ type: UInt8, _ sequence: UInt8, _ payload: [UInt8]) {
        let count = UInt32(payload.count)
        var body = [type, sequence, UInt8(count >> 24), UInt8(count >> 16 & 0xFF), UInt8(count >> 8 & 0xFF), UInt8(count & 0xFF)]
        body += payload
        body.append(body.reduce(0, &+))
        let escaped = body.flatMap { [Self.start, Self.end, Self.escape].contains($0) ? [Self.escape, $0 & 0xEF] : [$0] }
        link.write([Self.start] + escaped + [Self.end])
    }

    override func received(_ bytes: [UInt8]) {
        for byte in bytes {
            if byte == Self.start {
                buffer = []; overflowed = false
            } else if byte == Self.end {
                if !overflowed { readFrame(buffer) }  // a cut-off frame could still pass its 8-bit checksum
                buffer = []; overflowed = false
            } else if buffer.count < 2048 {
                buffer.append(byte)
            } else {
                overflowed = true  // past that it's no frame
            }
        }
    }

    private func readFrame(_ escaped: [UInt8]) {
        var body: [UInt8] = []
        var wasEscape = false
        for byte in escaped {
            if byte == Self.escape, !wasEscape { wasEscape = true; continue }
            body.append(wasEscape ? byte | 0x10 : byte)
            wasEscape = false
        }
        guard body.count >= 7, let sum = body.popLast(), body.reduce(0, &+) == sum else { return }
        let declared = (Int(body[2]) << 24) | (Int(body[3]) << 16) | (Int(body[4]) << 8) | Int(body[5])
        let payload = Array(body.dropFirst(6))
        guard declared == payload.count else { return }
        if body[0] == Self.ack {
            // The sequence number in an ACK is the one for the next command.
            sequence = body[1]
            queue.answered()
            return
        }
        sendFrame(Self.ack, 1 &- (body[1] & 1), [])
        // 0E is a second table of commands, which the app has no use for.
        if body[0] == Self.command { handle(payload) }
    }

    // MARK: Reading

    private func handle(_ p: [UInt8]) {
        guard let code = p.first else { return }
        switch code {
        case 0x01:
            isV2 = p.count >= 8
            queue.add([0x04, 0x01])
            queue.add([0x04, 0x02])
            queue.add([0x06, 0x00])
        case 0x05:
            guard p.count > 3, let text = p.slice(3, Int(p[2]))?.text else { return }
            if p[1] == 1 { state.productID = text }
            if p[1] == 2 { state.firmware = text }
        case 0x07: readFunctions(p)
        case 0x11 where !isV2, 0x13 where !isV2, 0x23 where isV2, 0x25 where isV2: readBattery(p)
        case 0x67, 0x69: readNoise(p)
        case 0x53, 0x55:
            // 1 while the buds are in a mode that has no equalizer.
            guard p.count >= 3, p[1] == eqType else { return }
            eqBlocked = p[2] == 1
            if eqBlocked { state.eqID = nil } else if p[0] == 0x55 { queue.add([0x56, p[1]]) }
        case 0x57, 0x59: readEQ(p)
        case 0x51: readPresets(p)
        case 0xF7, 0xF9: readSystem(p)
        default: break
        }
    }

    private func readFunctions(_ p: [UInt8]) {
        guard p.count > 3 else { return }
        let list = p.dropFirst(3)
        functions = Set(isV2 ? stride(from: list.startIndex, to: list.endIndex, by: 2).map { list[$0] } : Array(list))
        readBatteries()
        if let noiseType { queue.add([0x66, noiseType]) }
        if let eqType {
            queue.add([0x50, eqType, 0x01])
            queue.add([0x52, eqType])
            queue.add([0x56, eqType])
        }
        if isV2 {
            if functions.contains(0xF1) { queue.add([0xF6, 0x01]) }
            if functions.contains(0xFA) { queue.add([0xF6, 0x0A]) }
        } else if functions.contains(0xF3) {
            queue.add([0xF6, 0x03])
        }
    }

    private func readBatteries() {
        let code: UInt8 = isV2 ? 0x22 : 0x10
        let types: [[(function: UInt8, type: UInt8)]] = isV2
            ? [[(0x28, 0x08), (0x20, 0x00)], [(0x29, 0x09), (0x21, 0x01)], [(0x2A, 0x0A), (0x22, 0x02)]]
            : [[(0x11, 0x00)], [(0x15, 0x01)], [(0x18, 0x02)]]
        for choices in types {
            if let choice = choices.first(where: { functions.contains($0.function) }) { queue.add([code, choice.type]) }
        }
    }

    private func readBattery(_ p: [UInt8]) {
        guard p.count >= 4 else { return }
        /// 0 means that bud, or the case, isn't connected.
        func battery(_ index: Int) -> BudsState.Battery? {
            guard let level = p.at(index), level > 0, let charging = p.at(index + 1) else { return nil }
            return .init(percent: level, charging: charging == 1)
        }
        var new = state
        switch p[1] {
        case 0x00, 0x08: new.single = battery(2)
        case 0x01, 0x09:
            new.left = battery(2)
            new.right = battery(4)
        case 0x02, 0x0A: new.caseBattery = battery(2)
        default: return
        }
        state = new
        if p[1] & 0x07 == 2, new.caseBattery != nil { link.driverRead(.caseBattery) }
    }

    // MARK: Noise control

    /// The last noise message, so that changing the mode leaves the ambient level and the focus on
    /// voices as they were.
    private var noise: [UInt8] = []

    private var noiseType: UInt8? {
        guard isV2 else { return functions.contains(0x62) ? 0x02 : nil }
        let types: [(UInt8, UInt8)] = [(0x6D, 0x19), (0x6B, 0x17), (0x6A, 0x16), (0x68, 0x15), (0x67, 0x22)]
        return types.first { functions.contains($0.0) }?.1
    }

    override var noiseModes: [NoiseMode] { noise.at(1) == 0x22 ? [.off, .transparency] : NoiseMode.allCases }

    private func readNoise(_ p: [UInt8]) {
        guard p.count >= 6, p[1] == noiseType else { return }
        let mode: NoiseMode
        if !isV2 {
            guard p.count == 8 else { return }
            mode = p[2] == 0 ? .off : p[4] == 0 ? .transparency : .anc
        } else if p[3] == 0 {
            mode = .off
        } else {
            mode = p[1] == 0x22 || p[4] == 1 ? .transparency : .anc
        }
        noise = p
        state.mode = mode
        link.driverRead(.noise)
    }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard !noise.isEmpty, noiseModes.contains(mode) else { return false }
        noise[0] = 0x68
        if isV2 {
            noise[2] = 0x01  // not in the middle of a slider drag
            noise[3] = mode == .off ? 0 : 1
            if noise[1] != 0x22, mode != .off { noise[4] = mode == .transparency ? 1 : 0 }
            // 3 and 5 reduce wind noise instead of cancelling; 2 is plain noise cancelling.
            let hasValue = noise[1] == 0x16 || noise[1] == 0x17 && noise.count == 8
            if hasValue, mode == .anc, noise.count > 5 { noise[5] = 2 }
            let ambient = noise[1] == 0x22 ? noise.count - 1 : hasValue ? 7 : 6
            if mode == .transparency, noise.at(ambient) == 0 { noise[ambient] = 20 }
        } else {
            noise[2] = mode == .off ? 0x00 : 0x11
            noise[4] = mode == .anc ? (noise[3] == 2 ? 2 : 1) : 0
            noise[7] = mode == .anc ? 0 : noise[7] == 0 ? 20 : noise[7]
        }
        state.mode = mode
        queue.add(noise)
        return true
    }

    // MARK: Equalizer

    private var eqBlocked = false
    private var presetIDs: [UInt8] = []

    private var eqType: UInt8? {
        let types: [(UInt8, UInt8)] = isV2 ? [(0x50, 0x00), (0x52, 0x02)] : [(0x51, 0x01), (0x53, 0x03)]
        return types.first { functions.contains($0.0) }?.1
    }
    /// The preset with your own bands.
    private let manualID: UInt8 = 0xA0

    private static let presetNames: [UInt8: String] = [
        0x00: "Off", 0x01: "Rock", 0x02: "Pop", 0x03: "Jazz", 0x04: "Dance", 0x05: "EDM", 0x06: "R&B / Hip-Hop",
        0x07: "Acoustic", 0x10: "Bright", 0x11: "Excited", 0x12: "Mellow", 0x13: "Relaxed", 0x14: "Vocal",
        0x15: "Treble boost", 0x16: "Bass boost", 0x17: "Speech", 0x30: "Heavy", 0x31: "Clear", 0x32: "Hard",
        0x33: "Soft", 0xA1: "Custom 1", 0xA2: "Custom 2", 0xA3: "Custom 3", 0xA4: "Custom 4", 0xA5: "Custom 5",
    ]

    override var eqPresets: [EQPreset] {
        presetIDs.compactMap { id in Self.presetNames[id].map { EQPreset(id: .buds(id), name: $0) } }
    }

    /// The presets this model has: 51, type, bands, steps, count, then an ID and a name for each.
    private func readPresets(_ p: [UInt8]) {
        guard p.count > 5, p[1] == eqType else { return }
        var ids: [UInt8] = [], index = 5
        for _ in 0..<p[4] {
            guard let id = p.at(index), let length = p.at(index + 1) else { break }
            ids.append(id)
            index += 2 + Int(length)
        }
        presetIDs = ids
        link.driverChanged()
    }

    private func readEQ(_ p: [UInt8]) {
        guard p.count >= 4, p[1] == eqType, let gains = p.slice(4, Int(p[3])) else { return }
        // FF is how the bands are sent on the first version: the preset that's playing, which is then Manual.
        let id = p[2] == 0xFF ? manualID : p[2]
        // Six bands are Clear Bass and five frequencies in steps around 10; ten are around 6.
        let layout: (hz: [Int], middle: Int)? = switch gains.count {
        case 6: ([0, 400, 1000, 2500, 6300, 16000], 10)
        case 10: ([31, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000], 6)
        default: nil
        }
        if let layout, customSlot == nil, presetIDs.contains(manualID) {
            customSlot = (manualID, layout.hz, -layout.middle...layout.middle)
            if id != manualID { showCustomEQ(nil) }
        }
        if let layout, id == manualID { showCustomEQ(gains.map { Int($0) - layout.middle }) }
        if !eqBlocked { state.eqID = id }
    }

    override func setEQ(_ id: UInt8) {
        guard let eqType, state.eqID != nil else { return }
        state.eqID = id
        queue.add([0x58, eqType, id, 0x00])
        queue.add([0x56, eqType])
    }

    override func writeCustomEQ(_ gains: [Int]) {
        guard let eqType, let slot = customSlot else { return }
        // The first version changes the bands of whichever preset is playing.
        if !isV2 { queue.add([0x58, eqType, slot.id, 0x00]) }
        queue.add([0x58, eqType, isV2 ? slot.id : 0xFF, UInt8(gains.count)] + gains.map { UInt8($0 + slot.range.upperBound) })
    }

    // MARK: Switches

    private func readSystem(_ p: [UInt8]) {
        guard p.count >= 3 else { return }
        if isV2 {
            // Here 0 is on.
            if p[1] == 0x01 { state.switches[.wearDetection] = p[2] == 0 }
            if p[1] == 0x0A { state.switches[.smartVolume] = p[2] == 0 }
        } else if p[1] == 0x03, let on = p.at(3) {
            state.switches[.wearDetection] = on == 1
        }
    }

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard state.switches[setting] != nil else { return }
        state.switches[setting] = on
        switch setting {
        case .wearDetection: queue.add(isV2 ? [0xF8, 0x01, on ? 0 : 1] : [0xF8, 0x03, 0x00, on ? 1 : 0])
        case .smartVolume: queue.add([0xF8, 0x0A, on ? 0 : 1])
        default: break
        }
    }

    // MARK: -

    override var modelName: String? {
        state.productID.map { $0.lowercased().hasPrefix("sony") ? $0 : "Sony \($0)" }
    }
}
