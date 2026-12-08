import Foundation
import Testing
@testable import RuntimeViewerCore

/// Background indexing batches that make their images searchable
/// (`RuntimeIndexingBatchMode.search`): each image is prepared for search
/// instead of loaded, the roots keep their index and the dependencies keep
/// theirs only when asked, the walk goes through indexed images and leaves out
/// the images already searchable, and an engine of another build is indexed
/// the way it always was (proposal `corpus-first-search-indexing`).
@Suite final class SearchBatchTests {
    /// Keepalives: a manager holds its engine `unowned`.
    private var aliveObjects: [AnyObject] = []

    @discardableResult
    private func keep<Object: AnyObject>(_ object: Object) -> Object {
        aliveObjects.append(object)
        return object
    }

    private static let transformer: Transformer.Configuration = {
        var transformer = Transformer.Configuration()
        transformer.objc.cType.isEnabled = true
        transformer.objc.cType.replacements[.double] = "CGFloat"
        return transformer
    }()

    private static let searchMode = RuntimeIndexingBatchMode.search(transformer: transformer, keepsDependencyIndexes: false)

    /// `/App` → `/A` → `/B`, nothing indexed.
    private func makeChainEngine() -> MockBackgroundIndexingEngine {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App", .init(dependencies: [("A", "/A")]))
        engine.program(path: "/A", .init(dependencies: [("B", "/B")]))
        engine.program(path: "/B", .init())
        return engine
    }

