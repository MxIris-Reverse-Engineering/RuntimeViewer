#if os(macOS)

import AppKit
import UIFoundation

/// A `StatefulOutlineView` whose section headers can be shorter than their rows, with the rest of the row left empty
/// under the header.
///
/// From macOS 26 the list's scroll pocket draws a line along the bottom edge of the header pinned at the top. AppKit
/// takes that edge from the header's row view, and gives the view the whole of its row, so however tall the row is made,
/// the line lies right against the first object. A header shorter than its row is the only way to get room under the
/// line, for AppKit has no setting for it.
///
/// While the next header moves up to the pinned one, AppKit compares the pinned header's height with the next one's row:
/// equal, the next header takes over as soon as its title would go under the pinned one; different, as here, once it is
/// where the pinned one is.
public final class SectionedOutlineView: StatefulOutlineView {
    /// How far down its row a section header reaches; `nil` leaves it the whole row. Set it before the list has rows.
    public var sectionHeaderHeight: CGFloat?

    /// AppKit asks here for the row view of each row the delegate gives none. Under RxAppKit's sections those are the
    /// section headers: the delegate proxy asks the binding's row view provider, which only the objects have.
    public override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        let reusedView = super.makeView(withIdentifier: identifier, owner: owner)
        guard identifier == NSTableView.rowViewIdentifier, let sectionHeaderHeight else { return reusedView }
        let rowView = reusedView as? SectionHeaderRowView ?? SectionHeaderRowView()
        rowView.identifier = identifier
        rowView.maximumHeight = sectionHeaderHeight
        return rowView
    }

    /// A row view that keeps to the top of a row taller than itself.
    private final class SectionHeaderRowView: NSTableRowView {
        var maximumHeight: CGFloat = .greatestFiniteMagnitude

        /// AppKit sets the row's whole height again on every layout, and at times a frame it has just read back, so the
        /// height is limited rather than reduced.
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(NSSize(width: newSize.width, height: min(newSize.height, maximumHeight)))
        }
    }
}

#endif
