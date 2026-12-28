import AppKit
import Combine
import CSMCore
import SwiftUI

@main
enum Main {
    static func main() {
        // Before the single-instance check: `csm uninstall` runs it while the app may be up.
        if CommandLine.arguments.contains("--unregister-login") {
            LoginItem.unregister()
            exit(0)
        }
        if CommandLine.arguments.contains("--dump") { dump() }
        if let i = CommandLine.arguments.firstIndex(of: "--render"), i + 1 < CommandLine.arguments.count {
            DesignSnapshot.render(to: CommandLine.arguments[i + 1])
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render-compact"), i + 1 < CommandLine.arguments.count {
            DesignSnapshot.renderCompact(to: CommandLine.arguments[i + 1])
        }
        if HookListener.otherInstanceRunning() { exit(0) }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)  // menu-bar only, no Dock icon
        app.run()
    }
}

extension Main {
    /// Headless check: print what the panel would show after a few seconds, then exit.
    static func dump() -> Never {
        let store = SessionStore()
        // Never take the app socket from a running app (its hook events would stop until it restarts).
        store.start(listenForHooks: !HookListener.otherInstanceRunning())
        RunLoop.main.run(until: Date().addingTimeInterval(Double(ProcessInfo.processInfo.environment["CSM_DUMP_SECONDS"] ?? "3") ?? 3))
        for s in store.sessions {
            var line = "\(s.entry.pid)\t\(s.name)\t\(s.phase)\tmode=\(s.mode?.rawValue ?? "?")\twrapped=\(s.wrapped)"
            line += "\tbranch=\(s.branch ?? "-")\tactivity=\(s.activity ?? "-")"
            if let m = s.menu { line += "\tprompt=\(m.title) [\(m.options.map(\.label).joined(separator: " | "))]" }
            print(line)
        }
        exit(0)
    }
}

