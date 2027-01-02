import AppKit

/// macOS's permission to take a key before other apps get it, which the volume keys need.
///
/// Its page in System Settings has had three names. Up to macOS 27.2 macOS shows its question once and never again, and
/// since 27.3 it shows none at all: there the app has to be added to a list by hand. So "Allow" opens that page itself.
enum KeyPermission {
    /// Since macOS 27.3 an app can also be allowed to control only single apps. Then it gets no keys.
    enum Status { case allowed, onlySingleApps, denied }

    /// Asks about all apps instead of any. Missing before macOS 27.3, where there's only one kind.
    private static let forAllApps: CFDictionary? = {
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"), let all = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return [key: all] as CFDictionary
    }()

    private static func constant(_ name: String) -> String? {
        let anywhere = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT, which Swift doesn't have
        return dlsym(anywhere, name)?.load(as: Unmanaged<CFString>?.self)?.takeUnretainedValue() as String?
    }

    static var status: Status {
        guard AXIsProcessTrusted() else { return .denied }
        guard let forAllApps else { return .allowed }
        return AXIsProcessTrustedWithOptions(forAllApps) ? .allowed : .onlySingleApps
    }

    /// Puts Amplura on macOS's list, or among the apps it offers there. Before macOS 27.3 this also shows macOS's question,
    /// but only the first time.
    static func ask() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// What to do on that page.
    static func steps(for status: Status, on version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        if status == .onlySingleApps {
            return "\(appName) may only control single apps, which isn't enough. Remove it with −, add it again with + and choose Override System Protections."
        }
        return switch (version.majorVersion, version.minorVersion) {
        case (28..., _), (27, 3...): "Under System & App Protection Override, click +, choose \(appName), then Override System Protections."
        case (27, _): "Switch on \(appName) under Device Control and Data Access."
        default: "Switch on \(appName) under Accessibility."
        }
    }
}
