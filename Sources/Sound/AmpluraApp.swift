import AppKit
import Combine
import SwiftUI

/// Buds Control with the Mac's sound: volume, outputs, a booster, and a mixer with each app's volume,
/// effects and output. While the buds are connected it looks and works like Buds Control, whatever
/// the output; without them only the sound part is there.
struct AmpluraApp: App {
    @NSApplicationDelegateAdaptor(AmpluraDelegate.self) private var delegate

    init() {
        Mixer.shared.log = { text in
            DispatchQueue.main.async { AppModel.shared.buds.log?(.info, "sound: \(text)") }
        }
        SoundController.shared.start()
        InputController.shared.start()
        AlertController.shared.start()
        Mixer.shared.start()
        AppModel.shared.start()
    }

    /// Only Settings is a window of SwiftUI's; the icon and its glass panel are the delegate's.
    var body: some Scene {
        Window("\(appName) Settings", id: "settings") {
            AmpluraSettings(model: .shared)
        }
        .windowResizability(.contentSize)
        .windowToolbarStyle(.unified)
        .defaultSize(width: AmpluraSettings.width, height: 620)
        .defaultPosition(.center)
        .closedAtLaunch()
        .commands { CommandGroup(replacing: .appSettings) { SettingsCommand() } }
    }
}

private extension Scene {
    func closedAtLaunch() -> some Scene {
        if #available(macOS 15.0, *) { return defaultLaunchBehavior(.suppressed).restorationBehavior(.disabled) }
        return self
    }
}

/// ⌘, in the app's menu. Only views inside a scene can open windows, so this also keeps the way to
/// open Settings for the panel, which is outside of them.
private struct SettingsCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let _ = (AmpluraDelegate.openWindow = openWindow)
        Button("Settings…") { SettingsWindow.open(with: openWindow) }.keyboardShortcut(",")
    }
}

