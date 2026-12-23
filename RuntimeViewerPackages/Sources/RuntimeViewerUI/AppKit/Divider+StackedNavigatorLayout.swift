#if os(macOS)

import AppKit
import UIFoundation

extension Divider {
    /// A line between a navigator page's list and the bars above or below it, which the page draws in its stacked
    /// layout, before macOS 26 only. `nil` from macOS 26, where the list runs under the bars and fades out there
    /// instead, as in Xcode (see `NavigatorScrollViewLayout`): the line is left out rather than hidden, because a hidden
    /// view still takes part in Auto Layout.
    public static func makeForStackedNavigatorLayout() -> Divider? {
        if #available(macOS 26.0, *) {
            nil
        } else {
            Divider()
        }
    }
}

#endif
