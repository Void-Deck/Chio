#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

bash Scripts/check-swift-version.sh
python3 Scripts/test-swift-version.py
python3 -B Scripts/docs/test-render-raster.py
python3 -B Scripts/ci/test-map-probes.py
python3 -B Scripts/ci/test-pack-capture.py
testing_flags=()
if [[ "$(uname -s)" == Darwin ]]; then
  # Some Apple 6.4 toolchains do not discover their installed Testing macros.
  plugin="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host/plugins/testing/libTestingMacros.dylib"
  if [[ -f "$plugin" ]]; then
    testing_flags=(-Xswiftc -load-plugin-library -Xswiftc "$plugin")
  fi
fi

mkdir -p .build/ci-results
# Keep testable modules and standalone production products in distinct stores.
# Results, captures and the rules gate remain outside this cache-owned subtree.
test_build=(--scratch-path .build/ci-cache/tests)
product_build=(--scratch-path .build/ci-cache/products)
# Check the real transport and online lifecycle before the longer composition
# suites. A failed test executable does not stop SwiftPM running other targets.
swift test "${test_build[@]}" -c release --force-resolved-versions --jobs "${SWIFT_BUILD_JOBS:-2}" \
  --no-parallel --filter 'MapHTTPClientTests|OnlineMapInteractionTests' \
  --xunit-output .build/ci-results/online-preflight.xml ${testing_flags[@]+"${testing_flags[@]}"}
# Verify every test in the configuration used by the shipped examples. Keep
# interaction assertions and deadlines independent of debug rendering overhead.
swift test "${test_build[@]}" -c release --force-resolved-versions --jobs "${SWIFT_BUILD_JOBS:-2}" \
  --no-parallel --xunit-output .build/ci-results/release-all.xml ${testing_flags[@]+"${testing_flags[@]}"}
swift build "${product_build[@]}" --force-resolved-versions --jobs "${SWIFT_BUILD_JOBS:-2}" \
  -c release --product chio-dashboard
binary="$(swift build "${product_build[@]}" -c release --show-bin-path)/chio-dashboard"

for scenario in normal empty no-matches failed completed; do
  "$binary" --snapshot --width 100 --height 30 --scenario "$scenario" \
    > ".build/ci-results/$scenario.txt"
done
"$binary" --snapshot --width 36 --height 18 --light \
  > .build/ci-results/compact-light.txt
"$binary" --choices --snapshot --width 36 --height 18 \
    > .build/ci-results/choices-compact.txt
"$binary" --text-entry --snapshot --width 36 --height 18 \
    > .build/ci-results/text-entry-compact.txt
"$binary" --feedback --snapshot --width 36 --height 18 \
    > .build/ci-results/feedback-compact.txt
"$binary" --keyboard-help --snapshot --width 36 --height 18 \
    > .build/ci-results/keyboard-help-compact.txt
"$binary" --tabs --snapshot --width 36 --height 18 \
    > .build/ci-results/tabs-compact.txt
"$binary" --pagination --snapshot --width 36 --height 18 \
    > .build/ci-results/pagination-compact.txt
"$binary" --viewport --snapshot --width 36 --height 18 \
    > .build/ci-results/viewport-compact.txt
"$binary" --tree --snapshot --width 36 --height 18 \
    > .build/ci-results/tree-compact.txt
"$binary" --forms --snapshot --width 36 --height 18 \
    > .build/ci-results/forms-compact.txt
"$binary" --timers --snapshot --width 36 --height 18 \
    > .build/ci-results/timers-compact.txt
"$binary" --instruments --snapshot --width 36 --height 18 \
    > .build/ci-results/instruments-compact.txt
"$binary" --metrics --snapshot --width 36 --height 18 \
    > .build/ci-results/metrics-compact.txt
"$binary" --inbox --snapshot --width 36 --height 18 \
    > .build/ci-results/inbox-compact.txt
"$binary" --diff --snapshot --width 36 --height 18 \
    > .build/ci-results/diff-compact.txt
"$binary" --diff --snapshot --width 100 --height 30 \
    > .build/ci-results/diff-wide.txt
for treatment in chio opencode btop; do
  "$binary" --appearance --treatment "$treatment" --snapshot --width 36 --height 18 \
    > ".build/ci-results/appearance-$treatment-compact.txt"
done
python3 Scripts/ci/terminal-smoke.py "$binary"
python3 Scripts/ci/terminal-smoke.py "$binary" --choices
python3 Scripts/ci/terminal-smoke.py "$binary" --text-entry
python3 Scripts/ci/terminal-smoke.py "$binary" --feedback
python3 Scripts/ci/terminal-smoke.py "$binary" --files
python3 Scripts/ci/terminal-smoke.py "$binary" --keyboard-help
python3 Scripts/ci/terminal-smoke.py "$binary" --tabs
python3 Scripts/ci/terminal-smoke.py "$binary" --pagination
python3 Scripts/ci/terminal-smoke.py "$binary" --viewport
python3 Scripts/ci/terminal-smoke.py "$binary" --tree
python3 Scripts/ci/terminal-smoke.py "$binary" --forms
python3 Scripts/ci/terminal-smoke.py "$binary" --timers
python3 Scripts/ci/terminal-smoke.py "$binary" --instruments
python3 Scripts/ci/terminal-smoke.py "$binary" --metrics
python3 Scripts/ci/terminal-smoke.py "$binary" --inbox
python3 Scripts/ci/terminal-smoke.py "$binary" --diff
python3 -B Scripts/docs/capture-appearance.py "$binary" --verify-only \
  --output .build/ci-results/appearance

# Public dot frames are covered by the release tests; verify the composed example
# and its native viewport through real terminal input and cleanup as well.
swift build "${product_build[@]}" --force-resolved-versions --jobs "${SWIFT_BUILD_JOBS:-2}" \
  -c release --product chio-matrix
matrix_binary="$(swift build "${product_build[@]}" -c release --show-bin-path)/chio-matrix"
mkdir -p .build/ci-results/dot-matrix
matrix_capture_directory="$(mktemp -d .build/ci-results/dot-matrix/run.XXXXXX)"
python3 -B Scripts/docs/capture-dot-matrix.py "$matrix_binary" \
  --output "$matrix_capture_directory"

# Verify synthetic night navigation and theme changes through real terminal input.
swift build "${product_build[@]}" --force-resolved-versions --jobs "${SWIFT_BUILD_JOBS:-2}" \
  -c release --product chio-waveform
waveform_binary="$(swift build "${product_build[@]}" -c release --show-bin-path)/chio-waveform"
mkdir -p .build/ci-results/waveform
waveform_capture_directory="$(mktemp -d .build/ci-results/waveform/run.XXXXXX)"
python3 -B Scripts/docs/capture-waveform.py "$waveform_binary" \
  --output "$waveform_capture_directory"

# Public map contracts run with the test targets above. Exercise the local map
# example separately from the dashboard, including fixture provenance and raw input.
python3 Scripts/maps/prepare-fixtures.py --verify
swift build "${product_build[@]}" --force-resolved-versions --jobs "${SWIFT_BUILD_JOBS:-2}" \
  -c release --product chio-maps
map_binary="$(swift build "${product_build[@]}" -c release --show-bin-path)/chio-maps"
# Hand cancellation and the final gate status directly to the map probe owner.
exec python3 -B Scripts/ci/verify-map-probes.py "$map_binary"
