import CoreAudio
import Darwin
import Foundation

/// The sound processing. Everything that runs on an audio thread works on plain memory that was
/// set aside before: no locks, no allocations.

/// Two channels of samples, side by side in memory.
struct Stereo {
    let l: UnsafeMutablePointer<Float>
    let r: UnsafeMutablePointer<Float>

    func advanced(by n: Int) -> Stereo { Stereo(l: l + n, r: r + n) }
    func clear(_ frames: Int) { memset(l, 0, frames * 4); memset(r, 0, frames * 4) }
}

/// Room for one round of sound, in both channels.
final class StereoBuffer {
    static let capacity = 8192
    let stereo: Stereo
    private let memory: UnsafeMutablePointer<Float>

    init(frames: Int = StereoBuffer.capacity) {
        memory = .allocate(capacity: 2 * frames)
        memory.initialize(repeating: 0, count: 2 * frames)
        stereo = Stereo(l: memory, r: memory + frames)
    }
    deinit { memory.deallocate() }
}

/// Between Core Audio's buffers, in whatever layout they come, and plain stereo.
enum ChannelLayout {
    /// Copies what a tap heard. Mono goes to both sides. Returns the number of frames.
    static func read(_ list: UnsafePointer<AudioBufferList>, into out: Stereo, limit: Int) -> Int {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let first = buffers.first, let raw = first.mData, first.mNumberChannels > 0 else { return 0 }
        let a = raw.assumingMemoryBound(to: Float.self), channels = Int(first.mNumberChannels)
        let frames = min(limit, Int(first.mDataByteSize) / 4 / channels)
        if channels >= 2 {
            for i in 0..<frames { out.l[i] = a[i * channels]; out.r[i] = a[i * channels + 1] }
        } else {
            let b = buffers.count >= 2 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
            memcpy(out.l, a, frames * 4)
            memcpy(out.r, b ?? a, frames * 4)
        }
        return frames
    }

    /// How many frames an output wants, after emptying its buffers.
    static func prepare(_ list: UnsafeMutablePointer<AudioBufferList>) -> Int {
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        for b in buffers where b.mData != nil { memset(b.mData, 0, Int(b.mDataByteSize)) }
        guard let first = buffers.first, first.mData != nil, first.mNumberChannels > 0 else { return 0 }
        return Int(first.mDataByteSize) / 4 / Int(first.mNumberChannels)
    }

    /// Fills the first two channels. Mono outputs (buds during a call) get both sides mixed.
    static func write(_ from: Stereo, frames: Int, to list: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard let first = buffers.first, let raw = first.mData else { return }
        let a = raw.assumingMemoryBound(to: Float.self), channels = Int(first.mNumberChannels)
        if channels >= 2 {
            for i in 0..<frames { a[i * channels] = from.l[i]; a[i * channels + 1] = from.r[i] }
        } else if buffers.count >= 2, let b = buffers[1].mData?.assumingMemoryBound(to: Float.self) {
            memcpy(a, from.l, frames * 4)
            memcpy(b, from.r, frames * 4)
        } else {
            for i in 0..<frames { a[i] = (from.l[i] + from.r[i]) * 0.5 }
        }
    }
}

// MARK: - Filters

/// One band of an equalizer.
struct EQFilter: Codable, Equatable {
    enum Kind: String, Codable { case peak = "PK", lowShelf = "LSC", highShelf = "HSC" }
    var kind = Kind.peak
    var hz: Double
    var gain: Double  // dB
    var q: Double

