import SwiftUI

/// One control of the buds in the big panel. All are as high as a row.
enum BudsCell: Hashable, Identifiable {
    case modes, levels, presets, lowLatency, setting(BudsSwitch), find, gestures, release, settings
    var id: Self { self }
}

/// Where each control goes, for any mix of features: two columns of the same length on the same
/// lines. When there's one too few, a way to the settings takes the last place, so no model leaves
/// a hole.
struct BudsGrid: Equatable {
    var left: [BudsCell] = [], right: [BudsCell] = []

    /// `rest` is everything that's a plain row; there's always at least one.
    init(noise: Bool, levels: Bool, equalizer: Bool, rest: [BudsCell]) {
        if noise { left.append(.modes) }
        if equalizer { right.append(.presets) }
        if noise, levels { if equalizer { left.append(.levels) } else { right.append(.levels) } }
        var rest = rest
        if (left.count + right.count + rest.count) % 2 == 1 { rest.append(.settings) }
        let half = (left.count + right.count + rest.count) / 2, more = min(rest.count, max(0, half - left.count))
        left += rest.prefix(more)
        right += rest.dropFirst(more)
    }

    init(_ buds: BudsController) {
        var rest: [BudsCell] = buds.supports(.lowLatency) ? [.lowLatency] : []
        rest += [BudsSwitch.spatialAudio, .bassBoost, .vocalEnhance, .smartVolume, .wearDetection]
            .filter { buds.switches[$0] != nil }.map(BudsCell.setting)
        if buds.supports(.findBuds) { rest.append(.find) }
        if buds.supports(.gestures) { rest.append(.gestures) }
        self.init(noise: buds.supports(.noiseControl), levels: !buds.availableLevels.isEmpty,
                  equalizer: buds.supports(.equalizer) && !buds.eqChoices.isEmpty, rest: rest + [.release])
    }
}

extension BudsController {
    var pairsHere: [Pair] { pairs.filter(\.isHere) }
    /// More than one pair is connected, so it has to be said which one the controls are for.
    var severalHere: Bool { pairsHere.count > 1 }
}

/// The pairs that are connected, side by side with how full they are and which one plays. What's under
/// it is for the one that's picked; that follows the sound by itself.
struct PairSwitch: View {
    @ObservedObject var buds: BudsController
    @ObservedObject var sound: SoundController
    @ObservedObject var mixer = Mixer.shared
    /// All on one line, or the level under the name.
    let wide: Bool

    private struct Tab: Hashable, Identifiable { let id: String }

    var body: some View {
        let here = buds.pairsHere
        if here.count <= (wide ? 3 : 2) {
            LiquidSegmented(items: here.map { Tab(id: $0.id) }, selection: buds.currentPair.map(Tab.init), height: wide ? 22 : 30,
                            onSelect: { buds.use($0.id) }) { tab, selected in
                if let pair = here.first(where: { $0.id == tab.id }) { label(pair, selected) }
            }
            .help("Which ones the controls below are for")
        } else {
            MenuPill(title: buds.title, symbol: buds.symbol, fills: true) {
                ForEach(here) { pair in
                    MenuCheck([pair.title, detail(pair)].joined(separator: " · "), on: pair.id == buds.currentPair) { buds.use(pair.id) }
                }
            }
            .help("Which ones the controls below are for")
        }
    }

