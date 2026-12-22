import Foundation
import IOBluetooth

/// Anker's Soundcore earbuds and headphones. They answer one request with their whole state, laid
/// out differently on every model; the model is known from the first four characters of the serial
/// number. Layouts and protocol facts from OpenSCQ30.
///
/// Frame: 08 EE 00 00 00 to the buds or 09 FF 00 00 01 from them, command (2 bytes), total length
/// (little endian), body, sum of all bytes before.
final class SoundcoreDriver: BrandDriver {
    private enum Command {
        static let state: [UInt8] = [0x01, 0x01], battery: [UInt8] = [0x01, 0x03], charging: [UInt8] = [0x01, 0x04]
        static let serial: [UInt8] = [0x01, 0x05]
        static let modesChanged: [UInt8] = [0x06, 0x01], setModes: [UInt8] = [0x06, 0x81], setEQ: [UInt8] = [0x02, 0x81]
    }

    // MARK: Finding the buds

    /// The last five digits of the service differ per model.
    private static let servicePrefix = "0cf12d31fac34553bd80d6832e7"

    override class var names: [String] { ["soundcore"] }
    override class var usesSerialPort: Bool { true }

    override class func hasControlService(_ device: IOBluetoothDevice) -> Bool {
        !device.isSpeaker && device.rfcommServices.contains { $0.uuids.contains { $0.hasPrefix(servicePrefix) } }
    }

    override class func controlChannels(on device: IOBluetoothDevice) -> [BluetoothRFCOMMChannelID] {
        let own = device.rfcommServices.filter { $0.uuids.contains { $0.hasPrefix(servicePrefix) } }.map(\.channel)
        return own.isEmpty ? super.controlChannels(on: device) : own
    }

    // MARK: Models

    /// One part of a state message.
    private enum Field {
        case tws
        /// Battery levels, and charging flags on models that send them here.
        case single, singleLevel, dual, dualLevel
        case caseLevel
        case firmware, dualFirmware, serial
        /// Preset (2 bytes), then a byte per band for each channel.
        case eq(channels: Int, bands: Int)
        /// The noise control settings; the first byte is the mode on every model.
        case modes(Int)
        case skip(Int)

        var length: Int {
            switch self {
            case .tws, .single, .dualLevel: 2
            case .singleLevel, .caseLevel: 1
            case .dual: 4
            case .firmware: 5
            case .dualFirmware: 10
            case .serial: 16
            case .eq(let channels, let bands): 2 + channels * bands
            case .modes(let length), .skip(let length): length
            }
        }
    }

    /// What a battery level byte stands for.
    private enum Scale {
        case fifths, tenths
        /// Tenths that start at 0: 9 is full.
        case tenthsFromZero
        case percent

        func percent(_ value: UInt8) -> UInt8 {
            switch self {
            case .fifths: UInt8(min(Int(value) * 20, 100))
            case .tenths: UInt8(min(Int(value) * 10, 100))
            case .tenthsFromZero: UInt8(min(Int(value) * 10 + 10, 100))
            case .percent: min(value, 100)
            }
        }
    }

    private struct Model {
        var codes: [String]
        var fields: [Field]
        var scale = Scale.fifths
        var caseScale = Scale.fifths
        /// The equalizer can be set by itself. On other models it's tied up with the hearing test.
        var hasPlainEQ = false
    }

    private static let stereo: [Field] = [.tws, .dual, .dualFirmware, .serial]
    private static let stereoLevels: [Field] = [.tws, .dualLevel, .dualFirmware, .serial]
    /// Sizes of the hearing test's results.
    private static let hearing8 = 23, hearing10 = 48, hearingMono10 = 28

