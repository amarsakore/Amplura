import AppKit
import Combine
import CoreAudio
import Foundation

/// One app's or output's settings for the views, which follow only those they show.
final class SourceState: ObservableObject {
    @Published fileprivate(set) var settings: SourceSettings
    fileprivate init(_ settings: SourceSettings) { self.settings = settings }
}

/// What's done to each app's sound and to everything on each output, and the setups saved from it.
/// It keeps the settings, and tells the engine what they come down to with what plays right now.
final class Mixer: ObservableObject {
    static let shared = Mixer()

    /// One line in the list of apps.
    struct Row: Identifiable, Equatable {
        let id: String
        let name: String
        let path: String?
        let isFavorite: Bool
        let isRunning: Bool
        let isPlaying: Bool
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var activity = SoundActivity()
    /// Sliders change these many times a second, so they don't count as a change of the mixer:
    /// views follow `state(app:)` and `state(output:)`.
    private(set) var apps: [String: SourceSettings] = [:] { didSet { Self.update(appStates, apps) } }
    /// By the output's UID, so each keeps its own equalizer.
    private(set) var outputs: [String: SourceSettings] = [:] { didSet { Self.update(outputStates, outputs) } }
    private var appStates: [String: SourceState] = [:]
    private var outputStates: [String: SourceState] = [:]
    @Published private(set) var favorites: [FavoriteApp] = []
    @Published private(set) var groups: [OutputGroup] = []
    /// The group the Mac plays to, if it's one.
    @Published private(set) var group: String?
    @Published private(set) var presets: [EQChoice] = []
    @Published private(set) var configs: [QuickConfig] = []
    @Published private(set) var hiddenOutputs: Set<String> = []
    /// Muted for a while, until when. The Mac's output is `MixEngine.everything`.
    @Published private(set) var timedMutes: [String: Date] = [:]
    /// Plug-ins that couldn't be loaded.
    @Published private(set) var brokenUnits: Set<UUID> = []
    @Published var panelShortcut: Shortcut? { didSet { save(); registerShortcuts() } }
    /// For the volume of whichever app is playing.
    @Published var appShortcuts: [String: Shortcut] = [:] { didSet { save(); registerShortcuts() } }
    /// Outputs from the most wanted down. When one connects or leaves, the Mac plays on the first that's there.
    @Published private(set) var preferredOutputs: [PreferredOutput] = []
    /// Shortcuts another app has.
    @Published private(set) var takenShortcuts: Set<String> = []

    var onTogglePanel: () -> Void = {}
    /// What the engine does, for the packet log in developer mode. Not on the main thread.
    var log: ((String) -> Void)? { didSet { engine.log = log } }
    /// The big panel is open, so levels are shown.
    var showsMeters = false { didSet { if showsMeters != oldValue { replan() } } }

    let engine = MixEngine()
    private let monitor = SoundAppMonitor()
    private var sound: SoundController { .shared }
    private var hosts: [UUID: UnitHost] = [:]
    private var loading: Set<UUID> = []
    private var lastPlayed: [String: Date] = [:]
    private var began: [String: Date] = [:]
    private var fading: Set<String> = []
    private var rowTimer: DispatchWorkItem?
    private var saveTimer: DispatchWorkItem?
    private var muteTimers: [String: DispatchWorkItem] = [:]
    private let defaults: UserDefaults
    private var started = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        restore()
        engine.onState = { SoundController.shared.engineChanged($0) }
    }

    func start() {
        guard !started else { return }
        started = true
        monitor.onChange = { [weak self] in self?.update($0) }
        monitor.start()
        NotificationCenter.default.addObserver(forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main) { [weak self] _ in self?.registerShortcuts() }
        replan()
    }

    func shutdown() {
        Recorder.shared.stop(wait: true)
        collectUnitStates()
        saveNow()
        engine.shutdown()
    }

    func recheck() { engine.recheck() }

    // MARK: What plays

    func update(_ new: SoundActivity) {
        let now = Date()
        for app in new.apps where app.isPlaying {
            lastPlayed[app.id] = now
            if self.app(app.id)?.isPlaying != true { began[app.id] = now }
        }
        for app in activity.apps where app.isPlaying { lastPlayed[app.id] = now }  // until just now
        activity = new
        replan()
        refreshRows()
    }

