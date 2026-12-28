import Foundation
import FoundationToolbox
import RuntimeViewerCore
import RuntimeViewerSettings
import RuntimeViewerArchitectures
import MemberwiseInit

@Loggable(.private)
public class SidebarRuntimeObjectViewModel: ViewModel<SidebarRuntimeObjectRoute> {
    public let imageNode: RuntimeImageNode
    public let imagePath: String
    public let imageName: String
    public let runtimeEngine: RuntimeEngine

    var isSorted: Bool {
        false
    }

    @RxObserved public private(set) var loadState: RuntimeImageLoadState = .unknown
    /// The filter field's tokens and typed text (`NavigatorTextFilter`).
    @RxObserved public private(set) var filter: NavigatorTextFilter = .empty
    @RxObserved public private(set) var nodes: [SidebarRuntimeObjectCellViewModel] = []
    @RxObserved public private(set) var filteredNodes: [SidebarRuntimeObjectCellViewModel] = []
    /// Whether anything narrows the list: the filter field's text or tokens,
    /// or the Filter Scope, which the bookmark page takes none of. While it
    /// holds, the bookmarks cannot be moved and every filtered list reloads the
    /// outline (`Output.didChangeFiltering`).
    @RxObserved public private(set) var isFiltering: Bool = false
    /// Whether the filter field narrows the list with text or tokens — the
    /// filtering that has the outline expand every row so that each match
    /// shows (`Output.didBeginFilteringByText`). A Filter Scope alone narrows
    /// the list without it, and the rows stay expanded as the user left them.
    @RxObserved private(set) var isFilteringByText: Bool = false
    /// Mirrors the search field's "Match Case" toggle: `true` matches case
    /// sensitively. `FilterContext` carries the inverse
    /// (`isCaseInsensitive`); `scheduleRefilter()` is the only place the two
    /// meet. Starts as `AppDefaults.isRuntimeObjectFilterCaseSensitive`, the
    /// toggle as the user last left it on any image; the view sets its toggle
    /// to this value before it binds.
    @RxObserved public private(set) var isSearchCaseSensitive: Bool = false
    @RxObserved public private(set) var loadingProgress: Double = 0
    @RxObserved public private(set) var loadingDescription: String = ""
    @RxObserved public private(set) var loadingItemCount: String = ""
    /// The Filter Scope the list is narrowed by now: the image's effective one
    /// — the global scope with the items the image overrides — or the empty one
    /// while it is suspended, and always on a page that takes none
    /// (`appliesFilterScope`). Worked out from the settings, never written by
    /// the scope popover, which changes the image's override instead.
    @RxObserved public private(set) var scope: RuntimeObjectScope = .init()

    /// Whether a reveal lifted the scope to show a row the list was hiding.
    /// Nothing stored changes, so the scope is back on a page opened anew; on
    /// this one it is once the user resumes it from the scope popover or
    /// changes it there, or once the image's effective scope changes.
    @RxObserved public private(set) var isScopeSuspended: Bool = false

    /// The image's effective Filter Scope as last read from the settings; a
    /// different one ends a suspension.
    private var effectiveScope: RuntimeObjectScope = .init()

    /// The engine's key among the image overrides
    /// (`Settings.FilterScopeSettings`).
    private let engineKey: String

    /// Whether the Filter Scope narrows this page's list. Asked once, while the
    /// view model is initialized. The bookmark page takes none: its rows are
    /// the ones the user chose to keep.
    var appliesFilterScope: Bool {
        true
    }

    /// Distinct kinds that actually appear in the current image (top-level
    /// nodes and every descendant). The scope popover uses this to skip
    /// drawing checkboxes for kinds nothing in the image carries, so the UI
    /// adapts per image rather than always listing the full universe of
    /// `RuntimeObjectKind`s. Recomputed on demand — cheap because nodes are
    /// only walked at popover-open time and the tree is shallow.
    @MainActor
    public var availableKinds: Set<RuntimeObjectKind> {
        var collected: Set<RuntimeObjectKind> = []
        func visit(_ runtimeObject: RuntimeObject) {
            collected.insert(runtimeObject.kind)
            for child in runtimeObject.children {
                visit(child)
            }
        }
        for cellViewModel in nodes {
            // `materializedRuntimeObject()` rebuilds the runtime object
            // tree from the cell viewmodel's `_children`, picking up
            // specialized descendants that were spliced in after the
            // initial reload (when the parent's stored `runtimeObject`
            // might be stale relative to the cell tree).
            visit(cellViewModel.materializedRuntimeObject())
        }
        return collected
    }

    /// Union of `RuntimeObject.Properties` bits observed across every node
    /// in the current image. The popover hides property rows for bits that
    /// never occur, since toggling them would only further restrict an
    /// already-empty result.
    @MainActor
    public var availableProperties: RuntimeObject.Properties {
        var collected: RuntimeObject.Properties = []
        func visit(_ runtimeObject: RuntimeObject) {
            collected.formUnion(runtimeObject.properties)
            for child in runtimeObject.children {
                visit(child)
            }
        }
        for cellViewModel in nodes {
            visit(cellViewModel.materializedRuntimeObject())
        }
        return collected
    }

