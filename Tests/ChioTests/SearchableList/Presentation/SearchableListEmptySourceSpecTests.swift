import Chio
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

/// Spec tests for a list whose items have not arrived yet, or are away during a reload.
@MainActor
struct SearchableListEmptySourceSpecTests {
    @Test("A saved selection survives until the items first arrive, whatever the user does meanwhile")
    func firstLoad() throws {
        let library = ParkLibrary(parks: [], selection: "khao-yai")
        let harness = try parkList(library)
        defer { harness.shutdown() }
        #expect(library.selectionWrites.isEmpty, "on appearance")

        try press([KeyPress(.return), KeyPress(.character("/")), KeyPress(.character("k")), KeyPress(.character("h"))],
                  on: harness)
        #expect(library.query == "kh")
        #expect(library.selectionWrites.isEmpty, "while editing the query")

        try press([KeyPress(.return), KeyPress(.return)], on: harness)
        #expect(library.selectionWrites.isEmpty, "on Return")

        try press([KeyPress(.character("/")), KeyPress(.escape)], on: harness)
        #expect(library.query.isEmpty)
        #expect(library.selectionWrites.isEmpty, "on Escape")
        #expect(library.activations.isEmpty)

        library.parks = Park.all
        try settle(harness)
        #expect(library.selection == "khao-yai")
        // The list may write the same choice again, but never another one, even for a moment.
        #expect(library.selectionWrites.allSatisfy { $0 == "khao-yai" }, "when the items arrive")
        #expect(harness.lines.contains { $0.contains("› Khao Yai") })

        try press([KeyPress(.return)], on: harness)
        #expect(library.activations == ["khao-yai"])
    }

    @Test("A reload that empties the list for a moment keeps the row the user chose")
    func reload() throws {
        let library = ParkLibrary(parks: Park.all, selection: "doi-inthanon")
        let harness = try parkList(library)
        defer { harness.shutdown() }
        try press([KeyPress(.arrowDown)], on: harness)
        #expect(library.selection == "khao-yai")

        library.selectionWrites = []
        library.parks = []
        try settle(harness)
        try press([KeyPress(.return)], on: harness)
        #expect(library.selectionWrites.isEmpty)
        #expect(library.activations.isEmpty)

        library.parks = Park.all.reversed()
        try settle(harness)
        #expect(library.selection == "khao-yai")
        #expect(library.selectionWrites.allSatisfy { $0 == "khao-yai" })
    }

    @Test("When the chosen item is gone or no longer matches, the first result is chosen as the items come back",
          arguments: [
              (query: "", returning: ["doi-inthanon", "kaeng-krachan"], selection: "doi-inthanon"),
              (query: "kaeng", returning: ["doi-inthanon", "khao-yai", "kaeng-krachan"], selection: "kaeng-krachan"),
              (query: "erawan", returning: ["doi-inthanon", "khao-yai", "kaeng-krachan"], selection: String?.none),
          ])
    func changedItems(query: String, returning: [String], selection: String?) throws {
        let library = ParkLibrary(parks: Park.all, selection: "khao-yai")
        let harness = try parkList(library)
        defer { harness.shutdown() }

        library.parks = []
        try settle(harness)
        try press([KeyPress(.character("/"))] + query.map { KeyPress(.character($0)) }, on: harness)
        #expect(library.query == query)
        #expect(library.selection == "khao-yai")

        library.parks = Park.all.filter { returning.contains($0.id) }
        try settle(harness)
        #expect(library.selection == selection)
        #expect(library.activations.isEmpty)
    }

    private func parkList(_ library: ParkLibrary) throws -> RunLoopTestHarness<some View> {
        let harness = try RunLoopTestHarness(size: CellSize(width: 50, height: 14)) {
            SearchableList(
                library.parks,
                selection: Binding(get: { library.selection }, set: {
                    library.selectionWrites.append($0)
                    library.selection = $0
                }),
                query: Binding(get: { library.query }, set: { library.query = $0 }),
                searchText: \.name
            ) { Text($0.name) }
                .onActivate { library.activations.append($0.id) }
                .style(.default)
        }
        try settle(harness)
        return harness
    }

    private func press(_ keys: [KeyPress], on harness: RunLoopTestHarness<some View>) throws {
        for key in keys {
            try harness.press(key)
            try settle(harness)
        }
    }

    /// Shows the library's current state, then moves the virtual clock past focus changes and row motion.
    private func settle(_ harness: RunLoopTestHarness<some View>) throws {
        try harness.render()
        try harness.advance(by: .seconds(1))
    }
}

private struct Park {
    let id: String
    let name: String

    static let all = [
        Park(id: "doi-inthanon", name: "Doi Inthanon"),
        Park(id: "khao-yai", name: "Khao Yai"),
        Park(id: "kaeng-krachan", name: "Kaeng Krachan"),
    ]
}

extension Park: Identifiable {}

/// The application's state, with a record of every write the list makes to its selection.
@MainActor
private final class ParkLibrary {
    var parks: [Park]
    var query = ""
    var selection: String?
    var selectionWrites: [String?] = []
    var activations: [String] = []

    init(parks: [Park], selection: String?) {
        self.parks = parks
        self.selection = selection
    }
}
