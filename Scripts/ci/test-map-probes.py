#!/usr/bin/env python3
"""Exercise CI map probe routing, process lifetimes and safe diagnostics."""

from dataclasses import dataclass
import fcntl
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest


COORDINATOR = "Scripts/ci/verify-map-probes.py"
TERMINAL_PROBE = "Scripts/maps/terminal-probe.py"
FIXTURE_SERVER = "Scripts/maps/online-fixture-server.py"
BINARY = "bin/chio maps"
MAP_RESULTS = ".build/ci-results/maps"
ONLINE_RESULTS = f"{MAP_RESULTS}/online"
SOURCE = f"{ONLINE_RESULTS}/source.json"
READY = f"{ONLINE_RESULTS}/ready.json"
COMMANDS = {
    "offline": (TERMINAL_PROBE, dict(binary=BINARY, output_dir=MAP_RESULTS)),
    "search": (TERMINAL_PROBE, dict(binary=BINARY, place_search=True, output_dir=f"{MAP_RESULTS}/search")),
    "routing": (TERMINAL_PROBE, dict(binary=BINARY, routing=True, output_dir=f"{MAP_RESULTS}/routing")),
    "fixture-verification": (FIXTURE_SERVER, dict(verify=True)),
    "fixture-startup": (FIXTURE_SERVER, dict(config_file=SOURCE, ready_file=READY)),
    "online": (TERMINAL_PROBE, dict(binary=BINARY, online_source=SOURCE, output_dir=ONLINE_RESULTS)),
    "cache": ("Scripts/maps/cache-probe.py", dict(binary=BINARY, output_dir=f"{MAP_RESULTS}/cache")),
    "pack": ("Scripts/maps/pack-probe.py", dict(binary=BINARY, output_dir=f"{MAP_RESULTS}/pack")),
}

PROBE_DOUBLE = r"""
import argparse
import fcntl
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time


parser = argparse.ArgumentParser()
parser.add_argument("binary", nargs="?")
for option in ("config-file", "ready-file", "online-source", "output-dir"):
    parser.add_argument(f"--{option}")
for option in ("verify", "place-search", "routing"):
    parser.add_argument(f"--{option}", action="store_true")
options = parser.parse_args()
script = Path(sys.argv[0]).stem
if script == "terminal-probe":
    phase = "offline"
    for option, selected in ((options.place_search, "search"),
                             (options.routing, "routing"), (options.online_source, "online")):
        if option:
            phase = selected
elif script == "online-fixture-server":
    phase = "fixture-verification" if options.verify else "fixture-startup"
else:
    phase = {"cache-probe": "cache", "pack-probe": "pack"}[script]

arguments = {}
for name, value in vars(options).items():
    if isinstance(value, str):
        arguments[name] = os.path.relpath(Path(value).resolve())
    elif value:
        arguments[name] = value
with open("probe-commands.jsonl", "a", encoding="utf-8") as log:
    command = os.path.relpath(Path(sys.argv[0]).resolve())
    log.write(json.dumps([command, arguments, sys.dont_write_bytecode]) + "\n")

scenario_path = Path("scenario.json")
scenario = json.loads(scenario_path.read_text())
action = scenario["actions"].get(phase, "")
if phase in scenario["noisy_phases"]:
    for stream in (sys.stdout.buffer, sys.stderr.buffer):
        stream.write(b"\xff\x00\r\n::error::fixture-output\n"
                     b"token=synthetic-map-probe-secret\n" + b"x" * (1024 * 1024))
        stream.flush()

if action.startswith("exit="):
    raise SystemExit(int(action.removeprefix("exit=")))
if action == "malformed-failure-record":
    descriptor = int(os.environ["CHIO_MAP_FAILURE_FD"])
    os.write(descriptor, b"exit=23\n::error::fixture-output token=synthetic-map-probe-secret\xff\x00")
    raise SystemExit(23)
if action == "signal":
    os.kill(os.getpid(), signal.SIGKILL)


def publish_pid(name):
    receipt = Path(f"{name}.tmp")
    receipt.write_text(str(os.getpid()))
    receipt.replace(name)


def wait_for(predicate):
    # Keep test doubles bounded even if the coordinator loses ownership.
    deadline = time.monotonic() + 25
    while scenario_path.is_file() and time.monotonic() < deadline:
        if predicate():
            return True
        time.sleep(0.02)
    return False


def exit_with_peer(child, status):
    lock = Path(f"{child}.exit.lock")
    with lock.open("w") as lease:
        fcntl.flock(lease, fcntl.LOCK_EX)
        Path(f"{child}.exit-ready").touch()
        if wait_for(Path("release-both").is_file):
            os._exit(status)
    raise SystemExit(88)


if phase == "fixture-startup":
    if action == "ignore-term":
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
    publish_pid("fixture.pid")
    config = Path(options.config_file)
    ready = Path(options.ready_file)
    if action != "never-ready":
        config.write_text("{}")
        if action == "empty-before-ready":
            ready.touch()
            time.sleep(0.25)
        ready.write_text("{}")
    if action == "exit-after-ready":
        raise SystemExit(27)
    if action == "exit-together":
        exit_with_peer("fixture", 27)
    if wait_for(lambda: action == "exit-during-online" and Path("online.pid").is_file()):
        raise SystemExit(27)
elif phase == "online":
    config = Path(options.online_source)
    ready = config.with_name("ready.json")
    if not config.is_file() or not ready.is_file() or not ready.stat().st_size:
        raise SystemExit(89)
    if action == "wait":
        publish_pid("online.pid")
        wait_for(lambda: False)
    elif action == "exit-together":
        publish_pid("online.pid")
        exit_with_peer("online", 29)
    else:
        os.kill(int(Path("fixture.pid").read_text()), 0)
elif phase == "cache":
    try:
        os.kill(int(Path("fixture.pid").read_text()), 0)
    except ProcessLookupError:
        pass
    else:
        raise SystemExit(90)
    if action == "exit-with-running-map":
        executable = subprocess.Popen([sys.executable, "-B", options.binary])
        if not wait_for(Path("map.started").is_file) or executable.poll() is not None:
            raise SystemExit(88)
        raise SystemExit(23)
"""

