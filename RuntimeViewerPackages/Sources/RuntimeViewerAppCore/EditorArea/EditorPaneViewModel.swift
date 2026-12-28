import Foundation
import RuntimeViewerArchitectures
import MemberwiseInit

/// One editor pane's view model: its tab bar, its jump bar, whether it has the
/// focus, and the button that closes it.
///
/// The tab bar follows Xcode 27.2's rule: it shows in every pane as soon as any
/// pane has a second tab, and in none otherwise. The jump bar (proposal
/// `editor-jump-bar`) shows while the active tab shows an image or an object,
/// and not over an empty tab, where Xcode shows "No Selection"; while the tab
/// bar is hidden it holds the button that closes the pane, as Xcode's does.
/// Before the jump bar the tab bar showed over a single tab as soon as there was
/// a second pane, only to hold that button (proposal `editor-panes`).
public final class EditorPaneViewModel: ViewModel<EditorAreaRoute> {
    public let paneIdentifier: EditorPaneIdentifier

    /// Whether the window can show more than one editor pane. The iOS family's window has one, so its
    /// tabs' menus leave out Open in Next Editor Pane (`RuntimeObjectAction.actionsInSinglePaneWindow(for:)`).
    private let allowsMultipleEditorPanes: Bool

    public init(paneIdentifier: EditorPaneIdentifier, documentState: DocumentState, router: any Router<EditorAreaRoute>, allowsMultipleEditorPanes: Bool = true) {
        self.paneIdentifier = paneIdentifier
        self.allowsMultipleEditorPanes = allowsMultipleEditorPanes
        super.init(documentState: documentState, router: router)
    }

    @MemberwiseInit(.public)
    public struct Input {
        public let tabSelected: Signal<DocumentTabIdentifier>
        public let tabClosed: Signal<DocumentTabIdentifier>
        public let closeButtonClicked: Signal<Void>
        /// A click in the pane that no view inside it took: the pane gets the
        /// focus, as a click in an Xcode editor does.
        public let backgroundClicked: Signal<Void>
        /// A command chosen in a tab's context menu (`commands(forTab:)`).
        @Init(default: Signal<(command: EditorTabCommand, tabIdentifier: DocumentTabIdentifier)>.empty())
        public let tabCommandChosen: Signal<(command: EditorTabCommand, tabIdentifier: DocumentTabIdentifier)>
        /// The pane's tabs in the order a drag in the bar left them.
        @Init(default: Signal<[DocumentTabIdentifier]>.empty())
        public let tabsReordered: Signal<[DocumentTabIdentifier]>
        /// An image or an object chosen in the pane's jump bar (proposal `editor-jump-bar`).
        @Init(default: Signal<EditorJumpBarChoice>.empty())
        public let jumpBarChoiceSelected: Signal<EditorJumpBarChoice>
        /// A path chosen in the context menu of a component of the jump bar —
        /// the one it shows, or the whole one — to put on the pasteboard.
        @Init(default: Signal<String>.empty())
        public let jumpBarPathCopied: Signal<String>
        /// The pane's Forward button, which the iOS family puts in the pane's navigation bar; the
        /// Mac's Forward is the window toolbar's, for the focused pane.
        @Init(default: Signal<Void>.empty())
        public let forwardClicked: Signal<Void>
        /// A step chosen in the menu of the pane's Forward button: its index in the active tab's
        /// history (`NavigationHistoryItem.index`).
        @Init(default: Signal<Int>.empty())
        public let navigationHistorySelected: Signal<Int>
        /// The add button at the end of the pane's tab strip, or ⌘T (the iOS family's).
        @Init(default: Signal<Void>.empty())
        public let newTabClicked: Signal<Void>
        /// Show Previous Tab (⌘⇧[) or Show Next Tab (⌘⇧]) in the iOS family: the tab before or after
        /// the active one, wrapping around at either end; nothing with a single tab.
        @Init(default: Signal<EditorTabDirection>.empty())
        public let adjacentTabRequested: Signal<EditorTabDirection>
    }

    /// The commands the context menu of `tabIdentifier` offers, in menu order: Close
    /// Tab; Close Other Tabs when the pane has another tab; Close Tabs to the
    /// Right when the tab is not its pane's last; then the commands on the
    /// object it shows, less Open in New Tab and Open Generated Interface,
    /// which act on the focused pane's tab rather than this one, and in a
    /// window with one pane only what such a window can do
    /// (`allowsMultipleEditorPanes`). Empty for a tab the pane no longer holds.
    public func commands(forTab tabIdentifier: DocumentTabIdentifier) -> [EditorTabCommand] {
        guard let pane = documentState.editorArea[paneIdentifier], let tabIndex = pane.index(ofTab: tabIdentifier) else { return [] }
        var commands: [EditorTabCommand] = [.close]
        if pane.tabs.count > 1 {
            commands.append(.closeOthers)
        }
        if tabIndex < pane.tabs.count - 1 {
            commands.append(.closeToTheRight)
        }
        if let runtimeObject = pane.tabs[tabIndex].object {
            let objectActions = allowsMultipleEditorPanes
                ? RuntimeObjectAction.actions(for: runtimeObject)
                : RuntimeObjectAction.actionsInSinglePaneWindow(for: runtimeObject)
            commands += objectActions
                .filter { $0 != .openInNewTab && $0 != .openGeneratedInterface }
                .map(EditorTabCommand.runtimeObjectAction)
        }
        return commands
    }

