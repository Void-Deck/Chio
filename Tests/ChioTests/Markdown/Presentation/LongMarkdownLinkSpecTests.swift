import Chio
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

/// Links in a long document take focus while they are on screen, wherever the reader has scrolled to.
@MainActor
@Suite(.serialized)
struct LongMarkdownLinkSpecTests {
    @Test("Every link can be reached with Tab and Shift-Tab, and opened, as scrolling brings it on screen")
    func linksOnScreen() throws {
        let reader = ReportReader(LongReport(proseNights: 1...5).document)
        let page = ReportReader.page(reader.document, width: 39)
        let screen = try RunLoopTestHarness(size: CellSize(width: 40, height: 14)) { reader.view }
        defer { screen.shutdown() }

        /// The links in rows of cells, top to bottom. No link in this report is split over two rows.
        func links(in rows: some Sequence<[RasterCell]>) -> [String] { rows.flatMap { Set($0.compactMap(\.hyperlink)).sorted() } }

        /// Tabs through the visible links and back, opens each on the way, and returns them.
        func visitLinks() throws -> [String] {
            let offset = reader.offset.y
            let visible = links(in: page.cells[offset..<offset + 14])
            for link in visible {
                try screen.press(KeyPress(.tab))
                #expect(screen.focusedLink == link, "Tab at offset \(offset)")
                try screen.press(KeyPress(.return))
                #expect(reader.opened.last == link)
            }
            // The next stop is not a link, and links outside the screen do not pull it there.
            try screen.press(KeyPress(.tab))
            #expect(screen.focusedLink == nil, "Tab after the last visible link at offset \(offset)")
            for link in visible.reversed() {
                try screen.press(KeyPress(.tab, modifiers: .shift))
                #expect(screen.focusedLink == link, "Shift-Tab at offset \(offset)")
                try screen.press(KeyPress(.return))
                #expect(reader.opened.last == link)
            }
            // This leaves the focus on the report itself, ready to scroll.
            try screen.press(KeyPress(.tab, modifiers: .shift))
            #expect(screen.focusedLink == nil, "Shift-Tab before the first visible link at offset \(offset)")
            #expect(reader.offset.y == offset)
            return visible
        }

        // A page is one row less than the viewport.
        let end = page.size.height - 14
        let pageCount = (end + 12) / 13
        var visited = try visitLinks()
        for _ in 1...pageCount {
            try screen.press(KeyPress(.pageDown))
            visited += try visitLinks()
        }
        #expect(reader.offset.y == end)
        for _ in 1...pageCount {
            try screen.press(KeyPress(.pageUp))
            visited += try visitLinks()
        }
        #expect(reader.offset.y == 0)
        #expect(Set(visited) == Set(links(in: page.cells)))
        #expect(Set(visited).count == 15)
        // One Return opened one link.
        #expect(reader.opened.count == visited.count * 2)
    }

    // Unlike links in text, code blocks and tables are Tab stops while they are off screen.
    @Test("Tab brings each table on screen and reaches the link in it, and Shift-Tab brings the tables back in turn")
    func tables() throws {
        let nights = 1...6
        let reader = ReportReader(LongReport(nights: nights).document)
        let screen = try RunLoopTestHarness(size: CellSize(width: 40, height: 14)) { reader.view }
        defer { screen.shutdown() }

        // Each night has at most three links, a code block and a table.
        for night in nights {
            for _ in 1...5 where screen.focusedLink != "table-\(night).md" { try screen.press(KeyPress(.tab)) }
            #expect(screen.focusedLink == "table-\(night).md")
            try screen.press(KeyPress(.return))
            #expect(reader.opened.last == "table-\(night).md")
        }
        for night in nights.reversed() {
            for _ in 1...5 where !screen.showsTable(night) { try screen.press(KeyPress(.tab, modifiers: .shift)) }
            #expect(screen.showsTable(night), "Night \(night) is not on screen:\n\(screen.lines.joined(separator: "\n"))")
        }
    }
}

private extension RunLoopTestHarness {
    /// The destination of the link that is painted as focused.
    var focusedLink: String? {
        frame.cells.joined().first {
            $0.hyperlink != nil && $0.style?.backgroundColor == ChioStyle.default.colors.selectedSurface
        }?.hyperlink
    }

    func showsTable(_ night: Int) -> Bool {
        lines.contains { $0.contains("│ Night \(night) │ Hours │") }
    }
}
