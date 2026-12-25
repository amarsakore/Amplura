import AppKit
import IOBluetooth

/// The app's one connection to a pair of buds: finds them, keeps the RFCOMM link up, hands them to
/// the phone and back, and keeps what the app remembers about them. What's said over the link is the
/// brand's driver's business (BudsDriver); its `state` is published here, so views read
/// `buds.left` or `buds.mode` whatever the brand.
/// IOBluetooth delivers its callbacks on the main run loop, so everything here lives on the main thread.
@dynamicMemberLookup
final class BudsController: NSObject, ObservableObject, BudsLink, IOBluetoothRFCOMMChannelDelegate {
    enum LinkState: Equatable {
        case searching, connecting, connected
    }

    /// The case's level as last reported, and when.
    struct CaseReading: Codable, Equatable {
        var level: Int
        var charging: Bool
        var date: Date
    }

    @Published private(set) var link: LinkState = .searching {
        didSet {
            if link == .connecting && oldValue != .connecting { armConnectingWatchdog() }
            if link == .connected { endTakeBack() }
        }
    }
    @Published private(set) var deviceName = "Earbuds"
    /// The Mac let go of the buds on purpose (so the phone can have them). While set, the app doesn't
    /// page or reconnect them; "Use on this Mac", or the buds connecting by themselves, clears it.
    /// Not persisted: after a relaunch the app talks to the buds again if they're connected.
    @Published private(set) var released = false
    private var releasedAt = Date.distantPast
    /// What the buds have reported; empty until they connect, and kept while the link is down.
    @Published private(set) var state = BudsState()
    /// Speaks these buds' protocol. Made for the paired buds at launch, and again when others connect.
    private(set) var driver: BudsDriver?
    private var driverAddress: String?
    /// The last level the case reported, kept after the lid closes and across launches, for these buds.
    @Published private(set) var lastCase: CaseReading? = BudsController.loadLastCase(
        address: UserDefaults.standard.string(forKey: "lastBudsAddress"))
    /// The app's own custom EQs for these buds; the one playing sits in the buds' custom slot.
    @Published private(set) var savedEQs: [SavedEQ] = []
    @Published private(set) var channelID: BluetoothRFCOMMChannelID?
    @Published private(set) var address: String?

    subscript<T>(dynamicMember key: KeyPath<BudsState, T>) -> T { state[keyPath: key] }

    /// Until buds have been paired there's nothing to go by, so every mode is offered.
    var availableModes: [NoiseMode] { driver?.noiseModes ?? NoiseMode.allCases }
    var availableLevels: [ANCLevel] { driver?.ancLevels ?? [] }
    var modelName: String { driver?.modelName ?? deviceName }
    /// These buds have no driver of their own, only what works for every brand.
    var isBasic: Bool { driver is BasicDriver }
    /// They do have one, but their control channel didn't open or answer.
    var isQuiet: Bool { isBasic && driverAddress.map(quiet.contains) == true }
    /// The Bluetooth name as the app shows it.
    var title: String { Self.plain(deviceName) }
    /// Without the code Samsung puts after a name ("(A1B2)"), and with the brand written as a name: makers
    /// shout (SOUNDPEATS) or whisper (realme), which looks untidy side by side.
    static func plain(_ name: String) -> String {
        let name = name.hasSuffix(")") ? name.replacingOccurrences(of: #" \([0-9A-F]{4}\)$"#, with: "", options: .regularExpression) : name
        let first = name.prefix { $0 != " " }
        guard let brand = brands[first.lowercased()] else { return name }
        return brand + name.dropFirst(first.count)
    }
    private static let brands = Dictionary(uniqueKeysWithValues: [
        "OnePlus", "Oppo", "Realme", "Samsung", "Sony", "Soundcore", "Huawei", "Honor", "Nothing", "Xiaomi", "Redmi", "Poco", "Bose",
        "Sennheiser", "Boat", "Jabra", "EarFun", "SoundPeats", "Moondrop", "1More", "Ugreen", "Baseus", "AirPods", "Beats",
    ].map { ($0.lowercased(), $0) })
    /// Over-ear headphones or a neckband rather than two buds.
    var isHeadphones: Bool { driver?.isHeadphones ?? false }
    /// What to call them in a sentence.
    var noun: String { isHeadphones ? "headphones" : "buds" }
    /// The SF Symbol for them.
    var symbol: String { isHeadphones ? "headphones" : "airpodspro" }
    var bassRange: ClosedRange<Int> { driver?.bassRange ?? -5...5 }
    /// Whether the buds say when the phone is connected, which letting go of them by itself needs.
    var tellsHosts: Bool { driver.map { type(of: $0).tellsHosts } ?? true }
    func supports(_ feature: DeviceFeature) -> Bool { driver?.supports(feature) ?? false }
    /// The OPPO driver, for the developer tools that work on its frames.
    var oppo: OppoDriver? { driver as? OppoDriver }

    /// Built-in presets for this model, then the saved EQs (or, until those are known, the custom
    /// EQs as the buds report them).
    var eqChoices: [EQPreset] {
        (driver?.eqPresets ?? [])
            + (savedEQs.isEmpty
                ? state.customEQs.map { EQPreset(id: .buds($0.id), name: $0.name) }
                : savedEQs.indices.map { EQPreset(id: .saved($0), name: savedEQs[$0].name) })
    }

    /// The choice that's playing, if the row has it.
    var currentEQ: EQPreset? {
        if activeCustomEQ != nil, !savedEQs.isEmpty {
            return activeSavedEQ.map { EQPreset(id: .saved($0), name: savedEQs[$0].name) }
        }
        guard let eqID = state.eqID else { return nil }
        return eqChoices.first { $0.id == .buds(eqID) }
    }

    /// The saved EQ in the custom slot, when the slot is what's playing.
    var activeSavedEQ: Int? {
        guard let slot = activeCustomEQ else { return nil }
        return savedEQs.firstIndex { $0.name == slot.name }
    }

    func selectEQ(_ choice: EQPreset) {
        switch choice.id {
        case .buds(let id): setEQ(id)
        case .saved(let index): loadSavedEQ(index)
        }
    }

    var activeCustomEQ: CustomEQ? { state.customEQs.first { $0.id == state.eqID } }
    /// Lowest level of the earbuds in use, for the menu bar ring.
    var budsBattery: Int? { state.batteriesInUse.map(\.level).min() }
    var budsCharging: Bool { state.batteriesInUse.contains(where: \.charging) }

    /// Receives a line for every packet sent/received and every connection event.
    var log: ((LogDirection, String) -> Void)?
    enum LogDirection { case sent, received, info }
    /// Called whenever the multipoint host list changes.
    var onHostsChange: (([BudsState.Host]) -> Void)?
    /// Called with each new driver, before it talks to the buds (developer tooling).
    var onDriver: ((BudsDriver) -> Void)? { didSet { if let driver { onDriver?(driver) } } }

    private static let retryDelays: [TimeInterval] = [1, 2, 3, 5, 8]

    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    /// The link to buds that take commands over Bluetooth LE, in place of `channel`.
    private var lowEnergy: LowEnergyLink?
    /// Buds whose own channel didn't open or answer, perhaps because the phone's app has it. They
    /// get the basics until they connect again or a reconnect is asked for.
    private var quiet: Set<String> = []
    private var linkCount = 0
    private var pendingChannels: [BluetoothRFCOMMChannelID] = []
    private var retryTimer: Timer?
    private var retryCount = 0
    /// Control-channel opens that failed in a row, and when the next one may start. If the buds
    /// disconnect while the Mac sleeps, IOBluetooth can go on reporting them as connected, and
    /// every open just pages buds that aren't there. So after two failures, wait 6 s, 12 s, …
    /// up to 5 min between tries, until the buds really connect or a reconnect is asked for.
    private var failedOpens = 0 { didSet { if failedOpens == 0 { earlyCloses = 0 } } }
    private var nextOpen = Date.distantPast
    /// How many of those did open, but closed again before the buds said anything.
    private var earlyCloses = 0
    /// Buds that just connected get a moment before the health check opens their channel (see
    /// deviceDidConnect).
    private var settleUntil = Date.distantPast
    /// When the link last came up (system uptime, which a clock change doesn't move) and when the buds
    /// were last heard before that, to tell a channel that closes straight away from a normal close.
    private var linkUpAt = 0.0
    private var heardBeforeLinkUp = Date.distantPast
    private var pollTimer: Timer?
    private var healthTimer: Timer?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotification: IOBluetoothUserNotification?
    private var lastReceived = Date.distantPast
    private var watchdog: DispatchWorkItem?
    private var pageInFlight = false
    private var openingChannelID: BluetoothRFCOMMChannelID?
    private var connectingWatchdog: DispatchWorkItem?
    private var lastPage = Date.distantPast
    private var channelOpenNotification: IOBluetoothUserNotification?
    /// RFCOMM channel IDs that carry the control protocol on the current buds.
    private var controlChannelIDs: Set<BluetoothRFCOMMChannelID> = []

    /// Whether to put back the noise mode and low latency last picked in the app when the buds connect.
    var rememberSettings: () -> Bool = { UserDefaults.standard.bool(forKey: "rememberSettings") }
    /// Set when the link comes up; cleared once the buds' first reading has been checked against
    /// the remembered settings.
    private var restoreNoise = false
    private var restoreLowLatency = false

    /// A mode change requested while the link was down; sent as soon as it comes up.
    private var queuedMode: (NoiseMode, ANCLevel?)?

    override init() {
        super.init()
        // Show the buds' Bluetooth name straight away, even before they connect.
        if let buds = pairedBuds() {
            if let name = buds.name { deviceName = name }
            prepareDriver(for: buds)
        }
        listPairs()
        // Reconnect as soon as the buds come back (taken out of the case, back in range).
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self,
                                                         selector: #selector(deviceDidConnect(_:device:)))
        // After sleep the link may be dead without a close callback, or still fine. Check it: a
        // refresh that gets no reply reconnects (expectReply), a working link is left alone.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.log?(.info, "woke from sleep, checking the connection")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                guard let self else { return }
                if self.link == .connected { self.refresh() } else { self.restart() }
            }
        }
        // IOBluetooth can reopen a control channel by itself when the buds come back (e.g. one from
        // before sleep). The app must take that channel over: asking again only gets "already
        // connected" from bluetoothd, and the open never completes.
        channelOpenNotification = IOBluetoothRFCOMMChannel.register(forChannelOpenNotifications: self,
                                                                    selector: #selector(channelDidOpen(_:channel:)))
    }

