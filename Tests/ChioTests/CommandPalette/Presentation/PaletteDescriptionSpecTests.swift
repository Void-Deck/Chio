import Chio
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

/// Spec tests for which command names and descriptions the palette shows.
/// Names come first: a description appears only when it hides no command.
@MainActor
struct PaletteDescriptionSpecTests {
    @Test("Growing the terminal one row at a time never hides a command")
    func growingTerminal() throws {
        let harness = try palette(height: 12)
        defer { harness.shutdown() }

        for height in 12...60 {
            try harness.resize(to: CellSize(width: 60, height: height))
            try harness.advance(by: .seconds(1))

            let visibleCount = min(9, height - 11)
            #expect(visibleCommands(harness) == Array(PaletteScene.commands.prefix(visibleCount)), "height \(height)")
            #expect(descriptionCount(harness) == 0, "height \(height)")
            #expect(harness.lines.contains { $0.contains("esc close") }, "height \(height)")
        }
    }

    @Test("Four matches bring the descriptions in, and clearing the filter removes them", arguments: [26, 40])
    func fourMatches(height: Int) throws {
        let harness = try palette(height: height)
        defer { harness.shutdown() }

        try press([KeyPress(.character("z"))], on: harness)
        #expect(Set(visibleCommands(harness)) == ["Zoom in", "Zoom out", "Zoom to night", "Resize chart"])
        #expect(descriptionCount(harness) == 4)
        #expect(harness.lines.contains { $0.contains("esc close") })

        try press([KeyPress(.backspace)], on: harness)
        #expect(visibleCommands(harness) == Array(PaletteScene.commands.prefix(9)))
        #expect(descriptionCount(harness) == 0)
    }

    @Test("Five matches, or a terminal below 26 rows, show names only",
          arguments: [(query: Character("w"), height: 26, matchCount: 5), ("w", 40, 5), ("z", 25, 4)])
    func namesOnly(query: Character, height: Int, matchCount: Int) throws {
        let harness = try palette(height: height)
        defer { harness.shutdown() }

        try press([KeyPress(.character(query))], on: harness)
        #expect(visibleCommands(harness).count == matchCount)
        #expect(descriptionCount(harness) == 0)
    }

    @Test("The last command can be reached and run at every size of palette", arguments: [19, 25, 26, 40])
    func lastCommand(height: Int) throws {
        let harness = try palette(height: height)
        defer { harness.shutdown() }

        try press(Array(repeating: KeyPress(.arrowDown), count: PaletteScene.commands.count - 1), on: harness)
        #expect(visibleCommands(harness) == Array(PaletteScene.commands.suffix(min(9, height - 11))))
        #expect(harness.lines.contains { $0.contains("› Quit") })

        try press([KeyPress(.return)], on: harness)
        #expect(harness.lines.contains { $0.contains("Ran: Quit") })
    }

    @Test("The last of four described matches can be reached and run")
    func lastDescribedMatch() throws {
        let harness = try palette(height: 40)
        defer { harness.shutdown() }

        try press([KeyPress(.character("z"))] + Array(repeating: KeyPress(.arrowDown), count: 3), on: harness)
        let last = try #require(visibleCommands(harness).last)
        #expect(harness.lines.contains { $0.contains("› \(last)") })
        #expect(descriptionCount(harness) == 4)

        try press([KeyPress(.return)], on: harness)
        #expect(harness.lines.contains { $0.contains("Ran: \(last)") })
    }

    private func palette(height: Int) throws -> RunLoopTestHarness<some View> {
        let harness = try RunLoopTestHarness(size: CellSize(width: 60, height: height)) {
            PaletteScene().style(.default)
        }
        try harness.advance(by: .seconds(1))
        return harness
    }

    private func press(_ keys: [KeyPress], on harness: RunLoopTestHarness<some View>) throws {
        for key in keys {
            try harness.press(key)
            try harness.advance(by: .seconds(1))
        }
    }

    /// The command names on screen, top to bottom.
    private func visibleCommands(_ harness: RunLoopTestHarness<some View>) -> [String] {
        harness.lines.filter { !$0.contains("Ran:") }.compactMap { line in
            PaletteScene.commands.first { line.contains($0) }
        }
    }

    private func descriptionCount(_ harness: RunLoopTestHarness<some View>) -> Int {
        harness.lines.filter { $0.contains("(help)") }.count
    }
}

@MainActor
private struct PaletteScene {
    // Exactly four names contain a "z", and exactly five contain a "w".
    static let commands = ["Zoom in", "Zoom out", "Zoom to night", "Resize chart", "Show pressure", "Show leaks",
                           "Show events", "Switch theme", "Compare weeks", "Print summary", "Edit profile", "Quit"]

    @State private var isPresented = true
    @State private var lastCommand = "none"
}

extension PaletteScene: View {
    var body: some View {
        Text("Ran: \(lastCommand)")
            .panel(id: "palette-descriptions")
            .paletteCommand(name: "Zoom in", description: "(help)") { lastCommand = "Zoom in" }
            .paletteCommand(name: "Zoom out", description: "(help)") { lastCommand = "Zoom out" }
            .paletteCommand(name: "Zoom to night", description: "(help)") { lastCommand = "Zoom to night" }
            .paletteCommand(name: "Resize chart", description: "(help)") { lastCommand = "Resize chart" }
            .paletteCommand(name: "Show pressure", description: "(help)") {}
            .paletteCommand(name: "Show leaks", description: "(help)") {}
            .paletteCommand(name: "Show events", description: "(help)") {}
            .paletteCommand(name: "Switch theme", description: "(help)") {}
            .paletteCommand(name: "Compare weeks", description: "(help)") {}
            .paletteCommand(name: "Print summary", description: "(help)") {}
            .paletteCommand(name: "Edit profile", description: "(help)") {}
            .paletteCommand(name: "Quit", description: "(help)") { lastCommand = "Quit" }
            .paletteSheet("Commands", isPresented: $isPresented)
    }
}
