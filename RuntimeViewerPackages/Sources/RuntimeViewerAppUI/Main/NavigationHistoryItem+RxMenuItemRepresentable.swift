#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import RuntimeViewerAppCore
import RuntimeViewerArchitectures

/// Lets `NSMenu.rx.items(source:)` build the toolbar's history menus from the items: it stores each
/// in its row's `representedObject`, which `rx.itemSelected(_:)` hands back on click. The menu shows
/// the item's `title`.
extension NavigationHistoryItem: @retroactive RxMenuItemRepresentable {}

#endif
