#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 2 || "$2" != *.json ]]; then
  echo "Usage: bash Scripts/perf/run-baseline.sh COMMIT RESULTS.json [--runs N] [--scenario PREFIX] [--compare BASELINE.json]" >&2
  exit 2
fi

output="$(python3 -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "$2")"
repository="$(cd "$(dirname "$0")/../.." && pwd -P)"
revision="$(git -C "$repository" rev-parse --verify --end-of-options "$1^{commit}")"
shift 2
mkdir -p "$repository/.build/perf-baseline"
workspace="$(mktemp -d "$repository/.build/perf-baseline/run.XXXXXXXX")"
private_repository="$workspace/repository"
checkout="$workspace/checkout"

cleanup() {
  if [[ -f "$checkout/.git" ]]; then
    if ! git -C "$private_repository" worktree remove --force "$checkout"; then
      echo "Baseline worktree cleanup failed. Retained $workspace" >&2
      return 1
    fi
  fi
  rm -rf "$workspace"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Share objects read-only. The detached worktree is registered only in this
# disposable repository, preserving the source checkout's Git metadata.
git clone --quiet --shared --no-checkout "$repository" "$private_repository"
git -C "$private_repository" worktree add --quiet --detach "$checkout" "$revision"

if [[ "$(uname -s)" == Darwin ]]; then
  export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
  export DYLD_FRAMEWORK_PATH="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/Library/Frameworks${DYLD_FRAMEWORK_PATH:+:$DYLD_FRAMEWORK_PATH}"
  swift="$(xcrun --find swift)"
  compiler="$(xcrun --find swiftc)"
else
  swift="$(command -v swift)"
  compiler="$(dirname "$swift")/swiftc"
fi
export SWIFT_EXEC="$compiler"
export SWIFT_EXEC_MANIFEST="$compiler"
unset SWIFT_DRIVER_SWIFT_FRONTEND_EXEC
swift_version="$("$compiler" --version)"

swift_tui_revision="$(python3 - "$repository" "$checkout" "$revision" "$swift_version" <<'PY'
import base64
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

repository, checkout = map(Path, sys.argv[1:3])
revision, swift_version = sys.argv[3:]
harness_path = Path("Benchmarks/ChioPerf")
harness = checkout / harness_path
if harness.parent.is_symlink():
    sys.exit("Baseline Benchmarks directory must be inside the checkout.")
harness.parent.mkdir(exist_ok=True)
if harness.is_symlink() or harness.is_file():
    harness.unlink()
elif harness.exists():
    shutil.rmtree(harness)
source = repository / harness_path
if source.is_symlink() or any(path.is_symlink() for path in source.rglob("*")):
    sys.exit("ChioPerf source must be contained in its harness directory.")
shutil.copytree(source, harness)


def git(directory, *arguments):
    return subprocess.check_output(["git", "--no-optional-locks", "-C", directory, *arguments], text=True).strip()


def fingerprint(paths):
    digest = hashlib.sha256()
    for path in sorted(paths):
        digest.update(path.relative_to(harness).as_posix().encode())
        digest.update(b"\0")
        digest.update(hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()


manifest = checkout / "Package.swift"
text = manifest.read_text()
begin = "        // BEGIN ChioPerf target\n"
end = "        // END ChioPerf target\n"
target = (repository / "Package.swift").read_text().split(begin, 1)[1].split(end, 1)[0]
if begin in text:
    prefix, remainder = text.split(begin, 1)
    _, suffix = remainder.split(end, 1)
    text = prefix + suffix

# Older revisions keep maps and Markdown inside Chio.
library_roots = [checkout / "Sources/Chio"]
for module in ("ChioMaps", "ChioMarkdown"):
    root = checkout / "Sources" / module
    if root.is_dir():
        library_roots.append(root)
    else:
        target = target.replace(f'                "{module}",\n', "")
source_names = {path.stem for root in library_roots for path in root.rglob("*.swift")}
swift_sources = list(harness.rglob("*.swift"))
conditions = set()
for path in swift_sources:
    conditions.update(re.findall(r"^\s*#if !?CHIO_PERF_MISSING_(\w+)$", path.read_text(), re.M))
missing = sorted(conditions - source_names)
settings = "swiftSettings: [.define(\"CHIO_PERF_RELEASE\", .when(configuration: .release))"
if settings not in target:
    sys.exit("Current ChioPerf target has no compatible build settings.")
defines = ["CHIO_PERF_STAMPED", *(f"CHIO_PERF_MISSING_{name}" for name in missing)]
extra = "".join(f",\n                .define(\"{name}\")" for name in defines)
target = target.replace(settings, settings + extra, 1)

targets = "    targets: [\n"
if targets not in text:
    sys.exit("Baseline manifest has no compatible Chio target list.")
manifest.write_text(text.replace(targets, targets + begin + target + end, 1))
lockfile = (checkout / "Package.resolved").read_bytes()
pins = json.loads(lockfile)["pins"]
swift_tui = next(pin["state"]["revision"] for pin in pins if pin["identity"] == "swift-tui")
workload_sources = list((harness / "Presentation").rglob("*.swift"))
workload_sources.append(harness / "Execution/PerfScenario.swift")
build = {
    "chioRevision": revision,
    "chioSourceTree": git(checkout, "rev-parse", f"{revision}:Sources"),
    "swiftTUIRevision": swift_tui,
    "swiftVersion": swift_version,
    "manifestSHA256": hashlib.sha256(manifest.read_bytes()).hexdigest(),
    "lockfileSHA256": hashlib.sha256(lockfile).hexdigest(),
    "harnessRevision": git(repository, "rev-parse", "HEAD"),
    "harnessHasLocalChanges": bool(git(
        repository, "status", "--porcelain", "--untracked-files=all", "--ignored=matching", "--", harness_path, "Package.swift"
    )),
    "harnessSourceSHA256": fingerprint(swift_sources),
    "workloadFingerprint": fingerprint(workload_sources),
}
stamp = base64.b64encode(json.dumps(build, sort_keys=True).encode()).decode()
with (harness / "PerfBuildStamp.swift").open("x") as generated:
    generated.write(f'enum PerfBuildStamp {{ static let base64 = "{stamp}" }}\n')
print(swift_tui)
PY
)"

cd "$checkout"
options=(--disable-sandbox --build-system native --force-resolved-versions -c release
  --jobs "${SWIFT_BUILD_JOBS:-2}" --product ChioPerf)
"$swift" build "${options[@]}"
binary_directory="$("$swift" build "${options[@]}" --show-bin-path)"
dependency="$checkout/.build/checkouts/swift-tui"
built_swift_tui_revision="$(git -C "$dependency" rev-parse HEAD)"
if ! swift_tui_status="$(git --no-optional-locks -C "$dependency" status --porcelain)"; then
  echo "Could not inspect the built SwiftTUI checkout." >&2
  exit 1
fi
if [[ "$built_swift_tui_revision" != "$swift_tui_revision" || -n "$swift_tui_status" ]]; then
  echo "Built SwiftTUI checkout differs from the recorded pin." >&2
  exit 1
fi
if ! chio_status="$(git --no-optional-locks status --porcelain --untracked-files=all -- Sources Package.resolved)"; then
  echo "Could not inspect Chio sources or Package.resolved in the disposable checkout." >&2
  exit 1
fi
if [[ -n "$chio_status" ]]; then
  echo "Chio sources or Package.resolved changed in the disposable checkout." >&2
  exit 1
fi

# Resolve CLI paths from the caller, independently of the build checkout.
cd "$OLDPWD"
"$binary_directory/ChioPerf" --output "$output" "$@"
