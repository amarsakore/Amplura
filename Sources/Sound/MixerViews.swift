import AppKit
import CoreAudio
import SwiftUI
import UniformTypeIdentifiers

/// The big panel: the Mac's output, microphone and alerts, every app with its own volume, effects
/// and output, and everything the buds can do.
struct BigPanel: View {
    @ObservedObject var buds: BudsController
    let sound: SoundController
    let budsHere: Bool
    @ObservedObject private var mixer = Mixer.shared
    @ObservedObject private var panel = PanelState.shared
    @StateObject private var view = MixerViewState()

    var body: some View {
        VStack(spacing: 0) {
            FittingScroll(room: panel.room - Self.around) {
                VStack(spacing: 0) {
                    SystemSection(sound: sound, buds: buds, mixer: mixer, view: view)
                    AppsSection(mixer: mixer, view: view)
                    if let current = sound.current, mixer.isHeadphones(current) {  // it's made for headphones
                        SpatialSection(sound: sound, mixer: mixer, view: view).transition(.opacity)
                    }
                    if budsHere { BudsSection(buds: buds, sound: sound).transition(.opacity) }
                }
            }
            footer
        }
        .animation(AmpluraMenu.flow, value: view.open)
        .animation(AmpluraMenu.flow, value: view.group)
        .animation(AmpluraMenu.flow, value: view.banding)
        .animation(AmpluraMenu.flow, value: view.searching)
        .animation(AmpluraMenu.flow, value: mixer.rows.map(\.id))
        .onAppear { view.loadCatalog() }
    }

    /// The header and the footer, which are always there.
    private static let around: CGFloat = 54 + 48

    private var footer: some View {
        HStack(spacing: PanelStyle.gap) {
            if view.naming {
                NameField(prompt: "Name this setup", text: $view.name) {
                    mixer.saveConfig(name: view.name)
                    view.naming = false
                } cancel: { view.naming = false }
            } else {
                AddAppMenu(mixer: mixer)
                Spacer(minLength: 8)
                ConfigMenu(mixer: mixer) { view.name = ""; view.naming = true }
            }
        }
        .overlay { if !view.naming { RecordButton(mixer: mixer).frame(maxWidth: 340) } }  // between the two menus
        .panelSection()
    }
}

/// What's unfolded in the big panel.
final class MixerViewState: ObservableObject {
    /// The row whose effects are showing.
    @Published var open: String?
    /// Its equalizer's bands, and its headphone search.
    @Published var banding = false
    @Published var searching = false
    /// The group being made or changed.
    @Published var group: OutputGroup?
    @Published var naming = false
    @Published var name = ""
    @Published var catalog: [(maker: String, items: [EffectCatalog.Item])] = []

    func toggle(_ id: String) {
        open = open == id ? nil : id
        banding = false
        searching = false
        group = nil
    }

    func loadCatalog() {
        guard catalog.isEmpty else { return }
        EffectCatalog.load { [weak self] in self?.catalog = $0 }
    }
}

/// As tall as what's in it, and scrolls once that's more than fits on the screen.
private struct FittingScroll<Content: View>: View {
    let room: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        Fitting(room: max(0, room)) { ScrollView { content() }.scrollBounceBehavior(.basedOnSize) }
    }

    /// Asks the scroll view how tall its content is as part of the layout. Measuring it and setting the
    /// height afterwards came too late for the animation, and what's below jumped.
    private struct Fitting: Layout {
        let room: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let whole = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
            return CGSize(width: whole.width, height: min(whole.height, room))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

// MARK: - The grid

/// The columns every row of the big panel shares. The first two are the small panel's own.
private enum Grid {
    static let name: CGFloat = 114
    static let gap: CGFloat = 10
    static let slider: CGFloat = 130
    static let percent: CGFloat = 36
    static let row = PanelStyle.row
    static let button = PanelStyle.button
}

/// A section's title and what its columns are.
private struct SectionHeading: View {
    let title: String
    let symbol: String
    let device: String
    var effects = true

    var body: some View {
        HStack(spacing: PanelStyle.iconGap) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: PanelStyle.iconColumn)
            HStack(spacing: Grid.gap) {
                Text(title).font(.panelHeading).frame(width: Grid.name, alignment: .leading)
                // Over the slider, which starts after the mute button.
                caption("Volume").frame(width: Grid.slider, alignment: .leading).padding(.leading, Grid.button + 4)
                Spacer().frame(width: Grid.percent)
                caption("Boost").fixedSize().frame(width: Grid.button)
                caption(device).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10)
                caption(effects ? "More" : "").fixedSize().frame(width: Grid.button)
            }
        }
        .frame(height: Grid.row)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.panelBody).foregroundStyle(.secondary)
    }
}

/// One source: its icon with a level meter, name, volume, boost, output and effects.
private struct SourceRow<Icon: View, Device: View>: View {
    let id: String
    let name: String
    var detail: Text? = nil
    var dimmed = false
    var hasMeter = true
    let level: Binding<Double>
    /// What the slider stands for, in percent.
    let percent: Int
    let hasVolume: Bool
    let muted: Bool
    var symbol = (on: "speaker.wave.3.fill", muted: "speaker.slash.fill")
    var canMute = true
    let mute: () -> Void
    var drag: (Bool) -> Void = { _ in }
    var boost: (on: Bool, strength: BoostStrength, times: Int?, toggle: () -> Void)? = nil
    /// What a double click on the percentage does: back to 100%.
    var reset: (() -> Void)? = nil
    /// In the booster's place, for rows that are switched on and off rather than boosted.
    var toggle: RoundToggle? = nil
    /// What the slider is for is switched off. It still can be moved, which switches it on.
    var isOff = false
    var effects: (active: Bool, bypassed: Bool)? = nil
    /// What the button that shows up beside the name under the pointer does.
    var corner: (symbol: String, help: String, action: () -> Void)? = nil
    @ObservedObject var view: MixerViewState
    @StateObject private var hover = RowHover()
    @ViewBuilder let icon: () -> Icon
    @ViewBuilder let device: () -> Device

