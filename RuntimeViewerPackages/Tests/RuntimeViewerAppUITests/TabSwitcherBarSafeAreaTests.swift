import AppKit
import AppKitPlus
@testable import IDEKit
import Testing
import RuntimeViewerUI

/// Regression suite for the sidebar's tab switcher from macOS 26 on: the bar holding its segmented control floats
/// over the pages, and its height has to reach every page as safe area, so that a page's list starts below the bar.
///
/// The fixture is what the app's `TabViewController` is under `.underSegmentedControl`, IDEKit's
/// `NavigatorTabViewController`, with pages laid out like the sidebar's object list: a container, the image-state tab view inside it, and the loaded view holding the list and the filter bar, run
/// by `NavigatorScrollViewLayout`. The toolbar's safe area is the root view's `additionalSafeAreaInsets`.
///
/// Every test here failed while the switcher wrote the bar's height from its `viewDidLayout`, which runs before AppKit
/// lays out the bar: the tab view's top inset stayed 0 and the list started at the toolbar's 52 + 8 instead of 88.
/// Background: `Documentations/ResolvedIssues/2026-10-15-sidebar-list-starts-under-the-tab-switcher-bar.md`.
@Suite("Tab switcher bar safe area", .serialized)
@MainActor
struct TabSwitcherBarSafeAreaTests {
    @available(macOS 26.0, *)
    @Test("the page's list starts below the bar after the first layout pass")
    func listStartsBelowBarAfterFirstLayoutPass() {
        let fixture = Fixture()
        defer { fixture.tearDown() }

        let barHeight = fixture.switcherViewController.barView.frame.height
        #expect(barHeight > 0)
        #expect(fixture.switcherViewController.tabView.additionalSafeAreaInsets.top == barHeight)
        #expect(fixture.firstPageViewController.scrollView.safeAreaInsets.top == Fixture.toolbarInset + barHeight)
        #expect(
            fixture.firstPageViewController.clipView.contentInsets.top
                == Fixture.toolbarInset + barHeight + NavigatorScrollViewLayout.topContentInsetBeyondSafeArea
        )
    }

    @available(macOS 26.0, *)
    @Test("a page selected after the first layout pass starts below the bar too")
    func pageSelectedLaterStartsBelowBar() {
        let fixture = Fixture()
        defer { fixture.tearDown() }

        fixture.switcherViewController.selectTab(at: 1)
        fixture.layoutAndDisplay()

        let barHeight = fixture.switcherViewController.barView.frame.height
        #expect(
            fixture.secondPageViewController.clipView.contentInsets.top
                == Fixture.toolbarInset + barHeight + NavigatorScrollViewLayout.topContentInsetBeyondSafeArea
        )
    }

    @available(macOS 26.0, *)
    @Test("a change of the bar's height reaches the list")
    func barHeightChangeIsFollowed() {
        let fixture = Fixture()
        defer { fixture.tearDown() }

        let largeBarHeight = fixture.switcherViewController.barView.frame.height
        fixture.switcherViewController.systemSegmentedControl?.controlSize = .small
        fixture.layoutAndDisplay()

        let smallBarHeight = fixture.switcherViewController.barView.frame.height
        #expect(smallBarHeight < largeBarHeight)
        #expect(fixture.switcherViewController.tabView.additionalSafeAreaInsets.top == smallBarHeight)
        #expect(
            fixture.firstPageViewController.clipView.contentInsets.top
                == Fixture.toolbarInset + smallBarHeight + NavigatorScrollViewLayout.topContentInsetBeyondSafeArea
        )
    }

    /// The bar is a `ScrollPocketBarView`, which AppKit takes for a bar of the list's top scroll pocket. Without IDEKit's
    /// `AppleInternal` trait it is a plain view, and nothing but this says so.
    @available(macOS 26.0, *)
    @Test("the switcher's bar is the one the scroll pocket takes for a bar, and the page on screen has it")
    func barIsAScrollPocketBar() {
        let fixture = Fixture()
        defer { fixture.tearDown() }

        let barView = fixture.switcherViewController.barView
        #expect(barView is ScrollPocketBarView)
        #expect(fixture.firstPageViewController.tabSwitcherOverlayViews.first === barView)
        #expect(fixture.secondPageViewController.tabSwitcherOverlayViews.isEmpty)

        fixture.switcherViewController.selectTab(at: 1)

        #expect(fixture.firstPageViewController.tabSwitcherOverlayViews.isEmpty)
        #expect(fixture.secondPageViewController.tabSwitcherOverlayViews.first === barView)
    }

    /// The page leaves the window while the other tab is up. The layout keeps the rows where they were across a change
    /// of the insets but never past the end of the list, so a page whose insets shrank while it was away would come
    /// back scrolled up from its end, its last rows under the filter bar.
    @available(macOS 26.0, *)
    @Test("a list scrolled to its end is still there after another tab was up")
    func listScrolledToItsEndSurvivesATabSwitch() {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        let rows = FlatOutlineDataSource(rowCount: 200)
        let pageViewController = fixture.firstPageViewController
        pageViewController.loadedView.outlineView.dataSource = rows
        pageViewController.loadedView.outlineView.reloadData()
        fixture.layoutAndDisplay()
        let clipView = pageViewController.clipView
        clipView.scroll(to: clipView.constrainBoundsRect(NSRect(x: 0, y: 1_000_000, width: clipView.bounds.width, height: clipView.bounds.height)).origin)
        pageViewController.scrollView.reflectScrolledClipView(clipView)
        fixture.layoutAndDisplay()
        let originAtTheEnd = clipView.bounds.origin.y
        #expect(originAtTheEnd > 1000)

        fixture.switcherViewController.selectTab(at: 1)
        fixture.layoutAndDisplay()
        #expect(pageViewController.view.window == nil)
        fixture.switcherViewController.selectTab(at: 0)
        fixture.layoutAndDisplay()

        #expect(clipView.bounds.origin.y == originAtTheEnd)
    }
}

