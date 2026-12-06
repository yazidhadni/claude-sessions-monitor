import Foundation

/// One line per ended wrapped session, to find out why sessions stop on their own.
/// Holds no screen content or prompts: only times, pids, folders, exit codes and signals.
/// Size-capped: past `maxBytes` the file becomes `exits.log.1` (replacing the older one),
/// so both files together never exceed about 2 × `maxBytes`.
public enum ExitLog {
    public static var path: String { "\(Paths.root)/exits.log" }
    public static let maxBytes = 256 * 1024

    public static func append(_ message: String) {
        Paths.ensureDirectories()
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: path))?[.size] as? Int, size > maxBytes {
            _ = try? fm.removeItem(atPath: path + ".1")
            _ = try? fm.moveItem(atPath: path, toPath: path + ".1")
        }
        let line = "\(timestamp(Date()))  \(message)\n"
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        _ = line.withCString { write(fd, $0, strlen($0)) }
        close(fd)
    }

    /// Human reading of a `waitpid` status: "exit 0", "killed by SIGKILL (9)"…
    public static func describe(status: Int32) -> String {
        let sig = status & 0x7F
        if sig == 0 { return "exit \((status >> 8) & 0xFF)" }
        return "killed by \(signalName(sig))"
    }

    public static func signalName(_ sig: Int32) -> String {
        let names: [Int32: String] = [SIGHUP: "SIGHUP", SIGINT: "SIGINT", SIGQUIT: "SIGQUIT", SIGKILL: "SIGKILL",
                                      SIGTERM: "SIGTERM", SIGSEGV: "SIGSEGV", SIGBUS: "SIGBUS", SIGABRT: "SIGABRT",
                                      SIGPIPE: "SIGPIPE"]
        return "\(names[sig] ?? "signal") (\(sig))"
    }

    /// Shim sockets whose Claude process is gone: their wrapper died without cleaning up
    /// (force-killed, e.g. by macOS under memory pressure). Logged once, then removed.
    public static func sweepStaleSockets() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: Paths.run) else { return }
        for name in names where name.hasPrefix("shim-") && name.hasSuffix(".sock") {
            guard let pid = Int32(name.dropFirst(5).dropLast(5)), !Process.isAlive(pid) else { continue }
            let file = "\(Paths.run)/\(name)"
            let started = ((try? fm.attributesOfItem(atPath: file))?[.modificationDate] as? Date).map(timestamp) ?? "?"
            append("claude=\(pid)  wrapper vanished without cleanup (force-killed or crashed); session started \(started)")
            unlink(file)
        }
    }

    static func timestamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: date)
    }
}
