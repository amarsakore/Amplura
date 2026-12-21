import Foundation
import IOBluetooth

// Brands whose own commands travel in Qualcomm's GAIA frames. Protocol facts from Gadgetbridge.

/// EarFun earbuds and headphones.
final class EarFunDriver: GaiaDriver {
    private enum Command {
        static let left: UInt16 = 0x0306, right: UInt16 = 0x0307, caseLevel: UInt16 = 0x0317, firmware: UInt16 = 0x0309
        static let setGame: UInt16 = 0x0312, game: UInt16 = 0x0313, setMode: UInt16 = 0x0314, mode: UInt16 = 0x0315
        static let find: UInt16 = 0x0332, setLevel: UInt16 = 0x033A, level: UInt16 = 0x033B
        static let setWearOff: UInt16 = 0x0349, wearOff: UInt16 = 0x034A
    }

    /// OPPO's buds have this service too, so it only counts together with the name.
    private static let service = "00001107-d102-11e1-9b23-00025b00a5a5"

    override class var names: [String] { ["earfun"] }
    override class var usesSerialPort: Bool { true }

    override class func hasControlService(_ device: IOBluetoothDevice) -> Bool {
        isNamed((device.name ?? "").lowercased()) && !device.isSpeaker && device.channel(of: .init(text: service)) != nil
    }

    override class func controlChannels(on device: IOBluetoothDevice) -> [BluetoothRFCOMMChannelID] {
        super.controlChannels(on: device) + [device.channel(of: .init(text: service))].compactMap { $0 }
    }

    override class var reads: [(command: UInt16, payload: [UInt8])] {
        [Command.firmware, Command.left, Command.right, Command.caseLevel, Command.mode, Command.level, Command.game, Command.wearOff]
            .map { ($0, []) }
    }

    override func refresh() { for command in [Command.left, Command.right, Command.caseLevel, Command.mode] { send(command) } }

    /// Codes for how strong noise cancelling is. 4 (by the surroundings) and 1 (against wind) have no
    /// name here, so they show as plain noise cancelling.
    private static let levels: [(code: UInt8, level: ANCLevel)] = [(0, .adaptive), (2, .max), (3, .moderate)]
    private var hasLevels = false

    override var noiseModes: [NoiseMode] { NoiseMode.allCases }
    override var ancLevels: [ANCLevel] { hasLevels ? Self.levels.map(\.level) : [] }

    override func read(_ command: UInt16, _ p: [UInt8], request: [UInt8]?) {
        guard let first = p.first else { return }
        // 0 is "not here", not an empty battery.
        let battery = first == 0 ? nil : BudsState.Battery(percent: first)
        switch command {
        case Command.left: state.left = battery
        case Command.right: state.right = battery
        case Command.caseLevel:
            state.caseBattery = battery
            if battery != nil { link.driverRead(.caseBattery) }
        case Command.firmware: state.firmware = p.text.components(separatedBy: "_").last
        case Command.mode:
            guard let mode = [0: NoiseMode.off, 1: .anc, 2: .transparency][first] else { return }
            state.mode = mode
            link.driverRead(.noise)
        case Command.level:
            hasLevels = true
            state.level = Self.levels.first { $0.code == first }?.level
        case Command.game:
            state.gameMode = first == 1
            link.driverRead(.lowLatency)
        case Command.wearOff: state.switches[.wearDetection] = first == 0
        default: break
        }
    }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard state.mode != nil else { return false }
        var new = state
        new.mode = mode
        if mode == .anc, level != nil { new.level = level }
        state = new
        send(Command.setMode, [mode == .off ? 0 : mode == .anc ? 1 : 2])
        if mode == .anc, hasLevels, let code = Self.levels.first(where: { $0.level == level })?.code { send(Command.setLevel, [code]) }
        return true
    }

    override func setGameMode(_ on: Bool) {
        guard state.gameMode != nil else { return }
        state.gameMode = on
        send(Command.setGame, [on ? 1 : 0])
    }

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard setting == .wearDetection, state.switches[setting] != nil else { return }
        state.switches[setting] = on
        send(Command.setWearOff, [on ? 0 : 1])
    }

    override func supports(_ feature: DeviceFeature) -> Bool {
        feature == .findBuds ? state.left != nil || state.right != nil : super.supports(feature)
    }

    override func findBuds(_ start: Bool) {
        state.findingBuds = start
        send(Command.find, [start ? 3 : 0])
        scheduleFindStop(start)
    }
}

