import Foundation
import RuntimeViewerCore

/// Everything the editor area shows, as one value: its panes with their tabs and histories, how the
/// panes are arranged, and which one has the focus.
///
/// One value, published as one `DocumentState` property, so that no reader ever sees a layout
/// naming a pane that is not there yet, or a focus on a pane that has gone. Only `SelectionRouter`
/// changes it, through the methods below, each of which keeps three things true: there is at least
/// one pane, every pane has at least one tab, and the focused pane is one of the panes.
///
/// Equality compares the objects in the histories by identity (`RuntimeObject.==`), so two areas
/// showing one type in two forms are equal: a reader that shows titles or other fields compares what
/// it shows, such as a `TabBarSnapshot`, not the area.
public struct EditorArea: Hashable, Sendable {
    public private(set) var layout: EditorLayout

    public internal(set) var panes: [EditorPane.ID: EditorPane]

    public private(set) var focusedPaneID: EditorPane.ID

    /// What ⌘W closes, see `closeTarget`.
    public enum CloseTarget: Hashable, Sendable {
        case tab(DocumentTab.ID)
        case pane(EditorPane.ID)
        case window
    }

    /// One pane holding one empty tab: a new window, and a document starting over on an engine.
    public init() {
        let pane = EditorPane()
        self.layout = EditorLayout(pane: pane.id)
        self.panes = [pane.id: pane]
        self.focusedPaneID = pane.id
    }

    public var focusedPane: EditorPane {
        guard let focusedPane = panes[focusedPaneID] else {
            preconditionFailure("The focused editor pane is not one of the editor area's panes")
        }
        return focusedPane
    }

    /// The panes in `layout.paneIDs` order: left to right, top to bottom.
    public var orderedPanes: [EditorPane] {
        layout.paneIDs.compactMap { panes[$0] }
    }

    public subscript(paneID: EditorPane.ID) -> EditorPane? {
        panes[paneID]
    }

    public func paneID(containing tabID: DocumentTab.ID) -> EditorPane.ID? {
        panes.values.first { $0.index(ofTab: tabID) != nil }?.id
    }

    /// Whether closing `paneID` changes anything (`closePane(_:)`): it is one of several panes, or
    /// the only one and not empty. What the pane's close button and Close Editor Pane follow.
    public func canClosePane(_ paneID: EditorPane.ID) -> Bool {
        guard let pane = panes[paneID] else { return false }
        return panes.count > 1 || !pane.isEmpty
    }

    /// Whether no tab of any pane has shown anything.
    public var hasShownNothing: Bool {
        panes.values.allSatisfy { pane in
            pane.tabs.allSatisfy { $0.history.entries.isEmpty }
        }
    }

    /// What ⌘W closes: the focused pane's active tab while the pane has another, else the focused
    /// pane while there is another, else the window — the order of Xcode's Close Tab, Editor Pane,
    /// Window Tab, or Window.
    public var closeTarget: CloseTarget {
        let focusedPane = focusedPane
        if focusedPane.tabs.count > 1 {
            return .tab(focusedPane.activeTabID)
        }
        if panes.count > 1 {
            return .pane(focusedPaneID)
        }
        return .window
    }

    // MARK: - Opening

    /// Shows `object` where `destination` says, in `interfaceLanguage` (`nil` for its own), and
    /// returns the pane it is shown in, which has the focus afterwards.
    @discardableResult
    mutating func open(_ object: RuntimeObject, in destination: SelectionRoute.Destination, interfaceLanguage: RuntimeInterfaceLanguage? = nil) -> EditorPane.ID {
        open(NavigationEntry(object: object, interfaceLanguage: interfaceLanguage), in: destination)
    }

