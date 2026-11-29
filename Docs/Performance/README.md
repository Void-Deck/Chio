# Chio performance baseline

The [retained report](baseline.json) measures clean main revision
`28a8e5609e0809dd689d8684315645257b5e85b5`. The harness stamp records the same
revision with no local changes. SwiftTUI is pinned to 0.26.0
(`19192379632e5faabea1b9563428892f699bd319`).

The run used a Mac15,14 with 28 logical cores and macOS 27.2.1. The compiler was
Apple Swift 6.4.2 (`swiftlang-6.4.2.1.9 clang-2100.4.1.1`) targeting
`arm64-apple-macosx27.2.0`. The stamped 1-, 5- and 15-minute load averages
were 5.048, 3.230 and 2.607.

All 70 scenarios completed with one warm-up and seven measured runs each.
Latency is median / nearest-rank p95 in milliseconds. A dash marks an
unmeasured phase. See the [harness guide](../../Benchmarks/ChioPerf/README.md#measurement)
for timing boundaries.

| Workload | Initialization | Ready | Interaction | Frame step |
| --- | ---: | ---: | ---: | ---: |
| SearchableList, 1,000 rows | 135.750 / 142.169 | — | 123.614 / 141.435 | 6.631 / 66.268 |
| SearchableList, 10,000 rows | 160.470 / 171.822 | — | 172.205 / 188.494 | 5.938 / 68.142 |
| SearchableChecklist, 1,000 rows | 153.750 / 156.735 | — | 32.772 / 34.585 | 10.617 / 12.018 |
| SearchableChecklist, 10,000 rows | 209.887 / 224.163 | — | 67.359 / 70.361 | 21.990 / 23.841 |
| Native List, 10,000 rows | 37.264 / 39.306 | — | 33.048 / 34.535 | 16.246 / 18.153 |
| Native Table, 10,000 rows | 58.053 / 59.358 | — | 33.580 / 33.848 | 16.784 / 17.298 |
| Palette, 500 commands | 382.680 / 411.557 | — | 618.638 / 650.655 | 41.308 / 252.662 |
| Markdown, 200 blocks | 1071.881 / 1150.889 | — | 1356.202 / 1698.716 | 677.690 / 982.199 |
| Waveform, 2,097,152 samples × 512 columns | 12.867 / 13.019 | — | — | — |
| Map, 240 × 102 cells | 34.578 / 38.300 | 52.133 / 57.101 | 32.281 / 36.260 | 15.215 / 18.090 |

## Advisory budgets

Of 70 workloads, 35 exceeded at least one latency budget. Initialization p95
exceeded 100 ms in 10 workloads and ready p95 exceeded 100 ms in one
(`file-picker-100`). Interaction p95 exceeded 16 ms in 31 workloads and
frame-step p95 exceeded 8 ms in 33. File Picker had a pending idle wake
in all seven runs. Frame and wake counts were stable across measured runs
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