    /// Fires after a specialized child is spliced into a parent cell
    /// viewmodel so the outline view re-queries its children. `outlineView.rx.nodes`
    /// uses DifferenceKit, which can not detect mutation of a reference-typed
    /// `SidebarRuntimeObjectCellViewModel` (the same instance lives in both the
    /// pre/post array snapshots, so `isContentEqual` always returns true and the
    /// inserted child stays invisible). Mirrors the equivalent
    /// `reloadRow` signal in `SpecializationViewModel`.
    private let reloadRowRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()

    /// Fires from `suspendFiltering()`; see `Output.filterCleared`.
    private let filterClearedRelay = PublishRelay<Void>()

    /// Currently-running reload task. `scheduleReload` cancels this before
    /// starting a new one, so trigger sources that fire concurrently (init,
    /// `.fullReload` broadcasts, bookmark mutations) never end up with two
    /// `reloadData()` invocations racing to write `loadState` / `nodes` /
    /// `filteredNodes`. `nil` whenever no reload is in flight.
    private var currentReloadTask: Task<Void, Never>?

    /// Monotonic token so each scheduled reload can recognize whether it is
    /// still the most recent one when it finishes (to decide whether to
    /// clear `currentReloadTask` or leave the successor in place).
    private var currentReloadGeneration: Int = 0

    /// In-flight off-main filter pass. `scheduleRefilter` cancels this
    /// before starting a new one so rapid triggers (keystroke bursts,
    /// scope edits, splices) never race each other's apply step.
    private var currentFilterTask: Task<Void, Never>?

    /// Monotonic token bumped by every `scheduleRefilter` call. The apply
    /// step re-checks it after the background match so verdicts computed
    /// against a superseded tree (newer search, reload, or splice) are
    /// discarded instead of applied to mismatched cells.
    private var currentFilterGeneration: Int = 0

    public init(imageNode: RuntimeImageNode, documentState: DocumentState, router: any Router<SidebarRuntimeObjectRoute>) {
        let imagePath = imageNode.path
        self.runtimeEngine = documentState.runtimeEngine
        self.imageNode = imageNode
        self.imagePath = imagePath
        self.imageName = imageNode.name
        self.engineKey = Settings.Indexing.EngineReference.key(for: documentState.runtimeEngine)
        super.init(documentState: documentState, router: router)

        // Before the first reload, which filters by both.
        if appliesFilterScope {
            followFilterScope()
        }
        isSearchCaseSensitive = appDefaults.isRuntimeObjectFilterCaseSensitive

        runtimeEngine.dataChangePublisher
            .asObservable()
            .subscribeOnNext { [weak self] change in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch change {
                    case .fullReload:
                        // Skip if a reload is already in-flight on this
                        // image. Concrete scenario: the user double-clicks
                        // into an image that the background indexer was
                        // already processing. The init reload (kicked off
                        // synchronously below) and the batch-completion
                        // broadcast (delivered when the background batch
                        // wraps up) would otherwise both run `reloadData`,
                        // the second only repeating the first. The in-flight
                        // reload already reads from the same section factory
                        // cache the background pass populated, so dropping
                        // this broadcast is information-preserving. A
                        // broadcast after the reload is over reloads again;
                        // `reloadData()` keeps the list's cells, so that
                        // leaves the selection alone.
                        guard self.currentReloadTask == nil else { return }
                        self.scheduleReload()
                    case .specializationAdded(let parent, let child):
                        guard parent.imagePath == self.imagePath else { return }
                        self.applySpecializationAdded(parent: parent, child: child)
                    case .typeNamesResolved:
                        // The object list names objects by their own names, which the
                        // type index does not change; only printed interfaces do.
                        break
                    }
                }
            }
            .disposed(by: rx.disposeBag)

