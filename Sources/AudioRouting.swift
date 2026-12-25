import Combine
import CoreAudio
import Foundation
import IOBluetooth

/// CoreAudio helpers for the buds' output device: is the Mac playing to them, and make them the
/// default output again after they're brought back to this Mac.
enum BudsAudio {
    /// The output device whose UID carries the buds' Bluetooth address (UIDs look like
    /// "AA-BB-CC-DD-EE-FF:output").
    static func outputDevice(forAddress address: String?) -> AudioDeviceID? {
        guard let key = address?.uppercased().replacingOccurrences(of: ":", with: "-") else { return nil }
        _ = devicesListener
        let (cached, generation) = cacheLock.withLock { (cache[key], cacheGeneration) }
        // The notice that devices changed can come after someone asks, so a kept answer is checked too:
        // a device by its UID (an id can be given to another device after Core Audio restarts), and
        // "none" by the number of devices, which grows when the buds come back.
        let count = deviceCount()
        if let cached {
            if let id = cached.id, isBuds(id, key) { return id }
            if cached.id == nil, cached.count == count, Date().timeIntervalSince(cached.at) < 3 { return nil }
        }
        let found = allDevices().first { isBuds($0, key) }
        // Not kept if the devices changed while looking: the answer may already be out of date.
        cacheLock.withLock { if cacheGeneration == generation { cache[key] = (found, Date(), count) } }
        return found
    }

    private static func isBuds(_ id: AudioDeviceID, _ key: String) -> Bool {
        hasOutput(id) && (string(id, kAudioDevicePropertyDeviceUID)?.uppercased().contains(key) ?? false)
    }

    private static func deviceCount() -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr ? size : 0
    }

    /// The buds' checks run every second, so the device found for each address is kept until audio
    /// devices come or go. "None" is only kept for 3 s: a new device's outputs may show up after it.
    private static let cacheLock = NSLock()
    private static var cache: [String: (id: AudioDeviceID?, at: Date, count: UInt32)] = [:]
    private static var cacheGeneration = 0
    private static let devicesListener = PropertyListener(CA.system, CA.address(kAudioHardwarePropertyDevices),
                                                          on: .global(qos: .utility)) {
        cacheLock.withLock { cache = [:]; cacheGeneration += 1 }
    }

    /// Whether a Bluetooth output says it's a speaker, by its device class. Its UID starts with its address.
    /// Kept, as that doesn't change; it's read from what the Mac knows about the device, without a connection.
    static func isSpeaker(uid: String) -> Bool {
        guard let address = bluetoothAddress(uid: uid) else { return false }
        if let known = speakerLock.withLock({ speakers[address] }) { return known }
        let speaker = IOBluetoothDevice(addressString: address)?.isSpeaker ?? false
        speakerLock.withLock { speakers[address] = speaker }
        return speaker
    }

    /// What the Mac calls a Bluetooth output it's paired with, by the address its UID starts with. No
    /// connection is made for it.
    static func pairedName(uid: String) -> String? {
        bluetoothAddress(uid: uid).flatMap(IOBluetoothDevice.init(addressString:))?.name
    }

    /// The Bluetooth address a UID starts with, if it does.
    static func bluetoothAddress(uid: String) -> String? {
        let address = String(uid.prefix(17))
        return address.count == 17 && address.filter { $0 == "-" || $0 == ":" }.count == 5 ? address : nil
    }

    private static let speakerLock = NSLock()
    private static var speakers: [String: Bool] = [:]

    /// Whether anything on this Mac is currently streaming to the device.
    static func isRunning(_ id: AudioDeviceID) -> Bool {
        return Playback.othersArePlaying(on: id)
    }

    @discardableResult
    static func setDefaultOutput(_ id: AudioDeviceID) -> Bool {
        var device = id
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                          UInt32(MemoryLayout<AudioDeviceID>.size), &device) == noErr
    }

    /// The audio device appears a moment after the buds connect, so try for up to ~12 s.
    static func makeDefaultOutput(address: String?, attempt: Int = 0, cancel: (() -> Bool)? = nil, done: @escaping (Bool) -> Void) {
        guard cancel?() != true else { done(false); return }
        if let id = outputDevice(forAddress: address), setDefaultOutput(id) { done(true); return }
        guard attempt < 8 else { done(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard cancel?() != true else { done(false); return }
            makeDefaultOutput(address: address, attempt: attempt + 1, cancel: cancel, done: done)
        }
    }

    // MARK: Default output and mute

    /// The Mac's current default output device (the speakers, once the buds have been released).
    static func defaultOutput() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    private static var muteAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                                mScope: kAudioObjectPropertyScopeOutput,
                                                                mElement: kAudioObjectPropertyElementMain)

    static func isMuted(_ id: AudioDeviceID) -> Bool? {
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &muteAddress, 0, nil, &size, &muted) == noErr else { return nil }
        return muted != 0
    }

    /// Some outputs have a volume but no mute.
    static func canMute(_ id: AudioDeviceID) -> Bool {
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &muteAddress, &settable) == noErr && settable.boolValue
    }

    @discardableResult
    static func setMuted(_ id: AudioDeviceID, _ on: Bool) -> Bool {
        guard canMute(id) else { return false }
        var value: UInt32 = on ? 1 : 0
        return AudioObjectSetPropertyData(id, &muteAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    static func name(of id: AudioDeviceID) -> String? { string(id, kAudioObjectPropertyName) }

    // MARK: Plumbing

    private static func allDevices() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size))
    }

    private static func hasOutput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                 mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

/// Which device this Mac plays to, kept up to date, so the popover can offer the buds when the
/// sound goes somewhere else.
final class SoundOutput: ObservableObject {
    static let shared = SoundOutput()

    struct Device: Equatable {
        let id: AudioDeviceID
        let name: String
    }

    @Published private(set) var current: Device?
    /// Goes up when outputs come or go: the buds' own appears a moment after they connect.
    @Published private(set) var changes = 0

    private init() {
        current = Self.read()
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
                guard let self else { return }
                let new = Self.read()
                if new != self.current { self.current = new }
                if selector == kAudioHardwarePropertyDevices { self.changes += 1 }
            }
        }
    }

    private static func read() -> Device? {
        BudsAudio.defaultOutput().map { Device(id: $0, name: BudsAudio.name(of: $0) ?? "another device") }
    }
}
