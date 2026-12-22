import Foundation
import UserNotifications

/// macOS notifications for device switches and low battery. Each kind can be turned off in Settings.
final class Notifier {
    static let shared = Notifier()
    private var authorized: Bool?

    enum Kind: String { case switched, lowBattery }

    func enabled(_ kind: Kind) -> Bool {
        UserDefaults.standard.object(forKey: "notify." + kind.rawValue) as? Bool ?? true
    }

    func post(_ kind: Kind, title: String, body: String, id: String? = nil) {
        guard enabled(kind) else { return }
        // UNUserNotificationCenter needs a real app bundle; the --cli tools run without one.
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        let send = {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            center.add(UNNotificationRequest(identifier: id ?? UUID().uuidString, content: content, trigger: nil))
        }
        if authorized == true { send(); return }
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.authorized = granted
                if granted { send() }
            }
        }
    }
}

/// Warns once per discharge when the lower bud drops to 20 % or below, and again at 10 %.
struct LowBatteryWatch {
    private var warnedAt: Int?
    /// The earbuds that was for.
    private var pair: String?

    mutating func update(level: Int?, charging: Bool, pair: String?, deviceName: String) {
        guard let level else { return }
        if pair != self.pair { self.pair = pair; warnedAt = nil }
        if charging || level > 25 { warnedAt = nil; return }
        let threshold = level <= 10 ? 10 : level <= 20 ? 20 : nil
        guard let threshold, warnedAt.map({ threshold < $0 }) ?? true else { return }
        warnedAt = threshold
        Notifier.shared.post(.lowBattery, title: "\(deviceName) battery low",
                             body: "\(level)% left. Charge them soon.", id: "lowBattery")
    }
}
