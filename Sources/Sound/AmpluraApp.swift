import AppKit
import Combine
import SwiftUI

/// The Mac's sound and its earbuds in one place: volume, outputs, a booster, a mixer with each app's
/// volume, effects and output, and the buds' own controls. Those are there while they're connected, whatever
/// the output; without them only the sound part is there.
enum AmpluraApp {
    private static let delegate = AmpluraDelegate()

    /// AppKit starts the app rather than SwiftUI, whose scenes would keep all of Settings after they close.
    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.mainMenu = MainMenu.make()
        app.run()
    }
}

/// Never seen, as the app has no menu bar of its own, but the shortcuts in it work in all its windows.
private enum MainMenu {
    static func make() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(submenu(appName, [
            item("Settings…", #selector(AmpluraDelegate.settings), ","),
            item("Hide \(appName)", #selector(NSApplication.hide), "h"),
            item("Quit \(appName)", #selector(NSApplication.terminate), "q"),
        ]))
        menu.addItem(submenu("File", [item("Close", #selector(NSWindow.performClose), "w")]))
        menu.addItem(submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "Z"),
            item("Cut", #selector(NSText.cut), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste), "v"),
            item("Select All", #selector(NSText.selectAll), "a"),
        ]))
        menu.addItem(submenu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize), "m")]))
        return menu
    }

    private static func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        NSMenuItem(title: title, action: action, keyEquivalent: key)
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(), menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        item.submenu = menu
        return item
    }
}

final class AmpluraDelegate: NSObject, NSApplicationDelegate {
    private static var panel: StatusPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Mixer.shared.log = { text in
            DispatchQueue.main.async { AppModel.shared.buds.log?(.info, "sound: \(text)") }
        }
        SoundController.shared.start()
        InputController.shared.start()
        AlertController.shared.start()
        connect3D(Mixer.shared, AppModel.shared.buds)
        Mixer.shared.start()
        VolumeKeys.shared.start()
        AppModel.shared.start()
        let model = AppModel.shared, sound = SoundController.shared
        Self.panel = StatusPanel(content: AmpluraMenu(buds: model.buds, sound: sound, model: model), menu: contextMenu) {
            model.buds.listPairs()
            Mixer.shared.recheck()
        }
        Mixer.shared.onTogglePanel = { Self.panel?.toggle() }
    }

    /// Only one 3D at a time: Amplura's or the earbuds' own. Switching one on by hand switches the other off.
    private func connect3D(_ mixer: Mixer, _ buds: BudsController) {
        mixer.earbuds = { device in
            let here = buds.isOutput(device)
            return (here, here && buds.state.switches[.spatialAudio] == true)
        }
        mixer.stopEarbuds3D = { buds.setSwitch(.spatialAudio, false) }
        buds.onSwitch = { setting, on in
            guard setting == .spatialAudio, on else { return }
            let target = SoundController.shared.current.flatMap { buds.isOutput($0) ? $0 : nil }
                ?? SoundController.shared.devices.first { buds.isOutput($0) }
            if let target { mixer.earbuds3DSwitchedOn(target) }
        }
        buds.$state.map { $0.switches[.spatialAudio] }.removeDuplicates().dropFirst()
            .sink { _ in DispatchQueue.main.async { mixer.replan() } }.store(in: &observers)
    }

    private var observers: Set<AnyCancellable> = []

    func application(_ application: NSApplication, open urls: [URL]) { urls.forEach(SoundLink.open) }

    func applicationWillTerminate(_ notification: Notification) { Mixer.shared.shutdown() }

    /// Opening the app again while it runs shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        Self.panel?.show()
        return false
    }

    static func openSettings(_ page: SettingsPages.Page? = nil) {
        panel?.hide()
        if let page { SettingsPages.shared.page = page }
        SettingsWindow.show()
    }

    /// Before another window of Amplura's opens. A pinned panel stays.
    static func closePanel() { panel?.leave() }

    /// Shows a file chooser. If the panel opened it, the panel stays open behind it.
    static func choose(with chooser: NSOpenPanel) -> NSApplication.ModalResponse {
        panel?.stayBehind { chooser.runModal() } ?? chooser.runModal()
    }

    static func openSoundSettings() {
        panel?.hide()
        SystemSound.openSettings()
    }

    // A right click on the icon.
    private func contextMenu() -> NSMenu {
        let menu = NSMenu(), sound = SoundController.shared, mixer = Mixer.shared, buds = AppModel.shared.buds
        func add(_ title: String, on: Bool = false, _ run: @escaping () -> Void) { menu.addItem(ActionItem(title, on: on, run)) }
        func section(_ title: String, _ items: () -> Void) {
            menu.addItem(.sectionHeader(title: title))
            items()
            menu.addItem(.separator())
        }
        if sound.current != nil {
            add("Mute", on: sound.muted, sound.toggleMute)
            menu.addItem(.separator())
        }
        let outputs = mixer.visibleOutputs, groups = mixer.groups.filter { mixer.connected($0).count > 1 }
        if outputs.count + groups.count > 1 {
            section("Play On") {
                for device in outputs { add(buds.name(of: device), on: mixer.group == nil && device == sound.current) { mixer.select(device) } }
                for group in groups { add(group.name, on: mixer.group == group.id) { mixer.select(group: group.id) } }
            }
        }
        let bluetooth = outputs.filter { $0.bluetoothAddress != nil }
        for device in bluetooth {
            add("Disconnect \(buds.name(of: device))") { device.bluetoothAddress.map(buds.disconnect(address:)) }
        }
        if !bluetooth.isEmpty { menu.addItem(.separator()) }
        if !mixer.configs.isEmpty {
            section("Quick Configs") { for config in mixer.configs { add(config.name) { mixer.apply(config) } } }
        }
        add("Settings…") { Self.openSettings() }
        add("Start at Login", on: AppModel.shared.launchAtLogin) { AppModel.shared.launchAtLogin.toggle() }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
        return menu
    }

    @objc func settings() { Self.openSettings() }
}

