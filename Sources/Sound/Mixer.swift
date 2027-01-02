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
    /// The outputs that were muted for a while. Switching outputs meanwhile can make it more than one.
    @Published private(set) var mutedOutputs: Set<String> = []
    /// Apps that are turned down right now, for a call or because something else plays.
    @Published private(set) var quieted: Set<String> = []
    /// Turns the other apps down while one is in a call.
    @Published var quietsForCalls = false { didSet { save(); refreshQuiet() } }
    /// How far apps are turned down for a call, or while something else plays.
    @Published var quieter = Quieter.low { didSet { save(); replan() } }
    /// Plug-ins that couldn't be loaded.
    @Published private(set) var brokenUnits: Set<UUID> = []
    @Published var panelShortcut: Shortcut? { didSet { save(); registerShortcuts() } }
    /// For `SoundAction`.
    @Published var appShortcuts: [String: Shortcut] = [:] { didSet { save(); registerShortcuts() } }
    /// Outputs from the most wanted down. When one connects or leaves, the Mac plays on the first that's there.
    @Published private(set) var preferredOutputs: [PreferredOutput] = []
    /// Shortcuts that don't work because Amplura uses the same keys for something else, and for what.
    @Published private(set) var takenShortcuts: [String: String] = [:]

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
    private var fadeTimers: [String: DispatchWorkItem] = [:]
    private var rowTimer: DispatchWorkItem?
    private var saveTimer: DispatchWorkItem?
    private var muteTimers: [String: DispatchWorkItem] = [:]
    /// Outputs that were gone when their timed mute ended. They're unmuted when they come back.
    private var unmutesLater: Set<String> = []
    private var quietTimer: DispatchWorkItem?
    private var pendingQuiet: Set<String>?
    /// What outputs are called, by UID, to say which one an app or a group waits for while it isn't connected.
    private var outputNames: [String: String] = [:]
    private var recordingCheck: DispatchWorkItem?
    private let defaults: UserDefaults
    private var started = false
    /// A new plan is on its way.
    private var replanning = false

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
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let id = app?.bundleIdentifier { self?.startConfig(.app, id) }
        }
        replan()
    }

    func shutdown() {
        started = false  // a plan still on its way isn't sent after this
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
        refreshQuiet()
        replan()
        refreshRows()
    }

    func app(_ id: String) -> SoundApp? { activity.apps.first { $0.id == id } }

    /// Apps taken out of the list by hand. They leave at once, or when they stop, and are back the
    /// next time they play.
    @Published private(set) var leaving: Set<String> = []
    private var left: Set<String> = []

    private func refreshLeaving() {
        guard !leaving.isEmpty else { return }
        for app in activity.apps where leaving.contains(app.id) {
            if !app.isPlaying { left.insert(app.id) } else if left.contains(app.id) { left.remove(app.id); leaving.remove(app.id) }
        }
        left.formUnion(leaving.filter { id in !activity.apps.contains { $0.id == id } })
    }

    /// Favorites first, then what plays or did a minute ago, and what runs with its sound changed.
    private func refreshRows() {
        refreshLeaving()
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
            guard app.isPlaying || !leaving.contains(app.id) && (until > now || isChanged(app.id)) else { continue }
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
        let route = route(new)
        noteSpatial(id, was: settings(app: id).spatial, now: new.spatial, on: route.isEmpty ? [sound.current].compactMap { $0 } : route)
        let wasChanged = isChanged(id)
        apps[id] = new == SourceSettings() ? nil : new
        fading.remove(id)
        fadeTimers.removeValue(forKey: id)?.cancel()
        refreshQuiet()
        changed()
        if wasChanged != isChanged(id) { refreshRows() }
    }

    func editOutput(_ uid: String, _ change: (inout SourceSettings) -> Void) {
        var new = settings(output: uid)
        change(&new)
        guard new != settings(output: uid) else { return }
        noteSpatial("output:" + uid, was: settings(output: uid).spatial, now: new.spatial, on: device(uid).map { [$0] } ?? [])
        outputs[uid] = new == SourceSettings() ? nil : new
        changed()
    }

    private func changed() {
        loadUnits()
        replan()
        save()
    }

    /// Every app and output as it comes, keeping the list, groups and quick configs.
    func resetSound() {
        for id in timedMutes.keys where id != MixEngine.everything {
            muteTimers.removeValue(forKey: id)?.cancel()
            timedMutes[id] = nil
        }
        apps = [:]
        // Those Amplura does the volume for stay as loud as they are: a TV would jump to 100%.
        outputs = outputs.mapValues(\.withoutEffects)
            .filter { $0.value != SourceSettings() }
        fading = []
        sound.refreshVolume()
        refreshQuiet()
        changed()
        refreshRows()
    }

    /// Keeps an app in the list, or takes it out. Its volume and effects stay as they are.
    func toggleFavorite(_ row: Row) {
        if row.isFavorite { remove(row.id); return }
        favorites.append(FavoriteApp(id: row.id, name: row.name, path: row.path))
        leaving.remove(row.id)
        left.remove(row.id)
        refreshRows()
        save()
    }

    func remove(_ id: String) {
        favorites.removeAll { $0.id == id }
        left.remove(id)
        leaving.insert(id)
        refreshRows()
        save()
    }

    func addFavorite(path: String) {
        guard let bundle = Bundle(path: path) else { return }
        let id = bundle.bundleIdentifier ?? path
        guard !favorites.contains(where: { $0.id == id }) else { return }
        favorites.append(FavoriteApp(id: id, name: SoundApp.name(at: path), path: path))
        leaving.remove(id)
        left.remove(id)
        refreshRows()
        save()
    }

    func moveFavorite(_ id: String, by step: Int) {
        guard let i = favorites.firstIndex(where: { $0.id == id }), favorites.indices.contains(i + step) else { return }
        favorites.swapAt(i, i + step)
        refreshRows()
        save()
    }

    /// Saved again under the same name it replaces the old one. The built-in ones can't be replaced, so
    /// under the name of one of those it gets a number.
    @discardableResult
    func savePreset(_ preset: EQChoice) -> EQChoice {
        func isBuiltIn(_ name: String) -> Bool { EQChoice.builtIn.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
        var preset = preset
        if isBuiltIn(preset.name) {
            let name = preset.name
            preset.name = (2...).lazy.map { "\(name) \($0)" }.first { free in !isBuiltIn(free) && !self.presets.contains { $0.name == free } } ?? name
        }
        presets.removeAll { $0.name == preset.name }
        presets.append(preset)
        presets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        save()
        return preset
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
        if id == MixEngine.everything {
            guard let current = sound.current else { return }
            sound.setMuted(true)
            mutedOutputs.insert(current.uid)
        }
        muteTimers[id]?.cancel()
        timedMutes[id] = Date() + seconds
        let work = DispatchWorkItem { [weak self] in self?.endMute(id) }
        muteTimers[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        refreshQuiet()
        replan()
    }

    func endMute(_ id: String) {
        guard timedMutes[id] != nil else { return }
        muteTimers.removeValue(forKey: id)?.cancel()
        timedMutes[id] = nil
        if id == MixEngine.everything {
            unmutesLater.formUnion(mutedOutputs)
            mutedOutputs = []
            unmuteLeft()
        } else {
            fade([id])
            refreshQuiet()
        }
        replan()
    }

    /// Until when it's muted. For the Mac's output that's only while it plays on one that was muted.
    func mutedUntil(_ id: String) -> Date? {
        if id == MixEngine.everything, !mutedOutputs.contains(sound.current?.uid ?? "") { return nil }
        return timedMutes[id]
    }

    /// Unmutes the outputs whose timed mute is over, as far as they're connected.
    private func unmuteLeft() {
        for uid in unmutesLater {
            guard let target = device(uid) else { continue }
            unmutesLater.remove(uid)
            if target == sound.current {
                sound.setMuted(false)
            } else {
                sound.mute(target, false)
            }
        }
    }

    /// Their volume takes its time for a moment. They stay with Amplura until that's over.
    private func fade(_ ids: Set<String>) {
        fading.formUnion(ids)
        for id in ids {
            fadeTimers[id]?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.fadeTimers[id] = nil
                guard self.fading.remove(id) != nil else { return }
                self.replan()
            }
            fadeTimers[id] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
        }
    }

    /// Unmuting by hand ends the timer too, unless another output still waits for it.
    func mutedChanged(_ on: Bool) {
        if group != nil { replan() }  // the others go silent with it
        guard !on, let uid = sound.current?.uid, mutedOutputs.contains(uid) else { return }
        mutedOutputs.remove(uid)
        guard mutedOutputs.isEmpty else { return }
        muteTimers.removeValue(forKey: MixEngine.everything)?.cancel()
        timedMutes[MixEngine.everything] = nil
    }

    // MARK: Stepping back

    /// Who should be turned down with what plays now. An app that plays and listens is in a call.
    private var wantedQuiet: Set<String> {
        let playing = activity.apps.filter(\.isPlaying), inCall = playing.filter(\.isListening)
        return Set(playing.filter { app in
            let own = settings(app: app.id)
            if own.leaveAlone || app.isListening { return false }
            if quietsForCalls, !inCall.isEmpty { return true }
            return own.stepsBack && playing.contains { $0.id != app.id && !settings(app: $0.id).stepsBack && isHeard($0.id) }
        }.map(\.id))
    }

    /// Not muted here, for good or for a while.
    private func isHeard(_ id: String) -> Bool {
        let own = settings(app: id)
        return own.leaveAlone || timedMutes[id] == nil && !own.muted && own.volume > 0
    }

    /// A short sound isn't worth it, and neither is a short pause, so it waits a moment.
    private func refreshQuiet() {
        let wanted = wantedQuiet
        guard wanted != quieted else {
            quietTimer?.cancel()
            quietTimer = nil
            pendingQuiet = nil
            return
        }
        if quietTimer != nil, pendingQuiet == wanted { return }
        quietTimer?.cancel()
        pendingQuiet = wanted
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.quietTimer = nil
            self.pendingQuiet = nil
            let new = self.wantedQuiet, old = self.quieted
            guard new != old else { return }
            self.quieted = new
            self.fade(new.symmetricDifference(old))
            self.replan()
        }
        quietTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (wanted.isSubset(of: quieted) ? 2 : 1), execute: work)
    }

    // MARK: Groups

    /// Virtual devices come last, so they never lead.
    func connected(_ group: OutputGroup) -> [SoundDevice] {
        let members = group.members.compactMap { uid in (sound.devices + sound.hidden).first { $0.uid == uid } }
        return members.filter { !$0.isVirtual } + members.filter(\.isVirtual)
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
        let active = sound.current.flatMap { new.members.contains($0.uid) ? $0 : nil } ?? lead
        if active.id != sound.current?.id { sound.select(active) }
        if let volume = sound.ownVolume(active).map(Double.init) ?? (active.isDriver ? nil : settings(output: active.uid).volume) {
            for device in connected(new) where device.id != active.id && !device.isDriver {
                sound.setOwnVolume(device, volume)
            }
        }
        replan()
        save()
    }

    func saveGroup(_ new: OutputGroup) {
        if let i = groups.firstIndex(where: { $0.id == new.id }) { groups[i] = new } else { groups.append(new) }
        // The output it plays on was taken out: another one leads now.
        if group == new.id, let current = sound.current, !new.members.contains(current.uid) {
            if connected(new).isEmpty { group = nil } else { select(group: new.id) }
        }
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
        if group != nil || sound.current.map({ settings(output: $0.uid).fullSound }) == true { replan() }
        guard let currentGroup else { return }
        for device in connected(currentGroup) where device.id != sound.current?.id && !device.isDriver {
            sound.setOwnVolume(device, value)
        }
    }

    func outputChanged() {
        noteNames()
        unmuteLeft()
        if let currentGroup, let current = sound.current, !currentGroup.members.contains(current.uid) { group = nil }
        replan()
    }

    private func noteNames() {
        for device in sound.devices + sound.hidden { outputNames[device.uid] = AppModel.shared.buds.name(of: device) }
    }

    /// What an output is called that isn't connected right now, as far as that's known.
    func nameOfMissing(_ uid: String) -> String? {
        if let known = outputNames[uid] ?? preferredOutputs.first(where: { $0.uid == uid })?.name { return known.isEmpty ? nil : known }
        let name = BudsAudio.pairedName(uid: uid).map(BudsController.plain)
        outputNames[uid] = name ?? ""  // asked once
        return name
    }

    /// The names worth keeping: of outputs an app, a group or a quick config is set to.
    private var namesInUse: [String: String] {
        let routes = (Array(apps.values) + configs.flatMap { $0.setup.apps.values }).compactMap(\.route)
        let used = Set(routes + groups.flatMap(\.members))
        return outputNames.filter { used.contains($0.key) && !$0.value.isEmpty }
    }

    // MARK: The plan

    /// Where an app is sent, if it's sent anywhere that's connected.
    func route(_ settings: SourceSettings) -> [SoundDevice] {
        guard let route = settings.route else { return [] }
        if let group = groups.first(where: { $0.id == route }) { return connected(group) }
        return (sound.devices + sound.hidden).filter { $0.uid == route }
    }

    /// Sliders ask for this many times a second, so the engine gets one new plan per turn of the run loop.
    func replan() {
        guard started, !replanning else { return }
        replanning = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.replanning = false
            self.replanNow()
        }
    }

    private func replanNow() {
        guard started else { return }
        engine.apply(makePlan())
        if let source = Recorder.shared.source {
            if let scope = scope(recording: source) { Recorder.shared.update(scope) } else { stopRecordingIfQuit() }
        }
    }

    // MARK: 3D sound

    /// Apps whose own 3D is on but isn't used: 3D for everything, or the earbuds' own, already does it where they play.
    @Published private(set) var coveredBy3D: Set<String> = []
    /// The earbuds the Mac plays on make their own 3D audio now, so Amplura's isn't used there.
    @Published private(set) var earbuds3D = false
    /// What the app knows about the earbuds it controls: whether an output is them, and whether they make
    /// their own 3D audio now. Set by the app.
    var earbuds: (SoundDevice) -> (here: Bool, own3D: Bool) = { _ in (false, false) }
    /// Switches the earbuds' own 3D audio off. Set by the app.
    var stopEarbuds3D: () -> Void = {}

    /// What 3D Sound is made for: headphones and earbuds, not speakers.
    func isHeadphones(_ device: SoundDevice) -> Bool { device.isHeadphones || earbuds(device).here }

    /// Whether Amplura's 3D can be used on all of these: they're headphones, and not earbuds making their own.
    private func spatialAllowed(_ ids: [AudioObjectID]) -> Bool {
        let all = sound.devices + sound.hidden
        return !ids.isEmpty && ids.allSatisfy { id in
            guard let device = all.first(where: { $0.id == id }) else { return false }
            return isHeadphones(device) && !earbuds(device).own3D
        }
    }

    private func device(_ uid: String) -> SoundDevice? { (sound.devices + sound.hidden).first { $0.uid == uid } }

    /// Amplura's 3D for this output, switched on by hand. Only one 3D at a time: it takes over from the
    /// earbuds' own.
    func switchOn3D(output uid: String) {
        if settings(output: uid).spatial?.isOn == true {
            if let device = device(uid), earbuds(device).own3D { stopEarbuds3D() }
        } else {
            editOutput(uid) { var s = $0.spatial ?? .init(); s.on = true; if s.amount < 0.005 { s.amount = 1 }; $0.spatial = s }
        }
    }

    /// A choice for this output's 3D made by hand. It's meant to be heard, so unless it says otherwise the
    /// 3D is on after it, and takes over from the earbuds' own.
    func choose3D(output uid: String, _ change: (inout SourceSettings.Spatial) -> Void) {
        editOutput(uid) { $0.choose3D(change) }
        if settings(output: uid).spatial?.isOn == true { switchOn3D(output: uid) }
    }

    /// The earbuds' own 3D audio was switched on by hand: Amplura's for them goes off, so only one makes it.
    func earbuds3DSwitchedOn(_ device: SoundDevice) {
        guard settings(output: device.uid).spatial?.on == true else { return }
        editOutput(device.uid) { $0.spatial?.on = false }
    }
    /// 3D switched off stays ready this long, so switching it back is at once. Then the sound is let go.
    private static let spatialWarmth: TimeInterval = 300
    private var spatialOff: [String: Date] = [:]

    private func noteSpatial(_ key: String, was old: SourceSettings.Spatial?, now new: SourceSettings.Spatial?, on devices: [SoundDevice]) {
        let was = old?.isOn == true, now = new?.isOn == true
        if was && !now {
            spatialOff[key] = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.spatialWarmth + 1) { [weak self] in self?.replan() }
        } else if now {
            spatialOff[key] = nil
        }
        // Changed by hand and on: it takes over from the earbuds' own, so the sound isn't made 3D twice.
        if now, old != new, devices.contains(where: { earbuds($0).own3D }) { stopEarbuds3D() }
    }

    private func earbuds3DOn(_ ids: [AudioObjectID]) -> Bool {
        let all = sound.devices + sound.hidden
        return ids.contains { id in all.first { $0.id == id }.map { earbuds($0).own3D } ?? false }
    }

    /// 3D that's off is kept, silent, only while it was switched off a moment ago; otherwise nothing of it
    /// stays, nor the tap it needed.
    private func keepsSpatialWarm(_ key: String, _ values: inout ChainValues) {
        guard values.spatial != 0, values.spatialAmount == 0 else { return }
        if let off = spatialOff[key], Date().timeIntervalSince(off) < Self.spatialWarmth { return }
        values.spatial = 0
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
            let turnedDown = !own.fullSound ? 0 : sound.isSoftVolume ? OutputVolume.turnedDown(own.volume) : OutputVolume.turnedDown(current.id)
            // Amplura's part of the volume is only for outputs that have none. In a group each has its own.
            let playing = currentGroup.map { $0.members.contains(current.uid) ? connected($0) : [] } ?? [], together = playing.count > 1
            if together || !sound.isSoftVolume { own.volume = 1 }
            if together || !sound.isSoftMute { own.muted = false }
            plan.everything = own.values(boostGain: boost, turnedDown: turnedDown, spatial: spatialAllowed([current.id]))
            keepsSpatialWarm("output:" + current.uid, &plan.everything)
            plan.units = units(own)
            plan.shapesEverything = plan.everything.changesSound || !plan.units.isEmpty
            if together {
                plan.others = playing.map(\.id).filter { $0 != current.id }
                for device in playing {
                    let volume = groupVolume(device, leads: device == current)
                    if volume != 1 { plan.volumes[device.id] = volume }
                }
            }
        }
        var shaped: Set<AudioObjectID> = [], covered: Set<String> = []
        for app in activity.apps {
            let settings = settings(app: app.id)
            if settings.leaveAlone { plan.exempt += app.processes; continue }
            let natural = app.outputs.isEmpty ? [plan.output].compactMap { $0 } : app.outputs
            let routed = route(settings), route = routed.map(\.id), target = route.isEmpty ? natural : route
            var source = MixEngine.Source(id: app.id, processes: app.processes, playing: app.isPlaying, shapes: false)
            source.values = settings.values(boostGain: 1, silent: timedMutes[app.id] != nil, fade: fading.contains(app.id),
                                            quieter: quieted.contains(app.id) ? quieter.rawValue : 1, spatial: spatialAllowed(target))
            source.units = units(settings)
            source.outputs = target
            keepsSpatialWarm(app.id, &source.values)
            // 3D for everything already shapes it where the Mac plays: not twice. The app's own is let go,
            // with its tap if it needs nothing else, and comes back when that one is switched off.
            if plan.everything.spatial != 0, plan.everything.spatialAmount > 0, let main = plan.output, target.contains(main),
               source.values.spatial != 0 {
                source.values.spatial = 0
                source.values.spatialAmount = 0
            }
            if settings.spatial?.isOn == true, !settings.bypass, source.values.spatial == 0, spatialAllowed(target) || earbuds3DOn(target) {
                covered.insert(app.id)
            }
            source.shapes = source.values.changesSound || source.values.slow || !source.units.isEmpty || Set(target) != Set(natural)
            if source.shapes { shaped.formUnion(app.processes) }
            plan.sources.append(source)
        }
        if covered != coveredBy3D { coveredBy3D = covered }
        let ownHere = sound.current.map { earbuds($0).own3D } ?? false
        if ownHere != earbuds3D { earbuds3D = ownHere }
        let exempt = Set(plan.exempt)
        func plays(on output: AudioDeviceID) -> Bool {
            activity.playing.contains { $0.value.contains(output) && !shaped.contains($0.key) && !exempt.contains($0.key) }
        }
        if let output = plan.output { plan.playing = plays(on: output) }
        // Outputs without a volume of their own keep the one set here while the Mac plays elsewhere.
        for device in sound.devices + sound.hidden where device != sound.current && !device.isDriver {
            let volume = plan.others.contains(device.id) ? plan.volumes[device.id] ?? 1 : ownVolume(device)
            guard volume < 1 else { continue }
            plan.volumes[device.id] = volume
            plan.held[device.id] = plays(on: device.id)
        }
        return plan
    }

    /// How far Amplura turns down an output that has no volume or mute of its own.
    private func ownVolume(_ device: SoundDevice) -> Float {
        guard let own = outputs[device.uid], own.muted || own.volume < 1 else { return 1 }
        let soft = sound.soft(device)
        return soft.mute && own.muted ? 0 : soft.volume ? Float(SourceSettings.gain(own.volume)) : 1
    }

    /// How far Amplura turns down one output of the group. The one that leads has the volume and the mute
    /// for all of them.
    private func groupVolume(_ device: SoundDevice, leads: Bool) -> Float {
        if device.isDriver, !leads { return 1 }
        let soft = sound.soft(device)
        if sound.muted, soft.mute || !leads { return 0 }
        return soft.volume ? Float(SourceSettings.gain(sound.volume)) : 1
    }

    // MARK: Recording

    func record(_ id: String) {
        guard let scope = scope(recording: id) else { return }
        Recorder.shared.start(id, name: id == MixEngine.everything ? "Mac" : app(id)?.name ?? "App", scope: scope)
    }

    /// An app without sound may only be quiet for a while, as browsers are between two videos. Once it has
    /// quit, nothing comes any more and the recording ends.
    private func stopRecordingIfQuit() {
        recordingCheck?.cancel()
        recordingCheck = nil
        guard let id = Recorder.shared.source, id != MixEngine.everything, app(id) == nil else { return }
        guard isRunning(id) else { return Recorder.shared.stop() }
        let work = DispatchWorkItem { [weak self] in self?.stopRecordingIfQuit() }
        recordingCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    /// By its bundle ID, or where it is for an app without one.
    private func isRunning(_ id: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { !$0.isTerminated && ($0.bundleIdentifier == id || $0.bundleURL?.path == id) }
    }

    private func scope(recording id: String) -> TapInput.Scope? {
        if id != MixEngine.everything { return app(id).map { .apps($0.processes) } }
        let muted = activity.apps.filter { settings(app: $0.id).muted || timedMutes[$0.id] != nil }.flatMap(\.processes)
        // What Amplura plays is what the apps play already, so it would be in it twice.
        let own = CA.ownProcess().map { [$0] } ?? []
        return .all(except: (muted + activity.followers + own).sorted())
    }

    // MARK: Preferred outputs

    /// Where the Mac should play now that outputs came or went, if that's not where macOS went.
    func preferred(of list: [SoundDevice], before: [SoundDevice], now: SoundDevice?) -> SoundDevice? {
        guard preferredOutputs.count > 1, group == nil else { return nil }
        let came = list.filter { !before.contains($0) && !$0.isVirtual }, left = before.filter { !list.contains($0) }
        guard !came.isEmpty || left.contains(where: { $0.uid == sound.current?.uid }) else { return nil }
        let best = preferredOutputs.lazy.compactMap { wanted in list.first { $0.uid == wanted.uid } }.first
        return best == now ? nil : best
    }

    func setPreferred(_ new: [PreferredOutput]) { preferredOutputs = new; save() }

    // MARK: Shortcuts for sound

    /// The app a shortcut is for: the one in front if it plays, or else one that does.
    private var audible: SoundApp? {
        let playing = activity.apps.filter { $0.isPlaying && !settings(app: $0.id).leaveAlone }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return playing.first { $0.id == front } ?? playing.max { lastBegan($0.id) < lastBegan($1.id) }
    }

    private func lastBegan(_ id: String) -> Date { began[id] ?? .distantPast }

    func perform(_ action: SoundAction) {
        switch action {
        case .nextOutput: nextOutput()
        case .microphone:
            let input = InputController.shared
            guard input.canMute else { NSSound.beep(); return }
            input.toggleMute()
            tell(input.muted ? "mic.slash.fill" : "mic.fill", input.muted ? "Microphone Off" : "Microphone On", input.current?.name ?? "", tinted: !input.muted)
        case .up: editAudible { $0.volume = min(1, $0.volume + 1.0 / 16); $0.muted = false }
        case .down: editAudible { $0.volume = max(0, $0.volume - 1.0 / 16) }
        case .mute: editAudible(togglesMute: true) { $0.muted.toggle() }
        case .outputUp: changeOutput { $0.setVolume(min(1, $0.volume + 1.0 / 16)) }
        case .outputDown: changeOutput { if !$0.muted { $0.setVolume(max(0, $0.volume - 1.0 / 16)) } }
        case .outputMute: changeOutput { $0.toggleMute() }
        }
    }

    /// One of the keyboard's volume keys, where macOS can't do it.
    func press(_ press: VolumeKeys.Press) {
        let step = press.isFine ? 1.0 / 64 : 1.0 / 16
        switch press.key {
        case .up: changeOutput { $0.setVolume(min(1, $0.volume + step)) }
        case .down: changeOutput { if !$0.muted { $0.setVolume(max(0, $0.volume - step)) } }
        case .mute: if !press.repeats { perform(.outputMute) }
        }
    }

    private func changeOutput(_ change: (SoundController) -> Void) {
        guard let output = sound.current, sound.hasVolume else { NSSound.beep(); return }
        change(sound)
        tellVolume(output)
    }

    /// Shows how loud the Mac plays now, for changes made without the panel.
    func tellVolume(_ output: SoundDevice) {
        tell(sound.volumeSymbol, AppModel.shared.buds.name(of: output), sound.level.muted ? "Muted" : "\(sound.level.percent)%", tinted: !sound.level.muted)
    }

    private func editAudible(togglesMute: Bool = false, _ change: (inout SourceSettings) -> Void) {
        guard let app = audible else { NSSound.beep(); return }
        if timedMutes[app.id] != nil {
            endMute(app.id)
            if togglesMute {
                let now = settings(app: app.id)
                tell(now.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", app.name, now.muted ? "Muted" : "\(Int((now.level * 100).rounded()))%", tinted: !now.muted)
                return
            }
        }
        edit(app: app.id, change)
        let now = settings(app: app.id)
        tell(now.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", app.name, now.muted ? "Muted" : "\(Int((now.level * 100).rounded()))%", tinted: !now.muted)
    }

    /// What a shortcut did, as the one for noise modes shows it.
    private func tell(_ symbol: String, _ title: String, _ detail: String, tinted: Bool = true) {
        if AppModel.shared.showHUD { HUD.shared.show(symbol: symbol, title: title, detail: detail, tinted: tinted) }
    }

    /// The one after the current, of those in the panel.
    private func nextOutput() {
        let list = visibleOutputs.filter { !$0.isVirtual }  // where nothing might be heard
        guard list.count > (list.contains { $0 == sound.current } ? 1 : 0) else { NSSound.beep(); return }
        let next = list[((list.firstIndex { $0 == sound.current } ?? -1) + 1) % list.count], buds = AppModel.shared.buds
        select(next)
        tell(buds.symbol(for: next), buds.name(of: next), "Sound output")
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
                let stillWanted = (Array(self.apps.values) + Array(self.outputs.values)).flatMap(\.units).contains { $0.id == unit.id }
                guard stillWanted else { return }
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

    func saveConfig(id: String) {
        guard let i = configs.firstIndex(where: { $0.id == id }) else { return }
        configs[i].setup = currentSetup()
        save()
    }

    func apply(_ config: QuickConfig) {
        let setup = config.setup, input = InputController.shared, alerts = AlertController.shared
        apps = mergeAppBoost(setup.apps)
        outputs.merge(setup.outputs) { $1 }
        outputs = outputs.filter { $0.value != SourceSettings() }
        favorites = setup.favorites
        let restored = Set(favorites.map(\.id))
        leaving.subtract(restored)
        left.subtract(restored)
        fadeTimers.values.forEach { $0.cancel() }
        fadeTimers = [:]
        fading = []
        for unit in (Array(apps.values) + Array(outputs.values)).flatMap(\.units) { hosts[unit.id]?.use(unit.state) }
        if let id = setup.output {
            if let group = groups.first(where: { $0.id == id }) {
                select(group: id)
                if let volume = setup.outputVolume,
                   let active = sound.current.flatMap({ group.members.contains($0.uid) ? $0 : nil }) ?? connected(group).first {
                    if sound.ownVolume(active) != nil { sound.setOwnVolume(active, volume) }
                    else if !active.isDriver { outputs[active.uid, default: SourceSettings()].volume = volume }
                    volumeChanged(volume)
                }
            } else if let device = sound.devices.first(where: { $0.uid == id }) {
                select(device)
                if let volume = setup.outputVolume {
                    if sound.ownVolume(device) != nil { sound.setOwnVolume(device, volume) }
                    else { outputs[id, default: SourceSettings()].volume = volume }
                }
            }
        }
        sound.refreshVolume()
        if let device = input.devices.first(where: { $0.uid == setup.input }) {
            if device != input.current { input.select(device) }
            if let volume = setup.inputVolume { OutputVolume.set(device.id, Float(volume), kAudioObjectPropertyScopeInput) }
        }
        if let device = sound.devices.first(where: { $0.uid == setup.alerts }) { alerts.select(device) }
        if let volume = setup.alertVolume { alerts.setVolume(volume) }
        refreshQuiet()
        changed()
        refreshRows()
    }

    /// Something connected or opened. If a quick config waits for it, that's used a moment later, when
    /// macOS is done with its own switching.
    func startConfig(_ kind: QuickConfig.Start.Kind, _ id: String) {
        guard let config = configs.first(where: { $0.start?.kind == kind && $0.start?.id == id }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, let config = self.configs.first(where: { $0.id == config.id }),
                  config.start?.kind == kind, config.start?.id == id else { return }
            if kind == .output, !self.sound.devices.contains(where: { $0.uid == id }) { return }
            self.log?("quick config \(config.name): \(kind.rawValue) \(id)")
            self.apply(config)
        }
    }

    /// One thing starts one config, so another that had it lets it go.
    func setStart(_ start: QuickConfig.Start?, config id: String) {
        for i in configs.indices {
            if configs[i].id == id { configs[i].start = start }
            else if let start, configs[i].start?.kind == start.kind, configs[i].start?.id == start.id { configs[i].start = nil }
        }
        save()
    }

    func renameConfig(_ id: String, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard let i = configs.firstIndex(where: { $0.id == id }), !trimmed.isEmpty,
              configs[i].name != trimmed,
              !configs.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) else { return }
        configs[i].name = trimmed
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
        var wanted: [(key: String, name: String, shortcut: Shortcut, action: () -> Void)] = []
        if let panelShortcut { wanted.append(("panel", "Show or hide the panel", panelShortcut, { [weak self] in self?.onTogglePanel() })) }
        for action in SoundAction.allCases {
            guard let shortcut = appShortcuts[action.rawValue] else { continue }
            wanted.append((action.rawValue, action.fullTitle, shortcut, { [weak self] in self?.perform(action) }))
        }
        for config in configs {
            guard let shortcut = config.shortcut else { continue }
            wanted.append((config.id, config.name, shortcut, { [weak self] in self?.configs.first { $0.id == config.id }.map { self?.apply($0) } }))
        }
        registered = wanted.count
        var taken: [String: String] = [:]
        for (i, item) in wanted.enumerated() {
            let id = Self.firstShortcut + UInt32(i)
            if !HotKeyCenter.shared.register(id: id, name: item.name, shortcut: item.shortcut, action: item.action) {
                taken[item.key] = HotKeyCenter.shared.user(of: item.shortcut) ?? ""
            }
        }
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
        var quietsForCalls: Bool?
        var quieter: Quieter?
        var outputNames: [String: String]?

        init(apps: [String: SourceSettings]? = nil, outputs: [String: SourceSettings]? = nil, favorites: [FavoriteApp]? = nil,
             groups: [OutputGroup]? = nil, group: String? = nil, presets: [EQChoice]? = nil, configs: [QuickConfig]? = nil,
             hidden: [String]? = nil, panelShortcut: Shortcut? = nil, appShortcuts: [String: Shortcut]? = nil,
             preferred: [PreferredOutput]? = nil, quietsForCalls: Bool? = nil, quieter: Quieter? = nil,
             outputNames: [String: String]? = nil) {
            self.apps = apps; self.outputs = outputs; self.favorites = favorites; self.groups = groups; self.group = group
            self.presets = presets; self.configs = configs; self.hidden = hidden; self.panelShortcut = panelShortcut
            self.appShortcuts = appShortcuts; self.preferred = preferred; self.quietsForCalls = quietsForCalls; self.quieter = quieter
            self.outputNames = outputNames
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            apps = try? c.decodeIfPresent([String: SourceSettings].self, forKey: .apps)
            outputs = try? c.decodeIfPresent([String: SourceSettings].self, forKey: .outputs)
            favorites = try? c.decodeIfPresent([FavoriteApp].self, forKey: .favorites)
            groups = try? c.decodeIfPresent([OutputGroup].self, forKey: .groups)
            group = try? c.decodeIfPresent(String.self, forKey: .group)
            presets = try? c.decodeIfPresent([EQChoice].self, forKey: .presets)
            configs = try? c.decodeIfPresent([QuickConfig].self, forKey: .configs)
            hidden = try? c.decodeIfPresent([String].self, forKey: .hidden)
            panelShortcut = try? c.decodeIfPresent(Shortcut.self, forKey: .panelShortcut)
            appShortcuts = try? c.decodeIfPresent([String: Shortcut].self, forKey: .appShortcuts)
            preferred = try? c.decodeIfPresent([PreferredOutput].self, forKey: .preferred)
            quietsForCalls = try? c.decodeIfPresent(Bool.self, forKey: .quietsForCalls)
            quieter = try? c.decodeIfPresent(Quieter.self, forKey: .quieter)
            outputNames = try? c.decodeIfPresent([String: String].self, forKey: .outputNames)
        }
    }
    private static let key = "mixer"

    /// Up to 3.2.3 an app had a boost of its own, which settings and quick configs saved then still have.
    /// Now Extra loud does that, set so the app plays as loud as before.
    private func mergeAppBoost(_ apps: [String: SourceSettings]) -> [String: SourceSettings] {
        let strength = BoostStrength(rawValue: defaults.double(forKey: "boostStrength")) ?? .p150
        return apps.mapValues { $0.boost ? $0.mergingBoost(strength.gain) : $0 }
    }

    private func restore() {
        let saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        apps = mergeAppBoost(saved?.apps ?? [:])
        outputs = saved?.outputs ?? [:]
        groups = saved?.groups ?? []
        group = saved?.group
        presets = saved?.presets ?? []
        configs = saved?.configs ?? []
        hiddenOutputs = Set(saved?.hidden ?? [])
        panelShortcut = saved?.panelShortcut
        appShortcuts = saved?.appShortcuts ?? [:]
        preferredOutputs = saved?.preferred ?? []
        quietsForCalls = saved?.quietsForCalls ?? false
        quieter = saved?.quieter ?? .low
        outputNames = saved?.outputNames ?? [:]
        favorites = saved?.favorites ?? Self.commonApps()
        loadUnits()
        refreshRows()
    }

    /// To begin with: the apps on this Mac that people usually listen to.
    private static func commonApps() -> [FavoriteApp] {
        ["com.apple.Music", "com.spotify.client", "com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser", "org.mozilla.firefox",
         "com.hnc.Discord", "us.zoom.xos", "com.microsoft.teams2", "net.whatsapp.WhatsApp", "org.videolan.vlc"].compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map {
                FavoriteApp(id: id, name: SoundApp.name(at: $0.path), path: $0.path)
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
        noteNames()  // the buds may have said by now which model they are
        let saved = Saved(apps: apps, outputs: outputs, favorites: favorites, groups: groups, group: group, presets: presets,
                          configs: configs, hidden: hiddenOutputs.sorted(), panelShortcut: panelShortcut,
                          appShortcuts: appShortcuts, preferred: preferredOutputs, quietsForCalls: quietsForCalls, quieter: quieter,
                          outputNames: namesInUse)
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.key) }
    }
}

struct PreferredOutput: Codable, Equatable, Identifiable {
    var uid: String
    var name: String
    var id: String { uid }
}

/// What's left of an app's level while it steps back.
enum Quieter: Double, Codable, CaseIterable, Identifiable {
    case half = 0.5, low = 0.3, silent = 0
    var id: Double { rawValue }
    var title: String {
        switch self {
        case .half: "A little"
        case .low: "A lot"
        case .silent: "Silent"
        }
    }
}

/// What a shortcut can do to the sound.
enum SoundAction: String, CaseIterable, Identifiable {
    case nextOutput, microphone, up, down, mute, outputUp, outputDown, outputMute
    /// The ones for whichever app is playing.
    static let playing: [SoundAction] = [.up, .down, .mute]
    /// The keyboard's volume keys do nothing on outputs without a volume of their own. These always work.
    static let output: [SoundAction] = [.outputUp, .outputDown, .outputMute, .nextOutput]
    var id: String { rawValue }
    var title: String {
        switch self {
        case .nextOutput: "Switch to the next output"
        case .microphone: "Mute the microphone"
        case .up, .outputUp: "Louder"
        case .down, .outputDown: "Quieter"
        case .mute, .outputMute: "Mute"
        }
    }
    /// The same where it isn't clear what it's about.
    var fullTitle: String {
        switch self {
        case .nextOutput, .microphone: title
        case .up, .down, .mute: "\(title): the app that's playing"
        case .outputUp, .outputDown, .outputMute: "\(title): the Mac's output"
        }
    }
    var symbol: String {
        switch self {
        case .nextOutput: "hifispeaker.2"
        case .microphone: "mic.slash"
        case .up, .outputUp: "speaker.plus"
        case .down, .outputDown: "speaker.minus"
        case .mute, .outputMute: "speaker.slash"
        }
    }
}

extension ChainValues {
    /// Anything that can be heard.
    var changesSound: Bool {
        gain != 1 || preamp != 1 || ll != 1 || rr != 1 || lr != 0 || rl != 0 || !filters.isEmpty || even > 0 || cross > 0 || spatial != 0
    }
}
