import SwiftUI

/// Volume, the booster and where the sound goes. Always at the top of the panel in the same place,
/// so switching outputs never moves the one you're about to click.
struct SoundCard: View {
    @ObservedObject var sound: SoundController
    @ObservedObject var buds: BudsController
    @ObservedObject private var mixer = Mixer.shared

    var body: some View {
        VStack(spacing: PanelStyle.gap) {
            volume
            SoundNotice(sound: sound)
            // The header already names the output in use, so on its own it needs no list.
            if mixer.visibleOutputs.count > 1 || !groups.isEmpty || buds.isAway(from: sound) { outputs }
        }
        .panelSection()
        .animation(.snappy(duration: 0.22), value: sound.devices)
        .animation(.snappy(duration: 0.22), value: sound.current)
        .animation(.snappy(duration: 0.22), value: sound.booster)
    }

    /// The groups that play on more than one output now.
    private var groups: [OutputGroup] { mixer.groups.filter { mixer.connected($0).count > 1 } }

    /// Every output of a group is in use.
    private func playsOn(_ device: SoundDevice) -> Bool {
        device == sound.current || mixer.currentGroup?.members.contains(device.uid) ?? false
    }

    private var outputs: some View {
        VStack(spacing: PanelStyle.gap - 4) {
            ForEach(mixer.visibleOutputs) { device in
                OutputRow(symbol: buds.symbol(for: device), name: buds.name(of: device), selected: playsOn(device),
                          disconnect: device.bluetoothAddress.map { address in { buds.disconnect(address: address) } }) {
                    mixer.select(device)
                }
            }
            ForEach(groups) { group in
                OutputRow(symbol: "square.stack.3d.up", name: group.name, selected: mixer.group == group.id) { mixer.select(group: group.id) }
                    .help("Play on " + mixer.connected(group).map { buds.name(of: $0) }.joined(separator: " and "))
            }
            // Handed to the phone, the buds are no output of this Mac's. Their row stays, to bring them back.
            if buds.isAway(from: sound) {
                OutputRow(symbol: "earbuds", name: buds.title,
                          detail: buds.takingBack ? "Connecting…" : "With \(buds.phoneName)", selected: false) {
                    buds.useOnThisMac()
                }
                .help("Use them on this Mac")
            }
        }
        .padding(.vertical, -2)  // the rows are a little taller than their icons
    }

    private var volume: some View {
        HStack(spacing: PanelStyle.iconGap) {
            Following(sound.level, content: slider)
            BoostButton(on: sound.isBoostOn, strength: sound.strength) { sound.toggleBoost() }
        }
    }

    private func slider(_ level: SoundLevel) -> some View {
        HStack(spacing: PanelStyle.iconGap) {
            Button { sound.toggleMute() } label: {
                Image(systemName: sound.volumeSymbol, variableValue: level.volume)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: PanelStyle.iconColumn, height: PanelStyle.button)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(level.muted ? "Unmute" : "Mute")
            .accessibilityLabel(level.muted ? "Unmute" : "Mute")
            // The Mac's own slider, as in Amplura 1: its knob turns to glass while it's dragged.
            Slider(value: Binding(get: { level.heard }, set: sound.setVolume), in: 0...1,
                   onEditingChanged: sound.volumeDrag)
                .panelSlider()
                .scrollAdjusts(level.heard, enabled: sound.hasVolume, set: sound.setVolume)
                .disabled(!sound.hasVolume)
                .help(sound.hasVolume ? "" : "This output sets its own volume")
                .accessibilityLabel("Volume")
        }
    }
}

extension BudsController {
    /// Handed to the phone or on their way back: no output of this Mac's, but still in the list.
    func isAway(from sound: SoundController) -> Bool {
        (released || takingBack) && !sound.devices.contains(where: isOutput)
    }

    /// The small panel's list of outputs has a row for them.
    func isListed(by sound: SoundController, _ outputs: [SoundDevice]) -> Bool {
        isAway(from: sound) || outputs.count > 1 && outputs.contains(where: isOutput)
    }
}

