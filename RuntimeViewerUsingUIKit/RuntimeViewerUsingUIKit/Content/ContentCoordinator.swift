#if canImport(UIKit)

import UIKit
import RuntimeViewerCore
import RuntimeViewerApplication
import RuntimeViewerArchitectures
#if RUNTIME_VIEWER_SOURCE_EDITOR
import RuntimeViewerSourceEditorBridge
#endif

typealias ContentTransition = NavigationTransition

/// The content column's pages: its navigation stack is the window's active tab's history, a page per
/// step from the first through the one on screen (`NavigationStackStep.steps(showing:)`), or one
/// placeholder page while the tab has shown nothing.
///
/// `EditorAreaCoordinator` calls `synchronize(after:)` after every route that reaches the editor area;
/// the coordinator compares the pages with the steps and changes the stack the least it can
/// (`NavigationStackChange`). Back, the swipe and the back button's menu are the system's: a page
/// that leaves reports the page left on top, and the history follows it
/// (`EditorArea.historyRoute(afterStackShrankTo:)`). It no longer performs `ContentRoute`s — the
/// pages' view models take it only as their router, and send none.
class ContentCoordinator: NavigationCoordinator<ContentRoute> {
    let documentState: DocumentState

    /// The coordinator's root: the pane's navigation controller, which makes each page's pane items.
    let contentNavigationController: ContentNavigationController

    /// Every page this coordinator made that still exists, to find the navigation controller holding
    /// them: a collapsed split view moves them onto the sidebar's.
    private let pages = NSHashTable<UIViewController>.weakObjects()

    init(documentState: DocumentState) {
        self.documentState = documentState
        let contentNavigationController = ContentNavigationController(nibName: nil, bundle: nil)
        self.contentNavigationController = contentNavigationController
        super.init(rootViewController: contentNavigationController, initialRoute: nil)
    }

    override func prepareTransition(for route: ContentRoute) -> ContentTransition {
        .none()
    }

    // MARK: - Lining the stack up with the history

    /// Brings the pages in line with the focused pane's active tab after `selectionRoute` changed the
    /// document (`nil` for the first time), on the navigation controller holding them — this
    /// coordinator's own while the split view is expanded, the sidebar's when a collapsed split view
    /// has moved them there; the sidebar's pages below them stay as they are. With no page on any
    /// stack — a collapsed iPhone back at its lists — the pages go on this coordinator's own stack,
    /// and the window brings the content column forward.
    func synchronize(after selectionRoute: SelectionRoute?) {
        let activeTab = documentState.editorArea.focusedPane.activeTab
        let desiredSteps = NavigationStackStep.steps(showing: activeTab)
        let navigationController = navigationControllerHoldingPages
        let otherViewControllers = navigationController.viewControllers.filter { !($0 is ContentNavigationStackPage) }
        let currentPages = navigationController.viewControllers.compactMap { $0 as? ContentNavigationStackPage }
        let currentSteps = currentPages.map(\.navigationStackStep)

        let highlightRequest: ContentHighlightRequest? = if case .open(_, _, let highlightRequest?, _) = selectionRoute { highlightRequest } else { nil }
        // An explicit opening builds the page on screen again, as the Mac's content coordinator
        // binds anew: opening it once more retries an interface that failed and reveals a highlight.
        let change = NavigationStackChange(from: currentSteps, to: desiredSteps, rebuildingTopPage: selectionRoute?.rebuildsTopPage ?? false)

        switch change {
        case .none:
            break
        case .push(let step):
            navigationController.pushViewController(makePage(for: step, highlightRequest: highlightRequest), animated: true)
        case .pop(let keepingCount):
            navigationController.popToViewController(currentPages[keepingCount - 1], animated: true)
        case .replace(let keepingCount, let appendedSteps, let isAnimated):
            let appendedPages: [UIViewController] = appendedSteps.enumerated().map { stepIndex, step in
                makePage(for: step, highlightRequest: stepIndex == appendedSteps.count - 1 ? highlightRequest : nil)
            }
            let keptPages: [UIViewController] = currentPages.prefix(keepingCount).map { $0 }
            navigationController.setViewControllers(otherViewControllers + keptPages + appendedPages, animated: isAnimated)
        }
    }

