import Foundation
import Semaphore
import Testing
import RuntimeViewerCommunication
@testable import RuntimeViewerCore

@Suite final class RuntimeBackgroundIndexingManagerTests {
    /// Keepalives for engines / wrappers passed to a manager.
    ///
    /// Production safety: `RuntimeBackgroundIndexingManager.engine` is `unowned`
    /// because the engine owns the manager (`RuntimeEngine.backgroundIndexingManager`),
    /// so the engine always outlives the manager in real code.
    ///
    /// In tests we construct mocks as locals and ARC may eagerly release them
    /// across `await` suspension points — at which point the manager's unowned
    /// reference dangles and the next access traps. Stash mocks in this array
    /// to pin them to the suite instance's lifetime; Swift Testing instantiates
    /// a fresh suite per test, so the array is scoped to one test naturally.
    private var aliveObjects: [AnyObject] = []

    @discardableResult
    private func keep<T: AnyObject>(_ object: T) -> T {
        aliveObjects.append(object)
        return object
    }

    @Test func currentBatchesInitiallyEmpty() async {
        let engine = keep(MockBackgroundIndexingEngine())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let batches = await manager.currentBatches()
        #expect(batches.isEmpty)
    }

    /// A root that is indexed already leaves nothing to do — the walk does not
    /// look past an indexed image — so no batch is started: nothing is
    /// announced, the engine is not reloaded, and `nil` comes back.
    ///
    /// Every document on an engine hears every batch, so such a batch used to
    /// land in each one's Report as a row of 0 images whenever a document
    /// dispatched its Always Index rows again — a second window opening on the
    /// engine, say — and each one's end reloaded the engine.
    @Test func startBatchStartsNoBatchWhenTheRootIsIndexed() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/Indexed", .init(isIndexed: true))
        engine.program(path: "/Marker", .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let recorder = EventRecorder()
        let recording = recorder.startRecording(await manager.events)
        defer { recording.cancel() }

        let identifier = await manager.startBatch(rootImagePath: "/Indexed", depth: 5,
                                                  maxConcurrency: 1, reason: .manual)
        // Events arrive in the order they happen, so the batch started next
        // ending marks the end of whatever the first call set off.
        _ = await manager.startBatch(rootImagePath: "/Marker", depth: 0,
                                     maxConcurrency: 1, reason: .manual)
        _ = await waitUntil { recorder.recordedEvents.contains { $0.hasPrefix("batchFinished /Marker") } }

        #expect(identifier == nil)
        #expect(!recorder.recordedEvents.contains { $0.contains("/Indexed") }, "\(recorder.recordedEvents)")
        _ = await waitUntil { engine.reloadDataCount() >= 1 }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(engine.reloadDataCount() == 1, "the engine reloaded for a batch with nothing to index")
    }

    /// Every subscriber hears every event.
    ///
    /// `events` used to hand the same `AsyncStream` to every caller, and an
    /// `AsyncStream` read by several tasks gives each element to exactly one
    /// of them. Every document has an indexing coordinator listening, and the
    /// Find corpus coordinator became a second listener: the four events of a
    /// one-image batch alternated between the two, so the corpus coordinator
    /// heard each "task started" and no "task finished" and never built a
    /// corpus, while the indexing coordinator never heard "batch finished" and
    /// kept every finished batch under Active.
    @Test func everySubscriberReceivesEveryEvent() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/A", .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)

        let firstRecorder = EventRecorder()
        let secondRecorder = EventRecorder()
        let firstRecording = firstRecorder.startRecording(await manager.events)
        let secondRecording = secondRecorder.startRecording(await manager.events)
        defer {
            firstRecording.cancel()
            secondRecording.cancel()
        }

        _ = await manager.startBatch(rootImagePath: "/A", depth: 0,
                                     maxConcurrency: 1, reason: .manual)