/// Redraws only what's in it when the object changes, and not the views around it.
struct Following<Object: ObservableObject, Content: View>: View {
    @ObservedObject private var object: Object
    private let content: (Object) -> Content

    init(_ object: Object, @ViewBuilder content: @escaping (Object) -> Content) {
        self.object = object
        self.content = content
    }

    var body: some View { content(object) }
}

extension View {
    /// Every slider on a sheet: the Mac's own small one, white on dark glass and blue on light.
    /// Grey if what it's for is switched off.
    func panelSlider(isOff: Bool = false) -> some View { modifier(PanelSlider(isOff: isOff)) }
}

private struct PanelSlider: ViewModifier {
    let isOff: Bool
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        content.controlSize(.small)
            .tint(isOff ? Color.primary.opacity(0.3) : colorScheme == .dark ? .white : .accentColor)  // white is lost on light glass
            .foregroundStyle(Color.primary, Color.primary.opacity(0.15))  // the empty part
    }
}

/// Only when Amplura can't do what its controls say.
struct SoundNotice: View {
    @ObservedObject var sound: SoundController
    var height: CGFloat? = nil

    var body: some View {
        switch sound.booster {
        case .needsPermission:
            row("Changing sound needs audio recording") {
                Button("Allow") { SoundPermission.openSettings() }.font(.panelBody).panelPillButton()
            }
        case .failed(let why): row("Playing without changes: \(why).") { EmptyView() }
        case .off, .waiting, .playing: EmptyView()
        }
    }

    private func row(_ text: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: PanelStyle.iconGap) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange).frame(width: PanelStyle.iconColumn)
            Text(text).font(.panelBody).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            button()
        }
        .frame(minHeight: height)
    }
}

