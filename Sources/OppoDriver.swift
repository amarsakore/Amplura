import Foundation
import IOBluetooth

/// OnePlus, OPPO, realme and DIZO buds, over the protocol the HeyMelody app uses (OppoProtocol.swift).
/// What each model has comes from DeviceCatalog.
final class OppoDriver: BudsDriver {
    // MARK: - Finding the buds

    // HeyMelody advertises both UUIDs on different generations of buds.
    private static let serviceUUIDs = [
        IOBluetoothSDPUUID(bytes: [
            0x00, 0x00, 0x07, 0x9A, 0xD1, 0x02, 0x11, 0xE1, 0x9B, 0x23, 0x00, 0x02, 0x5B, 0x00, 0xA5, 0xA5,
        ] as [UInt8], length: 16),
        IOBluetoothSDPUUID(bytes: [
            0x00, 0x00, 0x11, 0x07, 0xD1, 0x02, 0x11, 0xE1, 0x9B, 0x23, 0x00, 0x02, 0x5B, 0x00, 0xA5, 0xA5,
        ] as [UInt8], length: 16),
    ]
    /// realme buds take control commands on the standard serial-port service (Gadgetbridge).
    private static let standardSPP = IOBluetoothSDPUUID(uuid16: 0x1101)

    /// Either they advertise the HeyMelody service, which also catches renamed buds, or their name
    /// carries the brand. A bare "buds" isn't enough, so other makers' earbuds are left alone.
    override class func recognises(_ device: IOBluetoothDevice) -> Bool {
        hasControlService(device) || isNamed(device)
    }

    private static func isNamed(_ device: IOBluetoothDevice) -> Bool {
        let name = (device.name ?? "").lowercased()
        return ["oneplus", "oppo", "enco", "realme", "dizo"].contains { name.contains($0) }
    }

    /// Qualcomm's chips come with the same two services, so without the brand in the name or the
    /// "enco link" record these may be another maker's buds.
    override class func basicsIfSilent(_ device: IOBluetoothDevice) -> Bool {
        !isNamed(device) && namedRecords(on: device).isEmpty
    }

    override class func hasControlService(_ device: IOBluetoothDevice) -> Bool {
        !namedRecords(on: device).isEmpty || serviceUUIDs.contains { device.getServiceRecord(for: $0) != nil }
    }

    /// The channel advertised by the "enco link" SDP record (15 on the Buds 4) or the HeyMelody
    /// SPP UUID.
    override class func controlChannels(on device: IOBluetoothDevice) -> [BluetoothRFCOMMChannelID] {
        let named = namedRecords(on: device)
        var uuidRecords = serviceUUIDs.compactMap { device.getServiceRecord(for: $0) }
        // realme: the standard serial port, but only when there's no HeyMelody service to use.
        if named.isEmpty, uuidRecords.isEmpty, let spp = device.getServiceRecord(for: standardSPP) {
            uuidRecords.append(spp)
        }
        var channels: [BluetoothRFCOMMChannelID] = []
        for record in named + uuidRecords {
            var id: BluetoothRFCOMMChannelID = 0
            if record.getRFCOMMChannelID(&id) == kIOReturnSuccess, !channels.contains(id) { channels.append(id) }
        }
        return channels
    }

    override class var tellsHosts: Bool { true }
    override var canDisconnectHosts: Bool { capabilities != nil && allowed(Command.multipointSet) }

    /// Channels other models use.
    override class var fallbackChannels: [BluetoothRFCOMMChannelID] { [15, 12, 13] }

    private static func namedRecords(on device: IOBluetoothDevice) -> [IOBluetoothSDPServiceRecord] {
        ((device.services as? [IOBluetoothSDPServiceRecord]) ?? [])
            .filter { ($0.getServiceName() ?? "").lowercased().contains("enco") }
    }

    // MARK: - State

    /// Capability bits from the buds' reply to hello (0x8100); nil until (or unless) they send one.
    private(set) var capabilities: Set<Int>? { didSet { if capabilities != oldValue { link.driverChanged() } } }
    /// The push types the buds offer; 04 means they can run a fit check.
    private(set) var offeredEvents: Set<UInt8> = [] { didSet { if offeredEvents != oldValue { link.driverChanged() } } }
    /// The noise-mode bit the buds are on, for the developer view.
    private(set) var noiseBit: Int? { didSet { if noiseBit != oldValue { link.driverChanged() } } }
    /// The touch & hold mask as the buds last reported it, bits the app doesn't name included.
    private var holdMask: Int?
    /// The seq of the last touch & hold write, until the buds answer it.
    private var holdWrite: UInt8?
    /// Every decoded frame from the buds (developer tooling).
    var onFrame: ((Frame) -> Void)?

