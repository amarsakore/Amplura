import Foundation
import IOBluetooth
import UniformTypeIdentifiers

/// AirPods, and Beats with Apple's chip. macOS keeps their control channel to itself, so nothing is
/// sent from here: IOBluetoothDevice has a property for each of their settings, and setting one
/// makes macOS tell the buds. What the numbers mean is from NoiseBuddy and LibrePods' notes.
///
/// The properties aren't public. Each is looked for first (`macValue`), and a setting whose property
/// is missing, or that the model says it doesn't have, gets no control.
final class AppleDriver: BudsDriver {
    private enum Key {
        static let isApple = "isAppleDevice", product = "productID"
        static let hasANC = "isANCSupported", hasTransparency = "isTransparencySupported", mode = "listeningMode"
        /// Bits for the modes a press and hold goes through.
        static let holdModes = "listeningModeConfigs"
        static let hasEarDetection = "isInEarDetectionSupported", earDetection = "inEarDetect"
        static func hold(_ side: EarSide) -> String { side == .left ? "leftClickHoldMode" : "rightClickHoldMode" }
    }

    override class func recognises(_ device: IOBluetoothDevice) -> Bool {
        BasicDriver.recognises(device) && (device.macValue(Key.isApple) == 1 || (device.name ?? "").lowercased().contains("airpods"))
    }

    override class var needsChannel: Bool { false }
    override class var singleMeansOnePiece: Bool { false }

    // MARK: The link

    /// macOS doesn't say when something changes on the buds, such as the mode with a press and hold.
    private var timer: Timer?
    /// What was just changed here isn't read back until the buds have had time for it.
    private var settled = Date.distantPast

    override func linkOpened() {
        read()
        timer?.invalidate()
        timer = Timer.common(3, repeats: true) { [weak self] in self?.read() }
        timer?.tolerance = 1
    }

    override func linkClosed() {
        generation += 1
        timer?.invalidate()
        timer = nil
        settled = .distantPast
    }

    override func refresh() { read() }

    private func read() {
        guard link.isConnected else { return }
        var new = state
        let levels = link.macBattery ?? BatteryLevels()
        new.left = levels.left
        new.right = levels.right
        new.single = levels.single
        new.caseBattery = levels.caseBattery
        new.firmware = link.macText("accessoryFWVersion")
        new.productID = product.map { String(format: "%04X", $0) }
        if Date() >= settled {
            if !noiseModes.isEmpty, let mode = link.macValue(Key.mode).flatMap(Self.mode) { (new.mode, new.level) = mode }
            if new.mode != nil, let bits = link.macValue(Key.holdModes), bits != 0 {
                new.holdModes = Set(Self.holdBits.filter { bits & $0.bit != 0 }.map(\.mode))
            }
            if link.macValue(Key.hasEarDetection) == 1, let on = link.macValue(Key.earDetection) {
                new.switches[.wearDetection] = on == 1
            }
            for side in EarSide.allCases {
                new.gestures[side] = link.macValue(Key.hold(side)).flatMap(Self.action).map { [.hold: $0] }
            }
        }
        let hasCase = levels.caseBattery != nil && levels.caseBattery != state.caseBattery
        state = new
        if hasCase { link.driverRead(.caseBattery) }
    }

    /// The state shows the change straight away. A moment later it's read back, so if the buds have
    /// turned it down, the app shows what they really do.
    private var generation = 0

    private func set(_ key: String, _ value: Int, _ change: (inout BudsState) -> Void) {
        link.note("macOS: \(key) = \(value)")
        link.setMacValue(value, for: key)
        var new = state
        change(&new)
        state = new
        settled = Date() + 1.5
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, self.generation == gen else { return }
            self.read()
        }
    }

    // MARK: The model

    private var product: Int? { link.macValue(Key.product).flatMap { $0 == 0 ? nil : $0 } }

    /// macOS has the names, also of models newer than this app.
    override var modelName: String? {
        guard let product else { return nil }
        let type = UTType(tag: "76:\(product)", tagClass: UTTagClass(rawValue: "public.bluetooth-vendor-product-id"), conformingTo: nil)
        return Self.names[product] ?? type.flatMap { $0.isDynamic ? nil : $0.localizedDescription }
    }

    /// The ones macOS has without a name.
    private static let names = [0x201F: "AirPods Max (USB-C)", 0x2024: "AirPods Pro 2 (USB-C)", 0x2027: "AirPods Pro 3", 0x202D: "AirPods Max 2"]

    // MARK: Noise control

    override var noiseModes: [NoiseMode] {
        let anc = link.macValue(Key.hasANC) == 1, transparency = link.macValue(Key.hasTransparency) == 1
        guard anc || transparency else { return [] }
        return [.off] + (transparency ? [.transparency] : []) + (anc ? [.anc] : [])
    }

    /// Adaptive is a mode of its own on AirPods. Here it's one of ANC's levels, as on other brands.
    override var ancLevels: [ANCLevel] { hasAdaptive ? [.max, .adaptive] : [] }

    /// macOS has no property for it, so it's the models known to have it, and any that uses it.
    private var hasAdaptive: Bool {
        state.level == .adaptive || state.holdModes?.contains(.adaptive) == true
            || product.map([0x2014, 0x2024, 0x2027].contains) == true
    }

    private static func mode(_ value: Int) -> (NoiseMode, ANCLevel?)? {
        switch value {
        case 1: (.off, nil)
        case 2: (.anc, .max)
        case 3: (.transparency, nil)
        case 4: (.anc, .adaptive)
        default: nil  // not known yet
        }
    }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard noiseModes.contains(mode) else { return false }
        let applied: ANCLevel = (level == .adaptive && hasAdaptive) ? .adaptive : .max
        let value = switch mode {
        case .off: 1
        case .transparency: 3
        case .anc: applied == .adaptive ? 4 : 2
        }
        set(Key.mode, value) { $0.mode = mode; if mode == .anc { $0.level = applied } }
        return true
    }

    // MARK: Press and hold

    private static let holdBits: [(bit: Int, mode: HoldMode)] = [(1, .off), (2, .anc), (4, .transparency), (8, .adaptive)]

    override var holdModeChoices: [HoldMode] {
        HoldMode.allCases.filter { $0 != .adaptive || hasAdaptive }
    }
    override var holdModeMinimum: Int { 2 }

    override func setHoldModes(_ modes: Set<HoldMode>) {
        guard modes.count >= holdModeMinimum, modes.isSubset(of: Set(holdModeChoices)) else { return }
        set(Key.holdModes, Self.holdBits.reduce(0) { modes.contains($1.mode) ? $0 | $1.bit : $0 }) { $0.holdModes = modes }
    }

    private static func action(_ value: Int) -> GestureAction? {
        switch value {
        case 1: .noiseControl
        case 5: .assistant
        default: nil
        }
    }

    /// A press and hold always does one of the two.
    override var canStopGestures: Bool { false }
    override func gestureActions(for gesture: Gesture, current: GestureAction?) -> [GestureAction] { [.noiseControl, .assistant] }

    override func setGesture(_ action: GestureAction, for gesture: Gesture, side: EarSide) {
        guard gesture == .hold, state.gestures[side] != nil, [.noiseControl, .assistant].contains(action) else { return }
        set(Key.hold(side), action == .assistant ? 5 : 1) { $0.gestures[side] = [.hold: action] }
    }

    // MARK: Ear detection

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard setting == .wearDetection, state.switches[setting] != nil else { return }
        set(Key.earDetection, on ? 1 : 0) { $0.switches[setting] = on }
    }
}
