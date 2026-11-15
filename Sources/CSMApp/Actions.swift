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

    func observe(previous: [String: Session], current: [Session]) {
        for s in current {
            guard let before = previous[s.id] else { continue }  // no alerts for sessions seen for the first time
            if s.phase == .needsApproval && before.phase != .needsApproval {
                let detail = s.menu.map { ([$0.title] + $0.context.suffix(2)).joined(separator: " · ") } ?? s.pendingApproval ?? ""
                post(title: "⚠ \(s.name) needs approval", body: detail, pid: s.entry.pid)
            } else if before.phase == .working && s.phase == .idle {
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

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let pid = response.notification.request.content.userInfo["pid"] as? Int {
            DispatchQueue.main.async { Jump.toSession(pid: Int32(pid)) }
        }
        completionHandler()
    }
}