    private var isOpen: Bool { view.open == id }

    var body: some View {
        HStack(spacing: PanelStyle.iconGap) {
            // The meter takes the edge of the column, so the icons stay in line with all others.
            ZStack(alignment: .leading) {
                icon().frame(width: 20, height: 20).frame(width: PanelStyle.iconColumn)
                LevelMeter(id: hasMeter ? id : nil).frame(width: 3, height: 20)
            }
            .opacity(dimmed ? 0.5 : 1)
            HStack(spacing: Grid.gap) {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).font(.panelBody).lineLimit(1).truncationMode(.tail)
                            .foregroundStyle(dimmed ? .secondary : .primary)
                        if let detail { detail.font(.panelBody.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                    if let corner, hover.inside { cornerButton(corner).transition(.opacity) }
                }
                .frame(width: Grid.name, alignment: .leading)
                HStack(spacing: 4) {
                    Group {
                        if canMute {
                            Button(action: mute) {
                                Image(systemName: muted ? symbol.muted : symbol.on, variableValue: level.wrappedValue)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: Grid.button, height: Grid.button)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(muted ? "Unmute" : "Mute")
                            .accessibilityLabel(muted ? "Unmute \(name)" : "Mute \(name)")
                        } else {  // the same icon, so every slider has one before it
                            Image(systemName: muted ? symbol.muted : symbol.on, variableValue: level.wrappedValue)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(width: Grid.button, height: Grid.button)
                    Slider(value: level, in: 0...1, onEditingChanged: drag)
                        .panelSlider(isOff: isOff)
                        .scrollAdjusts(level.wrappedValue, enabled: hasVolume) { level.wrappedValue = $0 }
                        .disabled(!hasVolume)
                        .frame(width: Grid.slider)
                        .accessibilityLabel("\(name) volume")
                }
                Text(hasVolume ? "\(percent)%" : "—").font(.panelBody.monospacedDigit())
                    .foregroundStyle(percent > 100 ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                    .opacity(isOff ? 0.6 : 1)
                    .frame(width: Grid.percent, alignment: .trailing)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { reset?() }
                    .help(reset != nil && percent != 100 ? "Double-click for 100%" : "")
                Group {
                    if let boost { BoostButton(on: boost.on, strength: boost.strength, times: boost.times, action: boost.toggle) }
                    else if let toggle { toggle } else { Color.clear }
                }
                .frame(width: Grid.button, height: Grid.button)
                device().frame(maxWidth: .infinity)
                Group {
                    if let effects { fxButton(effects) } else { Color.clear }
                }
                .frame(width: Grid.button, height: Grid.button)
            }
        }
        .frame(height: Grid.row)
        .contentShape(Rectangle())
        .onHover { inside in
            guard corner != nil else { return }
            withAnimation(.easeOut(duration: 0.12)) { hover.inside = inside }
        }
        .accessibilityActions { if let corner { Button(corner.help, action: corner.action) } }
    }

    private func cornerButton(_ corner: (symbol: String, help: String, action: () -> Void)) -> some View {
        Button(action: corner.action) {
            Image(systemName: corner.symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .controlSurface(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(corner.help)
        .accessibilityLabel("\(corner.help): \(name)")
    }

    private func fxButton(_ effects: (active: Bool, bypassed: Bool)) -> some View {
        Button { view.toggle(id) } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .foregroundStyle(effects.active && !effects.bypassed ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(width: Grid.button, height: Grid.button)
                .background(Circle().fill(Color.accentColor.opacity(effects.active && !effects.bypassed ? 1 : 0)))
                .controlSurface(Circle())
                .overlay { if effects.bypassed { Circle().strokeBorder(Color.orange, lineWidth: 1) } }
                .contentShape(Circle())
        }
        .buttonStyle(GlowButtonStyle())
        .help(effects.bypassed ? "Effects are bypassed" : effects.active ? "Effects are on" : "Effects and options")
        .accessibilityLabel("\(name) effects")
        .accessibilityValue(isOpen ? "Showing" : "Hidden")
    }
}

/// A pill that opens a menu: the output of a row, a preset, a sample rate.
struct MenuPill<Items: View>: View {
    let title: String
    var symbol: String? = nil
    var fills = false
    /// What it names isn't there right now.
    var dimmed = false
    /// What the items show. Where it's given, the pill is made anew only when that changes: a menu is
    /// too much work for every step of the slider beside it.
    var shows: MenuContents? = nil
    @ViewBuilder let items: () -> Items
    @StateObject private var hover = RowHover()

    var body: some View {
        Menu { items() } label: {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).frame(width: 14) }
                Text(title).font(.panelBody).lineLimit(1).truncationMode(.tail).foregroundStyle(dimmed ? .secondary : .primary)
                if fills { Spacer(minLength: 0) }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: fills ? .infinity : nil)
            .frame(height: Grid.button)
            .controlSurface(Capsule(), glow: hover.inside ? 0.1 : 0)
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize(horizontal: !fills, vertical: true)
        .onHover { hover.inside = $0 }
        .animation(.easeOut(duration: 0.15), value: hover.inside)
    }
}

struct MenuContents: Equatable {
    var devices: [SoundDevice] = []
    var hiddenDevices: [SoundDevice] = []
    var hidden: Set<String> = []
    var groups: [OutputGroup] = []
    var choice: String?
    var buds = ""
}

extension MenuPill: Equatable {
    static func == (a: Self, b: Self) -> Bool {
        a.shows != nil && a.shows == b.shows && a.title == b.title && a.symbol == b.symbol && a.fills == b.fills && a.dimmed == b.dimmed
    }
}

struct MenuCheck: View {
    let title: String
    let on: Bool
    let action: () -> Void

    init(_ title: String, on: Bool, action: @escaping () -> Void) { self.title = title; self.on = on; self.action = action }

    var body: some View { Toggle(title, isOn: Binding(get: { on }, set: { _ in action() })) }
}

/// A text field in the panel's pill shape, with Save and Cancel.
struct NameField: View {
    let prompt: String
    @Binding var text: String
    let save: () -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            PillField(prompt: prompt, text: $text).focused($focused).onSubmit(save)
            Button("Cancel", action: cancel).font(.panelBody).panelPillButton().fixedSize()
            Button("Save", action: save).font(.panelBody).panelPillButton().fixedSize()
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear { focused = true }
        .onExitCommand(perform: cancel)  // Escape, which would close the whole panel otherwise
    }
}

struct PillField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(.panelBody)
            .padding(.horizontal, 10)
            .frame(height: Grid.button)
            .controlSurface(Capsule())
    }
}

// MARK: - System

private struct SystemSection: View {
    @ObservedObject var sound: SoundController
    @ObservedObject var buds: BudsController
    @ObservedObject var mixer: Mixer
    @ObservedObject var view: MixerViewState
    @ObservedObject private var input = InputController.shared
    @ObservedObject private var alerts = AlertController.shared

