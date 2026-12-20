import SwiftUI

struct MenuView: View {
    @ObservedObject var buds: BudsController
    @ObservedObject var updates: UpdateChecker
    @Environment(\.openWindow) private var openWindow
    @AppStorage("moreExpanded") private var moreExpanded = false

    var body: some View {
        // Spacing 0: glass shapes only blend when they touch, so nothing nearby picks up the lens.
        GlassEffectContainer(spacing: 0) {
            VStack(spacing: 10) {
                header
                BudsControls(buds: buds, expanded: moreExpanded)
            }
        }
        .padding(12)
        .frame(width: 256)
        .onAppear { buds.listPairs() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            BatteryRing(level: buds.link == .connected ? buds.budsBattery : nil,
                        charging: buds.budsCharging,
                        symbol: buds.symbol,
                        size: 34)
            VStack(alignment: .leading, spacing: 0) {
                Text(buds.title).font(.popoverHeading).lineLimit(1)
                    .minimumScaleFactor(0.85)  // long custom Bluetooth names
                Text(buds.statusLine).font(.popoverBody).foregroundStyle(.secondary).lineLimit(1)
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
            Button("Settings…") { SettingsWindow.open(with: openWindow) }.keyboardShortcut(",")
            Button("Reconnect") { buds.reconnect() }
            if buds.pairs.count > 1 {
                Picker("Switch to", selection: Binding(get: { buds.currentPair ?? "" }, set: { buds.use($0) })) {
                    ForEach(buds.pairs) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.menu)
            }
            Divider()
            if let update = updates.available {
                Button("Update available: \(update.version)…") { updates.promptAndInstall() }
            } else {
                Button(updates.checking ? "Checking for updates…" : "Check for updates") { updates.check() }
                    .disabled(updates.checking)
            }
            Button("Version \(UpdateChecker.currentVersion)") {}.disabled(true)
            Divider()
            Button("Quit \(appName)") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            EllipsisIcon()
        }
        .ellipsisMenu()
    }
}

/// The ••• button, the same circle as the chevron beside it.
struct EllipsisIcon: View {
    var body: some View {
        Image(systemName: "ellipsis")
            #if AMPLURA
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            #else
            .font(.system(size: 11, weight: .semibold))
            #endif
            .frame(width: 24, height: 24)
            .headerButtonSurface()
            // Without this only the three dots take clicks, not the circle around them.
            .contentShape(Circle())
    }
}

extension View {
    func ellipsisMenu() -> some View {
        menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize().hoverGlow()
    }
}

/// Round chevron beside the ••• button, the same size, that folds the More panel open and shut.
struct MoreToggle: View {
    @Binding var expanded: Bool

    var body: some View {
        Button {
            expanded.toggle()
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .rotationEffect(.degrees(expanded ? 180 : 0))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .headerButtonSurface()
                .contentShape(Circle())
        }
        .buttonStyle(GlowButtonStyle())
        .help(expanded ? "Fewer controls" : "Equalizer, gestures, Release to phone and more")
        .accessibilityLabel(expanded ? "Show fewer controls" : "Show more controls")
    }
}

extension BudsController {
    /// The line under the buds' name.
    var statusLine: String {
        switch link {
        case .connected:
            // Short form ("ANC · Max"): the header shares its row with two buttons, and
            // "Noise Cancellation" doesn't fit there.
            var status = state.mode?.shortTitle ?? "Connected"
            if state.mode == .anc, let level = state.level { status += " · \(level.title)" }
            #if AMPLURA
            if state.needsBothIn { status = "Put both in first" }
            #endif
            return budsBattery.map { "\($0)% · \(status)" } ?? status
        case .connecting: return "Connecting…"
        case .searching where takingBack: return "Connecting…"
        #if AMPLURA
        case .searching where isComing: return "Connecting…"
        #endif
        case .searching: return released ? "With \(phoneName)" : "Not connected"
        }
    }

    var phoneName: String { otherHostName ?? "your phone" }
}

/// Everything for the buds under the header: noise modes, battery and the More panel while they're
/// connected, otherwise a way to get them back.
struct BudsControls: View {
    @ObservedObject var buds: BudsController
    var expanded = false
    /// Without More and the row that sends the Mac's sound to the buds: Amplura has both elsewhere.
    var mainOnly = false

