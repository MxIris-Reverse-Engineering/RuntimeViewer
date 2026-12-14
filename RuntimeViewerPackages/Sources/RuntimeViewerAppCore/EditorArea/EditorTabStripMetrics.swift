import Foundation

/// The measurements of the iOS family's tab strip, the row of tabs under an editor pane's
/// navigation bar (proposal `ios-editor-tab-strip`), and how wide its tabs are. The strip lays its
/// tabs out by these numbers; they live here so they can be tested, as the Mac's bars' do
/// (`EditorPaneBarMetrics`).
///
/// The tabs share the strip's width equally, as the Mac's tab bar shares its own, and never get
/// narrower than `minimumItemWidth`: once that many no longer fit, every tab keeps that width and
/// the row scrolls sideways. The add button sits at the strip's trailing end, outside the row.
public enum EditorTabStripMetrics {
    /// The strip's height, which also becomes the top safe area inset of the pages under it.
    public static let height: CGFloat = 36

    /// The narrowest a tab gets before the row starts to scroll.
    public static let minimumItemWidth: CGFloat = 120

    /// The room between two tabs.
    public static let itemSpacing: CGFloat = 6

    /// The room between the strip's edges and the row, and between the row and the add button.
    public static let horizontalInset: CGFloat = 8

    /// The room above and below the tabs inside the strip.
    public static let verticalInset: CGFloat = 3

    /// The add button's width, a square as tall as the strip.
    public static let addButtonWidth: CGFloat = 36

    /// The width the row of tabs has in a strip `stripWidth` wide: the strip less the insets and
    /// the add button. Never negative.
    public static func rowWidth(inStripWidth stripWidth: CGFloat) -> CGFloat {
        max(0, stripWidth - horizontalInset * 2 - addButtonWidth)
    }

    /// The width of each of `itemCount` tabs in a row `rowWidth` wide: an equal share of the row,
    /// never narrower than `minimumItemWidth`. `minimumItemWidth` for an empty row.
    public static func itemWidth(forItemCount itemCount: Int, rowWidth: CGFloat) -> CGFloat {
        guard itemCount > 0 else { return minimumItemWidth }
        let spacing = itemSpacing * CGFloat(itemCount - 1)
        let share = (rowWidth - spacing) / CGFloat(itemCount)
        return max(minimumItemWidth, share.rounded(.down))
    }

    /// Whether `itemCount` tabs overflow a row `rowWidth` wide, so that the row scrolls.
    public static func scrollsHorizontally(itemCount: Int, rowWidth: CGFloat) -> Bool {
        guard itemCount > 0 else { return false }
        let contentWidth = minimumItemWidth * CGFloat(itemCount) + itemSpacing * CGFloat(itemCount - 1)
        return contentWidth > rowWidth
    }
}
