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
        case (.apple, .off): Self.hasModes ? "person.closed.fill" : "person.fill"  // its ring is faint, see NoiseModeIcon
        case (.apple, .transparency): Self.hasModes ? "person.open.fill" : "person.and.background.dotted"
        case (.apple, .anc): Self.hasModes ? "person.closed.fill" : "person.and.background.striped.horizontal"
        case (.simple, .off): "circle"
        case (.simple, .transparency): "circle.dotted"
        case (.simple, .anc): "circle.fill"
        }
    }

    /// macOS keeps the icons Control Center shows for these modes in a collection of its own, which isn't
    /// documented. If they aren't there, the closest ones from the public collection are used.
    fileprivate static let system = Bundle(path: "/System/Library/CoreServices/CoreGlyphsPrivate.bundle")
    fileprivate static let hasModes = ["person.open.fill", "person.closed.fill"].allSatisfy { system?.image(forResource: $0) != nil }

    /// The pair as a whole. The name tells which AirPods they are.
    func pair(headphones: Bool = false, name: String = "") -> String {
        if self == .apple, name.localizedCaseInsensitiveContains("airpods max") { return "airpodsmax" }
        if headphones { return "headphones" }
        switch self {
        case .amplura: return "airpodspro"
        case .apple: return Self.airPods(name).pair
        case .simple: return "earbuds"
        }
    }

    func bud(_ side: EarSide, name: String = "") -> String {
        let end = side == .left ? "left" : "right"
        switch self {
        case .amplura: return "airpod.\(end)"
        case .apple: return "\(Self.airPods(name).bud).\(end)"
        case .simple: return side == .left ? "l.circle" : "r.circle"  // a left and a right earbud need macOS 26
        }
    }

    func chargingCase(name: String = "") -> String {
        switch self {
        case .amplura: "airpods.chargingcase"
        case .apple: Self.airPods(name).chargingCase + ".fill"
        case .simple: "earbuds.case"
        }
    }

    private typealias Model = (pair: String, bud: String, chargingCase: String)

    /// The icons macOS has for these AirPods, told by the number in their name: "AirPods Pro 3", "AirPods (3rd
    /// Generation)". The newest ones need a newer macOS, so there's an older one to fall back on. Earbuds of other
    /// brands get those of the AirPods Pro.
    private static func airPods(_ name: String) -> Model {
        let name = name.lowercased(), generation = name.first(where: \.isNumber)?.wholeNumberValue ?? 1
        let pro: Model = ("airpodspro", "airpodpro", "airpodspro.chargingcase.wireless")
        guard name.contains("airpods"), !name.contains("max") else { return pro }
        if name.contains("pro") {
            let own = "airpods.pro.gen\(generation < 3 ? 1 : 3)"
            return exists(own) ? (own, own, own + ".chargingcase.wireless") : pro
        }
        if generation > 3, exists("airpods.gen4") { return ("airpods.gen4", "airpods.gen4", "airpods.gen4.chargingcase.wireless") }
        if generation > 2 { return ("airpods.gen3", "airpod.gen3", "airpods.gen3.chargingcase.wireless") }
        return ("airpods", "airpod", generation == 2 ? "airpods.chargingcase.wireless" : "airpods.chargingcase")
    }

    private static func exists(_ symbol: String) -> Bool { NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil }
}

/// A noise mode's icon, in the color of the text around it.
struct NoiseModeIcon: View {
    let mode: NoiseMode
    var set = IconSet.picked
    let size: CGFloat
    let weight: Font.Weight

    var body: some View {
        Group {
            if set == .apple, IconSet.hasModes {
                // As in Control Center: the ring around the person is only as strong as the person for ANC.
                Image(set.symbol(mode), bundle: IconSet.system)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.primary.opacity(mode == .anc ? 1 : 0.5), .primary)
            } else {
                Image(systemName: set.symbol(mode))
            }
        }
        .font(.system(size: size, weight: weight))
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
