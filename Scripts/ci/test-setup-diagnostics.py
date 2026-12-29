#!/usr/bin/env python3
"""Exercise CI setup diagnostics through the cache and package installer CLIs."""

import fcntl
import json
import os
from pathlib import Path
import platform
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest


SCRIPTS = Path(__file__).resolve().parent
HOSTILE = b"fixture-sensitive-value\n::error::fixture workflow command\r\n\xff"
HOSTILE_PATH = "fixture-sensitive-path\n::warning::fixture workflow path"

COMPILER_PROBE = r'''
import fcntl
import json
import os
from pathlib import Path
import signal
import sys
import time

tool = Path(sys.argv[0]).stem
args = sys.argv[1:]
fault = os.environ.get("FIXTURE_COMPILER_FAULT")
if tool == "swift" and args == ["--version"]:
    if fault in ("descendant-with-stdout", "descendant-without-stdout"):
        ready_read, ready_write = os.pipe()
        if os.fork() == 0:
            os.close(ready_read)
            with open(os.devnull, "wb") as null:
                os.dup2(null.fileno(), 2)
                if fault == "descendant-without-stdout":
                    os.dup2(null.fileno(), 1)
            stop = Path(os.environ["FIXTURE_STOP_PROBE"])
            with open(os.environ["FIXTURE_DESCENDANT_LOCK"], "wb") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                os.write(ready_write, b"1")
                os.close(ready_write)
                deadline = time.monotonic() + 12
                while time.monotonic() < deadline and not stop.exists():
                    time.sleep(0.02)
            os._exit(0)
        os.close(ready_write)
        ready = os.read(ready_read, 1)
        os.close(ready_read)
        if ready != b"1":
            sys.exit(99)
        os.write(2, HOSTILE)
        sys.exit(23)
    if fault == "live":
        marker = Path(os.environ["FIXTURE_PROBE_PID"])
        stop = Path(os.environ["FIXTURE_STOP_PROBE"])
        temporary_marker = marker.with_suffix(".tmp")
        os.write(2, HOSTILE)
        temporary_marker.write_text(str(os.getpid()), encoding="ascii")
        temporary_marker.replace(marker)
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline and not stop.exists():
            time.sleep(0.02)
        sys.exit(99)
    if fault in ("exit", "signal"):
        os.write(1, HOSTILE)
        os.write(2, HOSTILE)
        if fault == "signal":
            os.kill(os.getpid(), signal.SIGTERM)
        sys.exit(23)
    if fault == "overflow":
        os.write(1, b"fixture-sensitive-value\n::error::fixture workflow command\n")
        for _ in range(129):
            sys.stdout.buffer.write(b"z" * 65536)
        sys.exit(0)
    print("Swift version 6.4 (fixture)")
elif tool == "swift" and args == ["-print-target-info"]:
    if fault == "malformed":
        os.write(1, HOSTILE)
        os.write(2, HOSTILE)
    else:
        print(json.dumps({"target": {"triple": os.environ["FIXTURE_TARGET"]}}))
elif tool == "xcrun" and args in (["--find", "swift-frontend"], ["--find", "clang"]):
    print(Path(sys.argv[0]).parent / args[1])
elif tool == "xcrun" and args == ["--sdk", "macosx", "--show-sdk-path"]:
    print(os.environ["FIXTURE_SDK"])
elif tool == "xcrun" and args == ["--sdk", "macosx", "--show-sdk-build-version"]:
    print("25A100")
elif tool == "xcodebuild" and args == ["-version"]:
    print("Xcode 26.0\nBuild version 17A100")
elif tool == "dpkg-query" and "-W" in args:
    print("fixture-package\t1.0")
elif tool in ("swift-frontend", "clang") and args == ["--version"]:
    print(f"{tool} version 6.4 (fixture)")
else:
    sys.exit(99)
'''

