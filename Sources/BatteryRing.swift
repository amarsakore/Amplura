import AppKit
import SwiftUI

/// An earbuds or headphones glyph inside a ring that fills with their battery level.
struct BatteryRing: View {
    let level: Int?
    var charging = false
    var symbol = "airpodspro"
    var size: CGFloat = 32
    var lineWidth: CGFloat = 2.5

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(level ?? 0) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .medium))
        }
        .frame(width: size, height: size)
        .animation(.snappy, value: level)
        .accessibilityElement()
        .accessibilityLabel(level.map { "Battery \($0) percent" } ?? "Battery unavailable")
    }

    private var color: Color {
        guard let level else { return .clear }
        if charging { return .green }
        return level <= 20 ? .red : .accentColor
    }
}

/// What the menu bar shows next to the icon.
enum MenuBarBattery: String, CaseIterable, Identifiable {
    case off, lowest, both
    var id: String { rawValue }
    func title(headphones: Bool) -> String {
        switch self {
        case .off: "Off"
        case .lowest: headphones ? "On (82%)" : "Lowest bud (82%)"
        case .both: "Left and right (L82 R80)"
        }
    }

    /// Headphones have one level, so there it's only on or off.
    static func choices(headphones: Bool) -> [MenuBarBattery] { headphones ? [.off, .lowest] : allCases }

    /// The text beside the icon, or nil for none.
    func text(left: BudsState.Battery?, right: BudsState.Battery?, single: BudsState.Battery? = nil) -> String? {
        let charging = [left, right, single].contains { $0?.charging == true }
        let bolt = charging ? "⚡︎" : ""
        switch self {
        case .off: return nil
        case .lowest:
            return [left?.level, right?.level, single?.level].compactMap { $0 }.min().map { "\(bolt)\($0)%" }
        case .both:
            guard left != nil || right != nil else { return single.map { "\(bolt)\($0.level)%" } }
            return bolt + [left.map { "L\($0.level)" }, right.map { "R\($0.level)" }].compactMap { $0 }.joined(separator: " ")
        }
    }
}

/// Menu bar version: a template image so it follows the menu bar's light/dark appearance.
enum MenuBarIcon {
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)

    private static var glyphs: [String: (NSImage, NSPoint)] = [:]

    /// The symbol, made once, and how far its ink sits from the middle of its image: symbols are
    /// padded unevenly, so centring the earbuds' image left it about half a point low and left.
    private static func glyph(_ symbol: String) -> (NSImage, NSPoint)? {
        if let made = glyphs[symbol] { return made }
        let config = NSImage.SymbolConfiguration(pointSize: 7.5, weight: .semibold)
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        let made = (image, inkOffset(of: image))
        glyphs[symbol] = made
        return made
    }

    private static func inkOffset(of image: NSImage) -> NSPoint {
        let scale: CGFloat = 10
        let w = Int(ceil(image.size.width * scale)), h = Int(ceil(image.size.height * scale))
        guard w > 0, h > 0, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                       isPlanar: false, colorSpaceName: .deviceRGB,
                                                       bytesPerRow: 0, bitsPerPixel: 0) else { return .zero }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        // Draw at the image's own size in a scaled context, as the menu bar does: a symbol drawn
        // into a bigger rect is laid out again and its ink lands somewhere else.
        let zoom = NSAffineTransform()
        zoom.scale(by: scale)
        zoom.concat()
        image.draw(in: NSRect(origin: .zero, size: image.size), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h {
            for x in 0..<w where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.25 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return .zero }
        // colorAt counts rows from the top; drawing counts from the bottom.
        let inkX = CGFloat(minX + maxX + 1) / 2 / scale
        let inkY = image.size.height - CGFloat(minY + maxY + 1) / 2 / scale
        return NSPoint(x: inkX - image.size.width / 2, y: inkY - image.size.height / 2)
    }

    /// The last icon made: SwiftUI asks again on every change the app publishes, and most of
    /// those (an EQ pick, a gesture) leave the icon as it was.
    private static var last: (key: String, image: NSImage)?

    static func image(level: Int?, connected: Bool, symbol: String = "airpodspro", text: String? = nil) -> NSImage {
        let text = connected ? text : nil
        let key = "\(level ?? -1)|\(connected)|\(symbol)|\(text ?? "")"
        if let last, last.key == key { return last.image }
        let label = text.map { NSAttributedString(string: $0, attributes: [.font: font, .foregroundColor: NSColor.black]) }
        let textWidth = label.map { ceil($0.size().width) + 4 } ?? 0
        let size = NSSize(width: 20 + textWidth, height: 18)
        let image = NSImage(size: size, flipped: false) { full in
            if let label {
                let s = label.size()
                label.draw(at: NSPoint(x: 21, y: (full.height - s.height) / 2))
            }
            let rect = NSRect(x: 0, y: 0, width: 20, height: full.height)
            let diameter: CGFloat = 16.5
            let ringRect = NSRect(x: (rect.width - diameter) / 2, y: (rect.height - diameter) / 2,
                                  width: diameter, height: diameter).insetBy(dx: 0.9, dy: 0.9)
            let center = NSPoint(x: ringRect.midX, y: ringRect.midY)
            let radius = ringRect.width / 2

            // Track
            NSColor.black.withAlphaComponent(connected ? 0.28 : 0.2).setStroke()
            let track = NSBezierPath(ovalIn: ringRect)
            track.lineWidth = 1.8
            track.stroke()

            // Battery arc, clockwise from 12 o'clock.
            if connected, let level, level > 0 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: radius, startAngle: 90,
                              endAngle: 90 - 360 * CGFloat(min(level, 100)) / 100, clockwise: true)
                arc.lineWidth = 1.8
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            }

            // Glyph, centred on its ink rather than its image box.
            if let (glyph, ink) = Self.glyph(symbol) {
                let g = glyph.size
                glyph.draw(in: NSRect(x: center.x - g.width / 2 - ink.x, y: center.y - g.height / 2 - ink.y,
                                      width: g.width, height: g.height),
                           from: .zero, operation: .sourceOver, fraction: connected ? 1 : 0.45)
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = level.map { "Buds Control, battery \($0)%" } ?? "Buds Control"
        last = (key, image)
        return image
    }
}
