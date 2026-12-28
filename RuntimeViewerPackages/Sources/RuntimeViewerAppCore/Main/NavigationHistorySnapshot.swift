import Foundation
import RuntimeViewerCore

/// One row of a navigation-history menu.
///
/// On the Mac, RuntimeViewerAppUI makes it `RxMenuItemRepresentable`, which lets
/// `NSMenu.rx.items(source:)` build the rows: it stores the item in `representedObject`, which
/// `rx.itemSelected(_:)` hands back on click.
public struct NavigationHistoryItem: Hashable, Sendable {
    /// Index into the focused tab's `NavigationHistory.entries`, translated
    /// straight into `SelectionRoute.jump(toIndex:)` on click.
    public let index: Int

    public let displayName: String

    /// The step's icon: the object's glyph, or for an image the kind of what it is part of. The
    /// menu draws an image kind as it is, coloured, as every menu of images does.
    public let icon: IconDescriptor

    public var title: String { displayName }

    public init(index: Int, displayName: String, icon: IconDescriptor) {
        self.index = index
        self.displayName = displayName
        self.icon = icon
    }

    /// The row of `entry`, the step at `index`: its history title and its icon — the object's
    /// glyph at the menus' size, or for an image the kind of what it is part of.
    public init(entry: NavigationEntry, index: Int) {
        let icon: IconDescriptor = switch entry.content {
        case .object(let object, _):
            .runtimeObject(object.kind, size: NavigationHistorySnapshot.iconSize)
        case .image(let path):
            .imageKind(RuntimeImageKind(ofImageAt: path))
        }
        self.init(index: index, displayName: entry.historyTitle, icon: icon)
    }
}

/// Immutable projection of the focused editor pane's active tab's
/// `NavigationHistory` for the toolbar's back / forward history menus.
///
/// Built from a tab's history with `init(history:)` — in `MainViewModel` for the toolbar — and drawn
/// by the window controller's history menus.
public struct NavigationHistorySnapshot: Hashable, Sendable {
    /// Same order as the history's entries — oldest entry first.
    public let items: [NavigationHistoryItem]

    /// The history's `currentIndex`, `-1` when the tab has shown nothing.
    public let currentIndex: Int

    /// Icon edge length for menu rows. Deliberately smaller than
    /// `RuntimeObjectIcon.defaultIconSize` (18, what the sidebar uses):
    /// an 18pt image forces AppKit to grow the menu row beyond the
    /// standard height. 16 keeps the same NSIcon look at the size
    /// menus are designed around.
    public static let iconSize: CGFloat = 16

    public init(items: [NavigationHistoryItem], currentIndex: Int) {
        self.items = items
        self.currentIndex = currentIndex
    }

    /// Every step of `history`, oldest first, and the step on screen (`-1` for a tab that has shown
    /// nothing).
    public init(history: RuntimeNavigationHistory) {
        self.init(
            items: history.entries.enumerated().map { entryIndex, entry in
                NavigationHistoryItem(entry: entry, index: entryIndex)
            },
            currentIndex: history.currentIndex ?? -1
        )
    }

    /// Entries reachable by going back, nearest first — the first row is
    /// where a single click of the back button would land (Safari
    /// ordering).
    public var backwardItems: [NavigationHistoryItem] {
        guard currentIndex > 0 else { return [] }
        return Array(items.prefix(currentIndex).reversed())
    }

    /// Entries reachable by going forward, nearest first.
    public var forwardItems: [NavigationHistoryItem] {
        guard currentIndex >= 0, currentIndex < items.count - 1 else { return [] }
        return Array(items[(currentIndex + 1)...])
    }
}
