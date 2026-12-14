import Foundation
import RuntimeViewerCore

/// Where a Find result, or a reference in the Inspector, opens: where a `SelectionRoute.Destination`
/// says — the focused tab, a new tab, the next editor pane — or as the only step of the focused tab's
/// history, which a click does in a split view collapsed to one column (proposal
/// `ios-sidebar-navigators`), so that Back leads to the results as it leads to a sidebar list.
enum FindResultPlacement: Hashable {
    case destination(SelectionRoute.Destination)
    case focusedTabRoot

    /// The route that opens `object` here, revealing `highlight` once it is on screen.
    func route(opening object: RuntimeObject, highlighting highlight: ContentHighlightRequest?) -> SelectionRoute {
        switch self {
        case .destination(let destination):
            .open(object, in: destination, highlighting: highlight)
        case .focusedTabRoot:
            .selectAtRoot(object, highlighting: highlight)
        }
    }
}
