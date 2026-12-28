import Foundation
import RuntimeViewerCore

/// What a tab's icon stands for; the view layer turns it into an image.
public enum RuntimeTabIcon: Hashable, Sendable {
    /// An object of this kind (`RuntimeObjectIcon`).
    case object(RuntimeObjectKind)

    /// An image shown before any of its objects, as what it is part of
    /// (`RuntimeImageKind(ofImageAt:)`).
    case image(RuntimeImageKind)

    /// The icon as a value, for the iOS family's tab strip (`EditorTabStripAdapter`): the object's
    /// glyph at `NavigationHistorySnapshot.iconSize`, the size the Mac's tab bar draws it at, or the
    /// image kind, as a history menu shows a step.
    public var iconDescriptor: IconDescriptor {
        switch self {
        case .object(let kind):
            .runtimeObject(kind, size: NavigationHistorySnapshot.iconSize)
        case .image(let kind):
            .imageKind(kind)
        }
    }

    /// The icon of a tab showing `entry`.
    init(entry: NavigationEntry) {
        self = switch entry.content {
        case .object(let object, _): .object(object.kind)
        case .image(let path): .image(RuntimeImageKind(ofImageAt: path))
        }
    }
}

/// One tab of an editor pane's tab bar. Its `id` is the tab's, so a row is told from its neighbour —
/// two empty tabs, or two on the same object, are equal in title and icon — and a click names the
/// tab rather than a position another route may have moved.
public typealias RuntimeTabBarItem = TabBarItem<DocumentTabIdentifier, RuntimeTabIcon>

/// The tabs an editor pane's tab bar shows, and the active one. Mirrors the
/// `NavigationHistorySnapshot` pattern.
public typealias RuntimeTabBarSnapshot = TabBarSnapshot<DocumentTabIdentifier, RuntimeTabIcon>

extension TabBarSnapshot where TabIdentifier == DocumentTabIdentifier, Icon == RuntimeTabIcon {
    /// What the tab bar of `pane` shows.
    public init(pane: RuntimeEditorPane) {
        self.init(
            items: pane.tabs.map { tab in
                RuntimeTabBarItem(id: tab.id, title: tab.title, icon: tab.currentEntry.map(RuntimeTabIcon.init(entry:)))
            },
            activeIndex: pane.activeTabIndex
        )
    }
}
