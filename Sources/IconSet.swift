import SwiftUI

/// The icons for the earbuds, their case and the noise modes. Picked in Settings › General.
enum IconSet: String, CaseIterable, Identifiable {
    /// Every mode has a shape of its own, so they're easy to tell apart.
    case amplura
    /// The ones macOS shows for AirPods.
    case apple
    /// Plain shapes that suit any brand.
    case simple

    var id: String { rawValue }
    static let key = "iconSet"
    static var picked: IconSet { IconSet(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .amplura }

    var title: String {
        switch self {
        case .amplura: "Amplura"
        case .apple: "Like macOS"
        case .simple: "Simple"
        }
    }

    func symbol(_ mode: NoiseMode) -> String {
        switch (self, mode) {
        case (.amplura, .off): "circle.slash"
        case (.amplura, .transparency): "ear.and.waveform"
        case (.amplura, .anc): "waveform.slash"
        case (.apple, .off): "person.fill"
        case (.apple, .transparency): Self.has("person.open.fill") ? "person.open.fill" : "person.and.background.dotted"
        case (.apple, .anc): Self.has("person.closed.fill") ? "person.closed.fill" : "person.and.background.striped.horizontal"
        case (.simple, .off): "circle"
        case (.simple, .transparency): "circle.dotted"
        case (.simple, .anc): "circle.fill"
        }
    }

    /// macOS keeps the icons it shows for these modes in a collection of its own, which isn't documented. If they
    /// aren't there, the closest ones from the public collection are used.
    private static let system = Bundle(path: "/System/Library/CoreServices/CoreGlyphsPrivate.bundle")
    private static var found: [String: Bool] = [:]

    private static func has(_ symbol: String) -> Bool {
        if let known = found[symbol] { return known }
        let has = system?.image(forResource: symbol) != nil
        found[symbol] = has
        return has
    }

    static func image(_ symbol: String) -> Image {
        found[symbol] == true ? Image(symbol, bundle: system) : Image(systemName: symbol)
    }

    /// The pair as a whole. The name tells which AirPods they are.
    func pair(headphones: Bool = false, name: String = "") -> String {
        if self == .apple, name.localizedCaseInsensitiveContains("airpods max") { return "airpodsmax" }
        if headphones { return "headphones" }
        switch self {
        case .amplura: return "airpodspro"
        case .apple: return Self.isPlainAirPods(name) ? "airpods" : "airpodspro"
        case .simple: return "earbuds"
        }
    }

    func bud(_ side: EarSide, name: String = "") -> String {
        let end = side == .left ? "left" : "right"
        switch self {
        case .amplura: return "airpod.\(end)"
        case .apple: return Self.isPlainAirPods(name) ? "airpod.\(end)" : "airpodpro.\(end)"
        case .simple: return side == .left ? "l.circle" : "r.circle"  // a left and a right earbud need macOS 26
        }
    }

    func chargingCase(name: String = "") -> String {
        switch self {
        case .amplura: "airpods.chargingcase"
        case .apple: Self.isPlainAirPods(name) ? "airpods.chargingcase.wireless.fill" : "airpodspro.chargingcase.wireless.fill"
        case .simple: "earbuds.case"
        }
    }

    /// AirPods that aren't the Pro or the Max.
    private static func isPlainAirPods(_ name: String) -> Bool {
        let name = name.lowercased()
        return name.contains("airpods") && !name.contains("pro") && !name.contains("max")
    }
}

/// A noise mode's icon, to stand next to those of the other modes.
struct NoiseModeIcon: View {
    let mode: NoiseMode
    var set = IconSet.picked
    let size: CGFloat
    let weight: Font.Weight

    var body: some View {
        IconSet.image(set.symbol(mode))
            .font(.system(size: size, weight: weight))
            // The person without a ring around the head would stand higher than the other two.
            .offset(y: set == .apple && mode == .off ? size * 0.1 : 0)
    }
}

/// The sets as pictures, side by side, to pick one from.
struct IconSetPicker: View {
    let picked: IconSet
    let pick: (IconSet) -> Void

    var body: some View {
        HStack(spacing: 12) {
            ForEach(IconSet.allCases) { set in
                let selected = set == picked
                Button { pick(set) } label: {
                    VStack(spacing: 7) {
                        Grid(horizontalSpacing: 14, verticalSpacing: 10) {
                            GridRow { icon(set.bud(.left)); icon(set.chargingCase()); icon(set.bud(.right)) }
                            GridRow {
                                ForEach(NoiseMode.allCases) { NoiseModeIcon(mode: $0, set: set, size: 15, weight: .medium).frame(width: 24, height: 20) }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: selected ? 2 : 0.5)
                        }
                        Text(set.title).font(.callout.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(set.title)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(.vertical, 4)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 24, height: 20)
    }
}
