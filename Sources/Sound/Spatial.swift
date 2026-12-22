import AVFoundation
import Foundation

/// 3D sound for headphones: the stereo is spread over seven speakers around the listener, as a 7.1
/// system has them, and each is heard from its direction. The bass stays out of that, as a
/// subwoofer's would, so it keeps its weight. A room can add its echo.
///
/// Natural hears the speakers through Apple's HRTF, the way a head and ears shape sound from each
/// direction, with the treble it takes away given back. Light only uses the time and level differences
/// between the ears, which changes the sound's colour less.
///
/// The engine renders by hand, on the audio thread that calls `process`, so nothing waits on another
/// thread. Everything that allocates happens in `init`, which runs away from the audio thread.
final class Spatializer {
    enum Room: Int, CaseIterable { case none, room, hall }
    enum Mode: Int, CaseIterable { case natural, light }

    /// One number for a room and a mode, as `ChainValues.spatial` keeps it: 0 is off.
    static func kind(_ room: Room, _ mode: Mode) -> Int { 1 + room.rawValue + 3 * mode.rawValue }

    static let most = 4096  // frames at a time
    /// Degrees, 0 straight ahead: front left and right, middle, sides, back left and right.
    private static let speakers: [Float] = [-30, 30, 0, -90, 90, -150, 150]
    private static let distance: Float = 2  // metres

    private let engine = AVAudioEngine()
    private let environment = AVAudioEnvironmentNode()
    private var render: AVAudioEngineManualRenderingBlock?
    private let output: AVAudioPCMBuffer
    /// What each speaker plays, `most` frames each.
    private let feeds: UnsafeMutablePointer<Float>
    /// The sides' way to the speakers beside and behind, later the further back they are.
    private let apart: UnsafeMutablePointer<Float>
    private static let apartLength = 4096  // a power of two
    private var write = 0
    private let late: [Int]  // side left, side right, back left, back right
    private var side: Float = 0
    private let treble: Float
    /// The bass, kept back as long as the engine keeps the rest, then added after it.
    private let bass: UnsafeMutablePointer<Float>  // left and right, interleaved
    private static let bassLength = 8192  // a power of two, more than `most` and the latency: a chunk is written before it's read
    private var bassWrite = 0
    private let bassLate: Int
    private var lowLeft = Biquad(), lowRight = Biquad()
    private var brightLeft = Biquad(), brightRight = Biquad()
    /// As loud as it came in.
    private let level: Float
    /// The output's right channel, worked out once rather than asked on the audio thread.
    private let right: Int
    /// Each speaker's level now, gliding to 1 or 0 as it's switched on or off.
    private let speakerGain: UnsafeMutablePointer<Float>  // plain memory: an array here could copy itself on the audio thread
    /// Silence for `drain`, left and right, `most` frames each.
    private let quiet: UnsafeMutablePointer<Float>

    init?(rate: Double, kind: Int, latency: Int? = nil) {
        let room = Room(rawValue: (kind - 1) % 3) ?? .room, mode = Mode(rawValue: (kind - 1) / 3) ?? .natural
        guard let stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let output = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: AVAudioFrameCount(Self.most)) else { return nil }
        self.output = output
        right = output.format.channelCount > 1 ? 1 : 0
        feeds = .allocate(capacity: Self.speakers.count * Self.most)
        feeds.initialize(repeating: 0, count: Self.speakers.count * Self.most)
        apart = .allocate(capacity: Self.apartLength)
        apart.initialize(repeating: 0, count: Self.apartLength)
        bass = .allocate(capacity: 2 * Self.bassLength)
        bass.initialize(repeating: 0, count: 2 * Self.bassLength)
        speakerGain = .allocate(capacity: Self.speakers.count)
        speakerGain.initialize(repeating: 1, count: Self.speakers.count)
        quiet = .allocate(capacity: 2 * Self.most)
        quiet.initialize(repeating: 0, count: 2 * Self.most)
        // Late enough for the sides and back to be heard apart from the front, short of an echo.
        late = [0.005, 0.006, 0.010, 0.011].map { min(Self.apartLength - 1, Int($0 * rate)) }
        treble = 1 - expf(-2 * .pi * 7000 / Float(rate))
        bassLate = min(Self.bassLength - 1, latency ?? Self.latency[mode.rawValue])
        lowLeft = .lowPass(hz: 120, rate: rate)
        lowRight = .lowPass(hz: 120, rate: rate)
        // The HRTF takes some treble away; a little of it comes back. Light doesn't take it.
        let shelf = EQFilter(kind: .highShelf, hz: 5000, gain: mode == .natural ? 3 : 0, q: 0.7).coefficients(rate: rate)
        brightLeft = Biquad(shelf)
        brightRight = Biquad(shelf)
        level = Self.levels[Self.kind(room, mode)] ?? 1

