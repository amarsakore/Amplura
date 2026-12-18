import AppKit
import IOBluetooth

/// Owns the RFCOMM link to the earbuds and the state shown in the UI.
/// IOBluetooth delivers its callbacks on the main run loop, so everything here lives on the main thread.
final class BudsController: NSObject, ObservableObject, IOBluetoothRFCOMMChannelDelegate {
    enum LinkState: Equatable {
        case searching, connecting, connected
    }

    struct Battery: Equatable {
        var level: Int
        var charging: Bool
    }

    /// The case's level as last reported, and when.
    struct CaseReading: Codable, Equatable {
        var level: Int
        var charging: Bool
        var date: Date
    }

    /// A device the buds are paired with (multipoint), from command 0x0112 / push type 6.
    struct Host: Identifiable, Equatable {
        var id: String { address }
        var address: String  // AA:BB:CC:DD:EE:FF
        var name: String
        var connected: Bool
        var isThisMac: Bool
    }

    enum Wear: Int { case inCase = 0, outOfEar = 1, inEar = 3 }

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
    @Published private(set) var productID: String?
    @Published private(set) var mode: NoiseMode?
    @Published private(set) var level: ANCLevel? {
        didSet { if let level { UserDefaults.standard.set(level.rawValue, forKey: "lastANCLevel") } }
    }
    @Published private(set) var noiseBit: Int?
    @Published private(set) var left: Battery?
    @Published private(set) var right: Battery?
    /// The case's level right now. The buds only report it while the lid is open.
    @Published private(set) var caseBattery: Battery?
    /// The last level the case reported, kept after the lid closes and across launches, for these buds.
    @Published private(set) var lastCase: CaseReading? = BudsController.loadLastCase(
        address: UserDefaults.standard.string(forKey: "lastBudsAddress"))
    /// Low-latency ("game") mode.
    @Published private(set) var gameMode: Bool?
    /// Golden Sound applies the hearing profile stored on the buds. Nil if the buds don't have it.
    @Published private(set) var goldenSound: Bool?
    /// The stored hearing profile's name; HeyMelody names it after the test's date and time.
    @Published private(set) var hearingProfile: String?
    /// The other on/off settings the buds reported; a setting they don't have is absent.
    @Published private(set) var switches: [BudsSwitch: Bool] = [:]
    /// Loudness of the buds' own sounds (connect tone, low battery), 1-10.
    @Published private(set) var promptVolume: Int?
    /// Bass boost strength, -5 to +5.
    @Published private(set) var bassLevel: Int?
    /// Firmware version as HeyMelody shows it, such as 138.138.105.
    @Published private(set) var firmware: String?
    /// The push types the buds offer; 04 means they can run a fit check.
    @Published private(set) var offeredEvents: Set<UInt8> = []
    @Published private(set) var fitTestRunning = false
    @Published private(set) var fitResult: [EarSide: FitResult] = [:]
    @Published private(set) var fitTestError: String?
    private var fitTimer: Timer?
    @Published private(set) var eqID: UInt8?
    @Published private(set) var customEQs: [CustomEQ] = []
    /// The app's own custom EQs for these buds; the one playing sits in the buds' custom slot.
    @Published private(set) var savedEQs: [SavedEQ] = []
    @Published private(set) var gestures: [EarSide: [Gesture: GestureAction]] = [:]
    @Published private(set) var callGestures: [EarSide: [CallGesture: CallAction]] = [:]
    /// Slide on each bud's stem; absent when the buds don't report one.
    @Published private(set) var slides: [EarSide: SlideAction] = [:]
    /// Taps and holds are switched off on these buds by Stop gestures, with their own settings kept.
    @Published private(set) var gesturesPaused = false
    @Published private(set) var findingBuds = false
    @Published private(set) var hosts: [Host] = []
    @Published private(set) var wear: [Int: Wear] = [:]  // 1 left, 2 right
    @Published private(set) var channelID: BluetoothRFCOMMChannelID?
    @Published private(set) var address: String?

    /// Capability bits from the buds' reply to hello (0x8100); nil until (or unless) they send one.
    @Published private(set) var capabilities: Set<Int>?

    /// What this model supports: the catalog entry for its product ID, or a safe generic one.
    var model: DeviceModel { DeviceCatalog.model(productID: productID, deviceName: deviceName) }
    /// Every bit -> modeType the buds may report (the developer view lists these).
    var layout: [Int: Int] { model.reportedBits }
    var availableModes: [NoiseMode] {
        NoiseMode.allCases.filter { mode in model.modeTypes.contains { ModeType.mode($0) == mode } }
    }
    var availableLevels: [ANCLevel] { ANCLevel.allCases.filter { model.modeTypes.contains($0.modeType) } }

    /// Whether to show a setting: nothing may rule it out (catalog, capability bit), and the buds must
    /// have answered for it, so a control never appears for something the model can't do.
    func supports(_ feature: DeviceFeature) -> Bool {
        if let features = model.features, !features.contains(feature) { return false }
        if let capabilities, !capabilities.contains(feature.capabilityBit) { return false }
        switch feature {
        case .noiseControl: return mode != nil && !availableModes.isEmpty
        case .equalizer: return eqID != nil && !eqChoices.isEmpty
        case .customEQ: return !customEQs.isEmpty
        case .lowLatency: return gameMode != nil
        case .gestures: return !gestures.isEmpty
        // No query to confirm it, so it needs positive word from the catalog or the capability bits.
        case .findBuds: return model.features != nil || capabilities != nil
        }
    }

    /// Built-in presets for this model, then the saved EQs (or, until those are known, the custom
    /// EQs as the buds report them).
    var eqChoices: [EQPreset] {
        model.eqPresets.map { EQPreset(id: .buds($0.0), name: EQPresets.name(forModeType: $0.1)) }
            + (savedEQs.isEmpty
                ? customEQs.map { EQPreset(id: .buds($0.id), name: $0.name) }
                : savedEQs.indices.map { EQPreset(id: .saved($0), name: savedEQs[$0].name) })
    }

