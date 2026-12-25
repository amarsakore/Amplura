import Foundation

// What the popover and Settings show, in terms every brand of earbuds shares. Each brand's driver
// (see BudsDriver) translates its own protocol to and from these types.
//
// The types with UInt8 raw values started out with the OPPO protocol's numbers. OppoDriver sends
// them as they are, and saved settings store them, so they can't change; other drivers map theirs.

/// Everything one pair of buds has told its driver. nil or empty means the buds don't have it or
/// haven't said yet, and its control is left out.
struct BudsState: Equatable {
    struct Battery: Equatable {
        var level: Int
        var charging: Bool
    }

    /// A device the buds are paired with (multipoint).
    struct Host: Identifiable, Equatable {
        var id: String { address }
        var address: String  // AA:BB:CC:DD:EE:FF
        var name: String
        var connected: Bool
        var isThisMac: Bool
    }

    enum Wear { case inCase, outOfEar, inEar }

    /// The maker's ID for the model.
    var productID: String?
    var firmware: String?
    var left: Battery?
    var right: Battery?
    /// One level for the whole pair, from headphones and buds that don't tell left from right.
    var single: Battery?
    /// The case's live level; nil while the lid is closed, since the buds can't see the case then.
    var caseBattery: Battery?
    var wear: [EarSide: Wear] = [:]
    /// The bud that's in the case while the other is used. With the lid closed it's off, so its level is
    /// from before. Both in the case aren't in this: they're connected, so the lid is open.
    var sideInCase: EarSide? {
        let sides = EarSide.allCases.filter { wear[$0] == .inCase }
        return sides.count == 1 ? sides[0] : nil
    }
    /// The levels of what's in use.
    var batteriesInUse: [Battery] { [sideInCase == .left ? nil : left, sideInCase == .right ? nil : right, single].compactMap { $0 } }
    var hosts: [Host] = []
    /// The address of the device the buds were asked to disconnect, until they have.
    var leavingHost: String?
    /// The address of the one they were asked to disconnect and didn't.
    var stuckHost: String?

    var mode: NoiseMode?
    var level: ANCLevel?
    /// The modes touch & hold switches between when it's set to Noise control. One set for both buds.
    var holdModes: Set<HoldMode>?
    var gameMode: Bool?
    /// Golden Sound: the buds apply the hearing profile from HeyMelody's hearing test.
    var goldenSound: Bool?
    /// When the stored hearing profile was made, as HeyMelody named it.
    var hearingProfile: String?
    var switches: [BudsSwitch: Bool] = [:]
    /// The buds just turned down a noise mode because one of them isn't worn.
    var needsBothIn = false
    /// How loud the buds' own sounds are, 1 to 10.
    var promptVolume: Int?
    /// Bass boost's level, -5 to +5.
    var bassLevel: Int?

    var eqID: UInt8?
    var customEQs: [CustomEQ] = []

    var gestures: [EarSide: [Gesture: GestureAction]] = [:]
    var callGestures: [EarSide: [CallGesture: CallAction]] = [:]
    /// What sliding along the stem does, on buds that report it.
    var slides: [EarSide: SlideAction] = [:]
    /// Every tap and hold was set to None by Stop gestures.
    var gesturesPaused = false

    var findingBuds = false
    var fitTestRunning = false
    var fitResult: [EarSide: FitResult] = [:]
    var fitTestError: String?
}

/// One battery reading; nil where a level isn't known.
struct BatteryLevels: Equatable {
    var left: BudsState.Battery?
    var right: BudsState.Battery?
    var single: BudsState.Battery?
    var caseBattery: BudsState.Battery?

    var isEmpty: Bool { self == BatteryLevels() }
    var lowest: Int? { [left?.level, right?.level, single?.level].compactMap { $0 }.min() }
}

/// Settings that only some buds have. The popover shows one only when the driver says the buds
/// support it.
enum DeviceFeature: CaseIterable {
    case noiseControl, equalizer, customEQ, lowLatency, findBuds, gestures
}

