import Foundation
import RuntimeViewerArchitectures
@testable import RuntimeViewerCore
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport
@testable import RuntimeViewerSettings

/// The corpus coordinator hearing of images the background indexer prepared for search
/// (proposal `corpus-first-search-indexing`): a corpus read back is listed as read, one printed
/// is listed as built and lands in the history once, and neither costs a build request of the
/// coordinator's own — nor a request after a transformer change, when the indexing coordinator
/// prepares them again instead. A search on screen reads each of them as it arrives.
///
/// The engines read and write a `DerivedDataFixture`, so an index the preparation built is removed
/// once the corpus is stored, as in the app's services.
@Suite("FindCorpusCoordinator and images prepared for search", .serialized)
@MainActor
struct FindCorpusCoordinatorSearchPreparationTests {
    @Test("an image prepared for search is recorded as built, in the history once, without a build request", arguments: [false, true])
    func preparedImageIsRecordedAsBuiltWithoutABuildRequest(keepsIndex: Bool) async throws {
        let fixture = try DerivedDataFixture()
        let environment = ViewModelTestEnvironment()
        environment.settings.search.isCorpusEnabled = true
        let engine = try await fixture.makeEngine("FindCorpusCoordinatorSearchPreparationTests.built.\(keepsIndex)")
        let coordinator = environment.make { FindCorpusCoordinator(engine: engine) }
        defer { withExtendedLifetime(coordinator) {} }
        try await waitUntil(timeout: 30) { !coordinator.hasWorkUnderWay }
        let recorder = Recorder(coordinator)
        defer { recorder.dispose() }

        let result = try await engine.prepareImageForSearch(at: TestImages.libobjc, transformer: environment.settings.transformer, keepsIndex: keepsIndex)

        guard case .built(_, let isIndexed) = result else {
            Issue.record("expected the corpus to be printed, got \(result)")
            await engine.stop()
            return
        }
        #expect(isIndexed == keepsIndex)
        _ = try await nextValue(from: coordinator.$buildStatesByImagePath.asDriver(), timeout: 10) { $0[TestImages.libobjc]?.isBuilt == true }
        // What follows the announcement has landed: the "image indexed" report of an image left
        // indexed, and the coverage refresh.
        try await settleMainQueue()
        try await waitUntil(timeout: 10) { !coordinator.hasWorkUnderWay }
        #expect(!recorder.hasFollowed(TestImages.libobjc), "the coordinator asked for the corpus the preparation printed")
        let historyEntries = coordinator.finishedBuilds.filter { $0.imagePath == TestImages.libobjc }
        #expect(historyEntries.count == 1, "the history lists the image \(historyEntries.count) times")
        #expect(historyEntries.first?.finishedAt != nil, "listed as a build seen elsewhere")
        #expect(historyEntries.first.map { finishedBuild in
            if case .built = finishedBuild.outcome { return true }
            return false
        } == true)
        #expect(coordinator.restoredImagesByImagePath[TestImages.libobjc] == nil, "a printed corpus is no read")
        #expect(recorder.builtImagePaths == [TestImages.libobjc])
        #expect(try await engine.isImageIndexed(path: TestImages.libobjc) == keepsIndex)
        await engine.stop()
    }

    @Test("an image whose corpus the preparation read back is listed as read, not built, without a build request")
    func restoredImageIsListedAsRestored() async throws {
        let fixture = try DerivedDataFixture()
        let environment = ViewModelTestEnvironment()
        environment.settings.search.isCorpusEnabled = true
        try await fixture.storeCorpus(of: TestImages.libobjc, transformer: environment.settings.transformer)
        let engine = try await fixture.makeEngine("FindCorpusCoordinatorSearchPreparationTests.restored")
        let coordinator = environment.make { FindCorpusCoordinator(engine: engine) }
        defer { withExtendedLifetime(coordinator) {} }
        try await waitUntil(timeout: 30) { !coordinator.hasWorkUnderWay }
        let recorder = Recorder(coordinator)
        defer { recorder.dispose() }

        let result = try await engine.prepareImageForSearch(at: TestImages.libobjc, transformer: environment.settings.transformer, keepsIndex: false)

        guard case .restored = result else {
            Issue.record("expected the stored corpus to be read, got \(result)")
            await engine.stop()
            return
        }
        _ = try await nextValue(from: coordinator.$restoredImagesByImagePath.asDriver(), timeout: 10) { $0[TestImages.libobjc] != nil }
        try await settleMainQueue()
        try await waitUntil(timeout: 10) { !coordinator.hasWorkUnderWay }
        #expect(coordinator.buildStatesByImagePath[TestImages.libobjc]?.isBuilt == true)
        #expect(coordinator.restoredImagesByImagePath[TestImages.libobjc] != nil, "the coverage refresh took the image off the list")
        #expect(coordinator.finishedBuilds.isEmpty, "a read is no build: \(coordinator.finishedBuilds)")
        #expect(!recorder.hasFollowed(TestImages.libobjc), "the coordinator asked for the corpus the preparation read")
        #expect(recorder.builtImagePaths == [TestImages.libobjc])
        #expect(try await !engine.isImageIndexed(path: TestImages.libobjc))
        await engine.stop()
    }

    @Test("a search on screen reads an image prepared for search after it ran")
    func preparedImageWidensTheRunningSearch() async throws {
        let fixture = try DerivedDataFixture()
        let environment = ViewModelTestEnvironment()
        environment.settings.search.isCorpusEnabled = true
        try await fixture.storeCorpus(of: TestImages.libobjc, transformer: environment.settings.transformer)
        let engine = try await fixture.makeEngine("FindCorpusCoordinatorSearchPreparationTests.widen")
        let documentState = environment.documentState
        environment.make { documentState.selectionRouter.trigger(.switchEngine(engine)) }
        environment.startBackgroundWork()
        let coordinator = try documentState.joinedCorpusCoordinator()
        defer { withExtendedLifetime(coordinator) {} }
        try await waitUntil(timeout: 30) { !coordinator.hasWorkUnderWay }

        let session = environment.make { documentState.findSession }
        session.run(FindQuery(mode: .text, text: "NSObject"))
        _ = try await nextValue(from: session.$isSearching.asDriver(), timeout: 20) { !$0 }
        #expect(session.results.nodes.isEmpty, "nothing was searchable yet")

        _ = try await engine.prepareImageForSearch(at: TestImages.libobjc, transformer: environment.settings.transformer, keepsIndex: false)

        let widened = try await nextValue(from: session.$results.asDriver(), timeout: 30) { results in
            results.nodes.contains { Self.imagePath(of: $0) == TestImages.libobjc }
        }
        #expect(!widened.nodes.isEmpty)
        #expect(try await !engine.isImageIndexed(path: TestImages.libobjc))
        await engine.stop()
    }

    /// Asking for a build of an image whose index the preparation removed finds nothing to
    /// print: the indexing coordinator prepares it again under the new transformer instead
    /// (`RuntimeEngineBackgroundWork`, after `corporaRebuilt`).
    @Test("a transformer change asks for no build of an image prepared for search")
    func transformerRebuildDoesNotRequestImagesWithoutIndex() async throws {
        let fixture = try DerivedDataFixture()
        let environment = ViewModelTestEnvironment()
        environment.settings.search.isCorpusEnabled = true
        let engine = try await fixture.makeEngine("FindCorpusCoordinatorSearchPreparationTests.transformer")
        let coordinator = environment.make { FindCorpusCoordinator(engine: engine) }
        defer { withExtendedLifetime(coordinator) {} }
        try await waitUntil(timeout: 30) { !coordinator.hasWorkUnderWay }
        let result = try await engine.prepareImageForSearch(at: TestImages.libobjc, transformer: environment.settings.transformer, keepsIndex: false)
        #expect(!result.isIndexed)
        _ = try await nextValue(from: coordinator.$buildStatesByImagePath.asDriver(), timeout: 10) { $0[TestImages.libobjc]?.isBuilt == true }
        try await waitUntil(timeout: 10) { !coordinator.hasWorkUnderWay }
        let recorder = Recorder(coordinator)
        defer { recorder.dispose() }
        var rebuildCount = 0
        let rebuiltSubscription = coordinator.corporaRebuilt.emitOnNext { rebuildCount += 1 }
        defer { rebuiltSubscription.dispose() }

        environment.settings.transformer.objc.cType.isEnabled.toggle()

        try await waitUntil(timeout: Double(FindCorpusCoordinator.transformerRebuildDelayNanoseconds) / 1e9 + 10) { rebuildCount == 1 }
        try await settleMainQueue()
        try await waitUntil(timeout: 10) { !coordinator.hasWorkUnderWay }
        #expect(!recorder.hasFollowed(TestImages.libobjc), "the rebuild asked for the corpus of an image without an index")
        #expect(coordinator.buildStatesByImagePath[TestImages.libobjc] == nil, "the corpus printed under the old transformer still shows as built")
        let failedBuilds = coordinator.finishedBuilds.filter { finishedBuild in
            if case .failed = finishedBuild.outcome { return true }
            return false
        }
        #expect(failedBuilds.isEmpty, "\(failedBuilds)")
        await engine.stop()
    }

    /// An image a preparation left indexed — a batch's root, or a dependency while Keep Indexes of
    /// Dependencies is on — is rebuilt by the corpus coordinator itself, from its index: with
    /// background indexing off, no batch is dispatched again to prepare it.
    @Test("a transformer change asks for a build of an image prepared for search that kept its index")
    func transformerRebuildRequestsImagesPreparedWithTheirIndex() async throws {
        let fixture = try DerivedDataFixture()
        let environment = ViewModelTestEnvironment()
        environment.settings.search.isCorpusEnabled = true
        let engine = try await fixture.makeEngine("FindCorpusCoordinatorSearchPreparationTests.transformerKeepingIndex")
        let coordinator = environment.make { FindCorpusCoordinator(engine: engine) }
        defer { withExtendedLifetime(coordinator) {} }
        try await waitUntil(timeout: 30) { !coordinator.hasWorkUnderWay }
        let result = try await engine.prepareImageForSearch(at: TestImages.libobjc, transformer: environment.settings.transformer, keepsIndex: true)
        #expect(result.isIndexed)
        _ = try await nextValue(from: coordinator.$buildStatesByImagePath.asDriver(), timeout: 10) { $0[TestImages.libobjc]?.isBuilt == true }
        try await settleMainQueue()
        try await waitUntil(timeout: 10) { !coordinator.hasWorkUnderWay }
        let recorder = Recorder(coordinator)
        defer { recorder.dispose() }
        var rebuildCount = 0
        let rebuiltSubscription = coordinator.corporaRebuilt.emitOnNext { rebuildCount += 1 }
        defer { rebuiltSubscription.dispose() }

        environment.settings.transformer.objc.cType.isEnabled.toggle()

        try await waitUntil(timeout: Double(FindCorpusCoordinator.transformerRebuildDelayNanoseconds) / 1e9 + 10) { rebuildCount == 1 }
        try await settleMainQueue()
        #expect(recorder.hasFollowed(TestImages.libobjc), "the rebuild asked for no corpus of an image that kept its index")
        _ = try await nextValue(from: coordinator.$buildStatesByImagePath.asDriver(), timeout: 60) { $0[TestImages.libobjc]?.isBuilt == true }
        await engine.stop()
    }

    // MARK: - Support

    private static func imagePath(of node: FindResultNode) -> String? {
        if case .object(let object) = node.content {
            return object.imagePath
        }
        return nil
    }

    /// What the coordinator does from the moment it is made: every image it held a build request
    /// for, and every image it reported built.
    @MainActor
    private final class Recorder {
        private(set) var followedImagePaths: Set<String> = []

        private(set) var builtImagePaths: [String] = []

        private let subscriptions = CompositeDisposable()

        init(_ coordinator: FindCorpusCoordinator) {
            _ = subscriptions.insert(coordinator.$followedImagePaths.asDriver().driveOnNext { [weak self] imagePaths in
                guard let self else { return }
                followedImagePaths.formUnion(imagePaths)
            })
            _ = subscriptions.insert(coordinator.corpusBuilt.emitOnNext { [weak self] imagePath in
                guard let self else { return }
                builtImagePaths.append(imagePath)
            })
        }

        func hasFollowed(_ imagePath: String) -> Bool {
            followedImagePaths.contains(imagePath)
        }

        func dispose() {
            subscriptions.dispose()
        }
    }
}
