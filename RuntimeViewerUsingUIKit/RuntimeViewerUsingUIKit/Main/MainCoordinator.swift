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

    lazy var contentCoordinator = ContentCoordinator(documentState: documentState)

    private var selectionRouteDisposable: Disposable?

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
            return .multiple(.set(sidebarCoordinator, for: .primary), .set(contentCoordinator, for: .secondary))
        default:
            return .none()
        }
    }

    /// Hands every route the document applies to the column it changes, as the Mac's
    /// `MainCoordinator.fanOut` does: the image to the sidebar, everything else to the content
    /// stack, brought forward on a collapsed iPhone when it shows something new.
    private func followSelectionRoutes() {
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
                // History moves (`.backward`) come only from a content page leaving its stack,
                // which the screen has done already.
                if contentCoordinator.show(selectionRoute) {
                    rootViewController.show(.secondary)
                }
            }
        }
    }

    deinit {
        selectionRouteDisposable?.dispose()
    }
}

extension MainCoordinator: UISplitViewControllerDelegate {
    func splitViewController(_ svc: UISplitViewController, topColumnForCollapsingToProposedTopColumn proposedTopColumn: UISplitViewController.Column) -> UISplitViewController.Column {
        return .primary
    }

    func splitViewControllerDidCollapse(_ svc: UISplitViewController) {}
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