    /// The choice that's playing, if the row has it.
    var currentEQ: EQPreset? {
        if activeCustomEQ != nil, !savedEQs.isEmpty {
            return activeSavedEQ.map { EQPreset(id: .saved($0), name: savedEQs[$0].name) }
        }
        guard let eqID else { return nil }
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

    /// Gesture actions for this brand (realme has its own assistant code and no noise-control
    /// gesture), plus noise control / low latency only when the buds have them.
    func gestureActions(for gesture: Gesture, current: GestureAction?) -> [GestureAction] {
        // A single tap only plays and pauses (HeyMelody offers nothing else for it).
        if gesture == .singleTap {
            return [.none, .playPause] + (current.map { [.none, .playPause].contains($0) ? [] : [$0] } ?? [])
        }
        var actions: [GestureAction] = model.brand == .realme
            ? [.none, .playPause, .previous, .next, .volumeUp, .volumeDown, .assistantRealme]
            : [.none, .playPause, .assistant, .previous, .next, .volumeUp, .volumeDown]
        if model.brand != .realme, supports(.noiseControl) { actions.append(.noiseControl) }
        if supports(.lowLatency) { actions.append(.lowLatency) }
        if let current, !actions.contains(current) { actions.append(current) }
        return actions
    }
    var activeCustomEQ: CustomEQ? { customEQs.first { $0.id == eqID } }
    /// Lowest earbud level, for the menu bar ring.
    var budsBattery: Int? { [left?.level, right?.level].compactMap { $0 }.min() }

    /// Receives a line for every packet sent/received and every connection event.
    var log: ((LogDirection, String) -> Void)?
    enum LogDirection { case sent, received, info }
    /// Called whenever the multipoint host list changes.
    var onHostsChange: (([Host]) -> Void)?
    /// Every decoded frame from the buds (developer tooling).
    var onFrame: ((Frame) -> Void)?

    // HeyMelody advertises both UUIDs on different generations of buds.
    private static let serviceUUIDs = [
        IOBluetoothSDPUUID(bytes: [
            0x00, 0x00, 0x07, 0x9A, 0xD1, 0x02, 0x11, 0xE1, 0x9B, 0x23, 0x00, 0x02, 0x5B, 0x00, 0xA5, 0xA5,
        ] as [UInt8], length: 16),
        IOBluetoothSDPUUID(bytes: [
        0x00, 0x00, 0x11, 0x07, 0xD1, 0x02, 0x11, 0xE1, 0x9B, 0x23, 0x00, 0x02, 0x5B, 0x00, 0xA5, 0xA5,
        ] as [UInt8], length: 16)
    ]
    /// realme buds take control commands on the standard serial-port service (Gadgetbridge).
    private static let standardSPP = IOBluetoothSDPUUID(uuid16: 0x1101)
    private static let fallbackChannels: [BluetoothRFCOMMChannelID] = [15, 12, 13]
    private static let retryDelays: [TimeInterval] = [1, 2, 3, 5, 8]

    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var pendingChannels: [BluetoothRFCOMMChannelID] = []
    private var parser = FrameParser()
    private var seq: UInt8 = 0
    /// Counts opened links, so a timer from an earlier link doesn't act on this one.
    private var linkNumber = 0
    /// Whether the connect-time reads went out for this link, and which replies they wait for.
    private var sessionStarted = false
    private var helloAnswered = false
    private var eventsAnswered = false
    private var retryTimer: Timer?
    private var retryCount = 0
    /// Control-channel opens that failed in a row, and when the next one may start. If the buds
    /// disconnect while the Mac sleeps, IOBluetooth can go on reporting them as connected, and
    /// every open just pages buds that aren't there. So after two failures, wait 6 s, 12 s, …
    /// up to 5 min between tries, until the buds really connect or a reconnect is asked for.
    private var failedOpens = 0
    private var nextOpen = Date.distantPast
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
    private var findTimer: Timer?
    private var channelOpenNotification: IOBluetoothUserNotification?
    /// RFCOMM channel IDs that carry the control protocol on the current buds.
    private var controlChannelIDs: Set<BluetoothRFCOMMChannelID> = []

    /// Whether to put back the noise mode and low latency last picked in the app when the buds connect.
    var rememberSettings: () -> Bool = { UserDefaults.standard.bool(forKey: "rememberSettings") }
    /// Set when the link comes up; cleared once the buds' first reading has been checked against
    /// the remembered settings.
    private var restoreNoise = false
    private var restoreLowLatency = false

    /// Noise queries still in flight. Answers to queries sent before the latest mode change describe
    /// the old mode, so they're dropped instead of flipping the UI back for a moment.
    private var outstandingNoiseQueries: Set<UInt8> = []
    private var staleNoiseQueries: Set<UInt8> = []
    /// In-flight EQ changes awaiting confirmation from the buds.
    private var pendingEQID: UInt8?
    private var eqGeneration: Int = 0
    private var eqWatchdog: DispatchWorkItem?
    /// A mode change requested while the link was down; sent as soon as it comes up.
    private var queuedMode: (NoiseMode, ANCLevel?)?

    override init() {
        super.init()
        // Show the buds' Bluetooth name straight away, even before they connect.
        if let name = pairedBuds()?.name { deviceName = name }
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
        pollTimer = Self.timer(30, repeats: true) { [weak self] in self?.refresh() }
        // Safety net for every path above: if the buds are connected to this Mac but the app
        // isn't talking to them, connect — no Retry click needed.
        healthTimer = Self.timer(3, repeats: true) { [weak self] in
            guard let self, !self.released, self.link == .searching, Date() >= self.nextOpen, self.findBuds() != nil else { return }
            self.log?(.info, "buds are connected but the app isn't, connecting")
            self.retryCount = 0
            self.connect()
        }
    }

    /// Timers in the common run-loop modes, so they also fire while a menu or the popover is open.
    private static func timer(_ interval: TimeInterval, repeats: Bool, _ block: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in block() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    /// Asked for (or the link just broke), so it also skips any wait from earlier failures.
    func reconnect() {
        // After Release to phone, an explicit reconnect means "bring them back".
        if released { useOnThisMac(); return }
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
        send(Command.battery)
        queryNoise()
        queryHosts()
        expectReply()
    }

    /// Switches immediately: the UI updates before the buds answer, and their acknowledgement
    /// triggers a single confirming query.
    func setMode(_ mode: NoiseMode, level: ANCLevel? = nil) {
        guard link == .connected else {
            queuedMode = (mode, level)
            if link == .searching { reconnect() }
            return
        }
        // Plain "ANC" uses the last level picked, so the level row always shows a selection;
        // models without levels use their plain ANC mode.
        var level = level
        if mode == .anc, level == nil, !availableLevels.isEmpty {
            level = self.level ?? UserDefaults.standard.string(forKey: "lastANCLevel").flatMap(ANCLevel.init(rawValue:))
            if level.map(availableLevels.contains) != true { level = availableLevels.first }
        }
        let type = switch mode {
        case .off: ModeType.off
        case .transparency: ModeType.transparency
        case .anc: level?.modeType ?? ModeType.anc
        }
        guard let bit = model.bit(forType: type) else {
            log?(.info, "mode \(mode) not supported by \(productID ?? "unknown model")")
            return
        }
        self.mode = mode
        self.level = mode == .anc ? level : nil
        remember { $0.mode = mode.rawValue; $0.level = level?.rawValue }
        setNoiseBit(bit)
    }

    func cycleMode() {
        let order: [NoiseMode] = [.anc, .transparency, .off].filter(availableModes.contains)
        guard !order.isEmpty else { return }
        let next = order[((order.firstIndex(of: mode ?? .off) ?? order.count - 1) + 1) % order.count]
        setMode(next)
    }

    /// Developer: set any bit of the noise-mode mask, including ones the UI doesn't name.
    func setNoiseBit(_ bit: Int) {
        // Payload: 01 01 <little-endian bitmask with the mode's bit set>
        let mask = 1 << bit
        var payload: [UInt8] = [0x01, 0x01]
        for i in 0...(bit / 8) { payload.append(UInt8((mask >> (8 * i)) & 0xFF)) }
        staleNoiseQueries.formUnion(outstandingNoiseQueries)
        noiseBit = bit
        if let type = layout[bit] {
            mode = ModeType.mode(type)
            if let lvl = ANCLevel(modeType: type) { level = lvl }
        }
        send(Command.setNoise, payload)
        expectReply()
    }

    /// Developer: low-latency "game mode" switch (misc config 0x06).
    func setGameMode(_ on: Bool) {
        gameMode = on
        remember { $0.lowLatency = on }
        send(Command.setSwitch, [Feature.lowLatency, on ? 1 : 0])
        expectReply()
    }

    func setGoldenSound(_ on: Bool) {
        guard goldenSound != nil else { return }
        goldenSound = on
        send(Command.setSwitch, [Feature.goldenSound, on ? 1 : 0])
        expectReply()
        // No push confirms this switch, so read it back once the buds have applied it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.link == .connected else { return }
            self.send(Command.switchQuery, [0x01, Feature.goldenSound])
        }
    }

    /// Turns one of the other switches on or off, then reads it back once the buds have applied it.
    func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard switches[setting] != nil else { return }
        switches[setting] = on
        send(Command.setSwitch, [setting.rawValue, on ? 1 : 0])
        expectReply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.link == .connected else { return }
            self.send(Command.switchQuery, [0x01, setting.rawValue])
        }
    }

    /// Each change plays a prompt at the new volume, so the slider sends only when let go.
    func setPromptVolume(_ level: Int) {
        guard promptVolume != nil, (1...10).contains(level) else { return }
        promptVolume = level
        send(Command.setPromptVolume, [UInt8(level)])
        expectReply()
    }

    func setBassLevel(_ level: Int) {
        guard bassLevel != nil else { return }
        let level = max(-5, min(5, level))
        bassLevel = level
        send(Command.setBassLevel, [0xFB, 0x05, UInt8(bitPattern: Int8(level))])
        expectReply()
    }

    // MARK: - Fit check

    var supportsFitTest: Bool { offeredEvents.contains(0x04) }

    /// Plays a sound in both ears and measures the seal. The buds push the result about 9 s later.
    func startFitTest() {
        guard link == .connected, supportsFitTest, !fitTestRunning else { return }
        fitResult = [:]
        fitTestError = nil
        fitTestRunning = true
        send(Command.fitTest, [0x01])
        expectReply()
        fitTimer?.invalidate()
        fitTimer = Self.timer(15, repeats: false) { [weak self] in
            self?.finishFitTest(error: "The buds didn't send a result. Try again.")
        }
    }

    func stopFitTest() {
        if fitTestRunning { finishFitTest(error: nil) }
    }

    private func finishFitTest(error: String?) {
        fitTimer?.invalidate()
        fitTimer = nil
        if fitTestRunning, link == .connected { send(Command.fitTest, [0x00]) }
        fitTestRunning = false
        if let error { fitTestError = error }
    }

    /// Push: 04 (<side> <result>)*
    private func parseFit(_ p: [UInt8]) {
        var result: [EarSide: FitResult] = [:]
        var i = 1
        while i + 1 < p.count {
            if let side = EarSide(rawValue: p[i]) { result[side] = FitResult(code: p[i + 1]) }
            i += 2
        }
        fitResult = result
        finishFitTest(error: nil)
    }

    /// Payload: 00 03 0C (<side> <freq> <value>)×12 <id, 4 bytes> <name>
    private func parseHearingProfile(_ p: [UInt8]) {
        guard p.count >= 3, p[0] == 0 else { hearingProfile = nil; return }
        let end = 3 + Int(p[2]) * 3
        guard p[2] > 0, p.count >= end + 4 else { hearingProfile = nil; return }
        let name = String(decoding: p[(end + 4)...], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        hearingProfile = name.isEmpty ? "a saved test" : name
    }

    /// Waits for the buds to confirm `id`: a 0x0504 push or a matching read-back clears it;
    /// otherwise re-read after 1.2 s and take whatever the buds report.
    private func expectEQ(_ id: UInt8, list: Bool = false) {
        pendingEQID = id
        eqGeneration &+= 1
        let gen = eqGeneration
        eqWatchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.eqGeneration == gen else { return }
            self.pendingEQID = nil
            self.send(Command.eqQuery)
            if list { self.send(Command.eqListQuery, [0x01, 0x05]) }
        }
        eqWatchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    func setEQ(_ id: UInt8) {
        eqID = id
        expectEQ(id)
        send(Command.setEQ, [id])
        expectReply()
    }

    /// Band gains from the sliders, for the custom EQ that's playing and the saved EQ it holds.
    func setCustomEQ(gains: [Int]) {
        let active = activeSavedEQ
        writeCustomSlot(gains: gains)
        if let active, let slot = activeCustomEQ {
            savedEQs[active].gains = slot.bands.map(\.gain)
            storeSavedEQs()
        }
    }

    /// Loads a name and band gains into the buds' custom slot, which also makes it the active EQ
    /// (HeyMelody setEqInfo, action 2 = apply existing).
    /// Payload: 02 <min> <max> <id> <name len> <name> <band count> (<Hz lo> <Hz hi> <gain>)*
    private func writeCustomSlot(name: String? = nil, gains: [Int]) {
        guard var eq = activeCustomEQ ?? customEQs.first,
              let index = customEQs.firstIndex(where: { $0.id == eq.id }) else { return }
        if let name { eq.name = name }
        for i in eq.bands.indices where i < gains.count {
            eq.bands[i].gain = min(max(gains[i], eq.minGain), eq.maxGain)
        }
        customEQs[index] = eq
        eqID = eq.id
        eqWriteAt = Date()
        expectEQ(eq.id, list: true)
        let name = Array(eq.name.utf8.prefix(255))
        var payload: [UInt8] = [0x02, UInt8(bitPattern: Int8(eq.minGain)), UInt8(bitPattern: Int8(eq.maxGain)), eq.id,
                                UInt8(name.count)]
        payload += name
        payload.append(UInt8(eq.bands.count))
        for band in eq.bands {
            payload += [UInt8(band.hz & 0xFF), UInt8((band.hz >> 8) & 0xFF), UInt8(bitPattern: Int8(band.gain))]
        }
        send(Command.setCustomEQ, payload)
        expectReply()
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
        guard let slot = activeCustomEQ ?? customEQs.first else { return }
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
        guard let slot = customEQs.first, let key = device?.addressString else { return }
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

    /// Plays the buds' locator sound. It's loud; it stops by itself after 30 s.
    func findBuds(_ start: Bool) {
        findingBuds = start
        send(Command.findBuds, [start ? 1 : 0])
        findTimer?.invalidate()
        if start {
            findTimer = Self.timer(30, repeats: false) { [weak self] in self?.findBuds(false) }
        }
    }

    func setGesture(_ action: GestureAction, for gesture: Gesture, side: EarSide) {
        gestures[side, default: [:]][gesture] = action
        writeGestures([[side.rawValue, 0x01, gesture.rawValue, action.rawValue]])
    }

    /// What a call gesture can do: each has one action besides None, as in HeyMelody.
    func callActions(for gesture: CallGesture, current: CallAction?) -> [CallAction] {
        let actions: [CallAction] = gesture == .doubleTap ? [.none, .answerOrEnd] : [.none, .decline]
        if let current, !actions.contains(current) { return actions + [current] }
        return actions
    }

    func setSlide(_ action: SlideAction, side: EarSide) {
        slides[side] = action
        writeGestures([[side.rawValue, 0x01, 0x05, action.rawValue]])
    }

    func setCallGesture(_ action: CallAction, for gesture: CallGesture, side: EarSide) {
        callGestures[side, default: [:]][gesture] = action
        writeGestures([[side.rawValue, 0x06, gesture.rawValue, action.rawValue]])
    }

    /// Payload: <count> (<side> <context 01 = music, 06 = call> <gesture> <action>)*. The buds take several
    /// at once and answer once; the reply asks for the list again.
    private func writeGestures(_ entries: [[UInt8]]) {
        guard !entries.isEmpty else { return }
        gestureWriteAt = Date()
        send(Command.setGesture, [UInt8(entries.count)] + entries.flatMap { $0 })
        expectReply()
    }

    // MARK: - Stopping gestures

    /// Every music-context gesture the buds report, as side → gesture code → action code.
    private var musicGestures: [EarSide: [UInt8: UInt8]] = [:]
    private var gestureWriteAt = Date.distantPast
    /// Single tap, double tap, triple tap and touch & hold. Slide (05) has its own picker and is
    /// left as it is.
    private static let stoppableGestures: ClosedRange<UInt8> = 1...4
    /// Saved gestures per pair of buds, "side-gesture" → action, while they're stopped.
    private static let pausedGesturesKey = "pausedGestures"

    /// Sets every tap and hold to None, keeping what they did so Resume can put it back, even
    /// after the app or the Mac restarts.
    func pauseGestures() {
        guard link == .connected, !gesturesPaused, let key = device?.addressString else { return }
        var saved: [String: Int] = [:]
        var entries: [[UInt8]] = []
        for side in EarSide.allCases {
            for (code, action) in (musicGestures[side] ?? [:]).sorted(by: { $0.key < $1.key })
            where Self.stoppableGestures.contains(code) && action != 0 {
                saved["\(side.rawValue)-\(code)"] = Int(action)
                entries.append([side.rawValue, 0x01, code, 0x00])
            }
        }
        guard !entries.isEmpty else { return }
        Self.setPausedGestures(saved, for: key)
        log?(.info, "stopping \(entries.count) gestures")
        gesturesPaused = true
        writeGestures(entries)
    }

    func resumeGestures() {
        guard link == .connected, let key = device?.addressString else { return }
        let saved = Self.pausedGestures()[key] ?? [:]
        Self.setPausedGestures(nil, for: key)
        gesturesPaused = false
        let entries = saved.keys.sorted().compactMap { name -> [UInt8]? in
            let parts = name.split(separator: "-").compactMap { UInt8($0) }
            guard parts.count == 2, let action = saved[name] else { return nil }
            return [parts[0], 0x01, parts[1], UInt8(truncatingIfNeeded: action)]
        }
        log?(.info, "resuming \(entries.count) gestures")
        writeGestures(entries)
    }

    /// Stopped means gestures were saved here and the buds still have every tap and hold off. If
    /// one is back on (set in the phone app, say), the stop is over and the saved copy goes.
    private func syncGesturePause() {
        guard let key = device?.addressString, Self.pausedGestures()[key] != nil else {
            if gesturesPaused { gesturesPaused = false }
            return
        }
        let anyOn = musicGestures.values.contains { $0.contains { Self.stoppableGestures.contains($0.key) && $0.value != 0 } }
        if !anyOn {
            if !gesturesPaused { gesturesPaused = true }
        } else if Date().timeIntervalSince(gestureWriteAt) > 2 {
            // Not a reply racing our own write: they really were turned back on elsewhere.
            Self.setPausedGestures(nil, for: key)
            if gesturesPaused { gesturesPaused = false }
        }
    }

    private static func pausedGestures() -> [String: [String: Int]] {
        UserDefaults.standard.dictionary(forKey: pausedGesturesKey) as? [String: [String: Int]] ?? [:]
    }

    private static func setPausedGestures(_ saved: [String: Int]?, for key: String) {
        var all = pausedGestures()
        all[key] = saved
        UserDefaults.standard.set(all, forKey: pausedGesturesKey)
    }

    func queryHosts() { send(Command.multipointQuery) }

    // MARK: - Switching between devices

    /// A phone (or other device) besides this Mac is connected to the buds.
    var otherHostConnected: Bool { hosts.contains { !$0.isThisMac && $0.connected } }

    /// Let go of the buds so the phone can have the audio. The Mac stays paired, and "Use on this
    /// Mac" (or connecting from System Settings) brings them back.
    func releaseToOtherDevice(reason: String = "asked") {
        // Only buds connected to this Mac can be let go; otherwise this would just stop reconnects.
        guard !released, findBuds() != nil else { return }
        log?(.info, "releasing buds from this Mac (\(reason))")
        released = true
        releasedAt = Date()
        pendingRelease = nil
        takeBackArmed = false
        playingSince = nil
        retryTimer?.invalidate()
        let target = device ?? pairedBuds()
        closeChannel()
        left = nil; right = nil; caseBattery = nil
        if let target, target.isConnected() { target.closeConnection() }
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
    private var takeBackTimer: Timer?

    private func beginTakeBack() {
        takingBack = true
        takeBackUntil = Date() + 30
        lastPage = .distantPast
        pageInFlight = false
        takeBackTimer?.invalidate()
        // A page can fail or time out (the phone is busy with the buds); keep asking every 4 s.
        takeBackTimer = Self.timer(4, repeats: true) { [weak self] in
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
        takeBackTimer?.invalidate()
        takeBackTimer = nil
    }

    /// Set when the buds are brought back on purpose, so the output follows once they're up.
    private var wantDefaultOutput = false
    /// True from a take-back until the link after it comes up, for the "back on this Mac" message.
    private(set) var cameBackFromRelease = false

    private func applyDefaultOutputIfWanted() {
        guard wantDefaultOutput else { restoreMutedOutput(); return }
        wantDefaultOutput = false
        BudsAudio.makeDefaultOutput(address: address) { [weak self] ok in
            self?.log?(.info, ok ? "buds are now the Mac's audio output" : "couldn't select the buds as audio output")
            self?.restoreMutedOutput()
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
    var otherHostName: String? { hosts.first { !$0.isThisMac && $0.connected }?.name }

    private func startIdleMonitor() {
        idleTimer?.invalidate()
        idleTimer = Self.timer(1, repeats: true) { [weak self] in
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

    /// Developer: send an arbitrary command.
    func sendRaw(command: UInt16, payload: [UInt8]) {
        send(command, payload)
    }

    /// Developer: fire every 0x01xx query and let the packet log show what answers.
    func scanQueries() {
        for (i, cmd) in (UInt16(0x0101)...UInt16(0x0120)).enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.08) { [weak self] in
                self?.send(cmd)
            }
        }
    }

    // MARK: - Connection

    /// Connected buds, preferring ones that advertise the HeyMelody control service.
    private func findBuds() -> IOBluetoothDevice? {
        let connected = ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? [])
            .filter { $0.isConnected() && Self.looksLikeBuds($0) }
        return connected.first(where: Self.hasControlService) ?? connected.first
    }

    /// The buds this Mac last talked to, or any paired buds; connected or not.
    private func pairedBuds() -> IOBluetoothDevice? {
        let paired = ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []).filter(Self.looksLikeBuds)
        let last = UserDefaults.standard.string(forKey: "lastBudsAddress")
        return paired.first { $0.addressString == last } ?? paired.first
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

    /// OnePlus, OPPO, realme (and DIZO) buds: either they advertise the HeyMelody service, which
    /// also catches renamed buds, or their name carries the brand. A bare "buds" isn't enough, so
    /// other makers' earbuds are left alone.
    private static func looksLikeBuds(_ d: IOBluetoothDevice) -> Bool {
        if hasControlService(d) { return true }
        let name = (d.name ?? "").lowercased()
        return ["oneplus", "oppo", "enco", "realme", "dizo"].contains { name.contains($0) }
    }

    private static func hasControlService(_ d: IOBluetoothDevice) -> Bool {
        let records = (d.services as? [IOBluetoothSDPServiceRecord]) ?? []
        return records.contains { ($0.getServiceName() ?? "").lowercased().contains("enco") }
            || serviceUUIDs.contains { d.getServiceRecord(for: $0) != nil }
    }

    private func connect() {
        retryTimer?.invalidate()
        guard channel == nil, link != .connecting else {
            log?(.info, "connect skipped (\(channel == nil ? "no channel" : "channel open"), \(link))")
            return
        }
        guard !released else { link = .searching; return }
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
        if let previous = device, previous.addressString != buds.addressString { resetDeviceState() }
        device = buds
        deviceName = buds.name ?? deviceName
        address = buds.addressString?.uppercased().replacingOccurrences(of: "-", with: ":")
        UserDefaults.standard.set(buds.addressString, forKey: "lastBudsAddress")
        let saved = Self.loadLastCase(address: buds.addressString)
        if lastCase != saved { lastCase = saved }
        link = .connecting

        // Use the channel advertised by the "enco link" SDP record (15 on the Buds 4) or the
        // HeyMelody SPP UUID; only guess the channels other models use if neither is there.
        var channels: [BluetoothRFCOMMChannelID] = []
        let records = (buds.services as? [IOBluetoothSDPServiceRecord]) ?? []
        let named = records.filter { ($0.getServiceName() ?? "").lowercased().contains("enco") }
        var uuidRecords = Self.serviceUUIDs.compactMap { buds.getServiceRecord(for: $0) }
        // realme: the standard serial port, but only when there's no HeyMelody service to use.
        if named.isEmpty, uuidRecords.isEmpty, let spp = buds.getServiceRecord(for: Self.standardSPP) {
            uuidRecords.append(spp)
        }
        for record in named + uuidRecords {
            var id: BluetoothRFCOMMChannelID = 0
            if record.getRFCOMMChannelID(&id) == kIOReturnSuccess, !channels.contains(id) { channels.append(id) }
        }
        if channels.isEmpty {
            channels = Self.fallbackChannels
            buds.performSDPQuery(nil)  // refresh the records for the next attempt
        }
        pendingChannels = channels
        controlChannelIDs = Set(channels)
        openNextChannel()
    }

    private func openNextChannel() {
        guard let device, !pendingChannels.isEmpty else {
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
                self.closeChannel()
                // Stay in .connecting while trying the next channel: openNextChannel treats any other
                // state as "already handled" and would drop the open it just started.
                self.link = .connecting
                self.openNextChannel()
            }
        } else {
            log?(.info, "open channel \(id) failed: \(String(format: "0x%08x", result))")
            openNextChannel()
        }
    }

    private func closeChannel() {
        watchdog?.cancel()
        watchdog = nil
        connectingWatchdog?.cancel()
        connectingWatchdog = nil
        channel?.setDelegate(nil)
        channel?.close()
        channel = nil
        channelID = nil
        parser = FrameParser()
        outstandingNoiseQueries = []
        staleNoiseQueries = []
        pendingEQID = nil
        eqWatchdog?.cancel()
        eqWatchdog = nil
        if link != .searching { link = .searching }
    }

    /// Last line of defence: no connection attempt may sit in "Connecting…" for more than 8 s.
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

    private func openFailed() {
        failedOpens += 1
        guard failedOpens >= 2 else { return }
        let wait = min(300, 3 * pow(2, Double(failedOpens - 1)))
        nextOpen = Date() + wait
        log?(.info, "control channel failed \(failedOpens) times in a row, next try in \(Int(wait)) s")
    }

    /// Tears down a dead channel and schedules a backed-off retry without resetting `failedOpens`.
    private func linkFailed() {
        closeChannel()
        openFailed()
        scheduleRetry()
    }

    /// Quick retries first (the buds often need a second after connecting), then every 8 s.
    private func scheduleRetry() {
        retryTimer?.invalidate()
        let delay = Self.retryDelays[min(retryCount, Self.retryDelays.count - 1)]
        retryCount += 1
        retryTimer = Self.timer(delay, repeats: false) { [weak self] in self?.connect() }
    }

    /// If the buds don't answer a request within 3 s the link is dead (sleep, out of range
    /// without a close callback…), so start over.
    private func expectReply() {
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
        guard Self.looksLikeBuds(device), channel == nil else { return }
        if released {
            // The disconnect we caused can echo back as a connect; a later one is the user (or the
            // buds) bringing them back to this Mac.
            guard Date().timeIntervalSince(releasedAt) > 5 else { return }
            released = false
        }
        log?(.info, "\(device.name ?? "buds") connected to Mac")
        retryCount = 0
        failedOpens = 0
        nextOpen = .distantPast
        // Give the buds a moment to finish setting up audio profiles before opening RFCOMM:
        // at 1.5 s the open hangs; by ~3 s it succeeds in under 0.2 s.
        retryTimer?.invalidate()
        retryTimer = Self.timer(3, repeats: false) { [weak self] in self?.connect() }
    }

    @objc private func deviceDidDisconnect(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.deviceDidDisconnect(note, device: device) }
            return
        }
        log?(.info, "\(device.name ?? "buds") disconnected from Mac")
        closeChannel()
        left = nil; right = nil; caseBattery = nil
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
        cameBackFromRelease = wantDefaultOutput
        link = .connected
        cameBackFromRelease = false
        retryCount = 0
        disconnectNotification?.unregister()
        disconnectNotification = device?.register(forDisconnectNotification: self,
                                                  selector: #selector(deviceDidDisconnect(_:device:)))
        // A mode picked while disconnected is newer than the remembered one, so it wins.
        restoreNoise = rememberSettings() && queuedMode == nil
        restoreLowLatency = rememberSettings()
        applyDefaultOutputIfWanted()
        // First what the buds are: their command list, product ID and the pushes they offer. The rest
        // waits for those answers, so nothing goes out that the buds haven't listed. Buds that don't
        // answer within a second get what this app has always sent.
        linkNumber &+= 1
        let thisLink = linkNumber
        sessionStarted = false
        helloAnswered = false
        eventsAnswered = false
        send(Command.hello)
        send(Command.productID)
        send(Command.eventsOffered)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.linkNumber == thisLink else { return }
            self.startSession()
        }
        // A mode requested while disconnected waits for the product ID, so it uses the right layout.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.applyQueuedMode() }
    }

    /// Subscribes to pushes and reads the buds' state, once per link.
    private func startSession() {
        guard link == .connected, !sessionStarted else { return }
        sessionStarted = true
        // Pushes: battery, wear, noise mode, the fit check's result and the multipoint host list,
        // kept to the ones the buds offer. The host list isn't offered by Buds 4, which still push it.
        var events: [UInt8] = [0x01, 0x02, 0x03, 0x04]
        if !offeredEvents.isEmpty { events = events.filter(offeredEvents.contains) }
        if allowed(Command.multipointQuery) { events.append(0x06) }
        if allowed(Command.subscribe) {
            // The first byte is the number of ids, not a byte count.
            send(Command.subscribe, [UInt8(events.count)] + events)
        } else {
            for event in events { send(Command.subscribeOne, [event]) }
        }
        send(Command.wearStatus)
        send(Command.multipointQuery)
        send(Command.eqQuery)
        send(Command.eqListQuery, [0x01, 0x05])
        // One id per query: a long list makes some buds drop the link. Buds leave out ids they lack.
        for id in [Feature.lowLatency, Feature.goldenSound] + BudsSwitch.allCases.map(\.rawValue) {
            send(Command.switchQuery, [0x01, id])
        }
        send(Command.gestureQuery)
        send(Command.firmware)
        send(Command.promptVolumeQuery)
        send(Command.bassLevelQuery)
        refresh()
    }

    /// Commands that need a bit in the buds' command list (the reply to hello), per HeyMelody's
    /// table as written up by QuickBuds. Commands not listed here are always allowed.
    private static let commandBits: [UInt16: Int] = [
        Command.firmware: 0, Command.gestureQuery: 3, Command.setGesture: 3, Command.wearStatus: 4,
        Command.findBuds: 5, Command.setSwitch: 7, Command.noiseQuery: 8, Command.setNoise: 8,
        Command.fitTest: 9, Command.eqQuery: 10, Command.setEQ: 10, Command.hearingProfile: 19,
        Command.subscribe: 22, Command.multipointQuery: 29, Command.multipointSet: 29,
        Command.eqListQuery: 34, Command.setCustomEQ: 34, Command.bassLevelQuery: 38,
        Command.setBassLevel: 38, Command.promptVolumeQuery: 57, Command.setPromptVolume: 57,
    ]

    /// Commands this app added after learning the table; they wait for the buds' list.
    private static let listedOnly: Set<UInt16> = [
        Command.firmware, Command.bassLevelQuery, Command.setBassLevel,
        Command.promptVolumeQuery, Command.setPromptVolume,
    ]

    /// Whether the buds take this command. Without their list, only what this app always sent.
    private func allowed(_ command: UInt16) -> Bool {
        guard let bit = Self.commandBits[command] else { return true }
        guard let capabilities else { return !Self.listedOnly.contains(command) }
        return capabilities.contains(bit)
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
            guard link != .connected, Date() >= nextOpen, opened.isOpen(),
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
        closeChannel()
        scheduleRetry()
    }

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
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
        for frame in parser.feed(bytes) { handle(frame) }
    }

    // MARK: - Frames

    private func send(_ command: UInt16, _ payload: [UInt8] = []) {
        guard let channel, allowed(command) else { return }
        seq &+= 1
        write(Frame(command: command, seq: seq, payload: payload), on: channel)
    }

    /// Answers a request from the buds: the same command with the reply bit, and their seq.
    private func reply(to request: Frame, _ payload: [UInt8]) {
        guard let channel else { return }
        write(Frame(command: request.command | 0x8000, seq: request.seq, payload: payload), on: channel)
    }

    private func write(_ frame: Frame, on channel: IOBluetoothRFCOMMChannel) {
        var data = [UInt8](frame.encoded())
        log?(.sent, hex(data))
        let result = channel.writeSync(&data, length: UInt16(data.count))
        if result != kIOReturnSuccess {
            log?(.info, "write failed: \(String(format: "0x%08x", result)), reconnecting")
            linkFailed()
        }
    }

    private func queryNoise() {
        guard allowed(Command.noiseQuery) else { return }
        send(Command.noiseQuery, [0x01, 0x01])
        outstandingNoiseQueries.insert(seq)
    }

    private func handle(_ frame: Frame) {
        onFrame?(frame)
        let p = frame.payload
        switch frame.command {
        case Command.productID | 0x8000:
            if p.count >= 4, p[0] == 0 {
                let pid = DeviceCatalog.normalised(productID: String(format: "%02X%02X%02X", p[3], p[2], p[1]))
                productID = pid
                if !model.name.isEmpty, device?.name == nil || deviceName == "Earbuds" || deviceName == "OnePlus Buds" { deviceName = model.name }
                applyQueuedMode()
            }
        case Command.hello | 0x8000:
            parseCapabilities(p)
            helloAnswered = true
            if eventsAnswered { startSession() }
        case Command.battery | 0x8000:
            parseBattery(p, complete: true)
        case Command.noiseQuery | 0x8000:
            outstandingNoiseQueries.remove(frame.seq)
            if staleNoiseQueries.remove(frame.seq) != nil { return }
            parseNoise(p, prefix: 0x00)
        case Command.setNoise | 0x8000:
            // Acknowledged: read back which level the buds actually picked.
            if p.first != 0 { log?(.info, "mode change rejected: \(hex(p))") }
            queryNoise()
        case Command.setSwitch | 0x8000:
            // An accepted switch is confirmed by a push about half a second later; reading it back
            // straight away still returns the old value and flicks the toggle. Re-read only on refusal.
            if p.first != 0 {
                log?(.info, "switch rejected: \(hex(p))")
                send(Command.switchQuery, [0x01, Feature.lowLatency])
                if goldenSound != nil { send(Command.switchQuery, [0x01, Feature.goldenSound]) }
                for s in switches.keys { send(Command.switchQuery, [0x01, s.rawValue]) }
            }
        case Command.switchQuery | 0x8000:
            parseSwitches(p)
        case Command.eventsOffered | 0x8000:
            if p.count >= 2, p[0] == 0 { offeredEvents = Set(p.dropFirst(2).prefix(Int(p[1]))) }
            eventsAnswered = true
            if helloAnswered { startSession() }
        case Command.hearingProfile | 0x8000:
            parseHearingProfile(p)
        case Command.fitTest | 0x8000:
            // 0 started (or stopped); 14 means a bud isn't in an ear.
            if let status = p.first, status != 0, fitTestRunning {
                finishFitTest(error: status == 14 ? "Put both buds in your ears first."
                                                  : "The buds couldn't start the check (\(status)).")
            }
        case Command.eqQuery | 0x8000:
            if p.count >= 2, p[0] == 0 {
                let reported = p[1]
                if let pending = pendingEQID {
                    if reported == pending {
                        // The buds confirmed the preset we asked for.
                        pendingEQID = nil
                        eqWatchdog?.cancel()
                        eqID = reported
                    }
                    // Anything else is a reply from before the switch finished, so it's ignored.
                } else {
                    // Nothing pending, so this is what the buds are playing.
                    eqID = reported
                }
            }
        case Command.eqListQuery | 0x8000:
            parseEQList(p)
        case Command.setEQ | 0x8000, Command.setCustomEQ | 0x8000:
            let custom = (frame.command & ~0x8000) == Command.setCustomEQ
            if p.first != 0 {
                log?(.info, "\(custom ? "custom " : "")EQ change rejected: \(hex(p))")
                eqWatchdog?.cancel()
                pendingEQID = nil
                send(Command.eqQuery)
                if custom { send(Command.eqListQuery, [0x01, 0x05]) }
            } else {
                let gen = eqGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self, self.link == .connected, self.eqGeneration == gen else { return }
                    if self.pendingEQID != nil { self.send(Command.eqQuery) }
                    if custom { self.send(Command.eqListQuery, [0x01, 0x05]) }
                }
            }
        case Command.gestureQuery | 0x8000:
            parseGestures(p)
        case Command.setGesture | 0x8000:
            if p.first != 0 { log?(.info, "gesture change rejected: \(hex(p))") }
            send(Command.gestureQuery)
        case Command.findBuds | 0x8000:
            // Status 0 accepts a start; the buds answer a stop with 1, so only a start can fail.
            if findingBuds, p.first != 0 {
                log?(.info, "find earbuds rejected: \(hex(p))")
                findingBuds = false
            }
        case Command.multipointQuery | 0x8000:
            parseHosts(p)
        case Command.multipointSet | 0x8000:
            if p.first != 0 { log?(.info, "multipoint action rejected: \(hex(p))") }
        case Command.wearStatus | 0x8000:
            parseWear(p)
        case Command.statusPush:
            handlePush(frame)
        case Command.switchPush:
            applySwitches(p)
        case Command.firmware | 0x8000:
            parseFirmware(p)
        case Command.promptVolumeQuery | 0x8000, Command.setPromptVolume | 0x8000:
            if p.count >= 2, p[0] == 0, (1...10).contains(Int(p[1])) { promptVolume = Int(p[1]) }
        case Command.bassLevelQuery | 0x8000:
            // 00 FB 05 <level>: the range tag (-5...+5), then the level.
            if p.count >= 4, p[0] == 0 { bassLevel = max(-5, min(5, Int(Int8(bitPattern: p[3])))) }
        case Command.setBassLevel | 0x8000:
            if p.first != 0 { log?(.info, "bass level rejected: \(hex(p))") }
            send(Command.bassLevelQuery)
        // Requests from the buds, answered as HeyMelody answers them. Some firmwares (Nord Buds 3 Pro)
        // reset the link a few seconds after connecting when the time request goes unanswered.
        case Command.timeRequest:
            let now = UInt32(clamping: Int(Date().timeIntervalSince1970))
            reply(to: frame, [0x00] + withUnsafeBytes(of: now.littleEndian) { Array($0) })
        case Command.appListRequest:
            reply(to: frame, [0x00, 0x01, 0x00])  // the app in front isn't on the buds' list
        case Command.appCapabilityRequest:
            reply(to: frame, [0x00, 0x00, 0x00])  // no fast discovery
        case Command.spatialModeRequest:
            reply(to: frame, [0x01])
        case Command.eqPush:
            if let id = p.first {
                log?(.info, "EQ push: preset \(id)")
                if let pending = pendingEQID {
                    // A late push for an earlier pick is ignored.
                    if id == pending {
                        eqWatchdog?.cancel()
                        pendingEQID = nil
                        eqID = id
                    }
                } else {
                    // Changed elsewhere: a gesture or the phone app.
                    eqID = id
                }
            }
        default:
            break
        }
    }

    /// 0x0204 pushes start with the subscription type; the rest is laid out like the matching reply.
    private func handlePush(_ frame: Frame) {
        let p = frame.payload
        switch p.first {
        case 0x01: parseBattery(p, complete: false)
        case 0x02: parseWear(p)
        case 0x03: parseNoise(p, prefix: 0x03)
        case 0x04: parseFit(p)
        case 0x05 where p.count >= 2: gameMode = p[1] != 0
        case 0x06: parseHosts(p)
        // Connected-device info and diagnostics: acknowledged as HeyMelody does, nothing to show.
        case 0xF2: reply(to: frame, [0x00, 0xF2])
        case 0xF4: reply(to: frame, Self.diagnosticAnswer(Data(p.dropFirst())))
        case let code? where code >= 0xF0: break  // gesture and debug channels
        default: refresh()
        }
    }

    /// 00 F4 {"cmd":<the push's cmd>}; 01 F4 when the push isn't a JSON object.
    private static func diagnosticAnswer(_ body: Data) -> [UInt8] {
        guard !body.isEmpty else { return [0x00, 0xF4] }
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return [0x01, 0xF4] }
        guard let cmd = object["cmd"],
              let json = try? JSONSerialization.data(withJSONObject: ["cmd": cmd]) else { return [0x00, 0xF4] }
        return [0x00, 0xF4] + [UInt8](json)
    }

    /// Payload: 00 <count> then "deviceType,versionType,version" triples in one comma-separated
    /// string (1 left, 2 right, 3 case). HeyMelody shows the type-2 versions joined by dots.
    private func parseFirmware(_ p: [UInt8]) {
        guard p.count > 2, p[0] == 0 else { return }
        let fields = String(decoding: p.dropFirst(2), as: UTF8.self)
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) }
        let triples = stride(from: 0, to: fields.count - 2, by: 3).map { (fields[$0], fields[$0 + 1], fields[$0 + 2]) }
        let main = triples.filter { $0.1 == "2" }.map(\.2)
        let versions = main.isEmpty ? triples.map(\.2) : main
        if !versions.isEmpty { firmware = versions.joined(separator: ".") }
    }

    /// Payload: <status> <count> (<id> <level | 0x80 if charging>)*  — id 1 left, 2 right, 3 case.
    /// `complete`: a reply to the battery query, which lists every part the buds can see. A push may
    /// carry only the part that changed, so a missing case there means nothing.
    private func parseBattery(_ p: [UInt8], complete: Bool) {
        guard p.count >= 2 else { return }
        let count = Int(p[1])
        var sawCase = false
        var i = 2
        for _ in 0..<count where i + 1 < p.count {
            let battery = Battery(level: Int(p[i + 1] & 0x7F), charging: p[i + 1] & 0x80 != 0)
            // Assign only on change: every @Published write redraws the popover and the menu bar
            // label, and the 30 s poll mostly reports the same levels.
            switch p[i] {
            case 1: if left != battery { left = battery }
            case 2: if right != battery { right = battery }
            case 3:
                // 0 % without charging: the lid is closed, the buds can't see the case.
                let value = (battery.level > 0 || battery.charging) ? battery : nil
                sawCase = value != nil
                if caseBattery != value { caseBattery = value }
                if let value { rememberCase(value) }
            default: break
            }
            i += 2
        }
        if complete, !sawCase, caseBattery != nil { caseBattery = nil }
    }

    /// Saved when the level changes, and at most once a minute while it stays the same.
    private func rememberCase(_ battery: Battery) {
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

    /// Payload: <status> <bitmap, LSB first>. Each bit says a group of commands is supported.
    private func parseCapabilities(_ p: [UInt8]) {
        guard p.count >= 2, p[0] == 0 else { return }
        var bits: Set<Int> = []
        for (byteIndex, byte) in p.dropFirst().enumerated() {
            for bit in 0..<8 where byte & (1 << bit) != 0 { bits.insert(byteIndex * 8 + bit) }
        }
        capabilities = bits
    }

    /// Forget everything learned about the previous buds when different ones connect.
    private func resetDeviceState() {
        productID = nil
        capabilities = nil
        mode = nil
        level = nil
        noiseBit = nil
        left = nil; right = nil; caseBattery = nil
        gameMode = nil
        goldenSound = nil
        hearingProfile = nil
        switches = [:]
        promptVolume = nil
        bassLevel = nil
        firmware = nil
        offeredEvents = []
        fitTimer?.invalidate()
        fitTimer = nil
        fitTestRunning = false
        fitResult = [:]
        fitTestError = nil
        eqID = nil
        pendingEQID = nil
        eqGeneration &+= 1
        eqWatchdog?.cancel()
        customEQs = []
        savedEQs = []
        gestures = [:]
        callGestures = [:]
        slides = [:]
        musicGestures = [:]
        gesturesPaused = false
        hosts = []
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
    private func restoreSettings() {
        guard restoreNoise || restoreLowLatency else { return }
        guard link == .connected, let key = device?.addressString,
              let saved = Self.loadRemembered()[key] else {
            restoreNoise = false
            restoreLowLatency = false
            return
        }
        if restoreNoise, let current = mode {
            restoreNoise = false
            if let savedMode = saved.mode.flatMap(NoiseMode.init(rawValue:)), availableModes.contains(savedMode) {
                let savedLevel = saved.level.flatMap(ANCLevel.init(rawValue:)).flatMap { availableLevels.contains($0) ? $0 : nil }
                if savedMode != current || (savedMode == .anc && savedLevel != nil && savedLevel != level) {
                    log?(.info, "restoring \(savedMode.rawValue)\(savedLevel.map { " (\($0.rawValue))" } ?? "")")
                    setMode(savedMode, level: savedLevel)
                }
            }
        }
        if restoreLowLatency, let current = gameMode {
            restoreLowLatency = false
            if let on = saved.lowLatency, on != current, supports(.lowLatency) {
                log?(.info, "restoring low latency \(on ? "on" : "off")")
                setGameMode(on)
            }
        }
    }

    /// Payload: <status> <count> (<feature id> <0 off | 1 on>)*
    private func parseSwitches(_ p: [UInt8]) {
        guard p.count >= 2, p[0] == 0 else { return }
        applySwitches(Array(p.dropFirst()))
        restoreSettings()
    }

    /// <count> (<id> <value>)*: a switch query's reply without its status byte, or a switch push.
    private func applySwitches(_ p: [UInt8]) {
        guard let count = p.first else { return }
        var i = 1
        for _ in 0..<Int(count) where i + 1 < p.count {
            let id = p[i], on = p[i + 1] == 1
            switch id {
            case Feature.lowLatency: gameMode = on
            case Feature.goldenSound:
                if goldenSound == nil { send(Command.hearingProfile) }
                goldenSound = on
            default:
                if let known = BudsSwitch(rawValue: id), switches[known] != on { switches[known] = on }
            }
            i += 2
        }
    }

    /// Payload: <status> <count> (<selected> <min dB> <max dB> <id> <name len> <name> <band count>
    /// (<Hz lo> <Hz hi> <gain dB>)*)*. Only custom EQs are listed; built-in presets aren't.
    private func parseEQList(_ p: [UInt8]) {
        guard p.count >= 2, p[0] == 0 else { return }
        var result: [CustomEQ] = []
        var i = 2
        for _ in 0..<Int(p[1]) {
            guard i + 5 <= p.count else { break }
            let minGain = Int(Int8(bitPattern: p[i + 1])), maxGain = Int(Int8(bitPattern: p[i + 2]))
            let id = p[i + 3], nameLen = Int(p[i + 4])
            i += 5
            guard i + nameLen < p.count else { break }
            let name = String(decoding: p[i..<(i + nameLen)], as: UTF8.self)
            i += nameLen
            let count = Int(p[i])
            i += 1
            guard i + count * 3 <= p.count else { break }
            let bands = (0..<count).map { n in
                (hz: Int(p[i + n * 3]) | Int(p[i + n * 3 + 1]) << 8, gain: Int(Int8(bitPattern: p[i + n * 3 + 2])))
            }
            i += count * 3
            result.append(CustomEQ(id: id, name: name.isEmpty ? "Custom" : name, minGain: minGain, maxGain: maxGain,
                                   bands: bands))
        }
        if result != customEQs { customEQs = result }
        syncSavedEQs()
    }

    /// Payload: <status> <count> (<side> <context> <gesture> <action>)*. Music-context taps and hold
    /// and the call-context double tap and long hold are surfaced; the rest are left alone.
    private func parseGestures(_ p: [UInt8]) {
        guard p.count >= 2, p[0] == 0 else { return }
        var result: [EarSide: [Gesture: GestureAction]] = [:]
        var calls: [EarSide: [CallGesture: CallAction]] = [:]
        var slideResult: [EarSide: SlideAction] = [:]
        var slideInMusic: Set<EarSide> = [], slideElsewhere: Set<EarSide> = []
        var music: [EarSide: [UInt8: UInt8]] = [:]
        var i = 2
        for _ in 0..<Int(p[1]) where i + 3 < p.count {
            if let side = EarSide(rawValue: p[i]) {
                switch p[i + 1] {
                case 0x01:
                    music[side, default: [:]][p[i + 2]] = p[i + 3]
                    if let gesture = Gesture(rawValue: p[i + 2]), let action = GestureAction(rawValue: p[i + 3]) {
                        result[side, default: [:]][gesture] = action
                    }
                    if p[i + 2] == 0x05 {
                        slideInMusic.insert(side)
                        slideResult[side] = SlideAction(rawValue: p[i + 3])
                    }
                case 0x02, 0x03:
                    // Slide set to None: reported as 02-05 / 03-05 instead of 01-05.
                    if p[i + 2] == 0x05 { slideElsewhere.insert(side) }
                case 0x06:
                    if let gesture = CallGesture(rawValue: p[i + 2]), let action = CallAction(rawValue: p[i + 3]) {
                        calls[side, default: [:]][gesture] = action
                    }
                default: break
                }
            }
            i += 4
        }
        for side in slideElsewhere.subtracting(slideInMusic) { slideResult[side] = SlideAction.none }
        musicGestures = music
        if result != gestures { gestures = result }
        if calls != callGestures { callGestures = calls }
        if slideResult != slides { slides = slideResult }
        syncGesturePause()
    }

    /// Payload: <status> <count> (<side> <0 in case | 1 out of ear | 3 in ear>)*
    private func parseWear(_ p: [UInt8]) {
        guard p.count >= 2 else { return }
        var result = wear
        var i = 2
        for _ in 0..<Int(p[1]) where i + 1 < p.count {
            result[Int(p[i])] = Wear(rawValue: Int(p[i + 1]))
            i += 2
        }
        if result != wear { wear = result }
    }

    private func parseNoise(_ p: [UInt8], prefix: UInt8) {
        guard let bit = NoiseModeReport.activeBit(in: p, prefix: prefix) else { return }
        // Some models report a different bit than the one used to set a mode.
        guard let type = model.reportedBits[bit] else {
            log?(.info, "unknown noise bit \(bit) for \(productID ?? "unknown model")")
            return
        }
        // Assign only on change: every @Published write redraws the popover and the menu bar
        // label, and the 30 s poll mostly reports the mode that's already shown.
        let newMode = ModeType.mode(type)
        let newLevel = ANCLevel(modeType: type) ?? (newMode == .anc ? level : nil)
        if noiseBit != bit { noiseBit = bit }
        if mode != newMode { mode = newMode }
        if level != newLevel { level = newLevel }
        restoreSettings()
    }

    /// Payload: <status> <count> (<address, reversed> <reserved> <2 = connected> <1 = this host> <name len> <name>)*
    private func parseHosts(_ p: [UInt8]) {
        guard p.count >= 2 else { return }
        var result: [Host] = []
        var i = 2
        for _ in 0..<Int(p[1]) {
            guard i + 10 <= p.count else { break }
            let addr = p[i..<(i + 6)].reversed().map { String(format: "%02X", $0) }.joined(separator: ":")
            let nameLen = Int(p[i + 9])
            guard i + 10 + nameLen <= p.count else { break }
            let name = String(decoding: p[(i + 10)..<(i + 10 + nameLen)], as: UTF8.self)
            // Empty slots come back as an all-zero address with no name.
            if !p[i..<(i + 6)].allSatisfy({ $0 == 0 }) {
                result.append(Host(address: addr, name: name, connected: p[i + 7] == 2, isThisMac: p[i + 8] == 1))
            }
            i += 10 + nameLen
        }
        if result != hosts { hosts = result }
        onHostsChange?(result)
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
