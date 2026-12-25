import Foundation
import Testing
@testable import RuntimeViewerCore

/// A jump finds the image defining a Swift type by the type's mangled name, in
/// a table every indexed image adds its types to. An image that uses a type
/// imported from C carries a descriptor of it, so several images define one
/// name, and the image indexed first stands for it. Preparing an image for
/// search removes its index again, which must not take the name away from the
/// images still indexed: the type could then be reached from none of them. The
/// codebase audit's CA.51.
///
/// `libswiftsimd` and `libswiftSpatial` both carry descriptors of the matrix
/// types of `simd` (read off macOS 27.2).
@Suite("Looking up a type several images define, after one loses its index", .serialized)
struct CrossImageTypeLookupAfterIndexRemovalTests {
    private static let simdPath = "/usr/lib/swift/libswiftsimd.dylib"

    private static let spatialPath = "/usr/lib/swift/libswiftSpatial.dylib"

    /// The mangled names of the types both images define.
    private static func sharedCandidateIDs(in factory: RuntimeSwiftSectionFactory<RuntimeLoadedImageReading>) async throws -> [String] {
        let simdSection = try await factory.section(for: simdPath).section
        let spatialSection = try await factory.section(for: spatialPath).section
        let simdCandidateIDs = await Set(simdSection.candidateIDMapping().keys)
        let spatialCandidateIDs = await Set(spatialSection.candidateIDMapping().keys)
        return simdCandidateIDs.intersection(spatialCandidateIDs).sorted()
    }

    @Test("the type is found in an image still indexed, whichever loses its index")
    func typeIsFoundInAnImageStillIndexed() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "CrossImageTypeLookupAfterIndexRemovalTests")
        try await engine.connect()
        // Loaded into the process, which the factory below then reads.
        try await engine.loadImage(at: Self.simdPath)
        try await engine.loadImage(at: Self.spatialPath)
        let factory = RuntimeSwiftSectionFactory()
        _ = try await factory.section(for: Self.simdPath)
        let candidateIDs = try await Self.sharedCandidateIDs(in: factory)
        try #require(!candidateIDs.isEmpty, "the two images share no type")
        for candidateID in candidateIDs {
            #expect(await factory.imagePath(definingTypeWithCandidateID: candidateID) == Self.simdPath)
        }

        await factory.removeSection(for: Self.simdPath)

        for candidateID in candidateIDs {
            #expect(await factory.imagePath(definingTypeWithCandidateID: candidateID) == Self.spatialPath)
            #expect(await factory.indexedType(forCandidateID: candidateID)?.imagePath == Self.spatialPath)
        }

        // Indexed again, the first image comes after the one that stands for the types now, and
        // takes over when that one goes.
        _ = try await factory.section(for: Self.simdPath)
        await factory.removeSection(for: Self.spatialPath)

        for candidateID in candidateIDs {
            #expect(await factory.imagePath(definingTypeWithCandidateID: candidateID) == Self.simdPath)
        }

        await factory.removeSection(for: Self.simdPath)

        for candidateID in candidateIDs {
            #expect(await factory.imagePath(definingTypeWithCandidateID: candidateID) == nil)
        }
    }
}
