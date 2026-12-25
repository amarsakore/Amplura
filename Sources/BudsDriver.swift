import Foundation
import IOBluetooth

/// The brands the app can talk to. A new brand is a BudsDriver subclass added to this list; any
/// other earbuds get BasicDriver.
enum BudsDrivers {
    /// `--basic` on the command line leaves them all out, to try BasicDriver on any buds.
    static let all: [BudsDriver.Type] = CommandLine.arguments.contains("--basic") ? [] : [
        AppleDriver.self,
        EarFunDriver.self,  // before OPPO: they share a service
        OppoDriver.self,
        SamsungDriver.self, SonyDriver.self, SoundcoreDriver.self, HuaweiDriver.self, NothingDriver.self, XiaomiDriver.self,
        BoseDriver.self, SennheiserDriver.self, Momentum3Driver.self, JabraDriver.self, JBLDriver.self, BoatDriver.self,
        SoundpeatsDriver.self, MoondropDriver.self, OneMoreDriver.self, UgreenDriver.self, BaseusDriver.self,
    ]

    /// The driver for a Bluetooth device, or nil if it isn't earbuds or headphones. A driver whose
    /// control service the device advertises wins over one that only knows the name.
    static func type(for device: IOBluetoothDevice) -> BudsDriver.Type? {
        if let type = all.first(where: { $0.hasControlService(device) }) { return type }
        // Phones and speakers have the brand in their name too.
        let major = Int(device.deviceClassMajor)
        guard major != kBluetoothDeviceClassMajorPhone, major != kBluetoothDeviceClassMajorComputer,
              !device.isSpeaker else { return nil }
        return all.first { $0.recognises(device) } ?? (BasicDriver.recognises(device) ? BasicDriver.self : nil)
    }

    static func hasControlService(_ device: IOBluetoothDevice) -> Bool {
        all.contains { $0.hasControlService(device) }
    }
}

/// A reading the app acts on each time it arrives, even when nothing changed.
enum BudsReading {
    /// The buds said which model they are.
    case model
    case noise, lowLatency, customEQs
    /// The case's level; only sent when the buds can see the case.
    case caseBattery
}

/// The Bluetooth link a driver talks over, and where it reports what it learns. BudsController is
/// the real one.
protocol BudsLink: AnyObject {
    var isConnected: Bool { get }
    /// The buds' Bluetooth name.
    var deviceName: String { get }
    /// Key for settings kept per pair of buds.
    var deviceAddress: String? { get }
    /// The battery levels macOS has for the buds, while they're connected.
    var macBattery: BatteryLevels? { get }
    /// A setting of the buds that macOS itself keeps and changes, for AirPods.
    func macValue(_ key: String) -> Int?
    func macText(_ key: String) -> String?
    func setMacValue(_ value: Int, for key: String)
    /// UUIDs of the buds' RFCOMM services, as 32 hex digits each.
    var serviceIDs: [String] { get }

    func write(_ bytes: [UInt8])
    /// Reconnects if the buds stay silent for the next few seconds. Call it after sending something
    /// they always answer.
    func expectReply()
    /// Adds a line to the developer log.
    func note(_ text: String)

    /// The driver's state changed.
    func driverChanged()
    func driverRead(_ reading: BudsReading)
}

/// Speaks one brand's protocol to one pair of buds. BudsController makes one per pair, keeps it
/// while the link comes and goes, and passes it every byte the buds send; the driver keeps `state`
/// up to date. Connecting, switching devices, saved EQs and remembered settings are the
/// controller's work, the same for every brand.
///
/// A subclass overrides what its buds can do. Anything it leaves alone does nothing and has no
/// control in the app. Everything runs on the main thread.
class BudsDriver {
    unowned let link: BudsLink

    /// Set it freely: only real changes reach the app.
    var state = BudsState() {
        didSet {
            guard state != oldValue else { return }
            if state.left != nil || state.right != nil {
                isOnePiece = false
            } else if state.single != nil {
                isOnePiece = Self.singleMeansOnePiece
            }
            link.driverChanged()
        }
    }

