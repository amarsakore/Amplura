import AudioToolbox
import CoreAudio
import Foundation

/// What an output was set to, to notice when it changes (buds switching to their call mode).
struct OutputFormat: Equatable {
    var rate: Double
    var streams: [AudioObjectID]
    var channels: UInt32

    init?(of device: AudioDeviceID) {
        guard let rate = CA.sampleRate(device), rate > 0 else { return nil }
        self.rate = rate
        streams = CA.objects(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
        guard let first = streams.first else { return nil }
        channels = CA.format(first, kAudioStreamPropertyVirtualFormat)?.mChannelsPerFrame ?? 0
    }
}

private func attempt(_ status: OSStatus, _ what: String) throws {
    if status != noErr { throw SoundError(status: status, what: what) }
}

/// Asks for a small buffer, within what the device allows, and returns what it gave.
private func smallBuffer(_ device: AudioObjectID) -> Int {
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

/// Listens to what apps play with a Core Audio process tap, shapes it and puts it in a ring for the
/// outputs. No audio driver is involved.
///
/// The tap sits in an aggregate device of its own. With a real device in there too, Core Audio lines
/// the tap up with the moment that device plays, which on Bluetooth is ~185 ms later, and then the
/// sound goes through that same delay again. On its own, the tap has the sound right away.
///
/// It belongs to this process and mutes the original only while it's being read, so if the app quits,
/// hangs or crashes, macOS plays the original again by itself. It waits for the first sound without
/// using the processor, so it can be ready before an app starts to play.
final class TapInput {
    enum Scope: Equatable {
        /// Everything these apps play, wherever they play it.
        case apps([AudioObjectID])
        /// Everything on one output, except what these apps play.
        case output(uid: String, except: [AudioObjectID])
        /// Everything anywhere, except what these apps play.
        case all(except: [AudioObjectID])
    }

    let ring: Ring
    let chain: Chain
    /// The size of the rounds the sound comes in.
    let round: Int
    private let queue: DispatchQueue
    private let core: Core
    private var description: CATapDescription
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private(set) var scope: Scope
    private(set) var mutes: Bool
    private var formatListener: PropertyListener?
    private var current: ChainValues

    /// What the audio thread works with. Core Audio holds on to it for as long as it may call.
    private final class Core {
        let ring: Ring, chain: Chain, buffer = StereoBuffer()
        var units: [UnitHost]
        private var heard = false
        private let onFirst: () -> Void

        init(ring: Ring, chain: Chain, units: [UnitHost], onFirst: @escaping () -> Void) {
            self.ring = ring; self.chain = chain; self.units = units; self.onFirst = onFirst
        }

        func hear(_ input: UnsafePointer<AudioBufferList>) {
            let frames = ChannelLayout.read(input, into: buffer.stereo, limit: StereoBuffer.capacity)
            guard frames > 0 else { return }
            for unit in units { unit.process(buffer.stereo, frames: frames) }
            chain.process(buffer.stereo, frames: frames)
            ring.push(buffer.stereo, frames: frames)
            if !heard { heard = true; onFirst() }
        }
    }

    /// `onFirst` is called once, on an audio thread, when the first sound comes in, and `onFormat` on
    /// `control` when the sound comes at another rate than it did.
    init(_ scope: Scope, mutes: Bool, values: ChainValues, units: [UnitHost], control: DispatchQueue,
         onFirst: @escaping () -> Void, onFormat: @escaping () -> Void) throws {
        self.scope = scope
        self.mutes = mutes
        switch scope {
        case .apps(let apps): description = CATapDescription(stereoMixdownOfProcesses: apps)
        case .output(let uid, let except): description = CATapDescription(excludingProcesses: except, deviceUID: uid, stream: 0)
        case .all(let except): description = CATapDescription(stereoGlobalTapButExcludeProcesses: except)
        }
        description.uuid = UUID()
        description.name = "Amplura"
        description.isPrivate = true
        description.muteBehavior = mutes ? .mutedWhenTapped : .unmuted
        queue = DispatchQueue(label: "amplura.tap", qos: .userInteractive)

        var tap = AudioObjectID(kAudioObjectUnknown), aggregate = AudioObjectID(kAudioObjectUnknown)
        try attempt(AudioHardwareCreateProcessTap(description, &tap), "Listening to the sound")
        guard let rate = CA.format(tap, kAudioTapPropertyFormat)?.mSampleRate, rate > 0 else {
            AudioHardwareDestroyProcessTap(tap)
            throw SoundError(status: kAudioDeviceUnsupportedFormatError, what: "Reading the sound's format")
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
        let made = AudioHardwareCreateAggregateDevice(parts as CFDictionary, &aggregate)
        if made != noErr {
            AudioHardwareDestroyProcessTap(tap)
            throw SoundError(status: made, what: "Preparing to listen")
        }
        self.tap = tap
        self.aggregate = aggregate
        round = smallBuffer(aggregate)
        ring = Ring(rate: rate)
        chain = Chain(rate: rate, values: values)
        current = values
        units.forEach { $0.prepare(rate: rate) }
        let core = Core(ring: ring, chain: chain, units: units, onFirst: onFirst)
        self.core = core
        do {
            try attempt(AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, queue) { _, input, _, _, _ in core.hear(input) },
                        "Preparing to listen")
            try attempt(AudioDeviceStart(aggregate, proc), "Starting to listen")
        } catch { close(); throw error }
        formatListener = PropertyListener(tap, CA.address(kAudioTapPropertyFormat), on: control) {
            if CA.format(tap, kAudioTapPropertyFormat)?.mSampleRate != rate { onFormat() }
        }
    }

    deinit { close() }

    /// Frames heard so far, for the watchdog.
    var heard: Int { ring.written.load() }
    var isWaiting: Bool { heard == 0 }

    func set(_ values: ChainValues) {
        guard values != current else { return }  // the engine sends them on every check
        current = values
        let old = chain.change(to: values) { queue.sync(execute: $0) }
        _ = old  // freed here, not on the audio thread
    }

    func set(units new: [UnitHost]) {
        let old = core.units
        guard !new.elementsEqual(old, by: ===) else { return }
        for unit in new where !old.contains(where: { $0 === unit }) { unit.prepare(rate: ring.rate) }
        queue.sync { core.units = new }
    }

    /// Takes other apps in or leaves them out while it runs. Core Audio follows after ~30 ms.
    @discardableResult
    func change(scope new: Scope, mutes muting: Bool) -> Bool {
        guard new != scope || muting != mutes else { return true }
        switch (scope, new) {
        case (.apps, .apps(let apps)): description.processes = apps
        case (.output(let old, _), .output(let uid, let except)) where old == uid: description.processes = except
        case (.all, .all(let except)): description.processes = except
        default: return false
        }
        description.muteBehavior = muting ? .mutedWhenTapped : .unmuted
        var address = CA.address(kAudioTapPropertyDescription), reference = Unmanaged.passUnretained(description)
        guard AudioObjectSetPropertyData(tap, &address, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), &reference) == noErr else { return false }
        scope = new
        mutes = muting
        return true
    }

    private func close() {
        formatListener = nil
        if let proc { AudioDeviceStop(aggregate, proc); AudioDeviceDestroyIOProcID(aggregate, proc) }
        proc = nil
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        aggregate = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
        queue.sync {}  // the last round is done with the memory
    }
}

/// Plays everything that goes to one output, mixed. The Mac's own output has the effects for
/// everything on it here, and can pass the result on to the other outputs of a group. The volume of
/// an output that has none of its own is at the very end.
final class OutputBus {
    let device: AudioDeviceID
    let format: OutputFormat
    let chain: Chain
    /// The size of the rounds it plays in.
    let round: Int
    private let queue = DispatchQueue(label: "amplura.out", qos: .userInteractive)
    private var current: ChainValues
    private let core: Core
    private var proc: AudioDeviceIOProcID?
    /// Seconds each source waits here for a slower output.
    private var waits: [String: Double] = [:]