    var body: some View {
        VStack(spacing: 10) {
            if buds.link == .connected {
                // Only what this model has: no noise control at all on buds without ANC.
                if buds.supports(.noiseControl) {
                    NoiseModePicker(buds: buds)
                    if buds.mode == .anc, !buds.availableLevels.isEmpty {
                        NoiseLevelPicker(buds: buds).transition(.blurReplace)
                    }
                }
                // Own stack with no spacing: the gap above the panel is part of the panel, so a
                // folded panel leaves no extra space under the battery row.
                VStack(spacing: 0) {
                    batteries
                    if !mainOnly {
                        SoundOutputCard(buds: buds)
                        Collapsible(expanded: expanded) {
                            MoreControls(buds: buds).padding(.top, 10)
                        }
                    }
                }
            } else {
                disconnected
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.74), value: buds.mode)
        .animation(.snappy(duration: 0.22), value: buds.link)
        .animation(.snappy(duration: 0.22), value: buds.released)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: expanded)
    }

    // MARK: Battery — one compact line

    /// In Buds Control the left bud's % starts where the card titles start and the right bud ends
    /// where the card buttons end, with the case in the middle; Amplura spreads them evenly. The buds
    /// report the case only while its lid is open; after that its last level shows dimmed, and with no reading
    /// at all the case is left out.
    /// Headphones give one level, and so do some earbuds; others give none at all.
    private var batteries: some View {
        HStack(spacing: 0) {
            if buds.left != nil || buds.right != nil || (buds.single == nil && !buds.isBasic && !buds.isHeadphones) {
                BatteryLabel(symbol: "airpod.left", battery: buds.left)
                    .frame(maxWidth: .infinity, alignment: PanelStyle.batteryEdges.left)
                if let caseLabel {
                    caseLabel
                        .frame(maxWidth: .infinity, alignment: .center)
                        .transition(.opacity)
                }
                BatteryLabel(symbol: "airpod.right", battery: buds.right)
                    .frame(maxWidth: .infinity, alignment: PanelStyle.batteryEdges.right)
            } else {
                let icon = buds.isHeadphones ? "headphones" : "earbuds"
                if buds.single == nil {
                    #if AMPLURA
                    Text("No battery level")
                        .font(.popoverBody)
                        .foregroundStyle(.secondary)
                        .padding(.leading, PanelStyle.iconColumn + PanelStyle.iconGap)
                    #else
                    Text("No battery level from these \(buds.isHeadphones ? "headphones" : "earbuds")")
                        .font(.popoverBody)
                        .foregroundStyle(.secondary)
                    #endif
                    Spacer(minLength: 8)
                    caseLabel
                } else if let caseLabel {
                    BatteryLabel(symbol: icon, battery: buds.single)
                        .frame(maxWidth: .infinity, alignment: PanelStyle.batteryEdges.left)
                    caseLabel
                        .frame(maxWidth: .infinity, alignment: PanelStyle.batteryEdges.right)
                } else {
                    // Alone on the row, so it says what it is and fills the row from edge to edge.
                    BatteryLabel(symbol: icon, battery: buds.single, title: "Battery")
                }
            }
        }
        .padding(.horizontal, PanelStyle.batteryInset)
        .animation(.easeOut(duration: 0.2), value: caseLabel == nil)
    }

    private var caseLabel: BatteryLabel? { BatteryLabel(caseOf: buds) }

    // MARK: Disconnected

    /// Same row as before; after Release to phone it says where the buds are and offers to bring them back.
    private var disconnected: some View {
        HStack(spacing: PanelStyle.iconGap) {
            #if AMPLURA
            Group {
                if connecting { ProgressView().controlSize(.small) } else { Image(systemName: buds.symbol).font(.system(size: 12, weight: .semibold)) }
            }
            .foregroundStyle(.secondary)
            .frame(width: PanelStyle.iconColumn)
            #else
            if connecting { ProgressView().controlSize(.small) }
            #endif
            Text(connecting ? "Connecting…" : buds.released ? "\(buds.noun.capitalized) are with \(buds.phoneName)"
                 : buds.isHeadphones ? "Not connected to this Mac" : "Buds not connected to this Mac")
                .font(.popoverBody)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if !connecting {
                Button(buds.released ? "Use on this Mac" : "Retry") {
                    buds.released ? buds.useOnThisMac() : buds.reconnect()
                }
                .font(.popoverLabel)
                .panelPillButton()
            }
        }
        #if !AMPLURA
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .roundedRectGlass(cornerRadius: 14)
        #endif
    }

    private var connecting: Bool {
        #if AMPLURA
        if buds.isComing { return true }
        #endif
        return buds.link == .connecting || buds.takingBack
    }
}

