#if os(macOS)
import Foundation
import Testing
@testable import RuntimeViewerCore

/// `RuntimeEngine.removeIndex(ofImageAt:)` and `userIndexedImagePaths`: an
/// image made searchable for Find can lose its index once its corpus is
/// stored, and the engine remembers which images a request made for the user
/// indexed, which keep theirs (proposal `corpus-first-search-indexing`).
@Suite("Index removal")
struct IndexRemovalTests {
    private static let libobjcPath = "/usr/lib/libobjc.A.dylib"
    private static let observationPath = "/usr/lib/swift/libswiftObservation.dylib"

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

    @Test("loading an image for the user records it as user-indexed; loading it for background indexing does not")
    func foregroundLoadRecordsTheImageAsUserIndexed() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "index-removal.foreground-load")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        try await engine.loadImageForBackgroundIndexing(at: Self.observationPath)
        try await engine.loadImage(at: Self.libobjcPath)

        let userIndexedImagePaths = await engine.userIndexedImagePaths
        #expect(userIndexedImagePaths.contains(engine.canonicalImagePath(Self.libobjcPath)))
        #expect(!userIndexedImagePaths.contains(engine.canonicalImagePath(Self.observationPath)))
    }

    @Test("listing an image's objects records it as user-indexed, also when background indexing built its sections")
    func objectsOfAnImageRecordItAsUserIndexed() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "index-removal.objects")
        try await engine.connect()
        defer { Task { await engine.stop() } }
        try await engine.loadImageForBackgroundIndexing(at: Self.observationPath)

        _ = try await engine.objects(in: Self.libobjcPath)
        _ = try await engine.objects(in: Self.observationPath)

        let userIndexedImagePaths = await engine.userIndexedImagePaths
        #expect(userIndexedImagePaths.contains(engine.canonicalImagePath(Self.libobjcPath)))
        #expect(userIndexedImagePaths.contains(engine.canonicalImagePath(Self.observationPath)))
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
#endif
