#!/usr/bin/env python3
"""Reuse Swift build products only for identical inputs and compiler environments.

Actions owns archive transport and repository/ref isolation. This helper owns
only .build/ci-cache, never source contents, test results or verification evidence.
"""

import argparse
from contextlib import contextmanager, suppress
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import selectors
import shutil
import signal
import stat
import subprocess
import sys
import time


PROBE_SECONDS = 30
PROBE_BYTES = 8 * 1024 * 1024
METADATA_BYTES = 32 * 1024 * 1024


class SetupFailure(Exception):
    """Only fixed labels and observed numeric statuses may cross the CI boundary."""

    def __init__(self, phase, cause, next_step, observation="", status=2):
        super().__init__(f"phase={phase} cause={cause} next={next_step}" +
                         (f" {observation}" if observation else ""))
        self.status = status


class CacheArguments(argparse.ArgumentParser):
    def error(self, message):
        self.exit(2, "swift-build-cache: operation=setup phase=arguments "
                     "cause=invalid-arguments next=check-cache-options\n")


@contextmanager
def setup_phase(phase, next_step):
    try:
        yield
    except FileNotFoundError:
        raise SetupFailure(phase, "missing-file", next_step) from None
    except PermissionError:
        raise SetupFailure(phase, "access-denied", next_step) from None
    except OSError:
        raise SetupFailure(phase, "io-failed", next_step) from None
    except (ValueError, KeyError, TypeError, OverflowError, RuntimeError):
        raise SetupFailure(phase, "invalid-input", next_step) from None


@contextmanager
def probe_deadline(phase, next_step):
    # Defer cancellation until the parent owns the new process group.
    cancelled = None

    def cancel(signum, frame):
        nonlocal cancelled
        if cancelled is None:
            cancelled = signum

    deadline = time.monotonic() + PROBE_SECONDS

    def remaining():
        if cancelled is not None:
            raise SetupFailure(phase, "cancelled", "check-job-cancellation",
                               f"signal={cancelled}", 128 + cancelled)
        seconds = deadline - time.monotonic()
        if seconds <= 0:
            raise SetupFailure(phase, "timeout", next_step, f"timeout={PROBE_SECONDS}s")
        return min(seconds, 0.1)

    previous = {sig: signal.signal(sig, cancel) for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)}
    try:
        yield remaining
        remaining()
    finally:
        for sig, handler in previous.items():
            signal.signal(sig, handler)


def probe(phase, arguments, cwd=None):
    # The output is a private input to the cache key. Never relay either stream.
    next_step = "check-checkout" if phase == "git-inventory" else "check-runner-toolchain"
    with probe_deadline(phase, next_step) as remaining:
        try:
            child = subprocess.Popen(arguments, cwd=cwd, start_new_session=True,
                                     stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                     stderr=subprocess.DEVNULL)
        except OSError:
            raise SetupFailure(phase, "cannot-start", next_step, "launch=failed") from None
        try:
            output = read_probe(child, phase, next_step, remaining)
            if child.returncode:
                status = child.returncode
                observation = f"signal={-status}" if status < 0 else f"exit={status}"
                raise SetupFailure(phase, "unknown", next_step, observation)
        finally:
            # The leader can exit with descendants holding or closing its pipe.
            # A cleanup error must not replace a process failure.
            failed = sys.exc_info()[0] is not None
            try:
                with suppress(ProcessLookupError):
                    os.killpg(child.pid, signal.SIGKILL)
                child.wait(timeout=2)
            except (OSError, subprocess.TimeoutExpired):
                if not failed:
                    raise SetupFailure(phase, "cleanup-failed", "check-runner-processes") from None
            finally:
                child.stdout.close()

    try:
        return output.decode("utf-8")
    except UnicodeError:
        raise SetupFailure(phase, "invalid-output", next_step, "exit=0") from None


def read_probe(child, phase, next_step, remaining):
    output = bytearray()
    with selectors.DefaultSelector() as streams:
        streams.register(child.stdout, selectors.EVENT_READ)
        while True:
            if child.poll():
                return output
            if not streams.select(remaining()):
                if child.returncode == 0:
                    raise SetupFailure(phase, "unclosed-output", next_step, "exit=0")
                continue
            chunk = os.read(child.stdout.fileno(), 65536)
            if not chunk:
                break
            if len(output) + len(chunk) > PROBE_BYTES:
                raise SetupFailure(phase, "output-limit", next_step)
            output.extend(chunk)
    while child.poll() is None:
        with suppress(subprocess.TimeoutExpired):
            child.wait(timeout=remaining())
    return output