    // MARK: - Public API

    func start() {
        startIdleMonitor()
        // Never leave the speakers muted if the app quits while a take-back is in progress.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.restoreMutedOutput() }
        connect()
        pollTimer = Timer.common(30, repeats: true) { [weak self] in self?.refresh() }
        // Safety net for every path above: if the buds are connected to this Mac but the app
        // isn't talking to them, connect — no Retry click needed.
        healthTimer = Timer.common(3, repeats: true) { [weak self] in
            guard let self, !self.released, !self.sentAway, self.link == .searching, Date() >= self.nextOpen, Date() >= self.settleUntil, self.findBuds() != nil else { return }
            self.log?(.info, "buds are connected but the app isn't, connecting")
            self.retryCount = 0
            self.connect()
        }
    }

    /// Asked for (or the link just broke), so it also skips any wait from earlier failures.
    func reconnect() {
        // After Release to phone, an explicit reconnect means "bring them back".
        if released { useOnThisMac(); return }
        sentAway = false
        quiet = []
        failedOpens = 0
        restart()
        // Buds that are only with the phone are asked to come here; only on request, never on
        // the app's own (it otherwise waits for macOS to connect them).
        if link == .searching { pageBuds() }
    }

    /// One try straight away; if it fails, the wait from earlier failures carries on growing.
    private func restart() {
        closeChannel()
        retryCount = 0
        nextOpen = .distantPast
        connect()
    }

    func refresh() {
        guard link == .connected else { return }
        // Pick up a rename made in System Settings › Bluetooth while connected.
        if let name = device?.name, name != deviceName { deviceName = name }
        // Without a channel nothing else notices buds that left while the Mac slept.
        if channel == nil, device?.isConnected() != true {
            closeChannel()
            driver?.forgetBatteries()
            scheduleRetry()
            return
        }
        driver?.refresh()
    }

    /// Switches immediately: the UI updates before the buds answer, and their acknowledgement
    /// triggers a single confirming query.
    func setMode(_ mode: NoiseMode, level: ANCLevel? = nil) {
        guard !availableModes.isEmpty else { return }
        guard link == .connected else {
            queuedMode = (mode, level)
            if link == .searching { reconnect() }
            return
        }
        // Plain "ANC" uses the last level picked, so the level row always shows a selection;
        // models without levels use their plain ANC mode.
        var level = level
        if mode == .anc, level == nil, !availableLevels.isEmpty {
            level = state.level ?? UserDefaults.standard.string(forKey: "lastANCLevel").flatMap(ANCLevel.init(rawValue:))
            if level.map(availableLevels.contains) != true { level = availableLevels.first }
        }
        guard driver?.setNoise(mode, level: level) == true else { return }
        remember { $0.mode = mode.rawValue; $0.level = level?.rawValue }
    }

    func cycleMode() {
        let order: [NoiseMode] = [.anc, .transparency, .off].filter(availableModes.contains)
        guard !order.isEmpty else { return }
        let next = order[((order.firstIndex(of: state.mode ?? .off) ?? order.count - 1) + 1) % order.count]
        setMode(next)
    }

    /// Low-latency "game mode".
    func setGameMode(_ on: Bool) {
        remember { $0.lowLatency = on }
        driver?.setGameMode(on)
    }

