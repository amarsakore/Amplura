import SwiftUI

/// Volume, the booster and where the sound goes. Always at the top of the panel in the same place,
/// so switching outputs never moves the one you're about to click.
struct SoundCard: View {
    @ObservedObject var sound: SoundController
    @ObservedObject var buds: BudsController

    var body: some View {
        Card {
            volume
            notice
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
            VStack(spacing: 2) {
                ForEach(sound.devices) { device in
                    OutputRow(symbol: symbol(for: device), name: name(of: device), selected: device.id == sound.current?.id) {
                        sound.select(device)
                    }
                }
                // Handed to the phone, the buds are no output of this Mac's. Their row stays, to bring them back.
                if buds.released || buds.takingBack, !sound.devices.contains(where: { buds.isOutput($0) }) {
                    OutputRow(symbol: "earbuds", name: buds.title,
                              detail: buds.takingBack ? "Connecting…" : "With \(buds.phoneName)", selected: false) {
                        buds.useOnThisMac()
                    }
                    .help("Use them on this Mac")
                }
            }
            .padding(.vertical, -2)  // the rows are a little taller than their icons
        }
        .animation(.snappy(duration: 0.22), value: sound.devices)
        .animation(.snappy(duration: 0.22), value: sound.current)
        .animation(.snappy(duration: 0.22), value: sound.booster)
    }

    private var volume: some View {
        HStack(spacing: 8) {
            Button { sound.toggleMute() } label: {
                Image(systemName: sound.volumeSymbol, variableValue: sound.volume)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(sound.muted ? "Unmute" : "Mute")
            .accessibilityLabel(sound.muted ? "Unmute" : "Mute")
            VolumeSlider(value: sound.muted ? 0 : sound.volume, onChange: sound.setVolume, onDrag: sound.volumeDrag)
                .opacity(sound.hasVolume ? 1 : 0.4)
                .allowsHitTesting(sound.hasVolume)
                .help(sound.hasVolume ? "" : "This output sets its own volume")
            BoostButton(on: sound.isBoostOn, strength: sound.strength) { sound.toggleBoost() }
        }
    }

    /// Only when the booster can't do what the button says.
    @ViewBuilder private var notice: some View {
        switch sound.booster {
        case .needsPermission:
            HStack(spacing: 8) {
                Text("The booster needs System Audio Recording.")
                    .font(.popoverBody).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Allow") { SoundPermission.openSettings() }
                    .buttonStyle(.glass).controlSize(.small).font(.popoverBody.weight(.medium))
            }
        case .failed(let why):
            Text("Playing without the booster: \(why).")
                .font(.popoverBody).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        case .off, .waiting, .boosting: EmptyView()
        }
    }

    private func symbol(for device: SoundDevice) -> String { buds.isOutput(device) && buds.isHeadphones ? "headphones" : device.symbol }
    private func name(of device: SoundDevice) -> String { buds.isOutput(device) ? buds.title : device.name }
}

/// One place to play to: the round icon turns white when it's the one in use, as in Control Center.
private struct OutputRow: View {
    let symbol: String
    let name: String
    var detail: String? = nil
    let selected: Bool
    let action: () -> Void
    @StateObject private var hover = RowHover()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.primary)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(selected ? AnyShapeStyle(.white) : AnyShapeStyle(Color.primary.opacity(0.12))))
                    .frame(width: 18)  // the icon column of every other row
                Text(name).font(.popoverBody.weight(selected ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 4)
                if let detail { Text(detail).font(.popoverBody).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(height: 24)
            .padding(.horizontal, 6)
            .background(Capsule().fill(Color.primary.opacity(hover.inside ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -6)
        .onHover { hover.inside = $0 }
        .animation(.easeOut(duration: 0.15), value: hover.inside)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private final class RowHover: ObservableObject {
    @Published var inside = false
}

/// The booster switch: the size of the cards' round buttons, filled while it's on.
private struct BoostButton: View {
    let on: Bool
    let strength: BoostStrength
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Chevrons()
                .stroke(on ? Color.white : Color.secondary, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                .frame(width: 8, height: 9)
                .frame(width: CardIconButton.size, height: CardIconButton.size)
                .background(Circle().fill(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.07))))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(GlowButtonStyle())
        .animation(.snappy(duration: 0.2), value: on)
        .help(on ? "Booster on at \(strength.title). Its strength is in Settings." : "Booster off. Plays louder than 100% when on.")
        .accessibilityLabel("Booster")
        .accessibilityValue(on ? "On, \(strength.title)" : "Off")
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

/// A thin track with a round knob, like Control Center's. It follows the pointer at once and takes a
/// click anywhere on it.
private struct VolumeSlider: View {
    let value: Double
    let onChange: (Double) -> Void
    let onDrag: (Bool) -> Void
    @StateObject private var drag = SliderHold()

    var body: some View {
        GeometryReader { geo in
            let knob: CGFloat = 14, span = max(1, geo.size.width - knob), x = span * min(max(value, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.15)).frame(height: 4)
                Capsule().fill(.white).frame(width: x + knob / 2, height: 4)
                Circle().fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .frame(width: knob, height: knob)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !drag.held { drag.held = true; onDrag(true) }
                        onChange(min(max((g.location.x - knob / 2) / span, 0), 1))
                    }
                    .onEnded { _ in drag.held = false; onDrag(false) }
            )
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { onChange(min(max(value + ($0 == .increment ? 0.0625 : -0.0625), 0), 1)) }
    }
}

private final class SliderHold: ObservableObject {
    var held = false
}

extension SoundController {
    var volumeSymbol: String { muted || (hasVolume && volume == 0) ? "speaker.slash.fill" : "speaker.wave.3.fill" }

    /// The line under the output's name when it isn't the buds.
    var statusLine: String {
        var parts: [String] = []
        if muted { parts.append("Muted") } else if hasVolume { parts.append("Volume \(Int((volume * 100).rounded()))%") }
        if booster == .boosting || booster == .waiting { parts.append("Boost \(strength.title)") }
        return parts.isEmpty ? "Sound output" : parts.joined(separator: " · ")
    }
}

extension BudsController {
    /// Whether this output is the buds the app is about. Their sound can be here a moment before
    /// the app has found them, so until then it goes by the buds it last talked to.
    func isOutput(_ device: SoundDevice) -> Bool {
        guard device.isBluetooth, let address = address ?? UserDefaults.standard.string(forKey: "lastBudsAddress") else { return false }
        return device.uid.uppercased().contains(address.uppercased().replacingOccurrences(of: ":", with: "-"))
    }
}

// MARK: - Settings

/// The booster's part of the settings window.
struct SoundSettings: View {
    @ObservedObject private var sound = SoundController.shared

    var body: some View {
        Section("Sound") {
            LabeledContent {
                LiquidSegmented(items: BoostStrength.allCases, selection: sound.strength, height: 22,
                                onSelect: { sound.strength = $0 }) { strength, selected in
                    Text(strength.title)
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                }
                .frame(width: 240)
            } label: {
                Text("Booster strength")
                Text("Loud peaks are turned down, so it stays clean.")
            }
            if let output = sound.current {
                Toggle(isOn: Binding(get: { sound.isBoostOn }, set: { if $0 != sound.isBoostOn { sound.toggleBoost() } })) {
                    Text("Booster on \(output.name)")
                    Text("Remembered for each output.")
                }
            }
            LabeledContent("Outputs, inputs and alerts") {
                Button("Sound Settings") { SystemSound.openSettings() }.buttonStyle(.glass)
            }
        }
    }
}

enum SystemSound {
    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
    }
}
