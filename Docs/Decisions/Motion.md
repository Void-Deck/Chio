# Motion

**Status:** Accepted by the user on 2026-11-28 for SwiftTUI 0.25.2. No component
carries motion yet; [Plan](../Plan.md) records delivery.

## Decision

Chio styles and examples may describe motion that SwiftTUI schedules, within
these rules. The rules come from an exhaustive audit of every Chio surface on
SwiftTUI 0.25.2. The audit recorded each candidate frame by frame on the
run-loop harness's virtual clock, with and without reduced motion.

- **Styles may carry value animation.** A body-returning style may add
  `.animation(_:value:)` keyed on a supplied value, such as focus, selection,
  enabled state or toggle state. It may also add an insertion-only `.transition`
  or an `.opacity` content transition. The style adds no state, task, timer, clock
  read or lifecycle effect. Repeating animations, `PhaseAnimator`, keyframe
  animators and `TimelineView` stay excluded from styles.
- **Animate presentation, not data.** Motion may move, reveal, scale or recolour
  supplied content. It must never interpolate between measured values in a way
  that shows a reading that was never observed. Passive views (`Waveform`,
  `HistoryChart`, `Sparkline`, `MeasurementGauge`, `DotMatrix`) stay passive;
  applications animate their window, scale or position by composition.
- **Fade in; never fade out.** In a terminal, neighbouring content closes up on
  the first frame of a removal, so a fading removal draws over it. Use
  `.asymmetric(insertion: .opacity, removal: .identity)` or no transition.
- **Use `.opacity` content transitions, not `.numericText`, for numbers.**
  Rolling digits pass through values that never existed: 9 to 10 shows "19", and
  1:00 to 0:59 shows "1:90".
- **Keep motion short and fixed.** Focus, highlight and state changes use
  `.easeOut` for 165 ms, which is five frames at SwiftTUI's 33 ms animation
  cadence. Use multiples of 33 ms.
- **Honour reduced motion.** `accessibilityReduceMotion`, `--reduce-motion`,
  `SWIFTTUI_REDUCE_MOTION` and stable or CI output all apply the end state at
  once. Chio adds no motion that bypasses them.
- **Don't animate theme changes.** Parts of the tree interpolate and others snap,
  and dark-to-light passes through low-contrast mid-grey.

## Evidence and limits

The audit captures, matrix and per-candidate verdicts are research artifacts
outside this repository. Focus animation is reliable only inside the style: an
application-side `.animation(_:value:)` keyed on focus state misses Tab traversal
when a layout modifier follows `.focused`.

SwiftTUI 0.25.2 cannot animate the following, so Chio does not attempt them:
- presented surfaces (palette sheet, prompts, alerts, toasts);
- data-backed `List` and `Table` rows (STUI-1376);
- `ScrollView` position;
- value-returning styles (links, spinners, scroll indicators, table headers);
- rich `Text` runs;
- colours baked into `Canvas` drawings.

Captures use hosted cell rasters, not a terminal emulator. 256- and 16-colour
terminals and SSH are not covered.
