// Renders Amplura's app icon (sound bars that make the letter A) into an .iconset folder. Drawn from
// scratch; no SF Symbols, which Apple's license doesn't allow in app icons.
// Usage: swiftc tools/MakeAmpluraIcon.swift -o /tmp/icon && /tmp/icon Amplura.iconset && iconutil -c icns Amplura.iconset -o tools/Amplura.icns
import AppKit
import SwiftUI

struct Bar: View {
    let height: CGFloat

    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: [.white, Color(red: 0.86, green: 0.88, blue: 1)], startPoint: .top, endPoint: .bottom))
            .frame(width: 78, height: height)
            .shadow(color: .black.opacity(0.22), radius: 12, y: 10)
    }
}

struct Icon: View {
    private let plate = RoundedRectangle(cornerRadius: 186, style: .continuous)

    var body: some View {
        ZStack {
            plate.fill(LinearGradient(colors: [Color(red: 0.16, green: 0.42, blue: 1), Color(red: 0.42, green: 0.25, blue: 0.95), Color(red: 0.62, green: 0.2, blue: 0.88)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            plate.fill(RadialGradient(colors: [.white.opacity(0.35), .clear], center: .init(x: 0.5, y: 0.02), startRadius: 0, endRadius: 620))
            HStack(alignment: .bottom, spacing: 34) {
                Bar(height: 150)
                Bar(height: 330)
                VStack(spacing: 36) {
                    Bar(height: 284)
                    Bar(height: 150).opacity(0.5)
                }
                Bar(height: 330)
                Bar(height: 150)
            }
            plate.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.05), .white.opacity(0.18)], startPoint: .top, endPoint: .bottom), lineWidth: 5)
        }
        .frame(width: 824, height: 824)
        .clipShape(plate)
        .shadow(color: .black.opacity(0.3), radius: 14, y: 12)
        .frame(width: 1024, height: 1024)
    }
}

MainActor.assumeIsolated {
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let renderer = ImageRenderer(content: Icon())
            renderer.scale = CGFloat(points * scale) / 1024
            guard let image = renderer.cgImage, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }
            try! png.write(to: out.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
        }
    }
}