    private typealias Reading = (id: String, reader: RingReader, gate: Gate)

    private final class Core {
        let chain: Chain, buffer = StereoBuffer(), rounds = SharedCount()
        var readers: [Reading] = []
        var units: [UnitHost]
        var tee: (ring: Ring, own: RingReader)?
        /// The volume at the end, and where it is on its way there.
        var volume: Float
        private var level: Float
        private let k: Float

        init(chain: Chain, units: [UnitHost], volume: Float, rate: Double) {
            self.chain = chain; self.units = units; self.volume = volume
            level = volume
            k = 1 - expf(-1 / (0.014 * Float(rate)))
        }

        func play(_ output: UnsafeMutablePointer<AudioBufferList>) {
            let frames = min(ChannelLayout.prepare(output), StereoBuffer.capacity), s = buffer.stereo
            guard frames > 0 else { return }
            s.clear(frames)
            for r in readers { r.gate.mix(r.reader, into: s, frames: frames) }
            for unit in units { unit.process(s, frames: frames) }
            chain.process(s, frames: frames)
            if let tee {
                tee.ring.push(s, frames: frames)
                s.clear(frames)
                tee.own.mix(into: s, frames: frames)
            }
            if level != 1 || volume != 1 {
                for i in 0..<frames { level += (volume - level) * k; s.l[i] *= level; s.r[i] *= level }
                if abs(level - volume) < 1e-5 { level = volume }
            }
            ChannelLayout.write(s, frames: frames, to: output)
            rounds.store(rounds.load() + 1)
        }
    }

    init(device: AudioDeviceID, values: ChainValues, units: [UnitHost], volume: Float) throws {
        guard let format = OutputFormat(of: device) else {
            throw SoundError(status: kAudioHardwareBadDeviceError, what: "Reading the output")
        }
        self.device = device
        self.format = format
        chain = Chain(rate: format.rate, values: values)
        current = values
        round = smallBuffer(device)
        units.forEach { $0.prepare(rate: format.rate) }
        let core = Core(chain: chain, units: units, volume: volume, rate: format.rate)
        self.core = core
        do {
            try attempt(AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, _, _, output, _ in core.play(output) },
                        "Preparing the output")
            try attempt(AudioDeviceStart(device, proc), "Starting the output")
        } catch { close(); throw error }
    }

