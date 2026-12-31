extension Array where Element == PlacedReading {
    /// Keeps the first, lowest, highest and last reading of each dot column, in order.
    func thinned(columns: Int) -> Self {
        func column(_ index: Int) -> Int { Int(self[index].x * Double(columns - 1)) }

        var thinned: Self = []
        var first = startIndex
        while first < endIndex {
            let crowd = indices[first...].prefix { column($0) == column(first) }
            // Of equal readings, both searches find the earliest.
            let lowest = crowd.min { self[$0].value < self[$1].value } ?? first
            let highest = crowd.max { self[$0].value < self[$1].value } ?? first
            // One reading can be several of these, such as both first and lowest.
            let kept = Set([first, lowest, highest, crowd.endIndex - 1])
            thinned += kept.sorted().map { self[$0] }
            first = crowd.endIndex
        }
        return thinned
    }
}
