import Foundation
import IOBluetooth

/// What the drivers in this folder share: finding the buds by service or name, work tied to one
/// link, and the parts of equalizers and gestures that don't depend on the brand.
///
/// They're written from protocol documentation and recorded traffic, not from the earbuds
/// themselves, so they keep to a few rules. They send only documented commands, show a setting only
/// once the buds have reported it, and if the buds don't answer, the app falls back to BasicDriver.
class BrandDriver: BudsDriver {
    // MARK: Finding the buds

    /// Control services only this brand has, best first. They also identify buds that were renamed.
    class var services: [String] { [] }
    /// Words that mark this brand's earbuds in a Bluetooth name, in lower case.
    class var names: [String] { [] }
    /// Whether the buds take commands on the standard serial port. Many brands have one, so it only
    /// counts together with the name.
    class var usesSerialPort: Bool { false }

    class func isNamed(_ name: String) -> Bool { names.contains { name.contains($0) } }

    override class func recognises(_ device: IOBluetoothDevice) -> Bool {
        hasControlService(device) || isNamed((device.name ?? "").lowercased())
    }

    override class func hasControlService(_ device: IOBluetoothDevice) -> Bool {
        !device.isSpeaker && services.contains { device.getServiceRecord(for: .named($0)) != nil }
    }

    override class func controlChannels(on device: IOBluetoothDevice) -> [BluetoothRFCOMMChannelID] {
        var channels = services.compactMap { device.channel(of: .named($0)) }
        if usesSerialPort, let port = device.channel(of: .serialPort) { channels.append(port) }
        return channels
    }

    override class func basicsIfSilent(_ device: IOBluetoothDevice) -> Bool { true }

    // MARK: The link

    /// Counts links, so work planned on an earlier one doesn't run on this one.
    private var linkNumber = 0
    private var findTimer: Timer?

    final override func linkOpened() {
        linkNumber += 1
        opened()
    }

    final override func linkClosed() {
        linkNumber += 1
        findTimer?.invalidate()
        findTimer = nil
        state.findingBuds = false
        closed()
    }

    /// Stops the loud locator sound by itself after 30 s, matching OppoDriver and SamsungDriver.
    final func scheduleFindStop(_ start: Bool) {
        findTimer?.invalidate()
        findTimer = nil
        if start {
            findTimer = Timer.common(30, repeats: false) { [weak self] in self?.findBuds(false) }
        }
    }

    /// For subclasses, in place of linkOpened and linkClosed.
    func opened() {}
    func closed() {}

