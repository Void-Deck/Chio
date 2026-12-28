# Native command palette

**Status:** Accepted; shipped in 0.1.0. These contracts remain current.

Style the native palette and keep application commands and presentation sequencing with the application.

## Command palette

`ChioPaletteStyle` styles native `paletteSheet`; apply the theme outside the
declaration. Applications register actions through native `Panel`, `keyCommand`
and `paletteCommand`, without a Chio registry or coordinator.

Fuzzy filtering preserves stable command IDs. The native editor keeps editing
focus while arrows/Tab move selection; Return activates natively and Escape
dismisses. Disabled commands remain visible/inert; unmatched queries show feedback.
A bounded window reveals selection. SwiftTUI 0.27.0 caps the dropdown viewport at
20 rows. The command list has `min(16, max(8, terminalHeight - 4)) - 7` lines,
up to nine, and retains the keyboard help row. Names take priority. At terminal
heights of 26 or more, descriptions appear only when every match fits in two rows
per command. Filtering can reveal descriptions as the result set shrinks.
`initialQuery` seeds each opening. Resolved editor bindings prevent
reopening from activating earlier-lifetime state.

The dashboard queues an action until native presentation becomes false, allowing
focus restoration before launching a form/report. Replacing palette with cover in
the same frame would capture departing palette focus. Opening batches may precede
the first palette frame: a bounded adapter carries simple text/backspace and
Escape, consuming navigation/Return and blocking background shortcuts until native
focus arrives. This is not general event replay. Dropdown surface/divider remain
native chrome; pinned `sheetStyle` cannot style that container.

On SwiftTUI 0.25.2, the native palette with 500 command-contributing panels
also exceeds 100 ms to open and filter on the ChioPerf surface. The command
contributions are resolved in the background view and absorbed by
`paletteSheet`. The bounded row window controls palette row construction.
Chio uses the same ranked results for rendering and selection observation in
each body evaluation. Input handlers still match against the live query.

## Implementation and verification

- [ChioPaletteStyle.swift](../../Sources/Chio/CommandPalette/Presentation/ChioPaletteStyle.swift)
- [ChioPaletteStyleTests.swift](../../Tests/ChioTests/CommandPalette/Presentation/ChioPaletteStyleTests.swift)
