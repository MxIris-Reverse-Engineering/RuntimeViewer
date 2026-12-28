import Testing
import Foundation
import RuntimeViewerCore

/// Relationships must not depend on anyone watching the progress.
///
/// They once came through the indexer's event handler, which was installed only
/// for a caller with a progress stream (Evolution 0007). Most images are indexed
/// without one — `_loadImage(at:)` and background indexing pass none — so that
/// condition would have emptied the Relationships pane for nearly every image,
/// with no error anywhere. The indexer builds its relationship table by itself
/// now, when it is asked to (`recordsRelationships`), and an indexer nobody
/// asked keeps just as quiet about having none.
///
/// This test therefore drives the *no-progress-stream* route deliberately:
/// `loadImage(at:)` creates its sections without a continuation.
@Suite("Relationships without a progress stream")
struct RelationshipsWithoutProgressStreamTests {
    private enum Anchors {
        static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Foundation"
        static let libobjcPath = "/usr/lib/libobjc.A.dylib"
    }

    @Test("Images loaded without a progress stream still resolve relationships")
    func relationshipsSurviveWithoutProgressStream() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "test-rel-no-progress")
        try await engine.connect()

        // `loadImage(at:)` builds its sections with no progress continuation —
        // how most images are indexed.
        try await engine.loadImage(at: Anchors.libobjcPath)
        try await engine.loadImage(at: Anchors.foundationPath)

        var nsObject: RuntimeObject?
        for imagePath in await engine.loadedImagePaths {
            let objects = try await engine.objects(in: imagePath)
            if let match = objects.first(where: { $0.name == "NSObject" && $0.kind == .objc(.type(.class)) }) {
                nsObject = match
                break
            }
        }
        let anchor = try #require(nsObject, "NSObject not found in the loaded images.")

        let relationships = try await engine.relationships(for: anchor)

        #expect(
            !relationships.subclasses.isEmpty,
            """
            NSObject resolved zero subclasses. This is what an indexer that was \
            not asked to record relationships looks like: no error, just an empty \
            pane.
            """
        )
        #expect(relationships.subclasses.contains { $0.displayName == "NSString" })
    }

    @Test("ObjC protocol conformers survive without a progress stream")
    func conformersSurviveWithoutProgressStream() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "test-rel-no-progress-conformers")
        try await engine.connect()
        try await engine.loadImage(at: Anchors.foundationPath)

        let objects = try await engine.objects(in: Anchors.foundationPath)
        let anchor = try #require(
            objects.first(where: { $0.name == "NSCopying" && $0.kind == .objc(.type(.protocol)) }),
            "NSCopying not found in Foundation."
        )

        let relationships = try await engine.relationships(for: anchor)
        #expect(!relationships.conformingTypes.isEmpty)
    }
}
