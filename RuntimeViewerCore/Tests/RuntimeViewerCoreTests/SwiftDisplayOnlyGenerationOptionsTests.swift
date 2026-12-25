import Foundation
import Testing
@testable import RuntimeViewerCore

// MARK: - Fixtures

/// An existential, a member the bundle exports and one it does not.
public struct DisplayOnlyOptionsFixture {
    public var existential: any CustomStringConvertible

    public var number: Int

    public init(existential: any CustomStringConvertible, number: Int) {
        self.existential = existential
        self.number = number
    }

    public func exportedMember() {}

    private func unexportedMember() {}

    /// Keeps the private member from being stripped.
    public func callingUnexportedMember() { unexportedMember() }
}

public protocol DisplayOnlyOptionsProtocolFixture {
    associatedtype Item: Sequence
}

// MARK: - Tests

/// The Swift options that decide how the display spells or annotates an interface and leave the Find
/// corpus alone (proposal `generation-options-completion`): each prints what it promises, leaves the
/// text as it was while off, and is out of the text a search reads.
@Suite("Display-only Swift generation options", .serialized)
struct SwiftDisplayOnlyGenerationOptionsTests {
    private struct FixtureMissing: Error {}

    /// This test bundle's image, where the fixtures are declared.
    private static let testBundlePath: String = {
        var information = Dl_info()
        guard dladdr(#dsohandle, &information) != 0, let fileName = information.dli_fname else { return "" }
        return String(cString: fileName)
    }()

    private static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Foundation"

    /// One engine for the suite, with this bundle indexed.
    private static let sharedEngine = Task<RuntimeEngine, any Error> {
        let engine = RuntimeEngine(source: .local, engineID: "SwiftDisplayOnlyGenerationOptionsTests")
        try await engine.connect()
        _ = try await engine.objects(in: testBundlePath)
        return engine
    }

    private static func object(named name: String, in imagePath: String) async throws -> RuntimeObject {
        let engine = try await sharedEngine.value
        let object = try await engine.objects(in: imagePath).first { object in
            object.kind.isSwift && (object.displayName == name || object.displayName.hasSuffix(".\(name)"))
        }
        guard let object else { throw FixtureMissing() }
        return object
    }

    private static func interface(
        of name: String,
        in imagePath: String = testBundlePath,
        marksCommentStructure: Bool = false,
        _ change: (inout SwiftGenerationOptions) -> Void = { _ in }
    ) async throws -> RuntimeObjectInterface {
        var options = RuntimeObjectInterface.GenerationOptions()
        change(&options.swiftInterfaceOptions)
        options.marksCommentStructure = marksCommentStructure
        let engine = try await sharedEngine.value
        return try #require(try await engine.interface(for: try await object(named: name, in: imagePath), options: options))
    }

    @Test("module selectors qualify names with two colons, and only while the option is on")
    func moduleSelectors() async throws {
        let plain = try await Self.interface(of: "DisplayOnlyOptionsFixture").interfaceString.string
        #expect(plain.contains("var number: Swift.Int"))
        #expect(!plain.contains("Swift::"))

        let selected = try await Self.interface(of: "DisplayOnlyOptionsFixture") { $0.usesModuleSelectors = true }.interfaceString.string
        #expect(selected.contains("var number: Swift::Int"))
        #expect(!selected.contains("Swift.Int"))
    }

    @Test("existential types carry any by default, and lose it with the option off")
    func existentialAny() async throws {
        let spelled = try await Self.interface(of: "DisplayOnlyOptionsFixture").interfaceString.string
        #expect(spelled.contains("var existential: any Swift.CustomStringConvertible"))

        let bare = try await Self.interface(of: "DisplayOnlyOptionsFixture") { $0.usesExistentialAny = false }.interfaceString.string
        #expect(bare.contains("var existential: Swift.CustomStringConvertible"))
    }

    @Test("a requirement about an associated type prints in the protocol's where clause, or on the associated type")
    func protocolRequirementPlacement() async throws {
        let inWhereClause = try await Self.interface(of: "DisplayOnlyOptionsProtocolFixture").interfaceString.string
        #expect(inWhereClause.contains("where Self.Item: Swift.Sequence"))
        #expect(!inWhereClause.contains("associatedtype Item: Swift.Sequence"))

        let onAssociatedType = try await Self.interface(of: "DisplayOnlyOptionsProtocolFixture") { $0.protocolRequirementPlacement = .associatedTypes }.interfaceString.string
        #expect(onAssociatedType.contains("associatedtype Item: Swift.Sequence"))
        #expect(!onAssociatedType.contains("where Self.Item: Swift.Sequence"))
    }

    @Test("export status comments the member the image does not export, as a comment a viewer can tell")
    func exportStatus() async throws {
        let plain = try await Self.interface(of: "DisplayOnlyOptionsFixture").interfaceString.string
        #expect(!plain.contains("not exported"))

        let interface = try await Self.interface(of: "DisplayOnlyOptionsFixture", marksCommentStructure: true) { $0.printExportStatus = true }
        let lines = interface.interfaceString.string.components(separatedBy: "\n")
        let unexportedIndex = try #require(lines.firstIndex { $0.contains("func unexportedMember()") })
        let exportedIndex = try #require(lines.firstIndex { $0.contains("func exportedMember()") })
        #expect(lines[unexportedIndex - 1].contains("not exported"))
        #expect(!lines[exportedIndex - 1].contains("not exported"))
        #expect(interface.commentStructure?.comments.contains { $0.kind == .exportStatus } == true)
    }

    /// Foundation's `__JSONEncoder` is declared `fileprivate` in `JSONEncoder.swift`
    /// (`RuntimeSwiftPrivateDeclarationsTests`).
    @Test("a private declaration names the source file it was recovered from, until the option is turned off again")
    func privateDeclarationSourceFiles() async throws {
        let engine = try await Self.sharedEngine.value
        try await engine.loadImage(at: Self.foundationPath)

        let plain = try await Self.interface(of: "__JSONEncoder", in: Self.foundationPath).interfaceString.string
        #expect(!plain.contains("JSONEncoder.swift"))

        let interface = try await Self.interface(of: "__JSONEncoder", in: Self.foundationPath, marksCommentStructure: true) { $0.printPrivateDeclarationSourceFiles = true }
        #expect(interface.interfaceString.string.contains("JSONEncoder.swift"))
        #expect(interface.commentStructure?.comments.contains { $0.kind == .privateDeclarationSource } == true)

        let plainAgain = try await Self.interface(of: "__JSONEncoder", in: Self.foundationPath).interfaceString.string
        #expect(plainAgain == plain)
    }

    /// A test process keeps the type index off (`RuntimeTypeNames`), as an injected payload and a
    /// device do: the option then changes nothing.
    @Test("resolving moved type modules without a type index leaves the text as it is")
    func movedTypeModulesWithoutTypeIndex() async throws {
        let plain = try await Self.interface(of: "DisplayOnlyOptionsFixture").interfaceString.string
        let resolved = try await Self.interface(of: "DisplayOnlyOptionsFixture") { $0.resolvesMovedTypeModules = true }.interfaceString.string
        #expect(resolved == plain)
    }

    /// Read off a system image, which is built with the SDK of the system it ships in. SwiftPM writes
    /// this bundle's deployment target where its SDK version belongs.
    @Test("the SDK an image was built with is read from its build version")
    func builtSDKVersion() async throws {
        try await Self.sharedEngine.value.loadImage(at: Self.foundationPath)
        let image = try #require(DyldUtilities.machOImage(forPath: Self.foundationPath))
        let version = try #require(RuntimeTypeNames.builtSDKVersion(of: image))
        #expect(version.majorVersion == ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }

    // MARK: - The Find corpus

    /// The corpus is printed with `.mcp`'s Swift options, once for every combination of options
    /// (`RuntimeSwiftSection.corpusPrinter`). An option of these on there would put its text in front
    /// of every search, whatever the display shows.
    @Test("the corpus is printed with none of them")
    func corpusKeepsTheDefaults() async throws {
        let mcp = RuntimeObjectInterface.GenerationOptions.mcp.swiftInterfaceOptions
        let defaults = SwiftGenerationOptions()
        #expect(mcp.printExportStatus == defaults.printExportStatus)
        #expect(mcp.printPrivateDeclarationSourceFiles == defaults.printPrivateDeclarationSourceFiles)
        #expect(mcp.resolvesMovedTypeModules == defaults.resolvesMovedTypeModules)
        #expect(mcp.usesModuleSelectors == defaults.usesModuleSelectors)
        #expect(mcp.usesExistentialAny == defaults.usesExistentialAny)
        #expect(mcp.protocolRequirementPlacement == defaults.protocolRequirementPlacement)
    }
}
