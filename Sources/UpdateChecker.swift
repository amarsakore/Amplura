import AppKit
import Foundation

/// Looks for a newer release on GitHub and, when asked, installs it: downloads Amplura.zip, checks
/// it's an Amplura bundle, swaps it in for the running app and relaunches.
///
/// GitHub is asked once a day, unless that's turned off in Settings, and for "Check for Updates".
/// Nothing is installed without asking. The download has to be whole, as its signature shows, and a newer
/// Amplura. Who signed it isn't checked: it trusts the zip attached to this repo's latest release.
final class UpdateChecker: ObservableObject {
    struct Release: Equatable {
        let version: String
        let page: URL
        let zip: URL?
        let notes: String
    }

    enum InstallState: Equatable { case idle, downloading, installing, failed(String) }

    @Published private(set) var available: Release?
    @Published private(set) var checking = false
    @Published private(set) var lastResult: String?
    @Published private(set) var install: InstallState = .idle

    private static let endpoint = URL(string: "https://api.github.com/repos/amarsakore/Amplura/releases/latest")!
    private static let bundleID = "app.amplura.mac"
    private var timer: Timer?
    /// When GitHub last answered.
    private var lastAnswer = Date.distantPast
    /// Asked for from the menu, so the answer is shown as soon as it's there.
    private var tells = false

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static let automaticKey = "autoCheckUpdates"
    private static var isAutomatic: Bool { UserDefaults.standard.object(forKey: automaticKey) as? Bool ?? true }

    /// Checks at launch and then once a day, while automatic checks are on. A timer stands still while the
    /// Mac sleeps, so rather than wait for 24 h it looks at the clock now and then.
    func startAutomaticChecks() {
        timer?.invalidate()
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if Self.isAutomatic { check() }
    }

    func checkIfDue(_ now: Date = Date()) {
        if Self.isAutomatic, now.timeIntervalSince(lastAnswer) >= 24 * 3600 { check() }
    }

    /// For the menu, which closes when it's clicked: asks about an update right away, or says there is none.
    func checkAndTell() {
        tells = true
        check()
    }