    func app(_ id: String) -> SoundApp? { activity.apps.first { $0.id == id } }

    /// Favorites first, then what plays or did a minute ago, and what runs with its sound changed.
    private func refreshRows() {
        let known = Dictionary(activity.apps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), now = Date()
        var new = favorites.map {
            Row(id: $0.id, name: known[$0.id]?.name ?? $0.name, path: known[$0.id]?.path ?? $0.path, isFavorite: true,
                isRunning: known[$0.id] != nil, isPlaying: known[$0.id]?.isPlaying ?? false)
        }
        var next: Date?
        let others = activity.apps.filter { app in !favorites.contains { $0.id == app.id } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for app in others {
            let until = lastPlayed[app.id].map { $0 + 60 } ?? .distantPast
            guard app.isPlaying || until > now || isChanged(app.id) else { continue }
            if !app.isPlaying, until > now { next = min(next ?? until, until) }
            new.append(Row(id: app.id, name: app.name, path: app.path, isFavorite: false, isRunning: true, isPlaying: app.isPlaying))
        }
        if new != rows { rows = new }
        rowTimer?.cancel()
        rowTimer = nil
        if let next {
            let work = DispatchWorkItem { [weak self] in self?.refreshRows() }
            rowTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + next.timeIntervalSince(now) + 0.1, execute: work)
        }
    }

    // MARK: Settings

    func settings(app id: String) -> SourceSettings { apps[id] ?? SourceSettings() }
    func settings(output uid: String) -> SourceSettings { outputs[uid] ?? SourceSettings() }
    private func isChanged(_ id: String) -> Bool { apps[id].map { $0 != SourceSettings() } ?? false }

    func state(app id: String) -> SourceState {
        if let state = appStates[id] { return state }
        let state = SourceState(settings(app: id))
        appStates[id] = state
        return state
    }

    func state(output uid: String) -> SourceState {
        if let state = outputStates[uid] { return state }
        let state = SourceState(settings(output: uid))
        outputStates[uid] = state
        return state
    }

    private static func update(_ states: [String: SourceState], _ all: [String: SourceSettings]) {
        for (id, state) in states {
            let new = all[id] ?? SourceSettings()
            if new != state.settings { state.settings = new }
        }
    }

    func edit(app id: String, _ change: (inout SourceSettings) -> Void) {
        var new = settings(app: id)
        change(&new)
        guard new != settings(app: id) else { return }
        let wasChanged = isChanged(id)
        apps[id] = new == SourceSettings() ? nil : new
        fading.remove(id)
        changed()
        if wasChanged != isChanged(id) { refreshRows() }
    }

    func editOutput(_ uid: String, _ change: (inout SourceSettings) -> Void) {
        var new = settings(output: uid)
        change(&new)
        guard new != settings(output: uid) else { return }
        outputs[uid] = new == SourceSettings() ? nil : new
        changed()
    }

    private func changed() {
        loadUnits()
        replan()
        save()
    }

    func toggleFavorite(_ row: Row) {
        if row.isFavorite { favorites.removeAll { $0.id == row.id } }
        else { favorites.append(FavoriteApp(id: row.id, name: row.name, path: row.path)) }
        refreshRows()
        save()
    }

    func addFavorite(path: String) {
        guard let bundle = Bundle(path: path) else { return }
        let id = bundle.bundleIdentifier ?? path
        guard !favorites.contains(where: { $0.id == id }) else { return }
        let name = FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
        favorites.append(FavoriteApp(id: id, name: name, path: path))
        refreshRows()
        save()
    }

    func moveFavorite(_ id: String, by step: Int) {
        guard let i = favorites.firstIndex(where: { $0.id == id }), favorites.indices.contains(i + step) else { return }
        favorites.swapAt(i, i + step)
        refreshRows()
        save()
    }

    func savePreset(_ preset: EQChoice) {
        presets.removeAll { $0.name == preset.name }
        presets.append(preset)
        presets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        save()
    }

