import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @StateObject private var ui = SettingsUIState()

    var body: some View {
        TabView(selection: $ui.tab) {
            GeneralSettings(model: model, buds: model.buds)
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
                .tag("general")

            #if AMPLURA
            SoundSettings()
                .tabItem {
                    Label("Sound", systemImage: "speaker.wave.2")
                }
                .tag("sound")
            #endif

            SetupSettings(buds: model.buds)
                .tabItem {
                    Label("Setup", systemImage: model.buds.isHeadphones ? "headphones" : "earbuds")
                }
                .tag("setup")

            ShortcutSettings(model: model)
                .tabItem {
                    Label("Shortcuts", systemImage: "keyboard")
                }
                .tag("shortcuts")

            if model.developerMode {
                DeveloperSettings(buds: model.buds, log: model.packets)
                    .tabItem {
                        Label("Developer", systemImage: "hammer")
                    }
                    .tag("developer")
            }
        }
        // A tab added while the window is open (Developer) left the tab bar at its old width,
        // cutting every name short; building it again sizes it for the tabs it has.
        .id(model.developerMode)
        .frame(width: 560)
        .frame(minHeight: 480)
        .onChange(of: model.developerMode) { _, on in if !on && ui.tab == "developer" { ui.tab = "general" } }
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async {
                for window in NSApp.windows where window.title.contains("Settings") || window.identifier?.rawValue.contains("settings") == true {
                    window.makeKeyAndOrderFront(nil)
                    window.orderFrontRegardless()
                }
            }
        }
    }
}

// MARK: - Setup

/// Golden Sound, the fit check and gestures: setting the buds up for your ears.
private struct SetupSettings: View {
    @ObservedObject var buds: BudsController

    var body: some View {
        Form {
            if buds.link != .connected {
                Section {
                    Text("Connect your \(buds.noun) to set them up.").foregroundStyle(.secondary)
                }
            } else {
                if !shown(Self.soundSwitches).isEmpty { sound }
                if buds.goldenSound != nil { goldenSound }
                if buds.supportsFitTest { fitCheck }
                if buds.supports(.gestures) { GestureSettings(buds: buds) }
                if !shown(Self.budsSwitches).isEmpty || buds.promptVolume != nil { budsSettings }
                if buds.switches[.dualConnection] != nil { dualConnection }
                about
            }
        }
        .formStyle(.grouped)
        .onDisappear { buds.stopFitTest() }
    }

    private static let soundSwitches: [BudsSwitch] = [.spatialAudio, .bassBoost]
    private static let budsSwitches: [BudsSwitch] = [.wearDetection, .smartVolume, .vocalEnhance]

    /// The switches these buds reported, in display order.
    private func shown(_ list: [BudsSwitch]) -> [BudsSwitch] { list.filter { buds.switches[$0] != nil } }

    private func toggle(_ setting: BudsSwitch) -> some View {
        Toggle(isOn: Binding(get: { buds.switches[setting] ?? false }, set: { buds.setSwitch(setting, $0) })) {
            Text(setting.title)
            // Some only have bass boost on or off.
            Text(setting == .bassBoost && buds.bassLevel == nil ? "Deeper bass." : setting.detail(headphones: buds.isHeadphones))
        }
    }

    private var sound: some View {
        Section("Sound") {
            ForEach(shown(Self.soundSwitches)) { setting in
                toggle(setting)
                if setting == .bassBoost, buds.switches[.bassBoost] == true, let level = buds.bassLevel {
                    StepSlider(title: "Bass level", range: buds.bassRange, value: level,
                               label: { $0 > 0 ? "+\($0)" : "\($0)" }, commit: buds.setBassLevel)
                }
            }
        }
    }

    private var budsSettings: some View {
        Section(buds.noun.capitalized) {
            ForEach(shown(Self.budsSwitches)) { toggle($0) }
            if let volume = buds.promptVolume {
                StepSlider(title: "Prompt volume", detail: "The \(buds.noun)' own sounds, such as the connect tone.",
                           range: 1...10, value: volume, label: { "\($0)" }, commit: buds.setPromptVolume)
            }
        }
    }

