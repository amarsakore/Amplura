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
                    if budsHere { budsSection }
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

    /// The buds' controls in two columns, with the headings and rows of the other sections.
    private var budsSection: some View {
        let connected = buds.link == .connected, extra = switches
        return HStack(alignment: .top, spacing: 2 * PanelStyle.inset) {
            VStack(spacing: 8) {
                HStack(spacing: PanelStyle.iconGap) {
                    RowSymbol(buds.symbol).frame(width: PanelStyle.iconColumn)
                    Text(buds.isHeadphones ? "Headphones" : "Earbuds").font(.popoverHeading)
                    Spacer(minLength: 0)
                }
                .frame(height: Grid.button)
                BudsControls(buds: buds, mainOnly: true)
                if connected { MoreControls(buds: buds, spacing: 4, part: .lowLatency, switches: extra.left) }
            }
            if connected { MoreControls(buds: buds, spacing: 4, part: [.equalizer, .rest], switches: extra.right) }
        }
        .environment(\.cardsAreRows, true)
        .padding(.horizontal, PanelStyle.inset)
        .padding(.vertical, PanelStyle.sectionPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .transition(.opacity)
    }

    /// The switches these buds have, spread so both columns end on one line. One that would leave a
    /// gap stays in Settings, where they all are.
    private var switches: (left: [BudsSwitch], right: [BudsSwitch]) {
        let row: CGFloat = 36
        var left: CGFloat = 56, right: CGFloat = row  // the heading and the batteries; Release to phone
        if buds.supports(.noiseControl) { left += 46 + (buds.availableLevels.isEmpty ? 0 : 38) }
        if buds.supports(.lowLatency) { left += row }
        if buds.supports(.equalizer) { right += 64 }
        for feature in [DeviceFeature.findBuds, .gestures] where buds.supports(feature) { right += row }
        var now: (left: [BudsSwitch], right: [BudsSwitch]) = ([], []), best = now, gap = abs(left - right)
        for setting in [BudsSwitch.spatialAudio, .bassBoost, .wearDetection, .vocalEnhance, .smartVolume] where buds.switches[setting] != nil {
            if left <= right + 8 { now.left.append(setting); left += row } else { now.right.append(setting); right += row }
            if abs(left - right) <= gap + 8 { best = now; gap = min(gap, abs(left - right)) }
        }
        return best
    }

    private var footer: some View {
        HStack(spacing: 8) {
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
        .overlay { if !view.naming { RecordButton(mixer: mixer) } }
        .padding(.horizontal, PanelStyle.inset)
        .padding(.vertical, PanelStyle.sectionPadding)
        .cardSurface()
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
    @StateObject private var measured = Measured()

    private final class Measured: ObservableObject { @Published var height: CGFloat = 0 }

    var body: some View {
        let inner = content().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured.height = $0 }
        if measured.height > room {
            ScrollView { inner }.scrollIndicators(.automatic).frame(height: room)
        } else {
            inner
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
    static let row: CGFloat = 32
    static let button = PanelStyle.roundButton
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
                Text(title).font(.popoverHeading).frame(width: Grid.name, alignment: .leading)
                // Over the slider, which starts after the mute button.
                caption("Volume").frame(width: Grid.slider, alignment: .leading).padding(.leading, Grid.button + 4)
                Spacer().frame(width: Grid.percent)
                caption("Boost").fixedSize().frame(width: Grid.button)
                caption(device).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10)
                caption(effects ? "FX" : "").frame(width: Grid.button)
            }
        }
        .frame(height: Grid.button)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.popoverBody).foregroundStyle(.secondary)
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
    var boost: (on: Bool, strength: BoostStrength, toggle: () -> Void)? = nil
    var effects: (active: Bool, bypassed: Bool)? = nil
    @ObservedObject var view: MixerViewState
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
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.popoverBody).lineLimit(1).truncationMode(.tail)
                        .foregroundStyle(dimmed ? .secondary : .primary)
                    if let detail { detail.font(.popoverBody.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1) }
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
                        } else { Color.clear }
                    }
                    .frame(width: Grid.button, height: Grid.button)
                    Slider(value: level, in: 0...1, onEditingChanged: drag)
                        .panelSlider()
                        .scrollAdjusts(level.wrappedValue, enabled: hasVolume) { level.wrappedValue = $0 }
                        .disabled(!hasVolume)
                        .frame(width: Grid.slider)
                        .accessibilityLabel("\(name) volume")
                }
                Text(hasVolume ? "\(percent)%" : "—").font(.popoverBody.monospacedDigit())
                    .foregroundStyle(percent > 100 ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                    .frame(width: Grid.percent, alignment: .trailing)
                Group {
                    if let boost { BoostButton(on: boost.on, strength: boost.strength, action: boost.toggle) } else { Color.clear }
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
    /// What the items show. Where it's given, the pill is made anew only when that changes: a menu is
    /// too much work for every step of the slider beside it.
    var shows: MenuContents? = nil
    @ViewBuilder let items: () -> Items
    @StateObject private var hover = RowHover()

    var body: some View {
        Menu { items() } label: {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).frame(width: 14) }
                Text(title).font(.popoverBody).lineLimit(1).truncationMode(.tail)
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
    var hidden: Set<String> = []
    var groups: [OutputGroup] = []
    var choice: String?
    var buds = ""
}

extension MenuPill: Equatable {
    static func == (a: Self, b: Self) -> Bool {
        a.shows != nil && a.shows == b.shows && a.title == b.title && a.symbol == b.symbol && a.fills == b.fills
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
            Button("Cancel", action: cancel).font(.popoverLabel).panelPillButton().fixedSize()
            Button("Save", action: save).font(.popoverLabel).panelPillButton().fixedSize()
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear { focused = true }
    }
}

struct PillField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(.popoverBody)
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
        Card {
            VStack(spacing: 4) {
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
        }
    }

    private static let inputRow = "input"

    private var output: some View {
        Following(mixer.state(output: sound.current?.uid ?? "")) { state in
            Following(sound.level) { output($0, state.settings) }
        }
    }

    private func output(_ level: SoundLevel, _ settings: SourceSettings) -> some View {
        let until = mixer.timedMutes[MixEngine.everything]
        return SourceRow(id: MixEngine.everything, name: "Output", detail: until.map { MuteText.until($0) },
                         level: Binding(get: { level.heard }, set: sound.setVolume),
                         percent: level.percent, hasVolume: sound.hasVolume, muted: level.muted,
                         mute: sound.toggleMute, drag: sound.volumeDrag,
                         boost: (sound.isBoostOn, sound.strength, sound.toggleBoost),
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
        .init(devices: sound.devices + sound.loopbacks, hidden: mixer.hiddenOutputs, groups: mixer.groups, choice: choice, buds: buds.title)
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

    var body: some View {
        EffectsBox {
            BoxRow(title: "Output group", symbol: "square.stack.3d.up") {
                PillField(prompt: "Name", text: Binding(get: { view.group?.name ?? "" }, set: { view.group?.name = $0 })).frame(width: 180)
                if !isNew { CardIconButton(symbol: "trash", help: "Delete this group") { mixer.deleteGroup(group.id); view.group = nil } }
                Button("Cancel") { view.group = nil }.font(.popoverLabel).panelPillButton()
                Button("Save") { save() }.font(.popoverLabel).panelPillButton().disabled(group.members.count < 2)
            }
            ForEach(sound.devices + sound.loopbacks) { device in
                let on = group.members.contains(device.uid)
                BoxRow(title: buds.name(of: device), symbol: buds.symbol(for: device)) {
                    if on, mixer.connected(group).first?.uid == device.uid {
                        Text("Leads the volume").font(.popoverBody).foregroundStyle(.secondary)
                    }
                    MiniSwitch("Play on \(device.name)", on: on) { on in
                        if on { view.group?.members.append(device.uid) } else { view.group?.members.removeAll { $0 == device.uid } }
                    }
                }
            }
            Text(sound.devices.count + sound.loopbacks.count < 2 ? "Connect another output to play on both." : "They play together: the quicker ones wait for the slowest.")
                .font(.popoverBody).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, PanelStyle.iconColumn + PanelStyle.iconGap)
                .padding(.bottom, 4)
        }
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

/// A device's sample rate, with the others it has.
struct RateRow: View {
    let device: AudioDeviceID
    @StateObject private var rates = Rates()

    private final class Rates: ObservableObject {
        @Published var current = 0.0
        @Published var choices: [Double] = []
        func read(_ device: AudioDeviceID) { current = CA.sampleRate(device) ?? 0; choices = SampleRate.choices(device) }
    }

    var body: some View {
        BoxRow(title: "Sample rate", symbol: "waveform") {
            if rates.choices.count > 1 {
                MenuPill(title: SampleRate.title(rates.current)) {
                    ForEach(rates.choices, id: \.self) { rate in
                        MenuCheck(SampleRate.title(rate), on: rate == rates.current) {
                            SampleRate.set(device, rate)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { rates.read(device) }
                        }
                    }
                }
            } else {
                Text(SampleRate.title(rates.current)).font(.popoverBody).foregroundStyle(.secondary)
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
        Card {
            VStack(spacing: 4) {
                SectionHeading(title: "Applications", symbol: "square.grid.2x2", device: "Play on")
                if mixer.rows.isEmpty {
                    Text("Apps show up here when they play.").font(.popoverBody).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: Grid.row)
                        .padding(.leading, PanelStyle.iconColumn + PanelStyle.iconGap)
                }
                ForEach(mixer.rows) { row in
                    VStack(spacing: 4) {
                        AppRow(row: row, state: mixer.state(app: row.id), mixer: mixer, view: view)
                        if view.open == row.id { EffectsArea(source: .app(row), mixer: mixer, view: view).transition(.opacity) }
                    }
                    .transition(.opacity)
                }
            }
        }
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

    private var detail: Text? {
        if let until = mixer.timedMutes[row.id] { return MuteText.until(until) }
        if settings.leaveAlone { return Text("Left alone") }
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
                  boost: settings.leaveAlone ? nil : (settings.boost, SoundController.shared.strength, { mixer.edit(app: row.id) { $0.boost.toggle() } }),
                  effects: (settings.hasEffects, settings.bypass), view: view) {
            Image(nsImage: AppIcon.image(row.path)).resizable().interpolation(.high).accessibilityHidden(true)
        } device: {
            MenuPill(title: title, symbol: symbol, fills: true,
                     shows: .init(devices: sound.devices + sound.loopbacks, hidden: mixer.hiddenOutputs, groups: mixer.groups,
                                  choice: settings.route, buds: buds.title)) {
                MenuCheck("Same as the Mac", on: settings.route == nil) { mixer.edit(app: row.id) { $0.route = nil } }
                Divider()
                ForEach(mixer.visibleOutputs) { device in
                    MenuCheck(buds.name(of: device), on: settings.route == device.uid) { mixer.edit(app: row.id) { $0.route = device.uid } }
                }
                if !mixer.groups.isEmpty {
                    Divider()
                    ForEach(mixer.groups) { group in
                        MenuCheck(group.name, on: settings.route == group.id) { mixer.edit(app: row.id) { $0.route = group.id } }
                    }
                }
                if !sound.loopbacks.isEmpty {
                    Divider()
                    Menu("To Other Apps") {
                        ForEach(sound.loopbacks) { device in
                            MenuCheck(device.name, on: settings.route == device.uid) { mixer.edit(app: row.id) { $0.route = device.uid } }
                        }
                    }
                }
            }
            .equatable()
            .disabled(settings.leaveAlone)
        }
        .contextMenu { AppOptions(row: row, mixer: mixer) }
    }

    private var target: SoundDevice? { mixer.route(settings).first }

    private var title: String {
        guard let route = settings.route else { return "Same as the Mac" }
        if let group = mixer.groups.first(where: { $0.id == route }) { return group.name }
        return target.map { buds.name(of: $0) } ?? "Not connected"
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
        Button(row.isFavorite ? "Remove from Favorites" : "Keep in the List") { mixer.toggleFavorite(row) }
        if row.isFavorite {
            Button("Move Up") { mixer.moveFavorite(row.id, by: -1) }.disabled(mixer.favorites.first?.id == row.id)
            Button("Move Down") { mixer.moveFavorite(row.id, by: 1) }.disabled(mixer.favorites.last?.id == row.id)
        }
        Divider()
        MenuCheck("Bypass Effects", on: settings.bypass) { mixer.edit(app: row.id) { $0.bypass.toggle() } }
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

private struct AddAppMenu: View {
    @ObservedObject var mixer: Mixer

    /// Running apps that aren't in the list yet.
    private var running: [(name: String, path: String)] {
        let known = Set(mixer.favorites.map(\.id))
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !known.contains($0.bundleIdentifier ?? "") }
            .compactMap { app in app.bundleURL.map { (app.localizedName ?? $0.lastPathComponent, $0.path) } }
            .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }

    var body: some View {
        MenuPill(title: "Add App", symbol: "plus") {
            ForEach(running, id: \.path) { app in Button(app.name) { mixer.addFavorite(path: app.path) } }
            Divider()
            Button("Other…") { choose() }
        }
        .help("Keep an app in the list, whether or not it's playing")
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { mixer.addFavorite(path: url.path) }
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
                Menu("Replace With This Setup") { ForEach(mixer.configs) { config in Button(config.name) { mixer.saveConfig(name: config.name) } } }
                Menu("Delete") { ForEach(mixer.configs) { config in Button(config.name) { mixer.deleteConfig(config.id) } } }
                Button("Names and Shortcuts…") { AmpluraDelegate.openSettings() }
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
                    Text("\(recorder.name)  \(Self.clock(time.date.timeIntervalSince(recorder.began)))").font(.popoverBody.monospacedDigit())
                }
                Button("Stop") { recorder.stop() }.font(.popoverLabel).panelPillButton()
            } else if recorder.last != nil {
                Text("Saved in Music").font(.popoverBody).foregroundStyle(.secondary)
                Button("Show") { recorder.reveal(); recorder.dismiss() }.font(.popoverLabel).panelPillButton()
                CardIconButton(symbol: "xmark", help: "Done") { recorder.dismiss() }
            } else {
                if let problem = recorder.problem { Text(problem).font(.popoverBody).foregroundStyle(.secondary) }
                Button { mixer.record(MixEngine.everything) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "record.circle").font(.system(size: 10, weight: .semibold)).foregroundStyle(.red)
                        Text("Record")
                    }
                }
                .font(.popoverLabel).panelPillButton()
                .help("Record what the Mac plays to a file. The microphone isn't in it.")
            }
        }
        .lineLimit(1)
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
    var source: String? { didSet { isHidden = source == nil; MeterHub.shared.add(self) } }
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