private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, on: Bool, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(go), keyEquivalent: "")
        target = self
        state = on ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }

    @objc private func go() { run() }
}

// MARK: - Panel

struct AmpluraMenu: View {
    @ObservedObject var buds: BudsController
    @ObservedObject var sound: SoundController
    @ObservedObject var model: AppModel
    @ObservedObject var panel = PanelState.shared
    @ObservedObject private var updates = AppModel.shared.updates

    static let width: CGFloat = 256, bigWidth: CGFloat = 660
    /// Half of its 2.5 pt line lies outside this, which makes it exactly as wide as the icon column.
    private static let ring = PanelStyle.iconColumn - 2.5
    static let flow = Animation.spring(response: 0.4, dampingFraction: 0.82)

    /// The buds are here (or just coming), whether or not the sound goes to them.
    private var budsHere: Bool {
        buds.link != .searching || buds.takingBack || sound.current.map(buds.isOutput) ?? false
    }

    /// The header is about what the Mac plays to, so it's only about the buds while that's them.
    private var budsPlay: Bool { sound.current.map(buds.isOutput) ?? false }

    /// One sheet that grows to the left: the header's buttons stay where they are, and what's under
    /// it changes from the few things used most to everything there is.
    var body: some View {
        SheetLayout(progress: panel.big ? 1 : 0) {
            header.padding(.horizontal, PanelStyle.inset).padding(.vertical, PanelStyle.sectionPadding)
                .background { if panel.pinned { WindowHandle() } }
                .layoutValue(key: SheetLayout.Part.self, value: .header)
            compact.sheetPart(.small, shown: !panel.big)
            if panel.big || panel.prepared {
                BigPanel(buds: buds, sound: sound, budsHere: budsHere).sheetPart(.big, shown: panel.big)
            }
        }
        .glassSheet()
        .background { SheetShadow() }
        .animation(Self.flow, value: panel.big)
        .animation(Self.flow, value: budsHere)
        .animation(Self.flow, value: budsPlay)
        .animation(Self.flow, value: buds.mode)
        .animation(Self.flow, value: buds.link)
        .animation(Self.flow, value: sound.devices)
        .animation(Self.flow, value: sound.booster)
    }

