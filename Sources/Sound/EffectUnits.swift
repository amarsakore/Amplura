import AVFoundation
import AudioToolbox
import CoreAudioKit
import Foundation

/// An Audio Unit effect as it's saved: which one, whether it's on, and how it's set.
struct UnitSettings: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var maker: String
    var type: UInt32, subtype: UInt32, manufacturer: UInt32
    var on = true
    /// Its own settings, as the plug-in saves them.
    var state: Data?

    var component: AudioComponentDescription {
        AudioComponentDescription(componentType: type, componentSubType: subtype, componentManufacturer: manufacturer,
                                  componentFlags: 0, componentFlagsMask: 0)
    }
}

/// The effects installed on this Mac, Apple's own included.
enum EffectCatalog {
    struct Item: Identifiable, Equatable {
        let name: String, maker: String
        let type: UInt32, subtype: UInt32, manufacturer: UInt32
        var id: String { "\(type)-\(subtype)-\(manufacturer)" }
        func settings() -> UnitSettings {
            UnitSettings(name: name, maker: maker, type: type, subtype: subtype, manufacturer: manufacturer)
        }
    }

    /// By maker, then by name. Looking takes a moment the first time.
    static func load(_ done: @escaping ([(maker: String, items: [Item])]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var items: [Item] = []
            for type in [kAudioUnitType_Effect, kAudioUnitType_MusicEffect] {
                var wanted = AudioComponentDescription()
                wanted.componentType = type
                for c in AVAudioUnitComponentManager.shared().components(matching: wanted) {
                    let d = c.audioComponentDescription
                    items.append(Item(name: c.name, maker: c.manufacturerName, type: d.componentType, subtype: d.componentSubType,
                                      manufacturer: d.componentManufacturer))
                }
            }
            let groups = Dictionary(grouping: items, by: \.maker).map { maker, items in
                (maker: maker, items: items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
            }.sorted { $0.maker.localizedStandardCompare($1.maker) == .orderedAscending }
            DispatchQueue.main.async { done(groups) }
        }
    }
}

/// One running Audio Unit. `process` is for the audio thread, the rest for any other; `prepare` only
/// while it isn't in use.
final class UnitHost {
    private static let most = 4096  // frames at a time

    let audioUnit: AUAudioUnit
    private var render: AURenderBlock?
    private var rate = 0.0
    private let input = StereoBuffer(frames: UnitHost.most)
    private let output: UnsafeMutableAudioBufferListPointer
    private var clock = AudioTimeStamp()
    private var pull: AURenderPullInputBlock

    /// Loads a plug-in, in a process of its own when macOS can, so a crash in it isn't one of Amplura.
    static func load(_ settings: UnitSettings, done: @escaping (UnitHost?) -> Void) {
        let finish: (AUAudioUnit?) -> Void = { unit in
            guard let unit else { DispatchQueue.main.async { done(nil) }; return }
            let host = UnitHost(unit)
            host.use(settings.state)
            DispatchQueue.main.async { done(host) }
        }
        AUAudioUnit.instantiate(with: settings.component, options: .loadOutOfProcess) { unit, _ in
            if let unit { return finish(unit) }
            AUAudioUnit.instantiate(with: settings.component, options: []) { unit, _ in finish(unit) }
        }
    }

    private init(_ unit: AUAudioUnit) {
        audioUnit = unit
        output = AudioBufferList.allocate(maximumBuffers: 2)
        clock.mFlags = .sampleTimeValid
        let source = input
        pull = { _, _, frames, _, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            let bytes = min(Int(frames), Self.most) * 4
            if buffers.count > 0 {
                if let to = buffers[0].mData { memcpy(to, source.stereo.l, bytes) }
                else { buffers[0].mData = UnsafeMutableRawPointer(source.stereo.l) }
                buffers[0].mDataByteSize = UInt32(bytes)
            }
            if buffers.count > 1 {
                if let to = buffers[1].mData { memcpy(to, source.stereo.r, bytes) }
                else { buffers[1].mData = UnsafeMutableRawPointer(source.stereo.r) }
                buffers[1].mDataByteSize = UInt32(bytes)
            }
            return noErr
        }
    }

    deinit {
        audioUnit.deallocateRenderResources()
        free(output.unsafeMutablePointer)
    }

    var state: Data? {
        audioUnit.fullState.flatMap { try? PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0) }
    }

    /// Sets it as it was when this was saved.
    func use(_ saved: Data?) {
        guard let saved, saved != state,
              let state = try? PropertyListSerialization.propertyList(from: saved, format: nil) as? [String: Any] else { return }
        audioUnit.fullState = state
    }

    /// Gets it ready for sound at this rate. If it can't do stereo, it stays out of the way.
    func prepare(rate new: Double) {
        guard new != rate || render == nil else { return }
        audioUnit.deallocateRenderResources()
        render = nil
        rate = new
        guard let format = AVAudioFormat(standardFormatWithSampleRate: new, channels: 2),
              audioUnit.inputBusses.count > 0, audioUnit.outputBusses.count > 0 else { return }
        do {
            audioUnit.maximumFramesToRender = AUAudioFrameCount(Self.most)
            try audioUnit.inputBusses[0].setFormat(format)
            try audioUnit.outputBusses[0].setFormat(format)
            audioUnit.inputBusses[0].isEnabled = true
            try audioUnit.allocateRenderResources()
            render = audioUnit.renderBlock
        } catch {
            render = nil
        }
    }

    var works: Bool { render != nil }

    func process(_ s: Stereo, frames: Int) {
        guard let render else { return }
        var done = 0
        while done < frames {
            let n = min(Self.most, frames - done), part = s.advanced(by: done), bytes = n * 4
            memcpy(input.stereo.l, part.l, bytes)
            memcpy(input.stereo.r, part.r, bytes)
            output[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(bytes), mData: UnsafeMutableRawPointer(part.l))
            output[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(bytes), mData: UnsafeMutableRawPointer(part.r))
            var flags = AudioUnitRenderActionFlags()
            let status = render(&flags, &clock, AUAudioFrameCount(n), 0, output.unsafeMutablePointer, pull)
            if status != noErr {  // then the sound stays as it came
                memcpy(part.l, input.stereo.l, bytes)
                memcpy(part.r, input.stereo.r, bytes)
            } else {
                if let l = output[0].mData, l != UnsafeMutableRawPointer(part.l) { memcpy(part.l, l, bytes) }
                if let r = output[1].mData, r != UnsafeMutableRawPointer(part.r) { memcpy(part.r, r, bytes) }
            }
            clock.mSampleTime += Double(n)
            done += n
        }
    }
}
