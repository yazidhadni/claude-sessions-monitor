#!/usr/bin/env python3
"""Live end-to-end test of the shim around the real Claude Code, fully sandboxed:
CSM_ROOT points inside build/, nothing is installed, ~/.zshrc and ~/.claude/settings.json untouched.

  Scripts/build.sh debug && python3 -I Scripts/e2e_shim.py [--prompt]
  (E2E_CONFIG=release to test the release build)

Checks: TUI passthrough, screen analysis, mode switch from outside, /rename, hook events, clean exit.
--prompt also checks a real permission prompt answered from outside (needs network), then reopens that
session with the restore command (same id, name and mode) and closes its "tab" (SIGHUP).
"""
import json
import os
import pty
import select
import shutil
import socket
import struct
import subprocess
import sys
import threading
import time
import fcntl
import termios

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD = os.path.join(ROOT, "build", os.environ.get("E2E_CONFIG", "debug"))
CSM_ROOT = os.path.join(ROOT, "build", "e2e-root")
TEST_BIN = os.path.join(ROOT, "build", "e2e-bin")
WORKDIR = os.environ.get("E2E_CWD", os.getcwd())

PARENT_SESSION_VARS = (
    "CLAUDECODE", "CLAUDE_PID", "CLAUDE_EFFORT", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_CHILD_SESSION",
    "CLAUDE_CODE_SESSION_ATTENDED", "CLAUDE_CODE_SSE_PORT", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_EXECPATH",
    "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_MESSAGING_TOKEN",
)

results = []


def check(ok, label):
    results.append((ok, label))
    print(("  ✓ " if ok else "  ✗ ") + label, flush=True)


def setup():
    shutil.rmtree(CSM_ROOT, ignore_errors=True)
    os.makedirs(os.path.join(CSM_ROOT, "bin"), mode=0o700)
    os.makedirs(os.path.join(CSM_ROOT, "run"), mode=0o700)
    shutil.copy(os.path.join(BUILD, "csm"), os.path.join(CSM_ROOT, "bin", "csm"))
    # The restore command runs the shim by its absolute path, `$CSM_ROOT/bin/claude`.
    shutil.copy(os.path.join(BUILD, "csm"), os.path.join(CSM_ROOT, "bin", "claude"))
    os.chmod(os.path.join(CSM_ROOT, "bin", "claude"), 0o755)
    os.makedirs(TEST_BIN, exist_ok=True)
    link = os.path.join(TEST_BIN, "claude")
    if os.path.lexists(link):
        os.remove(link)
    # A real copy, not a symlink: mirrors `csm install` (see Install.swift) and the VS Code
    # tab-naming fix — a symlink would make the terminal tab's name resolve to "csm".
    shutil.copy(os.path.join(BUILD, "csm"), link)
    os.chmod(link, 0o755)
    env = dict(os.environ)
    for k in PARENT_SESSION_VARS:
        env.pop(k, None)
    env["CSM_ROOT"] = CSM_ROOT
    # Hermetic PATH: just the test's own shim dir + enough to find the real Homebrew claude.
    # Inheriting the real PATH here would, on a machine that already has a production
    # claude-sessions-monitor install, put that *other* shim ahead of the real Homebrew claude —
    # RealClaude.resolve() would then wrap a shim instead of real Claude, which wraps itself again,
    # and so on.
    env["PATH"] = TEST_BIN + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
    env["TERM"] = "xterm-256color"
    return env


def app_socket_listener(events):
    path = os.path.join(CSM_ROOT, "run", "app.sock")
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(path)
    srv.listen(16)
    srv.settimeout(0.5)

    def loop():
        while not stop.is_set():
            try:
                conn, _ = srv.accept()
            except socket.timeout:
                continue
            data = b""
            while not data.endswith(b"\n"):
                chunk = conn.recv(65536)
                if not chunk:
                    break
                data += chunk
            conn.close()
            for line in data.splitlines():
                events.append(json.loads(line))

    stop = threading.Event()
    threading.Thread(target=loop, daemon=True).start()
    return stop