    func deletePreset(_ name: String) { presets.removeAll { $0.name == name }; save() }

    func setHidden(_ uid: String, _ hidden: Bool) {
        if hidden { hiddenOutputs.insert(uid) } else { hiddenOutputs.remove(uid) }
        save()
    }

    /// What there is to choose from: all outputs but the hidden ones, unless one is in use.
    var visibleOutputs: [SoundDevice] { sound.devices.filter { !hiddenOutputs.contains($0.uid) || $0 == sound.current } }

    // MARK: Muted for a while

    /// For an app, or for the Mac's whole output with `MixEngine.everything`. The sound fades back in.
    func mute(_ id: String, for seconds: TimeInterval) {
        muteTimers[id]?.cancel()
        timedMutes[id] = Date() + seconds
        if id == MixEngine.everything { sound.setMuted(true) }
        let work = DispatchWorkItem { [weak self] in self?.endMute(id) }
        muteTimers[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        timedMutes[id] = Date() + seconds
        replan()
    }

    func endMute(_ id: String) {
        guard timedMutes[id] != nil else { return }
        muteTimers.removeValue(forKey: id)?.cancel()
        timedMutes[id] = nil
        if id == MixEngine.everything {
            sound.setMuted(false)
        } else {
            fading.insert(id)  // it stays with Amplura until it's back to how it was
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                if self?.fading.remove(id) != nil { self?.replan() }
            }
        }
        replan()
    }

    /// Unmuting by hand ends the timer too.
    func mutedChanged(_ on: Bool) {
        guard !on, timedMutes[MixEngine.everything] != nil else { return }
        muteTimers.removeValue(forKey: MixEngine.everything)?.cancel()
        timedMutes[MixEngine.everything] = nil
    }

    // MARK: Groups

    /// Loopback devices come last, so they never lead.
    func connected(_ group: OutputGroup) -> [SoundDevice] {
        [sound.devices, sound.loopbacks].flatMap { list in group.members.compactMap { uid in list.first { $0.uid == uid } } }
    }

    var currentGroup: OutputGroup? { group.flatMap { id in groups.first { $0.id == id } } }

    func select(_ device: SoundDevice) {
        group = nil
        sound.select(device)
        replan()
        save()
    }

    func select(group id: String) {
        guard let new = groups.first(where: { $0.id == id }), let lead = connected(new).first else { return }
        group = id
        if !(sound.current.map { new.members.contains($0.uid) } ?? false) { sound.select(lead) }
        volumeChanged(sound.volume)
        replan()
        save()
    }

    func saveGroup(_ new: OutputGroup) {
        if let i = groups.firstIndex(where: { $0.id == new.id }) { groups[i] = new } else { groups.append(new) }
        replan()
        save()
    }

    func deleteGroup(_ id: String) {
        groups.removeAll { $0.id == id }
        if group == id { group = nil }
        for (app, settings) in apps where settings.route == id { apps[app]?.route = nil }
        replan()
        save()
    }

    /// The whole group follows the volume of the one that leads.
    func volumeChanged(_ value: Double) {
        if let uid = sound.current?.uid, settings(output: uid).fullSound { replan() }
        guard let currentGroup else { return }
        // A loopback device passes the sound on as it is.
        for device in connected(currentGroup) where device.id != sound.current?.id && !sound.loopbacks.contains(device) {
            OutputVolume.set(device.id, Float(value))
        }
    }

    func outputChanged() {
        if let currentGroup, let current = sound.current, !currentGroup.members.contains(current.uid) { group = nil }
        replan()
    }

    // MARK: The plan

    /// Where an app is sent, if it's sent anywhere that's connected.
    func route(_ settings: SourceSettings) -> [SoundDevice] {
        guard let route = settings.route else { return [] }
        if let group = groups.first(where: { $0.id == route }) { return connected(group) }
        return (sound.devices + sound.loopbacks).filter { $0.uid == route }
    }

    func replan() {
        guard started else { return }
        engine.apply(makePlan())
        if let source = Recorder.shared.source { scope(recording: source).map(Recorder.shared.update) }
    }

