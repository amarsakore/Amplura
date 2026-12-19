import AppKit
import Combine
import SwiftUI

/// The panel's window: clear, and as tall as the screen from the first moment, so it never has to
/// resize. What grows, shrinks and flows is the glass on it, which SwiftUI moves with everything
/// else in one animation. Clicks beside the glass go to whatever is behind.
final class GlassPanel {
    /// Clear room around the glass for its shadow and for the bounce at the end of an animation.
    static let margin: CGFloat = 28

    let window = Window(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    /// Where the middle of the panel's top edge goes, and the screen area to stay inside.
    private let place: () -> (top: NSPoint, screen: NSRect)?
    private let width: CGFloat
    private var height: CGFloat = 0

    init(width: CGFloat, content: some View, place: @escaping () -> (top: NSPoint, screen: NSRect)?) {
        self.width = width
        self.place = place
        let hosting = NSHostingView(rootView: AnyView(EmptyView()))
        hosting.rootView = AnyView(content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] in self?.height = $0 }
            .padding(.top, Self.margin)
            // A least height of 0, or taller content would be centred on the window instead.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top))
        hosting.safeAreaRegions = []
        hosting.sizingOptions = []
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false  // the glass has its own
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.title = appName
        window.contentView = hosting
    }

    /// Puts the window under the icon, ready to be shown.
    func prepare() {
        guard let (top, screen) = place() else { return }
        let m = Self.margin
        let x = min(max(top.x - width / 2, screen.minX + 8), max(screen.minX + 8, screen.maxX - width - 8))
        window.setFrame(NSRect(x: x - m, y: screen.minY, width: width + 2 * m, height: top.y + m - screen.minY), display: true)
        window.contentView?.layoutSubtreeIfNeeded()
    }

    /// Where the glass is, in the window's coordinates.
    private var glass: NSRect {
        NSRect(x: Self.margin, y: window.frame.height - Self.margin - height, width: width, height: height)
    }

    /// Clicks on the clear parts never come here, but those on the shadow do.
    func isBesideGlass(_ event: NSEvent) -> Bool {
        event.window === window && !glass.contains(event.locationInWindow)
    }

    /// Takes the keyboard for Escape and the slider without bringing the app forward.
    final class Window: NSPanel {
        var onEscape: () -> Void = {}
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { onEscape() }
        // Or macOS would move it down: its clear top edge is behind the menu bar.
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }
}

/// The menu bar icon and when its panel is open.
final class StatusPanel: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var panel: GlassPanel!
    private let onShow: () -> Void
    private let menu: () -> NSMenu
    private var monitors: [Any] = []
    private var observers: Set<AnyCancellable> = []
    private(set) var isOpen = false
    /// When a click somewhere else closed the panel.
    private var clickedAway = Date.distantPast

    init(content: some View, menu: @escaping () -> NSMenu, onShow: @escaping () -> Void) {
        self.menu = menu
        self.onShow = onShow
        super.init()
        panel = GlassPanel(width: AmpluraMenu.width, content: content) { [weak self] in
            guard let frame = self?.iconFrame else { return nil }
            let screen = self?.item.button?.window?.screen ?? NSScreen.main
            return (NSPoint(x: frame.midX, y: frame.minY - 6), screen?.visibleFrame ?? .zero)
        }
        panel.window.onEscape = { [weak self] in self?.hide() }
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        MenuBarState.shared.$image.sink { [weak self] image in
            self?.item.button?.image = image
            self?.item.button?.setAccessibilityLabel(image.accessibilityDescription ?? appName)
        }.store(in: &observers)
        // Another app coming forward (System Settings from the panel, ⌘Tab) closes it, like any menu.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] _ in self?.hide() }.store(in: &observers)
    }

    private var iconFrame: NSRect? {
        guard let button = item.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    /// The icon's part of the menu bar, from the bar's top to its bottom. The icon's own frame is only
    /// the middle of that, but a click above or below it is a click on the icon as well.
    private func isOnIcon(_ point: NSPoint) -> Bool {
        guard let icon = iconFrame, let screen = item.button?.window?.screen else { return false }
        let halfBar = screen.frame.maxY - icon.midY
        return point.x >= icon.minX && point.x <= icon.maxX && point.y >= icon.midY - halfBar - 1
    }

    /// A click outside this app, which includes the menu bar: macOS passes those on the icon to
    /// `clicked` as well. Closing the panel here too would make that open it again.
    private func clickedElsewhere(at point: NSPoint) {
        guard isOpen, !isOnIcon(point) else { return }
        clickedAway = Date()
        hide()
    }

    @objc private func clicked() {
        // The same click closed it already, through the icon on another display's menu bar.
        guard Date().timeIntervalSince(clickedAway) > 0.25 else { return }
        guard NSApp.currentEvent?.type == .rightMouseDown else { return isOpen ? hide() : show() }
        hide()
        item.menu = menu()
        item.button?.performClick(nil)
        item.menu = nil
    }

    func show() {
        guard !isOpen else { return }
        isOpen = true
        onShow()
        panel.prepare()
        panel.window.alphaValue = 0
        panel.window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.window.animator().alphaValue = 1 }
        DispatchQueue.main.async { [weak self] in self?.item.button?.highlight(self?.isOpen ?? false) }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
                self?.clickedElsewhere(at: NSEvent.mouseLocation)
            },
            NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                // The Settings window, or the faint shadow beside the glass.
                if event.window?.styleMask.contains(.titled) == true || self?.panel.isBesideGlass(event) == true { self?.hide() }
                return event
            },
        ].compactMap { $0 }
    }

    func hide() {
        guard isOpen else { return }
        isOpen = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        item.button?.highlight(false)
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; panel.window.animator().alphaValue = 0 }) { [weak self] in
            guard let self, !self.isOpen else { return }
            self.panel.window.orderOut(nil)
        }
    }
}
