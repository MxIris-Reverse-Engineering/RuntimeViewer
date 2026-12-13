import Foundation

/// One page of a navigation stack that shows a tab's history a page per step, as the iOS family's
/// content column does: the tab, the step's index in its history and what the step shows.
///
/// Equality compares the entry as steps compare (`NavigationEntry.==`): an object by identity and
/// the language it is shown in, an image by its path. So a page keeps standing for its step when the
/// step takes on another form of the same object.
public struct NavigationStackStep: Hashable, Sendable {
    public let tabID: DocumentTab.ID

    /// 0 for an empty tab's placeholder page.
    public let index: Int

    /// `nil` for an empty tab's placeholder page.
    public let entry: NavigationEntry?

    public init(tabID: DocumentTab.ID, index: Int, entry: NavigationEntry?) {
        self.tabID = tabID
        self.index = index
        self.entry = entry
    }

    /// The pages that show `tab`: its history from the first step through the one on screen, or one
    /// placeholder page while it has shown nothing.
    public static func steps(showing tab: DocumentTab) -> [NavigationStackStep] {
        guard let currentIndex = tab.history.currentIndex else {
            return [NavigationStackStep(tabID: tab.id, index: 0, entry: nil)]
        }
        return tab.history.entries[...currentIndex].enumerated().map { entryIndex, entry in
            NavigationStackStep(tabID: tab.id, index: entryIndex, entry: entry)
        }
    }
}
