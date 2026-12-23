import AppKit
import CocoaCoordinator
import RuntimeViewerUI
import RuntimeViewerArchitectures

struct TabViewItem {
    let normalSymbol: SFSymbols
    let selectedSymbol: SFSymbols
    let viewController: NSViewController
    /// While this is `true` the tab's symbol carries a dot — the Report navigator's tab while
    /// work is running. `nil` for a tab that never shows one.
    var activity: Driver<Bool>?
}

/// A tab switcher and its pages: IDEKit's `NavigatorTabViewController`, which lays out the bar and the
/// pages as Xcode's navigator and inspector do, given this app's symbols, a driver for a tab's activity
/// and the transitions its coordinators set and select tabs with.
class TabViewController: NavigatorTabViewController {
    /// The items' activities; renewed with the items.
    private var activityDisposeBag = DisposeBag()

    /// Shows `tabViewItems`, keeping the pages already there, with the one at `selectedIndex` selected.
    func setTabViewItems(_ tabViewItems: [TabViewItem], selectedIndex: Int) {
        activityDisposeBag = DisposeBag()
        setTabItems(
            tabViewItems.map { tabViewItem in
                NavigatorTabItem(
                    normalImage: tabViewItem.normalSymbol.nsuiImage,
                    selectedImage: tabViewItem.selectedSymbol.nsuiImage,
                    viewController: tabViewItem.viewController
                )
            },
            initialIndex: selectedIndex
        )
        for (index, tabViewItem) in tabViewItems.enumerated() {
            tabViewItem.activity?.driveOnNext { [weak self] isActive in
                guard let self else { return }
                setActivity(isActive, forTabAt: index)
            }
            .disposed(by: activityDisposeBag)
        }
    }
}

extension Transition where ViewController: TabViewController {
    static func select(index: Int) -> Self {
        Self(presentables: []) { windowController, viewController, options, completion in
            viewController?.selectTab(at: index)
            completion?()
        }
    }

    static func set(_ tabViewItems: [TabViewItem], initialIndex: Int = 0) -> Self {
        Self(presentables: tabViewItems.map(\.viewController)) { windowController, viewController, options, completion in
            guard let viewController = viewController ?? ((windowController as? NSWindowController)?.contentViewController as? ViewController) else {
                completion?()
                return
            }
            viewController.setTabViewItems(tabViewItems, selectedIndex: initialIndex)
            completion?()
        }
    }
}
