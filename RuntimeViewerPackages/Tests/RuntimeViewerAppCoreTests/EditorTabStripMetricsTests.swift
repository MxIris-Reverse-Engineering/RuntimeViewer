import Foundation
import Testing
@testable import RuntimeViewerAppCore

/// How wide the iOS family's tab strip makes its tabs (proposal `ios-editor-tab-strip`): an equal
/// share of the row, never narrower than the minimum, past which the row scrolls.
@Suite("EditorTabStripMetrics")
struct EditorTabStripMetricsTests {
    @Test("tabs share the row equally while they fit")
    func itemWidthFillsTheRowEqually() {
        let rowWidth: CGFloat = 606
        let width = EditorTabStripMetrics.itemWidth(forItemCount: 3, rowWidth: rowWidth)
        #expect(width == 198)
        #expect(width * 3 + EditorTabStripMetrics.itemSpacing * 2 == rowWidth)
    }

    @Test("tabs stop at the minimum width, past which the row scrolls")
    func itemWidthStopsAtTheMinimum() {
        let rowWidth: CGFloat = 350
        #expect(EditorTabStripMetrics.itemWidth(forItemCount: 3, rowWidth: rowWidth) == EditorTabStripMetrics.minimumItemWidth)
        #expect(EditorTabStripMetrics.itemWidth(forItemCount: 2, rowWidth: rowWidth) == 172)
    }

    @Test("an empty row does not divide by zero")
    func emptyRow() {
        #expect(EditorTabStripMetrics.itemWidth(forItemCount: 0, rowWidth: 300) == EditorTabStripMetrics.minimumItemWidth)
    }
}
