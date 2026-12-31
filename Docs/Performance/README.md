# Chio performance baseline

The [retained report](baseline.json) measures clean main revision
`9a3be45b2a6e89d2a9cf65154e3310c1173cb938`, after Chio 0.5.0. The harness stamp records the same
revision with no local changes. SwiftTUI is pinned to 0.27.0
(`72e35cd327eaf4a17ca301a82f07cdb1e55dd1c5`).

The run used a Mac15,14 with 28 logical cores and macOS 27.2.1. The compiler was
Apple Swift 6.4.4 (`swiftlang-6.4.4.3.6 clang-2100.5.3.3`) targeting
`arm64-apple-macosx27.2.0`. The stamped 1-, 5- and 15-minute load averages
were 5.251, 3.448 and 2.589.

All 70 scenarios completed with one warm-up and seven measured runs each.
Latency is median / nearest-rank p95 in milliseconds. A dash marks an
unmeasured phase. See the [harness guide](../../Benchmarks/ChioPerf/README.md#measurement)
for timing boundaries.

| Workload | Initialization | Ready | Interaction | Frame step |
| --- | ---: | ---: | ---: | ---: |
| SearchableList, 1,000 rows | 123.775 / 126.147 | — | 115.895 / 121.210 | 5.683 / 58.368 |
| SearchableList, 10,000 rows | 156.952 / 162.393 | — | 170.022 / 179.785 | 6.088 / 63.078 |
| SearchableChecklist, 1,000 rows | 135.426 / 136.975 | — | 31.039 / 31.536 | 9.868 / 11.523 |
| SearchableChecklist, 10,000 rows | 180.244 / 184.721 | — | 62.475 / 63.656 | 20.714 / 21.492 |
| Native List, 10,000 rows | 37.411 / 38.577 | — | 30.734 / 32.673 | 15.365 / 16.713 |
| Native Table, 10,000 rows | 53.835 / 55.100 | — | 31.833 / 32.835 | 15.816 / 17.078 |
| Palette, 500 commands | 359.907 / 376.503 | — | 870.765 / 905.749 | 62.574 / 320.642 |
| Markdown, 200 blocks | 792.372 / 812.261 | — | 937.874 / 963.199 | 470.839 / 513.532 |
| Waveform, 2,097,152 samples × 512 columns | 11.799 / 11.945 | — | — | — |
| Map, 240 × 102 cells | 30.611 / 30.864 | 47.144 / 47.418 | 29.612 / 30.133 | 13.442 / 14.465 |
| FilePicker, 100 entries | 58.434 / 59.487 | 153.423 / 156.220 | 37.501 / 37.831 | 37.501 / 37.830 |

## Advisory budgets

Of 70 workloads, 30 exceeded at least one latency budget. Initialization p95
exceeded 100 ms in 10 workloads and ready p95 exceeded 100 ms in one
(`file-picker-100`). Interaction p95 exceeded 16 ms in 28 workloads and
frame-step p95 exceeded 8 ms in 29. No workload had a pending idle wake
after settling. Frame and wake counts were stable across measured runs
within each workload. The 200-block Markdown workload had the highest
initialization, interaction and frame-step p95.

## Refresh against the previous baseline

The previous report measured `17ad4aa`
([JSON at `9a3be45`](https://github.com/Void-Deck/Chio/blob/9a3be45b2a6e89d2a9cf65154e3310c1173cb938/Docs/Performance/baseline.json)).
The machine, compiler and SwiftTUI revision are the same. The three-library split
changed the workload fingerprint, so ChioPerf does not compare the two reports. All
70 workloads were matched by name instead, with identical frame and wake counts.
The runs were not back to back, so small differences are not evidence.

- **Markdown is faster.** With 200 blocks, median initialization fell from 1169 to
  792 ms, interaction from 1457 to 938 ms and frame step from 681 to 471 ms.
- **Several form controls are faster.** Median interaction fell by 25% to 33% for
  the text field, secure field, text editor, slider and stepper.
- **The command palette is slower.** Median interaction rose from 173 to 245 ms with
  25 commands and from 265 to 343 ms with 100. No median outside the palette rose by more than 20%.

A focused comparison measured the palette on three revisions back to back. The
increase comes from [#75](https://github.com/Void-Deck/Chio/pull/75). A tall terminal
used to show four commands with descriptions and hide the rest. It now shows up to nine
commands, so opening it, and any frame with more than four matches, draws more
rows. The medians at `9a3be45` are similar to those at #75.

| Median, ms | Before #75 (`dd34b49`) | #75 (`b0537d7`) | `9a3be45` |
| --- | ---: | ---: | ---: |
| 25 commands, interaction | 171.2 | 230.7 | 231.5 |
| 25 commands, frame step | 10.7 | 14.9 | 14.9 |
| 100 commands, interaction | 263.7 | 328.8 | 327.0 |
| 100 commands, frame step | 16.9 | 22.5 | 22.3 |
| 500 commands, interaction | 760.3 | 871.4 | 855.6 |
| 500 commands, frame step | 51.1 | 61.9 | 61.4 |

## Compare a candidate

Measure the older revision and the candidate back to back, from the candidate
checkout, so that both reports use the same harness. The first command measures
the older revision, here the one in the retained report. The second measures the
candidate and compares the two:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
bash Scripts/perf/run-baseline.sh 9a3be45b2a6e89d2a9cf65154e3310c1173cb938 \
  .build/chio-perf/before.json
bash Scripts/perf/run-baseline.sh HEAD .build/chio-perf/current.json \
  --compare .build/chio-perf/before.json
```

Use the same machine class and compiler with comparable load. On this 28-core
model, wait and retry if the one-minute load exceeds about 8.

A report can be compared only with one that has the same workload fingerprint.
Changes to the workload catalog or sample runner change it. Pass the retained
[baseline.json](baseline.json) to `--compare` directly only when its fingerprint
matches. ChioPerf exits with an error when no workload matches.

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
