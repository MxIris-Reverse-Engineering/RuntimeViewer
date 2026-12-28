import AppKit
import RuntimeViewerCore
import RuntimeViewerInjection
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication
import RuntimeViewerMCPBridge
import LateResponders

typealias MainTransition = Transition<MainWindowController>

final class MainCoordinator: SceneCoordinator<MainRoute, MainTransition>, LateResponderRegistering {

    let documentState: DocumentState

    private lazy var sidebarCoordinator = SidebarCoordinator(documentState: documentState)

    private lazy var editorAreaCoordinator = EditorAreaCoordinator(documentState: documentState)

    private lazy var inspectorCoordinator = InspectorCoordinator(documentState: documentState)

    private lazy var viewModel = MainViewModel(documentState: documentState, router: self)

    /// File › Open Quickly…'s bar, bound once: it follows the document's engine by itself.
    private lazy var openQuicklyViewModel = OpenQuicklyViewModel(documentState: documentState, router: self)

    private var isOpenQuicklyBound = false

    private(set) lazy var lateResponderRegistry = LateResponderRegistry()

    /// Subscription to `documentState.routeSignal`. Renewed on every
    /// engine switch (`.main` case) because the fan-out captures the
    /// currently-installed sub-coordinators by reference; tearing down the
    /// old subscription before the silent state reset prevents stale
    /// `.placeholder` / `.back` transitions from being queued on
    /// soon-to-be-discarded coordinators.
    private var routeDisposeBag = DisposeBag()

    /// The document's naming word cloud windows, one per image; each leaves
    /// when its window closes, and all of them close with the document's window.
    private var namingWordCloudCoordinators: [String: NamingWordCloudCoordinator] = [:]

    /// The Load Frameworks sheet while it is up: a refusal while it shows — a retry from it that
    /// fails again — updates it instead of stacking another.
    private weak var frameworkLoadSheetViewController: NSViewController?

    @Dependency(\.frameworkInstanceController) private var frameworkInstanceController

    private var mainWindowCloseObservation: NSObjectProtocol?

