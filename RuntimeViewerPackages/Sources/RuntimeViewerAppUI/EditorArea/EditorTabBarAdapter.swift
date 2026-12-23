#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import AppKitPlus
import RuntimeViewerAppCore
import RuntimeViewerArchitectures

/// Puts an editor pane's tabs on AppKitPlus's `NSTabBar` (proposal `appkitplus-tab-bar`), kept out
/// of the view controller so it can be tested.
///
/// The pane's `TabBarSnapshot` decides what the bar shows. `apply(_:)` keeps one `NSTabBarItem` per
/// tab for as long as the tab is in the snapshot, and the bar matches items by identity, so a tab
/// that moves slides to its new place, a new tab grows in, and a tab whose title changes keeps its
/// place. What the user does comes back as the tab's `DocumentTabIdentifier`, which the view model turns
/// into a route. The bar tells its delegate only about the user's actions, never about what
/// `apply(_:)` changes, so a snapshot reports nothing.
///
/// The bar closes a tab itself, as AppKit's window tab bar does: it holds the other tabs' widths
/// until the pointer leaves the bar, so that the next tab's close button lands under the pointer,
/// and selects the tab after the closed one — the one before it when the closed one was the last —
/// which is `EditorArea.closeTab(_:)`'s rule too. That selection is the bar's, not the user's, and
/// is not reported: reported, it would give this pane the focus, which closing a tab in a pane
/// without it does not. A close the router turns down — the snapshot still holds the tab on the
/// next turn of the run loop — puts the snapshot back, and the tab with it.
@MainActor
public final class EditorTabBarAdapter: NSObject {
    private let tabBar: NSTabBar

    /// The item each tab of the snapshot is shown by.
    private var itemsByTabIdentifier: [DocumentTabIdentifier: NSTabBarItem] = [:]

    /// What each item shows, so that `apply(_:)` sets a title or an image only when it changed.
    private var displayedRowsByTabIdentifier: [DocumentTabIdentifier: RuntimeTabBarItem] = [:]

    /// The snapshot last applied, which a close the router turns down puts back.
    private var currentSnapshot = RuntimeTabBarSnapshot(items: [], activeIndex: -1)

    /// Set from a close until the next turn of the run loop, so that the selection the bar makes
    /// after the close is not reported as the user's (`tabBar(_:didClose:)`).
    private var isHandlingClose = false

    private let tabSelectedRelay = PublishRelay<DocumentTabIdentifier>()

    private let tabClosedRelay = PublishRelay<DocumentTabIdentifier>()

    private let tabsReorderedRelay = PublishRelay<[DocumentTabIdentifier]>()

    /// A tab the user selected.
    public var tabSelected: Signal<DocumentTabIdentifier> {
        tabSelectedRelay.asSignal()
    }

    /// A tab the user closed. The bar has already taken it out; a close the router turns down puts
    /// it back.
    public var tabClosed: Signal<DocumentTabIdentifier> {
        tabClosedRelay.asSignal()
    }

    /// The tabs in the order a drag left them.
    public var tabsReordered: Signal<[DocumentTabIdentifier]> {
        tabsReorderedRelay.asSignal()
    }

    /// The context menu of a tab, asked as the user right-clicks it. The pane's view controller
    /// builds it, because the commands' titles are the app's.
    public var menuProvider: ((DocumentTabIdentifier) -> NSMenu?)?

    public init(tabBar: NSTabBar) {
        self.tabBar = tabBar
        super.init()
        tabBar.delegate = self
    }

