import AudioToolbox
import Combine
import CoreAudio
import Foundation

/// A place this Mac can play to.
struct SoundDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32

    var isBluetooth: Bool { transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE }

    /// The address of a Bluetooth output, by which it can be disconnected.
    var bluetoothAddress: String? { isBluetooth ? BudsAudio.bluetoothAddress(uid: uid) : nil }

    /// Made by software: a driver that hands what's played on it to other apps, such as BlackHole, or
    /// outputs joined in Audio MIDI Setup.
    var isVirtual: Bool { isDriver || transport == kAudioDeviceTransportTypeAggregate || transport == kAudioDeviceTransportTypeAutoAggregate }
    /// Passes the sound on as it is, so its volume is left alone.
    var isDriver: Bool { transport == kAudioDeviceTransportTypeVirtual }
    /// Plugged in, such as a USB device or a screen. Some of these say they have a volume, but it does nothing.
    var isPluggedIn: Bool {
        [kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeThunderbolt,
         kAudioDeviceTransportTypeFireWire, kAudioDeviceTransportTypePCI].contains(transport)
    }

    private var isTV: Bool { name.lowercased().split { !$0.isLetter }.contains("tv") }

    var symbol: String {
        let n = name.lowercased()
        switch transport {
        case _ where isTV: return "tv"
        case kAudioDeviceTransportTypeBuiltIn: return n.contains("headphone") ? "headphones" : "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            if n.contains("airpods max") { return "airpodsmax" }
            if n.contains("airpods pro") { return "airpodspro" }
            if n.contains("airpods") { return "airpods" }
            if n.contains("bud") || n.contains("enco") || n.contains("earbud") { return "earbuds" }
            return n.contains("speaker") || n.contains("boom") ? "hifispeaker.fill" : "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeThunderbolt: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeVirtual: return "app.connected.to.app.below.fill"
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: return "hifispeaker.2.fill"
        case kAudioDeviceTransportTypeUSB: return n.contains("head") ? "headphones" : n.contains("display") ? "display" : "hifispeaker.fill"
        default: return "speaker.wave.2.fill"
        }
    }

    /// Worn on the head, told by the same signs as the icon: what 3D Sound is made for. A Bluetooth device
    /// that says it's a speaker isn't, whatever its name.
    var isHeadphones: Bool {
        guard ["headphones", "earbuds", "airpods", "airpodspro", "airpodsmax"].contains(symbol) else { return false }
        return !isBluetooth || !BudsAudio.isSpeaker(uid: uid)
    }

    var inputSymbol: String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return symbol
        default: return name.lowercased().contains("iphone") ? "iphone" : "mic"
        }
    }

    init?(_ id: AudioDeviceID) {
        guard let uid = CA.uid(id), let name = CA.string(id, kAudioObjectPropertyName) else { return nil }
        self.id = id
        self.uid = uid
        self.name = name
        transport = CA.uint32(id, kAudioDevicePropertyTransportType) ?? 0
    }

    /// For previews and tests.
    init(id: AudioDeviceID, uid: String, name: String, transport: UInt32) {
        self.id = id; self.uid = uid; self.name = name; self.transport = transport
    }

    static let virtualKey = "virtualDevices"
    /// Whether virtual devices are there to choose, which is up to the switch in Settings.
    static var showsVirtual: Bool { UserDefaults.standard.object(forKey: virtualKey) as? Bool ?? true }

    /// Everything that plays or listens, virtual devices last. `hidden` has those that aren't shown.
    static func all(current: AudioDeviceID?, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> (shown: [SoundDevice], hidden: [SoundDevice]) {
        sort(CA.objects(CA.system, kAudioHardwarePropertyDevices).compactMap { id in
            guard !CA.objects(id, kAudioDevicePropertyStreams, scope).isEmpty, let device = SoundDevice(id) else { return nil }
            return id == current || !device.isVirtual || device.canBeChosen(scope) ? device : nil
        }, current: current, showsVirtual: showsVirtual)
    }

    static func sort(_ devices: [SoundDevice], current: AudioDeviceID?, showsVirtual: Bool) -> (shown: [SoundDevice], hidden: [SoundDevice]) {
        let virtual = devices.filter(\.isVirtual)
        return (devices.filter { !$0.isVirtual } + virtual.filter { showsVirtual || $0.id == current }, virtual.filter { !showsVirtual && $0.id != current })
    }

    /// Not those that apps make for themselves, as Amplura does for what it listens to.
    private func canBeChosen(_ scope: AudioObjectPropertyScope) -> Bool {
        !uid.hasPrefix("app.amplura.") && !uid.hasPrefix("CADefaultDeviceAggregate") && CA.uint32(id, kAudioDevicePropertyIsHidden) != 1
            && CA.uint32(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, scope) != 0
    }

    static func makeDefault(_ id: AudioDeviceID, _ role: AudioObjectPropertySelector) {
        var id = id, address = CA.address(role)
        AudioObjectSetPropertyData(CA.system, &address, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    }
}

/// How much louder the booster plays. Each step does more than its name says, so it's clearly
/// audible: 125% plays at 1.5×, 150% at 2×, 175% at 2.5× and 200% at 3×.
enum BoostStrength: Double, CaseIterable, Identifiable {
    case p125 = 1.25, p150 = 1.5, p175 = 1.75, p200 = 2

    var id: Double { rawValue }
    var title: String { "\(Int(rawValue * 100))%" }
    var gain: Double { 1 + (rawValue - 1) * 2 }
}

/// How loud something is. Kept apart from what it belongs to, so moving a slider redraws that slider
/// and its number, and nothing else on the panel.
final class SoundLevel: ObservableObject {
    @Published var volume: Double
    @Published var muted = false
    init(_ volume: Double = 1) { self.volume = volume }

    var heard: Double { muted ? 0 : volume }
    var percent: Int { Int((heard * 100).rounded()) }
}

/// The Mac's sound: where it plays, how loud, and the booster. `Mixer` has the rest.
final class SoundController: ObservableObject {
    static let shared = SoundController()

    @Published private(set) var devices: [SoundDevice] = []
    @Published private(set) var current: SoundDevice?
    /// Virtual ones while they're switched off in Settings. What was sent to one still goes there.
    private(set) var hidden: [SoundDevice] = []
    let level = SoundLevel(0)
    private(set) var volume: Double { get { level.volume } set { level.volume = newValue } }
    private(set) var muted: Bool { get { level.muted } set { level.muted = newValue } }
    @Published private(set) var hasVolume = false
    /// For outputs without a volume of their own, such as many HDMI displays, Amplura does it.
    var isSoftVolume: Bool { current.map { soft($0).volume } ?? false }
    /// The same, for those who wait for it to change.
    @Published private(set) var isSoft = false
    /// The same for outputs that can't be muted.
    var isSoftMute: Bool { current.map { soft($0).mute } ?? false }

    /// What Amplura has to do for an output, asked once rather than at every step of the slider.
    func soft(_ device: SoundDevice) -> (volume: Bool, mute: Bool) {
        if mixer.settings(output: device.uid).softVolume { return (true, true) }
        if let known = softDevices[device.id] { return known }
        let volume = OutputVolume.get(device.id) == nil, soft = (volume: volume, mute: volume || !BudsAudio.canMute(device.id))
        softDevices[device.id] = soft
        return soft
    }
    private var softDevices: [AudioDeviceID: (volume: Bool, mute: Bool)] = [:]

    /// An output's own volume. Nothing if it has none, or if Amplura does it instead.
    func ownVolume(_ device: SoundDevice) -> Float? {
        mixer.settings(output: device.uid).softVolume ? nil : OutputVolume.get(device.id)
    }
    func setOwnVolume(_ device: SoundDevice, _ value: Double) {
        if !mixer.settings(output: device.uid).softVolume { OutputVolume.set(device.id, Float(value)) }
    }

    /// For an output whose own volume does nothing: from now on Amplura does it, or no longer. The slider
    /// stays where it is, and what's muted stays muted.
    func setSoftVolume(_ device: SoundDevice, _ on: Bool) {
        let before = mixer.settings(output: device.uid)
        guard on != before.softVolume else { return }
        let canMute = BudsAudio.canMute(device.id), isMuted = soft(device).mute ? before.muted : BudsAudio.isMuted(device.id) ?? false
        if on {
            let level = ownVolume(device).map(Double.init) ?? before.volume
            mixer.editOutput(device.uid) { $0.softVolume = true; $0.volume = level; $0.muted = isMuted }
            // Its own mute goes off once Amplura's has surely begun.
            if isMuted, canMute { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                if self?.mixer.settings(output: device.uid).softVolume == true { BudsAudio.setMuted(device.id, false) }
            } }
        } else {
            if isMuted, canMute { BudsAudio.setMuted(device.id, true) }
            // Before Amplura's goes, so a device whose own volume does work isn't suddenly loud.
            OutputVolume.set(device.id, Float(before.volume))
            mixer.editOutput(device.uid) { $0.softVolume = false; $0.volume = 1; $0.muted = isMuted && !canMute }
        }
        readVolume()
    }
    /// How it's going with the booster, the effects and each app's volume.
    @Published private(set) var booster = MixEngine.State.off
    @Published var strength: BoostStrength {
        didSet { defaults.set(strength.rawValue, forKey: "boostStrength"); applyBoost() }
    }
    /// Whether the booster is on, for each output by its UID.
    @Published private var boostOnByDevice: [String: Bool]

    private var mixer: Mixer { .shared }
    private let defaults = UserDefaults.standard
    private var listeners: [PropertyListener] = []
    private var observers: Set<AnyCancellable> = []
    /// Set while the slider is held: outputs report a rounded level back, which would tug at the knob.
    private var dragging = false

    var isBoostOn: Bool { current.map { boostOnByDevice[$0.uid] ?? false } ?? false }

    private init() {
        strength = BoostStrength(rawValue: defaults.double(forKey: "boostStrength")) ?? .p150
        boostOnByDevice = defaults.dictionary(forKey: "boostOn") as? [String: Bool] ?? [:]
    }

    func engineChanged(_ state: MixEngine.State) { booster = state }

    func start() {
        // $current and $changes publish before they're set, so look on the next turn.
        SoundOutput.shared.$current.map { _ in () }.merge(with: SoundOutput.shared.$changes.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refresh() }
            .store(in: &observers)
        refresh()
    }

    // MARK: Output

    func select(_ device: SoundDevice) {
        guard device.id != current?.id else { return }
        BudsAudio.setDefaultOutput(device.id)
        // Alerts follow, as they do when you pick an output in Control Center.
        SoundDevice.makeDefault(device.id, kAudioHardwarePropertyDefaultSystemOutputDevice)
    }

    /// Virtual devices were switched on or off in Settings.
    func virtualChanged() {
        let now = SoundDevice.all(current: current?.id)
        hidden = now.hidden
        devices = now.shown
        InputController.shared.refresh()
    }

    private func refresh() {
        softDevices = [:]  // the devices changed: ask them again
        let now = SoundOutput.shared.current?.id
        let (list, rest) = SoundDevice.all(current: now), before = devices
        if rest != hidden { hidden = rest }
        if list != devices { devices = list }
        let new = list.first { $0.id == now }
        if list != before, !before.isEmpty, let better = mixer.preferred(of: list, before: before, now: new) { select(better) }
        let switched = new != current
        if switched {
            current = new
            dragging = false
            watchVolume()
        }
        if !before.isEmpty { for device in list where !before.contains(where: { $0.uid == device.uid }) { mixer.startConfig(.output, device.uid) } }
        readVolume(switched: switched)
        mixer.outputChanged()
    }

    // MARK: Volume

    func setVolume(_ value: Double) {
        guard let current else { return }
        volume = value
        if isSoftVolume {
            mixer.editOutput(current.uid) { $0.volume = value; $0.muted = $0.muted && value == 0 }
            let isMuted = mixer.settings(output: current.uid).muted
            muted = isMuted
            mixer.mutedChanged(isMuted)
            mixer.volumeChanged(value)
            return
        }
        if muted, value > 0 {
            mute(current, false)
            muted = false
            mixer.mutedChanged(false)
        }
        OutputVolume.set(current.id, Float(value))
        mixer.volumeChanged(value)
    }

    func volumeDrag(_ began: Bool) {
        dragging = began
        if !began { readVolume() }
    }

    func toggleMute() {
        setMuted(!muted)
    }

    func setMuted(_ on: Bool) {
        guard let current else { return }
        mute(current, on)
        readVolume()
        mixer.mutedChanged(on)
    }

    func mute(_ device: SoundDevice, _ on: Bool) {
        if soft(device).mute { mixer.editOutput(device.uid) { $0.muted = on } } else { BudsAudio.setMuted(device.id, on) }
    }

    private func watchVolume() {
        listeners = []
        guard let id = current?.id else { return }
        let output = kAudioObjectPropertyScopeOutput
        for address in [OutputVolume.main(output), CA.address(kAudioDevicePropertyVolumeScalar, output, 1), CA.address(kAudioDevicePropertyMute, output)] {
            listeners.append(PropertyListener(id, address, on: .main) { [weak self] in self?.readVolume() })
        }
    }

    func refreshVolume() { readVolume() }

    private func readVolume(switched: Bool = false) {
        guard !dragging else { return }
        let own = current.flatMap(ownVolume).map(Double.init)
        if let current, soft(current).volume != (own == nil) { softDevices[current.id] = nil }
        if isSoft != isSoftVolume { isSoft = isSoftVolume }
        let settings = current.map { mixer.settings(output: $0.uid) }
        let level = own ?? settings?.volume, isMuted = (isSoftMute ? settings?.muted : current.flatMap { BudsAudio.isMuted($0.id) }) ?? false
        if hasVolume != (level != nil) { hasVolume = level != nil }
        if volume != level ?? 1 {
            volume = level ?? 1
            if level != nil { mixer.volumeChanged(volume) }
        }
        if muted != isMuted {
            muted = isMuted
            if !switched { mixer.mutedChanged(isMuted) }
        }
    }

    // MARK: Booster

    func toggleBoost() {
        guard let uid = current?.uid else { return }
        setBoost(!isBoostOn, output: uid)
    }

    func setBoost(_ on: Bool, output uid: String) {
        boostOnByDevice[uid] = on
        defaults.set(boostOnByDevice, forKey: "boostOn")
        applyBoost()
    }

    func isBoostOn(output uid: String) -> Bool { boostOnByDevice[uid] ?? false }

    private func applyBoost() { mixer.replan() }
}

