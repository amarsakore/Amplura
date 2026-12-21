import AppKit
import Foundation

/// macOS's "System Audio Recording" permission, which a process tap needs. Without it a tap hands
/// over silence while still muting the original, so the booster only starts once it's allowed.
///
/// There's no public way to ask for its state. If these calls are missing in a later macOS, the
/// booster just starts and macOS asks by itself.
enum SoundPermission {
    enum Status { case allowed, denied, undecided }

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> CInt
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping (Bool) -> Void) -> Void

    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private static let preflight = symbol("TCCAccessPreflight", as: Preflight.self)
    private static let request = symbol("TCCAccessRequest", as: Request.self)

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }

    static var status: Status {
        guard let preflight, request != nil else { return .allowed }
        return switch preflight(service, nil) {
        case 0: .allowed
        case 1: .denied
        default: .undecided
        }
    }

    /// Shows macOS's question the first time; afterwards macOS answers for the user.
    static func ask(_ done: @escaping (Bool) -> Void) {
        guard let request else { done(true); return }
        request(service, nil, done)
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
    }
}
