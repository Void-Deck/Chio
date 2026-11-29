import Chio
import SwiftTUI

@MainActor
extension PerfCatalog {
    mutating func addCollections() {
        #if CHIO_PERF_MISSING_SearchableList
        skip("SearchableList")
        #endif
        #if CHIO_PERF_MISSING_SearchableChecklist
        skip("SearchableChecklist")
        #endif
        #if CHIO_PERF_MISSING_ChioListStyle
        skip("ChioListStyle")
        #endif
        #if CHIO_PERF_MISSING_ChioTableStyle
        skip("ChioTableStyle")
        #endif
        for count in [100, 1_000, 10_000] {
            let items = (0..<count).map { index in
                SyntheticRow(id: index, name: index == count - 1 ? "Zebra endpoint" : "Node \(index)")
            }
            let filter = [KeyPress(.character("z")), KeyPress(.character("e")), KeyPress(.character("b"))]
            #if !CHIO_PERF_MISSING_SearchableList
            scenarios.append(PerfScenario("searchable-list-\(count)", covers: ["SearchableList"],
                                          keys: [KeyPress(.character("/"))] + filter, interaction: "Slash then zeb",
                                          expected: "Zebra endpoint") {
                SearchListScene(items: items).style(.default)
            })
            #endif
            #if !CHIO_PERF_MISSING_SearchableChecklist
            scenarios.append(PerfScenario("searchable-checklist-\(count)", covers: ["SearchableChecklist"],
                                          keys: filter, interaction: "Type zeb", expected: "Zebra endpoint") {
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
        #if CHIO_PERF_MISSING_ChioPaletteStyle
        skip("ChioPaletteStyle")
        #else
        for count in [25, 100, 500] {
            scenarios.append(PerfScenario("command-palette-\(count)", covers: ["ChioPaletteStyle"],
                                          keys: [KeyPress(.return), KeyPress(.character("z")),
                                                 KeyPress(.character("e")), KeyPress(.character("b"))],
                                          interaction: "Return then zeb", expected: "Zebra command") {
                PaletteScene(count: count).style(.default)
            })
        }
        #endif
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