    private var parser = FrameParser()
    private var seq: UInt8 = 0
    /// Counts opened links, so a timer from an earlier link doesn't act on this one.
    private var linkNumber = 0
    /// Whether the connect-time reads went out for this link, and which replies they wait for.
    private var sessionStarted = false
    private var helloAnswered = false
    private var eventsAnswered = false

    /// Noise queries still in flight. Answers to queries sent before the latest mode change describe
    /// the old mode, so they're dropped instead of flipping the UI back for a moment.
    private var outstandingNoiseQueries: Set<UInt8> = []
    private var staleNoiseQueries: Set<UInt8> = []
    /// In-flight EQ changes awaiting confirmation from the buds.
    private var pendingEQID: UInt8?
    private var eqGeneration = 0
    private var eqWatchdog: DispatchWorkItem?
    private var fitTimer: Timer?
    private var findTimer: Timer?
    private var hostTimer: Timer?

    // MARK: - What these buds have

    /// The catalog entry for the product ID, or a safe generic one.
    private var model: DeviceModel { DeviceCatalog.model(productID: state.productID, deviceName: link.deviceName) }

    override var modelName: String? { model.name.isEmpty ? nil : model.name }

    override var noiseModes: [NoiseMode] {
        NoiseMode.allCases.filter { mode in model.modeTypes.contains { ModeType.mode($0) == mode } }
    }

    override var ancLevels: [ANCLevel] { ANCLevel.allCases.filter { model.modeTypes.contains($0.modeType) } }

    override var eqPresets: [EQPreset] {
        model.eqPresets.map { EQPreset(id: .buds($0.0), name: EQPresets.name(forModeType: $0.1)) }
    }

    override var supportsFitTest: Bool { offeredEvents.contains(0x04) }

    /// HeyMelody's mode types for each touch & hold choice.
    private static let holdModeTypes: [HoldMode: Int] = [
        .anc: ModeType.anc, .adaptive: ANCLevel.adaptive.modeType, .transparency: ModeType.transparency, .off: ModeType.off,
    ]

    /// Empty, so the setting stays hidden, unless every bit the buds set is one of these choices:
    /// otherwise the switches would show part of the set and count it wrong. Models that list only
    /// noise cancelling levels have no bit for plain noise cancelling, so theirs stays hidden too.
    override var holdModeChoices: [HoldMode] {
        guard let holdMask, holdBit(for: .anc) != nil else { return [] }
        let known = Set(Self.holdModeTypes.values)
        let understood = (0..<16).allSatisfy { holdMask & (1 << $0) == 0 || model.reportedBits[$0].map(known.contains) == true }
        return understood ? HoldMode.allCases.filter { holdBit(for: $0) != nil } : []
    }

    /// HeyMelody asks for two on OnePlus buds, except the Buds 4 (as written up by QuickBuds).
    override var holdModeMinimum: Int { model.brand == .oneplus && model.name != "OnePlus Buds 4" ? 2 : 1 }

    /// The bit for a choice: the one the buds already use for that mode type, else the model's.
    private func holdBit(for mode: HoldMode) -> Int? {
        guard let type = Self.holdModeTypes[mode] else { return nil }
        if let holdMask, let bit = model.reportedBits.keys.sorted().first(where: {
            holdMask & (1 << $0) != 0 && model.reportedBits[$0] == type
        }) { return bit }
        return model.bit(forType: type)
    }

    /// Nothing may rule a setting out (catalog, capability bit), and the buds must have answered for it.
    override func supports(_ feature: DeviceFeature) -> Bool {
        let features = model.features
        if let features, !features.contains(feature) { return false }
        if let capabilities, !capabilities.contains(feature.capabilityBit) { return false }
        // No query to confirm it, so it needs positive word from the catalog or the capability bits.
        if feature == .findBuds { return features != nil || capabilities != nil }
        return super.supports(feature)
    }

