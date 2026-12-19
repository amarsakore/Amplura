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

    var symbol: String {
        let n = name.lowercased()
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return n.contains("headphone") ? "headphones" : "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            if n.contains("airpods max") { return "airpodsmax" }
            if n.contains("airpods pro") { return "airpodspro" }
            if n.contains("airpods") { return "airpods" }
            if n.contains("bud") || n.contains("enco") || n.contains("earbud") { return "earbuds" }
            return n.contains("speaker") || n.contains("boom") ? "hifispeaker.fill" : "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeThunderbolt: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplay.audio"
        case kAudioDeviceTransportTypeUSB: return n.contains("head") ? "headphones" : n.contains("display") ? "display" : "hifispeaker.fill"
        default: return "speaker.wave.2.fill"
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

    /// Everything to choose from. Aggregates and loopback drivers (meeting apps add those) are left
    /// out, unless one of them is what's playing now.
    static func all(current: AudioDeviceID?) -> [SoundDevice] {
        CA.objects(CA.system, kAudioHardwarePropertyDevices).compactMap { id in
            guard !CA.objects(id, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).isEmpty,
                  let device = SoundDevice(id) else { return nil }
            let made = [kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeVirtual].contains(device.transport)
            return made && id != current ? nil : device
        }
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

/// The Mac's sound: where it plays, how loud, and the booster.
final class SoundController: ObservableObject {
    static let shared = SoundController()

    @Published private(set) var devices: [SoundDevice] = []
    @Published private(set) var current: SoundDevice?
    @Published private(set) var volume: Double = 0
    /// False for outputs that keep their own volume, such as many HDMI displays.
    @Published private(set) var hasVolume = false
    @Published private(set) var muted = false
    @Published private(set) var booster = Booster.State.off
    @Published var strength: BoostStrength {
        didSet { defaults.set(strength.rawValue, forKey: "boostStrength"); applyBoost() }
    }
    /// Whether the booster is on, for each output by its UID.
    @Published private var boostOnByDevice: [String: Bool]

    /// What the booster does, for the packet log in developer mode. Not on the main thread.
    var log: ((String) -> Void)? { didSet { engine.log = log } }

    private let engine = Booster()
    private let defaults = UserDefaults.standard
    private var listeners: [PropertyListener] = []
    private var observers: Set<AnyCancellable> = []
    /// Set while the slider is held: outputs report a rounded level back, which would tug at the knob.
    private var dragging = false

    var isBoostOn: Bool { current.map { boostOnByDevice[$0.uid] ?? false } ?? false }

    private init() {
        strength = BoostStrength(rawValue: defaults.double(forKey: "boostStrength")) ?? .p150
        boostOnByDevice = defaults.dictionary(forKey: "boostOn") as? [String: Bool] ?? [:]
        engine.onState = { [weak self] in self?.booster = $0 }
    }

    func start() {
        // $current and $changes publish before they're set, so look on the next turn.
        SoundOutput.shared.$current.map { _ in () }.merge(with: SoundOutput.shared.$changes.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refresh() }
            .store(in: &observers)
        refresh()
    }

    func shutdown() { engine.shutdown() }

    // MARK: Output

    func select(_ device: SoundDevice) {
        guard device.id != current?.id else { return }
        BudsAudio.setDefaultOutput(device.id)
        // Alerts follow, as they do when you pick an output in Control Center.
        var id = device.id, address = CA.address(kAudioHardwarePropertyDefaultSystemOutputDevice)
        AudioObjectSetPropertyData(CA.system, &address, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    }

    private func refresh() {
        let now = SoundOutput.shared.current?.id
        let list = SoundDevice.all(current: now)
        if list != devices { devices = list }
        let new = list.first { $0.id == now }
        if new != current {
            current = new
            dragging = false
            watchVolume()
        }
        readVolume()
        applyBoost()
    }

    // MARK: Volume

    func setVolume(_ value: Double) {
        guard let id = current?.id else { return }
        volume = value
        if muted, value > 0 { BudsAudio.setMuted(id, false) }
        OutputVolume.set(id, Float(value))
    }

    func volumeDrag(_ began: Bool) {
        dragging = began
        if !began { readVolume() }
    }

    func toggleMute() {
        guard let id = current?.id else { return }
        BudsAudio.setMuted(id, !muted)
        readVolume()
    }

    private func watchVolume() {
        listeners = []
        guard let id = current?.id else { return }
        let output = kAudioObjectPropertyScopeOutput
        for address in [OutputVolume.main, CA.address(kAudioDevicePropertyVolumeScalar, output, 1), CA.address(kAudioDevicePropertyMute, output)] {
            listeners.append(PropertyListener(id, address, on: .main) { [weak self] in self?.readVolume() })
        }
    }

    private func readVolume() {
        guard !dragging else { return }
        let level = current.flatMap { OutputVolume.get($0.id) }.map(Double.init)
        let isMuted = current.flatMap { BudsAudio.isMuted($0.id) } ?? false
        if hasVolume != (level != nil) { hasVolume = level != nil }
        if volume != level ?? 1 { volume = level ?? 1 }
        if muted != isMuted { muted = isMuted }
    }

    // MARK: Booster

    func toggleBoost() {
        guard let uid = current?.uid else { return }
        boostOnByDevice[uid] = !isBoostOn
        defaults.set(boostOnByDevice, forKey: "boostOn")
        applyBoost()
    }

    /// After a visit to System Settings, for instance.
    func recheckBoost() { engine.recheck() }

    private func applyBoost() {
        engine.configure(device: current?.id, gain: isBoostOn ? strength.gain : 1)
    }
}

/// An output's volume: the one the volume keys change, or each channel's where there's no such thing.
enum OutputVolume {
    static let main = CA.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)

    private static func channel(_ element: UInt32) -> AudioObjectPropertyAddress {
        CA.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, element)
    }

    static func get(_ id: AudioDeviceID) -> Float? {
        for var address in [main, channel(kAudioObjectPropertyElementMain), channel(1)] {
            var value: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectHasProperty(id, &address), AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr { return value }
        }
        return nil
    }

    static func set(_ id: AudioDeviceID, _ value: Float) {
        var value = Float32(min(1, max(0, value)))
        let size = UInt32(MemoryLayout<Float32>.size)
        var address = main, settable: DarwinBoolean = false
        if AudioObjectHasProperty(id, &address), AudioObjectIsPropertySettable(id, &address, &settable) == noErr, settable.boolValue,
           AudioObjectSetPropertyData(id, &address, 0, nil, size, &value) == noErr { return }
        for var address in [kAudioObjectPropertyElementMain, 1, 2].map(channel) where AudioObjectHasProperty(id, &address) {
            AudioObjectSetPropertyData(id, &address, 0, nil, size, &value)
        }
    }
}
