#if os(macOS)
import Foundation
import Testing
import Combine
import RuntimeViewerCommunication
@testable import RuntimeViewerCore

/// `RuntimeEngine.prepareImageForSearch(at:transformer:keepsIndex:)`: an
/// image whose corpus is at hand is made searchable without being indexed;
/// any other is indexed, printed and stored, and loses the index the request
/// built when the caller does not keep it — unless it was indexed before, a
/// load that keeps its index reached it meanwhile, or it has no derived data
/// to read its corpus back from. A caller keeping the index has the image
/// indexed even when its corpus is read back (proposal
/// `corpus-first-search-indexing`).
@Suite("Image search preparation", .serialized)
struct ImageSearchPreparationTests {
    private static let libobjcPath = "/usr/lib/libobjc.A.dylib"

    /// The test process's own executable: outside the shared cache, and
    /// small enough to index quickly.
    private static let ownImagePath = DyldUtilities.mainExecutablePath()

    private static func makeEngine(_ label: String, derivedData: RuntimeDerivedDataStore?) async throws -> RuntimeEngine {
        let engine = RuntimeEngine(source: .local, engineID: "search-preparation." + label)
        try await engine.connect()
        await engine.useDerivedDataStore(derivedData)
        return engine
    }

    @Test("an image whose corpus derived data holds is made searchable without being loaded or indexed")
    func preparingAnImageWithAStoredCorpusDoesNotIndexIt() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory)
        let printing = try await Self.makeEngine("stored.printing", derivedData: derivedData)
        try await printing.loadImage(at: Self.libobjcPath)
        let printedSummary = try await printing.buildInterfaceCorpus(for: Self.libobjcPath, transformer: .default)
        await printing.stop()

        let engine = try await Self.makeEngine("stored.restoring", derivedData: derivedData)
        defer { Task { await engine.stop() } }
        let announcements = Recorder(listeningTo: engine.imageDidBecomeSearchablePublisher.map(\.imagePath))

        let result = try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: false)

        guard case .restored(let restoredImage, isIndexed: false) = result else {
            Issue.record("expected the corpus to be restored and the image left unindexed, got \(result)")
            return
        }
        #expect(restoredImage.summary == printedSummary)
        #expect(try await !engine.isImageIndexed(path: Self.libobjcPath))
        #expect(await !engine.loadedImagePaths.contains(engine.canonicalImagePath(Self.libobjcPath)))
        #expect(try await engine.interfaceCorpusCoverage().statesByImagePath[engine.canonicalImagePath(Self.libobjcPath)] == .built(printedSummary))
        #expect(announcements.values == [Self.libobjcPath])
    }

    @Test("an image without a corpus is indexed, printed and stored as derived data")
    func preparingAnImageWithoutACorpusIndexesPrintsAndStoresIt() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory)
        let engine = try await Self.makeEngine("unstored", derivedData: derivedData)
        defer { Task { await engine.stop() } }
        let imagePath = engine.canonicalImagePath(Self.libobjcPath)

        let result = try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: true)

        guard case .built(let summary, isIndexed: true) = result else {
            Issue.record("expected the image to be built and kept indexed, got \(result)")
            return
        }
        #expect(summary.objectCount > 0)
        #expect(try await engine.isImageIndexed(path: Self.libobjcPath))
        #expect(try await engine.interfaceCorpusCoverage().statesByImagePath[imagePath] == .built(summary))
        let storedSummary = await RuntimeInterfaceCorpusStore.readStoredSummary(from: derivedData, imagePath: imagePath, transformer: .default)
        #expect(storedSummary == summary)
    }

    @Test("without keeping the index, the index the request built is removed once the corpus is stored")
    func preparationWithoutKeepingTheIndexRemovesTheIndexItBuilt() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory)
        let engine = try await Self.makeEngine("removes-index", derivedData: derivedData)
        defer { Task { await engine.stop() } }
        let imagePath = engine.canonicalImagePath(Self.libobjcPath)
        let indexAnnouncements = Recorder(listeningTo: engine.imageDidIndexPublisher)
        let searchableAnnouncements = Recorder(listeningTo: engine.imageDidBecomeSearchablePublisher)

        let result = try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: false)

        guard case .built(let summary, isIndexed: false) = result else {
            Issue.record("expected the image to be built and its index removed, got \(result)")
            return
        }
        #expect(try await !engine.isImageIndexed(path: Self.libobjcPath))
        #expect(await engine.loadedImagePaths.contains(imagePath))
        // Still searchable: the corpus is in the store and in derived data.
        #expect(try await engine.interfaceCorpusCoverage().statesByImagePath[imagePath] == .built(summary))
        #expect(await RuntimeInterfaceCorpusStore.readStoredSummary(from: derivedData, imagePath: imagePath, transformer: .default) == summary)
        #expect(indexAnnouncements.values.isEmpty)
        #expect(searchableAnnouncements.values.map(\.imagePath) == [Self.libobjcPath])
        #expect(searchableAnnouncements.values.map(\.result) == [result])
    }

    @Test("an image indexed before the request keeps its index")
    func preparationKeepsAnImageIndexedBeforeTheRequest() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory)
        let engine = try await Self.makeEngine("indexed-before", derivedData: derivedData)
        defer { Task { await engine.stop() } }
        try await engine.loadImageForBackgroundIndexing(at: Self.libobjcPath)

        let result = try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: false)

        guard case .built(_, isIndexed: true) = result else {
            Issue.record("expected the image to stay indexed, got \(result)")
            return
        }
        #expect(try await engine.isImageIndexed(path: Self.libobjcPath))
    }

    @Test("an image opened for the user while it was being prepared keeps its index")
    func preparationKeepsAnImageOpenedMeanwhile() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory)
        let engine = try await Self.makeEngine("opened-meanwhile", derivedData: nil)
        defer { Task { await engine.stop() } }
        // Holds the corpus build once it has printed, before it is stored:
        // the index is built and the request has not decided yet.
        let assemblyGate = RuntimeInterfaceCorpusStoreTests.Gate()
        await engine.useInterfaceCorpusStore(RuntimeInterfaceCorpusStore(
            builder: engine,
            derivedData: derivedData,
            assembleEntries: { prints in
                await assemblyGate.wait()
                return RuntimeInterfaceCorpusAssembly.entries(from: prints)
            }
        ))
        let preparation = Task {
            try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: false)
        }
        try await assemblyGate.waitForWaiters(timeout: 120)

        _ = try await engine.objects(in: Self.libobjcPath)
        assemblyGate.open()
        let result = try await preparation.value

        guard case .built(_, isIndexed: true) = result else {
            Issue.record("expected the image to stay indexed, got \(result)")
            return
        }
        #expect(try await engine.isImageIndexed(path: Self.libobjcPath))
    }

    @Test("an image indexed for background indexing while it was being prepared keeps its index")
    func preparationKeepsAnImageIndexedForBackgroundIndexingMeanwhile() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory)
        let engine = try await Self.makeEngine("background-indexed-meanwhile", derivedData: nil)
        defer { Task { await engine.stop() } }
        // Holds the corpus build once it has printed, before it is stored:
        // the index is built and the request has not decided yet.
        let assemblyGate = RuntimeInterfaceCorpusStoreTests.Gate()
        await engine.useInterfaceCorpusStore(RuntimeInterfaceCorpusStore(
            builder: engine,
            derivedData: derivedData,
            assembleEntries: { prints in
                await assemblyGate.wait()
                return RuntimeInterfaceCorpusAssembly.entries(from: prints)
            }
        ))
        let preparation = Task {
            try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: false)
        }
        try await assemblyGate.waitForWaiters(timeout: 120)

        // An index batch reaching the same image: an Always Index row's
        // dependency that is also below the main executable.
        try await engine.loadImageForBackgroundIndexing(at: Self.libobjcPath)
        assemblyGate.open()
        let result = try await preparation.value

        guard case .built(_, isIndexed: true) = result else {
            Issue.record("expected the image to stay indexed, got \(result)")
            return
        }
        #expect(try await engine.isImageIndexed(path: Self.libobjcPath))
    }

    @Test("keeping the index indexes an image whose corpus derived data holds, and reads the corpus back instead of printing it")
    func keepingTheIndexIndexesAnImageWhoseCorpusIsStored() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory)
        let printing = try await Self.makeEngine("stored-kept.printing", derivedData: derivedData)
        try await printing.loadImage(at: Self.libobjcPath)
        let printedSummary = try await printing.buildInterfaceCorpus(for: Self.libobjcPath, transformer: .default)
        await printing.stop()

        let engine = try await Self.makeEngine("stored-kept.restoring", derivedData: derivedData)
        defer { Task { await engine.stop() } }
        let indexAnnouncements = Recorder(listeningTo: engine.imageDidIndexPublisher)

        let result = try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: true)

        guard case .restored(_, isIndexed: true) = result else {
            Issue.record("expected the corpus to be read back and the image indexed, got \(result)")
            return
        }
        #expect(try await engine.isImageIndexed(path: Self.libobjcPath))
        #expect(try await engine.interfaceCorpusCoverage().statesByImagePath[engine.canonicalImagePath(Self.libobjcPath)] == .built(printedSummary))
        #expect(indexAnnouncements.values == [Self.libobjcPath])
    }

    @Test("an image outside the shared cache keeps its index: derived data cannot hold its corpus")
    func preparationKeepsAnImageOutsideTheSharedCache() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory, isSharedCacheImage: { DyldUtilities.isInDyldSharedCache($0) })
        let engine = try await Self.makeEngine("outside-cache", derivedData: derivedData)
        defer { Task { await engine.stop() } }
        #expect(!DyldUtilities.isInDyldSharedCache(Self.ownImagePath))

        let result = try await engine.prepareImageForSearch(at: Self.ownImagePath, transformer: .default, keepsIndex: false)

        guard case .built(_, isIndexed: true) = result else {
            Issue.record("expected the image to stay indexed, got \(result)")
            return
        }
        #expect(try await engine.isImageIndexed(path: Self.ownImagePath))
    }

    @Test("keeping the index leaves the image indexed and announces it as indexed")
    func keepingTheIndexLeavesTheImageIndexed() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory)
        let engine = try await Self.makeEngine("keeps-index", derivedData: derivedData)
        defer { Task { await engine.stop() } }
        let indexAnnouncements = Recorder(listeningTo: engine.imageDidIndexPublisher)

        let result = try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: true)

        guard case .built(_, isIndexed: true) = result else {
            Issue.record("expected the image to stay indexed, got \(result)")
            return
        }
        #expect(try await engine.indexedImagePathList().contains(engine.canonicalImagePath(Self.libobjcPath)))
        #expect(indexAnnouncements.values == [Self.libobjcPath])
    }

    #if arch(arm64)
    @Test("a shared cache image an engine borrows is prepared by its owner, which keeps the corpus")
    func preparationIsRoutedToTheOwnerOfABorrowedImage() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory)
        let partition = try #require(RuntimeSharedCachePartition.current())
        let owner = try await Self.makeEngine("routing.owner", derivedData: derivedData)
        let borrower = try await Self.makeEngine("routing.borrower", derivedData: nil)
        await borrower.setSharedCacheOwners(RuntimeSharedCacheOwners(partition: partition, macOS: owner, macCatalyst: nil))
        defer {
            Task {
                await borrower.stop()
                await owner.stop()
            }
        }
        let ownerAnnouncements = Recorder(listeningTo: owner.imageDidBecomeSearchablePublisher.map(\.imagePath))
        let borrowerAnnouncements = Recorder(listeningTo: borrower.imageDidBecomeSearchablePublisher.map(\.imagePath))

        let result = try await borrower.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: true)

        guard case .built(let summary, isIndexed: true) = result else {
            Issue.record("expected the owner to build the image, got \(result)")
            return
        }
        #expect(await owner._isImageIndexed(path: Self.libobjcPath))
        #expect(await !borrower._isImageIndexed(path: Self.libobjcPath))
        #expect(try await owner.interfaceCorpusCoverage().statesByImagePath[owner.canonicalImagePath(Self.libobjcPath)] == .built(summary))
        #expect(ownerAnnouncements.values == [Self.libobjcPath])
        #expect(borrowerAnnouncements.values == [Self.libobjcPath])
    }
    #endif

    @Test("only engines served by a process of this build are asked to prepare images; the others refuse without asking")
    func onlyEnginesOfThisBuildPrepareImagesForSearch() async throws {
        let preparingSources: [RuntimeSource] = [
            .local,
            .file(name: "file", url: URL(fileURLWithPath: "/usr/lib/libobjc.A.dylib")),
            .frameworkInstance(name: "frameworks", frameworkURL: URL(fileURLWithPath: "/Library/Frameworks/Example.framework"), identifier: "framework-instance"),
            .remote(name: "My Mac (Mac Catalyst)", identifier: .macCatalyst, role: .client),
        ]
        let otherSources: [RuntimeSource] = [
            .remote(name: "injected", identifier: "com.example.injected", role: .client),
            .bonjour(name: "device", identifier: "device", role: .client),
            .localSocket(name: "sandboxed", identifier: "sandboxed", role: .client),
            .directTCP(name: "direct", host: "127.0.0.1", port: 1, role: .client),
            .injectedTCP(name: "device payload", host: "127.0.0.1", port: 1, identifier: "claim", role: .client),
        ]
        for source in preparingSources {
            #expect(RuntimeEngine(source: source, engineID: "search-preparation.gate.\(source)").preparesImagesForSearch, "\(source)")
        }
        for source in otherSources {
            #expect(!RuntimeEngine(source: source, engineID: "search-preparation.gate.\(source)").preparesImagesForSearch, "\(source)")
        }

        let engine = RuntimeEngine(
            source: .directTCP(name: "search-preparation.unasked", host: "127.0.0.1", port: 1, role: .client),
            engineID: "search-preparation.unasked"
        )
        let error = await #expect(throws: RuntimeNetworkRequestError.self) {
            _ = try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: false)
        }
        #expect(error?.isUnknownCommand == true)
    }
}

/// Every value a publisher emits, recorded as it arrives.
private final class Recorder<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()

    private var recordedValues: [Value] = []

    private var subscription: AnyCancellable?

    init(listeningTo publisher: some Publisher<Value, Never>) {
        subscription = publisher.sink { [weak self] value in
            guard let self else { return }
            lock.withLock { self.recordedValues.append(value) }
        }
    }

    var values: [Value] {
        lock.withLock { recordedValues }
    }
}
#endif