    /// Gesture actions for this brand (realme has its own assistant code and no noise-control
    /// gesture), plus noise control / low latency only when the buds have them.
    override func gestureActions(for gesture: Gesture, current: GestureAction?) -> [GestureAction] {
        // A single tap only plays and pauses (HeyMelody offers nothing else for it).
        if gesture == .singleTap {
            return [.none, .playPause] + (current.map { [.none, .playPause].contains($0) ? [] : [$0] } ?? [])
        }
        let realme = model.brand == .realme
        var actions: [GestureAction] = realme
            ? [.none, .playPause, .previous, .next, .volumeUp, .volumeDown, .assistantRealme]
            : [.none, .playPause, .assistant, .previous, .next, .volumeUp, .volumeDown]
        if !realme, supports(.noiseControl) { actions.append(.noiseControl) }
        if supports(.lowLatency) { actions.append(.lowLatency) }
        if let current, !actions.contains(current) { actions.append(current) }
        return actions
    }

    /// What a call gesture can do: each has one action besides None, as in HeyMelody.
    override func callActions(for gesture: CallGesture, current: CallAction?) -> [CallAction] {
        let actions: [CallAction] = gesture == .doubleTap ? [.none, .answerOrEnd] : [.none, .decline]
        if let current, !actions.contains(current) { return actions + [current] }
        return actions
    }

    // MARK: - The link

    override func linkOpened() {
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
    }

    override func linkClosed() {
        linkNumber += 1
        eqGeneration += 1
        parser = FrameParser()
        outstandingNoiseQueries = []
        staleNoiseQueries = []
        holdWrite = nil
        pendingEQID = nil
        eqWatchdog?.cancel()
        eqWatchdog = nil
        fitTimer?.invalidate()
        fitTimer = nil
        findTimer?.invalidate()
        findTimer = nil
        hostTimer?.invalidate()
        hostTimer = nil
        state.fitTestRunning = false
        state.findingBuds = false
        state.leavingHost = nil
        state.stuckHost = nil
    }

    override func received(_ bytes: [UInt8]) {
        for frame in parser.feed(bytes) { handle(frame) }
    }

    override func refresh() {
        send(Command.battery)
        queryNoise()
        send(Command.multipointQuery)
        link.expectReply()
    }

    /// Subscribes to pushes and reads the buds' state, once per link.
    private func startSession() {
        guard link.isConnected, !sessionStarted else { return }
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
        if capabilities != nil { queryHoldModes() }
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
        Command.promptVolumeQuery, Command.setPromptVolume, Command.multipointSet,
    ]

    /// Whether the buds take this command. Without their list, only what this app always sent.
    private func allowed(_ command: UInt16) -> Bool {
        guard let bit = Self.commandBits[command] else { return true }
        guard let capabilities else { return !Self.listedOnly.contains(command) }
        return capabilities.contains(bit)
    }