    func makePlan() -> MixEngine.Plan {
        var plan = MixEngine.Plan()
        plan.output = sound.current?.id
        plan.meters = showsMeters
        plan.exempt = activity.followers
        let boost = sound.strength.gain
        if let current = sound.current {
            var own = settings(output: current.uid)
            own.boost = sound.isBoostOn
            own.route = nil
            own.overdrive.on = false
            // Amplura's part of the volume is only for outputs that have none.
            if OutputVolume.get(current.id) != nil { own.volume = 1; own.muted = false }
            plan.everything = own.values(boostGain: boost, turnedDown: own.fullSound ? OutputVolume.turnedDown(current.id) : 0)
            plan.units = units(own)
            plan.shapesEverything = plan.everything.changesSound || !plan.units.isEmpty
            if let currentGroup { plan.others = connected(currentGroup).map(\.id).filter { $0 != current.id } }
        }
        var shaped: Set<AudioObjectID> = []
        for app in activity.apps {
            let settings = settings(app: app.id)
            if settings.leaveAlone { plan.exempt += app.processes; continue }
            let natural = app.outputs.isEmpty ? [plan.output].compactMap { $0 } : app.outputs
            let route = route(settings).map(\.id), target = route.isEmpty ? natural : route
            var source = MixEngine.Source(id: app.id, processes: app.processes, playing: app.isPlaying, shapes: false)
            source.values = settings.values(boostGain: boost, silent: timedMutes[app.id] != nil, fade: fading.contains(app.id))
            source.units = units(settings)
            source.outputs = target
            source.shapes = source.values.changesSound || source.values.slow || !source.units.isEmpty || Set(target) != Set(natural)
            if source.shapes { shaped.formUnion(app.processes) }
            plan.sources.append(source)
        }
        if let output = plan.output {
            let exempt = Set(plan.exempt)
            plan.playing = activity.playing.contains { $0.value.contains(output) && !shaped.contains($0.key) && !exempt.contains($0.key) }
        }
        return plan
    }

    // MARK: Recording

    func record(_ id: String) {
        guard let scope = scope(recording: id) else { return }
        Recorder.shared.start(id, name: id == MixEngine.everything ? "Mac" : app(id)?.name ?? "App", scope: scope)
    }

    private func scope(recording id: String) -> TapInput.Scope? {
        if id != MixEngine.everything { return app(id).map { .apps($0.processes) } }
        let muted = activity.apps.filter { settings(app: $0.id).muted || timedMutes[$0.id] != nil }.flatMap(\.processes)
        return .all(except: (muted + activity.followers).sorted())
    }

    // MARK: Preferred outputs

    /// Where the Mac should play now that outputs came or went, if that's not where macOS went.
    func preferred(of list: [SoundDevice], before: [SoundDevice], now: SoundDevice?) -> SoundDevice? {
        guard preferredOutputs.count > 1, group == nil else { return nil }
        let came = list.filter { !before.contains($0) }, left = before.filter { !list.contains($0) }
        guard !came.isEmpty || left.contains(where: { $0.uid == sound.current?.uid }) else { return nil }
        let best = preferredOutputs.lazy.compactMap { wanted in list.first { $0.uid == wanted.uid } }.first
        return best == now ? nil : best
    }

    func setPreferred(_ new: [PreferredOutput]) { preferredOutputs = new; save() }

    // MARK: The volume of what's playing

    /// The app a shortcut is for: the one in front if it plays, or else one that does.
    private var audible: SoundApp? {
        let playing = activity.apps.filter { $0.isPlaying && !settings(app: $0.id).leaveAlone }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return playing.first { $0.id == front } ?? playing.max { lastBegan($0.id) < lastBegan($1.id) }
    }

    private func lastBegan(_ id: String) -> Date { began[id] ?? .distantPast }

    func perform(_ action: AppVolumeAction) {
        guard let app = audible else { NSSound.beep(); return }
        edit(app: app.id) { settings in
            switch action {
            case .up: settings.volume = min(1, settings.volume + 1.0 / 16); settings.muted = false
            case .down: settings.volume = max(0, settings.volume - 1.0 / 16)
            case .mute: settings.muted.toggle()
            }
        }
    }

