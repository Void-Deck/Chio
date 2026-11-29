import Chio
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

// Spec-derived tests for the SearchableList performance contract: bounded row
// realization, finite-viewport fill, intrinsic one-row composition, and
// unchanged search/selection/activation. Written from the contract and public
// API only. Row builds are observed through the public row-content closure.

@MainActor
@Suite(.serialized)
struct SearchableListSpecTests {
    static let viewport = CellSize(width: 100, height: 30)

    @Test("A finite viewport builds about a viewport of distinct rows, not the whole source",
          arguments: [ListSpecLayout.bare, .stacked], [1_000, 10_000])
    func boundedRealization(layout: ListSpecLayout, count: Int) throws {
        let log = ListSpecRowLog()
        let surface = DefaultRenderer().render(
            ListSpecScene(items: ListSpecItem.make(count), layout: layout, rowShape: .single,
                          usesVerticalFixedSize: false, log: log).style(.default),
            proposal: ProposedViewSize(width: Self.viewport.width, height: Self.viewport.height)
        ).rasterSurface
        let visible = ListSpecItem.visibleIDs(in: surface.lines)
        let bound = 3 * max(visible.count, 1)
        print("SearchableListSpec bounded renderer layout=\(layout) count=\(count) built=\(log.ids.count) visible=\(visible.count) bound=\(bound)")
        #expect(visible.count > 1, "the results pane shows \(visible.count) rows")
        #expect(log.ids.count <= bound,
                "\(layout), \(count) items: built \(log.ids.count) distinct rows for \(visible.count) visible")
    }

    @Test("A root run-loop scene builds about a viewport of distinct rows", arguments: [ListSpecLayout.bare, .stacked])
    func boundedRealizationInScene(layout: ListSpecLayout) throws {
        let log = ListSpecRowLog()
        let items = ListSpecItem.make(10_000)
        let harness = try RunLoopTestHarness(size: Self.viewport) {
            ListSpecScene(items: items, layout: layout, rowShape: .single, usesVerticalFixedSize: false, log: log)
                .style(.default)
        }
        defer { harness.shutdown() }
        _ = try harness.advance(by: .milliseconds(200))
        let visible = ListSpecItem.visibleIDs(in: harness.lines)
        let bound = 3 * max(visible.count, 1)
        print("SearchableListSpec bounded scene layout=\(layout) count=10000 built=\(log.ids.count) visible=\(visible.count) bound=\(bound)")
        #expect(visible.count > 1)
        #expect(log.ids.count <= bound, "\(layout): built \(log.ids.count) distinct rows for \(visible.count) visible")
    }

    @Test("In a finite parent the results pane expands and shows several rows, including tall padded rows",
          arguments: [ListSpecRowShape.single, .tallPadded])
    func finiteViewportFills(rowShape: ListSpecRowShape) throws {
        let surface = DefaultRenderer().render(
            ListSpecScene(items: ListSpecItem.make(1_000), layout: .stacked, rowShape: rowShape,
                          usesVerticalFixedSize: false, log: ListSpecRowLog()).style(.default),
            proposal: ProposedViewSize(width: Self.viewport.width, height: Self.viewport.height)
        ).rasterSurface
        let visible = ListSpecItem.visibleIDs(in: surface.lines)
        let footer = surface.lines.lastIndex { $0.contains(ListSpecScene.footer) }
        print("SearchableListSpec fill rowShape=\(rowShape) visible=\(visible.count) footerRow=\(String(describing: footer)) height=\(surface.size.height)")
        #expect(visible.count > 1, "\(rowShape): only \(visible.count) result rows are visible")
        #expect(footer == Self.viewport.height - 1, "\(rowShape): the pane did not expand; footer row \(String(describing: footer))")
    }

    @Test("Under vertical fixedSize the results pane shows exactly one row's first line",
          arguments: [ListSpecRowShape.single, .twoLine])
    func intrinsicCompositionShowsOneLine(rowShape: ListSpecRowShape) throws {
        let log = ListSpecRowLog()
        let surface = DefaultRenderer().render(
            ListSpecScene(items: ListSpecItem.make(1_000), layout: .stacked, rowShape: rowShape,
                          usesVerticalFixedSize: true, log: log).style(.default),
            proposal: ProposedViewSize(width: Self.viewport.width, height: Self.viewport.height)
        ).rasterSurface
        let itemLines = surface.lines.filter { ListSpecItem.id(in: $0) != nil }
        let detailLines = surface.lines.filter { $0.contains(ListSpecItem.detailMarker) }
        print("SearchableListSpec fixedSize rowShape=\(rowShape) itemLines=\(itemLines.count) detailLines=\(detailLines.count) built=\(log.ids.count)")
        #expect(itemLines.count == 1, "\(rowShape): \(itemLines.count) result lines are visible")
        #expect(detailLines.isEmpty, "\(rowShape): a row's later line is visible")
        #expect(surface.lines.contains { $0.contains(ListSpecScene.header) })
        #expect(surface.lines.contains { $0.contains(ListSpecScene.footer) })
    }

    @Test("Under vertical fixedSize search, selection and activation still work")
    func intrinsicCompositionStaysUsable() throws {
        try expectSearchSelectAndActivate(usesVerticalFixedSize: true, count: 50)
    }

    @Test("Smoke: search, selection and activation are unchanged in a finite viewport with 1,000 items")
    func behaviourUnchanged() throws {
        try expectSearchSelectAndActivate(usesVerticalFixedSize: false, count: 1_000)
    }

    private func expectSearchSelectAndActivate(usesVerticalFixedSize: Bool, count: Int) throws {
        let items = ListSpecItem.make(count)
        let harness = try RunLoopTestHarness(size: Self.viewport) {
            ListSpecInteractiveScene(items: items, usesVerticalFixedSize: usesVerticalFixedSize).style(.default)
        }
        defer { harness.shutdown() }
        try settle(harness)
        #expect(harness.lines.contains { $0.contains("S=1 A=-") }, "\(harness.lines.joined(separator: "\n"))")

        try press(KeyPress(.character("/")), on: harness)
        for character in "0004" { try press(KeyPress(.character(character)), on: harness) }
        let filtered = harness.lines
        #expect(filtered.contains { $0.contains("Q=0004 S=4 A=-") }, "\(filtered.joined(separator: "\n"))")
        #expect(filtered.contains { $0.contains("11 of \(count) items") })
        #expect(ListSpecItem.visibleIDs(in: filtered).contains(4))

        try press(KeyPress(.return), on: harness)
        try press(KeyPress(.arrowDown), on: harness)
        let moved = harness.lines
        #expect(moved.contains { $0.contains("Q=0004 S=40 A=-") }, "\(moved.joined(separator: "\n"))")
        #expect(ListSpecItem.visibleIDs(in: moved).contains(40), "the selected row is not visible")
        if usesVerticalFixedSize {
            #expect(ListSpecItem.visibleIDs(in: moved) == [40])
        }

        try press(KeyPress(.return), on: harness)
        #expect(harness.lines.contains { $0.contains("S=40 A=40") }, "\(harness.lines.joined(separator: "\n"))")

        try press(KeyPress(.escape), on: harness)
        let cleared = harness.lines
        #expect(cleared.contains { $0.contains("Q= S=40 A=40") }, "\(cleared.joined(separator: "\n"))")
        #expect(cleared.contains { $0.contains("\(count) of \(count) items") })
    }

    private func press<Content: View>(_ key: KeyPress, on harness: RunLoopTestHarness<Content>) throws {
        try harness.press(key)
        try settle(harness)
    }

    private func settle<Content: View>(_ harness: RunLoopTestHarness<Content>) throws {
        _ = try harness.advance(by: .milliseconds(100))
    }
}