    required init(link: BudsLink) { self.link = link }

    // MARK: Finding the buds

    /// Whether these are this brand's buds, by service or by name.
    class func recognises(_ device: IOBluetoothDevice) -> Bool { hasControlService(device) }
    /// Whether the device advertises this brand's control service.
    class func hasControlService(_ device: IOBluetoothDevice) -> Bool { false }
    /// RFCOMM channels the device advertises for control, best first.
    class func controlChannels(on device: IOBluetoothDevice) -> [BluetoothRFCOMMChannelID] { [] }
    /// Channels to try when it advertises none.
    class var fallbackChannels: [BluetoothRFCOMMChannelID] { [] }
    /// Whether the buds are only of use with a control channel. If not, they count as connected
    /// while macOS has them, with or without one.
    class var needsChannel: Bool { true }
    /// The Bluetooth LE service to use instead of an RFCOMM channel, on buds that take commands there.
    class var lowEnergy: LowEnergyService? { nil }
    /// Whether these buds get BasicDriver when their own channel doesn't open or answer, until they
    /// connect again.
    class func basicsIfSilent(_ device: IOBluetoothDevice) -> Bool { false }
    /// Whether the buds say which other devices they're connected to.
    class var tellsHosts: Bool { false }
    /// Whether these buds disconnect one of those devices when asked.
    var canDisconnectHosts: Bool { false }
    func disconnectHost(_ host: BudsState.Host) {}

    // MARK: The link

    /// The buds are connected, and the channel is open if there is one: identify the buds and read their settings.
    func linkOpened() {}
    /// The channel is gone: drop anything that was waiting for an answer.
    func linkClosed() {}
    func received(_ bytes: [UInt8]) {}
    /// Reads what can change without the buds saying so. Called every 30 s and after the Mac wakes.
    func refresh() {}

    // MARK: What these buds have

    /// The model's name, when the driver knows the model.
    var modelName: String? { nil }
    var noiseModes: [NoiseMode] { [] }
    var ancLevels: [ANCLevel] { [] }
    /// Presets built into the buds.
    var eqPresets: [EQPreset] { [] }
    /// Whether this is one piece, such as over-ear headphones or a neckband, rather than two buds.
    /// The app's icons and wording follow it. Two battery levels settle it, then the Bluetooth
    /// name, the model's, or a single level, which is remembered after they disconnect.
    final var isHeadphones: Bool {
        state.left == nil && state.right == nil
            && (HeadphoneNames.say(link.deviceName) ?? modelName.flatMap(HeadphoneNames.say) ?? isOnePiece)
    }
    private var isOnePiece = false
    /// Whether a single battery level means that. Not when it's the one macOS has, since many
    /// earbuds give macOS one level for both buds.
    class var singleMeansOnePiece: Bool { true }
    var supportsFitTest: Bool { false }
    /// The levels bass boost has.
    var bassRange: ClosedRange<Int> { -5...5 }
    /// The modes touch & hold can switch between on these buds, once they've said which it uses.
    var holdModeChoices: [HoldMode] { [] }
    /// The fewest modes touch & hold can switch between.
    var holdModeMinimum: Int { 1 }

    /// Whether to show a setting: the buds must have answered for it, so a control never appears
    /// for something the model can't do.
    func supports(_ feature: DeviceFeature) -> Bool {
        switch feature {
        case .noiseControl: state.mode != nil && !noiseModes.isEmpty
        case .equalizer: state.eqID != nil && !(eqPresets.isEmpty && state.customEQs.isEmpty)
        case .customEQ: !state.customEQs.isEmpty
        case .lowLatency: state.gameMode != nil
        case .gestures: !state.gestures.isEmpty
        case .findBuds: false  // nothing to read back, so a driver has to say so itself
        }
    }

    /// The actions to offer for a gesture, including the one it has now.
    func gestureActions(for gesture: Gesture, current: GestureAction?) -> [GestureAction] { [] }
    func callActions(for gesture: CallGesture, current: CallAction?) -> [CallAction] { [] }

