import Foundation

/// Everything that can be done to one source: an app, or everything on an output. Saved as it is;
/// what an older version didn't know yet gets its normal value.
struct SourceSettings: Codable, Equatable {
    var volume = 1.0
    var muted = false
    var boost = false
    /// Where an app plays instead of where it wants to: an output's UID or a group's ID.
    var route: String?
    var overdrive = Overdrive()
    var equalizer = Equalizer()
    var balance: Balance?
    var headphones: HeadphoneProfile?
    var units: [UnitSettings] = []
    /// All effects off for now, each keeping its own switch.
    var bypass = false
    /// Amplura doesn't touch this app at all.
    var leaveAlone = false
    /// Outputs only: more bass and a little more treble the lower the volume, as ears hear less of them then.
    var fullSound = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ normal: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? normal }
        volume = value(.volume, 1)
        muted = value(.muted, false)
        boost = value(.boost, false)
        route = value(.route, nil)
        overdrive = value(.overdrive, Overdrive())
        equalizer = value(.equalizer, Equalizer())
        balance = value(.balance, nil)
        headphones = value(.headphones, nil)
        units = value(.units, [])
        bypass = value(.bypass, false)
        leaveAlone = value(.leaveAlone, false)
        fullSound = value(.fullSound, false)
    }

    /// Up to four times as loud.
    struct Overdrive: Codable, Equatable {
        var on = false
        var times = 2
    }

    struct Balance: Codable, Equatable {
        var on = true
        /// −1 is all the way left, 1 all the way right.
        var value = 0.0
        /// Moves the whole sound to that side, rather than turning the other side down.
        var pans = false
    }

    /// How loud the slider says it is, 1 being as it came.
    var level: Double { volume * Double(overdrive.on && !bypass ? overdrive.times : 1) }

    var hasEffects: Bool {
        overdrive.on && overdrive.times > 1 || equalizer.on && !equalizer.isFlat || balance?.on == true || headphones?.on == true || fullSound || units.contains(where: \.on)
    }

    /// `turnedDown` is how far the output's own volume is below its loudest, in decibels.
    func values(boostGain: Double, silent: Bool = false, fade: Bool = false, turnedDown: Double = 0) -> ChainValues {
        var v = ChainValues()
        let level = level
        // Below 100% the slider follows the ear; above it, 200% is twice the sound.
        v.gain = muted || silent ? 0 : Float((level <= 1 ? level * level : level) * (boost ? boostGain : 1))
        v.slow = fade
        v.loud = boost || level > 1
        guard !bypass else { return v }
        var preamp = 0.0
        if equalizer.on, !equalizer.isFlat {
            v.filters += equalizer.filters
            preamp += equalizer.preamp
        }
        if let headphones, headphones.on {
            v.filters += headphones.filters
            preamp += headphones.preamp
        }
        if fullSound, turnedDown > 3 {
            // About what the equal-loudness curves say for music that's mixed to be played loud:
            // a quarter of a decibel of bass for each one it's turned down.
            let bass = (min(11, (turnedDown - 3) * 0.25) * 2).rounded() / 2
            v.filters.append(EQFilter(kind: .lowShelf, hz: 110, gain: bass, q: 0.6))
            v.filters.append(EQFilter(kind: .highShelf, hz: 8500, gain: bass * 0.3, q: 0.6))
            preamp -= bass * 0.4
        }
        v.preamp = Float(pow(10, preamp / 20))
        v.loud = v.loud || v.filters.contains { $0.gain > 0 }
        if let balance, balance.on, abs(balance.value) > 0.005 {
            let b = Float(balance.value)
            if b > 0 { v.ll = 1 - b; v.lr = balance.pans ? b : 0 } else { v.rr = 1 + b; v.rl = balance.pans ? -b : 0 }
        }
        return v
    }
}

/// Ten bands an octave apart.
struct Equalizer: Codable, Equatable {
    static let bands: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let range = -12...12

    var on = false
    var gains = [Double](repeating: 0, count: bands.count)
    var preamp = 0.0
    /// The preset these came from, until a band is moved.
    var preset: String? = "Flat"

    var isFlat: Bool { preamp == 0 && gains.allSatisfy { $0 == 0 } }
    var filters: [EQFilter] { zip(Self.bands, gains).filter { $0.1 != 0 }.map { EQFilter(hz: $0.0, gain: $0.1, q: 1.41) } }