    func setGoldenSound(_ on: Bool) { driver?.setGoldenSound(on) }
    /// Called when a switch is changed by hand: from the panel, Settings or the command line.
    var onSwitch: ((BudsSwitch, Bool) -> Void)?
    func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        driver?.setSwitch(setting, on)
        onSwitch?(setting, on)
    }
    func setPromptVolume(_ level: Int) { driver?.setPromptVolume(level) }
    var holdModeChoices: [HoldMode] { driver?.holdModeChoices ?? [] }
    var holdModeMinimum: Int { driver?.holdModeMinimum ?? 1 }
    func setHoldModes(_ modes: Set<HoldMode>) { driver?.setHoldModes(modes) }
    func setBassLevel(_ level: Int) { driver?.setBassLevel(level) }
    func findBuds(_ start: Bool) { driver?.findBuds(start) }

    var supportsFitTest: Bool { driver?.supportsFitTest ?? false }
    func startFitTest() { driver?.startFitTest() }
    func stopFitTest() { driver?.stopFitTest() }

    func gestureActions(for gesture: Gesture, current: GestureAction?) -> [GestureAction] {
        driver?.gestureActions(for: gesture, current: current) ?? []
    }
    func callActions(for gesture: CallGesture, current: CallAction?) -> [CallAction] {
        driver?.callActions(for: gesture, current: current) ?? []
    }
    func setGesture(_ action: GestureAction, for gesture: Gesture, side: EarSide) {
        driver?.setGesture(action, for: gesture, side: side)
    }
    func setSlide(_ action: SlideAction, side: EarSide) { driver?.setSlide(action, side: side) }
    func setCallGesture(_ action: CallAction, for gesture: CallGesture, side: EarSide) {
        driver?.setCallGesture(action, for: gesture, side: side)
    }
    var canStopGestures: Bool { driver?.canStopGestures ?? true }
    func pauseGestures() { driver?.pauseGestures() }
    func resumeGestures() { driver?.resumeGestures() }

    // MARK: - Equalizer

    func setEQ(_ id: UInt8) { driver?.setEQ(id) }

    /// Band gains from the sliders, for the custom EQ that's playing and the saved EQ it holds.
    func setCustomEQ(gains: [Int]) {
        let active = activeSavedEQ
        writeCustomSlot(gains: gains)
        if let active, let slot = activeCustomEQ {
            savedEQs[active].gains = slot.bands.map(\.gain)
            storeSavedEQs()
        }
    }

    /// Loads a name and band gains into the buds' custom slot, which also makes it the active EQ.
    private func writeCustomSlot(name: String? = nil, gains: [Int]) {
        guard let driver, !state.customEQs.isEmpty else { return }
        eqWriteAt = Date()
        driver.setCustomEQ(name: name, gains: gains)
    }

    // MARK: - Saved EQs

    static let maxEQNameLength = 24
    /// Saved EQs per pair of buds, as JSON: address → [SavedEQ].
    private static let savedEQsKey = "savedEQs"
    private var eqWriteAt = Date.distantPast

    func loadSavedEQ(_ index: Int) {
        guard savedEQs.indices.contains(index) else { return }
        writeCustomSlot(name: savedEQs[index].name, gains: savedEQs[index].gains)
    }

    /// Renames the saved EQ that's playing, on the buds too, and returns the name it ended up
    /// with: trimmed, at most 24 characters and not a name another saved EQ has.
    @discardableResult
    func renameActiveEQ(_ name: String) -> String? {
        guard let index = activeSavedEQ, let slot = activeCustomEQ else { return nil }
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxEQNameLength))
        guard !trimmed.isEmpty, trimmed != savedEQs[index].name else { return savedEQs[index].name }
        var unique = trimmed
        var n = 2
        while savedEQs.indices.contains(where: { $0 != index && savedEQs[$0].name.lowercased() == unique.lowercased() }) {
            unique = "\(trimmed.prefix(Self.maxEQNameLength - 3)) \(n)"
            n += 1
        }
        savedEQs[index].name = unique
        storeSavedEQs()
        writeCustomSlot(name: unique, gains: slot.bands.map(\.gain))
        return unique
    }

    /// Adds a saved EQ with the bands in the custom slot and switches to it.
    func addSavedEQ() {
        guard let slot = activeCustomEQ ?? state.customEQs.first else { return }
        let taken = Set(savedEQs.map { $0.name.lowercased() })
        var n = savedEQs.count + 1
        while taken.contains("preset \(n)") { n += 1 }
        savedEQs.append(SavedEQ(name: "Preset \(n)", gains: slot.bands.map(\.gain)))
        storeSavedEQs()
        loadSavedEQ(savedEQs.count - 1)
    }

    /// Deletes the saved EQ that's playing and switches to the one before it. The last one stays.
    func deleteActiveEQ() {
        guard savedEQs.count > 1, let index = activeSavedEQ else { return }
        savedEQs.remove(at: index)
        storeSavedEQs()
        loadSavedEQ(max(index - 1, 0))
    }

    /// Keeps the saved EQs in step with the buds' custom slot. The first time, the slot becomes the
    /// first saved EQ. Later, bands changed elsewhere (the phone app) update the saved EQ with the
    /// slot's name, and a slot name the list doesn't have is added. Replies that may predate our
    /// own last write are left out.
    private func syncSavedEQs() {
        guard let slot = state.customEQs.first, let key = device?.addressString else { return }
        var list = savedEQs.isEmpty ? (Self.loadSavedEQs()[key] ?? []) : savedEQs
        let gains = slot.bands.map(\.gain)
        let settled = Date().timeIntervalSince(eqWriteAt) > 2
        if let i = list.firstIndex(where: { $0.name == slot.name }) {
            if settled, list[i].gains != gains { list[i].gains = gains }
        } else if settled || list.isEmpty {
            list.append(SavedEQ(name: slot.name, gains: gains))
        }
        if list != savedEQs {
            savedEQs = list
            storeSavedEQs()
        }
    }

    private func storeSavedEQs() {
        guard let key = device?.addressString else { return }
        var all = Self.loadSavedEQs()
        all[key] = savedEQs
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: Self.savedEQsKey)
    }

    private static func loadSavedEQs() -> [String: [SavedEQ]] {
        UserDefaults.standard.data(forKey: savedEQsKey)
            .flatMap { try? JSONDecoder().decode([String: [SavedEQ]].self, from: $0) } ?? [:]
    }

    // MARK: - Switching between devices

    /// A phone (or other device) besides this Mac is connected to the buds.
    var otherHostConnected: Bool { state.hosts.contains { !$0.isThisMac && $0.connected } }

    /// Let go of the buds so the phone can have the audio. The Mac stays paired, and "Use on this
    /// Mac" (or connecting from System Settings) brings them back.
    func releaseToOtherDevice(reason: String = "asked") {
        // Only buds connected to this Mac can be let go; otherwise this would just stop reconnects.
        guard !released, let target = findBuds() else { return }
        log?(.info, "releasing buds from this Mac (\(reason))")
        released = true
        releasedAt = Date()
        pendingRelease = nil
        takeBackArmed = false
        playingSince = nil
        retryTimer?.invalidate()
        defaultOutputToken += 1
        endTakeBack()
        restoreMutedOutput()
        closeChannel()
        driver?.forgetBatteries()
        if target.isConnected() { target.closeConnection() }
    }

    /// Take the buds back: connect, open the control channel, and make them the Mac's output.
    func useOnThisMac() {
        log?(.info, "taking buds back to this Mac")
        released = false
        wantDefaultOutput = true
        beginTakeBack()
        reconnect()
    }

    // MARK: Take-back retries

    /// True from "Use on this Mac" until the buds are connected again (or ~30 s have passed), so the
    /// popover can say "Connecting…" instead of Retry while the buds are being paged.
    @Published private(set) var takingBack = false
    private var takeBackUntil = Date.distantPast
    /// The pair being brought back. Until it's here or time runs out, others don't take its place.
    private var awaited: String?
    private var takeBackTimer: Timer?

    private func beginTakeBack() {
        takingBack = true
        awaited = pairedBuds()?.addressString
        takeBackUntil = Date() + 30
        lastPage = .distantPast
        pageInFlight = false
        takeBackTimer?.invalidate()
        // A page can fail or time out (the phone is busy with the buds); keep asking every 4 s.
        takeBackTimer = Timer.common(4, repeats: true) { [weak self] in
            guard let self, self.takingBack else { return }
            if Date() >= self.takeBackUntil { self.endTakeBack(); return }
            guard self.link != .connected, self.link != .connecting, self.findBuds() == nil else { return }
            self.lastPage = .distantPast
            self.pageInFlight = false
            self.pageBuds()
        }
    }

    private func endTakeBack() {
        guard takingBack else { return }
        takingBack = false
        awaited = nil
        takeBackTimer?.invalidate()
        takeBackTimer = nil
    }

    /// Set when the buds are brought back on purpose, so the output follows once they're up.
    private var wantDefaultOutput = false
    private var defaultOutputToken = 0
    /// True from a take-back until the link after it comes up, for the "back on this Mac" message.
    private(set) var cameBackFromRelease = false

    private func applyDefaultOutputIfWanted() {
        guard wantDefaultOutput else { restoreMutedOutput(); return }
        wantDefaultOutput = false
        defaultOutputToken += 1
        let token = defaultOutputToken
        BudsAudio.makeDefaultOutput(address: address, cancel: { [weak self] in self?.defaultOutputToken != token }) { [weak self] ok in
            guard let self, self.defaultOutputToken == token else { return }
            self.log?(.info, ok ? "buds are now the Mac's audio output" : "couldn't select the buds as audio output")
            self.restoreMutedOutput()
        }
    }

    // MARK: Auto-release

    /// Whether to let go of the buds when the Mac has been silent for a while and another device
    /// is connected to them.
    var autoRelease: () -> Bool = { UserDefaults.standard.bool(forKey: "autoRelease") }
    var autoReleaseDelay: () -> TimeInterval = {
        let v = UserDefaults.standard.double(forKey: "autoReleaseDelay")
        return v > 0 ? v : 60
    }
    /// Whether to bring the buds back when this Mac starts playing audio while they're released.
    var autoTakeBack: () -> Bool = { UserDefaults.standard.object(forKey: "autoTakeBack") as? Bool ?? true }

    /// The buds can't tell whether the phone is playing (their host list only says "connected"), so
    /// a silent Mac is only a guess. Before letting go, warn for this long so it can be cancelled.
    static let releaseWarning: TimeInterval = 5
    /// Deadline of the warning on screen, if any.
    @Published private(set) var pendingRelease: Date?
    /// Set when a warning is cancelled: no more auto-release until this Mac plays audio again.
    private var autoReleaseSnoozed = false

    private var silentSince: Date?
    private var idleTimer: Timer?

    /// The phone the buds would go to, for messages.
    var otherHostName: String? { (state.hosts.first { !$0.isThisMac && $0.connected }?.name).map(Self.plain) }

    private func startIdleMonitor() {
        idleTimer?.invalidate()
        idleTimer = Timer.common(1, repeats: true) { [weak self] in
            guard let self else { return }
            if self.released { self.takeBackTick() } else { self.idleTick() }
        }
    }

    func cancelPendingRelease() {
        guard pendingRelease != nil else { return }
        log?(.info, "auto-release cancelled; waiting until this Mac plays audio again")
        pendingRelease = nil
        silentSince = nil
        autoReleaseSnoozed = true
    }

    private func idleTick() {
        guard autoRelease(), link == .connected, otherHostConnected,
              let id = BudsAudio.outputDevice(forAddress: address) else {
            resetIdle()
            return
        }
        if BudsAudio.isRunning(id) {
            if pendingRelease != nil { log?(.info, "auto-release cancelled: this Mac is playing audio") }
            resetIdle()
            autoReleaseSnoozed = false
            return
        }
        if autoReleaseSnoozed { return }
        if let deadline = pendingRelease {
            if Date() >= deadline {
                pendingRelease = nil
                silentSince = nil
                releaseToOtherDevice(reason: "Mac silent for \(Int(autoReleaseDelay())) s and another device is connected")
            }
            return
        }
        let since = silentSince ?? Date()
        silentSince = since
        if Date().timeIntervalSince(since) >= autoReleaseDelay() {
            pendingRelease = Date() + Self.releaseWarning
        }
    }

    /// Runs every second, so it only publishes when there's a warning to clear: each publish
    /// redraws the menu bar icon and the popover.
    private func resetIdle() {
        silentSince = nil
        if pendingRelease != nil { pendingRelease = nil }
    }

    // MARK: Auto take-back

    /// While released, the Mac's output falls back to another device (usually the speakers). If an
    /// app starts playing there, bring the buds back and mute that device until they're ready, so
    /// the sound doesn't come out of the speakers in the meantime.
    private var takeBackArmed = false
    private var playingSince: Date?
    private var mutedDuringTakeBack: AudioDeviceID?

    private func takeBackTick() {
        // Wait a moment after letting go, and until the fallback device has been quiet once, so audio
        // that was still running when the buds were released doesn't pull them straight back.
        guard autoTakeBack(), Date().timeIntervalSince(releasedAt) > 8,
              let output = BudsAudio.defaultOutput(), output != BudsAudio.outputDevice(forAddress: address) else {
            playingSince = nil
            return
        }
        guard BudsAudio.isRunning(output) else {
            takeBackArmed = true
            playingSince = nil
            return
        }
        guard takeBackArmed else { return }
        // A short system sound isn't a reason to switch: it has to keep playing for 2 s.
        let since = playingSince ?? Date()
        playingSince = since
        guard Date().timeIntervalSince(since) >= 2 else { return }
        playingSince = nil
        log?(.info, "this Mac started playing audio, bringing the buds back")
        if BudsAudio.isMuted(output) == false, BudsAudio.setMuted(output, true) {
            mutedDuringTakeBack = output
            // Never leave the speakers muted, even if the buds don't come back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.restoreMutedOutput() }
        }
        useOnThisMac()
    }

    private func restoreMutedOutput() {
        guard let id = mutedDuringTakeBack else { return }
        mutedDuringTakeBack = nil
        BudsAudio.setMuted(id, false)
    }

    // MARK: - Connection

    /// Every pair of earbuds or headphones paired with this Mac.
    private static func paired(connected: Bool = false) -> [IOBluetoothDevice] {
        ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? [])
            .filter { (!connected || $0.isConnected()) && BudsDrivers.type(for: $0) != nil }
    }

    /// The driver to use for a device now.
    private func driverType(for device: IOBluetoothDevice) -> BudsDriver.Type? {
        if let id = device.addressString, quiet.contains(id) { return BasicDriver.self }
        return BudsDrivers.type(for: device)
    }

    /// Which buds come first when several are connected: the pair picked in the menu, then buds
    /// with a driver of their own, best of all if they advertise its control service. Among the
    /// rest it's the pair this Mac is playing to.
    private func rank(_ device: IOBluetoothDevice) -> Int {
        if device.addressString != nil, device.addressString == picked { return 6 }
        if device.addressString != nil, device.addressString == pairPlaying { return 5 }
        if device.addressString == UserDefaults.standard.string(forKey: Self.chosenKey) { return 4 }
        guard driverType(for: device) == BasicDriver.self else { return BudsDrivers.hasControlService(device) ? 3 : 2 }
        guard let output = BudsAudio.defaultOutput() else { return 0 }
        return output == BudsAudio.outputDevice(forAddress: device.addressString) ? 1 : 0
    }

    /// Whether buds that just came should take over from the pair in use. A pair with controls only
    /// gives way to the one picked in the menu.
    private func takesOver(_ new: IOBluetoothDevice, from current: IOBluetoothDevice) -> Bool {
        let now = rank(current)
        return rank(new) > (now == 2 ? 3 : now)
    }

    private func best(of devices: [IOBluetoothDevice]) -> IOBluetoothDevice? {
        devices.count < 2 ? devices.first : devices.map { ($0, rank($0)) }.max { $0.1 < $1.1 }?.0
    }

    /// The connected buds to use.
    private func findBuds() -> IOBluetoothDevice? {
        best(of: Self.paired(connected: true).filter { awaited == nil || $0.addressString == awaited })
    }

    /// The buds this Mac last talked to, or any paired buds; connected or not.
    private func pairedBuds() -> IOBluetoothDevice? {
        let paired = Self.paired()
        let last = UserDefaults.standard.string(forKey: "lastBudsAddress")
        return paired.first { $0.addressString == last } ?? best(of: paired)
    }

    // MARK: Several pairs

    struct Pair: Identifiable, Equatable {
        let id: String  // the Bluetooth address
        let name: String
        /// Connected to this Mac now.
        var isHere = false
        /// The lowest level of a pair that's here while the app is about another one, if it's known.
        var battery: Int?
        var title: String { BudsController.plain(name) }
    }

    private static let chosenKey = "chosenBuds"
    /// All paired earbuds, so the menu can offer the others.
    @Published private(set) var pairs: [Pair] = []
    /// The pair the app is showing.
    var currentPair: String? { driverAddress }

    func listPairs() {
        let new = Self.paired().compactMap { device in
            device.addressString.map { id -> Pair in
                var pair = Pair(id: id, name: device.name ?? id, isHere: device.isConnected())
                if !pair.isHere { levels[id] = nil } else if id != driverAddress { pair.battery = device.macBattery?.lowest ?? levels[id] }
                return pair
            }
        }
        if new != pairs { pairs = new }
    }

    /// They're connected to this Mac and their controls are on the way, also between two attempts.
    var isComing: Bool {
        link != .connected && !released && !sentAway && pairs.contains { $0.isHere && $0.id == driverAddress }
    }
    /// What each pair said before the controls went to another one.
    private var levels: [String: Int] = [:]
    /// The pair picked by hand, which stays until the sound goes somewhere else.
    private var picked: String?

    /// Switches the app to another pair, asking it to connect if it isn't here yet. From then on it
    /// comes before the others.
    func use(_ id: String) {
        picked = id
        show(id)
    }

    private func show(_ id: String) {
        guard id != driverAddress, let buds = Self.paired().first(where: { $0.addressString == id }) else { return }
        log?(.info, "switching to \(buds.name ?? "other earbuds")")
        UserDefaults.standard.set(id, forKey: Self.chosenKey)
        quiet.remove(id)
        pendingRelease = nil
        queuedMode = nil
        endTakeBack()
        closeChannel()
        select(buds)
        if buds.isConnected() {
            released = false
            sentAway = false
            failedOpens = 0
            restart()
        } else {
            useOnThisMac()
        }
    }

    /// The Mac plays to another device now. If that's another pair and the app has no controls for
    /// this one, show the pair in use.
    func outputChanged() {
        picked = nil
        if let pair = pairPlaying, pair != driverAddress { return show(pair) }
        if isBasic, link == .connected { connectToBest() }
    }

    /// The connected pair this Mac plays to, whichever one the app shows.
    private var pairPlaying: String? {
        guard let output = BudsAudio.defaultOutput() else { return nil }
        return Self.paired(connected: true).compactMap(\.addressString).first { BudsAudio.outputDevice(forAddress: $0) == output }
    }

    // MARK: Disconnecting from macOS

    /// Disconnecting the buds in the menu bar or System Settings only ends macOS's own part of the
    /// connection. The channel this app has open stays, and keeps the buds here and looking connected.
    /// Their sound leaving the Mac is the sign to let go as well. They're then left alone until their
    /// sound is back, they connect again or a reconnect is asked for.
    private var sentAway = false
    private var sentAwayAt = Date.distantPast
    /// The buds have had a sound device on this Mac since the app connected to them.
    private var hadSound = false

    /// Sound devices came or went.
    func soundDevicesChanged() {
        guard BudsAudio.outputDevice(forAddress: address) == nil else {
            hadSound = true
            guard sentAway else { return }
            log?(.info, "the buds' sound is back on this Mac")
            sentAway = false
            retryCount = 0
            retryTimer?.invalidate()
            retryTimer = Timer.common(3, repeats: false) { [weak self] in self?.connectToBest() }
            return
        }
        guard hadSound, link == .connected else { return }
        // Starting or ending a call swaps the device for another, so it can be gone for a moment.
        let count = linkCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.linkCount == count, self.link == .connected,
                  BudsAudio.outputDevice(forAddress: self.address) == nil else { return }
            self.log?(.info, "the buds were disconnected on this Mac, letting go")
            self.leaveAlone()
        }
    }

    /// The pair the app is about was disconnected on this Mac. If another one is here, the app is about
    /// that one from now on.
    private func leaveAlone() {
        sentAway = true
        sentAwayAt = Date()
        picked = nil
        pendingRelease = nil
        wantDefaultOutput = false
        defaultOutputToken += 1
        retryTimer?.invalidate()
        endTakeBack()
        restoreMutedOutput()
        closeChannel()
        driver?.forgetBatteries()
        let here = Self.paired(connected: true).filter { $0.addressString != driverAddress }
        if let other = best(of: here)?.addressString { show(other) }
    }

    /// Disconnects a Bluetooth device from this Mac, as the Mac's own Bluetooth menu does. It stays
    /// paired, and nothing here brings it back until it's asked for.
    func disconnect(address: String) {
        func plain(_ address: String?) -> String? { address?.lowercased().replacingOccurrences(of: ":", with: "-") }
        let known = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        guard let target = known.first(where: { plain($0.addressString) == plain(address) && $0.isConnected() }) else {
            log?(.info, "couldn't disconnect a Bluetooth device: macOS doesn't list it as connected")
            return
        }
        log?(.info, "disconnecting \(target.name ?? "a Bluetooth device") from this Mac")
        if target.addressString == driverAddress, !released { leaveAlone() }
        let result = target.closeConnection()
        if result != kIOReturnSuccess { log?(.info, "couldn't disconnect it: \(String(format: "0x%08x", result))") }
    }

    // MARK: Disconnecting another device from the buds

    /// Whether the buds can be told to let go of one of the devices they're connected to.
    var canDisconnectHosts: Bool { driver?.canDisconnectHosts ?? false }
    /// The device they were told to let go of, until they have.
    var leavingHost: String? { state.leavingHost }
    /// The device they didn't let go of.
    var stuckHost: String? { state.stuckHost }

    func disconnectHost(_ host: BudsState.Host) {
        guard link == .connected, host.connected else { return }
        if !host.isThisMac { driver?.disconnectHost(host) } else if let address { disconnect(address: address) }
    }

    /// Connects, or moves on from the pair in use if a better one is here (see rank).
    private func connectToBest() {
        if link == .connected, let device {
            guard let best = findBuds(), best.addressString != device.addressString, takesOver(best, from: device) else { return }
            log?(.info, "\(best.name ?? "other earbuds") come first, switching")
            closeChannel()
        }
        connect()
    }

    /// Asks the buds to connect to this Mac, for Reconnect and Use on this Mac when they're only
    /// with the phone. Never on the app's own: otherwise it waits for macOS to connect them.
    /// Each attempt gives up after ~5 s.
    private func pageBuds() {
        // A request that never reported back (the buds vanished mid-page) doesn't block new ones.
        if pageInFlight, Date().timeIntervalSince(lastPage) > 30 { pageInFlight = false }
        guard !released, !pageInFlight, let target = pairedBuds() else { return }
        pageInFlight = true
        lastPage = Date()
        log?(.info, "asking \(target.name ?? "buds") to connect to this Mac")
        let result = target.openConnection(self, withPageTimeout: 8000, authenticationRequired: false)  // 8000 × 0.625 ms
        if result != kIOReturnSuccess { pageInFlight = false }
    }

    /// IOBluetoothDevice async-open callback.
    @objc func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.connectionComplete(device, status: status) }
            return
        }
        pageInFlight = false
        if status != kIOReturnSuccess { log?(.info, "buds not reachable (\(String(format: "0x%08x", status)))") }
        // On success the connect notification takes it from here.
    }

    /// A driver for these buds, unless they're the ones the app already has a driver for. A new one
    /// starts with nothing known, so nothing from the previous buds is left.
    private func prepareDriver(for buds: IOBluetoothDevice) {
        guard let type = driverType(for: buds) else { return }
        if let driver, driverAddress == buds.addressString, Swift.type(of: driver) == type { return }
        let new = type.init(link: self)
        if let before = driverAddress, before != buds.addressString {
            levels[before] = budsBattery
            DispatchQueue.main.async { self.listPairs() }
        }
        driver = new
        driverAddress = buds.addressString
        savedEQs = []
        state = new.state
        onDriver?(new)
    }

    /// Makes these the buds the app is about.
    private func select(_ buds: IOBluetoothDevice) {
        prepareDriver(for: buds)
        device = buds
        deviceName = buds.name ?? deviceName
        address = buds.addressString?.uppercased().replacingOccurrences(of: "-", with: ":")
        UserDefaults.standard.set(buds.addressString, forKey: "lastBudsAddress")
        let saved = Self.loadLastCase(address: buds.addressString)
        if lastCase != saved { lastCase = saved }
    }

    private func connect() {
        retryTimer?.invalidate()
        guard channel == nil, link == .searching else {
            log?(.info, "connect skipped (\(channel == nil ? "no channel" : "channel open"), \(link))")
            return
        }
        guard !released, !sentAway else { link = .searching; return }
        guard let buds = findBuds() else {
            // Nothing to retry: the connect notification and the health check pick them up.
            link = .searching
            if let name = pairedBuds()?.name, name != deviceName { deviceName = name }
            return
        }
        guard Date() >= nextOpen else {
            link = .searching
            scheduleRetry()
            return
        }
        select(buds)
        link = .connecting

        let type = driver.map { Swift.type(of: $0) }
        if let service = type?.lowEnergy {
            openLowEnergy(service)
            return
        }
        // Use the channels the buds advertise; only guess the ones other models use if there are none.
        var channels = type?.controlChannels(on: buds) ?? []
        if channels.isEmpty, needsChannel {
            channels = type?.fallbackChannels ?? []
            buds.performSDPQuery(nil)  // refresh the records for the next attempt
        }
        pendingChannels = channels
        controlChannelIDs = Set(channels)
        openNextChannel()
    }

    private func openNextChannel() {
        guard let device, !pendingChannels.isEmpty else {
            connectingWatchdog?.cancel()
            connectingWatchdog = nil
            if !needsChannel, device?.isConnected() == true {
                log?(.info, "connected without a control channel")
                linkUp()
                return
            }
            link = .searching
            openFailed()
            scheduleRetry()
            return
        }
        let id = pendingChannels.removeFirst()
        log?(.info, "opening RFCOMM channel \(id)")
        var ch: IOBluetoothRFCOMMChannel?
        openingChannelID = id
        let result = device.openRFCOMMChannelAsync(&ch, withChannelID: id, delegate: self)
        if link != .connecting || channel != nil {
            return  // handled synchronously inside the call above (connected or failed and tore down)
        }
        if result == kIOReturnSuccess, let ch {
            channel = ch
            if ch.isOpen() {
                log?(.info, "channel \(id) is already open, using it")
                adopt(ch)
                return
            }
            // Some channels never answer; give up on this one after a few seconds.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.channel === ch, self.link == .connecting else { return }
                if ch.isOpen() {
                    self.log?(.info, "channel \(id) opened without telling us, using it")
                    self.adopt(ch)
                    return
                }
                self.log?(.info, "channel \(id) timed out")
                self.closeChannel(keepConnecting: true)
                self.armConnectingWatchdog()  // the next channel gets its own time, however many there are
                self.openNextChannel()
            }
        } else {
            log?(.info, "open channel \(id) failed: \(String(format: "0x%08x", result))")
            openNextChannel()
        }
    }

    private func openLowEnergy(_ service: LowEnergyService) {
        log?(.info, "looking for \(deviceName) over Bluetooth LE")
        let opening = LowEnergyLink(service, name: deviceName)
        lowEnergy = opening
        opening.onOpen = { [weak self] in
            guard let self, self.lowEnergy === opening else { return }
            self.log?(.info, "connected over Bluetooth LE")
            self.linkUp()
        }
        opening.onData = { [weak self] in
            guard let self, self.lowEnergy === opening else { return }
            self.received($0)
        }
        opening.onClose = { [weak self] reason in
            guard let self, self.lowEnergy === opening else { return }
            self.log?(.info, "Bluetooth LE: \(reason)")
            if self.link == .connected, !self.closedEarly {
                self.closeChannel()
                self.scheduleRetry()
            } else {
                self.linkFailed(early: self.closedEarly)
            }
        }
        opening.open()
    }

    private var needsChannel: Bool { driver.map { type(of: $0).needsChannel } ?? true }

    private func closeChannel(keepConnecting: Bool = false) {
        watchdog?.cancel()
        watchdog = nil
        if !keepConnecting {
            connectingWatchdog?.cancel()
            connectingWatchdog = nil
        }
        channel?.setDelegate(nil)
        channel?.close()
        channel = nil
        channelID = nil
        lowEnergy?.close()
        lowEnergy = nil
        driver?.linkClosed()
        if !keepConnecting, link != .searching { link = .searching }
    }

    /// Last line of defence: no try at a channel may sit in "Connecting…" for more than 8 s.
    private func armConnectingWatchdog() {
        connectingWatchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.link == .connecting else { return }
            self.log?(.info, "stuck connecting, starting over")
            self.closeChannel()
            self.openFailed()
            self.retryCount = 0
            self.scheduleRetry()
        }
        connectingWatchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    private func openFailed(early: Bool = false) {
        failedOpens += 1
        if early { earlyCloses += 1 }
        // A link that opens and closes again can still work a moment later, so that gets more tries
        // than one that never opens.
        if let device, let type = driver.map({ type(of: $0) }), type.basicsIfSilent(device),
           failedOpens - earlyCloses >= 2 || earlyCloses >= 4, device.isConnected() {
            useBasics()
            return
        }
        guard failedOpens >= 2 else { return }
        let wait = min(300, 3 * pow(2, Double(failedOpens - 1)))
        nextOpen = Date() + wait
        log?(.info, "control channel failed \(failedOpens) times in a row, next try in \(Int(wait)) s")
    }

    /// From the next connect on, these buds get BasicDriver, so they're never worse off for having
    /// a driver of their own.
    private func useBasics() {
        guard let id = device?.addressString else { return }
        log?(.info, "no controls from these buds, using what works for any brand")
        quiet.insert(id)
        failedOpens = 0
        retryCount = 0
        nextOpen = .distantPast
    }

    /// Tears down a dead channel and schedules a backed-off retry without resetting `failedOpens`.
    private func linkFailed(early: Bool = false) {
        closeChannel()
        openFailed(early: early)
        scheduleRetry()
    }

    /// Quick retries first (the buds often need a second after connecting), then every 8 s.
    private func scheduleRetry() {
        retryTimer?.invalidate()
        let delay = Self.retryDelays[min(retryCount, Self.retryDelays.count - 1)]
        retryCount += 1
        retryTimer = Timer.common(delay, repeats: false) { [weak self] in self?.connect() }
    }

    /// If the buds don't answer a request within 3 s the link is dead (sleep, out of range
    /// without a close callback…), so start over.
    func expectReply() {
        guard link == .connected else { return }
        let sent = Date()
        watchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.link == .connected, self.lastReceived < sent else { return }
            self.log?(.info, "no reply from buds, reconnecting")
            self.linkFailed()
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    @objc private func deviceDidConnect(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.deviceDidConnect(note, device: device) }
            return
        }
        guard BudsDrivers.type(for: device) != nil else { return }
        listPairs()
        let current = self.device.flatMap { $0.addressString == device.addressString ? nil : $0 }
        if released {
            // Other earbuds that only get the basics don't end the release of buds with controls.
            guard isBasic || BudsDrivers.type(for: device) != BasicDriver.self else { return }
            // The disconnect we caused can echo back as a connect; a later one is the user (or the
            // buds) bringing them back to this Mac. If they're still here once an echo would be over,
            // the early one was real too.
            let wait = 5 - Date().timeIntervalSince(releasedAt)
            guard wait < 0 else {
                let release = releasedAt
                DispatchQueue.main.asyncAfter(deadline: .now() + wait + 0.1) { [weak self] in
                    guard let self, self.released, self.releasedAt == release, device.isConnected() else { return }
                    self.deviceDidConnect(note, device: device)
                }
                return
            }
            released = false
        } else if sentAway {
            // Here too a connect right after letting go is an echo. If they're really back that soon,
            // their sound is as well.
            guard Date().timeIntervalSince(sentAwayAt) > 5 else { return }
            sentAway = false
        } else if link != .searching {
            // Busy with a pair, and only a better one takes its place.
            guard let current, takesOver(device, from: current) else { return }
        }
        log?(.info, "\(device.name ?? "buds") connected to Mac")
        if let id = device.addressString { quiet.remove(id) }
        retryCount = 0
        failedOpens = 0
        nextOpen = .distantPast
        // Give the buds a moment to finish setting up audio profiles before opening RFCOMM:
        // at 1.5 s the open hangs; by ~3 s it succeeds in under 0.2 s. The health check waits too.
        settleUntil = Date() + 3
        retryTimer?.invalidate()
        retryTimer = Timer.common(3, repeats: false) { [weak self] in self?.connectToBest() }
    }

    @objc private func deviceDidDisconnect(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.deviceDidDisconnect(note, device: device) }
            return
        }
        guard device.addressString == self.device?.addressString else { return }
        log?(.info, "\(device.name ?? "buds") disconnected from Mac")
        closeChannel()
        driver?.forgetBatteries()
        retryCount = 0
        scheduleRetry()
    }

    // MARK: - IOBluetoothRFCOMMChannelDelegate

    func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        guard Thread.isMainThread else {
            let channel = rfcommChannel
            DispatchQueue.main.async { self.rfcommChannelOpenComplete(channel, status: error) }
            return
        }
        // The completion can arrive before openRFCOMMChannelAsync has handed us the channel
        // (e.g. when it was already open); dropping it left the app stuck on "Connecting…".
        guard let rfcommChannel else { return }
        if channel == nil, link == .connecting, rfcommChannel.getID() == openingChannelID {
            channel = rfcommChannel
        }
        guard rfcommChannel === channel else { return }
        guard error == kIOReturnSuccess else {
            log?(.info, "channel \(rfcommChannel.getID()) open failed: \(String(format: "0x%08x", error))")
            channel = nil
            openNextChannel()
            return
        }
        didOpen(rfcommChannel)
    }

    /// The channel is open: start talking to the buds.
    private func didOpen(_ rfcommChannel: IOBluetoothRFCOMMChannel) {
        guard !(link == .connected && channelID == rfcommChannel.getID()) else { return }
        log?(.info, "connected on channel \(rfcommChannel.getID())")
        channelID = rfcommChannel.getID()
        linkUp()
    }

    /// The buds are ready to use, with a channel open if they have one.
    private func linkUp() {
        cameBackFromRelease = wantDefaultOutput
        link = .connected
        cameBackFromRelease = false
        retryCount = 0
        linkUpAt = ProcessInfo.processInfo.systemUptime
        heardBeforeLinkUp = lastReceived
        sentAway = false
        hadSound = BudsAudio.outputDevice(forAddress: address) != nil
        disconnectNotification?.unregister()
        disconnectNotification = device?.register(forDisconnectNotification: self,
                                                  selector: #selector(deviceDidDisconnect(_:device:)))
        // A mode picked while disconnected is newer than the remembered one, so it wins.
        restoreNoise = rememberSettings() && queuedMode == nil
        restoreLowLatency = rememberSettings()
        applyDefaultOutputIfWanted()
        driver?.linkOpened()
        checkForAnswers()
        // A mode requested while disconnected waits for the product ID, so it uses the right layout.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.applyQueuedMode() }
    }

    /// A channel can open and still lead nowhere. Buds that have told their driver nothing after a
    /// few seconds get the basics.
    private func checkForAnswers() {
        linkCount += 1
        let count = linkCount
        guard let device, let driver, type(of: driver).basicsIfSilent(device) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.linkCount == count, self.link == .connected, self.driver === driver,
                  driver.state == BudsState() else { return }
            self.closeChannel()
            self.useBasics()
            self.connect()
        }
    }

    /// Takes over an already-open control channel (ours, or one IOBluetooth reopened by itself).
    private func adopt(_ opened: IOBluetoothRFCOMMChannel) {
        if let current = channel, current !== opened { current.setDelegate(nil) }  // same link; don't close it
        opened.setDelegate(self)
        channel = opened
        didOpen(opened)
    }

    @objc private func channelDidOpen(_ note: IOBluetoothUserNotification, channel opened: IOBluetoothRFCOMMChannel) {
        DispatchQueue.main.async { [self] in
            guard !released, !sentAway, link != .connected, Date() >= nextOpen, opened.isOpen(),
                  controlChannelIDs.contains(opened.getID()),
                  let device, opened.getDevice()?.addressString == device.addressString else { return }
            log?(.info, "channel \(opened.getID()) was opened for us, using it")
            adopt(opened)
        }
    }

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        guard Thread.isMainThread else {
            let channel = rfcommChannel
            DispatchQueue.main.async { self.rfcommChannelClosed(channel) }
            return
        }
        guard rfcommChannel === channel else { return }
        log?(.info, "channel closed")
        if !needsChannel, link == .connected, device?.isConnected() == true {
            channel = nil
            channelID = nil
            driver?.linkClosed()
            driver?.linkOpened()
            return
        }
        if closedEarly {
            log?(.info, "channel closed before the buds said anything, counting it as a failed open")
            linkFailed(early: true)
            return
        }
        closeChannel()
        scheduleRetry()
    }

    /// The link closed within a few seconds of coming up, with nothing heard from the buds. Retrying
    /// that at once would loop forever (linkUp resets the retries), so it counts as a failed open.
    private var closedEarly: Bool {
        link == .connected && ProcessInfo.processInfo.systemUptime - linkUpAt < 5 && lastReceived == heardBeforeLinkUp
    }

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        guard let dataPointer, dataLength > 0 else { return }
        let bytes = Array(UnsafeBufferPointer(start: dataPointer.assumingMemoryBound(to: UInt8.self), count: dataLength))
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.received(bytes) }
            return
        }
        received(bytes)
    }

    private func received(_ bytes: [UInt8]) {
        lastReceived = Date()
        failedOpens = 0
        nextOpen = .distantPast
        log?(.received, hex(bytes))
        driver?.received(bytes)
    }

    // MARK: - What the driver reports

    var isConnected: Bool { link == .connected }
    var deviceAddress: String? { device?.addressString }
    var macBattery: BatteryLevels? { device?.isConnected() == true ? device?.macBattery : nil }
    func macValue(_ key: String) -> Int? { device?.macValue(key) }
    func macText(_ key: String) -> String? { device?.macText(key) }
    func setMacValue(_ value: Int, for key: String) { device?.setMacValue(value, for: key) }
    var serviceIDs: [String] { device?.rfcommServices.flatMap(\.uuids) ?? [] }
    func note(_ text: String) { log?(.info, text) }

    func write(_ bytes: [UInt8]) {
        if let lowEnergy {
            log?(.sent, hex(bytes))
            lowEnergy.write(bytes)
            return
        }
        guard let channel else { return }
        guard bytes.count <= UInt16.max else {
            log?(.info, "write skipped: frame too large (\(bytes.count) bytes)")
            return
        }
        var data = bytes
        log?(.sent, hex(data))
        let result = channel.writeSync(&data, length: UInt16(data.count))
        if result != kIOReturnSuccess {
            log?(.info, "write failed: \(String(format: "0x%08x", result)), reconnecting")
            linkFailed()
        }
    }

    func driverChanged() {
        guard let driver else { return }
        let old = state
        state = driver.state
        if let level = state.level, level != old.level { UserDefaults.standard.set(level.rawValue, forKey: "lastANCLevel") }
        if state.hosts != old.hosts { onHostsChange?(state.hosts) }
    }

    func driverRead(_ reading: BudsReading) {
        switch reading {
        case .model:
            if device?.name == nil, let name = driver?.modelName { deviceName = name }
            applyQueuedMode()
        case .noise: restoreNoiseMode()
        case .lowLatency: restoreGameMode()
        case .customEQs: syncSavedEQs()
        case .caseBattery: if let battery = state.caseBattery { rememberCase(battery) }
        }
    }

    /// Saved when the level changes, and at most once a minute while it stays the same.
    private func rememberCase(_ battery: BudsState.Battery) {
        if let last = lastCase, last.level == battery.level, last.charging == battery.charging,
           Date().timeIntervalSince(last.date) < 60 { return }
        let reading = CaseReading(level: battery.level, charging: battery.charging, date: Date())
        lastCase = reading
        if let key = Self.lastCaseKey(device?.addressString) {
            UserDefaults.standard.set(try? JSONEncoder().encode(reading), forKey: key)
        }
    }

    private static func lastCaseKey(_ address: String?) -> String? {
        address.map { "lastCaseBattery.\($0)" }
    }

    private static func loadLastCase(address: String?) -> CaseReading? {
        guard let key = lastCaseKey(address), let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(CaseReading.self, from: data)
    }

    private func applyQueuedMode() {
        guard link == .connected, let (mode, level) = queuedMode else { return }
        queuedMode = nil
        setMode(mode, level: level)
    }

    // MARK: - Remembered settings

    /// The noise mode and low latency last picked in the app, per pair of buds. Only picks made here
    /// count: the buds report Off on their way into the case, which mustn't be what comes back.
    private struct Remembered: Codable {
        var mode: String?
        var level: String?
        var lowLatency: Bool?
    }

    private static let rememberedKey = "rememberedSettings"

    private func remember(_ change: (inout Remembered) -> Void) {
        guard let key = device?.addressString else { return }
        var all = Self.loadRemembered()
        change(&all[key, default: Remembered()])
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: Self.rememberedKey)
    }

    private static func loadRemembered() -> [String: Remembered] {
        UserDefaults.standard.data(forKey: rememberedKey)
            .flatMap { try? JSONDecoder().decode([String: Remembered].self, from: $0) } ?? [:]
    }

    /// Once the buds have said what they're set to, changes back only what differs from the
    /// remembered settings, so a link that comes back as it was sends nothing.
    private func restoreNoiseMode() {
        guard restoreNoise, let current = state.mode else { return }
        restoreNoise = false
        guard let saved = remembered, let mode = saved.mode.flatMap(NoiseMode.init(rawValue:)),
              availableModes.contains(mode) else { return }
        let level = saved.level.flatMap(ANCLevel.init(rawValue:)).flatMap { availableLevels.contains($0) ? $0 : nil }
        guard mode != current || (mode == .anc && level != nil && level != state.level) else { return }
        log?(.info, "restoring \(mode.rawValue)\(level.map { " (\($0.rawValue))" } ?? "")")
        setMode(mode, level: level)
    }

    private func restoreGameMode() {
        guard restoreLowLatency, let current = state.gameMode else { return }
        restoreLowLatency = false
        guard let on = remembered?.lowLatency, on != current, supports(.lowLatency) else { return }
        log?(.info, "restoring low latency \(on ? "on" : "off")")
        setGameMode(on)
    }

    private var remembered: Remembered? {
        guard link == .connected, let key = device?.addressString else { return nil }
        return Self.loadRemembered()[key]
    }
}