    /// b0 b1 b2 a1 a2, after Robert Bristow-Johnson's cookbook.
    func coefficients(rate: Double) -> [Double] {
        // Above what the output can play there's nothing to shape.
        guard abs(gain) > 0.01, hz > 0, hz < rate * 0.49 else { return Self.flat }
        let a = pow(10, gain / 40), w = 2 * Double.pi * hz / rate, c = cos(w), alpha = sin(w) / (2 * max(0.05, q))
        let b: (Double, Double, Double), d: (Double, Double, Double)
        switch kind {
        case .peak:
            b = (1 + alpha * a, -2 * c, 1 - alpha * a)
            d = (1 + alpha / a, -2 * c, 1 - alpha / a)
        case .lowShelf:
            let s = 2 * sqrt(a) * alpha
            b = (a * ((a + 1) - (a - 1) * c + s), 2 * a * ((a - 1) - (a + 1) * c), a * ((a + 1) - (a - 1) * c - s))
            d = ((a + 1) + (a - 1) * c + s, -2 * ((a - 1) + (a + 1) * c), (a + 1) + (a - 1) * c - s)
        case .highShelf:
            let s = 2 * sqrt(a) * alpha
            b = (a * ((a + 1) + (a - 1) * c + s), -2 * a * ((a - 1) + (a + 1) * c), a * ((a + 1) + (a - 1) * c - s))
            d = ((a + 1) - (a - 1) * c + s, 2 * ((a - 1) - (a + 1) * c), (a + 1) - (a - 1) * c - s)
        }
        return [b.0 / d.0, b.1 / d.0, b.2 / d.0, d.1 / d.0, d.2 / d.0]
    }

    static let flat: [Double] = [1, 0, 0, 0, 0]
}

/// What happens to one source's sound, worked out beforehand.
struct ChainValues: Equatable {
    /// Volume, overdrive and boost in one number; 0 is muted.
    var gain: Float = 1
    /// Turned up past what it was: peaks are then kept under −1 dB rather than just under clipping.
    var loud = false
    /// How much of each side goes to each side.
    var ll: Float = 1, rr: Float = 1, lr: Float = 0, rl: Float = 0
    /// Before the equalizers, to make room for what they turn up.
    var preamp: Float = 1
    var filters: [EQFilter] = []
    /// Evens out loud and quiet parts: 0 leaves them, 1 would make them all the same.
    var even: Float = 0
    /// Crossfeed: how much of each side's lower sounds the other ear gets too.
    var cross: Float = 0
    /// The volume takes its time, as when a timed mute ends.
    var slow = false
    /// 3D sound for headphones: 0 is off, otherwise `Spatializer.kind`. How much of it is heard, and
    /// how loud its bass is, change without starting it again.
    var spatial = 0
    var spatialAmount: Float = 1
    var spatialBass: Float = 1
    /// One bit for each of its seven speakers that plays.
    var spatialSpeakers: UInt8 = 0x7F

    static let untouched = ChainValues()
}

/// Volume, balance and equalizers for one source, then a limiter. New values glide in, so nothing
/// clicks. `set` and `process` must not run at the same time; the caller uses one queue for both.
final class Chain {
    static let maxFilters = 26  // the equalizer's 10, a headphone profile's 14 and full sound's 2
    private static let step = 32  // the equalizers' values move once every so many frames
    private static let threshold: Float = 0.89  // about −1 dBFS
    private static let lookahead = 256  // a power of two, at least the longest look-ahead

    private let rate: Double
    private var values = ChainValues.untouched
    /// 3D sound, which comes first. `spatialKind` is what `prepare` last asked for; `spatialMix` is how much is heard now.
    private var spatializer: Spatializer?
    private var spatialKind = 0
    private var spatialMix: Float = 0
    /// Frames of silence still to play through the 3D engine once it's all the way off.
    private var draining = 0
    /// How long 3D takes to fade in or out, in seconds.
    static let spatialFade = 0.05
    /// Longer than the hall's echo.
    private static let drainTime = 4.0

    // Where each number is now and where it's going.
    private let mix: UnsafeMutablePointer<Float>       // gain·preamp by side: ll rr lr rl, then their targets
    private let filters: UnsafeMutablePointer<Double>  // 5 per filter, then the targets
    private let memory: UnsafeMutablePointer<SIMD2<Double>>  // 2 per filter
    private var active = 0
    private var settling = 0