    /// Starts a batch and waits for it to end; `nil` when none was started.
    private func runBatch(
        on manager: RuntimeBackgroundIndexingManager,
        start: (RuntimeBackgroundIndexingManager) async -> RuntimeIndexingBatchID?
    ) async -> RuntimeIndexingBatch? {
        let events = await manager.events
        guard let identifier = await start(manager) else { return nil }
        for await event in events {
            switch event {
            case .batchFinished(let batch) where batch.id == identifier,
                 .batchCancelled(let batch) where batch.id == identifier:
                return batch
            default:
                continue
            }
        }
        return nil
    }

    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test("A search batch prepares every image for search under its transformer instead of loading it")
    func searchBatchPreparesEveryItemInsteadOfLoadingIt() async throws {
        let engine = makeChainEngine()
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        let batch = try #require(await runBatch(on: manager) {
            await $0.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 2, reason: .appLaunch, mode: Self.searchMode)
        })

        #expect(batch.mode == Self.searchMode)
        #expect(batch.items.allSatisfy { $0.state == .completed }, "\(batch.items)")
        #expect(Set(engine.searchPreparationCalls().map(\.path)) == ["/App", "/A", "/B"])
        #expect(engine.searchPreparationCalls().allSatisfy { $0.transformer == Self.transformer })
        #expect(engine.loadedOrder().isEmpty)
    }

    @Test("A search batch keeps the index of its root")
    func searchBatchKeepsTheRootIndexed() async throws {
        let engine = makeChainEngine()
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        _ = try #require(await runBatch(on: manager) {
            await $0.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch, mode: Self.searchMode)
        })

        let rootCall = try #require(engine.searchPreparationCalls().first { $0.path == "/App" })
        #expect(rootCall.keepsIndex)
        #expect(await engine.isImageIndexed(path: "/App"))
    }

    @Test("A search batch of several roots keeps the index of every root")
    func searchBatchOfSeveralRootsKeepsEveryRootIndexed() async throws {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/System/AppKit", .init(dependencies: [("Below", "/System/Below")]))
        engine.program(path: "/System/Foundation", .init())
        engine.program(path: "/System/Below", .init())
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        _ = try #require(await runBatch(on: manager) {
            await $0.startBatch(
                roots: [RuntimeIndexingBatchRoot(imagePath: "/System/AppKit", depth: 1), RuntimeIndexingBatchRoot(imagePath: "/System/Foundation", depth: 0)],
                maxConcurrency: 1, reason: .manual, mode: Self.searchMode
            )
        })

        let keepsIndexByPath = Dictionary(uniqueKeysWithValues: engine.searchPreparationCalls().map { ($0.path, $0.keepsIndex) })
        #expect(keepsIndexByPath == ["/System/AppKit": true, "/System/Foundation": true, "/System/Below": false])
    }

    @Test("A search batch has its dependencies' indexes removed unless asked to keep them")
    func searchBatchRemovesDependencyIndexesByDefault() async throws {
        let engine = makeChainEngine()
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        _ = try #require(await runBatch(on: manager) {
            await $0.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch, mode: Self.searchMode)
        })

        let dependencyCalls = engine.searchPreparationCalls().filter { $0.path != "/App" }
        #expect(dependencyCalls.map(\.path).sorted() == ["/A", "/B"])
        #expect(dependencyCalls.allSatisfy { !$0.keepsIndex })
        #expect(await !engine.isImageIndexed(path: "/A"))
        #expect(await !engine.isImageIndexed(path: "/B"))
    }

    @Test("A search batch keeps its dependencies' indexes when asked to")
    func searchBatchKeepsDependenciesWhenAsked() async throws {
        let engine = makeChainEngine()
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        _ = try #require(await runBatch(on: manager) {
            await $0.startBatch(
                rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch,
                mode: .search(transformer: Self.transformer, keepsDependencyIndexes: true)
            )
        })

        #expect(engine.searchPreparationCalls().count == 3)
        #expect(engine.searchPreparationCalls().allSatisfy { $0.keepsIndex })
    }

    @Test("A search walk goes through indexed images to their dependencies")
    func searchExpansionWalksThroughIndexedImages() async throws {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App", .init(isIndexed: true, dependencies: [("A", "/A")]))
        engine.program(path: "/A", .init(isIndexed: true, dependencies: [("B", "/B")]))
        engine.program(path: "/B", .init())
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        let batch = try #require(await runBatch(on: manager) {
            await $0.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch, mode: Self.searchMode)
        })

        // Indexed is not searchable: the indexed images are prepared too,
        // which prints their corpus and leaves their index alone.
        #expect(Set(batch.items.map(\.id)) == ["/App", "/A", "/B"])
        #expect(Set(engine.searchPreparationCalls().map(\.path)) == ["/App", "/A", "/B"])
        #expect(engine.dependenciesCalls().map(\.path).contains("/A"))
    }

    @Test("A search walk leaves out the images already searchable under its transformer, and walks below them")
    func searchExpansionSkipsImagesAlreadySearchable() async throws {
        let engine = makeChainEngine()
        engine.program(path: "/Other", .init())
        engine.program(path: "/App", .init(dependencies: [("A", "/A"), ("Other", "/Other")]))
        engine.makeSearchable("/A", transformer: Self.transformer)
        // Searchable under another transformer only: prepared again.
        engine.makeSearchable("/Other", transformer: .default)
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        let batch = try #require(await runBatch(on: manager) {
            await $0.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch, mode: Self.searchMode)
        })

        #expect(Set(batch.items.map(\.id)) == ["/App", "/B", "/Other"])
        #expect(Set(engine.searchPreparationCalls().map(\.path)) == ["/App", "/B", "/Other"])
    }

    @Test("A search batch prepares a root that is searchable but not indexed, which leaves it indexed")
    func searchBatchPreparesARootSearchableButNotIndexed() async throws {
        let engine = makeChainEngine()
        // A recursive Always Index row on a later launch: the root's corpus
        // is in derived data, its index is not built yet.
        engine.makeSearchable("/App", transformer: Self.transformer)
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        let batch = try #require(await runBatch(on: manager) {
            await $0.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch, mode: Self.searchMode)
        })

        #expect(Set(batch.items.map(\.id)) == ["/App", "/A", "/B"])
        let rootCall = try #require(engine.searchPreparationCalls().first { $0.path == "/App" })
        #expect(rootCall.keepsIndex)
        #expect(await engine.isImageIndexed(path: "/App"))
    }

    @Test("A search walk leaves out a root that is searchable and indexed, and walks below it")
    func searchExpansionLeavesOutARootSearchableAndIndexed() async throws {
        let engine = makeChainEngine()
        engine.program(path: "/App", .init(isIndexed: true, dependencies: [("A", "/A")]))
        engine.makeSearchable("/App", transformer: Self.transformer)
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        let batch = try #require(await runBatch(on: manager) {
            await $0.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch, mode: Self.searchMode)
        })

        #expect(Set(batch.items.map(\.id)) == ["/A", "/B"])
        #expect(!engine.searchPreparationCalls().contains { $0.path == "/App" })
    }

    @Test("A search walk leaves out a dependency that is searchable but not indexed: only a root keeps its index")
    func searchExpansionLeavesOutADependencySearchableButNotIndexed() async throws {
        let engine = makeChainEngine()
        engine.makeSearchable("/A", transformer: Self.transformer)
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        let batch = try #require(await runBatch(on: manager) {
            await $0.startBatch(
                rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch,
                mode: .search(transformer: Self.transformer, keepsDependencyIndexes: true)
            )
        })

        #expect(Set(batch.items.map(\.id)) == ["/App", "/B"])
    }

    @Test("A search walk whose every image is searchable, its root indexed too, starts no batch")
    func searchBatchOfSearchableImagesStartsNoBatch() async {
        let engine = makeChainEngine()
        engine.program(path: "/App", .init(isIndexed: true, dependencies: [("A", "/A")]))
        for path in ["/App", "/A", "/B"] {
            engine.makeSearchable(path, transformer: Self.transformer)
        }
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        let identifier = await manager.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch, mode: Self.searchMode)

        #expect(identifier == nil)
        #expect(engine.searchPreparationCalls().isEmpty)
    }

    @Test("A search walk whose images are all prepared starts no batch for the dependencies it cannot resolve or open")
    func searchBatchOfFailedItemsOnlyStartsNoBatch() async {
        let engine = makeChainEngine()
        engine.program(path: "/App", .init(isIndexed: true, dependencies: [("A", "/A"), ("Missing", nil)]))
        for path in ["/App", "/A", "/B"] {
            engine.makeSearchable(path, transformer: Self.transformer)
        }
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        let identifier = await manager.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch, mode: Self.searchMode)
        let severalRootsIdentifier = await manager.startBatch(
            roots: [RuntimeIndexingBatchRoot(imagePath: "/App", depth: 2)],
            maxConcurrency: 1, reason: .manual, mode: Self.searchMode
        )

        #expect(identifier == nil)
        #expect(severalRootsIdentifier == nil)
        #expect(engine.searchPreparationCalls().isEmpty)
        #expect(engine.reloadDataCount() == 0)
    }

    @Test("A search batch with an image to prepare lists the dependencies it cannot resolve as failed beside it")
    func searchBatchListsFailedItemsBesideWork() async throws {
        let engine = makeChainEngine()
        engine.program(path: "/App", .init(dependencies: [("A", "/A"), ("Missing", nil)]))
        for path in ["/A", "/B"] {
            engine.makeSearchable(path, transformer: Self.transformer)
        }
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        let batch = try #require(await runBatch(on: manager) {
            await $0.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch, mode: Self.searchMode)
        })

        #expect(Set(batch.items.map(\.id)) == ["/App", "Missing"])
        #expect(batch.items.first { $0.id == "Missing" }?.state == .failed(message: "path unresolved"))
    }

    @Test("An index batch — the default — loads every image and stops at indexed ones, as before")
    func indexBatchBehavesAsBefore() async throws {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App", .init(dependencies: [("A", "/A"), ("Indexed", "/Indexed")]))
        engine.program(path: "/A", .init())
        engine.program(path: "/Indexed", .init(isIndexed: true, dependencies: [("Below", "/Below")]))
        engine.program(path: "/Below", .init())
        engine.makeSearchable("/A", transformer: Self.transformer)
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        let batch = try #require(await runBatch(on: manager) {
            await $0.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch)
        })

        #expect(batch.mode == .index)
        #expect(Set(batch.items.map(\.id)) == ["/App", "/A"])
        #expect(Set(engine.loadedOrder()) == ["/App", "/A"])
        #expect(engine.searchPreparationCalls().isEmpty)
    }

    @Test("A search batch on an engine of another build loads its images, as an index batch does")
    func searchBatchFallsBackToLoadingOnAnEngineOfAnotherBuild() async throws {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.preparesImagesForSearch = false
        engine.program(path: "/App", .init(dependencies: [("A", "/A"), ("Indexed", "/Indexed")]))
        engine.program(path: "/A", .init())
        engine.program(path: "/Indexed", .init(isIndexed: true, dependencies: [("Below", "/Below")]))
        engine.program(path: "/Below", .init())
        let manager = keep(RuntimeBackgroundIndexingManager(engine: engine))

        let batch = try #require(await runBatch(on: manager) {
            await $0.startBatch(rootImagePath: "/App", depth: 2, maxConcurrency: 1, reason: .appLaunch, mode: Self.searchMode)
        })

        #expect(batch.mode == .index)
        #expect(Set(batch.items.map(\.id)) == ["/App", "/A"])
        #expect(Set(engine.loadedOrder()) == ["/App", "/A"])
        #expect(engine.searchPreparationCalls().isEmpty)
    }

    @Test("A search batch hands its borrowed images to their owner for search: a root keeps its index there, a dependency does not")
    func searchBatchHandsBorrowedImagesOverForSearch() async throws {
        let owner = keep(MockBackgroundIndexingEngine())
        let ownerManager = keep(RuntimeBackgroundIndexingManager(engine: owner))
        let borrower = keep(MockBackgroundIndexingEngine(borrowerName: "Finder"))
        // The borrower's serving process is of another build; the owner's is not.
        borrower.preparesImagesForSearch = false
        let borrowerManager = keep(RuntimeBackgroundIndexingManager(engine: borrower))
        borrower.program(path: "/System/AppKit", .init(dependencies: [("Foundation", "/System/Foundation")]))
        borrower.program(path: "/System/Foundation", .init())
        borrower.borrow("/System/AppKit", from: ownerManager)
        borrower.borrow("/System/Foundation", from: ownerManager)
        owner.program(path: "/System/AppKit", .init(dependencies: [("Foundation", "/System/Foundation")]))
        owner.program(path: "/System/Foundation", .init())
        let ownerEvents = await ownerManager.events

        let identifier = await borrowerManager.startBatch(
            roots: [RuntimeIndexingBatchRoot(imagePath: "/System/AppKit", depth: 1)],
            maxConcurrency: 1, reason: .alwaysIndex(identifier: "AppKit"), mode: Self.searchMode
        )

        #expect(identifier == nil)
        var ownerEventIterator = ownerEvents.makeAsyncIterator()
        guard case .batchStarted(let ownerBatch)? = await ownerEventIterator.next() else {
            Issue.record("the owner started no batch")
            return
        }
        #expect(ownerBatch.mode == Self.searchMode)
        #expect(await waitUntil { owner.searchPreparationCalls().count == 2 })
        let keepsIndexByPath = Dictionary(uniqueKeysWithValues: owner.searchPreparationCalls().map { ($0.path, $0.keepsIndex) })
        #expect(keepsIndexByPath == ["/System/AppKit": true, "/System/Foundation": false])
        #expect(owner.loadedOrder().isEmpty)
        #expect(borrower.loadedOrder().isEmpty)
    }
}
