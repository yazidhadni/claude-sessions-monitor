import CSMCore
import Foundation

// Invoked as `claude` (symlink in ~/.claude-sessions-monitor/bin) → PTY shim.
// Invoked as `csm` → maintenance subcommands.

let invokedAs = (CommandLine.arguments.first as NSString?)?.lastPathComponent ?? "csm"
let args = Array(CommandLine.arguments.dropFirst())

if invokedAs == "claude" {
    Shim.run(args: args)
}

switch args.first {
case "hook":
    Hook.run()
case "install":
    Install.install(args: Array(args.dropFirst()))
case "uninstall":
    Install.uninstall()
case "doctor":
    Doctor.run()
case "screen":
    Doctor.dumpScreen(args: Array(args.dropFirst()))
case "ctl":
    Doctor.control(args: Array(args.dropFirst()))
case "restore-command":
    Doctor.restoreCommand(args: Array(args.dropFirst()))
default:
    print("""
    csm — claude-sessions-monitor helper

      csm install --app <path.app>   install shim, hook settings, PATH line and app
      csm uninstall                  remove everything this tool installed
      csm doctor                     check installation and live sessions
      csm screen <claude-pid>        print what a wrapped session's screen shows (debug)
      csm ctl <claude-pid> mode <default|acceptEdits|plan|auto>
      csm ctl <claude-pid> answer <n> | cancel | rename <name>
      csm ctl <claude-pid> answertext <n> <text>   # the option's "Type something." entry
      csm ctl <claude-pid> raw <text>              # debug: send raw keys, no guard
      csm restore-command <session-id> <cwd> [mode]   # write a restore script, print the line a new tab types
      csm hook                       hook handler (called by Claude Code)

    When invoked as `claude`, csm wraps the real Claude Code in a PTY.
    """)
}