/// One place to play to: the round icon is filled when it's the one in use, as in Control Center.
private struct OutputRow: View {
    let symbol: String
    let name: String
    var detail: String? = nil
    let selected: Bool
    /// For a Bluetooth output: the button for it shows up under the pointer.
    var disconnect: (() -> Void)? = nil
    let action: () -> Void
    @StateObject private var hover = RowHover()
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        Button(action: action) {
            HStack(spacing: PanelStyle.iconGap) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(!selected ? Color.primary : isDark ? Color.accentColor : .white)
                    .frame(width: PanelStyle.button, height: PanelStyle.button)
                    .background(Circle().fill(!selected ? Color.primary.opacity(0.07) : isDark ? .white : .accentColor))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                    .frame(width: PanelStyle.iconColumn)
                Text(name).font(.panelBody).lineLimit(1)
                Spacer(minLength: 4)
                if let detail { Text(detail).font(.panelBody).foregroundStyle(.secondary).lineLimit(1) }
            }
            .padding(.trailing, disconnect != nil && hover.inside ? 22 : 0)  // a long name makes room for the button
            .frame(height: PanelStyle.button + 4)
            .padding(.horizontal, 6)
            .background(Capsule().fill(Color.primary.opacity(hover.inside ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .overlay(alignment: .trailing) {
            if let disconnect, hover.inside {
                CornerButton(symbol: "xmark", help: "Disconnect", name: name, action: disconnect).padding(.trailing, 6).transition(.opacity)
            }
        }
        .padding(.horizontal, -6)
        .onHover { hover.inside = $0 }
        .animation(.easeOut(duration: 0.15), value: hover.inside)
        .modifier(DisconnectActions(name: name, disconnect: disconnect))
    }
}

/// The same without the pointer on the row: a right click, and VoiceOver's actions.
private struct DisconnectActions: ViewModifier {
    let name: String
    let disconnect: (() -> Void)?

    func body(content: Content) -> some View {
        if let disconnect {
            content
                .contextMenu { Button("Disconnect \(name)", action: disconnect) }
                .accessibilityAction(named: "Disconnect", disconnect)
        } else {
            content
        }
    }
}

/// The small round button that shows up in a row under the pointer.
struct CornerButton: View {
    let symbol: String, help: String, name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .controlSurface(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel("\(help): \(name)")
    }
}

final class RowHover: ObservableObject {
    @Published var inside = false
}

/// A round on-and-off button like the booster's, with a symbol of its own.
struct RoundToggle: View {
    let symbol: String
    let on: Bool
    let label: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? Color.white : Color.quiet)
                .frame(width: PanelStyle.button, height: PanelStyle.button)
                .background(Circle().fill(Color.accentColor.opacity(on ? 1 : 0)))
                .controlSurface(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(GlowButtonStyle())
        .animation(.snappy(duration: 0.2), value: on)
        .help(help)
        .accessibilityLabel(label)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// The booster switch: the size of the cards' round buttons, filled while it's on.
struct BoostButton: View {
    let on: Bool
    let strength: BoostStrength
    var times: Int? = nil
    let action: () -> Void

    private var label: String { times == nil ? "Booster" : "Extra loud" }
    private var helpText: String {
        if let times {
            return on ? "Extra loud on at \(times)×. Change it in Effects." : "Extra loud off. Plays at \(times)× when on."
        }
        return on ? "Booster on at \(strength.title). Its strength is in Settings." : "Booster off. Plays louder than 100% when on."
    }
    private var valueText: String {
        if let times { return on ? "On, \(times)×" : "Off" }
        return on ? "On, \(strength.title)" : "Off"
    }

    var body: some View {
        Button(action: action) {
            Chevrons()
                .stroke(on ? Color.white : Color.quiet, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                .frame(width: 8, height: 9)
                .frame(width: PanelStyle.button, height: PanelStyle.button)
                .background(Circle().fill(Color.accentColor.opacity(on ? 1 : 0)))
                .controlSurface(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(GlowButtonStyle())
        .animation(.snappy(duration: 0.2), value: on)
        .help(helpText)
        .accessibilityLabel(label)
        .accessibilityValue(valueText)
    }

    private struct Chevrons: Shape {
        func path(in r: CGRect) -> Path {
            var path = Path()
            let gap = r.height / 3.2, h = r.height - 2 * gap
            for i in 0..<3 {
                let top = r.minY + CGFloat(i) * gap
                path.move(to: CGPoint(x: r.minX, y: top + h))
                path.addLine(to: CGPoint(x: r.midX, y: top))
                path.addLine(to: CGPoint(x: r.maxX, y: top + h))
            }
            return path
        }
    }
}

extension SoundController {
    var volumeSymbol: String { muted || (hasVolume && volume == 0) ? "speaker.slash.fill" : "speaker.wave.3.fill" }

    /// The line under the output's name when it isn't the buds.
    var statusLine: String {
        var parts: [String] = []
        if muted { parts.append("Muted") } else if hasVolume { parts.append("Volume \(Int((volume * 100).rounded()))%") }
        if isBoostOn, booster == .playing || booster == .waiting { parts.append("Boost \(strength.title)") }
        return parts.isEmpty ? "Sound output" : parts.joined(separator: " · ")
    }
}

extension BudsController {
    /// The buds under the name and icon they have in the app, everything else as macOS has it.
    func name(of device: SoundDevice) -> String { isOutput(device) ? title : device.isBluetooth ? Self.plain(device.name) : device.name }
    func symbol(for device: SoundDevice) -> String { isOutput(device) && isHeadphones ? "headphones" : device.symbol }

    /// Whether this output is the buds the app is about. Their sound can be here a moment before
    /// the app has found them, so until then it goes by the buds it last talked to.
    func isOutput(_ device: SoundDevice) -> Bool {
        guard device.isBluetooth, let address = address ?? UserDefaults.standard.string(forKey: "lastBudsAddress") else { return false }
        return device.uid.uppercased().contains(address.uppercased().replacingOccurrences(of: ":", with: "-"))
    }
}

enum SystemSound {
    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
    }
}
