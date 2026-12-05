import Foundation

/// An occurrence placed in a column of its overlap cluster.
public struct PlacedOccurrence: Identifiable, Hashable, Sendable {
    public let occurrence: Occurrence
    public let column: Int
    public let columnCount: Int

    public var id: OccurrenceID { occurrence.id }
}

/// Side-by-side columns for overlapping blocks. Blocks that overlap, directly or through a
/// chain, form a cluster that shares one column count; a later block reuses the first column
/// whose block has ended.
public enum OverlapLayout {
    public static func columns(for occurrences: [Occurrence]) -> [PlacedOccurrence] {
        let sorted = occurrences.sorted { lhs, rhs in
            lhs.start == rhs.start ? lhs.end > rhs.end : lhs.start < rhs.start
        }
        var result: [PlacedOccurrence] = []
        var cluster: [(Occurrence, Int)] = []
        var columnEnds: [Date] = []
        var clusterEnd = Date.distantPast

        func flush() {
            let count = max(columnEnds.count, 1)
            result += cluster.map { PlacedOccurrence(occurrence: $0.0, column: $0.1, columnCount: count) }
            cluster.removeAll()
            columnEnds.removeAll()
        }

        for occurrence in sorted {
            if occurrence.start >= clusterEnd {
                flush()
            }
            if let free = columnEnds.firstIndex(where: { $0 <= occurrence.start }) {
                columnEnds[free] = occurrence.end
                cluster.append((occurrence, free))
            } else {
                columnEnds.append(occurrence.end)
                cluster.append((occurrence, columnEnds.count - 1))
            }
            clusterEnd = max(clusterEnd, occurrence.end)
        }
        flush()
        return result
    }
}
