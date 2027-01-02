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
        /// How far outputs that can't do it themselves are turned down here, when they aren't the Mac's output or are in a group.
        var volumes: [AudioDeviceID: Float] = [:]
        /// Those of them the Mac isn't playing on, and whether something plays there by itself. They stay turned down,
        /// so they're right from the first moment when the Mac switches to them, whoever switches it.
        var held: [AudioDeviceID: Bool] = [:]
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
            a.output == b.output && a.others == b.others && a.volumes == b.volumes && a.held == b.held
                && a.everything == b.everything && a.shapesEverything == b.shapesEverything
                && a.playing == b.playing && a.exempt == b.exempt && a.sources == b.sources && a.meters == b.meters
                && a.units.elementsEqual(b.units, by: ===)
        }
    }

    /// The Mac's output as a source: everything on it that isn't an app of its own.
    static let everything = "*"
    /// The same for one output. Each keeps its own when the Mac switches, so there's nothing to start again.
    private static func everything(on output: AudioDeviceID) -> String { "\(everything)\(output)" }
    private static func isEverything(_ id: String) -> Bool { id.hasPrefix(everything) }

    /// Called on the main thread.
    var onState: ((State) -> Void)?
    var log: ((String) -> Void)?

    private let queue = DispatchQueue(label: "amplura.mix", qos: .userInitiated)
    private var plan = Plan()
    private var asleep = false
    /// Just after sleep: nothing plays through Amplura yet, but what it turns down is muted already.
    private var waking = false
    /// What was heard at its full level until this plan. There the original goes on until everything is ready, so
    /// there's no gap. Anything else that's turned down is muted first: a short silence rather than a loud moment.
    private var full: Set<String> = []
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
    /// Outputs whose volume is moving between the effects and the end, until which round. Counted in what it
    /// played, because one that's still starting hasn't moved it yet.
    private var handovers: [AudioDeviceID: Int] = [:]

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
            self?.queue.async { self?.asleep = false; self?.waking = true; self?.check() }
            // Outputs come back one by one after sleep.
            self?.queue.asyncAfter(deadline: .now() + 1) { self?.waking = false; self?.forgive(); self?.check() }
        }
    }

    func apply(_ new: Plan) {
        queue.async { [self] in
            guard new != plan else { return }
            if let output = new.output, output != plan.output { strips[Self.everything(on: output)]?.failures = 0 }
            full = Set(plan.sources.filter { $0.playing && !turnsDown($0) }.map(\.id))
            if let output = plan.output, !turnsDown(output) { full.insert(Self.everything(on: output)) }
            plan = new
            check()
            full = []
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
        guard !asleep, changes || plan.meters || !plan.held.isEmpty else {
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
            let source = Source(id: Self.everything(on: output), processes: [], playing: plan.playing, shapes: shapes, outputs: [output])
            if shapes && (plan.playing || turnsDown(output)) || plan.playing && plan.meters || lingers(strips[source.id], shapes) {
                wanted.append(source)
                run(source)
            }
        }
        for (output, playing) in plan.held where output != plan.output {
            let source = Source(id: Self.everything(on: output), processes: [], playing: playing, shapes: true, outputs: [output])
            wanted.append(source)
            run(source)
        }
        let ids = Set(wanted.map(\.id))
        for (id, strip) in strips where !ids.contains(id) { leave(strip, id) }
        settleOutputs()
        publish()
        watch()
    }

    /// Whether an output, or a source, is quieter here than it comes.
    private func turnsDown(_ output: AudioDeviceID) -> Bool {
        output == plan.output && plan.everything.gain < 1 || plan.volumes[output] ?? 1 < 1
    }
    private func turnsDown(_ source: Source) -> Bool {
        Self.isEverything(source.id) ? source.outputs.contains(where: turnsDown) : source.values.gain < 1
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
        if waking, !source.shapes || !turnsDown(source) { return }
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
                // While it plays the original goes on until everything is ready, unless that would be too
                // loud. Before it plays, it's muted from the start, so not even its first note gets through unchanged.
                let mutes = source.shapes && (!source.playing || turnsDown(source) && !full.contains(source.id))
                strip.input = try makeInput(source, mutes: mutes)
                strip.phase = mutes ? .taken : .listening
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
                guard !input.isWaiting, !waking else { return keepScope(strip, input: input) }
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
        guard Self.isEverything(source.id) else { return .apps(source.processes) }
        guard let uid = source.outputs.first.flatMap(CA.uid), !uid.isEmpty else { return nil }
        // Apps that were taken over are played by Amplura already, and itself it must not hear.
        let taken = strips.values.filter { !Self.isEverything($0.source.id) && $0.input?.mutes == true }.flatMap(\.source.processes)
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
        if plan.sources.contains(where: { $0.id == id }) || Self.isEverything(id) { look(after: 0.01) }
    }

    /// `deaf`: it's the listening that failed, so that starts over too.
    private func fail(_ strip: Strip, _ id: String, _ why: String, deaf: Bool = false) {
        strip.failures += 1
        log?("\(id): \(why), try \(strip.failures)")
        detach(strip, id)
        // What would be too loud stays muted until the next try, or is muted again right away.
        let holds = strip.failures < 5 && turnsDown(strip.source) && strip.input?.mutes == true
        if deaf || !holds {
            strip.input = nil
            strip.phase = .listening
        }
        strip.retryAt = Date() + (deaf && holds ? 0 : 0.2 * pow(2, Double(strip.failures - 1)))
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
            bus.add(source.id, ring: input.ring, round: input.round, sameClock: Self.isEverything(source.id), delay: wait, open: open)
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
        if let until = handovers[bus.device], bus.rounds < until { return look(after: 0.02) }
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
        handovers[bus.device] = bus.rounds + Int(0.1 * bus.format.rate) / max(1, bus.round) + 1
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
            levels = strips.reduce(into: [:]) { if let input = $1.value.input, !Self.isEverything($1.key) { $0[$1.key] = [input.chain.peak] } }
            if let output = plan.output {
                let strip = strips[Self.everything(on: output)], bus = buses[output]
                let peaks = [bus != nil && strip?.phase == .taken ? nil : strip?.input?.chain.peak, bus?.chain.peak].compactMap { $0 }
                if !peaks.isEmpty { levels[Self.everything] = peaks }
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
        // Outputs that are only kept turned down don't count: nobody is listening to them.
        let here = plan.output.map(Self.everything)
        let shaped = strips.values.filter { $0.source.shapes && (!Self.isEverything($0.source.id) || $0.source.id == here) }
        if let problem = shaped.compactMap(\.problem).first { set(.failed(problem)) }
        else if shaped.contains(where: { $0.source.playing && $0.input != nil }) { set(.playing) }
        else { set(plan.shapesEverything || !plan.others.isEmpty || !shaped.isEmpty ? .waiting : .off) }

        var routed = Playback.Routed()
        for strip in shaped where !Self.isEverything(strip.source.id) && strip.input?.mutes == true {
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
                fail(strip, id, "No sound is coming through", deaf: true)
                restart = true
            }
        }
        if restart { check() }
    }
}
