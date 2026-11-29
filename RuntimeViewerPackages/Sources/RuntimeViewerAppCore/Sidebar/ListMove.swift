import Foundation

/// One move of rows in a flat list, as SwiftUI's `onMove(perform:)` reports it: the offsets of the
/// moved rows before the move, and the offset in front of which they land, counted before the move
/// too — moving the first of three rows to the end is `sourceOffsets: [0], destinationOffset: 3`.
///
/// The bookmark lists take it, whichever list view produced it: the Mac's outline reports an
/// `OutlineMove`, which RuntimeViewerAppUI turns into one of these.
public struct ListMove: Hashable, Sendable {
    public var sourceOffsets: IndexSet
    public var destinationOffset: Int

    public init(sourceOffsets: IndexSet, destinationOffset: Int) {
        self.sourceOffsets = sourceOffsets
        self.destinationOffset = destinationOffset
    }
}

extension Array {
    /// Moves the rows `listMove` names, as SwiftUI's `move(fromOffsets:toOffset:)` does: the moved
    /// rows keep their order and land together in front of the row that was at the destination.
    /// A move that names no row, or a row out of range, changes nothing; a destination out of range
    /// is clamped to the array.
    public mutating func move(_ listMove: ListMove) {
        let sortedOffsets = listMove.sourceOffsets.sorted()
        guard !sortedOffsets.isEmpty, sortedOffsets.allSatisfy(indices.contains) else { return }

        // Each moved row in front of the destination takes one place out from in front of it.
        var destinationOffset = listMove.destinationOffset
        for sourceOffset in sortedOffsets.reversed() where sourceOffset < destinationOffset {
            destinationOffset -= 1
        }

        let movedElements = sortedOffsets.map { self[$0] }
        for sourceOffset in sortedOffsets.reversed() {
            remove(at: sourceOffset)
        }
        insert(contentsOf: movedElements, at: Swift.max(0, Swift.min(destinationOffset, count)))
    }
}
