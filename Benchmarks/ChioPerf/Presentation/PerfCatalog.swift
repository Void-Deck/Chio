import Chio
#if canImport(ChioMarkdown)
import ChioMarkdown
#endif
import Foundation
import SwiftTUI

@MainActor
struct PerfCatalog {
    var scenarios: [PerfScenario] = []
    private var skippedScenarios: [(ids: [String], workload: SkippedWorkload)] = []

    init(directory: URL) throws {
        try addInstruments()
        addCollections()
        addForms()
        addNativeStyles()
        try addDocumentViews(directory: directory)
        try addMaps()
    }

    mutating func skip(_ component: String, scenarioIDs: [String]) {
        let workload = SkippedWorkload(component: component, reason: "Public component is absent at this revision.")
        skippedScenarios.append((scenarioIDs, workload))
    }

    func skipped(matching prefix: String) -> [SkippedWorkload] {
        skippedScenarios.filter { skip in
            skip.ids.contains { $0.hasPrefix(prefix) }
        }.map(\.workload)
    }

    private static var maximumHighlightedBlock: String {
        let line = "//" + String(repeating: "a", count: 61) + "\n"
        return "```swift\n" + String(repeating: line, count: 1_024) + "```\n\n"
    }

    private mutating func addDocumentViews(directory: URL) throws {
        #if CHIO_PERF_MISSING_DurationText
        skip("DurationText", scenarioIDs: ["duration-text"])
        #else
        scenarios.append(PerfScenario("duration-text", covers: ["DurationText"]) {
            VStack {
                DurationText(elapsed: .seconds(83))
                DurationText(remaining: .milliseconds(12_250), style: .segmented)
            }
            .style(.btop)
        })
        #endif
        #if CHIO_PERF_MISSING_StatusBar
        skip("StatusBar", scenarioIDs: ["status-bar"])
        #else
        scenarios.append(PerfScenario("status-bar", covers: ["StatusBar"]) {
            StatusBar { Text("Synthetic status") }.style(.default)
        })
        #endif
        #if CHIO_PERF_MISSING_KeyHint
        skip("KeyHint", scenarioIDs: ["key-hint"])
        #else
        scenarios.append(PerfScenario("key-hint", covers: ["KeyHint"]) {
            KeyHint("Return", "Open").style(.default)
        })
        #endif
        #if CHIO_PERF_MISSING_KeyHints
        skip("KeyHints", scenarioIDs: ["key-hints"])
        #else
        scenarios.append(PerfScenario("key-hints", covers: ["KeyHints"], width: 40) {
            KeyHints {
                Text("Return Open")
                Text("Escape Close")
                Text("Slash Search")
            }
            .style(.default)
        })
        #endif
        #if CHIO_PERF_MISSING_KeyboardHelp
        skip("KeyboardHelp", scenarioIDs: ["keyboard-help"])
        #else
        let groups = (1...40).map { ShortcutGroup("Controls \($0)", shortcuts: [ShortcutHint("Return", "Open")]) }
        scenarios.append(PerfScenario("keyboard-help", covers: ["KeyboardHelp", "ChioScrollViewStyle"],
                                      keys: [KeyPress(.pageDown), KeyPress(.end)], interaction: "Page Down then End",
                                      expected: "Controls 40", checksFirstKey: true) {
            ScrollView { KeyboardHelp(groups) }.style(.default)
        })
        #endif
        #if CHIO_PERF_MISSING_PageControl
        skip("PageControl", scenarioIDs: ["page-control"])
        #else
        scenarios.append(PerfScenario("page-control", covers: ["PageControl"], keys: [KeyPress(.arrowRight)],
                                      interaction: "Right", expected: "2 / 20") {
            PaginationScene().style(.default)
        })
        #endif
        let markdownWorkloads = [4, 40, 200].map { (id: "markdown-\($0)-blocks", count: $0) }
        #if CHIO_PERF_MISSING_MarkdownView
        skip("MarkdownView", scenarioIDs: markdownWorkloads.map(\.id))
        #else
        for (id, count) in markdownWorkloads {
            let sections = (1...count).map { index in
                "## Section \(index)\n\nSynthetic notes for **record \(index)**.\n\n"
                    + "```swift\nlet reading = \(index)\nprint(reading)\n```\n"
            }
            let largeBlock = count == 200 ? Self.maximumHighlightedBlock : ""
            let source = largeBlock + sections.joined(separator: "\n") + "\n## Document endpoint"
            let document = MarkdownDocument(source)
            let height = count == 4 ? 16 : 30
            scenarios.append(PerfScenario(id, covers: ["MarkdownView", "ChioScrollViewStyle"], height: height,
                                          keys: [KeyPress(.pageDown), KeyPress(.end)],
                                          interaction: "Page Down then End", expected: "Document endpoint",
                                          checksFirstKey: true) {
                ScrollView { MarkdownView(document).codeHighlighting(.automatic) }.style(.default)
            })
        }
        #endif
        #if CHIO_PERF_MISSING_FilePicker
        skip("FilePicker", scenarioIDs: ["file-picker-100"])
        #else
        for index in 0..<100 {
            let file = directory.appendingPathComponent("sample-\(index + 100).txt")
            try Data("synthetic record \(index)\n".utf8).write(to: file)
        }
        scenarios.append(PerfScenario("file-picker-100", covers: ["FilePicker"],
                                      keys: [KeyPress(.arrowDown)], interaction: "Down after directory load",
                                      waitsFor: { lines in lines.contains { $0.contains("sample-100.txt") } }) {
            FilePicker(directory: directory, selection: .constant(nil), onConfirm: { _ in }, onCancel: {})
                .style(.default)
        })
        #endif
    }
}

#if !CHIO_PERF_MISSING_PageControl
private struct PaginationScene: View {
    @State private var pagination = Pagination(totalCount: 200, pageSize: 10)

    var body: some View {
        VStack {
            PageControl(pagination: $pagination)
            Text("\((pagination.pageIndex ?? 0) + 1) / 20")
        }
    }
}
#endif

func containsBrailleDrawing(_ lines: [String]) -> Bool {
    lines.contains { line in line.unicodeScalars.contains { (0x2801...0x28FF).contains($0.value) } }
}
