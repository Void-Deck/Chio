import Chio
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

// Spec-derived tests for the SearchableChecklist performance contract: bounded
// row realization, finite-viewport fill, intrinsic one-row composition, and
// unchanged search/membership. Written from the contract and public API only.
// Row builds are observed through the public row-content closure.

@MainActor
@Suite(.serialized)
struct SearchableChecklistSpecTests {
    static let viewport = CellSize(width: 100, height: 30)

    @Test("A finite viewport builds about a viewport of distinct rows, not the whole source",
          arguments: [ChecklistSpecLayout.bare, .stacked], [1_000, 10_000])
    func boundedRealization(layout: ChecklistSpecLayout, count: Int) throws {
        let log = ChecklistSpecRowLog()
        let surface = DefaultRenderer().render(
            ChecklistSpecScene(items: ChecklistSpecItem.make(count), layout: layout, rowShape: .single,
                               usesVerticalFixedSize: false, log: log).style(.default),
            proposal: ProposedViewSize(width: Self.viewport.width, height: Self.viewport.height)
        ).rasterSurface
        let visible = ChecklistSpecItem.visibleIDs(in: surface.lines)
        let bound = 3 * max(visible.count, 1)
        print("SearchableChecklistSpec bounded renderer layout=\(layout) count=\(count) built=\(log.ids.count) visible=\(visible.count) bound=\(bound)")
        #expect(visible.count > 1, "the results pane shows \(visible.count) rows")
        #expect(log.ids.count <= bound,
                "\(layout), \(count) items: built \(log.ids.count) distinct rows for \(visible.count) visible")
    }

    @Test("A root run-loop scene builds about a viewport of distinct rows",
          arguments: [ChecklistSpecLayout.bare, .stacked])
    func boundedRealizationInScene(layout: ChecklistSpecLayout) throws {
        let log = ChecklistSpecRowLog()
        let items = ChecklistSpecItem.make(10_000)
        let harness = try RunLoopTestHarness(size: Self.viewport) {
            ChecklistSpecScene(items: items, layout: layout, rowShape: .single, usesVerticalFixedSize: false, log: log)
                .style(.default)
        }
        defer { harness.shutdown() }
        _ = try harness.advance(by: .milliseconds(200))
        let visible = ChecklistSpecItem.visibleIDs(in: harness.lines)
        let bound = 3 * max(visible.count, 1)
        print("SearchableChecklistSpec bounded scene layout=\(layout) count=10000 built=\(log.ids.count) visible=\(visible.count) bound=\(bound)")
        #expect(visible.count > 1)
        #expect(log.ids.count <= bound, "\(layout): built \(log.ids.count) distinct rows for \(visible.count) visible")
    }

    @Test("In a finite parent the results pane expands and shows several rows, including tall padded rows",
          arguments: [ChecklistSpecRowShape.single, .tallPadded])
    func finiteViewportFills(rowShape: ChecklistSpecRowShape) throws {
        let surface = DefaultRenderer().render(
            ChecklistSpecScene(items: ChecklistSpecItem.make(1_000), layout: .stacked, rowShape: rowShape,
                               usesVerticalFixedSize: false, log: ChecklistSpecRowLog()).style(.default),
            proposal: ProposedViewSize(width: Self.viewport.width, height: Self.viewport.height)
        ).rasterSurface
        let visible = ChecklistSpecItem.visibleIDs(in: surface.lines)
        let footer = surface.lines.lastIndex { $0.contains(ChecklistSpecScene.footer) }
        print("SearchableChecklistSpec fill rowShape=\(rowShape) visible=\(visible.count) footerRow=\(String(describing: footer)) height=\(surface.size.height)")
        #expect(visible.count > 1, "\(rowShape): only \(visible.count) result rows are visible")
        #expect(footer == Self.viewport.height - 1, "\(rowShape): the pane did not expand; footer row \(String(describing: footer))")
    }

    @Test("Under vertical fixedSize the results pane shows exactly one row's first line",
          arguments: [ChecklistSpecRowShape.single, .twoLine])
    func intrinsicCompositionShowsOneLine(rowShape: ChecklistSpecRowShape) throws {
        let log = ChecklistSpecRowLog()
        let surface = DefaultRenderer().render(
            ChecklistSpecScene(items: ChecklistSpecItem.make(1_000), layout: .stacked, rowShape: rowShape,
                               usesVerticalFixedSize: true, log: log).style(.default),
            proposal: ProposedViewSize(width: Self.viewport.width, height: Self.viewport.height)
        ).rasterSurface
        let itemLines = surface.lines.filter { ChecklistSpecItem.id(in: $0) != nil }
        let detailLines = surface.lines.filter { $0.contains(ChecklistSpecItem.detailMarker) }
        print("SearchableChecklistSpec fixedSize rowShape=\(rowShape) itemLines=\(itemLines.count) detailLines=\(detailLines.count) built=\(log.ids.count)")
        #expect(itemLines.count == 1, "\(rowShape): \(itemLines.count) result lines are visible")
        #expect(detailLines.isEmpty, "\(rowShape): a row's later line is visible")
        #expect(surface.lines.contains { $0.contains(ChecklistSpecScene.header) })
        #expect(surface.lines.contains { $0.contains(ChecklistSpecScene.footer) })
    }

    @Test("Under vertical fixedSize search, focus and toggling still work")
    func intrinsicCompositionStaysUsable() throws {
        try expectSearchAndToggle(usesVerticalFixedSize: true, count: 50)
    }

    @Test("Smoke: search, focus and toggling are unchanged in a finite viewport with 1,000 items")
    func behaviourUnchanged() throws {
        try expectSearchAndToggle(usesVerticalFixedSize: false, count: 1_000)
    }

    private func expectSearchAndToggle(usesVerticalFixedSize: Bool, count: Int) throws {
        let items = ChecklistSpecItem.make(count)
        let harness = try RunLoopTestHarness(size: Self.viewport) {
            ChecklistSpecInteractiveScene(items: items, usesVerticalFixedSize: usesVerticalFixedSize).style(.default)
        }
        defer { harness.shutdown() }
        try settle(harness)
        #expect(harness.lines.contains { $0.contains("Q= C=-") }, "\(harness.lines.joined(separator: "\n"))")

        // Search starts focused, so text goes straight to the query.
        for character in "0004" { try press(KeyPress(.character(character)), on: harness) }
        let filtered = harness.lines
        #expect(filtered.contains { $0.contains("Q=0004 C=-") }, "\(filtered.joined(separator: "\n"))")
        #expect(filtered.contains { $0.contains("11 of \(count) items · 0 selected") })
        #expect(ChecklistSpecItem.visibleIDs(in: filtered).contains(4))

        try press(KeyPress(.return), on: harness)
        try press(KeyPress(.space), on: harness)
        let first = harness.lines
        #expect(first.contains { $0.contains("Q=0004 C=4") }, "\(first.joined(separator: "\n"))")

        try press(KeyPress(.arrowDown), on: harness)
        try press(KeyPress(.space), on: harness)
        let second = harness.lines
        #expect(second.contains { $0.contains("Q=0004 C=4,40") }, "\(second.joined(separator: "\n"))")
        let shown = ChecklistSpecItem.visibleIDs(in: second)
        #expect(shown.contains(40), "the focused row is not visible")
        if usesVerticalFixedSize {
            #expect(shown == [40])
        }
        let row = second.first { ChecklistSpecItem.id(in: $0) == 40 }
        #expect(row?.contains("[x]") == true, "\(String(describing: row))")

        try press(KeyPress(.escape), on: harness)
        let cleared = harness.lines
        #expect(cleared.contains { $0.contains("Q= C=4,40") }, "\(cleared.joined(separator: "\n"))")
        #expect(cleared.contains { $0.contains("\(count) of \(count) items · 2 selected") })
    }

    private func press<Content: View>(_ key: KeyPress, on harness: RunLoopTestHarness<Content>) throws {
        try harness.press(key)
        try settle(harness)
    }

    private func settle<Content: View>(_ harness: RunLoopTestHarness<Content>) throws {
        _ = try harness.advance(by: .milliseconds(100))
    }
}

