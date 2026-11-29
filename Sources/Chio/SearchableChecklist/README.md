# SearchableChecklist

`SearchableChecklist<Item, RowContent>` presents searchable multiple choice with
persistent checkmarks and native row focus. Items need stable, unique IDs, with
`Item: Identifiable` and `Item.ID: Sendable`.

## Use

Import `Chio` and `SwiftTUI`. Keep checked IDs in an application-owned set binding:

```swift
SearchableChecklist(items, selection: $selectedIDs,
                    searchText: \.name, isEnabled: \.isAvailable) { item in
    Text(item.name)
}
.filtering(.fuzzy)
.style(.default)
```

The initializer accepts a random-access collection, optional `query:` binding,
`prompt:` string and `isEnabled:` predicate. Eligibility defaults to true.
Omit `query:` for native component-owned search state. Fuzzy matching is the
default; `.filtering(.substring)` preserves source order.

## Membership and interaction

Filtering never changes the checked set. Hidden, removed and already-checked
disabled IDs remain bound; displayed counts distinguish hidden and unavailable
checks. Only visible, enabled IDs can toggle in either direction. Applications
own selection limits, validation, stale-ID removal, reset and submission.

Arrows move native focus, skipping disabled choices that remain visible with an
Unavailable label. Space or Return toggles an enabled row. Focus is independent
of membership and may change when rows reorder. Return from search requests
results focus only when an enabled result exists. Escape clears the query and
uses the same eligibility check. Without an enabled result, search keeps editing
focus and accepts later input. Unmodified input during a valid handoff is consumed
until focus arrives, preventing stale-row toggles.

Rows are passive views; place editors and buttons outside the checklist.
`.onResultKeyPress(perform:)` scopes application shortcuts to results. The binding
adapter reads retained query/membership at dispatch and honors rejected or
transformed writes. Eligibility uses the current rendered source; it cannot
promise freshness for source changes that have not rendered.

The inherited Chio style supplies colors, native control treatment and whole-row
insets. Native layout and scrolling remain authoritative. See the accepted
[membership contract](../../../Docs/Decisions/SearchableSelection.md#searchable-multiple-choice).

## Layout limits

The results pane offers a one-cell ideal height and expands to the height its
parent provides. This bounds SwiftTUI's ideal-size probe, so the native list
builds only about a viewport of rows. Under an explicit vertical `fixedSize`
or another intrinsic-height composition, the pane is one cell tall. It shows
one cell of one result row, so row padding, a theme row inset or tall content
can leave only blank space or clip the row label. Give the checklist a finite height
instead. See [searchable collection measurement](../../../Docs/Decisions/NativeIntegration.md#searchable-collection-measurement).

## Source and verification

- [SearchableChecklist.swift](Presentation/SearchableChecklist.swift) owns composition and binding admission.
- [ChecklistSelection.swift](Domain/ChecklistSelection.swift) owns the pure membership transition.
- [SearchFilter.swift](../Search/Domain/SearchFilter.swift) supplies shared filtering choices.
- [SearchableChecklistTests](../../../Tests/ChioTests/SearchableChecklist/Presentation/SearchableChecklistTests.swift) covers interaction and authoritative membership.
- [SearchableChecklistRenderTests](../../../Tests/ChioTests/SearchableChecklist/Presentation/SearchableChecklistRenderTests.swift) covers checkmarks, counts, disabled/empty states and styles.
- [ChecklistSelectionTests](../../../Tests/ChioTests/SearchableChecklist/Domain/ChecklistSelectionTests.swift) covers membership admission.

See [Usage](../../../Docs/Usage.md#multiple-choices) and
[Verification](../../../Docs/Verification.md) for recipes and current checks.
