import AppKit
import Combine
import SwiftUI

/// Buds Control with the Mac's sound: volume, outputs and a booster. While the buds are connected it
/// looks and works like Buds Control, whatever the output; without them only the sound part is there.
struct AmpluraApp: App {
    @NSApplicationDelegateAdaptor(AmpluraDelegate.self) private var delegate

    init() {
        SoundController.shared.log = { text in
            DispatchQueue.main.async { AppModel.shared.buds.log?(.info, "booster: \(text)") }
        }
        SoundController.shared.start()
        AppModel.shared.start()
    }

    /// Only Settings is a window of SwiftUI's; the icon and its glass panel are the delegate's.
    var body: some Scene {
        Window("\(appName) Settings", id: "settings") {
            SettingsView(model: .shared)
        }
        .windowResizability(.contentSize)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 560, height: 600)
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
            sound.recheckBoost()
        }
    }

    func applicationWillTerminate(_ notification: Notification) { SoundController.shared.shutdown() }

    /// Without a MenuBarExtra, closing the panel or Settings would count as closing the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening the app again while it runs shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        Self.panel?.show()
        return false
    }

    static func openSettings() {
        panel?.hide()
        openWindow.map(SettingsWindow.open)
    }

    static func openSoundSettings() {
        panel?.hide()
        SystemSound.openSettings()
    }

    // A right click on the icon.
    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        let login = NSMenuItem(title: "Start at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.state = AppModel.shared.launchAtLogin ? .on : .off
        let items = [NSMenuItem(title: "Settings…", action: #selector(settings), keyEquivalent: ""), login]
        items.forEach { $0.target = self; menu.addItem($0) }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
        return menu
    }

    @objc private func settings() { Self.openSettings() }
    @objc private func toggleLogin() { AppModel.shared.launchAtLogin.toggle() }
}

// MARK: - Panel

struct AmpluraMenu: View {
    @ObservedObject var buds: BudsController
    @ObservedObject var sound: SoundController
    @ObservedObject var model: AppModel
    @AppStorage("moreExpanded") private var moreExpanded = false

    /// The buds are here (or just coming), whether or not the sound goes to them.
    private var budsHere: Bool {
        buds.link != .searching || buds.takingBack || sound.current.map(buds.isOutput) ?? false
    }

    var body: some View {
        // Spacing 0: glass shapes only blend when they touch, so nothing nearby picks up the lens.
        GlassEffectContainer(spacing: 0) {
            VStack(spacing: 10) {
                header
                SoundCard(sound: sound, buds: buds)
                if budsHere {
                    BudsControls(buds: buds, expanded: moreExpanded, offersOutput: false)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .padding(12)
        .frame(width: 256)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: budsHere)
    }

    private var header: some View {
        HStack(spacing: 10) {
            if budsHere {
                BatteryRing(level: buds.link == .connected ? buds.budsBattery : nil,
                            charging: buds.budsCharging, symbol: buds.symbol, size: 34)
            } else {
                VolumeRing(level: sound.muted || !sound.hasVolume ? 0 : sound.volume,
                           symbol: sound.current?.symbol ?? "speaker.slash.fill", size: 34)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(budsHere ? buds.title : sound.current?.name ?? "No sound output").font(.popoverHeading).lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(budsHere ? buds.statusLine : sound.statusLine).font(.popoverBody).foregroundStyle(.secondary).lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if buds.link == .connected { MoreToggle(expanded: $moreExpanded) }
                menu
            }
        }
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
                    ForEach(buds.pairs) { Text($0.name).tag($0.id) }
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
        for change in [sound.objectWillChange, buds.objectWillChange] {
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