    private func label(_ pair: BudsController.Pair, _ selected: Bool) -> some View {
        let parts = wide ? AnyLayout(HStackLayout(spacing: 7)) : AnyLayout(VStackLayout(spacing: 0))
        return parts {
            Text(pair.title).font(.popoverSelected).foregroundStyle(selected ? Color.primary : Color.quiet)
            Text(detail(pair)).font(.popoverBody.monospacedDigit()).foregroundStyle(.secondary).layoutPriority(1)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ pair: BudsController.Pair) -> String {
        let level = pair.id == buds.currentPair && buds.link == .connected ? buds.budsBattery : pair.battery
        let parts = [level.map { "\($0)%" }, plays(pair) ? "Playing" : nil].compactMap { $0 }
        return parts.isEmpty ? "Connected" : parts.joined(separator: " · ")
    }

    private func plays(_ pair: BudsController.Pair) -> Bool {
        let outputs = mixer.currentGroup.map(mixer.connected) ?? sound.current.map { [$0] } ?? []
        return outputs.contains { $0.isBluetooth && $0.uid.uppercased().contains(pair.id.uppercased().replacingOccurrences(of: ":", with: "-")) }
    }
}

/// Going to another pair takes a moment. Until that one has answered, the controls keep the height
/// they had, so the panel doesn't fold up and out again.
struct SteadyHeight: ViewModifier {
    private final class Height: ObservableObject {
        @Published var held: CGFloat?
        var last: CGFloat = 0
        private var end: DispatchWorkItem?

        func hold() {
            held = last
            letGo(after: 5)
        }

        func letGo(after delay: TimeInterval) {
            guard held != nil else { return }
            end?.cancel()
            let work = DispatchWorkItem { [weak self] in withAnimation(AmpluraMenu.flow) { self?.held = nil } }
            end = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    @ObservedObject var buds: BudsController
    @StateObject private var height = Height()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if buds.link == .connected { height.last = $0 } }
            .frame(minHeight: height.held, alignment: .top)
            .onChange(of: buds.currentPair) { before, _ in if before != nil, buds.severalHere { height.hold() } }
            .onChange(of: buds.link) { _, link in if link == .connected { height.letGo(after: 0.5) } }
    }
}

/// Everything the buds can do, in the big panel.
struct BudsSection: View {
    @ObservedObject var buds: BudsController
    @ObservedObject var sound: SoundController
    @StateObject private var equalizer = EQEditState()

    var body: some View {
        VStack(spacing: 4) {
            if buds.severalHere, !equalizer.editing { PairSwitch(buds: buds, sound: sound, wide: true).frame(height: 32) }
            if buds.link != .connected {
                title { EmptyView() }
                BudsControls(buds: buds, mainOnly: true).frame(minHeight: 32)
            } else if equalizer.editing {
                BudsEqualizer(buds: buds, edit: equalizer).environment(\.cardsAreRows, true)
            } else {
                let grid = BudsGrid(buds)
                heading(grid)
                HStack(alignment: .top, spacing: 2 * PanelStyle.inset) {
                    column(grid.left)
                    column(grid.right)
                }
            }
        }
        .modifier(SteadyHeight(buds: buds))
        .padding(.horizontal, PanelStyle.inset)
        .padding(.vertical, PanelStyle.sectionPadding)
        .cardSurface()
        .animation(AmpluraMenu.flow, value: equalizer.editing)
        .animation(AmpluraMenu.flow, value: buds.link)
        .animation(.spring(response: 0.42, dampingFraction: 0.74), value: buds.mode)
        .onChange(of: buds.link) { _, link in if link != .connected { equalizer.editing = false } }
    }

    private func column(_ cells: [BudsCell]) -> some View {
        VStack(spacing: 4) { ForEach(cells) { cell($0) } }.frame(maxWidth: .infinity)
    }

    // MARK: The line above

    @ViewBuilder private func heading(_ grid: BudsGrid) -> some View {
        if grid.right.contains(.presets) {
            HStack(spacing: 2 * PanelStyle.inset) {
                title { batteries }
                line("slider.vertical.3", "Equalizer") {
                    if buds.supports(.customEQ) {
                        CardIconButton(symbol: "pencil", help: "Edit presets") { equalizer.start(buds) }
                    }
                }
            }
        } else {
            title { batteries }
        }
    }

    private func title(@ViewBuilder _ end: () -> some View) -> some View {
        line(buds.symbol, buds.isHeadphones ? "Headphones" : "Earbuds", end: end)
    }