/// An output's volume: the one the volume keys change, or each channel's where there's no such thing.
enum OutputVolume {
    static func main(_ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        CA.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope)
    }

    /// Nothing if it can't be changed: some screens have a volume that's only there to read.
    static func get(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> Float? {
        for var address in [main(scope)] + [kAudioObjectPropertyElementMain, 1].map({ CA.address(kAudioDevicePropertyVolumeScalar, scope, $0) }) {
            var value: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(id, &address), AudioObjectIsPropertySettable(id, &address, &settable) == noErr, settable.boolValue,
               AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr { return value }
        }
        return nil
    }

    /// How far an output is turned down from its loudest, in decibels.
    static func turnedDown(_ id: AudioDeviceID) -> Double {
        let scope = kAudioObjectPropertyScopeOutput
        for element in [kAudioObjectPropertyElementMain, 1] {
            var level = CA.address(kAudioDevicePropertyVolumeDecibels, scope, element), db: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
            var limits = CA.address(kAudioDevicePropertyVolumeRangeDecibels, scope, element), range = AudioValueRange(), rangeSize = UInt32(MemoryLayout<AudioValueRange>.size)
            if AudioObjectHasProperty(id, &level), AudioObjectGetPropertyData(id, &level, 0, nil, &size, &db) == noErr,
               AudioObjectGetPropertyData(id, &limits, 0, nil, &rangeSize, &range) == noErr { return max(0, range.mMaximum - Double(db)) }
        }
        return get(id).map { turnedDown(Double($0)) } ?? 0
    }
    /// The same for a volume from 0 to 1.
    static func turnedDown(_ volume: Double) -> Double { -40 * log10(max(0.01, volume)) }

    static func set(_ id: AudioDeviceID, _ value: Float, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) {
        var value = Float32(min(1, max(0, value)))
        let size = UInt32(MemoryLayout<Float32>.size)
        var address = main(scope), settable: DarwinBoolean = false
        if AudioObjectHasProperty(id, &address), AudioObjectIsPropertySettable(id, &address, &settable) == noErr, settable.boolValue,
           AudioObjectSetPropertyData(id, &address, 0, nil, size, &value) == noErr { return }
        for var address in [kAudioObjectPropertyElementMain, 1, 2].map({ CA.address(kAudioDevicePropertyVolumeScalar, scope, $0) })
        where AudioObjectHasProperty(id, &address) {
            AudioObjectSetPropertyData(id, &address, 0, nil, size, &value)
        }
    }
}
