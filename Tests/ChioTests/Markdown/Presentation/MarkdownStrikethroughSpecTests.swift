import Chio
import ChioMarkdown
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

/// Spec tests for `~~text~~` and `~text~` in Markdown, seen as styles on the rendered cells.
@MainActor
struct MarkdownStrikethroughSpecTests {
    @Test("Only the old price is struck through, and its tildes are not shown", arguments: ["~~", "~"])
    func oldPrice(tildes: String) throws {
        let surface = rendered("Park entry is \(tildes)480 THB\(tildes) **360 THB** today.").rasterSurface

        #expect(surface.lines.contains { $0.contains("Park entry is 480 THB 360 THB today.") })
        #expect(try cells(of: "480 THB", in: surface).allSatisfy { $0.isStruck })
        for unchanged in ["Park entry is", "360 THB", "today."] {
            #expect(try !cells(of: unchanged, in: surface).contains { $0.isStruck }, "\(unchanged)")
        }
    }

    @Test("Strikethrough keeps the bold, italic or code style around or inside it",
          arguments: ["**~~480 THB~~**", "~~**480 THB**~~", "*~~480 THB~~*", "~~*480 THB*~~", "~~`480 THB`~~"])
    func combinedStyles(source: String) throws {
        let price = try cells(of: "480 THB", in: rendered(source).rasterSurface)
        let colors = ChioStyle.default.colors

        #expect(price.allSatisfy { $0.isStruck })
        #expect(price.allSatisfy { $0.style?.emphasis.contains(.bold) == source.contains("**") })
        #expect(price.allSatisfy { $0.style?.emphasis.contains(.italic) == (source.contains("*") && !source.contains("**")) })
        #expect(price.allSatisfy { ($0.style?.backgroundColor == colors.selectedSurface) == source.contains("`") })
    }

    @Test("Strikethrough works in every place that holds rich text", arguments: [
        "- ~~480 THB~~ 360 THB",
        "1. Tickets\n   - ~~480 THB~~ 360 THB",
        "> ~~480 THB~~ 360 THB",
        "# ~~480 THB~~ 360 THB",
        "| Entry |\n| --- |\n| ~~480 THB~~ 360 THB |",
        "[~~480 THB~~ 360 THB](tickets.md)",
    ])
    func containers(source: String) throws {
        let surface = rendered(source).rasterSurface

        #expect(try cells(of: "480 THB", in: surface).allSatisfy { $0.isStruck })
        #expect(try !cells(of: "360 THB", in: surface).contains { $0.isStruck })
    }

    @Test("An active link can hold struck text, or be struck as a whole, and stays one link",
          arguments: ["[~~480 THB~~ 360 THB](tickets.md)", "~~[480 THB](tickets.md)~~ 360 THB"])
    func activeLink(source: String) throws {
        let frame = rendered(source, openLink: OpenLinkAction { _ in true })
        let oldPrice = try cells(of: "480 THB", in: frame.rasterSurface)

        #expect(oldPrice.allSatisfy { $0.isStruck })
        #expect(oldPrice.allSatisfy { $0.hyperlink == "tickets.md" && $0.style?.underlineStyle != nil })
        #expect(try !cells(of: "360 THB", in: frame.rasterSurface).contains { $0.isStruck })
        #expect(frame.semanticSnapshot.focusRegions.filter { $0.focusInteractions == .activate }.count == 1)
    }

    @Test("A table header shows the plain words, because native headers take plain labels")
    func tableHeader() throws {
        let surface = rendered("| ~~Old price~~ |\n| --- |\n| 480 THB |").rasterSurface

        #expect(try !cells(of: "Old price", in: surface).contains { $0.isStruck })
        #expect(!surface.lines.contains { $0.contains("~") })
    }

    @Test("Tildes that do not mark strikethrough leave the text plain", arguments: [
        "Entry is ~480 THB or ~13 USD today",
        "Type `~~480 THB~~` to strike a price",
        "Entry \\~\\~480 THB\\~\\~ today",
        "```\n~~480 THB~~\n```",
        "~~~\n480 THB\n~~~",
    ])
    func otherTildes(source: String) throws {
        #expect(try !cells(of: "480 THB", in: rendered(source).rasterSurface).contains { $0.isStruck })
    }

    @Test("A long struck phrase of wide characters stays struck on every wrapped line")
    func wrappedWideCharacters() throws {
        let surface = rendered("~~睡眠時無呼吸の記録~~ 完了", width: 10).rasterSurface
        let glyphs = surface.cells.flatMap { $0 }.filter { $0.spanWidth == 2 }

        #expect(surface.lines.filter { !$0.allSatisfy { $0 == " " } }.count > 1)
        #expect(String(glyphs.map(\.character)) == "睡眠時無呼吸の記録完了")
        #expect(glyphs.dropLast(2).allSatisfy { $0.isStruck })
        #expect(!glyphs.suffix(2).contains { $0.isStruck })
    }

    @Test("Striking a price in a document that is already on screen updates the screen")
    func editedDocument() throws {
        let page = Page(document: MarkdownDocument("Entry 480 THB"))
        let harness = try RunLoopTestHarness(size: CellSize(width: 40, height: 6)) {
            MarkdownView(page.document).style(.default)
        }
        defer { harness.shutdown() }
        #expect(try !cells(of: "480 THB", in: harness.frame).contains { $0.isStruck })

        page.document = MarkdownDocument("Entry ~~480 THB~~")
        try harness.render()
        #expect(try cells(of: "480 THB", in: harness.frame).allSatisfy { $0.isStruck })

        page.document = MarkdownDocument("Entry 480 THB")
        try harness.render()
        #expect(try !cells(of: "480 THB", in: harness.frame).contains { $0.isStruck })
    }

    private func rendered(_ source: String, width: Int = 60, openLink: OpenLinkAction? = nil) -> RenderSnapshot {
        let document = MarkdownDocument(source)
        let view = if let openLink { MarkdownView(document, openLink: openLink) } else { MarkdownView(document) }
        return DefaultRenderer().render(view.style(.default), proposal: ProposedSize(width: width, height: 12))
    }

    /// The cells that show `text` on one line. The blank second half of a wide character is left out.
    private func cells(of text: String, in surface: RasterSurface) throws -> [RasterCell] {
        let matches = surface.cells.compactMap { row in
            let glyphs = row.filter { $0.spanWidth > 0 }
            return glyphs.map(\.character).firstRange(of: Array(text)).map { Array(glyphs[$0]) }
        }
        return try #require(matches.first, "\(text) is not visible in:\n\(surface.lines.joined(separator: "\n"))")
    }

    private final class Page {
        var document: MarkdownDocument

        init(document: MarkdownDocument) {
            self.document = document
        }
    }
}

private extension RasterCell {
    var isStruck: Bool { style?.strikethroughStyle != nil }
}
