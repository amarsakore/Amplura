import AppKit
import CoreAudio
import Foundation

/// Makes what's heard match a plan: which apps' sound is changed and how, what happens to everything
/// on the Mac's output, and where it all plays. Sound that nothing is done to is left alone, so it
/// has no delay and costs nothing, and while nothing plays, nothing runs: the buds can rest, the Mac
/// can sleep, and "this Mac is silent" still works.
///
/// All of it happens on `queue`; starting a Bluetooth output can take a while.
final class MixEngine {
    enum State: Equatable {
        case off
        /// Something is to be changed, but nothing is playing.
        case waiting
        case playing
        /// macOS hasn't been asked, or said no to System Audio Recording.
        case needsPermission
        case failed(String)
    }

    /// One app.
    struct Source: Equatable {
        var id: String
        var processes: [AudioObjectID]
        var playing: Bool
        /// Its sound is taken over, changed and played by Amplura. Otherwise it's only metered.
        var shapes: Bool
        var values = ChainValues.untouched
        var units: [UnitHost] = []
        var outputs: [AudioDeviceID] = []

        static func == (a: Source, b: Source) -> Bool {
            a.id == b.id && a.processes == b.processes && a.playing == b.playing && a.shapes == b.shapes
                && a.values == b.values && a.outputs == b.outputs && a.units.elementsEqual(b.units, by: ===)
        }
    }

    struct Plan: Equatable {
        /// The Mac's output, and the rest of its group.
        var output: AudioDeviceID?
        var others: [AudioDeviceID] = []
        /// How far outputs that can't do it themselves are turned down here, in a group or when an app is sent to them.
        var volumes: [AudioDeviceID: Float] = [:]
        /// Effects on everything that plays there.
        var everything = ChainValues.untouched
        var units: [UnitHost] = []
        var shapesEverything = false
        /// Some app plays there by itself.
        var playing = false
        /// Never touched: apps that were asked to be left alone, and macOS's own listeners.
        var exempt: [AudioObjectID] = []
        var sources: [Source] = []
        /// Level meters are showing.
        var meters = false

        static func == (a: Plan, b: Plan) -> Bool {
            a.output == b.output && a.others == b.others && a.volumes == b.volumes
                && a.everything == b.everything && a.shapesEverything == b.shapesEverything
                && a.playing == b.playing && a.exempt == b.exempt && a.sources == b.sources && a.meters == b.meters
                && a.units.elementsEqual(b.units, by: ===)
        }
    }

    /// The Mac's output as a source: everything on it that isn't an app of its own.
    static let everything = "*"

    /// Called on the main thread.
    var onState: ((State) -> Void)?
    var log: ((String) -> Void)?

    private let queue = DispatchQueue(label: "amplura.mix", qos: .userInitiated)
    private var plan = Plan()
    private var asleep = false
    private var asking = false
    private var state = State.off

    /// One source as it runs.
    private final class Strip {
        enum Phase { case listening, joining, taken, leaving }
        var source: Source
        var input: TapInput?
        var phase = Phase.listening
        /// When the phase began, and when it last played.
        var since = Date(), lastPlayed = Date()
        var outputs: [AudioDeviceID] = []
        var failures = 0, stalled = 0, healthy = 0, heard = 0
        var retryAt = Date.distantPast
        var problem: String?
        init(_ source: Source) { self.source = source }
    }
    private var strips: [String: Strip] = [:]
    private var buses: [AudioDeviceID: OutputBus] = [:]
    private var busProgress: [AudioDeviceID: (rounds: Int, stalled: Int)] = [:]
    private var deviceListeners: [AudioDeviceID: [PropertyListener]] = [:]
    private var watchdog: DispatchSourceTimer?
    private var pending: Date?
    private var sharedWith: [AudioDeviceID] = [], sharedLag = 0.0
    /// Outputs whose volume is moving between the effects and the end, until when.
    private var handovers: [AudioDeviceID: Date] = [:]

