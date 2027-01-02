import AppKit
import CoreAudio
import SwiftUI
import UniformTypeIdentifiers

/// Amplura's settings in two tabs: the app and its sound, and everything about the earbuds. Each has
/// its pages in the list. Every row is a title, a line that says what it does where that isn't
/// plain, and one control at the end.
struct AmpluraSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var ui = SettingsPages.shared
    @ObservedObject private var buds = AppModel.shared.buds

    static let width: CGFloat = 760, minHeight: CGFloat = 520

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { ui.page }, set: { ui.page = $0 ?? ui.page })) {
                ForEach(pages) { page in
                    Label(page.title(buds), systemImage: page.symbol(buds)).tag(page)
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .top, spacing: 8) {
                LiquidSegmented(items: SettingsPages.Tab.allCases, selection: ui.page.tab, onSelect: ui.open) { tab, selected in
                    Text(tab == .app ? appName : buds.isHeadphones ? "Headphones" : "Earbuds")
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
            }
            .toolbar(removing: .sidebarToggle)  // the list is all there is to find the way by
            .navigationSplitViewColumnWidth(min: 200, ideal: 200, max: 200)
        } detail: {
            page.navigationTitle(ui.page.title(buds))
        }
        .frame(width: Self.width)
        .frame(minHeight: Self.minHeight)
        .onChange(of: pages) { _, now in if !now.contains(ui.page) { ui.page = now[0] } }
        .onAppear { NSApp.activate(ignoringOtherApps: true) }
    }

    /// The pages of the tab in front. Gestures aren't there for a pair without any.
    private var pages: [SettingsPages.Page] {
        switch ui.page.tab {
        case .app: return [.general, .sound, .outputs, .configs, .shortcuts, .advanced]
        case .buds:
            let gestures = buds.link != .connected || buds.supports(.gestures)
            return [.buds] + (gestures ? [.gestures] : []) + [.phone, .alerts, .budsShortcuts] + (model.developerMode ? [.developer] : [])
        }
    }

    @ViewBuilder private var page: some View {
        switch ui.page {
        case .general: GeneralPage(model: model)
        case .sound: SoundPage()
        case .outputs: OutputsPage()
        case .configs: ConfigsPage(model: model)
        case .shortcuts: ShortcutsPage(model: model)
        case .advanced: AdvancedPage()
        case .buds: BudsPage(model: model, buds: buds)
        case .gestures: GesturesPage(buds: buds)
        case .phone: PhonePage(buds: buds)
        case .alerts: AlertsPage(buds: buds)
        case .budsShortcuts: BudsShortcutsPage(model: model)
        case .developer: DeveloperSettings(buds: buds, log: model.packets)
        }
    }
}

/// The window Settings are in. There's one only while it's open: the pages take more memory than all
/// the rest of the app.
final class SettingsWindow: NSWindow, NSWindowDelegate {
    private static var open: SettingsWindow?

    static func show() {
        let window = open ?? SettingsWindow()
        open = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: AmpluraSettings.width, height: 620),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        let content = NSHostingController(rootView: AmpluraSettings(model: .shared))
        content.sceneBridgingOptions = .all  // the title and the toolbar
        content.sizingOptions = [.minSize, .maxSize]
        contentViewController = content
        toolbarStyle = .unified
        isReleasedWhenClosed = false
        delegate = self
        setContentSize(NSSize(width: AmpluraSettings.width, height: 620))
        center()
        setFrameAutosaveName("settings")
    }

    func windowWillClose(_ notification: Notification) {
        Self.open = nil
        DispatchQueue.main.async { [self] in
            setFrameAutosaveName("")  // where it was stays as it is
            contentViewController = nil
        }
    }
}

final class SettingsPages: ObservableObject {
    static let shared = SettingsPages()
    @Published var page = Page.general { didSet { last[page.tab] = page } }
    private var last: [Tab: Page] = [:]

    /// Back to the page the tab had open.
    func open(_ tab: Tab) { page = last[tab] ?? (tab == .app ? .general : .buds) }

