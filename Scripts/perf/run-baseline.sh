#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 || "$2" != *.json ]]; then
  echo "Usage: bash Scripts/perf/run-baseline.sh COMMIT RESULTS.json" >&2
  exit 2
fi

output="$(python3 -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "$2")"
repository="$(cd "$(dirname "$0")/../.." && pwd -P)"
revision="$(git -C "$repository" rev-parse --verify --end-of-options "$1^{commit}")"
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

mkdir -p "$checkout/Benchmarks"
cp -R "$repository/Benchmarks/ChioPerf" "$checkout/Benchmarks/"
python3 - "$repository" "$checkout" <<'PY'
from pathlib import Path
import re
import sys

repository, checkout = map(Path, sys.argv[1:])
manifest = checkout / "Package.swift"
text = manifest.read_text()
begin = "        // BEGIN ChioPerf target\n"
end = "        // END ChioPerf target\n"
target = (repository / "Package.swift").read_text().split(begin, 1)[1].split(end, 1)[0]
if begin in text:
    prefix, remainder = text.split(begin, 1)
    _, suffix = remainder.split(end, 1)
    text = prefix + suffix

source_names = {path.stem for path in (checkout / "Sources/Chio").rglob("*.swift")}
conditions = set()
for path in (checkout / "Benchmarks/ChioPerf").rglob("*.swift"):
    conditions.update(re.findall(r"^\s*#if !?CHIO_PERF_MISSING_(\w+)$", path.read_text(), re.M))
missing = sorted(conditions - source_names)
settings = "swiftSettings: [.define(\"CHIO_PERF_RELEASE\", .when(configuration: .release))"
extra = "".join(f",\n                .define(\"CHIO_PERF_MISSING_{name}\")" for name in missing)
target = target.replace(settings, settings + extra, 1)

targets = "    targets: [\n"
if targets not in text:
    sys.exit("Baseline manifest has no compatible Chio target list.")
manifest.write_text(text.replace(targets, targets + begin + target + end, 1))
PY

if [[ "$(uname -s)" == Darwin ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
  export DYLD_FRAMEWORK_PATH="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/Library/Frameworks${DYLD_FRAMEWORK_PATH:+:$DYLD_FRAMEWORK_PATH}"
fi
cd "$checkout"
options=(--disable-sandbox --build-system native --force-resolved-versions -c release --product ChioPerf)
swift build "${options[@]}"
binary_directory="$(swift build "${options[@]}" --show-bin-path)"
"$binary_directory/ChioPerf" --output "$output"