APT_GET = r'''
import fcntl
import json
import os
from pathlib import Path
import signal
import sys
import time

args = sys.argv[1:]
with open(os.environ["FIXTURE_APT_CALLS"], "a", encoding="utf-8") as calls:
    calls.write(json.dumps(args) + "\n")
os.write(1, HOSTILE)
os.write(2, HOSTILE)

if "update" in args:
    if os.environ.get("FIXTURE_APT_FAULT") == "live":
        marker = Path(os.environ["FIXTURE_PROBE_READY"])
        stop = Path(os.environ["FIXTURE_STOP_PROBE"])
        deadline = time.monotonic() + 12

        def wait_for_fixture_cleanup():
            while time.monotonic() < deadline and not stop.exists():
                time.sleep(0.02)

        with open(os.environ["FIXTURE_PACKAGE_LOCK"], "wb") as package_lock:
            fcntl.flock(package_lock, fcntl.LOCK_EX)
            if os.fork() == 0:
                package_lock.close()
                signal.signal(signal.SIGTERM, signal.SIG_IGN)
                with open(os.environ["FIXTURE_PACKAGE_DESCENDANT_LOCK"], "wb") as lock:
                    fcntl.flock(lock, fcntl.LOCK_EX)
                    marker.touch()
                    wait_for_fixture_cleanup()
                os._exit(0)
            wait_for_fixture_cleanup()
        sys.exit(99)
    strict = (
        "APT::Update::Error-Mode=any" in args
        or "-oAPT::Update::Error-Mode=any" in args
        or "--error-on=any" in args
    )
    if os.environ.get("FIXTURE_APT_FAULT") == "partial-update" and strict:
        sys.exit(100)
elif "install" in args:
    if os.environ.get("FIXTURE_APT_FAULT") == "install":
        sys.exit(42)
else:
    sys.exit(99)
'''

GNU_TIMEOUT = r'''
import os
import re
import sys

args = iter(sys.argv[1:])
for arg in args:
    if arg in ("-k", "-s", "--kill-after", "--signal"):
        next(args)
    elif arg == "--":
        arg = next(args)
        break
    elif not arg.startswith("-"):
        break
command, *arguments = args
if os.environ.get("FIXTURE_APT_FAULT") == "timeout" and "update" in arguments:
    if re.fullmatch(r"[1-9][0-9]*[smhd]?", arg):
        sys.exit(124)
    sys.exit(99)
os.execvp(command, [command, *arguments])
'''


