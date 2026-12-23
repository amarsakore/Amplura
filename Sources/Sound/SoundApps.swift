import AppKit
import CoreAudio
import Darwin

/// An app that has sound, with all the processes it plays through: browsers play from helpers, and
/// Safari from one of macOS's own.
struct SoundApp: Identifiable, Equatable {
    /// Its bundle ID, or where it is for one without.
    let id: String
    let name: String
    let path: String?
    var processes: [AudioObjectID] = []
    var isPlaying = false
    /// It's using a microphone.
    var isListening = false
    /// Where it plays now, as macOS has it.
    var outputs: [AudioDeviceID] = []

    /// What the Finder calls an app, without the .app some have at the end.
    static func name(at path: String) -> String {
        let name = FileManager.default.displayName(atPath: path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

/// Everything Core Audio knows about who plays what.
struct SoundActivity: Equatable {
    var apps: [SoundApp] = []
    /// Never to be touched or counted.
    var followers: [AudioObjectID] = []
    /// What plays on each output, apps and system services alike, by process.
    var playing: [AudioObjectID: [AudioDeviceID]] = [:]
}

/// Watches apps start and stop playing. Nothing is polled.
final class SoundAppMonitor {
    /// Called on the main thread.
    var onChange: ((SoundActivity) -> Void)?

    private let queue = DispatchQueue(label: "amplura.apps", qos: .userInitiated)
    private var listListener: PropertyListener?
    private var listeners: [AudioObjectID: [PropertyListener]] = [:]
    private var identities: [AudioObjectID: (id: String, name: String, path: String?)?] = [:]
    private var pending = false
    private var last = SoundActivity()

    func start() {
        queue.async { [self] in
            listListener = PropertyListener(CA.system, CA.address(kAudioHardwarePropertyProcessObjectList), on: queue) { [weak self] in self?.lookSoon() }
            look()
        }
    }

    /// Several things often change at once, so look once, a moment later.
    private func lookSoon() {
        guard !pending else { return }
        pending = true
        queue.asyncAfter(deadline: .now() + 0.015) { self.look() }
    }

    private func look() {
        pending = false
        let me = CA.ownProcess(), output = kAudioObjectPropertyScopeOutput
        let processes = CA.objects(CA.system, kAudioHardwarePropertyProcessObjectList).filter { $0 != me }
        for gone in Set(listeners.keys).subtracting(processes) { listeners[gone] = nil; identities[gone] = nil }
        var now = SoundActivity(), apps: [String: SoundApp] = [:]
        for process in processes {
            if listeners[process] == nil {
                listeners[process] = [CA.address(kAudioProcessPropertyIsRunningOutput), CA.address(kAudioProcessPropertyIsRunningInput),
                                      CA.address(kAudioProcessPropertyDevices, output)].map {
                    PropertyListener(process, $0, on: queue) { [weak self] in self?.lookSoon() }
                }
            }
            if Playback.followers.contains(CA.string(process, kAudioProcessPropertyBundleID) ?? "") {
                now.followers.append(process)
                continue
            }
            let plays = CA.uint32(process, kAudioProcessPropertyIsRunningOutput) == 1
            let devices = plays ? CA.objects(process, kAudioProcessPropertyDevices, output) : []
            if plays { now.playing[process] = devices }
            if identities[process] == nil { identities[process] = .some(Self.identify(process)) }
            guard let identity = identities[process] ?? nil else { continue }
            var app = apps[identity.id] ?? SoundApp(id: identity.id, name: identity.name, path: identity.path)
            app.processes.append(process)
            app.isPlaying = app.isPlaying || plays
            app.isListening = app.isListening || CA.uint32(process, kAudioProcessPropertyIsRunningInput) == 1
            for device in devices where !app.outputs.contains(device) { app.outputs.append(device) }
            apps[identity.id] = app
        }
        now.apps = apps.values.sorted { $0.id < $1.id }
        guard now != last else { return }
        last = now
        DispatchQueue.main.async { self.onChange?(now) }
    }

    // MARK: Whose process is it?

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    /// macOS's own answer to "which app is this helper working for?".
    private static let responsible = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }

    private static func identify(_ process: AudioObjectID) -> (id: String, name: String, path: String?)? {
        guard let pid = CA.uint32(process, kAudioProcessPropertyPID).map({ pid_t(bitPattern: $0) }), pid > 0 else { return nil }
        let owner = responsible.map { $0(pid) } ?? pid
        // The app it works for, or else the app it's inside of. Background services are neither.
        for candidate in [owner, pid] where candidate > 0 {
            guard let path = bundlePath(of: candidate) else { continue }
            let bundle = Bundle(path: path)
            let name = NSRunningApplication(processIdentifier: candidate).flatMap { $0.bundleURL?.path == path ? $0.localizedName : nil }
                ?? SoundApp.name(at: path)
            return (bundle?.bundleIdentifier ?? path, name, path)
        }
        return nil
    }

    /// The outermost app around a program: a browser's helper is an app inside the browser.
    private static func bundlePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let path = String(cString: buffer)
        guard let end = path.range(of: ".app/") else { return nil }
        let bundle = String(path[..<end.lowerBound]) + ".app"
        return bundle.hasPrefix("/System/Library/PrivateFrameworks/") ? nil : bundle
    }
}

/// App icons, looked up once.
enum AppIcon {
    private static var cache: [String: NSImage] = [:]
    private static let none = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()

    static func image(_ path: String?) -> NSImage {
        if let path, let known = cache[path] { return known }
        guard let path, FileManager.default.fileExists(atPath: path) else { return none }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 32, height: 32)
        cache[path] = icon
        return icon
    }
}