class Terminal:
    def __init__(self, env, args, shell_command=None):
        self.out = b""
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(WORKDIR)
            if shell_command:  # typed into a fresh tab, like a restore does
                os.execve("/bin/zsh", ["zsh", "-f", "-c", shell_command], env)
            os.execve(os.path.join(TEST_BIN, "claude"), ["claude"] + args, env)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))

    def pump(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            r, _, _ = select.select([self.fd], [], [], 0.1)
            if r:
                try:
                    data = os.read(self.fd, 65536)
                except OSError:
                    return
                if not data:
                    return
                self.out += data

    def send(self, data):
        try:
            os.write(self.fd, data)
        except OSError:  # the session already ended and closed the PTY
            pass


def csm(env, *args):
    p = subprocess.run([os.path.join(BUILD, "csm"), *args], env=env, capture_output=True, text=True, timeout=10)
    return p.returncode, p.stdout


def state(env, pid):
    code, out = csm(env, "screen", str(pid))
    if "analysis: " not in out:
        return {}
    return json.loads(out.split("analysis: ", 1)[1])


def wait_for(predicate, seconds, term):
    end = time.time() + seconds
    while time.time() < end:
        term.pump(0.3)
        value = predicate()
        if value:
            return value
    return None


def records():
    """The shims' open-session records (restore after a restart), by session id."""
    d = os.path.join(CSM_ROOT, "open")
    out = {}
    for f in os.listdir(d) if os.path.isdir(d) else []:
        try:
            r = json.load(open(os.path.join(d, f)))
        except (OSError, ValueError):
            continue
        out[r["session"]["sessionId"]] = r
    return out


def restore_check(env, events, session_id, name):
    """Reopen the ended session the way the app does after a restart, then close its tab."""
    print("• restore: reopen the session with the restore command")
    run_dir = os.path.join(CSM_ROOT, "run")
    code, command = csm(env, "restore-command", session_id, WORKDIR, "plan")
    script = command.strip().split(" ", 1)[-1]
    body = open(script).read() if os.path.exists(script) else ""
    check(code == 0 and command.startswith("/bin/zsh ") and f"--resume {session_id} --permission-mode plan" in body,
          f"restore script written, launch line: {command.strip()}")
    before = set(os.listdir(run_dir))
    # A stand-in for the terminal app: quitting it (killing this process) is what makes the session restorable
    # within the same login.
    fake_terminal = subprocess.Popen(["/bin/sleep", "600"])
    term = Terminal({**env, "CSM_TERMINAL_PID": str(fake_terminal.pid)}, [], shell_command=command.strip())
    sock = wait_for(lambda: next((f for f in os.listdir(run_dir) if f.startswith("shim-") and f not in before), None), 20, term)
    check(sock is not None, "reopened session runs through the shim")
    if not sock:
        os.kill(term.pid, 9)
        fake_terminal.kill()
        return
    pid = int(sock[len("shim-"):-len(".sock")])
    registry = os.path.expanduser(f"~/.claude/sessions/{pid}.json")
    entry = wait_for(lambda: os.path.exists(registry) and json.load(open(registry)), 20, term) or {}
    check(entry.get("sessionId") == session_id, f"same session id after resume: {entry.get('sessionId')}")
    got = wait_for(lambda: json.load(open(registry)).get("name") == name, 15, term)
    check(got is not None, f"name kept after resume: {json.load(open(registry)).get('name')!r} (expected {name})")
    st = wait_for(lambda: (lambda s: s if s.get("mode") == "plan" else None)(state(env, pid)), 20, term) or {}
    check(st.get("mode") == "plan", f"reopened in the saved mode (plan): {state(env, pid).get('mode')}")

    rec = wait_for(lambda: (lambda r: r if r and r["session"].get("mode") == "plan" else None)(records().get(session_id)), 10, term)
    check(rec is not None, f"reopened session keeps a record (mode plan): {records().get(session_id)}")

    print("• restore: closing the tab keeps the record, and a restart would offer it")
    os.close(term.fd)  # the terminal goes away: the session gets SIGHUP, like a tab closed or Terminal quitting
    rec = None
    for _ in range(40):
        time.sleep(0.25)
        rec = (lambda r: r if r and r["session"].get("endedAt") else None)(records().get(session_id))
        if rec:
            break
    check(rec is not None, f"record kept with an end time after SIGHUP: {records().get(session_id)}")
    check(rec is not None and rec.get("terminalPid") == fake_terminal.pid and rec.get("terminalStarted"),
          f"record knows its terminal app: {rec and (rec.get('terminalPid'), rec.get('terminalStarted'))}")

    def doctor_line(extra=None):
        _, out = csm({**env, **(extra or {})}, "doctor")
        return next((l for l in out.splitlines() if "restore" in l), "").strip()
    line = doctor_line()
    check("offer now: 0" in line, f"terminal app still running (tab closed): not offered: {line}")
    line = doctor_line({"CSM_LOGIN_ID": "e2e-next-login"})
    check("offer now: 1" in line, f"after a (pretend) restart it is offered: {line}")
    fake_terminal.kill()
    fake_terminal.wait()
    line = doctor_line()
    check("offer now: 1" in line and "1 from a quit terminal" in line,
          f"terminal app quit, same login (no restart): offered: {line}")
    try:
        os.waitpid(term.pid, 0)
    except ChildProcessError:
        pass


def main():
    with_prompt = "--prompt" in sys.argv
    env = setup()
    events = []
    stop = app_socket_listener(events)

    print("• launching claude through the shim")
    term = Terminal(env, ["--permission-mode", "manual"])
    run_dir = os.path.join(CSM_ROOT, "run")
    sock = wait_for(lambda: next((f for f in os.listdir(run_dir) if f.startswith("shim-")), None), 20, term)
    check(sock is not None, "shim control socket created")
    if not sock:
        return
    pid = int(sock[len("shim-"):-len(".sock")])
    registry = os.path.expanduser(f"~/.claude/sessions/{pid}.json")
    check(wait_for(lambda: os.path.exists(registry), 20, term) is not None, f"real claude registered (pid {pid})")
    session_id = wait_for(lambda: json.load(open(registry)).get("sessionId"), 10, term)

    st = wait_for(lambda: (lambda s: s if s.get("inputText") is not None else None)(state(env, pid)), 30, term) or {}
    check(st.get("inputText") == "" or st.get("inputText") is not None, f"input box seen: {st.get('inputText')!r}")
    check(b"Claude Code" in term.out, "TUI output passed through to the terminal")
    check(st.get("mode") == "default", f"footer mode manual: {st.get('mode')}")

    print("• mode switch from outside")
    code, out = csm(env, "ctl", str(pid), "mode", "plan")
    check(code == 0, f"ctl mode plan accepted: {out.strip()}")
    st = wait_for(lambda: (lambda s: s if s.get("mode") == "plan" else None)(state(env, pid)), 8, term) or {}
    check(st.get("mode") == "plan", "footer now shows plan mode")
    check(b"plan mode on" in term.out, "terminal received the plan-mode redraw")
    csm(env, "ctl", str(pid), "mode", "default")
    st = wait_for(lambda: (lambda s: s if s.get("mode") == "default" else None)(state(env, pid)), 8, term) or {}
    check(st.get("mode") == "default", "back to manual mode")

    print("• Shift+Tab typed in the terminal still works")
    term.send(b"\x1b[Z")
    st = wait_for(lambda: (lambda s: s if s.get("mode") == "acceptEdits" else None)(state(env, pid)), 5, term) or {}
    check(st.get("mode") == "acceptEdits", f"terminal Shift+Tab → accept edits (seen by the shim): {state(env, pid).get('mode')}")
    if st.get("mode") != "acceptEdits":
        print("\n".join("      | " + l for l in csm(env, "screen", str(pid))[1].splitlines()[:22]))
    csm(env, "ctl", str(pid), "mode", "default")
    wait_for(lambda: state(env, pid).get("mode") == "default", 8, term)

    print("• rename")
    name = f"e2e-{int(time.time()) % 100000}"
    code, out = csm(env, "ctl", str(pid), "rename", name)
    check(code == 0, f"ctl rename accepted: {out.strip()}")
    got = wait_for(lambda: json.load(open(registry)).get("name") == name, 10, term)
    check(got is not None, f"registry name updated to {name}")

    print("• typed text blocks injection")
    term.send(b"draft")
    wait_for(lambda: state(env, pid).get("inputText") == "draft", 5, term)
    code, out = csm(env, "ctl", str(pid), "rename", "should-not-apply")
    check(code != 0, f"rename refused while user is typing: {out.strip()}")
    term.send(b"\x7f" * 5)
    term.pump(1)

    if with_prompt:
        print("• permission prompt answered from outside")
        term.send(b"Use the Bash tool to run exactly this command and nothing else, do not explain: python3 -c 'print(6*7)'")
        term.pump(1.5)
        term.send(b"\r")
        st = wait_for(lambda: (lambda s: s if s.get("menu") else None)(state(env, pid)), 90, term) or {}
        check(bool(st.get("menu")), f"menu detected: {st.get('menu', {}).get('title')}")
        code, out = csm(env, "ctl", str(pid), "answer", "1")
        check(code == 0, f"answer 1 accepted: {out.strip()}")
        check(wait_for(lambda: b"42" in term.out[-20000:], 60, term) is not None, "command ran after approval")
        code, out = csm(env, "ctl", str(pid), "answer", "1")
        check(code != 0, f"second answer refused (prompt gone): {out.strip()}")

        print("• AskUserQuestion-style menu (digit only highlights, needs a confirm Enter)")
        term.send(
            b"I need to pick a timeout value for this HTTP client: 5s, 10s, or 30s. "
            b"Use the AskUserQuestion tool to ask me which one, with exactly those 3 options."
        )
        term.pump(1.5)
        term.send(b"\r")
        st = wait_for(lambda: (lambda s: s if s.get("menu") else None)(state(env, pid)), 90, term) or {}
        menu = st.get("menu") or {}
        check(len(menu.get("options", [])) >= 4, f"menu has the 3 real options plus Type something / Chat: {menu}")
        free_text = next((o for o in menu.get("options", []) if o.get("label") == "Type something."), None)
        check(free_text is not None, f"a free-text entry is offered: {menu.get('options')}")
        code, out = csm(env, "ctl", str(pid), "answer", "1")
        check(code == 0, f"answer 1 accepted: {out.strip()}")
        done = wait_for(lambda: state(env, pid).get("menu") is None, 15, term)
        check(done is not None, "menu auto-confirmed with a follow-up Enter (not left just highlighted)")
        check(wait_for(lambda: b"5s" in term.out[-20000:] or "→".encode() in term.out[-20000:], 30, term) is not None,
              "the answer was actually submitted to Claude")

        print("• AskUserQuestion free-text answer (\"Type something.\")")
        term.send(
            b"I need to pick a retry count for this HTTP client: 1, 3, or 5 retries. "
            b"Use the AskUserQuestion tool to ask me which one, with exactly those 3 options."
        )
        term.pump(1.5)
        term.send(b"\r")
        st = wait_for(lambda: (lambda s: s if s.get("menu") else None)(state(env, pid)), 90, term) or {}
        menu = st.get("menu") or {}
        free_text = next((o for o in menu.get("options", []) if o.get("label") == "Type something."), None)
        check(free_text is not None, f"free-text entry found: {menu.get('options')}")
        n = free_text["number"] if free_text else 0
        code, out = csm(env, "ctl", str(pid), "answer", str(n))
        check(code == 0, f"navigated to the free-text entry: {out.strip()}")
        navigated = wait_for(lambda: (state(env, pid).get("menu") or {}).get("selected") == n, 10, term)
        check(navigated is not None, "highlight landed on the free-text entry without auto-confirming")
        check(state(env, pid).get("menu") is not None, "menu still open — a stray Enter didn't submit an empty answer")
        code, out = csm(env, "ctl", str(pid), "answertext", str(n), "exponential backoff, 7 retries")
        check(code == 0, f"answertext accepted: {out.strip()}")
        done = wait_for(lambda: state(env, pid).get("menu") is None, 15, term)
        check(done is not None, "menu closed after submitting the typed answer")
        check(wait_for(lambda: b"exponential backoff" in term.out[-20000:], 30, term) is not None,
              "the typed free-text answer was actually submitted to Claude")
        code, out = csm(env, "ctl", str(pid), "answertext", str(n), "too late")
        check(code != 0, f"answertext refused once the menu is gone: {out.strip()}")

        print("• multi-question form: answer each question, then submit the review step")
        wait_for(lambda: state(env, pid).get("inputText") == "", 60, term)
        term.send(
            b"Use the AskUserQuestion tool ONCE with exactly two questions in the same call: "
            b"question 1 'Which color?' options Red/Blue; question 2 'Which size?' options Small/Large. Nothing else."
        )
        term.pump(1.5)
        term.send(b"\r")
        titled = lambda t: lambda: (lambda m: m if m.get("title", "").startswith(t) else None)(state(env, pid).get("menu") or {})
        check(wait_for(titled("Which color"), 90, term) is not None, "first question shown")
        csm(env, "ctl", str(pid), "answer", "2")
        check(wait_for(titled("Which size"), 15, term) is not None, "second question shown after answering the first")
        csm(env, "ctl", str(pid), "answer", "2")
        review = wait_for(titled("Review your answers"), 15, term) or {}
        check([o.get("label") for o in review.get("options", [])] == ["Submit answers", "Cancel"],
              f"review step detected with Submit / Cancel: {review}")
        check(review.get("context") == ["Which color? → Blue", "Which size? → Large"],
              f"review step shows the answers: {review.get('context')}")
        code, out = csm(env, "ctl", str(pid), "answer", "1")
        check(code == 0, f"submit accepted: {out.strip()}")
        check(wait_for(lambda: "Which size? → Large" in csm(env, "screen", str(pid))[1], 20, term) is not None,
              "answers submitted to Claude")

    print("• open-session record kept by the shim")
    rec = wait_for(lambda: records().get(session_id), 10, term)
    check(rec is not None and rec["session"]["cwd"] == WORKDIR and rec["claudePid"] == pid,
          f"record written for the running session: {rec and rec['session']}")

    print("• hook events reached the app socket")
    wait_for(lambda: any(e.get("event") == "SessionStart" for e in events), 5, term)
    kinds = sorted({e.get("event") for e in events})
    check("SessionStart" in kinds, f"hook events received: {kinds}")
    check(all(e.get("claudePid") == pid for e in events), "hook events carry the claude pid")

    print("• app view of the wrapped session")
    app = os.path.join(BUILD, "app.noindex", "ClaudeSessionsMonitor.app", "Contents", "MacOS", "ClaudeSessionsMonitor")
    # Keep reading the terminal meanwhile, like a real one: with nobody draining the PTY, Claude's redraws fill
    # its buffer, the shim blocks writing them and can't answer the app (seen as wrapped=false).
    p = subprocess.Popen([app, "--dump"], env={**env, "CSM_DUMP_SECONDS": "2"}, stdout=subprocess.PIPE, text=True)
    while p.poll() is None:
        term.pump(0.2)
    row = next((l for l in p.stdout.read().splitlines() if l.startswith(f"{pid}\t")), "")
    check("wrapped=true" in row, f"app sees session as controllable: {row}")
    check("mode=default" in row, "app shows the session's mode")
    check(f"\t{name}\t" in row, "app shows the renamed session name")

    print("• exit")
    # Two Ctrl-C's exit Claude Code, but if the second one lands while the first's "press again"
    # banner has already cleared (e.g. a slow reply right before this), it's just back to a normal
    # idle prompt instead of exiting — so retry a few times before giving up and killing it, rather
    # than blocking forever on waitpid.
    exited = False
    for _ in range(5):
        term.send(b"\x03")
        term.pump(0.4)
        term.send(b"\x03")
        term.pump(1.5)
        try:
            pid, status = os.waitpid(term.pid, os.WNOHANG)
        except ChildProcessError:
            exited = True
            break
        if pid == term.pid:
            check(os.WIFEXITED(status), f"shim exited (code {os.WEXITSTATUS(status) if os.WIFEXITED(status) else '?'})")
            exited = True
            break
    if not exited:
        os.kill(term.pid, 9)
        os.waitpid(term.pid, 0)
        check(False, "shim did not exit after repeated Ctrl-C; force-killed")
    check(not os.path.exists(os.path.join(run_dir, sock)), "control socket removed")
    check(session_id not in records(), "Ctrl-C ×2 is a deliberate end: record removed (not offered after a restart)")

    if with_prompt:
        restore_check(env, events, session_id, name)
    stop.set()

    failed = [label for ok, label in results if not ok]
    print(f"\n{len(results) - len(failed)} passed, {len(failed)} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
