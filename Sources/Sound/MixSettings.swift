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
    var even: Even?
    var width: Width?
    var crossfeed: Crossfeed?
    var spatial: Spatial?
    var headphones: HeadphoneProfile?
    var units: [UnitSettings] = []
    /// All effects off for now, each keeping its own switch.
    var bypass = false
    /// Amplura doesn't touch this app at all.
    var leaveAlone = false
    /// Apps only: turned down while something else plays.
    var stepsBack = false
    /// Outputs only: more bass and a little more treble the lower the volume, as ears hear less of them then.
    var fullSound = false
    /// Outputs only: it says it has a volume, but that does nothing, so Amplura does it.
    var softVolume = false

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
        even = value(.even, nil)
        width = value(.width, nil)
        crossfeed = value(.crossfeed, nil)
        spatial = value(.spatial, nil)
        headphones = value(.headphones, nil)
        units = value(.units, [])
        bypass = value(.bypass, false)
        leaveAlone = value(.leaveAlone, false)
        fullSound = value(.fullSound, false)
        softVolume = value(.softVolume, false)
        stepsBack = value(.stepsBack, false)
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

    /// Brings loud and quiet parts closer together, so neither needs a hand on the volume.
    struct Even: Codable, Equatable {
        var on = true
        var strong = false
    }

    /// 0 is mono, 1 as it came, 2 as wide as it gets.
    struct Width: Codable, Equatable {
        var on = true
        var value = 1.0
    }

    /// Lets each ear hear a little of the other side, as with speakers.
    struct Crossfeed: Codable, Equatable {
        var on = true
        /// 1 to 3.
        var strength = 2
        var amount: Float { [0.18, 0.3, 0.42][min(3, max(1, strength)) - 1] }
    }

    /// Speakers around you, heard through headphones. Takes the place of crossfeed while it's on.
    struct Spatial: Codable, Equatable {
        var on = true
        /// 0 no room, 1 a room, 2 a hall.
        var room = 1
        /// 0 natural (Apple's HRTF), 1 light (time and level between the ears only).
        var mode = 0
        /// How much of it is heard, 0 to 1.
        var amount = 1.0
        /// The bass, which stays out of the 3D, in dB.
        var bass = 0.0
        /// Which of the seven speakers play: front left and right, middle, sides, back left and right.
        var speakers = [Bool](repeating: true, count: 7)

        init() {}

        init(from decoder: Decoder) throws {  // settings saved before a field was there keep the rest
            let c = try decoder.container(keyedBy: CodingKeys.self)
            on = (try? c.decodeIfPresent(Bool.self, forKey: .on)) ?? true
            room = (try? c.decodeIfPresent(Int.self, forKey: .room)) ?? 1
            mode = (try? c.decodeIfPresent(Int.self, forKey: .mode)) ?? 0
            amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? 1
            bass = (try? c.decodeIfPresent(Double.self, forKey: .bass)) ?? 0
            speakers = (try? c.decodeIfPresent([Bool].self, forKey: .speakers)).flatMap { $0.count == 7 ? $0 : nil } ?? speakers
        }

        static let rooms = ["No Room", "Room", "Hall"]
        static let modes = ["Natural", "Light"]
        static let basses = [-6.0, 0, 3, 6]
        static let speakerNames = ["Front left", "Front right", "Middle", "Side left", "Side right", "Back left", "Back right"]
        /// One bit for each speaker that plays.
        var speakerMask: UInt8 { speakers.enumerated().reduce(0) { $0 | ($1.element ? 1 << $1.offset : 0) } }
        /// Heard at all.
        var isOn: Bool { on && amount > 0.005 }
        var summary: String { "\(Self.modes[min(1, max(0, mode))]) · \(Self.rooms[min(2, max(0, room))])" }
    }

    /// Switches the 3D on and then makes the change to it.
    mutating func choose3D(_ change: (inout Spatial) -> Void) {
        var new = spatial ?? .init()
        new.on = true
        if new.amount <= 0.005 { new.amount = 1 }
        change(&new)
        spatial = new
    }

    /// Without effects, as loud as it is.
    var withoutEffects: SourceSettings {
        var new = SourceSettings()
        new.volume = volume
        new.muted = muted
        new.softVolume = softVolume
        return new
    }

    /// How loud the slider says it is, 1 being as it came.
    var level: Double { volume * Double(overdrive.on && !bypass ? overdrive.times : 1) }

    /// Below 100% the slider follows the ear; above it, 200% is twice the sound.
    static func gain(_ level: Double) -> Double { level <= 1 ? level * level : level }

    /// As loud as it was with this boost on top, but by its volume and Extra loud alone. That goes up to 4×.
    func mergingBoost(_ boostGain: Double) -> SourceSettings {
        var new = self
        new.boost = false
        let gain = Self.gain(level) * boostGain, wanted = gain <= 1 ? gain.squareRoot() : gain
        var times = 1  // with its effects off Extra loud does nothing, so then it's the volume alone
        if !bypass {
            times = min(4, max(overdrive.on ? overdrive.times : 2, Int(min(4, wanted.rounded(.up)))))
            new.overdrive = Overdrive(on: true, times: times)
        }
        new.volume = min(1, wanted / Double(times))
        return new
    }

    var hasEffects: Bool {
        overdrive.on && overdrive.times > 1 || equalizer.on && !equalizer.isFlat || balance?.on == true || even?.on == true || width.map { $0.on && $0.value != 1 } == true
            || crossfeed?.on == true || spatial?.on == true || headphones?.on == true || fullSound || units.contains(where: \.on)
    }

    /// `turnedDown` is how far the output's own volume is below its loudest, in decibels, and `quieter`
    /// what's left of the level while the app steps back.
    /// `spatial` is whether 3D can be used where it plays: on headphones, and not on earbuds making their own.
    func values(boostGain: Double, silent: Bool = false, fade: Bool = false, turnedDown: Double = 0, quieter: Double = 1,
                spatial spatialAllowed: Bool = true) -> ChainValues {
        var v = ChainValues()
        let level = level
        v.gain = muted || silent ? 0 : Float(Self.gain(level) * (boost ? boostGain : 1) * quieter * quieter)
        v.slow = fade
        v.loud = boost || level > 1
        guard !bypass else { return v }
        var preamp = 0.0
        if equalizer.on, !equalizer.isFlat {
            v.filters += equalizer.filters
            preamp += equalizer.preamp
        } else if headphones?.on == true {
            v.filters += Equalizer().filters  // flat, so the profile keeps its places when the equalizer comes and goes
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
        if let even, even.on { v.even = even.strong ? 0.85 : 0.5; v.loud = true }
        if let crossfeed, crossfeed.on { v.cross = crossfeed.amount }
        // Switched off it stays ready at none of the way, so switching it back is at once and doesn't
        // make the sound start again; taking it out of the effects lets go of it.
        if spatialAllowed, let spatial {
            let on = spatial.on && spatial.amount > 0.005
            v.spatial = Spatializer.kind(Spatializer.Room(rawValue: spatial.room) ?? .room, Spatializer.Mode(rawValue: spatial.mode) ?? .natural)
            v.spatialAmount = on ? Float(min(1, spatial.amount)) : 0
            v.spatialBass = Float(pow(10, spatial.bass / 20))
            v.spatialSpeakers = spatial.speakerMask
            if on {
                v.cross = 0  // they'd do the same work twice
                v.loud = true  // it adds bass, treble and a room, so the limiter keeps the same room to spare as for a boost
            }
        }
        if let balance, balance.on, abs(balance.value) > 0.005 {
            let b = Float(balance.value)
            if b > 0 { v.ll = 1 - b; v.lr = balance.pans ? b : 0 } else { v.rr = 1 + b; v.rl = balance.pans ? -b : 0 }
        }
        if let width, width.on, abs(width.value - 1) > 0.005 {
            // First what the sides share and what they don't, then the balance.
            let same = Float(1 + width.value) / 2, other = Float(1 - width.value) / 2, b = v
            v.ll = same * b.ll + other * b.rl
            v.rl = other * b.ll + same * b.rl
            v.rr = same * b.rr + other * b.lr
            v.lr = other * b.rr + same * b.lr
            v.loud = v.loud || width.value > 1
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
    /// One filter for every band, flat ones too: each band keeps its place in the chain, so moving
    /// one through 0 dB doesn't make the others glide into each other's places.
    var filters: [EQFilter] { zip(Self.bands, gains).map { EQFilter(hz: $0.0, gain: $0.1, q: 1.41) } }

    mutating func use(_ preset: EQChoice) {
        guard preset.gains.count == Self.bands.count else { return }
        gains = preset.gains
        preamp = preset.preamp
        self.preset = preset.name
        on = true
    }
}

extension Equalizer {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = (try? c.decodeIfPresent(Bool.self, forKey: .on)) ?? false
        gains = (try? c.decodeIfPresent([Double].self, forKey: .gains)).flatMap { $0.count == Self.bands.count ? $0 : nil } ?? gains
        preamp = (try? c.decodeIfPresent(Double.self, forKey: .preamp)) ?? 0
        preset = try? c.decodeIfPresent(String.self, forKey: .preset)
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
    var start: Start?

    /// What makes it start by itself: an output that connects, by UID, or an app that opens, by bundle ID.
    struct Start: Codable, Equatable {
        enum Kind: String, Codable { case output, app }
        var kind: Kind
        var id: String
        var name: String
    }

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