    // MARK: Changing settings

    /// Each of these updates `state` straight away and corrects it if the buds disagree.
    /// `level` is one of `ancLevels`, or nil. Returns false when the buds don't have the mode.
    func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool { false }
    func setGameMode(_ on: Bool) {}
    func setGoldenSound(_ on: Bool) {}
    func setSwitch(_ setting: BudsSwitch, _ on: Bool) {}
    func setPromptVolume(_ level: Int) {}
    /// At least `holdModeMinimum` of `holdModeChoices`.
    func setHoldModes(_ modes: Set<HoldMode>) {}
    func setBassLevel(_ level: Int) {}
    func setEQ(_ id: UInt8) {}
    /// Loads band gains, and a new name if there is one, into the custom EQ and switches to it.
    func setCustomEQ(name: String?, gains: [Int]) {}
    func setGesture(_ action: GestureAction, for gesture: Gesture, side: EarSide) {}
    func setSlide(_ action: SlideAction, side: EarSide) {}
    func setCallGesture(_ action: CallAction, for gesture: CallGesture, side: EarSide) {}
    /// Whether taps and holds can be turned off. If so, these do it, and put back what they were.
    var canStopGestures: Bool { true }
    func pauseGestures() {}
    func resumeGestures() {}
    func startFitTest() {}
    func stopFitTest() {}
    func findBuds(_ start: Bool) {}

    // MARK: -

    /// The buds left this Mac, so their levels are no longer live.
    final func forgetBatteries() {
        var new = state
        new.left = nil; new.right = nil; new.single = nil; new.caseBattery = nil
        state = new
    }
}

/// Telling headphones from earbuds by their Bluetooth name.
enum HeadphoneNames {
    private static let earbuds = ["buds", "earphone", "true wireless", "momentum tw", "tws", "airdopes", "airpods", "ear (", "accentum open"]
    private static let headphones = [
        "headphone", "headset", "over-ear", "on-ear", "freebuds studio", "wh-",  // Sony WH
        "quietcomfort 35", "quietcomfort 45", "qc35", "qc45", "bose 700", "nc 700", "ultra 2 hp", "evolve", "elite 45h", "elite 85h",
        "momentum 3", "momentum 4", "accentum", "hdb 630", "space one", "space q45", "soundcore life q",
        "beats solo", "beats studio", "sonoflow", "hitune max", "bowie d", "rockerz", "tour one", "ult wear",
        "jbl tune 5", "jbl tune 6", "jbl tune 7", "jbl tune5", "jbl tune6", "jbl tune7", "jbl live 4", "jbl live 5", "jbl live 6", "jbl live 7",
    ]

    /// nil when the name doesn't say.
    static func say(_ name: String) -> Bool? {
        let name = name.lowercased()
        if name.contains("freebuds studio") || name.contains("airpods max") { return true }
        if earbuds.contains(where: name.contains) { return false }
        return headphones.contains(where: name.contains) ? true : nil
    }
}

extension IOBluetoothDevice {
    /// Speakers, car stereos and the like, by their Bluetooth device class.
    var isSpeaker: Bool {
        Int(deviceClassMajor) == kBluetoothDeviceClassMajorAudio
            && [kBluetoothDeviceClassMinorAudioLoudspeaker, kBluetoothDeviceClassMinorAudioPortable,
                kBluetoothDeviceClassMinorAudioCar, kBluetoothDeviceClassMinorAudioSetTopBox,
                kBluetoothDeviceClassMinorAudioHiFi].contains(Int(deviceClassMinor))
    }
}

extension Timer {
    /// A timer in the common run-loop modes, so it also fires while a menu or the popover is open.
    /// It may fire up to a tenth of its interval late, so the system can wake for several at once.
    static func common(_ interval: TimeInterval, repeats: Bool, _ block: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in block() }
        timer.tolerance = interval / 10
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

/// Bytes as the developer log shows them.
func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}
