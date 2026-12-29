# ChioMarkdown

ChioMarkdown provides [MarkdownView](Presentation/README.md) and the immutable
[MarkdownDocument](Domain/MarkdownDocument.swift) it consumes. Add the
`ChioMarkdown` product and import `ChioMarkdown`. The application constructs
`MarkdownDocument(source)` when content changes and retains it across rendering
and theme updates.

Parser and third-party AST types stay internal. The document has no application
persistence schema. Supported content includes headings, rich paragraphs, code,
lists, quotes, rules and aligned tables. Images display readable alt/source text
and HTML stays literal. Automatic highlighting supports Swift fences. Unknown,
unlabelled, oversized or parsing-budget-exhausted code stays plain.
See the [Markdown decision](../../Docs/Decisions/Markdown.md) for parsing bounds
and text normalization, and [MarkdownCodeTests](../../Tests/ChioTests/Markdown/Domain/MarkdownCodeTests.swift)
for syntax classification coverage.
