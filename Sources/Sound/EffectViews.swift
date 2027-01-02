import AppKit
import AudioToolbox
import CoreAudioKit
import SwiftUI

/// Where effects are unfolded under a row: a soft field that keeps to the panel's grid.
struct EffectsBox<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 4) { content() }
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)).padding(.horizontal, -6))
            .padding(.vertical, 2)
    }
}

/// One thing to set: what it is on the left, the controls on the right.
struct BoxRow<Leading: View, Controls: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let controls: () -> Controls

    var body: some View {
        HStack(spacing: PanelStyle.iconGap) {
            leading().frame(width: PanelStyle.iconColumn)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.panelBody).lineLimit(1)
                if let subtitle { Text(subtitle).font(.panelBody).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) { controls() }.fixedSize(horizontal: true, vertical: false)
        }
        .frame(minHeight: 30)
    }
}

extension BoxRow where Leading == AnyView {
    init(title: String, subtitle: String? = nil, symbol: String, @ViewBuilder controls: @escaping () -> Controls) {
        self.init(title: title, subtitle: subtitle, leading: {
            AnyView(Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true))
        }, controls: controls)
    }
}

/// A few choices side by side, as wide as the sliders around it.
struct ChoicePill: View {
    static let width: CGFloat = 170
    /// For a row without the button at the end.
    static let wide = width + 8 + PanelStyle.button
    private struct Choice: Identifiable, Hashable { let id: Int, title: String }
    private let choices: [Choice]
    let picked: Int
    let width: CGFloat
    let pick: (Int) -> Void

    init(_ titles: [String], picked: Int, width: CGFloat = Self.width, pick: @escaping (Int) -> Void) {
        self.width = width
        choices = titles.enumerated().map { Choice(id: $0.offset, title: $0.element) }
        self.picked = picked
        self.pick = pick
    }

    var body: some View {
        LiquidSegmented(items: choices, selection: choices.indices.contains(picked) ? choices[picked] : nil, height: 18,
                        onSelect: { pick($0.id) }) { choice, selected in
            Text(choice.title).font(.panelBody)
                .foregroundStyle(selected ? Color.primary : Color.quiet)
                .lineLimit(1)
        }
        .frame(width: width)
    }
}

struct MiniSwitch: View {
    let label: String
    let on: Bool
    let set: (Bool) -> Void

    init(_ label: String, on: Bool, set: @escaping (Bool) -> Void) { self.label = label; self.on = on; self.set = set }

    var body: some View {
        Toggle(label, isOn: Binding(get: { on }, set: set)).panelSwitch()
    }
}

// MARK: - The effects of one source

struct EffectsArea: View {
    enum Source {
        case app(Mixer.Row), output(SoundDevice)

        var id: String {
            switch self {
            case .app(let row): row.id
            case .output: MixEngine.everything
            }
        }
    }

    let source: Source
    @ObservedObject private var state: SourceState
    @ObservedObject var mixer: Mixer
    @ObservedObject var view: MixerViewState
    @ObservedObject private var recorder = Recorder.shared

    init(source: Source, mixer: Mixer, view: MixerViewState) {
        self.source = source
        self.mixer = mixer
        self.view = view
        switch source {
        case .app(let row): state = mixer.state(app: row.id)
        case .output(let device): state = mixer.state(output: device.uid)
        }
    }

    private var settings: SourceSettings { state.settings }

    private func edit(_ change: @escaping (inout SourceSettings) -> Void) {
        switch source {
        case .app(let row): mixer.edit(app: row.id, change)
        case .output(let device): mixer.editOutput(device.uid, change)
        }
    }

