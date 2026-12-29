import Chio
import ChioMarkdown
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport

/// A long Markdown report whose top-level blocks differ in kind and height. Links are spread through all of it.
struct LongReport {
    /// The Markdown of each top-level block, in order.
    let blocks: [String]

    var document: MarkdownDocument { MarkdownDocument(blocks.joined(separator: "\n\n")) }

    /// Every kind of block, for each of `nights`.
    init(nights: ClosedRange<Int>) {
        blocks = nights.flatMap { night in
            LongReport.prose(night) + [
                "```swift\nlet night = \(night)\nprint(\"slept through night \\(night) without waking up\")\n```",
                "| Night \(night) | Hours |\n| --- | --- |\n| [Table \(night)](table-\(night).md) | \(night % 5 + 4) |",
                "---",
            ]
        }
    }

    /// Only headings, paragraphs, lists and quotes: links are the only things in it that take focus.
    init(proseNights nights: ClosedRange<Int>) {
        blocks = nights.flatMap(LongReport.prose)
    }

    private static func prose(_ night: Int) -> [String] {
        [
            "## Night \(night)",
            // The length changes from night to night, so the wrapped height does too.
            "Slept well. " + Array(repeating: "Ada turned over and slept on.", count: night % 4 + 1).joined(separator: " "),
            "Read the [summary \(night)](summary-\(night).md) first.",
            "- Heart rate \(50 + night)\n- Breathing, see [breaths \(night)](breaths-\(night).md)\n  - no pauses\n- Snoring",
            "睡眠時無呼吸の記録、第\(night)夜。いびきはほとんどなく、朝まで静かに眠った。",
            "> Ada felt rested. The doctor wrote [note \(night)](note-\(night).md).",
        ]
    }
}

/// What a test's reader page holds: the document, the scroll position and the links opened so far.
@MainActor
final class ReportReader {
    var document: MarkdownDocument
    var offset = ScrollCellOffset.zero
    private(set) var opened: [String] = []

    init(_ document: MarkdownDocument) {
        self.document = document
    }

    var position: Binding<ScrollCellOffset> {
        Binding(get: { self.offset }, set: { self.offset = $0 })
    }

    var view: some View {
        ScrollView(position: position) {
            MarkdownView(document, openLink: OpenLinkAction { destination in
                self.opened.append(destination.rawValue)
                return true
            })
        }
        .style(.default)
    }

    /// Every row of the document at `width`, drawn outside a scroll view.
    static func page(_ document: MarkdownDocument, width: Int) -> RasterSurface {
        DefaultRenderer().render(
            MarkdownView(document, openLink: OpenLinkAction { _ in true }).style(.default),
            proposal: ProposedSize(width: width, height: nil)
        ).rasterSurface
    }
}
