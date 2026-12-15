import AppKit
import CSMCore
import SwiftUI

/// `ClaudeSessionsMonitor --render out.png`: renders the panel with one session per state,
/// to review the design without live sessions.
enum DesignSnapshot {
    @MainActor
    static func render(to path: String) -> Never {
        let store = SessionStore()
        store.loadPreview(samples())
        let view = PanelView(store: store, snapshot: true) {}
            .frame(width: 380, height: 860)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { fputs("render failed\n", stderr); exit(1) }
        FileManager.default.createFile(atPath: path, contents: png)
        print("wrote \(path)")
        exit(0)
    }

    /// `--render-compact out.png`: the drop-down list under the top-bar icon.
    @MainActor
    static func renderCompact(to path: String) -> Never {
        let store = SessionStore()
        let extraIdle = ["pricing-page", "api-client-gen", "search-index-rebuild", "onboarding-emails"].enumerated().map { i, name in
            Session(entry: entry(10 + i, name, "idle", cwd: "\(Paths.home)/Desktop/studio/\(name)", minutesAgo: Double(90 + i * 40)),
                    wrapped: true, screen: ScreenState(mode: .auto, inputText: ""), branch: "main")
        }
        store.loadPreview(samples() + extraIdle)
        let view = CompactListView(store: store, snapshot: true).fixedSize(horizontal: false, vertical: true)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { fputs("render failed\n", stderr); exit(1) }
        FileManager.default.createFile(atPath: path, contents: png)
        print("wrote \(path)")
        exit(0)
    }

    static func entry(_ pid: Int, _ name: String, _ status: String, cwd: String, minutesAgo: Double) -> RegistryEntry {
        let now = Date().timeIntervalSince1970 * 1000
        let json = """
        {"pid":\(pid),"sessionId":"s\(pid)","cwd":"\(cwd)","name":"\(name)","status":"\(status)",
         "version":"2.1.309","startedAt":\(now - 3_600_000),"statusUpdatedAt":\(now - minutesAgo * 60_000)}
        """
        return try! JSONDecoder().decode(RegistryEntry.self, from: Data(json.utf8))
    }

    static func samples() -> [Session] {
        let home = Paths.home
        let menu = PromptMenu(
            title: "Do you want to proceed?",
            options: [
                MenuOption(number: 1, label: "Yes"),
                MenuOption(number: 2, label: "Yes, and don't ask again for: python3 *"),
                MenuOption(number: 3, label: "Yes, and switch to auto mode"),
                MenuOption(number: 4, label: "No"),
            ],
            selected: 1,
            context: ["Bash command", "python3 manage.py migrate"]
        )
        return [
            Session(entry: entry(1, "db-migrations-job", "waiting", cwd: "\(home)/Desktop/studio/webshop-ui", minutesAgo: 0.7),
                    wrapped: true, screen: ScreenState(mode: .manual, menu: menu, inputText: nil),
                    branch: "APP-1536-chk"),
            Session(entry: entry(2, "orders-api", "busy", cwd: "\(home)/Desktop/studio/webshop-ui", minutesAgo: 4.2),
                    wrapped: true, screen: ScreenState(mode: .acceptEdits, inputText: ""),
                    activity: "Editing core/models.py", branch: "feat/orders-api"),
            Session(entry: entry(3, "auto-refactor", "busy", cwd: "\(home)/Desktop/studio/webshop-ui/backend", minutesAgo: 1.5),
                    wrapped: true, screen: ScreenState(mode: .auto, inputText: ""),
                    activity: "Running uv run pytest -q", branch: "APP-1601-rules"),
            Session(entry: entry(4, "docs-cleanup", "idle", cwd: "\(home)/Desktop/studio/docs", minutesAgo: 72),
                    wrapped: true, screen: ScreenState(mode: .plan, inputText: ""),
                    activity: "Done", branch: "main"),
            Session(entry: entry(5, "legacy-tab", "waiting", cwd: "\(home)/Desktop/studio/webshop-v1", minutesAgo: 12),
                    wrapped: false, hookMode: .manual, branch: "main"),
            Session(entry: entry(6, "settings-redesign-ui", "idle", cwd: "\(home)/Desktop/studio/webshop-ui", minutesAgo: 16),
                    wrapped: false, branch: "APP-1536-chk"),
        ]
    }
}