    /// Runs something later, unless the link is gone by then.
    final func after(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        let number = linkNumber
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.linkNumber == number, self.link.isConnected else { return }
            work()
        }
    }

    /// The levels macOS has, for buds that don't report their battery to the app. Only once they've
    /// answered something, so silent ones still get BasicDriver.
    final func showMacBattery() {
        guard state != BudsState(), let levels = link.macBattery else { return }
        var new = state
        new.left = levels.left
        new.right = levels.right
        new.single = levels.single
        new.caseBattery = levels.caseBattery
        state = new
        if levels.caseBattery != nil { link.driverRead(.caseBattery) }
    }

    // MARK: Equalizer

    /// The custom EQ these buds have room for, once the driver knows there is one.
    final var customSlot: (id: UInt8, hz: [Int], range: ClosedRange<Int>)?
    private var slotWrite = Date.distantPast

    /// Shows the custom EQ. Pass the bands the buds reported, or nil if all they said is that they
    /// have one: then it shows what was there last.
    final func showCustomEQ(_ gains: [Int]?) {
        guard let slot = customSlot else { return }
        // Right after a change the buds may still send what they had before.
        if gains != nil, Date().timeIntervalSince(slotWrite) < 1.5 { return }
        let known = gains ?? storedSlot?.gains
        putCustomEQ(known ?? [])
        guard let known, known.count == slot.hz.count else { return }
        if gains != nil { storedSlot = (slotName, known) }
        link.driverRead(.customEQs)
    }

    final override func setCustomEQ(name: String?, gains: [Int]) {
        guard let slot = customSlot, !state.customEQs.isEmpty, gains.count == slot.hz.count else { return }
        let gains = gains.map { min(max($0, slot.range.lowerBound), slot.range.upperBound) }
        slotWrite = Date()
        storedSlot = (name ?? slotName, gains)
        putCustomEQ(gains)
        state.eqID = slot.id
        writeCustomEQ(gains)
        link.driverRead(.customEQs)  // the first time, this is what puts it in the app's list
    }

    /// Sends the bands of the custom EQ to the buds and makes it the one playing.
    func writeCustomEQ(_ gains: [Int]) { writeGains(zip(gains, units).map { $0 * $1 }) }

    /// Some buds only know band gains. For those the presets are gains too, in the buds' own units,
    /// and the subclass overrides these three and sets customSlot to an ID above the presets.
    class var gainPresets: [(name: String, gains: [Int])] { [] }
    /// The buds' units per dB, for each band.
    class var gainUnits: [Int] { [] }
    func writeGains(_ gains: [Int]) {}

    private var units: [Int] { (customSlot?.hz.indices).map { $0.map { Self.gainUnits.at($0) ?? 1 } } ?? [] }

    override var eqPresets: [EQPreset] {
        Self.gainPresets.enumerated().map { EQPreset(id: .buds(UInt8($0.offset)), name: $0.element.name) }
    }

    override func setEQ(_ id: UInt8) {
        guard state.eqID != nil, let slot = customSlot else { return }
        if let preset = Self.gainPresets.at(Int(id)) {
            slotWrite = Date()
            state.eqID = id
            writeGains(preset.gains)
        } else if id == slot.id, let custom = state.customEQs.first {
            setCustomEQ(name: nil, gains: custom.bands.map(\.gain))
        }
    }

    /// Shows the gains the buds reported: as a preset if they're exactly one, otherwise as the custom EQ.
    final func showGains(_ gains: [Int]) {
        guard let slot = customSlot, gains.count == slot.hz.count, Date().timeIntervalSince(slotWrite) >= 1.5 else { return }
        if let preset = Self.gainPresets.firstIndex(where: { $0.gains == gains }) {
            showCustomEQ(nil)
            state.eqID = UInt8(preset)
        } else {
            showCustomEQ(zip(gains, units).map { Int((Double($0) / Double($1)).rounded()) })
            state.eqID = slot.id
        }
    }

    private func putCustomEQ(_ gains: [Int]) {
        guard let slot = customSlot else { return }
        let bands = slot.hz.enumerated().map { (hz: $0.element, gain: gains.at($0.offset) ?? 0) }
        state.customEQs = [CustomEQ(id: slot.id, name: slotName, minGain: slot.range.lowerBound,
                                    maxGain: slot.range.upperBound, bands: bands)]
    }

    /// These buds keep only the bands, so the app remembers the name that goes with them.
    private var slotName: String { storedSlot?.name ?? "Custom" }

    /// What was last in the custom EQ: address → [name, gains].
    private var storedSlot: (name: String, gains: [Int])? {
        get {
            guard let key = link.deviceAddress,
                  let slot = UserDefaults.standard.dictionary(forKey: "eqSlots")?[key] as? [String: Any],
                  let name = slot["name"] as? String, let gains = slot["gains"] as? [Int] else { return nil }
            return (name, gains)
        }
        set {
            guard let key = link.deviceAddress, let newValue else { return }
            var all = UserDefaults.standard.dictionary(forKey: "eqSlots") ?? [:]
            all[key] = ["name": newValue.name, "gains": newValue.gains] as [String: Any]
            UserDefaults.standard.set(all, forKey: "eqSlots")
        }
    }

    // MARK: Gestures

    /// The buds' codes for what a tap or hold can do, in the order to offer them. An action with
    /// several codes is set with the first.
    class var gestureTable: [(code: UInt8, action: GestureAction)] { [] }

    /// What each tap and hold does now, in the buds' own codes. Codes the app has no name for are
    /// kept but not shown.
    final var gestureCodes: [EarSide: [Gesture: UInt8]] = [:] {
        didSet { if gestureCodes != oldValue { showGestures() } }
    }
    private var gestureWrite = Date.distantPast

    /// Sends one gesture's new code to the buds.
    func writeGesture(_ code: UInt8, for gesture: Gesture, side: EarSide) {}

    override func gestureActions(for gesture: Gesture, current: GestureAction?) -> [GestureAction] {
        var actions: [GestureAction] = []
        for (_, action) in Self.gestureTable where !actions.contains(action) {
            if action == .noiseControl, !supports(.noiseControl) { continue }
            if action == .lowLatency, !supports(.lowLatency) { continue }
            actions.append(action)
        }
        if let current, !actions.contains(current) { actions.append(current) }
        return actions
    }

    final override func setGesture(_ action: GestureAction, for gesture: Gesture, side: EarSide) {
        guard gestureCodes[side]?[gesture] != nil,
              let code = Self.gestureTable.first(where: { $0.action == action })?.code else { return }
        gestureWrite = Date()
        gestureCodes[side]?[gesture] = code
        writeGesture(code, for: gesture, side: side)
    }

    /// Saved codes of stopped gestures: address → "side-gesture" → code.
    private static let pausedKey = "pausedGestureCodes"

    private var pausedCodes: [String: Int]? {
        get {
            guard let key = link.deviceAddress else { return nil }
            return (UserDefaults.standard.dictionary(forKey: Self.pausedKey) as? [String: [String: Int]])?[key]
        }
        set {
            guard let key = link.deviceAddress else { return }
            var all = UserDefaults.standard.dictionary(forKey: Self.pausedKey) as? [String: [String: Int]] ?? [:]
            all[key] = newValue
            UserDefaults.standard.set(all, forKey: Self.pausedKey)
        }
    }

    /// The gestures the app shows, in a fixed order.
    private var shownGestures: [(side: EarSide, gesture: Gesture, code: UInt8)] {
        EarSide.allCases.flatMap { side in
            Gesture.allCases.compactMap { gesture in
                gestureCodes[side]?[gesture].flatMap { Self.action(for: $0) == nil ? nil : (side, gesture, $0) }
            }
        }
    }

    private static func action(for code: UInt8) -> GestureAction? { gestureTable.first { $0.code == code }?.action }

    final override func pauseGestures() {
        guard !state.gesturesPaused, let none = Self.gestureTable.first(where: { $0.action == .none })?.code else { return }
        let on = shownGestures.filter { $0.code != none }
        guard !on.isEmpty else { return }
        pausedCodes = Dictionary(uniqueKeysWithValues: on.map { ("\($0.side.rawValue)-\($0.gesture.rawValue)", Int($0.code)) })
        for entry in on { setGesture(.none, for: entry.gesture, side: entry.side) }
    }

    final override func resumeGestures() {
        guard let saved = pausedCodes else { return }
        pausedCodes = nil
        gestureWrite = Date()
        for side in EarSide.allCases {
            for gesture in Gesture.allCases {
                guard let code = saved["\(side.rawValue)-\(gesture.rawValue)"].flatMap(UInt8.init(exactly:)) else { continue }
                gestureCodes[side, default: [:]][gesture] = code
                writeGesture(code, for: gesture, side: side)
            }
        }
        showGestures()
    }

    /// Stopped means codes were saved here and every gesture is still off. One that's back on was
    /// set in the phone app, so the stop is over.
    private func showGestures() {
        var new = state
        new.gestures = gestureCodes.mapValues { $0.compactMapValues(Self.action) }.filter { !$0.value.isEmpty }
        if pausedCodes != nil {
            if new.gestures.values.allSatisfy({ $0.values.allSatisfy { $0 == .none } }) {
                new.gesturesPaused = true
            } else if Date().timeIntervalSince(gestureWrite) > 2 {
                pausedCodes = nil
                new.gesturesPaused = false
            }
        } else {
            new.gesturesPaused = false
        }
        state = new
    }
}

