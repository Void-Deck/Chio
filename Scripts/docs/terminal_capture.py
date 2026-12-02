"""Shared POSIX terminal capture, cast trimming and child environment policy."""
import codecs
from dataclasses import dataclass
import errno
from enum import Enum
import fcntl
import importlib.util
import json
import os
from pathlib import Path
import pty
import re
import select
import signal
import struct
import subprocess
import termios
import time


ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("terminal_smoke", ROOT / "Scripts/ci/terminal-smoke.py")
screen_reader = importlib.util.module_from_spec(spec)
spec.loader.exec_module(screen_reader)


@dataclass(frozen=True)
class Resize:
    columns: int
    rows: int


class CursorVisibility(Enum):
    HIDDEN = b"\x1b[?25l"
    VISIBLE = b"\x1b[?25h"

    def matches(self, output):
        opposite = CursorVisibility.HIDDEN if self is CursorVisibility.VISIBLE else CursorVisibility.VISIBLE
        return output.rfind(self.value) > output.rfind(opposite.value)


def terminal_events(captured):
    """Omit only the known reader notice before the first ANSI control.

    Keep all terminal setup bytes and timestamps. Unknown startup output fails
    rather than being hidden; full logs and full casts retain the entire session.
    """
    prefix = ""
    for index, event in enumerate(captured):
        if event[1] != "o":
            continue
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


def record_session(command, output, name, width, height, expected, steps, verify_only=False,
                   *, still_phase="initial", quit_key=b"\x11", validation_labels=()):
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
    screen_start = 0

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

    def phase(title, expected, action=b"", hold=0.5, absent=(), timeout=5):
        nonlocal screen_start
        started = round(time.monotonic() - began, 4)
        if isinstance(action, Resize):
            screen_start = len(raw)
            screen_reader.WIDTH, screen_reader.HEIGHT = action.columns, action.rows
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", action.rows, action.columns, 0, 0))
            events.append([started, "r", f"{action.columns}x{action.rows}"])
            # The child has a PTY slave but no controlling terminal.
            process.send_signal(signal.SIGWINCH)
        elif action:
            os.write(master, action)
        def matches(check):
            if isinstance(check, CursorVisibility):
                return check.matches(raw)
            return check in screen

        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            receive()
            screen = screen_reader.screen(raw[screen_start:])
            if all(matches(check) for check in expected) and all(text not in screen for text in absent):
                break
        else:
            raise AssertionError(f"{name}: {title}\n{screen}")
        until = time.monotonic() + hold
        while time.monotonic() < until:
            receive()
        screen = screen_reader.screen(raw[screen_start:])
        assert all(matches(check) for check in expected), f"{name}: unstable {title}\n{screen}"
        assert all(text not in screen for text in absent), f"{name}: unstable {title}\n{screen}"
        phases.append(dict(title=title, started=started, elapsed=round(time.monotonic() - began, 4),
                           cells=[screen_reader.WIDTH, screen_reader.HEIGHT]))

    def write_cast(path, captured):
        header = dict(version=2, width=width, height=height,
                      env=dict(TERM="xterm-256color", COLORTERM="truecolor", SWIFTTUI_COMPANION="off"),
                      title=f"Chio · {name} · synthetic content")
        path.write_text("\n".join(json.dumps(item, ensure_ascii=False) for item in [header] + captured) + "\n")

    try:
        phase("initial", expected, hold=1)
        startup_end = len(raw)
        still_events, still_screen = None, None
        if still_phase == "initial":
            still_events = terminal_events(list(events))
            still_screen = screen_reader.screen(raw)
        for step in steps:
            phase(*step)
            if step[0] == still_phase:
                still_events = terminal_events(list(events))
                still_screen = screen_reader.screen(raw[screen_start:])
        assert still_events is not None, f"{name}: missing preview checkpoint {still_phase}"
        (output / f"{name}-initial.txt").write_text(still_screen)
        published = terminal_events(list(events)) + [[round(time.monotonic() - began, 4), "o", ""]]
        assert not termios.tcgetattr(slave)[3] & (termios.ECHO | termios.ICANON)
        teardown_start = len(raw)
        os.write(master, quit_key)
        deadline = time.monotonic() + 10
        while process.poll() is None and time.monotonic() < deadline:
            receive()
        process.wait(timeout=1)
        while receive(0):
            pass
        # Forms validation labels are exempt only during the scripted interaction.
        interaction = raw[startup_end:teardown_start]
        for label in validation_labels:
            styled_label = rb"\x1b\[[0-9;]+m" + re.escape(label.encode("utf-8")) + rb"\x1b\[0m"
            interaction = re.sub(styled_label, b" ", interaction)
        diagnostic_output = raw[:startup_end] + interaction + raw[teardown_start:]
        assert b"error:" not in diagnostic_output.lower(), "Unexpected CLI error"
        assert process.returncode == 0
        assert termios.tcgetattr(slave) == original, "Terminal settings were not restored"
        # Restoration is the final effective state, not merely an earlier command.
        teardown = raw[teardown_start:]
        assert b"\x1b[?1049l" in teardown, "Alternate screen was not exited during teardown"
        assert raw.rfind(b"\x1b[?25h") > raw.rfind(b"\x1b[?25l"), "Cursor is not visible after teardown"
        clip_text = "".join(event[2] for event in published if event[1] == "o")
        for unwanted in ("\x1b[?1049l", "runtime warning", "/Users/",
                         "Browser accessibility companion", "http://127.0.0.1:", "Terminal reader available:"):
            assert unwanted not in clip_text, f"Unexpected published diagnostic: {unwanted}"
        if not verify_only:
            write_cast(output / f"{name}.cast", published)
            write_cast(output / f"{name}-initial.cast",
                       still_events + [[still_events[-1][0] + 0.1, "o", ""]])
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