    // Evening out: what's heard without its bass, how loud that has been, and the gain for it in dB.
    private var bass = SIMD2<Float>.zero, power: Float = 0, lift: Float = 0
    // Crossfeed: each side's lower sounds, on their way to the other ear.
    private static let path = 128  // a power of two, at least as long as the way around a head
    private let around: UnsafeMutablePointer<SIMD2<Float>>
    private var low = SIMD2<Float>.zero, crossing: Float = 0, step = 0

    // The limiter.
    private let ring: UnsafeMutablePointer<Float>
    private var limit: Float = 1, hold: Float = 0, holdCount = 0, write = 0
    private var ceiling: Float = 1

    /// The loudest sample since the meter last looked.
    let peak: UnsafeMutablePointer<Float>

    init(rate: Double, values: ChainValues, fadeIn: Bool = true) {
        self.rate = rate
        mix = .allocate(capacity: 8)
        mix.initialize(repeating: 0, count: 8)
        filters = .allocate(capacity: 10 * Self.maxFilters)
        memory = .allocate(capacity: 2 * Self.maxFilters)
        memory.initialize(repeating: .zero, count: 2 * Self.maxFilters)
        ring = .allocate(capacity: 2 * Self.lookahead)
        ring.initialize(repeating: 0, count: 2 * Self.lookahead)
        around = .allocate(capacity: Self.path)
        around.initialize(repeating: .zero, count: Self.path)
        peak = .allocate(capacity: 1)
        peak.initialize(to: 0)
        for i in 0..<10 * Self.maxFilters { (filters + i).initialize(to: EQFilter.flat[i % 5]) }
        set(values)
        if fadeIn, values.gain >= 1 {  // from how it sounded a moment ago, which was untouched: not if that's louder than it should be
            mix[0] = 1; mix[1] = 1
        } else {
            for i in 0..<4 { mix[i] = mix[4 + i] }
            for i in 0..<5 * Self.maxFilters { filters[i] = filters[5 * Self.maxFilters + i] }
        }
    }

    deinit { mix.deallocate(); filters.deallocate(); memory.deallocate(); around.deallocate(); ring.deallocate(); peak.deallocate() }

    /// New values, worked out away from the audio thread: `prepare` may allocate, `apply` doesn't,
    /// so only `apply` has to run where `process` can't.
    struct Prepared {
        let values: ChainValues
        /// 5 per filter for all `maxFilters`, or nil when the equalizers stay as they are.
        let coefficients: [Double]?
        let used: Int
        /// The 3D sound to use from now on, when `swapsSpatial`; nil turns it off.
        let spatializer: Spatializer?
        let swapsSpatial: Bool
    }

    /// What `apply` took out, to be let go of away from the audio thread.
    struct Leftovers {
        let values: ChainValues
        let spatializer: Spatializer?
    }

    /// Call from the thread that calls `apply`; it reads what that one wrote last.
    func prepare(_ new: ChainValues) -> Prepared {
        var coefficients: [Double]?, used = 0
        if new.filters != values.filters {
            let kept = new.filters.prefix(Self.maxFilters)
            var c = [Double]()
            c.reserveCapacity(5 * Self.maxFilters)
            for i in 0..<Self.maxFilters { c += i < kept.count ? kept[i].coefficients(rate: rate) : EQFilter.flat }
            coefficients = c
            used = kept.count
        }
        var made: Spatializer?, swaps = false
        if new.spatial != spatialKind {  // starting an engine takes a while, so it's done here
            swaps = true
            made = new.spatial == 0 ? nil : Spatializer(rate: rate, kind: new.spatial)
            spatialKind = (new.spatial == 0 || made != nil) ? new.spatial : 0
        }
        return Prepared(values: new, coefficients: coefficients, used: used, spatializer: made, swapsSpatial: swaps)
    }