    /// Shows `entry` — an object, or an image before any of its objects — where `destination`
    /// says, and returns the pane it is shown in, which has the focus afterwards. It makes a new tab
    /// or a pane even for an entry a tab shows already: the router asks
    /// `tabIDToBringForward(insteadOfOpening:in:)` first.
    ///
    /// The next pane is the one after the focused pane in layout order. While the focused pane is
    /// the only one, a pane is made after it along the root, as Xcode does for a click it sends to
    /// the next editor, and the entry is all that pane has shown.
    @discardableResult
    mutating func open(_ entry: NavigationEntry, in destination: SelectionRoute.Destination) -> EditorPane.ID {
        switch destination {
        case .focusedTab:
            updateActiveTab(ofPane: focusedPaneID) { $0.history.record(entry) }
        case .newTab:
            addTab(DocumentTab(history: NavigationHistory(entry: entry)), toPane: focusedPaneID)
        case .nextEditorPane:
            if panes.count == 1 {
                let placement: EditorPanePlacement = layout.orientation == .sideBySide ? .onRight : .below
                insertPane(EditorPane(tab: DocumentTab(history: NavigationHistory(entry: entry))), placed: placement)
            } else {
                focusedPaneID = layout.paneID(after: focusedPaneID)
                updateActiveTab(ofPane: focusedPaneID) { $0.history.record(entry) }
            }
        }
        return focusedPaneID
    }

    /// The tab to bring forward instead of opening `entry` in `destination`, so that one entry is
    /// not shown twice: for a new tab or the next pane, the tab that shows `entry` already
    /// (`tabID(showing:)`); `nil` for the focused tab, which records the entry whatever the other
    /// tabs show, and while no tab shows it (proposal `option-click-next-editor-pane`).
    func tabIDToBringForward(insteadOfOpening entry: NavigationEntry, in destination: SelectionRoute.Destination) -> DocumentTab.ID? {
        switch destination {
        case .focusedTab:
            nil
        case .newTab, .nextEditorPane:
            tabID(showing: entry)
        }
    }

    /// The tab that shows `entry` now — as the step it is on, not one back or ahead in its history —
    /// looked for in the focused pane first and then in the other panes in layout order, each
    /// pane's active tab before its others; `nil` while no tab shows it. Entries compare as steps
    /// do (`NavigationEntry.==`): an object by identity and the language it is shown in, an image by
    /// its path.
    func tabID(showing entry: NavigationEntry) -> DocumentTab.ID? {
        let otherPanes = orderedPanes.filter { $0.id != focusedPaneID }
        for pane in [focusedPane] + otherPanes {
            let otherTabs = pane.tabs.filter { $0.id != pane.activeTabID }
            if let tab = ([pane.activeTab] + otherTabs).first(where: { $0.currentEntry == entry }) {
                return tab.id
            }
        }
        return nil
    }

    /// `object` in the form a tab shows it now, in whatever language, looked for in the order
    /// `tabID(showing:)` looks — the focused pane first, each pane's active tab before its others;
    /// `nil` while no tab shows it. Open Quickly and the start page open an object in this form: theirs
    /// can lack children a tab's has — specializations the sidebar spliced in — and opening it where
    /// that tab shows the object would put the poorer form in its place.
    func shownForm(of object: RuntimeObject) -> RuntimeObject? {
        let otherPanes = orderedPanes.filter { $0.id != focusedPaneID }
        for pane in [focusedPane] + otherPanes {
            let otherTabs = pane.tabs.filter { $0.id != pane.activeTabID }
            if let shownObject = ([pane.activeTab] + otherTabs).lazy.compactMap(\.object).first(where: { $0 == object }) {
                return shownObject
            }
        }
        return nil
    }