/// SOUNDPEATS earbuds. The commands are known from the Q3 Pro; the others share its app and chip maker.
final class SoundpeatsDriver: GaiaDriver {
    private enum Command {
        static let left: UInt16 = 0x0306, right: UInt16 = 0x0307, caseLevel: UInt16 = 0x0323, firmware: UInt16 = 0x0309
        static let game: UInt16 = 0x030E, setGame: UInt16 = 0x030F, mode: UInt16 = 0x0310, setMode: UInt16 = 0x0311
        static let ringLeft: UInt16 = 0x033A, ringRight: UInt16 = 0x033B
    }

    override class var names: [String] { ["soundpeats"] }
    override class var usesSerialPort: Bool { true }

    override class var reads: [(command: UInt16, payload: [UInt8])] {
        [Command.firmware, Command.left, Command.right, Command.caseLevel, Command.mode, Command.game].map { ($0, []) }
    }

    override func refresh() { for command in [Command.left, Command.right, Command.caseLevel, Command.mode] { send(command) } }

    override var noiseModes: [NoiseMode] { NoiseMode.allCases }

    override func read(_ command: UInt16, _ p: [UInt8], request: [UInt8]?) {
        guard let first = p.first else { return }
        let battery = first == 0 ? nil : BudsState.Battery(percent: first)
        switch command {
        case Command.left: state.left = battery
        case Command.right: state.right = battery
        case Command.caseLevel:
            state.caseBattery = battery
            if battery != nil { link.driverRead(.caseBattery) }
        case Command.firmware: state.firmware = p.text
        case Command.mode:
            guard let mode = [0: NoiseMode.off, 1: .anc, 2: .transparency][first] else { return }
            state.mode = mode
            link.driverRead(.noise)
        case Command.game:
            state.gameMode = first == 1
            link.driverRead(.lowLatency)
        default: break
        }
    }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard state.mode != nil else { return false }
        state.mode = mode
        send(Command.setMode, [mode == .off ? 0 : mode == .anc ? 1 : 2])
        return true
    }

    override func setGameMode(_ on: Bool) {
        guard state.gameMode != nil else { return }
        state.gameMode = on
        send(Command.setGame, [on ? 1 : 0])
    }

    override func supports(_ feature: DeviceFeature) -> Bool {
        feature == .findBuds ? state.left != nil || state.right != nil : super.supports(feature)
    }

    override func findBuds(_ start: Bool) {
        state.findingBuds = start
        send(Command.ringLeft, [start ? 1 : 0])
        send(Command.ringRight, [start ? 1 : 0])
        scheduleFindStop(start)
    }
}

/// Moondrop Space Travel earbuds. They don't report their battery here, so that comes from macOS.
final class MoondropDriver: GaiaDriver {
    /// The feature in the top seven bits, then the number of the command.
    private enum Command {
        static let eq: UInt16 = 5 << 9 | 2, setEQ: UInt16 = 5 << 9 | 3
        static let mode: UInt16 = 8 << 9 | 3, setMode: UInt16 = 8 << 9 | 4
    }

    override class var names: [String] { ["space travel"] }
    /// The battery comes from macOS.
    override class var singleMeansOnePiece: Bool { false }
    override class var usesSerialPort: Bool { true }
    override class var vendor: UInt16 { 0x001D }
    override class func sort(_ command: UInt16, _ payload: [UInt8]) -> Incoming? { sortNewer(command, payload) }
    override class var reads: [(command: UInt16, payload: [UInt8])] { [(Command.eq, []), (Command.mode, [])] }

    override func opened() {
        super.opened()
        // Buds tell macOS their level a few seconds after they connect.
        for delay in [1.0, 3, 6, 11] { after(delay) { [weak self] in self?.showMacBattery() } }
    }

    override func refresh() {
        showMacBattery()
        if state.mode != nil { send(Command.mode) }
    }

    override var noiseModes: [NoiseMode] { NoiseMode.allCases }
    override var eqPresets: [EQPreset] {
        ["Reference", "Basshead", "Monitor"].enumerated().map { EQPreset(id: .buds(UInt8($0.offset)), name: $0.element) }
    }

    override func read(_ command: UInt16, _ p: [UInt8], request: [UInt8]?) {
        guard let first = p.first else { return }
        switch command {
        case Command.eq: state.eqID = first
        case Command.mode:
            guard let mode = [0: NoiseMode.off, 1: .anc, 2: .transparency][first] else { return }
            state.mode = mode
            link.driverRead(.noise)
        default: break
        }
    }

    override func setEQ(_ id: UInt8) {
        guard state.eqID != nil, id < 3 else { return }
        state.eqID = id
        send(Command.setEQ, [id])
    }

    /// Read as a number from 0 but set as one bit per mode.
    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard state.mode != nil else { return false }
        state.mode = mode
        send(Command.setMode, [mode == .off ? 1 : mode == .anc ? 2 : 4])
        return true
    }
}