    mutating func use(_ preset: EQChoice) {
        gains = preset.gains
        preamp = preset.preamp
        self.preset = preset.name
        on = true
    }
}

struct EQChoice: Codable, Equatable, Identifiable {
    var name: String
    var gains: [Double]
    var preamp = 0.0
    var id: String { name }

    static let builtIn: [EQChoice] = [
        EQChoice(name: "Flat", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EQChoice(name: "Acoustic", gains: [5, 5, 4, 1, 1.5, 1.5, 3.5, 4, 3.5, 2]),
        EQChoice(name: "Bass Booster", gains: [5.5, 4.5, 3.5, 2.5, 1, 0, 0, 0, 0, 0]),
        EQChoice(name: "Bass Reducer", gains: [-5.5, -4.5, -3.5, -2.5, -1, 0, 0, 0, 0, 0]),
        EQChoice(name: "Classical", gains: [5, 4, 3, 2.5, -1.5, -1.5, 0, 2.5, 3.5, 4]),
        EQChoice(name: "Dance", gains: [3.5, 6.5, 5, 0, 2, 3.5, 5, 4.5, 3.5, 0]),
        EQChoice(name: "Deep", gains: [5, 3.5, 1.5, 1, 3, 2.5, 1.5, -2, -3.5, -4.5]),
        EQChoice(name: "Electronic", gains: [4.5, 4, 1, 0, -2, 2, 1, 1.5, 4, 5]),
        EQChoice(name: "Hip-Hop", gains: [5, 4, 1.5, 3, -1, -1, 1.5, -0.5, 2, 3]),
        EQChoice(name: "Jazz", gains: [4, 3, 1.5, 2, -1.5, -1.5, 0, 1.5, 3, 4]),
        EQChoice(name: "Late Night", gains: [-4, -3, -1, 1.5, 3, 4, 4, 3, 1.5, 0]),
        EQChoice(name: "Latin", gains: [4.5, 3, 0, 0, -1.5, -1.5, -1.5, 0, 3, 4.5]),
        EQChoice(name: "Loudness", gains: [6, 4, 0, 0, -2, 0, -1, -5, 5, 1]),
        EQChoice(name: "Lounge", gains: [-3, -1.5, -0.5, 1.5, 4, 2.5, 0, -1.5, 2, 1]),
        EQChoice(name: "Piano", gains: [3, 2, 0, 2.5, 3, 1.5, 3.5, 4.5, 3, 3.5]),
        EQChoice(name: "Pop", gains: [-1.5, -1, 0, 2, 4, 4, 2, 0, -1, -1.5]),
        EQChoice(name: "R&B", gains: [2.5, 7, 5.5, 1.5, -2, -1.5, 2.5, 2.5, 3, 4]),
        EQChoice(name: "Rock", gains: [5, 4, 3, 1.5, -0.5, -1, 0.5, 2.5, 3.5, 4.5]),
        EQChoice(name: "Small Speakers", gains: [5.5, 4.5, 3.5, 2.5, 1, 0, -1.5, -2.5, -3.5, -4]),
        EQChoice(name: "Spoken Word", gains: [-3.5, -0.5, 0, 0.5, 3.5, 4.5, 5, 4, 2.5, 0]),
        EQChoice(name: "Treble Booster", gains: [0, 0, 0, 0, 0, 1, 2.5, 3.5, 4.5, 5.5]),
        EQChoice(name: "Treble Reducer", gains: [0, 0, 0, 0, 0, -1, -2.5, -3.5, -4.5, -5.5]),
        EQChoice(name: "Vocal Booster", gains: [-1.5, -3, -3, 1.5, 3.5, 3.5, 3, 1.5, 0, -1.5]),
    ]
}

/// Outputs that play together.
struct OutputGroup: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    /// By UID. The first one that's connected leads: it has the volume keys.
    var members: [String] = []
}

struct FavoriteApp: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var path: String?
}

/// The whole setup under one name, to go back to with a click or a shortcut.
struct QuickConfig: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var setup: Setup
    var shortcut: Shortcut?

    struct Setup: Codable, Equatable {
        /// An output's UID or a group's ID.
        var output: String?
        var outputVolume: Double?
        var input: String?
        var inputVolume: Double?
        var alerts: String?
        var alertVolume: Double?
        var apps: [String: SourceSettings] = [:]
        var outputs: [String: SourceSettings] = [:]
        var favorites: [FavoriteApp] = []
    }
}
