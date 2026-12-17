import CSMCore
import Foundation

/// Touch points (all reversible by `csm uninstall`):
///   ~/.claude-sessions-monitor/   our binaries, sockets, hook settings
///   ~/.zshrc                      one marked block prepending our bin dir to PATH
///   ~/Applications/ClaudeSessionsMonitor.app (and its "Open at login" item, set by the app itself)
/// Claude Code itself and ~/.claude/settings.json are never modified.
enum Install {
    static let beginMarker = "# >>> claude-sessions-monitor >>>"
    static let endMarker = "# <<< claude-sessions-monitor <<<"
    static let pathBlock = """
    \(beginMarker)
    export PATH="$HOME/.claude-sessions-monitor/bin:$PATH"
    \(endMarker)
    """

    static func install(args: [String]) {
        let fm = FileManager.default
        Paths.ensureDirectories()

        // 1. csm binary + a `claude` copy (NOT a symlink: VS Code's integrated terminal names a tab
        //    after the executable's real on-disk file, resolved past any symlink, which would show
        //    every session as "csm" instead of "claude"). Both paths are kept as independent files,
        //    overwritten fresh on every install so an upgrade updates both.
        guard let me = ProcessTree.executablePath(getpid()) else { fail("cannot locate csm binary") }
        if URL(fileURLWithPath: me).resolvingSymlinksInPath().path != Paths.csmBinary {
            try? fm.removeItem(atPath: Paths.csmBinary)
            do { try fm.copyItem(atPath: me, toPath: Paths.csmBinary) } catch { fail("copy csm: \(error)") }
            chmod(Paths.csmBinary, 0o755)
        }
        try? fm.removeItem(atPath: Paths.claudeShim)
        do { try fm.copyItem(atPath: Paths.csmBinary, toPath: Paths.claudeShim) } catch { fail("copy claude: \(error)") }
        chmod(Paths.claudeShim, 0o755)
        print("✓ shim        \(Paths.claudeShim) (copy of csm)")

        // 2. Hook settings (passed per session with --settings).
        HookSettings.ensureFile()
        print("✓ hooks       \(Paths.hookSettings) (session-only, ~/.claude/settings.json untouched)")

        // 3. PATH line.
        let zshrc = (try? String(contentsOfFile: Paths.zshrc, encoding: .utf8)) ?? ""
        if zshrc.contains(beginMarker) {
            print("✓ PATH        already in ~/.zshrc")
        } else {
            let updated = zshrc + (zshrc.hasSuffix("\n") || zshrc.isEmpty ? "" : "\n") + "\n" + pathBlock + "\n"
            do { try updated.write(toFile: Paths.zshrc, atomically: true, encoding: .utf8) } catch { fail("write ~/.zshrc: \(error)") }
            print("✓ PATH        block added to ~/.zshrc")
        }

        // 4. App bundle.
        if let i = args.firstIndex(of: "--app"), i + 1 < args.count {
            let source = args[i + 1]
            let target = "\(Paths.appInstallDir)/\(Paths.appName)"
            try? fm.createDirectory(atPath: Paths.appInstallDir, withIntermediateDirectories: true)
            try? fm.removeItem(atPath: target)
            do { try fm.copyItem(atPath: source, toPath: target) } catch { fail("copy app: \(error)") }
            print("✓ app         \(target)")
        }

        guard let real = RealClaude.resolve() else { fail("real claude not found on PATH") }
        print("✓ real claude \(real)")
        print("\nOpen a NEW terminal tab: `claude` now runs through the monitor.")
        print("Bypass anytime: CSM_DISABLE=1 claude   or   \(real)")
    }

    static func uninstall() {
        let fm = FileManager.default
        if var zshrc = try? String(contentsOfFile: Paths.zshrc, encoding: .utf8),
           let start = zshrc.range(of: "\n" + beginMarker) ?? zshrc.range(of: beginMarker),
           let end = zshrc.range(of: endMarker + "\n", range: start.upperBound..<zshrc.endIndex)
            ?? zshrc.range(of: endMarker, range: start.upperBound..<zshrc.endIndex)
        {
            zshrc.removeSubrange(start.lowerBound..<end.upperBound)
            try? zshrc.write(toFile: Paths.zshrc, atomically: true, encoding: .utf8)
            print("✓ PATH block removed from ~/.zshrc")
        }
        let app = "\(Paths.appInstallDir)/\(Paths.appName)"
        if fm.fileExists(atPath: app) {
            // Its "Open at login" entry belongs to the app: only the app itself can remove it.
            let unregister = Process()
            unregister.executableURL = URL(fileURLWithPath: "\(app)/Contents/MacOS/ClaudeSessionsMonitor")
            unregister.arguments = ["--unregister-login"]
            if (try? unregister.run()) != nil {
                unregister.waitUntilExit()
                print("✓ removed the login item")
            }
            try? fm.removeItem(atPath: app)
            print("✓ removed \(app)")
        }
        // Running wrapped sessions keep working: their binary stays mapped until they exit.
        try? fm.removeItem(atPath: Paths.root)
        print("✓ removed \(Paths.root)")
        print("\nOpen a new terminal tab: `claude` is plain Claude Code again.")
    }

    static func fail(_ message: String) -> Never {
        fputs("csm install: \(message)\n", stderr)
        exit(1)
    }
}
