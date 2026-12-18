import SwiftUI

/// One suggestion for the popover. Picked by `Tips.pick`, which only looks at plain values so
/// the priority order can be checked without buds.
struct Tip: Equatable {
    let id: String
    let symbol: String
    let text: String
    var warning = false
}

enum Tips {
    struct Inputs {
        var left: BudsController.Battery?
        var right: BudsController.Battery?
        var wear: [Int: BudsController.Wear] = [:]
        var remaining: TimeInterval?
        var dismissed: Set<String> = []
    }

    /// The single most useful tip right now, or nil.
    static func pick(_ i: Inputs) -> Tip? {
        candidates(i).first { !i.dismissed.contains($0.id) }
    }

    static func candidates(_ i: Inputs) -> [Tip] {
        var tips: [Tip] = []
        let buds: [(String, BudsController.Battery?)] = [("Left", i.left), ("Right", i.right)]
        if let (side, b) = buds.compactMap({ s, b in b.map { (s, $0) } })
            .filter({ !$0.1.charging && $0.1.level <= 10 }).min(by: { $0.1.level < $1.1.level }) {
            tips.append(Tip(id: "critical", symbol: "battery.0percent",
                            text: "\(side) bud at \(b.level)%. Put it in the case soon", warning: true))
        }
        if let r = i.remaining, r < 30 * 60 {
            tips.append(Tip(id: "remaining", symbol: "hourglass.bottomhalf.filled",
                            text: "\(BatteryDrain.format(r)) of listening", warning: true))
        }
        if let l = i.left, let r = i.right, !l.charging, !r.charging, abs(l.level - r.level) > 25 {
            let faster = l.level < r.level ? "Left" : "Right"
            tips.append(Tip(id: "imbalance", symbol: "scalemass",
                            text: "\(faster) bud is draining faster. Swap which one you use for calls?"))
        }
        let l = i.wear[1], r = i.wear[2]
        if (l == .inEar && r == .outOfEar) || (l == .outOfEar && r == .inEar) {
            tips.append(Tip(id: "oneOut", symbol: l == .outOfEar ? "airpod.left" : "airpod.right",
                            text: "\(l == .outOfEar ? "Left" : "Right") bud is out of your ear"))
        }
        return tips
    }
}

/// The tip shown in the popover: icon, one line, and a close button.
struct TipCard: View {
    let tip: Tip
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: tip.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tip.warning ? Color.orange : Color.accentColor)
                .frame(width: 22)
            Text(tip.text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss tip")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .roundedRectGlass(cornerRadius: 14)
    }
}
