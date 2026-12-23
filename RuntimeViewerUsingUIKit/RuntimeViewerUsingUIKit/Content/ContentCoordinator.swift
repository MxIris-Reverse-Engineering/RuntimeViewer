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
    /// them. On iOS 26 and 27 they stay on the content navigation controller even in a collapsed split view,
    /// which puts that whole controller on the sidebar's stack (proposal `ios-editor-tab-strip`);
    /// looking them up holds whichever way UIKit arranges it.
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

    /// What the routes that arrived during a transition on the stack ask of the top page, merged,
    /// while they wait for the transition to end; `nil` when nothing waits. Set only together with
    /// the one completion handler registered for that transition.
    private var pendingSynchronizationRequest: NavigationStackSynchronizationRequest?

    /// The last animated transition this coordinator started on a stack, to tell it from one the
    /// user started (Back, the swipe, the back button's menu) when it ends.
    private weak var transitionStartedBySynchronization: UIViewControllerTransitionCoordinator?

    /// Brings the pages in line with the focused pane's active tab after `selectionRoute` changed the
    /// document (`nil` for the first time), on the navigation controller holding them — this
    /// coordinator's own, which a collapsed split view puts on the sidebar's stack whole, or whichever
    /// one a page is on; the sidebar's pages stay as they are. With no page on any stack — a collapsed
    /// iPhone back at its lists — the pages go on this coordinator's own stack, and the window brings
    /// the content column forward.
    ///
    /// While a transition runs on that stack — a page this coordinator pushed a moment ago, the
    /// window bringing the content column forward on an iPhone, the user's swipe back — the stack is
    /// left alone until it ends: changing it then nests one transition in another, which UIKit
    /// answers with a garbled navigation bar or a page lost, and the stack would no longer match
    /// the history. Two routes in one go do that, such as Open Generated Interface from a list in one
    /// column (`.selectAtRoot`, then `.open` of the Generated Interface). The routes that arrive
    /// meanwhile are lined up once, when the transition ends (`NavigationStackSynchronizationRequest`
    /// merges what they ask of the top page). Lining up costs nothing twice: it compares the pages
    /// with the history as it is then and changes only what differs, so running it after the
    /// transition does just what the routes still need, and nothing after a cancelled swipe.
    func synchronize(after selectionRoute: SelectionRoute?) {
        let request = NavigationStackSynchronizationRequest(after: selectionRoute, showing: RuntimeNavigationStackStep.steps(showing: documentState.editorArea.focusedPane.activeTab).last)
        if let pendingSynchronizationRequest {
            self.pendingSynchronizationRequest = pendingSynchronizationRequest.merging(request)
            return
        }
        synchronize(fulfilling: request)
    }

    /// Lines the stack up now, or once the transition running on it ends. `endedTransitionCoordinator`
    /// is the transition whose completion handler is lining up: the navigation controller can still
    /// answer it as its transition while the handler runs, and waiting for it again would wait for a
    /// completion that has been and gone, holding every route after it.
    private func synchronize(fulfilling request: NavigationStackSynchronizationRequest, endedTransitionCoordinator: UIViewControllerTransitionCoordinator? = nil) {
        let navigationController = navigationControllerHoldingPages
        if let transitionCoordinator = navigationController.transitionCoordinator, transitionCoordinator !== endedTransitionCoordinator {
            waitForTransition(transitionCoordinator, on: navigationController, holding: request)
            return
        }

        let desiredSteps = RuntimeNavigationStackStep.steps(showing: documentState.editorArea.focusedPane.activeTab)
        let otherViewControllers = navigationController.viewControllers.filter { !($0 is ContentNavigationStackPage) }
        let currentPages = navigationController.viewControllers.compactMap { $0 as? ContentNavigationStackPage }
        let currentSteps = currentPages.map(\.navigationStackStep)
        let highlightRequest = request.highlightRequest(forTopPageShowing: desiredSteps.last)
        // An explicit opening builds the page on screen again, as the Mac's content coordinator
        // binds anew: opening it once more retries an interface that failed and reveals a highlight.
        let change = RuntimeNavigationStackChange(from: currentSteps, to: desiredSteps, rebuildingTopPage: request.rebuildsTopPage(showing: desiredSteps.last))

        switch change {
        case .none:
            return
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
        transitionStartedBySynchronization = navigationController.transitionCoordinator
    }

    /// Holds `request` until `transitionCoordinator`'s transition on `navigationController` ends, then
    /// lines the stack up with every route that arrived meanwhile.
    ///
    /// A page the user took off the stack in that transition reports it only on the main queue's next
    /// turn (`leftNavigationStackHandler`), after the stack is lined up here — which would put it
    /// back. So the history follows such a page first, as its report would have it. A transition this
    /// coordinator started is not the user's: the history is where it put it, or further on.
    private func waitForTransition(_ transitionCoordinator: UIViewControllerTransitionCoordinator, on navigationController: UINavigationController, holding request: NavigationStackSynchronizationRequest) {
        pendingSynchronizationRequest = request
        let isStartedBySynchronization = transitionCoordinator === transitionStartedBySynchronization
        let isCompletionQueued = transitionCoordinator.animate(alongsideTransition: nil) { [weak self, weak navigationController, weak transitionCoordinator] context in
            guard let self, pendingSynchronizationRequest != nil else { return }
            if !isStartedBySynchronization, !context.isCancelled,
               let departedPage = context.viewController(forKey: .from) as? ContentNavigationStackPage,
               let navigationController, !navigationController.viewControllers.contains(where: { $0 === departedPage }) {
                // The route it sends comes back to `synchronize(after:)`, which merges it into
                // the request still waiting.
                followStackShrinkage()
            }
            guard let waitingRequest = pendingSynchronizationRequest else { return }
            // Another transition began as this one ended — one a completion handler like this one
            // started: wait for that one in turn.
            let holdingNavigationController = navigationControllerHoldingPages
            if let laterTransitionCoordinator = holdingNavigationController.transitionCoordinator, laterTransitionCoordinator !== transitionCoordinator {
                waitForTransition(laterTransitionCoordinator, on: holdingNavigationController, holding: waitingRequest)
                return
            }
            pendingSynchronizationRequest = nil
            synchronize(fulfilling: waitingRequest, endedTransitionCoordinator: transitionCoordinator)
        }
        // A transition that has ended already queues no completion, and a request left waiting for
        // one would hold every route after it for good: line up on the main queue's next turn
        // instead, which waits again if a transition is still running then.
        if !isCompletionQueued {
            DispatchQueue.main.async { [weak self] in
                guard let self, let waitingRequest = pendingSynchronizationRequest else { return }
                pendingSynchronizationRequest = nil
                synchronize(fulfilling: waitingRequest)
            }
        }
    }

    /// The navigation controller a page this coordinator made is on, or this coordinator's own when
    /// none is on one.
    private var navigationControllerHoldingPages: UINavigationController {
        pages.allObjects.lazy.compactMap(\.navigationController).first ?? contentNavigationController
    }

    /// A page left its stack for good — Back, the swipe, the back button's menu, or a stack this
    /// coordinator changed. The history goes back to the last page still on the stack; when this
    /// coordinator changed the stack, the history is there already and nothing is sent. While the
    /// routes wait for a transition to end the stack is behind the history on purpose, so nothing is
    /// sent either: a page the user took off is followed as that transition ends
    /// (`waitForTransition(_:on:holding:)`).
    private func pageDidLeaveNavigationStack() {
        guard pendingSynchronizationRequest == nil else { return }
        followStackShrinkage()
    }

    /// Sends the route that takes the history back to the last page still on the stack, if the
    /// stack is shorter than the history.
    private func followStackShrinkage() {
        let remainingPages = navigationControllerHoldingPages.viewControllers.compactMap { $0 as? ContentNavigationStackPage }
        guard let selectionRoute = documentState.editorArea.historyRoute(afterStackShrankTo: remainingPages.last?.navigationStackStep) else { return }
        documentState.selectionRouter.trigger(selectionRoute)
    }

    // MARK: - Pages

    /// The page that shows `step`: an object's interface, or the placeholder for an empty tab and,
    /// until the image page comes with the jump bar, for an image. An object's page is titled with the
    /// step and makes its view model only when it is first shown, so a stack built several pages at
    /// once generates only the interface on screen; `highlightRequest` goes to that page alone.
    private func makePage(for step: RuntimeNavigationStackStep, highlightRequest: ContentHighlightRequest?) -> UIViewController & ContentNavigationStackPage {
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
    private func makeInterfacePage(for step: RuntimeNavigationStackStep, showing runtimeObject: RuntimeObject, in interfaceLanguage: RuntimeInterfaceLanguage?, highlightRequest: ContentHighlightRequest?) -> UIViewController & ContentNavigationStackPage {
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