enum ChecklistSpecLayout: CustomStringConvertible, Sendable {
    /// The control is the root of the viewport.
    case bare
    /// The control sits in a VStack with content above and below.
    case stacked

    var description: String {
        switch self {
        case .bare: "bare"
        case .stacked: "stacked"
        }
    }
}

enum ChecklistSpecRowShape: CustomStringConvertible, Sendable {
    case single
    case twoLine
    case tallPadded

    var description: String {
        switch self {
        case .single: "single"
        case .twoLine: "twoLine"
        case .tallPadded: "tallPadded"
        }
    }
}

@MainActor
final class ChecklistSpecRowLog {
    private(set) var ids: Set<Int> = []

    func record(_ id: Int) { ids.insert(id) }
}

struct ChecklistSpecItem: Identifiable, Sendable {
    static let detailMarker = "detail-line"

    let id: Int
    let name: String

    static func make(_ count: Int) -> [ChecklistSpecItem] {
        (1...count).map { ChecklistSpecItem(id: $0, name: "Item \(padded($0))") }
    }

    /// The source ID named on one raster line, if any.
    static func id(in line: String) -> Int? {
        guard let match = line.firstMatch(of: /Item (\d{5})/) else { return nil }
        return Int(match.1)
    }

    static func visibleIDs(in lines: [String]) -> Set<Int> {
        Set(lines.compactMap(id(in:)))
    }

