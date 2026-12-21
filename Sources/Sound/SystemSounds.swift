import AppKit
import CoreAudio
import Foundation

/// The Mac's microphone: which one, how sensitive, and who's using it. It's never listened to.
final class InputController: ObservableObject {
    static let shared = InputController()

    @Published private(set) var devices: [SoundDevice] = []
    @Published private(set) var current: SoundDevice?
    let level = SoundLevel(0)
    private(set) var volume: Double { get { level.volume } set { level.volume = newValue } }
    private(set) var muted: Bool { get { level.muted } set { level.muted = newValue } }
    @Published private(set) var hasVolume = false
    @Published private(set) var canMute = false
    /// Earbuds switch to a call mode that sounds worse while their microphone is in use.
    @Published var keepsMacMicrophone: Bool {
        didSet {
            UserDefaults.standard.set(keepsMacMicrophone, forKey: Self.keepKey)
            if keepsMacMicrophone { picked = nil }
            refresh()
        }
    }

    private static let keepKey = "keepMacMicrophone"
    private static let mute = CA.address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput)
    private var system: [PropertyListener] = []
    private var listeners: [PropertyListener] = []
    private var dragging = false
    /// The microphone picked here by hand, which stays even if it's the buds'.
    private var picked: AudioDeviceID?

    private init() { keepsMacMicrophone = UserDefaults.standard.bool(forKey: Self.keepKey) }

    func start() {
        system = [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices].map {
            PropertyListener(CA.system, CA.address($0), on: .main) { [weak self] in self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        let now = CA.uint32(CA.system, kAudioHardwarePropertyDefaultInputDevice)
        let list = SoundDevice.all(current: now, scope: kAudioObjectPropertyScopeInput).shown
        if list != devices { devices = list }
        if let picked, !list.contains(where: { $0.id == picked }) { self.picked = nil }
        let new = list.first { $0.id == now }
        if let new, new.isBluetooth, keepsMacMicrophone, picked != new.id,
           let own = list.first(where: { $0.transport == kAudioDeviceTransportTypeBuiltIn }) {
            SoundDevice.makeDefault(own.id, kAudioHardwarePropertyDefaultInputDevice)
            return  // and back here when macOS has switched
        }
        if new != current {
            current = new
            dragging = false
            listeners = []
            if let id = new?.id {
                let input = kAudioObjectPropertyScopeInput
                listeners = [OutputVolume.main(input), CA.address(kAudioDevicePropertyVolumeScalar, input), CA.address(kAudioDevicePropertyVolumeScalar, input, 1), Self.mute].map {
                    PropertyListener(id, $0, on: .main) { [weak self] in self?.read() }
                }
            }
        }
        read()
    }

    private func read() {
        guard !dragging else { return }
        let level = current.flatMap { OutputVolume.get($0.id, kAudioObjectPropertyScopeInput) }.map(Double.init)
        var address = Self.mute, settable: DarwinBoolean = false
        let mutes = current.map { AudioObjectHasProperty($0.id, &address) && AudioObjectIsPropertySettable($0.id, &address, &settable) == noErr && settable.boolValue } ?? false
        let isMuted = mutes && current.flatMap { CA.uint32($0.id, kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput) } == 1
        if hasVolume != (level != nil) { hasVolume = level != nil }
        if volume != level ?? 1 { volume = level ?? 1 }
        if muted != isMuted { muted = isMuted }
        if canMute != mutes { canMute = mutes }
    }

    func select(_ device: SoundDevice) {
        picked = device.id
        SoundDevice.makeDefault(device.id, kAudioHardwarePropertyDefaultInputDevice)
    }

    func setVolume(_ value: Double) {
        guard let id = current?.id else { return }
        volume = value
        OutputVolume.set(id, Float(value), kAudioObjectPropertyScopeInput)
    }

    func volumeDrag(_ began: Bool) {
        dragging = began
        if !began { read() }
    }

    func toggleMute() {
        guard let id = current?.id, canMute else { return }
        var value: UInt32 = muted ? 0 : 1, address = Self.mute
        AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        read()
    }
}

/// The Mac's alerts: where they play and how loud.
final class AlertController: ObservableObject {
    static let shared = AlertController()

    @Published private(set) var current: SoundDevice?
    let level = SoundLevel()
    private(set) var volume: Double { get { level.volume } set { level.volume = newValue } }
    private var listener: PropertyListener?
    private let queue = DispatchQueue(label: "amplura.alerts", qos: .userInitiated)
    private var waiting: Double?
    private var busy = false

    func start() {
        listener = PropertyListener(CA.system, CA.address(kAudioHardwarePropertyDefaultSystemOutputDevice), on: .main) { [weak self] in self?.refresh() }
        refresh()
    }

    private func refresh() {
        let new = CA.uint32(CA.system, kAudioHardwarePropertyDefaultSystemOutputDevice).flatMap(SoundDevice.init)
        if new != current { current = new }
    }

    /// The level can also be changed in System Settings, which doesn't tell. Looked up when it's shown.
    func readVolume() {
        queue.async { [weak self] in
            guard let text = Self.ask("alert volume of (get volume settings)"), let value = Double(text) else { return }
            DispatchQueue.main.async { if let self, self.waiting == nil, !self.busy { self.volume = value / 100 } }
        }
    }

    func select(_ device: SoundDevice) { SoundDevice.makeDefault(device.id, kAudioHardwarePropertyDefaultSystemOutputDevice) }

    /// Only the latest one counts while the slider moves.
    func setVolume(_ value: Double) {
        volume = value
        waiting = value
        guard !busy else { return }
        busy = true
        sendNext()
    }

    private func sendNext() {
        guard let value = waiting else { busy = false; return }
        waiting = nil
        queue.async { [weak self] in
            let clamped = min(1, max(0, value))
            _ = Self.ask("set volume alert volume \(Int((clamped * 100).rounded()))")
            DispatchQueue.main.async { self?.sendNext() }
        }
    }

    /// macOS has no other public way to the alert volume.
    private static func ask(_ script: String) -> String? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }
}

/// The sample rates a device offers.
enum SampleRate {
    static func choices(_ device: AudioDeviceID) -> [Double] {
        var address = CA.address(kAudioDevicePropertyAvailableNominalSampleRates), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &ranges) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioValueRange>.size
        let common: [Double] = [16000, 24000, 32000, 44100, 48000, 88200, 96000, 176400, 192000]
        return Set(ranges.prefix(count).flatMap { range in
            range.mMinimum == range.mMaximum ? [range.mMinimum] : common.filter { $0 >= range.mMinimum && $0 <= range.mMaximum }
        }).sorted()
    }

    static func set(_ device: AudioDeviceID, _ rate: Double) {
        var address = CA.address(kAudioDevicePropertyNominalSampleRate), value = rate
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float64>.size), &value)
    }

    static func title(_ rate: Double) -> String {
        rate.truncatingRemainder(dividingBy: 1000) == 0 ? "\(Int(rate / 1000)) kHz" : String(format: "%.1f kHz", rate / 1000)
    }
}
