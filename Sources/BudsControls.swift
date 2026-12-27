import SwiftUI

/// The ••• button, the same circle as the chevron beside it.
struct EllipsisIcon: View {
    /// There's something new in the menu.
    var dot = false

    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 24, height: 24)
            .controlSurface(Circle())
            // Without this only the three dots take clicks, not the circle around them.
            .contentShape(Circle())
            .overlay(alignment: .topTrailing) {
                if dot { Circle().fill(Color.accentColor).frame(width: 7, height: 7).accessibilityHidden(true) }
            }
    }
}

extension View {
    func ellipsisMenu() -> some View {
        menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize().hoverGlow()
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
            if state.needsBothIn { status = "Put both in first" }
            return budsBattery.map { "\($0)% · \(status)" } ?? status
        case .connecting: return "Connecting…"
        case .searching where takingBack: return "Connecting…"
        case .searching where isComing: return "Connecting…"
        case .searching: return released ? "With \(phoneName)" : "Not connected"
        }
    }

    var phoneName: String { otherHostName ?? "your phone" }
}

/// The buds' part of the small panel: noise modes and battery while they're connected, otherwise a
/// way to get them back.
struct BudsControls: View {
    @ObservedObject var buds: BudsController

    var body: some View {
        VStack(spacing: PanelStyle.gap) {
            if buds.link == .connected {
                // Only what this model has: no noise control at all on buds without ANC.
                if buds.supports(.noiseControl) {
                    NoiseModePicker(buds: buds)
                    if buds.mode == .anc, !buds.availableLevels.isEmpty {
                        NoiseLevelPicker(buds: buds).transition(.blurReplace)
                    }
                }
                BudsBatteries(buds: buds)
            } else {
                disconnected
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.74), value: buds.mode)
        .animation(.snappy(duration: 0.22), value: buds.link)
        .animation(.snappy(duration: 0.22), value: buds.released)
    }

    // MARK: Disconnected

    /// After Release to phone it says where the buds are and offers to bring them back.
    private var disconnected: some View {
        HStack(spacing: PanelStyle.iconGap) {
            Group {
                if connecting { ProgressView().controlSize(.small) } else { Image(systemName: buds.symbol).font(.system(size: 12, weight: .semibold)) }
            }
            .foregroundStyle(.secondary)
            .frame(width: PanelStyle.iconColumn)
            Text(connecting ? "Connecting…" : buds.released ? "\(buds.noun.capitalized) are with \(buds.phoneName)" : "Not connected to this Mac")
                .font(.panelBody)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if !connecting {
                Button(buds.released ? "Use on this Mac" : "Retry") {
                    buds.released ? buds.useOnThisMac() : buds.reconnect()
                }
                .font(.panelBody)
                .panelPillButton()
            }
        }
        .frame(height: PanelStyle.button)
    }

    private var connecting: Bool { buds.isComing || buds.link == .connecting || buds.takingBack }
}

/// How full the buds are, in both panels: cells of one size, as wide together as the selectors above
/// them. The buds report the case only while its lid is open; after that its last level shows dimmed,
/// and with no reading at all it's left out. Headphones give one level, and so do some earbuds;
/// others give none.
struct BudsBatteries: View {
    @ObservedObject var buds: BudsController

    var body: some View {
        HStack(spacing: PanelStyle.gap) {
            if buds.left != nil || buds.right != nil || (buds.single == nil && !buds.isBasic && !buds.isHeadphones) {
                BatteryLabel(.left, of: buds).batteryCell()
                caseLabel?.batteryCell().transition(.opacity)
                BatteryLabel(.right, of: buds).batteryCell()
            } else {
                Group {
                    if buds.single == nil {
                        Text("No battery level").font(.panelBody).foregroundStyle(.secondary)
                    } else {
                        BatteryLabel(symbol: buds.isHeadphones ? "headphones" : "earbuds", battery: buds.single)
                    }
                }
                .batteryCell()
                caseLabel?.batteryCell()
            }
        }
        .animation(.easeOut(duration: 0.2), value: caseLabel == nil)
    }

    private var caseLabel: BatteryLabel? { BatteryLabel(caseOf: buds) }
}

private extension View {
    func batteryCell() -> some View {
        frame(maxWidth: .infinity).frame(height: PanelStyle.button)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
    }
}

// MARK: - Modes and levels — lens-style segmented controls (see LiquidSegmented)

struct NoiseModePicker: View {
    @ObservedObject var buds: BudsController

    var body: some View {
        LiquidSegmented(items: buds.availableModes, selection: buds.mode,
                        onSelect: { buds.setMode($0) }) { mode, selected in
            HStack(spacing: 5) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .symbolEffect(.bounce, value: selected)
                if selected {
                    Text(mode.shortTitle)
                        .font(.panelBody)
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
        LiquidSegmented(items: buds.availableLevels, selection: buds.mode == .anc ? buds.level : nil,
                        onSelect: { buds.setMode(.anc, level: $0) }, label: { level, selected in
            Text(level.title)
                .font(.panelBody)
                .foregroundStyle(selected ? Color.primary : Color.quiet)
                .lineLimit(1)
                .minimumScaleFactor(0.8)  // five levels (with Adaptive) are a tight fit
        }, fitToLabels: true)
    }
}

struct BatteryLabel: View {
    let symbol: String
    let battery: BudsState.Battery?
    /// Set when `battery` is a remembered reading rather than a live one.
    var lastSeen: Date? = nil
    /// In the case, where the bud is off and `battery` is from before.
    var isInCase = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.secondary)
            if battery?.charging == true {
                Image(systemName: "bolt.fill").font(.system(size: 8)).foregroundStyle(.green)
            }
            Text(isInCase ? "In case" : battery.map { "\($0.level)%" } ?? "—")
                .font(.panelBody.monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .help(help)
    }

    private var help: String {
        if isInCase { return battery.map { "In the case. It had \($0.level)% before." } ?? "In the case" }
        return lastSeen.map { Self.lastSeenHelp($0) } ?? ""
    }

    private var color: Color {
        if lastSeen != nil || isInCase { return .secondary }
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
    /// One bud's level, which is live in the case too while it says it's charging.
    init(_ side: EarSide, of buds: BudsController) {
        let battery = side == .left ? buds.left : buds.right
        self.init(symbol: IconSet.picked.bud(side, name: buds.modelName), battery: battery,
                  isInCase: buds.sideInCase == side && battery?.charging != true)
    }

    /// The case's level, or the last one it had while it's closed.
    init?(caseOf buds: BudsController) {
        let symbol = IconSet.picked.chargingCase(name: buds.modelName)
        if let live = buds.caseBattery {
            self.init(symbol: symbol, battery: live)
        } else if let last = buds.lastCase {
            self.init(symbol: symbol, battery: .init(level: last.level, charging: false), lastSeen: last.date)
        } else { return nil }
    }
}