/// Floating panel that can take keyboard focus (for renaming) without activating the app.
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Hosts the SwiftUI content so every click — including the very first one after the panel lost
/// focus to another app — reaches a button immediately. Without this, a `.nonactivatingPanel`'s
/// first click is normally consumed just to bring the window forward (standard AppKit behavior
/// for a background window), and approving a permission prompt would need two clicks: one to
/// "wake" the panel, a second to actually press the button.
final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = SessionStore()
    private var statusItem: NSStatusItem!
    private var panel: FloatingPanel!
    private var popover: NSPopover!
    /// App that was in front when the drop-down opened: gets focus back when it closes.
    private var previousApp: NSRunningApplication?
    private var blinkTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private static let keepOnTopKey = "keepOnTop"
    private static let windowOpenKey = "windowOpen"

    private var keepOnTop: Bool {
        get { UserDefaults.standard.object(forKey: Self.keepOnTopKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.keepOnTopKey) }
    }

    /// The full window is opened on demand; it comes back at launch only if it was open at quit.
    private var windowOpen: Bool {
        get { UserDefaults.standard.bool(forKey: Self.windowOpenKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.windowOpenKey) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem.button?.imagePosition = .imageLeading

        // Titled window with a hidden transparent title bar: native resize, corners and shadow.
        panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 320),
            styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.title = "Claude Sessions"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.appearance = NSAppearance(named: .darkAqua)
        // Lives on the desktop (Space) where you put it: it doesn't follow you to other Spaces / full-screen apps.
        panel.level = keepOnTop ? .floating : .normal
        panel.collectionBehavior = [.managed]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // A button click still works without the panel becoming key; only a control that actually
        // needs keyboard focus (the rename field) brings it key. Paired with acceptsFirstMouse
        // above so a single click both delivers to the button *and* never has to "wake" the panel.
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = ClickThroughHostingView(rootView: PanelView(store: store) { [weak self] in self?.hideWindow() })
        if !panel.setFrameUsingName("ClaudeSessionsPanel") { positionTopRight() }
        panel.setFrameAutosaveName("ClaudeSessionsPanel")
        if windowOpen { panel.orderFrontRegardless() }

        // Drop-down list under the top-bar icon.
        let list = CompactListView(
            store: store,
            onAnswered: { [weak self] in self?.closePopoverIfNothingLeft() },
            onJump: { [weak self] in self?.popover.performClose(nil) },
            onOpenWindow: { [weak self] in
                self?.popover.performClose(nil)
                self?.showWindow()
            },
            onQuit: { NSApp.terminate(nil) }
        )
        let host = NSHostingController(rootView: list)
        host.sizingOptions = .preferredContentSize
        popover = NSPopover()
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.delegate = self

        store.$sessions
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.sessionsChanged() }
            .store(in: &cancellables)

        store.notifier.onShowRestore = { [weak self] in
            guard let self, !self.popover.isShown else { return }
            self.showPopover()
        }

        store.notifier.requestPermission()
        store.start(persistRestore: true)
        LoginItem.applyAtLaunch()
        updateStatusItem()
    }

    /// Left click: open / close the drop-down list. Right click: options.
    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            popover.performClose(nil)
            let menu = NSMenu()
            let window = NSMenuItem(title: panel.isVisible ? "Hide the full window" : "Open the full window",
                                    action: #selector(toggleWindow), keyEquivalent: "")
            window.target = self
            menu.addItem(window)
            let onTop = NSMenuItem(title: "Keep the window on top", action: #selector(toggleKeepOnTop), keyEquivalent: "")
            onTop.target = self
            onTop.state = keepOnTop ? .on : .off
            menu.addItem(onTop)
            if LoginItem.eligible {
                let login = NSMenuItem(title: "Open at login", action: #selector(toggleOpenAtLogin), keyEquivalent: "")
                login.target = self
                login.state = LoginItem.isOn ? .on : .off
                menu.addItem(login)
            }
            menu.addItem(.separator())
            menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        store.refreshRestoreOffer()  // a terminal quit seconds ago: its sessions are offered right away
        // Active, so number keys, Esc and the text fields reach the list.
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        // Give focus back to where the user was, unless a jump already brought a terminal forward.
        if NSApp.isActive, !panel.isVisible { previousApp?.activate() }
        previousApp = nil
    }

    /// After an answer: close once nothing needs the user anymore (the store refreshes ~0.3 s after an answer).
    private func closePopoverIfNothingLeft() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.popover.isShown, self.store.approvalCount == 0 else { return }
            self.popover.performClose(nil)
        }
    }

    @objc private func toggleWindow() {
        if panel.isVisible { hideWindow() } else { showWindow() }
    }

    private func showWindow() {
        panel.orderFrontRegardless()
        windowOpen = true
    }

    private func hideWindow() {
        panel.orderOut(nil)
        windowOpen = false
    }

    @objc private func toggleOpenAtLogin() {
        LoginItem.set(!LoginItem.isOn)
    }

    @objc private func toggleKeepOnTop() {
        keepOnTop.toggle()
        panel.level = keepOnTop ? .floating : .normal
    }

    private var announcedApprovals: Set<String> = []

    private func sessionsChanged() {
        // No auto-popping: approvals are signalled by the menu-bar icon and a notification.
        updateStatusItem()
        let waiting = store.sessions.filter { $0.phase == .needsApproval }
        for s in waiting where !announcedApprovals.contains(s.id) {
            NSAccessibility.post(element: panel as Any, notification: .announcementRequested, userInfo: [
                .announcement: "\(s.name) needs approval",
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
        announcedApprovals = Set(waiting.map(\.id))
    }

    /// One icon, three looks: grey ✦ (quiet) · cyan ≋N (working) · amber blinking ⚠N (needs you).
    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        let working = store.sessions.filter { $0.phase == .working || $0.phase == .waitingInput }.count
        let look = MenuBarLook(approvals: store.approvalCount, working: working)
        let symbol: String
        let tint: NSColor?
        switch look {
        case .quiet: (symbol, tint) = ("sparkle", nil)
        case .working: (symbol, tint) = ("waveform", Theme.menuBarCyan)
        case .needsYou: (symbol, tint) = ("exclamationmark.triangle.fill", Theme.menuBarAmber)
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: look.accessibilityDescription)
        image?.isTemplate = tint == nil
        button.image = image
        button.contentTintColor = tint
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: look == .quiet ? .medium : .semibold),
        ]
        if let tint { attributes[.foregroundColor] = tint }
        button.attributedTitle = NSAttributedString(string: look.count, attributes: attributes)
        button.setAccessibilityLabel(look.accessibilityDescription)
        button.toolTip = look.accessibilityDescription
        updateBlink(on: { if case .needsYou = look { return true } else { return false } }())
    }

    /// Slow blink while a session needs you; steady with Reduce Motion.
    private func updateBlink(on: Bool) {
        let shouldBlink = on && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shouldBlink, blinkTimer == nil {
            blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in
                guard let button = self?.statusItem.button else { return }
                button.alphaValue = button.alphaValue < 1 ? 1 : 0.45
            }
        } else if !shouldBlink {
            blinkTimer?.invalidate()
            blinkTimer = nil
            statusItem.button?.alphaValue = 1
        }
    }

    private func positionTopRight() {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: screen.maxX - size.width - 16, y: screen.maxY - size.height - 16))
    }
}