    private func line(_ symbol: String, _ title: String, @ViewBuilder end: () -> some View) -> some View {
        HStack(spacing: PanelStyle.iconGap) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: PanelStyle.iconColumn).accessibilityHidden(true)
            Text(title).font(.popoverHeading)
            Spacer(minLength: 8)
            end()
        }
        .frame(height: PanelStyle.roundButton)
    }

    private var batteries: some View {
        HStack(spacing: 14) {
            if buds.left != nil || buds.right != nil {
                BatteryLabel(symbol: "airpod.left", battery: buds.left)
                BatteryLabel(caseOf: buds)
                BatteryLabel(symbol: "airpod.right", battery: buds.right)
            } else {
                if buds.single != nil { BatteryLabel(symbol: buds.isHeadphones ? "headphones" : "earbuds", battery: buds.single) }
                else { Text("No battery level").font(.popoverBody).foregroundStyle(.secondary) }
                BatteryLabel(caseOf: buds)
            }
        }
        .fixedSize()
        .padding(.trailing, 4)
    }

    // MARK: Cells

    private func cell(_ cell: BudsCell) -> some View {
        Group {
            switch cell {
            case .modes: NoiseModePicker(buds: buds, height: 22)
            case .levels: NoiseLevelPicker(buds: buds)
            case .presets: presets
            case .lowLatency:
                toggle("Low latency", "For games and video", "gamecontroller", on: buds.gameMode ?? false) { buds.setGameMode($0) }
            case .setting(let setting):
                toggle(setting.title, setting.short(headphones: buds.isHeadphones), setting.symbol, on: buds.switches[setting] ?? false) { buds.setSwitch(setting, $0) }
            case .find:
                button("Find \(buds.isHeadphones ? "headphones" : "earbuds")", buds.findingBuds ? "Playing a sound…" : "Plays a loud sound",
                       "dot.radiowaves.left.and.right", buds.findingBuds ? "Stop" : "Play", red: buds.findingBuds) { buds.findBuds(!buds.findingBuds) }
                    .help(buds.isHeadphones ? "It's loud: take them off first" : "It's loud: take them out of your ears first")
            case .gestures:
                let paused = buds.gesturesPaused
                button("Gestures", paused ? "Off until you resume" : "Taps and holds", paused ? "hand.raised.slash" : "hand.tap", paused ? "Resume" : "Stop") {
                    paused ? buds.resumeGestures() : buds.pauseGestures()
                }
            case .release:
                button("Release to phone", buds.otherHostName ?? "Hand them to your phone", "iphone.and.arrow.forward", "Release") { buds.releaseToOtherDevice() }
            case .settings:
                button("More settings", "Alerts, shortcuts and more", "gearshape", "Open") { AmpluraDelegate.openSettings(.buds) }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 32)
    }

    /// Side by side when their names fit, or else a menu of the same width.
    @ViewBuilder private var presets: some View {
        if EQPresetRow.namesFitAsButtons(buds.eqChoices.map(\.name), width: 290) {
            EQPresetRow(buds: buds, choices: buds.eqChoices, width: 290) { buds.selectEQ($0) }
        } else {
            MenuPill(title: buds.currentEQ?.name ?? "Choose a preset", fills: true) {
                ForEach(buds.eqChoices) { choice in MenuCheck(choice.name, on: choice == buds.currentEQ) { buds.selectEQ(choice) } }
            }
        }
    }

    private func toggle(_ title: String, _ detail: String, _ symbol: String, on: Bool, set: @escaping (Bool) -> Void) -> some View {
        BoxRow(title: title, subtitle: detail, symbol: symbol) { MiniSwitch(title, on: on, set: set) }
    }

    private func button(_ title: String, _ detail: String, _ symbol: String, _ name: String, red: Bool = false, action: @escaping () -> Void) -> some View {
        BoxRow(title: title, subtitle: detail, symbol: symbol) {
            Button(action: action) { Text(name).font(.popoverLabel).frame(minWidth: 42) }.panelPillButton().tint(red ? .red : nil)
        }
    }
}