    // MARK: Plug-ins

    private func units(_ settings: SourceSettings) -> [UnitHost] {
        settings.bypass ? [] : settings.units.filter(\.on).compactMap { hosts[$0.id] }
    }

    private func loadUnits() {
        let wanted = (Array(apps.values) + Array(outputs.values)).flatMap(\.units), ids = Set(wanted.map(\.id))
        for id in Set(hosts.keys).subtracting(ids) { hosts[id] = nil }
        for unit in wanted where hosts[unit.id] == nil && !loading.contains(unit.id) && !brokenUnits.contains(unit.id) && unit.on {
            loading.insert(unit.id)
            UnitHost.load(unit) { [weak self] host in
                guard let self else { return }
                self.loading.remove(unit.id)
                if let host { self.hosts[unit.id] = host } else { self.brokenUnits.insert(unit.id) }
                self.objectWillChange.send()
                self.replan()
            }
        }
    }

    func host(_ id: UUID) -> UnitHost? { hosts[id] }

    /// Plug-ins don't say when they were changed, so they're asked at the moments that count.
    func collectUnitStates() {
        func update(_ settings: inout SourceSettings) {
            for i in settings.units.indices { if let state = hosts[settings.units[i].id]?.state { settings.units[i].state = state } }
        }
        for id in apps.keys where apps[id]?.units.isEmpty == false { update(&apps[id]!) }
        for id in outputs.keys where outputs[id]?.units.isEmpty == false { update(&outputs[id]!) }
        save()
    }

    // MARK: Quick configs

    private func currentSetup() -> QuickConfig.Setup {
        collectUnitStates()
        let input = InputController.shared, alerts = AlertController.shared
        return .init(output: group ?? sound.current?.uid, outputVolume: sound.hasVolume ? sound.volume : nil,
                     input: input.current?.uid, inputVolume: input.hasVolume ? input.volume : nil,
                     alerts: alerts.current?.uid, alertVolume: alerts.volume, apps: apps,
                     outputs: outputs.merging(sound.devices.filter { outputs[$0.uid] == nil }.map { ($0.uid, SourceSettings()) }) { a, _ in a },
                     favorites: favorites)
    }

    func saveConfig(name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if let i = configs.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { configs[i].setup = currentSetup() }
        else { configs.append(QuickConfig(name: name, setup: currentSetup())) }
        save()
    }

    func apply(_ config: QuickConfig) {
        let setup = config.setup, input = InputController.shared, alerts = AlertController.shared
        apps = setup.apps
        outputs.merge(setup.outputs) { $1 }
        outputs = outputs.filter { $0.value != SourceSettings() }
        favorites = setup.favorites
        if let id = setup.output {
            if groups.contains(where: { $0.id == id }) { select(group: id) }
            else if let device = sound.devices.first(where: { $0.uid == id }) {
                select(device)
                if let volume = setup.outputVolume {
                    if OutputVolume.get(device.id) != nil { OutputVolume.set(device.id, Float(volume)) } else { outputs[id, default: SourceSettings()].volume = volume }
                }
            }
        }
        if let device = input.devices.first(where: { $0.uid == setup.input }) {
            if device != input.current { input.select(device) }
            if let volume = setup.inputVolume { OutputVolume.set(device.id, Float(volume), kAudioObjectPropertyScopeInput) }
        }
        if let device = sound.devices.first(where: { $0.uid == setup.alerts }) { alerts.select(device) }
        if let volume = setup.alertVolume { alerts.setVolume(volume) }
        changed()
        refreshRows()
    }

    func renameConfig(_ id: String, _ name: String) {
        guard let i = configs.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        configs[i].name = name
        save()
    }

    func setShortcut(_ shortcut: Shortcut?, config id: String) {
        guard let i = configs.firstIndex(where: { $0.id == id }) else { return }
        configs[i].shortcut = shortcut
        save()
        registerShortcuts()
    }

    func deleteConfig(_ id: String) { configs.removeAll { $0.id == id }; save(); registerShortcuts() }

    // MARK: Shortcuts

    /// The buds' shortcuts have the numbers below these.
    private static let firstShortcut: UInt32 = 1000
    private var registered = 0