    var body: some View {
        EffectsBox {
            if case .output(let device) = source {
                RateRow(device: device.id)
                volumeRows(device)
                BoxRow(title: "Fuller sound at low volume", subtitle: "More bass and treble the lower it plays") {
                    MiniSwitch("Fuller sound at low volume", on: settings.fullSound) { on in edit { $0.fullSound = on } }
                } controls: { EmptyView() }
            } else {
                overdrive
            }
            equalizer
            if onHeadphones { spatialRow(settings.spatial) }  // there for headphones, like the equalizer: off until it's switched on
            if let headphones = settings.headphones { headphoneRow(headphones) }
            if view.searching {
                HeadphoneSearch { profile in edit { $0.headphones = profile }; view.searching = false }
                    .onExitCommand { view.searching = false }
            }
            if let even = settings.even { evenRow(even) }
            if let crossfeed = settings.crossfeed { crossfeedRow(crossfeed) }
            if let width = settings.width { widthRow(width) }
            if let balance = settings.balance { balanceRow(balance) }
            ForEach(settings.units) { unit in unitRow(unit) }
            actions
        }
        .opacity(settings.leaveAlone ? 0.5 : 1)
    }

    // MARK: Volume

    /// What can be done where an output's own volume is missing or does nothing.
    @ViewBuilder private func volumeRows(_ device: SoundDevice) -> some View {
        let sound = SoundController.shared, isSoft = sound.soft(device).volume
        if device.isPluggedIn, settings.softVolume || !isSoft {
            BoxRow(title: "Use Amplura's volume", subtitle: "If this device's own volume does nothing") {
                MiniSwitch("Use Amplura's volume", on: settings.softVolume) { sound.setSoftVolume(device, $0) }
            } controls: { EmptyView() }
        }
        if isSoft { VolumeKeysRow() }
    }

    // MARK: Overdrive

    private var overdrive: some View {
        BoxRow(title: "Extra loud", subtitle: "For an app that plays too quietly") {
            MiniSwitch("Extra loud", on: settings.overdrive.on) { on in edit { $0.overdrive.on = on } }
        } controls: {
            ChoicePill(["1×", "2×", "3×", "4×"], picked: settings.overdrive.on ? settings.overdrive.times - 1 : 0, width: ChoicePill.wide) { i in
                edit { $0.overdrive = .init(on: i > 0, times: max(2, i + 1)) }
            }
        }
    }

    // MARK: Equalizer

    @ViewBuilder private var equalizer: some View {
        let eq = settings.equalizer
        BoxRow(title: "Equalizer") {
            MiniSwitch("Equalizer", on: eq.on) { on in edit { $0.equalizer.on = on } }
        } controls: {
            MenuPill(title: eq.preset ?? "Custom", symbol: "slider.vertical.3", fills: true) {
                ForEach(EQChoice.builtIn) { preset in
                    MenuCheck(preset.name, on: eq.preset == preset.name) { edit { $0.equalizer.use(preset) } }
                }
                if !mixer.presets.isEmpty {
                    Divider()
                    ForEach(mixer.presets) { preset in
                        MenuCheck(preset.name, on: eq.preset == preset.name) { edit { $0.equalizer.use(preset) } }
                    }
                    Menu("Delete Preset") { ForEach(mixer.presets) { preset in Button(preset.name) { mixer.deletePreset(preset.name) } } }
                }
            }
            .frame(width: ChoicePill.width)
            CardIconButton(symbol: view.banding ? "checkmark" : "pencil", help: view.banding ? "Done" : "Shape the bands",
                           tint: view.banding ? .accentColor : nil) { view.banding.toggle() }
        }
        if view.banding {
            EqualizerBands(eq: eq) { new in edit { $0.equalizer = new } } save: { name in
                let preset = mixer.savePreset(EQChoice(name: name, gains: eq.gains, preamp: eq.preamp))
                edit { $0.equalizer.use(preset) }
            }
            .padding(.leading, PanelStyle.iconColumn + PanelStyle.iconGap)
            .transition(.opacity)
        }
    }

    // MARK: Headphones, balance, plug-ins

    private func headphoneRow(_ headphones: HeadphoneProfile) -> some View {
        BoxRow(title: "Headphone EQ", subtitle: headphones.name) {
            MiniSwitch("Headphone EQ", on: headphones.on) { on in edit { $0.headphones?.on = on } }
        } controls: {
            Button("Change") { view.searching.toggle() }.font(.panelBody).panelPillButton()
            removeButton { edit { $0.headphones = nil }; view.searching = false }
        }
    }

