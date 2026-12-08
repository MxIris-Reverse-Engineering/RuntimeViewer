import Foundation
import RuntimeViewerCore
import RxSwift
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport
@testable import RuntimeViewerSettings

/// What the background indexing coordinator asks of the batches it dispatches (proposal
/// `corpus-first-search-indexing`): while the corpora are on, Heuristic Discovery and the Recursive
/// Always Index rows prepare their images for search under the transformer the corpora are printed
/// with, keeping the dependencies' indexes only when Settings › Indexing says so; every other batch
/// indexes, as batches always did. A transformer change dispatches the batches that prepare for
/// search again, under the new transformer.
///
/// The engines are in-process local ones, which prepare images themselves, so the mode a batch
/// records is the one the coordinator asked for. Heuristic Discovery and the Recursive rows walk
/// to depth 0 — the root alone — unless a test needs a batch that runs for a while.
@Suite("Background indexing batches that prepare images for search", .serialized)
@MainActor
struct RuntimeBackgroundIndexingSearchModeTests {
    private static let libobjc = "libobjc.A.dylib"
    private static let libdispatch = "libdispatch.dylib"
    private static let foundation = "Foundation"

    /// How long a test that proves nothing was dispatched waits: well past the settings
    /// observation's hop to the main actor, which is all a dispatch would wait for.
    private static let dispatchWindow: TimeInterval = 3

    @Test("Heuristic Discovery prepares its images for search while the corpora are on")
    func heuristicBatchIsDispatchedForSearchWhenCorporaAreOn() async throws {
        let engine = try await TestRuntimeEngine.makeConnected(engineID: "RuntimeBackgroundIndexingSearchModeTests.heuristicForSearch")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        environment.settings.search.isCorpusEnabled = true
        Self.enableIndexing(in: environment, heuristic: true, rows: [])
        environment.startBackgroundWork()
        let coordinator = try environment.documentState.joinedIndexingCoordinator()
        defer { withExtendedLifetime((environment, coordinator)) {} }

        let batch = try await Self.batch(in: coordinator) { $0.reason.isHeuristic }

        #expect(batch.mode == .search(transformer: environment.settings.transformer, keepsDependencyIndexes: false))
        Self.close(environment)
        await engine.stop()
    }

    @Test("a Recursive Always Index row prepares its images for search while the corpora are on")
    func recursiveAlwaysIndexRowIsDispatchedForSearchWhenCorporaAreOn() async throws {
        let engine = try await TestRuntimeEngine.makeConnected(engineID: "RuntimeBackgroundIndexingSearchModeTests.recursiveRowForSearch")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        environment.settings.search.isCorpusEnabled = true
        Self.enableIndexing(in: environment, heuristic: false, rows: [Self.row(Self.libobjc, isRecursive: true)])
        environment.startBackgroundWork()
        let coordinator = try environment.documentState.joinedIndexingCoordinator()
        defer { withExtendedLifetime((environment, coordinator)) {} }

        let batch = try await Self.batch(in: coordinator) { $0.reason == .alwaysIndex(identifier: Self.libobjc) }

        #expect(batch.mode == .search(transformer: environment.settings.transformer, keepsDependencyIndexes: false))
        Self.close(environment)
        await engine.stop()
    }

    @Test("with the corpora off, Heuristic Discovery and the Recursive rows index")
    func batchIsDispatchedForIndexingWhenCorporaAreOff() async throws {
        let engine = try await TestRuntimeEngine.makeConnected(engineID: "RuntimeBackgroundIndexingSearchModeTests.corporaOff")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        environment.settings.search.isCorpusEnabled = false
        Self.enableIndexing(in: environment, heuristic: true, rows: [Self.row(Self.libobjc, isRecursive: true)])
        environment.startBackgroundWork()
        let coordinator = try environment.documentState.joinedIndexingCoordinator()
        defer { withExtendedLifetime((environment, coordinator)) {} }

        let heuristicBatch = try await Self.batch(in: coordinator) { $0.reason.isHeuristic }
        let rowBatch = try await Self.batch(in: coordinator) { $0.reason == .alwaysIndex(identifier: Self.libobjc) }

        #expect(heuristicBatch.mode == .index)
        #expect(rowBatch.mode == .index)
        Self.close(environment)
        await engine.stop()
    }