    func registerShortcuts() {
        for i in 0..<registered { HotKeyCenter.shared.unregister(id: Self.firstShortcut + UInt32(i)) }
        var wanted: [(key: String, shortcut: Shortcut, action: () -> Void)] = []
        if let panelShortcut { wanted.append(("panel", panelShortcut, { [weak self] in self?.onTogglePanel() })) }
        for action in AppVolumeAction.allCases {
            guard let shortcut = appShortcuts[action.rawValue] else { continue }
            wanted.append((action.rawValue, shortcut, { [weak self] in self?.perform(action) }))
        }
        for config in configs {
            guard let shortcut = config.shortcut else { continue }
            wanted.append((config.id, shortcut, { [weak self] in self?.configs.first { $0.id == config.id }.map { self?.apply($0) } }))
        }
        registered = wanted.count
        var taken: Set<String> = []
        for (i, item) in wanted.enumerated()
        where !HotKeyCenter.shared.register(id: Self.firstShortcut + UInt32(i), shortcut: item.shortcut, action: item.action) { taken.insert(item.key) }
        if taken != takenShortcuts { takenShortcuts = taken }
    }

    // MARK: Saving

    private struct Saved: Codable {
        var apps: [String: SourceSettings]?
        var outputs: [String: SourceSettings]?
        var favorites: [FavoriteApp]?
        var groups: [OutputGroup]?
        var group: String?
        var presets: [EQChoice]?
        var configs: [QuickConfig]?
        var hidden: [String]?
        var panelShortcut: Shortcut?
        var appShortcuts: [String: Shortcut]?
        var preferred: [PreferredOutput]?
    }
    private static let key = "mixer"

    private func restore() {
        let saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        apps = saved?.apps ?? [:]
        outputs = saved?.outputs ?? [:]
        groups = saved?.groups ?? []
        group = saved?.group
        presets = saved?.presets ?? []
        configs = saved?.configs ?? []
        hiddenOutputs = Set(saved?.hidden ?? [])
        panelShortcut = saved?.panelShortcut
        appShortcuts = saved?.appShortcuts ?? [:]
        preferredOutputs = saved?.preferred ?? []
        favorites = saved?.favorites ?? Self.commonApps()
        loadUnits()
        refreshRows()
    }

    /// To begin with: the apps on this Mac that people usually listen to.
    private static func commonApps() -> [FavoriteApp] {
        ["com.apple.Music", "com.spotify.client", "com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser", "org.mozilla.firefox",
         "com.hnc.Discord", "us.zoom.xos", "com.microsoft.teams2", "net.whatsapp.WhatsApp", "org.videolan.vlc"].compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map {
                FavoriteApp(id: id, name: FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: ""), path: $0.path)
            }
        }.prefix(4).map { $0 }
    }

    /// Sliders change things many times a second; writing waits until they rest.
    private func save() {
        saveTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func saveNow() {
        saveTimer?.cancel()
        saveTimer = nil
        let saved = Saved(apps: apps, outputs: outputs, favorites: favorites, groups: groups, group: group, presets: presets,
                          configs: configs, hidden: hiddenOutputs.sorted(), panelShortcut: panelShortcut,
                          appShortcuts: appShortcuts, preferred: preferredOutputs)
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.key) }
    }
}

struct PreferredOutput: Codable, Equatable, Identifiable {
    var uid: String
    var name: String
    var id: String { uid }
}

enum AppVolumeAction: String, CaseIterable, Identifiable {
    case up, down, mute
    var id: String { rawValue }
    var title: String {
        switch self {
        case .up: "Playing app louder"
        case .down: "Playing app quieter"
        case .mute: "Mute the playing app"
        }
    }
    var symbol: String {
        switch self {
        case .up: "speaker.plus"
        case .down: "speaker.minus"
        case .mute: "speaker.slash"
        }
    }
}

extension ChainValues {
    /// Anything that can be heard.
    var changesSound: Bool {
        gain != 1 || preamp != 1 || ll != 1 || rr != 1 || lr != 0 || rl != 0 || !filters.isEmpty
    }
}