    /// The meters' levels, for the main thread.
    private let levelLock = NSLock()
    private var levels: [String: [UnsafeMutablePointer<Float>]] = [:]
    private var levelOwners: [AnyObject] = []

    init() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.asleep = true; self?.check() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            // Outputs come back one by one after sleep.
            self?.queue.asyncAfter(deadline: .now() + 1) { self?.asleep = false; self?.forgive(); self?.check() }
        }
    }

    func apply(_ new: Plan) {
        queue.async { [self] in
            guard new != plan else { return }
            if new.output != plan.output { strips[Self.everything]?.failures = 0 }
            plan = new
            check()
        }
    }

    /// Looks again, for instance after the permission was given in System Settings.
    func recheck() { queue.async { self.forgive(); self.check() } }

    /// Puts the normal sound back before the app quits.
    func shutdown() { queue.sync { plan = Plan(); stop() } }

    /// How loud each source was since the last time, 0 to 1 and over.
    func readLevels() -> [String: Float] {
        levelLock.withLock {
            levels.mapValues { $0.reduce(0) { max($0, $1.pointee) } }
        }
    }
    func resetLevels() { levelLock.withLock { levels.values.forEach { $0.forEach { $0.pointee = 0 } } } }

    // MARK: Deciding

    private func check() {
        pending = nil
        let changes = plan.shapesEverything || !plan.others.isEmpty || plan.sources.contains { $0.shapes }
        guard !asleep, changes || plan.meters else {
            stop()
            return set(.off)
        }
        switch SoundPermission.status {
        case .allowed: break
        case .denied:
            stop()
            return set(changes ? .needsPermission : .off)
        case .undecided:
            stop()
            guard changes else { return set(.off) }
            set(.needsPermission)
            guard !asking else { return }
            asking = true
            return SoundPermission.ask { [weak self] _ in
                self?.queue.async { self?.asking = false; self?.check() }
            }
        }

        dropChangedOutputs()
        var wanted = plan.sources.filter { !$0.processes.isEmpty && ($0.shapes || $0.playing && plan.meters) }
        for source in wanted { run(source) }
        // After the apps: what they have been taken from has to leave them out.
        if let output = plan.output {
            let shapes = plan.shapesEverything || !plan.others.isEmpty
            let source = Source(id: Self.everything, processes: [], playing: plan.playing, shapes: shapes, outputs: [output])
            let isDown = plan.everything.gain < 1 || plan.volumes[output] ?? 1 < 1
            if shapes && (plan.playing || isDown) || plan.playing && plan.meters || lingers(strips[Self.everything], shapes) {
                wanted.append(source)
                run(source)
            }
        }
        let ids = Set(wanted.map(\.id))
        for (id, strip) in strips where !ids.contains(id) { leave(strip, id) }
        settleOutputs()
        publish()
        watch()
    }

    private func lingers(_ strip: Strip?, _ shapes: Bool) -> Bool {
        guard let strip, shapes, strip.phase == .taken else { return false }
        return Date().timeIntervalSince(strip.lastPlayed) < Self.linger
    }

    /// Apps stop and start between songs. Staying on for a short gap keeps the next one right from
    /// its first note, without starting the output again.
    private static let linger: TimeInterval = 10
    /// Core Audio needs ~30 ms to mute or unmute the original.
    private static let changeover: TimeInterval = 0.03

    /// Brings one source closer to how it should be. Where that takes time, it's looked at again.
    private func run(_ source: Source) {
        let strip = strips[source.id] ?? Strip(source)
        strips[source.id] = strip
        if source.processes != strip.source.processes || source.outputs != strip.source.outputs { strip.failures = 0; strip.problem = nil }
        let isNew = strip.input == nil
        strip.source = source
        if source.playing { strip.lastPlayed = Date() }
        guard strip.failures < 5 else { return }  // until the app, the output or the switch changes
        guard Date() >= strip.retryAt else { return look(after: strip.retryAt.timeIntervalSinceNow) }
        do {
            if isNew {
                // While it plays the original goes on until everything is ready. Before it plays,
                // it's muted from the start, so not even its first note gets through unchanged.
                strip.input = try makeInput(source, mutes: source.shapes && !source.playing)
                strip.phase = source.shapes && !source.playing ? .taken : .listening
                strip.heard = 0; strip.stalled = 0
                note(strip)
            }
            guard let input = strip.input else { return }
            input.set(source.shapes ? source.values : .untouched)
            input.set(units: source.shapes ? source.units : [])

            if source.shapes {
                if strip.phase == .leaving {  // changed back halfway
                    buses.values.forEach { $0.setGate(source.id, open: false) }
                    strip.phase = .joining
                    strip.since = Date()
                }
                let quiet = !source.playing && Date().timeIntervalSince(strip.lastPlayed) >= Self.linger
                if quiet {
                    // It's been silent for a while: let the output go and wait for the next sound.
                    if !input.isWaiting {
                        detach(strip, source.id)
                        strip.input = nil
                        strip.input = try makeInput(source, mutes: true)
                        strip.phase = .taken
                        strip.heard = 0
                    }
                    return keepScope(strip, input: strip.input!)
                }
                if !source.playing { look(after: Self.linger - Date().timeIntervalSince(strip.lastPlayed) + 0.05) }
                guard !input.isWaiting else { return keepScope(strip, input: input) }
                try attach(strip, source, open: strip.phase == .taken)
                switch strip.phase {
                case .listening:
                    strip.phase = .joining
                    strip.since = Date()
                    look(after: 0.04)
                case .joining:
                    let ready = source.outputs.allSatisfy { (buses[$0]?.rounds ?? 0) > 2 }
                    if !input.mutes {
                        guard ready || Date().timeIntervalSince(strip.since) > 1 else { look(after: 0.02); break }
                        guard let nextScope = scope(of: source), input.change(scope: nextScope, mutes: true) else {
                            fail(strip, source.id, "Couldn't mute the original sound")
                            break
                        }
                        strip.since = Date()
                        look(after: Self.changeover)
                    } else if Date().timeIntervalSince(strip.since) >= Self.changeover * 0.9 {
                        buses.values.forEach { $0.setGate(source.id, open: true) }
                        strip.phase = .taken
                        log?("\(source.id): taken over, \(Int(input.ring.rate)) Hz")
                    } else {
                        look(after: 0.01)
                    }
                case .taken, .leaving: break
                }
            } else if strip.phase != .listening {
                return leave(strip, source.id)
            }
            keepScope(strip, input: input)
        } catch {
            fail(strip, source.id, error.localizedDescription)
        }
    }

    private func scope(of source: Source) -> TapInput.Scope? {
        guard source.id == Self.everything else { return .apps(source.processes) }
        guard let uid = source.outputs.first.flatMap(CA.uid), !uid.isEmpty else { return nil }
        // Apps that were taken over are played by Amplura already, and itself it must not hear.
        let taken = strips.values.filter { $0.source.id != Self.everything && $0.input?.mutes == true }.flatMap(\.source.processes)
        let own = CA.ownProcess().map { [$0] } ?? []
        return .output(uid: uid, except: Array(Set(own + plan.exempt + taken)).sorted())
    }

    private func keepScope(_ strip: Strip, input: TapInput) {
        guard let scope = scope(of: strip.source), scope != input.scope else { return }
        if !input.change(scope: scope, mutes: input.mutes) {  // another output
            detach(strip, strip.source.id)
            strip.input = nil
            strip.phase = .listening
            look(after: 0)
        }
    }

    private func makeInput(_ source: Source, mutes: Bool) throws -> TapInput {
        guard let initialScope = scope(of: source) else {
            throw SoundError(status: kAudioHardwareBadDeviceError, what: "Finding the output")
        }
        return try TapInput(initialScope, mutes: mutes, values: source.shapes ? source.values : .untouched,
                     units: source.shapes ? source.units : [], control: queue,
                     onFirst: { [weak self] in
                         self?.queue.async {
                             // Core Audio says so a little before the list of playing apps does.
                             self?.strips[source.id]?.lastPlayed = Date()
                             self?.check()
                         }
                     },
                     onFormat: { [weak self] in
                         guard let self, let strip = self.strips[source.id] else { return }
                         self.log?("\(source.id): the sound comes in another format")
                         self.detach(strip, source.id)
                         strip.input = nil
                         self.look(after: 0.1)
                     })
    }

    /// Gives a source back to macOS: the original first, then Amplura's goes quiet, then it's gone.
    private func leave(_ strip: Strip, _ id: String) {
        guard let input = strip.input, strip.phase == .taken || strip.phase == .leaving || input.mutes, strip.source.playing, !strip.outputs.isEmpty else {
            return remove(strip, id)
        }
        if strip.phase != .leaving {
            strip.phase = .leaving
            strip.since = Date()
            input.set(.untouched)  // back to how it was while nobody notices
            input.change(scope: input.scope, mutes: false)
            look(after: Self.changeover)
        } else if Date().timeIntervalSince(strip.since) < Self.changeover * 0.9 {
            look(after: 0.01)
        } else if Date().timeIntervalSince(strip.since) < Self.changeover * 2 {
            buses.values.forEach { $0.setGate(id, open: false) }
            look(after: Self.changeover * 1.2)
        } else {
            remove(strip, id)
        }
    }

    private func remove(_ strip: Strip, _ id: String) {
        detach(strip, id)
        if strip.phase == .leaving || strip.phase == .taken { log?("\(id): normal sound") }
        strip.input = nil
        strips[id] = nil
        note(strip)
        // Still to be metered, or the plan changed back meanwhile.
        if plan.sources.contains(where: { $0.id == id }) || id == Self.everything { look(after: 0.01) }
    }

    private func fail(_ strip: Strip, _ id: String, _ why: String) {
        strip.failures += 1
        log?("\(id): \(why), try \(strip.failures)")
        detach(strip, id)
        strip.input = nil
        strip.phase = .listening
        strip.retryAt = Date() + 0.2 * pow(2, Double(strip.failures - 1))
        if strip.failures >= 5 { strip.problem = why } else { look(after: strip.retryAt.timeIntervalSinceNow) }
    }

    private func forgive() {
        for strip in strips.values { strip.failures = 0; strip.problem = nil; strip.retryAt = .distantPast }
    }

    /// Several things often change at once, so look once, a moment later.
    private func look(after delay: TimeInterval) {
        let at = Date() + max(0, delay)
        if let pending, pending <= at { return }
        pending = at
        queue.asyncAfter(deadline: .now() + max(0, delay)) { [weak self] in
            guard let self, let pending = self.pending, pending <= Date() + 0.001 else { return }
            self.check()
        }
    }

    // MARK: Outputs

    private func attach(_ strip: Strip, _ source: Source, open: Bool) throws {
        guard let input = strip.input else { return }
        for device in strip.outputs where !source.outputs.contains(device) { buses[device]?.remove(source.id) }
        // On several outputs at once, the quicker ones wait for the slowest, so they play together.
        let lags = try source.outputs.map { device in
            let bus = try bus(for: device)
            return (bus: bus, lag: bus.lag(rate: input.ring.rate, round: input.round))
        }
        let lag = lags.map(\.lag).max() ?? 0
        for (bus, own) in lags {
            let wait = min(Self.longestWait, lag - own)
            guard bus.ring(of: source.id) !== input.ring || abs(bus.wait(of: source.id) - wait) > 0.0005 else { continue }
            bus.add(source.id, ring: input.ring, round: input.round, sameClock: source.id == Self.everything, delay: wait, open: open)
        }
        strip.outputs = source.outputs
    }

    private func detach(_ strip: Strip, _ id: String) {
        for device in strip.outputs { buses[device]?.remove(id) }
        strip.outputs = []
    }

    private static let longestWait = 0.6  // what a ring holds

    private func bus(for device: AudioDeviceID) throws -> OutputBus {
        if let bus = buses[device] { return bus }
        let main = device == plan.output
        let bus = try OutputBus(device: device, values: main ? plan.everything : .untouched, units: main ? plan.units : [],
                                volume: plan.volumes[device] ?? 1)
        buses[device] = bus
        busProgress[device] = (0, 0)
        let output = kAudioObjectPropertyScopeOutput
        deviceListeners[device] = [CA.address(kAudioDevicePropertyNominalSampleRate), CA.address(kAudioDevicePropertyDeviceIsAlive),
                                   CA.address(kAudioDevicePropertyStreams, output), CA.address(kAudioDevicePropertyStreamConfiguration, output)].map {
            PropertyListener(device, $0, on: queue) { [weak self] in self?.forgive(); self?.look(after: 0.25) }
        }
        log?("output \(CA.string(device, kAudioObjectPropertyName) ?? "\(device)") at \(Int(bus.format.rate)) Hz")
        return bus
    }

    private func drop(_ device: AudioDeviceID) {
        for strip in strips.values { strip.outputs.removeAll { $0 == device } }
        buses[device] = nil
        busProgress[device] = nil
        deviceListeners[device] = nil
        handovers[device] = nil
    }

    /// An output's effects, and its volume at the end. When a group starts or ends, the volume moves from
    /// the one to the other. What turns the sound down goes first, so it's never loud in between.
    private func set(_ bus: OutputBus, _ values: ChainValues) {
        if let until = handovers[bus.device], Date() < until { return look(after: until.timeIntervalSinceNow) }
        handovers[bus.device] = nil
        let volume = plan.volumes[bus.device] ?? 1
        if volume < bus.volume, values.gain > bus.values.gain {
            bus.set(volume: volume)
        } else if volume > bus.volume, values.gain < bus.values.gain {
            bus.set(values)
        } else {
            bus.set(values)
            bus.set(volume: volume)
            return
        }
        handovers[bus.device] = Date() + 0.1
        look(after: 0.1)
    }

    /// Buds change format when a call starts or ends, and outputs come and go.
    private func dropChangedOutputs() {
        for (device, bus) in buses where OutputFormat(of: device) != bus.format {
            log?("an output changed format")
            drop(device)
        }
    }

    /// Passes the Mac's output on to its group, and lets go of outputs nothing plays on.
    private func settleOutputs() {
        let group = "group"
        if let output = plan.output, let main = buses[output], !main.sources.isEmpty {
            set(main, plan.everything)
            main.set(units: plan.units)
            let others = plan.others.filter { $0 != output }, all = [output] + others
            if others.isEmpty {
                if main.shared != nil { main.share(lag: nil) }
            } else {
                let lags = others.compactMap { try? bus(for: $0) }.map { (bus: $0, lag: $0.lag(rate: main.format.rate, round: main.round)) }
                let lag = min(main.ownLag + Self.longestWait, lags.map(\.lag).reduce(main.ownLag, max))
                if main.shared == nil || sharedWith != all || abs(lag - sharedLag) > 0.0005 {
                    main.share(lag: lag)
                    sharedWith = all
                    sharedLag = lag
                }
                for (bus, own) in lags {
                    guard let ring = main.shared, bus.ring(of: group) !== ring else { continue }
                    bus.add(group, ring: ring, round: main.round, sameClock: false, delay: max(0, lag - own), open: true)
                }
            }
            for (device, bus) in buses where !others.contains(device) { bus.remove(group) }
        } else {
            buses.values.forEach { $0.remove(group) }
        }
        for (device, bus) in buses {
            if device != plan.output { set(bus, .untouched); bus.set(units: []) }
            if bus.sources.isEmpty { drop(device) }
        }
        levelLock.withLock {
            levels = strips.reduce(into: [:]) { if let input = $1.value.input { $0[$1.key] = [input.chain.peak] } }
            if let output = plan.output, let bus = buses[output] {
                let taken = strips[Self.everything]?.phase == .taken
                levels[Self.everything] = (taken ? [] : levels[Self.everything] ?? []) + [bus.chain.peak]
            }
            levelOwners = strips.values.compactMap { $0.input?.chain } + buses.values.map(\.chain)
        }
    }

    private func stop() {
        watchdog?.cancel()
        watchdog = nil
        for (id, strip) in strips { detach(strip, id); strip.input = nil }
        levelLock.withLock { levels = [:]; levelOwners = [] }
        strips = [:]
        buses = [:]
        busProgress = [:]
        deviceListeners = [:]
        handovers = [:]
        Playback.routed = Playback.Routed()
    }

    // MARK: Telling others

    private func note(_ strip: Strip) { strip.healthy = 0 }

    private func publish() {
        let shaped = strips.values.filter { $0.source.shapes }
        if let problem = shaped.compactMap(\.problem).first { set(.failed(problem)) }
        else if shaped.contains(where: { $0.source.playing && $0.input != nil }) { set(.playing) }
        else { set(plan.shapesEverything || !plan.others.isEmpty || !shaped.isEmpty ? .waiting : .off) }

        var routed = Playback.Routed()
        for strip in shaped where strip.source.id != Self.everything && strip.input?.mutes == true {
            routed.processes.formUnion(strip.source.processes)
            if strip.source.playing { routed.devices.formUnion(strip.outputs) }
        }
        if plan.playing || plan.output.map(routed.devices.contains) ?? false { routed.devices.formUnion(plan.others) }
        Playback.routed = routed
    }

    private func set(_ new: State) {
        guard new != state else { return }
        state = new
        DispatchQueue.main.async { self.onState?(new) }
    }

    /// Once a second while something is taken over: sound must be coming in and going out. If Core
    /// Audio stalls, the original would stay muted, so start over, and give it back after a few tries.
    private func watch() {
        guard !buses.isEmpty || strips.values.contains(where: { $0.source.shapes && $0.source.playing }) else {
            watchdog?.cancel()
            watchdog = nil
            return
        }
        guard watchdog == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in self?.checkProgress() }
        timer.resume()
        watchdog = timer
    }

    private func checkProgress() {
        var restart = false
        for (device, bus) in buses {
            let last = busProgress[device] ?? (0, 0), now = bus.rounds
            let stalled = now == last.rounds ? last.stalled + 1 : 0
            busProgress[device] = (now, stalled)
            if stalled >= 2 {
                log?("an output stopped taking sound, starting over")
                for (id, strip) in strips where strip.outputs.contains(device) {
                    strip.failures += 1
                    guard strip.failures >= 5 else { continue }
                    detach(strip, id)
                    strip.input = nil
                    strip.phase = .listening
                    strip.problem = "An output stopped taking sound"
                }
                drop(device)
                restart = true
            }
        }
        for (id, strip) in strips where strip.source.shapes && strip.source.playing {
            guard let input = strip.input else { continue }
            let moving = input.heard != strip.heard
            strip.heard = input.heard
            strip.stalled = moving ? 0 : strip.stalled + 1
            strip.healthy = moving ? strip.healthy + 1 : 0
            if strip.healthy == 10 { strip.failures = 0; strip.problem = nil }
            if strip.stalled >= 3 {
                strip.stalled = 0
                fail(strip, id, "No sound is coming through")
                restart = true
            }
        }
        if restart { check() }
    }
}