    private func evenRow(_ even: SourceSettings.Even) -> some View {
        BoxRow(title: "Even volume", subtitle: "Softens loud parts, lifts quiet ones") {
            MiniSwitch("Even volume", on: even.on) { on in edit { $0.even?.on = on } }
        } controls: {
            ChoicePill(["Gentle", "Strong"], picked: even.strong ? 1 : 0) { i in edit { $0.even = .init(strong: i == 1) } }
            removeButton { edit { $0.even = nil } }
        }
    }

    private func crossfeedRow(_ crossfeed: SourceSettings.Crossfeed) -> some View {
        BoxRow(title: "Crossfeed", subtitle: "Headphones sound more like speakers") {
            MiniSwitch("Crossfeed", on: crossfeed.on) { on in edit { $0.crossfeed?.on = on } }
        } controls: {
            ChoicePill(["Light", "Medium", "Strong"], picked: crossfeed.strength - 1) { i in edit { $0.crossfeed = .init(strength: i + 1) } }
            removeButton { edit { $0.crossfeed = nil } }
        }
    }

    /// An app whose own 3D isn't used, as the one for everything, or the earbuds' own, already does it where it plays.
    private var coveredByEverything: Bool {
        guard case .app(let row) = source else { return false }
        return mixer.coveredBy3D.contains(row.id)
    }

    /// Whether this plays on headphones, where 3D Sound belongs.
    private var onHeadphones: Bool {
        switch source {
        case .output(let device): return mixer.isHeadphones(device)
        case .app:
            let route = mixer.route(settings), devices = route.isEmpty ? [SoundController.shared.current].compactMap { $0 } : route
            return !devices.isEmpty && devices.allSatisfy(mixer.isHeadphones)
        }
    }

    private func spatialRow(_ saved: SourceSettings.Spatial?) -> some View {
        var off = SourceSettings.Spatial()
        off.on = false
        let spatial = saved ?? off
        // The output's own is off while the earbuds make theirs; switching it on takes over from them.
        let output: String? = if case .output(let device) = source { device.uid } else { nil }
        let byEarbuds = output != nil && mixer.earbuds3D
        let subtitle = byEarbuds || coveredByEverything && mixer.earbuds3D ? "Off while the earbuds' own 3D audio is on"
            : coveredByEverything ? "Already on for everything in 3D Sound" : "Speakers around you, in your headphones"
        return BoxRow(title: "3D Sound", subtitle: subtitle) {
            MiniSwitch("3D Sound", on: spatial.on && !byEarbuds) { on in
                if on, let output { mixer.switchOn3D(output: output) } else { edit { var s = $0.spatial ?? off; s.on = on; $0.spatial = s } }
            }
        } controls: {
            ChoicePill(["No Room", "Room", "Hall"], picked: spatial.room) { i in
                if let output { mixer.choose3D(output: output) { $0.room = i } } else { edit { $0.choose3D { $0.room = i } } }
            }
        }
    }

    private func widthRow(_ width: SourceSettings.Width) -> some View {
        BoxRow(title: "Stereo width", subtitle: width.value < 0.005 ? "Mono: the same on both sides" : width.value == 1 ? "As it is" : "\(Int((width.value * 100).rounded()))%") {
            MiniSwitch("Stereo width", on: width.on) { on in edit { $0.width?.on = on } }
        } controls: {
            Slider(value: Binding(get: { width.value }, set: { value in
                edit { $0.width = .init(value: abs(value - 1) < 0.05 ? 1 : value) }  // it catches in the middle
            }), in: 0...2).panelSlider().frame(width: ChoicePill.width).accessibilityLabel("Stereo width")
            removeButton { edit { $0.width = nil } }
        }
    }