MAP_EXECUTABLE_DOUBLE = r"""
import fcntl
from pathlib import Path
import signal
import time


signal.signal(signal.SIGTERM, signal.SIG_IGN)
with Path("map.lock").open("w") as lease:
    fcntl.flock(lease, fcntl.LOCK_EX)
    Path("map.started").touch()
    deadline = time.monotonic() + 25
    while Path("scenario.json").is_file() and time.monotonic() < deadline:
        time.sleep(0.02)
"""


@dataclass(frozen=True)
class ProbeRun:
    returncode: int
    stderr: bytes
    elapsed: float
    commands: list
    children: dict


def is_process_alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


class MapProbeTests(unittest.TestCase):
    def prepare_checkout(self, root, actions, noisy_phases, can_launch, has_stale_readiness):
        (root / COORDINATOR).parent.mkdir(parents=True)
        shutil.copyfile(Path(__file__).with_name("verify-map-probes.py"), root / COORDINATOR)
        (root / "Scripts/maps").mkdir()
        scripts = {command[0] for command in COMMANDS.values()}
        for script in scripts:
            (root / script).write_text(PROBE_DOUBLE, encoding="utf-8")
        (root / "bin").mkdir()
        binary = root / BINARY
        binary.write_text(MAP_EXECUTABLE_DOUBLE, encoding="utf-8")
        binary.chmod(0o755)
        if can_launch:
            (root / "bin/python3").symlink_to(sys.executable)
        scenario = {"actions": actions, "noisy_phases": noisy_phases}
        (root / "scenario.json").write_text(json.dumps(scenario), encoding="utf-8")
        (root / MAP_RESULTS).mkdir(parents=True)
        (root / MAP_RESULTS / "retained.txt").write_text("previous capture", encoding="utf-8")
        if has_stale_readiness:
            ready = root / READY
            ready.parent.mkdir()
            ready.write_text("{}", encoding="utf-8")
            os.utime(ready, (1_700_000_000, 1_700_000_000))

    def run_probes(self, *, actions=None, noisy_phases=(), can_launch=True,
                   has_stale_readiness=False, before_wait=None):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            self.prepare_checkout(root, actions or {}, noisy_phases, can_launch, has_stale_readiness)
            environment = {"PATH": str(root / "bin"), "LC_ALL": "C"}
            started = time.monotonic()
            with subprocess.Popen(
                [sys.executable, "-B", COORDINATOR, BINARY], cwd=root, env=environment,
                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            ) as process:
                try:
                    if before_wait is not None:
                        before_wait(process, root)
                    stdout, stderr = process.communicate(timeout=14)
                finally:
                    if process.poll() is None:
                        process.kill()
            elapsed = time.monotonic() - started
            self.assertFalse(stdout, "CI map probes wrote to stdout")
            self.assertFalse((root / ONLINE_RESULTS / "server.log").exists(), "fixture output was retained")
            self.assertEqual((root / MAP_RESULTS / "retained.txt").read_text(), "previous capture")
            log = root / "probe-commands.jsonl"
            commands = [json.loads(line) for line in log.read_text().splitlines()] if log.is_file() else []
            children = {}
            for child in ("fixture", "online"):
                receipt = root / f"{child}.pid"
                if receipt.is_file():
                    children[child] = is_process_alive(int(receipt.read_text()))
            self.assertFalse(any(children.values()), "coordinator left a child running")
            if (root / "map.started").is_file():
                self.assert_exit_lock_released(root / "map.lock", time.monotonic() + 1,
                                               "coordinator left the map executable running")
            return ProbeRun(process.returncode, stderr, elapsed, commands, children)

    def assert_exit_lock_released(self, lock, deadline, message):
        # The lock is released at exit even when the OS has yet to reap the process.
        with lock.open("r+") as lease:
            while time.monotonic() < deadline:
                try:
                    fcntl.flock(lease, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError:
                    time.sleep(0.02)
                else:
                    return
        self.fail(message)

    def release_simultaneous_failures(self, process, root):
        children = ("fixture", "online")
        deadline = time.monotonic() + 8
        for child in children:
            while not (root / f"{child}.exit-ready").is_file():
                if process.poll() is not None or time.monotonic() >= deadline:
                    self.fail("both children did not reach the exit barrier")
                time.sleep(0.02)
        try:
            process.send_signal(signal.SIGSTOP)
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline:
                waited, status = os.waitpid(process.pid, os.WNOHANG | os.WUNTRACED)
                if waited:
                    if not os.WIFSTOPPED(status):
                        process.returncode = os.waitstatus_to_exitcode(status)
                        self.fail("coordinator exited before the simultaneous failures")
                    break
                time.sleep(0.02)
            else:
                self.fail("coordinator did not stop at the exit barrier")
            (root / "release-both").touch()
            for child in children:
                self.assert_exit_lock_released(root / f"{child}.exit.lock", deadline,
                                               f"{child} did not exit at the barrier")
            # Exit releases file locks before the kernel publishes the wait status.
            time.sleep(0.05)
        finally:
            process.send_signal(signal.SIGCONT)

    def cancel_online(self, process, root):
        deadline = time.monotonic() + 8
        while not (root / "online.pid").is_file():
            if process.poll() is not None or time.monotonic() >= deadline:
                self.fail("online probe did not start before cancellation")
            time.sleep(0.02)
        process.terminate()

    def assert_commands(self, run, last_phase=None):
        expected = []
        for phase, (script, arguments) in COMMANDS.items():
            if last_phase is None:
                break
            expected.append([script, arguments, True])
            if phase == last_phase:
                break
        self.assertTrue(run.commands == expected, f"unexpected probe routing through {last_phase}")

    def assert_failure(self, run, phase, observation, *, exit_status=None):
        self.assertNotEqual(run.returncode, 0)
        if exit_status is not None:
            self.assertEqual(run.returncode, exit_status)
        stderr = run.stderr
        self.assertLessEqual(len(stderr), 512, "diagnostic exceeded the output bound")
        self.assertEqual(stderr.count(b"\n"), 1, "expected a single diagnostic line")
        self.assertTrue(stderr.endswith(b"\n"), "diagnostic was not terminated")
        self.assertTrue(all(32 <= byte < 127 for byte in stderr[:-1]), "nonprinting diagnostic bytes")
        for marker in (b"synthetic-map-probe-secret", b"::error::", b"fixture-output"):
            self.assertFalse(marker in stderr, "child bytes reached CI diagnostics")
        fields = stderr.split()
        self.assertTrue(f"phase={phase}".encode() in fields, "wrong diagnostic phase")
        self.assertTrue(observation.encode() in fields, "wrong process outcome")
        causes = [field.removeprefix(b"cause=") for field in fields if field.startswith(b"cause=")]
        self.assertEqual(len(causes), 1, "expected one safe cause or unknown")
        self.assertTrue(
            all(cause and cause.replace(b"-", b"").replace(b"_", b"").isalnum() for cause in causes),
            "unsafe diagnostic cause",
        )

    def test_success_waits_for_readiness_and_keeps_child_output_quiet(self):
        run = self.run_probes(
            actions={"fixture-startup": "empty-before-ready"}, noisy_phases=tuple(COMMANDS),
        )
        self.assertEqual(run.returncode, 0)
        self.assertFalse(run.stderr, "success wrote to stderr")
        self.assert_commands(run, "pack")
        self.assertEqual(run.children, {"fixture": False})

    def test_probe_failures_stop_the_sequence_with_the_observed_status(self):
        for phase, status in (("fixture-verification", 19), ("cache", 23), ("pack", 37)):
            with self.subTest(phase=phase):
                run = self.run_probes(
                    actions={phase: f"exit={status}"}, noisy_phases=(phase,),
                )
                self.assert_failure(run, phase, f"exit={status}", exit_status=status)
                self.assert_commands(run, phase)

    def test_failed_probe_stops_the_map_executable_that_ignores_term(self):
        run = self.run_probes(actions={"cache": "exit-with-running-map"})
        self.assert_failure(run, "cache", "exit=23", exit_status=23)
        self.assert_commands(run, "cache")

    def test_malformed_failure_record_preserves_exit_and_reports_unknown_cause(self):
        run = self.run_probes(actions={"cache": "malformed-failure-record"})
        self.assert_failure(run, "cache", "exit=23", exit_status=23)
        self.assertTrue(b"cause=unknown" in run.stderr.split(), "malformed failure metadata was accepted")
        self.assert_commands(run, "cache")

    def test_early_fixture_death_discards_hostile_output_even_on_zero_exit(self):
        for status in (0, 17):
            with self.subTest(exit_status=status):
                run = self.run_probes(
                    actions={"fixture-startup": f"exit={status}"}, noisy_phases=("fixture-startup",),
                )
                self.assert_failure(run, "fixture-startup", f"exit={status}", exit_status=status or None)
                self.assert_commands(run, "fixture-startup")

    def test_readiness_does_not_hide_fixture_death(self):
        for fixture_action in ("exit-after-ready", "exit-during-online"):
            with self.subTest(fixture_action=fixture_action):
                run = self.run_probes(
                    actions={"fixture-startup": fixture_action, "online": "wait"},
                    noisy_phases=("fixture-startup",),
                )
                if fixture_action == "exit-during-online":
                    phase = "online"
                    last_command = "online"
                    self.assertEqual(run.children, {"fixture": False, "online": False})
                else:
                    # The server can exit just before or just after the online launch.
                    phase = "online" if b"phase=online" in run.stderr.split() else "fixture-startup"
                    online_started = len(run.commands) > 5
                    last_command = "online" if online_started else "fixture-startup"
                    if online_started:
                        self.assertEqual(phase, "online")
                self.assert_failure(run, phase, "exit=27", exit_status=27)
                self.assert_commands(run, last_command)

    def test_signaled_probe_reports_the_signal_and_stops_before_the_next_phase(self):
        run = self.run_probes(actions={"search": "signal"}, noisy_phases=("search",))
        killed = signal.SIGKILL.value
        self.assert_failure(run, "search", f"signal={killed}", exit_status=128 + killed)
        self.assert_commands(run, "search")

    def test_joint_fixture_and_online_failure_preserves_the_online_status(self):
        run = self.run_probes(
            actions={"fixture-startup": "exit-together", "online": "exit-together"},
            before_wait=self.release_simultaneous_failures,
        )
        self.assert_failure(run, "online", "exit=29", exit_status=29)
        fields = run.stderr.split()
        self.assertTrue(b"fixture-exit=27" in fields, "fixture exit was not reported")
        self.assertTrue(b"cause=fixture-exited" in fields, "fixture exit was not identified")
        self.assert_commands(run, "online")
        self.assertEqual(run.children, {"fixture": False, "online": False})

    def test_interpreter_launch_failure_uses_a_safe_diagnostic(self):
        run = self.run_probes(can_launch=False)
        self.assert_failure(run, "offline", "launch=failed")
        self.assert_commands(run)

    def test_five_second_timeout_ignores_stale_readiness_and_stops_fixture(self):
        run = self.run_probes(
            actions={"fixture-startup": "never-ready"}, noisy_phases=("fixture-startup",),
            has_stale_readiness=True,
        )
        self.assert_failure(run, "fixture-startup", "timeout=5s")
        self.assertGreaterEqual(run.elapsed, 4.8, "fixture startup timed out before its five-second window")
        self.assertLess(run.elapsed, 10, "fixture readiness and cleanup exceeded their time bounds")
        self.assert_commands(run, "fixture-startup")
        self.assertEqual(run.children, {"fixture": False})

    def test_online_failure_preserves_primary_error_when_fixture_ignores_term(self):
        run = self.run_probes(
            actions={"fixture-startup": "ignore-term", "online": "exit=29"},
            noisy_phases=("fixture-startup", "online"),
        )
        self.assert_failure(run, "online", "exit=29", exit_status=29)
        self.assert_commands(run, "online")
        self.assertEqual(run.children, {"fixture": False})

    def test_term_cancellation_stops_active_probe_and_fixture(self):
        run = self.run_probes(
            actions={"online": "wait"}, noisy_phases=("fixture-startup", "online"),
            before_wait=self.cancel_online,
        )
        terminated = signal.SIGTERM.value
        self.assert_failure(run, "online", f"signal={terminated}",
                            exit_status=128 + terminated)
        self.assert_commands(run, "online")
        self.assertEqual(run.children, {"fixture": False, "online": False})


if __name__ == "__main__":
    unittest.main()