    private var compact: some View {
        VStack(spacing: 0) {
            SoundCard(sound: sound, buds: buds)
            // On their way back, their row in the list already says so.
            if budsHere, buds.link == .connected || !buds.isAway(from: sound) {
                VStack(spacing: PanelStyle.gap) {
                    if buds.severalHere { PairSwitch(buds: buds, sound: sound, wide: false) }
                    else if !budsPlay { BudsName(buds: buds, sound: sound) }
                    BudsControls(buds: buds)
                }
                .modifier(SteadyHeight(buds: buds))
                .panelSection()
                .transition(.opacity)
            }
        }
    }

    private var header: some View {
        HStack(spacing: PanelStyle.iconGap) {
            Group {
                if budsPlay {
                    BatteryRing(level: buds.link == .connected ? buds.budsBattery : nil,
                                charging: buds.budsCharging, symbol: buds.symbol, size: Self.ring)
                } else {
                    // A ring stands for a battery, here as in the menu bar.
                    Image(systemName: sound.current?.symbol ?? "speaker.slash.fill").font(.system(size: 17, weight: .medium))
                        .accessibilityHidden(true)
                }
            }
            .frame(width: PanelStyle.iconColumn, height: PanelStyle.iconColumn)
            VStack(alignment: .leading, spacing: 0) {
                Text(budsPlay ? buds.title : sound.current.map { buds.name(of: $0) } ?? "No sound output").font(.panelHeading).lineLimit(1)
                    .minimumScaleFactor(0.85)
                if budsPlay { status(buds.statusLine) } else { Following(sound.level) { _ in status(sound.statusLine) } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                if panel.big { PinButton(pinned: $panel.pinned).transition(.opacity) }
                SizeButton(panel: panel)
                menu
            }
        }
    }

    private func status(_ text: String) -> some View {
        Text(text).font(.panelBody).foregroundStyle(.secondary).lineLimit(1)
            .minimumScaleFactor(0.85)
            .contentTransition(.opacity)
    }

    private var menu: some View {
        Menu {
            Button("Settings…") { AmpluraDelegate.openSettings() }.keyboardShortcut(",")
            Button("macOS Sound Settings…") { AmpluraDelegate.openSoundSettings() }
            Toggle("Start at Login", isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
            Divider()
            Button("Reconnect \(buds.title)") { buds.reconnect() }
            if buds.severalHere {
                Picker("Switch to", selection: Binding(get: { buds.currentPair ?? "" }, set: { buds.use($0) })) {
                    ForEach(buds.pairsHere) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.menu)
            }
            Divider()
            if let update = updates.available {
                Button("Update to \(update.version)") { updates.promptAndInstall() }
                    .disabled(updates.install == .downloading || updates.install == .installing)
            } else {
                Button(updates.checking ? "Checking for Updates…" : "Check for Updates") { updates.checkAndTell() }.disabled(updates.checking)
            }
            Button("Version \(UpdateChecker.currentVersion)") {}.disabled(true)
            Button("Quit \(appName)") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            EllipsisIcon(dot: updates.available != nil)
        }
        .ellipsisMenu()
        .help(updates.available.map { "Version \($0.version) is available" } ?? "")
    }
}

/// Whose controls these are, when neither the header nor the list of outputs says it: the buds can
/// be hidden from that list, or be connected without sound.
private struct BudsName: View {
    @ObservedObject var buds: BudsController
    @ObservedObject var sound: SoundController
    @ObservedObject private var mixer = Mixer.shared

    var body: some View {
        if !buds.isListed(by: sound, mixer.visibleOutputs) { SectionLine(symbol: buds.symbol, title: buds.title) { EmptyView() } }
    }
}

/// Works out the sheet's size and where everything on it goes, anew for every frame while it grows
/// or shrinks. Both contents always have the size they'll end up with and hang from the sheet's right
/// edge, so nothing in them moves or is laid out again: the glass just uncovers them.
private struct SheetLayout: Layout {
    enum Kind { case header, small, big }
    struct Part: LayoutValueKey { static let defaultValue = Kind.header }
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
    /// In whole pixels, or what hangs from the right edge would tremble.
    private var width: CGFloat { (mix(AmpluraMenu.width, AmpluraMenu.bigWidth) * 2).rounded() / 2 }
    private static func own(_ kind: Kind) -> ProposedViewSize { .init(width: kind == .big ? AmpluraMenu.bigWidth : AmpluraMenu.width, height: nil) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        func height(_ kind: Kind) -> CGFloat? { subviews.first { $0[Part.self] == kind }?.sizeThatFits(Self.own(kind)).height }
        let small = height(.small) ?? 0
        return CGSize(width: width, height: (height(.header) ?? 0) + max(0, mix(small, height(.big) ?? small)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var top = bounds.minY
        for view in subviews {
            let kind = view[Part.self]
            if kind == .header {
                view.place(at: bounds.origin, proposal: .init(width: bounds.width, height: nil))
                top += view.sizeThatFits(Self.own(kind)).height
            } else {
                view.place(at: CGPoint(x: bounds.maxX, y: top), anchor: .topTrailing, proposal: Self.own(kind))
            }
        }
    }
}

private extension View {
    /// One of the two contents. The one that leaves is gone before the other is all there.
    func sheetPart(_ kind: SheetLayout.Kind, shown: Bool) -> some View {
        opacity(shown ? 1 : 0)
            .animation(shown ? .easeOut(duration: 0.2).delay(0.05) : .easeOut(duration: 0.12), value: shown)
            .environment(\.isShown, shown)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
            .layoutValue(key: SheetLayout.Part.self, value: kind)
    }

    /// The sheet of Liquid Glass. What's on it stays inside while it grows or shrinks.
    func glassSheet() -> some View { modifier(GlassSheet()) }
}

/// Dark glass over a white page, and light glass over a black one, turn a middle grey that text is
/// hard to read on. A thin coat under the text keeps it apart from that, whatever is behind.
private struct GlassSheet: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    private static let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color.primary, Color.quiet, Color.primary.opacity(0.25))
            .background(Self.shape.fill(colorScheme == .dark ? Color.black.opacity(0.28) : Color.white.opacity(0.3)))
            .clipShape(Self.shape)
            .roundedRectGlass(cornerRadius: 22)
    }
}

/// How the panel is shown right now.
final class PanelState: ObservableObject {
    static let shared = PanelState()
    /// Everything there is, rather than the few things used most. Small when the app starts, and after
    /// that however it was left.
    @Published var big = false { didSet { update() } }
    /// Stays open while other apps are used, and can be dragged anywhere.
    @Published var pinned = false
    @Published var visible = false { didSet { update(); if !visible { prepared = false } } }
    /// The big panel is made when the pointer comes near its button, so it's there at the click.
    @Published var prepared = false
    /// What fits between the menu bar and the bottom of the screen.
    @Published var room: CGFloat = 800

