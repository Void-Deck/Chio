# Chio

**Beautiful terminal interfaces for Swift.**

*Chio* means attractive or pretty in Singlish. Chio is an opinionated, declarative
framework for polished terminal interfaces, built on [SwiftTUI](https://github.com/SwiftTUI/swift-tui).
Charm-inspired themes, searchable lists and checklists, form fields, file
selection, maps, dot matrices, and Markdown compose with native SwiftTUI views. SwiftTUI handles
rendering, layout, input, and focus.

[![Watch Chio's dashboard recording](Docs/Media/dashboard.png)](https://void-deck.github.io/Chio/)

[▶ Watch Chio in action](https://void-deck.github.io/Chio/) · [Examples and controls](Docs/Examples.md) · [0.4.0 release record](Docs/Releases/0.4.0.md)

## Development and stability

Chio is a **personal project built with Codex assistance and human curation**.
Codex contributes to implementation, tests, and documentation, while the human
maintainer guides the project's direction, design, and what to keep.

It is built primarily for personal use and shared for anyone who finds it useful.
We cannot vouch for its stability or suitability for production use. APIs and
behavior may change without notice. Automated tests cover specific workflows,
not every terminal, platform, or integration; evaluate it for your own needs
before relying on it.

## Build with Chio

The current source exports three products in one SwiftPM package.

| Component | SwiftPM product | Swift import |
| --- | --- | --- |
| Styles, controls, charts, search and file selection | `Chio` | `import Chio` |
| Geographic views, tile loading and map services | `ChioMaps` | `import ChioMaps` |
| Markdown documents, highlighting and views | `ChioMarkdown` | `import ChioMarkdown` |

[Module migration](Docs/Usage.md#module-migration) covers existing applications.

```swift
import SwiftTUI
import Chio

struct AgentsView: View {
    let agents: [Agent] // Your Identifiable model, with a stable ID and name.
    @State private var selection: Agent.ID?

    var body: some View {
        GroupBox("Agents") {
            SearchableList(agents, selection: $selection, searchText: \.name) {
                Text($0.name)
            }
        }
        .style(.default)
    }
}
```

One immutable style gives descendants consistent colors, spacing, surfaces and
focus styling. Start with `.default`, `.light`, `.btop` or `.opencode`, and customize
with `replacing(...)`. `Spacing.listRowVerticalInset` adds bounded padding around
Chio searchable-list and checklist rows; `.opencode` uses one cell per side.
Native list rows can apply the same value with ordinary padding.

The current API uses `ChioStyle`, `.style(...)` and `@Environment(\.chioStyle)`.
Former theme aliases are removed. The [0.2.0 release record](Docs/Releases/0.2.0.md)
owns migration and qualification evidence.
[API usage and recipes →](Docs/Usage.md)

## Try it

Requires **Swift 6.4+**, on **macOS 15+ or Linux**. Repository development and CI use
the **6.4 release compiler line** in [`.swift-version`](.swift-version); see
[compiler selection](Docs/Verification.md#repository-compiler-selection).
[Chio 0.4.0](https://github.com/Void-Deck/Chio/releases/tag/v0.4.0) is published at
`b9d188050cc1df0c214bcec7449e2ab8b3a4a707`. Install that immutable revision:

```swift
.package(url: "https://github.com/Void-Deck/Chio.git",
         revision: "b9d188050cc1df0c214bcec7449e2ab8b3a4a707")
```

Direct SwiftTUI dependencies for this published revision must use `exact: "0.27.0"`.
Resolve the manifest and lockfile together. Version-based Chio requirements remain
unsupported by the revision-pinned dependency graph.
[Migration and verification](Docs/Releases/0.4.0.md) describe the release and its limits.
From a checkout of `v0.4.0`:

```sh
swift run -c release chio-dashboard
```

Use arrows to navigate, `/` to filter, Enter to open a report, **Ctrl-K** for the
command palette, and `q` to quit. Release mode gives better interactive performance.
For true-color terminals over SSH, prefix the command with `COLORTERM=truecolor`.

Add `--choices`, `--text-entry`, `--feedback`, or `--files` to try a focused example.
Try world and street maps with locations and routes:

```sh
swift run -c release chio-maps --map street --route-demo
# Add --online to load neighboring OpenFreeMap tiles as you pan.
```

[Example controls and launch options →](Docs/Examples.md)

## Inspiration

- [Charm](https://charm.sh/), especially Lip Gloss, Bubbles, Huh, and Glamour —
  cohesive themes, expressive controls, forms, and polished terminal typography.
- [btop++](https://github.com/aristocratos/btop) — compact panels, meters, history
  graphs, and information-dense layouts in the compact metrics example.
- [OpenCode](https://opencode.ai/) — restrained surfaces, accent edges and breathing
  room, explored in the [appearance study](Docs/Examples.md#appearance-study).
- [gh-dash](https://www.gh-dash.dev/) — dense collections, contextual navigation,
  and list/detail workspaces.
- [Hunk](https://www.hunk.dev/) — readable diffs and keyboard-driven review flows;
  the reference for the example-only diff reader prototype.
- [MapSCII](https://github.com/rastapasta/mapscii) — terminal cartography, explored
  in the [map component](Docs/Usage.md#maps).

Chio adapts these ideas to native SwiftTUI composition and Swift APIs.

## Documentation

- [API usage](Docs/Usage.md) — styles and component recipes
- [Examples](Docs/Examples.md) — controls, screenshots, and SSH guidance
- [Design](Docs/Design.md) — architecture and interaction contracts
- [0.4.0 release and migration](Docs/Releases/0.4.0.md) · [Plan](Docs/Plan.md) · [Development checks](Docs/Verification.md#running-checks)

Code: [MIT License](LICENSE). Bundled map data retains its
[source licenses](Examples/Maps/Fixtures/Provenance.md).