    private func balanceRow(_ balance: SourceSettings.Balance) -> some View {
        BoxRow(title: balance.pans ? "Pan" : "Balance",
               subtitle: abs(balance.value) < 0.005 ? "Centred" : "\(Int((abs(balance.value) * 100).rounded()))% \(balance.value < 0 ? "left" : "right")") {
            MiniSwitch("Balance", on: balance.on) { on in edit { $0.balance?.on = on } }
        } controls: {
            MenuPill(title: balance.pans ? "Pan" : "Balance") {
                MenuCheck("Balance: turns the other side down", on: !balance.pans) { edit { $0.balance?.pans = false } }
                MenuCheck("Pan: moves everything to that side", on: balance.pans) { edit { $0.balance?.pans = true } }
            }
            Slider(value: Binding(get: { balance.value }, set: { value in
                edit { $0.balance?.value = abs(value) < 0.04 ? 0 : value; $0.balance?.on = true }  // it catches in the middle
            }), in: -1...1).panelSlider().frame(width: ChoicePill.width).accessibilityLabel("Balance")
            removeButton { edit { $0.balance = nil } }
        }
    }

    private func unitRow(_ unit: UnitSettings) -> some View {
        let broken = mixer.brokenUnits.contains(unit.id), isReady = mixer.host(unit.id) != nil
        return BoxRow(title: unit.name, subtitle: broken ? "Couldn't be loaded" : unit.maker) {
            MiniSwitch(unit.name, on: unit.on) { on in change(unit.id) { $0.on = on } }
        } controls: {
            Button("Open") { mixer.host(unit.id).map { UnitEditor.open($0, unit: unit) } }
                .font(.panelBody).panelPillButton().disabled(!isReady)
                .help(isReady || broken ? "" : unit.on ? "It's still loading" : "Switch it on first")
            removeButton { UnitEditor.close(unit.id); edit { $0.units.removeAll { $0.id == unit.id } } }
        }
    }

    private func change(_ id: UUID, _ what: @escaping (inout UnitSettings) -> Void) {
        edit { settings in if let i = settings.units.firstIndex(where: { $0.id == id }) { what(&settings.units[i]) } }
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        CardIconButton(symbol: "xmark", help: "Remove", action: action)
    }

    // MARK: The line below

    private var actions: some View {
        HStack(spacing: 8) {
            MenuPill(title: "Add Effect", symbol: "plus") {
                Button("Even Volume") { edit { $0.even = .init() } }.disabled(settings.even != nil)
                Button("Crossfeed for Headphones") { edit { $0.crossfeed = .init() } }.disabled(settings.crossfeed != nil)
                Button("Headphone EQ…") { view.searching = true }
                Button("Stereo Width") { edit { $0.width = .init() } }.disabled(settings.width != nil)
                Button("Balance & Pan") { edit { $0.balance = .init() } }.disabled(settings.balance != nil)
                Divider()
                ForEach(view.catalog, id: \.maker) { group in
                    Menu(group.maker) { ForEach(group.items) { item in Button(item.name) { edit { $0.units.append(item.settings()) } } } }
                }
            }
            Spacer(minLength: 8)
            MenuPill(title: "Mute For", symbol: "timer") {
                ForEach([(30.0, "30 Seconds"), (60, "1 Minute"), (120, "2 Minutes"), (600, "10 Minutes")], id: \.0) { time in
                    Button(time.1) { mixer.mute(source.id, for: time.0) }
                }
                if mixer.mutedUntil(source.id) != nil {
                    Divider()
                    Button("Unmute Now") { mixer.endMute(source.id) }
                }
            }
            MenuPill(title: "Options", symbol: "gearshape") {
                switch source {
                case .app(let row):
                    AppOptions(row: row, mixer: mixer)
                    Divider()
                    Button("Record This App") { mixer.record(row.id) }.disabled(recorder.isRecording || !row.isRunning)
                case .output:
                    MenuCheck("Effects Off for Now", on: settings.bypass) { edit { $0.bypass.toggle() } }
                    Button("Reset Effects") { edit { $0 = $0.withoutEffects } }
                }
            }
        }
        .padding(.leading, PanelStyle.iconColumn + PanelStyle.iconGap)
        .frame(minHeight: 30)
    }
}