    /// Carries out a tab's context menu command. Tabs close one at a time
    /// through `closeTab`, the path the tabs' close buttons take; which ones is
    /// read before the first goes, as every close reshapes the pane.
    private func run(_ command: EditorTabCommand, onTab tabIdentifier: DocumentTabIdentifier) {
        guard let pane = documentState.editorArea[paneIdentifier], let tabIndex = pane.index(ofTab: tabIdentifier) else { return }
        switch command {
        case .close:
            documentState.selectionRouter.trigger(.closeTab(tabIdentifier))
        case .closeOthers:
            for otherTab in pane.tabs where otherTab.id != tabIdentifier {
                documentState.selectionRouter.trigger(.closeTab(otherTab.id))
            }
        case .closeToTheRight:
            for laterTab in pane.tabs[(tabIndex + 1)...] {
                documentState.selectionRouter.trigger(.closeTab(laterTab.id))
            }
        case .runtimeObjectAction(let action):
            guard let runtimeObject = pane.tabs[tabIndex].object else { return }
            perform(action, on: runtimeObject)
        }
    }

    /// The tab before or after `pane`'s active tab, wrapping around at either end; `nil` when the pane
    /// holds a single tab, which has no neighbour to show. The Mac's Show Previous / Next Tab follow the
    /// same rule (`MainWindowController.selectTab(offsetFromActiveTab:)`).
    static func adjacentTabIdentifier(in pane: RuntimeEditorPane, direction: EditorTabDirection) -> DocumentTabIdentifier? {
        let tabCount = pane.tabs.count
        guard tabCount > 1 else { return nil }
        let offset = direction == .next ? 1 : -1
        let adjacentIndex = (pane.activeTabIndex + offset + tabCount) % tabCount
        return pane.tabs[adjacentIndex].id
    }

    /// The one tab a drag moved from `originalOrder` to `reorderedOrder`, and
    /// the index it now has: the tab without which both orders are the same.
    /// `nil` when nothing moved, or when the two orders do not hold the same
    /// tabs.
    static func movedTab(from originalOrder: [DocumentTabIdentifier], to reorderedOrder: [DocumentTabIdentifier]) -> (tabIdentifier: DocumentTabIdentifier, destinationIndex: Int)? {
        guard originalOrder != reorderedOrder, Set(originalOrder) == Set(reorderedOrder) else { return nil }
        for (destinationIndex, tabIdentifier) in reorderedOrder.enumerated()
            where originalOrder.filter({ $0 != tabIdentifier }) == reorderedOrder.filter({ $0 != tabIdentifier }) {
            return (tabIdentifier, destinationIndex)
        }
        return nil
    }

    public struct Output {
        public let tabBarSnapshot: Driver<RuntimeTabBarSnapshot>
        /// Hidden unless some pane of the editor area has a second tab.
        public let isTabBarHidden: Driver<Bool>
        public let isFocused: Driver<Bool>
        /// Hidden while closing the pane would change nothing (`EditorArea.canClosePane(_:)`): it is
        /// the only pane, and holds one tab that has shown nothing. It sits in the tab bar while that
        /// shows, and in the jump bar otherwise.
        public let isCloseButtonHidden: Driver<Bool>
        /// What the pane's jump bar shows the path to: the step on screen in its active tab.
        public let jumpBarLocation: Driver<EditorJumpBarLocation>
        /// Hidden while the active tab shows nothing: the jump bar shows only over an image or an
        /// object.
        public let isJumpBarHidden: Driver<Bool>
        /// Whether this pane's active tab has a step after the one on screen — this pane's, not the
        /// focused pane's, which the Mac's toolbar takes from `MainViewModel`.
        public let canGoForward: Driver<Bool>
        /// This pane's active tab's history, for the menu of the pane's Forward button.
        public let navigationHistory: Driver<NavigationHistorySnapshot>
    }

