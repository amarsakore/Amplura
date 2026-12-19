import CoreAudio
import Darwin
import Foundation

/// The numbers shared with the audio thread: plain floats in one block, so it never takes a lock.
enum Param: Int {
    case gain = 0, smoothGain, limiterGain, sampleRate, delayIndex, holdPeak, holdCount
    /// The look-ahead delay line (stereo, interleaved) comes after the named ones.
    static let delayOffset = 16
    static let delayLength = 256  // a power of two, at least the longest look-ahead
    static let storage = delayOffset + 2 * delayLength
}

/// The booster's sound processing: gain, then a limiter that turns peaks down before they can clip.
enum BoostDSP {
    static let threshold: Float = 0.89  // about −1 dBFS

    /// The first two channels of an output buffer list.
    struct Out {
        var l: UnsafeMutablePointer<Float>
        var r: UnsafeMutablePointer<Float>?
        var stride: Int
        var frames: Int
    }

    /// Last resort, untouched below 0.97; the limiter keeps peaks under 0.89.
    @inline(__always) private static func softClip(_ x: Float) -> Float {
        let a = abs(x)
        if a <= 0.97 { return x }
        let y = 0.97 + 0.03 * tanhf((a - 0.97) / 0.03)
        return x < 0 ? -y : y
    }

    /// Clears the buffers and finds where left and right go. Mono outputs (buds during a call) get a mix.
    static func outputs(_ data: UnsafeMutablePointer<AudioBufferList>) -> Out? {
        let buffers = UnsafeMutableAudioBufferListPointer(data)
        for b in buffers where b.mData != nil { memset(b.mData, 0, Int(b.mDataByteSize)) }
        guard let first = buffers.first, let raw = first.mData, first.mNumberChannels > 0 else { return nil }
        let base = raw.assumingMemoryBound(to: Float.self), channels = Int(first.mNumberChannels)
        let frames = Int(first.mDataByteSize) / 4 / channels
        if channels >= 2 { return Out(l: base, r: base + 1, stride: channels, frames: frames) }
        let right = buffers.count >= 2 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
        return Out(l: base, r: right, stride: 1, frames: frames)
    }

    static func reset(_ p: UnsafeMutablePointer<Float>, sampleRate: Double) {
        let gain = p[Param.gain.rawValue]
        p.update(repeating: 0, count: Param.storage)
        p[Param.gain.rawValue] = gain
        p[Param.smoothGain.rawValue] = 1  // from normal loudness up to the boost, so it fades in
        p[Param.limiterGain.rawValue] = 1
        p[Param.sampleRate.rawValue] = Float(sampleRate)
    }

    /// Boosts and limits `frames` stereo frames of the ring `src`, from frame `start`, into `out`.
    static func render(src: UnsafePointer<Float>, start: Int, mask: Int, frames: Int, out: Out,
                       _ p: UnsafeMutablePointer<Float>) {
        guard frames > 0 else { return }
        let sr = max(8000, p[Param.sampleRate.rawValue])
        let target = p[Param.gain.rawValue]
        let k = 1 - expf(-1 / (0.014 * sr))       // the gain glides over ~14 ms, so it never clicks
        // Both channels are turned down together, and the gain is already down when a peak arrives.
        let lookahead = min(Param.delayLength - 1, Int(0.0015 * sr))
        let attack = 1 - expf(-1 / (0.0003 * sr))  // five time constants inside the look-ahead
        let release = 1 - expf(-1 / (0.2 * sr))
        let ring = p + Param.delayOffset, dmask = Param.delayLength - 1
        var g = p[Param.smoothGain.rawValue], lg = p[Param.limiterGain.rawValue]
        var w = Int(p[Param.delayIndex.rawValue]) & dmask
        var hold = p[Param.holdPeak.rawValue], holdCount = Int(p[Param.holdCount.rawValue])

        for i in 0..<frames {
            let s = ((start + i) & mask) * 2
            g += (target - g) * k
            let l = src[s] * g, r = src[s + 1] * g
            let peak = max(abs(l), abs(r))
            if peak >= hold { hold = peak; holdCount = lookahead }
            else if holdCount > 0 { holdCount -= 1 }
            else { hold = peak }
            let wanted: Float = hold > threshold ? threshold / hold : 1
            lg += (wanted - lg) * (wanted < lg ? attack : release)
            ring[2 * w] = l; ring[2 * w + 1] = r
            let d = (w - lookahead) & dmask
            let outL = softClip(ring[2 * d] * lg), outR = softClip(ring[2 * d + 1] * lg)
            w = (w + 1) & dmask
            let o = i * out.stride
            if let right = out.r { out.l[o] = outL; right[o] = outR } else { out.l[o] = (outL + outR) * 0.5 }
        }

        p[Param.smoothGain.rawValue] = g
        p[Param.limiterGain.rawValue] = lg
        p[Param.delayIndex.rawValue] = Float(w)
        p[Param.holdPeak.rawValue] = hold
        p[Param.holdCount.rawValue] = Float(holdCount)
    }
}

/// A counter one audio thread writes and another reads. Aligned words load and store whole on both
/// processors; the barriers make the samples visible before the new count is.
final class SharedCount {
    private let p: UnsafeMutablePointer<Int>
    init() { p = .allocate(capacity: 1); p.initialize(to: 0) }
    deinit { p.deallocate() }
    @inline(__always) func load() -> Int { let v = p.pointee; OSMemoryBarrier(); return v }
    @inline(__always) func store(_ v: Int) { OSMemoryBarrier(); p.pointee = v }
}

/// Carries sound from the tap (which writes) to the output device (which reads) without locks.
final class AudioFIFO {
    static let capacity = 1 << 14  // stereo frames, ~340 ms at 48 kHz
    static let mask = capacity - 1
    let data: UnsafeMutablePointer<Float>
    let written = SharedCount()
    /// Frames played, for the watchdog.
    let played = SharedCount()
    // Only the output thread touches these.
    private var read = 0
    private var target = 0
    private var primed = false

    init() {
        data = .allocate(capacity: 2 * Self.capacity)
        data.initialize(repeating: 0, count: 2 * Self.capacity)
    }
    deinit { data.deallocate() }

    /// Adds what the tap heard, whatever its channel layout, as stereo.
    func push(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = buffers.first, let raw = first.mData, first.mNumberChannels > 0 else { return }
        let a = raw.assumingMemoryBound(to: Float.self), channels = Int(first.mNumberChannels)
        let frames = Int(first.mDataByteSize) / 4 / channels
        let b = channels == 1 && buffers.count >= 2 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
        let w = written.load()
        for i in 0..<frames {
            let j = ((w + i) & Self.mask) * 2, l = a[i * channels]
            data[j] = l
            data[j + 1] = channels >= 2 ? a[i * channels + 1] : (b?[i] ?? l)
        }
        written.store(w + frames)
    }

    /// Plays one output buffer's worth, keeping just enough queued that it doesn't run dry.
    func pull(into out: BoostDSP.Out, base: Int, _ p: UnsafeMutablePointer<Float>) {
        let w = written.load()
        if target == 0 { target = base }
        var queued = w - read
        if !primed {
            guard queued >= target else { return }  // silence until enough is queued
            read = w - target; queued = target; primed = true
        } else if queued > target + max(512, target) {
            read = w - target; queued = target      // fell behind: catch up
        }
        let n = min(queued, out.frames)
        BoostDSP.render(src: data, start: read, mask: Self.mask, frames: n, out: out, p)
        read += n
        played.store(played.load() + n)
        if n < out.frames {                         // ran dry: keep a little more from now on
            primed = false
            target = min(4096, target + 128)
        }
    }
}
