import Foundation
import IOBluetooth

/// Samsung Galaxy Buds. They send their whole state when the channel opens (extended status) and a
/// shorter status when something changes. Protocol facts from GalaxyBudsClient.
///
/// Frame: FD, length and flags (2 bytes, little endian), message, payload, CRC, DD. The first Galaxy
/// Buds use FE … EE with one byte each for type and length.
final class SamsungDriver: BrandDriver {
    enum Model: Equatable {
        case buds, plus, live, pro, buds2, buds2Pro, fe, core, buds3, buds3Pro, buds3FE, buds4, buds4Pro, on

        var name: String {
            switch self {
            case .buds: "Galaxy Buds"
            case .plus: "Galaxy Buds+"
            case .live: "Galaxy Buds Live"
            case .pro: "Galaxy Buds Pro"
            case .buds2: "Galaxy Buds2"
            case .buds2Pro: "Galaxy Buds2 Pro"
            case .fe: "Galaxy Buds FE"
            case .core: "Galaxy Buds Core"
            case .buds3: "Galaxy Buds3"
            case .buds3Pro: "Galaxy Buds3 Pro"
            case .buds3FE: "Galaxy Buds3 FE"
            case .buds4: "Galaxy Buds4"
            case .buds4Pro: "Galaxy Buds4 Pro"
            case .on: "Galaxy Buds On"
            }
        }

        /// The model number that ends one of the buds' service UUIDs; the colour picks one of a range.
        init?(id: Int) {
            switch id {
            case 257, 14336: self = .buds
            case 258...266: self = .plus
            case 278...284: self = .live
            case 298...301: self = .pro
            case 313...321, 14337: self = .buds2
            case 322...323: self = .core
            case 325...328: self = .buds2Pro
            case 330...331: self = .fe
            case 333...334: self = .buds3
            case 340...341: self = .buds3Pro
            case 347...348: self = .buds3FE
            case 355...356: self = .buds4
            case 359...361: self = .buds4Pro
            case 363...365: self = .on
            default: return nil
            }
        }

        /// From the Bluetooth name, the longer model names first.
        init?(name: String) {
            let name = name.lowercased().replacingOccurrences(of: "buds ", with: "buds")
            let models: [(String, Model)] = [
                ("buds4pro", .buds4Pro), ("buds4 pro", .buds4Pro), ("buds4", .buds4), ("buds3 pro", .buds3Pro),
                ("buds3 fe", .buds3FE), ("buds3", .buds3), ("buds2 pro", .buds2Pro), ("buds2", .buds2),
                ("budscore", .core), ("budsfe", .fe), ("budson", .on), ("galaxy able", .on), ("budslive", .live),
                ("budspro", .pro), ("buds+", .plus), ("galaxy buds", .buds),
            ]
            guard let match = models.first(where: { name.contains($0.0) }) else { return nil }
            self = match.1
        }

        /// Off, noise cancelling and ambient sound in one setting; older models have only one of the two.
        var hasNoiseControls: Bool { ![.buds, .plus, .live, .on].contains(self) }
        var hasHighAndLow: Bool { [.pro, .fe, .core, .buds3FE].contains(self) }
        var hasAdaptive: Bool { [.buds4, .buds4Pro].contains(self) }
        var hasFitTest: Bool { hasNoiseControls && self != .pro }
        /// Pausing when a bud is taken out, and where the extended status says so.
        var pauseOffset: Int? { [.buds4, .buds4Pro, .on].contains(self) ? 46 : nil }
        /// Where the extended status has the charging bits, and from which revision.
        var chargingOffset: (offset: Int, revision: Int)? {
            switch self {
            case .buds2: (36, 10)
            case .buds2Pro: (43, 11)
            case .fe, .core, .buds3FE, .buds4, .buds4Pro, .on: (43, 0)
            case .buds3, .buds3Pro: (42, 0)
            case .buds, .plus, .live, .pro: nil
            }
        }
    }