    private var listeners: Text? {
        let names = mixer.activity.apps.filter(\.isListening).map(\.name)
        return names.isEmpty ? nil : Text("Used by " + names.joined(separator: ", "))
    }

    var body: some View {
        VStack(spacing: PanelStyle.rowGap) {
            SectionHeading(title: "System", symbol: "desktopcomputer", device: "Device")
            output
            SoundNotice(sound: sound, height: Grid.row)
            if view.open == MixEngine.everything, let current = sound.current {
                EffectsArea(source: .output(current), mixer: mixer, view: view).transition(.opacity)
            }
            if let group = view.group { GroupEditor(group: group, sound: sound, buds: buds, mixer: mixer, view: view).transition(.opacity) }
            microphone
            if view.open == Self.inputRow { InputOptions(input: input).transition(.opacity) }
            alertRow
        }
        .panelSection(PanelStyle.rowPadding)
    }

    private static let inputRow = "input"

    private var output: some View {
        Following(mixer.state(output: sound.current?.uid ?? "")) { state in
            Following(sound.level) { output($0, state.settings) }
        }
    }

    private func output(_ level: SoundLevel, _ settings: SourceSettings) -> some View {
        let until = mixer.mutedUntil(MixEngine.everything)
        return SourceRow(id: MixEngine.everything, name: "Output", detail: until.map { MuteText.until($0) },
                         level: Binding(get: { level.heard }, set: sound.setVolume),
                         percent: level.percent, hasVolume: sound.hasVolume, muted: level.muted,
                         mute: sound.toggleMute, drag: sound.volumeDrag,
                         boost: (sound.isBoostOn, sound.strength, nil, sound.toggleBoost),
                         effects: (settings.hasEffects, settings.bypass), view: view) {
            RowSymbol(sound.current.map { buds.symbol(for: $0) } ?? "speaker.slash")
        } device: {
            MenuPill(title: mixer.currentGroup?.name ?? sound.current.map { buds.name(of: $0) } ?? "None",
                     symbol: mixer.currentGroup != nil ? "square.stack.3d.up" : sound.current.map { buds.symbol(for: $0) }, fills: true,
                     shows: contents(mixer.group ?? sound.current?.uid)) {
                ForEach(mixer.visibleOutputs) { device in
                    MenuCheck(buds.name(of: device), on: mixer.group == nil && device == sound.current) { mixer.select(device) }
                }
                Divider()
                ForEach(mixer.groups) { group in
                    MenuCheck(group.name, on: mixer.group == group.id) { mixer.select(group: group.id) }
                        .disabled(mixer.connected(group).isEmpty)
                }
                GroupMenuItems(mixer: mixer, view: view)
                Divider()
                Button("Sound Settings…") { AmpluraDelegate.openSoundSettings() }
            }
            .equatable()
        }
    }

    private func contents(_ choice: String?) -> MenuContents {
        .init(devices: sound.devices, hiddenDevices: sound.hidden, hidden: mixer.hiddenOutputs, groups: mixer.groups, choice: choice, buds: buds.title)
    }

    private var microphone: some View { Following(input.level, content: microphone) }

    private func microphone(_ level: SoundLevel) -> some View {
        SourceRow(id: Self.inputRow, name: "Microphone", detail: listeners, hasMeter: false,
                  level: Binding(get: { level.heard }, set: input.setVolume),
                  percent: level.percent, hasVolume: input.hasVolume, muted: level.muted,
                  symbol: ("mic.fill", "mic.slash.fill"), canMute: input.canMute, mute: input.toggleMute, drag: input.volumeDrag,
                  effects: (false, false), view: view) {
            RowSymbol("mic", tint: listeners == nil ? nil : .orange)
        } device: {
            MenuPill(title: input.current.map { buds.name(of: $0) } ?? "None", symbol: input.current.map { $0.inputSymbol }, fills: true,
                     shows: .init(devices: input.devices, choice: input.current?.uid, buds: buds.title)) {
                ForEach(input.devices) { device in
                    MenuCheck(buds.name(of: device), on: device == input.current) { input.select(device) }
                }
            }
            .equatable()
        }
    }