    func set(_ new: ChainValues) { _ = apply(prepare(new)) }

    /// When going to `new` changes or removes a 3D engine that can be heard: the values to go through
    /// first, the same with the 3D at none, so it fades out instead of stopping at once, which clicks.
    /// Call from the thread that calls `prepare`.
    func quietFirst(_ new: ChainValues) -> ChainValues? {
        guard spatialKind != 0, new.spatial != spatialKind, values.spatialAmount > 0 else { return nil }
        var quiet = values
        quiet.spatialAmount = 0
        return quiet
    }

    /// Goes to `new`, from the thread that calls `prepare`; `audio` runs its work where `process` runs.
    /// A 3D engine that's heard fades out before it changes, which waits about 70 ms.
    func change(to new: ChainValues, audio: (() -> Leftovers) -> Leftovers) -> Leftovers {
        if let quiet = quietFirst(new) {
            let prepared = prepare(quiet)
            _ = audio { self.apply(prepared) }
            Thread.sleep(forTimeInterval: Self.spatialFade + 0.02)
        }
        let prepared = prepare(new)
        return audio { self.apply(prepared) }
    }

    func apply(_ new: Prepared) -> Leftovers {
        if let c = new.coefficients {
            for i in 0..<5 * Self.maxFilters { filters[5 * Self.maxFilters + i] = c[i] }
            active = max(active, new.used)
            settling = Int(0.15 * rate)
        }
        var oldSpatial: Spatializer?
        if new.swapsSpatial {
            oldSpatial = spatializer
            spatialMix = 0  // a new engine always fades in; `change` lets the old one fade out first
            draining = 0
            spatializer = new.spatializer
        }
        let old = values
        apply(values: new.values)
        return Leftovers(values: old, spatializer: oldSpatial)
    }

    private func apply(values new: ChainValues) {
        values = new
        let g = new.gain * new.preamp
        mix[4] = g * new.ll; mix[5] = g * new.rr; mix[6] = g * new.lr; mix[7] = g * new.rl
        ceiling = new.loud ? Self.threshold : 1
    }

    func process(_ s: Stereo, frames: Int) {
        // First, so the equalizers can still shape what it makes. It glides to how much is wanted,
        // switching on and off as well, and costs nothing once it's all the way off.
        let wanted = values.spatialAmount
        if let spatializer {
            if spatialMix > 0 || wanted > 0 {
                let step = Float(frames) / Float(Self.spatialFade * rate)
                spatialMix = spatialMix < wanted ? min(wanted, spatialMix + step) : max(wanted, spatialMix - step)
                spatializer.process(s, frames: frames, mix: spatialMix, bassGain: values.spatialBass, speakers: values.spatialSpeakers)
                draining = spatialMix > 0 ? 0 : Int(Self.drainTime * rate)
            } else if draining > 0 {
                spatializer.drain(frames: frames, speakers: values.spatialSpeakers)
                draining -= frames
            }
        }
        var done = 0
        while done < frames {
            let n = min(Self.step, frames - done)
            let part = s.advanced(by: done)
            if values.even > 0 || lift != 0 { evenOut(part, n) }
            if active > 0 { equalize(part, n) }
            if values.cross > 0 || crossing != 0 { crossfeed(part, n) }
            done += n
        }
        finish(s, frames)
    }