final class AmpluraDelegate: NSObject, NSApplicationDelegate {
    static var openWindow: OpenWindowAction?
    private static var panel: StatusPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if #unavailable(macOS 15.0) { NSApp.windows.filter { $0.styleMask.contains(.titled) }.forEach { $0.close() } }
        let model = AppModel.shared, sound = SoundController.shared
        Self.panel = StatusPanel(content: AmpluraMenu(buds: model.buds, sound: sound, model: model), menu: contextMenu) {
            model.buds.listPairs()
            Mixer.shared.recheck()
        }
        Mixer.shared.onTogglePanel = { Self.panel?.toggle() }
    }

    func application(_ application: NSApplication, open urls: [URL]) { urls.forEach(SoundLink.open) }

    func applicationWillTerminate(_ notification: Notification) { Mixer.shared.shutdown() }

    /// Without a MenuBarExtra, closing the panel or Settings would count as closing the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening the app again while it runs shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        Self.panel?.show()
        return false
    }

    static func openSettings(_ page: SettingsPages.Page? = nil) {
        panel?.hide()
        if let page { SettingsPages.shared.page = page }
        openWindow.map(SettingsWindow.open)
    }

    static func openSoundSettings() {
        panel?.hide()
        SystemSound.openSettings()
    }

    // A right click on the icon.
    private func contextMenu() -> NSMenu {
        let menu = NSMenu(), configs = Mixer.shared.configs
        for config in configs {
            let item = NSMenuItem(title: config.name, action: #selector(useConfig), keyEquivalent: "")
            item.target = self
            item.representedObject = config.id
            menu.addItem(item)
        }
        if !configs.isEmpty { menu.addItem(.separator()) }
        let login = NSMenuItem(title: "Start at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.state = AppModel.shared.launchAtLogin ? .on : .off
        let items = [NSMenuItem(title: "Settings…", action: #selector(settings), keyEquivalent: ""), login]
        items.forEach { $0.target = self; menu.addItem($0) }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
        return menu
    }

    @objc private func settings() { Self.openSettings() }
    @objc private func useConfig(_ item: NSMenuItem) {
        Mixer.shared.configs.first { $0.id == item.representedObject as? String }.map(Mixer.shared.apply)
    }
    @objc private func toggleLogin() { AppModel.shared.launchAtLogin.toggle() }
}

// MARK: - Panel

struct AmpluraMenu: View {
    @ObservedObject var buds: BudsController
    @ObservedObject var sound: SoundController
    @ObservedObject var model: AppModel
    @ObservedObject var panel = PanelState.shared

    static let width: CGFloat = 256, bigWidth: CGFloat = 660
    /// Half of its 2.5 pt line lies outside this, which makes it exactly as wide as the icon column.
    private static let ring = PanelStyle.iconColumn - 2.5
    static let flow = Animation.spring(response: 0.4, dampingFraction: 0.82)

    /// The buds are here (or just coming), whether or not the sound goes to them.
    private var budsHere: Bool {
        buds.link != .searching || buds.takingBack || sound.current.map(buds.isOutput) ?? false
    }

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
        .animation(Self.flow, value: buds.mode)
        .animation(Self.flow, value: buds.link)
        .animation(Self.flow, value: sound.devices)
        .animation(Self.flow, value: sound.booster)
    }

    private var compact: some View {
        VStack(spacing: 0) {
            SoundCard(sound: sound, buds: buds, headerShowsOutput: !budsHere)
            if budsHere {
                VStack(spacing: 10) {
                    if buds.severalHere { PairSwitch(buds: buds, sound: sound, wide: false) }
                    BudsControls(buds: buds, mainOnly: true)
                }
                    .modifier(SteadyHeight(buds: buds))
                    .padding(.horizontal, PanelStyle.inset)
                    .padding(.vertical, PanelStyle.sectionPadding)
                    .cardSurface()
                    .transition(.opacity)
            }
        }
    }

    private var header: some View {
        HStack(spacing: PanelStyle.iconGap) {
            Group {
                if budsHere {
                    BatteryRing(level: buds.link == .connected ? buds.budsBattery : nil,
                                charging: buds.budsCharging, symbol: buds.symbol, size: Self.ring)
                } else {
                    Following(sound.level) {
                        VolumeRing(level: sound.hasVolume ? $0.heard : 0, symbol: sound.current?.symbol ?? "speaker.slash.fill", size: Self.ring)
                    }
                }
            }
            .frame(width: PanelStyle.iconColumn, height: PanelStyle.iconColumn)
            VStack(alignment: .leading, spacing: 0) {
                Text(budsHere ? buds.title : sound.current?.name ?? "No sound output").font(.popoverHeading).lineLimit(1)
                    .minimumScaleFactor(0.85)
                if budsHere { status(buds.statusLine) } else { Following(sound.level) { _ in status(sound.statusLine) } }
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
        Text(text).font(.popoverBody).foregroundStyle(.secondary).lineLimit(1)
            .minimumScaleFactor(0.85)
            .contentTransition(.opacity)
    }

    private var menu: some View {
        Menu {
            Button("Settings…") { AmpluraDelegate.openSettings() }.keyboardShortcut(",")
            Button("Sound Settings…") { AmpluraDelegate.openSoundSettings() }
            Toggle("Start at Login", isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
            Divider()
            Button("Reconnect \(buds.title)") { buds.reconnect() }
            if buds.pairs.count > 1 {
                Picker("Switch to", selection: Binding(get: { buds.currentPair ?? "" }, set: { buds.use($0) })) {
                    ForEach(buds.pairs) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.menu)
            }
            Divider()
            Button("Version \(UpdateChecker.currentVersion)") {}.disabled(true)
            Button("Quit \(appName)") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            EllipsisIcon()
        }
        .ellipsisMenu()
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
            .frame(width: PanelStyle.roundButton, height: PanelStyle.roundButton)
            .headerButtonSurface()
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

/// The battery ring's twin for other outputs: it fills with the volume.
private struct VolumeRing: View {
    let level: Double
    let symbol: String
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: level)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(level > 0 ? 1 : 0)
            Image(systemName: symbol).font(.system(size: size * 0.38, weight: .medium))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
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

    private func update() {
        let sound = SoundController.shared, buds = AppModel.shared.buds
        let new: NSImage
        if sound.current.map(buds.isOutput) ?? false {
            let battery = MenuBarBattery(rawValue: UserDefaults.standard.string(forKey: "menuBarBattery") ?? "") ?? .off
            new = MenuBarIcon.image(level: buds.budsBattery, connected: buds.link == .connected, symbol: buds.symbol,
                                    text: battery.text(left: buds.left, right: buds.right, single: buds.single))
        } else {
            new = sound.muted || sound.hasVolume && sound.volume == 0 ? SpeakerIcon.muted : SpeakerIcon.on
        }
        if new !== image { image = new }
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
        guard !defaults.bool(forKey: done) else { return }
        defaults.set(true, forKey: done)
        for (key, value) in UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        where !key.hasPrefix("NSWindow") && !key.hasPrefix("NSStatusItem") && key != "autoCheckUpdates" && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }
}