    // MARK: - Noise control

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        let type = switch mode {
        case .off: ModeType.off
        case .transparency: ModeType.transparency
        case .anc: level?.modeType ?? ModeType.anc
        }
        guard let bit = model.bit(forType: type) else {
            link.note("mode \(mode) not supported by \(state.productID ?? "unknown model")")
            return false
        }
        var new = state
        new.mode = mode
        new.level = mode == .anc ? level : nil
        state = new
        setNoiseBit(bit)
        return true
    }

    /// Sets a bit of the noise-mode mask. The developer view calls it for bits the UI doesn't name.
    func setNoiseBit(_ bit: Int) {
        guard (0..<16).contains(bit) else { return }
        // Payload: 01 01 <little-endian bitmask with the mode's bit set>
        let mask = 1 << bit
        var payload: [UInt8] = [0x01, 0x01]
        for i in 0...(bit / 8) { payload.append(UInt8((mask >> (8 * i)) & 0xFF)) }
        staleNoiseQueries.formUnion(outstandingNoiseQueries)
        noiseBit = bit
        if let type = model.reportedBits[bit] {
            state.mode = ModeType.mode(type)
            if let level = ANCLevel(modeType: type) { state.level = level }
        }
        send(Command.setNoise, payload)
        link.expectReply()
    }

    /// Writes the touch & hold set, changing only the bits of the modes that were added or taken out.
    override func setHoldModes(_ modes: Set<HoldMode>) {
        let choices = Set(holdModeChoices)
        guard var mask = holdMask, let old = state.holdModes, modes.isSubset(of: choices),
              modes.count >= min(holdModeMinimum, old.count), !modes.isEmpty else { return }
        for mode in choices.subtracting(modes) {
            // Some models have two bits for one mode, so all of them go.
            for (bit, type) in model.reportedBits where type == Self.holdModeTypes[mode] { mask &= ~(1 << bit) }
        }
        for mode in modes.subtracting(old) {
            if let bit = holdBit(for: mode) { mask |= 1 << bit }
        }
        guard let sent = send(Command.setNoise, [0x02, 0x01, UInt8(mask & 0xFF), UInt8((mask >> 8) & 0xFF)]) else { return }
        holdMask = mask
        state.holdModes = modes
        holdWrite = sent
        link.expectReply()
    }

    private func queryHoldModes() {
        if allowed(Command.noiseQuery) { send(Command.noiseQuery, [0x02, 0x01]) }
    }

    /// Ignored while a write is on its way: this may be the set from before it.
    private func parseHoldModes(_ mask: Int) {
        guard holdWrite == nil else { return }
        holdMask = mask
        state.holdModes = Set(Self.holdModeTypes.compactMap { mode, type in
            model.reportedBits.contains { mask & (1 << $0.key) != 0 && $0.value == type } ? mode : nil
        })
    }

    // MARK: - Switches and levels

    /// HeyMelody's "game mode".
    override func setGameMode(_ on: Bool) {
        state.gameMode = on
        send(Command.setSwitch, [Feature.lowLatency, on ? 1 : 0])
        link.expectReply()
    }

    override func setGoldenSound(_ on: Bool) {
        guard state.goldenSound != nil else { return }
        state.goldenSound = on
        send(Command.setSwitch, [Feature.goldenSound, on ? 1 : 0])
        link.expectReply()
        // No push confirms this switch, so read it back once the buds have applied it.
        let thisLink = linkNumber
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.linkNumber == thisLink, self.link.isConnected else { return }
            self.send(Command.switchQuery, [0x01, Feature.goldenSound])
        }
    }

    /// Turns one of the other switches on or off, then reads it back once the buds have applied it.
    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard state.switches[setting] != nil else { return }
        state.switches[setting] = on
        send(Command.setSwitch, [setting.rawValue, on ? 1 : 0])
        link.expectReply()
        let thisLink = linkNumber
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.linkNumber == thisLink, self.link.isConnected else { return }
            self.send(Command.switchQuery, [0x01, setting.rawValue])
        }
    }

    /// Each change plays a prompt at the new volume, so the slider sends only when let go.
    override func setPromptVolume(_ level: Int) {
        guard state.promptVolume != nil, (1...10).contains(level) else { return }
        state.promptVolume = level
        send(Command.setPromptVolume, [UInt8(level)])
        link.expectReply()
    }

    override func setBassLevel(_ level: Int) {
        guard state.bassLevel != nil else { return }
        let level = max(-5, min(5, level))
        state.bassLevel = level
        send(Command.setBassLevel, [0xFB, 0x05, UInt8(bitPattern: Int8(level))])
        link.expectReply()
    }

    // MARK: - Fit check

    /// Plays a sound in both ears and measures the seal. The buds push the result about 9 s later.
    override func startFitTest() {
        guard link.isConnected, supportsFitTest, !state.fitTestRunning else { return }
        state.fitResult = [:]
        state.fitTestError = nil
        state.fitTestRunning = true
        send(Command.fitTest, [0x01])
        link.expectReply()
        fitTimer?.invalidate()
        fitTimer = Timer.common(15, repeats: false) { [weak self] in
            self?.finishFitTest(error: "The buds didn't send a result. Try again.")
        }
    }

    override func stopFitTest() {
        if state.fitTestRunning { finishFitTest(error: nil) }
    }

    private func finishFitTest(error: String?) {
        fitTimer?.invalidate()
        fitTimer = nil
        if state.fitTestRunning, link.isConnected { send(Command.fitTest, [0x00]) }
        state.fitTestRunning = false
        if let error { state.fitTestError = error }
    }

    /// Push: 04 (<side> <result>)*
    private func parseFit(_ p: [UInt8]) {
        var result: [EarSide: FitResult] = [:]
        var i = 1
        while i + 1 < p.count {
            if let side = EarSide(rawValue: p[i]) { result[side] = FitResult(code: p[i + 1]) }
            i += 2
        }
        state.fitResult = result
        finishFitTest(error: nil)
    }

    // MARK: - Equalizer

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

    override func setEQ(_ id: UInt8) {
        state.eqID = id
        expectEQ(id)
        send(Command.setEQ, [id])
        link.expectReply()
    }

    /// Loads a name and band gains into the buds' custom slot, which also makes it the active EQ
    /// (HeyMelody setEqInfo, action 2 = apply existing).
    /// Payload: 02 <min> <max> <id> <name len> <name> <band count> (<Hz lo> <Hz hi> <gain>)*
    override func setCustomEQ(name: String?, gains: [Int]) {
        guard var eq = state.customEQs.first(where: { $0.id == state.eqID }) ?? state.customEQs.first,
              let index = state.customEQs.firstIndex(where: { $0.id == eq.id }) else { return }
        if let name { eq.name = name }
        for i in eq.bands.indices where i < gains.count {
            eq.bands[i].gain = min(max(gains[i], eq.minGain), eq.maxGain)
        }
        state.customEQs[index] = eq
        state.eqID = eq.id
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
        link.expectReply()
    }

    // MARK: - Find earbuds

    /// Plays the buds' locator sound. It's loud; it stops by itself after 30 s.
    override func findBuds(_ start: Bool) {
        state.findingBuds = start
        send(Command.findBuds, [start ? 1 : 0])
        findTimer?.invalidate()
        if start {
            findTimer = Timer.common(30, repeats: false) { [weak self] in self?.findBuds(false) }
        }
    }

    // MARK: - Gestures

    override func setGesture(_ action: GestureAction, for gesture: Gesture, side: EarSide) {
        state.gestures[side, default: [:]][gesture] = action
        writeGestures([[side.rawValue, 0x01, gesture.rawValue, action.rawValue]])
    }

    override func setSlide(_ action: SlideAction, side: EarSide) {
        state.slides[side] = action
        writeGestures([[side.rawValue, 0x01, 0x05, action.rawValue]])
    }

    override func setCallGesture(_ action: CallAction, for gesture: CallGesture, side: EarSide) {
        state.callGestures[side, default: [:]][gesture] = action
        writeGestures([[side.rawValue, 0x06, gesture.rawValue, action.rawValue]])
    }

    /// Payload: <count> (<side> <context 01 = music, 06 = call> <gesture> <action>)*. The buds take several
    /// at once and answer once; the reply asks for the list again.
    private func writeGestures(_ entries: [[UInt8]]) {
        guard !entries.isEmpty else { return }
        gestureWriteAt = Date()
        send(Command.setGesture, [UInt8(entries.count)] + entries.flatMap { $0 })
        link.expectReply()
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
    override func pauseGestures() {
        guard link.isConnected, !state.gesturesPaused, let key = link.deviceAddress else { return }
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
        link.note("stopping \(entries.count) gestures")
        state.gesturesPaused = true
        writeGestures(entries)
    }

    override func resumeGestures() {
        guard link.isConnected, let key = link.deviceAddress else { return }
        let saved = Self.pausedGestures()[key] ?? [:]
        Self.setPausedGestures(nil, for: key)
        state.gesturesPaused = false
        let entries = saved.keys.sorted().compactMap { name -> [UInt8]? in
            let parts = name.split(separator: "-").compactMap { UInt8($0) }
            guard parts.count == 2, let action = saved[name] else { return nil }
            return [parts[0], 0x01, parts[1], UInt8(truncatingIfNeeded: action)]
        }
        link.note("resuming \(entries.count) gestures")
        writeGestures(entries)
    }

    /// Stopped means gestures were saved here and the buds still have every tap and hold off. If
    /// one is back on (set in the phone app, say), the stop is over and the saved copy goes.
    private func syncGesturePause() {
        guard let key = link.deviceAddress, Self.pausedGestures()[key] != nil else {
            state.gesturesPaused = false
            return
        }
        let anyOn = musicGestures.values.contains { $0.contains { Self.stoppableGestures.contains($0.key) && $0.value != 0 } }
        if !anyOn {
            state.gesturesPaused = true
        } else if Date().timeIntervalSince(gestureWriteAt) > 2 {
            // Not a reply racing our own write: they really were turned back on elsewhere.
            Self.setPausedGestures(nil, for: key)
            state.gesturesPaused = false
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

    // MARK: - Developer tools

    /// Every bit -> modeType these buds may report.
    var noiseBits: [Int: Int] { model.reportedBits }

    func sendRaw(command: UInt16, payload: [UInt8]) { send(command, payload) }

    /// Fires every 0x01xx query and lets the packet log show what answers.
    func scanQueries() {
        let thisLink = linkNumber
        for (i, cmd) in (UInt16(0x0101)...UInt16(0x0120)).enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.08) { [weak self] in
                guard let self, self.linkNumber == thisLink, self.link.isConnected else { return }
                self.send(cmd)
            }
        }
    }

    // MARK: - Frames

    @discardableResult
    private func send(_ command: UInt16, _ payload: [UInt8] = []) -> UInt8? {
        guard link.isConnected, allowed(command) else { return nil }
        seq &+= 1
        write(Frame(command: command, seq: seq, payload: payload))
        return seq
    }

    /// Answers a request from the buds: the same command with the reply bit, and their seq.
    private func reply(to request: Frame, _ payload: [UInt8]) {
        guard link.isConnected else { return }
        write(Frame(command: request.command | 0x8000, seq: request.seq, payload: payload))
    }

    private func write(_ frame: Frame) { link.write([UInt8](frame.encoded())) }

    private func queryNoise() {
        if let sent = send(Command.noiseQuery, [0x01, 0x01]) {
            outstandingNoiseQueries.insert(sent)
        }
    }

    // MARK: - Replies and pushes

    private func handle(_ frame: Frame) {
        onFrame?(frame)
        let p = frame.payload
        switch frame.command {
        case Command.productID | 0x8000:
            if p.count >= 4, p[0] == 0 {
                let pid = DeviceCatalog.normalised(productID: String(format: "%02X%02X%02X", p[3], p[2], p[1]))
                state.productID = pid
                link.driverRead(.model)
            }
        case Command.hello | 0x8000:
            parseCapabilities(p)
            helloAnswered = true
            if eventsAnswered { startSession() }
        case Command.battery | 0x8000:
            parseBattery(p, complete: true)
        case Command.noiseQuery | 0x8000:
            if let mask = NoiseModeReport.holdMask(in: p, prefix: 0x00) { parseHoldModes(mask); return }
            outstandingNoiseQueries.remove(frame.seq)
            if staleNoiseQueries.remove(frame.seq) != nil { return }
            parseNoise(p, prefix: 0x00)
        case Command.setNoise | 0x8000:
            // Acknowledged: read back which level the buds actually picked.
            if p.first != 0 { link.note("mode change rejected: \(hex(p))") }
            if frame.seq == holdWrite {
                // The same command sets the touch & hold set. Read it back even when accepted: buds can
                // accept a set and leave a mode out, and not all of them report the change.
                holdWrite = nil
                queryHoldModes()
            } else {
                queryNoise()
            }
        case Command.setSwitch | 0x8000:
            // An accepted switch is confirmed by a push about half a second later; reading it back
            // straight away still returns the old value and flicks the toggle. Re-read only on refusal.
            if p.first != 0 {
                link.note("switch rejected: \(hex(p))")
                send(Command.switchQuery, [0x01, Feature.lowLatency])
                if state.goldenSound != nil { send(Command.switchQuery, [0x01, Feature.goldenSound]) }
                for s in state.switches.keys { send(Command.switchQuery, [0x01, s.rawValue]) }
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
            if let status = p.first, status != 0, state.fitTestRunning {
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
                        state.eqID = reported
                    }
                    // Anything else is a reply from before the switch finished, so it's ignored.
                } else {
                    // Nothing pending, so this is what the buds are playing.
                    state.eqID = reported
                }
            }
        case Command.eqListQuery | 0x8000:
            parseEQList(p)
        case Command.setEQ | 0x8000, Command.setCustomEQ | 0x8000:
            let custom = (frame.command & ~0x8000) == Command.setCustomEQ
            if p.first != 0 {
                link.note("\(custom ? "custom " : "")EQ change rejected: \(hex(p))")
                eqWatchdog?.cancel()
                pendingEQID = nil
                send(Command.eqQuery)
                if custom { send(Command.eqListQuery, [0x01, 0x05]) }
            } else {
                let gen = eqGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self, self.link.isConnected, self.eqGeneration == gen else { return }
                    if self.pendingEQID != nil { self.send(Command.eqQuery) }
                    if custom { self.send(Command.eqListQuery, [0x01, 0x05]) }
                }
            }
        case Command.gestureQuery | 0x8000:
            parseGestures(p)
        case Command.setGesture | 0x8000:
            if p.first != 0 { link.note("gesture change rejected: \(hex(p))") }
            send(Command.gestureQuery)
        case Command.findBuds | 0x8000:
            // Status 0 accepts a start; the buds answer a stop with 1, so only a start can fail.
            if state.findingBuds, p.first != 0 {
                link.note("find earbuds rejected: \(hex(p))")
                findTimer?.invalidate()
                findTimer = nil
                state.findingBuds = false
            }
        case Command.multipointQuery | 0x8000:
            parseHosts(p)
        case Command.multipointSet | 0x8000:
            if p.first != 0 {
                link.note("disconnecting the other device rejected: \(hex(p))")
                hostStayed()
            }
        case Command.wearStatus | 0x8000:
            parseWear(p)
        case Command.statusPush:
            handlePush(frame)
        case Command.switchPush:
            applySwitches(p)
        case Command.firmware | 0x8000:
            parseFirmware(p)
        case Command.promptVolumeQuery | 0x8000, Command.setPromptVolume | 0x8000:
            if p.count >= 2, p[0] == 0, (1...10).contains(Int(p[1])) { state.promptVolume = Int(p[1]) }
        case Command.bassLevelQuery | 0x8000:
            // 00 FB 05 <level>: the range tag (-5...+5), then the level.
            if p.count >= 4, p[0] == 0 { state.bassLevel = max(-5, min(5, Int(Int8(bitPattern: p[3])))) }
        case Command.setBassLevel | 0x8000:
            if p.first != 0 { link.note("bass level rejected: \(hex(p))") }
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
                link.note("EQ push: preset \(id)")
                if let pending = pendingEQID {
                    // A late push for an earlier pick is ignored.
                    if id == pending {
                        eqWatchdog?.cancel()
                        pendingEQID = nil
                        state.eqID = id
                    }
                } else {
                    // Changed elsewhere: a gesture or the phone app.
                    state.eqID = id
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
        case 0x03:
            if let mask = NoiseModeReport.holdMask(in: p, prefix: 0x03) { parseHoldModes(mask) } else { parseNoise(p, prefix: 0x03) }
        case 0x04: parseFit(p)
        case 0x05 where p.count >= 2: state.gameMode = p[1] != 0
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
        if !versions.isEmpty { state.firmware = versions.joined(separator: ".") }
    }

    /// Payload: <status> <count> (<id> <level | 0x80 if charging>)*  — id 1 left, 2 right, 3 case.
    /// `complete`: a reply to the battery query, which lists every part the buds can see. A push may
    /// carry only the part that changed, so a missing case there means nothing.
    private func parseBattery(_ p: [UInt8], complete: Bool) {
        guard p.count >= 2 else { return }
        let count = Int(p[1])
        var new = state
        var sawCase = false
        var i = 2
        for _ in 0..<count where i + 1 < p.count {
            let battery = BudsState.Battery(level: Int(p[i + 1] & 0x7F), charging: p[i + 1] & 0x80 != 0)
            switch p[i] {
            case 1: new.left = battery
            case 2: new.right = battery
            case 3:
                // 0 % without charging: the lid is closed, the buds can't see the case.
                sawCase = battery.level > 0 || battery.charging
                new.caseBattery = sawCase ? battery : nil
            default: break
            }
            i += 2
        }
        if complete, !sawCase { new.caseBattery = nil }
        state = new
        if sawCase { link.driverRead(.caseBattery) }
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

    /// Payload: 00 03 0C (<side> <freq> <value>)×12 <id, 4 bytes> <name>
    private func parseHearingProfile(_ p: [UInt8]) {
        guard p.count >= 3, p[0] == 0 else { state.hearingProfile = nil; return }
        let end = 3 + Int(p[2]) * 3
        guard p[2] > 0, p.count >= end + 4 else { state.hearingProfile = nil; return }
        let name = String(decoding: p[(end + 4)...], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        state.hearingProfile = name.isEmpty ? "a saved test" : name
    }

    /// Payload: <status> <count> (<feature id> <0 off | 1 on>)*
    private func parseSwitches(_ p: [UInt8]) {
        guard p.count >= 2, p[0] == 0 else { return }
        applySwitches(Array(p.dropFirst()))
        if stride(from: 2, to: p.count - 1, by: 2).contains(where: { p[$0] == Feature.lowLatency }) {
            link.driverRead(.lowLatency)
        }
    }

    /// <count> (<id> <value>)*: a switch query's reply without its status byte, or a switch push.
    private func applySwitches(_ p: [UInt8]) {
        guard let count = p.first else { return }
        var i = 1
        for _ in 0..<Int(count) where i + 1 < p.count {
            let id = p[i], on = p[i + 1] == 1
            switch id {
            case Feature.lowLatency: state.gameMode = on
            case Feature.goldenSound:
                if state.goldenSound == nil { send(Command.hearingProfile) }
                state.goldenSound = on
            default:
                if let known = BudsSwitch(rawValue: id) { state.switches[known] = on }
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
            guard minGain < maxGain else { continue }
            result.append(CustomEQ(id: id, name: name.isEmpty ? "Custom" : name, minGain: minGain, maxGain: maxGain,
                                   bands: bands))
        }
        state.customEQs = result
        link.driverRead(.customEQs)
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
        state.gestures = result
        state.callGestures = calls
        state.slides = slideResult
        syncGesturePause()
    }

    /// Payload: <status> <count> (<side> <state>)*, and the case as a third side. Bit 0 says the bud is
    /// out of the case and bit 1 that it's worn. Bit 2, where there is one, says it's on: Buds 4 send 7
    /// worn, 5 not worn, 4 in the open case and 0 once the lid is closed. Others send 3, 1 and 0.
    private func parseWear(_ p: [UInt8]) {
        guard p.count >= 2 else { return }
        var result = state.wear
        var i = 2
        for _ in 0..<Int(p[1]) where i + 1 < p.count {
            if let side = EarSide(rawValue: p[i]) {
                result[side] = p[i + 1] & 1 == 0 ? .inCase : p[i + 1] & 2 != 0 ? .inEar : .outOfEar
            }
            i += 2
        }
        state.wear = result
    }

    private func parseNoise(_ p: [UInt8], prefix: UInt8) {
        guard let bit = NoiseModeReport.activeBit(in: p, prefix: prefix) else { return }
        // Some models report a different bit than the one used to set a mode.
        guard let type = model.reportedBits[bit] else {
            link.note("unknown noise bit \(bit) for \(state.productID ?? "unknown model")")
            return
        }
        var new = state
        new.mode = ModeType.mode(type)
        new.level = ANCLevel(modeType: type) ?? (new.mode == .anc ? state.level : nil)
        noiseBit = bit
        state = new
        link.driverRead(.noise)
    }

    /// Payload: <status> <count> (<address, reversed> <reserved> <2 = connected> <1 = this host> <name len> <name>)*
    private func parseHosts(_ p: [UInt8]) {
        guard p.count >= 2 else { return }
        var result: [BudsState.Host] = []
        var i = 2
        for _ in 0..<Int(p[1]) {
            guard i + 10 <= p.count else { break }
            let addr = p[i..<(i + 6)].reversed().map { String(format: "%02X", $0) }.joined(separator: ":")
            let nameLen = Int(p[i + 9])
            guard i + 10 + nameLen <= p.count else { break }
            let name = String(decoding: p[(i + 10)..<(i + 10 + nameLen)], as: UTF8.self)
            // Empty slots come back as an all-zero address with no name.
            if !p[i..<(i + 6)].allSatisfy({ $0 == 0 }) {
                result.append(BudsState.Host(address: addr, name: name, connected: p[i + 7] == 2, isThisMac: p[i + 8] == 1))
            }
            i += 10 + nameLen
        }
        var new = state
        new.hosts = result
        let here = Set(result.filter(\.connected).map(\.address))
        if let leaving = new.leavingHost, !here.contains(leaving) {
            hostTimer?.invalidate()
            hostTimer = nil
            new.leavingHost = nil
        }
        if let stuck = new.stuckHost, !here.contains(stuck) { new.stuckHost = nil }
        state = new
    }

    /// 040B is [01, the address as in the list of devices, what to do]: 00 disconnects. 02 would unpair
    /// the device, so nothing but 00 is ever sent.
    override func disconnectHost(_ host: BudsState.Host) {
        let address = host.address.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard state.leavingHost == nil, address.count == 6,
              send(Command.multipointSet, [0x01] + address.reversed() + [0x00]) != nil else { return }
        state.leavingHost = host.address
        state.stuckHost = nil
        var checks = 0
        hostTimer?.invalidate()
        hostTimer = Timer.common(1.5, repeats: true) { [weak self] in
            guard let self else { return }
            checks += 1
            if checks > 4 { self.hostStayed() } else { self.send(Command.multipointQuery) }
        }
    }

    /// The device the buds were asked to disconnect is still connected to them.
    private func hostStayed() {
        hostTimer?.invalidate()
        hostTimer = nil
        guard let host = state.leavingHost else { return }
        state.leavingHost = nil
        state.stuckHost = host
    }
}