    private static let models: [Model] = [
        Model(codes: ["3027", "3030", "3028", "3029"],
              fields: [.single, .eq(channels: 1, bands: 8), .skip(hearing8), .modes(4), .firmware, .serial], hasPlainEQ: true),
        Model(codes: ["3033"], fields: [.single, .eq(channels: 1, bands: 8), .firmware, .serial], hasPlainEQ: true),
        Model(codes: ["3031"], fields: [.tws, .dual, .eq(channels: 2, bands: 8), .skip(12), .modes(4)], hasPlainEQ: true),
        Model(codes: ["3931", "3935"], fields: [.tws, .dual, .eq(channels: 2, bands: 8), .skip(12), .modes(4)]),
        Model(codes: ["3930", "3951"], fields: [.tws, .dual, .eq(channels: 2, bands: 8), .skip(2 + 39 + 12), .modes(4)]),
        Model(codes: ["3926"], fields: [.tws, .dual, .eq(channels: 2, bands: 8)]),
        Model(codes: ["3933", "3939"],
              fields: stereo + [.eq(channels: 2, bands: 10), .skip(1 + hearing10 + 12 + 1), .modes(4), .skip(5), .caseLevel],
              hasPlainEQ: true),
        Model(codes: ["3945"],
              fields: stereo + [.eq(channels: 2, bands: 10), .skip(12 + 3), .caseLevel], hasPlainEQ: true),
        Model(codes: ["3004"], fields: [.single, .firmware, .serial, .eq(channels: 1, bands: 10), .modes(4)]),
        Model(codes: ["3005"], fields: [.single, .firmware, .serial], scale: .tenthsFromZero),
        Model(codes: ["3035"], fields: [.singleLevel, .skip(1), .firmware, .serial, .eq(channels: 1, bands: 10), .skip(34), .modes(6)]),
        Model(codes: ["3040"], fields: [.singleLevel, .skip(1), .firmware, .serial, .eq(channels: 1, bands: 10), .skip(14), .modes(6)]),
        Model(codes: ["3062"],
              fields: [.single, .firmware, .serial, .eq(channels: 1, bands: 10), .skip(2 + hearingMono10 + 4), .modes(6)],
              scale: .tenthsFromZero),
        Model(codes: ["3936"],
              fields: stereo + [.eq(channels: 2, bands: 10), .skip(1 + hearing10 + 1 + 12 + 1), .modes(6), .skip(1), .caseLevel],
              caseScale: .tenths),
        Model(codes: ["3947"],
              fields: stereo + [.skip(5), .eq(channels: 2, bands: 10), .skip(67), .modes(7), .skip(6), .caseLevel]),
        Model(codes: ["3952"],
              fields: stereo + [.eq(channels: 2, bands: 10), .skip(1 + hearing10 + 1 + 12 + 4 + 1), .modes(6), .skip(3), .caseLevel]),
        Model(codes: ["3953"], fields: stereo + [.skip(89), .modes(6), .skip(9), .caseLevel]),
        Model(codes: ["3954"],
              fields: stereo + [.firmware, .caseLevel, .skip(6), .eq(channels: 2, bands: 10), .skip(1 + hearing10 + 1 + 8 + 1), .modes(4)],
              scale: .percent, caseScale: .tenthsFromZero),
        Model(codes: ["3955"],
              fields: stereo + [.skip(5), .caseLevel, .eq(channels: 2, bands: 10), .skip(1 + hearing10 + 1 + 8 + 1), .modes(7)]),
        Model(codes: ["3957"],
              fields: stereo + [.skip(5), .caseLevel, .eq(channels: 2, bands: 10), .skip(1 + hearing10 + 1 + 8 + 1), .modes(7)],
              scale: .tenthsFromZero, caseScale: .tenthsFromZero),
        Model(codes: ["3959"],
              fields: stereo + [.eq(channels: 1, bands: 10), .skip(11 + 8 + 1), .modes(7)], scale: .tenths),
        Model(codes: ["3968"],
              fields: stereo + [.skip(5), .caseLevel, .eq(channels: 2, bands: 10), .skip(1 + hearing10 + 1 + 6 + 1), .modes(6)]),
        Model(codes: ["1202"],
              fields: stereo + [.skip(5), .caseLevel, .eq(channels: 2, bands: 10), .skip(1 + hearing10 + 1 + 8 + 1), .modes(8)],
              scale: .tenthsFromZero, caseScale: .tenthsFromZero),
        Model(codes: ["1402"],
              fields: [.single, .firmware, .serial, .eq(channels: 1, bands: 10), .skip(2 + hearingMono10 + 6), .modes(6)],
              scale: .tenthsFromZero),
        Model(codes: ["3944", "3948", "3949"], fields: stereo),
        Model(codes: ["3330"], fields: stereoLevels),
        Model(codes: ["3388", "3876", "1101", "1301"], fields: stereoLevels, scale: .tenthsFromZero),
    ]