// MARK: - Fixture

extension TabSwitcherBarSafeAreaTests {
    @MainActor
    final class Fixture {
        /// Stands in for the toolbar's safe area, which reaches the sidebar from the window.
        static let toolbarInset: CGFloat = 52

        let window: NSWindow
        let switcherViewController = SwitcherViewController()
        let firstPageViewController = PageViewController()
        let secondPageViewController = PageViewController()

        init() {
            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 600),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false

            // As in the app: the pages are loaded and handed to the switcher before the switcher's own view loads
            // (`setTabItems`, run by the coordinator while it is created), and the first one is selected.
            firstPageViewController.loadViewIfNeeded()
            secondPageViewController.loadViewIfNeeded()
            switcherViewController.setTabItems(
                [firstPageViewController, secondPageViewController].map { pageViewController in
                    NavigatorTabItem(
                        normalImage: NSImage(systemSymbolName: "folder", accessibilityDescription: nil)!,
                        selectedImage: NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)!,
                        viewController: pageViewController
                    )
                },
                initialIndex: 0
            )

            window.contentView = switcherViewController.view
            switcherViewController.view.additionalSafeAreaInsets = NSEdgeInsets(top: Self.toolbarInset, left: 0, bottom: 0, right: 0)

            window.orderFrontRegardless()
            layoutAndDisplay()
        }

        /// What the window does at the end of a run loop turn.
        func layoutAndDisplay() {
            switcherViewController.view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        func tearDown() {
            window.orderOut(nil)
        }
    }

    /// Rows with nothing under them.
    final class FlatOutlineDataSource: NSObject, NSOutlineViewDataSource {
        private let rows: [NSNumber]

        init(rowCount: Int) {
            rows = (0 ..< rowCount).map { NSNumber(value: $0) }
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            item == nil ? rows.count : 0
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            rows[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            false
        }
    }

    /// A tab view styled the way the app styles its two: without tabs and border, set before any content.
    static func makeBorderlessTabView() -> NSTabView {
        let tabView = NSTabView()
        tabView.tabViewType = .noTabsNoBorder
        tabView.tabPosition = .none
        tabView.tabViewBorderType = .none
        return tabView
    }

    /// The switcher as the sidebar has it.
    final class SwitcherViewController: NavigatorTabViewController {
        override var pageLayout: PageLayout { .underSegmentedControl }

        var barView: NSView { segmentedControlBarView }

        /// The system's control, which the switcher has from macOS 26 on.
        var systemSegmentedControl: NSSegmentedControl? { segmentedControl as? NSSegmentedControl }
    }

    /// A page laid out like the sidebar's object list (`SidebarRuntimeObjectViewController`): its container, the tab
    /// view switching between the image states, and the loaded state's view holding the list.
    final class PageViewController: NSLayerBackedViewController, NavigatorTabPage {
        let containerView = NSView()

        let imageStateTabView = TabSwitcherBarSafeAreaTests.makeBorderlessTabView()

        let loadedView = LoadedView()

        var scrollView: ScrollView { loadedView.scrollView }

        var clipView: NSClipView { loadedView.scrollView.contentView }

        var navigatorScrollViewLayout: NavigatorScrollViewLayout { loadedView.navigatorScrollViewLayout }

        var tabSwitcherOverlayViews: [NSView] {
            get { navigatorScrollViewLayout.inheritedTopOverlayViews }
            set { navigatorScrollViewLayout.inheritedTopOverlayViews = newValue }
        }

        override func viewDidLoad() {
            super.viewDidLoad()

            view.hierarchy {
                containerView
            }

            containerView.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }

            containerView.hierarchy {
                imageStateTabView
            }

            imageStateTabView.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }

            let loadedItem = NSTabViewItem()
            loadedItem.view = loadedView
            imageStateTabView.addTabViewItem(loadedItem)
            imageStateTabView.selectTabViewItem(loadedItem)
        }
    }

    /// The loaded state of the object list (`SidebarRuntimeObjectViewController.ImageLoadedView`): the list reaching every
    /// edge, and the filter bar floating over its bottom edge.
    final class LoadedView: NSView {
        let (scrollView, outlineView): (ScrollView, StatefulOutlineView) = StatefulOutlineView.scrollableSingleColumnOutlineView()

        let filterControlBar = ScrollPocketFilterControlBar()

        private(set) var navigatorScrollViewLayout: NavigatorScrollViewLayout!

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)

            hierarchy {
                scrollView
                filterControlBar
            }

            scrollView.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }

            filterControlBar.snp.makeConstraints { make in
                make.leading.trailing.bottom.equalToSuperview()
            }

            scrollView.autohidesScrollers = true
            scrollView.hidesVisualEffectView = true

            filterControlBar.filterField = NSFilterSearchField()
            filterControlBar.controlSize = .large

            // Made in `init`, before the view is in any window, as the app makes it.
            navigatorScrollViewLayout = NavigatorScrollViewLayout(scrollView: scrollView, bottomOverlayViews: [filterControlBar])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
}
