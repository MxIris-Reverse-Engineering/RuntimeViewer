#if os(macOS)

import AppKit
import UIFoundation

extension StatefulOutlineView {
    /// Opens rows the outline shows for the first time, so that they stay open when a filter has just ended.
    ///
    /// `endFiltering()` has the outline give back the expansion from before the filter on its next reload, which it
    /// makes itself, a turn of the main queue later, when the list did not change and nothing else reloads it. A row
    /// first shown in between was not open before the filter, so that reload closes it. The rows are opened at once,
    /// so that they are never drawn closed, and again after that reload.
    public func expandFirstShownItems(_ items: [Any]) {
        guard !items.isEmpty else { return }
        for item in items {
            expandItem(item)
        }
        // Behind the outline's own reload on the main queue: `endFiltering()` put that there before the list was sent.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for item in items where row(forItem: item) >= 0 && !isItemExpanded(item) {
                expandItem(item)
            }
        }
    }
}

#endif
