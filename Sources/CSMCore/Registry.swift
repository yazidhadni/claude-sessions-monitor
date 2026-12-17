import Foundation

/// One entry of Claude Code's session registry (`~/.claude/sessions/<pid>.json`).
/// Undocumented format: every field except pid/sessionId is optional so a schema
/// change degrades gracefully instead of hiding the session.
public struct RegistryEntry: Codable, Equatable {
    public var pid: Int32
    public var sessionId: String
    public var cwd: String?
    public var name: String?
    public var nameSource: String?
    public var status: String?
    public var waitingFor: String?
    public var version: String?
    public var kind: String?
    public var entrypoint: String?
    public var startedAt: Double?
    public var statusUpdatedAt: Double?

    public var registryStatus: RegistryStatus {
        RegistryStatus(rawValue: status ?? "") ?? .unknown
    }

    public var startedDate: Date? {
        startedAt.map { Date(timeIntervalSince1970: $0 / 1000) }
    }
}

public enum RegistryStatus: String {
    case idle
    case busy
    case waiting
    case unknown
}

public enum Registry {
    /// Live interactive sessions: registry files whose process is still running.
    /// Files left by a hard power-off are skipped by their start time: after a reboot their pid may belong to
    /// another process (a root daemon answers `kill(pid, 0)` with EPERM, which counts as alive).
    public static func load(directory: String = Paths.claudeSessions, bootTime: Double = Restore.bootTime()) -> [RegistryEntry] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: directory) else { return [] }
        var entries: [RegistryEntry] = []
        let decoder = JSONDecoder()
        for file in files where file.hasSuffix(".json") {
            guard let data = fm.contents(atPath: "\(directory)/\(file)"),
                  let entry = try? decoder.decode(RegistryEntry.self, from: data)
            else { continue }
            if entry.kind != nil && entry.kind != "interactive" { continue }
            if let started = entry.startedAt, bootTime > 0, started / 1000 < bootTime { continue }
            guard Process.isAlive(entry.pid) else { continue }
            entries.append(entry)
        }
        return entries.sorted { ($0.startedAt ?? 0) < ($1.startedAt ?? 0) }
    }

    public static func entry(pid: Int32, directory: String = Paths.claudeSessions) -> RegistryEntry? {
        guard let data = FileManager.default.contents(atPath: "\(directory)/\(pid).json") else { return nil }
        return try? JSONDecoder().decode(RegistryEntry.self, from: data)
    }
}

public extension Process {
    static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