// MARK: - Noise control

enum NoiseMode: String, CaseIterable, Identifiable {
    case off, transparency, anc
    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .transparency: "Transparency"
        case .anc: "Noise Cancellation"
        }
    }

    var shortTitle: String {
        switch self {
        case .off: "Off"
        case .transparency: "Transparency"
        case .anc: "ANC"
        }
    }

    var symbol: String {
        switch self {
        case .off: "circle.slash"
        case .transparency: "ear.and.waveform"
        case .anc: "waveform.slash"
        }
    }
}

enum ANCLevel: String, CaseIterable, Identifiable {
    case smart, max, moderate, mild, adaptive
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// A mode touch & hold can switch to, as HeyMelody lists them.
enum HoldMode: String, CaseIterable, Identifiable {
    case anc, adaptive, transparency, off
    var id: String { rawValue }

    var title: String {
        switch self {
        case .anc: "Noise cancellation"
        case .adaptive: "Adaptive"
        case .transparency: "Transparency"
        case .off: "Off"
        }
    }
}

// MARK: - Switches and the fit check

/// On/off settings beyond low latency and Golden Sound, shown only when the buds report them.
enum BudsSwitch: UInt8, CaseIterable, Identifiable {
    case spatialAudio = 0x1B, bassBoost = 0x1D, wearDetection = 0x04, smartVolume = 0x1C, vocalEnhance = 0x09
    case dualConnection = 0x11

    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .spatialAudio: "3D audio"
        case .bassBoost: "Bass boost"
        case .wearDetection: "Auto play and pause"
        case .smartVolume: "Smart volume"
        case .vocalEnhance: "Clear voices"
        case .dualConnection: "Dual connection"
        }
    }

    /// For a row with room for a few words.
    func short(headphones: Bool) -> String {
        switch self {
        case .spatialAudio: "Sound all around you"
        case .bassBoost: "Deeper bass"
        case .wearDetection: headphones ? "When you take them off" : "When you take one out"
        case .smartVolume: "Follows the noise around you"
        case .vocalEnhance: "In calls and videos"
        case .dualConnection: "Two devices at once"
        }
    }

    var symbol: String {
        switch self {
        case .spatialAudio: "move.3d"
        case .bassBoost: "hifispeaker"
        case .wearDetection: "playpause"
        case .smartVolume: "speaker.wave.2"
        case .vocalEnhance: "person.wave.2"
        case .dualConnection: "laptopcomputer.and.iphone"
        }
    }

    func detail(headphones: Bool) -> String {
        switch self {
        case .spatialAudio: "Spatial sound made by the \(headphones ? "headphones" : "buds")."
        case .bassBoost: "Deeper bass, at a level you pick."
        case .wearDetection:
            headphones ? "Pauses when you take them off and plays when you put them back on."
                : "Pauses when you take a bud out and plays when you put it back."
        case .smartVolume: "Adjusts the volume to the noise around you."
        case .vocalEnhance: "Brings voices forward in calls and videos."
        case .dualConnection: "Stay connected to two devices at once. Turning it off disconnects the other one."
        }
    }
}

/// How well an ear tip seals, from the fit check.
enum FitResult: Equatable {
    case good, average, poor, notMeasured

    var title: String {
        switch self {
        case .good: "Good seal"
        case .average: "Average seal"
        case .poor: "Poor seal"
        case .notMeasured: "Not measured"
        }
    }
}

// MARK: - Equalizer

/// One choice in the equalizer row: a preset on the buds, or one of the app's saved EQs.
struct EQPreset: Identifiable, Hashable {
    enum Source: Hashable { case buds(UInt8), saved(Int) }
    let id: Source
    let name: String
}

/// A custom EQ kept in the app. The buds have one custom slot; choosing a saved EQ loads its
/// name and band gains into it.
struct SavedEQ: Codable, Equatable {
    var name: String
    var gains: [Int]
}

