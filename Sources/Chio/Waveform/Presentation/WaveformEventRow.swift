import SwiftTUIViews

/// Pure stable event ordering and cell placement.
struct WaveformEventRow {
    struct Glyph {
        let character: Character
        let tone: WaveformEvent.Tone
    }
    let glyphs: [Glyph]
    let visible: [WaveformEvent]

    init(events: [WaveformEvent], window: HistoryInterval, width: Int) {
        let windowStart = window.range.lowerBound
        let windowEnd = window.range.upperBound
        visible = events.enumerated().filter {
            let event = $0.element
            let startsBeforeWindowEnd = event.start <= windowEnd
            let startsInsideWindow = event.start >= windowStart
            let extendsIntoWindow = event.duration > windowStart - event.start
            return startsBeforeWindowEnd && (startsInsideWindow || extendsIntoWindow)
        }.sorted {
            if $0.element.start == $1.element.start { return $0.offset < $1.offset }
            return $0.element.start < $1.element.start
        }.map(\.element)
        guard width > 0 else { glyphs = []; return }
        let windowDurationSeconds = WaveformTime.seconds(windowEnd - windowStart)
        let anchors = visible.map {
            let position = WaveformTime.seconds($0.start - windowStart) / windowDurationSeconds * Double(width)
            // A visible range may start far before a subsecond window. Clamp
            // in Double before converting, including the exact right endpoint.
            if position <= 0 { return 0 }
            if position >= Double(width - 1) { return width - 1 }
            return Int(position.rounded(.down))
        }
        var columnSlots = [Glyph?](repeating: Glyph(character: " ", tone: .muted), count: width)
        var lastOccupiedColumn = -2
        for (index, event) in visible.enumerated() {
            let anchor = anchors[index]
            let nextAnchor = index + 1 < anchors.count ? anchors[index + 1] : width + 1
            let label = layoutText(for: event.label, width: nil)
            let hasDrawableWidth = label.size.width > 0
            let labelEnd = anchor + label.size.width - 1
            let hasRowSpace = labelEnd < width
            let hasLeadingGap = anchor >= lastOccupiedColumn + 2
            let hasTrailingGap = labelEnd + 1 < nextAnchor
            if hasDrawableWidth && hasRowSpace && hasLeadingGap && hasTrailingGap {
                var column = anchor
                for cluster in label.lines.flatMap(\.clusters) where cluster.cellWidth > 0 {
                    columnSlots[column] = Glyph(character: cluster.character, tone: event.tone)
                    let nextColumn = column + cluster.cellWidth
                    // A wide glyph paints its own continuation cells.
                    for continuation in (column + 1)..<nextColumn { columnSlots[continuation] = nil }
                    column = nextColumn
                }
                lastOccupiedColumn = labelEnd
            } else {
                let tone = if let glyph = columnSlots[anchor], glyph.character == "▾",
                              Self.severity(glyph.tone) > Self.severity(event.tone) {
                    glyph.tone
                } else {
                    event.tone
                }
                columnSlots[anchor] = Glyph(character: "▾", tone: tone)
                lastOccupiedColumn = max(lastOccupiedColumn, anchor)
            }
        }
        glyphs = columnSlots.compactMap { $0 }
    }

    private static func severity(_ tone: WaveformEvent.Tone) -> Int {
        switch tone {
        case .muted: 0
        case .warning: 1
        case .error: 2
        }
    }
}
