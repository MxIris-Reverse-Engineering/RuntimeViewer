#if os(macOS)

import AppKit
import UIFoundation

extension StatefulOutlineView {
    /// Opens rows the outline shows for the first time.
    public func expandFirstShownItems(_ items: [Any]) {
        for item in items {
            expandItem(item)
        }
    }
}

#endif