        scheduleReload()
    }

    /// Single entry point for kicking off a reload. Cancels the currently
    /// running task before launching a new one, then bumps the generation
    /// counter so cancelled tasks can detect that they have been superseded
    /// and bail out before publishing partial results to the UI.
    func scheduleReload() {
        currentReloadTask?.cancel()
        currentReloadGeneration &+= 1
        let myGeneration = currentReloadGeneration
        currentReloadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.reloadData()
            } catch is CancellationError {
                // Superseded by a newer reload — leave UI publishing to
                // the winner.
            } catch {
                self.loadState = .loadError(error)
                self.nodes = []
                #log(.error, "\(error)")
            }
            if self.currentReloadGeneration == myGeneration {
                self.currentReloadTask = nil
            }
        }
    }

    /// Keeps `scope` at the image's effective Filter Scope: at once, for the
    /// first reload to filter by, and from then on whenever the global scope or
    /// the image's override changes, in Settings, in the scope popover of any
    /// window, or in another copy of the app on the same settings file. A
    /// change that leaves this image's effective scope as it was does nothing,
    /// and does not end a suspension.
    private func followFilterScope() {
        readEffectiveScope()

        settings.filterScopeSettingsObservable()
            .subscribeOnNext { [weak self] _ in
                guard let self else { return }
                readEffectiveScope()
            }
            .disposed(by: rx.disposeBag)

        // The scope popover ends the suspension through this relay, right after
        // the change it made, which the settings report a main-queue turn later.
        $isScopeSuspended
            .asObservable()
            .skip(1)
            .filter { !$0 }
            .subscribeOnNext { [weak self] _ in
                guard let self else { return }
                readEffectiveScope()
            }
            .disposed(by: rx.disposeBag)
    }

    /// Takes the image's effective scope from what the settings hold now — never
    /// from what a change carries, since a later one may have been made by the
    /// time it arrives.
    private func readEffectiveScope() {
        let effectiveScope = settings.filterScope.effectiveScope(forImageAt: imagePath, engineKey: engineKey)
        if effectiveScope != self.effectiveScope {
            self.effectiveScope = effectiveScope
            if isScopeSuspended {
                isScopeSuspended = false
            }
        }
        applyEffectiveScope()
    }

    private func applyEffectiveScope() {
        let appliedScope = isScopeSuspended ? RuntimeObjectScope() : effectiveScope
        guard appliedScope != scope else { return }
        scope = appliedScope
    }

    @MemberwiseInit(.public)
    public struct Input {
        /// A click on a row: the object opens as a step of the focused tab's
        /// history, on every platform.
        public let runtimeObjectClicked: Signal<SidebarRuntimeObjectCellViewModel>
        /// A click on the list while it and the content share one column (a
        /// collapsed split view): the object becomes the tab's only step, so
        /// Back from it leads back to this list. The Mac never sends it.
        @Init(default: Signal<SidebarRuntimeObjectCellViewModel>.empty())
        public let runtimeObjectClickedInCollapsedColumn: Signal<SidebarRuntimeObjectCellViewModel>
        /// ⇧⌥-click on a row, or its context menu's "Open in New Tab", on the
        /// Mac. The iOS family's row menu sends that command through
        /// `runtimeObjectActionRequested` with the others and passes `.empty()`.
        public let runtimeObjectOpenedInNewTab: Signal<SidebarRuntimeObjectCellViewModel>
        /// ⌥-click on a row, or its context menu's "Open in Next Editor Pane" (macOS only).
        @Init(default: Signal<SidebarRuntimeObjectCellViewModel>.empty())
        public let runtimeObjectOpenedInNextEditorPane: Signal<SidebarRuntimeObjectCellViewModel>
        public let loadImageClicked: Signal<Void>
        /// The filter field's content. A platform without tokens passes its
        /// search text as `NavigatorTextFilter(typedText:)`.
        public let filter: Driver<NavigatorTextFilter>
        /// The "Match Case" toggle: `true` == case sensitive. Callers with
        /// no such control pass `.just(false)` for the case-insensitive
        /// default. A caller with the toggle starts it at the view model's
        /// `isSearchCaseSensitive`; every value after the first is the user
        /// toggling it, and is remembered for every image.
        public let isSearchCaseSensitive: Driver<Bool>
        /// Row context menu "Jump to Swift Class" / "Jump to Objective-C
        /// Class": push the other face of the row's class
        /// (`RuntimeEngine.counterpart(for:)`). macOS only.
        @Init(default: Signal<SidebarRuntimeObjectCellViewModel>.empty())
        public let runtimeObjectCounterpartRequested: Signal<SidebarRuntimeObjectCellViewModel>
        /// A command every list offers on a runtime object, chosen in a row's
        /// context menu (`RuntimeObjectAction`): every command on the Mac, those
        /// of `RuntimeObjectAction.actionsInSinglePaneWindow(for:)` in the iOS
        /// family's long-press menu.
        @Init(default: Signal<RuntimeObjectActionRequest>.empty())
        public let runtimeObjectActionRequested: Signal<RuntimeObjectActionRequest>
        /// A command chosen in a row's menu while the list and the content share
        /// one column (a collapsed split view). Open Generated Interface starts
        /// the tab over at the object's header and records the Generated
        /// Interface after it, so Back leads to the header and then to this
        /// list, as Back from a click does; every other command does what it
        /// does through `runtimeObjectActionRequested`. The Mac never sends it.
        @Init(default: Signal<RuntimeObjectActionRequest>.empty())
        public let runtimeObjectActionRequestedInCollapsedColumn: Signal<RuntimeObjectActionRequest>
        /// A click on one of a row's tags (`RuntimeObjectCellTag`). macOS only.
        @Init(default: Signal<TagClick>.empty())
        public let runtimeObjectTagClicked: Signal<TagClick>
        /// A press on the filter bar's scope button, which opens the scope
        /// popover. macOS only.
        @Init(default: Signal<Void>.empty())
        public let filterScopeClicked: Signal<Void>
    }

    /// One click on a row's tag: which row, and which of its tags.
    @MemberwiseInit(.public)
    public struct TagClick {
        public let cellViewModel: SidebarRuntimeObjectCellViewModel
        public let tagIdentifier: RuntimeObjectCellTag.Identifier
    }

    public struct Output {
        public let runtimeObjects: Driver<[SidebarRuntimeObjectCellViewModel]>
        /// Same objects as `runtimeObjects`, grouped into kind sections. The
        /// sectioned sidebar (AppKit outline / UIKit collection view) binds this
        /// instead of the flat `runtimeObjects`; the flat form is still used by
        /// platforms / views that present a single layer (iOS).
        public let runtimeObjectSections: Driver<[SidebarRuntimeObjectSection]>
        public let loadState: Driver<RuntimeImageLoadState>
        public let notLoadedText: Driver<String>
        public let errorText: Driver<String>
        public let emptyText: Driver<String>
        public let isEmpty: Driver<Bool>
        public let loadingProgress: Driver<Double>
        public let loadingDescription: Driver<String>
        public let loadingItemCount: Driver<String>
        /// The filter field started to narrow the list with text or tokens:
        /// the outline keeps which rows are expanded and expands every row
        /// until the text filtering ends. A Filter Scope alone never sends it.
        public let didBeginFilteringByText: Signal<Void>
        /// A filtered list is out, or the first list after a filter ended: the
        /// outline reloads it in full, since the adapter compares only the top
        /// level and would leave the children a filter hid or brought back as
        /// they were.
        public let didChangeFiltering: Signal<Void>
        /// The text filtering ended, right before the list it leaves is out:
        /// the outline expands again the rows the user had expanded.
        public let didEndFilteringByText: Signal<Void>
        public let reloadRow: Signal<SidebarRuntimeObjectCellViewModel>
        /// The view model dropped its filter on its own (a reveal whose row the
        /// filter or the scope hid). The filter field's content is the view's, so
        /// the view has to empty it — and feed the empty filter back through
        /// `Input.filter`, whose `combineLatest` would otherwise replay the old
        /// filter the next time Match Case changes.
        public let filterCleared: Signal<Void>
    }

    /// One answer to a counterpart request, carried with the object it was
    /// asked about so a miss can name it.
    struct CounterpartLookup {
        let runtimeObject: RuntimeObject
        let result: Result<RuntimeObject?, any Error>
    }

    /// The row's marks promised another face that its image then could not
    /// find.
    public struct CounterpartNotFoundError: LocalizedError {
        public let runtimeObject: RuntimeObject

        public var errorDescription: String? {
            "No counterpart was found for \(runtimeObject.displayName)."
        }
    }

    @MainActor
    public func transform(_ input: Input) -> Output {
//        input.isSearchCaseSensitive.drive($isSearchCaseSensitive).disposed(by: rx.disposeBag)

        // Applied as it arrives: the fields coalesce typing themselves — the
        // macOS token field reports it after a 0.2-second pause, and the iOS
        // search bar goes through `coalescingKeystrokes()`. The matching runs
        // off-main and a stale pass is cancelled.
        Driver.combineLatest(input.filter, input.isSearchCaseSensitive)
            .driveOnNextMainActor { [weak self] filter, isSearchCaseSensitive in
                guard let self else { return }
                guard (self.filter != filter) || (self.isSearchCaseSensitive != isSearchCaseSensitive) else { return }

                self.filter = filter
                self.isSearchCaseSensitive = isSearchCaseSensitive
                scheduleRefilter()
            }
            .disposed(by: rx.disposeBag)

        // The first value is where the caller's toggle starts — the view
        // model's own value, or `false` from a caller without one — so only
        // the values after it are the user's, and only those are remembered.
        input.isSearchCaseSensitive
            .skip(1)
            .distinctUntilChanged()
            .driveOnNext { [weak self] isSearchCaseSensitive in
                guard let self else { return }
                appDefaults.isRuntimeObjectFilterCaseSensitive = isSearchCaseSensitive
            }
            .disposed(by: rx.disposeBag)

        // The Filter Mode decides how the typed text is matched, so a new one
        // filters again. It was once replayed through `Input.filter` instead,
        // which the equality guard above swallowed. `$filterMode` sends the
        // current mode twice on subscription.
        appDefaults.$filterMode
            .distinctUntilChanged()
            .skip(1)
            .asSignal(onErrorSignalWith: .empty())
            .emitOnNextMainActor { [weak self] _ in
                guard let self else { return }
                scheduleRefilter()
            }
            .disposed(by: rx.disposeBag)

        $scope
            .asDriver()
            .skip(1) // initial value already covered by `nodes` reload
            .driveOnNextMainActor { [weak self] _ in
                guard let self else { return }
                scheduleRefilter()
            }
            .disposed(by: rx.disposeBag)

        input.runtimeObjectClicked
            .emitOnNextMainActor { [weak self] viewModel in
                guard let self else { return }
                // A click is a step of the focused tab's history wherever the list sits beside the
                // content; a list that shares one column with the content reports its clicks
                // through `runtimeObjectClickedInCollapsedColumn` instead.
                documentState.selectionRouter.trigger(.open(viewModel.runtimeObject, in: .focusedTab))
            }
            .disposed(by: rx.disposeBag)

        input.runtimeObjectClickedInCollapsedColumn
            .emitOnNextMainActor { [weak self] viewModel in
                guard let self else { return }
                // The content covers the list, so Back has to lead straight back to it: the
                // object replaces the tab's history instead of adding a step.
                documentState.selectionRouter.trigger(.selectAtRoot(viewModel.runtimeObject))
            }
            .disposed(by: rx.disposeBag)

        input.runtimeObjectOpenedInNewTab
            .emitOnNextMainActor { [weak self] viewModel in
                guard let self else { return }
                documentState.selectionRouter.trigger(.open(viewModel.runtimeObject, in: .newTab))
            }
            .disposed(by: rx.disposeBag)

        input.runtimeObjectOpenedInNextEditorPane
            .emitOnNextMainActor { [weak self] viewModel in
                guard let self else { return }
                documentState.selectionRouter.trigger(.open(viewModel.runtimeObject, in: .nextEditorPane))
            }
            .disposed(by: rx.disposeBag)

        input.runtimeObjectActionRequested
            .emitOnNextMainActor { [weak self] request in
                guard let self else { return }
                perform(request.action, on: request.runtimeObject)
            }
            .disposed(by: rx.disposeBag)

        input.runtimeObjectActionRequestedInCollapsedColumn
            .emitOnNextMainActor { [weak self] request in
                guard let self else { return }
                // The content covers the list, so Back has to lead back to it: the Generated
                // Interface goes on top of a history that starts over at the object's header,
                // as a click on the row starts it.
                if request.action == .openGeneratedInterface, request.runtimeObject.hasGeneratedInterface {
                    documentState.selectionRouter.trigger(.selectAtRoot(request.runtimeObject))
                }
                perform(request.action, on: request.runtimeObject)
            }
            .disposed(by: rx.disposeBag)

        // Pushed like a row click, so the jump enters the history and the
        // sidebar selects the other face's row.
        input.runtimeObjectCounterpartRequested
            .flatMapLatest { [weak self] cellViewModel -> Signal<CounterpartLookup> in
                guard let self else { return .empty() }
                let runtimeObject = cellViewModel.runtimeObject
                let runtimeEngine = self.runtimeEngine
                return Observable<CounterpartLookup>.async {
                    do {
                        return CounterpartLookup(runtimeObject: runtimeObject, result: .success(try await runtimeEngine.counterpart(for: runtimeObject)))
                    } catch {
                        return CounterpartLookup(runtimeObject: runtimeObject, result: .failure(error))
                    }
                }
                .asSignal(onErrorSignalWith: .empty())
            }
            .emitOnNextMainActor { [weak self] lookup in
                guard let self else { return }
                switch lookup.result {
                case .success(let counterpart?):
                    documentState.selectionRouter.trigger(.open(counterpart, in: .focusedTab))
                case .success(nil):
                    errorRelay.accept(CounterpartNotFoundError(runtimeObject: lookup.runtimeObject))
                case .failure(let error):
                    errorRelay.accept(error)
                }
            }
            .disposed(by: rx.disposeBag)

        // The tag's popover and the Filter Scope popover are shown by the Mac's sidebar levels only;
        // the iOS family's sends neither input yet, and its levels answer the routes with nothing.
        input.runtimeObjectTagClicked
            .emitOnNextMainActor { [weak self] tagClick in
                guard let self else { return }
                switch tagClick.tagIdentifier {
                case .privateDeclaration:
                    router.trigger(.privateDeclaration(tagClick.cellViewModel))
                case .localType:
                    // Never clickable: its click goes to the row.
                    break
                }
            }
            .disposed(by: rx.disposeBag)

        input.filterScopeClicked
            .emitOnNextMainActor { [weak self] in
                guard let self else { return }
                router.trigger(.scope(imagePath: imagePath, isSuspended: $isScopeSuspended, availableKinds: availableKinds, availableProperties: availableProperties))
            }
            .disposed(by: rx.disposeBag)

        input.loadImageClicked.emitOnNextMainActor { [weak self] in
            guard let self else { return }
            tryLoadImage()
        }
        .disposed(by: rx.disposeBag)

        let errorText = $loadState
            .capture(case: RuntimeImageLoadState.loadError).map { [weak self] error in
                guard let self else { return "" }
                if let dyldOpenError = error as? DyldOpenError, let message = dyldOpenError.message {
                    return message
                }
                // An engine that forwards to another process — "My Mac" forwards to the
                // local XPC service — never receives a `DyldOpenError`, only its
                // description inside a transport error: say what that error says.
                return "'\(imagePath)' could not be loaded: \(error.localizedDescription)"
            }
            .asDriver(onErrorJustReturn: "")

        let distinctLoadState = $loadState.asObservable()
            .distinctUntilChanged()
            .flatMapLatest { state -> Observable<RuntimeImageLoadState> in
                switch state {
                case .loading:
                    return Observable.just(state)
                        .delay(.milliseconds(500), scheduler: MainScheduler.instance)
                default:
                    return Observable.just(state)
                }
            }
            .asDriver(onErrorDriveWith: .empty())

        return Output(
            runtimeObjects: $filteredNodes.asDriver(),
            runtimeObjectSections: $filteredNodes.asDriver().map { Self.makeSections(from: $0) },
            loadState: distinctLoadState,
            notLoadedText: .just("\(imageName) is not yet loaded"),
            errorText: errorText,
            emptyText: .just("\(imageName) is loaded however does not appear to contain any classes or protocols"),
            isEmpty: $nodes.asDriver().map { $0.isEmpty },
            loadingProgress: $loadingProgress.asDriver(),
            loadingDescription: $loadingDescription.asDriver(),
            loadingItemCount: $loadingItemCount.asDriver(),
            didBeginFilteringByText: $isFilteringByText.asSignal(onErrorJustReturn: false).filter { $0 }.mapToVoid(),
            didChangeFiltering: $filteredNodes.asSignal(onErrorJustReturn: [])
                .withLatestFrom($isFiltering.asSignal(onErrorJustReturn: false))
                .scan((wasFiltering: false, isFiltering: false)) { previous, isFiltering in
                    (wasFiltering: previous.isFiltering, isFiltering: isFiltering)
                }
                .filter { $0.wasFiltering || $0.isFiltering }
                .mapToVoid(),
            didEndFilteringByText: $isFilteringByText.skip(1).asSignal(onErrorJustReturn: false).filter { !$0 }.mapToVoid(),
            reloadRow: reloadRowRelay.asSignal(),
            filterCleared: filterClearedRelay.asSignal()
        )
    }

    /// Groups a flat list of cell viewmodels into kind sections, sorted by
    /// `RuntimeObjectKind` (which is `Comparable`). Encounter order is preserved
    /// within each section, so when the input is already sorted (the runtime
    /// object list sets `isSorted`), each section's objects stay name-sorted.
    /// Only kinds that actually occur produce a section, so empty sections never
    /// appear.
    static func makeSections(from nodes: [SidebarRuntimeObjectCellViewModel]) -> [SidebarRuntimeObjectSection] {
        var orderedKinds: [RuntimeObjectKind] = []
        var objectsByKind: [RuntimeObjectKind: [SidebarRuntimeObjectCellViewModel]] = [:]
        for node in nodes {
            let kind = node.runtimeObject.kind
            if objectsByKind[kind] == nil {
                orderedKinds.append(kind)
            }
            objectsByKind[kind, default: []].append(node)
        }
        return orderedKinds
            .sorted()
            .map { SidebarRuntimeObjectSection(kind: $0, objects: objectsByKind[$0] ?? []) }
    }

    /// Whether the engine has the image loaded, which decides between the `.notLoaded` outcome
    /// of a reload and the others. A seam for tests, as `buildRuntimeObjects()` is.
    func isImageLoaded() async throws -> Bool {
        try await runtimeEngine.isImageLoaded(path: imagePath)
    }

    func reloadData() async throws {
        // `MainActor.run` blocks are not natural cancellation points (they
        // run synchronously once they reach the main actor), so explicit
        // checks fence each UI write — a task that has been cancelled by
        // `scheduleReload` must throw before publishing partial results
        // that the successor task would otherwise re-publish on top of.
        try Task.checkCancellation()
        let imageLoadState: RuntimeImageLoadState = try await isImageLoaded() ? .loaded : .notLoaded

        if case .notLoaded = imageLoadState {
            try Task.checkCancellation()
            await MainActor.run {
                self.loadState = .notLoaded
                // The reload ends here too, and the node list goes with it:
                // only the success path assigns new nodes, and the previous
                // load's cells would otherwise stay listed for an image the
                // engine no longer reports as loaded.
                self.nodes = []
            }
            return
        }

        // A list on screen stays on screen while it reloads: the engine reloads after every batch
        // of background indexing, and the loading page would take the list — its selection and the
        // keyboard focus with it — away from the user each time. Only a list with nothing to show
        // yet shows the loading page.
        try Task.checkCancellation()
        let keepsListOnScreen = loadState == .loaded && !nodes.isEmpty
        if !keepsListOnScreen {
            await MainActor.run {
                self.loadState = .loading
                self.loadingProgress = 0
                self.loadingDescription = "Preparing..."
                self.loadingItemCount = ""
            }
        }

        var runtimeObjects: [RuntimeObject] = []
        for try await event in buildRuntimeObjectsStream() {
            try Task.checkCancellation()
            switch event {
            case .progress(let progress):
                await MainActor.run {
                    self.loadingProgress = progress.overallFraction
                    self.loadingDescription = progress.phase.displayDescription
                    if progress.totalCount > 0 {
                        self.loadingItemCount = "\(progress.currentCount)/\(progress.totalCount)"
                    } else {
                        self.loadingItemCount = ""
                    }
                }
            case .completed(let result):
                runtimeObjects = result
            }
        }

        try Task.checkCancellation()
        await MainActor.run {
            self.loadingProgress = 0.95
            self.loadingDescription = "Building list..."
            self.loadingItemCount = "\(runtimeObjects.count) objects"
        }

        try Task.checkCancellation()
        await MainActor.run {
            self.loadState = .loaded
            self.loadingProgress = 1.0
            // The engine reloads after every batch of background indexing,
            // and such a reload almost always lists what is listed already. A
            // list kept on screen that did not change publishes nothing, so
            // the outline is not reloaded under the user's selection; one that
            // did keeps the cells of the objects it still lists, so the
            // outline finds the selected row's item again. A reload that went
            // through the loading page always publishes: what waits for the
            // list — a reveal — waits for its next value.
            let loadedRuntimeObjects = isSorted ? runtimeObjects.sorted() : runtimeObjects
            let reload = cellViewModelsKeepingListedOnes(for: loadedRuntimeObjects)
            if keepsListOnScreen, reload.isListUnchanged { return }
            self.nodes = reload.cells
            // The filter stays, and `scheduleRefilter()` applies it to the new
            // list: the user may be filtering while indexing goes on, and the
            // field still shows the filter.
            scheduleRefilter()
        }
    }

    /// The cells for a reload's objects, in its order: the cell already
    /// listed for an object — its `StableID` the same — kept and given the
    /// reloaded object, and a new cell for an object not listed before.
    ///
    /// `isListUnchanged` when that is the list as it stands: every object
    /// listed already, in the same place and with the same content. A cell is
    /// kept once at most, so two objects of one key never share a row.
    private func cellViewModelsKeepingListedOnes(for runtimeObjects: [RuntimeObject]) -> (cells: [SidebarRuntimeObjectCellViewModel], isListUnchanged: Bool) {
        var listedCellsByStableID = Dictionary(
            nodes.map { ($0.stableID, $0) },
            uniquingKeysWith: { firstCell, _ in firstCell }
        )
        var isListUnchanged = runtimeObjects.count == nodes.count
        var reloadedCells: [SidebarRuntimeObjectCellViewModel] = []
        reloadedCells.reserveCapacity(runtimeObjects.count)
        for (index, runtimeObject) in runtimeObjects.enumerated() {
            let stableID = SidebarRuntimeObjectCellViewModel.StableID(objectKey: runtimeObject.key, parentFingerprint: 0)
            guard let listedCell = listedCellsByStableID.removeValue(forKey: stableID) else {
                isListUnchanged = false
                reloadedCells.append(SidebarRuntimeObjectCellViewModel(runtimeObject: runtimeObject))
                continue
            }
            if isListUnchanged, nodes[index] !== listedCell || !listedCell.runtimeObject.hasSameContent(as: runtimeObject) {
                isListUnchanged = false
            }
            // Rebuilds the cell's rows below it only when its content changed,
            // keeping their cells as well.
            listedCell.runtimeObject = runtimeObject
            reloadedCells.append(listedCell)
        }
        return (reloadedCells, isListUnchanged)
    }

    /// Single entry point for every filter trigger (initial load, search
    /// change, scope change, specialization splice). Snapshots the tree on
    /// the main actor, runs the matching off-main via
    /// `SidebarRuntimeObjectFilterPipeline`, and applies the outcome back
    /// on the main actor iff no newer trigger superseded it. The apply
    /// step's guarded didSets make untouched rows free, so one keystroke
    /// costs O(matches) main-thread work instead of O(nodes) attributed-
    /// title rebuilds.
    @MainActor
    func scheduleRefilter() {
        currentFilterTask?.cancel()
        currentFilterGeneration &+= 1
        let generation = currentFilterGeneration

        // The fuzzy query of a Filter Mode and the terms names are compared
        // with, Match Case included.
        let (context, nameMatcher) = SidebarRuntimeObjectFilterPipeline.passInputs(
            for: filter,
            filterMode: appDefaults.filterMode,
            isCaseSensitive: isSearchCaseSensitive
        )
        let activeScope = scope

        // `isFiltering` covers text, terms and scope; `isFilteringByText`,
        // which has the outline expand every row, covers text and terms only,
        // so changing the scope leaves the rows expanded as the user had them.
        // Both are set *before* `filteredNodes` is reassigned: the outline
        // keeps its expanded rows before the first filtered list arrives, and
        // `didChangeFiltering` (`withLatestFrom($isFiltering)`) sees the new
        // value. The one exception is text filtering that ends under a scope
        // still on, which ends with the scope's list (in the task below).
        let isTextFilterActive = !context.query.isEmpty || !nameMatcher.isEmpty
        let shouldFilter = isTextFilterActive || activeScope.isActive
        if shouldFilter != isFiltering {
            isFiltering = shouldFilter
        }
        if isTextFilterActive, !isFilteringByText {
            isFilteringByText = true
        }

        // Fast path — an empty query with an inactive scope is the
        // identity filter; apply synchronously so clearing the search
        // never flashes stale results. Runs before the snapshot: the
        // identity outcome needs no haystacks, and right after a reload the
        // haystack caches are cold, so building a snapshot forest here
        // would pay a full O(nodes) bottom-up name build just to discard
        // it. The guarded didSets still skip every unchanged row.
        if !shouldFilter {
            currentFilterTask = nil
            if isFilteringByText {
                isFilteringByText = false
            }
            SidebarRuntimeObjectFilterPipeline.resetToUnfiltered(nodes, context: context, scope: activeScope)
            filteredNodes = nodes
            return
        }

        let snapshotForest = SidebarRuntimeObjectFilterPipeline.snapshot(
            of: nodes,
            scope: activeScope,
            includesHaystacks: !context.query.isEmpty
        )

        currentFilterTask = Task { @MainActor [weak self] in
            let verdictForest = await Self.computeVerdictsOffMain(for: snapshotForest, context: context, nameMatcher: nameMatcher)
            guard !Task.isCancelled, let self else { return }
            guard self.currentFilterGeneration == generation else { return }
            // Text filtering left under a scope ends here, with the scope's
            // list: the outline expands the user's rows again at its next
            // reload, which has to be this list's and not that of the text
            // filter still shown — a row only the text hid would come back
            // collapsed.
            if !isTextFilterActive, self.isFilteringByText {
                self.isFilteringByText = false
            }
            if let filtered = SidebarRuntimeObjectFilterPipeline.apply(verdictForest, to: self.nodes, context: context, scope: activeScope, nameMatcher: nameMatcher) {
                self.filteredNodes = filtered
            }
            self.currentFilterTask = nil
        }
    }

    /// Drops the filter and suspends the scope, so every object is listed again.
    ///
    /// The scope is suspended rather than changed: it is a setting, often the
    /// global one, and revealing a row is no reason to give the image another.
    ///
    /// The list is unfiltered by the time this returns: with no filter and
    /// no active scope, `scheduleRefilter()` takes its synchronous fast path.
    /// The filter field's own content is emptied by the view through
    /// `Output.filterCleared`.
    @MainActor
    func suspendFiltering() {
        filter = .empty
        // Only an active scope needs suspending. That also reaches the
        // `$scope` subscription, which refilters once more a main-actor turn
        // later — harmless, but pointless when nothing was scoped.
        if scope.isActive {
            isScopeSuspended = true
            applyEffectiveScope()
        }
        scheduleRefilter()
        filterClearedRelay.accept(())
    }

    /// Hop for the matching recursion: `nonisolated async` runs on the
    /// global concurrent executor, keeping fuzzy scoring off the main
    /// thread while the caller awaits.
    private nonisolated static func computeVerdictsOffMain(
        for snapshotForest: [SidebarRuntimeObjectFilterPipeline.SnapshotNode],
        context: FilterContext,
        nameMatcher: NavigatorTextFilter.Matcher
    ) async -> SidebarRuntimeObjectFilterPipeline.ForestVerdict {
        SidebarRuntimeObjectFilterPipeline.verdicts(for: snapshotForest, context: context, nameMatcher: nameMatcher)
    }

    /// Splice a newly specialized child into the existing sidebar tree without
    /// rebuilding it from scratch. Locates `parent`'s cell viewmodel under
    /// `nodes`, swaps its `runtimeObject` for a copy carrying the new child,
    /// and re-emits `nodes` / `filteredNodes` so subscribers (the outline
    /// view's `rx.nodes` adapter) pick up the structural change via nested
    /// diff.
    @MainActor
    private func applySpecializationAdded(parent: RuntimeObject, child: RuntimeObject) {
        guard let parentViewModel = locate(parent, in: nodes) else { return }

        // Append onto a materialized copy of the cell's *current* subtree, not
        // the event payload or the parent RuntimeObject's stale `children`
        // snapshot. A descendant may already have received a specialization
        // through its own cell viewmodel; rebuilding this parent from the stale
        // snapshot would drop that descendant child.
        guard parentViewModel.appendRuntimeObjectChildPreservingCurrentDescendants(child) else {
            return
        }
        nodes = nodes
        scheduleRefilter()
        // `nodes`/`filteredNodes` re-emissions above are no-ops for the
        // outline view (same `SidebarRuntimeObjectCellViewModel` instance in
        // both snapshots → DifferenceKit's `isContentEqual` always true →
        // adapter skips). Drive the visual update off this explicit signal so
        // the VC can call `reloadItem(_:reloadChildren:)` on the mutated
        // parent and surface the new child.
        reloadRowRelay.accept(parentViewModel)
    }

    /// Depth-first search through the cell viewmodel tree for the cell
    /// wrapping `object`. Walks `viewModel.children` (i.e. the filtered
    /// view); the `parent` of a successful specialize is always currently
    /// visible in the sidebar so the lookup is safe even when a filter is
    /// active.
    private func locate(
        _ object: RuntimeObject,
        in viewModels: [SidebarRuntimeObjectCellViewModel]
    ) -> SidebarRuntimeObjectCellViewModel? {
        for viewModel in viewModels {
            if viewModel.runtimeObject == object { return viewModel }
            if let matchedViewModel = locate(object, in: viewModel.children) {
                return matchedViewModel
            }
        }
        return nil
    }

    func buildRuntimeObjects() async throws -> [RuntimeObject] {
        []
    }

    func buildRuntimeObjectsStream() -> AsyncThrowingStream<RuntimeObjectsLoadingEvent, Error> {
        AsyncThrowingStream { continuation in
            Task { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                do {
                    let objects = try await self.buildRuntimeObjects()
                    continuation.yield(.completed(objects))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Load now: the user's own load, which the Report's Manual Loading records (proposal
    /// `editor-jump-bar`).
    private func tryLoadImage() {
        Task { @MainActor in
            do {
                loadState = .loading
                let runtimeEngine = runtimeEngine
                let imagePath = imagePath
                try await documentState.recordingManualLoad(ofImageAt: imagePath) { reportProgress in
                    try await runtimeEngine.loadImageForUser(at: imagePath, reportProgress: reportProgress)
                }
                loadState = .loaded

            } catch {
                loadState = .loadError(error)
            }
        }
    }
}

extension RuntimeImageLoadState: @retroactive Equatable {
    public static func == (leftState: RuntimeViewerCore.RuntimeImageLoadState, rightState: RuntimeViewerCore.RuntimeImageLoadState) -> Bool {
        switch (leftState, rightState) {
        case (.unknown, .unknown): return true
        case (.loaded, .loaded): return true
        case (.loading, .loading): return true
        case (.notLoaded, .notLoaded): return true
        case (.loadError, .loadError): return true
        default: return false
        }
    }
}