    private static func padded(_ value: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, 5 - digits.count)) + digits
    }
}

@MainActor
private struct ChecklistSpecScene: View {
    static let header = "Spec header"
    static let footer = "Spec footer"

    let items: [ChecklistSpecItem]
    let layout: ChecklistSpecLayout
    let rowShape: ChecklistSpecRowShape
    let usesVerticalFixedSize: Bool
    let log: ChecklistSpecRowLog
    @State private var selection: Set<Int> = []

    var body: some View {
        switch layout {
        case .bare:
            control
        case .stacked:
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.header)
                control
                Text(Self.footer)
            }
        }
    }

    @ViewBuilder private var control: some View {
        if usesVerticalFixedSize {
            checklist.fixedSize(horizontal: false, vertical: true)
        } else {
            checklist
        }
    }

    private var checklist: some View {
        SearchableChecklist(items, selection: $selection, searchText: \.name) { item in
            let _ = log.record(item.id)
            ChecklistSpecRow(item: item, shape: rowShape)
        }
    }
}

private struct ChecklistSpecRow: View {
    let item: ChecklistSpecItem
    let shape: ChecklistSpecRowShape

    var body: some View {
        switch shape {
        case .single:
            Text(item.name)
        case .twoLine:
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name)
                Text(ChecklistSpecItem.detailMarker)
            }
        case .tallPadded:
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name)
                Text(ChecklistSpecItem.detailMarker)
            }
            .padding(.vertical, 1)
        }
    }
}

@MainActor
private struct ChecklistSpecInteractiveScene: View {
    let items: [ChecklistSpecItem]
    let usesVerticalFixedSize: Bool
    @State private var query = ""
    @State private var selection: Set<Int> = []

    private var checkedText: String {
        selection.isEmpty ? "-" : selection.sorted().map(String.init).joined(separator: ",")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Spec header")
            if usesVerticalFixedSize {
                checklist.fixedSize(horizontal: false, vertical: true)
            } else {
                checklist
            }
            Text("Q=\(query) C=\(checkedText)")
        }
    }

    private var checklist: some View {
        SearchableChecklist(items, selection: $selection, query: $query, searchText: \.name) { Text($0.name) }
            .filtering(.substring)
    }
}
