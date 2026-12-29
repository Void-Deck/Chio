import Chio
import ChioMarkdown
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

/// Scrolling a long document must show the same rows, move by the same amounts and end in the same place
/// however its layout is done.
///
/// Two references give the expected result. The document drawn outside a scroll view gives the rows.
/// A blank page of the same height in a native scroll view gives the offsets and the scroll indicator.
@MainActor
@Suite(.serialized)
struct LongMarkdownScrollingSpecTests {
    @Test("Keys, wheel, track and jumps show the right rows all the way down and back")
    func scrolling() throws {
        let screens = try ScrolledScreens(LongReport(nights: 1...8).document, size: CellSize(width: 40, height: 14))
        defer { screens.shutdown() }

        for _ in 1...4 { try screens.press(.pageDown) }
        for _ in 1...8 { try screens.press(.arrowDown) }
        for _ in 1...10 { try screens.press(.arrowUp) }
        for _ in 1...4 { try screens.press(.pageUp) }
        #expect(screens.reader.offset.y == 0)

        // Straight to the end, over blocks that were never on screen, then up through them.
        try screens.press(.end)
        let end = screens.reader.offset.y
        #expect(end == screens.page.size.height - 14)
        while screens.reader.offset.y > 0 { try screens.press(.pageUp) }
        while screens.reader.offset.y < end { try screens.press(.pageDown) }
        try screens.press(.home)
        try screens.press(.end)
        #expect(screens.reader.offset.y == end)

        for deltaY in [-3, -40, 7, 90, -200] { try screens.scrollWheel(by: deltaY) }
        // The application moves the position, then the reader drags the scroll indicator.
        for offset in [end / 2, 3, end - 5, end / 3] { try screens.jump(to: offset) }
        try screens.dragTrack(from: 0, to: 9)
        try screens.dragTrack(from: 9, to: 4)
    }

    @Test("A new width in the middle of the document keeps the offset and wraps every row again")
    func changedWidth() throws {
        let screens = try ScrolledScreens(LongReport(nights: 1...8).document, size: CellSize(width: 40, height: 14))
        defer { screens.shutdown() }
        try screens.jump(to: screens.page.size.height / 2)

        for width in [26, 60, 40] {
            try screens.resize(to: CellSize(width: width, height: 14))
            try screens.press(.arrowDown)
            try screens.press(.pageUp)
        }
        try screens.press(.end)
        // The wider document is shorter, so the last offset is no longer valid there.
        try screens.resize(to: CellSize(width: 60, height: 14))
        try screens.press(.pageUp)
    }

    @Test("A new document in the middle of reading shows its own rows, longer, shorter or changed above the reader")
    func changedDocument() throws {
        let screens = try ScrolledScreens(LongReport(nights: 1...8).document, size: CellSize(width: 40, height: 14))
        defer { screens.shutdown() }
        try screens.jump(to: screens.page.size.height / 2)

        for nights in [1...10, 3...8, 1...3, 1...8] {
            try screens.show(LongReport(nights: nights).document)
            try screens.press(.pageUp)
            try screens.press(.end)
        }
    }

