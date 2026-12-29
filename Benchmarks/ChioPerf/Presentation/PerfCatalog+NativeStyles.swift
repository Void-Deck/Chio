import Chio
import SwiftTUI

@MainActor
extension PerfCatalog {
    mutating func addNativeStyles() {
        for (name, style) in [("default", ChioStyle.default), ("light", .light), ("btop", .btop), ("opencode", .opencode)] {
            scenarios.append(PerfScenario("theme-\(name)", covers: ["ChioStyle", "ChioGroupBoxStyle", "ChioButtonStyle"],
                                          keys: [KeyPress(.tab), KeyPress(.return)],
                                          interaction: "Tab then Return", expected: "Second action") {
                ThemeScene().style(style)
            })
        }
        scenarios.append(PerfScenario("disclosure-group", covers: ["ChioDisclosureGroupStyle"],
                                      keys: [KeyPress(.return)], interaction: "Return", expected: "Details open") {
            DisclosureScene().style(.default)
        })
        scenarios.append(PerfScenario("tabs", covers: ["ChioTabViewStyle"],
                                      keys: [KeyPress(.arrowRight), KeyPress(.space)], interaction: "Right then Space",
                                      expected: "Second page content") {
            TabScene().style(.default)
        })
        scenarios.append(PerfScenario("link", covers: ["ChioLinkStyle"],
                                      keys: [KeyPress(.tab)], interaction: "Tab", expected: "Link focused") {
            LinkScene().style(.default)
        })
        scenarios.append(PerfScenario("progress-measurement", covers: ["ChioProgressViewStyle"],
                                      keys: [KeyPress(.return)], interaction: "Return to increase progress",
                                      expected: "0.85/1") {
            ProgressScene()
        })
        scenarios.append(PerfScenario("spinner-finished", covers: ["ChioSpinnerStyle"]) {
            Spinner(stage: .finished).style(.default)
        })
        for feedback in Feedback.allCases {
            scenarios.append(PerfScenario(feedback.rawValue, covers: [feedback.style],
                                          keys: [KeyPress(.return)], interaction: "Return to present",
                                          expected: "Synthetic feedback") {
                FeedbackScene(feedback: feedback).style(.default)
            })
        }
    }
}

private struct ThemeScene: View {
    @State private var message = "Choose an action"

    var body: some View {
        GroupBox("Synthetic workspace") {
            VStack(alignment: .leading) {
                Button("First") { message = "First action" }
                Button("Second") { message = "Second action" }
                Text(message)
            }
        }
        .frame(width: 52)
    }
}

private struct DisclosureScene: View {
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("Details", isExpanded: $expanded) {
            Text("Details open")
        }
        .frame(width: 52)
    }
}

private struct TabScene: View {
    @State private var selection = 0

    var body: some View {
        TabView(selection: $selection) {
            Tab("Overview", value: 0) { Text("First page content") }
            Tab("Settings", value: 1) { Text("Second page content") }
            Tab("Notes", value: 2) { Text("Third page content") }
        }
    }
}

private struct LinkScene: View {
    @FocusState private var linkFocused: Bool

    var body: some View {
        VStack {
            Button("Start") {}
            Link("Sample destination", destination: "https://example.invalid")
                .focused($linkFocused)
            Text(linkFocused ? "Link focused" : "Link idle")
        }
    }
}

private enum Feedback: String, CaseIterable {
    case alert, confirmation, toast

    var style: String {
        switch self {
        case .alert, .confirmation: "ChioPromptStyle"
        case .toast: "ChioToastStyle"
        }
    }
}

private struct FeedbackScene: View {
    let feedback: Feedback
    @State private var presented = false

    private var trigger: some View {
        Button("Show feedback") { presented = true }
    }

    var body: some View {
        switch feedback {
        case .alert:
            trigger.alert("Synthetic feedback", isPresented: $presented)
        case .confirmation:
            trigger.confirmationDialog("Synthetic feedback", isPresented: $presented) {
                Button("Dismiss") { presented = false }
            } message: {
                Text("Local synthetic action")
            }
        case .toast:
            trigger.toast("Synthetic feedback", isPresented: $presented,
                          style: ChioToastStyle(theme: .default, tone: .success), duration: nil)
        }
    }
}

private struct ProgressScene: View {
    @State private var progress = 0.64

    var body: some View {
        VStack {
            Button("Advance progress") { progress = 0.85 }
            ProgressView("Synthetic progress", value: progress, barWidth: 24)
                .progressViewStyle(ChioProgressViewStyle(theme: .btop, treatment: .measurement))
        }
        .style(.btop)
    }
}
