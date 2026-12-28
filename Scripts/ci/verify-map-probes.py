#!/usr/bin/env python3
"""Run the release map probes without forwarding child output to CI."""

from contextlib import contextmanager, suppress
import os
from pathlib import Path
import signal
import subprocess
import sys
import time


RESULTS = Path(".build/ci-results/maps")
TERMINAL = "Scripts/maps/terminal-probe.py"
FIXTURE = "Scripts/maps/online-fixture-server.py"
STARTUP_SECONDS = 5


class ProbeFailure(Exception):
    def __init__(self, phase, observation, cause, status=1):
        super().__init__(f"Map verification failed phase={phase} {observation} cause={cause}")
        self.status = status

    @classmethod
    def exited(cls, phase, status, cause="unknown"):
        if status < 0:
            return cls(phase, f"signal={-status}", cause, 128 - status)
        return cls(phase, f"exit={status}", cause, status or 1)


def signal_group(process, signum):
    with suppress(ProcessLookupError):
        os.killpg(process.pid, signum)


def stop(process, phase):
    try:
        if process.poll() is not None:
            return
        signal_group(process, signal.SIGTERM)
        status = process.wait(timeout=1)
    except subprocess.TimeoutExpired:
        signal_group(process, signal.SIGKILL)
        process.wait(timeout=4)
        raise ProbeFailure(phase, "timeout=1s", "termination-timeout") from None
    finally:
        # A probe can exit before its map child, including on cancellation.
        signal_group(process, signal.SIGKILL)
    if status not in (0, -signal.SIGTERM):
        raise ProbeFailure.exited(phase, status, "shutdown-failed")


class MapProbes:
    def __init__(self, binary):
        self.binary = binary
        self.cancellation = None

    def cancel(self, signum, frame):
        # Do not interrupt the handoff between spawning a child and owning it.
        if self.cancellation is None:
            self.cancellation = signum

    def check_cancellation(self, phase):
        if self.cancellation is not None:
            raise ProbeFailure.exited(phase, -self.cancellation, "cancelled")

    @contextmanager
    def child(self, phase, *arguments):
        self.check_cancellation(phase)
        try:
            # The probes own their bounded evidence files. Neither stream is a
            # diagnostic protocol, even when a child exits before readiness.
            process = subprocess.Popen(
                ["python3", "-B", *arguments], start_new_session=True,
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
        except OSError:
            raise ProbeFailure(phase, "launch=failed", "cannot-start") from None
        cleanup = "fixture-shutdown" if phase == "fixture-startup" else phase
        try:
            yield process
        except BaseException:
            # Report the first failure even when the fixture refuses to stop.
            with suppress(ProbeFailure, OSError, subprocess.TimeoutExpired):
                stop(process, cleanup)
            raise
        try:
            stop(process, cleanup)
        except subprocess.TimeoutExpired:
            raise ProbeFailure(cleanup, "timeout=5s", "shutdown-failed") from None
        except OSError:
            raise ProbeFailure(cleanup, "cleanup=failed", "unknown") from None
        self.check_cancellation(cleanup)

    def run(self, phase, *arguments, server=None):
        with self.child(phase, *arguments) as probe:
            while True:
                self.check_cancellation(phase)
                status = probe.poll()
                if status:
                    raise ProbeFailure.exited(phase, status)
                if server is not None and server.poll() is not None:
                    raise ProbeFailure.exited(phase, server.returncode, "fixture-exited")
                if status == 0:
                    return
                time.sleep(0.05)

    def online(self):
        self.run("fixture-verification", FIXTURE, "--verify")
        directory = RESULTS / "online"
        source = directory / "source.json"
        ready = directory / "ready.json"
        phase = "fixture-startup"
        try:
            directory.mkdir(parents=True, exist_ok=True)
            ready.unlink(missing_ok=True)
        except OSError:
            raise ProbeFailure(phase, "setup=failed", "readiness-file") from None
        with self.child(phase, FIXTURE, "--config-file", source, "--ready-file", ready) as server:
            deadline = time.monotonic() + STARTUP_SECONDS
            while True:
                self.check_cancellation(phase)
                if server.poll() is not None:
                    raise ProbeFailure.exited(phase, server.returncode, "fixture-exited")
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise ProbeFailure(phase, f"timeout={STARTUP_SECONDS}s", "not-ready")
                try:
                    if ready.stat().st_size > 0:
                        break
                except FileNotFoundError:
                    pass
                except OSError:
                    raise ProbeFailure(phase, "readiness=failed", "readiness-file") from None
                time.sleep(min(0.05, remaining))
            self.run("online", TERMINAL, self.binary, "--online-source", source,
                     "--output-dir", directory, server=server)

    def verify(self):
        for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(signum, self.cancel)
        self.run("offline", TERMINAL, self.binary, "--output-dir", RESULTS)
        self.run("search", TERMINAL, self.binary, "--place-search", "--output-dir", RESULTS / "search")
        self.run("routing", TERMINAL, self.binary, "--routing", "--output-dir", RESULTS / "routing")
        self.online()
        self.run("cache", "Scripts/maps/cache-probe.py", self.binary, "--output-dir", RESULTS / "cache")
        self.run("pack", "Scripts/maps/pack-probe.py", self.binary, "--output-dir", RESULTS / "pack")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: verify-map-probes.py BINARY")
    try:
        MapProbes(sys.argv[1]).verify()
    except ProbeFailure as failure:
        print(failure, file=sys.stderr)
        sys.exit(failure.status)
