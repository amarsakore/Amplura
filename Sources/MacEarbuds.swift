import Foundation
import IOBluetooth

extension IOBluetoothDevice {
    /// The battery levels macOS has for a connected device, the ones its Bluetooth menu shows, or
    /// nil if the device hasn't given it any. macOS doesn't say whether they're charging.
    ///
    /// There's no public way to read them, so each property is checked for first: on a macOS
    /// version without them the app just shows no level.
    var macBattery: BatteryLevels? {
        func level(_ key: String) -> BudsState.Battery? {
            guard responds(to: NSSelectorFromString(key)), let percent = (value(forKey: key) as? NSNumber)?.intValue,
                  (1...100).contains(percent) else { return nil }  // 0 stands for unknown
            return BudsState.Battery(level: percent, charging: false)
        }
        var levels = BatteryLevels(left: level("batteryPercentLeft"), right: level("batteryPercentRight"),
                                   caseBattery: level("batteryPercentCase"))
        if levels.left == nil, levels.right == nil {
            levels.single = level("batteryPercentSingle") ?? level("batteryPercentCombined") ?? level("headsetBattery")
        }
        return levels.isEmpty ? nil : levels
    }

    // MARK: AirPods

    /// A setting macOS has for AirPods, or nil on a macOS version without it. See AppleDriver.
    func macValue(_ key: String) -> Int? {
        guard responds(to: NSSelectorFromString(key)) else { return nil }
        return (value(forKey: key) as? NSNumber)?.intValue
    }

    func macText(_ key: String) -> String? {
        guard responds(to: NSSelectorFromString(key)), let text = value(forKey: key) as? String, !text.isEmpty else { return nil }
        return text
    }

    func setMacValue(_ value: Int, for key: String) {
        guard responds(to: NSSelectorFromString("set\(key.prefix(1).uppercased())\(key.dropFirst()):")) else { return }
        setValue(NSNumber(value: value), forKey: key)
    }
}
