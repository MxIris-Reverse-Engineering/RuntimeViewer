import Foundation
import Testing
import RuntimeViewerCore

/// The Swift list marks the types an image imports from C and Objective-C
/// headers (`RuntimeObject.Properties.isCImported`), which the sidebar's
/// Filter Scope hides or keeps alone (proposal `c-imported-type-filter`).
///
/// `libswiftCoreAudio` is small and carries every case the flag decides
/// about: the C struct `AudioChannelLayout`, which the overlay extends with
/// members and with the nested types `UnsafePointer` and
/// `UnsafeMutablePointer`, and Swift types of the overlay's own, such as
/// `ManagedAudioChannelLayout`.
@Suite("C-imported type entries")
struct CImportedTypeEntryTests {
    private static let coreAudioPath = "/usr/lib/swift/libswiftCoreAudio.dylib"

    private static let importedStructName = "__C.AudioChannelLayout"

    private static func makeEngine(engineID: String) async throws -> RuntimeEngine {
        let engine = RuntimeEngine(source: .local, engineID: engineID)
        try await engine.connect()
        try await engine.loadImage(at: coreAudioPath)
        return engine
    }

    /// Every object the image lists, nested ones included.
    private static func allObjects(in engine: RuntimeEngine) async throws -> [RuntimeObject] {
        try await engine.objects(in: coreAudioPath).flatMap(\.withAllDescendants)
    }

    @Test("a struct imported from C carries the flag")
    func cImportedStructCarriesTheFlag() async throws {
        let engine = try await Self.makeEngine(engineID: "test-c-imported-struct-flag")
        let objects = try await Self.allObjects(in: engine)

        let importedStruct = try #require(
            objects.first { $0.kind == .swift(.type(.struct)) && $0.displayName == Self.importedStructName },
            "\(Self.importedStructName) is not listed"
        )
        #expect(importedStruct.properties.contains(.isCImported))
    }

    @Test("a type the image declares does not carry the flag")
    func typeDeclaredByTheImageDoesNotCarryTheFlag() async throws {
        let engine = try await Self.makeEngine(engineID: "test-c-imported-own-type")
        let objects = try await Self.allObjects(in: engine)

        let ownStruct = try #require(
            objects.first { $0.kind == .swift(.type(.struct)) && $0.displayName.hasSuffix("ManagedAudioChannelLayout") },
            "ManagedAudioChannelLayout is not listed"
        )
        #expect(!ownStruct.properties.contains(.isCImported))
    }

    /// Their names start with `__C.AudioChannelLayout.`, but their parent is
    /// the overlay's extension, not the imported struct.
    @Test("a type the image nests in its extension of a C type does not carry the flag", arguments: ["UnsafePointer", "UnsafeMutablePointer"])
    func typeNestedInTheImagesExtensionDoesNotCarryTheFlag(nestedTypeName: String) async throws {
        let engine = try await Self.makeEngine(engineID: "test-c-imported-nested-own-type-\(nestedTypeName)")
        let objects = try await Self.allObjects(in: engine)

        let nestedType = try #require(
            objects.first { $0.displayName.hasSuffix("AudioChannelLayout.\(nestedTypeName)") },
            "AudioChannelLayout.\(nestedTypeName) is not listed"
        )
        #expect(!nestedType.properties.contains(.isCImported))
    }

    @Test("a jump to a C-imported type lands on an object that carries the flag")
    func jumpTargetOfACImportedTypeCarriesTheFlag() async throws {
        let engine = try await Self.makeEngine(engineID: "test-c-imported-jump-target")
        let objects = try await Self.allObjects(in: engine)
        let importedStruct = try #require(objects.first { $0.displayName == Self.importedStructName })
        // The token as it reaches the engine from an interface printed for
        // another image: the mangled name, with that other image's path.
        let token = RuntimeObject(name: importedStruct.name, displayName: importedStruct.displayName, kind: importedStruct.kind, imagePath: "/usr/lib/libobjc.A.dylib", children: [])

        let interface = try #require(try await engine.interface(for: token, options: .init()), "The jump found no interface")

        #expect(interface.object.properties.contains(.isCImported))
    }
}

extension RuntimeObject {
    /// The object and every object nested in it, depth first.
    fileprivate var withAllDescendants: [RuntimeObject] {
        [self] + children.flatMap(\.withAllDescendants)
    }
}