class SetupDiagnosticsTestCase(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.tools = self.root / "tools"
        self.tools.mkdir()
        self.environment = {
            "PATH": os.pathsep.join([str(self.tools), os.defpath]),
            "LC_ALL": "C",
            "TZ": "UTC",
            "GIT_CONFIG_GLOBAL": os.devnull,
            "GIT_CONFIG_SYSTEM": os.devnull,
        }

    def write_tool(self, name, program):
        script = self.tools / (name + ".py")
        script.write_text(f"HOSTILE = {HOSTILE!r}\n" + program, encoding="utf-8")
        tool = self.tools / name
        python = shlex.quote(sys.executable)
        tool.write_text(
            f'#!/bin/sh\nexec {python} -B {shlex.quote(str(script))} "$@"\n',
            encoding="utf-8",
        )
        tool.chmod(0o755)

    def run_command(self, *command, cwd, timeout=15):
        return subprocess.run(
            command,
            cwd=cwd,
            env=self.environment,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout,
            check=False,
        )

    def assert_safe_diagnostic(self, output, *required):
        self.assertLessEqual(len(output), 512, "setup diagnostic exceeds its byte budget")
        self.assertEqual(len(output.splitlines()), 1, "expected one diagnostic line")
        line = output.removesuffix(b"\n")
        self.assertTrue(line and all(32 <= byte < 127 for byte in line),
                        "setup diagnostic contains control or non-ASCII bytes")
        for marker in (b"fixture-sensitive", b"fixture workflow", os.fsencode(self.root)):
            self.assertTrue(marker not in line, "setup diagnostic contains untrusted data")
        for field in required:
            self.assertTrue(field in line, f"setup diagnostic is missing {field!r}")
        return line

    def assert_lock_released(self, path, message):
        deadline = time.monotonic() + 2
        with path.open("rb") as lock:
            while True:
                try:
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    return
                except BlockingIOError:
                    if time.monotonic() >= deadline:
                        self.fail(message)
                    time.sleep(0.02)


class CacheSetupTests(SetupDiagnosticsTestCase):
    def setUp(self):
        super().setUp()
        self.checkout = self.root / HOSTILE_PATH
        scripts = self.checkout / "Scripts" / "ci"
        scripts.mkdir(parents=True)
        for name, content in {
            ".gitignore": "/.build/\n",
            "Package.swift": "// swift-tools-version: 6.0\n",
            "Package.resolved": '{"pins":[],"version":3}\n',
        }.items():
            (self.checkout / name).write_text(content, encoding="utf-8")
        gate = scripts / "verify.sh"
        self.gate_receipt = self.root / "gate-ran"
        gate.write_text('#!/bin/sh\necho ran > "$FIXTURE_GATE_RECEIPT"\n', encoding="utf-8")
        gate.chmod(0o755)
        self.identity = self.root / (HOSTILE_PATH + "-identity.json")
        for args in (("init", "-q"), ("add", ".")):
            result = self.run_command("git", *args, cwd=self.checkout)
            self.assertEqual(result.returncode, 0, "temporary Git fixture setup failed")
        for tool in ("swift", "swift-frontend", "clang", "dpkg-query", "xcrun", "xcodebuild"):
            self.write_tool(tool, COMPILER_PROBE)
        sdk = self.root / "fixture-sdk"
        sdk.mkdir()
        (sdk / "SDKSettings.json").write_text(
            '{"CanonicalName":"macosx26.0","Version":"26.0"}\n', encoding="utf-8"
        )
        is_darwin = sys.platform == "darwin"
        architecture = platform.machine()
        self.environment.update(
            FIXTURE_GATE_RECEIPT=str(self.gate_receipt),
            FIXTURE_SDK=str(sdk),
            FIXTURE_TARGET=(
                f"{architecture}-apple-macosx26.0" if is_darwin
                else f"{architecture}-unknown-linux-gnu"
            ),
        )
        self.cache_arguments = ("--repository", "Void-Deck/Chio")
        if not is_darwin:
            self.cache_arguments += (
                "--image", "docker.io/library/swift:6.4.0-noble@sha256:" + "a" * 64,
            )

    def cache_command(self, operation, *arguments):
        return (
            sys.executable, "-B", str(SCRIPTS / "swift-build-cache.py"), operation,
            "--identity", str(self.identity), *self.cache_arguments, *arguments,
        )

    def cache(self, operation, *arguments):
        return self.run_command(*self.cache_command(operation, *arguments), cwd=self.checkout)

    def assert_setup_failure(self, result, operation, *required):
        self.assertEqual(result.returncode, 2)
        self.assertTrue(not result.stdout, "failed cache setup wrote to the key channel")
        diagnostic = self.assert_safe_diagnostic(
            result.stderr, b"operation=" + operation, b"phase=", b"cause=", b"next=",
            *required,
        )
        for field in (b"phase", b"cause", b"next"):
            self.assertTrue(
                re.search(rb"(?:^| )" + field + rb"=[^ ]", diagnostic) is not None,
                f"setup diagnostic has no value for {field!r}",
            )
        self.assertFalse(self.gate_receipt.exists(), "setup failure started the gate")
        return diagnostic

    def prepare_identity(self):
        result = self.cache("prepare")
        self.assertEqual(result.returncode, 0, "valid compiler probes failed")
        self.assertTrue(not result.stderr, "successful prepare produced a diagnostic")
        self.assertTrue(
            re.fullmatch(rb"key=chio-swift-v1-[0-9a-f]{64}\n", result.stdout) is not None,
            "prepare did not emit exactly one cache key",
        )
        self.assertTrue(self.identity.is_file(), "prepare did not store its identity")

    def test_prepare_keeps_key_protocol(self):
        self.prepare_identity()

    def test_compiler_exit_and_signal_report_actual_status(self):
        cases = (("exit", b"exit=23"), ("signal", f"signal={signal.SIGTERM.value}".encode()))
        for fault, observation in cases:
            with self.subTest(fault=fault):
                self.environment["FIXTURE_COMPILER_FAULT"] = fault
                self.assert_setup_failure(
                    self.cache("prepare"), b"prepare", b"phase=swift-version", observation
                )
                self.assertFalse(self.identity.exists(), "failed prepare stored an identity")

    def test_failed_probe_cleans_up_descendant_with_or_without_stdout(self):
        for fault in ("descendant-with-stdout", "descendant-without-stdout"):
            with self.subTest(fault=fault):
                lock_path = self.root / (fault + ".lock")
                stop_probe = self.root / (fault + ".stop")
                self.environment.update(
                    FIXTURE_COMPILER_FAULT=fault,
                    FIXTURE_DESCENDANT_LOCK=str(lock_path),
                    FIXTURE_STOP_PROBE=str(stop_probe),
                )

                try:
                    try:
                        result = self.run_command(
                            *self.cache_command("prepare"), cwd=self.checkout, timeout=6
                        )
                    except subprocess.TimeoutExpired:
                        self.fail("failed probe did not report its exit promptly")
                    self.assert_setup_failure(
                        result, b"prepare", b"phase=swift-version", b"exit=23"
                    )
                    self.assert_lock_released(
                        lock_path, "failed probe left a running descendant"
                    )
                finally:
                    stop_probe.touch()

    def test_cancelling_live_probe_reports_signal_and_reaps_child(self):
        probe_pid_path = self.root / "probe-pid"
        stop_probe = self.root / "stop-probe"
        self.environment.update(
            FIXTURE_COMPILER_FAULT="live",
            FIXTURE_PROBE_PID=str(probe_pid_path),
            FIXTURE_STOP_PROBE=str(stop_probe),
        )

        with subprocess.Popen(
            self.cache_command("prepare"),
            cwd=self.checkout,
            env=self.environment,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        ) as process:
            try:
                deadline = time.monotonic() + 3
                while not probe_pid_path.exists():
                    if process.poll() is not None or time.monotonic() >= deadline:
                        self.fail("Swift version probe did not reach its waiting point")
                    time.sleep(0.02)
                probe_pid = int(probe_pid_path.read_text(encoding="ascii"))

                process.send_signal(signal.SIGTERM)
                stdout, stderr = process.communicate(timeout=3)

                self.assertEqual(process.returncode, 143)
                self.assertTrue(not stdout, "cancelled cache setup wrote to the key channel")
                self.assert_safe_diagnostic(
                    stderr, b"operation=prepare", b"phase=swift-version", b"signal=15",
                    b"cause=cancelled", b"next=",
                )
                with self.assertRaises(ProcessLookupError, msg="live probe was not reaped"):
                    os.kill(probe_pid, 0)
                self.assertFalse(self.identity.exists(), "cancelled prepare stored an identity")
            finally:
                stop_probe.touch()
                if process.poll() is None:
                    process.kill()
                    process.wait(timeout=3)

    def test_malformed_success_and_oversized_output_fail_safely(self):
        cases = (("malformed", ()), ("overflow", (b"cause=output-limit",)))
        for fault, required in cases:
            with self.subTest(fault=fault):
                self.environment["FIXTURE_COMPILER_FAULT"] = fault
                self.assert_setup_failure(self.cache("prepare"), b"prepare", *required)
                self.assertFalse(self.identity.exists(), "failed prepare stored an identity")

    def test_swift_launch_failure_is_reported(self):
        # The tool is executable but its file has no supported executable format.
        (self.tools / "swift").write_bytes(b"invalid executable image\n")
        self.assert_setup_failure(
            self.cache("prepare"), b"prepare", b"phase=swift-version", b"launch=failed"
        )

    def test_missing_identity_path_never_reaches_stderr(self):
        self.assert_setup_failure(self.cache("restore", "--hit", "true"), b"restore")

    def test_verify_rejects_malformed_identity_before_the_gate(self):
        self.identity.write_bytes(HOSTILE)
        self.assert_setup_failure(self.cache("verify", "--hit", "true"), b"verify")

    def test_cache_miss_explains_cold_build_and_discards_only_owned_cache(self):
        self.prepare_identity()
        cache = self.checkout / ".build" / "ci-cache"
        cache.mkdir(parents=True)
        (cache / "stale").write_bytes(b"stale")
        for name in ("ci-results", "swift-rules"):
            evidence = cache.parent / name
            evidence.mkdir()
            (evidence / "kept").write_bytes(b"retain these results")

        result = self.cache("restore", "--hit", "false")

        self.assertEqual(result.returncode, 0)
        self.assertTrue(not result.stdout, "cold build wrote to the key channel")
        diagnostic = self.assert_safe_diagnostic(result.stderr)
        self.assertTrue(b"cold" in diagnostic.lower(), "cache miss gave no cold-build reason")
        self.assertFalse(cache.exists(), "cache miss retained the old payload")
        for name in ("ci-results", "swift-rules"):
            self.assertEqual((cache.parent / name / "kept").read_bytes(), b"retain these results")


class PackageSetupTests(SetupDiagnosticsTestCase):
    def setUp(self):
        super().setUp()
        self.calls = self.root / "apt-calls.jsonl"
        self.environment["FIXTURE_APT_CALLS"] = str(self.calls)
        self.write_tool("apt-get", APT_GET)
        self.write_tool("timeout", GNU_TIMEOUT)

    def install_command(self):
        return ("/bin/bash", str(SCRIPTS / "install-prerequisites.sh"), "python3", "libc6")

    def install(self):
        return self.run_command(*self.install_command(), cwd=self.root)

    def apt_calls(self):
        self.assertTrue(self.calls.is_file(), "installer did not invoke the package tool")
        return [json.loads(line) for line in self.calls.read_text(encoding="utf-8").splitlines()]

    def test_partial_refresh_stops_before_install(self):
        self.environment["FIXTURE_APT_FAULT"] = "partial-update"

        result = self.install()

        self.assertEqual(result.returncode, 100)
        self.assertTrue(not result.stdout, "package index failure produced stdout")
        self.assert_safe_diagnostic(
            result.stderr, b"operation=package-index", b"exit=100", b"next="
        )
        calls = self.apt_calls()
        self.assertEqual(len(calls), 1, "install ran after a partial index refresh")
        self.assertTrue("update" in calls[0], "first package operation was not an index refresh")

    def test_install_failure_is_reported_after_refresh(self):
        self.environment["FIXTURE_APT_FAULT"] = "install"

        result = self.install()

        self.assertEqual(result.returncode, 42)
        self.assertTrue(not result.stdout, "package install failure produced stdout")
        self.assert_safe_diagnostic(
            result.stderr, b"operation=package-install", b"exit=42", b"next="
        )
        self.assertEqual(len(self.apt_calls()), 2)

    def test_index_deadline_stops_before_install(self):
        self.environment["FIXTURE_APT_FAULT"] = "timeout"

        result = self.install()

        self.assertEqual(result.returncode, 124)
        self.assertTrue(not result.stdout, "package index timeout produced stdout")
        diagnostic = self.assert_safe_diagnostic(
            result.stderr, b"operation=package-index", b"exit=124", b"next="
        )
        self.assertTrue(
            b"timeout" in diagnostic or b"deadline" in diagnostic,
            "package index status did not identify the deadline",
        )
        self.assertFalse(self.calls.exists(), "package tool ran after the index deadline")

    def test_cancelled_index_stops_package_child_under_gnu_timeout(self):
        if sys.platform != "linux":
            self.skipTest("requires Linux GNU timeout")
        system_timeout = shutil.which("timeout", path=os.defpath)
        self.assertIsNotNone(system_timeout, "system GNU timeout is required")
        version = self.run_command(system_timeout, "--version", cwd=self.root, timeout=3)
        self.assertTrue(
            version.returncode == 0 and b"GNU coreutils" in version.stdout,
            "system timeout is not GNU coreutils",
        )
        tool = self.tools / "timeout"
        tool.unlink()
        tool.symlink_to(system_timeout)

        ready = self.root / "package-ready"
        lock_path = self.root / "package.lock"
        descendant_lock = self.root / "package-descendant.lock"
        stop_probe = self.root / "stop-package"
        self.environment.update(
            FIXTURE_APT_FAULT="live",
            FIXTURE_PROBE_READY=str(ready),
            FIXTURE_PACKAGE_LOCK=str(lock_path),
            FIXTURE_PACKAGE_DESCENDANT_LOCK=str(descendant_lock),
            FIXTURE_STOP_PROBE=str(stop_probe),
        )

        with subprocess.Popen(
            self.install_command(),
            cwd=self.root,
            env=self.environment,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        ) as installer:
            try:
                deadline = time.monotonic() + 3
                while not ready.exists():
                    if installer.poll() is not None or time.monotonic() >= deadline:
                        self.fail("package index did not reach its waiting point")
                    time.sleep(0.02)

                installer.send_signal(signal.SIGTERM)
                try:
                    stdout, stderr = installer.communicate(timeout=5)
                except subprocess.TimeoutExpired:
                    self.fail("package installer did not cancel promptly")

                self.assertEqual(installer.returncode, 143)
                self.assertTrue(not stdout, "cancelled package setup produced stdout")
                self.assert_safe_diagnostic(
                    stderr, b"operation=package-index", b"signal=15", b"cause=cancelled", b"next="
                )
                calls = self.apt_calls()
                self.assertEqual(len(calls), 1, "package installation ran after cancellation")
                self.assertTrue("update" in calls[0], "cancelled operation was not index refresh")
                self.assert_lock_released(
                    lock_path, "cancelled installer left a running package process"
                )
                self.assert_lock_released(
                    descendant_lock, "cancelled installer left a running package descendant"
                )
            finally:
                stop_probe.touch()
                if installer.poll() is None:
                    installer.kill()
                    installer.wait(timeout=3)

    def test_success_preserves_package_arguments_and_stays_quiet(self):
        result = self.install()

        self.assertEqual(result.returncode, 0)
        self.assertTrue(not (result.stdout or result.stderr), "successful setup produced output")
        calls = self.apt_calls()
        self.assertEqual(len(calls), 2)
        self.assertTrue("update" in calls[0], "index refresh did not run before installation")
        install = calls[1]
        self.assertTrue("-y" in install and "--no-install-recommends" in install,
                        "install did not request unattended minimal installation")
        self.assertEqual(
            [arg for arg in install if arg not in ("-y", "--no-install-recommends")],
            ["install", "python3", "libc6"],
        )


if __name__ == "__main__":
    unittest.main()
