#if os(macOS)

import AppKit
import UIFoundation

extension FrameworkToolbox where Base: NSView {
    /// The size a view controller needs to show this view with `insets` around it: what to set as the controller's
    /// `preferredContentSize` when this view holds all of its content.
    ///
    /// Measure the content with this, never the controller's own `view.fittingSize`. Once `preferredContentSize` has been
    /// set, AppKit keeps constraints of that size on the controller's view (`NSViewController.preferredContentSize.height`,
    /// priority 501), and the view's fitting size meets them: it still grows with the content but never shrinks again, and a
    /// popover sized by it keeps the room of every row hidden since.
    @MainActor
    public func fittingSize(insetBy insets: NSEdgeInsets) -> NSSize {
        let contentSize = base.fittingSize
        return NSSize(
            width: contentSize.width + insets.left + insets.right,
            height: contentSize.height + insets.top + insets.bottom
        )
    }
}

#endif
