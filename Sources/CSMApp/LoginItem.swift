import CSMCore
import Foundation
import ServiceManagement

/// "Open at login": restoring sessions after a restart needs the app running after login.
/// On by default; only the installed copy registers (never a build folder or a sandboxed test run).
/// The menu item shows `SMAppService`'s real status; `wantedKey` only records that the default was applied.
enum LoginItem {
    private static let wantedKey = "openAtLogin"

    static var eligible: Bool {
        let installed = URL(fileURLWithPath: "\(Paths.appInstallDir)/\(Paths.appName)").standardizedFileURL.path
        return Bundle.main.bundleURL.standardizedFileURL.path == installed
            && ProcessInfo.processInfo.environment["CSM_ROOT"] == nil
    }

    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// Switched on once, at the first launch of a version that has it. Never re-added after that: removing it
    /// in System Settings looks the same as a reinstall dropping it, and the user's choice wins. The menu shows
    /// the real state, so it can be ticked again there.
    static func applyAtLaunch() {
        guard eligible, UserDefaults.standard.object(forKey: wantedKey) == nil else { return }
        UserDefaults.standard.set(true, forKey: wantedKey)
        if SMAppService.mainApp.status != .enabled { register() }
    }

    static func set(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: wantedKey)
        if !on {
            unregister()
        } else if SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        } else {
            register()
        }
    }

    static func unregister() {
        do { try SMAppService.mainApp.unregister() } catch {
            NSLog("claude-sessions-monitor: login item unregister: \(error)")
        }
    }

    private static func register() {
        do { try SMAppService.mainApp.register() } catch {
            NSLog("claude-sessions-monitor: login item register: \(error)")
        }
    }
}
