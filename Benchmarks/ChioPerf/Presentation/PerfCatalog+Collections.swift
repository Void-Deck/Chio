import Chio
import SwiftTUI

@MainActor
extension PerfCatalog {
    mutating func addCollections() {
        let counts = [100, 1_000, 10_000]
        #if CHIO_PERF_MISSING_SearchableList
        skip("SearchableList", scenarioIDs: counts.map { "searchable-list-\($0)" })
        #endif
        #if CHIO_PERF_MISSING_SearchableChecklist
        skip("SearchableChecklist", scenarioIDs: counts.map { "searchable-checklist-\($0)" })
        #endif
        #if CHIO_PERF_MISSING_ChioListStyle
        skip("ChioListStyle", scenarioIDs: counts.map { "list-\($0)" })
        #endif
        #if CHIO_PERF_MISSING_ChioTableStyle
        skip("ChioTableStyle", scenarioIDs: counts.map { "table-\($0)" })
        #endif
        for count in counts {
            let items = (0..<count).map { index in
                SyntheticRow(id: index, name: index == count - 1 ? "Zebra endpoint" : "Node \(index)")
            }
            let filter = [KeyPress(.character("z")), KeyPress(.character("e")), KeyPress(.character("b"))]
            #if !CHIO_PERF_MISSING_SearchableList
            scenarios.append(PerfScenario("searchable-list-\(count)", covers: ["SearchableList"],
                                          keys: [KeyPress(.character("/"))] + filter, interaction: "Slash then zeb",
                                          expected: "Zebra endpoint", finalContent: containsFilterQuery) {
                SearchListScene(items: items).style(.default)
            })
            #endif
            #if !CHIO_PERF_MISSING_SearchableChecklist
            scenarios.append(PerfScenario("searchable-checklist-\(count)", covers: ["SearchableChecklist"],
                                          keys: filter, interaction: "Type zeb", expected: "Zebra endpoint",
                                          finalContent: containsFilterQuery) {
                SearchChecklistScene(items: items).style(.default)
            })
            #endif
            let scroll = [KeyPress(.pageDown), KeyPress(.end)]
            #if !CHIO_PERF_MISSING_ChioListStyle
            scenarios.append(PerfScenario("list-\(count)", covers: ["ChioListStyle"],
                                          keys: scroll, interaction: "Page Down then End", expected: "Zebra endpoint",
                                          checksFirstKey: true) {
                NativeListScene(items: items).style(.default)
            })
            #endif
            #if !CHIO_PERF_MISSING_ChioTableStyle
            scenarios.append(PerfScenario("table-\(count)", covers: ["ChioTableStyle"],
                                          keys: scroll, interaction: "Page Down then End", expected: "Zebra endpoint",
                                          checksFirstKey: true) {
                NativeTableScene(items: items).style(.default)
            })
            #endif
        }
        let paletteWorkloads = [25, 100, 500].map { (id: "command-palette-\($0)", count: $0) }
        #if CHIO_PERF_MISSING_ChioPaletteStyle
        skip("ChioPaletteStyle", scenarioIDs: paletteWorkloads.map(\.id))
        #else
        for (id, count) in paletteWorkloads {
            scenarios.append(PerfScenario(id, covers: ["ChioPaletteStyle"],
                                          keys: [KeyPress(.return), KeyPress(.character("z")),
                                                 KeyPress(.character("e")), KeyPress(.character("b"))],
                                          interaction: "Return then zeb", expected: "Zebra command",
                                          finalContent: containsFilterQuery) {
                PaletteScene(count: count).style(.default)
            })
        }
        #endif
    }
}

private func containsFilterQuery(_ lines: [String]) -> Bool {
    // Only the search field can show this token. SwiftTUI may append the cursor glyph.
    lines.contains { line in
        line.split(whereSeparator: \.isWhitespace).contains { $0 == "zeb" || $0 == "zeb_" }
    }
}

private struct SyntheticRow: Identifiable {
    let id: Int
    let name: String
}

#if !CHIO_PERF_MISSING_SearchableList
private struct SearchListScene: View {
    let items: [SyntheticRow]
    @State private var selection: Int? = 0

    var body: some View {
        SearchableList(items, selection: $selection, searchText: \.name) { item in
            Text(item.name)
        }
    }
}
#endif

#if !CHIO_PERF_MISSING_SearchableChecklist
private struct SearchChecklistScene: View {
    let items: [SyntheticRow]
    @State private var selection: Set<Int> = []

    var body: some View {
        SearchableChecklist(items, selection: $selection, searchText: \.name) { item in
            Text(item.name)
        }
    }
}
#endif

#if !CHIO_PERF_MISSING_ChioListStyle
private struct NativeListScene: View {
    let items: [SyntheticRow]
    @State private var selection: Int? = 0

    var body: some View {
        List(items, selection: $selection) { item in
            Text(item.name)
        }
    }
}
#endif

#if !CHIO_PERF_MISSING_ChioTableStyle
private struct NativeTableScene: View {
    let items: [SyntheticRow]
    @State private var selection: Int? = 0

    var body: some View {
        Table(items, id: \.id, selection: $selection,
              columns: [TableColumn("Name", width: 20), TableColumn("Kind"), TableColumn("Size"), TableColumn("Note")]) { item in
            Text(item.name)
            Text("Kind \(item.id % 7)")
            Text("\(item.id * 3)")
            Text("Synthetic")
        }
    }
}
#endif

#if !CHIO_PERF_MISSING_ChioPaletteStyle
private struct PaletteScene: View {
    let count: Int
    @State private var presented = false

    var body: some View {
        VStack {
            Button("Open commands") { presented = true }
            ForEach(0..<count, id: \.self) { index in
                Panel(id: index) { EmptyView() }
                    .paletteCommand(name: index == count - 1 ? "Zebra command" : "Command \(index)",
                                    description: "Synthetic action") {}
            }
        }
        .panel(id: "benchmark-palette")
        .paletteSheet("Commands", isPresented: $presented)
    }
}
#endif
