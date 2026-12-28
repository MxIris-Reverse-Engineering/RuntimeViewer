#if os(macOS)
import Foundation
import Testing
@testable import RuntimeViewerCore

/// `RuntimeEngine.removeIndex(ofImageAt:)` and `indexKeepingImagePaths`: an
/// image made searchable for Find can lose its index once its corpus is
/// stored, and the engine remembers which images a load that keeps the index
/// reached, which keep theirs (proposal `corpus-first-search-indexing`).
@Suite("Index removal")
struct IndexRemovalTests {
    private static let libobjcPath = "/usr/lib/libobjc.A.dylib"
    private static let observationPath = "/usr/lib/swift/libswiftObservation.dylib"
    private static let appKitPath = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"

    @Test("removing the index drops the image's Objective-C, Swift and C++ sections")
    func removingTheIndexRemovesBothSectionsOfTheImage() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "index-removal.sections")
        try await engine.connect()
        defer { Task { await engine.stop() } }
        _ = try await engine.objects(in: Self.libobjcPath, includesCPlusPlusObjects: true)
        let imagePath = engine.canonicalImagePath(Self.libobjcPath)
        #expect(await engine.objcSectionFactory.hasCachedSection(for: imagePath))
        #expect(await engine.swiftSectionFactory.hasCachedSection(for: imagePath))
        #expect(await engine.cPlusPlusSectionFactory.existingSection(for: imagePath) != nil)

        await engine.removeIndex(ofImageAt: Self.libobjcPath)

        #expect(await !engine.objcSectionFactory.hasCachedSection(for: imagePath))
        #expect(await !engine.swiftSectionFactory.hasCachedSection(for: imagePath))
        #expect(await engine.cPlusPlusSectionFactory.existingSection(for: imagePath) == nil)
    }

    @Test("an image whose index was removed is no longer indexed, and stays loaded")
    func imageIsNoLongerIndexedOnceItsIndexIsRemoved() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "index-removal.indexed")
        try await engine.connect()
        defer { Task { await engine.stop() } }
        try await engine.loadImageForBackgroundIndexing(at: Self.libobjcPath)
        #expect(try await engine.isImageIndexed(path: Self.libobjcPath))

        await engine.removeIndex(ofImageAt: Self.libobjcPath)

        #expect(try await !engine.isImageIndexed(path: Self.libobjcPath))
        let indexedImagePaths = try await engine.indexedImagePathList()
        #expect(!indexedImagePaths.contains(engine.canonicalImagePath(Self.libobjcPath)))
        #expect(try await engine.isImageLoaded(path: Self.libobjcPath))
    }

    @Test("removing one image's index leaves the other images indexed")
    func removingOneIndexLeavesOtherImagesIndexed() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "index-removal.others")
        try await engine.connect()
        defer { Task { await engine.stop() } }
        try await engine.loadImageForBackgroundIndexing(at: Self.libobjcPath)
        try await engine.loadImageForBackgroundIndexing(at: Self.observationPath)

        await engine.removeIndex(ofImageAt: Self.observationPath)

        #expect(try await engine.isImageIndexed(path: Self.libobjcPath))
        #expect(try await !engine.isImageIndexed(path: Self.observationPath))
        let indexedImagePaths = try await engine.indexedImagePathList()
        #expect(indexedImagePaths.contains(engine.canonicalImagePath(Self.libobjcPath)))
        // The kept image still answers from its section.
        #expect(try await !engine.objects(in: Self.libobjcPath).isEmpty)
    }

    @Test("loading an image for the user or for background indexing records it as keeping its index")
    func loadsRecordTheImageAsKeepingItsIndex() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "index-removal.loads")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        try await engine.loadImageForBackgroundIndexing(at: Self.observationPath)
        try await engine.loadImage(at: Self.libobjcPath)

        let indexKeepingImagePaths = await engine.indexKeepingImagePaths
        #expect(indexKeepingImagePaths.contains(engine.canonicalImagePath(Self.libobjcPath)))
        #expect(indexKeepingImagePaths.contains(engine.canonicalImagePath(Self.observationPath)))
    }

    @Test("listing an image's objects records it as keeping its index")
    func objectsOfAnImageRecordItAsKeepingItsIndex() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "index-removal.objects")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        _ = try await engine.objects(in: Self.libobjcPath)

        #expect(await engine.indexKeepingImagePaths.contains(engine.canonicalImagePath(Self.libobjcPath)))
    }

    /// The race this guards against — a search preparation removing the index
    /// while a request for the user waits for the sections — cannot be held
    /// open from a test: the sections are built in the factories, which take
    /// no gate. What closes it is the order, so that is what is tested: the
    /// image is recorded before the sections are, read while the request
    /// reports its first indexing progress. AppKit takes long enough to index
    /// that the request is still building then.
    @Test("loading an image for the user records it before its sections are built")
    func loadingAnImageRecordsItBeforeItsSectionsAreBuilt() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "index-removal.load-in-progress")
        try await engine.connect()
        defer { Task { await engine.stop() } }
        let imagePath = engine.canonicalImagePath(Self.appKitPath)
        let recording = RecordingWhileInProgress()

        try await engine.loadImage(at: Self.appKitPath) { _ in
            await recording.recordOnce { await engine.indexKeepingImagePaths.contains(imagePath) }
        }

        #expect(await recording.value == true)
    }

    @Test("listing an image's objects with progress records it before its sections are built")
    func listingObjectsRecordsTheImageBeforeItsSectionsAreBuilt() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "index-removal.objects-in-progress")
        try await engine.connect()
        defer { Task { await engine.stop() } }
        let imagePath = engine.canonicalImagePath(Self.appKitPath)
        let recording = RecordingWhileInProgress()

        for try await event in await engine.objectsWithProgress(in: Self.appKitPath) {
            if case .progress = event {
                await recording.recordOnce { await engine.indexKeepingImagePaths.contains(imagePath) }
            }
        }

        #expect(await recording.value == true)
    }

    @Test("a search preparation records the image as keeping its index only when it keeps it")
    func searchPreparationRecordsTheImageOnlyWhenItKeepsItsIndex() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "index-removal.preparation")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        _ = try await engine.prepareImageForSearch(at: Self.libobjcPath, transformer: .default, keepsIndex: true)
        _ = try await engine.prepareImageForSearch(at: Self.observationPath, transformer: .default, keepsIndex: false)

        let indexKeepingImagePaths = await engine.indexKeepingImagePaths
        #expect(indexKeepingImagePaths.contains(engine.canonicalImagePath(Self.libobjcPath)))
        #expect(!indexKeepingImagePaths.contains(engine.canonicalImagePath(Self.observationPath)))
    }

    @Test("loading an image whose index was removed indexes it again")
    func foregroundLoadIndexesAnImageWhoseIndexWasRemoved() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "index-removal.reload")
        try await engine.connect()
        defer { Task { await engine.stop() } }
        try await engine.loadImageForBackgroundIndexing(at: Self.libobjcPath)
        let objectsBeforeRemoval = try await engine.objects(in: Self.libobjcPath)
        await engine.removeIndex(ofImageAt: Self.libobjcPath)

        try await engine.loadImage(at: Self.libobjcPath)

        #expect(try await engine.isImageIndexed(path: Self.libobjcPath))
        let objectsAfterReload = try await engine.objects(in: Self.libobjcPath)
        #expect(Set(objectsAfterReload) == Set(objectsBeforeRemoval))
    }
}

/// The first answer a request in progress gave, and only that one.
private actor RecordingWhileInProgress {
    private(set) var value: Bool?

    private var hasAsked = false

    func recordOnce(_ answer: @Sendable () async -> Bool) async {
        guard !hasAsked else { return }
        hasAsked = true
        value = await answer()
    }
}
#endif
