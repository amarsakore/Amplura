import AppKit
import SwiftUI

/// The expandable "More" part of the popover: equalizer, low latency, find my earbuds, stopping
/// gestures and Release to phone. Which gesture does what is set in Settings.
struct MoreControls: View {
    @ObservedObject var buds: BudsController
    var spacing: CGFloat = 8
    /// Amplura's big panel has them in two columns.
    struct Part: OptionSet {
        let rawValue: Int
        static let equalizer = Part(rawValue: 1), lowLatency = Part(rawValue: 2), rest = Part(rawValue: 4)
        static let all: Part = [.equalizer, .lowLatency, .rest]
    }
    var part = Part.all
    /// Switches that are otherwise only in Settings, shown in the big panel.
    var switches: [BudsSwitch] = []
    @StateObject private var eqEdit = EQEditState()

    var body: some View {
        VStack(spacing: spacing) {
            if part.contains(.equalizer) { equalizer }
            // While the equalizer is being edited it has the panel to itself.
            if part != .all || !eqEdit.editing {
                if part.contains(.lowLatency) { lowLatency }
                ForEach(switches) { switchRow($0) }
                if part.contains(.rest) {
                    findBuds
                    gestureCard
                    releaseCard
                }
            }
        }
        .onChange(of: buds.link) { _, link in if link != .connected { eqEdit.editing = false } }
    }

    // MARK: Equalizer

    @ViewBuilder private var equalizer: some View {
        if buds.supports(.equalizer) {
            if eqEdit.editing, buds.supports(.customEQ) {
                eqEditor.transition(.opacity)
            } else {
                Card(title: "Equalizer", symbol: "slider.vertical.3",
                     action: buds.supports(.customEQ) ? ("pencil", "Edit presets", startEditing) : nil) {
                    presetRow(buds.eqChoices) { buds.selectEQ($0) }
                }
                .transition(.opacity)
            }
        }
    }