    /// Brings `tabID`, which shows `entry`, forward instead of showing `entry` a second time: the
    /// tab becomes the active tab of its pane and that pane the focused one, as choosing the tab
    /// does, and an object entry takes on the form just reached (`NavigationHistory.takeOnForm(of:)`);
    /// the tab's history stays as it was otherwise, the steps ahead included. `false` when nothing
    /// changed.
    mutating func bringForward(_ tabID: DocumentTab.ID, showing entry: NavigationEntry) -> Bool {
        guard let paneID = paneID(containing: tabID), let tabIndex = panes[paneID]?.index(ofTab: tabID) else { return false }
        let didSelectTab = selectTab(tabID)
        let didTakeOnForm = panes[paneID]?.tabs[tabIndex].history.takeOnForm(of: entry) ?? false
        return didSelectTab || didTakeOnForm
    }

    // MARK: - History of the focused tab

    mutating func goBackward() -> Bool {
        guard focusedPane.activeTab.history.canGoBackward else { return false }
        updateActiveTab(ofPane: focusedPaneID) { $0.history.goBackward() }
        return true
    }

    mutating func goForward() -> Bool {
        guard focusedPane.activeTab.history.canGoForward else { return false }
        updateActiveTab(ofPane: focusedPaneID) { $0.history.goForward() }
        return true
    }

    mutating func goToHistoryEntry(at index: Int) -> Bool {
        let history = focusedPane.activeTab.history
        guard history.entries.indices.contains(index), index != history.currentIndex else { return false }
        updateActiveTab(ofPane: focusedPaneID) { $0.history.go(to: index) }
        return true
    }

    /// The route that brings the focused pane's active tab back to `topStep`, the last page still on
    /// a navigation stack the user shortened — Back, the swipe, the back button's menu: `.jump` to its
    /// index while the active tab is that page's tab and its history stands past it; `nil` otherwise,
    /// and for a stack left with no page of this tab.
    ///
    /// Every page that leaves reports, but only the first report finds the history past the page left
    /// on top: the jump it returns puts the history there, and the reports after it return `nil`,
    /// whatever order they come in. A page whose step is not the history's step at its index any
    /// more — the history was replaced under it — returns `nil` too.
    public func historyRoute(afterStackShrankTo topStep: NavigationStackStep?) -> SelectionRoute? {
        guard let topStep else { return nil }
        let activeTab = focusedPane.activeTab
        let history = activeTab.history
        guard topStep.tabID == activeTab.id,
              let currentIndex = history.currentIndex, currentIndex > topStep.index,
              history.entries.indices.contains(topStep.index), history.entries[topStep.index] == topStep.entry
        else { return nil }
        return .jump(toIndex: topStep.index)
    }

    /// The focused tab's history becomes `object` alone.
    mutating func resetFocusedTab(to object: RuntimeObject) {
        updateActiveTab(ofPane: focusedPaneID) { $0.history.reset(to: object) }
    }

    // MARK: - Tabs

    /// New Tab: an empty tab at the end of the focused pane, made active.
    mutating func addEmptyTab() {
        addTab(DocumentTab(), toPane: focusedPaneID)
    }

    /// Makes `tabID` the active tab of its pane and that pane the focused one, as a click on a tab
    /// does. `false` when both already were.
    mutating func selectTab(_ tabID: DocumentTab.ID) -> Bool {
        guard let paneID = paneID(containing: tabID), let pane = panes[paneID] else { return false }
        guard pane.activeTabID != tabID || focusedPaneID != paneID else { return false }
        panes[paneID]?.activeTabID = tabID
        focusedPaneID = paneID
        return true
    }

    /// Closes `tabID`. Closing the active tab activates the one to its right, or to its left when it
    /// was the last. A pane's last tab closes the pane while there is another; the only tab of the
    /// only pane stays — ⌘W closes the window there — and `false` says nothing changed.
    mutating func closeTab(_ tabID: DocumentTab.ID) -> Bool {
        guard let paneID = paneID(containing: tabID), var pane = panes[paneID], let tabIndex = pane.index(ofTab: tabID) else { return false }
        guard pane.tabs.count > 1 else {
            guard panes.count > 1 else { return false }
            return closePane(paneID)
        }
        let wasActive = pane.activeTabID == tabID
        pane.tabs.remove(at: tabIndex)
        if wasActive {
            pane.activeTabID = pane.tabs[min(tabIndex, pane.tabs.count - 1)].id
        }
        panes[paneID] = pane
        return true
    }

