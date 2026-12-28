#!/usr/bin/env python3
"""Exercise map-probe failure diagnostics with a deterministic stand-in executable."""

import json
import os
from pathlib import Path
import re
import shlex
import signal
import subprocess
import sys
import tempfile
import time
import unittest


SCRIPTS = Path(__file__).resolve().parents[1]
MAP_PROBES = SCRIPTS / "ci" / "verify-map-probes.py"
PACK_PROBE = SCRIPTS / "maps" / "pack-probe.py"
CONSOLE_LIMIT = 64 * 1024
STDOUT_MARKER = b"synthetic-private-stdout"
STDERR_MARKER = b"synthetic-private-stderr"
WORKFLOW_COMMAND = b"::error::"

STAND_IN = r'''
import os
from pathlib import Path
import signal
import sys
import time


def write_markers():
    os.write(1, b"\xff\n::error::synthetic-private-stdout\n")
    os.write(2, b"\xfe\n::error::synthetic-private-stderr\n")


def write_oversized_output():
    write_markers()
    # Each stream stays below 8 MiB, but together they cross that limit.
    chunk = b"p" * (64 * 1024)
    for _ in range(80):
        os.write(1, chunk)
    for _ in range(64):
        os.write(2, chunk)


if SCENARIO == "small-failure":
    write_markers()
    sys.exit(23)

operation, pack_path = sys.argv[1:3]
if operation == "--write-tile-pack":
    if SCENARIO == "prepare-signal":
        write_markers()
        os.kill(os.getpid(), signal.SIGKILL)
    if SCENARIO == "prepare-overflow":
        Path(__file__).with_suffix(".pid").write_text(str(os.getpid()))
        write_oversized_output()
        # Stay alive so the harness can distinguish an early stop from a timeout.
        time.sleep(18)
        sys.exit(23)
    Path(pack_path).write_bytes(b"stand-in pack")
    print("Prepared offline world tile pack")
    sys.exit(0)

if operation == "--tile-pack":
    if SCENARIO == "invalid-overflow":
        write_oversized_output()
        sys.exit(23)
    if SCENARIO == "invalid-timeout":
        write_markers()
        time.sleep(7)
        sys.exit(23)

sys.exit(2)
'''

PROBE_SHIM = r'''
import os
from pathlib import Path
import sys
import time


arguments = sys.argv[1:]
script_arguments = arguments[1:] if arguments[:1] == ["-B"] else arguments
if script_arguments:
    script, *options = script_arguments
    name = Path(script).name
    if name == f"{SELECTED_PROBE}-probe.py":
        os.execv(PYTHON, [PYTHON, "-B", str(Path(MAPS) / name), *options])
    if name == "online-fixture-server.py":
        if "--verify" in options:
            sys.exit(0)
        Path(options[options.index("--config-file") + 1]).write_text("{}\n", encoding="utf-8")
        ready_file = Path(options[options.index("--ready-file") + 1])
        ready_file.write_text("ready\n", encoding="utf-8")
        deadline = time.monotonic() + 22
        while time.monotonic() < deadline and ready_file.exists():
            time.sleep(0.1)
        sys.exit(0)
    if name in ("terminal-probe.py", "cache-probe.py", "pack-probe.py"):
        sys.exit(0)

# This includes invocations of the stand-in through its env-based shebang.
os.execv(PYTHON, [PYTHON, *arguments])
'''


class PackCaptureTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="pack-capture-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.output = self.root / "probe-output"
        self.stand_in = self.root / "stand-in.py"

    def write_stand_in(self, scenario):
        if scenario == "launch-failure":
            source = "stand-in without an executable format\n"
        else:
            source = "#!/usr/bin/env python3\n" + f"SCENARIO = {scenario!r}\n" + STAND_IN
        self.stand_in.write_text(source, encoding="utf-8")
        self.stand_in.chmod(0o700)

    def capture(self, command, *, cwd=None, env=None):
        with tempfile.TemporaryFile() as stdout, tempfile.TemporaryFile() as stderr:
            start = time.monotonic()
            with subprocess.Popen(
                command, cwd=cwd, env=env, stdout=stdout, stderr=stderr,
                start_new_session=True,
            ) as probe:
                try:
                    status = probe.wait(timeout=20)
                except subprocess.TimeoutExpired:
                    self.signal_process_group(probe.pid, signal.SIGTERM)
                    try:
                        probe.wait(timeout=1)
                    except subprocess.TimeoutExpired:
                        pass
                    raise AssertionError("probe command exceeded the test deadline") from None
                finally:
                    if probe.returncode is None:
                        self.signal_process_group(probe.pid, signal.SIGKILL)
            elapsed = time.monotonic() - start
            stdout.seek(0)
            stderr.seek(0)
            output = stdout.read(CONSOLE_LIMIT + 1)
            diagnostic = stderr.read(CONSOLE_LIMIT + 1)
        self.assertLessEqual(len(output) + len(diagnostic), CONSOLE_LIMIT, "console output was oversized")
        self.assert_safe(output + diagnostic)
        return status, output, diagnostic, elapsed

    def run_probe(self, scenario):
        self.write_stand_in(scenario)
        status, stdout, stderr, elapsed = self.capture(
            [sys.executable, str(PACK_PROBE), str(self.stand_in), "--output-dir", str(self.output)],
        )
        self.assertNotEqual(status, 0, "pack probe must fail")

        try:
            with (self.output / "pack-probe.json").open("rb") as report_file:
                report_bytes = report_file.read(CONSOLE_LIMIT + 1)
            self.assertLessEqual(len(report_bytes), CONSOLE_LIMIT, "failure report was oversized")
            report = json.loads(report_bytes)
        except (OSError, ValueError):
            raise AssertionError("pack probe must write a readable failure report") from None
        self.assertTrue(isinstance(report, dict), "failure report must be an object")
        self.assertTrue(report.get("status") == "failed", "failure report must have failed status")
        failure = report.get("failure")
        self.assertTrue(isinstance(failure, str) and failure.strip(), "failure cause is missing")
        self.assert_safe(failure.encode("utf-8", errors="replace"))
        return (stdout + stderr).lower(), failure.lower(), elapsed

    def coordinator_environment(self, directory, phase):
        shim_source = directory / "probe-shim.py"
        shim_source.write_text(
            f"SELECTED_PROBE = {phase!r}\n"
            f"PYTHON = {sys.executable!r}\n"
            f"MAPS = {str(SCRIPTS / 'maps')!r}\n"
            + PROBE_SHIM,
            encoding="utf-8",
        )
        python = directory / "python3"
        python.write_text(
            f'#!/bin/sh\nexec {shlex.quote(sys.executable)} -B {shlex.quote(str(shim_source))} "$@"\n',
            encoding="utf-8",
        )
        python.chmod(0o700)
        env = os.environ.copy()
        env["PATH"] = str(directory) + os.pathsep + env.get("PATH", os.defpath)
        return env

    @staticmethod
    def signal_process_group(pid, signum):
        try:
            os.killpg(pid, signum)
        except ProcessLookupError:
            pass

    def assert_safe(self, output):
        for marker in (STDOUT_MARKER, STDERR_MARKER, WORKFLOW_COMMAND, b"\xff", b"\xfe"):
            self.assertTrue(marker not in output, "diagnostic exposed untrusted child output")

    def test_small_preparation_failure_preserves_private_log(self):
        console, failure, _ = self.run_probe("small-failure")
        for diagnostic in (console.decode("ascii", errors="replace"), failure):
            self.assertTrue(re.search(r"\b23\b", diagnostic), "diagnostic omitted the child exit status")

        with (self.output / "prepare.log").open("rb") as log:
            private_output = log.read(CONSOLE_LIMIT + 1)
        self.assertLessEqual(len(private_output), CONSOLE_LIMIT, "small preparation log grew unexpectedly")
        stdout_position = private_output.find(STDOUT_MARKER)
        stderr_position = private_output.find(STDERR_MARKER)
        self.assertGreaterEqual(stdout_position, 0, "private log omitted preparation stdout")
        self.assertGreater(stderr_position, stdout_position, "private log omitted or reordered stderr")

    def test_preparation_overflow_stops_and_reaps_child(self):
        console, failure, elapsed = self.run_probe("prepare-overflow")
        self.assertTrue(b"output limit" in console, "console omitted the preparation output limit")
        self.assertTrue("output limit" in failure, "report omitted the preparation output limit")
        self.assertLess(elapsed, 12, "pack probe waited for the preparation deadline on overflow")
        child_pid = int(self.stand_in.with_suffix(".pid").read_text(encoding="ascii"))
        with self.assertRaises(ProcessLookupError, msg="overflowing preparation child still exists"):
            os.kill(child_pid, 0)

    def test_overflow_during_invalid_pack_rejection_fails_probe(self):
        console, failure, _ = self.run_probe("invalid-overflow")
        self.assertTrue(b"output limit" in console, "console omitted the invalid pack output limit")
        self.assertTrue("output limit" in failure, "report omitted the invalid pack output limit")

    def test_coordinator_reports_specific_probe_failures(self):
        cases = (
            ("cache", "small-failure", (b"child-exit=23", b"cause=child-exited")),
            ("pack", "small-failure", (b"child-exit=23", b"cause=child-exited")),
            ("pack", "prepare-overflow", (b"cause=output-limit",)),
            ("pack", "prepare-signal", (b"child-signal=9", b"cause=child-exited")),
            ("pack", "launch-failure", (b"child-launch=failed", b"cause=launch-failed")),
            ("pack", "invalid-timeout", (b"child-timeout=5s", b"cause=child-timeout")),
        )
        for phase, scenario, outcome in cases:
            with self.subTest(phase=phase, scenario=scenario):
                self.write_stand_in(scenario)
                with tempfile.TemporaryDirectory(dir=self.root) as temporary:
                    directory = Path(temporary)
                    status, _, stderr, _ = self.capture(
                        [sys.executable, "-B", str(MAP_PROBES), str(self.stand_in)],
                        cwd=directory,
                        env=self.coordinator_environment(directory, phase),
                    )
                self.assertEqual(status, 1, "map probe coordinator must fail")
                expected = (f"phase={phase}".encode(), b"exit=1", *outcome)
                self.assertTrue(
                    any(all(field in line.split() for field in expected) for line in stderr.splitlines()),
                    "coordinator stderr omitted the phase, exit status or cause",
                )


if __name__ == "__main__":
    unittest.main()