        let expectedEvents = [
            "batchStarted /A [/A pending]",
            "taskStarted /A",
            "taskFinished /A completed",
            "batchFinished /A [/A completed]",
        ]
        _ = await waitUntil {
            firstRecorder.recordedEvents.count >= expectedEvents.count
                && secondRecorder.recordedEvents.count >= expectedEvents.count
        }
        #expect(firstRecorder.recordedEvents == expectedEvents)
        #expect(secondRecorder.recordedEvents == expectedEvents)
    }

    /// A subscriber that arrives while a batch is under way hears about that
    /// batch first, as it stands, and then sees it through.
    ///
    /// Each subscriber's stream carries what happens after it subscribed, so
    /// without this a popover that starts listening late would never learn of
    /// a batch that had already started, and would drop that batch's
    /// remaining events as belonging to nothing it knows.
    @Test func subscriberArrivingMidBatchFirstReceivesThatBatch() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/A", .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)

        // A foreground load holds the batch back before its first load.
        await manager.foregroundLoadDidBegin()
        _ = await manager.startBatch(rootImagePath: "/A", depth: 0,
                                     maxConcurrency: 1, reason: .manual)

        let recorder = EventRecorder()
        let recording = recorder.startRecording(await manager.events)
        defer { recording.cancel() }

        await manager.foregroundLoadDidEnd()

        let expectedEvents = [
            "batchStarted /A [/A pending]",
            "taskStarted /A",
            "taskFinished /A completed",
            "batchFinished /A [/A completed]",
        ]
        _ = await waitUntil { recorder.recordedEvents.count >= expectedEvents.count }
        #expect(recorder.recordedEvents == expectedEvents)
    }

    @Test func expandEmptyWhenRootAlreadyIndexed() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App", .init(isIndexed: true))
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let items = await manager.expandDependencyGraph(rootPath: "/App", depth: 5)
        #expect(items.isEmpty)
    }

    @Test func expandDepth1IncludesRootAndDirectDeps() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App", .init(
            dependencies: [("/UIKit", "/UIKit"), ("/Foundation", "/Foundation")]
        ))
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let items = await manager.expandDependencyGraph(rootPath: "/App", depth: 1)
        #expect(Set(items.map(\.id)) == Set(["/App", "/UIKit", "/Foundation"]))
    }

    @Test func expandDepth1DoesNotIncludeSecondLevel() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App",
                       .init(dependencies: [("/UIKit", "/UIKit")]))
        engine.program(path: "/UIKit",
                       .init(dependencies: [("/CoreGraphics", "/CoreGraphics")]))
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let items = await manager.expandDependencyGraph(rootPath: "/App", depth: 1)
        #expect(Set(items.map(\.id)) == Set(["/App", "/UIKit"]))
    }

    @Test func expandSkipsAlreadyIndexedDeps() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App",
                       .init(dependencies: [("/UIKit", "/UIKit"),
                                            ("/Foundation", "/Foundation")]))
        engine.program(path: "/UIKit", .init(isIndexed: true))
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let items = await manager.expandDependencyGraph(rootPath: "/App", depth: 1)
        #expect(Set(items.map(\.id)) == Set(["/App", "/Foundation"]))
    }

    @Test func expandUnresolvedInstallNameBecomesFailedItem() async throws {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App", .init(
            dependencies: [("@rpath/Missing", nil)]
        ))
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let items = await manager.expandDependencyGraph(rootPath: "/App", depth: 1)
        let missing = try #require(items.first { $0.id == "@rpath/Missing" })
        guard case .failed = missing.state else {
            Issue.record("expected failed state, got \(missing.state)")
            return
        }
    }

    @Test func expandDedupsSharedDependencies() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App",
                       .init(dependencies: [("/A", "/A"), ("/B", "/B")]))
        engine.program(path: "/A",
                       .init(dependencies: [("/Shared", "/Shared")]))
        engine.program(path: "/B",
                       .init(dependencies: [("/Shared", "/Shared")]))
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let items = await manager.expandDependencyGraph(rootPath: "/App", depth: 2)
        let sharedCount = items.filter { $0.id == "/Shared" }.count
        #expect(sharedCount == 1)
    }

    /// dyld resolves `@rpath/...` against the union of every loader's
    /// LC_RPATH walking up the chain to the main executable. The BFS must
    /// pass each visited image's accumulated ancestor rpaths to the engine
    /// so that frameworks without their own LC_RPATH (very common —
    /// they rely on the host app's rpath to find sibling frameworks) still
    /// get their `@rpath/...` deps resolved instead of marked
    /// `.failed("path unresolved")`.
    @Test func expandPropagatesAncestorRpathsToDescendants() async {
        let engine = keep(MockBackgroundIndexingEngine())
        // Root has rpath ["/HostFrameworks"], depends on /Child.
        engine.program(path: "/Root", .init(
            dependencies: [(installName: "@rpath/Child", resolvedPath: "/Child")],
            rpaths: ["/HostFrameworks"]
        ))
        // Child has its own rpath ["/ChildOwn"], depends on /Grandchild.
        engine.program(path: "/Child", .init(
            dependencies: [(installName: "@rpath/Grandchild", resolvedPath: "/Grandchild")],
            rpaths: ["/ChildOwn"]
        ))
        // Grandchild has no deps and no rpaths; just a leaf.
        engine.program(path: "/Grandchild", .init())

        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        _ = await manager.expandDependencyGraph(rootPath: "/Root", depth: 5)

        let calls = engine.dependenciesCalls()

        let rootCall = calls.first { $0.path == "/Root" }
        #expect(rootCall?.ancestorRpaths == [],
                "root has no ancestors above it")

        let childCall = calls.first { $0.path == "/Child" }
        #expect(childCall?.ancestorRpaths == ["/HostFrameworks"],
                "child must inherit root's LC_RPATH")

        let grandchildCall = calls.first { $0.path == "/Grandchild" }
        #expect(grandchildCall?.ancestorRpaths == ["/HostFrameworks", "/ChildOwn"],
                "grandchild inherits both root's and child's LC_RPATH, in loader-chain order")
    }

    @Test func batchIndexesAllPendingItems() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App",
                       .init(dependencies: [("/A", "/A"), ("/B", "/B")]))
        engine.program(path: "/A", .init())
        engine.program(path: "/B", .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)

        let finishedBatch = await runToFinish(manager: manager,
                                              root: "/App", depth: 1,
                                              maxConcurrency: 2)
        #expect(finishedBatch.items.allSatisfy { $0.state == .completed })
        let indexed = engine.loadedOrder()
        #expect(Set(indexed) == Set(["/App", "/A", "/B"]))
    }

    @Test func batchRespectsMaxConcurrency() async {
        let engine = keep(MockBackgroundIndexingEngine())
        // 6 dependencies, concurrency cap 2 → never exceed 2 simultaneous loads
        let deps = (0..<6).map { (installName: "/D\($0)", resolvedPath: "/D\($0)") }
        engine.program(path: "/App", .init(dependencies: deps))
        for dep in deps { engine.program(path: dep.installName, .init()) }

        // Monkey-patch engine with a concurrency-counting wrapper.
        let counter = ConcurrencyCounter()
        let wrapped = keep(InstrumentedEngine(base: engine, counter: counter))
        let manager = RuntimeBackgroundIndexingManager(engine: wrapped)

        _ = await runToFinish(manager: manager, root: "/App", depth: 1,
                              maxConcurrency: 2)
        #expect(counter.peak <= 2)
    }

    /// Settings describe Max Concurrent Tasks as one limit for all background
    /// indexing, and every "always index" entry is a batch of its own: a limit
    /// counted per batch let five entries index five images at once whatever
    /// the setting said.
    @Test func concurrencyLimitIsSharedAcrossBatches() async {
        let engine = keep(MockBackgroundIndexingEngine())
        let rootPaths = ["/AppA", "/AppB", "/AppC"]
        for rootPath in rootPaths {
            let dependencies = (0..<3).map { index in
                (installName: "\(rootPath)/Dependency\(index)", resolvedPath: "\(rootPath)/Dependency\(index)")
            }
            engine.program(path: rootPath, .init(dependencies: dependencies))
            for dependency in dependencies {
                engine.program(path: dependency.installName, .init())
            }
        }
        let counter = ConcurrencyCounter()
        let wrapped = keep(InstrumentedEngine(base: engine, counter: counter))
        let manager = RuntimeBackgroundIndexingManager(engine: wrapped)

        let events = await manager.events
        let consumer = Task {
            var finishedBatchCount = 0
            for await event in events {
                if case .batchFinished = event {
                    finishedBatchCount += 1
                    if finishedBatchCount == rootPaths.count { return }
                }
            }
        }
        for rootPath in rootPaths {
            _ = await manager.startBatch(rootImagePath: rootPath, depth: 1,
                                         maxConcurrency: 2, reason: .manual)
        }
        await consumer.value

        #expect(counter.peak <= 2)
    }

    /// Builds in one process slow each other down, so while the user is
    /// loading an image no new background load starts; the batch resumes once
    /// the user's load has ended.
    @Test func noBackgroundLoadStartsWhileAForegroundLoadIsInFlight() async throws {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App",
                       .init(dependencies: [("/A", "/A"), ("/B", "/B")]))
        engine.program(path: "/A", .init())
        engine.program(path: "/B", .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)

        await manager.foregroundLoadDidBegin()
        let events = await manager.events
        let consumer = Task { () -> RuntimeIndexingBatch? in
            for await event in events {
                if case .batchFinished(let batch) = event { return batch }
            }
            return nil
        }
        _ = await manager.startBatch(rootImagePath: "/App", depth: 1,
                                     maxConcurrency: 4, reason: .manual)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(engine.loadedOrder().isEmpty,
                "a background load ran while a foreground load was in flight")

        await manager.foregroundLoadDidEnd()
        let finishedBatch = try #require(await consumer.value)
        #expect(finishedBatch.items.allSatisfy { $0.state == .completed })
    }

    @Test func batchFailedLoadYieldsFailedTaskState() async throws {
        struct LoadError: Error {}
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App",
                       .init(dependencies: [("/Broken", "/Broken")]))
        engine.program(path: "/Broken", .init(shouldFailLoad: LoadError()))
        let manager = RuntimeBackgroundIndexingManager(engine: engine)

        let batch = await runToFinish(manager: manager,
                                      root: "/App", depth: 1, maxConcurrency: 1)
        let broken = try #require(batch.items.first { $0.id == "/Broken" })
        guard case .failed(let message) = broken.state else {
            Issue.record("expected .failed, got \(broken.state)")
            return
        }
        #expect(!message.isEmpty)
    }

    /// A load the connection drops under is not a failed image. The process behind a remote
    /// engine went away — the local service exited, a device or an injected app closed
    /// its socket — and every image still to load would fail the same way, each recorded as a
    /// failure with the transport's words for it ("serviceExited", "notConnected"). The batch
    /// stops there and ends cancelled, as an engine swap ends it (the indexing half of PR121.30).
    @Test func lostConnectionInterruptsTheBatchInsteadOfFailingItsImages() async {
        let engine = keep(MockBackgroundIndexingEngine())
        let lostConnection = RuntimeConnectionError.peerClosed
        engine.program(path: "/App", .init(shouldFailLoad: lostConnection,
                                           dependencies: [("/A", "/A"), ("/B", "/B")]))
        engine.program(path: "/A", .init(shouldFailLoad: lostConnection))
        engine.program(path: "/B", .init(shouldFailLoad: lostConnection))
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let recorder = EventRecorder()
        let recording = recorder.startRecording(await manager.events)
        defer { recording.cancel() }

        let batch = await runToFinish(manager: manager, root: "/App", depth: 1, maxConcurrency: 1)
        _ = await waitUntil {
            recorder.recordedEvents.contains { $0.hasPrefix("batchCancelled") || $0.hasPrefix("batchFinished") }
        }

        #expect(batch.isCancelled, "a batch the connection dropped under ran to its end")
        #expect(batch.failedCount == 0, "a lost connection was recorded as failed images: \(batch.items.map { "\($0.id) \($0.state)" })")
        let failedTaskEvents = recorder.recordedEvents.filter { $0.hasPrefix("taskFinished") && $0.contains("failed") }
        #expect(failedTaskEvents.isEmpty, "\(failedTaskEvents)")
    }

    /// A batch's end makes the engine re-read its data once, however many subscribers listen.
    /// Every document on an engine hears every event, and each used to ask for its own reload,
    /// so N windows on one engine reloaded it N times per batch — and each reload reached every
    /// window (PR121.58).
    @Test func batchEndReloadsEngineDataOnce() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/A", .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let firstRecorder = EventRecorder()
        let secondRecorder = EventRecorder()
        let firstRecording = firstRecorder.startRecording(await manager.events)
        let secondRecording = secondRecorder.startRecording(await manager.events)
        defer {
            firstRecording.cancel()
            secondRecording.cancel()
        }

        _ = await manager.startBatch(rootImagePath: "/A", depth: 0, maxConcurrency: 1, reason: .manual)

        let didReload = await waitUntil { engine.reloadDataCount() >= 1 }
        #expect(didReload, "a finished batch left the engine's data as it was")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(engine.reloadDataCount() == 1)
    }

    @Test func cancelBatchStopsPendingItemsAndEmitsCancelledEvent() async throws {
        let engine = keep(MockBackgroundIndexingEngine())
        let deps = (0..<5).map { (installName: "/D\($0)", resolvedPath: "/D\($0)") }
        engine.program(path: "/App", .init(dependencies: deps))
        for dep in deps { engine.program(path: dep.installName, .init()) }
        let manager = RuntimeBackgroundIndexingManager(engine: engine)

        let events = await manager.events
        let consumer = Task { () -> RuntimeIndexingBatch in
            for await event in events {
                if case .batchCancelled(let b) = event { return b }
                if case .batchFinished(let b) = event { return b }
            }
            fatalError()
        }
        let id = try #require(await manager.startBatch(rootImagePath: "/App", depth: 1,
                                                       maxConcurrency: 1, reason: .manual))
        try? await Task.sleep(nanoseconds: 10_000_000)
        await manager.cancelBatch(id)
        let batch = await consumer.value
        #expect(batch.isCancelled)
    }

    @Test func cancelAllCancelsEveryBatch() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/A", .init(dependencies: [("/A1", "/A1")]))
        engine.program(path: "/A1", .init())
        engine.program(path: "/B", .init(dependencies: [("/B1", "/B1")]))
        engine.program(path: "/B1", .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let idA = await manager.startBatch(rootImagePath: "/A", depth: 1,
                                           maxConcurrency: 1, reason: .manual)
        let idB = await manager.startBatch(rootImagePath: "/B", depth: 1,
                                           maxConcurrency: 1, reason: .manual)
        #expect(idA != idB)
        await manager.cancelAllBatches()
        try? await Task.sleep(nanoseconds: 50_000_000)
        let remaining = await manager.currentBatches()
        #expect(remaining.isEmpty)
    }

    @Test func prioritizeEmitsTaskPrioritizedEvent() async {
        // Time-independent assertion: verify the manager emits
        // `.taskPrioritized` for a pending path and does NOT emit it for
        // running / absent paths. Load order would depend on sleep timing
        // and is flaky on CI — event emission is the real contract.
        let engine = keep(MockBackgroundIndexingEngine())
        let deps = ["/D0", "/D1", "/D2"]
        engine.program(path: "/App", .init(
            dependencies: deps.map { ($0, $0) }
        ))
        for dep in deps { engine.program(path: dep, .init()) }
        let manager = RuntimeBackgroundIndexingManager(engine: engine)

        let events = await manager.events
        let consumer = Task { () -> [String] in
            var boosted: [String] = []
            for await event in events {
                if case .taskPrioritized(_, let path) = event {
                    boosted.append(path)
                }
                if case .batchFinished = event { return boosted }
                if case .batchCancelled = event { return boosted }
            }
            return boosted
        }
        _ = await manager.startBatch(rootImagePath: "/App", depth: 1,
                                     maxConcurrency: 1, reason: .manual)
        await manager.prioritize(imagePath: "/D2")

        let boosted = await consumer.value
        #expect(boosted == ["/D2"])
    }

    @Test func prioritizeIsNoOpForUnknownPath() async {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App", .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        _ = await manager.startBatch(rootImagePath: "/App", depth: 0,
                                     maxConcurrency: 1, reason: .manual)
        await manager.prioritize(imagePath: "/does/not/exist")
        // No crash; batch still completes. No .taskPrioritized emitted.
    }

    /// Real-world double-batch: `documentDidOpen` dispatches `.appLaunch` on
    /// the main executable; concurrently the user flips the master switch off
    /// and back on while the first batch is still pending, dispatching a
    /// second batch with `.settingsEnabled`. Without dedup these become two
    /// parallel batches indexing the same dependency graph. The manager must
    /// collapse them to a single batch (same id returned).
    @Test func startBatchDedupsByRootImagePathAcrossDifferentReasons() async throws {
        let engine = keep(MockBackgroundIndexingEngine())
        // depth 0 with `isIndexed: false` → batch contains one pending item
        // whose load awaits 5ms in the mock; batch A stays active during the
        // second startBatch call.
        engine.program(path: "/App", .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)

        let firstId = try #require(await manager.startBatch(
            rootImagePath: "/App", depth: 0,
            maxConcurrency: 1, reason: .appLaunch))
        let secondId = await manager.startBatch(
            rootImagePath: "/App", depth: 0,
            maxConcurrency: 1, reason: .settingsEnabled)

        #expect(
            firstId == secondId,
            "Same rootImagePath while batch is active must return the existing id"
        )

        // Cleanup so the test doesn't leave a Task in flight.
        await manager.cancelBatch(firstId)
    }

    /// `cancelBatches(matching:)` cancels only the batches matching the
    /// supplied predicate, leaving others running. Used by the Coordinator to
    /// scope cancellation to a single sub-mode (Heuristic / Custom) when the
    /// user disables that sub-mode while batches are in flight.
    @Test func cancelBatchesMatchingScopesCancellationByPredicate() async {
        let engine = keep(MockBackgroundIndexingEngine())
        // The mock's default 5ms sleep inside loadImageForBackgroundIndexing
        // is enough headroom for cancelBatches(matching:) to reach both
        // batches before they finalize, since actor calls serialize and
        // cancellation runs before any in-flight load wakes up.
        engine.program(path: "/App", .init())
        engine.program(path: "/System/Library/Frameworks/Foundation.framework/Foundation",
                       .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)

        let events = await manager.events
        let heuristicId = await manager.startBatch(
            rootImagePath: "/App", depth: 0,
            maxConcurrency: 1, reason: .appLaunch)
        let customId = await manager.startBatch(
            rootImagePath: "/System/Library/Frameworks/Foundation.framework/Foundation",
            depth: 0, maxConcurrency: 1,
            reason: .alwaysIndex(identifier: "Foundation"))

        await manager.cancelBatches(matching: { $0.reason.isHeuristic })

        // Drain terminal events for both ids — the heuristic must report
        // `batchCancelled`, the custom must report `batchFinished` (it runs
        // to completion because cancelBatches only matched the heuristic
        // reason).
        var heuristicCancelled = false
        var customFinishedNaturally = false
        let observer = Task { () -> (Bool, Bool) in
            var localHeuristic = false
            var localCustom = false
            for await event in events {
                switch event {
                case .batchCancelled(let batch) where batch.id == heuristicId:
                    localHeuristic = true
                case .batchFinished(let batch) where batch.id == customId:
                    localCustom = true
                case .batchCancelled(let batch) where batch.id == customId:
                    // Should not happen — captured for assertion below.
                    localCustom = false
                default:
                    break
                }
                if localHeuristic && localCustom { return (localHeuristic, localCustom) }
            }
            return (localHeuristic, localCustom)
        }
        (heuristicCancelled, customFinishedNaturally) = await observer.value
        #expect(heuristicCancelled, "Heuristic batch must emit batchCancelled")
        #expect(customFinishedNaturally, "Custom batch must run to completion (batchFinished)")
    }

    /// `.alwaysIndex(identifier:)` carries the raw user-supplied string through
    /// the manager untouched so the popover can render it verbatim. This guards
    /// against accidental normalization (e.g. resolving the identifier to its
    /// path and stuffing that into the reason).
    @Test func alwaysIndexReasonRoundTripsThroughEvents() async {
        let engine = keep(MockBackgroundIndexingEngine())
        // Not indexed yet: a root indexed already would start no batch at all.
        engine.program(path: "/System/Library/Frameworks/Foundation.framework/Foundation", .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)

        let events = await manager.events
        let consumer = Task { () -> [RuntimeIndexingBatchReason] in
            var reasons: [RuntimeIndexingBatchReason] = []
            for await event in events {
                switch event {
                case .batchStarted(let batch):
                    reasons.append(batch.reason)
                case .batchFinished(let batch):
                    reasons.append(batch.reason)
                    return reasons
                case .batchCancelled(let batch):
                    reasons.append(batch.reason)
                    return reasons
                default:
                    break
                }
            }
            return reasons
        }

        _ = await manager.startBatch(
            rootImagePath: "/System/Library/Frameworks/Foundation.framework/Foundation",
            depth: 0, maxConcurrency: 1,
            reason: .alwaysIndex(identifier: "Foundation"))
        let reasons = await consumer.value
        #expect(reasons == [.alwaysIndex(identifier: "Foundation"),
                            .alwaysIndex(identifier: "Foundation")])
    }

    /// After a batch finishes, the same root may be re-batched (e.g. another
    /// dlopen of an unloaded dep). Dedup must NOT bind to historical batches.
    @Test func startBatchAllowsNewBatchAfterPreviousFinishedForSameRoot() async throws {
        let engine = keep(MockBackgroundIndexingEngine())
        engine.program(path: "/App", .init())
        let manager = RuntimeBackgroundIndexingManager(engine: engine)

        let firstBatch = await runToFinish(manager: manager,
                                           root: "/App", depth: 0,
                                           maxConcurrency: 1)
        // After the batch completes, a fresh startBatch on the same root must
        // produce a new id — the prior batch is no longer active. The root is
        // unindexed again first: an indexed one starts no batch at all.
        engine.program(path: "/App", .init())
        let secondId = try #require(await manager.startBatch(
            rootImagePath: "/App", depth: 0,
            maxConcurrency: 1, reason: .manual))
        #expect(firstBatch.id != secondId)

        await manager.cancelBatch(secondId)
    }

    /// A cancelled batch is on its way out, however long its last load still
    /// takes, so a request for its root starts a batch of its own. Handing it
    /// back gave a dispatch made straight after the cancellation — the last
    /// document leaving an engine and another coming onto it — a batch about
    /// to end cancelled, and the row counted as dispatched, so nothing indexed
    /// it again.
    @Test func cancelledBatchIsNotReused() async throws {
        let mockEngine = keep(MockBackgroundIndexingEngine())
        mockEngine.program(path: "/A", .init())
        let engine = keep(HeldLoadEngine(base: mockEngine))
        let manager = RuntimeBackgroundIndexingManager(engine: engine)
        let recorder = EventRecorder()
        let recording = recorder.startRecording(await manager.events)
        defer { recording.cancel() }
        let firstIdentifier = try #require(await manager.startBatch(rootImagePath: "/A", depth: 0,
                                                                    maxConcurrency: 1, reason: .manual))
        // The load is on its way, and cancelling the batch cannot call it back.
        _ = await waitUntil { recorder.recordedEvents.contains("taskStarted /A") }
        await manager.cancelBatch(firstIdentifier)

        let secondIdentifier = await manager.startBatch(rootImagePath: "/A", depth: 0,
                                                        maxConcurrency: 1, reason: .manual)

        #expect(secondIdentifier != nil)
        #expect(secondIdentifier != firstIdentifier, "a request was handed a batch being cancelled")
        if let secondIdentifier {
            await manager.cancelBatch(secondIdentifier)
        }
        engine.releaseLoad()
        engine.releaseLoad()
    }

    // MARK: - Test helpers
    private func runToFinish(manager: RuntimeBackgroundIndexingManager,
                             root: String, depth: Int,
                             maxConcurrency: Int) async -> RuntimeIndexingBatch
    {
        let events = await manager.events
        let consumer = Task { () -> RuntimeIndexingBatch in
            for await event in events {
                switch event {
                case .batchFinished(let b), .batchCancelled(let b): return b
                default: break
                }
            }
            fatalError("stream ended without terminal event")
        }
        _ = await manager.startBatch(rootImagePath: root, depth: depth,
                                     maxConcurrency: maxConcurrency,
                                     reason: .manual)
        return await consumer.value
    }

    /// Polls `condition` until it holds or `timeout` passes.
    @discardableResult
    private func waitUntil(timeout: Duration = .seconds(2),
                           _ condition: () -> Bool) async -> Bool
    {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    /// What one subscriber of `events` receives, one short line per event,
    /// batch events with their items' states.
    private final class EventRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [String] = []

        var recordedEvents: [String] {
            lock.lock(); defer { lock.unlock() }
            return events
        }

        func startRecording(_ stream: AsyncStream<RuntimeIndexingEvent>) -> Task<Void, Never> {
            Task {
                for await event in stream {
                    record(Self.line(for: event))
                }
            }
        }

        private func record(_ line: String) {
            lock.lock(); defer { lock.unlock() }
            events.append(line)
        }

        private static func line(for event: RuntimeIndexingEvent) -> String {
            switch event {
            case .batchStarted(let batch):
                "batchStarted \(batch.rootImagePath) \(itemStates(of: batch))"
            case .taskStarted(_, let path):
                "taskStarted \(path)"
            case .taskFinished(_, let path, let result):
                "taskFinished \(path) \(result)"
            case .taskPrioritized(_, let path):
                "taskPrioritized \(path)"
            case .batchFinished(let batch):
                "batchFinished \(batch.rootImagePath) \(itemStates(of: batch))"
            case .batchCancelled(let batch):
                "batchCancelled \(batch.rootImagePath) \(itemStates(of: batch))"
            }
        }

        private static func itemStates(of batch: RuntimeIndexingBatch) -> String {
            "[" + batch.items.map { "\($0.id) \($0.state)" }.joined(separator: ", ") + "]"
        }
    }

    // Concurrency counter and instrumented engine — tiny helpers local to tests.
    private final class ConcurrencyCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var current = 0
        private(set) var peak = 0
        func enter() { lock.lock(); current += 1; peak = max(peak, current); lock.unlock() }
        func exit() { lock.lock(); current -= 1; lock.unlock() }
    }

    private final class InstrumentedEngine: RuntimeBackgroundIndexingEngineRepresenting,
                                             @unchecked Sendable
    {
        let base: any RuntimeBackgroundIndexingEngineRepresenting
        let counter: ConcurrencyCounter
        init(base: any RuntimeBackgroundIndexingEngineRepresenting, counter: ConcurrencyCounter) {
            self.base = base; self.counter = counter
        }
        func isImageIndexed(path: String) async throws -> Bool {
            try await base.isImageIndexed(path: path)
        }
        func loadImageForBackgroundIndexing(at path: String) async throws {
            counter.enter()
            defer { counter.exit() }
            try await Task.sleep(nanoseconds: 20_000_000)
            try await base.loadImageForBackgroundIndexing(at: path)
        }
        func mainExecutablePath() async throws -> String {
            try await base.mainExecutablePath()
        }
        func canOpenImage(at path: String) async -> Bool {
            await base.canOpenImage(at: path)
        }
        func rpaths(for path: String) async throws -> [String] {
            try await base.rpaths(for: path)
        }
        func dependencies(for path: String,
                          ancestorRpaths: [String],
                          mainExecutablePath: String)
            async throws -> [(installName: String, resolvedPath: String?)]
        {
            try await base.dependencies(for: path,
                                        ancestorRpaths: ancestorRpaths,
                                        mainExecutablePath: mainExecutablePath)
        }
        func reloadDataAfterBackgroundIndexing() async {
            await base.reloadDataAfterBackgroundIndexing()
        }
        var preparesImagesForSearch: Bool {
            base.preparesImagesForSearch
        }
        func isImageSearchable(path: String, transformer: Transformer.Configuration) async throws -> Bool {
            try await base.isImageSearchable(path: path, transformer: transformer)
        }
        func prepareImageForSearch(at path: String, transformer: Transformer.Configuration, keepsIndex: Bool) async throws -> RuntimeSearchPreparationResult {
            try await base.prepareImageForSearch(at: path, transformer: transformer, keepsIndex: keepsIndex)
        }
    }

    /// Holds every background load until `releaseLoad()`, whether or not the
    /// task waiting on it has been cancelled — what a load forwarded over a
    /// connection does, since a request on its way cannot be called back.
    private final class HeldLoadEngine: RuntimeBackgroundIndexingEngineRepresenting,
                                        @unchecked Sendable
    {
        let base: MockBackgroundIndexingEngine
        private let loadGate = AsyncSemaphore(value: 0)
        init(base: MockBackgroundIndexingEngine) {
            self.base = base
        }
        func releaseLoad() {
            loadGate.signal()
        }
        func isImageIndexed(path: String) async throws -> Bool {
            await base.isImageIndexed(path: path)
        }
        func loadImageForBackgroundIndexing(at path: String) async throws {
            await loadGate.wait()
            try await base.loadImageForBackgroundIndexing(at: path)
        }
        func mainExecutablePath() async throws -> String {
            await base.mainExecutablePath()
        }
        func canOpenImage(at path: String) async -> Bool {
            await base.canOpenImage(at: path)
        }
        func rpaths(for path: String) async throws -> [String] {
            await base.rpaths(for: path)
        }
        func dependencies(for path: String,
                          ancestorRpaths: [String],
                          mainExecutablePath: String)
            async throws -> [(installName: String, resolvedPath: String?)]
        {
            await base.dependencies(for: path,
                                    ancestorRpaths: ancestorRpaths,
                                    mainExecutablePath: mainExecutablePath)
        }
        func reloadDataAfterBackgroundIndexing() async {
            await base.reloadDataAfterBackgroundIndexing()
        }
        var preparesImagesForSearch: Bool {
            base.preparesImagesForSearch
        }
        func isImageSearchable(path: String, transformer: Transformer.Configuration) async throws -> Bool {
            try await base.isImageSearchable(path: path, transformer: transformer)
        }
        func prepareImageForSearch(at path: String, transformer: Transformer.Configuration, keepsIndex: Bool) async throws -> RuntimeSearchPreparationResult {
            try await base.prepareImageForSearch(at: path, transformer: transformer, keepsIndex: keepsIndex)
        }
    }
}