    enum Tab: Identifiable, CaseIterable {
        case app, buds
        var id: Self { self }
    }

    enum Page: String, Identifiable {
        case general, sound, outputs, configs, shortcuts, advanced
        case buds, gestures, phone, alerts, budsShortcuts, developer
        var id: Self { self }

        var tab: Tab {
            switch self {
            case .general, .sound, .outputs, .configs, .shortcuts, .advanced: .app
            case .buds, .gestures, .phone, .alerts, .budsShortcuts, .developer: .buds
            }
        }

        func title(_ buds: BudsController) -> String {
            switch self {
            case .general: "General"
            case .sound: "Volume and Calls"
            case .outputs: "Outputs"
            case .configs: "Quick Configs"
            case .shortcuts, .budsShortcuts: "Shortcuts"
            case .advanced: "Advanced"
            case .buds: buds.title
            case .gestures: "Gestures"
            case .phone: "Mac and Phone"
            case .alerts: "Battery and Alerts"
            case .developer: "Developer"
            }
        }

        func symbol(_ buds: BudsController) -> String {
            switch self {
            case .general: "gearshape"
            case .sound: "speaker.wave.2"
            case .outputs: "hifispeaker.2"
            case .configs: "square.stack"
            case .shortcuts, .budsShortcuts: "keyboard"
            case .advanced: "slider.horizontal.3"
            case .buds: buds.symbol
            case .gestures: "hand.tap"
            case .phone: "laptopcomputer.and.iphone"
            case .alerts: "battery.75percent"
            case .developer: "hammer"
            }
        }
    }
}

// MARK: - Rows

/// A title, what it does, and a control.
private struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: () -> Control

    init(_ title: String, _ detail: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control
    }

    var body: some View {
        LabeledContent { control() } label: {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}

private struct SettingSwitch: View {
    let title: String
    var detail: String?
    @Binding var on: Bool

    init(_ title: String, _ detail: String? = nil, on: Binding<Bool>) { self.title = title; self.detail = detail; _on = on }

    var body: some View {
        Toggle(isOn: $on) {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}

/// A few choices side by side; every one of these in the window is as wide.
struct SettingChoice<Item: Hashable & Identifiable>: View {
    let items: [Item]
    let picked: Item
    let title: (Item) -> String
    let pick: (Item) -> Void

    var body: some View {
        LiquidSegmented(items: items, selection: picked, onSelect: pick) { item, selected in
            Text(title(item)).font(.callout.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .lineLimit(1)
        }
        .frame(width: 240)
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }  // in line with the title beside it
    }
}

private struct SettingButton: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View { Button(title, action: action).buttonStyle(.glass) }
}

/// A round button with only a symbol.
private struct SettingIcon: View {
    let symbol: String, help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 12, height: 14) }
            .buttonStyle(.glass(.circle)).help(help).accessibilityLabel(help)
    }
}

private func note(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(.secondary) }

// MARK: - General

private struct GeneralPage: View {
    @ObservedObject var model: AppModel
    @AppStorage("showHUD") private var showHUD = true
    @AppStorage(MenuBarWheel.key) private var wheel = false
    @AppStorage(UpdateChecker.automaticKey) private var autoCheck = true
    @AppStorage(IconSet.key) private var icons = IconSet.amplura
    @ObservedObject private var updates = AppModel.shared.updates

