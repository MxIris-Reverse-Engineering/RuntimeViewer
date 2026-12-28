#if canImport(UIKit)

import UIKit
import RuntimeViewerUI
import RuntimeViewerApplication
import RuntimeViewerArchitectures

/// The content column's navigation controller, the window's one editor pane: its stack is the active
/// tab's history a page per step (`ContentCoordinator`), and it is bound to the pane's
/// `EditorPaneViewModel` (`EditorAreaCoordinator`).
///
/// Back is the system's back button, its menu and the swipe; Forward is the pane's own item, made once
/// per page by `makePaneBarButtonItems()` and kept up to date with the pane for as long as the page
/// holds it. The pane's tabs are the tab strip under the navigation bar (proposal
/// `ios-editor-tab-strip`), shown while some pane has a second tab, as the Mac's tab bar is.
///
/// The strip is a subview of this controller's view, in front of the pages, so it stays where it is
/// while pages are pushed and popped. It sits under the navigation bar on screen: this controller's
/// own, or — when a collapsed split view has put this whole controller on the sidebar's stack, its own
/// bar hidden off screen — the sidebar's. While it shows, every page's safe area starts below it.
class ContentNavigationController: UINavigationController {
    private(set) var viewModel: EditorPaneViewModel?

    private let disposeBag = DisposeBag()

    private let tabStripAdapter = EditorTabStripAdapter()

    private let forwardClickedRelay = PublishRelay<Void>()

    private let navigationHistorySelectedRelay = PublishRelay<Int>()

    private let tabCommandChosenRelay = PublishRelay<(command: EditorTabCommand, tabIdentifier: DocumentTabIdentifier)>()

    private let newTabRequestedRelay = PublishRelay<Void>()

    private let tabCloseRequestedRelay = PublishRelay<DocumentTabIdentifier>()

    private let adjacentTabRequestedRelay = PublishRelay<EditorTabDirection>()

    /// Every Forward item a page still holds; each is updated as the pane's history changes.
    private let forwardItems = NSHashTable<UIBarButtonItem>.weakObjects()

    /// The latest state of the pane, which an item made after it changed starts from.
    private var canGoForward = false

    private var navigationHistory = NavigationHistorySnapshot(items: [], currentIndex: -1)

    private var tabBarSnapshot = RuntimeTabBarSnapshot(items: [], activeIndex: -1)

    private var tabStripView: TabStripView {
        tabStripAdapter.tabStripView
    }

    /// Whether the tab strip shows: some pane has a second tab (`EditorPaneViewModel.Output.isTabBarHidden`).
    private var isTabStripShown = false {
        didSet {
            guard isTabStripShown != oldValue else { return }
            tabStripView.isHidden = !isTabStripShown
            applyTabStripInset(to: viewControllers)
        }
    }

    /// The scroll edge effect's view of the strip, iOS 26 and visionOS 26 on: kept pointed at the
    /// page on top, so that a page whose content runs under the strip gets the edge effect under it.
    private var scrollEdgeElementContainerInteraction: UIInteraction?

    override func viewDidLoad() {
        super.viewDidLoad()
        tabStripView.isHidden = !isTabStripShown
        view.addSubview(tabStripView)
        if #available(iOS 26.0, visionOS 26.0, *) {
            let interaction = UIScrollEdgeElementContainerInteraction()
            interaction.edge = .top
            tabStripView.addInteraction(interaction)
            scrollEdgeElementContainerInteraction = interaction
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Every page on the stack again: a page an interactive pop took off and then gave back missed
        // a change of the strip's visibility made while it was off the stack.
        applyTabStripInset(to: viewControllers)
        layoutTabStrip()
        updateScrollEdgeEffectScrollView()
    }

