import Foundation
@_spi(Support) import SwiftPrinting
import Testing
@testable import RuntimeViewerCore

/// The spelling of C-imported type names on the engine (proposal `c-imported-type-name-spelling` in
/// MachOSwiftSection): the Swift Generation Option that picks the Swift or the C name, and the names
/// the engine sends a viewer that offers the other one.
///
/// AttributeGraph is where the report came from: its `AGWeakAttribute` is imported to Swift as
/// `AnyWeakAttribute`, and its declaration printed the Swift name while its extensions printed the
/// C one.
@Suite("C-imported type name spelling on the engine", .serialized)
struct CImportedTypeNameSpellingEngineTests {
    private static let attributeGraphPath = "/System/Library/PrivateFrameworks/AttributeGraph.framework/Versions/A/AttributeGraph"

    private static func flattened(_ runtimeObjects: [RuntimeObject]) -> [RuntimeObject] {
        runtimeObjects.flatMap { [$0] + flattened($0.children) }
    }

    /// One engine for the suite, with every object AttributeGraph lists.
    private static let shared = Task<(engine: RuntimeEngine, objects: [RuntimeObject]), any Error> {
        let engine = RuntimeEngine(source: .local, engineID: "CImportedTypeNameSpellingEngineTests")
        try await engine.connect()
        try await engine.loadImage(at: attributeGraphPath)
        return (engine, flattened(try await engine.objects(in: attributeGraphPath)))
    }

    private static let weakAttributeNames: Set<String> = ["AGWeakAttribute", "__C.AGWeakAttribute", "AnyWeakAttribute"]

    /// The interface of AttributeGraph's entry of `kind` for the type one of `names` names. Each
    /// test asks for the entry it reads, so a missing entry fails only the tests that read it.
    private static func interface(
        ofEntry kind: RuntimeObjectKind,
        namedOneOf names: Set<String>,
        _ options: RuntimeObjectInterface.GenerationOptions
    ) async throws -> RuntimeObjectInterface {
        let (engine, objects) = try await shared.value
        let entry = try #require(objects.first { $0.kind == kind && names.contains($0.displayName) }, "AttributeGraph lists no \(kind) entry named \(names.sorted())")
        return try #require(try await engine.interface(for: entry, options: options))
    }

    private static func options(spelling: SwiftGenerationOptions.CImportedTypeNameSpelling, marksCImportedTypeNames: Bool = false, marksCommentStructure: Bool = false) -> RuntimeObjectInterface.GenerationOptions {
        var options = RuntimeObjectInterface.GenerationOptions()
        options.swiftInterfaceOptions.cImportedTypeNameSpelling = spelling
        options.marksCImportedTypeNames = marksCImportedTypeNames
        options.marksCommentStructure = marksCommentStructure
        return options
    }

    /// `AGWeakAttribute`'s own entry: the imported struct.
    private static func interface(_ options: RuntimeObjectInterface.GenerationOptions) async throws -> RuntimeObjectInterface {
        try await interface(ofEntry: .swift(.type(.struct)), namedOneOf: weakAttributeNames, options)
    }

    /// The entry of the conformances AttributeGraph's Swift part gives `AGWeakAttribute`, which are
    /// listed apart from the imported type (proposal `c-imported-type-filter`).
    private static func conformancesInterface(_ options: RuntimeObjectInterface.GenerationOptions) async throws -> RuntimeObjectInterface {
        try await interface(ofEntry: .swift(.conformance(.struct)), namedOneOf: weakAttributeNames, options)
    }

    private static func text(of name: RuntimeInterfaceCImportedTypeName, in interface: RuntimeObjectInterface) -> String {
        let bytes = Array(interface.interfaceString.string.utf8)
        return String(decoding: bytes[name.nameUTF8Range], as: UTF8.self)
    }

    // MARK: - Options