// MARK: - Modes and levels — lens-style segmented controls (see LiquidSegmented)

struct NoiseModePicker: View {
    @ObservedObject var buds: BudsController
    var height: CGFloat = 30

    var body: some View {
        LiquidSegmented(items: buds.availableModes, selection: buds.mode, height: height,
                        onSelect: { buds.setMode($0) }) { mode, selected in
            HStack(spacing: 5) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .symbolEffect(.bounce, value: selected)
                if selected {
                    Text(mode.shortTitle)
                        .font(.popoverSelected)
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .foregroundStyle(selected ? Color.primary : Color.quiet)
            .help(mode.title)
            .accessibilityLabel(mode.title)
        } widthFor: { _, selected in selected ? nil : 40 }
    }
}

/// Amplura's big panel shows the levels in every mode, and picking one switches to ANC.
struct NoiseLevelPicker: View {
    @ObservedObject var buds: BudsController

    var body: some View {
        LiquidSegmented(items: buds.availableLevels, selection: buds.mode == .anc ? buds.level : nil, height: 22,
                        onSelect: { buds.setMode(.anc, level: $0) }, label: { level, selected in
            Text(level.title)
                .font(selected ? .popoverSelected : .popoverLabel)
                .foregroundStyle(selected ? Color.primary : Color.quiet)
                .lineLimit(1)
                .minimumScaleFactor(0.8)  // five levels (with Adaptive) are a tight fit
        }, fitToLabels: true)
    }
}

enum SettingsWindow {
    static func open(with openWindow: OpenWindowAction) {
        openWindow(id: "settings")
        bringToFront()
    }

    private static func bringToFront() {
        let focus = {
            NSApp.activate(ignoringOtherApps: true)
            for window in NSApp.windows where window.title.contains("Settings") || window.identifier?.rawValue.contains("settings") == true {
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            }
        }
        focus()
        DispatchQueue.main.async(execute: focus)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: focus)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: focus)
    }
}

struct BatteryLabel: View {
    let symbol: String
    let battery: BudsState.Battery?
    /// Set when `battery` is a remembered reading rather than a live one.
    var lastSeen: Date? = nil
    /// Written after the icon, with the level at the other end of the row.
    var title: String? = nil

    var body: some View {
        // With a title it's a row like the cards', its icon in their column.
        HStack(spacing: title == nil ? PanelStyle.batteryGap : PanelStyle.iconGap) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: title == nil ? PanelStyle.batteryIcon : PanelStyle.iconColumn)
            if let title {
                Text(title).font(.popoverBody).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            if battery?.charging == true {
                Image(systemName: "bolt.fill").font(.system(size: 8)).foregroundStyle(.green)
            }
            Text(battery.map { "\($0.level)%" } ?? "—")
                .font(.popoverBody.monospacedDigit())
                .foregroundStyle(color)
        }
        .help(lastSeen.map { Self.lastSeenHelp($0) } ?? "")
    }

    private var color: Color {
        if lastSeen != nil { return .secondary }
        return battery.map { $0.level <= 20 && !$0.charging } == true ? .red : .primary
    }

    /// A clock time, not "5 minutes ago": the popover isn't redrawn while nothing changes, so a
    /// relative time would go stale while it's shown.
    static func lastSeenHelp(_ date: Date, now: Date = Date()) -> String {
        let sameDay = Calendar.current.isDate(date, inSameDayAs: now)
        let when = date.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
        return "Last reported: \(when). Open the case to update it."
    }
}

extension BatteryLabel {
    /// The case's level, or the last one it had while it's closed.
    init?(caseOf buds: BudsController) {
        if let live = buds.caseBattery {
            self.init(symbol: "airpods.chargingcase", battery: live)
        } else if let last = buds.lastCase {
            self.init(symbol: "airpods.chargingcase", battery: .init(level: last.level, charging: false), lastSeen: last.date)
        } else { return nil }
    }
}

/// Folds its content open and shut under the toggle, like a disclosure: the height animates
/// between 0 and the content's natural height, clipped at the bottom edge.
private struct Collapsible<Content: View>: View {
    let expanded: Bool
    @ViewBuilder let content: () -> Content
    @StateObject private var size = MeasuredHeight()

    var body: some View {
        content()
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { size.height = $0 }
            .opacity(expanded ? 1 : 0)
            .frame(height: expanded ? size.height : 0, alignment: .top)
            .clipped()
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)
    }
}

private final class MeasuredHeight: ObservableObject {
    @Published var height: CGFloat = 0
}
