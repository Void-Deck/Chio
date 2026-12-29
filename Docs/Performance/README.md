# Chio performance baseline

The [retained report](baseline.json) measures clean main revision
`17ad4aa7721a41d3cb3ae97e53d88c0db34ee380`. The harness stamp records the same
revision with no local changes. SwiftTUI is pinned to 0.27.0
(`72e35cd327eaf4a17ca301a82f07cdb1e55dd1c5`).

The run used a Mac15,14 with 28 logical cores and macOS 27.2.1. The compiler was
Apple Swift 6.4.4 (`swiftlang-6.4.4.3.6 clang-2100.5.3.3`) targeting
`arm64-apple-macosx27.2.0`. The stamped 1-, 5- and 15-minute load averages
were 5.410, 3.671 and 3.507.

All 70 scenarios completed with one warm-up and seven measured runs each.
Latency is median / nearest-rank p95 in milliseconds. A dash marks an
unmeasured phase. See the [harness guide](../../Benchmarks/ChioPerf/README.md#measurement)
for timing boundaries.

| Workload | Initialization | Ready | Interaction | Frame step |
| --- | ---: | ---: | ---: | ---: |
| SearchableList, 1,000 rows | 129.688 / 131.596 | — | 125.992 / 128.411 | 5.343 / 64.694 |
| SearchableList, 10,000 rows | 159.258 / 165.640 | — | 175.624 / 183.180 | 5.550 / 68.170 |
| SearchableChecklist, 1,000 rows | 140.832 / 141.983 | — | 35.801 / 37.367 | 11.915 / 12.969 |
| SearchableChecklist, 10,000 rows | 185.548 / 188.265 | — | 67.357 / 68.037 | 22.311 / 23.248 |
| Native List, 10,000 rows | 36.989 / 38.729 | — | 31.700 / 33.942 | 15.824 / 17.032 |
| Native Table, 10,000 rows | 54.552 / 56.786 | — | 30.929 / 32.999 | 15.866 / 17.001 |
| Palette, 500 commands | 378.617 / 386.810 | — | 768.323 / 775.127 | 52.035 / 284.963 |
| Markdown, 200 blocks | 1169.339 / 1231.011 | — | 1457.196 / 1581.595 | 681.449 / 900.653 |
| Waveform, 2,097,152 samples × 512 columns | 13.025 / 13.304 | — | — | — |
| Map, 240 × 102 cells | 33.904 / 34.176 | 51.165 / 51.704 | 32.015 / 32.331 | 14.677 / 15.517 |
| FilePicker, 100 entries | 70.991 / 75.988 | 173.975 / 181.382 | 48.556 / 49.580 | 48.555 / 49.579 |

## Advisory budgets

Of 70 workloads, 36 exceeded at least one latency budget. Initialization p95
exceeded 100 ms in 10 workloads and ready p95 exceeded 100 ms in one
(`file-picker-100`). Interaction p95 exceeded 16 ms in 30 workloads and
frame-step p95 exceeded 8 ms in 35. No workload had a pending idle wake
after settling. Frame and wake counts were stable across measured runs
within each workload. The 200-block Markdown workload had the highest
initialization, interaction and frame-step p95.

## Refresh against the previous baseline

This refresh follows the SwiftTUI 0.27.0 pin and the Xcode compiler update
from Swift 6.4.2 to 6.4.4. Against the previous report, which measured `3ff71e9`
([JSON at `c8e6ebb`](https://github.com/Void-Deck/Chio/blob/c8e6ebb3fd0e9f7c78978bf182a0257bfedae359/Docs/Performance/baseline.json)),
all 70 workloads matched with identical frame and wake counts. Five medians rose
more than 20%: command palette interaction and frame step at 25 and 100
commands, and secure field initialization. A focused comparison on Swift 6.4.4 measured `3ff71e9` (SwiftTUI 0.26.0) and
`17ad4aa` (0.27.0) back to back. It changes the Chio source and the SwiftTUI pin
together, so it cannot isolate the compiler. Palette interaction medians were
178.9, 270.6 and 782.7 ms on `3ff71e9` and 172.5, 263.4 and 762.4 ms on
`17ad4aa` for 25, 100 and 500 commands. Frame-step medians were 10.625,
18.315 and 51.389 ms against 10.729, 16.547 and 51.269 ms. Similar palette
medians on both revisions suggest that the compiler update explains most of
the palette change. That is a hypothesis; a fixed-source compiler comparison
would confirm it. Secure field initialization rose from 9.9 ms to 12.2 ms with
the 0.27.0 revision. An earlier run during a concurrent build recorded 22
per-metric findings across 12 workloads and was discarded.

## Compare a candidate

Measure the older revision and the candidate back to back, from the candidate
checkout, so that both reports use the same harness. The first command measures
the older revision, here the one in the retained report. The second measures the
candidate and compares the two:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
bash Scripts/perf/run-baseline.sh 17ad4aa7721a41d3cb3ae97e53d88c0db34ee380 \
  .build/chio-perf/before.json
bash Scripts/perf/run-baseline.sh HEAD .build/chio-perf/current.json \
  --compare .build/chio-perf/before.json
```

Use the same machine class and compiler with comparable load. On this 28-core
model, wait and retry if the one-minute load exceeds about 8.

A report can be compared only with one that has the same workload fingerprint.
Changes to the workload catalog or sample runner change it. The retained
[baseline.json](baseline.json) predates the three-library split, so it is a
historical record and matches no current workload. Pass a retained report to
`--compare` directly only when its fingerprint matches. ChioPerf exits with an
error when no workload matches.

Check `environment.machineModel` and `build.swiftVersion` in both JSON reports.
The Markdown summary warns about compiler differences. Check the machine model
manually. Comparisons across machine models or compilers are advisory only.
Check the matched workload count and investigate differences or missing results
before interpreting median increases above 20% or changes in frame and wake
counts. Use seven measured runs for the count comparison. Cite the result in
the performance-affecting PR as described in [Verification](../Verification.md#performance-harness).

## Refresh the baseline

After a performance-affecting change, dependency pin change or toolchain change
lands, run the full stamped release suite from clean main on a quiet machine.
Check the report for personal paths, usernames and hostnames before retaining
it. Update the JSON and this summary together in a dedicated baseline refresh
PR.
