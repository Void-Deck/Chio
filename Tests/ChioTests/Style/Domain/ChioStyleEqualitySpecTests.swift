import Chio
import SwiftTUIRuntime
import Testing

/// Each part of a `ChioStyle` counts in equality, and `replacing` changes one part of a new value only.
struct ChioStyleEqualitySpecTests {
    private static let parts: [@Sendable (ChioStyle) -> ChioStyle] = [
        { $0.replacing(colors: $0.colors.replacing(accent: .red)) },
        { $0.replacing(spacing: $0.spacing.replacing(hintGap: 7)) },
        { $0.replacing(treatments: $0.treatments.replacing(selectionMarker: "*")) },
        { $0.replacing(syntax: $0.syntax.replacing(keyword: .red)) },
        { $0.replacing(map: $0.map.replacing(water: .red)) },
        { $0.replacing(gauge: $0.gauge.replacing(needle: .red)) },
        { $0.replacing(surfaces: $0.surfaces.replacing(canvas: .color(.red))) },
    ]

    @Test("A change to any one part makes a different style and leaves the original as it was", arguments: parts.indices)
    func changedPart(index: Int) {
        let original = ChioStyle.btop
        let changed = Self.parts[index](original)

        #expect(changed != original)
        #expect(original == .btop)
        // Two values built apart from the same parts are equal.
        #expect(changed == Self.parts[index](.btop))
        #expect(changed == ChioStyle(
            colors: changed.colors, spacing: changed.spacing, treatments: changed.treatments, syntax: changed.syntax,
            map: changed.map, gauge: changed.gauge, surfaces: changed.surfaces
        ))
        // Putting the original parts back gives the original style.
        #expect(changed.replacing(
            colors: original.colors, spacing: original.spacing, treatments: original.treatments, syntax: original.syntax,
            map: original.map, gauge: original.gauge, surfaces: original.surfaces
        ) == original)
    }
}