    var body: some View {
        Form {
            Section {
                SettingSwitch("Open at login", "\(appName) is there as soon as the Mac is.", on: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
                SettingSwitch("Show a message when a shortcut changes something", "Also when you scroll on the menu bar icon.", on: $showHUD)
                SettingSwitch("Scroll on the menu bar icon to change the volume", "A middle click mutes.", on: $wheel)
            }
            Section("Icons for the earbuds") {
                IconSetPicker(picked: icons) {
                    icons = $0
                    model.buds.objectWillChange.send()  // everything that shows them
                }
            }
            Section("Updates") {
                SettingRow("Version \(UpdateChecker.currentVersion)", updates.lastResult) {
                    switch updates.install {
                    case .downloading: ProgressView("Downloading…").controlSize(.small)
                    case .installing: ProgressView("Installing…").controlSize(.small)
                    case .idle, .failed:
                        if let update = updates.available {
                            SettingButton("Update to \(update.version)") { updates.promptAndInstall() }
                        } else {
                            SettingButton(updates.checking ? "Checking…" : "Check Now") { updates.check() }.disabled(updates.checking)
                        }
                    }
                }
                SettingSwitch("Check once a day", "Asks GitHub for the latest version. Nothing is sent while this is off.", on: $autoCheck)
                    .onChange(of: autoCheck) { _, on in if on { updates.check() } }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Shortcuts

private struct ShortcutsPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var mixer = Mixer.shared

    var body: some View {
        Form {
            Section {
                row("Show or hide the panel", taken: mixer.takenShortcuts["panel"], Binding(get: { mixer.panelShortcut }, set: { mixer.panelShortcut = $0 }))
                sound(.microphone)
            } header: {
                Text("Anywhere on the Mac")
            } footer: {
                note(shortcutHelp)
            }
            Section("The Mac's output") { ForEach(SoundAction.output) { sound($0) } }
            Section("The app that's playing") { ForEach(SoundAction.playing) { sound($0) } }
        }
        .formStyle(.grouped)
    }

    private func sound(_ action: SoundAction) -> some View {
        row(action.title, taken: mixer.takenShortcuts[action.rawValue],
            Binding(get: { mixer.appShortcuts[action.rawValue] }, set: { mixer.appShortcuts[action.rawValue] = $0 }))
    }

    private func row(_ title: String, taken: String?, _ shortcut: Binding<Shortcut?>) -> some View {
        ShortcutRow(title: title, taken: taken, shortcut: shortcut, onRecordingChange: model.setRecording)
    }
}

private let shortcutHelp = "Click a button and press the keys, with ⌘, ⌥, ⌃ or ⇧ among them, or an F-key. They work whichever app is in front."

private struct BudsShortcutsPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                ForEach(ShortcutAction.allCases) { action in
                    ShortcutRow(title: action.title, taken: model.conflicts[action],
                                shortcut: Binding(get: { model.shortcuts[action] }, set: { model.shortcuts[action] = $0 }), onRecordingChange: model.setRecording)
                }
            } footer: {
                note(shortcutHelp)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutRow: View {
    let title: String
    /// What Amplura uses the same keys for, so they don't do this.
    let taken: String?
    @Binding var shortcut: Shortcut?
    let onRecordingChange: (Bool) -> Void

    var body: some View {
        LabeledContent {
            // The buttons end where all others do, with or without the one that clears them.
            HStack(spacing: 6) {
                if shortcut != nil { SettingIcon(symbol: "xmark", help: "Clear shortcut") { shortcut = nil } }
                ShortcutRecorder(shortcut: $shortcut, clears: false, onRecordingChange: onRecordingChange)
            }
        } label: {
            Text(title)
            if let taken {
                Text(taken.isEmpty ? "These keys can't be used. Pick different ones." : "Already used for “\(taken)”. Pick different keys.").foregroundStyle(.red)
            }
        }
    }
}

// MARK: - Sound

private struct SoundPage: View {
    @ObservedObject private var mixer = Mixer.shared
    @ObservedObject private var sound = SoundController.shared
    @ObservedObject private var input = InputController.shared
    @ObservedObject private var buds = AppModel.shared.buds
    @ObservedObject private var keys = VolumeKeys.shared

    var body: some View {
        Form {
            if sound.booster == .needsPermission {
                Section {
                    SettingRow("\(appName) can't change any sound yet", "macOS calls what it needs System Audio Recording. Nothing is recorded.") {
                        SettingButton("Allow") { SoundPermission.openSettings() }
                    }
                }
            }
            Section("Booster") {
                SettingRow("How strong", "Loud peaks are turned down, so it stays clean.") {
                    SettingChoice(items: BoostStrength.allCases, picked: sound.strength, title: \.title) { sound.strength = $0 }
                }
                if let output = sound.current {
                    SettingSwitch("Boost \(buds.name(of: output))", "Each output remembers its own.",
                                  on: Binding(get: { sound.isBoostOn }, set: { if $0 != sound.isBoostOn { sound.toggleBoost() } }))
                }
            }
            Section("Volume keys") {
                SettingSwitch("Use the keyboard's volume keys on every output", "Also on USB devices, TVs and monitors, where they do nothing in macOS.", on: $keys.isOn)
                if keys.needsPermission {
                    SettingRow("macOS has to allow it", "\(KeyPermission.steps(for: keys.access)) \(appName) only uses the volume keys.") {
                        SettingButton("Allow") { keys.allow() }
                    }
                }
            }
            .onAppear { keys.update() }
            Section {
                SettingSwitch("Turn other apps down during calls", "They come back when the call ends.", on: $mixer.quietsForCalls)
                SettingRow("How far down") {
                    SettingChoice(items: Quieter.allCases, picked: mixer.quieter, title: \.title) { mixer.quieter = $0 }
                }
            } header: {
                Text("Calls and background music")
            } footer: {
                note("An app can also step back whenever something else plays: choose Quieter While Others Play in its options in the panel.")
            }
            Section("Microphone") {
                SettingSwitch("Keep using the Mac's microphone", "Earbuds sound worse while their own is in use.", on: $input.keepsMacMicrophone)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Outputs

private struct OutputsPage: View {
    @AppStorage(SoundDevice.virtualKey) private var virtual = true
    @ObservedObject private var mixer = Mixer.shared
    @ObservedObject private var sound = SoundController.shared
    @ObservedObject private var buds = AppModel.shared.buds

    private var ordered: Bool { !mixer.preferredOutputs.isEmpty }

    var body: some View {
        Form {
            Section {
                ForEach(sound.devices) { device in
                    SettingSwitch(buds.name(of: device), device == sound.current ? "Playing here" : nil,
                                  on: Binding(get: { !mixer.hiddenOutputs.contains(device.uid) }, set: { mixer.setHidden(device.uid, !$0) }))
                }
                SettingSwitch("Virtual devices", "From other apps, such as BlackHole or Zoom, or made in Audio MIDI Setup.", on: $virtual)
                    .onChange(of: virtual) { sound.virtualChanged() }
            } header: {
                Text("Show in the panel")
            }
            Section {
                SettingSwitch("Use my own order", "When outputs come and go, the Mac plays on the first one here.", on: Binding(get: { ordered }, set: { $0 ? setUp() : mixer.setPreferred([]) }))
                ForEach(Array(mixer.preferredOutputs.enumerated()), id: \.element.id) { i, output in
                    let here = sound.devices.contains { $0.uid == output.uid }
                    LabeledContent {
                        HStack(spacing: 6) {
                            if !here { SettingIcon(symbol: "xmark", help: "Remove from the list") { mixer.setPreferred(mixer.preferredOutputs.filter { $0 != output }) } }
                            SettingIcon(symbol: "chevron.up", help: "Prefer more") { move(i, -1) }.disabled(i == 0)
                            SettingIcon(symbol: "chevron.down", help: "Prefer less") { move(i, 1) }.disabled(i == mixer.preferredOutputs.count - 1)
                        }
                    } label: {
                        Text("\(i + 1).  \(output.name)").monospacedDigit()  // so the names line up
                        if !here { Text("Not connected") }
                    }
                }
            } header: {
                Text("Switch by itself")
            }
            Section("macOS") {
                SettingRow("Outputs, inputs and alerts") { SettingButton("Open macOS Sound Settings") { SystemSound.openSettings() } }
            }
        }
        .formStyle(.grouped)
        .onChange(of: sound.devices, initial: true) { addNew() }
    }

    private func setUp() {
        let first = sound.current.map { [$0] } ?? []
        mixer.setPreferred((first + sound.devices.filter { $0 != sound.current && !$0.isVirtual }).map { PreferredOutput(uid: $0.uid, name: buds.name(of: $0)) })
    }

    /// Outputs the list doesn't know yet go to its end.
    private func addNew() {
        guard ordered else { return }
        let new = sound.devices.filter { device in !device.isVirtual && !mixer.preferredOutputs.contains { $0.uid == device.uid } }
        if !new.isEmpty { mixer.setPreferred(mixer.preferredOutputs + new.map { PreferredOutput(uid: $0.uid, name: buds.name(of: $0)) }) }
    }

    private func move(_ i: Int, _ step: Int) {
        var list = mixer.preferredOutputs
        list.swapAt(i, i + step)
        mixer.setPreferred(list)
    }
}

// MARK: - Quick configs

private struct ConfigsPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var mixer = Mixer.shared
    @ObservedObject private var sound = SoundController.shared
    @ObservedObject private var buds = AppModel.shared.buds
    @StateObject private var ask = Asking()

    private final class Asking: ObservableObject { @Published var delete: QuickConfig? }

    var body: some View {
        Form {
            Section {
                SettingRow("Save how it sounds now", "Outputs, volumes and every app's effects, to go back to with one click.") {
                    SettingButton("Save") { mixer.saveConfig(name: freeName) }
                }
            }
            ForEach(mixer.configs) { config in
                Section {
                    LabeledContent("Name") {
                        ConfigNameField(config: config, mixer: mixer)
                    }
                    SettingRow("Use it by itself") { startMenu(config) }
                    ShortcutRow(title: "Shortcut", taken: mixer.takenShortcuts[config.id],
                                shortcut: Binding(get: { config.shortcut }, set: { mixer.setShortcut($0, config: config.id) }), onRecordingChange: model.setRecording)
                    SettingRow("Change it to how it sounds now") { SettingButton("Update") { mixer.saveConfig(id: config.id) } }
                } header: {
                    HStack(spacing: 6) {
                        Text(config.name)
                        Spacer()
                        SettingButton("Use Now") { mixer.apply(config) }
                        SettingIcon(symbol: "trash", help: "Delete “\(config.name)”") { ask.delete = config }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete “\(ask.delete?.name ?? "")”?", isPresented: Binding(get: { ask.delete != nil }, set: { if !$0 { ask.delete = nil } }),
                            presenting: ask.delete) { config in
            Button("Delete", role: .destructive) { mixer.deleteConfig(config.id) }
        } message: { _ in
            Text("How it sounds now stays as it is.")
        }
    }

    private var freeName: String {
        (1...).lazy.map { "Setup \($0)" }.first { name in !mixer.configs.contains { $0.name == name } } ?? "Setup"
    }

    private struct ConfigNameField: View {
        let config: QuickConfig
        let mixer: Mixer
        @StateObject private var draft = Draft()
        @FocusState private var focused: Bool

        private final class Draft: ObservableObject {
            @Published var text = ""
            var initialized = false
        }

        var body: some View {
            TextField("Name", text: $draft.text)
                .labelsHidden().textFieldStyle(.plain).multilineTextAlignment(.leading)
                .padding(.horizontal, 10).frame(width: 240, height: 24).controlSurface(Capsule())
                .focused($focused)
                .onAppear {
                    if !draft.initialized { draft.text = config.name; draft.initialized = true }
                }
                .onChange(of: config.name) { _, new in
                    if !focused { draft.text = new }
                }
                .onSubmit { commit() }
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { commit() }
                }
                .onDisappear { commit() }
        }

        private func commit() {
            mixer.renameConfig(config.id, draft.text)
            if let updated = mixer.configs.first(where: { $0.id == config.id }) { draft.text = updated.name }
        }
    }

    private func startMenu(_ config: QuickConfig) -> some View {
        Menu(title(config.start)) {
            MenuCheck("Never", on: config.start == nil) { mixer.setStart(nil, config: config.id) }
            Menu("When an Output Connects") {
                ForEach(sound.devices) { device in
                    let name = buds.name(of: device)
                    MenuCheck(name, on: config.start?.kind == .output && config.start?.id == device.uid) {
                        mixer.setStart(.init(kind: .output, id: device.uid, name: name), config: config.id)
                    }
                }
            }
            Menu("When an App Opens") {
                ForEach(mixer.rows) { row in
                    MenuCheck(row.name, on: config.start?.kind == .app && config.start?.id == row.id) {
                        mixer.setStart(.init(kind: .app, id: row.id, name: row.name), config: config.id)
                    }
                }
                Divider()
                Button("Other…") { chooseApp { mixer.setStart($0, config: config.id) } }
            }
        }
        .fixedSize()
    }

    private func title(_ start: QuickConfig.Start?) -> String {
        guard let start else { return "Never" }
        return start.kind == .output ? "When \(start.name) connects" : "When \(start.name) opens"
    }

    private func chooseApp(_ done: (QuickConfig.Start) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        done(.init(kind: .app, id: id, name: SoundApp.name(at: url.path)))
    }
}

// MARK: - Buds

/// What the buds are and whether they're here, above what can be set.
private struct BudsHeader: View {
    @ObservedObject var buds: BudsController

    var body: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: buds.symbol).font(.system(size: 22)).frame(width: 44, height: 44).circleGlass()
                VStack(alignment: .leading, spacing: 2) {
                    Text(buds.title).font(.headline)
                    Text(buds.statusLine).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                SettingButton("Reconnect") { buds.reconnect() }
            }
            .padding(.vertical, 2)
        }
    }
}

private struct BudsPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var buds: BudsController

    var body: some View {
        Form {
            BudsHeader(buds: buds)
            if buds.severalHere {
                Section {
                    Picker("Settings for", selection: Binding(get: { buds.currentPair ?? "" }, set: { buds.use($0) })) {
                        ForEach(buds.pairsHere) { Text($0.title).tag($0.id) }
                    }
                }
            }
            SetupSections(buds: buds)
            Section("For the curious") {
                SettingSwitch("Show developer options", "Device details, the packet log and raw commands.", on: $model.developerMode)
            }
        }
        .onAppear { buds.listPairs() }
        .formStyle(.grouped)
        .onDisappear { buds.stopFitTest() }
    }
}

private struct GesturesPage: View {
    @ObservedObject var buds: BudsController

    var body: some View {
        Form {
            if buds.link != .connected {
                BudsHeader(buds: buds)
                Section { Text("Connect your \(buds.noun) to change what taps and holds do.").foregroundStyle(.secondary) }
            } else {
                GestureSettings(buds: buds)
            }
        }
        .formStyle(.grouped)
    }
}

private struct PhonePage: View {
    @ObservedObject var buds: BudsController
    @AppStorage("rememberSettings") private var rememberSettings = false
    @AppStorage("autoRelease") private var autoRelease = false
    @AppStorage("autoReleaseDelay") private var autoReleaseDelay = 60.0
    @AppStorage("autoTakeBack") private var autoTakeBack = true

    var body: some View {
        Form {
            Section {
                SettingRow(buds.released ? "They're with your phone" : "They're on this Mac", buds.otherHostName.map { "The phone is \($0)." }) {
                    if buds.released { SettingButton("Use on This Mac") { buds.useOnThisMac() } }
                    else { SettingButton("Release to Phone") { buds.releaseToOtherDevice() }.disabled(buds.link != .connected) }
                }
            }
            Section("Switch by itself") {
                SettingSwitch("To the phone when this Mac is silent",
                              buds.tellsHosts ? "A countdown shows first, so you can keep them here."
                                  : "Not with these \(buds.noun): they don't say when your phone is connected.", on: $autoRelease)
                if autoRelease {
                    Picker("After", selection: $autoReleaseDelay) {
                        Text("30 seconds").tag(30.0)
                        Text("1 minute").tag(60.0)
                        Text("2 minutes").tag(120.0)
                        Text("5 minutes").tag(300.0)
                    }
                }
                SettingSwitch("Back when this Mac plays", "While they're with your phone.", on: $autoTakeBack)
            }
            Section("When they connect") {
                SettingSwitch("Put back noise mode and low latency", "As you last picked them here.", on: $rememberSettings)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AlertsPage: View {
    @ObservedObject var buds: BudsController
    @AppStorage("notify.switched") private var notifySwitched = true
    @AppStorage("notify.lowBattery") private var notifyLowBattery = true
    @AppStorage("menuBarBattery") private var menuBarBattery = MenuBarBattery.off

    var body: some View {
        let headphones = buds.isHeadphones
        Form {
            Section("Menu bar") {
                Picker("Battery level beside the icon", selection: Binding(get: { headphones && menuBarBattery == .both ? .lowest : menuBarBattery },
                                                                           set: { menuBarBattery = $0 })) {
                    ForEach(MenuBarBattery.choices(headphones: headphones)) { Text($0.title(headphones: headphones)).tag($0) }
                }
            }
            Section("Send a notification when") {
                SettingSwitch("The battery is low", "From 20% down.", on: $notifyLowBattery)
                SettingSwitch("The \(buds.noun) move to the phone or back", on: $notifySwitched)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Advanced

private struct AdvancedPage: View {
    @ObservedObject private var sound = SoundController.shared
    @ObservedObject private var input = InputController.shared
    @ObservedObject private var buds = AppModel.shared.buds
    @StateObject private var ask = Asking()

    private final class Asking: ObservableObject { @Published var reset = false }

    private var doing: String {
        switch sound.booster {
        case .off: "Not touching any sound"
        case .waiting: "Ready for when something plays"
        case .playing: "Changing what plays"
        case .needsPermission: "Waiting for permission"
        case .failed(let why): "Stopped: \(why)"
        }
    }

    var body: some View {
        Form {
            Section {
                ForEach(sound.devices) { RatePicker(name: buds.name(of: $0), device: $0.id) }
                if let mic = input.current { RatePicker(name: buds.name(of: mic), device: mic.id) }
            } header: {
                Text("Sample rates")
            } footer: {
                note("What most music has is 44.1 kHz, and films and calls 48 kHz. Higher doesn't sound better, but some interfaces want it.")
            }
            Section("Sound processing") {
                SettingRow("Right now", doing) { SettingButton("Start Over") { Mixer.shared.recheck() } }
                SettingRow("Reset every app and output", "Volumes, effects and outputs. Groups and quick configs stay.") {
                    SettingButton("Reset…") { ask.reset = true }
                }
            }
            Section {
                ForEach(Self.links, id: \.0) { link, what in
                    LabeledContent(what) {
                        HStack(spacing: 8) {
                            Text(link).font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).fixedSize()
                            SettingIcon(symbol: "doc.on.doc", help: "Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(link, forType: .string)
                            }
                        }
                    }
                }
            } header: {
                Text("Links for Shortcuts, Raycast and scripts")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Reset every app and output?", isPresented: $ask.reset) {
            Button("Reset", role: .destructive) { Mixer.shared.resetSound() }
        } message: {
            Text("They play as they come again. A quick config saved before brings it all back.")
        }
    }

    private static let links = [
        ("amplura://panel", "Show or hide the panel"), ("amplura://volume/50", "Set the volume"), ("amplura://volume/Spotify/50", "Set an app's volume"),
        ("amplura://mute", "Mute or unmute"), ("amplura://mute/Spotify", "Mute or unmute an app"), ("amplura://output/Name", "Switch to an output"),
        ("amplura://config/Name", "Use a quick config"),
    ]
}

private struct RatePicker: View {
    let name: String
    let device: AudioDeviceID
    @StateObject private var rates = DeviceRates()

    var body: some View {
        Group {
            if rates.choices.count > 1 {
                Picker(name, selection: Binding(get: { rates.current }, set: { rates.set($0, device) })) {
                    ForEach(rates.choices, id: \.self) { Text(SampleRate.title($0)).tag($0) }
                }
            } else {
                LabeledContent(name, value: rates.current > 0 ? SampleRate.title(rates.current) : "—")
            }
        }
        .onChange(of: device, initial: true) { rates.read(device) }
    }
}
