import Foundation

/// What lining a navigation stack up with the history asks of its top page besides the steps —
/// what the iOS family's content column carries out with `NavigationStackChange`. An explicit
/// opening (`SelectionRoute.rebuildsTopPage`) asks for the page of the step it opened to be built
/// anew, and gives that page the place to reveal it was opened with.
///
/// The column cannot change its stack while a transition runs on it, so the routes that arrive
/// meanwhile wait for its end and are lined up once (`merging(_:)`). The latest opening is the one
/// that counts, and only while its step is still the one on top: a later route that moved the
/// history on leaves a page to build, not one to build anew, and a highlight belongs to the object
/// it was found in.
public struct NavigationStackSynchronizationRequest: Hashable, Sendable {
    /// The step the latest explicit opening put on top, `nil` when no route opened one.
    public private(set) var openedStep: RuntimeNavigationStackStep?

    /// The place to reveal in the page of `openedStep`.
    public private(set) var highlightRequest: ContentHighlightRequest?

    /// What `selectionRoute` asks of the top page, `topStep` being the step on top of the history
    /// once the route has been applied; nothing for `nil`, the first lining up.
    @MainActor
    public init(after selectionRoute: SelectionRoute?, showing topStep: RuntimeNavigationStackStep?) {
        guard let selectionRoute, selectionRoute.rebuildsTopPage else {
            openedStep = nil
            highlightRequest = nil
            return
        }
        openedStep = topStep
        highlightRequest = switch selectionRoute {
        case .open(_, _, let highlightRequest?, _), .selectAtRoot(_, let highlightRequest?): highlightRequest
        default: nil
        }
    }

    /// This request followed by `laterRequest`, lined up together: the later opening replaces this
    /// one, highlight and all, and a later route that opened nothing keeps it.
    public func merging(_ laterRequest: NavigationStackSynchronizationRequest) -> NavigationStackSynchronizationRequest {
        laterRequest.openedStep == nil ? self : laterRequest
    }

    /// Whether the page showing `topStep`, the step on top of the history when the stack is lined
    /// up, is built anew even when it is on the stack already.
    public func rebuildsTopPage(showing topStep: RuntimeNavigationStackStep?) -> Bool {
        openedStep != nil && openedStep == topStep
    }

    /// The place to reveal in the page showing `topStep`, the step on top of the history when the
    /// stack is lined up.
    public func highlightRequest(forTopPageShowing topStep: RuntimeNavigationStackStep?) -> ContentHighlightRequest? {
        rebuildsTopPage(showing: topStep) ? highlightRequest : nil
    }
}
