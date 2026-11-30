# Chio performance baseline

The [retained report](baseline.json) measures clean main revision
`3ff71e9ac663399463c9d42a4b9e35028f867010`. The harness stamp records the same
revision with no local changes. SwiftTUI is pinned to 0.26.0
(`19192379632e5faabea1b9563428892f699bd319`).

The run used a Mac15,14 with 28 logical cores and macOS 27.2.1. The compiler was
Apple Swift 6.4.2 (`swiftlang-6.4.2.1.9 clang-2100.4.1.1`) targeting
`arm64-apple-macosx27.2.0`. The stamped 1-, 5- and 15-minute load averages
were 5.609, 6.102 and 6.014.

All 70 scenarios completed with one warm-up and seven measured runs each.
Latency is median / nearest-rank p95 in milliseconds. A dash marks an
unmeasured phase. See the [harness guide](../../Benchmarks/ChioPerf/README.md#measurement)
for timing boundaries.

| Workload | Initialization | Ready | Interaction | Frame step |
| --- | ---: | ---: | ---: | ---: |
| SearchableList, 1,000 rows | 144.771 / 147.866 | — | 135.713 / 137.110 | 6.346 / 70.224 |
| SearchableList, 10,000 rows | 161.337 / 174.764 | — | 173.138 / 188.426 | 5.724 / 68.166 |
| SearchableChecklist, 1,000 rows | 158.743 / 162.101 | — | 33.770 / 34.896 | 11.046 / 12.347 |
| SearchableChecklist, 10,000 rows | 211.198 / 227.406 | — | 68.136 / 74.562 | 22.407 / 24.514 |
| Native List, 10,000 rows | 40.731 / 40.819 | — | 35.310 / 35.709 | 17.633 / 18.029 |
| Native Table, 10,000 rows | 58.734 / 65.658 | — | 33.964 / 40.826 | 17.219 / 20.720 |
| Palette, 500 commands | 407.988 / 433.058 | — | 665.730 / 691.133 | 44.138 / 263.957 |
| Markdown, 200 blocks | 1010.936 / 1070.482 | — | 1387.036 / 1673.619 | 661.070 / 845.263 |
| Waveform, 2,097,152 samples × 512 columns | 13.158 / 13.214 | — | — | — |
| Map, 240 × 102 cells | 37.561 / 38.020 | 56.678 / 56.832 | 34.934 / 35.486 | 15.873 / 17.267 |
| FilePicker, 100 entries | 72.664 / 74.250 | 178.616 / 188.157 | 51.869 / 53.618 | 51.869 / 53.617 |

## Advisory budgets

Of 70 workloads, 35 exceeded at least one latency budget. Initialization p95
exceeded 100 ms in 10 workloads and ready p95 exceeded 100 ms in one
(`file-picker-100`). Interaction p95 exceeded 16 ms in 31 workloads and
frame-step p95 exceeded 8 ms in 33. No workload had a pending idle wake
after settling. Frame and wake counts were stable across measured runs
within each workload. The 200-block Markdown workload had the highest
initialization, interaction and frame-step p95.

## Compare a candidate

From the candidate checkout, run the following command to build a stamped
release from the candidate commit and run ChioPerf against the retained report.
Use the same machine class and compiler with comparable load. On this 28-core
model, wait and retry if the one-minute load exceeds about 8.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
bash Scripts/perf/run-baseline.sh HEAD .build/chio-perf/current.json \
  --compare Docs/Performance/baseline.json
```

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
