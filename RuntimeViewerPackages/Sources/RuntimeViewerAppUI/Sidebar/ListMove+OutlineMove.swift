#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import Foundation
import RuntimeViewerAppCore
import RuntimeViewerArchitectures

extension ListMove {
    /// The move `outlineMove` makes among the rows of an outline's first level, which a bookmark
    /// list shows as a flat list; `nil` for a move into, out of or inside a row's children, which a
    /// flat list does not have.
    public init?(_ outlineMove: OutlineMove) {
        guard outlineMove.sourceParentPath == nil, outlineMove.destinationParentPath == nil else { return nil }
        self.init(sourceOffsets: outlineMove.sourceIndexes, destinationOffset: outlineMove.destinationIndex)
    }
}

#endif