    /// The switch and the devices the buds know, as HeyMelody's Dual connection screen has them.
    private var dualConnection: some View {
        Section("Dual connection") {
            toggle(.dualConnection)
            ForEach(buds.hosts) { host in
                LabeledContent {
                    Text(host.connected ? "Connected" : "Not connected").foregroundStyle(.secondary)
                } label: {
                    // The buds don't say what kind of device each one is, so no icon guesses at it.
                    Text(host.name.isEmpty ? host.address : host.name)
                    if host.isThisMac { Text("This Mac") }
                }
            }
        }
    }

    private var about: some View {
        Section("These \(buds.noun)") {
            LabeledContent("Model", value: buds.modelName)
            if let firmware = buds.firmware { LabeledContent("Firmware", value: firmware) }
            if buds.isBasic {
                Text(buds.isQuiet
                     ? "Their own controls didn't answer, so for now there's battery, sound output and Release to phone. If the phone app for them is open, close it and choose Reconnect."
                     : "\(appName) doesn't know this brand's own settings yet. Battery, sound output and Release to phone work.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var goldenSound: some View {
        Section {
            Toggle(isOn: Binding(get: { buds.goldenSound ?? false }, set: { buds.setGoldenSound($0) })) {
                Text("Golden Sound")
                Text(buds.hearingProfile.map { "Tunes the sound to your hearing, using the profile from \($0)." }
                     ?? "Tunes the sound to your hearing profile.")
            }
            .disabled(buds.hearingProfile == nil && buds.goldenSound != true)
            if buds.hearingProfile == nil {
                Text("There's no hearing profile on the buds yet. Take the hearing test once in the HeyMelody app on your phone; the buds keep the result.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Golden Sound")
        }
    }

    private var fitCheck: some View {
        Section {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ear tip fit")
                    Text("Wear both buds and keep still. A short sound plays for about 10 seconds while the buds check the seal.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if buds.fitTestRunning {
                    ProgressView().controlSize(.small)
                    Button("Stop") { buds.stopFitTest() }.buttonStyle(.glass)
                } else {
                    Button(buds.fitResult.isEmpty ? "Check fit" : "Check again") { buds.startFitTest() }
                        .buttonStyle(.glass)
                }
            }
            if !buds.fitResult.isEmpty {
                HStack(spacing: 20) {
                    ForEach(EarSide.allCases) { side in
                        if let result = buds.fitResult[side] {
                            Label("\(side.title): \(result.title)", systemImage: Self.symbol(result))
                                .foregroundStyle(Self.color(result))
                        }
                    }
                }
                if buds.fitResult.values.contains(where: { $0 == .poor || $0 == .average }) {
                    Text("Try another ear tip size or push the buds in a little further, then check again.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let error = buds.fitTestError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
        } header: {
            Text("Fit check")
        }
    }

    private static func symbol(_ result: FitResult) -> String {
        switch result {
        case .good: "checkmark.circle.fill"
        case .average: "exclamationmark.circle.fill"
        case .poor: "xmark.circle.fill"
        case .notMeasured: "questionmark.circle"
        }
    }

    private static func color(_ result: FitResult) -> Color {
        switch result {
        case .good: .green
        case .average: .yellow
        case .poor: .red
        case .notMeasured: .secondary
        }
    }
}

// MARK: - Gestures

/// What double tap, triple tap and touch & hold do on each bud, with the actions this brand
/// accepts, and a switch that stops them all.
private struct GestureSettings: View {
    @ObservedObject var buds: BudsController
    @AppStorage("gestureSide") private var gestureSide = Int(EarSide.left.rawValue)

    var body: some View {
        let sides = EarSide.allCases.filter { buds.gestures[$0] != nil }
        let side = sides.first { $0.rawValue == UInt8(gestureSide) } ?? sides.first ?? .left
        Section {
            Toggle(isOn: Binding(get: { buds.gesturesPaused },
                                 set: { $0 ? buds.pauseGestures() : buds.resumeGestures() })) {
                Text("Stop gestures")
                Text("Taps and holds do nothing until you turn this off. What each one did is kept and put back.")
            }
            if sides.count > 1 {
                Picker("Earbud", selection: Binding(get: { side }, set: { gestureSide = Int($0.rawValue) })) {
                    ForEach(sides) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(buds.gesturesPaused)
            }
            ForEach(Gesture.allCases.filter { $0 != .hold && buds.gestures[side]?[$0] != nil }) { gesture in
                gesturePicker(gesture, side: side)
            }
            // Stop gestures leaves the slide alone, like HeyMelody's own pause of taps.
            if let slide = buds.slides[side] {
                Picker("Slide", selection: Binding(get: { slide }, set: { buds.setSlide($0, side: side) })) {
                    ForEach(SlideAction.allCases) { action in
                        Label(action.title, systemImage: action.symbol).tag(action)
                    }
                }
            }
            // Last, right above the section of modes it switches between.
            if buds.gestures[side]?[.hold] != nil { gesturePicker(.hold, side: side) }
        } header: {
            Text("Gestures")
        }
        holdModes(side: side)
        // Stop gestures leaves these alone, so a call can still be answered from the buds.
        if let calls = buds.callGestures[side], !calls.isEmpty {
            Section {
                ForEach(CallGesture.allCases.filter { calls[$0] != nil }) { gesture in
                    let current = calls[gesture]
                    Picker(gesture.title, selection: Binding(get: { current ?? CallAction.none },
                                                             set: { buds.setCallGesture($0, for: gesture, side: side) })) {
                        ForEach(buds.callActions(for: gesture, current: current)) { action in
                            Label(action.title, systemImage: action.symbol).tag(action)
                        }
                    }
                }
            } header: {
                Text("During a call")
            }
        }
    }

    private func gesturePicker(_ gesture: Gesture, side: EarSide) -> some View {
        let current = buds.gestures[side]?[gesture]
        return Picker(gesture.title, selection: Binding(get: { current ?? GestureAction.none },
                                                        set: { buds.setGesture($0, for: gesture, side: side) })) {
            ForEach(buds.gestureActions(for: gesture, current: current)) { action in
                Label(action.title, systemImage: action.symbol).tag(action)
            }
        }
        .disabled(buds.gesturesPaused)
    }

    /// Which modes touch & hold goes through, any number as in HeyMelody. Shown under the bud picked
    /// above while its touch & hold is Noise control; the set itself is one for both buds.
    @ViewBuilder private func holdModes(side: EarSide) -> some View {
        let choices = buds.holdModeChoices
        if buds.gestures[side]?[.hold] == .noiseControl, let modes = buds.holdModes, !choices.isEmpty {
            Section {
                ForEach(choices) { mode in
                    let on = modes.contains(mode)
                    Toggle(mode.title, isOn: Binding(get: { on }, set: { new in
                        buds.setHoldModes(new ? modes.union([mode]) : modes.subtracting([mode]))
                    }))
                    // The last one or two stay: with none, touch & hold would do nothing at all.
                    .disabled(on && modes.count <= buds.holdModeMinimum)
                }
            } header: {
                Text("Touch & hold switches between")
            } footer: {
                Text("The same on both buds.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(buds.gesturesPaused)
        }
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var buds: BudsController
    @AppStorage("showHUD") private var showHUD = true
    @AppStorage("rememberSettings") private var rememberSettings = false
    @AppStorage("autoRelease") private var autoRelease = false
    @AppStorage("autoReleaseDelay") private var autoReleaseDelay = 60.0
    @AppStorage("autoTakeBack") private var autoTakeBack = true
    @AppStorage("notify.switched") private var notifySwitched = true
    @AppStorage("notify.lowBattery") private var notifyLowBattery = true
    @AppStorage("menuBarBattery") private var menuBarBattery = MenuBarBattery.off
    @AppStorage("autoCheckUpdates") private var autoCheckUpdates = false
    @ObservedObject private var updates = AppModel.shared.updates

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: buds.symbol)
                        .font(.system(size: 26))
                        .frame(width: 52, height: 52)
                        .circleGlass()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(buds.title).font(.headline)
                        Text(status).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reconnect") { buds.reconnect() }
                        .buttonStyle(.glass)
                }
                .padding(.vertical, 4)
            }

            Section {
                Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin },
                                                         set: { model.launchAtLogin = $0 }))
                Toggle(isOn: $rememberSettings) {
                    Text("Remember noise mode and low latency")
                    Text("Put back what you last picked each time the \(buds.noun) connect.")
                }
            } header: {
                Text("Connection")
            }

            Section {
                LabeledContent(buds.released ? "With your phone" : "On this Mac") {
                    if buds.released {
                        Button("Use on this Mac") { buds.useOnThisMac() }.buttonStyle(.glassProminent)
                    } else {
                        Button("Release to phone") { buds.releaseToOtherDevice() }
                            .buttonStyle(.glass)
                            .disabled(buds.link != .connected)
                    }
                }
                Toggle(isOn: $autoRelease) {
                    Text("Hand the \(buds.noun) to your phone when this Mac is silent")
                    Text(buds.tellsHosts ? "A countdown shows first, so you can keep them here."
                         : "Not with these \(buds.isHeadphones ? "headphones" : "earbuds"): they don't say when your phone is connected.")
                }
                if autoRelease {
                    Picker("After", selection: $autoReleaseDelay) {
                        Text("30 seconds").tag(30.0)
                        Text("1 minute").tag(60.0)
                        Text("2 minutes").tag(120.0)
                        Text("5 minutes").tag(300.0)
                    }
                }
                Toggle(isOn: $autoTakeBack) {
                    Text("Bring them back when this Mac plays audio")
                    Text("While they're with your phone.")
                }
            } header: {
                Text("Switching devices")
            }

            Section {
                let headphones = buds.isHeadphones
                Picker("Battery % in the menu bar",
                       selection: Binding(get: { headphones && menuBarBattery == .both ? .lowest : menuBarBattery },
                                          set: { menuBarBattery = $0 })) {
                    ForEach(MenuBarBattery.choices(headphones: headphones)) { Text($0.title(headphones: headphones)).tag($0) }
                }
                Toggle("Show a HUD when a shortcut changes mode", isOn: $showHUD)
                Toggle(headphones ? "Notify when the battery is low" : "Notify when a bud's battery is low", isOn: $notifyLowBattery)
                Toggle("Notify when the \(buds.noun) switch devices", isOn: $notifySwitched)
            } header: {
                Text("Menu bar and notifications")
            }

            #if AMPLURA
            Section("About") {
                LabeledContent("Version", value: UpdateChecker.currentVersion)
            }
            #else
            Section {
                LabeledContent("Version \(UpdateChecker.currentVersion)") {
                    if let update = updates.available {
                        switch updates.install {
                        case .downloading: ProgressView("Downloading…").controlSize(.small)
                        case .installing: ProgressView("Installing…").controlSize(.small)
                        default:
                            Button("Update to \(update.version)…") { updates.promptAndInstall() }
                                .buttonStyle(.glassProminent)
                        }
                    } else {
                        Button(updates.checking ? "Checking…" : "Check now") { updates.check() }
                            .buttonStyle(.glass)
                            .disabled(updates.checking)
                    }
                }
                if let result = updates.lastResult {
                    Text(result).font(.caption).foregroundStyle(.secondary)
                }
                Toggle(isOn: $autoCheckUpdates) {
                    Text("Check automatically")
                    Text("Once a day, from GitHub (api.github.com). Nothing is sent while this is off.")
                }
                .onChange(of: autoCheckUpdates) { _, on in if on { updates.check() } }
            } header: {
                Text("Updates")
            }
            #endif

            Section {
                Toggle(isOn: $model.developerMode) {
                    Text("Show developer options")
                    Text(buds.oppo == nil ? "Device details and the packet log." : "Packet log, raw commands and undocumented modes.")
                }
            } header: {
                Text("Advanced")
            }
        }
        .formStyle(.grouped)
    }

    private var status: String {
        switch buds.link {
        case .connected: "Connected" + (buds.productID.map { " · model \($0)" } ?? "")
        case .connecting: "Connecting…"
        case .searching: "Not connected"
        }
    }
}

// MARK: - Shortcuts

private struct ShortcutSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                ForEach(ShortcutAction.allCases) { action in
                    LabeledContent {
                        ShortcutRecorder(shortcut: binding(for: action),
                                         onRecordingChange: model.setRecording)
                    } label: {
                        Label {
                            Text(action.title)
                            if model.conflicts.contains(action) {
                                Text("Used by another app — pick a different combination.")
                                    .foregroundStyle(.red)
                            }
                        } icon: {
                            Image(systemName: action.symbol)
                        }
                    }
                }
            } header: {
                #if AMPLURA
                Text("Earbuds")
                #endif
            } footer: {
                Text("Shortcuts work everywhere, even when \(appName) isn't in front. Include ⌘, ⌥, ⌃ or ⇧ (or use an F-key).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            #if AMPLURA
            MixerShortcuts(onRecordingChange: model.setRecording)
            #endif
        }
        .formStyle(.grouped)
    }