    /// The presets as a row of buttons when their names fit, otherwise a dropdown.
    @ViewBuilder private func presetRow(_ choices: [EQPreset], onSelect: @escaping (EQPreset) -> Void) -> some View {
        let current = buds.currentEQ
        if Self.namesFitAsButtons(choices.map(\.name)) {
            LiquidSegmented(items: choices, selection: current, height: 22, onSelect: onSelect, label: { preset, selected in
                Text(preset.name)
                    .font(selected ? .popoverSelected : .popoverLabel)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)  // last resort if the labels can't all fit
            }, fitToLabels: true)
        } else {
            // Long names ("Pure vocals") or 5+ presets: a row of buttons would cut them off.
            PickerRow(title: "Preset", value: current?.name ?? "Choose",
                      options: choices.map { ($0.name, nil) }) { onSelect(choices[$0]) }
        }
    }

    /// Your own presets: pick one, rename it, add or delete one, and shape its bands.
    private var eqEditor: some View {
        let saved = buds.eqChoices.filter { if case .saved = $0.id { true } else { false } }
        return Card(title: "Equalizer", symbol: "slider.vertical.3", action: ("checkmark", "Done", finishEditing)) {
            if saved.count > 1 {
                presetRow(saved) { choice in
                    commitName()
                    buds.selectEQ(choice)
                }
            }
            HStack(spacing: 6) {
                // A pill like the selectors, the same height as the round buttons beside it.
                TextField("Preset name", text: $eqEdit.name)
                    .textFieldStyle(.plain)
                    .font(.popoverBody)
                    .padding(.horizontal, 10)
                    .frame(height: CardIconButton.size)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                    .onSubmit(commitName)
                CardIconButton(symbol: "plus", help: "New preset from these bands") {
                    commitName()
                    buds.addSavedEQ()
                }
                CardIconButton(symbol: "trash", help: "Delete this preset") { buds.deleteActiveEQ() }
                    .disabled(saved.count < 2)
            }
            if let custom = buds.activeCustomEQ {
                EQBands(eq: custom) { buds.setCustomEQ(gains: $0) }
            }
        }
        .onChange(of: buds.activeSavedEQ.map { buds.savedEQs[$0].name }, initial: true) { _, name in
            eqEdit.name = name ?? ""
        }
    }

    private func startEditing() {
        // Editing works on a custom EQ, so switch to one if a built-in preset is playing.
        if buds.activeSavedEQ == nil {
            if buds.savedEQs.isEmpty {
                if buds.activeCustomEQ == nil, let slot = buds.customEQs.first { buds.setEQ(slot.id) }
            } else {
                buds.loadSavedEQ(0)
            }
        }
        withAnimation(.snappy(duration: 0.25)) { eqEdit.editing = true }
    }

    private func finishEditing() {
        commitName()
        withAnimation(.snappy(duration: 0.25)) { eqEdit.editing = false }
    }

    private func commitName() {
        if let name = buds.renameActiveEQ(eqEdit.name) { eqEdit.name = name }
    }

    /// Buttons when every preset name fits on one row of the popover (Balanced / Vocal / Bass /
    /// Custom does), otherwise a dropdown. Measured at the selected (semibold) weight, with each
    /// button's 8 pt side padding, against the row's 206 pt (256 popover − 24 − 20 card − 6 track).
    /// The answer is kept: the names only change when other buds connect.
    private static var fitCache: (names: [String], fits: Bool)?

    private static func namesFitAsButtons(_ names: [String]) -> Bool {
        if let fitCache, fitCache.names == names { return fitCache.fits }
        let fits: Bool
        if names.count > 4 {
            fits = false
        } else {
            let size = NSFont.preferredFont(forTextStyle: .caption1).pointSize
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            fits = names.reduce(0) { $0 + ($1 as NSString).size(withAttributes: [.font: font]).width + 16 } <= 206
        }
        fitCache = (names, fits)
        return fits
    }

    // MARK: Low latency

    @ViewBuilder private var lowLatency: some View {
        if buds.supports(.lowLatency) { lowLatencyCard }
    }

    private var lowLatencyCard: some View {
        Card {
            Row(title: "Low latency", subtitle: "For games and video", symbol: "gamecontroller") {
                Toggle("Low latency", isOn: Binding(get: { buds.gameMode ?? false }, set: { buds.setGameMode($0) })).rowSwitch()
            }
        }
    }

    private func switchRow(_ setting: BudsSwitch) -> some View {
        Card {
            Row(title: setting.title, subtitle: setting.short, symbol: setting.symbol) {
                Toggle(setting.title, isOn: Binding(get: { buds.switches[setting] ?? false }, set: { buds.setSwitch(setting, $0) })).rowSwitch()
            }
        }
    }

    // MARK: Find my earbuds

    @ViewBuilder private var findBuds: some View {
        if buds.supports(.findBuds) { findBudsCard }
    }

    private var findBudsCard: some View {
        Card {
            Row(title: "Find \(buds.isHeadphones ? "headphones" : "earbuds")",
                subtitle: buds.findingBuds ? "Playing a sound…" : "Plays a loud sound",
                symbol: "dot.radiowaves.left.and.right") {
                RowButton(title: buds.findingBuds ? "Stop" : "Play", tint: buds.findingBuds ? .red : nil) {
                    buds.findBuds(!buds.findingBuds)
                }
                .help(buds.isHeadphones ? "It's loud: take them off first" : "It's loud: take them out of your ears first")
            }
        }
    }

    // MARK: Release to phone

    /// Lets go of the buds so the phone takes over; the popover's main row then offers Use on this Mac.
    private var releaseCard: some View {
        Card {
            Row(title: "Release to phone",
                subtitle: buds.otherHostName ?? "Hand them to your phone",
                symbol: "iphone.and.arrow.forward") {
                RowButton(title: "Release") { buds.releaseToOtherDevice() }
            }
        }
    }

    // MARK: Gestures

    @ViewBuilder private var gestureCard: some View {
        if buds.supports(.gestures) {
            let paused = buds.gesturesPaused
            Card {
                Row(title: "Gestures",
                    subtitle: paused ? "Off until you resume" : "Taps and holds",
                    symbol: paused ? "hand.raised.slash" : "hand.tap") {
                    RowButton(title: paused ? "Resume" : "Stop") {
                        paused ? buds.resumeGestures() : buds.pauseGestures()
                    }
                }
            }
        }
    }
}

