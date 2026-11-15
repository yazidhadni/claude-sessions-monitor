import CSMCore
import Foundation

enum RealClaude {
    /// Embedded verbatim in every build of this binary (kept out of the strings table by the
    /// caller never printing it, only comparing bytes). Lets `isShim` recognize *any* csm-built
    /// binary, not just this process's own file — otherwise two installs on PATH at once (e.g. a
    /// sandboxed test root alongside a real install) could wrap each other and recurse forever.
    static let marker = "csm-shim-marker-7c1c6b7a-do-not-wrap"

    /// Find the real Claude Code binary, never this shim (or any other csm-built shim on PATH).
    /// Order: config override → first `claude` on PATH that is not ours.
    static func resolve(path: String = ProcessInfo.processInfo.environment["PATH"] ?? "") -> String? {
        let fm = FileManager.default
        if let configured = Config.load().realClaude, fm.isExecutableFile(atPath: configured), !isShim(configured) {
            return configured
        }
        for dir in path.split(separator: ":").map(String.init) where !dir.isEmpty {
            let candidate = "\(dir)/claude"
            if fm.isExecutableFile(atPath: candidate) && !isShim(candidate) {
                return candidate
            }
        }
        return nil
    }

    /// True when `path` is this csm binary, a copy/symlink of it under this install's root, or
    /// any other csm-built binary (detected by the embedded marker, so a different install root
    /// on PATH is still recognized).
    static func isShim(_ path: String) -> Bool {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        if resolved.hasPrefix(Paths.root + "/") { return true }
        let me = URL(fileURLWithPath: ProcessTree.executablePath(getpid()) ?? "").resolvingSymlinksInPath().path
        if resolved == me { return true }
        return containsMarker(path)
    }

    /// Cheap content scan (the binary is a few hundred KB) rather than spawning the candidate.
    static func containsMarker(_ path: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: path) else { return false }
        return data.range(of: Data(marker.utf8)) != nil
    }
}

/// Forces `RealClaude.marker` into the binary's data section even under aggressive optimization
/// (a string only ever compared, never printed, could otherwise be folded away).
@_optimize(none)
func _csmShimMarkerAnchor() -> String { RealClaude.marker }