    /// Slowly turns quiet parts up and quickly turns loud ones down, towards the level music and
    /// speech usually have. Silence isn't turned up: the gain stays where it was.
    private func evenOut(_ s: Stereo, _ n: Int) {
        let sr = Float(rate), time = Float(n) / sr, k = 1 - expf(-2 * .pi * 150 / sr)
        var b = bass, sum: Float = 0
        for i in 0..<n {
            let x = SIMD2(s.l[i], s.r[i])
            b += (x - b) * k
            let y = x - b
            sum += y.x * y.x + y.y * y.y
        }
        bass = Self.flush(b)
        power += (sum / Float(2 * n) - power) * (1 - expf(-time / 0.05))
        if !(power > 1e-12) { power = 0 }
        let before = lift
        if values.even == 0 {
            lift -= lift * (1 - expf(-time / 0.1))
            if abs(lift) < 0.01 { lift = 0 }
        } else if power > 1e-5 {  // −50 dB
            let wanted = min(12, max(-20, (-18 - 10 * log10f(power)) * values.even))
            lift += (wanted - lift) * (1 - expf(-time / (wanted < lift ? 0.12 : 2)))
        }
        var gain = powf(10, before / 20)
        let change = (powf(10, lift / 20) - gain) / Float(n)
        for i in 0..<n { gain += change; s.l[i] *= gain; s.r[i] *= gain }
    }

    /// With speakers each ear hears both, the far one a little later and without its treble. With
    /// headphones it doesn't, which is tiring. Both parts come late, so what the sides share cancels
    /// out and stays as it is.
    private func crossfeed(_ s: Stereo, _ n: Int) {
        let sr = Float(rate), k = 1 - expf(-2 * .pi * 700 / sr), late = min(Self.path - 1, Int(0.0003 * sr)), mask = Self.path - 1
        var target = crossing + (values.cross - crossing) * (1 - expf(-Float(n) / (0.03 * sr)))
        if abs(target - values.cross) < 1e-4 { target = values.cross }
        let change = (target - crossing) / Float(n)
        var l = low, w = step, amount = crossing
        for i in 0..<n {
            amount += change
            l += (SIMD2(s.l[i], s.r[i]) - l) * k
            around[w] = l
            let far = around[(w - late) & mask]
            s.l[i] += (far.y - far.x) * amount
            s.r[i] += (far.x - far.y) * amount
            w = (w + 1) & mask
        }
        low = Self.flush(l)
        step = w
        crossing = target
        if crossing == 0 { around.update(repeating: .zero, count: Self.path); low = .zero }
    }

    @inline(__always) private static func flush(_ v: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2(!v.x.isFinite || abs(v.x) < 1e-15 ? 0 : v.x, !v.y.isFinite || abs(v.y) < 1e-15 ? 0 : v.y)
    }

    private func equalize(_ s: Stereo, _ n: Int) {
        if settling > 0 {
            let k = 1 - exp(-Double(n) / (0.012 * rate)), target = filters + 5 * Self.maxFilters
            for i in 0..<5 * active { filters[i] += (target[i] - filters[i]) * k }
            settling -= n
            if settling <= 0 {
                for i in 0..<5 * active { filters[i] = target[i] }
                while active > 0, (0..<5).allSatisfy({ filters[5 * (active - 1) + $0] == ($0 == 0 ? 1 : 0) }) {
                    active -= 1
                    memory[2 * active] = .zero
                    memory[2 * active + 1] = .zero
                }
            }
        }
        for f in 0..<active {
            let c = filters + 5 * f
            let b0 = c[0], b1 = c[1], b2 = c[2], a1 = c[3], a2 = c[4]
            var z1 = memory[2 * f], z2 = memory[2 * f + 1]
            for i in 0..<n {
                let x = SIMD2<Double>(Double(s.l[i]), Double(s.r[i]))
                let y = b0 * x + z1
                z1 = b1 * x - a1 * y + z2
                z2 = b2 * x - a2 * y
                s.l[i] = Float(y.x); s.r[i] = Float(y.y)
            }
            // Numbers this small are slow to compute with and can't be heard.
            memory[2 * f] = Self.flush(z1)
            memory[2 * f + 1] = Self.flush(z2)
        }
    }

    @inline(__always) private static func flush(_ v: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2(!v.x.isFinite || abs(v.x) < 1e-20 ? 0 : v.x, !v.y.isFinite || abs(v.y) < 1e-20 ? 0 : v.y)
    }