    @Test("Every frame after a scroll key is a correct one, also while more keys are waiting")
    func everyFrame() async throws {
        let document = LongReport(nights: 1...8).document
        let page = ReportReader.page(document, width: 39)
        let end = page.size.height - 14
        let recorder = HostedFrameRecorder()
        var frames: [SemanticHostFrame] = []
        let surface = HostedRasterSurface(surfaceSize: CellSize(width: 40, height: 14), appearance: .fallback) { frame in
            frames.append(frame)
            recorder.receive(frame)
        }
        let session = try HostedSceneSession(for: ReportApp(document: document), sceneID: "report", surface: surface)
        let run = Task { try await session.start() }
        defer { session.stop() }
        _ = try await recorder.wait(description: "the top of the report") { $0.reportOffset == 0 }

        // A page is one row less than the viewport.
        let steps: [([KeyEvent], Int)] = [
            ([.arrowDown], 1), ([.pageDown], 14), ([.pageDown], 27), ([.pageUp], 14), ([.end], end), ([.arrowUp], end - 1),
            ([.pageUp], end - 14), ([.home], 0), (Array(repeating: .pageDown, count: 9), 117), ([.end, .home, .end], end),
            (Array(repeating: .pageUp, count: 5), end - 65), ([.home], 0),
        ]
        for (keys, offset) in steps {
            session.send(keys.map { .key($0) })
            _ = try await recorder.wait(description: "offset \(offset) after \(keys)") { $0.reportOffset == offset }
        }
        session.stop()
        #expect(try await run.value == .inputEnded)

        #expect(frames.count > steps.count)
        for frame in frames {
            let offset = try #require(frame.reportOffset)
            let isCorrect = zip(frame.raster.cells, page.cells[offset..<offset + 14]).allSatisfy { Array($0.dropLast()) == $1 }
            #expect(isCorrect, """
                Frame \(frame.sequence), at offset \(offset), does not show that part of the report:
                \(frame.raster.lines.joined(separator: "\n"))
                """)
        }
    }

    @Test("Outside a scroll view the document shows all its blocks, one blank row apart", arguments: [39, 24])
    func naturalHeight(width: Int) {
        let report = LongReport(nights: 1...8)
        let page = ReportReader.page(report.document, width: width)

        let separateBlocks = report.blocks.map { block in
            let lines = ReportReader.page(MarkdownDocument(block), width: width).lines
            return lines.map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let rows = Array(separateBlocks.joined(separator: [""]))
        #expect(page.lines.map { $0.trimmingCharacters(in: .whitespaces) } == rows)
    }
}

/// The report in a scroll view, next to a blank page of the same height that gets the same input.
/// Every step checks the report's screen.
@MainActor
private final class ScrolledScreens {
    let reader: ReportReader
    private(set) var page: RasterSurface
    private let blank: BlankPage
    private let reportScreen: RunLoopTestHarness<AnyView>
    private let blankScreen: RunLoopTestHarness<AnyView>
    private var size: CellSize

    init(_ document: MarkdownDocument, size: CellSize) throws {
        let reader = ReportReader(document)
        // The scroll indicator takes the last column.
        let page = ReportReader.page(document, width: size.width - 1)
        let blank = BlankPage(height: page.size.height)
        self.reader = reader
        self.page = page
        self.blank = blank
        self.size = size
        reportScreen = try RunLoopTestHarness(size: size) { AnyView(reader.view) }
        blankScreen = try RunLoopTestHarness(size: size) { AnyView(blank.view) }
        try checkScreen("first frame", at: #_sourceLocation)
    }

    func shutdown() {
        reportScreen.shutdown()
        blankScreen.shutdown()
    }

    func press(_ key: KeyEvent, at location: SourceLocation = #_sourceLocation) throws {
        for screen in [reportScreen, blankScreen] { try screen.press(KeyPress(key)) }
        try checkScreen("\(key)", at: location)
    }

    func scrollWheel(by deltaY: Int, at location: SourceLocation = #_sourceLocation) throws {
        for screen in [reportScreen, blankScreen] {
            try screen.send(MouseEvent(kind: .scrolled(deltaX: 0, deltaY: deltaY), location: .cellFallback(CellPoint(x: 2, y: 2))))
        }
        try checkScreen("wheel by \(deltaY)", at: location)
    }

    func dragTrack(from start: Int, to end: Int, at location: SourceLocation = #_sourceLocation) throws {
        let steps: [(MouseEvent.Kind, Int)] = [(.down(.primary), start), (.dragged(.primary), end), (.up(.primary), end)]
        for (kind, y) in steps {
            for screen in [reportScreen, blankScreen] {
                try screen.send(MouseEvent(kind: kind, location: .cellFallback(CellPoint(x: size.width - 1, y: y))))
            }
        }
        try checkScreen("track drag from row \(start) to \(end)", at: location)
    }

    func jump(to offset: Int, at location: SourceLocation = #_sourceLocation) throws {
        reader.offset.y = offset
        blank.offset.y = offset
        for screen in [reportScreen, blankScreen] { try screen.render() }
        try #require(reader.offset.y == offset, sourceLocation: location)
        try checkScreen("jump to \(offset)", at: location)
    }

    func resize(to size: CellSize, at location: SourceLocation = #_sourceLocation) throws {
        self.size = size
        updateExpectedPage(reader.document)
        for screen in [reportScreen, blankScreen] { try screen.resize(to: size) }
        try checkScreen("width \(size.width)", at: location)
    }

    func show(_ document: MarkdownDocument, at location: SourceLocation = #_sourceLocation) throws {
        reader.document = document
        updateExpectedPage(document)
        for screen in [reportScreen, blankScreen] { try screen.render() }
        try checkScreen("new document", at: location)
    }

    private func updateExpectedPage(_ document: MarkdownDocument) {
        page = ReportReader.page(document, width: size.width - 1)
        blank.height = page.size.height
    }

    /// Ends the test at the first wrong screen, because every later step starts from it.
    private func checkScreen(_ step: String, at location: SourceLocation) throws {
        try #require(reader.offset == blank.offset, "Offset after \(step)", sourceLocation: location)
        let hasRightIndicator = reportScreen.frame.cells.map(\.last) == blankScreen.frame.cells.map(\.last)
        try #require(hasRightIndicator, "Scroll indicator after \(step)", sourceLocation: location)
        let firstRow = min(reader.offset.y, page.size.height - size.height)
        let expected = page.cells[firstRow..<firstRow + size.height]
        let wrongRow = zip(reportScreen.frame.cells, expected).map { Array($0.dropLast()) == $1 }.firstIndex(of: false)
        try #require(wrongRow == nil, """
            Row \(wrongRow ?? 0) is wrong after \(step), at offset \(reader.offset.y). The screen:
            \(reportScreen.lines.joined(separator: "\n"))
            """, sourceLocation: location)
    }
}

@MainActor
private final class BlankPage {
    var height: Int
    var offset = ScrollCellOffset.zero

    init(height: Int) {
        self.height = height
    }

    var view: some View {
        ScrollView(position: Binding(get: { self.offset }, set: { self.offset = $0 })) {
            Text(" ").frame(height: height)
        }
        .style(.default)
    }
}

private struct ReportApp: App {
    let document: MarkdownDocument

    nonisolated init() { self.init(document: MarkdownDocument("")) }

    nonisolated init(document: MarkdownDocument) { self.document = document }

    var body: some Scene {
        WindowGroup(id: "report") {
            ScrollView { MarkdownView(document, openLink: OpenLinkAction { _ in true }) }.style(.default)
        }
        .exitOnKeys([])
    }
}

private extension SemanticHostFrame {
    /// The offset of the report's own scroll view. Code blocks and tables in it have scroll views too.
    var reportOffset: Int? {
        semantics.scrollRoutes.first { $0.viewportRect.size == CellSize(width: 39, height: 14) }?.contentOffset.y
    }
}
