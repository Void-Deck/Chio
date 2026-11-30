# ChioPerf

ChioPerf measures synthetic Chio scenes in a release executable target. Run it on
a quiet Mac with the pinned Swift toolchain.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
bash Scripts/perf/run-baseline.sh HEAD .build/chio-perf/current.json
```

The script supplies the framework path for SwiftTUITestSupport's Swift Testing
dependency. ChioPerf writes JSON and an adjacent Markdown summary. For a smoke
run, append `--runs 1 --scenario theme-default`. Scenario selectors match ID prefixes.

## Coverage

The [Chio library guide](../../Sources/Chio/README.md) lists 18 public views.
The standard `.style` modifier installs most native styles. Scenarios use the
explicit styles for the remaining consumers.

| Scenario | Views and styles | Scale and action |
| --- | --- | --- |
| Waveform | Waveform | 25 Hz, 3,000 / 720,000 / 2,097,152 samples, each at 100 and 512 columns |
| History Chart | HistoryChart | 120 / 2,048 / 16,384 samples |
| Sparkline | Sparkline | 120 / 4,096 / 65,536 samples |
| Dot Matrix | DotMatrix, DotMatrixStyle | 16×8 / 96×32 / 512×512, zero gap, up to 262,144 admitted drawing cells |
| Gauge | MeasurementGauge | Annotated bar at 20 / 100 / 512 columns and fixed-size dial driven by a reading change |
| Readout | InstrumentReadout, ChioInstrumentLabeledContentStyle | 4 / 12 / 32 segmented characters and plain text |
| Filtering | SearchableList, SearchableChecklist | 100 / 1,000 / 10,000 rows, three filtering keys after entering search (List) or directly (Checklist) |
| Native collections | ChioListStyle, ChioTableStyle | 100 / 1,000 / 10,000 rows, Page Down and End |
| Markdown | MarkdownView, ChioScrollViewStyle | 4 / 40 / 200 Swift code blocks, with an additional 65,536-byte block in the largest case, Page Down and End |
| Command palette | ChioPaletteStyle | 25 / 100 / 500 commands, open and filter with three keys |
| Map | MapView | 60×20 / 100×30 / 240×102 terminal cells, first prepared drawing and Right pan |
| Forms | FormField, ChioTextFieldStyle, ChioTextEditorStyle, ChioToggleStyle, ChioPickerStyle, ChioSliderStyle, ChioStepperStyle | Edit text and password, activate toggle, select choice, adjust slider and stepper |
| File Picker | FilePicker | 100 newly created synthetic files, Down after loading |
| Pagination | PageControl | Page through 200 records in groups of 10 |
| Help | KeyboardHelp, KeyHint, KeyHints, StatusBar | 40 help groups with scrolling, separate hint and status renders |
| Duration | DurationText | Plain elapsed and segmented remaining |
| Native controls | ChioDisclosureGroupStyle, ChioTabViewStyle, ChioLinkStyle | Expand details, switch tab, focus link |
| Themes | ChioStyle, ChioGroupBoxStyle, ChioButtonStyle | Four built-in themes, Tab then activation |
| Instrument styles | ChioProgressViewStyle, ChioSpinnerStyle | Determinate measurement progress and finished spinner |
| Feedback | ChioPromptStyle, ChioToastStyle | Open alert, confirmation dialog and persistent toast |

Cases without a documented maximum use the largest synthetic workload in this
table. A finished spinner exercises its Chio presentation while allowing an idle
check. Active spinner task cadence uses SwiftTUI's own wall-clock sleep and falls
outside the virtual scheduler measurement.

## Measurement

One warm-up precedes seven measured runs per scenario by default. Every run
mounts a fresh SwiftTUI `RunLoopTestHarness`. The workload's immutable input
generation, Markdown parsing, and synthetic directory creation happen before
timing. The harness initialization measurement covers construction through the
return of the initializer, including any presentation work due at the initial instant.
The interaction measurement covers the complete scripted sequence and its
scheduled frames. Key dispatch and each due wake go through the native run loop.
The runner checks the resulting raster for the intended response. Scroll workloads
require a raster change after Page Down and another change to the endpoint after
End. Filtering workloads require the full `zeb` query in the search field and the
Zebra result in the same raster. Endpoint checks and the scroll checkpoint are
outside the measured interaction time. Asynchronous completion polling during an
interaction, including its raster predicate for actions such as a map pan, is
included.

SwiftTUI supplies the virtual clock, scheduler, and presentation count. ChioPerf
uses `ContinuousClock` around harness operations, the same monotonic clock used by
upstream's TermUIPerf driver. The upstream harness can drain multiple frames in
a single call and does not attach the hosted profiler's per-frame sink. The
frame-step population contains interaction-phase harness calls that presented at
least one frame, including key dispatch, due wakes and asynchronous update polls.
The probe resets after initial settling and readiness. Static scenarios have no
frame-step latency. `multipleFrameSteps` counts only interaction calls that
presented multiple frames. Presented frames and consumed virtual wake steps are
counted separately. The virtual settling bound is two seconds or 240 wake steps.
A wake still pending at the bound is recorded as an idle finding.

The map example's existing `--benchmark` uses bundled geographic fixtures and
hosted real-clock sessions. The [map benchmark contract](../../Docs/Verification.md#running-checks)
defines completion as a delivered frame after the public view's asynchronous
preparation. ChioPerf follows that completion boundary with synthetic geometry,
the same production preparation and drawing path, and virtual-clock input. It
waits for a drawn raster initially and for the updated drawing after a pan. The
file picker also waits for its first completed directory frame. Polling gives
asynchronous work time to run and presents only invalidated frames. Readiness
latency ends at the first matching raster. The runner then settles any motion
that frame started before recording the initial frame count or starting input.
Interaction latency includes asynchronous update polling and settling after the
matching update. Idle checks use the same settling bound in both phases.
Asynchronous task interleaving can vary the number of intermediate frames
between samples even though each count is exact. Map work allowances do not
represent latency.

JSON schema 2 reports raw frame and wake counts per measured run. Latency
summaries report median and nearest-rank p95. Markdown sorts by the largest median
of harness initialization, ready and interaction latency. Findings are advisory.
The thresholds are initialization and ready p95 above 100 ms, interaction p95 above 16 ms, frame-step
p95 above 8 ms, and any pending idle wake. These are local raster measurements.
They exclude terminal writes, SSH, input decoding and emulator latency.

## Baseline workflow

Use the [retained performance baseline](../../Docs/Performance/README.md) for
pull request comparisons and follow its refresh procedure.

```sh
bash Scripts/perf/run-baseline.sh BASELINE_COMMIT .build/chio-perf/baseline.json
bash Scripts/perf/run-baseline.sh HEAD .build/chio-perf/current.json \
  --compare .build/chio-perf/baseline.json
