import Foundation
import FoundationToolbox
import RuntimeViewerCore
import RuntimeViewerCommunication
import RuntimeViewerArchitectures
import MemberwiseInit

@Loggable(.private)
public class SidebarRootViewModel: ViewModel<SidebarRootRoute> {
    private let nodesSource: Observable<[RuntimeImageNode]>

    /// Where Show in Finder sends an image's file.
    @Dependency(\.finderClient)
    private var finderClient

    private var nodesIndexed: Signal<Void> = .empty()

    var isFilterEmptyNodes: Bool { true }

    @RxObserved
    public private(set) var nodes: [SidebarRootCellViewModel] = []

    @RxObserved
    public private(set) var filteredNodes: [SidebarRootCellViewModel] = []

    @RxObserved
    public private(set) var allNodes: [String: SidebarRootCellViewModel] = [:]

    @RxObserved
    public private(set) var isFiltering: Bool = false

    /// In-flight root filter pass. Cancelled and superseded by every new
    /// (coalesced) query so a slow older match can never overwrite a
    /// newer query's results.
    private var currentRootFilterTask: Task<Void, Never>?

    /// Generation guard for `currentRootFilterTask` — also bumped when
    /// `$nodes` is rebuilt, so verdicts computed against a discarded cell
    /// tree are never applied.
    ///
    /// `package` rather than `private` so `SidebarRootFilterInvalidationTests`
    /// can pin that the rebuild bumps it *synchronously*; deferring the bump
    /// is exactly the defect the guard exists to prevent.
    package private(set) var currentRootFilterGeneration: Int = 0

    public init(documentState: DocumentState, router: any Router<SidebarRootRoute>, nodesSource: Observable<[RuntimeImageNode]>) {
        self.nodesSource = nodesSource

        super.init(documentState: documentState, router: router)

        nodesSource
            .observe(on: MainScheduler.instance)
            .map { $0.map { SidebarRootCellViewModel(node: $0) } }
            .bind(to: $nodes)
            .disposed(by: rx.disposeBag)

        let indexedNodes = $nodes
            .filter { [weak self] in
                guard let self else { return false }
                return isFilterEmptyNodes ? !$0.isEmpty : true
            }
            .observe(on: ConcurrentDispatchQueueScheduler(qos: .userInteractive))
            // `map` (not `flatMapLatest`) — a sync body fed to RxConcurrency's
            // `flatMapLatest(_:async)` overload is silently wrapped in
            // `Observable.async { Task { ... } }`, and `Task` inherits the
            // surrounding `@MainActor` isolation from `ViewModel`. That hop
            // overrides `.observe(on: ConcurrentDispatchQueueScheduler(...))`
            // and lands the iterator (which lazy-builds every cell view model
            // and its NSAttributedString) on the main thread — visible at
            // ~386ms in time profiles. `map` keeps the work on the background
            // scheduler we asked for.
            .map { nodes -> [String: SidebarRootCellViewModel] in
                #log(.info, "\(Self.self, privacy: .public) Indexing sidebar nodes...")
                var allNodes: [String: SidebarRootCellViewModel] = [:]
                for rootNode in nodes {
                    allNodes[rootNode.node.name] = rootNode
                    let rootNodeSequence = AnySequence<SidebarRootCellViewModel> {
                        SidebarRootCellViewModel.Iterator(node: rootNode)
                    }
                    for node in rootNodeSequence {
                        allNodes[node.node.absolutePath] = node
                    }
                }
                return allNodes
            }
            .observe(on: MainScheduler.instance)
            .asSignal(onErrorJustReturn: [:])

        indexedNodes.emit(to: $allNodes).disposed(by: rx.disposeBag)

        self.nodesIndexed = indexedNodes.trackActivity(_commonLoading).asSignal().mapToVoid()
        
        
        // `$nodes` is fed by the `observe(on: MainScheduler.instance)`
        // chain above and replayed on this main-actor `init`, so every
        // delivery is already on the main actor.
        $nodes
            .asObservable()
            .subscribeOnNext { [weak self] rebuiltNodes in
                MainActor.assumeIsolated {
                    self?.installRebuiltNodes(rebuiltNodes)
                }
            }
            .disposed(by: rx.disposeBag)
    }

