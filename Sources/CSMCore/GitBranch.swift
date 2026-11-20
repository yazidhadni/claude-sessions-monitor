import Foundation

/// Current git branch of a directory, read from `.git/HEAD` (walks up; supports worktrees). No subprocess.
///
/// Called from the hook, never from the app: sessions often live under `~/Desktop` or
/// `~/Documents`, which macOS protects. The hook runs inside the user's terminal, which already
/// has that access; the app reading those folders itself would trigger a privacy prompt.
public enum GitBranch {
    public static func read(cwd: String?) -> String? {
        guard let cwd else { return nil }
        let fm = FileManager.default
        var dir = URL(fileURLWithPath: cwd)
        while dir.path != "/" {
            let git = dir.appendingPathComponent(".git")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: git.path, isDirectory: &isDir) {
                var gitDir = git
                if !isDir.boolValue, let text = try? String(contentsOf: git, encoding: .utf8),
                   let line = text.split(separator: "\n").first, line.hasPrefix("gitdir: ")
                {
                    gitDir = URL(fileURLWithPath: String(line.dropFirst(8)), relativeTo: dir)
                }
                guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8) else { return nil }
                let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("ref: refs/heads/") { return String(trimmed.dropFirst(16)) }
                return String(trimmed.prefix(7))
            }
            dir.deleteLastPathComponent()
        }
        return nil
    }
}
