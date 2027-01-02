import AppKit
import Combine

/// The keyboard's volume keys on outputs macOS has no volume for, such as many USB devices and screens.
/// On all others they aren't touched: there macOS does it, as always.
///
/// Keeping a key from macOS needs a permission (`KeyPermission`), so this is off until it's switched on.
final class VolumeKeys: ObservableObject {
    static let shared = VolumeKeys()
    static let key = "volumeKeys"

    @Published var isOn: Bool {
        didSet {
            guard isOn != oldValue else { return }
            defaults.set(isOn, forKey: Self.key)
            update()
            if isOn, !isAllowed { ask() }
        }
    }
    /// What macOS allows, as far as it's needed: nothing while this is off.
    @Published private(set) var access = KeyPermission.Status.denied
    /// Whether macOS lets Amplura have the keys.
    var isAllowed: Bool { access == .allowed }
    /// Whether it's on but macOS keeps the keys.
    var needsPermission: Bool { isOn && !isAllowed }

    private let defaults: UserDefaults
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var observers: Set<AnyCancellable> = []
    private var waiting: Timer?
    private var sound: SoundController { .shared }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.key)
    }

    func start() {
        // It's published before it's set, so look on the next turn.
        sound.$isSoft.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.update() }.store(in: &observers)
        // macOS says when the permission of some app was changed, and has it ready a moment later.
        DistributedNotificationCenter.default().publisher(for: Notification.Name("com.apple.accessibility.api"))
            .delay(for: 0.5, scheduler: DispatchQueue.main).sink { [weak self] _ in self?.update() }.store(in: &observers)
        update()
    }

    /// Has macOS ask, if it still does, and notices the answer.
    private func ask() {
        KeyPermission.ask()
        let end = Date() + 600
        waiting?.invalidate()
        waiting = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self, needsPermission, Date() < end else { timer.invalidate(); return }
            update()
        }
    }

    /// Opens the page in System Settings where it's allowed.
    func allow() {
        ask()
        KeyPermission.openSettings()
    }

    /// Listens only while there's something to do: it's on, it's allowed, and the output needs it.
    func update() {
        let now = isOn ? KeyPermission.status : .denied
        if now != access { access = now }
        let wanted = isAllowed && sound.isSoft
        if wanted, tap == nil { listen() } else if !wanted, tap != nil { stop() }
    }

    private func listen() {
        let events = CGEventMask(1) << CGEventMask(NSEvent.EventType.systemDefined.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: events,
                                          callback: { _, type, event, _ in VolumeKeys.shared.takes(type, event) ? nil : Unmanaged.passUnretained(event) },
                                          userInfo: nil) else { return }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
    }

    /// Whether Amplura does what this key is for, so macOS mustn't get it.
    func takes(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Never held on to without the permission: macOS would wait for an answer at every key.
            if KeyPermission.status == .allowed, let tap { CGEvent.tapEnable(tap: tap, enable: true) } else { DispatchQueue.main.async { self.update() } }
            return false
        }
        guard sound.isSoftVolume, type.rawValue == UInt32(NSEvent.EventType.systemDefined.rawValue), let press = NSEvent(cgEvent: event).flatMap(Press.init) else { return false }
        if press.isDown { DispatchQueue.main.async { Mixer.shared.press(press) } }
        return true
    }

    /// A volume key going down or up.
    struct Press: Equatable {
        enum Key: Int { case up = 0, down = 1, mute = 7 }
        let key: Key, isDown: Bool, repeats: Bool
        /// With ⇧⌥ a step is a quarter as big, as in macOS.
        let isFine: Bool

        init?(_ event: NSEvent) {
            // ⌥ alone opens the Mac's Sound settings. That stays as it is.
            let held = event.modifierFlags.intersection([.shift, .option, .command, .control])
            guard event.type == .systemDefined, event.subtype.rawValue == 8, let key = Key(rawValue: (event.data1 & 0xFFFF_0000) >> 16), held != .option else { return nil }
            self.key = key
            isDown = (event.data1 & 0xFF00) >> 8 == 0x0A
            repeats = event.data1 & 1 == 1
            isFine = held == [.shift, .option]
        }
    }
}