    /// Volume and balance, gliding over ~14 ms, and the limiter, which looks ahead so the level is
    /// already down when a peak arrives. Both sides are turned down together.
    private func finish(_ s: Stereo, _ frames: Int) {
        let sr = Float(rate), k = 1 - expf(-1 / ((values.slow ? 0.6 : 0.014) * sr))
        let ahead = min(Self.lookahead - 1, Int(0.0015 * sr)), mask = Self.lookahead - 1
        // The attack has to be done within the look-ahead, or the start of a peak gets through: an
        // eighth of it leaves 0.03% of the way to go when the peak comes out.
        let attack = 1 - expf(-8 / Float(max(1, ahead))), release = 1 - expf(-1 / (0.2 * sr))
        var ll = mix[0], rr = mix[1], lr = mix[2], rl = mix[3]
        let tll = mix[4], trr = mix[5], tlr = mix[6], trl = mix[7]
        var lg = limit, h = hold, hc = holdCount, w = write, top = peak.pointee
        let ceiling = ceiling
        for i in 0..<frames {
            ll += (tll - ll) * k; rr += (trr - rr) * k; lr += (tlr - lr) * k; rl += (trl - rl) * k
            let x = s.l[i], y = s.r[i]
            let l = x * ll + y * rl, r = y * rr + x * lr
            let p = max(abs(l), abs(r))
            if p >= h { h = p; hc = ahead } else if hc > 0 { hc -= 1 } else {
                // The hold is over: go down to the loudest sample still on its way out, not this one.
                var m = p
                for j in 1..<max(1, ahead) { let d = (w - j) & mask; m = max(m, abs(ring[2 * d]), abs(ring[2 * d + 1])) }
                h = m; hc = ahead
            }
            let wanted: Float = h > ceiling ? ceiling / h : 1
            lg += (wanted - lg) * (wanted < lg ? attack : release)
            ring[2 * w] = l; ring[2 * w + 1] = r
            let d = (w - ahead) & mask
            s.l[i] = Self.softClip(ring[2 * d] * lg)
            s.r[i] = Self.softClip(ring[2 * d + 1] * lg)
            w = (w + 1) & mask
            top = max(top, p)
        }
        mix[0] = ll; mix[1] = rr; mix[2] = lr; mix[3] = rl
        limit = lg; hold = h; holdCount = hc; write = w
        peak.pointee = min(top, 4)
    }

    /// Last resort, for the few samples the limiter doesn't catch in time.
    @inline(__always) private static func softClip(_ x: Float) -> Float {
        guard x.isFinite else { return 0 }
        let a = abs(x)
        if a <= 1 { return x }
        return x < 0 ? -1 : 1
    }
}

// MARK: - From one clock to another

/// A counter one audio thread writes and others read. Aligned words load and store whole on both
/// processors; the barriers make the samples visible before the new count is.
final class SharedCount {
    private let p: UnsafeMutablePointer<Int>
    init() { p = .allocate(capacity: 1); p.initialize(to: 0) }
    deinit { p.deallocate() }
    @inline(__always) func load() -> Int { let v = p.pointee; OSMemoryBarrier(); return v }
    @inline(__always) func store(_ v: Int) { OSMemoryBarrier(); p.pointee = v }
}

/// Sound on its way from the one that makes it to everyone who plays it, without locks.
final class Ring {
    /// Stereo frames, a power of two: over a second at 48 kHz, and at any rate room for the longest
    /// wait of an output group (0.6 s) in half of it.
    let capacity: Int
    let mask: Int
    let rate: Double
    fileprivate let data: UnsafeMutablePointer<Float>
    let written = SharedCount()

    init(rate: Double) {
        self.rate = rate
        var frames = 1 << 16
        while Double(frames) < 1.2 * rate { frames <<= 1 }
        capacity = frames
        mask = frames - 1
        data = .allocate(capacity: 2 * frames)
        data.initialize(repeating: 0, count: 2 * frames)
    }
    deinit { data.deallocate() }