    private var alertRow: some View { Following(alerts.level, content: alertRow) }

    private func alertRow(_ level: SoundLevel) -> some View {
        SourceRow(id: "alerts", name: "Alerts", hasMeter: false,
                  level: Binding(get: { level.volume }, set: alerts.setVolume),
                  percent: level.percent, hasVolume: true, muted: false,
                  canMute: false, mute: {}, view: view) {
            RowSymbol("bell")
        } device: {
            MenuPill(title: alerts.current.map { buds.name(of: $0) } ?? "None", symbol: alerts.current.map { buds.symbol(for: $0) }, fills: true,
                     shows: contents(alerts.current?.uid)) {
                ForEach(mixer.visibleOutputs) { device in
                    MenuCheck(buds.name(of: device), on: device == alerts.current) { alerts.select(device) }
                }
            }
            .equatable()
        }
    }
}

/// Amplura's 3D sound for what the Mac plays, between the apps and the earbuds: one line with how
/// much of it is heard and a switch, and its choices under More. The same setting as in the output's
/// effects.
private struct SpatialSection: View {
    @ObservedObject var sound: SoundController
    @ObservedObject var mixer: Mixer
    @ObservedObject var view: MixerViewState
    static let id = "spatial"

    var body: some View {
        Following(mixer.state(output: sound.current?.uid ?? "")) { state in
            // While the earbuds make their own, Amplura's isn't used: only one at a time.
            let spatial = state.settings.spatial, byEarbuds = mixer.earbuds3D, on = spatial?.on == true && !byEarbuds
            VStack(spacing: PanelStyle.rowGap) {
                SourceRow(id: Self.id, name: "3D Sound", detail: Text(byEarbuds ? "Earbuds' 3D is on" : on ? spatial!.summary : "Off"),
                          dimmed: !on, hasMeter: false,
                          level: Binding(get: { spatial?.amount ?? 1 }, set: { value in choose { $0.amount = value; $0.on = value > 0.005 } }),
                          percent: Int(((spatial?.amount ?? 1) * 100).rounded()), hasVolume: true, muted: !on,
                          symbol: ("person.wave.2.fill", "person.wave.2"), canMute: false, mute: {},
                          toggle: RoundToggle(symbol: "cube.transparent", on: on, label: "3D Sound",
                                              help: byEarbuds ? "The earbuds' own 3D audio is on. Switching this on switches theirs off."
                                                  : on ? "3D Sound on: speakers around you" : "3D Sound off. Puts speakers around you when on.") {
                              if on { choose { $0.on = false } } else if let uid = sound.current?.uid { mixer.switchOn3D(output: uid) }
                          },
                          isOff: !on, effects: (active: on, bypassed: false), view: view) {
                    RowSymbol("cube.transparent")
                } device: {
                    Text("Speakers around you").font(.panelBody).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                if view.open == Self.id { options(spatial ?? .init(), on: on).transition(.opacity) }
            }
            .panelSection(PanelStyle.rowPadding)
        }
    }

    private func options(_ spatial: SourceSettings.Spatial, on: Bool) -> some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                ChoicePill(SourceSettings.Spatial.modes, picked: spatial.mode, width: 240) { i in choose { $0.mode = i } }
                ChoicePill(SourceSettings.Spatial.rooms, picked: spatial.room, width: 240) { i in choose { $0.room = i } }
                HStack(spacing: 10) {
                    Text("Bass").font(.panelBody).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { spatial.bass }, set: { value in choose { $0.bass = value.rounded() } }), in: -6...6)
                        .panelSlider().accessibilityLabel("3D bass")
                    Text(spatial.bass == 0 ? "As is" : String(format: "%+.0f dB", spatial.bass))
                        .font(.panelBody.monospacedDigit()).foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                }
                .frame(width: 240)
                Text(spatial.mode == 0 ? "Through Apple's HRTF, the way your head and ears hear each direction."
                                       : "Only the time and level between your ears: brighter, less coloured.")
                    .font(.panelBody).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(width: 240, alignment: .leading)
            }
            SpeakerMap(on: on, speakers: spatial.speakers) { i in choose { $0.speakers[i].toggle() } }
                .frame(width: 160, height: 140).frame(maxWidth: .infinity)
        }
        .padding(.leading, PanelStyle.iconColumn + PanelStyle.iconGap)
    }

    private func choose(_ change: (inout SourceSettings.Spatial) -> Void) {
        if let uid = sound.current?.uid { mixer.choose3D(output: uid, change) }
    }
}

/// Where the seven speakers are around you: front left and right, middle, sides and back. A click
/// on one switches it off or on.
private struct SpeakerMap: View {
    let on: Bool
    let speakers: [Bool]
    let toggle: (Int) -> Void
    private static let angles: [Double] = [-30, 30, 0, -90, 90, -150, 150]  // as Spatializer places them

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size, c = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2 - 10
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .frame(width: 2 * r, height: 2 * r).position(c)
                Image(systemName: "person.fill").font(.system(size: 18)).foregroundStyle(.secondary)
                    .position(c).accessibilityLabel("You")
                ForEach(Self.angles.indices, id: \.self) { i in
                    let a = Self.angles[i] * .pi / 180, playing = speakers.indices.contains(i) && speakers[i]
                    Button { toggle(i) } label: {
                        Circle()
                            .fill(playing && on ? Color.accentColor : Color.clear)
                            .overlay { Circle().strokeBorder(playing ? Color.accentColor : Color.secondary, lineWidth: 1.5) }
                            .frame(width: 12, height: 12)
                            .frame(width: 24, height: 24)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .opacity(on ? 1 : 0.4)
                    .help("\(SourceSettings.Spatial.speakerNames[i]): \(playing ? "on" : "off")")
                    .accessibilityLabel(SourceSettings.Spatial.speakerNames[i])
                    .accessibilityValue(playing ? "On" : "Off")
                    .position(x: c.x + r * sin(a), y: c.y - r * cos(a))
                }
            }
        }
        .animation(.snappy(duration: 0.2), value: on)
        .animation(.snappy(duration: 0.2), value: speakers)
    }
}