```

The script replaces any previous copy of the harness in a temporary detached worktree under
`.build/perf-baseline`, using a disposable repository that shares source objects
read-only. Cleanup removes the temporary checkout and its registration. The script
uses the requested commit's Chio sources and lockfile. Local Chio source edits are
outside that snapshot, including when the requested commit is `HEAD`. It copies
the working harness and its manifest target block so both revisions can use the
same benchmark. The report marks local harness or manifest edits and identifies
the exact copied Swift sources and effective manifest by SHA-256.

The runner embeds the Chio commit and source tree, lockfile digest, SwiftTUI
revision, selected compiler version, and harness identity in the binary at
build time. SwiftPM uses the selected compiler and the committed lockfile.
The script checks the built SwiftTUI checkout against its pin and rejects changes
to the disposable Chio sources or lockfile before measuring. A standalone SwiftPM
build without embedded provenance exits with a diagnostic when asked to measure.
Launching a stamped binary from a different directory preserves its build identity.

The baseline needs the SwiftTUI run-loop Testing SPI and compatible public Chio APIs
for the components it has. A guarded component with no matching source file is
skipped and listed by name in both outputs. A scenario prefix selects matching
skips as well as runnable scenarios and can produce a skipped-only report.
API incompatibilities in remaining
components surface as build errors, preserving the baseline's dependency pin.

Comparison requires schema 2. Each result carries a shared SHA-256 fingerprint of
the catalog and sample runner sources, which define the fixture data, keys,
options and timing procedure. Any edit in that set invalidates comparisons for
all scenarios, even if it affects just one. Matched workloads must also agree on
ID, coverage, dimensions and interaction description. The report lists different
workloads and missing results separately from the timing and count findings.

Comparison flags increases above 20% in matched medians. It compares frame and
wake count frequencies when reports have the same number of measured runs. When
run counts differ, it reports both run counts and skips the frequency comparison.
Run both revisions with the same compiler, machine, run count and comparable
load. The summary identifies a compiler version difference and warns about
one-minute load above 1.5 per logical core.