    func push(_ s: Stereo, frames: Int) {
        let w = written.load()
        for i in 0..<frames {
            let j = ((w + i) & mask) * 2
            data[j] = s.l[i]; data[j + 1] = s.r[i]
        }
        written.store(w + frames)
    }
}

/// Plays a ring on one output, keeping just enough queued that it doesn't run dry. When the output
/// runs on another clock or at another rate, the sound is resampled, and the speed follows the queue
/// so closely that it can't be heard but never drifts apart.
final class RingReader {
    static let taps = 32
    private static let phases = 256
    private static let resync = 512  // frames it may be behind before it skips

    let ring: Ring
    /// Frames played, for the watchdog.
    let played = SharedCount()
    private let step: Double
    private let follows: Bool
    private var kernel: UnsafeMutablePointer<Float>?
    private var read = 0
    private var fraction = 0.0
    private var target: Int
    private var primed = false
    private var level = 0.0  // the queue, smoothed
    /// The queue it starts with. A dry spell adds to it, and that is taken back once it isn't needed.
    private let base: Int
    /// Ring frames since it last ran dry, and the shortest queue in the current half minute.
    private var quiet = 0, lowest = Int.max, watched = 0
    /// A shorter queue was decided on and the reader plays in step: it catches up to it.
    private var shorten = false
    /// Frames left of a fade-in, after starting or catching up, so neither clicks.
    private var fade = 0
    private let fadeLength: Int

    /// `queue` and `delay` are in frames of the ring. `sameClock`: the ring is filled in step with this output.
    init(_ ring: Ring, outputRate: Double, queue: Int, delay: Int = 0, sameClock: Bool) {
        self.ring = ring
        step = ring.rate / outputRate
        follows = !sameClock || abs(step - 1) > 1e-9
        target = min(ring.capacity / 2, queue + delay + (follows ? Self.taps : 0))
        base = target
        fadeLength = max(1, Int(0.005 * outputRate))
        if follows { kernel = Self.makeKernel(cutoff: min(1, 1 / step)) }
    }

    deinit { kernel?.deallocate() }

    /// For recordings, which take all there is whenever they get to it.
    var waiting: Int { min(ring.written.load() - read, ring.capacity / 2) }
    func take(into out: Stereo, frames: Int) {
        read = max(read, ring.written.load() - ring.capacity / 2)  // the rest is overwritten by now
        _ = copy(into: out, frames, frames)
    }

    /// Adds `frames` frames to what's in `out`.
    func mix(into out: Stereo, frames: Int) {
        let w = ring.written.load()
        var queued = w - read, start = 0
        if !primed {
            guard queued >= target, w > 0 else { return }  // silence until enough is queued
            read = w - target; queued = target; fraction = 0; level = Double(target); primed = true
            fade = fadeLength
        } else if shorten || queued > target + max(Self.resync, target / 2) || queued < 0 {
            shorten = false
            // Fell behind: what was playing fades out, then it catches up and fades back in. The faded
            // frames count as played, so it starts that much further on, or the delay would grow by them.
            if queued > 0 { start = fadeOut(into: out, min(frames, fadeLength, queued, target)) }  // never past where it lands
            read = w - target + start; queued = target - start; level = Double(target); fade = fadeLength
        }
        let rest = out.advanced(by: start)
        let n = start + (follows ? resample(into: rest, frames - start, queued) : copy(into: rest, frames - start, queued))
        played.store(played.load() + n)
        if n < frames {  // ran dry: keep a little more for a while
            primed = false
            target = min(ring.capacity / 2, target + 128)
            quiet = 0; lowest = .max; watched = 0
        } else if target > base {
            ease(queued, frames)
        }
    }

