import AppKit
import SwiftUI

extension View {
    /// For what's in a scroll view: its bar lies over this instead of beside it. With a mouse connected
    /// macOS's bar takes room away, and it came and went whenever the panel grew or shrank, pushing
    /// everything to the left.
    func overlayBars() -> some View { background { OverlayBars() } }
}

private struct OverlayBars: NSViewRepresentable {
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { view.apply() }

    final class Finder: NSView {
        private var watch: NSKeyValueObservation?

        override func viewDidMoveToWindow() { apply() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func apply() {
            guard let scroll = enclosingScrollView else { return }
            if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
            // macOS puts the other kind back when a mouse is connected.
            watch = scroll.observe(\.scrollerStyle) { scroll, _ in
                if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
            }
        }
    }
}
