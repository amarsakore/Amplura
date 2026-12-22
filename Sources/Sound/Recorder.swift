import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// Records what the Mac or one app plays to a file. Apps that are muted here aren't in it, and
/// everything else is as the apps play it, before any volume or effects. The microphone never is.
final class Recorder: ObservableObject {
    static let shared = Recorder()

    /// What's being recorded, `MixEngine.everything` for the whole Mac.
    @Published private(set) var source: String?
    @Published private(set) var name = ""
    @Published private(set) var began = Date()
    /// The last one, until the next begins.
    @Published private(set) var last: URL?
    @Published private(set) var problem: String?

    static let folder = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Amplura", isDirectory: true)

    private let queue = DispatchQueue(label: "amplura.record", qos: .userInitiated)
    private var session: Session?
    private var generation = 0

    var isRecording: Bool { source != nil }

    func start(_ source: String, name: String, scope: TapInput.Scope) {
        guard self.source == nil else { return }
        generation += 1
        let gen = generation
        self.source = source
        self.name = name
        began = Date()
        last = nil
        problem = nil
        queue.async { [self] in
            do {
                // A tap whose format changes would keep writing at the old rate: the file ends there.
                let new = try Session(scope: scope, to: Self.newFile(name), queue: queue, onFormat: {
                    DispatchQueue.main.async { if self.generation == gen { self.stop() } }
                }, onError: { [weak self] message in
                    DispatchQueue.main.async {
                        guard let self, self.generation == gen else { return }
                        self.stop()
                        self.problem = message
                    }
                })
                session = new  // if it was stopped meanwhile, that comes next on this queue
            } catch {
                DispatchQueue.main.async {
                    guard self.generation == gen else { return }
                    self.source = nil
                    self.problem = "Couldn't start recording"
                }
            }
        }
    }

    /// The app started or stopped helpers, or another app was muted.
    func update(_ scope: TapInput.Scope) { queue.async { [self] in session?.input.change(scope: scope, mutes: false) } }

    func stop(wait: Bool = false) {
        guard source != nil else { return }
        generation += 1
        let gen = generation
        source = nil
        let finish = { [self] in
            let url = session?.finish()
            session = nil
            DispatchQueue.main.async {
                guard self.generation == gen else { return }
                self.last = url
                if url == nil, self.problem == nil { self.problem = "Nothing was played, so there's no recording" }
            }
        }
        if wait { queue.sync(execute: finish) } else { queue.async(execute: finish) }
    }

    func reveal() { last.map { NSWorkspace.shared.activateFileViewerSelecting([$0]) } }
    func dismiss() { last = nil; problem = nil }

    private static func newFile(_ name: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return folder.appendingPathComponent("\(safe) \(format.string(from: Date())).m4a")
    }

    /// One recording: a tap that mutes nothing, emptied into an AAC file a few times a second.
    private final class Session {
        let input: TapInput
        private let url: URL
        private var file: ExtAudioFileRef?
        private var timer: DispatchSourceTimer?
        private let reader: RingReader
        private let buffer = StereoBuffer()
        private let list = AudioBufferList.allocate(maximumBuffers: 2)
        private var written = 0
        private let onError: (String) -> Void
        private static let rates: Set<Double> = [8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000]

        init(scope: TapInput.Scope, to url: URL, queue: DispatchQueue, onFormat: @escaping () -> Void, onError: @escaping (String) -> Void) throws {
            self.url = url
            self.onError = onError
            input = try TapInput(scope, mutes: false, values: .untouched, units: [], control: queue, onFirst: {}, onFormat: onFormat)
            let rate = input.ring.rate
            // AAC goes up to 48 kHz here. Above that the file has the rate that divides evenly.
            let fileRate = Self.rates.contains(rate) ? rate : rate.truncatingRemainder(dividingBy: 44100) == 0 ? 44100 : 48000
            reader = RingReader(input.ring, outputRate: rate, queue: 0, sameClock: true)
            var aac = AudioStreamBasicDescription(mSampleRate: fileRate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0,
                                                  mFramesPerPacket: 1024, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
            var plain = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                                                    mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
                                                    mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
            func check(_ status: OSStatus) throws { if status != noErr { throw SoundError(status: status, what: "Recording") } }
            var created = false
            do {
                try check(ExtAudioFileCreateWithURL(url as CFURL, kAudioFileM4AType, &aac, nil, AudioFileFlags.eraseFile.rawValue, &file))
                created = true
                guard let file else { throw SoundError(status: kAudioFileUnspecifiedError, what: "Recording") }
                try check(ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &plain))
                var converter: AudioConverterRef?, size = UInt32(MemoryLayout<AudioConverterRef>.size), bits: UInt32 = 256_000
                if ExtAudioFileGetProperty(file, kExtAudioFileProperty_AudioConverter, &size, &converter) == noErr, let converter,
                   AudioConverterSetProperty(converter, kAudioConverterEncodeBitRate, 4, &bits) == noErr {
                    var none: UnsafeRawPointer?  // the file has to hear that its converter changed
                    ExtAudioFileSetProperty(file, kExtAudioFileProperty_ConverterConfig, UInt32(MemoryLayout<UnsafeRawPointer?>.size), &none)
                }
            } catch {
                if let file { ExtAudioFileDispose(file); self.file = nil }
                if created { try? FileManager.default.removeItem(at: url) }
                throw error
            }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.1, repeating: 0.1, leeway: .milliseconds(30))
            timer.setEventHandler { [weak self] in self?.drain() }
            timer.resume()
            self.timer = timer
        }

        deinit {
            timer?.cancel()
            if let file { ExtAudioFileDispose(file) }
            list.unsafeMutablePointer.deallocate()
        }

        private func drain() {
            guard let file else { return }
            while true {
                let frames = min(reader.waiting, StereoBuffer.capacity)
                guard frames > 0 else { return }
                let s = buffer.stereo
                s.clear(frames)
                reader.take(into: s, frames: frames)
                list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: UnsafeMutableRawPointer(s.l))
                list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: UnsafeMutableRawPointer(s.r))
                let status = ExtAudioFileWrite(file, UInt32(frames), list.unsafePointer)
                guard status == noErr else {
                    timer?.cancel()
                    timer = nil
                    onError("Couldn't keep recording")
                    return
                }
                written += frames
            }
        }

        /// The finished file, or nil if nothing was heard.
        func finish() -> URL? {
            timer?.cancel()
            timer = nil
            drain()
            if let file { ExtAudioFileDispose(file) }
            file = nil
            if written == 0 { try? FileManager.default.removeItem(at: url); return nil }
            return url
        }
    }
}
