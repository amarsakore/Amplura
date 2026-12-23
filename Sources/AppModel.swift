import Combine
import Foundation
import ServiceManagement
import SwiftUI

/// The name on the app. A test copy has another one, see build.sh.
let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Amplura"

/// Shared app state: the buds connection, global shortcuts and the developer packet log.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let buds = BudsController()
    let packets = PacketLog()

    @Published var shortcuts: [ShortcutAction: Shortcut] = [:] {
        didSet { saveShortcuts(); registerShortcuts() }
    }
    /// Actions whose keys Amplura uses for something else, and for what.
    @Published private(set) var conflicts: [ShortcutAction: String] = [:]

    @AppStorage("showHUD") var showHUD = true
    @Published var developerMode = UserDefaults.standard.bool(forKey: "developerMode") {
        didSet {
            UserDefaults.standard.set(developerMode, forKey: "developerMode")
            updatePacketLogging()
        }
    }

    private init() {
        updatePacketLogging()
        if let data = UserDefaults.standard.data(forKey: "shortcuts"),
           let saved = try? JSONDecoder().decode([String: Shortcut].self, from: data) {
            shortcuts = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in
                ShortcutAction(rawValue: key).map { ($0, value) }
            })
        }
        registerShortcuts()
    }

    private let releaseWarning = ReleaseWarning()
    let updates = UpdateChecker()
    private var observers: Set<AnyCancellable> = []
    private var lowBattery = LowBatteryWatch()

    func start() {
        buds.start()
        releaseWarning.observe(buds)
        observeForNotifications()
        observeBattery()
        SoundOutput.shared.$current.removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.buds.outputChanged() }
            .store(in: &observers)
        SoundOutput.shared.$changes.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.buds.soundDevicesChanged()
                self?.buds.listPairs()
            }
            .store(in: &observers)
        updates.startAutomaticChecks()
    }

    private func observeForNotifications() {
        buds.$released.removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] released in
                guard let self, released else { return }
                Notifier.shared.post(.switched, title: "\(self.buds.noun.capitalized) handed to \(self.buds.otherHostName ?? "your phone")",
                                     body: "Play something on this Mac, or use the menu, to bring them back.", id: "switched")
            }
            .store(in: &observers)
        // "Back on this Mac" once the control channel is up after a release. Synchronous (no
        // receive(on:)) so it runs while cameBackFromRelease is still set.
        buds.$link.removeDuplicates()
            .scan((BudsController.LinkState.searching, BudsController.LinkState.searching)) { ($0.1, $1) }
            .sink { [weak self] old, new in
                guard let self, new == .connected, old != .connected, self.buds.cameBackFromRelease else { return }
                Notifier.shared.post(.switched, title: "\(self.buds.title) back on this Mac", body: "Audio is playing here again.",
                                     id: "switched")
            }
            .store(in: &observers)
    }

    private func observeBattery() {
        buds.$state.map(\.batteriesInUse).removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] batteries in
                guard let self else { return }
                let level = batteries.map(\.level).min()
                let charging = batteries.contains(where: \.charging)
                self.lowBattery.update(level: level, charging: charging, pair: self.buds.currentPair, deviceName: self.buds.title)
            }
            .store(in: &observers)
    }

    private func updatePacketLogging() {
        if developerMode {
            buds.log = { [packets] direction, text in packets.append(direction, text) }
        } else {
            buds.log = nil
            packets.clear()
            packets.paused = false
        }
    }

    func perform(_ action: ShortcutAction) {
        switch action {
        case .switchDevice: buds.released ? buds.useOnThisMac() : buds.releaseToOtherDevice(reason: "shortcut")
        case .cycle: buds.cycleMode()
        case .anc: buds.setMode(.anc)
        case .transparency: buds.setMode(.transparency)
        case .off: buds.setMode(.off)
        }
        // Without them the mode only waits until they connect.
        if action != .switchDevice, showHUD, buds.link == .connected, let mode = buds.mode { HUD.shared.show(mode: mode, level: buds.level, deviceName: buds.title) }
    }

    /// While a recorder is listening, its keys must reach it instead of firing the old shortcut.
    func setRecording(_ recording: Bool) {
        if recording { HotKeyCenter.shared.unregisterAll() } else { registerShortcuts() }
    }

    private func registerShortcuts() {
        HotKeyCenter.shared.unregisterAll()
        var taken: [ShortcutAction: String] = [:]
        for (index, action) in ShortcutAction.allCases.enumerated() {
            guard let shortcut = shortcuts[action] else { continue }
            let ok = HotKeyCenter.shared.register(id: UInt32(index + 1), name: action.title, shortcut: shortcut) { [weak self] in
                self?.perform(action)
            }
            if !ok { taken[action] = HotKeyCenter.shared.user(of: shortcut) ?? "" }
        }
        if taken != conflicts { conflicts = taken }
        Mixer.shared.registerShortcuts()
    }

    private func saveShortcuts() {
        let raw = Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) })
        UserDefaults.standard.set(try? JSONEncoder().encode(raw), forKey: "shortcuts")
    }

    // MARK: Launch at login

    private var loginStatus: (on: Bool, at: Date)?

    /// Menus and Settings read this each time they're drawn, and every read asks another process. A
    /// second-old answer is good enough, and still notices a change made in System Settings.
    var launchAtLogin: Bool {
        get {
            if let known = loginStatus, Date().timeIntervalSince(known.at) < 1 { return known.on }
            let on = SMAppService.mainApp.status == .enabled
            loginStatus = (on, Date())
            return on
        }
        set {
            loginStatus = nil
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                buds.log?(.info, "launch at login: \(error.localizedDescription)")
            }
        }
    }
}

/// In-memory packet log for the developer tab, kept apart from BudsController so it doesn't redraw the menu.
final class PacketLog: ObservableObject {
    struct Entry: Identifiable {
        let id = UUID()
        let date = Date()
        let direction: BudsController.LogDirection
        let text: String
    }

    @Published private(set) var entries: [Entry] = []
    @Published var paused = false

    func append(_ direction: BudsController.LogDirection, _ text: String) {
        guard !paused else { return }
        entries.append(Entry(direction: direction, text: text))
        if entries.count > 600 { entries.removeFirst(entries.count - 600) }
    }

    func clear() { entries = [] }

    var exportText: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return entries.map { e in
            let tag = switch e.direction { case .sent: "→"; case .received: "←"; case .info: "·" }
            return "\(f.string(from: e.date)) \(tag) \(e.text)"
        }.joined(separator: "\n")
    }
}
