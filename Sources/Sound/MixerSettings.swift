import SwiftUI

/// The Sound tab of the settings window.
struct SoundSettings: View {
    @ObservedObject private var mixer = Mixer.shared
    @ObservedObject private var sound = SoundController.shared
    @ObservedObject private var input = InputController.shared
    @ObservedObject private var buds = AppModel.shared.buds

    var body: some View {
        Form {
            booster
            preferred
            Section("Outputs in the panel") {
                ForEach(sound.devices) { device in
                    Toggle(buds.name(of: device), isOn: Binding(get: { !mixer.hiddenOutputs.contains(device.uid) },
                                                                set: { mixer.setHidden(device.uid, !$0) }))
                }
            }
            Section("Microphone") {
                Toggle(isOn: $input.keepsMacMicrophone) {
                    Text("Keep using the Mac's microphone")
                    Text("Earbuds sound worse while their own is in use.")
                }
            }
            Section("macOS") {
                LabeledContent("Outputs, inputs and alerts") {
                    Button("Sound Settings") { SystemSound.openSettings() }.buttonStyle(.glass)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var booster: some View {
        Section("Booster") {
            LabeledContent {
                LiquidSegmented(items: BoostStrength.allCases, selection: sound.strength, height: 22,
                                onSelect: { sound.strength = $0 }) { strength, selected in
                    Text(strength.title)
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                }
                .frame(width: 240)
            } label: {
                Text("Strength")
                Text("Loud peaks are turned down, so it stays clean.")
            }
            if let output = sound.current {
                Toggle(isOn: Binding(get: { sound.isBoostOn }, set: { if $0 != sound.isBoostOn { sound.toggleBoost() } })) {
                    Text("Boost \(buds.name(of: output))")
                    Text("Remembered for each output.")
                }
            }
        }
    }

    private var preferred: some View {
        Section {
            if mixer.preferredOutputs.isEmpty {
                LabeledContent {
                    Button("Set Up") { setUp() }.buttonStyle(.glass)
                } label: {
                    Text("Use my own order")
                    Text("When outputs come and go, the Mac plays on the first in your list.")
                }
            } else {
                ForEach(Array(mixer.preferredOutputs.enumerated()), id: \.element.id) { i, output in preferredRow(i, output) }
                LabeledContent {
                    Button("Turn Off") { mixer.setPreferred([]) }.buttonStyle(.glass)
                } label: {
                    Text("The Mac plays on the first that's connected.").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Preferred outputs")
        }
        .onChange(of: sound.devices) { addNew() }
    }

    private func setUp() {
        let first = sound.current.map { [$0] } ?? []
        mixer.setPreferred((first + sound.devices.filter { $0 != sound.current }).map { PreferredOutput(uid: $0.uid, name: buds.name(of: $0)) })
    }

    /// Outputs the list doesn't know yet go to its end.
    private func addNew() {
        guard !mixer.preferredOutputs.isEmpty else { return }
        let new = sound.devices.filter { device in !mixer.preferredOutputs.contains { $0.uid == device.uid } }
        if !new.isEmpty { mixer.setPreferred(mixer.preferredOutputs + new.map { PreferredOutput(uid: $0.uid, name: buds.name(of: $0)) }) }
    }

    private func preferredRow(_ i: Int, _ output: PreferredOutput) -> some View {
        let here = sound.devices.contains { $0.uid == output.uid }
        return LabeledContent {
            HStack(spacing: 6) {
                Button { move(i, -1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0).help("Prefer more")
                Button { move(i, 1) } label: { Image(systemName: "chevron.down") }.disabled(i == mixer.preferredOutputs.count - 1).help("Prefer less")
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
        } label: {
            Text("\(i + 1). \(output.name)").foregroundStyle(here ? .primary : .secondary)
            if !here { Text("Not connected") }
        }
    }

    private func move(_ i: Int, _ step: Int) {
        var list = mixer.preferredOutputs
        list.swapAt(i, i + step)
        mixer.setPreferred(list)
    }
}

/// In the Shortcuts tab: the panel, the playing app's volume, and each quick config.
struct MixerShortcuts: View {
    let onRecordingChange: (Bool) -> Void
    @ObservedObject private var mixer = Mixer.shared

    var body: some View {
        Section("Sound") {
            row("Show or hide the panel", "menubar.rectangle", key: "panel", Binding(get: { mixer.panelShortcut }, set: { mixer.panelShortcut = $0 }))
            ForEach(AppVolumeAction.allCases) { action in
                row(action.title, action.symbol, key: action.rawValue,
                    Binding(get: { mixer.appShortcuts[action.rawValue] }, set: { mixer.appShortcuts[action.rawValue] = $0 }))
            }
        }
        if !mixer.configs.isEmpty {
            Section("Quick configs") { ForEach(mixer.configs) { ConfigRow(config: $0, mixer: mixer, onRecordingChange: onRecordingChange) } }
        }
    }

    private func row(_ title: String, _ symbol: String, key: String, _ shortcut: Binding<Shortcut?>) -> some View {
        LabeledContent {
            ShortcutRecorder(shortcut: shortcut, onRecordingChange: onRecordingChange)
        } label: {
            Label { Text(title); if mixer.takenShortcuts.contains(key) { TakenNote() } } icon: { Image(systemName: symbol).frame(width: 16) }
        }
    }

    private struct TakenNote: View {
        var body: some View { Text("Used by another app — pick a different combination.").foregroundStyle(.red) }
    }

    private struct ConfigRow: View {
        let config: QuickConfig
        @ObservedObject var mixer: Mixer
        let onRecordingChange: (Bool) -> Void

        var body: some View {
            LabeledContent {
                HStack(spacing: 6) {
                    ShortcutRecorder(shortcut: Binding(get: { config.shortcut }, set: { mixer.setShortcut($0, config: config.id) }), onRecordingChange: onRecordingChange)
                    Button { mixer.deleteConfig(config.id) } label: { Image(systemName: "trash") }
                        .buttonStyle(.glass).buttonBorderShape(.circle).help("Delete")
                }
            } label: {
                TextField("Name", text: Binding(get: { config.name }, set: { mixer.renameConfig(config.id, $0) })).labelsHidden()
                if mixer.takenShortcuts.contains(config.id) { TakenNote() }
            }
        }
    }
}

/// `amplura://` links, so Shortcuts, Raycast and scripts can do the everyday things:
/// `config/Name`, `output/Name`, `volume/50`, `volume/Spotify/50`, `mute`, `mute/Spotify` and `panel`.
enum SoundLink {
    static func open(_ url: URL) {
        guard url.scheme == "amplura", let action = url.host?.lowercased() else { return }
        let parts = url.pathComponents.filter { $0 != "/" }, mixer = Mixer.shared, sound = SoundController.shared
        func same(_ a: String, _ b: String?) -> Bool { b.map { a.caseInsensitiveCompare($0) == .orderedSame } ?? false }
        func app(_ name: String) -> String? { mixer.rows.first { same($0.name, name) || same($0.id, name) }?.id }
        func level(_ text: String?) -> Double? { text.flatMap(Double.init).flatMap { $0.isFinite ? min(100, max(0, $0)) / 100 : nil } }
        switch action {
        case "panel": mixer.onTogglePanel()
        case "config": mixer.configs.first { same($0.name, parts.first) }.map(mixer.apply)
        case "output": sound.devices.first { same($0.name, parts.first) || same(AppModel.shared.buds.name(of: $0), parts.first) }.map(mixer.select)
        case "volume" where parts.count == 1: level(parts[0]).map(sound.setVolume)
        case "volume" where parts.count == 2:
            if let id = app(parts[0]), let level = level(parts[1]) { mixer.edit(app: id) { $0.volume = level; $0.muted = false } }
        case "mute" where parts.isEmpty: sound.toggleMute()
        case "mute": app(parts[0]).map { id in mixer.edit(app: id) { $0.muted.toggle() } }
        default: break
        }
    }
}