    public func transform(_ input: Input) -> Output {
        input.tabSelected.emitOnNext { [weak self] tabIdentifier in
            guard let self else { return }
            documentState.selectionRouter.trigger(.switchTab(tabIdentifier))
        }
        .disposed(by: rx.disposeBag)

        input.tabClosed.emitOnNext { [weak self] tabIdentifier in
            guard let self else { return }
            documentState.selectionRouter.trigger(.closeTab(tabIdentifier))
        }
        .disposed(by: rx.disposeBag)

        input.closeButtonClicked.emitOnNext { [weak self] in
            guard let self else { return }
            documentState.selectionRouter.trigger(.closeEditorPane(paneIdentifier))
        }
        .disposed(by: rx.disposeBag)

        input.backgroundClicked.emitOnNext { [weak self] in
            guard let self else { return }
            documentState.selectionRouter.trigger(.focusEditorPane(paneIdentifier))
        }
        .disposed(by: rx.disposeBag)

        input.tabCommandChosen.emitOnNext { [weak self] command, tabIdentifier in
            guard let self else { return }
            run(command, onTab: tabIdentifier)
        }
        .disposed(by: rx.disposeBag)

        input.tabsReordered.emitOnNext { [weak self] reorderedOrder in
            guard let self,
                  let pane = documentState.editorArea[paneIdentifier],
                  let move = Self.movedTab(from: pane.tabs.map(\.id), to: reorderedOrder)
            else { return }
            documentState.selectionRouter.trigger(.moveTab(move.tabIdentifier, toIndex: move.destinationIndex))
        }
        .disposed(by: rx.disposeBag)

        // Chosen in this pane's jump bar, so it opens from this pane: the pane takes the focus
        // first, and the focused tab, a new tab and the next pane are reckoned from it. The sidebar
        // stays where it is.
        input.jumpBarChoiceSelected.emitOnNext { [weak self] choice in
            guard let self else { return }
            documentState.selectionRouter.trigger(.focusEditorPane(paneIdentifier))
            documentState.selectionRouter.trigger(choice.route)
        }
        .disposed(by: rx.disposeBag)

        // The pane's own Forward, its history menu, the tab strip's add button and the tab keyboard
        // commands act on this pane: it takes the focus first, as for the jump bar's choice, because
        // the routes act on the focused pane's active tab.
        input.forwardClicked.emitOnNext { [weak self] in
            guard let self else { return }
            documentState.selectionRouter.trigger(.focusEditorPane(paneIdentifier))
            documentState.selectionRouter.trigger(.forward)
        }
        .disposed(by: rx.disposeBag)

        input.navigationHistorySelected.emitOnNext { [weak self] entryIndex in
            guard let self else { return }
            documentState.selectionRouter.trigger(.focusEditorPane(paneIdentifier))
            documentState.selectionRouter.trigger(.jump(toIndex: entryIndex))
        }
        .disposed(by: rx.disposeBag)

        input.newTabClicked.emitOnNext { [weak self] in
            guard let self else { return }
            documentState.selectionRouter.trigger(.focusEditorPane(paneIdentifier))
            documentState.selectionRouter.trigger(.newTab)
        }
        .disposed(by: rx.disposeBag)

        input.adjacentTabRequested.emitOnNext { [weak self] direction in
            guard let self,
                  let pane = documentState.editorArea[paneIdentifier],
                  let tabIdentifier = Self.adjacentTabIdentifier(in: pane, direction: direction)
            else { return }
            documentState.selectionRouter.trigger(.focusEditorPane(paneIdentifier))
            documentState.selectionRouter.trigger(.switchTab(tabIdentifier))
        }
        .disposed(by: rx.disposeBag)

        input.jumpBarPathCopied.emitOnNext { [weak self] path in
            guard let self else { return }
            pasteboardClient.copyString(path)
        }
        .disposed(by: rx.disposeBag)

        // A pane that has just closed is not looked up any more: its view goes
        // away with it.
        let paneIdentifier = paneIdentifier
        let editorArea = documentState.$editorArea.asDriver()
        let pane = editorArea.compactMap { $0[paneIdentifier] }
        let tabBarSnapshot = pane.map(RuntimeTabBarSnapshot.init(pane:)).distinctUntilChanged()
        let jumpBarLocation = pane.map { EditorJumpBarLocation(entry: $0.activeTab.currentEntry) }.distinctUntilChanged()
        let activeTabHistory = pane.map(\.activeTab.history)

        return Output(
            tabBarSnapshot: tabBarSnapshot,
            isTabBarHidden: editorArea.map { editorArea in
                !editorArea.panes.values.contains { $0.tabs.count > 1 }
            }
            .distinctUntilChanged(),
            isFocused: editorArea.map { $0.focusedPaneIdentifier == paneIdentifier }.distinctUntilChanged(),
            isCloseButtonHidden: editorArea.map { !$0.canClosePane(paneIdentifier) }.distinctUntilChanged(),
            jumpBarLocation: jumpBarLocation,
            isJumpBarHidden: jumpBarLocation.map { $0 == .nothing }.distinctUntilChanged(),
            canGoForward: activeTabHistory.map(\.canGoForward).distinctUntilChanged(),
            navigationHistory: activeTabHistory.map(NavigationHistorySnapshot.init(history:)).distinctUntilChanged()
        )
    }
}