/// A system row's icon, the size of the apps' icons.
private struct RowSymbol: View {
    let symbol: String
    var tint: Color?
    init(_ symbol: String, tint: Color? = nil) { self.symbol = symbol; self.tint = tint }

    var body: some View {
        Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .accessibilityHidden(true)
    }
}

private struct GroupMenuItems: View {
    @ObservedObject var mixer: Mixer
    @ObservedObject var view: MixerViewState

    var body: some View {
        if let current = mixer.currentGroup { Button("Edit “\(current.name)”…") { edit(current) } }
        else if !mixer.groups.isEmpty { Menu("Edit Group") { ForEach(mixer.groups) { group in Button(group.name) { edit(group) } } } }
        Button("New Output Group…") { edit(OutputGroup(name: "")) }
    }

    private func edit(_ group: OutputGroup) {
        view.open = nil
        view.group = group
    }
}

/// Several outputs under one name, to play on together.
private struct GroupEditor: View {
    let group: OutputGroup
    @ObservedObject var sound: SoundController
    @ObservedObject var buds: BudsController
    @ObservedObject var mixer: Mixer
    @ObservedObject var view: MixerViewState

    private var isNew: Bool { !mixer.groups.contains { $0.id == group.id } }
    private var unplugged: [String] { group.members.filter { uid in !(sound.devices + sound.hidden).contains { $0.uid == uid } } }

    var body: some View {
        EffectsBox {
            BoxRow(title: "Output group", symbol: "square.stack.3d.up") {
                PillField(prompt: "Name", text: Binding(get: { view.group?.name ?? "" }, set: { view.group?.name = $0 })).frame(width: 180)
                if !isNew { CardIconButton(symbol: "trash", help: "Delete this group") { mixer.deleteGroup(group.id); view.group = nil } }
                Button("Cancel") { view.group = nil }.font(.panelBody).panelPillButton()
                Button("Save") { save() }.font(.panelBody).panelPillButton().disabled(group.members.count < 2)
            }
            ForEach(sound.devices + sound.hidden.filter { group.members.contains($0.uid) }) { device in
                let on = group.members.contains(device.uid)
                BoxRow(title: buds.name(of: device), symbol: buds.symbol(for: device)) {
                    if on, mixer.connected(group).first?.uid == device.uid {
                        Text("Leads the volume").font(.panelBody).foregroundStyle(.secondary)
                    }
                    MiniSwitch("Play on \(device.name)", on: on) { on in
                        if on {
                            if var current = view.group, !current.members.contains(device.uid) {
                                current.members.append(device.uid)
                                view.group = current
                            }
                        } else {
                            view.group?.members.removeAll { $0 == device.uid }
                        }
                    }
                }
            }
            ForEach(unplugged, id: \.self) { uid in
                let name = mixer.nameOfMissing(uid) ?? "Another output"
                BoxRow(title: name, subtitle: "Not connected", symbol: "speaker.slash") {
                    MiniSwitch("Play on \(name)", on: true) { on in if !on { view.group?.members.removeAll { $0 == uid } } }
                }
            }
            Text(sound.devices.count < 2 ? "Connect another output to play on both." : "They play together: the quicker ones wait for the slowest.")
                .font(.panelBody).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, PanelStyle.iconColumn + PanelStyle.iconGap)
                .padding(.bottom, 4)
        }
        .onExitCommand { view.group = nil }
    }

    private func save() {
        var new = group
        new.name = new.name.trimmingCharacters(in: .whitespaces)
        if new.name.isEmpty { new.name = mixer.connected(new).map { buds.name(of: $0) }.joined(separator: " + ") }
        mixer.saveGroup(new)
        if isNew { mixer.select(group: new.id) }
        view.group = nil
    }
}

private struct InputOptions: View {
    @ObservedObject var input: InputController

    var body: some View {
        EffectsBox {
            if let current = input.current { RateRow(device: current.id) }
            BoxRow(title: "Keep using the Mac's microphone", subtitle: "Earbuds sound worse while their own is in use", symbol: "earbuds") {
                MiniSwitch("Keep using the Mac's microphone", on: input.keepsMacMicrophone) { input.keepsMacMicrophone = $0 }
            }
        }
    }
}

final class DeviceRates: ObservableObject {
    @Published private(set) var current = 0.0
    @Published private(set) var choices: [Double] = []
    /// Another app, or Audio MIDI Setup, can change it as well.
    private var listener: PropertyListener?
    private var watched: AudioDeviceID?

    func read(_ device: AudioDeviceID) {
        current = CA.sampleRate(device) ?? 0
        choices = SampleRate.choices(device)
        guard watched != device else { return }
        watched = device
        listener = PropertyListener(device, CA.address(kAudioDevicePropertyNominalSampleRate), on: .main) { [weak self] in self?.read(device) }
    }

    func set(_ rate: Double, _ device: AudioDeviceID) {
        SampleRate.set(device, rate)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.watched == device else { return }
            self.read(device)
        }
    }
}

/// A device's sample rate, with the others it has.
struct RateRow: View {
    let device: AudioDeviceID
    @StateObject private var rates = DeviceRates()