    private static let modelNames = [
        "3004": "Q20i", "3005": "Q11i", "3027": "Life Q35", "3028": "Life Q30", "3029": "Life Tune",
        "3030": "Life Tune Pro", "3031": "Vortex", "3033": "Life 2 Neo", "3035": "Space One", "3040": "Space Q45",
        "3062": "Space One Pro", "3330": "C30i", "3388": "AeroClip", "3876": "V20i", "3926": "Life Dot 2S",
        "3930": "Liberty 2 Pro+", "3931": "Life Dot 2 NC", "3933": "Life Note 3", "3935": "Life A2 NC",
        "3936": "Space A40", "3939": "Life P3", "3944": "Life P2 Mini", "3945": "Life Note 3S", "3947": "Liberty 4 NC",
        "3948": "A20i", "3951": "Liberty Air 2 Pro", "3952": "Liberty 3 Pro", "3953": "Liberty 4",
        "3954": "Liberty 4 Pro", "3955": "P40i", "3957": "Liberty 5", "3959": "P30i", "3968": "Sport X20",
        "1101": "C50i", "1202": "P31i", "1301": "Sleep A30", "1402": "Space 2",
    ]

    /// The model number, such as 3947, from the serial number.
    private var code: String?
    private var model: Model? { code.flatMap { code in Self.models.first { $0.codes.contains(code) } } }

    override var modelName: String? { code.flatMap { Self.modelNames[$0] }.map { "Soundcore \($0)" } }

    // MARK: The link

    private var buffer: [UInt8] = []
    /// They haven't sent their state since they connected.
    private var isSilent = true
    /// A state message that came before the model was known.
    private var unread: [UInt8]?

    override func opened() {
        isSilent = true
        send(Command.state)
        // Some buds miss a request sent as soon as the channel opens.
        after(2) { [weak self] in
            guard let self, self.isSilent else { return }
            self.send(Command.state)
        }
    }

    override func closed() { buffer = [] }

    override func refresh() { send(Command.state) }

    private func send(_ command: [UInt8], _ body: [UInt8] = []) {
        let length = UInt16(body.count + 10)
        var frame = [0x08, 0xEE, 0x00, 0x00, 0x00] + command + [length.low, length.high] + body
        frame.append(frame.reduce(0, &+))
        link.write(frame)
    }

    override func received(_ bytes: [UInt8]) {
        buffer += bytes
        while let start = buffer.indices.first(where: { buffer[$0] == 0x09 && (buffer.at($0 + 1) ?? 0xFF) == 0xFF }) {
            buffer.removeFirst(start)
            guard buffer.count >= 9 else { return }
            let length = Int(UInt16(high: buffer[8], low: buffer[7]))
            guard length >= 10, length <= 1024, buffer[2] == 0, buffer[3] == 0 else { buffer.removeFirst(); continue }
            guard let frame = buffer.slice(0, length) else { return }
            guard frame.dropLast().reduce(0, &+) == frame.last else { buffer.removeFirst(); continue }
            buffer.removeFirst(length)
            handle(Array(frame[5...6]), Array(frame[9..<(length - 1)]))
        }
        buffer = []
    }

