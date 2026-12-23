import AppKit
import SwiftUI

/// Your own presets: pick one, rename it, add or delete one, and shape its bands. It takes the place
/// of the buds' other controls while it's open.
struct BudsEqualizer: View {
    @ObservedObject var buds: BudsController
    @ObservedObject var edit: EQEditState

    var body: some View {
        let saved = buds.eqChoices.filter { if case .saved = $0.id { true } else { false } }
        VStack(spacing: PanelStyle.gap) {
            SectionLine(symbol: "slider.vertical.3", title: "Equalizer") {
                CardIconButton(symbol: "checkmark", help: "Done", tint: .accentColor) { edit.finish(buds) }
            }
            if saved.count > 1 {
                EQPresetRow(buds: buds, choices: saved, width: 600) { choice in
                    edit.commitName(buds)
                    buds.selectEQ(choice)
                }
            }
            HStack(spacing: PanelStyle.gap) {
                // A pill like the selectors, the same height as the round buttons beside it.
                TextField("Preset name", text: $edit.name)
                    .textFieldStyle(.plain)
                    .font(.panelBody)
                    .padding(.horizontal, 10)
                    .frame(height: PanelStyle.button)
                    .controlSurface(Capsule())
                    .onSubmit { edit.commitName(buds) }
                    .onExitCommand { edit.cancel(buds) }
                CardIconButton(symbol: "plus", help: "New preset from these bands") {
                    edit.commitName(buds)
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
            edit.name = name ?? ""
        }
    }
}

/// The presets side by side when their names fit, otherwise a menu of the same width.
struct EQPresetRow: View {
    @ObservedObject var buds: BudsController
    let choices: [EQPreset]
    /// Room for the names.
    let width: CGFloat
    let onSelect: (EQPreset) -> Void

    var body: some View {
        let current = buds.currentEQ
        if Self.namesFit(choices.map(\.name), width: width) {
            LiquidSegmented(items: choices, selection: current, onSelect: onSelect, label: { preset, selected in
                Text(preset.name)
                    .font(.panelBody)
                    .foregroundStyle(selected ? Color.primary : Color.quiet)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)  // last resort if the labels can't all fit
            }, fitToLabels: true)
        } else {
            MenuPill(title: current?.name ?? "Choose a preset", fills: true) {
                ForEach(choices) { choice in MenuCheck(choice.name, on: choice == current) { onSelect(choice) } }
            }
        }
    }

    /// Measured at the selected weight, with each name's 8 pt at its sides. The answer is kept: the
    /// names only change when other buds connect.
    private static var fitCache: (names: [String], width: CGFloat, fits: Bool)?

    private static func namesFit(_ names: [String], width: CGFloat) -> Bool {
        if let fitCache, fitCache.names == names, fitCache.width == width { return fitCache.fits }
        let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .semibold)
        let fits = names.count <= (width > 400 ? 8 : 5)
            && names.reduce(0) { $0 + ($1 as NSString).size(withAttributes: [.font: font]).width + 16 } <= width
        fitCache = (names, width, fits)
        return fits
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
        let font: Font = isTight ? .system(size: 8) : .panelBody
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
                        if draft.gains.count == eq.bands.count { onCommit(draft.gains) }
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

final class EQEditState: ObservableObject {
    @Published var editing = false
    @Published var name = ""

    func start(_ buds: BudsController) {
        // Editing works on a custom EQ, so switch to one if a built-in preset is playing.
        if buds.activeSavedEQ == nil {
            if buds.savedEQs.isEmpty {
                if buds.activeCustomEQ == nil, let slot = buds.customEQs.first { buds.setEQ(slot.id) }
            } else {
                buds.loadSavedEQ(0)
            }
        }
        withAnimation(.snappy(duration: 0.25)) { editing = true }
    }

    func finish(_ buds: BudsController) {
        commitName(buds)
        withAnimation(.snappy(duration: 0.25)) { editing = false }
    }

    /// Escape in the name: it stays as it was.
    func cancel(_ buds: BudsController) {
        name = buds.activeSavedEQ.map { buds.savedEQs[$0].name } ?? ""
        withAnimation(.snappy(duration: 0.25)) { editing = false }
    }

    func commitName(_ buds: BudsController) {
        if let new = buds.renameActiveEQ(name) { name = new }
    }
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
            let safeH = max(h, 1), safeSpan = max(span, 1)
            let y = { (v: Int) in knob / 2 + safeH * CGFloat(range.upperBound - v) / safeSpan }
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
                        guard h > 0, span > 0 else { return }
                        let fraction = min(max((drag.location.y - knob / 2) / h, 0), 1)
                        let new = range.upperBound - Int((fraction * span).rounded())
                        if new != value { onChange(new) }
                    }
                    .onEnded { _ in onEnd() }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { onChange(min(range.upperBound, max(range.lowerBound, 0))); onEnd() })
        }
        .animation(.snappy(duration: 0.12), value: value)
    }
}