    init(documentState: DocumentState) {
        self.documentState = documentState
        super.init(windowController: .init(documentState: documentState), initialRoute: .main(documentState.runtimeEngine))
        mainWindowCloseObservation = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: rootWindowController.window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.closeNamingWordClouds()
            }
        }
    }

    override func prepareTransition(for route: MainRoute) -> MainTransition {
        switch route {
        case .main(let runtimeEngine):
            // Drop the previous subscription FIRST so the upcoming
            // `.switchEngine` reset emits with no listener, leaving the
            // dying sub-coordinators untouched.
            routeDisposeBag = DisposeBag()
            documentState.selectionRouter.trigger(.switchEngine(runtimeEngine))

            sidebarCoordinator.removeFromParent()
            editorAreaCoordinator.removeFromParent()
            inspectorCoordinator.removeFromParent()
            sidebarCoordinator = SidebarCoordinator(documentState: documentState)
            editorAreaCoordinator = EditorAreaCoordinator(documentState: documentState)
            inspectorCoordinator = InspectorCoordinator(documentState: documentState)
            inspectorCoordinator.delegate = self
            rootWindowController.setupBindings(for: viewModel)
            if !isOpenQuicklyBound {
                rootWindowController.setupBindings(forOpenQuickly: openQuicklyViewModel)
                isOpenQuicklyBound = true
            }

            // Subscribe with the fresh sub-coordinators in place.
            documentState.routeSignal
                .emit(with: self) { $0.fanOut($1) }
                .disposed(by: routeDisposeBag)
            documentState.findSession.showResultsRequested
                .emit(with: self) { coordinator, _ in coordinator.trigger(.showFindResults) }
                .disposed(by: routeDisposeBag)
            // The engine came back while the document had something open: start over on it
            // the way choosing it again does, so the reset reaches no pane about to be replaced.
            documentState.startOverRequested
                .emit(with: self) { coordinator, runtimeEngine in coordinator.trigger(.main(runtimeEngine)) }
                .disposed(by: routeDisposeBag)
            // An image list's context menu asks through the document: the sidebar's
            // coordinators do not reach this one.
            documentState.namingWordCloudRequested
                .emit(with: self) { coordinator, imagePath in coordinator.trigger(.namingWordCloud(imagePath: imagePath)) }
                .disposed(by: routeDisposeBag)

            return .multiple(
                .show(rootWindowController.splitViewController),
                .perform(
                    .set(sidebar: sidebarCoordinator, content: editorAreaCoordinator, inspector: inspectorCoordinator),
                    on: rootWindowController.splitViewController
                ),
                .route(.root, on: sidebarCoordinator),
                .route(.placeholder, on: inspectorCoordinator),
            )
        case .imageGenerationOptions(let imagePath):
            guard let anchor = popoverAnchor(of: rootWindowController.toolbarController.generationOptionsItem) else { return .none() }
            let viewController = ImageGenerationOptionsViewController()
            // A popover taller than the room below its button is moved off the button: it stops
            // short of the screen's bottom edge, leaving room for its arrow, and scrolls its options
            // instead.
            if let window = anchor.view.window, let screen = window.screen {
                let anchorFrameOnScreen = window.convertToScreen(anchor.view.convert(anchor.rect, to: nil))
                viewController.maximumContentHeight = max(240, anchorFrameOnScreen.minY - screen.visibleFrame.minY - 40)
            }
            let viewModel = ImageGenerationOptionsViewModel(imagePath: imagePath, documentState: documentState, router: self)
            viewController.loadViewIfNeeded()
            viewController.setupBindings(for: viewModel)
            return .popover(viewController, relativeTo: anchor.rect, of: anchor.view, preferredEdge: anchor.preferredEdge, behavior: .transient)
        case .closePopover:
            return .closePopover()
        case .mcpStatus:
            guard let anchor = popoverAnchor(of: rootWindowController.toolbarController.mcpStatusItem) else { return .none() }
            let viewController = MCPStatusPopoverViewController()
            let viewModel = MCPStatusPopoverViewModel(documentState: documentState, router: self)
            viewController.setupBindings(for: viewModel)
            return .popover(viewController, relativeTo: anchor.rect, of: anchor.view, preferredEdge: anchor.preferredEdge, behavior: .transient)
        case .attachToProcess:
            // Which machine's processes the sheet offers follows the selected engine. The
            // host case is the one that already worked and keeps enumerating locally; a
            // device lists its own processes, and must not be shown this Mac's.
            let runtimeEngine = documentState.runtimeEngine
            let target: AttachToProcessViewController.Target = runtimeEngine.injectionTargetsRunOnThisMachine
                ? .hostProcesses
                : .remoteProcesses(RemoteProcessItemSource(runtimeEngine: runtimeEngine))
            let viewController = AttachToProcessViewController(target: target)
            // The same engine reaches both halves, so the list the user sees and the
            // machine the injection goes to cannot drift apart.
            let viewModel = AttachToProcessViewModel(
                attachmentEngine: runtimeEngine,
                documentState: documentState,
                router: self
            )
            viewController.setupBindings(for: viewModel)
            viewController.preferredContentSize = .init(width: 800, height: 600)
            return .presentOnRoot(viewController, mode: .sheet)
        case .dismiss:
            return .dismiss()
        case .exportInterfaces:
            guard let exportingCoordinator = ExportingCoordinator(documentState: documentState) else { return .none() }
            addChild(exportingCoordinator)
            return .beginSheet(exportingCoordinator)
        case .exportMultipleImages:
            let batchExportingCoordinator = BatchExportingCoordinator(documentState: documentState)
            addChild(batchExportingCoordinator)
            return .beginSheet(batchExportingCoordinator)
        case .beginSpecializationSheet(let object):
            let specializationCoordinator = SpecializationCoordinator(
                documentState: documentState,
                runtimeObject: object
            )
            specializationCoordinator.delegate = self
            addChild(specializationCoordinator)
            return .beginSheet(specializationCoordinator)
        case .revealInSidebarNavigator:
            // Split view item 0 is the sidebar. `.multiple` runs the reveal
            // once the expansion has finished, and `.trigger` prepares the
            // sidebar's transition only then, against the sidebar on screen.
            return .multiple(
                .perform(.expandItem(at: 0), on: rootWindowController.splitViewController),
                .trigger(.revealSelectedRuntimeObject, on: sidebarCoordinator)
            )
        case .find:
            return .multiple(
                .perform(.expandItem(at: 0), on: rootWindowController.splitViewController),
                .trigger(.showFind, on: sidebarCoordinator)
            )
        case .showFindResults:
            return .multiple(
                .perform(.expandItem(at: 0), on: rootWindowController.splitViewController),
                .trigger(.showFindResults, on: sidebarCoordinator)
            )
        case .reports:
            return .multiple(
                .perform(.expandItem(at: 0), on: rootWindowController.splitViewController),
                .trigger(.showReports, on: sidebarCoordinator)
            )
        case .resetEditorSizes:
            editorAreaCoordinator.resetEditorSizes()
            return .none()
        case .namingWordCloud(let imagePath):
            showNamingWordCloud(forImageAt: imagePath)
            return .none()
        case .openIsolatedFrameworks(let frameworkURLs):
            frameworkInstanceController.openWindow(loadingFrameworksAt: frameworkURLs)
            return .none()
        case .frameworkLoadFailure:
            guard frameworkLoadSheetViewController == nil else { return .none() }
            let viewController = FrameworkLoadViewController<MainRoute>()
            let viewModel = FrameworkLoadViewModel<MainRoute>(documentState: documentState, router: self, dismissRoute: .dismiss)
            viewController.setupBindings(for: viewModel)
            viewController.preferredContentSize = .init(width: 720, height: 560)
            frameworkLoadSheetViewController = viewController
            return .presentOnRoot(viewController, mode: .sheet)
        }
    }

    // MARK: - Naming word clouds

    /// The image's word cloud window, brought forward when it is open already.
    private func showNamingWordCloud(forImageAt imagePath: String) {
        if let coordinator = namingWordCloudCoordinators[imagePath] {
            coordinator.showWindow()
            return
        }
        let coordinator = NamingWordCloudCoordinator(imagePath: imagePath, documentState: documentState)
        coordinator.windowClosingHandler = { [weak self] in
            guard let self else { return }
            namingWordCloudCoordinators[imagePath] = nil
        }
        namingWordCloudCoordinators[imagePath] = coordinator
        coordinator.showWindow()
    }

    private func closeNamingWordClouds() {
        // Each window's closing removes its coordinator from the dictionary.
        Array(namingWordCloudCoordinators.values).forEach { $0.closeWindow() }
    }

    /// Where a popover about a toolbar button points from.
    private struct ToolbarPopoverAnchor {
        let view: NSView
        let rect: NSRect
        let preferredEdge: NSRectEdge
    }

    /// How far in from the editor area's trailing edge a popover points while its button is in the
    /// toolbar's overflow menu: about where the overflow button is.
    private static let overflowPopoverTrailingInset: CGFloat = 44

    /// Where a popover about `toolbarItem` points from, looked up here so that neither the route nor
    /// the view model carries a view: below the item's button while the button is on the toolbar. The
    /// title keeps its text whole and moves the buttons into the overflow menu when the toolbar is
    /// short of room, and there the button is in no window and cannot anchor anything; the popover then
    /// points from the toolbar's bottom edge near the trailing end of the editor area, below the
    /// overflow button the item was chosen from. `nil` only while the window has no content view.
    private func popoverAnchor(of toolbarItem: MainToolbarController.IconButtonToolbarItem) -> ToolbarPopoverAnchor? {
        let button = toolbarItem.button
        if button.window != nil {
            return ToolbarPopoverAnchor(view: button, rect: button.bounds, preferredEdge: .maxY)
        }
        let window = rootWindowController.contentWindow
        guard let contentView = window.contentView else { return nil }
        let contentLayoutRect = contentView.convert(window.contentLayoutRect, from: nil)
        let editorAreaMaxX = rootWindowController.splitViewController.splitViewItems[safe: 1].map { editorAreaItem in
            let editorAreaView = editorAreaItem.viewController.view
            return contentView.convert(editorAreaView.bounds, from: editorAreaView).maxX
        } ?? contentLayoutRect.maxX
        // A one-point rect just inside the content layout rect, under the toolbar, opening away from it.
        let toolbarBottomY = contentView.isFlipped ? contentLayoutRect.minY : contentLayoutRect.maxY - 1
        let rect = NSRect(x: editorAreaMaxX - Self.overflowPopoverTrailingInset, y: toolbarBottomY, width: 1, height: 1)
        return ToolbarPopoverAnchor(view: contentView, rect: rect, preferredEdge: contentView.isFlipped ? .maxY : .minY)
    }

    override func completeTransition(for route: MainRoute) {
        switch route {
        case .main:
            rootWindowController.splitViewController.setupSplitViewItems()
        default:
            break
        }
    }

    override var nextResponder: NSResponder? {
        set {
            lateResponderRegistry.lastResponder.nextResponder = newValue
        }
        get {
            lateResponderRegistry.initialResponder
        }
    }

    // MARK: - Route fan-out
    //
    // Receives each `SelectionRoute` after `DocumentState` has applied its
    // state mutation, and translates it into typed routes on the three
    // sub-coordinators. This is the only place that knows how a route
    // affects each pane.

    private func fanOut(_ route: SelectionRoute) {
        switch route {
        case .switchEngine:
            // `.switchEngine` is exclusively triggered from the `.main`
            // route handler above, which tears down the subscription
            // before triggering. Reaching this branch means a contract
            // violation — log once, take no action (the handler is the
            // only path that can correctly rebuild the sub-coordinators).
            // An engine coming back asks for `.main` through
            // `DocumentState.startOverRequested` rather than issuing it.
            assertionFailure(".switchEngine fired with an active route subscriber; engine switches must go through MainRoute.main")
        case .switchImage(let node):
            // Only the sidebar moves: what the editor area shows stays, and so
            // does the Inspector, which follows it.
            if let node {
                sidebarCoordinator.trigger(.clickedNode(node))
            } else {
                sidebarCoordinator.trigger(.back)
            }
        case .open, .openImage, .selectAtRoot, .backward, .forward, .jump, .newTab, .switchTab, .closeTab, .moveTab,
             .newEditorPane, .closeEditorPane, .closeOtherEditorPanes, .focusEditorPane, .changeEditorOrientation:
            // The editor area works out which panes the route touched; the
            // Inspector follows the focused pane, re-entering for
            // `selectedRuntimeObject` — which costs nothing when the object on
            // screen did not change. Sidebar visual sync is handled inside
            // `SidebarRuntimeObjectListViewModel` by observing
            // `documentState.$selectedRuntimeObject` directly.
            editorAreaCoordinator.trigger(.apply(route))
            if documentState.selectedRuntimeObject != nil {
                inspectorCoordinator.trigger(.back)
            } else {
                inspectorCoordinator.trigger(.placeholder)
            }
        }
    }
}

// MARK: - Cross-scope sheet requests
//
// These two delegates exist because both events open a sheet that is owned
// by `MainCoordinator` (not by the originating sub-coordinator) — that's a
// scope crossing the selection route vocabulary intentionally does not
// model. All cross-pane navigation flows through `documentState.selectionRouter`.

extension MainCoordinator: InspectorCoordinator.Delegate {
    func inspectorCoordinator(
        _: InspectorCoordinator,
        requestSpecializationSheetFor object: RuntimeObject
    ) {
        trigger(.beginSpecializationSheet(object))
    }
}

extension MainCoordinator: SpecializationCoordinator.Delegate {
    func specializationCoordinator(
        _: SpecializationCoordinator,
        didProduce specialized: RuntimeObject
    ) {
        documentState.selectionRouter.trigger(.selectAtRoot(specialized))
    }
}
