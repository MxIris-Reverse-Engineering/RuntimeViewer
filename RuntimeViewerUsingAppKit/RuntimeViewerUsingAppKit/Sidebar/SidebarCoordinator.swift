import AppKit
import RuntimeViewerCore
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication

typealias SidebarTransition = Transition<Void, SidebarNavigationController>

final class SidebarCoordinator: ViewCoordinator<SidebarRoute, SidebarTransition> {
    let documentState: DocumentState

    private var rootCoordinator: SidebarRootCoordinator?

    private var runtimeObjectCoordinator: SidebarRuntimeObjectCoordinator?

    init(documentState: DocumentState) {
        self.documentState = documentState
        super.init(rootViewController: .init(nibName: nil, bundle: nil), initialRoute: nil)
    }

    override func prepareTransition(for route: SidebarRoute) -> SidebarTransition {
        switch route {
        case .root:
            rootCoordinator?.removeFromParent()
            let rootCoordinator = SidebarRootCoordinator(documentState: documentState)
            self.rootCoordinator = rootCoordinator
            return .set([rootCoordinator], animated: false)
        case .clickedNode(let imageNode):
            runtimeObjectCoordinator?.removeFromParent()
            let runtimeObjectCoordinator = SidebarRuntimeObjectCoordinator(
                documentState: documentState,
                imageNode: imageNode
            )
            self.runtimeObjectCoordinator = runtimeObjectCoordinator
            // Open Quickly and the start page can switch the image while another image's page is
            // on screen: the new page takes its place, so Back leads to the image list.
            return .pushAboveRoot(runtimeObjectCoordinator, animated: true)
        case .back:
            runtimeObjectCoordinator?.removeFromParent()
            runtimeObjectCoordinator = nil
            return .pop(animated: true)
        case .revealSelectedRuntimeObject:
            // Only the page of the image on screen can hold the object's row;
            // the command is disabled whenever the object belongs to another
            // image, which also means a page is always open here.
            guard let runtimeObjectCoordinator else { return .none() }
            return .route(on: runtimeObjectCoordinator, to: .revealSelectedRuntimeObject)
        case .showFind:
            // Whichever level is on screen carries a Find tab; both bind the
            // same session, so the search survives a push or a pop.
            if let runtimeObjectCoordinator {
                return .route(on: runtimeObjectCoordinator, to: .find)
            }
            guard let rootCoordinator else { return .none() }
            return .route(on: rootCoordinator, to: .find)
        case .showFindResults:
            if let runtimeObjectCoordinator {
                return .route(on: runtimeObjectCoordinator, to: .findResults)
            }
            guard let rootCoordinator else { return .none() }
            return .route(on: rootCoordinator, to: .findResults)
        case .showReports:
            // Both levels carry a Report navigator tab, bound to the same
            // coordinators, so either shows the same reports.
            if let runtimeObjectCoordinator {
                return .route(on: runtimeObjectCoordinator, to: .reports)
            }
            guard let rootCoordinator else { return .none() }
            return .route(on: rootCoordinator, to: .reports)
        case .selectedObject, .selectedNode:
            // iOS-only cases; on macOS the runtime-object list scrolls to
            // and highlights the root selection by observing
            // `documentState.$selectedRuntimeObject` directly, and image
            // switches flow through `SelectionRoute.switchImage`.
            return .none()
        }
    }
}
