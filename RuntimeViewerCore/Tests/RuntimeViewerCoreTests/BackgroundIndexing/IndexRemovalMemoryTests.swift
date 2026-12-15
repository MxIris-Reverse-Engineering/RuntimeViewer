#if os(macOS)
import Foundation
import Testing
@testable import RuntimeViewerCore

/// Removing an image's index has to give back the memory indexing it took,
/// not just forget the sections: an aggregate indexer or a cross-image table
/// that kept a reference would keep the whole parsed index resident, which is
/// what corpus-first search indexing removes indexes to avoid (proposal
/// `corpus-first-search-indexing`).
///
/// Measured in a process of its own (an exit test), so that what other suites
/// allocate does not move the reading: the bytes malloc has handed out and not
/// taken back. AppKit is mapped and Foundation indexed before the first
/// reading, so the reading after indexing AppKit counts AppKit's index alone,
/// and not the process-wide caches every first index fills — among them the
/// struct and union field names of the shared cache, which the first index
/// starts harvesting in the background and the process keeps; the first
/// reading waits for that harvest.
@Suite("Index removal memory")
struct IndexRemovalMemoryTests {
    @Test("removing AppKit's index gives back at least four fifths of what indexing it took")
    func removingAnIndexGivesBackWhatIndexingItTook() async {
        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            let foundationPath = "/System/Library/Frameworks/Foundation.framework/Foundation"
            let appKitPath = "/System/Library/Frameworks/AppKit.framework/AppKit"
            let engine = RuntimeEngine(source: .local, engineID: "test-index-removal-memory")
            try await engine.connect()
            try await engine.loadImageForBackgroundIndexing(at: foundationPath)
            // Another module reads an actor's constant only across the actor.
            let objcSectionFactory = await engine.objcSectionFactory
            let factory = try #require(objcSectionFactory as? RuntimeObjCSectionFactory<RuntimeLoadedImageReading>)
            let allocatedBeforeHarvestWait = allocatedByteCount()
            _ = await factory.fieldNameIndex()
            let allocatedAfterHarvestWait = allocatedByteCount()
            print("waiting for the field name harvest: \((allocatedAfterHarvestWait - allocatedBeforeHarvestWait) / 1_048_576) MB more in use")
            try DyldUtilities.loadImage(at: appKitPath)
            try await Task.sleep(for: .seconds(1))
            let allocatedBeforeIndexing = allocatedByteCount()

            try await engine.loadImageForBackgroundIndexing(at: appKitPath)
            let allocatedAfterIndexing = allocatedByteCount()
            await engine.removeIndex(ofImageAt: appKitPath)
            try await Task.sleep(for: .seconds(3))
            let allocatedAfterRemoval = allocatedByteCount()

            let indexingByteCount = allocatedAfterIndexing - allocatedBeforeIndexing
            let removalByteCount = allocatedAfterIndexing - allocatedAfterRemoval
            print("before indexing AppKit: \(allocatedBeforeIndexing / 1_048_576) MB in use")
            print("after indexing AppKit: \(allocatedAfterIndexing / 1_048_576) MB in use (+\(indexingByteCount / 1_048_576) MB)")
            print("after removing its index: \(allocatedAfterRemoval / 1_048_576) MB in use (-\(removalByteCount / 1_048_576) MB, \(removalByteCount * 100 / max(indexingByteCount, 1))% given back)")
            #expect(indexingByteCount > 0)
            #expect(removalByteCount * 5 >= indexingByteCount * 4, "indexing AppKit took \(indexingByteCount) bytes; removing its index gave back \(removalByteCount)")
            withExtendedLifetime(engine) {}
        }
        if let standardOutputContent = result?.standardOutputContent {
            print(String(decoding: standardOutputContent, as: UTF8.self), terminator: "")
        }
    }
}

/// The bytes malloc has handed out in this process and not taken back, over
/// all of its zones.
private func allocatedByteCount() -> Int {
    var statistics = malloc_statistics_t()
    malloc_zone_statistics(nil, &statistics)
    return statistics.size_in_use
}
#endif