    private func update() {
        let shown = visible && big
        if shown { prepared = true }
        Mixer.shared.showsMeters = shown
        MeterHub.shared.runs = shown
        if shown { AlertController.shared.readVolume() }
    }
}

/// Makes the panel wide and narrow again.
private struct SizeButton: View {
    @ObservedObject var panel: PanelState

    var body: some View {
        HeaderButton(symbols: ("arrow.left.and.right", "arrow.right.and.line.vertical.and.arrow.left"), on: panel.big,
                     help: panel.big ? "Back to the small panel" : "Every app's volume, effects and more") { panel.big.toggle() }
            .onHover { if $0, !panel.prepared { panel.prepared = true } }
    }
}

private struct PinButton: View {
    @Binding var pinned: Bool

    var body: some View {
        HeaderButton(symbols: ("pin", "pin.fill"), on: pinned, help: pinned ? "Close when clicking elsewhere" : "Keep open, and drag anywhere",
                     tint: pinned ? .accentColor : nil) { pinned.toggle() }
    }
}

/// The same size and look as the ••• button beside it.
private struct HeaderButton: View {
    let symbols: (off: String, on: String)
    let on: Bool
    let help: String
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Image(systemName: symbols.off).opacity(on ? 0 : 1)
                Image(systemName: symbols.on).opacity(on ? 1 : 0)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .frame(width: PanelStyle.button, height: PanelStyle.button)
            .controlSurface(Circle())
            .contentShape(Circle())
        }
        .buttonStyle(GlowButtonStyle())
        .geometryGroup()  // its parts move as one
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The part of a pinned panel it's dragged by.
private struct WindowHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

/// A soft shadow around a sheet, and only around it: under the glass it would darken it.
private struct SheetShadow: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(.black.opacity(0.28))
            .blur(radius: 9)
            .offset(y: 4)
            .mask {
                Rectangle().padding(-GlassPanel.margin)
                    .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).blendMode(.destinationOut) }
                    .compositingGroup()
            }
            .allowsHitTesting(false)
    }
}

