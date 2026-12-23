import AppKit
import Combine
import SwiftUI

/// The panel's window: clear, and from the first moment as wide and tall as the panel can get, so it
/// never has to resize. What grows and shrinks is the glass on it, which SwiftUI moves with
/// everything else in one animation. Clicks beside the glass go to whatever is behind.
final class GlassPanel {
    /// Clear room around the glass for its shadow and for the bounce at the end of an animation.
    static let margin: CGFloat = 28

    let window = Window(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    /// Where the middle of the small panel's top edge goes, and the screen area to stay inside.
    private let place: () -> (top: NSPoint, screen: NSRect)?
    private let width: CGFloat, bigWidth: CGFloat
    /// Where the glass is, from the window's top left corner.
    private var glassFrame = CGRect.zero
    private let layout = PanelLayout()
    /// All that's on the glass. It's there from when the pointer gets near until a while after the panel
    /// closed, as it takes more memory than the rest of the app.
    private var content = AnyView(EmptyView())
    private var isEmpty = true
    private var emptying: DispatchWorkItem?

    init(width: CGFloat, bigWidth: CGFloat, content: some View, place: @escaping () -> (top: NSPoint, screen: NSRect)?) {
        self.width = width
        self.bigWidth = bigWidth
        self.place = place
        self.content = AnyView(PanelContent(layout: layout, content: content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [weak self] in self?.glassFrame = $0 }))
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false  // the glass has its own
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.title = appName
    }

