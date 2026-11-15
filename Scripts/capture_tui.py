#!/usr/bin/env python3
"""Spike: drive a real Claude Code TUI in a PTY and save raw screen output.

Used to build fixtures for mode / permission-prompt detection.
Usage: capture_tui.py <out_dir> <cwd> [--prompt "text"]
"""
import os
import pty
import select
import struct
import sys
import time
import fcntl
import termios

CLAUDE = "/opt/homebrew/bin/claude"


def read_for(fd, seconds):
    buf = b""
    end = time.time() + seconds
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.1)
        if r:
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            if not data:
                break
            buf += data
    return buf


def main():
    out_dir, cwd = sys.argv[1], sys.argv[2]
    prompt = None
    if "--prompt" in sys.argv:
        prompt = sys.argv[sys.argv.index("--prompt") + 1]
    os.makedirs(out_dir, exist_ok=True)

    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(cwd)
        os.environ["TERM"] = "xterm-256color"
        # Drop markers inherited from a parent Claude session (keep auth vars).
        for k in ("CLAUDECODE", "CLAUDE_PID", "CLAUDE_EFFORT", "CLAUDE_CODE_SESSION_ID",
                  "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_SESSION_ATTENDED", "CLAUDE_CODE_SSE_PORT",
                  "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_EXECPATH", "CLAUDE_CODE_MESSAGING_SOCKET",
                  "CLAUDE_CODE_MESSAGING_TOKEN"):
            os.environ.pop(k, None)
        args = [CLAUDE] + os.environ.get("CLAUDE_ARGS", "").split()
        os.execv(CLAUDE, [a for a in args if a])
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))

    def save(name, data):
        with open(os.path.join(out_dir, name + ".raw"), "wb") as f:
            f.write(data)
        print(f"saved {name} ({len(data)} bytes)")

    save("00_start", read_for(fd, float(os.environ.get("START_WAIT", "8"))))
    for i in range(1, int(os.environ.get("TABS", "5")) + 1):
        os.write(fd, b"\x1b[Z")  # Shift+Tab
        save(f"0{i}_shift_tab", read_for(fd, 2))

    if prompt:
        os.write(fd, prompt.encode())
        save("09_typed", read_for(fd, 2))
        os.write(fd, b"\r")
        save("10_after_prompt", read_for(fd, 45))
        answer = os.environ.get("ANSWER", "\x1b").encode().decode("unicode_escape").encode()
        os.write(fd, answer)  # default Esc: deny / cancel
        save("11_after_answer", read_for(fd, 20))

    os.write(fd, b"\x03")
    time.sleep(0.3)
    os.write(fd, b"\x03")
    save("99_exit", read_for(fd, 3))
    try:
        os.kill(pid, 9)
    except ProcessLookupError:
        pass


if __name__ == "__main__":
    main()
