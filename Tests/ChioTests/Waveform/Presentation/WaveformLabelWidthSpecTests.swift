import Chio
import SwiftTUIRuntime
import Testing

/// Spec tests for event labels whose characters take two terminal cells.
/// The window is one second per cell, so an event's start is also its column.
@MainActor
struct WaveformLabelWidthSpecTests {
    private let apnea = "睡眠時無呼吸"  // Six characters, twelve cells.

    @Test("A wide label is drawn whole, in its tone colour", arguments: WaveformEvent.Tone.allCases)
    func completeLabel(tone: WaveformEvent.Tone) throws {
        let row = try eventRow([(start: 3, label: apnea, tone: tone)], width: 40)
        let colors = ChioStyle.default.colors
        let toneColor = switch tone {
        case .muted: colors.mutedText
        case .warning: colors.warning
        case .error: colors.error
        }

        #expect(text(row) == "   睡眠時無呼吸")
        #expect(row[3..<15].filter { $0.spanWidth == 2 }.count == 6)
        #expect(row[3..<15].filter { $0.spanWidth == 2 }.allSatisfy { $0.style?.foregroundColor == toneColor })
    }

    @Test("A label fits when its cells reach the row's last cell, and not one cell further")
    func rowEnd() throws {
        #expect(text(try eventRow([(start: 8, label: apnea, tone: .warning)], width: 20)) == "        睡眠時無呼吸")
        #expect(text(try eventRow([(start: 9, label: apnea, tone: .warning)], width: 20)) == "         ▾")
        // Sixteen characters is the longest label an event accepts: thirty-two cells here.
        let longest = "睡眠時無呼吸症候群の記録と解析結"
        #expect(longest.count == WaveformEvent.maximumLabelLength)
        #expect(text(try eventRow([(start: 0, label: longest, tone: .muted)], width: 32)) == longest)
        #expect(text(try eventRow([(start: 0, label: longest, tone: .muted)], width: 31)) == "▾")
    }

    @Test("A wide label keeps one blank cell before the next event")
    func followingEvent() throws {
        #expect(text(try eventRow([(start: 0, label: apnea, tone: .warning), (start: 13, label: "OA", tone: .error)],
                                  width: 30)) == "睡眠時無呼吸 OA")
        // At cell 12 the next event would touch the label, so the first event becomes a marker.
        #expect(text(try eventRow([(start: 0, label: apnea, tone: .warning), (start: 12, label: "OA", tone: .error)],
                                  width: 30)) == "▾           OA")
    }

    @Test("Label width counts cells for mixed text, emoji and combining accents", arguments: [
        (label: "OA 無呼吸", cells: 9),
        (label: "🩺 確認", cells: 7),
        (label: "Apne\u{301}e", cells: 5),
    ])
    func mixedWidths(label: String, cells: Int) throws {
        #expect(text(try eventRow([(start: 0, label: label, tone: .muted)], width: cells)) == label)
        #expect(text(try eventRow([(start: 0, label: label, tone: .muted)], width: cells - 1)) == "▾")
    }

    @Test("A label that takes no cells cannot be read, so its event is a marker in its tone colour")
    func labelWithoutCells() throws {
        let loneAccent = "\u{301}"
        let row = try eventRow([(start: 4, label: loneAccent, tone: .error)], width: 20)

        #expect(text(row) == "    ▾")
        #expect(row[4].style?.foregroundColor == ChioStyle.default.colors.error)
    }

    @Test("The spoken summary names a wide label whether it is drawn or replaced by a marker", arguments: [40, 11])
    func spokenSummary(width: Int) throws {
        let frame = try rendered([(start: 0, label: apnea, tone: .warning)], width: width)

        #expect(frame.semanticSnapshot.accessibilityNodes.contains {
            $0.label?.hasSuffix(" Events: 1 (睡眠時無呼吸).") == true
        })
    }

    private func eventRow(_ events: [(start: Int, label: String, tone: WaveformEvent.Tone)],
                          width: Int) throws -> [RasterCell] {
        try #require(try rendered(events, width: width).rasterSurface.cells.first)
    }

    private func rendered(_ events: [(start: Int, label: String, tone: WaveformEvent.Tone)],
                          width: Int) throws -> RenderSnapshot {
        let waveform = Waveform(
            try WaveformSamples(start: .zero, rate: 1, values: [1, 2]),
            window: try HistoryInterval(start: .zero, end: .seconds(width)),
            scale: try .fixed(lower: 0, upper: 2), mode: .magnitude,
            events: try events.map {
                try WaveformEvent(start: .seconds($0.start), duration: .seconds(1), label: $0.label, tone: $0.tone)
            })
        return DefaultRenderer().render(waveform.frame(width: width, height: 3).style(.default),
                                        proposal: ProposedSize(width: width, height: 3))
    }

    /// The row as a reader sees it: wide characters once each, and no trailing blanks.
    private func text(_ row: [RasterCell]) -> String {
        let glyphs = row.filter { $0.spanWidth > 0 }.map(\.character)
        return String(glyphs.prefix((glyphs.lastIndex { $0 != " " } ?? -1) + 1))
    }
}
