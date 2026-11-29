import Foundation
import SwiftTUIRuntime

@main
enum ProbeIndexedList {
    @MainActor
    static func main() {
        let viewport = ProposedViewSize(width: 100, height: 30)
        for count in [1_000, 10_000] {
            let items = (0..<count).map(Row.init)
            for layout in Layout.allCases {
                let builds = RowBuilds()
                let surface = DefaultRenderer().render(
                    Scene(items: items, layout: layout, builds: builds),
                    proposal: viewport
                ).rasterSurface
                let labels = surface.lines.compactMap { line in
                    line.range(of: "Probe row ").flatMap { range in
                        Int(line[range.upperBound...].prefix(while: \.isNumber))
                    }
                }
                print("\(layout.rawValue) rows=\(count) built=\(builds.ids.count)",
                      "visible=\(labels.count) height=\(surface.size.height)",
                      "first=\(labels.first.map(String.init) ?? "none")")
            }
        }
    }
}

private enum Layout: String, CaseIterable {
    case root
    case stack
    case scroll
    case scrolledPastHeader
    case flexibleStack
    case boundedStack
    case fixedSize
    case boundedFixedSize
}

private struct Row: Identifiable {
    let id: Int
}

@MainActor
private final class RowBuilds {
    private(set) var ids: Set<Int> = []

    func label(for row: Row) -> Text {
        ids.insert(row.id)
        return Text("Probe row \(row.id)")
    }
}

private struct Scene: View {
    let items: [Row]
    let layout: Layout
    let builds: RowBuilds

    var body: some View {
        switch layout {
        case .root:
            list
        case .stack:
            stack { list }
        case .scroll:
            ScrollView { stack { list } }
        case .scrolledPastHeader:
            ScrollView(.vertical, position: .constant(.init(x: 0, y: 80))) {
                stack(headerHeight: 40) { list }
            }
        case .flexibleStack:
            stack { list.frame(maxWidth: .infinity, maxHeight: .infinity) }
        case .boundedStack:
            stack { boundedList }
        case .fixedSize:
            stack { list }.fixedSize(horizontal: false, vertical: true)
        case .boundedFixedSize:
            stack { boundedList }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private var list: some View {
        List(items) { row in
            builds.label(for: row)
        }
    }

    private var boundedList: some View {
        list.frame(maxWidth: .infinity, idealHeight: .finite(1), maxHeight: .infinity)
    }

    private func stack<Content: View>(headerHeight: Int = 1, @ViewBuilder content: () -> Content) -> some View {
        VStack {
            Text("Probe header").frame(height: headerHeight)
            content()
            Text("Probe footer")
        }
    }
}
