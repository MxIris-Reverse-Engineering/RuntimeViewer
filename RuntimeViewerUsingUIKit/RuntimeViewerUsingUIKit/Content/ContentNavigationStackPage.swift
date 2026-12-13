#if canImport(UIKit)

import UIKit
import RuntimeViewerApplication

/// A page of the content column, which shows the active tab's history a page per step: the step it
/// shows, which `ContentCoordinator` compares with the tab's to line the stack up with it, and the
/// pane's bar items it carries.
protocol ContentNavigationStackPage: UIViewController {
    /// The step the page shows, given by `ContentCoordinator` as it makes the page.
    var navigationStackStep: NavigationStackStep { get }

    /// The pane's own items — Forward, and the tab button — made by `ContentNavigationController`
    /// for this page. Set before the view loads; the page puts them to the right of its own items.
    var paneBarButtonItems: [UIBarButtonItem] { get set }
}

extension ContentNavigationStackPage {
    /// Puts `paneBarButtonItems` at the right end of the navigation bar, `pageBarButtonItems` — the
    /// page's own, such as Find — to their left. The first of `rightBarButtonItems` is the rightmost.
    func placeBarButtonItems(after pageBarButtonItems: [UIBarButtonItem] = []) {
        navigationItem.rightBarButtonItems = paneBarButtonItems + pageBarButtonItems
    }
}

#endif
