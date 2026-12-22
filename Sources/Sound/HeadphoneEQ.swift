import AppKit
import Foundation
import UniformTypeIdentifiers

/// A correction that makes one model of headphones sound even, as the AutoEq project publishes them.
struct HeadphoneProfile: Codable, Equatable {
    var name: String
    var on = true
    var preamp = 0.0
    var filters: [EQFilter] = []

    /// Reads a "ParametricEQ.txt", the format AutoEq and Equalizer APO share:
    /// `Preamp: -6.0 dB`, then `Filter 1: ON PK Fc 105 Hz Gain 2.6 dB Q 0.70` for each band.
    init?(name: String, text: String) {
        self.name = name
        // Files from Windows can start with a mark that isn't part of the text.
        for line in text.drop(while: { $0 == "\u{FEFF}" }).split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            func number(after word: String) -> Double? {
                guard let i = words.firstIndex(of: word), i + 1 < words.count else { return nil }
                return Double(words[i + 1])
            }
            if words.first == "Preamp:" {
                if words.count > 1, let value = Double(words[1]), value.isFinite { preamp = value } else { preamp = 0 }
                continue
            }
            guard ["Filter", "Filter:"].contains(words.first), let on = words.firstIndex(of: "ON"), on + 1 < words.count,
                  let hz = number(after: "Fc"), hz.isFinite, hz > 0,
                  let gain = number(after: "Gain"), gain.isFinite else { continue }
            let q = number(after: "Q") ?? 0.7
            guard q.isFinite, q > 0 else { continue }
            let kind: EQFilter.Kind
            switch words[on + 1] {
            case "PK", "PEQ": kind = .peak
            case "LSC", "LS", "LSQ": kind = .lowShelf
            case "HSC", "HS", "HSQ": kind = .highShelf
            default: continue
            }
            filters.append(EQFilter(kind: kind, hz: hz, gain: max(-30, min(30, gain)), q: q))
        }
        guard !filters.isEmpty else { return nil }
        filters = Array(filters.prefix(14))  // what the chain has room for beside the equalizer
        preamp = preamp.isFinite ? max(-30, min(12, preamp)) : 0
    }
}

/// AutoEq's list of measured headphones, from its public repository (MIT licence, © Jaakko Pasanen).
/// Nothing is asked for until someone searches.
final class HeadphoneCatalog: ObservableObject {
    static let shared = HeadphoneCatalog()

    struct Entry: Identifiable, Equatable {
        let name: String
        let source: String
        let path: String  // percent-encoded, as in the list
        var id: String { path }
    }

    enum Status: Equatable { case idle, loading, ready, failed }

    @Published private(set) var status = Status.idle
    @Published private(set) var results: [Entry] = []
    @Published var query = "" { didSet { if query != oldValue { search() } } }

    private var entries: [(entry: Entry, key: String)] = []
    /// The search is open.
    private var wanted = false
    private static let base = "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/"
    private static let maxBytes = 5_000_000
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .useProtocolCachePolicy
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    func load() {
        wanted = true
        guard status == .idle || status == .failed else { return }
        status = .loading
        fetch("INDEX.md") { [weak self] text in
            DispatchQueue.global(qos: .userInitiated).async {
                let list = text.map(Self.parse) ?? []
                let keyed = list.map { (entry: $0, key: $0.name.lowercased()) }
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard self.wanted else { self.status = .idle; return }
                    self.entries = keyed
                    self.status = keyed.isEmpty ? .failed : .ready
                    self.search()
                }
            }
        }
    }

    /// Thousands of headphones nobody is looking at. Opening the search again has them back from the cache,
    /// with what was typed.
    func letGo() {
        wanted = false
        guard status == .ready else { return }
        entries = []
        results = []
        status = .idle
    }

    /// `- [Name](./source/type/Name) by Source on Rig`; the path itself can have brackets in it.
    static func parse(_ text: String) -> [Entry] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix("- ["), let middle = line.range(of: "](./") else { return nil }
            let name = String(line[line.index(line.startIndex, offsetBy: 3)..<middle.lowerBound])
            let rest = line[middle.upperBound...]
            let end = rest.range(of: ") by ", options: .backwards)?.lowerBound ?? rest.lastIndex(of: ")")
            guard let end, !name.isEmpty else { return nil }
            let path = String(rest[..<end])
            let lower = path.lowercased()
            guard !path.contains(".."), !lower.contains("%2e%2e"), !path.contains("?"), !path.contains("#") else { return nil }
            let source = rest.range(of: ") by ", options: .backwards).map { String(rest[$0.upperBound...]) }
                ?? path.split(separator: "/").first.map(String.init) ?? ""
            return Entry(name: name, source: source, path: path)
        }
    }

    private func search() {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { results = []; return }
        let query = query.lowercased()
        let found = entries.filter { item in words.allSatisfy { item.key.contains($0) } }
        // Names that start with what was typed come first, then the shorter ones.
        results = found.sorted { a, b in
            let x = a.key.hasPrefix(query), y = b.key.hasPrefix(query)
            return x != y ? x : a.key.count != b.key.count ? a.key.count < b.key.count : a.key < b.key
        }.prefix(40).map(\.entry)
    }

    func profile(_ entry: Entry, done: @escaping (HeadphoneProfile?) -> Void) {
        let file = entry.path.split(separator: "/").last.map(String.init) ?? ""
        fetch("\(entry.path)/\(file)%20ParametricEQ.txt") { text in
            let profile = text.flatMap { HeadphoneProfile(name: entry.name, text: $0) }
            DispatchQueue.main.async { done(profile) }
        }
    }

    private func fetch(_ path: String, done: @escaping (String?) -> Void) {
        guard let url = URL(string: Self.base + path) else { return done(nil) }
        session.dataTask(with: url) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            done(ok ? data.flatMap { $0.count <= Self.maxBytes ? String(data: $0, encoding: .utf8) : nil } : nil)
        }.resume()
    }

    /// A profile from a file, for headphones that aren't in the list.
    static func open(_ done: @escaping (HeadphoneProfile?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "Choose a ParametricEQ.txt from AutoEq or Equalizer APO."
        NSApp.activate(ignoringOtherApps: true)
        guard AmpluraDelegate.choose(with: panel) == .OK, let url = panel.url else { return }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return done(nil) }
        done(HeadphoneProfile(name: url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " ParametricEQ", with: ""), text: text))
    }
}