    /// Installs a rebuilt image tree: drops the visual filter (matching the
    /// legacy behavior of clearing it on an image-list rebuild) and
    /// invalidates any in-flight filter pass, whose verdicts belong to
    /// cells that are no longer on screen.
    ///
    /// Both halves must land in the same main-actor turn, which is why this
    /// is one synchronous step rather than a `bind(to: $filteredNodes)`
    /// alongside a `subscribeOnNextMainActor` invalidation. The latter
    /// expands to `Task { @MainActor in … }`, so the cancellation and the
    /// generation bump were merely *enqueued* while the list swap ran
    /// synchronously — and a verdict continuation resuming in that window
    /// passed both guards (`Task.isCancelled` still false, the generation
    /// still its captured value) and republished the discarded cell tree
    /// over the fresh one. Nothing reschedules a filter afterwards, so the
    /// stale rows stayed on screen until the user typed again.
    @MainActor
    private func installRebuiltNodes(_ rebuiltNodes: [SidebarRootCellViewModel]) {
        currentRootFilterTask?.cancel()
        currentRootFilterTask = nil
        currentRootFilterGeneration &+= 1
        // Before the `filteredNodes` assignment, never after.
        // `didEndFiltering` fires off this flag and takes the outline out of
        // `.filtering`, while `didChangeFiltering` fires off `filteredNodes`
        // but only while the flag is still set. Clearing first therefore
        // skips the `expandItem(nil, expandChildren: true)` that a
        // `.filtering` `reloadData()` runs over the whole image tree;
        // clearing second runs it, against a tree the filter no longer
        // applies to. Leaving it set at all wedges the sidebar: nothing else
        // lowers it, so every later rebuild re-expands the tree and
        // `scheduleExpansionPersist`'s `filteringState == .idle` guard keeps
        // expansion autosave off for the rest of the session.
        if isFiltering {
            isFiltering = false
        }
        filteredNodes = rebuiltNodes
    }

    /// Root filter pass: snapshot the cell tree on the main actor,
    /// compute verdicts (matching every name along each image's path) on the
    /// global executor, then apply on the main actor iff still current.
    /// The legacy path ran the whole cascade synchronously on the main
    /// thread per (never actually delayed) keystroke.
    @MainActor
    private func scheduleRootRefilter(filter: NavigatorTextFilter) {
        currentRootFilterTask?.cancel()
        currentRootFilterGeneration &+= 1
        let generation = currentRootFilterGeneration
        let matcher = filter.makeMatcher()

        if matcher.isEmpty {
            currentRootFilterTask = nil
            if isFiltering {
                isFiltering = false
            }
            SidebarRootFilterPipeline.resetToUnfiltered(nodes)
            filteredNodes = nodes
            return
        }

        if !isFiltering {
            isFiltering = true
        }

        let cells = nodes
        let snapshotForest = SidebarRootFilterPipeline.snapshot(of: cells)
        currentRootFilterTask = Task { @MainActor [weak self] in
            let forestVerdict = await Self.computeVerdictsOffMain(for: snapshotForest, matcher: matcher)
            guard !Task.isCancelled, let self else { return }
            guard self.currentRootFilterGeneration == generation else { return }
            guard let filteredCells = SidebarRootFilterPipeline.apply(forestVerdict, to: cells) else { return }
            self.filteredNodes = filteredCells
            self.currentRootFilterTask = nil
        }
    }

    /// Hop for the verdict computation: `nonisolated async` runs on the
    /// global concurrent executor, keeping the recursive name matching off
    /// the main thread.
    private nonisolated static func computeVerdictsOffMain(
        for forest: [SidebarRootFilterPipeline.SnapshotNode],
        matcher: NavigatorTextFilter.Matcher
    ) async -> SidebarRootFilterPipeline.ForestVerdict {
        SidebarRootFilterPipeline.verdicts(for: forest, matcher: matcher)
    }

    @MemberwiseInit(.public)
    public struct Input {
        public let clickedNode: Signal<SidebarRootCellViewModel>
        public let selectedNode: Signal<SidebarRootCellViewModel>
        /// The filter field's content. A platform without tokens passes its
        /// search text as `NavigatorTextFilter(typedText:)`.
        public let filter: Signal<NavigatorTextFilter>
        /// A command chosen in an image's context menu (`imageActions(for:)`,
        /// or `imageActionsInIOSFamilyWindow(for:)` in the iOS family).
        @Init(default: Signal<(action: RuntimeImageAction, node: RuntimeImageNode)>.empty())
        public let imageActionRequested: Signal<(action: RuntimeImageAction, node: RuntimeImageNode)>
    }

    /// The commands an image's context menu offers, in menu order. A folder
    /// row — a path segment, not an image — offers only Copy Path and Copy
    /// Full Path, each where it has something to copy: a root has no path the
    /// list shows, and a root that only groups its children has no full path.
    /// Show in Finder only where the image is a file on this Mac's disk: the
    /// engine runs on this Mac, and the path is there — never true of an image
    /// read from the dyld shared cache, nor of a device's or another Mac's path
    /// that happens to exist here.
    public func imageActions(for node: RuntimeImageNode) -> [RuntimeImageAction] {
        guard node.isLeaf else {
            var actions: [RuntimeImageAction] = []
            if !node.displayedPath.isEmpty {
                actions.append(.copyPath)
            }
            if node.fullPath != nil {
                actions.append(.copyFullPath)
            }
            return actions
        }
        var actions: [RuntimeImageAction] = [.open, .findInImage, .showNamingWordCloud, .copyName, .copyPath, .copyFullPath]
        if Self.isOnThisMac(documentState.runtimeEngine.source),
           node.path.hasPrefix("/"),
           FileManager.default.fileExists(atPath: node.path) {
            actions.append(.showInFinder)
        }
        return actions
    }