    @Test("an Always Index row that is not Recursive indexes while the corpora are on")
    func nonRecursiveAlwaysIndexRowIsDispatchedForIndexing() async throws {
        let engine = try await TestRuntimeEngine.makeConnected(engineID: "RuntimeBackgroundIndexingSearchModeTests.nonRecursiveRow")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        environment.settings.search.isCorpusEnabled = true
        Self.enableIndexing(in: environment, heuristic: false, rows: [Self.row(Self.libobjc, isRecursive: false)])
        environment.startBackgroundWork()
        let coordinator = try environment.documentState.joinedIndexingCoordinator()
        defer { withExtendedLifetime((environment, coordinator)) {} }

        let batch = try await Self.batch(in: coordinator) { $0.reason == .alwaysIndex(identifier: Self.libobjc) }

        #expect(batch.mode == .index)
        Self.close(environment)
        await engine.stop()
    }

    @Test("a transformer change dispatches the batches that prepare for search again, under the new transformer")
    func transformerChangeRedispatchesSearchBatches() async throws {
        let engine = try await TestRuntimeEngine.makeConnected(engineID: "RuntimeBackgroundIndexingSearchModeTests.transformerChange")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        environment.settings.search.isCorpusEnabled = true
        Self.enableIndexing(in: environment, heuristic: false, rows: [Self.row(Self.libobjc, isRecursive: true)])
        environment.startBackgroundWork()
        let coordinator = try environment.documentState.joinedIndexingCoordinator()
        defer { withExtendedLifetime((environment, coordinator)) {} }
        let firstBatch = try await Self.finishedBatch(in: coordinator) { $0.reason == .alwaysIndex(identifier: Self.libobjc) }
        let firstTransformer = environment.settings.transformer
        #expect(firstBatch.mode == .search(transformer: firstTransformer, keepsDependencyIndexes: false))

        environment.settings.transformer.objc.cType.isEnabled.toggle()
        let editedTransformer = environment.settings.transformer
        #expect(editedTransformer != firstTransformer)

        let redispatchedBatch = try await Self.finishedBatch(in: coordinator) { batch in
            batch.reason == .alwaysIndex(identifier: Self.libobjc)
                && batch.mode == .search(transformer: editedTransformer, keepsDependencyIndexes: false)
        }
        #expect(redispatchedBatch.id != firstBatch.id)
        #expect(!redispatchedBatch.isCancelled)
        Self.close(environment)
        await engine.stop()
    }

    /// The manager hands a request for a root under way the batch running it, whatever its mode,
    /// so a dispatch under the new transformer that did not cancel the old batch first would only
    /// get the old batch back.
    @Test("a transformer change cancels the batch still preparing under the old transformer and starts it again")
    func transformerChangeCancelsTheSearchBatchUnderWay() async throws {
        let engine = try await TestRuntimeEngine.makeConnected(engineID: "RuntimeBackgroundIndexingSearchModeTests.transformerChangeUnderWay")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        environment.settings.search.isCorpusEnabled = true
        Self.enableIndexing(in: environment, heuristic: false, rows: [Self.row(Self.foundation, isRecursive: true)])
        // Foundation and every image it links, prepared one at a time: indexing and printing them
        // takes far longer than the two seconds a transformer edit is left to settle.
        environment.settings.indexing.heuristic.depth = 1
        environment.settings.indexing.maxConcurrency = 1
        environment.startBackgroundWork()
        let coordinator = try environment.documentState.joinedIndexingCoordinator()
        defer { withExtendedLifetime((environment, coordinator)) {} }
        let runningBatch = try #require(
            try await nextValue(from: coordinator.batchesObservable, timeout: 180) { batches in
                batches.contains { $0.reason == .alwaysIndex(identifier: Self.foundation) }
            }
            .first { $0.reason == .alwaysIndex(identifier: Self.foundation) }
        )

        environment.settings.transformer.objc.cType.isEnabled.toggle()
        let editedTransformer = environment.settings.transformer

