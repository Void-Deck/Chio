# Motion

**Status:** Accepted by the user on 2026-11-28 for SwiftTUI 0.25.2, including the
indicator-travel and DotMatrix rules below. Style motion is delivered as described
under "Delivered style motion"; [Plan](../Plan.md) tracks adoption.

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
- **What "style-owned timing" means.** A style may hand SwiftTUI one fixed curve
  and duration. It must not add `.delay`, `.speed`, `.repeatCount` or
  `.repeatForever`, completion callbacks, tasks, clocks or timers. SwiftTUI
  schedules every frame.
- **Animate presentation, not data.** Motion may move, reveal, scale or recolour
  supplied content. It must never state or plot a value that was never observed.
  Indicator travel, below, is the one deliberate exception:
  - **Data traces never interpolate.** A plotted sample or series (`Waveform`,
    `HistoryChart`, `Sparkline`) never morphs between supplied values.
    Applications may animate the *viewport* instead: the time window, scale bounds
    or reveal clip. Then every drawn point is still a supplied sample.
  - **Indicators may travel; numbers may not.** A single indicator that shows one
    current reading (a `MeasurementGauge` needle or bar, a determinate progress
    fill) may travel from the previous reading to the new one. Any number, label
    or accessibility value that states the reading changes at once to the new
    value, never through the intermediate ones.
  - **DotMatrix behaves like a display.** It shows exactly the frame it is
    given and never blends between frames. Animation on a matrix is driven by the
    application supplying each frame at its own cadence. That includes scrolling:
    a matrix moves within a clipped viewport only by positions the application
    supplies, a whole LED at a time, never by an interpolated offset.
  - Passive views stay passive. Their motion comes from application composition,
    such as an `Animatable` wrapper, never from timers inside the view.
- **Fade in; never fade out.** In a terminal, neighbouring content closes up on
  the first frame of a removal, so a fading removal draws over it. Use
  `.asymmetric(insertion: .opacity, removal: .identity)` or no transition. An
  `.opacity` content transition is different: it cross-fades old and new text in
  the same cells, so nothing closes up underneath it, and it is allowed.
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

## Delivered style motion

### Motion constant

Every style animation uses one internal constant, `ChioMotion.standard`:
`Animation.easeOut(duration: .milliseconds(165))`, which is five frames at
SwiftTUI's 33 ms animation cadence. It lives in
`Sources/Chio/Style/Presentation/ChioMotion.swift`, is internal, and is not
configurable.

### Animated values per style

| Style | Value animated | What eases | What switches at once |
|---|---|---|---|
| `ChioButtonStyle` | `focusActive`, `isEnabled` | focus surface and foreground colours; disabled dimming | the focus rail glyph, which fades with `.contentTransition(.opacity)` |
| `ChioTextFieldStyle` | `focusActive`, `isEnabled` | focus ring/surface colours; disabled dimming | rail glyph (opacity content transition) |
| `ChioTextEditorStyle` | `focusActive` | focus ring/surface colours | rail glyph (opacity content transition) |
| `ChioToggleStyle` | `focusActive`, `isEnabled`, `isOn` | focus colours; the on/off indicator colour, muted to success | the `[ ]`/`[✓]` glyph, with **no** content transition |
| `ChioPickerStyle` | `focusActive`, `isEnabled`, `selectedIndex` | focus colours; the selected label fades in with `.contentTransition(.opacity)` | the `▸` marker position |
| `ChioSliderStyle` | `focusActive`, `isEnabled` | focus colours | thumb position (value is not animated) |
| `ChioStepperStyle` | `focusActive`, `isEnabled` | focus colours | the value (application-owned; not animated) |
| `ChioDisclosureGroupStyle` | header `focusActive`, `isEnabled` | header focus surface and rail colours | expansion: content height and children appear at once |
| `ChioTabViewStyle` | strip `selectedIndex` and focus/cursor state | selected and focused tab colours | bold weight and the `─`/`━` rule glyph |
| `ChioPaletteStyle` | the selected row ID | row highlight surface | palette presentation and dismissal (upstream-owned) |

These are **not** animated: `isPressed` (a keyboard press lasts one frame),
disclosure expansion, presented surfaces, theme changes, slider and stepper
values, and any data-bearing text.

The button, text field and text editor express focus through their existing
border paint. Their styles have no separate focus-rail glyph or focus-dependent
fill. The button changes label paint when enabled state changes.

## Evidence and limits

The audit captures and its full matrix are research artifacts outside this
repository. It found 141 motion opportunities:
- 30 a style could carry;
- 45 that applications could compose;
- 32 not recommended, mostly misleading data motion, fading removals and rolling
  digits;
- 33 blocked upstream;
- 1 with no motion opportunity.

Focus animation is reliable only inside the style: an
application-side `.animation(_:value:)` keyed on focus state misses Tab traversal
when a layout modifier follows `.focused`.

SwiftTUI 0.25.2 cannot animate the following, so Chio does not attempt them.
The list is not exhaustive; it records what the audit found blocked:
- presented surfaces (palette sheet, prompts, alerts, toasts);
- data-backed `List` and `Table` rows (STUI-1376);
- `ScrollView` position;
- value-returning styles (links, spinners, scroll indicators, table headers);
- rich `Text` runs;
- colours baked into `Canvas` drawings;
- disclosure content height growing and shrinking;
- paint drawn inside a `GeometryReader`, such as GroupBox border titles and the
  StatusBar separator;
- native `List` row focus chrome;
- an `Animatable` view inside a `SliderStyle` body, which draws one value behind.
  The root cause is unknown, and it needs an upstream reproduction.

Captures use hosted cell rasters, not a terminal emulator. 256- and 16-colour
terminals and SSH are not covered.
