# ChioPerf

ChioPerf measures synthetic Chio scenes in a release executable target. Run it on
a quiet Mac from the repository root with the pinned Swift toolchain:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export DYLD_FRAMEWORK_PATH="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/Library/Frameworks"
swift build --disable-sandbox --build-system native --force-resolved-versions -c release --product ChioPerf
.build/release/ChioPerf --output .build/chio-perf/main.json
```

The framework path lets the executable load Xcode's Swift Testing framework,
which SwiftTUITestSupport links. ChioPerf writes JSON and a Markdown summary next
to it. To do a smoke run, add `--runs 1` or `--scenario searchable-list` (an ID prefix).
Record the source revision separately if there are local changes to Chio,
SwiftTUI or the workloads. The JSON records the checkout's HEAD and SwiftTUI pin.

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
timing. The initial measurement covers construction through the return of the
harness initializer, including any presentation work due at the initial instant.
The interaction measurement covers the complete scripted sequence and its
scheduled frames. Key dispatch and each due wake go through the native run loop.
The runner checks the resulting raster for the intended response.

SwiftTUI supplies the virtual clock, scheduler, and presentation count. ChioPerf
uses `ContinuousClock` around harness operations, the same monotonic clock used by
upstream's TermUIPerf driver. The upstream harness can drain multiple frames in
a single call and does not attach the hosted profiler's per-frame sink. The
frame-step measurement is the elapsed time of every harness call that actually
presented a frame, including dispatch for key calls. JSON reports how many calls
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
asynchronous work time to run and presents only invalidated frames. Readiness and
pan wall latency include that polling delay. Asynchronous task interleaving can
vary the number of intermediate frames between samples even though each count
is exact. Map work allowances do not represent latency.

JSON schema 1 reports raw frame and wake counts per measured run. Latency
summaries report median and nearest-rank p95. Markdown sorts by the largest median
of initial, ready and interaction latency. Findings are advisory. The thresholds
are initial and ready p95 above 100 ms, interaction p95 above 16 ms, frame-step
p95 above 8 ms, and any pending idle wake. These are local raster measurements.
They exclude terminal writes, SSH, input decoding and emulator latency.

## Baseline workflow

```sh
bash Scripts/perf/run-baseline.sh BASELINE_COMMIT .build/chio-perf/baseline.json
.build/release/ChioPerf --output .build/chio-perf/current.json --compare .build/chio-perf/baseline.json
```

The script copies this harness into a temporary detached worktree under
`.build/perf-baseline`, using a disposable repository that shares source objects
read-only. Cleanup removes the temporary checkout and its registration. The
baseline needs the SwiftTUI run-loop Testing SPI and compatible public Chio APIs
for the components it has. A guarded component with no matching source file is
skipped and listed by name in both outputs. API incompatibilities in remaining
components surface as build errors, preserving the baseline's dependency pin.

Comparison reports every increase above 20% in matched medians and all observed
count-set changes. It reports missing or changed workloads separately. Run both
revisions on the same machine with comparable load. One-minute load above 1.5 per
logical core produces a warning in the report.
