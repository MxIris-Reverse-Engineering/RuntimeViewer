import Foundation
import Testing
@testable import RuntimeViewerAppCore

/// How wide the iOS family's tab strip makes its tabs (proposal `ios-editor-tab-strip`): an equal
/// share of the row, never narrower than the minimum, past which the row scrolls.
@Suite("EditorTabStripMetrics")
struct EditorTabStripMetricsTests {
    @Test("the row is the strip less its insets and the add button")
    func rowWidthLeavesRoomForTheInsetsAndTheAddButton() {
        let stripWidth: CGFloat = 402
        let expected = stripWidth - EditorTabStripMetrics.horizontalInset * 2 - EditorTabStripMetrics.addButtonWidth
        #expect(EditorTabStripMetrics.rowWidth(inStripWidth: stripWidth) == expected)
        #expect(EditorTabStripMetrics.rowWidth(inStripWidth: 10) == 0)
    }

    @Test("tabs share the row equally while they fit")
    func itemWidthFillsTheRowEqually() {
        let rowWidth: CGFloat = 606
        let width = EditorTabStripMetrics.itemWidth(forItemCount: 3, rowWidth: rowWidth)
        #expect(width == 198)
        #expect(width * 3 + EditorTabStripMetrics.itemSpacing * 2 == rowWidth)
        #expect(!EditorTabStripMetrics.scrollsHorizontally(itemCount: 3, rowWidth: rowWidth))
    }

    @Test("tabs stop at the minimum width and the row scrolls")
    func itemWidthStopsAtTheMinimumAndScrolls() {
        let rowWidth: CGFloat = 350
        #expect(EditorTabStripMetrics.itemWidth(forItemCount: 3, rowWidth: rowWidth) == EditorTabStripMetrics.minimumItemWidth)
        #expect(EditorTabStripMetrics.scrollsHorizontally(itemCount: 3, rowWidth: rowWidth))
        #expect(!EditorTabStripMetrics.scrollsHorizontally(itemCount: 2, rowWidth: rowWidth))
    }

    @Test("an empty row neither scrolls nor divides by zero")
    func emptyRow() {
        #expect(EditorTabStripMetrics.itemWidth(forItemCount: 0, rowWidth: 300) == EditorTabStripMetrics.minimumItemWidth)
        #expect(!EditorTabStripMetrics.scrollsHorizontally(itemCount: 0, rowWidth: 300))
    }
}
