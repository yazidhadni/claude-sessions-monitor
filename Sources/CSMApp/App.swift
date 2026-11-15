import AppKit
import Combine
import CSMCore
import SwiftUI

@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains("--dump") { dump() }
        if let i = CommandLine.arguments.firstIndex(of: "--render"), i + 1 < CommandLine.arguments.count {
            DesignSnapshot.render(to: CommandLine.arguments[i + 1])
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
        store.start()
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

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SessionStore()
    private var statusItem: NSStatusItem!
    private var panel: FloatingPanel!
    private var cancellables: Set<AnyCancellable> = []
    private static let keepOnTopKey = "keepOnTop"

    private var keepOnTop: Bool {
        get { UserDefaults.standard.object(forKey: Self.keepOnTopKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.keepOnTopKey) }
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
        panel.contentView = ClickThroughHostingView(rootView: PanelView(store: store) { [weak self] in self?.panel.orderOut(nil) })
        if !panel.setFrameUsingName("ClaudeSessionsPanel") { positionTopRight() }
        panel.setFrameAutosaveName("ClaudeSessionsPanel")
        panel.orderFrontRegardless()

        store.$sessions
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.sessionsChanged() }
            .store(in: &cancellables)

        store.notifier.requestPermission()
        store.start()
        updateStatusItem()
    }

    /// Left click: show / hide the panel. Right click: options.
    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            let onTop = NSMenuItem(title: "Keep on top", action: #selector(toggleKeepOnTop), keyEquivalent: "")
            onTop.target = self
            onTop.state = keepOnTop ? .on : .off
            menu.addItem(onTop)
            menu.addItem(.separator())
            menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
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

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        let approvals = store.approvalCount
        let count = store.sessions.count
        let working = store.sessions.contains { $0.phase == .working }
        let symbol = approvals > 0 ? "exclamationmark.triangle.fill" : (working ? "terminal.fill" : "terminal")
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Claude sessions")
        image?.isTemplate = approvals == 0
        button.image = image
        button.contentTintColor = approvals > 0 ? Theme.menuBarAmber : nil
        let title = approvals > 0 ? " \(approvals)/\(count)" : (count > 0 ? " \(count)" : "")
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: approvals > 0 ? .semibold : .medium),
        ]
        if approvals > 0 { attributes[.foregroundColor] = Theme.menuBarAmber }
        button.attributedTitle = NSAttributedString(string: title, attributes: attributes)
    }

    private func positionTopRight() {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: screen.maxX - size.width - 16, y: screen.maxY - size.height - 16))
    }
}