enum ListSpecLayout: CustomStringConvertible, Sendable {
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

enum ListSpecRowShape: CustomStringConvertible, Sendable {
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
final class ListSpecRowLog {
    private(set) var ids: Set<Int> = []

    func record(_ id: Int) { ids.insert(id) }
}

struct ListSpecItem: Identifiable, Sendable {
    static let detailMarker = "detail-line"

    let id: Int
    let name: String

    static func make(_ count: Int) -> [ListSpecItem] {
        (1...count).map { ListSpecItem(id: $0, name: "Item \(padded($0))") }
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
private struct ListSpecScene: View {
    static let header = "Spec header"
    static let footer = "Spec footer"

    let items: [ListSpecItem]
    let layout: ListSpecLayout
    let rowShape: ListSpecRowShape
    let usesVerticalFixedSize: Bool
    let log: ListSpecRowLog
    @State private var selection: Int? = 1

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
            list.fixedSize(horizontal: false, vertical: true)
        } else {
            list
        }
    }

    private var list: some View {
        SearchableList(items, selection: $selection, searchText: \.name) { item in
            let _ = log.record(item.id)
            ListSpecRow(item: item, shape: rowShape)
        }
    }
}

private struct ListSpecRow: View {
    let item: ListSpecItem
    let shape: ListSpecRowShape

    var body: some View {
        switch shape {
        case .single:
            Text(item.name)
        case .twoLine:
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name)
                Text(ListSpecItem.detailMarker)
            }
        case .tallPadded:
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name)
                Text(ListSpecItem.detailMarker)
            }
            .padding(.vertical, 1)
        }
    }
}

@MainActor
private struct ListSpecInteractiveScene: View {
    let items: [ListSpecItem]
    let usesVerticalFixedSize: Bool
    @State private var query = ""
    @State private var selection: Int? = 1
    @State private var activated: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Spec header")
            if usesVerticalFixedSize {
                list.fixedSize(horizontal: false, vertical: true)
            } else {
                list
            }
            Text("Q=\(query) S=\(selection.map(String.init) ?? "-") A=\(activated.map(String.init) ?? "-")")
        }
    }

    private var list: some View {
        SearchableList(items, selection: $selection, query: $query, searchText: \.name) { Text($0.name) }
            .filtering(.substring)
            .onActivate { activated = $0.id }
    }
}