def read_metadata(path):
    if not stat.S_ISREG(path.stat().st_mode):
        raise ValueError("Expected a regular metadata file")
    with path.open("rb") as stream:
        data = stream.read(METADATA_BYTES + 1)
    if len(data) > METADATA_BYTES:
        raise ValueError("Cache metadata exceeds the size limit")
    return json.loads(data.decode("utf-8"))


class SwiftBuildCache:
    schema = 1
    key_prefix = "chio-swift-v1-"
    cache_directory = Path(".build/ci-cache")
    record_name = "source-timestamps.json"
    # Neither the manifest nor verification reads these as build inputs.
    # Unknown paths, including all source-root READMEs, remain inputs.
    excluded_roots = {"Docs"}
    excluded_files = {"README.md", "AGENTS.md", "LICENSE", ".github/PULL_REQUEST_TEMPLATE.md"}
    source_roots = ("Sources", "Examples", "Tests", "Spikes", "Benchmarks", ".swiftpm/configuration")

    @staticmethod
    def digest(value):
        encoded = json.dumps(value, sort_keys=True, separators=(",", ":")).encode()
        return hashlib.sha256(encoded).hexdigest()

    @staticmethod
    def file_digest(path):
        digest = hashlib.sha256()
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
        return digest.hexdigest()

    @staticmethod
    def output(phase, arguments):
        value = probe(phase, arguments).strip()
        if not value or "\0" in value:
            raise SetupFailure(phase, "invalid-output", "check-runner-toolchain", "exit=0")
        return value

    @staticmethod
    def reject_symlink(path):
        if any(parent.is_symlink() for parent in (path, *path.parents)):
            raise ValueError("Symlink path is unsupported: " + str(path))

    @classmethod
    def inputs(cls, root):
        # Container jobs can run as a different user from the checkout owner.
        # Trust this checkout for this command without changing global Git state.
        listed = probe(
            "git-inventory",
            ["git", "-c", "safe.directory=" + str(root), "ls-files", "-z",
             "--cached", "--others", "--exclude-standard"],
            cwd=root,
        )
        if not listed.endswith("\0") or "\0\0" in listed:
            raise SetupFailure("git-inventory", "invalid-output", "check-checkout", "exit=0")
        paths = set(listed.split("\0")) - {""}
        # Generated/ignored source and package configuration can affect builds too.
        # Do not follow symlinks, or inventory SwiftPM's own scratch directories.
        for relative in cls.source_roots:
            directory = root / relative
            cls.reject_symlink(directory)
            for parent, directories, files in os.walk(directory):
                for name in directories:
                    cls.reject_symlink(Path(parent) / name)
                paths.update(str((Path(parent) / name).relative_to(root)) for name in files)
        inputs = {}
        for relative in sorted(paths):
            path = Path(relative)
            if not path.parts or path.is_absolute() or ".." in path.parts:
                raise ValueError("Invalid build input path")
            if path.parts[0] in cls.excluded_roots or relative in cls.excluded_files:
                continue
            target = root / path
            cls.reject_symlink(target)
            if not target.is_file():
                raise ValueError("Missing regular build input: " + relative)
            inputs[relative] = {"sha256": cls.file_digest(target), "mode": target.stat().st_mode & 0o777}
        if not {"Package.swift", "Package.resolved"} <= inputs.keys():
            raise ValueError("Package.swift and Package.resolved are required")
        return inputs

    @classmethod
    def environment(cls, image):
        selected = shutil.which("swift")
        if selected is None:
            raise SetupFailure("swift-version", "missing-compiler", "check-runner-toolchain",
                               "launch=failed")
        # Keep argv[0]: the driver selects its mode from the swift symlink name.
        swift = Path(selected).absolute()
        system = platform.system()
        if system == "Darwin":
            frontend = Path(cls.output("swift-frontend", ["xcrun", "--find", "swift-frontend"]))
            clang = Path(cls.output("clang", ["xcrun", "--find", "clang"]))
            sdk_path = Path(cls.output("sdk-path", ["xcrun", "--sdk", "macosx", "--show-sdk-path"]))
            sdk = {
                "path": str(sdk_path.resolve()),
                "build": cls.output("sdk-build", ["xcrun", "--sdk", "macosx", "--show-sdk-build-version"]),
                "settings": cls.file_digest(sdk_path / "SDKSettings.json"),
                "xcode": cls.output("xcode-version", ["xcodebuild", "-version"]),
            }
        elif system == "Linux":
            if not re.fullmatch(r"docker\.io/library/swift:[\w.-]+@sha256:[0-9a-f]{64}", image):
                raise ValueError("Linux cache requires the digest-pinned Swift job image")
            frontend = swift.parent / "swift-frontend"
            clang = swift.parent / "clang"
            sdk = {
                "image": image,
                "os": Path("/etc/os-release").read_text(),
                "packages": cls.output("package-inventory", ["dpkg-query", "-W", "-f=${Package}=${Version}\\n"]),
            }
        else:
            raise ValueError("Unsupported cache platform")
        names = {
            "PATH", "HOME", "SDKROOT", "DEVELOPER_DIR", "TOOLCHAINS", "CC", "CXX",
            "CFLAGS", "CXXFLAGS", "CPPFLAGS", "LDFLAGS", "CPATH", "LIBRARY_PATH",
            "C_INCLUDE_PATH", "CPLUS_INCLUDE_PATH", "OBJC_INCLUDE_PATH",
            "MACOSX_DEPLOYMENT_TARGET", "LD_LIBRARY_PATH", "DYLD_LIBRARY_PATH",
            "DYLD_FRAMEWORK_PATH", "PKG_CONFIG", "SOURCE_DATE_EPOCH",
        }
        variables = {key: value for key, value in os.environ.items()
                     if key in names or key.startswith(("SWIFT", "CLANG", "LLVM", "PKG_CONFIG_"))}
        version = cls.output("swift-version", [str(swift), "--version"])
        target_info = cls.output("swift-target", [str(swift), "-print-target-info"])
        try:
            target = json.loads(target_info)
            triple = target["target"]["triple"]
            if not isinstance(triple, str) or not triple.strip():
                raise ValueError("Missing target triple")
        except (ValueError, TypeError, KeyError, RecursionError):
            raise SetupFailure("swift-target", "invalid-output", "check-runner-toolchain", "exit=0") from None
        return {
            "system": system, "architecture": platform.machine(), "sdk": sdk,
            "compilerPath": str(swift), "compilerBinary": str(swift.resolve(strict=True)),
            "compiler": cls.file_digest(swift), "frontend": cls.file_digest(frontend),
            "clang": cls.file_digest(clang), "version": version, "target": target,
            "variables": variables,
            # verify.sh owns the actual commands and is itself a hashed input.
            "builds": {"backend": "default", "configuration": "release",
                       "tests": ".build/ci-cache/tests", "products": ".build/ci-cache/products"},
        }

    @classmethod
    def prepare(cls, root, repository, image):
        cls.reject_symlink(root / cls.cache_directory)
        identity = {"schema": cls.schema, "repository": repository, "root": str(root),
                    "environment": cls.environment(image), "inputs": cls.inputs(root)}
        return {"key": cls.key_prefix + cls.digest(identity), "identity": identity}

    @classmethod
    def checked_inputs(cls, root, prepared):
        identity = prepared["identity"]
        if identity["root"] != str(root) or identity["schema"] != cls.schema:
            raise ValueError("Build path or cache schema changed")
        if prepared["key"] != cls.key_prefix + cls.digest(identity):
            raise ValueError("Invalid cache identity")
        inputs = cls.inputs(root)
        if inputs != identity["inputs"]:
            raise ValueError("Build inputs changed after cache preparation")
        return inputs

    @classmethod
    def checked_environment(cls, prepared):
        environment = prepared["identity"]["environment"]
        if not isinstance(environment["sdk"], dict):
            raise ValueError("Invalid SDK identity")
        if cls.environment(environment["sdk"].get("image", "")) != environment:
            raise ValueError("Compiler environment changed after cache preparation")

    @classmethod
    def discard(cls, root):
        directory = root / cls.cache_directory
        cls.reject_symlink(directory)
        if directory.exists():
            shutil.rmtree(directory)

    @classmethod
    def restore(cls, root, prepared, is_exact_hit):
        inputs = cls.checked_inputs(root, prepared)
        cls.checked_environment(prepared)
        directory = root / cls.cache_directory
        cls.reject_symlink(directory)
        try:
            if not is_exact_hit:
                raise ValueError("No exact cache hit")
            record_path = directory / cls.record_name
            cls.reject_symlink(record_path)
            record = read_metadata(record_path)
            if record["key"] != prepared["key"] or record["inputs"] != inputs:
                raise ValueError("Cache record does not match current inputs")
            timestamps = record["timestamps"]
            if not isinstance(timestamps, dict) or set(timestamps) != set(inputs):
                raise ValueError("Incomplete cached timestamps")
            if any(type(value) is not int or value < 0 or value > 2**63 - 1 for value in timestamps.values()):
                raise ValueError("Invalid cached timestamps")
            for role in ("tests", "products"):
                cls.reject_symlink(directory / role)
                if not (directory / role).is_dir():
                    raise ValueError("Missing build role: " + role)
        except (OSError, ValueError, KeyError, TypeError, RecursionError):
            reason = "invalid-record" if is_exact_hit else "cache-miss"
            cls.cold_build(root, reason)
            return False
        # Validate the entire record before changing any input metadata.
        try:
            for relative, timestamp in timestamps.items():
                target = root / relative
                os.utime(target, ns=(target.stat().st_atime_ns, timestamp), follow_symlinks=False)
        except (OSError, OverflowError):
            cls.cold_build(root, "timestamp-restore-failed")
            return False
        print("swift-build-cache: exact inputs restored; the full gate still runs")
        return True

    @classmethod
    def cold_build(cls, root, reason):
        try:
            cls.discard(root)
        except (OSError, ValueError):
            raise SetupFailure("cache-cleanup", reason, "check-cache-directory",
                               "cleanup=failed") from None
        print(f"swift-build-cache: operation=restore phase=cache cause={reason} next=cold-build",
              file=sys.stderr)

    @classmethod
    def record(cls, root, prepared):
        inputs = cls.checked_inputs(root, prepared)
        cls.checked_environment(prepared)
        directory = root / cls.cache_directory
        for role in ("tests", "products"):
            cls.reject_symlink(directory / role)
            if not (directory / role).is_dir():
                raise ValueError("Missing build role: " + role)
        record = {"key": prepared["key"], "inputs": inputs,
                  "timestamps": {relative: (root / relative).stat().st_mtime_ns for relative in inputs}}
        target = directory / cls.record_name
        cls.reject_symlink(target)
        with setup_phase("write-record", "check-cache-directory"):
            target.write_text(json.dumps(record, sort_keys=True) + "\n")

    @classmethod
    def verify(cls, root, prepared):
        cls.checked_inputs(root, prepared)
        cls.checked_environment(prepared)
        cls.reject_symlink(root / cls.cache_directory)
        # The release gate owns its logs and deadlines. Only setup probes are captured.
        try:
            return subprocess.run(["bash", "Scripts/ci/verify.sh"], cwd=root, check=False).returncode
        except OSError:
            raise SetupFailure("release-gate", "cannot-start", "check-bash", "launch=failed") from None

    @classmethod
    def main(cls):
        parser = CacheArguments(description=__doc__)
        parser.add_argument("operation", choices=["prepare", "restore", "record", "verify"])
        parser.add_argument("--identity", type=Path, required=True, help="Job-local file outside the checkout")
        parser.add_argument("--repository", default="Void-Deck/Chio")
        parser.add_argument("--image", default="")
        parser.add_argument("--hit", choices=["true", "false", ""], default="")
        arguments = parser.parse_args()
        try:
            return cls.run(arguments)
        except SetupFailure as failure:
            print(f"swift-build-cache: operation={arguments.operation} {failure}", file=sys.stderr)
            return failure.status

    @classmethod
    def run(cls, arguments):
        with setup_phase("identity-path", "check-job-temp-directory"):
            root = Path.cwd().resolve()
            cls.reject_symlink(arguments.identity.absolute())
            identity_path = arguments.identity.resolve()
            if identity_path == root or root in identity_path.parents:
                raise ValueError("Prepared identity must be outside the checkout")
        if arguments.operation == "prepare":
            with setup_phase("build-inputs", "check-checkout-and-toolchain"):
                prepared = cls.prepare(root, arguments.repository, arguments.image)
            with setup_phase("write-identity", "check-job-temp-directory"):
                identity_path.write_text(json.dumps(prepared, sort_keys=True) + "\n")
            print("key=" + prepared["key"])
            return 0
        with setup_phase("read-identity", "check-prepared-identity"):
            prepared = read_metadata(identity_path)
        with setup_phase("build-inputs", "check-checkout-and-toolchain"):
            if arguments.operation == "restore":
                cls.restore(root, prepared, arguments.hit == "true")
            elif arguments.operation == "record":
                cls.record(root, prepared)
            elif arguments.operation == "verify":
                return cls.verify(root, prepared)
        return 0


if __name__ == "__main__":
    sys.exit(SwiftBuildCache.main())