    var body: some View {
        BoxRow(title: "Sample rate", symbol: "waveform") {
            if rates.choices.count > 1 {
                MenuPill(title: SampleRate.title(rates.current)) {
                    ForEach(rates.choices, id: \.self) { rate in
                        MenuCheck(SampleRate.title(rate), on: rate == rates.current) { rates.set(rate, device) }
                    }
                }
            } else {
                Text(rates.current > 0 ? SampleRate.title(rates.current) : "—").font(.panelBody).foregroundStyle(.secondary)
            }
        }
        .onChange(of: device, initial: true) { rates.read(device) }
    }
}

// MARK: - Apps

private struct AppsSection: View {
    @ObservedObject var mixer: Mixer
    @ObservedObject var view: MixerViewState

    var body: some View {
        VStack(spacing: PanelStyle.rowGap) {
            SectionHeading(title: "Applications", symbol: "square.grid.2x2", device: "Play on")
            if mixer.rows.isEmpty {
                Text("Apps show up here when they play.").font(.panelBody).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: Grid.row)
                    .padding(.leading, PanelStyle.iconColumn + PanelStyle.iconGap)
            }
            ForEach(mixer.rows) { row in
                VStack(spacing: PanelStyle.rowGap) {
                    AppRow(row: row, state: mixer.state(app: row.id), mixer: mixer, view: view)
                    if view.open == row.id { EffectsArea(source: .app(row), mixer: mixer, view: view).transition(.opacity) }
                }
                .transition(.opacity)
            }
        }
        .panelSection(PanelStyle.rowPadding)
    }
}

private struct AppRow: View {
    let row: Mixer.Row
    @ObservedObject var state: SourceState
    @ObservedObject var mixer: Mixer
    @ObservedObject var view: MixerViewState
    @ObservedObject private var buds = AppModel.shared.buds
    @ObservedObject private var sound = SoundController.shared

    private var settings: SourceSettings { state.settings }
    private var silent: Bool { settings.muted || mixer.timedMutes[row.id] != nil }
    private var isLoud: Bool { settings.overdrive.on && !settings.bypass }

    private var detail: Text? {
        if let until = mixer.timedMutes[row.id] { return MuteText.until(until) }
        if settings.leaveAlone { return Text("Left alone") }
        if mixer.quieted.contains(row.id) { return Text("Quieter for now") }
        if mixer.leaving.contains(row.id) { return Text("Until it stops") }
        if isWaiting { return Text("On the Mac's output") }
        return nil
    }

    var body: some View {
        SourceRow(id: row.id, name: row.name, detail: detail, dimmed: !row.isPlaying,
                  level: Binding(get: { silent ? 0 : settings.volume }, set: { value in
                      if mixer.timedMutes[row.id] != nil { mixer.endMute(row.id) }
                      mixer.edit(app: row.id) { $0.volume = value; if value > 0 { $0.muted = false } }
                  }),
                  percent: silent ? 0 : Int((settings.level * 100).rounded()), hasVolume: !settings.leaveAlone, muted: silent,
                  canMute: !settings.leaveAlone, mute: {
                      if mixer.timedMutes[row.id] != nil { mixer.endMute(row.id) } else { mixer.edit(app: row.id) { $0.muted.toggle() } }
                  },
                  boost: settings.leaveAlone ? nil : (isLoud, SoundController.shared.strength, settings.overdrive.times, {
                      let on = !isLoud
                      // Effects that are off for now come back with it, as it's one of them.
                      mixer.edit(app: row.id) { $0.overdrive.on = on; if on { $0.bypass = false } }
                  }),
                  reset: settings.leaveAlone ? nil : {
                      if mixer.timedMutes[row.id] != nil { mixer.endMute(row.id) }
                      mixer.edit(app: row.id) { $0.volume = 1; $0.muted = false; $0.overdrive.on = false }
                  },
                  effects: (settings.hasEffects, settings.bypass),
                  corner: row.isFavorite ? ("xmark", "Remove from the list", { mixer.remove(row.id) }) : ("pin", "Keep in the list", { mixer.toggleFavorite(row) }),
                  view: view) {
            Image(nsImage: AppIcon.image(row.path)).resizable().interpolation(.high).accessibilityHidden(true)
        } device: {
            MenuPill(title: title, symbol: symbol, fills: true, dimmed: isWaiting,
                     shows: .init(devices: sound.devices, hidden: mixer.hiddenOutputs, groups: mixer.groups,
                                  choice: settings.route, buds: buds.title)) {
                MenuCheck("Same as the Mac", on: settings.route == nil) { mixer.edit(app: row.id) { $0.route = nil } }
                Divider()
                ForEach(mixer.visibleOutputs) { device in
                    MenuCheck(buds.name(of: device), on: settings.route == device.uid) { mixer.edit(app: row.id) { $0.route = device.uid } }
                }
                if let missing { MenuCheck("\(missing) (not connected)", on: true) {} }
                if !mixer.groups.isEmpty {
                    Divider()
                    ForEach(mixer.groups) { group in
                        MenuCheck(group.name, on: settings.route == group.id) { mixer.edit(app: row.id) { $0.route = group.id } }
                    }
                }
            }
            .equatable()
            .disabled(settings.leaveAlone)
            .help(isWaiting ? "\(title) isn't connected. Until it is, \(row.name) plays where the Mac plays." : "")
        }
        .contextMenu { AppOptions(row: row, mixer: mixer) }
    }

    private var target: SoundDevice? { mixer.route(settings).first }
    /// The output or the group it's meant to play on isn't connected.
    private var isWaiting: Bool { settings.route != nil && target == nil }
    /// What that output is called.
    private var missing: String? {
        guard isWaiting, let route = settings.route, !mixer.groups.contains(where: { $0.id == route }) else { return nil }
        return mixer.nameOfMissing(route) ?? "Another output"
    }

