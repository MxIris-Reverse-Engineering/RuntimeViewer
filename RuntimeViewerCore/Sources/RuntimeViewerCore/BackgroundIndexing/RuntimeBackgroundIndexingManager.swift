import Foundation
import DequeModule
import RuntimeViewerCommunication

public actor RuntimeBackgroundIndexingManager {
    struct BatchState {
        var batch: RuntimeIndexingBatch
        /// Where the batch stands among the others by start time, so a late
        /// subscriber of `events` hears about the active ones in the order
        /// they started.
        var startOrder: UInt64
        var drivingTask: Task<Void, Never>?
        var priorityBoostPaths: Set<String> = []
        /// The batch loads its images in the serving process, borrowed ones
        /// included; see `indexInServingProcess(imagePaths:reason:)`.
        var loadsInServingProcess = false
        /// The images of a `.search` batch that keep their index: the roots
        /// it was asked for — of a batch run for a borrower, the borrower's
        /// roots among the images handed over.
        var indexKeepingImagePaths: Set<String> = []
    }

    /// A batch waiting for its turn to start one more background load.
    private struct BackgroundLoadSlotWaiter {
        let identifier: UInt64
        let continuation: CheckedContinuation<Void, any Error>
    }

    /// `unowned` because the engine owns this manager
    /// (`RuntimeEngine.backgroundIndexingManager`); a strong back-reference
    /// would form a retain cycle that leaks engine + manager + section caches
    /// on every source switch.
    private unowned let engine: any RuntimeBackgroundIndexingEngineRepresenting

    /// One continuation per subscriber of `events`, by subscription.
    private var eventSubscribers: [UInt64: AsyncStream<RuntimeIndexingEvent>.Continuation] = [:]

    private var nextEventSubscriberIdentifier: UInt64 = 0

    private var activeBatches: [RuntimeIndexingBatchID: BatchState] = [:]

    private var nextBatchStartOrder: UInt64 = 0

    /// How many background loads may run at once, counted across every batch.
    ///
    /// Settings describe Max Concurrent Tasks as one limit for all background
    /// indexing, and each "always index" entry is a batch of its own, so a
    /// limit counted per batch let five entries build five images at once
    /// whatever the setting said. Several builds in one process slow each
    /// other down — and slow the image the user opens alongside them, which
    /// QoS cannot help with (proposal background-indexing-yields-to-foreground).
    /// Every `startBatch` passes the current setting, so the latest call's
    /// value is the one in force.
    private var backgroundLoadLimit = 1

    private var runningBackgroundLoadCount = 0

    /// Image loads the engine is running for the user rather than for this
    /// manager. While any is in flight, no new background load starts; the
    /// ones already running are left to finish. Read by tests.
    private(set) var foregroundLoadCount = 0

    private var backgroundLoadSlotWaiters: Deque<BackgroundLoadSlotWaiter> = []

    private var nextBackgroundLoadSlotWaiterIdentifier: UInt64 = 0

    /// The indexing events from now on, for one subscriber.
    ///
    /// Every access subscribes anew and returns a stream of its own, and every
    /// subscriber receives every event. The stream opens with a
    /// `.batchStarted` for each batch already under way, carrying its items as
    /// they stand, so a subscriber that arrives mid-batch still sees that batch
    /// through. It finishes when the manager goes away; cancelling the task
    /// that reads it ends the subscription.
    ///
    /// This used to be one stream handed to every caller. An `AsyncStream`
    /// read by several tasks gives each element to exactly one of them, so a
    /// second listener split the events with the first: next to the
    /// document's indexing coordinator, the Find corpus coordinator heard no
    /// image finish and built no corpus, while the indexing coordinator missed
    /// every "batch finished" and kept finished batches under Active.
    public var events: AsyncStream<RuntimeIndexingEvent> {
        let (stream, continuation) = AsyncStream<RuntimeIndexingEvent>.makeStream()
        let identifier = nextEventSubscriberIdentifier
        nextEventSubscriberIdentifier &+= 1
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { await self.removeEventSubscriber(identifier) }
        }
        for state in activeBatches.values.sorted(by: { $0.startOrder < $1.startOrder }) {
            continuation.yield(.batchStarted(state.batch))
        }
        eventSubscribers[identifier] = continuation
        return stream
    }

    init(engine: any RuntimeBackgroundIndexingEngineRepresenting) {
        self.engine = engine
    }

    deinit {
        for continuation in eventSubscribers.values {
            continuation.finish()
        }
    }

    private func removeEventSubscriber(_ identifier: UInt64) {
        eventSubscribers[identifier] = nil
    }

    private func emit(_ event: RuntimeIndexingEvent) {
        for continuation in eventSubscribers.values {
            continuation.yield(event)
        }
    }

    public func currentBatches() -> [RuntimeIndexingBatch] {
        activeBatches.values.map(\.batch)
    }

    public func cancelBatch(_ id: RuntimeIndexingBatchID) {
        guard let state = activeBatches[id] else { return }
        activeBatches[id]?.batch.isCancelled = true
        state.drivingTask?.cancel()
        // The driving task's finalize() will emit .batchCancelled.
    }

    public func cancelAllBatches() {
        let ids = Array(activeBatches.keys)
        for id in ids {
            cancelBatch(id)
        }
    }

    /// Cancels every active batch whose `RuntimeIndexingBatch` matches the
    /// supplied predicate. Used by the coordinator when the user disables a
    /// single sub-mode (Heuristic / Custom) so that the other sub-mode's
    /// in-flight batches keep running.
    public func cancelBatches(matching predicate: @Sendable (RuntimeIndexingBatch) -> Bool) {
        let ids = activeBatches.compactMap { id, state in
            predicate(state.batch) ? id : nil
        }
        for id in ids {
            cancelBatch(id)
        }
    }

    /// Best-effort priority boost for `imagePath` inside any active batch.
    ///
    /// Items currently in `.pending` state are marked with `hasPriorityBoost`
    /// and inserted into the batch's `priorityBoostPaths` set, which
    /// `popNextPrioritizedPath` consults so the next free slot dispatches
    /// the boosted item ahead of FIFO order.
    ///
    /// Items already dispatched (`.running`) or already terminal
    /// (`.completed` / `.failed` / `.cancelled`) are silent no-ops —
    /// `prioritize` cannot preempt running tasks. Items that have been
    /// removed from `runBatch`'s local pending array (i.e. about to dispatch)
    /// will also miss the boost; the contract is "boosts items that haven't
    /// been picked yet."
    ///
    /// Each successful boost emits `.taskPrioritized(batchID:path:)`. Tested
    /// for event emission (not load order, which depends on scheduler timing)
    /// by `prioritizeEmitsTaskPrioritizedEvent`.
    public func prioritize(imagePath: String) {
        for (id, var state) in activeBatches {
            if let itemIndex = state.batch.items.firstIndex(where: {
                $0.id == imagePath && $0.state == .pending
            }) {
                state.batch.items[itemIndex].hasPriorityBoost = true
                state.priorityBoostPaths.insert(imagePath)
                activeBatches[id] = state
                emit(.taskPrioritized(batchID: id, path: imagePath))
            }
        }
    }

    /// Starts indexing `rootImagePath` and its dependencies down to `depth`.
    ///
    /// A batch already under way for the same root is not started twice: its
    /// identifier comes back instead. A root found to be indexed already
    /// leaves an `.index` batch nothing to do — its walk does not look past an
    /// indexed image — so no batch is started: nothing is announced, the engine is not
    /// reloaded, and `nil` comes back. Every document on an engine hears every
    /// batch, so such a batch used to land in each one's Report as a row of 0
    /// images whenever the rows were dispatched again — a second window
    /// opening on the engine among those times — and each one's end reloaded
    /// the engine.
    ///
    /// `maxConcurrency` is the Max Concurrent Tasks setting and bounds the
    /// background loads of every batch together, not of this one alone; the
    /// value passed last is the one in force. Lowering it lets running loads
    /// finish and holds new ones back until the count is under it.
    ///
    /// `mode` says what the batch does with each image: `.index` loads and
    /// indexes it, `.search` prepares it for search, the root keeping its
    /// index — and then the walk goes on below an indexed image, and the
    /// batch is started for a root already searchable and indexed whenever
    /// something below it is not. A batch under way for the root is handed
    /// back whatever its mode.
    public func startBatch(
        rootImagePath: String,
        depth: Int,
        maxConcurrency: Int,
        reason: RuntimeIndexingBatchReason,
        mode: RuntimeIndexingBatchMode = .index
    ) async -> RuntimeIndexingBatchID? {
        backgroundLoadLimit = max(1, maxConcurrency)
        grantBackgroundLoadSlots()

        // Dedup before doing any expansion work. Real-world trigger:
        // `documentDidOpen` dispatches `.appLaunch` on the main executable
        // and the user simultaneously toggles the master switch off / on,
        // causing `handleSettingsChange` to dispatch a second batch on the
        // same root with `.settingsEnabled`. Two concurrent batches on the
        // same root would duplicate work and race for the same section
        // caches.
        //
        // We dedup by `rootImagePath` only — `reason` is intentionally
        // ignored so `.appLaunch` ↔ `.settingsEnabled` (which have different
        // discriminants) collapse together. Callers that want a fresh batch
        // must wait for the previous one to finish.
        if let existingId = findActiveBatchID(forRootImagePath: rootImagePath) {
            return existingId
        }

        let walkMode = effectiveMode(mode)
        let graph = await expandDependencyGraph(roots: [RuntimeIndexingBatchRoot(imagePath: rootImagePath, depth: depth)], mode: walkMode, indexKeepingImagePaths: [rootImagePath])

        // Re-check after the suspension: actor reentrancy means another
        // `startBatch` call for the same root could have raced us through
        // its own `expandDependencyGraph`. The check + insert below is
        // atomic on the actor (no awaits between them) so the loser of the
        // race always sees the winner's insertion.
        //
        // Both racers run a full BFS before this second check — we
        // intentionally don't hold the actor across BFS so cancel/prioritize
        // remain responsive. The loser's BFS work is discarded; concurrent
        // triggers (`documentDidOpen` + dyld add-image notification firing
        // for the same path) are infrequent enough that this is the right
        // trade-off versus serializing all batches behind one in-flight BFS.
        if let existingId = findActiveBatchID(forRootImagePath: rootImagePath) {
            return existingId
        }

        // The borrowed images the walk reached are their owners' to index.
        let items = await handingOverBorrowedImages(of: graph, rootImagePaths: [rootImagePath], maxConcurrency: maxConcurrency, reason: reason, mode: mode)
        if let existingId = findActiveBatchID(forRootImagePath: rootImagePath) {
            return existingId
        }

        guard Self.givesWork(items, toBatchIn: walkMode) else { return nil }

        return launchBatch(rootImagePath: rootImagePath, depth: depth, reason: reason, mode: walkMode, items: items, indexKeepingImagePaths: [rootImagePath])
    }

    /// Starts indexing several roots, each with its own depth, as one batch —
    /// what an engine that borrows shared cache images hands this manager,
    /// its engine being their owner. A root or an image another batch is
    /// indexing already is left to that batch, so the borrowers of one image
    /// never index it twice at once — unless the image is to keep its index
    /// and that batch no longer can leave it indexed; `nil` comes back when
    /// nothing is left.
    /// The batch is listed under the first root that is left. Every root of a
    /// `.search` batch keeps its index.
    public func startBatch(
        roots: [RuntimeIndexingBatchRoot],
        maxConcurrency: Int,
        reason: RuntimeIndexingBatchReason,
        mode: RuntimeIndexingBatchMode = .index
    ) async -> RuntimeIndexingBatchID? {
        await startBatch(roots: roots, maxConcurrency: maxConcurrency, reason: reason, mode: mode, indexKeepingImagePaths: Set(roots.map(\.imagePath)))
    }

    /// `startBatch(roots:maxConcurrency:reason:mode:)` keeping the index of
    /// `indexKeepingImagePaths` only: an owner runs the images a borrower's
    /// walk handed over as roots, and only the borrower's own roots among
    /// them keep their index. Tests use it in place of a root a test process
    /// cannot load, such as an app's main executable: the libraries it links
    /// directly are passed as roots that keep no index, as its dependencies.
    func startBatch(
        roots: [RuntimeIndexingBatchRoot],
        maxConcurrency: Int,
        reason: RuntimeIndexingBatchReason,
        mode: RuntimeIndexingBatchMode,
        indexKeepingImagePaths: Set<String>
    ) async -> RuntimeIndexingBatchID? {
        backgroundLoadLimit = max(1, maxConcurrency)
        grantBackgroundLoadSlots()

        let remainingRoots = roots.filter { !isUnderWay($0.imagePath, keepingIndex: indexKeepingImagePaths.contains($0.imagePath)) }
        guard let firstRoot = remainingRoots.first else { return nil }
        let walkMode = effectiveMode(mode)
        let graph = await expandDependencyGraph(roots: remainingRoots, mode: walkMode, indexKeepingImagePaths: indexKeepingImagePaths)
        let handedOverItems = await handingOverBorrowedImages(of: graph, rootImagePaths: indexKeepingImagePaths, maxConcurrency: maxConcurrency, reason: reason, mode: mode)
        // Re-read after the suspensions: a batch started meanwhile may have
        // taken some of the images.
        let items = handedOverItems.filter { $0.state.isTerminal || !isUnderWay($0.id, keepingIndex: indexKeepingImagePaths.contains($0.id)) }
        guard Self.givesWork(items, toBatchIn: walkMode) else { return nil }
        return launchBatch(rootImagePath: firstRoot.imagePath, depth: remainingRoots.map(\.depth).max() ?? 0, reason: reason, mode: walkMode, items: items, indexKeepingImagePaths: indexKeepingImagePaths)
    }

    /// Whether `items` give a batch in `mode` anything to do. A search walk
    /// goes on below every prepared image, so on each dispatch it lists again
    /// the dependencies it cannot resolve or open, as failed: a search batch
    /// of failed items only — a root with everything in reach prepared — is
    /// not started, as an index batch is not for an indexed root, whose walk
    /// stops there. Failed items go along with any image still to run.
    private static func givesWork(_ items: [RuntimeIndexingTaskItem], toBatchIn mode: RuntimeIndexingBatchMode) -> Bool {
        guard case .search = mode else { return !items.isEmpty }
        return items.contains { !$0.state.isTerminal }
    }

    /// `mode` as this manager's engine can run it: a search batch on an engine
    /// whose serving process cannot prepare images for search indexes them,
    /// and walks the way an index batch does.
    private func effectiveMode(_ mode: RuntimeIndexingBatchMode) -> RuntimeIndexingBatchMode {
        guard case .search = mode, !engine.preparesImagesForSearch else { return mode }
        return .index
    }

    /// Whether an active batch is indexing `imagePath` already, as its root or
    /// as an image still to load — and, when `keepsIndex` is true, will leave
    /// it indexed.
    ///
    /// A search batch that has the image as a dependency not started yet is
    /// told to keep its index, and so takes it. One already preparing it
    /// without keeping the index, or done with it, does not count: the image
    /// is run again in a batch that keeps it, whose preparation records it as
    /// keeping its index before loading — so the other preparation leaves the
    /// index alone, or the new one builds it again. An owner meets this when a
    /// borrower hands over, as a root keeping its index, an image a search
    /// batch of the owner's reached as a dependency.
    private func isUnderWay(_ imagePath: String, keepingIndex keepsIndex: Bool) -> Bool {
        for (identifier, state) in activeBatches where !state.batch.isFinished && !state.batch.isCancelled {
            let unfinishedItem = state.batch.items.first { $0.id == imagePath && !$0.state.isTerminal }
            guard state.batch.rootImagePath == imagePath || unfinishedItem != nil else { continue }
            guard keepsIndex, !Self.keepsIndex(of: imagePath, in: state) else { return true }
            if unfinishedItem?.state == .pending {
                activeBatches[identifier]?.indexKeepingImagePaths.insert(imagePath)
                return true
            }
        }
        return false
    }

    /// Whether the batch of `state` leaves `imagePath` indexed once it has run
    /// it: an index batch always, a search batch when the image keeps its
    /// index there.
    private static func keepsIndex(of imagePath: String, in state: BatchState) -> Bool {
        switch state.batch.mode {
        case .index:
            true
        case .search(_, let keepsDependencyIndexes):
            keepsDependencyIndexes || state.indexKeepingImagePaths.contains(imagePath)
        }
    }

    /// `graph`'s items, the borrowed images still to load taken out and
    /// handed to their owners' indexing — one batch per owner, each image with
    /// the depth the walk still had to go below it, under the reason this
    /// batch has, marked as borrowed by this engine. An owner walks below
    /// them itself: its process can read the dependencies of an image the
    /// serving process here never loaded.
    ///
    /// They go over in the `mode` this batch was asked for — `.search` even
    /// when this engine runs it as `.index`, the owner's process preparing
    /// images for search where this one cannot — and the ones among
    /// `rootImagePaths` keep their index there, as they would have here.
    private func handingOverBorrowedImages(
        of graph: DependencyGraph,
        rootImagePaths: Set<String>,
        maxConcurrency: Int,
        reason: RuntimeIndexingBatchReason,
        mode: RuntimeIndexingBatchMode
    ) async -> [RuntimeIndexingTaskItem] {
        var keptItems: [RuntimeIndexingTaskItem] = []
        var handOvers: [ObjectIdentifier: (manager: RuntimeBackgroundIndexingManager, roots: [RuntimeIndexingBatchRoot])] = [:]
        for item in graph.items {
            guard item.state == .pending, let ownerManager = await engine.ownerBackgroundIndexingManager(forImageAt: item.id) else {
                keptItems.append(item)
                continue
            }
            let root = RuntimeIndexingBatchRoot(imagePath: item.id, depth: graph.remainingDepthsByImagePath[item.id] ?? 0)
            handOvers[ObjectIdentifier(ownerManager), default: (ownerManager, [])].roots.append(root)
        }
        guard !handOvers.isEmpty else { return keptItems }
        await engine.recordHandedOverImages(handOvers.values.flatMap { $0.roots.map(\.imagePath) })
        let borrowedReason = RuntimeIndexingBatchReason.borrowed(borrowerName: engine.borrowerName, reason: reason)
        for handOver in handOvers.values {
            let handedOverRootImagePaths = Set(handOver.roots.map(\.imagePath)).intersection(rootImagePaths)
            _ = await handOver.manager.startBatch(roots: handOver.roots, maxConcurrency: maxConcurrency, reason: borrowedReason, mode: mode, indexKeepingImagePaths: handedOverRootImagePaths)
        }
        return keptItems
    }

    /// Indexes `imagePaths` in the process that serves this manager's engine,
    /// as one batch with no walk, and returns once the batch has ended: the
    /// shared cache images the engine borrows are loaded there too, where
    /// every other batch hands them to their owner. What a specialization of
    /// the engine's own types runs first, its candidates being the types that
    /// process has indexed.
    func indexInServingProcess(imagePaths: [String], reason: RuntimeIndexingBatchReason) async {
        var seenImagePaths: Set<String> = []
        let items = imagePaths
            .filter { seenImagePaths.insert($0).inserted }
            .map { RuntimeIndexingTaskItem(id: $0, resolvedPath: $0, state: .pending, hasPriorityBoost: false) }
        guard let firstItem = items.first else { return }
        let id = launchBatch(rootImagePath: firstItem.id, depth: 0, reason: reason, mode: .index, items: items, loadsInServingProcess: true)
        await activeBatches[id]?.drivingTask?.value
    }

    private func launchBatch(
        rootImagePath: String,
        depth: Int,
        reason: RuntimeIndexingBatchReason,
        mode: RuntimeIndexingBatchMode,
        items: [RuntimeIndexingTaskItem],
        indexKeepingImagePaths: Set<String> = [],
        loadsInServingProcess: Bool = false
    ) -> RuntimeIndexingBatchID {
        let id = RuntimeIndexingBatchID()
        let batch = RuntimeIndexingBatch(
            id: id, rootImagePath: rootImagePath, depth: depth,
            reason: reason, items: items,
            isCancelled: false, isFinished: false,
            mode: mode
        )
        let state = BatchState(batch: batch, startOrder: nextBatchStartOrder, loadsInServingProcess: loadsInServingProcess, indexKeepingImagePaths: indexKeepingImagePaths)
        nextBatchStartOrder &+= 1
        activeBatches[id] = state
        emit(.batchStarted(batch))

        // Read while the caller holds the engine, and kept by the driving task
        // for the batch's life: `engine` is `unowned`, and a cancelled batch —
        // the last document leaving an engine cancels every batch on it — can
        // end after nothing else holds that engine.
        let engine = self.engine

        // `.utility` so the kernel's QoS-aware scheduler lets the main thread
        // preempt indexing work during user interaction. Without an explicit
        // priority this task inherits the caller's (`@MainActor` coordinator
        // → `.userInitiated`), which puts indexing in the same QoS band as
        // window-drag CGS round-trips and CA Transaction commits — observable
        // as titlebar-drag jank while indexing runs. `.utility` keeps the
        // semantics ("user knows it's running") without competing with
        // interactive work.
        let drivingTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.runBatch(id: id)
            // The engine re-reads its data once per batch, here rather than in
            // each subscriber: every document on the engine hears every event,
            // and each asking for its own reload made N windows reload the
            // engine N times, every reload reaching all N. A task of its own,
            // so a cancelled batch — which still indexed what it got through —
            // does not hand its cancellation to a forwarded reload.
            Task {
                await engine.reloadDataAfterBackgroundIndexing()
            }
        }
        activeBatches[id]?.drivingTask = drivingTask
        return id
    }

    /// The batch under way for `rootImagePath` that a request for the root can
    /// share, if there is one.
    ///
    /// A cancelled batch is on its way out, however long its last load still
    /// takes, so a request for its root starts a batch of its own. Handing it
    /// back gave a dispatch made straight after the cancellation — the last
    /// document leaving an engine and another coming onto it, Always Index
    /// switched off and on — a batch about to end cancelled, and the row
    /// counted as dispatched, so nothing indexed it again.
    private func findActiveBatchID(forRootImagePath rootImagePath: String)
        -> RuntimeIndexingBatchID? {
        activeBatches.first { _, state in
            !state.batch.isFinished && !state.batch.isCancelled && state.batch.rootImagePath == rootImagePath
        }?.key
    }

    /// What a walk found: the items of the batch, and how many levels the walk
    /// still had to go below each image it listed — what an owner handed one
    /// of them walks below it.
    struct DependencyGraph {
        var items: [RuntimeIndexingTaskItem] = []
        var remainingDepthsByImagePath: [String: Int] = [:]
    }

    func expandDependencyGraph(rootPath: String, depth: Int, mode: RuntimeIndexingBatchMode = .index)
        async -> [RuntimeIndexingTaskItem] {
        await expandDependencyGraph(roots: [RuntimeIndexingBatchRoot(imagePath: rootPath, depth: depth)], mode: mode, indexKeepingImagePaths: [rootPath]).items
    }

    /// The walk from every root at once, one visited set for all of them.
    ///
    /// Two kinds of image are walked unlike the rest. A borrowed image this
    /// process cannot open — a shared cache image its serving process never
    /// loaded — is listed all the same, for its owner to load, and not walked
    /// below: there is nothing here to read its dependencies from, and the
    /// owner walks them. A root of the shared cache no process loaded yet — an
    /// Always Index row now resolves against every shared cache image — is
    /// loaded before its dependencies are read, when it has any to follow.
    ///
    /// An `.index` walk stops at an image indexed already, below which
    /// everything was indexed with it. A `.search` walk goes through indexed
    /// images — indexed is not searchable — and leaves out an image already
    /// searchable under its transformer while still walking below it: what
    /// lies below was not necessarily made searchable with it. An image among
    /// `indexKeepingImagePaths` — a root that keeps its index — is left out
    /// only when it is indexed too, or it would stay without the index its
    /// batch promises: its corpus is read back on a later launch, its index
    /// is not. A borrowed image is listed whether or not it is searchable,
    /// for its owner's walk to decide, and to go below it where this process
    /// cannot.
    func expandDependencyGraph(
        roots: [RuntimeIndexingBatchRoot],
        mode: RuntimeIndexingBatchMode = .index,
        indexKeepingImagePaths: Set<String>
    ) async -> DependencyGraph {
        let searchTransformer: Transformer.Configuration? = if case .search(let transformer, _) = mode { transformer } else { nil }
        var visited: Set<String> = []
        var graph = DependencyGraph()
        let rootPaths = Set(roots.map(\.imagePath))
        // Fetch `mainExecutablePath` once at BFS entry and thread it through
        // every `dependencies(for:...)` call below. Without this, a 50-image
        // graph triggers 50 redundant calls (50 XPC / TCP round-trips on a
        // remote source). `try?` falls back to "" — `DylibPathResolver`
        // handles an empty `mainExecutablePath` by failing `@executable_path`
        // resolution, which mirrors a missing-host behavior anyway.
        let mainExecutablePath = (try? await engine.mainExecutablePath()) ?? ""
        // `ancestorRpaths` carries the LC_RPATH entries collected from every
        // loader walking up the chain to `rootPath`. dyld combines these with
        // the visited image's own LC_RPATH when resolving `@rpath/...`, so a
        // child framework with no LC_RPATH still resolves siblings via the
        // host's rpath. Root starts with `[]` and each level appends the
        // current image's own rpaths before descending. We don't dedup —
        // dyld doesn't either, and order matters for first-match resolution.
        //
        // `Deque` (swift-collections) gives O(1) `popFirst()`; `Array.removeFirst()`
        // is O(n) and would make a deep BFS quadratic.
        var frontier: Deque<(path: String, remainingDepth: Int, ancestorRpaths: [String])> =
            Deque(roots.map { ($0.imagePath, $0.depth, []) })

        while let (path, remainingDepth, ancestorRpaths) = frontier.popFirst() {
            guard visited.insert(path).inserted else { continue }

            // `try?` — if the engine errors out (e.g. remote XPC drops mid-batch),
            // treat the image as unindexed; loadImageForBackgroundIndexing will
            // surface a real failure later. This matches Evolution 0002 Alt D:
            // failure ≠ indexed.
            if searchTransformer == nil, (try? await engine.isImageIndexed(path: path)) == true { continue }

            let isRoot = rootPaths.contains(path)
            // Non-root paths that can't be opened as MachO go straight to
            // `.failed` and don't recurse — saves a wasted dlopen attempt later.
            // Root is always represented so that the batch has at least one item.
            if !isRoot {
                let canOpen = await engine.canOpenImage(at: path)
                if !canOpen {
                    if await engine.ownerBackgroundIndexingManager(forImageAt: path) != nil {
                        graph.items.append(.init(id: path, resolvedPath: path,
                                                 state: .pending, hasPriorityBoost: false))
                        graph.remainingDepthsByImagePath[path] = remainingDepth
                    } else {
                        graph.items.append(.init(id: path, resolvedPath: path,
                                                 state: .failed(message: "cannot open MachOImage"),
                                                 hasPriorityBoost: false))
                    }
                    continue
                }
            }

            if let searchTransformer, await isPrepared(path, transformer: searchTransformer, keepsIndex: indexKeepingImagePaths.contains(path)) {
                // Prepared already: no item, but its dependencies are walked.
            } else {
                graph.items.append(.init(id: path, resolvedPath: path,
                                         state: .pending, hasPriorityBoost: false))
                graph.remainingDepthsByImagePath[path] = remainingDepth
            }
            guard remainingDepth > 0 else { continue }

            if isRoot, engine.isOwnedSharedCacheImage(path), !(await engine.canOpenImage(at: path)) {
                // Borrowed: the owner it is handed to walks it. Kept: load it
                // now, or its dependencies cannot be read.
                if await engine.ownerBackgroundIndexingManager(forImageAt: path) != nil { continue }
                guard (try? await engine.loadImageForBackgroundIndexing(at: path)) != nil else { continue }
            }

            // `try?` — if dependency lookup fails, treat as no deps; the path
            // itself is still pending and will be retried on next batch.
            let deps = (try? await engine.dependencies(
                for: path,
                ancestorRpaths: ancestorRpaths,
                mainExecutablePath: mainExecutablePath
            )) ?? []
            // Pre-compute the ancestor list for the next level once. Failing
            // this lookup degrades the next level to "no inherited rpaths",
            // matching the `try?` failure-mode of `dependencies`/`isImageIndexed`.
            let ownRpaths = (try? await engine.rpaths(for: path)) ?? []
            let descendantAncestors = ancestorRpaths + ownRpaths
            for dep in deps {
                if let resolved = dep.resolvedPath {
                    if !visited.contains(resolved) {
                        frontier.append((resolved, remainingDepth - 1, descendantAncestors))
                    }
                } else {
                    if visited.insert(dep.installName).inserted {
                        graph.items.append(.init(id: dep.installName, resolvedPath: nil,
                                                 state: .failed(message: "path unresolved"),
                                                 hasPriorityBoost: false))
                    }
                }
            }
        }
        return graph
    }

    /// Whether a search walk leaves `path` out: searchable under `transformer`,
    /// indexed too when it keeps its index, and not borrowed. A borrowed image
    /// goes to its owner, whose walk decides — and goes below it.
    private func isPrepared(_ path: String, transformer: Transformer.Configuration, keepsIndex: Bool) async -> Bool {
        guard await engine.ownerBackgroundIndexingManager(forImageAt: path) == nil else { return false }
        // `try?`: an image whose answer fails is prepared, which reads its
        // corpus back when there is one, and indexes it when it keeps its
        // index.
        guard (try? await engine.isImageSearchable(path: path, transformer: transformer)) == true else { return false }
        guard keepsIndex else { return true }
        return (try? await engine.isImageIndexed(path: path)) == true
    }

    private func runBatch(id: RuntimeIndexingBatchID) async {
        guard let startState = activeBatches[id] else { return }

        // Pending paths in FIFO order, skipping already-terminal items.
        var pending = startState.batch.items
            .filter { !$0.state.isTerminal }
            .map(\.id)

        if pending.isEmpty {
            finalize(id: id, cancelled: false)
            return
        }

        var wasCancelled = false

        await withTaskGroup(of: Void.self) { group in
            while !pending.isEmpty {
                // Take the slot before choosing the path: a wait can be long
                // (a foreground load holds every new start back), and a
                // `prioritize` that lands during it should still decide what
                // goes next.
                do {
                    try await acquireBackgroundLoadSlot()
                } catch {
                    wasCancelled = true
                    break
                }
                if Task.isCancelled {
                    releaseBackgroundLoadSlot()
                    wasCancelled = true
                    break
                }
                let path = popNextPrioritizedPath(batchID: id, pending: &pending)
                // Mirror the parent driving task's `.utility` priority: child
                // tasks inherit the parent here, but spelling it out makes the
                // QoS contract explicit and guards against future changes that
                // might wrap `runBatch` in a higher-priority Task.
                group.addTask(priority: .utility) { [weak self] in
                    guard let self else { return }
                    await runSingleIndex(batchID: id, path: path)
                    await releaseBackgroundLoadSlot()
                }
            }
            // No `group.waitForAll()`: the group awaits its remaining children
            // before `withTaskGroup` returns. `waitForAll()` is emitted into this
            // module and calls `awaitAllRemainingTasks(isolation:)` through a back
            // deployment thunk whatever this module's deployment target is, a
            // thunk the -O third-party packages define too; in a Debug build the
            // linker could pair this module's -Onone thunk code with their smaller
            // context size (proposal debug-concurrency-thunk-deployment-floor).
        }
        finalize(id: id, cancelled: wasCancelled || Task.isCancelled)
    }

    // MARK: - Background load slots

    /// Called by the engine when it starts an image load for the user.
    func foregroundLoadDidBegin() {
        foregroundLoadCount += 1
    }

    /// Called by the engine when an image load for the user ends, however it ends.
    func foregroundLoadDidEnd() {
        foregroundLoadCount = max(0, foregroundLoadCount - 1)
        grantBackgroundLoadSlots()
    }

    private var canStartBackgroundLoad: Bool {
        foregroundLoadCount == 0 && runningBackgroundLoadCount < backgroundLoadLimit
    }

    /// Waits until one more background load may start, and counts it as running.
    ///
    /// Waiters are served first come, first served, so batches take turns.
    /// Throws `CancellationError` if the waiting task is cancelled first; a
    /// slot granted to a task that is cancelled afterwards is the caller's to
    /// release.
    private func acquireBackgroundLoadSlot() async throws {
        try Task.checkCancellation()
        if backgroundLoadSlotWaiters.isEmpty, canStartBackgroundLoad {
            runningBackgroundLoadCount += 1
            return
        }
        let identifier = nextBackgroundLoadSlotWaiterIdentifier
        nextBackgroundLoadSlotWaiterIdentifier &+= 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                backgroundLoadSlotWaiters.append(BackgroundLoadSlotWaiter(identifier: identifier, continuation: continuation))
            }
        } onCancel: {
            // Runs on the cancelling thread; the hop cannot overtake the
            // append above, which happens before this actor is released.
            Task { await self.cancelBackgroundLoadSlotWaiter(identifier) }
        }
    }

    private func releaseBackgroundLoadSlot() {
        runningBackgroundLoadCount -= 1
        grantBackgroundLoadSlots()
    }

    private func grantBackgroundLoadSlots() {
        while canStartBackgroundLoad, let waiter = backgroundLoadSlotWaiters.popFirst() {
            runningBackgroundLoadCount += 1
            waiter.continuation.resume()
        }
    }

    private func cancelBackgroundLoadSlotWaiter(_ identifier: UInt64) {
        guard let waiterIndex = backgroundLoadSlotWaiters.firstIndex(where: { $0.identifier == identifier }) else { return }
        let waiter = backgroundLoadSlotWaiters.remove(at: waiterIndex)
        waiter.continuation.resume(throwing: CancellationError())
    }

    /// Selects the next path to dispatch. Priority-boosted paths jump to the head.
    private func popNextPrioritizedPath(
        batchID: RuntimeIndexingBatchID, pending: inout [String]
    ) -> String {
        if let state = activeBatches[batchID],
           let boostedPendingIndex = pending.firstIndex(where: { state.priorityBoostPaths.contains($0) }) {
            return pending.remove(at: boostedPendingIndex)
        }
        return pending.removeFirst()
    }

    private func runSingleIndex(batchID: RuntimeIndexingBatchID, path: String) async {
        updateItemState(batchID: batchID, path: path, state: .running)
        emit(.taskStarted(batchID: batchID, path: path))
        do {
            try Task.checkCancellation()
            let state = activeBatches[batchID]
            if state?.loadsInServingProcess == true {
                try await engine.loadImageForBackgroundIndexingInServingProcess(at: path)
            } else if case .search(let transformer, let keepsDependencyIndexes)? = state?.batch.mode, engine.preparesImagesForSearch {
                let keepsIndex = keepsDependencyIndexes || state?.indexKeepingImagePaths.contains(path) == true
                _ = try await engine.prepareImageForSearch(at: path, transformer: transformer, keepsIndex: keepsIndex)
            } else {
                try await engine.loadImageForBackgroundIndexing(at: path)
            }
            updateItemState(batchID: batchID, path: path, state: .completed)
            emit(.taskFinished(batchID: batchID, path: path,
                               result: .completed))
        } catch is CancellationError {
            updateItemState(batchID: batchID, path: path, state: .cancelled)
        } catch where RuntimeConnectionError.isLostConnection(error) {
            // Not a failed image: the connection under the load went away —
            // the serving process exited, the peer closed its end. Every image
            // still to load would fail the same way, so the batch stops here and
            // ends cancelled, as an engine swap ends it.
            updateItemState(batchID: batchID, path: path, state: .cancelled)
            cancelBatch(batchID)
        } catch {
            let state: RuntimeIndexingTaskState =
                .failed(message: error.localizedDescription)
            updateItemState(batchID: batchID, path: path, state: state)
            emit(.taskFinished(batchID: batchID, path: path,
                               result: state))
        }
    }

    private func updateItemState(batchID: RuntimeIndexingBatchID,
                                 path: String,
                                 state: RuntimeIndexingTaskState) {
        guard var batchState = activeBatches[batchID] else { return }
        if let itemIndex = batchState.batch.items.firstIndex(where: { $0.id == path }) {
            batchState.batch.items[itemIndex].state = state
            activeBatches[batchID] = batchState
        }
    }

    private func finalize(id: RuntimeIndexingBatchID, cancelled: Bool) {
        guard var state = activeBatches[id] else { return }
        let effectiveCancel = cancelled || state.batch.isCancelled
        state.batch.isFinished = true
        state.batch.isCancelled = effectiveCancel
        // Mark any still-pending or running items as cancelled so the UI reflects state.
        if effectiveCancel {
            for itemIndex in state.batch.items.indices
                where state.batch.items[itemIndex].state == .pending
                || state.batch.items[itemIndex].state == .running {
                state.batch.items[itemIndex].state = .cancelled
            }
        }
        activeBatches[id] = state
        if effectiveCancel {
            emit(.batchCancelled(state.batch))
        } else {
            emit(.batchFinished(state.batch))
        }
        activeBatches[id] = nil
    }
}
