#if canImport(UIKit)

import UIKit
import RuntimeViewerApplication
import RuntimeViewerArchitectures

/// The content column's navigation controller, the window's one editor pane: its stack is the active
/// tab's history a page per step (`ContentCoordinator`), and it is bound to the pane's
/// `EditorPaneViewModel` (`EditorAreaCoordinator`), whose bar items every page carries.
///
/// Back is the system's back button, its menu and the swipe; Forward and Tabs are the pane's own
/// items, made once per page by `makePaneBarButtonItems()` and kept up to date with the pane for as
/// long as the page holds them.
class ContentNavigationController: UINavigationController {
    private(set) var viewModel: EditorPaneViewModel?

    private let disposeBag = DisposeBag()

    private let forwardClickedRelay = PublishRelay<Void>()

    private let navigationHistorySelectedRelay = PublishRelay<Int>()

    private let tabSelectedRelay = PublishRelay<DocumentTab.ID>()

    private let tabClosedRelay = PublishRelay<DocumentTab.ID>()

    private let tabCommandChosenRelay = PublishRelay<(command: EditorTabCommand, tabID: DocumentTab.ID)>()

    private let newTabClickedRelay = PublishRelay<Void>()

    /// Every Forward item a page still holds; each is updated as the pane's history changes.
    private let forwardItems = NSHashTable<UIBarButtonItem>.weakObjects()

    /// Every Tabs item a page still holds; each gets a new menu as the pane's tabs change.
    private let tabsItems = NSHashTable<UIBarButtonItem>.weakObjects()

    /// The latest state of the pane, which an item made after it changed starts from.
    private var canGoForward = false

    private var navigationHistory = NavigationHistorySnapshot(items: [], currentIndex: -1)

    private var tabBarSnapshot = TabBarSnapshot(items: [], activeIndex: -1)

    func setupBindings(for viewModel: EditorPaneViewModel) {
        self.viewModel = viewModel
        let input = EditorPaneViewModel.Input(
            tabSelected: tabSelectedRelay.asSignal(),
            tabClosed: tabClosedRelay.asSignal(),
            closeButtonClicked: .empty(),
            backgroundClicked: .empty(),
            tabCommandChosen: tabCommandChosenRelay.asSignal(),
            forwardClicked: forwardClickedRelay.asSignal(),
            navigationHistorySelected: navigationHistorySelectedRelay.asSignal(),
            newTabClicked: newTabClickedRelay.asSignal()
        )
        let output = viewModel.transform(input)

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
            for tabsItem in tabsItems.allObjects {
                tabsItem.menu = makeTabsMenu()
            }
        }
        .disposed(by: disposeBag)
    }

    /// The pane's items for one page's navigation bar, rightmost first: Tabs, then Forward. Each
    /// page gets its own, as a bar item belongs to one navigation item.
    func makePaneBarButtonItems() -> [UIBarButtonItem] {
        [makeTabsItem(), makeForwardItem()]
    }

    /// Tabs: a tap brings up the pane's tabs and the commands on them. There even with a single
    /// tab, which is where a second one is made.
    private func makeTabsItem() -> UIBarButtonItem {
        let tabsItem = UIBarButtonItem(
            title: nil,
            image: IconDescriptor.systemSymbol(.squareOnSquare).image,
            primaryAction: nil,
            menu: makeTabsMenu()
        )
        tabsItem.accessibilityLabel = "Tabs"
        tabsItems.add(tabsItem)
        return tabsItem
    }

    /// The pane's tabs, as the Mac's tab bar shows them, the active one checked; then New Tab, Close
    /// Tab and — with another tab — Close Other Tabs, both on the active tab.
    private func makeTabsMenu() -> UIMenu {
        let tabActions = tabBarSnapshot.items.enumerated().map { itemIndex, item in
            let tabAction = UIAction(title: item.title, image: item.iconDescriptor?.image) { [weak self] _ in
                guard let self else { return }
                tabSelectedRelay.accept(item.id)
            }
            tabAction.state = itemIndex == tabBarSnapshot.activeIndex ? .on : .off
            return tabAction
        }

        var commandActions: [UIMenuElement] = [
            UIAction(title: "New Tab", image: IconDescriptor.systemSymbol(.plusSquareOnSquare).image) { [weak self] _ in
                guard let self else { return }
                newTabClickedRelay.accept(())
            },
        ]
        if tabBarSnapshot.items.indices.contains(tabBarSnapshot.activeIndex) {
            let activeTabID = tabBarSnapshot.items[tabBarSnapshot.activeIndex].id
            // The window's one pane keeps its last tab (`EditorArea.closeTab(_:)`), so Close Tab is
            // dimmed while there is no other.
            commandActions.append(UIAction(
                title: "Close Tab",
                image: IconDescriptor.systemSymbol(.xmark).image,
                attributes: tabBarSnapshot.items.count > 1 ? [] : .disabled
            ) { [weak self] _ in
                guard let self else { return }
                tabClosedRelay.accept(activeTabID)
            })
            if tabBarSnapshot.items.count > 1 {
                commandActions.append(UIAction(title: "Close Other Tabs") { [weak self] _ in
                    guard let self else { return }
                    tabCommandChosenRelay.accept((.closeOthers, activeTabID))
                })
            }
        }

        return UIMenu(children: [
            UIMenu(options: .displayInline, children: tabActions),
            UIMenu(options: .displayInline, children: commandActions),
        ])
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
}

#endif