    private func handle(_ command: [UInt8], _ body: [UInt8]) {
        switch command {
        case Command.state:
            if model == nil { code = Self.code(in: body) }
            guard let model else {
                // Not in the message on some models, so ask.
                unread = body
                if code == nil { send(Command.serial) }
                return
            }
            readState(body, model)
        case Command.serial:
            // Firmware of each bud, then the serial number.
            guard code == nil, let text = body.slice(10, 4)?.text else { return }
            code = text
            if let firmware = body.slice(0, 5)?.text { state.firmware = firmware }
            if let model {
                if let body = unread { readState(body, model) }
                unread = nil
            }
            link.driverChanged()
        case Command.battery:
            guard let model, body.count >= 2, state.left != nil || state.right != nil else { return }
            readDual(body[0], body[1], charging: [state.left?.charging == true ? 1 : 0, state.right?.charging == true ? 1 : 0], model)
        case Command.charging:
            guard body.count >= 2 else { return }
            if state.left != nil { state.left?.charging = body[0] == 1 }
            if state.right != nil { state.right?.charging = body[1] == 1 }
        case Command.modesChanged:
            readModes(body)
        default: break
        }
    }

    // MARK: Reading

    /// The model whose serial number sits where that model's layout has it.
    private static func code(in body: [UInt8]) -> String? {
        for model in models {
            var offset = 0
            for field in model.fields {
                if case .serial = field {
                    if let code = body.slice(offset, 4)?.text, model.codes.contains(code) { return code }
                    break
                }
                offset += field.length
            }
        }
        return nil
    }

    private func readState(_ body: [UInt8], _ model: Model) {
        isSilent = false
        var offset = 0
        var paired = true
        var caseLevel: UInt8?
        for field in model.fields {
            // Older firmware leaves out what newer versions added at the end.
            guard let part = body.slice(offset, field.length) else { break }
            offset += field.length
            switch field {
            case .tws: paired = part[1] == 1
            case .single: state.single = .init(percent: model.scale.percent(part[0]), charging: part[1] == 1)
            case .singleLevel: state.single = .init(percent: model.scale.percent(part[0]))
            case .dual: readDual(part[0], part[1], charging: [part[2], part[3]], model, paired: paired)
            case .dualLevel: readDual(part[0], part[1], charging: [0, 0], model, paired: paired)
            case .caseLevel: caseLevel = part[0]
            case .firmware, .dualFirmware:
                let text = Array(part.prefix(5)).text
                if text.contains("."), state.firmware == nil { state.firmware = text }
            case .eq(let channels, let bands): if model.hasPlainEQ { readEQ(part, channels: channels, bands: bands) }
            case .modes: readModes(part)
            case .serial, .skip: break
            }
        }
        if state.productID == nil, let code { state.productID = (code.hasPrefix("1") ? "D" : "A") + code }
        // FF stands for unknown, such as while the buds are out of the case.
        if let caseLevel {
            let known = caseLevel <= (model.caseScale == .percent ? 100 : 10)
            state.caseBattery = known ? .init(percent: model.caseScale.percent(caseLevel)) : nil
            if known { link.driverRead(.caseBattery) }
        }
    }

    private func readDual(_ left: UInt8, _ right: UInt8, charging: [UInt8], _ model: Model, paired: Bool = true) {
        func battery(_ value: UInt8, _ charging: UInt8) -> BudsState.Battery? {
            value <= 100 ? .init(percent: model.scale.percent(value), charging: charging == 1) : nil
        }
        var new = state
        new.left = battery(left, charging[0])
        new.right = battery(right, charging[1])
        // A bud that isn't there reads 0.
        if !paired {
            if left == 0, right > 0 { new.left = nil }
            if right == 0, left > 0 { new.right = nil }
        }
        state = new
    }

    // MARK: Noise control

    /// Every noise control setting, as the buds sent it. They only take them all at once.
    private var modes: [UInt8] = []

    override var noiseModes: [NoiseMode] { NoiseMode.allCases }