// MARK: - Sound output

/// Shown only while the buds are connected but this Mac plays to something else: sends the sound to them.
struct SoundOutputCard: View {
    @ObservedObject var buds: BudsController
    @ObservedObject private var output = SoundOutput.shared

    var body: some View {
        if let current = output.current, let id = BudsAudio.outputDevice(forAddress: buds.address), id != current.id {
            Card {
                Row(title: "Sound output", subtitle: current.name, symbol: "speaker.wave.2") {
                    RowButton(title: "Switch") { BudsAudio.setDefaultOutput(id) }
                        .help("Play this Mac's sound on \(buds.title)")
                }
            }
            .padding(.top, 10)
        }
    }
}

// MARK: - Building blocks

/// A softly filled rounded panel, matching the segmented controls' track.
struct Card<Content: View>: View {
    var title: String? = nil
    var symbol: String? = nil
    /// A small round icon button at the top right, such as Edit (pencil).
    var action: (symbol: String, help: String, run: () -> Void)? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.cardsAreRows) private var isRow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                // Same icon column and title style as a Row, so every card's title starts in one place.
                HStack(spacing: PanelStyle.iconGap) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: PanelStyle.iconColumn)
                    }
                    Text(title).font(.popoverHeading)
                    if let action {
                        Spacer(minLength: 4)
                        CardIconButton(symbol: action.symbol, help: action.help,
                                       tint: action.symbol == "checkmark" ? .accentColor : nil, action: action.run)
                    }
                }
            }
            content()
        }
        .padding(.vertical, isRow ? 0 : PanelStyle.sectionPadding)
        .padding(.horizontal, isRow ? 0 : PanelStyle.inset)
        .frame(maxWidth: .infinity, minHeight: isRow ? 32 : nil, alignment: .leading)
        .modifier(CardBack(hidden: isRow))
    }
}

private extension View {
    func rowSwitch() -> some View {
        #if AMPLURA
        panelSwitch()
        #else
        toggleStyle(.switch).controlSize(.mini).labelsHidden()
        #endif
    }
}

private struct CardBack: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View { if hidden { content } else { content.cardSurface() } }
}

/// Cards that stand in a section of Amplura's big panel are plain rows of it.
private struct CardsAreRows: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var cardsAreRows: Bool {
        get { self[CardsAreRows.self] }
        set { self[CardsAreRows.self] = newValue }
    }
}

private struct Row<Accessory: View>: View {
    let title: String
    let subtitle: String
    let symbol: String
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(spacing: PanelStyle.iconGap) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: PanelStyle.iconColumn)
            VStack(alignment: .leading, spacing: 0) {
                #if AMPLURA
                Text(title).font(.popoverBody)
                #else
                Text(title).font(.popoverHeading)
                #endif
                // One line, so every card is the same height.
                Text(subtitle).font(.popoverBody).foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            accessory()
        }
    }
}

/// The glass button at the end of a row. One width for all, so Play, Stop and Release line up.
private struct RowButton: View {
    let title: String
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.popoverLabel).frame(minWidth: 42)
        }
        .panelPillButton()
        .tint(tint)
    }
}

/// A label with a compact menu on the right, in the popover's capsule style.
private struct PickerRow: View {
    let title: String
    let value: String
    let options: [(title: String, symbol: String?)]
    let onSelect: (Int) -> Void