    func emptySoon() {
        emptying?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.window.isVisible else { return }
            self.isEmpty = true
            self.window.contentView = NSView()
            HeadphoneCatalog.shared.letGo()
        }
        emptying = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
    }

    /// Puts the window under the icon, ready to be shown. The panel grows to the left, so its buttons
    /// stay under the pointer, unless there's no room for it there.
    func prepare() {
        emptying?.cancel()
        if isEmpty {
            isEmpty = false
            let hosting = NSHostingView(rootView: content)
            hosting.safeAreaRegions = []
            hosting.sizingOptions = []
            window.contentView = hosting
        }
        guard let (top, screen) = place() else { return }
        let m = Self.margin, least = screen.minX + 8
        let small = min(max(top.x - width / 2, least), max(least, screen.maxX - width - 8))
        let big = min(max(small + width - bigWidth, least), max(least, screen.maxX - bigWidth - 8))
        let left = min(small, big), right = max(small + width, big + bigWidth)
        layout.small = small - left + m
        layout.big = big - left + m
        PanelState.shared.room = top.y - screen.minY - 8
        window.setFrame(NSRect(x: left - m, y: screen.minY, width: right - left + 2 * m, height: top.y + m - screen.minY), display: true)
        window.contentView?.layoutSubtreeIfNeeded()
    }

    /// Where the glass is, in the window's coordinates.
    private var glass: NSRect {
        NSRect(x: glassFrame.minX, y: window.frame.height - glassFrame.maxY, width: glassFrame.width, height: glassFrame.height)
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

/// Where the panel's left edge is while it's small and while it's big.
private final class PanelLayout: ObservableObject {
    @Published var small = GlassPanel.margin
    @Published var big = GlassPanel.margin
}

private struct PanelContent<Content: View>: View {
    @ObservedObject var layout: PanelLayout
    @ObservedObject var state = PanelState.shared
    let content: Content

    var body: some View {
        Place(progress: state.big ? 1 : 0, small: layout.small, big: layout.big) { content }
            .animation(AmpluraMenu.flow, value: state.big)
    }

    /// Moves the sheet's left edge in step with its width, frame by frame.
    private struct Place: Layout {
        var progress: CGFloat
        let small: CGFloat, big: CGFloat
        var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let x = ((small + (big - small) * progress) * 2).rounded() / 2
            for view in subviews { view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + GlassPanel.margin), proposal: .unspecified) }
        }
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
    /// A file chooser the panel opened is in front of it.
    private var isBehind = false
    private var wheel: MenuBarWheel?

    init(content: some View, menu: @escaping () -> NSMenu, onShow: @escaping () -> Void) {
        self.menu = menu
        self.onShow = onShow
        super.init()
        panel = GlassPanel(width: AmpluraMenu.width, bigWidth: AmpluraMenu.bigWidth, content: content) { [weak self] in
            guard let frame = self?.iconFrame else { return nil }
            let screen = self?.item.button?.window?.screen ?? NSScreen.main
            return (NSPoint(x: frame.midX, y: Self.top(below: frame, on: screen)), screen?.visibleFrame ?? .zero)
        }
        panel.window.onEscape = { [weak self] in self?.hide() }
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        MenuBarState.shared.$image.sink { [weak self] image in
            self?.item.button?.image = image
            self?.item.button?.setAccessibilityLabel(image.accessibilityDescription ?? appName)
        }.store(in: &observers)
        wheel = MenuBarWheel { [weak self] in self?.item.button?.window }
        item.button?.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        // Another app coming forward (System Settings from the panel, ⌘Tab) closes it, like any menu.
        // Amplura itself coming forward, for a file chooser the panel opens, doesn't.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.processIdentifier != ProcessInfo.processInfo.processIdentifier { self?.leave() }
            }.store(in: &observers)
        // A pinned panel is a window among others.
        PanelState.shared.$pinned.removeDuplicates().sink { [weak self] in self?.panel.window.level = Self.level(pinned: $0) }
            .store(in: &observers)
    }

    /// Just below the menu bar. The notch is as tall as the bar, and the big panel reaches under it,
    /// so measuring from the icon alone would leave the panel's top edge behind the notch.
    static func top(below icon: NSRect, on screen: NSScreen?) -> CGFloat {
        guard let screen else { return icon.minY - 6 }
        return min(icon.minY - 1, screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top) - 5
    }

    private static func level(pinned: Bool) -> NSWindow.Level { pinned ? .floating : .popUpMenu }

    /// Something else was clicked or came forward.
    func leave() {
        if !PanelState.shared.pinned, !isBehind { hide() }
    }

    /// Keeps the panel open, but below other windows, while `work` shows a file chooser. The panel is
    /// usually above all windows and closes at a click outside it, such as one in the chooser.
    func stayBehind<Result>(_ work: () -> Result) -> Result {
        guard isOpen else { return work() }
        isBehind = true
        panel.window.level = .normal
        defer {
            isBehind = false
            panel.window.level = Self.level(pinned: PanelState.shared.pinned)
            if isOpen { panel.window.makeKey() }
        }
        return work()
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
        return point.x >= icon.minX && point.x <= icon.maxX && point.y >= icon.midY - halfBar - 1 && point.y <= screen.frame.maxY
    }

    /// A click outside this app, which includes the menu bar: macOS passes those on the icon to
    /// `clicked` as well. Closing the panel here too would make that open it again.
    private func clickedElsewhere(at point: NSPoint) {
        guard isOpen, !isBehind, !PanelState.shared.pinned, !isOnIcon(point) else { return }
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

    /// The panel is made again when the pointer gets to the icon, so it's there at the click.
    @objc func mouseEntered(_ event: NSEvent) { if !isOpen { panel.prepare() } }
    @objc func mouseExited(_ event: NSEvent) { if !isOpen { panel.emptySoon() } }

    func toggle() { isOpen ? hide() : show() }

    func show() {
        guard !isOpen else { return }
        isOpen = true
        PanelState.shared.visible = true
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
                if event.window?.styleMask.contains(.titled) == true || self?.panel.isBesideGlass(event) == true { self?.leave() }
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
        PanelState.shared.visible = false
        PanelState.shared.pinned = false
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; panel.window.animator().alphaValue = 0 }) { [weak self] in
            guard let self, !self.isOpen else { return }
            self.panel.window.orderOut(nil)
            self.panel.emptySoon()
        }
    }
}

/// Scrolling on the menu bar icon changes the volume and a middle click mutes, if that's on in Settings.
final class MenuBarWheel {
    static let key = "menuBarWheel"
    private var monitor: Any?

    init(window: @escaping () -> NSWindow?) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .otherMouseDown]) { event in
            guard UserDefaults.standard.bool(forKey: Self.key), let window = window(), event.window === window else { return event }
            Self.handle(event)
            return nil
        }
    }

    deinit { monitor.map(NSEvent.removeMonitor) }

    static func handle(_ event: NSEvent) {
        let sound = SoundController.shared
        func tell() { sound.current.map(Mixer.shared.tellVolume) }
        guard event.type == .scrollWheel else { sound.toggleMute(); return tell() }
        guard sound.hasVolume, event.momentumPhase == [] else { return }
        // Up is louder, whichever way pages scroll.
        let delta = Double(event.scrollingDeltaY) * (event.isDirectionInvertedFromDevice ? -1 : 1)
        // Muted it stays muted on the way down, and gets louder from where it was.
        guard delta != 0, !(sound.muted && delta < 0) else { return }
        let new = min(1, max(0, sound.volume + delta * (event.hasPreciseScrollingDeltas ? 0.003 : 0.02)))
        if new != sound.volume || sound.muted { sound.setVolume(new) }
        tell()
    }
}
