import Foundation
import FoundationToolbox
import RuntimeViewerCore
import RuntimeViewerArchitectures

@AssociatedValue(.public)
@CaseCheckable(.public)
public enum ContentRoute: Routable {
    case placeholder
    case root(RuntimeObject)
    /// `root`, with where in the interface to scroll and flash once it is first on screen: a
    /// Find navigator hit opened in a new tab.
    case rootHighlighting(RuntimeObject, ContentHighlightRequest)
    case next(RuntimeObject)
    /// `next`, with the same: a Find navigator hit.
    case nextHighlighting(RuntimeObject, ContentHighlightRequest)
    /// An image chosen in the pane's jump bar, by its image tree path, before any of its objects:
    /// indexed first when it is not (proposal `editor-jump-bar`).
    case image(String)
    case back
}

extension ContentRoute {
    /// How the focused editor pane shows what `selectionRoute` opens there, for the routes that say
    /// more than "show the active tab": an object opened in a new tab is the tab's first step, one
    /// opened anywhere else is pushed onto the tab's history, an image is the image page, and
    /// `selectAtRoot` makes the object the history's only step. `nil` for every other route.
    ///
    /// Both front ends map routes with this: the Mac's editor area for the focused pane, the iOS
    /// family's window for its one content stack.
    public init?(_ selectionRoute: SelectionRoute) {
        switch selectionRoute {
        case .open(let object, .newTab, nil, _):
            self = .root(object)
        case .open(let object, .newTab, let highlightRequest?, _):
            self = .rootHighlighting(object, highlightRequest)
        case .open(let object, _, nil, _):
            self = .next(object)
        case .open(let object, _, let highlightRequest?, _):
            self = .nextHighlighting(object, highlightRequest)
        case .openImage(let imagePath, _):
            self = .image(imagePath)
        case .selectAtRoot(let object):
            self = .root(object)
        default:
            return nil
        }
    }
}
