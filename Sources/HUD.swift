import AppKit
import SwiftUI

/// The on-screen glass bezel shown when a shortcut switches mode, like the system volume HUD.
final class HUD {
    static let shared = HUD()

    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    /// Bumped on every show, so a fade-out that started before it doesn't hide the new HUD.
    private var generation = 0

    func show(mode: NoiseMode, level: ANCLevel?, deviceName: String) {
        show(HUDView(mode: mode, title: mode.title, detail: level.map { "\($0.title) level" } ?? deviceName, tinted: mode != .off))
    }

    func show(symbol: String, title: String, detail: String, tinted: Bool = true) {
        show(HUDView(symbol: symbol, title: title, detail: detail, tinted: tinted))
    }

    private func show(_ view: HUDView) {
        let panel = self.panel ?? makePanel()
        self.panel = panel

        // While it's there it only changes what it says, as when the volume is scrolled.
        let host = panel.contentView as? NSHostingView<HUDView> ?? NSHostingView(rootView: view)
        host.rootView = view
        let size = host.fittingSize
        if panel.contentView !== host { panel.contentView = host }
        if let screen = NSScreen.withPointer {
            let frame = screen.visibleFrame
            panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.minY + 120,
                                  width: size.width, height: size.height), display: true)
        }

        hideWork?.cancel()
        generation &+= 1
        let shown = generation
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }

        let work = DispatchWorkItem { [weak self, weak panel] in
            guard let panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                panel.animator().alphaValue = 0
            }, completionHandler: { if self?.generation == shown { panel.orderOut(nil); panel.contentView = nil } })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        return panel
    }
}

extension NSScreen {
    /// The display the pointer is on, which is where the user is looking.
    static var withPointer: NSScreen? {
        let point = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(point, $0.frame, false) } ?? main
    }
}

private struct HUDView: View {
    var mode: NoiseMode?
    var symbol = ""
    let title: String
    let detail: String
    let tinted: Bool

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let mode { NoiseModeIcon(mode: mode, size: 24, weight: .medium) } else { Image(systemName: symbol).font(.system(size: 24, weight: .medium)) }
            }
            .frame(width: 44, height: 44)
            .tintedCircleGlass(tinted ? .accentColor : nil)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 24)
        .padding(.vertical, 12)
        .capsuleGlass()
        .padding(20)  // room for the glass edge highlight
    }
}
