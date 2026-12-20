import SwiftUI

// MARK: - Compatibility Layer for macOS 14+ (Sonoma) and macOS 15+ (Sequoia)

/// Fallback container that uses GlassEffectContainer on macOS 26+ and transparent pass-through on earlier macOS versions.
struct GlassEffectContainer<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder var content: () -> Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            SwiftUICore.GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

/// Fallback button styles for .glass and .glassProminent on macOS versions earlier than macOS 26.
/// Every text button is a pill (capsule), the same shape as the mode and preset selectors.
struct AdaptiveGlassButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *) {
            Button(configuration).buttonStyle(SwiftUI.GlassButtonStyle()).buttonBorderShape(.capsule)
        } else {
            Button(configuration).buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
    }
}

struct AdaptiveGlassProminentButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *) {
            Button(configuration).buttonStyle(SwiftUI.GlassProminentButtonStyle()).buttonBorderShape(.capsule)
        } else {
            Button(configuration).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        }
    }
}

extension PrimitiveButtonStyle where Self == AdaptiveGlassButtonStyle {
    static var glass: AdaptiveGlassButtonStyle { AdaptiveGlassButtonStyle() }
}

extension PrimitiveButtonStyle where Self == AdaptiveGlassProminentButtonStyle {
    static var glassProminent: AdaptiveGlassProminentButtonStyle { AdaptiveGlassProminentButtonStyle() }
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

/// What the popover's pieces are made of. Buds Control has softly filled cards and glass buttons on
/// one sheet. Amplura's sheets are glass themselves, so what's on them is flat, with hairlines
/// between sections: glass can't look through other glass, and stacking it only turns it grey.
///
/// Every row sits on one grid: icons are centred in one column, text and sliders start at one edge
/// after it, and buttons end at the other side's inset.
enum PanelStyle {
    #if AMPLURA
    /// From the sheet's edge to its icons, text and selectors, all in one line.
    static let inset: CGFloat = 14
    /// The battery levels are spread evenly, each close to its icon, like the selectors above them.
    static let batteryInset: CGFloat = 0
    static let batteryIcon: CGFloat? = nil
    static let batteryGap: CGFloat = 5
    static let batteryEdges: (left: Alignment, right: Alignment) = (.center, .center)
    static let iconColumn: CGFloat = 30
    static let iconGap: CGFloat = 10
    /// Above and below what's between two hairlines.
    static let sectionPadding: CGFloat = 12
    static let roundButton: CGFloat = 24
    #else
    static let inset: CGFloat = 10
    static let batteryInset: CGFloat = 10
    static let batteryIcon: CGFloat? = 18
    static let batteryGap: CGFloat = 8
    static let batteryEdges: (left: Alignment, right: Alignment) = (.leading, .trailing)
    static let iconColumn: CGFloat = 18
    static let iconGap: CGFloat = 8
    static let sectionPadding: CGFloat = 10
    static let roundButton: CGFloat = 20
    #endif
}

extension Color {
    /// What's said beside the main thing.
    #if AMPLURA
    static let quiet = Color.primary.opacity(0.68)
    #else
    static let quiet = Color.secondary
    #endif
}

extension View {
    func cardSurface() -> some View {
        #if AMPLURA
        overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5).padding(.horizontal, PanelStyle.inset)
        }
        #else
        background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        #endif
    }

    /// The chevron and •••.
    func headerButtonSurface() -> some View {
        #if AMPLURA
        controlSurface(Circle())
        #else
        circleGlass(interactive: true)
        #endif
    }

    /// Play, Stop, Release and the like.
    func panelPillButton() -> some View {
        #if AMPLURA
        buttonStyle(FlatPillButtonStyle())
        #else
        buttonStyle(.glass).controlSize(.small)
        #endif
    }
}

#if AMPLURA
extension View {
    /// What every button, menu, field and selector on a sheet is made of.
    func controlSurface(_ shape: some InsettableShape, glow: Double = 0) -> some View {
        background(shape.fill(Color.primary.opacity(0.07 + glow))).overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
    }

    /// Every switch on a sheet: as wide as the icon column.
    func panelSwitch() -> some View {
        toggleStyle(.switch).controlSize(.mini).labelsHidden().scaleEffect(0.83).frame(width: PanelStyle.iconColumn, height: PanelStyle.roundButton)
    }
}

/// A flat pill that brightens under the pointer, the height of the cards' round buttons.
struct FlatPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration) }

    private struct Pill: View {
        let configuration: ButtonStyle.Configuration
        @StateObject private var hover = Hovering()

        var body: some View {
            configuration.label
                .padding(.horizontal, 10)
                .frame(height: CardIconButton.size)
                .controlSurface(Capsule(), glow: configuration.isPressed ? 0.18 : hover.inside ? 0.1 : 0)
                .contentShape(Capsule())
                .onHover { hover.inside = $0 }
                .animation(.easeOut(duration: 0.15), value: hover.inside)
        }
    }
}
#endif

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
    /// The height of the small pill buttons beside it (Play, Stop, Release), so a card's
    /// controls share one height.
    static let size = PanelStyle.roundButton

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
                .frame(width: Self.size, height: Self.size)
                .background(Circle().fill(Color.primary.opacity(0.07)))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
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
    /// The popover's two text sizes: headings (the buds' name, card titles) and everything else.
    static let popoverHeading = Font.subheadline.weight(.semibold)
    #if AMPLURA
    // One weight for all of it: what's selected shows in its colour and its pill, not in bolder text.
    static let popoverBody = Font.caption.weight(.medium)
    static let popoverLabel = popoverBody, popoverSelected = popoverBody
    #else
    static let popoverBody = Font.caption
    static let popoverLabel = Font.caption.weight(.medium), popoverSelected = Font.caption.weight(.semibold)
    #endif
}