/// Sends requests one at a time: the next goes out when the buds have answered, or have had long
/// enough to.
final class RequestQueue<Request> {
    private(set) var current: Request?
    private var waiting: [Request] = []
    private var timer: Timer?
    private let timeout: TimeInterval
    private let send: (Request) -> Void

    init(timeout: TimeInterval = 2, send: @escaping (Request) -> Void) {
        self.timeout = timeout
        self.send = send
    }

    func add(_ request: Request) {
        waiting.append(request)
        next()
    }

    func answered() {
        timer?.invalidate()
        timer = nil
        current = nil
        next()
    }

    func clear() {
        timer?.invalidate()
        timer = nil
        current = nil
        waiting = []
    }

    private func next() {
        guard current == nil, !waiting.isEmpty else { return }
        let request = waiting.removeFirst()
        current = request
        timer = Timer.common(timeout, repeats: false) { [weak self] in self?.answered() }
        send(request)
    }
}

// MARK: - Bytes

enum CRC {
    /// CRC-16 with polynomial 1021 and no bit reversal, starting from 0 (XMODEM).
    static func xmodem(_ bytes: some Sequence<UInt8>) -> UInt16 {
        bytes.reduce(0) { crc, byte in
            (0..<8).reduce(crc ^ UInt16(byte) << 8) { value, _ in value & 0x8000 != 0 ? value << 1 ^ 0x1021 : value << 1 }
        }
    }

