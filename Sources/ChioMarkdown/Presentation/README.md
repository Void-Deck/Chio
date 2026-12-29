# MarkdownView

[MarkdownView](MarkdownView.swift) composes a retained document from
[ChioMarkdown](../README.md) into native terminal views. Supply vertical
scrolling with `SwiftTUI` and styling with `Chio`.

```swift
ScrollView {
    MarkdownView(document)
        .codeHighlighting(.automatic)
}
.style(.default)
```

Code and tables use native horizontal scrolling where needed. Syntax paint uses
`ChioStyle.syntax`. Use `.codeHighlighting(.plain)` to suppress paint while
preserving source text, installed link actions and native scroll identity.

The basic initializer shows readable link labels and destinations. Use
`MarkdownView(document, openLink: OpenLinkAction { destination in ... })` to
enable native links. The application handles schemes, relative paths and
fragments. Return false for an unhandled destination to end the action without
invoking another opener.

Native focus and scrolling control traversal and reveal. Table body links can
activate. Headers keep their readable plain fallback, and disabled links retain
native disabled behavior.

[Render tests](../../../Tests/ChioTests/Markdown/Presentation/MarkdownViewRenderTests.swift)
cover document rendering, and
[link tests](../../../Tests/ChioTests/Markdown/Presentation/MarkdownLinkTests.swift)
cover link actions. The [code](../../../Tests/ChioTests/Markdown/Presentation/MarkdownInteractionTests.swift)
and [table](../../../Tests/ChioTests/Markdown/Presentation/MarkdownTableInteractionTests.swift)
interaction suites exercise native scrolling and focus.
