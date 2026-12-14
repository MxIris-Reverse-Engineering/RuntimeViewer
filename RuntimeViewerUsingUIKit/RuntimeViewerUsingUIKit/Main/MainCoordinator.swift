#if canImport(UIKit)

import UIKit
import Dependencies
import RuntimeViewerCore
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication

typealias MainTransition = Transition<MainSplitViewController>

/// Whoever holds a window opened for a file, and closes it.
protocol MainCoordinatorDelegate: AnyObject {
    /// The window's close button was pressed.
    func mainCoordinatorDidRequestClose(_ mainCoordinator: MainCoordinator)
}

/// A window's split view, and where its document's navigation goes: like the Mac's `MainCoordinator`,
/// it follows the document's `SelectionRoute`s and hands each to the column it changes. The routes
/// it performs itself are RuntimeViewerAppCore's `MainRoute`, which the Mac's window shares; the
/// ones this window has no counterpart of yet do nothing.
class MainCoordinator: BaseCoordinator<MainRoute, MainTransition> {
    let documentState: DocumentState

    /// Whether the window was opened for a file: its sidebar has a close
    /// button.
    let isFileWindow: Bool

    weak var delegate: MainCoordinatorDelegate?

    @Dependency(\.fileController) private var fileController

    @Dependency(\.appRouter) private var appRouter

    lazy var sidebarCoordinator = SidebarCoordinator(documentState: documentState, showsCloseButton: isFileWindow, delegate: self)

    lazy var editorAreaCoordinator = EditorAreaCoordinator(documentState: documentState)

    private var selectionRouteDisposable: Disposable?

    private var findResultsDisposable: Disposable?

    init(documentState: DocumentState, isFileWindow: Bool = false) {
        self.documentState = documentState
        self.isFileWindow = isFileWindow
        super.init(rootViewController: .init(style: .doubleColumn), initialRoute: nil)
        rootViewController.delegate = self
    }

    override func prepareTransition(for route: MainRoute) -> MainTransition {
        switch route {
        // The window's engine: the one its document session opened on. The window does not move
        // to another engine yet, so unlike the Mac's this neither switches nor starts over.
        case .main:
            let viewModel = MainViewModel(documentState: documentState, router: self)
            rootViewController.setupBindings(for: viewModel)
            followSelectionRoutes()
            // The content column starts out showing the active tab: a window that connects again
            // finds its document's history as it left it.
            editorAreaCoordinator.trigger(.sync)
            return .multiple(.set(sidebarCoordinator, for: .primary), .set(editorAreaCoordinator, for: .secondary))
        default:
            return .none()
        }
    }

    /// Hands every route the document applies to the column it changes, as the Mac's
    /// `MainCoordinator.fanOut` does: the image to the sidebar, everything else to the editor area,
    /// whose content column is brought forward on a collapsed iPhone when the route opens something
    /// or changes the tab on screen (`SelectionRoute.bringsContentForward`).
    private func followSelectionRoutes() {
        findResultsDisposable?.dispose()
        // A cross-reference command ran from outside the Find navigator — Find Type References in a
        // menu: the sidebar comes forward on its Find page, the focus left where it is. In one column
        // that is Back to the lists, which leaves the history as it is.
        findResultsDisposable = documentState.findSession.showResultsRequested.emitOnNext { [weak self] in
            guard let self else { return }
            rootViewController.show(.primary)
            sidebarCoordinator.trigger(.showFindResults)
        }
        selectionRouteDisposable?.dispose()
        selectionRouteDisposable = documentState.routeSignal.emitOnNext { [weak self] selectionRoute in
            guard let self else { return }
            switch selectionRoute {
            case .switchImage(let imageNode?):
                sidebarCoordinator.trigger(.clickedNode(imageNode))
            case .switchImage(nil):
                sidebarCoordinator.trigger(.back)
            case .switchEngine:
                break
            default:
                // The editor area lines the content column's stack up with the active tab, which
                // costs nothing when a page leaving the stack sent the route: the stack is there
                // already.
                editorAreaCoordinator.trigger(.apply(selectionRoute))
                if selectionRoute.bringsContentForward {
                    rootViewController.show(.secondary)
                }
            }
        }
    }

    deinit {
        findResultsDisposable?.dispose()
        selectionRouteDisposable?.dispose()
    }
}

extension MainCoordinator: UISplitViewControllerDelegate {
    func splitViewController(_ svc: UISplitViewController, topColumnForCollapsingToProposedTopColumn proposedTopColumn: UISplitViewController.Column) -> UISplitViewController.Column {
        return .primary
    }

    func splitViewControllerDidCollapse(_ svc: UISplitViewController) {}

    /// The content column gets its pages back. Back to the lists in a collapsed split view pops the
    /// content pages off the shared stack while the history stays, so a window widened after that
    /// can show an empty content column; lining the column up with the active tab again puts the
    /// pages there, and changes nothing when they are there already.
    func splitViewControllerDidExpand(_ svc: UISplitViewController) {
        editorAreaCoordinator.trigger(.sync)
    }
}

extension MainCoordinator: SidebarCoordinatorDelegate {
    func sidebarCoordinatorDidRequestSettings(_ sidebarCoordinator: SidebarCoordinator) {
        appRouter.trigger(.settings)
    }

    func sidebarCoordinatorDidRequestFileChoice(_ sidebarCoordinator: SidebarCoordinator) {
        fileController.chooseFile(presentingFrom: rootViewController)
    }

    func sidebarCoordinatorDidRequestPathEntry(_ sidebarCoordinator: SidebarCoordinator) {
        fileController.enterPath(presentingFrom: rootViewController)
    }

    func sidebarCoordinatorDidRequestClose(_ sidebarCoordinator: SidebarCoordinator) {
        delegate?.mainCoordinatorDidRequestClose(self)
    }
}

@MainActor
extension Transition where RootViewController: UISplitViewController {
    @available(iOS 14, tvOS 14, *)
    public static func show(column: UISplitViewController.Column) -> Transition {
        Transition {
            SplitShowColumn(column)
        }
    }
}

@MainActor
@available(iOS 14, tvOS 14, *)
public struct SplitShowColumn<RootViewController> {
    // MARK: Stored Properties

    private let column: UISplitViewController.Column

    // MARK: Initialization

    public init(_ column: UISplitViewController.Column) {
        self.column = column
    }
}

@available(iOS 14, tvOS 14, *)
extension SplitShowColumn: TransitionComponent where RootViewController: UISplitViewController {
    public func build() -> Transition<RootViewController> {
        return Transition(presentables: [], animationInUse: nil) { rootViewController, _, completion in
            rootViewController.show(column)
            completion?()
        }
    }
}

#endif