    func check() {
        guard !checking else { return }
        checking = true
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            var release: Release?
            var message: String
            var checked = false
            if let data, (response as? HTTPURLResponse)?.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tag = json["tag_name"] as? String,
               let page = (json["html_url"] as? String).flatMap(URL.init(string:)),
               Self.isAllowedPage(page) {
                let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                checked = true
                if Self.isNewer(version, than: Self.currentVersion) {
                    let assets = json["assets"] as? [[String: Any]] ?? []
                    let zipURL = (assets.first { ($0["name"] as? String) == "Amplura.zip" }?["browser_download_url"] as? String)
                        .flatMap(URL.init(string:))
                        .flatMap { Self.isAllowedDownload($0) ? $0 : nil }
                    release = Release(version: version, page: page, zip: zipURL,
                                      notes: Self.summary(of: json["body"] as? String ?? ""))
                    message = "Version \(version) is available."
                } else {
                    message = "You're up to date (\(Self.currentVersion))."
                }
            } else {
                message = "Couldn't check for updates" + (error.map { ": \($0.localizedDescription)" } ?? ".")
            }
            DispatchQueue.main.async {
                guard let self else { return }
                // A check that didn't get through leaves an update found before as it was.
                if checked { self.available = release; self.lastAnswer = Date() }
                self.lastResult = message
                self.checking = false
                guard self.tells else { return }
                self.tells = false
                // Not from the main queue, or it would stand still for as long as the question is open.
                RunLoop.main.perform { self.tell(checked: checked, error: error) }
            }
        }.resume()
    }

    private func tell(checked: Bool, error: Error?) {
        if !checked {
            HUD.shared.show(symbol: "exclamationmark.triangle", title: "Couldn't check for updates",
                            detail: error?.localizedDescription ?? "Try again later", tinted: false)
        } else if available != nil {
            promptAndInstall()
        } else {
            HUD.shared.show(symbol: "checkmark", title: "You're up to date", detail: "\(appName) \(Self.currentVersion)")
        }
    }

    /// The release notes up to the "Install" section, without Markdown markers.
    static func summary(of body: String) -> String {
        let main = body.components(separatedBy: "\n## Install").first ?? body
        return main.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "## ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A pre-release, such as 3.1.0-beta, comes before the release of the same number.
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ v: String) -> (numbers: [Int], pre: Bool) {
            let halves = v.split(separator: "-", maxSplits: 1)
            return ((halves.first ?? "").split(separator: ".").map { Int($0) ?? 0 }, halves.count > 1)
        }
        let (x, xPre) = parts(a), (y, yPre) = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return yPre && !xPre
    }

    // MARK: Install

    /// Asks first, showing the release notes, then installs. Without a zip it opens the page.
    func promptAndInstall() {
        guard let release = available else { return }
        switch install {
        case .idle, .failed: break
        case .downloading, .installing: return
        }
        AmpluraDelegate.closePanel()  // it would cover the question
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Update to \(appName) \(release.version)?"
        alert.informativeText = String(release.notes.prefix(900))
        alert.addButton(withTitle: release.zip == nil ? "Open Release Page" : "Install and Relaunch")
        alert.addButton(withTitle: "Later")
        if release.zip != nil { alert.addButton(withTitle: "Release Page") }
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let zip = release.zip { download(zip) } else { NSWorkspace.shared.open(release.page) }
        case .alertThirdButtonReturn: NSWorkspace.shared.open(release.page)
        default: break
        }
    }

    private static func isAllowedPage(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "github.com"
    }

    static func isAllowedDownload(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    private func download(_ url: URL) {
        switch install {
        case .idle, .failed: break
        case .downloading, .installing: return
        }
        guard Self.isAllowedDownload(url) else { return fail("Download URL isn't allowed.") }
        install = .downloading
        URLSession.shared.downloadTask(with: url) { [weak self] file, response, error in
            guard let self else { return }
            if let finalURL = response?.url, !Self.isAllowedDownload(finalURL) {
                self.fail("Download redirected to an unexpected host.")
                return
            }
            guard let file, (response as? HTTPURLResponse)?.statusCode == 200 else {
                self.fail("Download failed" + (error.map { ": \($0.localizedDescription)" } ?? "."))
                return
            }
            do { try self.installZip(at: file) } catch { self.fail(error.localizedDescription) }
        }.resume()
    }

    private func installZip(at zip: URL) throws {
        DispatchQueue.main.async { self.install = .installing }
        let fm = FileManager.default
        let current = Bundle.main.bundleURL
        guard fm.isWritableFile(atPath: current.deletingLastPathComponent().path) else {
            throw UpdateError("Can't write to \(current.deletingLastPathComponent().path). Move Amplura to Applications and try again.")
        }
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
        let backup = work.appendingPathComponent("old.app")
        // Gone unless it holds the old app: the relaunch removes it then, once this process has exited,
        // and if putting the old app back failed it's all that's left of it.
        defer { if !fm.fileExists(atPath: backup.path) { try? fm.removeItem(at: work) } }
        let damaged = "The download is damaged. Try again, or download it from the release page."
        do { try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path]) } catch { throw UpdateError(damaged) }

        // Find the app inside and make sure it's really Amplura, a real directory bundle, and newer.
        let found = try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            .first { url in
                guard url.pathExtension == "app",
                      let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
                return values.isDirectory == true && values.isSymbolicLink != true
            }
        guard let newApp = found, let bundle = Bundle(url: newApp),
              bundle.bundleIdentifier == Self.bundleID,
              let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              Self.isNewer(version, than: Self.currentVersion) else {
            throw UpdateError("The download isn't a newer Amplura.")
        }
        do { try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path]) } catch { throw UpdateError(damaged) }
        // Quarantine from the download would make Gatekeeper block the relaunch.
        _ = try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])

        // Swap: move the old app aside, move the new one in, and put the old one back on failure.
        try fm.moveItem(at: current, to: backup)
        do {
            try fm.moveItem(at: newApp, to: current)
        } catch {
            try? fm.moveItem(at: backup, to: current)
            throw error
        }
        relaunch(current, removing: work)
    }

    /// Opens the new copy once this process has exited, removes the old one with the rest of the
    /// download, then quits. The helper shell runs in the background so it outlives the app.
    private func relaunch(_ app: URL, removing work: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let wait = "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$1\"; /bin/rm -rf \"$2\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "/usr/bin/nohup /bin/sh -c '\(wait)' sh \"$0\" \"$1\" >/dev/null 2>&1 &", app.path, work.path]
        do {
            try p.run()
            p.waitUntilExit()
            DispatchQueue.main.async { NSApp.terminate(nil) }
        } catch {
            fail("Couldn't relaunch Amplura: \(error.localizedDescription)")
        }
    }

    private func fail(_ message: String) {
        DispatchQueue.main.async {
            self.install = .failed(message)
            self.lastResult = "Update failed: \(message)"
            RunLoop.main.perform { self.tellFailed(message) }  // not from the main queue, as above
        }
    }

    /// The panel is closed by then, so without this it would look as if nothing happened.
    private func tellFailed(_ message: String) {
        AmpluraDelegate.closePanel()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "The update didn't finish"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if available != nil { alert.addButton(withTitle: "Release Page") }
        if alert.runModal() == .alertSecondButtonReturn, let page = available?.page { NSWorkspace.shared.open(page) }
    }

    @discardableResult
    private func run(_ tool: String, _ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw UpdateError("\(URL(fileURLWithPath: tool).lastPathComponent) failed (\(p.terminationStatus)).") }
        return p.terminationStatus
    }

    private struct UpdateError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
