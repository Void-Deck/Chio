"""Shared POSIX terminal capture, cast trimming and child environment policy."""
import codecs
import errno
import fcntl
import importlib.util
import json
import os
from pathlib import Path
import pty
import select
import struct
import subprocess
import termios
import time


ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("terminal_smoke", ROOT / "Scripts/ci/terminal-smoke.py")
screen_reader = importlib.util.module_from_spec(spec)
spec.loader.exec_module(screen_reader)


def terminal_events(captured):
    """Omit only the known reader notice before the first ANSI control.

    Keep all terminal setup bytes and timestamps. Unknown startup output fails
    rather than being hidden; full logs and full casts retain the entire session.
    """
    prefix = ""
    for index, event in enumerate(captured):
        control = event[2].find("\x1b")
        if control < 0:
            prefix += event[2]
            continue
        prefix += event[2][:control]
        notice = "Terminal reader available: start with --reader or press F12 in the running app."
        assert prefix.strip() in ("", notice), f"Unexpected terminal startup output: {prefix!r}"
        return [[event[0], event[1], event[2][control:]]] + captured[index + 1:]
    raise AssertionError("Terminal capture has no ANSI setup controls")


def capture_environment():
    # PTY recordings use interactive motion even when launched by CI.
    environment = dict(os.environ, TERM="xterm-256color", TERM_PROGRAM="ghostty", COLORTERM="truecolor",
                       SWIFTTUI_COMPANION="off")
    for key in ("NO_COLOR", "CLICOLOR", "CLICOLOR_FORCE", "FORCE_COLOR", "CI",
                "SWIFTTUI_REDUCE_MOTION", "SWIFTTUI_STABLE_OUTPUT", "SWIFTTUI_ACCESSIBLE"):
        environment.pop(key, None)
    return environment


def record_session(command, output, name, width, height, expected, steps, verify_only=False):
    screen_reader.WIDTH, screen_reader.HEIGHT = width, height
    master, slave = pty.openpty()
    original = termios.tcgetattr(slave)
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", height, width, 0, 0))
    began = time.monotonic()
    try:
        process = subprocess.Popen(command, cwd=ROOT, stdin=slave, stdout=slave, stderr=slave, env=capture_environment())
    except BaseException:
        os.close(master)
        os.close(slave)
        raise
    decoder = codecs.getincrementaldecoder("utf-8")()
    raw, events, phases = bytearray(), [], []

    def receive(timeout=0.05):
        if not select.select([master], [], [], timeout)[0]:
            return False
        try:
            data = os.read(master, 65536)
        except OSError as error:
            if error.errno == errno.EIO:
                return False
            raise
        if not data:
            return False
        raw.extend(data)
        assert len(raw) < 2_000_000, "Unexpected unbounded terminal output"
        events.append([round(time.monotonic() - began, 4), "o", decoder.decode(data)])
        return True

    def phase(title, expected, keys=b"", hold=0.5, absent=()):
        if keys:
            os.write(master, keys)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            receive()
            screen = screen_reader.screen(raw)
            if all(text in screen for text in expected) and all(text not in screen for text in absent):
                break
        else:
            raise AssertionError(f"{name}: {title}\n{screen_reader.screen(raw)}")
        until = time.monotonic() + hold
        while time.monotonic() < until:
            receive()
        assert all(text in screen_reader.screen(raw) for text in expected), title
        assert all(text not in screen_reader.screen(raw) for text in absent), title
        phases.append(dict(title=title, elapsed=round(time.monotonic() - began, 4)))

    def write_cast(path, captured):
        header = dict(version=2, width=width, height=height,
                      env=dict(TERM="xterm-256color", COLORTERM="truecolor", SWIFTTUI_COMPANION="off"),
                      title=f"Chio · {name} · synthetic content")
        path.write_text("\n".join(json.dumps(item, ensure_ascii=False) for item in [header] + captured) + "\n")

    try:
        phase("initial", expected, hold=1)
        initial_events = terminal_events(list(events)) + [[round(time.monotonic() - began, 4), "o", ""]]
        (output / f"{name}-initial.txt").write_text(screen_reader.screen(raw))
        for step in steps:
            phase(*step)
        published = terminal_events(list(events)) + [[round(time.monotonic() - began, 4), "o", ""]]
        assert not termios.tcgetattr(slave)[3] & (termios.ECHO | termios.ICANON)
        os.write(master, b"\x11")
        deadline = time.monotonic() + 10
        while process.poll() is None and time.monotonic() < deadline:
            receive()
        process.wait(timeout=1)
        while receive(0):
            pass
        assert process.returncode == 0
        assert termios.tcgetattr(slave) == original, "Terminal settings were not restored"
        assert b"\x1b[?1049l" in raw and b"\x1b[?25h" in raw
        clip_text = "".join(event[2] for event in published)
        for unwanted in ("\x1b[?1049l", "runtime warning", "error:", "/Users/",
                         "Browser accessibility companion", "http://127.0.0.1:", "Terminal reader available:"):
            assert unwanted not in clip_text, f"Unexpected published diagnostic: {unwanted}"
        assert b"error:" not in raw.lower()
        if not verify_only:
            write_cast(output / f"{name}.cast", published)
            write_cast(output / f"{name}-initial.cast", initial_events)
        return dict(name=name, cells=[width, height], phases=phases, exit=process.returncode,
                    termios_restored=True, cursor_restored=True, alternate_screen_restored=True,
                    diagnostics=[line for line in raw.decode("utf-8").splitlines() if "runtime warning" in line.lower()])
    finally:
        try:
            (output / f"{name}-full.log").write_bytes(raw)
            write_cast(output / f"{name}-full.cast", events)
        finally:
            try:
                if process.poll() is None:
                    process.kill()
                    process.wait(timeout=5)
            finally:
                os.close(master)
                os.close(slave)