    /// Shows `snapshot`: its tabs in its order, the active one selected.
    public func apply(_ snapshot: RuntimeTabBarSnapshot) {
        currentSnapshot = snapshot
        var keptItemsByTabIdentifier: [DocumentTabIdentifier: NSTabBarItem] = [:]
        var keptRowsByTabIdentifier: [DocumentTabIdentifier: RuntimeTabBarItem] = [:]
        let orderedItems = snapshot.items.map { row in
            let item = itemsByTabIdentifier[row.id] ?? Self.makeItem(for: row.id)
            Self.update(item, toShow: row, insteadOf: displayedRowsByTabIdentifier[row.id])
            keptItemsByTabIdentifier[row.id] = item
            keptRowsByTabIdentifier[row.id] = row
            return item
        }
        itemsByTabIdentifier = keptItemsByTabIdentifier
        displayedRowsByTabIdentifier = keptRowsByTabIdentifier
        tabBar.setItems(orderedItems, animated: true)
        tabBar.selectedItem = orderedItems.indices.contains(snapshot.activeIndex) ? orderedItems[snapshot.activeIndex] : nil
    }

    private static func makeItem(for tabIdentifier: DocumentTabIdentifier) -> NSTabBarItem {
        let item = NSTabBarItem()
        item.representedObject = tabIdentifier
        return item
    }

    /// A new item starts with an empty title and no image, which a row that shows neither keeps.
    private static func update(_ item: NSTabBarItem, toShow row: RuntimeTabBarItem, insteadOf displayedRow: RuntimeTabBarItem?) {
        if displayedRow?.title != row.title {
            item.title = row.title
        }
        if displayedRow?.icon != row.icon {
            item.image = image(for: row.icon)
        }
    }

    /// The tab's icon: an object's glyph, or an image's kind drawn as it is, in the kind's colour,
    /// as the jump bar draws it. The bar draws it at 16 points and does not tint it.
    private static func image(for icon: RuntimeTabIcon?) -> NSImage? {
        switch icon {
        case .object(let kind)?:
            RuntimeObjectIcon.icon(for: kind, size: 16)
        case .image(let kind)?:
            kind.coloredIcon
        case nil:
            nil
        }
    }

    private static func tabIdentifier(of item: NSTabBarItem) -> DocumentTabIdentifier? {
        item.representedObject as? DocumentTabIdentifier
    }
}

// MARK: - NSTabBarDelegate

extension EditorTabBarAdapter: NSTabBarDelegate {
    public func tabBar(_ tabBar: NSTabBar, didSelect item: NSTabBarItem) {
        guard !isHandlingClose, let tabIdentifier = Self.tabIdentifier(of: item) else { return }
        tabSelectedRelay.accept(tabIdentifier)
    }

    /// The bar has taken the tab out and, when it was selected, selected the next one, which it
    /// reports right after this. The router answers the close at once — the snapshot comes back
    /// before `accept` returns — so on the next turn of the run loop a snapshot that still holds
    /// the tab means the close was turned down.
    public func tabBar(_ tabBar: NSTabBar, didClose item: NSTabBarItem) {
        guard let tabIdentifier = Self.tabIdentifier(of: item) else { return }
        isHandlingClose = true
        tabClosedRelay.accept(tabIdentifier)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            isHandlingClose = false
            if currentSnapshot.items.contains(where: { $0.id == tabIdentifier }) {
                apply(currentSnapshot)
            }
        }
    }

    /// The bar has already moved the item; the view model works out which tab moved from the new
    /// order. Tabs are never pinned, so the index always changed.
    public func tabBar(_ tabBar: NSTabBar, didMove item: NSTabBarItem, from fromIndex: Int, to toIndex: Int) {
        let reorderedTabIdentifiers = tabBar.items.compactMap(Self.tabIdentifier(of:))
        guard reorderedTabIdentifiers.count == tabBar.items.count else { return }
        tabsReorderedRelay.accept(reorderedTabIdentifiers)
    }

    /// `nil` off the tabs: the bar then shows no menu.
    public func tabBar(_ tabBar: NSTabBar, menuFor item: NSTabBarItem?, event: NSEvent) -> NSMenu? {
        guard let item, let tabIdentifier = Self.tabIdentifier(of: item) else { return nil }
        return menuProvider?(tabIdentifier)
    }
}

#endif
