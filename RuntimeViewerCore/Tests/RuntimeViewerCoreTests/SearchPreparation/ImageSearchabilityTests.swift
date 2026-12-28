#if os(macOS)
import Foundation
import Testing
import RuntimeViewerCommunication
@testable import RuntimeViewerCore

/// `RuntimeEngine.isImageSearchable(path:transformer:)`, what a search batch's
/// walk leaves images out by, and a search batch on a real engine: the root
/// keeps its index, a dependency is searchable without one (proposal
/// `corpus-first-search-indexing`).
@Suite("Image searchability", .serialized)
final class ImageSearchabilityTests {
    private static let libobjcPath = "/usr/lib/libobjc.A.dylib"

    private static let otherTransformer: Transformer.Configuration = {
        var transformer = Transformer.Configuration()
        transformer.objc.cType.isEnabled = true
        transformer.objc.cType.replacements[.double] = "CGFloat"
        return transformer
    }()

    private static func makeEngine(_ label: String, derivedData: RuntimeDerivedDataStore?) async throws -> RuntimeEngine {
        let engine = RuntimeEngine(source: .local, engineID: "image-searchability." + label)
        try await engine.connect()
        await engine.useDerivedDataStore(derivedData)
        return engine
    }

    @Test("an image is searchable under the transformer its corpus was printed with, and under no other")
    func imageIsSearchableOnceItsCorpusIsBuiltUnderTheTransformer() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory)
        let engine = try await Self.makeEngine("transformer", derivedData: derivedData)
        defer { Task { await engine.stop() } }
        #expect(try await !engine.isImageSearchable(path: Self.libobjcPath, transformer: .default))

        _ = try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: false)

        #expect(try await engine.isImageSearchable(path: Self.libobjcPath, transformer: .default))
        #expect(try await !engine.isImageSearchable(path: Self.libobjcPath, transformer: Self.otherTransformer))
        // Searchable without an index.
        #expect(try await !engine.isImageIndexed(path: Self.libobjcPath))
    }

    @Test("an image indexed but without a corpus is not searchable")
    func indexedImageWithoutACorpusIsNotSearchable() async throws {
        let engine = try await Self.makeEngine("indexed", derivedData: nil)
        defer { Task { await engine.stop() } }

        try await engine.loadImageForBackgroundIndexing(at: Self.libobjcPath)

        #expect(try await !engine.isImageSearchable(path: Self.libobjcPath, transformer: .default))
    }

    @Test("an engine of another build is not asked: its images count as not searchable")
    func imageSearchabilityIsAskedOnlyOfEnginesOfThisBuild() async throws {
        // Never connected: a request sent would throw, not answer false.
        let engine = RuntimeEngine(
            source: .directTCP(name: "image-searchability.unasked", host: "127.0.0.1", port: 1, role: .client),
            engineID: "image-searchability.unasked"
        )

        #expect(try await !engine.isImageSearchable(path: Self.libobjcPath, transformer: .default))
    }

    #if arch(arm64)
    @Test("a shared cache image an engine borrows is searchable when its owner has its corpus")
    func searchabilityOfABorrowedImageIsTheOwners() async throws {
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

        _ = try await owner.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: false)

        #expect(try await borrower.isImageSearchable(path: Self.libobjcPath, transformer: .default))
        #expect(await !borrower._isImageSearchable(path: Self.libobjcPath, transformer: .default))
    }
    #endif

    @Test("a search batch on a local engine keeps its root indexed and leaves its dependencies searchable without an index")
    func searchBatchOnALocalEngineRemovesOnlyTheDependencyIndexes() async throws {
        let directory = try DerivedDataTestDirectory()
        let derivedData = DerivedDataTestIdentities.store(in: directory)
        let engine = try await Self.makeEngine("batch", derivedData: derivedData)
        defer { Task { await engine.stop() } }
        let manager = await engine.backgroundIndexingManager
        let events = await manager.events

        let identifier = try #require(await manager.startBatch(
            rootImagePath: Self.libobjcPath, depth: 1, maxConcurrency: 2, reason: .manual,
            mode: .search(transformer: .default, keepsDependencyIndexes: false)
        ))
        var finishedBatch: RuntimeIndexingBatch?
        for await event in events {
            if case .batchFinished(let batch) = event, batch.id == identifier {
                finishedBatch = batch
                break
            }
        }

        let batch = try #require(finishedBatch)
        let dependencyPaths = batch.items.filter { $0.state == .completed && $0.id != Self.libobjcPath }.map(\.id)
        #expect(!dependencyPaths.isEmpty, "\(batch.items)")
        #expect(try await engine.isImageIndexed(path: Self.libobjcPath))
        #expect(try await engine.isImageSearchable(path: Self.libobjcPath, transformer: .default))
        for dependencyPath in dependencyPaths {
            #expect(try await !engine.isImageIndexed(path: dependencyPath), "\(dependencyPath)")
            #expect(try await engine.isImageSearchable(path: dependencyPath, transformer: .default), "\(dependencyPath)")
        }
    }
}
#endif