/// Whether the keyboard's volume keys work on outputs macOS has no volume for.
private struct VolumeKeysRow: View {
    @ObservedObject private var keys = VolumeKeys.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            BoxRow(title: "Volume keys", subtitle: keys.needsPermission ? "macOS has to allow it" : "The ones on your keyboard change this volume too") {
                MiniSwitch("Volume keys", on: keys.isOn) { keys.isOn = $0 }
            } controls: {
                if keys.needsPermission { Button("Allow") { keys.allow() }.font(.panelBody).panelPillButton() }
            }
            if keys.needsPermission {
                Text(KeyPermission.steps(for: keys.access)).font(.panelBody).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, PanelStyle.iconColumn + PanelStyle.iconGap)
            }
        }
        .onAppear { keys.update() }
    }
}

// MARK: - Equalizer bands

/// Ten bands and the level before them, with a way to keep the result.
private struct EqualizerBands: View {
    let eq: Equalizer
    let change: (Equalizer) -> Void
    let save: (String) -> Void
    @StateObject private var naming = Naming()

    private final class Naming: ObservableObject {
        @Published var on = false
        @Published var name = ""
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                column("Level", eq.preamp) { value in var new = eq; new.preamp = value; new.preset = nil; new.on = true; change(new) }
                Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 0.5, height: 84)
                ForEach(Equalizer.bands.indices, id: \.self) { i in
                    column(Self.label(Equalizer.bands[i]), eq.gains[i]) { value in
                        var new = eq
                        new.gains[i] = value
                        new.preset = nil
                        new.on = true
                        change(new)
                    }
                }
            }
            if naming.on {
                NameField(prompt: "Name this preset", text: $naming.name) {
                    let name = naming.name.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    save(name)
                    naming.on = false
                } cancel: { naming.on = false }
            } else {
                HStack(spacing: 8) {
                    Button("Flat") { change({ var new = eq; new.use(EQChoice.builtIn[0]); return new }()) }.font(.panelBody).panelPillButton()
                    Spacer(minLength: 8)
                    Button("Save as Preset") { naming.name = ""; naming.on = true }.font(.panelBody).panelPillButton().disabled(eq.isFlat)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func column(_ title: String, _ value: Double, _ set: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 3) {
            Text(Self.gain(value)).font(.panelBody.monospacedDigit()).foregroundStyle(value == 0 ? .secondary : .primary).fixedSize()
            GainSlider(value: value, set: set).frame(height: 92)
                .accessibilityElement()
                .accessibilityLabel(title)
                .accessibilityValue("\(Self.gain(value)) decibels")
                .accessibilityAdjustableAction { set(min(12, max(-12, value + ($0 == .increment ? 1 : -1)))) }
            Text(title).font(.panelBody).foregroundStyle(.secondary).fixedSize()
        }
        .frame(maxWidth: .infinity)
    }

    static func gain(_ value: Double) -> String {
        let text = value.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(value))" : String(format: "%.1f", value)
        return value > 0 ? "+" + text : text
    }
    static func label(_ hz: Double) -> String { hz < 1000 ? "\(Int(hz))" : "\(Int(hz / 1000))k" }
}

/// Like the buds' equalizer sliders, in half decibels.
private struct GainSlider: View {
    let value: Double
    let set: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let knob: CGFloat = 12, h = geo.size.height - knob, safeH = max(h, 1), y = { (v: Double) in knob / 2 + safeH * CGFloat(12 - v) / 24 }
            ZStack(alignment: .top) {
                Capsule().fill(Color.primary.opacity(0.1)).frame(width: 4)
                Capsule().fill(Color.accentColor).frame(width: 4, height: abs(y(value) - y(0))).offset(y: min(y(value), y(0)))
                Circle().fill(.white).shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .frame(width: knob, height: knob).offset(y: y(value) - knob / 2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard h > 0 else { return }
                let fraction = min(max((drag.location.y - knob / 2) / h, 0), 1), new = (Double(12 - fraction * 24) * 2).rounded() / 2
                if new != value { set(new) }
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded { set(0) })
        }
    }
}