    private func readModes(_ part: [UInt8]) {
        guard let first = part.first else { return }
        // 3 is airplane mode, a kind of noise cancelling.
        let mode: NoiseMode? = [0: .anc, 1: .transparency, 2: .off, 3: .anc][first]
        guard let mode, modes.isEmpty || modes.count == part.count else { return }
        modes = part
        state.mode = mode
        link.driverRead(.noise)
    }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard !modes.isEmpty else { return false }
        modes[0] = switch mode {
        case .anc: 0
        case .transparency: 1
        case .off: 2
        }
        state.mode = mode
        send(Command.setModes, modes)
        return true
    }

    // MARK: Equalizer

    private static let customID: UInt8 = 0xFE  // FE FE in the message
    private static let flat: UInt8 = 120       // a band is tenths of a decibel around this

    /// Names and bands, in decibels. The buds take the bands along with the preset's number.
    private static let presets: [(name: String, gains: [Int])] = [
        ("Soundcore Signature", [0, 0, 0, 0, 0, 0, 0, 0]), ("Acoustic", [4, 1, 2, 2, 4, 4, 4, 2]),
        ("Bass boost", [4, 3, 1, 0, 0, 0, 0, 0]), ("Bass reducer", [-4, -3, -1, 0, 0, 0, 0, 0]),
        ("Classical", [3, 3, -2, -2, 0, 2, 3, 4]), ("Podcast", [-3, 2, 4, 4, 3, 2, 0, -2]),
        ("Dance", [2, -3, -1, 1, 2, 2, 1, -3]), ("Deep", [2, 1, 3, 3, 2, -2, -4, -5]),
        ("Electronic", [3, 2, -2, 2, 1, 2, 3, 3]), ("Flat", [-2, -2, -1, 0, 0, 0, -2, -2]),
        ("Hip-hop", [2, 3, -1, -1, 2, -1, 2, 3]), ("Jazz", [2, 2, -2, -2, 0, 2, 3, 4]),
        ("Latin", [0, 0, -2, -2, -2, 0, 3, 5]), ("Lounge", [-1, 2, 4, 3, 0, -2, 2, 1]),
        ("Piano", [0, 3, 3, 2, 4, 5, 3, 4]), ("Pop", [-1, 1, 3, 3, 1, -1, -2, -3]),
        ("R&B", [6, 2, -2, -2, 2, 3, 3, 4]), ("Rock", [3, 2, -1, -1, 1, 3, 3, 3]),
        ("Small speakers", [4, 3, 1, 0, -2, -3, -4, -4]), ("Spoken word", [-3, -2, 1, 2, 2, 1, 0, -3]),
        ("Treble boost", [-2, -2, -2, -1, 1, 2, 2, 4]), ("Treble reducer", [0, 0, 0, -2, -3, -4, -4, -6]),
    ]

    private var eqShape: (channels: Int, bands: Int)?

    override var eqPresets: [EQPreset] {
        Self.presets.enumerated().map { EQPreset(id: .buds(UInt8($0.offset)), name: $0.element.name) }
    }

    private func readEQ(_ part: [UInt8], channels: Int, bands: Int) {
        eqShape = (channels, bands)
        if customSlot == nil {
            customSlot = (Self.customID, [100, 200, 400, 800, 1600, 3200, 6400, 12800], -6...6)
            if part[0] != Self.customID { showCustomEQ(nil) }
        }
        if part[0] == Self.customID {
            showCustomEQ(part[2..<10].map { Int((Double(Int($0) - Int(Self.flat)) / 10).rounded()) })
        }
        state.eqID = part[0]
    }

    override func setEQ(_ id: UInt8) {
        guard state.eqID != nil else { return }
        if id == Self.customID {
            setCustomEQ(name: nil, gains: state.customEQs.first?.bands.map(\.gain) ?? [])
        } else if let preset = Self.presets.at(Int(id)) {
            state.eqID = id
            writeEQ([id, 0], preset.gains)
        }
    }

    override func writeCustomEQ(_ gains: [Int]) { writeEQ([0xFE, 0xFE], gains) }

    private func writeEQ(_ id: [UInt8], _ gains: [Int]) {
        guard let eqShape else { return }
        var channel = gains.map { UInt8(Int(Self.flat) + $0 * 10) }
        // Two more bands that no app shows; they're always sent like this.
        if eqShape.bands == 10 { channel += [Self.flat, 0] }
        send(Command.setEQ, id + (0..<eqShape.channels).flatMap { _ in channel })
    }
}
