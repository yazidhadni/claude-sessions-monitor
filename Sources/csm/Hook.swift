import CSMCore
import Foundation

/// `csm hook`: called by Claude Code for every hooked event.
/// Observe-only: never prints, always exits 0, gives up after 150 ms if the app is down.
enum Hook {
    static func run() -> Never {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        if let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let event = HookEvent.from(payload: payload, claudePid: claudePid())
        {
            UnixSocket.send(path: Paths.appSocket, event)
        }
        exit(0)
    }

    /// The Claude process is the nearest ancestor with a registry entry
    /// (hooks may run through an intermediate shell).
    static func claudePid() -> Int32 {
        var pid = getppid()
        for _ in 0..<4 {
            if FileManager.default.fileExists(atPath: "\(Paths.claudeSessions)/\(pid).json") { return pid }
            guard let parent = ProcessTree.facts(pid)?.ppid, parent > 1 else { break }
            pid = parent
        }
        return getppid()
    }
}