    @Test("Options from before the spelling decode with Swift names and no marking")
    func spellingDefaultsToSwiftNameInOlderPayload() throws {
        let savedOptions = Data(#"{"swiftInterfaceOptions":{"synthesizeOpaqueType":true}}"#.utf8)
        let decodedOptions = try JSONDecoder().decode(RuntimeObjectInterface.GenerationOptions.self, from: savedOptions)
        #expect(decodedOptions.swiftInterfaceOptions.cImportedTypeNameSpelling == .swiftName)
        #expect(!decodedOptions.marksCImportedTypeNames)
        #expect(RuntimeObjectInterface.GenerationOptions().swiftInterfaceOptions.cImportedTypeNameSpelling == .swiftName)
    }

    @Test("The spelling's raw values are what the settings store")
    func spellingRawValuesAreStable() {
        #expect(SwiftGenerationOptions.CImportedTypeNameSpelling.swiftName.rawValue == "swiftName")
        #expect(SwiftGenerationOptions.CImportedTypeNameSpelling.cName.rawValue == "cName")
        #expect(SwiftGenerationOptions.CImportedTypeNameSpelling.swiftName.toggled == .cName)
        #expect(SwiftGenerationOptions.CImportedTypeNameSpelling.cName.toggled == .swiftName)
    }

    /// The Find corpus is printed with the switches the options map to; it keeps Swift names.
    @Test("The switches the corpus reads leave the spelling alone")
    func corpusPrintsSwiftNamesWhateverTheSpelling() {
        var swiftOptions = SwiftGenerationOptions()
        swiftOptions.cImportedTypeNameSpelling = .cName
        var configuration = SwiftDeclarationPrintConfiguration()
        configuration.applySwitches(of: swiftOptions)
        #expect(configuration.cImportedTypeNameSpelling == .swiftName)
    }

    // MARK: - Interfaces

    @Test("Spelling Swift names prints the declaration, its members and its extensions under one name")
    func swiftSpellingIsUniform() async throws {
        let interface = try await Self.interface(Self.options(spelling: .swiftName))
        let text = interface.interfaceString.string
        #expect(text.contains("struct AnyWeakAttribute"), "\(text)")
        #expect(text.contains("AnyWeakAttribute.__Unnamed_struct__details"), "\(text)")
        #expect(!text.contains("AGWeakAttribute"), "\(text)")
        #expect(interface.cImportedTypeNames == nil)
        let conformancesText = try await Self.conformancesInterface(Self.options(spelling: .swiftName)).interfaceString.string
        #expect(conformancesText.contains("extension AnyWeakAttribute: "), "\(conformancesText)")
        #expect(!conformancesText.contains("AGWeakAttribute"), "\(conformancesText)")
    }

    @Test("Spelling C names prints the names the binary mangles")
    func cSpellingIsUniform() async throws {
        let text = try await Self.interface(Self.options(spelling: .cName)).interfaceString.string
        #expect(text.contains("struct AGWeakAttribute"), "\(text)")
        #expect(text.contains("__C.AGWeakAttribute.__Unnamed_struct__details"), "\(text)")
        #expect(!text.contains("AnyWeakAttribute"), "\(text)")
        let conformancesText = try await Self.conformancesInterface(Self.options(spelling: .cName)).interfaceString.string
        #expect(conformancesText.contains("extension __C.AGWeakAttribute: "), "\(conformancesText)")
        #expect(!conformancesText.contains("AnyWeakAttribute"), "\(conformancesText)")
    }

    private static let attributeNames: Set<String> = ["AGAttribute", "__C.AGAttribute", "AnyAttribute"]

    /// A C type's entry prints the conformances the Clang importer synthesized after its
    /// declaration, so one interface carries both names' places: `AGAttribute`, imported as
    /// `AnyAttribute`, is `RawRepresentable` and `Equatable` that way.
    @Test("Spelling Swift names prints a C type's declaration and its synthesized conformances in one interface under one name")
    func swiftSpellingIsUniformWithinOneInterface() async throws {
        let text = try await Self.interface(ofEntry: .swift(.type(.struct)), namedOneOf: Self.attributeNames, Self.options(spelling: .swiftName)).interfaceString.string
        #expect(text.contains("struct AnyAttribute"), "\(text)")
        #expect(text.contains("extension AnyAttribute: "), "\(text)")
        #expect(!text.contains("AGAttribute"), "\(text)")
    }

    @Test("Spelling C names prints a C type's declaration and its synthesized conformances in one interface under one name")
    func cSpellingIsUniformWithinOneInterface() async throws {
        let text = try await Self.interface(ofEntry: .swift(.type(.struct)), namedOneOf: Self.attributeNames, Self.options(spelling: .cName)).interfaceString.string
        #expect(text.contains("struct AGAttribute"), "\(text)")
        #expect(text.contains("extension __C.AGAttribute: "), "\(text)")
        #expect(!text.contains("AnyAttribute"), "\(text)")
    }

    @Test("A marked interface carries both names of the declared type, at the name it prints")
    func interfaceCarriesCImportedTypeNamesWhenMarked() async throws {
        let unmarked = try await Self.interface(Self.options(spelling: .swiftName))
        let marked = try await Self.interface(Self.options(spelling: .swiftName, marksCImportedTypeNames: true))
        #expect(marked.interfaceString.string == unmarked.interfaceString.string)
        let names = try #require(marked.cImportedTypeNames)
        let weakAttribute = try #require(names.first { $0.cName == "AGWeakAttribute" })
        #expect(weakAttribute.swiftName == "AnyWeakAttribute")
        #expect(Self.text(of: weakAttribute, in: marked) == "AnyWeakAttribute")

        let markedCSpelling = try await Self.interface(Self.options(spelling: .cName, marksCImportedTypeNames: true))
        let weakAttributeInCSpelling = try #require(markedCSpelling.cImportedTypeNames?.first { $0.cName == "AGWeakAttribute" })
        #expect(weakAttributeInCSpelling.swiftName == "AnyWeakAttribute")
        #expect(Self.text(of: weakAttributeInCSpelling, in: markedCSpelling) == "AGWeakAttribute")
    }

    @Test("The comment structure leaves the C-imported type names out")
    func commentStructureIgnoresCImportedTypeNameRegions() async throws {
        let interface = try await Self.interface(Self.options(spelling: .swiftName, marksCImportedTypeNames: true, marksCommentStructure: true))
        #expect(interface.cImportedTypeNames?.isEmpty == false)
        let comments = try #require(interface.commentStructure).comments
        #expect(!comments.contains { $0.kind.rawValue.hasPrefix("cImportedTypeName") })
    }
}