    private enum Message {
        static let status: UInt8 = 0x60, extendedStatus: UInt8 = 0x61, acknowledge: UInt8 = 0x42
        static let getAll: UInt8 = 0x26, managerInfo: UInt8 = 0x88
        static let noiseChanged: UInt8 = 0x77, setNoise: UInt8 = 0x78, setANCLevel: UInt8 = 0x83
        static let setAmbient: UInt8 = 0x80, ambientChanged: UInt8 = 0x81
        static let setANC: UInt8 = 0x98, ancChanged: UInt8 = 0x9B
        static let equalizer: UInt8 = 0x86, pauseWhenRemoved: UInt8 = 0x6C
        static let fitTest: UInt8 = 0x9D, fitResult: UInt8 = 0x9E
        static let findStart: UInt8 = 0xA0, findStop: UInt8 = 0xA1
    }

    // MARK: Finding the buds

    private static let newService = "2e73a4ad-332d-41fc-90e2-16bef06523f2"
    private static let firstService = "00001102-0000-1000-8000-00805f9b34fb"
    private static let idPrefix = "d908aab57a904cbe864186a553db"

    override class var services: [String] { [newService] }
    override class var names: [String] { ["galaxy buds", "galaxy able"] }
    override class var usesSerialPort: Bool { true }

    override class func hasControlService(_ device: IOBluetoothDevice) -> Bool {
        super.hasControlService(device) || device.rfcommServices.contains { $0.uuids.contains { $0.hasPrefix(idPrefix) } }
    }

    override class func controlChannels(on device: IOBluetoothDevice) -> [BluetoothRFCOMMChannelID] {
        // Only the 2019 Buds use this one, and it isn't theirs alone.
        if Model(name: device.name ?? "") == .buds, let first = device.channel(of: .init(text: firstService)) {
            return [first]
        }
        return super.controlChannels(on: device)
    }

    // MARK: What these buds have

    private lazy var model: Model? = link.serviceIDs
        .first { $0.hasPrefix(Self.idPrefix) }
        .flatMap { Int($0.suffix(4), radix: 16) }.flatMap(Model.init(id:)) ?? Model(name: link.deviceName)

    override var modelName: String? { model?.name }

    override var noiseModes: [NoiseMode] {
        switch model {
        case .on, nil: []
        case .buds, .plus: [.off, .transparency]
        case .live: [.off, .anc]
        default: NoiseMode.allCases
        }
    }

    override var ancLevels: [ANCLevel] {
        if model?.hasHighAndLow == true { return [.max, .mild] }
        // Other models may have Adaptive too; it's offered once they've been seen using it.
        return model?.hasAdaptive == true || sawAdaptive ? [.max, .adaptive] : []
    }
    private var sawAdaptive = false

    override var eqPresets: [EQPreset] {
        ["Off", "Bass boost", "Soft", "Dynamic", "Clear", "Treble boost"].enumerated()
            .map { EQPreset(id: .buds(UInt8($0.offset)), name: $0.element) }
    }

    override var supportsFitTest: Bool { model?.hasFitTest == true && state.left != nil }

    override func supports(_ feature: DeviceFeature) -> Bool {
        feature == .findBuds ? state != BudsState() : super.supports(feature)
    }

    // MARK: The link

    private var buffer: [UInt8] = []
    /// They haven't sent their state since they connected.
    private var isSilent = true
    private var fitTimer: Timer?
    private var findTimer: Timer?

    override func opened() {
        // They send their state on their own; asking covers a channel that was already open.
        isSilent = true
        after(1.5) { [weak self] in
            guard let self, self.isSilent else { return }
            self.send(Message.getAll)
        }
    }

    override func closed() {
        buffer = []
        state.needsBothIn = false
        endFitTest()
        findTimer?.invalidate()
        if state.findingBuds { state.findingBuds = false }
    }

    private func send(_ message: UInt8, _ payload: [UInt8] = []) {
        let size = payload.count + 3
        let crc = CRC.xmodem([message] + payload)
        let body = [message] + payload + [crc.low, crc.high]
        if model == .buds {
            link.write([0xFE, 0x00, UInt8(size)] + body + [0xEE])
        } else {
            link.write([0xFD, UInt8(size & 0xFF), UInt8(size >> 8)] + body + [0xDD])
        }
    }

