import Foundation
import Testing
import RuntimeViewerCore

/// A protocol for this test bundle to conform types imported from C to.
protocol CImportedTypeConformanceFixture {}

/// An extension and a conformance this test bundle gives `ComparisonResult`,
/// Foundation's `NS_CLOSED_ENUM` `NSComparisonResult`, which Swift mangles with
/// a struct's suffix (`So18NSComparisonResultV`) although its descriptor is an
/// enum's. The conformance makes the bundle carry the type's descriptor.
extension ComparisonResult: CImportedTypeConformanceFixture {}

extension ComparisonResult {
    static var cImportedEnumExtensionFixture: Int { 0 }
}

/// A conformance this test bundle gives `CFString`, a Core Foundation type the
/// Clang importer imports as a class; its name is the `CFStringRef` typedef's.
extension CFString: CImportedTypeConformanceFixture {}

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

    // MARK: - The image's own extensions and conformances

    /// A member of the overlay's extension of `AudioChannelLayout`, which the
    /// imported struct itself does not have.
    private static let ownExtensionMemberName = "sizeInBytes"

    private static func object(in objects: [RuntimeObject], kind: RuntimeObjectKind, endingWith nameSuffix: String) throws -> RuntimeObject {
        try #require(
            objects.first { $0.kind == kind && $0.displayName.hasSuffix(nameSuffix) },
            "No \(kind) entry for \(nameSuffix); listed: \(objects.filter { $0.displayName.contains(nameSuffix) }.map { "\($0.kind) \($0.displayName)" })"
        )
    }

    private static func interfaceText(of object: RuntimeObject, in engine: RuntimeEngine) async throws -> String {
        let interface = try await engine.interface(for: object, options: .init())
        return try #require(interface?.interfaceString.string, "No interface for \(object.kind) \(object.displayName)")
    }

    @Test("the image's own extension of a C type is listed as an extension entry without the flag")
    func ownExtensionOfACImportedTypeIsListedAsAnExtensionEntry() async throws {
        let engine = try await Self.makeEngine(engineID: "test-c-imported-own-extension-entry")
        let objects = try await Self.allObjects(in: engine)

        let extensionEntry = try Self.object(in: objects, kind: .swift(.extension(.struct)), endingWith: "AudioChannelLayout")

        #expect(!extensionEntry.properties.contains(.isCImported))
        #expect(try await Self.interfaceText(of: extensionEntry, in: engine).contains(Self.ownExtensionMemberName))
    }

    @Test("extension and conformance entries never carry the flag")
    func extensionAndConformanceEntriesNeverCarryTheFlag() async throws {
        let engine = try await Self.makeEngine(engineID: "test-c-imported-extension-entries-unflagged")
        let objects = try await Self.allObjects(in: engine)

        let extensionAndConformanceEntries = objects.filter {
            switch $0.kind {
            case .swift(.extension), .swift(.conformance): true
            default: false
            }
        }
        try #require(!extensionAndConformanceEntries.isEmpty, "libswiftCoreAudio should list extension and conformance entries")
        let flaggedEntries = extensionAndConformanceEntries.filter { $0.properties.contains(.isCImported) }
        #expect(flaggedEntries.isEmpty, "Flagged: \(flaggedEntries.map { "\($0.kind) \($0.displayName)" })")
    }

    @Test("a C type's entry prints neither the image's own extension of it nor the types declared there")
    func cImportedTypeEntryDoesNotPrintTheImagesOwnExtensions() async throws {
        let engine = try await Self.makeEngine(engineID: "test-c-imported-type-entry-without-own-extension")
        let objects = try await Self.allObjects(in: engine)
        let typeEntry = try Self.object(in: objects, kind: .swift(.type(.struct)), endingWith: Self.importedStructName)

        let interfaceText = try await Self.interfaceText(of: typeEntry, in: engine)

        #expect(interfaceText.contains("AudioChannelLayout"))
        #expect(!interfaceText.contains(Self.ownExtensionMemberName))
        #expect(!typeEntry.children.contains { $0.displayName.hasSuffix("AudioChannelLayout.UnsafePointer") })
    }

    /// `AudioChannelFlags` is an option set; its conformances are the ones the
    /// Clang importer gives every imported option set.
    @Test("conformances the Clang importer synthesized stay in the C type's entry")
    func synthesizedConformancesStayInTheTypeEntry() async throws {
        let engine = try await Self.makeEngine(engineID: "test-c-imported-synthesized-conformances")
        let objects = try await Self.allObjects(in: engine)
        let typeEntry = try Self.object(in: objects, kind: .swift(.type(.struct)), endingWith: "__C.AudioChannelFlags")

        #expect(try await Self.interfaceText(of: typeEntry, in: engine).contains("RawRepresentable"))
        #expect(!objects.contains { $0.kind == .swift(.conformance(.struct)) && $0.displayName.hasSuffix("AudioChannelFlags") })
    }

    /// The overlay makes `AudioObjectPropertyAddress` `Hashable` itself; the
    /// Clang importer gives a plain C struct no such conformance.
    @Test("the image's own conformance of a C type is listed as a conformance entry, not in the type's entry")
    func ownConformanceOfACImportedTypeIsListedAsAConformanceEntry() async throws {
        let engine = try await Self.makeEngine(engineID: "test-c-imported-own-conformance-entry")
        let objects = try await Self.allObjects(in: engine)
        let typeEntry = try Self.object(in: objects, kind: .swift(.type(.struct)), endingWith: "__C.AudioObjectPropertyAddress")
        let conformanceEntry = try Self.object(in: objects, kind: .swift(.conformance(.struct)), endingWith: "AudioObjectPropertyAddress")

        #expect(!conformanceEntry.properties.contains(.isCImported))
        #expect(try await Self.interfaceText(of: conformanceEntry, in: engine).contains("Hashable"))
        #expect(!(try await Self.interfaceText(of: typeEntry, in: engine).contains("Hashable")))
    }

    /// This test bundle's image, which extends an imported enum and a Core
    /// Foundation type (see `CImportedTypeConformanceFixture`).
    private static let testBundlePath: String = {
        var information = Dl_info()
        guard dladdr(#dsohandle, &information) != 0, let fileName = information.dli_fname else { return "" }
        return String(cString: fileName)
    }()

    @Test("the image's own extension and conformance of an imported enum are listed as an enum's")
    func entriesOfAnImportedEnumHaveTheEnumsKind() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "test-c-imported-enum-entry-kinds")
        try await engine.connect()
        let objects = try await engine.objects(in: Self.testBundlePath).flatMap(\.withAllDescendants)
        let typeEntry = try Self.object(in: objects, kind: .swift(.type(.enum)), endingWith: "NSComparisonResult")

        #expect(typeEntry.properties.contains(.isCImported))
        #expect(objects.contains { $0.kind == .swift(.extension(.enum)) && $0.displayName.hasSuffix("NSComparisonResult") })
        #expect(objects.contains { $0.kind == .swift(.conformance(.enum)) && $0.displayName.hasSuffix("NSComparisonResult") })
        #expect(!objects.contains { $0.kind == .swift(.extension(.struct)) && $0.displayName.hasSuffix("NSComparisonResult") })
    }

    @Test("a Core Foundation type carries the flag, and the image's own conformance of it is listed as a class's")
    func coreFoundationTypeAndItsConformanceEntry() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "test-c-imported-core-foundation-type")
        try await engine.connect()
        let objects = try await engine.objects(in: Self.testBundlePath).flatMap(\.withAllDescendants)
        let typeEntry = try Self.object(in: objects, kind: .swift(.type(.class)), endingWith: "CFStringRef")

        #expect(typeEntry.properties.contains(.isCImported))
        let conformanceEntries = objects.filter {
            guard case .swift(.conformance) = $0.kind else { return false }
            return $0.displayName.hasSuffix("CFStringRef")
        }
        #expect(conformanceEntries.map(\.kind) == [.swift(.conformance(.class))], "Conformance entries: \(conformanceEntries.map { "\($0.kind) \($0.displayName)" })")
    }

    @Test("the members of the image's own extension of a C type have addresses")
    func memberAddressesOfAnOwnExtensionAreReported() async throws {
        let engine = try await Self.makeEngine(engineID: "test-c-imported-own-extension-member-addresses")
        let objects = try await Self.allObjects(in: engine)
        let extensionEntry = try Self.object(in: objects, kind: .swift(.extension(.struct)), endingWith: "AudioChannelLayout")

        let memberAddresses = try await engine.memberAddresses(for: extensionEntry, memberName: nil)

        #expect(memberAddresses.contains { $0.name.contains(Self.ownExtensionMemberName) }, "Members: \(memberAddresses.map(\.name))")
    }
}

extension RuntimeObject {
    /// The object and every object nested in it, depth first.
    fileprivate var withAllDescendants: [RuntimeObject] {
        [self] + children.flatMap(\.withAllDescendants)
    }
}
