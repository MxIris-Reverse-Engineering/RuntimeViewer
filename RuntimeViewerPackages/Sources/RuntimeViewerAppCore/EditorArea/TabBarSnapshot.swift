import Foundation
import RuntimeViewerCore

/// One tab of an editor pane's tab bar, projected from a `DocumentTab`.
///
/// Carries only display-relevant data; icon resolution is left to the view
/// layer (`RuntimeObjectIcon`) so this stays platform-agnostic.
public struct TabBarItem: Hashable, Identifiable, Sendable {
    /// What a tab's icon stands for; the view layer turns it into an image.
    public enum Icon: Hashable, Sendable {
        /// An object of this kind (`RuntimeObjectIcon`).
        case object(RuntimeObjectKind)

        /// An image shown before any of its objects, as what it is part of
        /// (`RuntimeImageKind(ofImageAt:)`).
        case image(RuntimeImageKind)
    }

    /// The projected tab's `DocumentTab.id`.
    ///
    /// Carried so the item identifies its *tab* rather than its contents: `title` and `icon` do not,
    /// since two empty tabs — or two tabs opened on the same object — are equal on those alone. The
    /// tab bar matches items across a reload by equality, and a row that cannot be told from its
    /// neighbour is matched to the wrong button. It is also what a click on the tab reports, so the
    /// route names the tab rather than a position another route may have moved.
    public let id: DocumentTab.ID

    public let title: String

    /// What the tab's icon shows; `nil` for an empty tab.
    public let icon: Icon?

    public init(id: DocumentTab.ID, title: String, icon: Icon?) {
        self.id = id
        self.title = title
        self.icon = icon
    }

    /// The row a tab bar shows for `tab`.
    public init(tab: DocumentTab) {
        let icon: Icon? = switch tab.currentEntry?.content {
        case .object(let object, _)?: .object(object.kind)
        case .image(let path)?: .image(RuntimeImageKind(ofImageAt: path))
        case nil: nil
        }
        self.init(id: tab.id, title: tab.title, icon: icon)
    }

    /// The tab's icon as a value, for a menu that lists the tabs (the iOS family's tab button): the
    /// object's glyph at `NavigationHistorySnapshot.iconSize`, the size the Mac's tab bar draws it
    /// at, or the image kind, as a history menu shows a step; `nil` for an empty tab.
    public var iconDescriptor: IconDescriptor? {
        switch icon {
        case .object(let kind)?:
            .runtimeObject(kind, size: NavigationHistorySnapshot.iconSize)
        case .image(let kind)?:
            .imageKind(kind)
        case nil:
            nil
        }
    }
}

/// Immutable projection of an editor pane's `tabs` and active tab for its tab bar. Mirrors the
/// `NavigationHistorySnapshot` pattern.
public struct TabBarSnapshot: Hashable, Sendable {
    public let items: [TabBarItem]

    /// Index of the active tab in `items`.
    public let activeIndex: Int

    public init(items: [TabBarItem], activeIndex: Int) {
        self.items = items
        self.activeIndex = activeIndex
    }

    /// What the tab bar of `pane` shows.
    public init(pane: EditorPane) {
        self.init(items: pane.tabs.map(TabBarItem.init(tab:)), activeIndex: pane.activeTabIndex)
    }
}