    override func received(_ bytes: [UInt8]) {
        buffer += bytes
        while let start = buffer.firstIndex(where: { $0 == 0xFD || $0 == 0xFE }) {
            buffer.removeFirst(start)
            guard buffer.count >= 3 else { return }
            let first = buffer[0] == 0xFE
            let header = Int(buffer[1]) | Int(buffer[2]) << 8
            let size = first ? Int(buffer[2]) : header & 0x3FF
            guard size >= 3 else { buffer.removeFirst(); continue }
            guard let frame = buffer.slice(0, size + 4) else { return }
            let body = frame[3..<(size + 1)]
            guard frame.last == (first ? 0xEE : 0xDD),
                  CRC.xmodem(body) == UInt16(high: frame[size + 2], low: frame[size + 1]) else {
                buffer.removeFirst()
                continue
            }
            buffer.removeFirst(size + 4)
            // Long messages (logs, firmware) come in pieces; nothing the app uses does.
            if first || header & 0x2000 == 0 { handle(body.first!, Array(body.dropFirst())) }
        }
        buffer = []
    }

    private func handle(_ message: UInt8, _ p: [UInt8]) {
        switch message {
        case Message.extendedStatus:
            isSilent = false
            readExtended(p)
            // Samsung's app introduces itself here: version 1, not a Samsung phone, Android 34.
            send(Message.managerInfo, [1, 2, 34])
        case Message.acknowledge:
            // The answer to a new mode is the one they use. Buds Pro stay off unless both are worn.
            if p.first == Message.setNoise, let mode = p.at(1), mode != lastNoise, !bothWorn {
                readNoise(mode)
                state.needsBothIn = true
                after(5) { [weak self] in self?.state.needsBothIn = false }
            }
        case Message.status: readStatus(p)
        case Message.noiseChanged:
            if let mode = p.first { readNoise(mode) }
        case Message.ambientChanged:
            if let on = p.first { show(on == 1 ? .transparency : .off) }
        case Message.ancChanged:
            if let on = p.first { show(on == 1 ? .anc : .off) }
        case Message.fitResult: readFit(p)
        case Message.findStop:
            findTimer?.invalidate()
            state.findingBuds = false
        default: break
        }
    }

    // MARK: Reading

    private func readStatus(_ p: [UInt8]) {
        guard p.count >= 7 else { return }
        readBatteries(left: p[1], right: p[2], placement: p[5], caseLevel: p[6],
                      charging: model?.chargingOffset == nil ? nil : p.at(7))
    }

    private func readExtended(_ p: [UInt8]) {
        guard p.count >= 12 else { return }
        let revision = Int(p[0])
        var charging: UInt8?
        if let (offset, first) = model?.chargingOffset, revision >= first { charging = p.at(offset) }
        readBatteries(left: p[2], right: p[3], placement: p[6], caseLevel: p[7], charging: charging)
        var new = state
        switch model {
        case .buds:
            new.eqID = p[10] == 1 ? p[11] % 5 + 1 : 0
        case .plus:
            new.eqID = p[11]
        default:
            new.eqID = p[9]
        }
        if let id = new.eqID, id > 5 { new.eqID = nil }
        if let offset = model?.pauseOffset, let on = p.at(offset) { new.switches[.wearDetection] = on == 1 }
        state = new
        switch model {
        case .buds: show(p[7] == 1 ? .transparency : .off)
        case .plus: show(p[8] == 1 ? .transparency : .off)
        case .live: if let on = p.at(12) { show(on == 1 ? .anc : .off) }
        case .on, nil: break
        default:
            if model?.hasHighAndLow == true, let level = p.at(24) {
                highLevel = level == 1
                // Known while ANC is off too, so turning it on doesn't change the strength.
                state.level = highLevel ? .max : .mild
            }
            if let mode = p.at(12) { readNoise(mode) }
        }
    }

    /// `placement` has a place per bud: 0 not connected, 1 worn, 2 out of the ear, 3 and 4 in the case.
    private func readBatteries(left: UInt8, right: UInt8, placement: UInt8, caseLevel: UInt8, charging: UInt8?) {
        var new = state
        let places: [EarSide: UInt8]
        if model == .buds {
            // The first model only says which buds are worn, and a level of 0 for one that's away.
            places = [.left: placement & 0x10 != 0 ? 1 : 2, .right: placement & 0x01 != 0 ? 1 : 2]
        } else {
            places = [.left: placement >> 4, .right: placement & 0x0F]
        }
        new.left = left == 0 || places[.left] == 0 ? nil : .init(percent: left, charging: (charging ?? 0) & 0x10 != 0)
        new.right = right == 0 || places[.right] == 0 ? nil : .init(percent: right, charging: (charging ?? 0) & 0x04 != 0)
        // The case's level is only known while a bud is in it; 101 and up stand for unknown.
        let caseSeen = model != .buds && caseLevel > 0 && places.values.contains { $0 == 3 || $0 == 4 }
        new.caseBattery = caseSeen ? .init(percent: caseLevel, charging: (charging ?? 0) & 0x01 != 0) : nil
        new.wear = places.compactMapValues {
            switch $0 {
            case 1: .inEar
            case 2: .outOfEar
            case 3, 4: .inCase
            default: nil
            }
        }
        state = new
        if new.caseBattery != nil { link.driverRead(.caseBattery) }
    }