    /// The navigation controller a page this coordinator made is on, or this coordinator's own when
    /// none is on one.
    private var navigationControllerHoldingPages: UINavigationController {
        pages.allObjects.lazy.compactMap(\.navigationController).first ?? contentNavigationController
    }

    /// A page left its stack for good — Back, the swipe, the back button's menu, or a stack this
    /// coordinator changed. The history goes back to the last page still on the stack; when this
    /// coordinator changed the stack, the history is there already and nothing is sent.
    private func pageDidLeaveNavigationStack() {
        let remainingPages = navigationControllerHoldingPages.viewControllers.compactMap { $0 as? ContentNavigationStackPage }
        guard let selectionRoute = documentState.editorArea.historyRoute(afterStackShrankTo: remainingPages.last?.navigationStackStep) else { return }
        documentState.selectionRouter.trigger(selectionRoute)
    }

    // MARK: - Pages

    /// The page that shows `step`: an object's interface, or the placeholder for an empty tab and,
    /// until the image page comes with the jump bar, for an image. An object's page is titled with the
    /// step and makes its view model only when it is first shown, so a stack built several pages at
    /// once generates only the interface on screen; `highlightRequest` goes to that page alone.
    private func makePage(for step: NavigationStackStep, highlightRequest: ContentHighlightRequest?) -> UIViewController & ContentNavigationStackPage {
        let page: UIViewController & ContentNavigationStackPage
        if let entry = step.entry, let runtimeObject = entry.object {
            page = makeInterfacePage(for: step, showing: runtimeObject, in: entry.interfaceLanguage, highlightRequest: highlightRequest)
        } else {
            let contentPlaceholderViewController = ContentPlaceholderViewController(navigationStackStep: step)
            let contentPlaceholderViewModel = ContentPlaceholderViewModel(documentState: documentState, router: self)
            contentPlaceholderViewController.setupBindings(for: contentPlaceholderViewModel)
            contentPlaceholderViewController.leftNavigationStackHandler = { [weak self] in
                guard let self else { return }
                pageDidLeaveNavigationStack()
            }
            page = contentPlaceholderViewController
        }
        page.navigationItem.title = step.entry?.historyTitle
        page.paneBarButtonItems = contentNavigationController.makePaneBarButtonItems()
        pages.add(page)
        return page
    }

    /// The page that shows a runtime object's interface: in SourceEditor where this build carries it
    /// — the iOS app on Apple silicon or a device, with the frameworks downloaded — and in the text
    /// view anywhere else. Both bind the same `ContentTextViewModel`.
    private func makeInterfacePage(for step: NavigationStackStep, showing runtimeObject: RuntimeObject, in interfaceLanguage: RuntimeInterfaceLanguage?, highlightRequest: ContentHighlightRequest?) -> UIViewController & ContentNavigationStackPage {
        let makeViewModel = { [weak self] () -> ContentTextViewModel? in
            guard let self else { return nil }
            return ContentTextViewModel(runtimeObject: runtimeObject, interfaceLanguage: interfaceLanguage, highlightRequest: highlightRequest, documentState: documentState, router: self)
        }
        let leftNavigationStackHandler = { [weak self] in
            guard let self else { return }
            pageDidLeaveNavigationStack()
        }
        #if RUNTIME_VIEWER_SOURCE_EDITOR
        // The factory rather than the provider: this coordinator is not main-actor isolated, and
        // whether the bridge was compiled with SourceEditor is a constant of the build.
        if SourceEditorBridgeFactory.isAvailable {
            let contentSourceEditorViewController = ContentSourceEditorViewController(navigationStackStep: step)
            contentSourceEditorViewController.bindWhenFirstShown(makeViewModel)
            contentSourceEditorViewController.leftNavigationStackHandler = leftNavigationStackHandler
            return contentSourceEditorViewController
        }
        #endif
        let contentTextViewController = ContentTextViewController(navigationStackStep: step)
        contentTextViewController.bindWhenFirstShown(makeViewModel)
        contentTextViewController.leftNavigationStackHandler = leftNavigationStackHandler
        return contentTextViewController
    }
}

#endif
