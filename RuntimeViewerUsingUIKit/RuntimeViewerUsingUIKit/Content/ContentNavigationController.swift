#if canImport(UIKit)

import UIKit
import RuntimeViewerApplication
import RuntimeViewerArchitectures

/// The content column's navigation controller, the window's one editor pane: its stack is the active
/// tab's history a page per step (`ContentCoordinator`), and it is bound to the pane's
/// `EditorPaneViewModel` (`EditorAreaCoordinator`), whose bar items every page carries.
///
/// Back is the system's back button, its menu and the swipe; Forward is the pane's own item, made
/// once per page by `makePaneBarButtonItems()` and kept up to date with the pane for as long as the
/// page holds it.
class ContentNavigationController: UINavigationController {
    private(set) var viewModel: EditorPaneViewModel?

    private let disposeBag = DisposeBag()

    private let forwardClickedRelay = PublishRelay<Void>()

    private let navigationHistorySelectedRelay = PublishRelay<Int>()

    /// Every Forward item a page still holds; each is updated as the pane's history changes.
    private let forwardItems = NSHashTable<UIBarButtonItem>.weakObjects()

    /// The latest state of the pane, which an item made after it changed starts from.
    private var canGoForward = false

    private var navigationHistory = NavigationHistorySnapshot(items: [], currentIndex: -1)

    func setupBindings(for viewModel: EditorPaneViewModel) {
        self.viewModel = viewModel
        let input = EditorPaneViewModel.Input(
            tabSelected: .empty(),
            tabClosed: .empty(),
            closeButtonClicked: .empty(),
            backgroundClicked: .empty(),
            forwardClicked: forwardClickedRelay.asSignal(),
            navigationHistorySelected: navigationHistorySelectedRelay.asSignal()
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
    }

    /// The pane's items for one page's navigation bar, rightmost first: Forward. Each page gets its
    /// own, as a bar item belongs to one navigation item.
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
}

#endif