// MARK: - Menu bar icon

/// The menu bar icon: the buds in their battery ring while they're the output, and a plain speaker
/// on anything else. Kept apart so dragging the volume only redraws the menu bar when the icon
/// really changes.
final class MenuBarState: ObservableObject {
    static let shared = MenuBarState()
    @Published private(set) var image = NSImage()
    private var observers: Set<AnyCancellable> = []

    private init() {
        update()
        let sound = SoundController.shared, buds = AppModel.shared.buds
        for change in [sound.objectWillChange, sound.level.objectWillChange, buds.objectWillChange] {
            // They publish before the values change, so look on the next turn.
            change.receive(on: DispatchQueue.main).sink { [weak self] in self?.update() }.store(in: &observers)
        }
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.update() }.store(in: &observers)
    }

    /// What the icon is drawn from. Most changes it hears about, such as each step of the volume, leave this as it was.
    private enum Look: Equatable {
        case buds(level: Int?, connected: Bool, symbol: String, text: String?)
        case speaker(muted: Bool)
    }
    private var look: Look?

    private func update() {
        let sound = SoundController.shared, buds = AppModel.shared.buds
        let new: Look
        if sound.current.map(buds.isOutput) ?? false {
            let battery = MenuBarBattery(rawValue: UserDefaults.standard.string(forKey: "menuBarBattery") ?? "") ?? .off
            new = .buds(level: buds.budsBattery, connected: buds.link == .connected, symbol: buds.symbol,
                        text: battery.text(left: buds.sideInCase == .left ? nil : buds.left,
                                           right: buds.sideInCase == .right ? nil : buds.right, single: buds.single))
        } else {
            new = .speaker(muted: sound.muted || sound.hasVolume && sound.volume == 0)
        }
        guard new != look else { return }
        look = new
        switch new {
        case let .buds(level, connected, symbol, text): image = MenuBarIcon.image(level: level, connected: connected, symbol: symbol, text: text)
        case let .speaker(muted): image = muted ? SpeakerIcon.muted : SpeakerIcon.on
        }
    }
}

/// The menu bar icon for any other output: just a speaker. The same size as the buds' ring, so
/// switching outputs or muting doesn't move the icons next to it.
private enum SpeakerIcon {
    static let on = make("speaker.wave.2.fill", appName)
    static let muted = make("speaker.slash.fill", "\(appName), muted")

    private static func make(_ symbol: String, _ description: String) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { rect in
            guard let glyph else { return false }
            glyph.draw(at: NSPoint(x: rect.midX - glyph.size.width / 2, y: rect.midY - glyph.size.height / 2),
                       from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }
}

// MARK: - First launch

/// Brings over what Buds Control knows (saved EQs, pairs, shortcuts, options) the first time, and
/// only reads its settings. Amplura's own (the booster) are already here: it keeps the same ID.
enum FirstLaunch {
    private static let budsControl = "io.github.amarsakore.budscontrol"
    private static let done = "copiedFromBudsControl"

    static func copySettings(into defaults: UserDefaults = .standard, from domain: String = budsControl) {
        // Only ever once, even if there was nothing to bring: later on it would change settings by itself.
        guard !defaults.bool(forKey: done) else { return }
        defaults.set(true, forKey: done)
        for (key, value) in UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        where !key.hasPrefix("NSWindow") && !key.hasPrefix("NSStatusItem") && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }
}