    private var title: String {
        guard let route = settings.route else { return "Same as the Mac" }
        if let group = mixer.groups.first(where: { $0.id == route }) { return group.name }
        return target.map { buds.name(of: $0) } ?? missing ?? ""
    }

    private var symbol: String {
        guard let route = settings.route else { return "arrow.turn.down.right" }
        if mixer.groups.contains(where: { $0.id == route }) { return "square.stack.3d.up" }
        return target.map { buds.symbol(for: $0) } ?? "speaker.slash"
    }
}

struct AppOptions: View {
    let row: Mixer.Row
    @ObservedObject var mixer: Mixer

    var body: some View {
        Following(mixer.state(app: row.id)) { items($0.settings) }
    }

    @ViewBuilder private func items(_ settings: SourceSettings) -> some View {
        Button(row.isFavorite ? "Remove from the List" : "Keep in the List") { mixer.toggleFavorite(row) }
        if row.isFavorite {
            Button("Move Up") { mixer.moveFavorite(row.id, by: -1) }.disabled(mixer.favorites.first?.id == row.id)
            Button("Move Down") { mixer.moveFavorite(row.id, by: 1) }.disabled(mixer.favorites.last?.id == row.id)
        }
        Divider()
        MenuCheck("Quieter While Others Play", on: settings.stepsBack) { mixer.edit(app: row.id) { $0.stepsBack.toggle() } }.disabled(settings.leaveAlone)
        MenuCheck("Effects Off for Now", on: settings.bypass) { mixer.edit(app: row.id) { $0.bypass.toggle() } }
        MenuCheck("Leave This App Alone", on: settings.leaveAlone) { mixer.edit(app: row.id) { $0.leaveAlone.toggle() } }
        Divider()
        Button("Reset") { mixer.edit(app: row.id) { $0 = SourceSettings() } }.disabled(settings == SourceSettings())
    }
}

enum MuteText {
    /// Counts down by itself.
    static func until(_ date: Date) -> Text { Text("Muted for \(Text(timerInterval: min(Date(), date)...date, countsDown: true))") }
}

// MARK: - Footer

/// The apps the list always has, to take out with a click, and others to add.
private struct AddAppMenu: View {
    @ObservedObject var mixer: Mixer
    /// Looked up when the menu shows up, when the pointer comes to it and when apps open or quit, not
    /// each time the mixer changes.
    @StateObject private var open = OpenApps()

    private final class OpenApps: ObservableObject {
        @Published private(set) var list: [(name: String, path: String, id: String)] = []

        func look() {
            list = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
                .compactMap { app in app.bundleURL.map { (app.localizedName ?? $0.lastPathComponent, $0.path, app.bundleIdentifier ?? "") } }
                .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
        }
    }

    /// Running apps that aren't in the list yet.
    private var running: [(name: String, path: String, id: String)] {
        let known = Set(mixer.favorites.map(\.id))
        return open.list.filter { !known.contains($0.id) }
    }

    private static let launches = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)
        .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification))

    var body: some View {
        MenuPill(title: "Edit List", symbol: "checklist") {
            if !mixer.favorites.isEmpty {
                Section("Click to Remove") {
                    ForEach(mixer.favorites) { app in MenuCheck(app.name, on: true) { mixer.remove(app.id) } }
                }
            }
            Section("Click to Add") {
                ForEach(running, id: \.path) { app in Button(app.name) { mixer.addFavorite(path: app.path) } }
                Button("Other…") { choose() }
            }
        }
        .help("Choose which apps are always in the list")
        .onAppear { open.look() }
        .onHover { if $0 { open.look() } }
        .onReceive(Self.launches) { _ in open.look() }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        if AmpluraDelegate.choose(with: panel) == .OK, let url = panel.url { mixer.addFavorite(path: url.path) }
    }
}

private struct ConfigMenu: View {
    @ObservedObject var mixer: Mixer
    let saveAs: () -> Void

    var body: some View {
        MenuPill(title: "Quick Configs", symbol: "slider.horizontal.below.square.filled.and.square") {
            ForEach(mixer.configs) { config in Button(config.name) { mixer.apply(config) } }
            if !mixer.configs.isEmpty { Divider() }
            Button("Save This Setup…", action: saveAs)
            if !mixer.configs.isEmpty {
                Menu("Replace With This Setup") { ForEach(mixer.configs) { config in Button(config.name) { mixer.saveConfig(id: config.id) } } }
                Menu("Delete") { ForEach(mixer.configs) { config in Button(config.name) { mixer.deleteConfig(config.id) } } }
                Button("Names and Shortcuts…") { AmpluraDelegate.openSettings(.configs) }
            }
        }
        .help("Save devices, volumes, apps and effects together, and go back to them with a click")
    }
}

/// Records the whole Mac; single apps have it in their options.
private struct RecordButton: View {
    @ObservedObject var mixer: Mixer
    @ObservedObject private var recorder = Recorder.shared

