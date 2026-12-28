#if os(macOS)
import Foundation
import Testing
import RuntimeViewerCommunication
@testable import RuntimeViewerCore

/// `RuntimeEngine.searchableImagePathList()`: the images a text or member
/// search reads — a corpus in memory or one derived data holds — whether or
/// not they are indexed, and a search over an image whose index was removed
/// once its corpus was stored (proposal `corpus-first-search-indexing`).
@Suite("Searchable image paths", .serialized)
struct SearchableImagePathListTests {
    private static let libobjcPath = "/usr/lib/libobjc.A.dylib"

    /// The test process's own executable: outside the shared cache, and
    /// small enough to index quickly.
    private static let ownImagePath = DyldUtilities.mainExecutablePath()

    private static func makeEngine(_ label: String, derivedData: RuntimeDerivedDataStore?) async throws -> RuntimeEngine {
        let engine = RuntimeEngine(source: .local, engineID: "searchable-image-paths." + label)
        try await engine.connect()
        await engine.useDerivedDataStore(derivedData)
        return engine
    }

    @Test("the images with a corpus in memory or in derived data are listed, whether or not they are indexed")
    func searchableImagePathsListResidentAndStoredCorpora() async throws {
        let directory = try DerivedDataTestDirectory()
        // Keeps the shared cache's images only: the test process's own
        // executable has its corpus in memory and nowhere else.
        let derivedData = DerivedDataTestIdentities.store(in: directory, isSharedCacheImage: { DyldUtilities.isInDyldSharedCache($0) })
        let engine = try await Self.makeEngine("resident-and-stored", derivedData: derivedData)
        defer { Task { await engine.stop() } }
        let libobjcImagePath = engine.canonicalImagePath(Self.libobjcPath)
        let ownImagePath = engine.canonicalImagePath(Self.ownImagePath)
        #expect(try await engine.searchableImagePathList().isEmpty)

        let libobjcResult = try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: false)
        let ownImageResult = try await engine.prepareImageForSearch(at: Self.ownImagePath, transformer: .default, keepsIndex: false)

        guard case .built(_, isIndexed: false) = libobjcResult, case .built(_, isIndexed: true) = ownImageResult else {
            Issue.record("expected libobjc to lose its index and the executable to keep it, got \(libobjcResult) and \(ownImageResult)")
            return
        }
        #expect(try await engine.searchableImagePathList() == [libobjcImagePath, ownImagePath].sorted())
        #expect(try await !engine.indexedImagePathList().contains(libobjcImagePath))

        // Out of memory, a corpus derived data holds is still read by a
        // search; one it does not hold is gone, its image indexed or not.
        try await engine.evictResidentInterfaceCorpora()

