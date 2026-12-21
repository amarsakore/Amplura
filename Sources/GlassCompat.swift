import SwiftUI

// MARK: - Compatibility Layer for macOS 14+ (Sonoma) and macOS 15+ (Sequoia)

/// Fallback button styles for .glass and .glassProminent on macOS versions earlier than macOS 26.
/// Every text button is a pill (capsule), the same shape as the mode and preset selectors.
struct AdaptiveGlassButtonStyle: PrimitiveButtonStyle {
    var shape: ButtonBorderShape = .capsule
    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *) {
            Button(configuration).buttonStyle(SwiftUI.GlassButtonStyle()).buttonBorderShape(shape)
        } else {
            Button(configuration).buttonStyle(.bordered).buttonBorderShape(shape)
        }
    }
}

struct AdaptiveGlassProminentButtonStyle: PrimitiveButtonStyle {
    var shape: ButtonBorderShape = .capsule
    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *) {
            Button(configuration).buttonStyle(SwiftUI.GlassProminentButtonStyle()).buttonBorderShape(shape)
        } else {
            Button(configuration).buttonStyle(.borderedProminent).buttonBorderShape(shape)
        }
    }
}

extension PrimitiveButtonStyle where Self == AdaptiveGlassButtonStyle {
    static var glass: AdaptiveGlassButtonStyle { AdaptiveGlassButtonStyle() }
    static func glass(_ shape: ButtonBorderShape) -> AdaptiveGlassButtonStyle { AdaptiveGlassButtonStyle(shape: shape) }
}

extension PrimitiveButtonStyle where Self == AdaptiveGlassProminentButtonStyle {
    static var glassProminent: AdaptiveGlassProminentButtonStyle { AdaptiveGlassProminentButtonStyle() }
    static func glassProminent(_ shape: ButtonBorderShape) -> AdaptiveGlassProminentButtonStyle { AdaptiveGlassProminentButtonStyle(shape: shape) }
}

// MARK: - View Modifiers for Glass Effects

extension View {
    @ViewBuilder
    func circleGlass(interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if interactive {
                self.glassEffect(.regular.interactive(), in: .circle)
            } else {
                self.glassEffect(.regular, in: .circle)
            }
        } else {
            self
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        }
    }

    @ViewBuilder
    func tintedCircleGlass(_ tint: Color?) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular.tint(tint ?? .clear), in: .circle)
        } else {
            self
                .background(Circle().fill(tint ?? Color.secondary.opacity(0.15)))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        }
    }

    @ViewBuilder
    func capsuleGlass() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: .capsule)
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        }
    }

    @ViewBuilder
    func roundedRectGlass(cornerRadius: CGFloat) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            self
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        }
    }
}

// MARK: - Panel surfaces

/// The panel's measures. Its sheet is glass, so what's on it is flat, with hairlines between
/// sections: glass can't look through other glass, and stacking it only turns it grey.
///
/// Every row sits on one grid: icons are centred in one column, text and sliders start at one edge
/// after it, and buttons end at the other side's inset. There's 12 pt between a hairline and what's
/// next to it, and 8 pt between two controls.
enum PanelStyle {
    /// From the sheet's edge to its icons, text and selectors, all in one line.
    static let inset: CGFloat = 14
    static let iconColumn: CGFloat = 30
    static let iconGap: CGFloat = 10
    static let sectionPadding: CGFloat = 12
    static let gap: CGFloat = 8
    /// The height of every button, menu and field. Selectors are 4 pt higher.
    static let button: CGFloat = 24
    /// A row of the big panel, with room for two lines. The gap above and below it is what's
    /// missing to 8 pt between two selectors, and to 12 pt at a hairline.
    static let row: CGFloat = 32, rowGap: CGFloat = 4, rowPadding: CGFloat = 8
}

extension Color {
    /// What's said beside the main thing.
    static let quiet = Color.primary.opacity(0.68)
}

extension View {
    /// A part of the panel, under a hairline.
    func panelSection(_ padding: CGFloat = PanelStyle.sectionPadding) -> some View {
        self.padding(.horizontal, PanelStyle.inset).padding(.vertical, padding)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5).padding(.horizontal, PanelStyle.inset)
            }
    }

    /// Play, Stop, Release and the like.
    func panelPillButton() -> some View { buttonStyle(FlatPillButtonStyle()) }

    /// What every button, menu, field and selector on a sheet is made of.
    func controlSurface(_ shape: some InsettableShape, glow: Double = 0) -> some View {
        background(shape.fill(Color.primary.opacity(0.07 + glow))).overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
    }

    /// Every switch on a sheet: as wide as the icon column.
    func panelSwitch() -> some View {
        toggleStyle(.switch).controlSize(.mini).labelsHidden().scaleEffect(0.83).frame(width: PanelStyle.iconColumn, height: PanelStyle.button)
    }
}

/// A flat pill that brightens under the pointer, the height of the cards' round buttons.
struct FlatPillButtonStyle: ButtonStyle {
    var tint: Color? = nil
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration, tint: tint) }

    private struct Pill: View {
        let configuration: ButtonStyle.Configuration
        let tint: Color?
        @StateObject private var hover = Hovering()

        var body: some View {
            configuration.label
                .foregroundStyle(tint ?? .primary)
                .padding(.horizontal, 10)
                .frame(height: PanelStyle.button)
                .controlSurface(Capsule(), glow: configuration.isPressed ? 0.18 : hover.inside ? 0.1 : 0)
                .contentShape(Capsule())
                .onHover { hover.inside = $0 }
                .animation(.easeOut(duration: 0.15), value: hover.inside)
        }
    }
}

// MARK: - Round icon buttons

/// Round icon buttons (the chevron, Edit): the hover glow, a little brighter while held down.
struct GlowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.hoverGlow(pressed: configuration.isPressed)
    }
}

extension View {
    /// Lights a round icon button under the pointer, like the mode buttons do, since the
    /// glass circle alone doesn't react to hover.
    func hoverGlow(pressed: Bool = false) -> some View { modifier(HoverGlow(pressed: pressed)) }
}

private struct HoverGlow: ViewModifier {
    let pressed: Bool
    @StateObject private var hover = Hovering()

    func body(content: Content) -> some View {
        content
            .overlay {
                Circle()
                    .fill(Color.primary.opacity(pressed ? 0.18 : hover.inside ? 0.1 : 0))
                    .allowsHitTesting(false)
            }
            .onHover { hover.inside = $0 }
            .animation(.easeOut(duration: 0.15), value: hover.inside)
            .animation(.easeOut(duration: 0.08), value: pressed)
    }
}

private final class Hovering: ObservableObject {
    @Published var inside = false
}

/// A small round icon button inside a card (Edit, Done, add, delete): a flat fill like the
/// selectors' track rather than a glass lens, which looks heavy on a card. It brightens under the
/// pointer like the header buttons.
struct CardIconButton: View {
    let symbol: String
    let help: String
    var tint: Color? = nil
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
                .frame(width: PanelStyle.button, height: PanelStyle.button)
                .controlSurface(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(GlowButtonStyle())
        .opacity(isEnabled ? 1 : 0.4)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Type

extension Font {
    /// The panel's two text styles: headings, and everything else in one weight. What's selected
    /// shows in its colour and its pill, not in bolder text.
    static let panelHeading = Font.subheadline.weight(.semibold)
    static let panelBody = Font.caption.weight(.medium)
}
