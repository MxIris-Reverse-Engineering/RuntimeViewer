import AppKit
@testable import IDEKit
import Testing
import RuntimeViewerUI

/// The placeholder's own account of its height, which a layout that sizes its parts itself makes room
/// by, against the height Auto Layout gives it.
@Suite("Skeleton placeholder height")
@MainActor
struct SkeletonPlaceholderHeightTests {
    @Test("the content height is the height the placeholder lays out at", arguments: [1, 5])
    func contentHeightMatchesTheLayout(rowCount: Int) {
        let placeholderView = SkeletonPlaceholderView.listPlaceholder(rowCount: rowCount)
        #expect(placeholderView.contentHeight == placeholderView.fittingSize.height)
    }
}