    private func binding(for action: ShortcutAction) -> Binding<Shortcut?> {
        Binding(get: { model.shortcuts[action] }, set: { model.shortcuts[action] = $0 })
    }
}

// MARK: - Developer

private struct DeveloperSettings: View {
    @ObservedObject var buds: BudsController
    @ObservedObject var log: PacketLog
    @StateObject private var raw = SettingsUIState()

    var body: some View {
        ScrollView {
            Form {
                Section("Device") {
                LabeledContent("Name", value: buds.deviceName)
                LabeledContent("Address", value: buds.address ?? "—")
                LabeledContent("RFCOMM channel", value: buds.channelID.map(String.init) ?? "—")
                LabeledContent("Product ID", value: buds.productID ?? "—")
                if let oppo = buds.oppo {
                    LabeledContent("Active noise bit", value: oppo.noiseBit.map { "bit \($0)" } ?? "—")
                }
            }

            if let oppo = buds.oppo { noiseModes(oppo) }

            if buds.oppo != nil || buds.gameMode != nil {
                Section {
                    Toggle(isOn: Binding(get: { buds.gameMode ?? false }, set: { buds.setGameMode($0) })) {
                        Text("Game mode (low latency)")
                        Text(buds.gameMode == nil ? "The buds don't report this until it changes." : "Reported by the buds.")
                    }
                } header: {
                    Text("Experimental")
                }
            }

            if !buds.hosts.isEmpty {
                Section("Paired devices (multipoint)") {
                    ForEach(buds.hosts) { host in
                        LabeledContent {
                            Text(host.address).font(.caption.monospaced()).foregroundStyle(.secondary)
                        } label: {
                            Text(host.name + (host.isThisMac ? " (this Mac)" : ""))
                            Text(host.connected ? "Connected" : "Not connected")
                        }
                    }
                }
            }

            if let oppo = buds.oppo { rawCommand(oppo) }

            Section {
                PacketList(log: log)
                    .frame(height: 220)
                HStack {
                    Toggle("Pause", isOn: $log.paused).toggleStyle(.checkbox)
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(log.exportText, forType: .string)
                    }
                    Button("Clear") { log.clear() }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            } header: {
                Text("Packet log")
            }
        }
        .formStyle(.grouped)
        }
    }

