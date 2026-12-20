import AudioToolbox
import CoreAudio
import Foundation

/// A Core Audio call that failed, with its code as the four letters Apple documents.
struct SoundError: LocalizedError {
    let status: OSStatus
    let what: String

    var errorDescription: String? {
        let code = UInt32(bitPattern: status)
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        let text = bytes.allSatisfy { $0 >= 32 && $0 < 127 } ? String(decoding: bytes, as: UTF8.self) : "\(status)"
        return "\(what) failed (\(text))"
    }
}

/// Reading and setting Core Audio properties.
enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = address(selector, scope), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector), value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func objects(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = address(selector, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func uid(_ id: AudioObjectID) -> String? { string(id, kAudioDevicePropertyDeviceUID) }

    static func sampleRate(_ id: AudioObjectID) -> Double? {
        var address = address(kAudioDevicePropertyNominalSampleRate), value: Float64 = 0, size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func format(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> AudioStreamBasicDescription? {
        var address = address(selector), value = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    /// Core Audio's own object for this app, to leave it out when asking what's playing.
    /// Asked each time what's playing changes, so it's looked up once. Core Audio's objects are made
    /// anew when its service restarts, and so is this one then.
    static func ownProcess() -> AudioObjectID? {
        _ = restartListener
        if let known = ownLock.withLock({ own }) { return known }
        var address = address(kAudioHardwarePropertyTranslatePIDToProcessObject), pid = getpid()
        var id = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &id)
        guard status == noErr, id != kAudioObjectUnknown else { return nil }  // not known yet: asked again next time
        ownLock.withLock { own = id }
        return id
    }

    private static let ownLock = NSLock()
    private static var own: AudioObjectID?
    private static let restartListener = PropertyListener(system, address(kAudioHardwarePropertyServiceRestarted),
                                                          on: .global(qos: .utility)) { ownLock.withLock { own = nil } }
}

/// Calls back on `queue` while it's kept. A C callback rather than Core Audio's block version: Swift
/// wraps a closure anew each time it's passed, so a block added that way is never found again to remove.
final class PropertyListener {
    private final class Box {
        let queue: DispatchQueue
        let handler: () -> Void
        private let lock = NSLock()
        private var live = true

        init(queue: DispatchQueue, handler: @escaping () -> Void) { self.queue = queue; self.handler = handler }
        func end() { lock.withLock { live = false } }
        var isLive: Bool { lock.withLock { live } }
    }

    private let id: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let box: Unmanaged<Box>

    private static let proc: AudioObjectPropertyListenerProc = { _, _, _, data in
        guard let data else { return noErr }
        let box = Unmanaged<Box>.fromOpaque(data).takeUnretainedValue()
        box.queue.async { if box.isLive { box.handler() } }
        return noErr
    }

    init(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress, on queue: DispatchQueue, _ handler: @escaping () -> Void) {
        self.id = id
        self.address = address
        box = .passRetained(Box(queue: queue, handler: handler))
        AudioObjectAddPropertyListener(id, &self.address, Self.proc, box.toOpaque())
    }

    deinit {
        AudioObjectRemovePropertyListener(id, &address, Self.proc, box.toOpaque())
        box.takeUnretainedValue().end()
        // A call may already be on its way on Core Audio's thread.
        let box = box
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { box.release() }
    }
}

/// Whether other apps are playing. Amplura plays what it changed to the device itself, so asking the
/// device ("is anything running?") would always say yes while it does.
enum Playback {
    /// Siri's listener. It counts as playing on the speakers for as long as anyone else uses them,
    /// Amplura included, so going by it the two would keep each other awake.
    static let followers: Set<String> = ["com.apple.CoreSpeech"]

    /// Apps whose sound Amplura plays in their place, and the outputs it's playing them on.
    struct Routed {
        var processes: Set<AudioObjectID> = []
        var devices: Set<AudioDeviceID> = []
    }
    private static let lock = NSLock()
    private static var current = Routed()
    static var routed: Routed {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    static func othersArePlaying(on device: AudioDeviceID) -> Bool {
        let me = CA.ownProcess(), routed = routed
        if routed.devices.contains(device) { return true }
        return CA.objects(CA.system, kAudioHardwarePropertyProcessObjectList).contains { process in
            guard process != me, !routed.processes.contains(process), CA.uint32(process, kAudioProcessPropertyIsRunningOutput) == 1 else { return false }
            return CA.objects(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput).contains(device)
                && !followers.contains(CA.string(process, kAudioProcessPropertyBundleID) ?? "")
        }
    }
}