    override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        applyTabStripInset(to: [viewController])
        super.pushViewController(viewController, animated: animated)
    }

    override func setViewControllers(_ viewControllers: [UIViewController], animated: Bool) {
        applyTabStripInset(to: viewControllers)
        super.setViewControllers(viewControllers, animated: animated)
    }

    func setupBindings(for viewModel: EditorPaneViewModel) {
        self.viewModel = viewModel
        let input = EditorPaneViewModel.Input(
            tabSelected: tabStripAdapter.tabSelected,
            tabClosed: Signal.merge(tabStripAdapter.tabClosed, tabCloseRequestedRelay.asSignal()),
            closeButtonClicked: .empty(),
            backgroundClicked: .empty(),
            tabCommandChosen: tabCommandChosenRelay.asSignal(),
            tabsReordered: tabStripAdapter.tabsReordered,
            forwardClicked: forwardClickedRelay.asSignal(),
            navigationHistorySelected: navigationHistorySelectedRelay.asSignal(),
            newTabClicked: Signal.merge(tabStripAdapter.newTabClicked, newTabRequestedRelay.asSignal()),
            adjacentTabRequested: adjacentTabRequestedRelay.asSignal()
        )
        let output = viewModel.transform(input)

        tabStripAdapter.menuProvider = { [weak self, weak viewModel] tabIdentifier in
            guard let self, let viewModel else { return nil }
            let title = tabBarSnapshot.items.first { $0.id == tabIdentifier }?.title ?? ""
            return EditorTabStripAdapter.menu(for: viewModel.commands(forTab: tabIdentifier), title: title) { [weak self] command in
                guard let self else { return }
                tabCommandChosenRelay.accept((command, tabIdentifier))
            }
        }

        output.canGoForward.driveOnNext { [weak self] canGoForward in
            guard let self else { return }
            self.canGoForward = canGoForward
            for forwardItem in forwardItems.allObjects {
                forwardItem.isEnabled = canGoForward
            }
        }
        .disposed(by: disposeBag)

        output.navigationHistory.driveOnNext { [weak self] navigationHistory in
            guard let self else { return }
            self.navigationHistory = navigationHistory
            for forwardItem in forwardItems.allObjects {
                forwardItem.menu = makeForwardMenu()
            }
        }
        .disposed(by: disposeBag)

        output.tabBarSnapshot.driveOnNext { [weak self] tabBarSnapshot in
            guard let self else { return }
            self.tabBarSnapshot = tabBarSnapshot
            tabStripAdapter.apply(tabBarSnapshot)
        }
        .disposed(by: disposeBag)

        output.isTabBarHidden.driveOnNext { [weak self] isTabBarHidden in
            guard let self else { return }
            isTabStripShown = !isTabBarHidden
        }
        .disposed(by: disposeBag)
    }

    // MARK: - Commands from the keyboard

    /// ⌘T: a new tab after the active one.
    func requestNewTab() {
        newTabRequestedRelay.accept(())
    }

    /// Whether ⌘W closes a tab: the pane has another tab to show. The pane keeps its last tab, so
    /// with one tab ⌘W is left to the system, which closes the window.
    var canCloseActiveTab: Bool {
        tabBarSnapshot.items.count > 1 && tabBarSnapshot.items.indices.contains(tabBarSnapshot.activeIndex)
    }

    /// ⌘W: the active tab closes.
    func requestClosingActiveTab() {
        guard canCloseActiveTab else { return }
        tabCloseRequestedRelay.accept(tabBarSnapshot.items[tabBarSnapshot.activeIndex].id)
    }

    /// Whether ⌘⇧[ and ⌘⇧] have another tab to go to.
    var canShowAdjacentTab: Bool {
        tabBarSnapshot.items.count > 1
    }

    /// ⌘⇧[ and ⌘⇧]: the tab before or after the active one, wrapping around.
    func requestAdjacentTab(_ direction: EditorTabDirection) {
        adjacentTabRequestedRelay.accept(direction)
    }

    // MARK: - The pane's bar items

    /// The pane's items for one page's navigation bar: Forward. Each page gets its own, as a bar item
    /// belongs to one navigation item.
    func makePaneBarButtonItems() -> [UIBarButtonItem] {
        [makeForwardItem()]
    }

    /// Forward: a tap goes one step forward; holding it brings up the steps after the one on screen,
    /// the nearest at the top. Dimmed, not hidden, when there is none, so the items beside it stay
    /// where they are.
    private func makeForwardItem() -> UIBarButtonItem {
        let forwardItem = UIBarButtonItem(
            image: IconDescriptor.systemSymbol(.chevronForward).image,
            primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                forwardClickedRelay.accept(())
            },
            menu: makeForwardMenu()
        )
        forwardItem.accessibilityLabel = "Forward"
        forwardItem.isEnabled = canGoForward
        forwardItems.add(forwardItem)
        return forwardItem
    }

    private func makeForwardMenu() -> UIMenu {
        UIMenu(children: navigationHistory.forwardItems.map { historyItem in
            UIAction(title: historyItem.title, image: historyItem.icon.image) { [weak self] _ in
                guard let self else { return }
                navigationHistorySelectedRelay.accept(historyItem.index)
            }
        })
    }

    // MARK: - The tab strip's place

    /// Puts the strip under the navigation bar on screen, in front of the pages.
    private func layoutTabStrip() {
        let visibleNavigationBar = (isNavigationBarHidden || navigationBar.isHidden)
            ? (navigationController?.navigationBar ?? navigationBar)
            : navigationBar
        let stripTop = visibleNavigationBar.convert(visibleNavigationBar.bounds, to: view).maxY
        tabStripView.frame = CGRect(x: 0, y: stripTop, width: view.bounds.width, height: EditorTabStripMetrics.height)
        view.bringSubviewToFront(tabStripView)
    }

    /// Makes the pages among `viewControllers` start their safe area below the strip while it shows.
    private func applyTabStripInset(to viewControllers: [UIViewController]) {
        let topInset = isTabStripShown ? EditorTabStripMetrics.height : 0
        for page in viewControllers where page is ContentNavigationStackPage && page.additionalSafeAreaInsets.top != topInset {
            page.additionalSafeAreaInsets.top = topInset
        }
    }

    private func updateScrollEdgeEffectScrollView() {
        guard #available(iOS 26.0, visionOS 26.0, *),
              let interaction = scrollEdgeElementContainerInteraction as? UIScrollEdgeElementContainerInteraction
        else { return }
        let scrollView = (topViewController as? ContentNavigationStackPage)?.edgeEffectScrollView
        if interaction.scrollView !== scrollView {
            interaction.scrollView = scrollView
        }
    }
}

#endif