        #expect(try await engine.searchableImagePathList() == [libobjcImagePath])
        #expect(try await engine.indexedImagePathList().contains(ownImagePath))
    }

    @Test("a text search finds the types of an image whose index was removed, as many as with its index kept")
    func searchFindsAnImageWhoseIndexWasRemoved() async throws {
        let removingDirectory = try DerivedDataTestDirectory()
        let keepingDirectory = try DerivedDataTestDirectory()
        let removing = try await Self.makeEngine("search.removing", derivedData: DerivedDataTestIdentities.store(in: removingDirectory))
        let keeping = try await Self.makeEngine("search.keeping", derivedData: DerivedDataTestIdentities.store(in: keepingDirectory))
        defer {
            Task {
                await removing.stop()
                await keeping.stop()
            }
        }
        let removedResult = try await removing.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: false)
        let keptResult = try await keeping.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: true)
        guard case .built(_, isIndexed: false) = removedResult, case .built(_, isIndexed: true) = keptResult else {
            Issue.record("expected one engine to remove the index and the other to keep it, got \(removedResult) and \(keptResult)")
            return
        }
        let query = RuntimeInterfaceSearchQuery(text: "NSObject", imagePaths: [Self.libobjcPath])

        let kept = try await Self.search(query, on: keeping)
        let removed = try await Self.search(query, on: removing)
        // Out of memory too: the search reads the corpus back from derived
        // data, still without the index.
        try await removing.evictResidentInterfaceCorpora()
        let readBack = try await Self.search(query, on: removing)

        #expect(kept.summary.totalMatchCount > 0)
        #expect(removed.summary.totalMatchCount == kept.summary.totalMatchCount)
        #expect(removed.matches == kept.matches)
        #expect(readBack.summary.totalMatchCount == kept.summary.totalMatchCount)
        #expect(readBack.matches == kept.matches)
        #expect(try await !removing.isImageIndexed(path: Self.libobjcPath))
    }

    @Test("a search limited to indexed images skips an image searchable without its index, and reads the indexed ones")
    func searchLimitedToIndexedImagesSkipsImagesWithoutIndex() async throws {
        let directory = try DerivedDataTestDirectory()
        let engine = try await Self.makeEngine("limited-to-indexed", derivedData: DerivedDataTestIdentities.store(in: directory))
        defer { Task { await engine.stop() } }
        let libobjcImagePath = engine.canonicalImagePath(Self.libobjcPath)
        let ownImagePath = engine.canonicalImagePath(Self.ownImagePath)
        let libobjcResult = try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: false)
        let ownImageResult = try await engine.prepareImageForSearch(at: Self.ownImagePath, transformer: .default, keepsIndex: true)
        guard case .built(_, isIndexed: false) = libobjcResult, case .built(_, isIndexed: true) = ownImageResult else {
            Issue.record("expected libobjc to lose its index and the executable to keep it, got \(libobjcResult) and \(ownImageResult)")
            return
        }

        let everyImage = try await Self.search(RuntimeInterfaceSearchQuery(text: "NSObject"), on: engine)
        let indexedImages = try await Self.search(RuntimeInterfaceSearchQuery(text: "NSObject", isLimitedToIndexedImages: true), on: engine)
        // A scope naming an image without its index leaves nothing to read.
        let pickedImageWithoutIndex = try await Self.search(RuntimeInterfaceSearchQuery(text: "NSObject", imagePaths: [Self.libobjcPath], isLimitedToIndexedImages: true), on: engine)
        let everyImageMembers = try await engine.searchMembers(RuntimeMemberSearchQuery(text: "init")) { _ in }
        let indexedImageMembers = try await engine.searchMembers(RuntimeMemberSearchQuery(text: "init", isLimitedToIndexedImages: true)) { _ in }

        #expect(Set(everyImage.summary.scannedImagePaths) == [libobjcImagePath, ownImagePath])
        #expect(everyImage.summary.totalMatchCount > 0)
        #expect(indexedImages.summary.scannedImagePaths == [ownImagePath])
        #expect(indexedImages.matches.allSatisfy { $0.object.imagePath == ownImagePath })
        #expect(pickedImageWithoutIndex.summary.scannedImagePaths.isEmpty)
        #expect(pickedImageWithoutIndex.summary.totalMatchCount == 0)
        // Every indexed image has its corpus, so none is reported unbuilt.
        #expect(indexedImages.summary.unbuiltIndexedImagePaths.isEmpty)
        #expect(Set(everyImageMembers.scannedImagePaths) == [libobjcImagePath, ownImagePath])
        #expect(indexedImageMembers.scannedImagePaths == [ownImagePath])
    }

    /// A peer of an earlier build sends a query without the key and ignores it in one it receives:
    /// it makes no image searchable without its index, so all it searches is indexed anyway.
    @Test("a query encoded without the indexed-images limit decodes unlimited, an unlimited one encodes no key, and a limited one round-trips")
    func indexedImagesLimitKeepsTheWireFormat() throws {
        let unlimited = RuntimeInterfaceSearchQuery(text: "value")
        let unlimitedObject = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(unlimited)) as? [String: Any])
        #expect(unlimitedObject["isLimitedToIndexedImages"] == nil)
        #expect(try JSONDecoder().decode(RuntimeInterfaceSearchQuery.self, from: JSONSerialization.data(withJSONObject: unlimitedObject)) == unlimited)

        let limited = RuntimeInterfaceSearchQuery(text: "value", isLimitedToIndexedImages: true)
        #expect(try JSONDecoder().decode(RuntimeInterfaceSearchQuery.self, from: JSONEncoder().encode(limited)).isLimitedToIndexedImages == true)

        let limitedMembers = RuntimeMemberSearchQuery(text: "value", isLimitedToIndexedImages: true)
        let unlimitedMembersObject = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(RuntimeMemberSearchQuery(text: "value"))) as? [String: Any])
        #expect(unlimitedMembersObject["isLimitedToIndexedImages"] == nil)
        #expect(try JSONDecoder().decode(RuntimeMemberSearchQuery.self, from: JSONEncoder().encode(limitedMembers)).isLimitedToIndexedImages == true)
    }

    @Test("an engine served by a process of another build is not asked")
    func searchableImagePathsAreAskedOnlyOfEnginesOfThisBuild() async throws {
        let engine = RuntimeEngine(
            source: .directTCP(name: "searchable-image-paths.unasked", host: "127.0.0.1", port: 1, role: .client),
            engineID: "searchable-image-paths.unasked"
        )

        let error = await #expect(throws: RuntimeNetworkRequestError.self) {
            _ = try await engine.searchableImagePathList()
        }

        #expect(error?.isUnknownCommand == true)
    }

    private static func search(_ query: RuntimeInterfaceSearchQuery, on engine: RuntimeEngine) async throws -> (summary: RuntimeInterfaceSearchSummary, matches: Set<RuntimeInterfaceSearchMatch>) {
        let collector = MatchCollector()
        let summary = try await engine.searchInterfaces(query) { matches in
            await collector.append(matches)
        }
        return (summary, Set(await collector.matches))
    }

    private actor MatchCollector {
        private(set) var matches: [RuntimeInterfaceSearchMatch] = []

        func append(_ newMatches: [RuntimeInterfaceSearchMatch]) {
            matches += newMatches
        }
    }
}
#endif
