#if canImport(UIKit)

import UIKit
import RuntimeViewerUI
import RuntimeViewerApplication
import RuntimeViewerArchitectures

/// One level of the sidebar — the image list's or an image's — with its navigators, the counterpart
/// of the Mac's `SidebarRootTabViewController` and `SidebarRuntimeObjectTabViewController` (proposal
/// `ios-sidebar-navigators`): a segmented control of navigators under the navigation bar and, below it, the
/// navigator on screen as a child view controller. It holds no view model of its own, as the Mac's
/// tab view controllers hold none: its level's coordinator gives it the pages (`setPages(_:)`) and
/// selects them.
///
/// Every page is made at once and kept, so a navigator keeps its state while another one is on
/// screen; only the selected one is in the view hierarchy.
final class SidebarNavigatorViewController: UIViewController {
    struct Page {
        let item: NavigatorSwitcherView.Item
        let viewController: UIViewController
    }

    /// A navigator button the user tapped, by its index; the coordinator turns it into its route.
    var navigatorSelectionHandler: ((Int) -> Void)?

    /// Called once the level has left the sidebar's navigation stack for good, as
    /// `UIKitViewController.leftNavigationStackHandler` is for a page: Back to the image list leaves the
    /// image. Checked again on the main queue's next turn, so a level a collapsing split view moves is
    /// not taken for gone.
    var leftNavigationStackHandler: (() -> Void)?

    private var switcherView: NavigatorSwitcherView?

    /// The activity marks `showActivity(_:onNavigatorAt:)` last set, by navigator index.
    private var navigatorIndexesShowingActivity: [Int: Bool] = [:]

    private let pageContainerView = UIView()

    private var pages: [Page] = []

    private(set) var selectedIndex: Int = -1

    private let disposeBag = DisposeBag()

    override func viewDidLoad() {
        super.viewDidLoad()
        // From iOS 26 the sidebar's glass shows through; before it the level draws the background the
        // lists drew, under the switcher and the Find and Report pages too.
        if #available(iOS 26.0, *) {
            view.backgroundColor = .clear
        } else {
            view.backgroundColor = traitCollection.userInterfaceIdiom == .phone ? .systemBackground : .secondarySystemBackground
        }
        view.addSubview(pageContainerView)
        installSwitcher()
    }

    /// The level's navigators, in the order of their buttons; the first is shown until another is
    /// selected.
    func setPages(_ pages: [Page]) {
        self.pages = pages
        if isViewLoaded {
            installSwitcher()
        }
        selectedIndex = -1
        select(index: 0)
    }

    /// Shows the navigator at `index`, the others kept off screen.
    func select(index: Int) {
        guard pages.indices.contains(index), index != selectedIndex else { return }
        loadViewIfNeeded()
        if pages.indices.contains(selectedIndex) {
            let previousViewController = pages[selectedIndex].viewController
            previousViewController.willMove(toParent: nil)
            previousViewController.view.removeFromSuperview()
            previousViewController.removeFromParent()
        }
        selectedIndex = index
        switcherView?.selectedIndex = index
        let viewController = pages[index].viewController
        addChild(viewController)
        pageContainerView.addSubview(viewController.view)
        viewController.view.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        viewController.didMove(toParent: self)
    }

    /// Marks the navigator at `index` while `activity` says work is in progress — the Report's. The
    /// mark is kept, so buttons put up later, when the pages are set, carry it too.
    func showActivity(_ activity: Driver<Bool>, onNavigatorAt index: Int) {
        activity.driveOnNext { [weak self] isInProgress in
            guard let self else { return }
            navigatorIndexesShowingActivity[index] = isInProgress
            switcherView?.setShowsActivity(isInProgress, at: index)
        }
        .disposed(by: disposeBag)
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        guard parent == nil, let leftNavigationStackHandler else { return }
        DispatchQueue.main.async { [weak self] in
            // A level gone with its window still counts as having left.
            if self?.parent != nil { return }
            leftNavigationStackHandler()
        }
    }

    /// Puts the switcher of the current pages under the navigation bar and the pages below it, 8 points
    /// under its segmented control, as the Mac's pages start below theirs.
    private func installSwitcher() {
        switcherView?.removeFromSuperview()
        let switcherView = NavigatorSwitcherView(items: pages.map(\.item))
        switcherView.selectedIndex = max(selectedIndex, 0)
        switcherView.selectionHandler = { [weak self] index in
            guard let self else { return }
            navigatorSelectionHandler?(index)
        }
        for (index, isInProgress) in navigatorIndexesShowingActivity where pages.indices.contains(index) {
            switcherView.setShowsActivity(isInProgress, at: index)
        }
        view.addSubview(switcherView)
        switcherView.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide)
            make.leading.trailing.equalToSuperview()
        }
        pageContainerView.snp.remakeConstraints { make in
            make.top.equalTo(switcherView.snp.bottom).offset(4)
            make.leading.trailing.bottom.equalToSuperview()
        }
        self.switcherView = switcherView
    }
}

typealias SidebarNavigatorTransition = Transition<SidebarNavigatorViewController>

@MainActor
extension Transition where RootViewController == SidebarNavigatorViewController {
    /// Gives the level its navigators, the first on screen.
    static func setNavigatorPages(_ pages: [SidebarNavigatorViewController.Page]) -> Transition {
        Transition(presentables: [], animationInUse: nil) { rootViewController, _, completion in
            rootViewController.setPages(pages)
            completion?()
        }
    }

    /// Shows the navigator at `index`.
    static func selectNavigator(at index: Int) -> Transition {
        Transition(presentables: [], animationInUse: nil) { rootViewController, _, completion in
            rootViewController.select(index: index)
            completion?()
        }
    }

    /// Runs `action` once the transitions before it in a `.multiple` have.
    static func perform(_ action: @escaping @MainActor () -> Void) -> Transition {
        Transition(presentables: [], animationInUse: nil) { _, _, completion in
            action()
            completion?()
        }
    }
}

/// The navigator buttons both levels share, in the Mac's order: the level's list, the bookmarks, Find
/// and the Report.
enum SidebarNavigatorItems {
    static func list(accessibilityLabel: String) -> NavigatorSwitcherView.Item {
        NavigatorSwitcherView.Item(image: UIImage(systemName: "folder"), selectedImage: UIImage(systemName: "folder.fill"), accessibilityLabel: accessibilityLabel)
    }

    static let bookmarks = NavigatorSwitcherView.Item(image: UIImage(systemName: "bookmark"), selectedImage: UIImage(systemName: "bookmark.fill"), accessibilityLabel: "Bookmarks")

    static let find = NavigatorSwitcherView.Item(image: UIImage(systemName: "magnifyingglass"), selectedImage: UIImage(systemName: "magnifyingglass"), accessibilityLabel: "Find")

    /// `receipt`, the symbol Xcode gives its Report navigator, as the Mac's sidebar shows it.
    static let reports = NavigatorSwitcherView.Item(image: UIImage(systemName: "receipt"), selectedImage: UIImage(systemName: "receipt.fill") ?? UIImage(systemName: "receipt"), accessibilityLabel: "Report")

    /// The index of each navigator.
    static let listIndex = 0
    static let bookmarksIndex = 1
    static let findIndex = 2
    static let reportsIndex = 3
}

#endif