    // The OPPO protocol's own tools.

    private func noiseModes(_ oppo: OppoDriver) -> some View {
        Section {
            ForEach(oppo.noiseBits.sorted { $0.key < $1.key }, id: \.key) { bit, type in
                HStack {
                    Text("bit \(bit)").monospacedDigit().foregroundStyle(.secondary).frame(width: 50, alignment: .leading)
                    Text(ModeType.name(type))
                    Spacer()
                    if oppo.noiseBit == bit {
                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                    } else {
                        Button("Apply") { oppo.setNoiseBit(bit) }.buttonStyle(.glass).controlSize(.small)
                    }
                }
            }
        } header: {
            Text("Noise modes")
        } footer: {
            Text("Every mode bit HeyMelody lists for this model, including ones the main menu doesn't show.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func rawCommand(_ oppo: OppoDriver) -> some View {
        Section {
            HStack {
                TextField("Command", text: $raw.commandHex, prompt: Text("0106"))
                    .font(.body.monospaced())
                    .frame(width: 90)
                TextField("Payload", text: $raw.payloadHex, prompt: Text("payload hex, e.g. 01 01"))
                    .font(.body.monospaced())
                Button("Send", action: sendRaw)
                    .buttonStyle(.glassProminent)
                    .disabled(UInt16(raw.commandHex.filter(\.isHexDigit), radix: 16) == nil)
            }
            .labelsHidden()
            HStack {
                Button("Product ID") { oppo.sendRaw(command: Command.productID, payload: []) }
                Button("Battery") { oppo.sendRaw(command: Command.battery, payload: []) }
                Button("Noise mode") { oppo.sendRaw(command: Command.noiseQuery, payload: [1, 1]) }
                Spacer()
                Button("Scan 0x0101–0x0120") { oppo.scanQueries() }
                    .help("Sends every query command once; answers show up in the packet log.")
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        } header: {
            Text("Raw command")
        } footer: {
            Text("Frames are wrapped automatically (AA, length, sequence). Commands outside 0x01xx can change settings on the buds.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func sendRaw() {
        guard let cmd = UInt16(raw.commandHex.filter(\.isHexDigit), radix: 16) else { return }
        let digits = Array(raw.payloadHex.filter(\.isHexDigit))
        let payload = stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
        buds.oppo?.sendRaw(command: cmd, payload: payload)
    }
}

private struct PacketList: View {
    @ObservedObject var log: PacketLog
    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(log.entries) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(Self.time.string(from: entry.date)).foregroundStyle(.tertiary)
                            Image(systemName: icon(entry.direction))
                                .foregroundStyle(color(entry.direction))
                                .frame(width: 12)
                            Text(entry.text)
                                .foregroundStyle(entry.direction == .info ? .secondary : .primary)
                                .textSelection(.enabled)
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .id(entry.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            .background(.background.secondary, in: .rect(cornerRadius: 8))
            .onChange(of: log.entries.last?.id) { _, id in
                if let id { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
    }

    private func icon(_ d: BudsController.LogDirection) -> String {
        switch d { case .sent: "arrow.up"; case .received: "arrow.down"; case .info: "info.circle" }
    }

    private func color(_ d: BudsController.LogDirection) -> Color {
        switch d { case .sent: .blue; case .received: .green; case .info: .secondary }
    }
}

private final class SettingsUIState: ObservableObject {
    @Published var tab = "general"
    @Published var commandHex = "0106"
    @Published var payloadHex = ""
}

/// A whole-step slider that sends its value only when let go, since each change reaches the buds.
private struct StepSlider: View {
    let title: String
    var detail: String?
    let range: ClosedRange<Int>
    let value: Int
    let label: (Int) -> String
    let commit: (Int) -> Void
    @StateObject private var drag = SliderDrag()

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                Slider(value: Binding(get: { drag.value ?? Double(value) }, set: { drag.value = $0 }),
                       in: Double(range.lowerBound)...Double(range.upperBound), step: 1) { editing in
                    guard !editing, let dragged = drag.value else { return }
                    drag.value = nil
                    if Int(dragged.rounded()) != value { commit(Int(dragged.rounded())) }
                }
                .frame(width: 170)
                Text(label(Int((drag.value ?? Double(value)).rounded())))
                    .monospacedDigit()
                    .frame(width: 26, alignment: .trailing)
            }
        } label: {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}

/// The slider's position while it's held; nil shows the buds' value.
private final class SliderDrag: ObservableObject {
    @Published var value: Double?
}
