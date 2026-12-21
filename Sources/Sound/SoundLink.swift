import Foundation

/// `amplura://` links, so Shortcuts, Raycast and scripts can do the everyday things:
/// `config/Name`, `output/Name`, `volume/50`, `volume/Spotify/50`, `mute`, `mute/Spotify` and `panel`.
enum SoundLink {
    private static let scheme: String = {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        let schemes = types?.first?["CFBundleURLSchemes"] as? [String]
        return (schemes?.first ?? "amplura").lowercased()
    }()

    static func open(_ url: URL) {
        guard url.scheme?.lowercased() == scheme, let action = url.host?.lowercased() else { return }
        let parts = url.pathComponents.filter { $0 != "/" }, mixer = Mixer.shared, sound = SoundController.shared
        func same(_ a: String, _ b: String?) -> Bool { b.map { a.caseInsensitiveCompare($0) == .orderedSame } ?? false }
        func app(_ name: String) -> String? {
            if let id = mixer.rows.first(where: { same($0.name, name) || same($0.id, name) })?.id { return id }
            if let id = mixer.activity.apps.first(where: { same($0.name, name) || same($0.id, name) })?.id { return id }
            return mixer.apps.keys.first { same($0, name) }
        }
        func level(_ text: String?) -> Double? { text.flatMap(Double.init).flatMap { $0.isFinite ? min(100, max(0, $0)) / 100 : nil } }
        switch action {
        case "panel": mixer.onTogglePanel()
        case "config": mixer.configs.first { same($0.name, parts.first) }.map(mixer.apply)
        case "output":
            if let group = mixer.groups.first(where: { same($0.name, parts.first) }) {
                mixer.select(group: group.id)
            } else {
                (sound.devices + sound.hidden).first { same($0.name, parts.first) || same(AppModel.shared.buds.name(of: $0), parts.first) }.map(mixer.select)
            }
        case "volume" where parts.count == 1: level(parts[0]).map(sound.setVolume)
        case "volume" where parts.count == 2:
            if let id = app(parts[0]), let level = level(parts[1]) {
                if mixer.timedMutes[id] != nil { mixer.endMute(id) }
                mixer.edit(app: id) { $0.volume = level; $0.muted = false }
            }
        case "mute" where parts.isEmpty: sound.toggleMute()
        case "mute" where parts.count == 1:
            app(parts[0]).map { id in
                if mixer.timedMutes[id] != nil { mixer.endMute(id) } else { mixer.edit(app: id) { $0.muted.toggle() } }
            }
        default: break
        }
    }
}