    /// CRC-16 as Modbus uses it: reversed, starting from FFFF.
    static func modbus(_ bytes: some Sequence<UInt8>) -> UInt16 { reversed(bytes, from: 0xFFFF) }
    /// The same, starting from 0 (CRC-16/ARC).
    static func arc(_ bytes: some Sequence<UInt8>) -> UInt16 { reversed(bytes, from: 0) }

    private static func reversed(_ bytes: some Sequence<UInt8>, from start: UInt16) -> UInt16 {
        bytes.reduce(start) { crc, byte in
            (0..<8).reduce(crc ^ UInt16(byte)) { value, _ in value & 1 != 0 ? value >> 1 ^ 0xA001 : value >> 1 }
        }
    }
}

extension UInt16 {
    init(high: UInt8, low: UInt8) { self = UInt16(high) << 8 | UInt16(low) }
    var high: UInt8 { UInt8(self >> 8) }
    var low: UInt8 { UInt8(self & 0xFF) }
}

extension Array {
    func at(_ index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

extension Array where Element == UInt8 {
    /// The bytes in a range, or nil if there aren't that many.
    func slice(_ start: Int, _ count: Int) -> [UInt8]? {
        start >= 0 && count >= 0 && start + count <= self.count ? Array(self[start..<(start + count)]) : nil
    }

    /// Text up to the first zero byte.
    var text: String { String(decoding: prefix { $0 != 0 }, as: UTF8.self) }
}

extension BudsState.Battery {
    /// nil for anything that isn't a percentage, which is how most buds say "not here".
    init?(percent: UInt8, charging: Bool = false) {
        guard percent <= 100 else { return nil }
        self.init(level: Int(percent), charging: charging)
    }

    /// A level and charging flag in one byte, as several brands send it.
    init?(flagged byte: UInt8) { self.init(percent: byte & 0x7F, charging: byte & 0x80 != 0) }
}

// MARK: - Bluetooth services

extension IOBluetoothSDPUUID {
    static let serialPort = IOBluetoothSDPUUID(uuid16: 0x1101)!

    /// From a full UUID in text form.
    convenience init(text: String) {
        let digits = Array(text.filter { $0 != "-" })
        let bytes = stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
        self.init(bytes: bytes, length: bytes.count)
    }

    private static let madeLock = NSLock()
    private static var made: [String: IOBluetoothSDPUUID] = [:]

    /// The same object each time for a UUID in text form: buds detection asks for every brand's
    /// services every few seconds.
    static func named(_ text: String) -> IOBluetoothSDPUUID {
        madeLock.withLock {
            if let uuid = made[text] { return uuid }
            let uuid = IOBluetoothSDPUUID(text: text)
            made[text] = uuid
            return uuid
        }
    }
}

extension IOBluetoothDevice {
    /// The RFCOMM channel of a service the device advertises.
    func channel(of service: IOBluetoothSDPUUID) -> BluetoothRFCOMMChannelID? { getServiceRecord(for: service)?.channel }

    /// Every RFCOMM service the device advertises, with its UUIDs as 32 hex digits, for brands whose
    /// UUID differs per model.
    var rfcommServices: [(uuids: [String], channel: BluetoothRFCOMMChannelID)] {
        ((services as? [IOBluetoothSDPServiceRecord]) ?? []).compactMap { record in
            record.channel.map { (record.uuids, $0) }
        }
    }
}

extension IOBluetoothSDPServiceRecord {
    var channel: BluetoothRFCOMMChannelID? {
        var id: BluetoothRFCOMMChannelID = 0
        return getRFCOMMChannelID(&id) == kIOReturnSuccess ? id : nil
    }

    /// The service class list. Some macOS versions give a single UUID instead of a list.
    fileprivate var uuids: [String] {
        guard let element = getAttributeDataElement(0x0001) else { return [] }
        let list = (element.getArrayValue() as? [IOBluetoothSDPDataElement]) ?? [element]
        return list.compactMap { $0.getUUIDValue()?.getWithLength(16) }
            .map { ($0 as Data).map { String(format: "%02x", $0) }.joined() }
    }
}
