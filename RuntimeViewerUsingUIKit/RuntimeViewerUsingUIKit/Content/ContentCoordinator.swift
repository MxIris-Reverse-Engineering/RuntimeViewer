#if canImport(UIKit)

import UIKit
import RuntimeViewerCore
import RuntimeViewerApplication
import RuntimeViewerArchitectures
#if RUNTIME_VIEWER_SOURCE_EDITOR
import RuntimeViewerSourceEditorBridge
#endif

typealias ContentTransition = NavigationTransition

class ContentCoordinator: NavigationCoordinator<ContentRoute> {
    let documentState: DocumentState

    init(documentState: DocumentState) {
        self.documentState = documentState
        super.init(rootViewController: .init(nibName: nil, bundle: nil), initialRoute: .placeholder)
    }

    /// Shows what `selectionRoute` opens in the window's one editor pane — the routes the window's
    /// `MainCoordinator` hands on, mapped as the Mac maps them for its focused pane
    /// (`ContentRoute(_:)`). The iPhone and iPad have one pane and no tabs, so every destination is
    /// this navigation stack: an object opened from a page goes on top of it, and Back returns to it;
    /// over the placeholder it becomes the root instead. Returns whether the route showed anything.
    @discardableResult
    func show(_ selectionRoute: SelectionRoute) -> Bool {
        guard var contentRoute = ContentRoute(selectionRoute) else { return false }
        let showsPlaceholder = rootViewController.viewControllers.allSatisfy { $0 is ContentPlaceholderViewController }
        if showsPlaceholder {
            switch contentRoute {
            case .next(let runtimeObject): contentRoute = .root(runtimeObject)
            case .nextHighlighting(let runtimeObject, let highlightRequest): contentRoute = .rootHighlighting(runtimeObject, highlightRequest)
            default: break
            }
        }
        // The image page is the macOS editor pane's jump bar's alone so far.
        if case .image = contentRoute { return false }
        trigger(contentRoute)
        return true
    }

    override func prepareTransition(for route: ContentRoute) -> ContentTransition {
        switch route {
        case .placeholder:
            let contentPlaceholderViewController = ContentPlaceholderViewController()
            let contentPlaceholderViewModel = ContentPlaceholderViewModel(documentState: documentState, router: self)
            contentPlaceholderViewController.setupBindings(for: contentPlaceholderViewModel)
            return .set([contentPlaceholderViewController], animation: nil)
        case .root(let runtimeObjectType):
            return .set([makeContentViewController(for: runtimeObjectType)], animation: .default)
        case .rootHighlighting(let runtimeObjectType, let highlightRequest):
            return .set([makeContentViewController(for: runtimeObjectType, highlightRequest: highlightRequest)], animation: .default)
        case .next(let runtimeObjectType):
            return .push(makeContentViewController(for: runtimeObjectType), animation: .default)
        case .nextHighlighting(let runtimeObjectType, let highlightRequest):
            return .push(makeContentViewController(for: runtimeObjectType, highlightRequest: highlightRequest), animation: .default)
        case .image:
            // `show(_:)` never sends it: the image page comes with a jump bar.
            return .none()
        case .back:
            return .pop(animation: .default)
        }
    }

    /// The page that shows a runtime object's interface: in SourceEditor where this build carries it
    /// — the iOS app on Apple silicon or a device, with the frameworks downloaded — and in the text
    /// view anywhere else. Both bind the same `ContentTextViewModel`.
    private func makeContentViewController(for runtimeObject: RuntimeObject, highlightRequest: ContentHighlightRequest? = nil) -> UIViewController {
        let contentTextViewModel = ContentTextViewModel(runtimeObject: runtimeObject, highlightRequest: highlightRequest, documentState: documentState, router: self)
        // A page that leaves the stack — Back, the swipe, or a stack replaced by another object —
        // takes the tab's history one step back with it, so the document's selected object is the one
        // on screen. A replaced stack's history is one step already, where going back does nothing.
        let leftNavigationStackHandler = { [documentState] in
            documentState.selectionRouter.trigger(.backward)
        }
        #if RUNTIME_VIEWER_SOURCE_EDITOR
        // The factory rather than the provider: this coordinator is not main-actor isolated, and
        // whether the bridge was compiled with SourceEditor is a constant of the build.
        if SourceEditorBridgeFactory.isAvailable {
            let contentSourceEditorViewController = ContentSourceEditorViewController()
            contentSourceEditorViewController.setupBindings(for: contentTextViewModel)
            contentSourceEditorViewController.leftNavigationStackHandler = leftNavigationStackHandler
            return contentSourceEditorViewController
        }
        #endif
        let contentTextViewController = ContentTextViewController()
        contentTextViewController.setupBindings(for: contentTextViewModel)
        contentTextViewController.leftNavigationStackHandler = leftNavigationStackHandler
        return contentTextViewController
    }
}

#endif