    /// `imageActions(for:)` without what a window of the iOS family cannot do: Show in Finder, as
    /// there is no Finder, and Show Naming Word Cloud, which has no window there yet (proposal
    /// `ios-sidebar-navigators`).
    public func imageActionsInIOSFamilyWindow(for node: RuntimeImageNode) -> [RuntimeImageAction] {
        imageActions(for: node).filter { $0 != .showInFinder && $0 != .showNamingWordCloud }
    }

    /// Carries out an image's context menu command.
    private func perform(_ action: RuntimeImageAction, on node: RuntimeImageNode) {
        switch action {
        case .open:
            documentState.selectionRouter.trigger(.switchImage(node))
        case .findInImage:
            documentState.findSession.update { query in
                query.scope = .images([node.path])
            }
            router.trigger(.find)
        case .showNamingWordCloud:
            documentState.requestNamingWordCloud(forImageAt: node.path)
        case .copyName:
            pasteboardClient.copyString(node.name)
        case .copyPath:
            pasteboardClient.copyString(node.displayedPath)
        case .copyFullPath:
            pasteboardClient.copyString(node.path)
        case .showInFinder:
            finderClient.revealFile(URL(fileURLWithPath: node.path))
        }
    }

    /// Whether an engine of `source` reads images from this Mac's disk: My Mac,
    /// Mac Catalyst and a process attached on this Mac (XPC or a local socket),
    /// a file read from disk here, or frameworks loaded into an instance here.
    /// Kernel cache entries are fileset bundle identifiers rather than disk
    /// paths, so "Show in Finder" does not apply to them.
    package static func isOnThisMac(_ source: RuntimeSource) -> Bool {
        switch source {
        case .local, .remote, .localSocket, .file, .frameworkInstance, .driverKitCache, .exclaveKitCache:
            return true
        case .injectedTCP, .directTCP, .bonjour, .kernelCache:
            return false
        }
    }

    @MemberwiseInit(.public)
    public struct Output {
        public let nodes: Driver<[SidebarRootCellViewModel]>
        public let nodesIndexed: Signal<Void>
        public let didBeginFiltering: Signal<Void>
        public let didChangeFiltering: Signal<Void>
        public let didEndFiltering: Signal<Void>
        /// A row the user double-clicked or pressed Return on that is not an image: the view
        /// collapses `item` when it is expanded and otherwise expands `itemsToExpand`, which is
        /// `item.smartExpansionItems` (proposal `sidebar-smart-folder-expansion`).
        public let toggleExpansion: Signal<(item: SidebarRootCellViewModel, itemsToExpand: [SidebarRootCellViewModel])>
    }

    public func transform(_ input: Input) -> Output {
        input.clickedNode.emitOnNextMainActor { [weak self] viewModel in
            guard let self else { return }

            if viewModel.node.isLeaf {
                documentState.selectionRouter.trigger(.switchImage(viewModel.node))
            }
        }
        .disposed(by: rx.disposeBag)

        // Selecting a leaf node (i.e. an image, not a path-segment folder)
        // hints the background indexer to prioritize that image's pending
        // tasks. Non-leaf rows correspond to filesystem path segments and
        // have no associated image path, so they are filtered out.
        // Note: `node.path` strips the synthetic root component (e.g.
        // "Dyld Shared Cache") that prefixes `absolutePath`, yielding the
        // real dyld image path expected by the indexing manager. A shared
        // cache image the engine borrows is indexed by its owner, so the
        // owner's indexer is the one told.
        input.selectedNode.emitOnNextMainActor { [weak self] viewModel in
            guard let self else { return }
            guard viewModel.node.isLeaf else { return }
            let imagePath = viewModel.node.path
            documentState.runtimeEngineSession.backgroundWork(forImageAt: imagePath)?.indexingCoordinator.prioritize(imagePath: imagePath)
        }
        .disposed(by: rx.disposeBag)

        input.imageActionRequested.emitOnNext { [weak self] action, node in
            guard let self else { return }
            perform(action, on: node)
        }
        .disposed(by: rx.disposeBag)

        // Applied as it arrives: the fields coalesce typing themselves — the
        // macOS token field reports it after a 0.2-second pause, and the iOS
        // search bar goes through `coalescingKeystrokes()`.
        input.filter
            .emitOnNextMainActor { [weak self] filter in
                guard let self else { return }
                scheduleRootRefilter(filter: filter)
            }.disposed(by: rx.disposeBag)

        return Output(
            nodes: $filteredNodes.asDriver(),
            nodesIndexed: nodesIndexed,
            didBeginFiltering: $isFiltering.asSignal(onErrorJustReturn: false).filter { $0 }.mapToVoid(),
            didChangeFiltering: $filteredNodes.asSignal(onErrorJustReturn: []).withLatestFrom($isFiltering.asSignal(onErrorJustReturn: false)).filter { $0 }.mapToVoid(),
            didEndFiltering: $isFiltering.skip(1).asSignal(onErrorJustReturn: false).filter { !$0 }.mapToVoid(),
            toggleExpansion: input.clickedNode
                .filter { !$0.isLeaf }
                .map { item in (item: item, itemsToExpand: item.smartExpansionItems) }
                .asSignal(onErrorSignalWith: .empty()),
        )
    }
}

extension Collection {
    fileprivate var isNotEmpty: Bool { !isEmpty }
}