    var body: some View {
        HStack {
            Text(title).font(.popoverBody)
            Spacer(minLength: 4)
            Menu {
                ForEach(options.indices, id: \.self) { index in
                    Button {
                        onSelect(index)
                    } label: {
                        if let symbol = options[index].symbol {
                            Label(options[index].title, systemImage: symbol)
                        } else {
                            Text(options[index].title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(value).font(.popoverLabel)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .bold))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
        }
    }
}

// MARK: - Custom EQ bands

/// Vertical band sliders for the active custom EQ; the new curve is sent when a drag ends.
private struct EQBands: View {
    let eq: CustomEQ
    let onCommit: ([Int]) -> Void
    @StateObject private var draft = EQDraft()

    var body: some View {
        let gains = draft.gains.count == eq.bands.count ? draft.gains : eq.bands.map(\.gain)
        // Eight or ten bands are a tight fit: smaller text, all of it the same size.
        let isTight = eq.bands.count > 7
        let font: Font = isTight ? .system(size: 8) : .popoverBody
        HStack(spacing: isTight ? 0 : 4) {
            ForEach(eq.bands.indices, id: \.self) { i in
                VStack(spacing: 3) {
                    Text(gains[i] > 0 ? "+\(gains[i])" : "\(gains[i])")
                        .font(font.weight(.medium).monospacedDigit())
                        .foregroundStyle(gains[i] == 0 ? .secondary : .primary)
                        .fixedSize()
                    BandSlider(value: gains[i], range: eq.minGain...eq.maxGain) { value in
                        if draft.gains.count != eq.bands.count { draft.gains = eq.bands.map(\.gain) }
                        draft.gains[i] = value
                    } onEnd: {
                        onCommit(draft.gains)
                    }
                    .frame(height: 64)
                    .accessibilityElement()
                    .accessibilityLabel(eq.bands[i].hz == 0 ? "Bass" : "\(Self.label(eq.bands[i].hz)) hertz")
                    .accessibilityValue("\(gains[i]) decibels")
                    .accessibilityAdjustableAction { direction in
                        var new = gains
                        new[i] = min(max(new[i] + (direction == .increment ? 1 : -1), eq.minGain), eq.maxGain)
                        draft.gains = new
                        onCommit(new)
                    }
                    Text(Self.label(eq.bands[i].hz))
                        .font(font)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onChange(of: eq) { _, new in draft.gains = new.bands.map(\.gain) }
    }

    /// "400", "2.5k", "16k". A band without a frequency is the buds' own bass control.
    static func label(_ hz: Int) -> String {
        if hz == 0 { return "Bass" }
        if hz < 1000 { return "\(hz)" }
        let tenths = (hz + 50) / 100
        return tenths % 10 == 0 || hz >= 10_000 ? "\(hz / 1000)k" : "\(tenths / 10).\(tenths % 10)k"
    }
}

private final class EQEditState: ObservableObject {
    @Published var editing = false
    @Published var name = ""
}

private final class EQDraft: ObservableObject {
    @Published var gains: [Int] = []
}

private struct BandSlider: View {
    let value: Int
    let range: ClosedRange<Int>
    let onChange: (Int) -> Void
    let onEnd: () -> Void

    var body: some View {
        GeometryReader { geo in
            // The knob stays inside, so at either end it doesn't cover the number or the label.
            let knob: CGFloat = 12, h = geo.size.height - knob, span = CGFloat(range.upperBound - range.lowerBound)
            let y = { (v: Int) in knob / 2 + h * CGFloat(range.upperBound - v) / span }
            ZStack(alignment: .top) {
                Capsule().fill(Color.primary.opacity(0.1)).frame(width: 4)
                // Fill from 0 dB to the current gain.
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 4, height: abs(y(value) - y(0)))
                    .offset(y: min(y(value), y(0)))
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .frame(width: knob, height: knob)
                    .offset(y: y(value) - knob / 2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let fraction = min(max((drag.location.y - knob / 2) / h, 0), 1)
                        let new = range.upperBound - Int((fraction * span).rounded())
                        if new != value { onChange(new) }
                    }
                    .onEnded { _ in onEnd() }
            )
        }
        .animation(.snappy(duration: 0.12), value: value)
    }
}