    /// What a dry spell added is kept while they keep coming, so one that comes back every so often
    /// is learned, as before. After five minutes without one it's taken back, 128 frames each half
    /// minute that had room to spare, so a one-off doesn't leave the delay longer for good and
    /// outputs that play together stay together.
    private func ease(_ queued: Int, _ frames: Int) {
        let used = Int((Double(frames) * step).rounded(.up))  // ring frames, as `queued` is
        quiet += used; watched += used
        lowest = min(lowest, queued)
        guard watched >= Int(30 * ring.rate) else { return }
        if quiet >= Int(300 * ring.rate), lowest > target - 128 {  // the extra 128 weren't touched
            target = max(base, target - 128)
            shorten = !follows  // one that follows the queue drifts there by itself
        }
        lowest = .max; watched = 0
    }

    /// The next frames from where it was, fading to silence. Doesn't move on: it's about to jump.
    private func fadeOut(into out: Stereo, _ n: Int) -> Int {
        let data = ring.data, mask = ring.mask
        for i in 0..<n {
            let j = ((read + i) & mask) * 2, g = 1 - Float(i + 1) / Float(n)
            out.l[i] += data[j] * g; out.r[i] += data[j + 1] * g
        }
        return n
    }

    private func copy(into out: Stereo, _ frames: Int, _ queued: Int) -> Int {
        let n = min(queued, frames), data = ring.data, mask = ring.mask, length = Float(fadeLength)
        var f = fade
        for i in 0..<n {
            let j = ((read + i) & mask) * 2, g: Float = f > 0 ? 1 - Float(f) / length : 1
            if f > 0 { f -= 1 }
            out.l[i] += data[j] * g; out.r[i] += data[j + 1] * g
        }
        fade = f
        read += n
        return n
    }

    private func resample(into out: Stereo, _ frames: Int, _ queued: Int) -> Int {
        guard let kernel else { return 0 }
        level += (Double(queued) - level) * 0.02
        let correction = min(max((level - Double(target)) * 2e-6, -0.002), 0.002)
        let step = step * (1 + correction), data = ring.data, taps = Self.taps, mask = ring.mask, length = Float(fadeLength)
        var left = queued, f = fade
        defer { fade = f }
        for i in 0..<frames {
            guard left > taps else { return i }
            let g: Float = f > 0 ? 1 - Float(f) / length : 1
            if f > 0 { f -= 1 }
            let p = fraction * Double(Self.phases), phase = Int(p), t = Float(p - Double(phase))
            let a = kernel + phase * taps, b = a + taps
            var l: Float = 0, r: Float = 0
            for j in 0..<taps {
                let c = a[j] + (b[j] - a[j]) * t, s = ((read + j) & mask) * 2
                l += data[s] * c; r += data[s + 1] * c
            }
            out.l[i] += l * g; out.r[i] += r * g
            fraction += step
            let whole = Int(fraction)
            fraction -= Double(whole)
            read += whole; left -= whole
        }
        return frames
    }

    /// A windowed sinc at 256 places between two samples, with one more row to blend into.
    private static func makeKernel(cutoff: Double) -> UnsafeMutablePointer<Float> {
        let k = UnsafeMutablePointer<Float>.allocate(capacity: (phases + 1) * taps)
        let half = Double(taps) / 2, fc = cutoff * 0.94
        func bessel(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0, n = 1.0
            while term > 1e-12 * sum { term *= (x / (2 * n)) * (x / (2 * n)); sum += term; n += 1 }
            return sum
        }
        let beta = 8.0, norm = bessel(beta)
        for p in 0...phases {
            var row = [Double](), sum = 0.0
            for j in 0..<taps {
                let x = Double(j) - (half - 1) - Double(p) / Double(phases), u = x / half
                let window = abs(u) >= 1 ? 0 : bessel(beta * sqrt(1 - u * u)) / norm
                let sinc = abs(x) < 1e-9 ? fc : sin(.pi * fc * x) / (.pi * x)
                row.append(sinc * window); sum += sinc * window
            }
            for j in 0..<taps { k[p * taps + j] = Float(row[j] / sum) }
        }
        return k
    }
}