    var body: some View {
        HStack(spacing: 8) {
            if recorder.isRecording {
                Circle().fill(.red).frame(width: 7, height: 7)
                TimelineView(.periodic(from: recorder.began, by: 1)) { time in
                    HStack(spacing: 6) {
                        Text(recorder.name).font(.panelBody).truncationMode(.middle)
                        Text(Self.clock(time.date.timeIntervalSince(recorder.began))).font(.panelBody.monospacedDigit()).fixedSize()
                    }
                }
                Button("Stop") { recorder.stop() }.font(.panelBody).panelPillButton().fixedSize()
            } else if recorder.last != nil {
                message(recorder.problem ?? "Saved in Music")
                Button("Show") { recorder.reveal(); recorder.dismiss() }.font(.panelBody).panelPillButton().fixedSize()
                CardIconButton(symbol: "xmark", help: "Done") { recorder.dismiss() }
            } else {
                if let problem = recorder.problem { message(problem) }
                Button { mixer.record(MixEngine.everything) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "record.circle").font(.system(size: 10, weight: .semibold)).foregroundStyle(.red)
                        Text("Record")
                    }
                }
                .font(.panelBody).panelPillButton().fixedSize()
                .help("Record what the Mac plays to a file. The microphone isn't in it.")
            }
        }
        .lineLimit(1)
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.panelBody).foregroundStyle(.secondary).help(text)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

// MARK: - Scrolling

extension View {
    /// Scrolling over a slider moves it, as in Control Center.
    func scrollAdjusts(_ value: Double, enabled: Bool = true, set: @escaping (Double) -> Void) -> some View {
        modifier(ScrollAdjusts(value: value, enabled: enabled, set: set))
    }
}

private struct ScrollAdjusts: ViewModifier {
    let value: Double
    let enabled: Bool
    let set: (Double) -> Void
    @Environment(\.isShown) private var isShown
    func body(content: Content) -> some View { content.background(ScrollCatcher(value: value, enabled: enabled && isShown, set: set)) }
}

/// The big and the small panel lie in the same place; only one of them shows.
private struct IsShown: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var isShown: Bool {
        get { self[IsShown.self] }
        set { self[IsShown.self] = newValue }
    }
}

private struct ScrollCatcher: NSViewRepresentable {
    let value: Double
    let enabled: Bool
    let set: (Double) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.value = value; view.enabled = enabled; view.set = set }
    static func dismantleNSView(_ view: Catcher, coordinator: ()) { view.stop() }

    final class Catcher: NSView {
        var value = 0.0, enabled = true
        var set: (Double) -> Void = { _ in }
        private var monitor: Any?
        /// The gesture began here. One that began on the list keeps scrolling the list.
        private var mine = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] in self?.handle($0) ?? $0 }
        }

        func stop() { monitor.map(NSEvent.removeMonitor); monitor = nil }

        /// Nil when it was for this slider.
        private func handle(_ event: NSEvent) -> NSEvent? {
            guard enabled, event.window === window else { return event }
            // What's visible can be more than the view itself, or less when it's scrolled halfway out.
            let inside = bounds.intersection(visibleRect).contains(convert(event.locationInWindow, from: nil))
            let isWheel = event.phase == [] && event.momentumPhase == []
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) { mine = inside }
            guard isWheel ? inside : mine else { return event }
            guard event.momentumPhase == [] else { return nil }  // no coasting past where the fingers stopped
            // Up and right are louder, whichever way pages scroll.
            let delta = Double(event.scrollingDeltaY - event.scrollingDeltaX) * (event.isDirectionInvertedFromDevice ? -1 : 1)
            guard delta != 0 else { return nil }
            let new = min(1, max(0, value + delta * (event.hasPreciseScrollingDeltas ? 0.003 : 0.02)))
            if new != value { value = new; set(new) }
            return nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

// MARK: - Meters

/// A thin bar that shows how loud a source is. It's drawn by Core Animation, so 30 changes a second
/// cost next to nothing.
private struct LevelMeter: NSViewRepresentable {
    let id: String?

    func makeNSView(context: Context) -> MeterView { MeterView() }
    func updateNSView(_ view: MeterView, context: Context) { view.source = id }
    static func dismantleNSView(_ view: MeterView, coordinator: ()) { MeterHub.shared.remove(view) }
}

final class MeterView: NSView {
    var source: String? {
        didSet {
            isHidden = source == nil
            if source == nil { MeterHub.shared.remove(self) } else { MeterHub.shared.add(self) }
        }
    }
    private let track = CALayer(), fill = CALayer()
    private var shown: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for part in [track, fill] { part.cornerCurve = .continuous; layer?.addSublayer(part) }
        setAccessibilityHidden(true)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        draw(level: shown)
    }

    /// Falls slower than it rises, so it can be followed by eye.
    func show(_ level: Float) {
        let db = 20 * log10(max(level, 1e-5)), now = CGFloat(min(1, max(0, (db + 54) / 54)))
        let next = max(now, shown - 0.06)
        guard abs(next - shown) > 0.004 || next == 0 && shown != 0 else { return }
        draw(level: next)
    }

    private func draw(level: CGFloat) {
        shown = level
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
            fill.backgroundColor = NSColor.controlAccentColor.cgColor
        }
        let radius = bounds.width / 2
        track.frame = bounds
        fill.frame = NSRect(x: 0, y: 0, width: bounds.width, height: level <= 0.01 ? 0 : max(bounds.width, bounds.height * level))
        track.cornerRadius = radius
        fill.cornerRadius = radius
        CATransaction.commit()
    }
}

/// Reads the levels for all meters, only while there are any.
final class MeterHub {
    static let shared = MeterHub()
    private let views = NSHashTable<MeterView>.weakObjects()
    private var timer: Timer?

    /// The big panel is showing.
    var runs = false { didSet { if runs != oldValue { update() } } }

    func add(_ view: MeterView) { views.add(view); update() }
    func remove(_ view: MeterView) { views.remove(view); update() }

    private func update() {
        guard runs, !views.allObjects.isEmpty else { timer?.invalidate(); timer = nil; return }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let levels = Mixer.shared.engine.readLevels()
        Mixer.shared.engine.resetLevels()
        for view in views.allObjects { if let id = view.source { view.show(levels[id] ?? 0) } }
    }
}
