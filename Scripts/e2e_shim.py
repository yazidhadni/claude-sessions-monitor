#!/usr/bin/env python3
"""Live end-to-end test of the shim around the real Claude Code, fully sandboxed:
CSM_ROOT points inside build/, nothing is installed, ~/.zshrc and ~/.claude/settings.json untouched.

  Scripts/build.sh debug && python3 -I Scripts/e2e_shim.py [--prompt]
  (E2E_CONFIG=release to test the release build)

Checks: TUI passthrough, screen analysis, mode switch from outside, /rename, hook events, clean exit.
--prompt also checks a real permission prompt answered from outside (needs network).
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
    def __init__(self, env, args):
        self.out = b""
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(WORKDIR)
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
        os.write(self.fd, data)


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

    print("• hook events reached the app socket")
    wait_for(lambda: any(e.get("event") == "SessionStart" for e in events), 5, term)
    kinds = sorted({e.get("event") for e in events})
    check("SessionStart" in kinds, f"hook events received: {kinds}")
    check(all(e.get("claudePid") == pid for e in events), "hook events carry the claude pid")

    print("• live screen (\"see what it's doing\")")
    code, out = csm(env, "screen", str(pid))
    lines = out.split("analysis: ", 1)[0] if "analysis: " in out else out
    check("Claude Code" in lines, f"shim returns the real visible screen, not a stale/empty one: {lines[:80]!r}")

    print("• app view of the wrapped session")
    app = os.path.join(BUILD, "ClaudeSessionsMonitor.app", "Contents", "MacOS", "ClaudeSessionsMonitor")
    p = subprocess.run([app, "--dump"], env={**env, "CSM_DUMP_SECONDS": "2"}, capture_output=True, text=True, timeout=20)
    row = next((l for l in p.stdout.splitlines() if l.startswith(f"{pid}\t")), "")
    check("wrapped=true" in row, f"app sees session as controllable: {row}")
    check("mode=default" in row, "app shows the session's mode")
    check(f"\t{name}\t" in row, "app shows the renamed session name")

    print("• exit")
    term.send(b"\x03")
    term.pump(0.5)
    term.send(b"\x03")
    term.pump(3)
    try:
        _, status = os.waitpid(term.pid, 0)
        check(os.WIFEXITED(status), f"shim exited (code {os.WEXITSTATUS(status) if os.WIFEXITED(status) else '?'})")
    except ChildProcessError:
        check(True, "shim exited")
    check(not os.path.exists(os.path.join(run_dir, sock)), "control socket removed")
    stop.set()

    failed = [label for ok, label in results if not ok]
    print(f"\n{len(results) - len(failed)} passed, {len(failed)} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