    deinit { close() }

    /// Rounds played so far, for the watchdog.
    var rounds: Int { core.rounds.load() }
    var values: ChainValues { current }
    var volume: Float { core.volume }

    func set(volume: Float) {
        guard volume != core.volume else { return }
        queue.sync { core.volume = volume }
    }

    func set(_ values: ChainValues) {
        guard values != current else { return }  // the engine sends them on every check
        current = values
        let old = chain.change(to: values) { queue.sync(execute: $0) }
        _ = old  // freed here, not on the audio thread
    }

    func set(units new: [UnitHost]) {
        let old = core.units
        guard !new.elementsEqual(old, by: ===) else { return }
        for unit in new where !old.contains(where: { $0 === unit }) { unit.prepare(rate: format.rate) }
        queue.sync { core.units = new }
    }

    // MARK: What it plays

    var sources: [String] { core.readers.map(\.id) }
    func ring(of id: String) -> Ring? { core.readers.first { $0.id == id }?.reader.ring }
    func wait(of id: String) -> Double { waits[id] ?? 0 }
    func played(_ id: String) -> Int { core.readers.first { $0.id == id }?.reader.played.load() ?? 0 }

    /// `delay` is in seconds. A closed gate keeps up with the sound without playing it yet.
    func add(_ id: String, ring: Ring, round incoming: Int, sameClock: Bool, delay: Double = 0, open: Bool) {
        let reader = RingReader(ring, outputRate: format.rate, queue: queued(ring.rate, incoming), delay: Int(delay * ring.rate), sameClock: sameClock)
        let gate = Gate(open: open, rate: format.rate)
        waits[id] = delay
        let old = core.readers, new = old.filter { $0.id != id } + [(id, reader, gate)]
        queue.sync { core.readers = new }
        _ = old  // freed here, not on the audio thread
    }

    /// Frames of a ring kept ready, so it doesn't run dry between two rounds.
    private func queued(_ rate: Double, _ incoming: Int) -> Int {
        incoming + Int((Double(round) * rate / format.rate).rounded(.up)) / 2 + 64
    }

    /// Seconds from a sound coming into a ring until it's heard here.
    func lag(rate: Double, round incoming: Int) -> Double {
        Double(incoming / 2 + queued(rate, incoming) + RingReader.taps / 2) / rate + latency
    }

    /// The same for what it plays itself while it passes that on.
    var ownLag: Double { Double(round) / format.rate + latency }

    func remove(_ id: String) {
        let old = core.readers, new = old.filter { $0.id != id }
        guard new.count != old.count else { return }
        waits[id] = nil
        queue.sync { core.readers = new }
        _ = old
    }

    func setGate(_ id: String, open: Bool) {
        guard let gate = core.readers.first(where: { $0.id == id })?.gate else { return }
        queue.sync { gate.open = open }
    }

    /// Passes what it plays on to other outputs, and waits itself so it's heard `lag` seconds after
    /// that, together with them.
    func share(lag: Double?) {
        let new: (Ring, RingReader)? = lag.map { max(0, $0 - ownLag) }.map {
            let ring = Ring(rate: format.rate)
            return (ring, RingReader(ring, outputRate: format.rate, queue: round, delay: Int($0 * format.rate), sameClock: true))
        }
        let old = core.tee
        queue.sync { core.tee = new }
        _ = old
    }
    var shared: Ring? { core.tee?.ring }

    private func close() {
        if let proc { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc) }
        proc = nil
        queue.sync {}
    }

    /// Seconds between handing a sound to the output and hearing it.
    private var latency: Double {
        let output = kAudioObjectPropertyScopeOutput
        let frames = Double(round) + [CA.uint32(device, kAudioDevicePropertyLatency, output), CA.uint32(device, kAudioDevicePropertySafetyOffset, output),
                      CA.objects(device, kAudioDevicePropertyStreams, output).first.flatMap { CA.uint32($0, kAudioStreamPropertyLatency) }]
            .reduce(0) { $0 + Double($1 ?? 0) }
        return frames / format.rate
    }
}

/// Lets a source in or out over ~10 ms, so changing over from the original doesn't click.
private final class Gate {
    var open: Bool
    private var level: Float
    private let k: Float
    private let buffer = StereoBuffer()

    init(open: Bool, rate: Double) {
        self.open = open
        level = 0
        k = 1 - expf(-1 / (0.004 * Float(rate)))
    }

    func mix(_ reader: RingReader, into out: Stereo, frames: Int) {
        let target: Float = open ? 1 : 0
        if level == target, open { reader.mix(into: out, frames: frames); return }
        let s = buffer.stereo
        s.clear(frames)
        reader.mix(into: s, frames: frames)
        for i in 0..<frames {
            level += (target - level) * k
            out.l[i] += s.l[i] * level; out.r[i] += s.r[i] * level
        }
        if abs(level - target) < 1e-3 { level = target }
    }
}
