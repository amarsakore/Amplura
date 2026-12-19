import AppKit
import Combine
import SwiftUI

/// The Liquid Glass panel, as in Amplura 1: a borderless window that is nothing but glass. The one
/// MenuBarExtra makes puts the content on a flat grey box instead.
final class GlassPanel {
    static let corner: CGFloat = 24
    /// Clear room around the glass for its shadow.
    private static let margin: CGFloat = 28

    let window = Window(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    /// Where the middle of the panel's top edge goes, and the screen area to stay inside.
    private let place: () -> (top: NSPoint, screen: NSRect)?
    private let hosting = NSHostingView(rootView: AnyView(EmptyView()))
    private let glass: NSView
    private let shadow = NSView()
    /// The content's size, and the height the glass has on its way there.
    private var size = NSSize(width: 256, height: 200)
    private var height: CGFloat = 200, speed: CGFloat = 0
    private var resizing = false
    private lazy var follower = Follower { [weak self] in self?.follow($0) }

    init(content: some View, place: @escaping () -> (top: NSPoint, screen: NSRect)?) {
        self.place = place
        // No safe area or size limits of its own: the content is always as tall as it wants to be.
        hosting.safeAreaRegions = []
        hosting.sizingOptions = []
        if #available(macOS 26.0, *) {
            let view = NSGlassEffectView()
            view.cornerRadius = Self.corner
            view.style = .regular
            view.contentView = hosting
            glass = view
        } else {
            let view = NSVisualEffectView()
            view.material = .popover
            view.blendingMode = .behindWindow
            view.state = .active
            view.wantsLayer = true
            view.layer?.cornerRadius = Self.corner
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
            view.addSubview(hosting)
            glass = view
        }
        hosting.autoresizingMask = [.width, .height]

        window.isOpaque = false
        window.backgroundColor = .clear
        // macOS draws a window's shadow from its rectangle here, which shows as a square outline.
        window.hasShadow = false
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.title = appName
        shadow.wantsLayer = true
        shadow.layer?.shadowColor = NSColor.black.cgColor
        shadow.layer?.shadowOpacity = 0.25
        shadow.layer?.shadowRadius = 14
        shadow.layer?.shadowOffset = CGSize(width: 0, height: -4)
        let root = NSView()
        root.wantsLayer = true
        root.addSubview(shadow)
        root.addSubview(glass)
        window.contentView = root

        hosting.rootView = AnyView(content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] in self?.contentResized($0) }
            .frame(maxHeight: .infinity, alignment: .top))  // pinned to the top while the window catches up
    }

    /// Puts the window under the icon, its top edge staying where it is.
    private func layout() {
        guard let (top, screen) = place() else { return }
        let m = Self.margin, size = NSSize(width: size.width, height: height.rounded())
        let x = min(max(top.x - size.width / 2, screen.minX + 8), max(screen.minX + 8, screen.maxX - size.width - 8))
        let inner = NSRect(x: m, y: m, width: size.width, height: size.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.setFrame(NSRect(x: x - m, y: top.y - size.height - m, width: size.width + 2 * m, height: size.height + 2 * m), display: true)
        glass.frame = inner
        shadow.frame = inner
        let shape = CGPath(roundedRect: CGRect(origin: .zero, size: inner.size), cornerWidth: Self.corner, cornerHeight: Self.corner, transform: nil)
        shadow.layer?.shadowPath = shape
        // Only outside the glass, or the shadow would darken it.
        let outside = CGMutablePath(), mask = CAShapeLayer()
        outside.addRect(CGRect(origin: .zero, size: inner.size).insetBy(dx: -m, dy: -m))
        outside.addPath(shape)
        mask.path = outside
        mask.fillRule = .evenOdd
        shadow.layer?.mask = mask
        CATransaction.commit()
    }

    /// Ready to be shown: at its full size at once.
    func prepare() {
        hosting.layoutSubtreeIfNeeded()
        settle()
    }

    private func settle() {
        follower.stop()
        (height, speed) = (size.height, 0)
        layout()
    }

    /// One frame on a spring towards the content's height. SwiftUI gives only the height a change
    /// ends at, and the glass would jump there while the controls are still sliding in.
    private func follow(_ time: CFTimeInterval) {
        let pull: CGFloat = 2 * .pi / 0.36, steps = 4, dt = CGFloat(min(time, 1.0 / 30)) / CGFloat(steps)
        for _ in 0..<steps {
            speed += (pull * pull * (size.height - height) - 2 * pull * speed) * dt
            height += speed * dt
        }
        if abs(size.height - height) < 0.5, abs(speed) < 10 { settle() } else { layout() }
    }

    private func contentResized(_ new: CGSize) {
        let new = NSSize(width: ceil(new.width), height: ceil(new.height))
        guard new != size else { return }
        size = new
        guard !resizing else { return }
        resizing = true
        // On the next turn: resizing while SwiftUI still handles a click leaves its button stuck.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.resizing = false
            self.window.isVisible ? self.follower.start(on: self.glass) : self.settle()
        }
    }

    /// Calls back on every frame the display draws.
    private final class Follower: NSObject {
        private let frame: (CFTimeInterval) -> Void
        private var link: CADisplayLink?
        private var last: CFTimeInterval = 0

        init(frame: @escaping (CFTimeInterval) -> Void) { self.frame = frame }

        func start(on view: NSView) {
            guard link == nil else { return }
            last = CACurrentMediaTime()
            link = view.displayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        @objc private func tick() {
            let now = CACurrentMediaTime()
            defer { last = now }
            frame(now - last)
        }
    }

    /// Takes the keyboard for Escape and the slider without bringing the app forward.
    final class Window: NSPanel {
        var onEscape: () -> Void = {}
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { onEscape() }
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

    init(content: some View, menu: @escaping () -> NSMenu, onShow: @escaping () -> Void) {
        self.menu = menu
        self.onShow = onShow
        super.init()
        panel = GlassPanel(content: content) { [weak self] in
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

    @objc private func clicked() {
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
                // The icon's own click closes it by itself; closing it here too would open it again.
                guard let self, self.iconFrame?.contains(NSEvent.mouseLocation) != true else { return }
                self.hide()
            },
            NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                if event.window?.styleMask.contains(.titled) == true { self?.hide() }  // the Settings window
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