    private var highLevel = true

    /// The mode sent last, as the buds number them.
    private var lastNoise: UInt8?
    private var bothWorn: Bool { EarSide.allCases.allSatisfy { state.wear[$0] == .inEar } }

    private func readNoise(_ mode: UInt8) {
        switch mode {
        case 0: show(.off)
        case 1: show(.anc, model?.hasHighAndLow == true ? (highLevel ? .max : .mild) : ancLevels.first)
        case 2: show(.transparency)
        case 3:
            sawAdaptive = true
            show(.anc, .adaptive)
        default: break
        }
    }

    private func show(_ mode: NoiseMode, _ level: ANCLevel? = nil) {
        var new = state
        new.mode = mode
        if mode == .anc { new.level = level }
        state = new
        link.driverRead(.noise)
    }

    // MARK: Changing settings

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard noiseModes.contains(mode) else { return false }
        var new = state
        new.mode = mode
        new.needsBothIn = false
        if mode == .anc { new.level = level }
        state = new
        switch model {
        case .buds, .plus: send(Message.setAmbient, [mode == .transparency ? 1 : 0])
        case .live: send(Message.setANC, [mode == .anc ? 1 : 0])
        default:
            if mode == .anc, model?.hasHighAndLow == true, let level {
                highLevel = level == .max
                send(Message.setANCLevel, [highLevel ? 1 : 0])
            }
            let code: UInt8 = switch mode {
            case .off: 0
            case .anc: level == .adaptive ? 3 : 1
            case .transparency: 2
            }
            lastNoise = code
            send(Message.setNoise, [code])
        }
        return true
    }

    override func setEQ(_ id: UInt8) {
        guard state.eqID != nil, id <= 5 else { return }
        state.eqID = id
        send(Message.equalizer, model == .buds ? [id == 0 ? 0 : 1, id == 0 ? 0 : id + 4] : [id])
    }

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard setting == .wearDetection, state.switches[setting] != nil else { return }
        state.switches[setting] = on
        send(Message.pauseWhenRemoved, [on ? 1 : 0])
    }

    override func findBuds(_ start: Bool) {
        state.findingBuds = start
        send(start ? Message.findStart : Message.findStop)
        findTimer?.invalidate()
        if start { findTimer = Timer.common(30, repeats: false) { [weak self] in self?.findBuds(false) } }
    }

    // MARK: Fit check

    override func startFitTest() {
        guard supportsFitTest, !state.fitTestRunning else { return }
        var new = state
        new.fitResult = [:]
        new.fitTestError = nil
        guard EarSide.allCases.allSatisfy({ state.wear[$0] == .inEar }) else {
            new.fitTestError = "Put both earbuds in your ears first."
            state = new
            return
        }
        new.fitTestRunning = true
        state = new
        send(Message.fitTest, [1])
        fitTimer = Timer.common(20, repeats: false) { [weak self] in
            self?.endFitTest(error: "The earbuds didn't send a result. Try again.")
        }
    }

    override func stopFitTest() {
        guard state.fitTestRunning else { return }
        send(Message.fitTest, [0])
        endFitTest()
    }

    private func endFitTest(error: String? = nil) {
        fitTimer?.invalidate()
        fitTimer = nil
        guard state.fitTestRunning else { return }
        var new = state
        new.fitTestRunning = false
        new.fitTestError = error
        state = new
    }

    private func readFit(_ p: [UInt8]) {
        guard state.fitTestRunning, p.count >= 2 else { return }
        let results = [FitResult.poor, .good, .notMeasured]
        state.fitResult = [.left: results[min(Int(p[0]), 2)], .right: results[min(Int(p[1]), 2)]]
        stopFitTest()
    }
}