        let redispatchedBatch = try await Self.batch(in: coordinator) { batch in
            batch.reason == .alwaysIndex(identifier: Self.foundation)
                && batch.mode == .search(transformer: editedTransformer, keepsDependencyIndexes: false)
        }
        #expect(redispatchedBatch.id != runningBatch.id)
        let history = try await nextValue(from: coordinator.historyObservable, timeout: 180) { history in
            history.contains { $0.id == runningBatch.id }
        }
        #expect(history.first { $0.id == runningBatch.id }?.isCancelled == true)
        Self.close(environment)
        await engine.stop()
    }

    /// An engine whose serving process is of another build — an injected process — runs the
    /// batches dispatched for search as index batches, and hands its shared cache images to their
    /// owners for search. A transformer change has to cancel those batches too: a dispatch that got
    /// one back would not hand the images over again under the new transformer. Asked of the
    /// predicate itself: no engine of another build can be made in a test process.
    @Test("a transformer change cancels the batches dispatched for search on the engine, whatever mode they run in, and only search batches under another transformer at an owner")
    func transformerChangeCancelsBatchesDispatchedForSearchWhateverTheirMode() {
        let oldTransformer = Transformer.Configuration()
        var newTransformer = oldTransformer
        newTransformer.objc.cType.isEnabled.toggle()
        let recursiveRows: Set<String> = [Self.foundation]
        func batch(_ reason: RuntimeIndexingBatchReason, _ mode: RuntimeIndexingBatchMode) -> RuntimeIndexingBatch {
            RuntimeIndexingBatch(id: RuntimeIndexingBatchID(), rootImagePath: "/Root", depth: 1, reason: reason, items: [], isCancelled: false, isFinished: false, mode: mode)
        }
        func isCancelled(_ batch: RuntimeIndexingBatch, onThisEngine isOnThisEngine: Bool) -> Bool {
            RuntimeBackgroundIndexingCoordinator.isCancelledOnTransformerChange(batch, transformer: newTransformer, recursiveRowIdentifiers: recursiveRows, isOnThisEngine: isOnThisEngine)
        }
        let oldSearch = RuntimeIndexingBatchMode.search(transformer: oldTransformer, keepsDependencyIndexes: false)
        let newSearch = RuntimeIndexingBatchMode.search(transformer: newTransformer, keepsDependencyIndexes: false)

        // Dispatched for search, run as index batches by an engine of another build.
        #expect(isCancelled(batch(.appLaunch, .index), onThisEngine: true))
        #expect(isCancelled(batch(.settingsEnabled, .index), onThisEngine: true))
        #expect(isCancelled(batch(.alwaysIndex(identifier: Self.foundation), .index), onThisEngine: true))
        // Not dispatched for search: a row that is not Recursive, a borrower's, a specialization's.
        #expect(!isCancelled(batch(.alwaysIndex(identifier: Self.libobjc), .index), onThisEngine: true))
        #expect(!isCancelled(batch(.borrowed(borrowerName: "Finder", reason: .appLaunch), .index), onThisEngine: true))
        #expect(!isCancelled(batch(.specializationCandidates, .index), onThisEngine: true))
        // Search batches, here and at an owner: only those under another transformer.
        #expect(isCancelled(batch(.appLaunch, oldSearch), onThisEngine: true))
        #expect(!isCancelled(batch(.appLaunch, newSearch), onThisEngine: true))
        #expect(isCancelled(batch(.borrowed(borrowerName: "Finder", reason: .appLaunch), oldSearch), onThisEngine: false))
        #expect(!isCancelled(batch(.borrowed(borrowerName: "Finder", reason: .appLaunch), newSearch), onThisEngine: false))
        // An owner's index batches are its own coordinator's.
        #expect(!isCancelled(batch(.appLaunch, .index), onThisEngine: false))
    }

    @Test("turning Keep Indexes of Dependencies on dispatches nothing, and reaches the next batch dispatched")
    func toggleTakesEffectOnTheNextDispatch() async throws {
        let engine = try await TestRuntimeEngine.makeConnected(engineID: "RuntimeBackgroundIndexingSearchModeTests.toggle")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        environment.settings.search.isCorpusEnabled = true
        Self.enableIndexing(in: environment, heuristic: false, rows: [Self.row(Self.libobjc, isRecursive: true)])
        environment.startBackgroundWork()
        let coordinator = try environment.documentState.joinedIndexingCoordinator()
        defer { withExtendedLifetime((environment, coordinator)) {} }
        let firstBatch = try await Self.finishedBatch(in: coordinator) { $0.reason == .alwaysIndex(identifier: Self.libobjc) }
        #expect(firstBatch.mode == .search(transformer: environment.settings.transformer, keepsDependencyIndexes: false))

        environment.settings.indexing.keepsDependencyIndexes = true

        let batchesShownMeanwhile = try await values(from: coordinator.batchesObservable, during: Self.dispatchWindow)
        let startedReasons = batchesShownMeanwhile.flatMap { $0 }.map(\.reason)
        #expect(startedReasons.isEmpty, "turning the switch on started \(startedReasons)")

        // The next dispatch: a row added to the list.
        environment.settings.indexing.custom.entries.append(Self.row(Self.libdispatch, isRecursive: true))

        let nextBatch = try await Self.finishedBatch(in: coordinator) { $0.reason == .alwaysIndex(identifier: Self.libdispatch) }
        #expect(nextBatch.mode == .search(transformer: environment.settings.transformer, keepsDependencyIndexes: true))
        let libobjcBatches = try await Self.batches(in: coordinator).filter { $0.reason == .alwaysIndex(identifier: Self.libobjc) }
        #expect(libobjcBatches.map(\.id) == [firstBatch.id], "the row already dispatched is not dispatched again")
        Self.close(environment)
        await engine.stop()
    }

    // MARK: - Support

    /// Turns background indexing on with Heuristic Discovery as `heuristic` says and the Always
    /// Index `rows` for every engine, both walking to depth 0.
    private static func enableIndexing(in environment: ViewModelTestEnvironment, heuristic: Bool, rows: [Settings.Indexing.AlwaysIndexEntry]) {
        environment.settings.indexing.isEnabled = true
        environment.settings.indexing.heuristic.isEnabled = heuristic
        environment.settings.indexing.heuristic.depth = 0
        environment.settings.indexing.custom.isEnabled = !rows.isEmpty
        environment.settings.indexing.custom.entries = rows
    }

    private static func row(_ identifier: String, isRecursive: Bool) -> Settings.Indexing.AlwaysIndexEntry {
        Settings.Indexing.AlwaysIndexEntry(identifier: identifier, followDependencies: isRecursive)
    }

    /// Every batch the coordinator shows, running or ended, as it changes.
    private static func batchesShown(by coordinator: RuntimeBackgroundIndexingCoordinator) -> Observable<[RuntimeIndexingBatch]> {
        Observable.combineLatest(coordinator.batchesObservable, coordinator.historyObservable) { running, ended in running + ended }
    }

    /// Every batch the coordinator shows now, running or ended.
    private static func batches(in coordinator: RuntimeBackgroundIndexingCoordinator) async throws -> [RuntimeIndexingBatch] {
        try await nextValue(from: batchesShown(by: coordinator))
    }

    /// The first batch shown, running or ended, that `predicate` accepts.
    private static func batch(
        in coordinator: RuntimeBackgroundIndexingCoordinator,
        where predicate: @escaping (RuntimeIndexingBatch) -> Bool
    ) async throws -> RuntimeIndexingBatch {
        let batches = try await nextValue(from: batchesShown(by: coordinator), timeout: 180) { $0.contains(where: predicate) }
        return try #require(batches.first(where: predicate))
    }

    /// The first ended batch that `predicate` accepts.
    private static func finishedBatch(
        in coordinator: RuntimeBackgroundIndexingCoordinator,
        where predicate: @escaping (RuntimeIndexingBatch) -> Bool
    ) async throws -> RuntimeIndexingBatch {
        let history = try await nextValue(from: coordinator.historyObservable, timeout: 180) { $0.contains(where: predicate) }
        return try #require(history.first(where: predicate))
    }

    private static func close(_ environment: ViewModelTestEnvironment) {
        environment.make { environment.documentState.documentWillClose() }
    }
}