/// A user EQ stored on the buds: bands of (frequency in Hz, gain in dB) within min...max dB.
struct CustomEQ: Equatable {
    var id: UInt8
    var name: String
    var minGain: Int
    var maxGain: Int
    var bands: [(hz: Int, gain: Int)]

    static func == (a: CustomEQ, b: CustomEQ) -> Bool {
        a.id == b.id && a.name == b.name && a.minGain == b.minGain && a.maxGain == b.maxGain
            && a.bands.map(\.hz) == b.bands.map(\.hz) && a.bands.map(\.gain) == b.bands.map(\.gain)
    }
}

// MARK: - Gestures

enum EarSide: UInt8, CaseIterable, Identifiable {
    case left = 1, right = 2
    var id: UInt8 { rawValue }
    var title: String { self == .left ? "Left" : "Right" }
}

/// Touch gestures in the music context. On the wire a gesture is two bytes: context (01 = music,
/// 06 = during a call) then the gesture code.
enum Gesture: UInt8, CaseIterable, Identifiable {
    case singleTap = 1, doubleTap = 2, tripleTap = 3, hold = 4
    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .singleTap: "Single tap"
        case .doubleTap: "Double tap"
        case .tripleTap: "Triple tap"
        case .hold: "Touch & hold"
        }
    }
}

/// What sliding a finger along a bud's stem does (music gesture 05). With None the buds drop the
/// 01-05 entry and report 02-05 and 03-05 as 00 instead; writing 01-05 00 gets the same state.
enum SlideAction: UInt8, CaseIterable, Identifiable {
    case none = 0x00, volume = 0x07, switchTrack = 0x0A
    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .none: "None"
        case .volume: "Volume"
        case .switchTrack: "Switch track"
        }
    }

    var symbol: String {
        switch self {
        case .none: "nosign"
        case .volume: "speaker.wave.2.fill"
        case .switchTrack: "forward.end.alt.fill"
        }
    }
}

/// Gestures in the call context (06). The buds also report a triple tap there, which HeyMelody
/// doesn't offer, so it's left alone.
enum CallGesture: UInt8, CaseIterable, Identifiable {
    case doubleTap = 2, hold = 6
    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .doubleTap: "Double tap"
        case .hold: "Long touch & hold"
        }
    }
}

/// What a call gesture does. Codes from the buds' own gesture list, matched against HeyMelody.
enum CallAction: UInt8, CaseIterable, Identifiable {
    case none = 0x00, decline = 0x1C, answerOrEnd = 0x1D
    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .none: "None"
        case .decline: "Decline call"
        case .answerOrEnd: "Answer / end call"
        }
    }

    var symbol: String {
        switch self {
        case .none: "nosign"
        case .decline: "phone.down.fill"
        case .answerOrEnd: "phone.fill"
        }
    }
}

enum GestureAction: UInt8, CaseIterable, Identifiable {
    case none = 0x00, playPause = 0x01, assistant = 0x03, assistantRealme = 0x04, previous = 0x05, next = 0x06
    case noiseControl = 0x08, volumeUp = 0x0B, volumeDown = 0x0C, lowLatency = 0x11
    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .none: "None"
        case .playPause: "Play / Pause"
        case .assistant, .assistantRealme: "Voice assistant"
        case .previous: "Previous track"
        case .next: "Next track"
        case .noiseControl: "Noise control"
        case .volumeUp: "Volume up"
        case .volumeDown: "Volume down"
        case .lowLatency: "Low latency"
        }
    }

    var symbol: String {
        switch self {
        case .none: "nosign"
        case .playPause: "playpause.fill"
        case .assistant, .assistantRealme: "mic.fill"
        case .previous: "backward.fill"
        case .next: "forward.fill"
        case .noiseControl: "waveform"
        case .volumeUp: "speaker.plus.fill"
        case .volumeDown: "speaker.minus.fill"
        case .lowLatency: "gamecontroller.fill"
        }
    }
}
