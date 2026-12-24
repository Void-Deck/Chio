# Chio showcase website

This is the source root of the public [Chio showcase](https://void-deck.github.io/Chio/).
It presents recorded terminal interactions, static theme previews, public API
fragments and matching launch commands. The
[package overview](../../README.md) retains the project's personal-software and
Codex-assisted development context, which the showcase also presents.

## Entry points and assets

`index.html` is the component/example catalog. `recordings.js` coordinates entry
selection, shared preview themes, URL history and explicit recording playback;
`site.css` styles that catalog. `appearance.html`, `appearance.js` and
`appearance.css` provide the separate style/size comparison.

Maps and DotMatrix lead the page as two featured views. Their wide terminal
previews reuse the approved recording stills; native links open the existing
catalog entries, where commands, playback and API details remain authoritative.
The rows stack on narrow screens. These featured stills retain their captured
appearance; the shared theme selector controls the catalog previews. The featured
DotMatrix introduction labels the component “Included in Chio 0.4.0”.

The catalog assembles 20 terminal recordings and 60 static previews across three themes from
`Docs/Media`. The pinned local player
and its upstream license stay in `vendor/asciinema-player`; its
[guide](vendor/asciinema-player/README.md) records player-specific limits.
The catalog distinguishes Chio views, styles for native SwiftTUI controls and
application-owned examples. Its browser state does not control a live terminal
application. Original recordings retain their captured theme changes even when
a different static-preview theme is selected.

The Views catalog includes public `DotMatrix` with its standalone `chio-matrix`
example. `recordings/dot-matrix.cast` and `recordings/dot-matrix.png` provide the
recording and fallback still; `recordings/themes/dot-matrix-{default,light,btop}.png`
provide static theme previews. Its command uses the same shared theme handling as
the other entries. Frame production, lettering, animation timing and interaction
belong to the example; the public view presents checked frames with inherited
dot styling. See the [component guide](../../Sources/Chio/DotMatrix/README.md) and
[example guide](../../Examples/DotMatrix/README.md).

The Views catalog also includes public `Waveform` with the standalone
`chio-waveform` example. `recordings/waveform.cast` and `recordings/waveform.png`
provide playback and fallback; `recordings/themes/waveform-{default,light,btop}.png`
provide shared theme previews. The example owns synthetic CPAP data, window
navigation, axes and counts; the public view presents the min/max envelope,
gaps and supplied events without clinical interpretation. See the
[component guide](../../Sources/Chio/Waveform/README.md) and
[example guide](../../Examples/Waveform/README.md).

The hero's “Now with Motion” badge opens Maps in the catalog. A matching
ribbon marks recordings that show SwiftTUI motion through Chio styles and views.
Chio 0.4.0 includes the refreshed gallery. See the
[published installation instructions](../Releases/0.4.0.md#installation-and-migration).
Tabs and Text entry sit under Native styles, with the same theme selector,
playback and downloads as the other entries. Timed instruments and Metrics
show larger reading changes, and the Waveform clip holds each glide at rest
before moving to the next window. The
[motion decision](../Decisions/Motion.md) describes the runtime and style contract.

## Assemble and preview

Run from the repository root with Bash and Python 3:

```sh
bash Scripts/docs/build-site.sh
python3 -m http.server 8000 --bind 127.0.0.1 --directory .build/site
```

Open `http://127.0.0.1:8000/` in a browser. Assembly recreates the generated
`.build/site` directory, copies source/media assets and gives owned CSS/JavaScript
content-hashed filenames. It does not build Swift examples or refresh recordings.
Keep edits in the source files, not the generated directory.

The [Pages workflow](../../.github/workflows/pages.yml) assembles relevant pull
requests and deploys relevant `main` changes. Preview assembly is distinct from
publication and verification of the published result.

## Verification and capture ownership

The [showcase verification contract](../Verification.md#demo-site) owns capture
commands, approved media replacement and browser checks. Refresh affected assets
from a verified release binary, inspect full recordings and logs, then retain only
the approved media. Capture tools live in `Scripts/docs`; their optional browser
and rendering dependencies are documented in that contract.

Check assembly plus playback, seeking, theme/command/snippet agreement, related
navigation, featured-entry links, URL history, focus, narrow layouts and
script-free/missing-asset fallbacks. HTML and browser behavior need separate
checks beyond the Markdown link gate. Recordings demonstrate specific fixture workflows and captured
terminal sizes; they do not prove current live integrations, every platform,
terminal emulator or SSH configuration.
