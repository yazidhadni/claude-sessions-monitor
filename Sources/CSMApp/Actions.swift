import AppKit
import CSMCore
import UserNotifications

/// Bring the terminal tab running a session to the front.
enum Jump {
    static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "login", "-zsh", "-bash"]

    /// Returns a user-facing error when the tab couldn't be brought forward.
    @discardableResult
    static func toSession(pid claudePid: Int32) -> String? {
        let chain = [ProcessTree.facts(claudePid)].compactMap { $0 } + ProcessTree.ancestors(of: claudePid)
        // Wrapped sessions run on the shim's private PTY: the tab's tty is the shell's.
        let tty = chain.first { shells.contains($0.name) && $0.tty != nil }?.tty
        let appPath = chain.lazy.compactMap { ProcessTree.executablePath($0.pid) }.compactMap(appBundlePath).first

        let app = (appPath as NSString?)?.lastPathComponent
        switch app {
        case "Terminal.app", "iTerm.app":
            guard let tty else { return "Terminal tab not found" }
            let script = app == "Terminal.app" ? terminalScript(tty: "/dev/\(tty)") : iTermScript(tty: "/dev/\(tty)")
            return runAppleScript(script, appName: app == "Terminal.app" ? "Terminal" : "iTerm")
        default:
            // VS Code & others: no API to pick a terminal tab, bring the app forward.
            guard let appPath else { return "Terminal app not found" }
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: NSWorkspace.OpenConfiguration())
            return nil
        }
    }

    /// "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/..." → outermost .app
    static func appBundlePath(_ executable: String) -> String? {
        guard let range = executable.range(of: ".app/") else { return nil }
        return String(executable[..<range.lowerBound]) + ".app"
    }

    static func terminalScript(tty: String) -> String {
        """
        tell application "Terminal"
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is "\(tty)" then
                        set selected of t to true
                        set index of w to 1
                        activate
                        return
                    end if
                end repeat
            end repeat
        end tell
        """
    }

    static func iTermScript(tty: String) -> String {
        """
        tell application "iTerm2"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is "\(tty)" then
                            select w
                            select t
                            activate
                            return
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        """
    }

    static func runAppleScript(_ source: String, appName: String) -> String? {
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard let error else { return nil }
        NSLog("claude-sessions-monitor: jump failed: \(error)")
        if (error[NSAppleScript.errorNumber] as? Int) == -1743 {
            return "Allow control of \(appName): System Settings › Privacy & Security › Automation"
        }
        return "Couldn't switch to the \(appName) tab"
    }
}

/// macOS notifications on state transitions. Click → jump to the session.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private var stuckNotified: Set<String> = []
    static let stuckAfter: TimeInterval = 10 * 60

    func requestPermission() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Answer a prompt from a notification button: (claude pid, prompt title it was built from, option, typed text).
    var onAnswer: ((Int32, String, Int, String?) -> Void)?
    /// One category per session waiting on a prompt, holding that prompt's buttons.
    private var approvalCategories: [String: UNNotificationCategory] = [:]

    func observe(previous: [String: Session], current: [Session]) {
        let currentIds = Set(current.map(\.id))
        for id in approvalCategories.keys where !currentIds.contains(id) { clearApproval(id) }  // session ended
        for s in current {
            guard let before = previous[s.id] else { continue }  // no alerts for sessions seen for the first time
            if s.phase == .needsApproval && before.phase != .needsApproval {
                postApproval(s, sound: true)
            } else if s.phase == .needsApproval, let menu = s.menu, menu.title != before.menu?.title {
                // Next step of a multi-question form: same notification, new buttons, no new sound.
                postApproval(s, sound: false)
            } else if s.phase != .needsApproval && before.phase == .needsApproval {
                clearApproval(s.id)  // answered (here, in the terminal or from the notification)
            }
            if before.phase == .working && s.phase == .idle {
                post(title: "✓ \(s.name) finished", body: s.branch ?? s.shortCwd, pid: s.entry.pid)
            }
            if s.phase == .working, let last = s.lastEventAt ?? s.statusSince,
               Date().timeIntervalSince(last) > Notifier.stuckAfter, !stuckNotified.contains(s.id)
            {
                stuckNotified.insert(s.id)
                post(title: "⏳ \(s.name) may be stuck", body: "No activity for 10 minutes", pid: s.entry.pid)
            } else if s.phase != .working {
                stuckNotified.remove(s.id)
            }
        }
    }

    private func post(title: String, body: String, pid: Int32) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["pid": Int(pid)]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    /// "⚠ name needs approval" with one button per option when the prompt is readable on screen
    /// (wrapped sessions). The buttons carry the prompt's title: the shim types nothing if a
    /// different prompt is up by the time a button is pressed.
    private func postApproval(_ s: Session, sound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = "⚠ \(s.name) needs approval"
        content.body = s.menu.map { ([$0.title] + $0.context.suffix(2)).joined(separator: " · ") } ?? s.pendingApproval ?? ""
        content.sound = sound ? .default : nil
        content.userInfo = ["pid": Int(s.entry.pid)]
        let center = UNUserNotificationCenter.current()
        if s.wrapped, let menu = s.menu {
            let actions: [UNNotificationAction] = ApprovalActions.forMenu(menu).map { a in
                switch a.kind {
                case .reply:
                    return UNTextInputNotificationAction(identifier: a.identifier, title: a.title, options: [],
                                                         textInputButtonTitle: "Send", textInputPlaceholder: "Your answer")
                case .button:
                    return UNNotificationAction(identifier: a.identifier, title: a.title,
                                                options: a.destructive ? [.destructive] : [])
                }
            }
            // A fresh category id per prompt: macOS caches a category's buttons.
            let category = UNNotificationCategory(identifier: "approval-\(s.id)-\(UUID().uuidString)", actions: actions,
                                                  intentIdentifiers: [], options: [])
            approvalCategories[s.id] = category
            center.setNotificationCategories(Set(approvalCategories.values))
            content.categoryIdentifier = category.identifier
            content.userInfo["menuTitle"] = menu.title
        }
        // Same identifier per session: a newer prompt replaces the older notification.
        let request = UNNotificationRequest(identifier: Self.approvalId(s.id), content: content, trigger: nil)
        // Let the category registration land before the notification that uses it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { center.add(request) }
    }

    /// The prompt is gone: remove its notification so no stale buttons stay in Notification Center.
    private func clearApproval(_ sessionId: String) {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.approvalId(sessionId)])
        center.removePendingNotificationRequests(withIdentifiers: [Self.approvalId(sessionId)])
        if approvalCategories.removeValue(forKey: sessionId) != nil {
            center.setNotificationCategories(Set(approvalCategories.values))
        }
    }

    private static func approvalId(_ sessionId: String) -> String { "approval-\(sessionId)" }

    /// Tells the user an answer from a notification wasn't typed (prompt changed, session gone…).
    func postNotSent(name: String, reason: String, pid: Int32) {
        post(title: "Not sent to \(name)", body: reason, pid: pid)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        if let pid = (info["pid"] as? Int).map(Int32.init) {
            if action == UNNotificationDefaultActionIdentifier {
                DispatchQueue.main.async { Jump.toSession(pid: pid) }
            } else if action.hasPrefix("opt-"), let option = Int(action.dropFirst(4)), let title = info["menuTitle"] as? String {
                let text = (response as? UNTextInputNotificationResponse)?.userText
                DispatchQueue.main.async { [weak self] in self?.onAnswer?(pid, title, option, text) }
            }
        }
        completionHandler()
    }
}