    /// Moves `tabID` to `destinationIndex` within its pane.
    mutating func moveTab(_ tabID: DocumentTab.ID, to destinationIndex: Int) -> Bool {
        guard let paneID = paneID(containing: tabID), var pane = panes[paneID], let tabIndex = pane.index(ofTab: tabID),
              pane.tabs.indices.contains(destinationIndex), tabIndex != destinationIndex
        else { return false }
        let tab = pane.tabs.remove(at: tabIndex)
        pane.tabs.insert(tab, at: destinationIndex)
        panes[paneID] = pane
        return true
    }

    // MARK: - Panes

    /// New Editor Pane On Right / Below: a pane placed by Xcode's rules beside the focused one,
    /// showing what the focused pane's active tab shows — that one entry, without its back and
    /// forward, as Xcode opens only the source tab's current item in a new pane — and taking the focus.
    mutating func addPane(placed placement: EditorPanePlacement) {
        let history = focusedPane.activeTab.currentEntry.map(NavigationHistory.init(entry:)) ?? NavigationHistory()
        insertPane(EditorPane(tab: DocumentTab(history: history)), placed: placement)
    }

    /// Closes `paneID`; when it had the focus, the focus goes to its sibling (`EditorLayout.paneID(succeeding:)`).
    ///
    /// The only pane is emptied instead: its tabs give way to one empty tab, and the pane keeps its
    /// identity and its place in the layout. Xcode never closes its only pane, but the sidebar going
    /// back to the image list leaves the editor area as it is, so this is how the user clears it.
    /// `false` says nothing changed (`canClosePane(_:)`).
    mutating func closePane(_ paneID: EditorPane.ID) -> Bool {
        guard canClosePane(paneID) else { return false }
        guard panes.count > 1 else {
            panes[paneID] = EditorPane(id: paneID)
            return true
        }
        let succeedingPaneID = layout.paneID(succeeding: paneID)
        layout.remove(paneID)
        panes[paneID] = nil
        if focusedPaneID == paneID, let succeedingPaneID {
            focusedPaneID = succeedingPaneID
        }
        return true
    }

    /// Close Other Editor Panes: only the focused pane stays, and the layout keeps its orientation.
    mutating func closeOtherPanes() -> Bool {
        guard panes.count > 1 else { return false }
        for paneID in layout.paneIDs where paneID != focusedPaneID {
            layout.remove(paneID)
            panes[paneID] = nil
        }
        return true
    }

    /// Gives `paneID` the focus. `false` when it already has it, or is not a pane of this area.
    mutating func focus(_ paneID: EditorPane.ID) -> Bool {
        guard paneID != focusedPaneID, panes[paneID] != nil else { return false }
        focusedPaneID = paneID
        return true
    }

    /// Change Editor Orientation, see `EditorLayout.changeOrientation()`.
    mutating func changeOrientation() {
        layout.changeOrientation()
    }

    // MARK: - Helpers

    private mutating func insertPane(_ pane: EditorPane, placed placement: EditorPanePlacement) {
        panes[pane.id] = pane
        layout.insert(pane.id, placed: placement, relativeTo: focusedPaneID)
        focusedPaneID = pane.id
    }

    private mutating func addTab(_ tab: DocumentTab, toPane paneID: EditorPane.ID) {
        panes[paneID]?.tabs.append(tab)
        panes[paneID]?.activeTabID = tab.id
    }

    private mutating func updateActiveTab(ofPane paneID: EditorPane.ID, _ update: (inout DocumentTab) -> Void) {
        guard var pane = panes[paneID] else { return }
        update(&pane.tabs[pane.activeTabIndex])
        panes[paneID] = pane
    }
}