        do {
            try engine.enableManualRenderingMode(.realtime, format: stereo, maximumFrameCount: AVAudioFrameCount(Self.most))
            engine.attach(environment)
            environment.outputType = .headphones
            environment.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
            // At the speakers' distance nothing is turned down: they should be as loud as the music is.
            environment.distanceAttenuationParameters.distanceAttenuationModel = .inverse
            environment.distanceAttenuationParameters.referenceDistance = Self.distance * 2
            environment.reverbParameters.enable = room != .none
            environment.reverbParameters.loadFactoryReverbPreset(room == .hall ? .largeHall : .mediumRoom)
            environment.reverbParameters.level = room == .hall ? -11 : -15
            engine.connect(environment, to: engine.mainMixerNode, format: stereo)

            for (i, angle) in Self.speakers.enumerated() {
                let feed = feeds + i * Self.most
                let node = AVAudioSourceNode(format: mono) { _, _, frames, list in
                    let buffers = UnsafeMutableAudioBufferListPointer(list)
                    if buffers.count > 0, let to = buffers[0].mData { memcpy(to, feed, min(Int(frames), Self.most) * 4) }
                    return noErr
                }
                engine.attach(node)
                engine.connect(node, to: environment, format: mono)
                node.renderingAlgorithm = mode == .natural ? .HRTFHQ : .sphericalHead
                let radians = angle * .pi / 180
                node.position = AVAudio3DPoint(x: Self.distance * sinf(radians), y: 0, z: -Self.distance * cosf(radians))
                node.reverbBlend = room == .none ? 0 : (i >= 3 ? 0.5 : 0.25)
            }
            engine.prepare()
            try engine.start()
            render = engine.manualRenderingBlock
        } catch {
            return nil  // deinit lets go of the memory
        }
    }

    deinit {
        engine.stop()
        feeds.deallocate()
        apart.deallocate()
        bass.deallocate()
        speakerGain.deallocate()
        quiet.deallocate()
    }

    /// Plays silence through without it being heard, so the room's echo and the delays are empty before
    /// the sound comes back: otherwise it would start with the end of what played before. Allocates nothing.
    func drain(frames: Int, speakers: UInt8) {
        let silence = Stereo(l: quiet, r: quiet + Self.most)
        var done = 0
        while done < frames {
            let n = min(Self.most, frames - done)
            memset(quiet, 0, 2 * Self.most * MemoryLayout<Float>.size)  // what came out last time
            process(silence, frames: n, mix: 1, bassGain: 1, speakers: speakers)
            done += n
        }
    }

    /// Replaces the sound in `s` with the 3D version, `mix` of the way (0 leaves it as it was), with
    /// the bass at `bassGain` times as loud.
    func process(_ s: Stereo, frames: Int, mix: Float, bassGain: Float, speakers: UInt8 = 0x7F) {
        guard let render else { return }
        var done = 0
        while done < frames {
            let n = min(Self.most, frames - done), part = s.advanced(by: done)
            let bassFrom = bassWrite
            // One broken sample would stay in the engine's echo for good and silence it.
            for i in 0..<n {
                if !(abs(part.l[i]) < 1000) { part.l[i] = 0 }
                if !(abs(part.r[i]) < 1000) { part.r[i] = 0 }
            }
            upmix(part, n, speakers: speakers)
            output.frameLength = AVAudioFrameCount(n)  // the buffer list's sizes are worked out from this each time it's asked for
            var error = noErr
            guard render(AVAudioFrameCount(n), output.mutableAudioBufferList, &error) == .success,
                  let channels = output.floatChannelData else { return }  // then the sound stays as it came
            let l = channels[0], r = channels[right]
            let dry = 1 - mix, wet = mix * level, low = mix * bassGain, mask = Self.bassLength - 1
            for i in 0..<n {
                let j = ((bassFrom + i - bassLate) & mask) * 2
                let wl = brightLeft.run(l[i]) * wet + bass[j] * low
                let wr = brightRight.run(r[i]) * wet + bass[j + 1] * low
                part.l[i] = part.l[i] * dry + wl
                part.r[i] = part.r[i] * dry + wr
            }
            brightLeft.flush(); brightRight.flush()
            done += n
        }
    }

    /// The bass is split off and kept for later. The rest is a passive matrix, as surround decoders
    /// had: what both sides share goes to the middle too, and what differs between them, without its
    /// treble, to the sides and a little later to the back.
    private func upmix(_ s: Stereo, _ n: Int, speakers: UInt8) {
        let most = Self.most, mask = Self.apartLength - 1, bassMask = Self.bassLength - 1
        let frontLeft = feeds, frontRight = feeds + most, middle = feeds + 2 * most
        let sideLeft = feeds + 3 * most, sideRight = feeds + 4 * most, backLeft = feeds + 5 * most, backRight = feeds + 6 * most
        let sl = late[0], sr = late[1], bl = late[2], br = late[3]
        var w = write, b = bassWrite, low = side
        for i in 0..<n {
            let lowL = lowLeft.run(s.l[i]), lowR = lowRight.run(s.r[i])
            bass[2 * b] = lowL; bass[2 * b + 1] = lowR
            b = (b + 1) & bassMask
            let l = s.l[i] - lowL, r = s.r[i] - lowR, shared = (l + r) * 0.5
            low += ((l - r) * 0.5 - low) * treble
            apart[w] = low
            frontLeft[i] = l * 0.7
            frontRight[i] = r * 0.7
            middle[i] = shared * 0.5
            sideLeft[i] = apart[(w - sl) & mask] * 0.5
            sideRight[i] = -apart[(w - sr) & mask] * 0.5
            backLeft[i] = apart[(w - bl) & mask] * 0.4
            backRight[i] = -apart[(w - br) & mask] * 0.4
            w = (w + 1) & mask
        }
        write = w
        bassWrite = b
        side = abs(low) < 1e-15 ? 0 : low
        lowLeft.flush(); lowRight.flush()
        // Speakers switched off fade out over the round, and back in, so neither clicks.
        for k in 0..<Self.speakers.count {
            let target: Float = speakers & (1 << k) != 0 ? 1 : 0, from = speakerGain[k]
            guard from != target || target == 0 else { continue }
            let feed = feeds + k * most, step = (target - from) / Float(max(1, n))
            for i in 0..<n { feed[i] *= from + step * Float(i + 1) }
            speakerGain[k] = target
        }
    }

    /// Frames the engine keeps back, by mode, so the bass lines up with the rest. Measured with
    /// perf/bench/spatial.
    static let latency = [5, 0]
    /// Gain to come out as loud as it went in, by kind. Measured with perf/bench/spatial.
    static let levels: [Int: Float] = [1: 0.767, 2: 0.865, 3: 0.931, 4: 0.490, 5: 0.545, 6: 0.521]
}

/// One second-order filter for one channel, in Float: enough for a crossover and a shelf.
struct Biquad {
    private var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    private var z1: Float = 0, z2: Float = 0

    init() {}
    /// b0 b1 b2 a1 a2, as `EQFilter.coefficients` gives them.
    init(_ c: [Double]) { b0 = Float(c[0]); b1 = Float(c[1]); b2 = Float(c[2]); a1 = Float(c[3]); a2 = Float(c[4]) }

    /// Butterworth, after Robert Bristow-Johnson's cookbook.
    static func lowPass(hz: Double, rate: Double) -> Biquad {
        let w = 2 * Double.pi * hz / rate, alpha = sin(w) / (2 * 0.7071), c = cos(w), a0 = 1 + alpha
        return Biquad([(1 - c) / 2 / a0, (1 - c) / a0, (1 - c) / 2 / a0, -2 * c / a0, (1 - alpha) / a0])
    }

    @inline(__always) mutating func run(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    /// Numbers this small are slow to compute with and can't be heard.
    mutating func flush() {
        if !z1.isFinite || abs(z1) < 1e-15 { z1 = 0 }
        if !z2.isFinite || abs(z2) < 1e-15 { z2 = 0 }
    }
}
