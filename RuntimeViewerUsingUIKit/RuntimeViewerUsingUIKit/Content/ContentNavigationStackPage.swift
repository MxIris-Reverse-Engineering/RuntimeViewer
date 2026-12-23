#if canImport(UIKit)

import UIKit
import RuntimeViewerApplication

/// A page of the content column, which shows the active tab's history a page per step: the step it
/// shows, which `ContentCoordinator` compares with the tab's to line the stack up with it, the pane's
/// bar items it carries, and the scroll view the tab strip's scroll edge effect follows.
protocol ContentNavigationStackPage: UIViewController {
    /// The step the page shows, given by `ContentCoordinator` as it makes the page.
    var navigationStackStep: RuntimeNavigationStackStep { get }

    /// The pane's own items — Forward — made by `ContentNavigationController` for this page. Set
    /// before the view loads; the page puts them to the right of its own items.
    var paneBarButtonItems: [UIBarButtonItem] { get set }

    /// The scroll view that shows the page's content, which the tab strip's scroll edge effect follows
    /// (iOS 26 on); `nil` for a page without one.
    var edgeEffectScrollView: UIScrollView? { get }
}

extension ContentNavigationStackPage {
    var edgeEffectScrollView: UIScrollView? {
        nil
    }

    /// Puts `paneBarButtonItems` at the right end of the navigation bar, `pageBarButtonItems` — the
    /// page's own, such as Find — to their left. The first of `rightBarButtonItems` is the rightmost.
    func placeBarButtonItems(after pageBarButtonItems: [UIBarButtonItem] = []) {
        navigationItem.rightBarButtonItems = paneBarButtonItems + pageBarButtonItems
    }
}

#endif
