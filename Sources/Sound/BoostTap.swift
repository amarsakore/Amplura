import AudioToolbox
import CoreAudio
import Foundation

/// Takes what other apps play on one output device with a Core Audio process tap, and plays it
/// louder on the same device. No audio driver is involved.
///
/// The tap sits in an aggregate device of its own. With the real device in there too, Core Audio
/// lines the tap up with the moment the device plays, which on Bluetooth is ~185 ms later, and then
/// the sound goes through that same delay again. On its own, the tap has the sound right away, and
/// only ~15 ms of buffering is added.
///
/// One is made per start and thrown away at the end: the tap belongs to this process and mutes the
/// original only while it's being read, so if the app quits, hangs or crashes, macOS plays the
/// original again by itself.
final class BoostTap {
    /// What the device was set to, to notice when it changes (buds switching to their call mode).
    struct Format: Equatable {
        var rate: Double
        var streams: [AudioObjectID]
        var channels: UInt32

        init?(of device: AudioDeviceID) {
            guard let rate = CA.sampleRate(device) else { return nil }
            self.rate = rate
            streams = CA.objects(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
            guard let first = streams.first else { return nil }
            channels = CA.format(first, kAudioStreamPropertyVirtualFormat)?.mChannelsPerFrame ?? 0
        }
    }

    let device: AudioDeviceID
    let format: Format
    private let params: UnsafeMutablePointer<Float>
    private let fifo = AudioFIFO()
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var tapProc: AudioDeviceIOProcID?
    private var outProc: AudioDeviceIOProcID?
    private let tapQueue = DispatchQueue(label: "amplura.tap", qos: .userInteractive)
    private let outQueue = DispatchQueue(label: "amplura.out", qos: .userInteractive)

    /// Frames heard and played so far, for the watchdog.
    var progress: (heard: Int, played: Int) { (fifo.written.load(), fifo.played.load()) }

    /// `params` is owned by the caller and must outlive this.
    init(device: AudioDeviceID, params: UnsafeMutablePointer<Float>) throws {
        guard let format = Format(of: device), let uid = CA.uid(device) else {
            throw SoundError(status: kAudioHardwareBadDeviceError, what: "Reading the output")
        }
        self.device = device
        self.format = format
        self.params = params
        BoostDSP.reset(params, sampleRate: format.rate)
        do { try open(uid: uid) } catch { close(); throw error }
    }

    deinit { close() }

    private func open(uid: String) throws {
        // Everything playing on the device except this app.
        let description = CATapDescription(excludingProcesses: CA.ownProcess().map { [$0] } ?? [], deviceUID: uid, stream: 0)
        description.uuid = UUID()
        description.name = "Amplura"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(description, &tap), "Listening to the output")

        // Both sides run at the device's rate. If the tap hasn't caught up with a change yet, the
        // sound would play at the wrong speed; the caller tries again.
        if let rate = CA.format(tap, kAudioTapPropertyFormat)?.mSampleRate, rate != format.rate {
            throw SoundError(status: kAudioDeviceUnsupportedFormatError, what: "Matching the output's format")
        }

        let parts: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Amplura",
            kAudioAggregateDeviceUIDKey: "app.amplura.aggregate.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                               kAudioSubTapDriftCompensationKey: false]],
        ]
        try check(AudioHardwareCreateAggregateDevice(parts as CFDictionary, &aggregate), "Preparing the booster")
        let tapBuffer = Self.setBuffer(aggregate), outBuffer = Self.setBuffer(device)

        let fifo = fifo, params = params, queued = tapBuffer + outBuffer / 2 + 64
        try check(AudioDeviceCreateIOProcIDWithBlock(&tapProc, aggregate, tapQueue) { _, input, _, _, _ in
            fifo.push(input)
        }, "Preparing the booster")
        try check(AudioDeviceCreateIOProcIDWithBlock(&outProc, device, outQueue) { _, _, _, output, _ in
            guard let out = BoostDSP.outputs(output) else { return }
            fifo.pull(into: out, base: queued, params)
        }, "Preparing the output")
        try check(AudioDeviceStart(aggregate, tapProc), "Starting the booster")
        try check(AudioDeviceStart(device, outProc), "Starting the output")
    }

    private func check(_ status: OSStatus, _ what: String) throws {
        if status != noErr { throw SoundError(status: status, what: what) }
    }

    /// Asks for a small buffer, within what the device allows, and returns what it gave.
    private static func setBuffer(_ device: AudioObjectID) -> Int {
        var frames: UInt32 = 128
        var rangeAddress = CA.address(kAudioDevicePropertyBufferFrameSizeRange), range = AudioValueRange()
        var size = UInt32(MemoryLayout<AudioValueRange>.size)
        if AudioObjectGetPropertyData(device, &rangeAddress, 0, nil, &size, &range) == noErr {
            frames = UInt32(min(max(Double(frames), range.mMinimum), range.mMaximum))
        }
        var address = CA.address(kAudioDevicePropertyBufferFrameSize)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &frames)
        return Int(CA.uint32(device, kAudioDevicePropertyBufferFrameSize) ?? frames)
    }

    private func close() {
        // The output first: the original comes back the moment the tap stops being read.
        if let outProc { AudioDeviceStop(device, outProc); AudioDeviceDestroyIOProcID(device, outProc) }
        if let tapProc { AudioDeviceStop(aggregate, tapProc); AudioDeviceDestroyIOProcID(aggregate, tapProc) }
        outProc = nil
        tapProc = nil
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        aggregate = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
        // The blocks run on these queues and use `params`: make sure the last ones are done.
        outQueue.sync {}
        tapQueue.sync {}
    }
}