// MARK: - Headphone search

private struct HeadphoneSearch: View {
    let choose: (HeadphoneProfile) -> Void
    @ObservedObject private var catalog = HeadphoneCatalog.shared
    @StateObject private var state = Loading()
    @FocusState private var focused: Bool

    private final class Loading: ObservableObject {
        @Published var id: String?
        @Published var failed = false
    }

    private var message: String? {
        if state.failed { return "That profile couldn't be loaded." }
        switch catalog.status {
        case .loading, .idle: return "Getting the list…"
        case .failed: return "The list couldn't be loaded. It needs the internet once."
        case .ready: return catalog.query.isEmpty ? "Measurements by the AutoEq project." : catalog.results.isEmpty ? "Nothing by that name." : nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                PillField(prompt: "Your headphones' name", text: $catalog.query).focused($focused)
                Button("From File…") { HeadphoneCatalog.open { profile in if let profile { choose(profile) } else { state.failed = true } } }
                    .font(.panelBody).panelPillButton()
            }
            if let message { Text(message).font(.panelBody).foregroundStyle(.secondary).frame(height: 24) }
            if !catalog.results.isEmpty {
                ScrollView {
                    VStack(spacing: 0) { ForEach(catalog.results) { entry in row(entry) } }.overlayBars()
                }
                .frame(height: min(130, CGFloat(catalog.results.count) * 26))
            }
        }
        .padding(.leading, PanelStyle.iconColumn + PanelStyle.iconGap)
        .padding(.vertical, 3)
        .onAppear { catalog.load(); focused = true }
    }

    private func row(_ entry: HeadphoneCatalog.Entry) -> some View {
        Button {
            state.id = entry.id
            state.failed = false
            catalog.profile(entry) { profile in
                state.id = nil
                if let profile { choose(profile) } else { state.failed = true }
            }
        } label: {
            HStack(spacing: 8) {
                Text(entry.name).font(.panelBody).lineLimit(1)
                Spacer(minLength: 8)
                if state.id == entry.id { ProgressView().controlSize(.mini) }
                Text(entry.source).font(.panelBody).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Plug-in windows

/// A plug-in's own controls, or a plain list of them when it has none.
enum UnitEditor {
    private static var windows: [UUID: NSWindow] = [:]
    private static var watchers: [UUID: NSObjectProtocol] = [:]
    private static var opening: Set<UUID> = []

    static func open(_ host: UnitHost, unit: UnitSettings) {
        if let window = windows[unit.id] { return show(window) }
        guard !opening.contains(unit.id) else { return }
        opening.insert(unit.id)
        host.audioUnit.requestViewController { controller in
            DispatchQueue.main.async {
                opening.remove(unit.id)
                if let window = windows[unit.id] { return show(window) }
                guard Mixer.shared.host(unit.id) === host else { return }
                let content: NSViewController
                // Some of Apple's come with a view of one pixel.
                if let controller, max(controller.view.frame.width, controller.preferredContentSize.width) > 50 { content = controller } else {
                    let generic = AUGenericViewController()
                    generic.auAudioUnit = host.audioUnit
                    content = generic
                }
                let window = NSWindow(contentViewController: content)
                window.title = unit.name
                window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
                window.isReleasedWhenClosed = false
                if content.view.frame.width < 100 { window.setContentSize(NSSize(width: 480, height: 320)) }
                window.center()
                windows[unit.id] = window
                watchers[unit.id] = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                    Mixer.shared.collectUnitStates()
                    forget(unit.id)
                }
                show(window)
            }
        }
    }

    static func close(_ id: UUID) { windows[id]?.close() }

    private static func show(_ window: NSWindow) {
        AmpluraDelegate.closePanel()  // it would cover the window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private static func forget(_ id: UUID) {
        watchers.removeValue(forKey: id).map(NotificationCenter.default.removeObserver)
        // The window is still closing.
        DispatchQueue.main.async { windows[id] = nil }
    }
}
