// The cross-reference tools' fixtures come from the swift-disassembler products,
// which only the SwiftDisassembler trait links.
#if SwiftDisassembler
import Foundation
import Testing
import RuntimeViewerCore
import RuntimeViewerCrossReferences
#if arch(arm64)
import CrossReferenceAnalysis
import AnnotatedDisassembly
#endif
@testable import RuntimeViewerMCPBridge

/// The Callers, Callees, TypeReferences, Symbolicate, Functions and
/// Disassemble tools: how long a call waits, what it answers then, and the
/// fields it shares with the command line.
@Suite("Cross-reference tools")
struct MCPCrossReferenceToolTests {
    private static let reference = RuntimeCrossReference(
        referencingFunction: RuntimeFunctionReference(imagePath: "/usr/lib/libobjc.A.dylib", address: 0x1_8000_0000, displayName: "objc_storeStrong", symbolName: "_objc_storeStrong", member: nil, foldedSymbolCount: 0),
        instructionAddress: 0x1_8000_0010,
        kind: .tailCall,
        target: .importedSymbol(name: "_objc_release"),
        precision: .exact,
        isRuntimeHelperCall: true
    )

    @Test("A call that runs out of time answers with what the scan reported so far, incomplete — after 30 seconds by default")
    func callersToolReturnsAPartialResultAfterThirtySeconds() async throws {
        #expect(MCPBridgeServer.defaultCrossReferenceTimeLimit == .seconds(30))

        let outcome = try await MCPBridgeServer.references(within: .milliseconds(200)) { reportProgress in
            await reportProgress(RuntimeCrossReferenceQueryProgress(scannedImageCount: 1, totalImageCount: 2, references: [Self.reference]))
            try await Task.sleep(for: .seconds(30))
            return RuntimeCrossReferenceQueryResult(references: [], isComplete: true)
        }
        #expect(outcome.didRunOutOfTime)
        #expect(!outcome.isComplete)
        #expect(outcome.references == [Self.reference])

        let finished = try await MCPBridgeServer.references(within: .seconds(30)) { _ in
            RuntimeCrossReferenceQueryResult(references: [Self.reference], isComplete: true)
        }
        #expect(!finished.didRunOutOfTime)
        #expect(finished.isComplete)
        #expect(finished.references == [Self.reference])
    }

    @Test("Symbolicate answers for a window, and an unknown window is an error")
    func symbolicateToolRequiresAWindowIdentifier() async throws {
        let server = MCPBridgeServer(documentProvider: MockMCPBridgeDocumentProvider())
        await #expect(throws: MCPBridgeDocumentProviderError.self) {
            _ = try await server.symbolicate(windowIdentifier: "no-such-window", addresses: ["0x10"])
        }
    }

    @Test("A reference and a symbolication carry the command line's fields")
    func toolRowsHaveTheCommandLineFields() throws {
        let row = RuntimeCrossReferenceRow(Self.reference)
        #expect(try Self.keys(of: MCPCrossReferenceInfo(row)) == Self.keys(of: row))

        let symbolication = RuntimeAddressSymbolicationRow(RuntimeAddressSymbolication(
            address: 0x1_8000_0010,
            imagePath: "/usr/lib/libobjc.A.dylib",
            segmentName: "__TEXT",
            sectionName: "__text",
            kind: .function,
            function: Self.reference.referencingFunction,
            offset: 0x10,
            summary: "objc_storeStrong+0x10"
        ))
        #expect(try Self.keys(of: MCPAddressSymbolicationInfo(symbolication)) == Self.keys(of: symbolication))
    }

    @Test("A function row, its context and the names in it carry the command line's fields")
    func functionRowsHaveTheCommandLineFields() throws {
        let row = RuntimeFunctionRow(
            imagePath: "/usr/lib/libobjc.A.dylib",
            address: "0x180001000",
            size: 64,
            name: nil,
            nameSource: nil,
            displayName: nil,
            context: RuntimeFunctionRow.Context(
                summary: "only called from _objc_storeStrong",
                callers: [RuntimeFunctionRow.Mention(address: "0x180000000", name: "_objc_storeStrong")],
                addressTakers: []
            )
        )
        let info = MCPFunctionInfo(row)
        #expect(try Self.keys(of: info) == Self.keys(of: row))
        let context = try #require(row.context)
        #expect(try Self.keys(of: try #require(info.context)) == Self.keys(of: context))
        #expect(try Self.keys(of: MCPFunctionMentionInfo(context.callers[0])) == Self.keys(of: context.callers[0]))

        let disassembly = RuntimeFunctionDisassembly(function: row, text: "0x180001000  libobjc.A  64 bytes  (no name; only called from _objc_storeStrong)\n")
        #expect(try Self.keys(of: MCPDisassembleResponse(disassembly)).isSuperset(of: Self.keys(of: disassembly)))
    }

    @Test("Functions and Disassemble answer for a window, name an image, and pick a function by address or by name, not both")
    func functionToolsCheckTheirArguments() async throws {
        let provider = MockMCPBridgeDocumentProvider()
        provider.contexts = [Self.context(engine: RuntimeEngine(source: .local, engineID: "MCPCrossReferenceToolTests.arguments"))]
        let server = MCPBridgeServer(documentProvider: provider)

        await #expect(throws: MCPBridgeDocumentProviderError.self) {
            _ = try await server.functions(windowIdentifier: "no-such-window", imagePath: Self.libobjcPath)
        }
        await #expect(throws: MCPBridgeDocumentProviderError.self) {
            _ = try await server.disassemble(windowIdentifier: "no-such-window", imagePath: Self.libobjcPath, address: "0x10")
        }
        await #expect(throws: MCPBridgeError.self) {
            _ = try await server.functions(windowIdentifier: Self.windowIdentifier)
        }
        await #expect(throws: MCPBridgeError.self) {
            _ = try await server.disassemble(windowIdentifier: Self.windowIdentifier, name: "_objc_storeStrong")
        }
        await #expect(throws: MCPBridgeError.self) {
            _ = try await server.disassemble(windowIdentifier: Self.windowIdentifier, imagePath: Self.libobjcPath)
        }
        await #expect(throws: MCPBridgeError.self) {
            _ = try await server.disassemble(windowIdentifier: Self.windowIdentifier, imagePath: Self.libobjcPath, address: "0x10", name: "_objc_storeStrong")
        }
        await #expect(throws: MCPBridgeError.self) {
            _ = try await server.disassemble(windowIdentifier: Self.windowIdentifier, imagePath: Self.libobjcPath, address: "storeStrong")
        }
        // As the command line's --limit: a positive number.
        for limit in [0, -1] {
            await #expect(throws: MCPBridgeError.self, "limit \(limit)") {
                _ = try await server.functions(windowIdentifier: Self.windowIdentifier, imagePath: Self.libobjcPath, limit: limit)
            }
        }
    }

    #if arch(arm64)
    @Test("Functions lists an image's functions as the engine does: filtered by name, or only the unnamed ones with their contexts, cut at the limit")
    func functionsToolListsAnImage() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "MCPCrossReferenceToolTests.functions")
        let provider = MockMCPBridgeDocumentProvider()
        provider.contexts = [Self.context(engine: engine)]
        let server = MCPBridgeServer(documentProvider: provider)

        let matching = try await server.functions(windowIdentifier: Self.windowIdentifier, imagePath: Self.libobjcPath, nameContains: "objc_store")
        let expectedMatching = try await engine.functions(inImageAt: Self.libobjcPath, options: RuntimeFunctionListOptions(displayNameSubstring: "objc_store"))
        #expect(matching.isComplete)
        #expect(matching.note == nil)
        #expect(matching.error == nil)
        #expect(matching.matchedCount == expectedMatching.matchedCount)
        #expect(matching.functions.map(\.address) == expectedMatching.functions.map(\.address))
        #expect(matching.functions.map(\.displayName) == expectedMatching.functions.map(\.displayName))
        let storeStrong = try #require(matching.functions.first { $0.name == "_objc_storeStrong" })
        #expect(storeStrong.nameSource == "symbol")
        #expect(storeStrong.imageName == "libobjc.A")
        #expect(storeStrong.context == nil)

        let unnamed = try await server.functions(windowIdentifier: Self.windowIdentifier, imagePath: Self.concurrencyPath, unnamedOnly: true, limit: 3)
        let expectedUnnamed = try await engine.functions(inImageAt: Self.concurrencyPath, options: RuntimeFunctionListOptions(listsOnlyUnnamedFunctions: true, resultLimit: 3))
        #expect(!unnamed.isComplete)
        #expect(unnamed.note != nil)
        #expect(unnamed.matchedCount == expectedUnnamed.matchedCount)
        #expect(unnamed.functions.count == 3)
        #expect(unnamed.functions.map(\.address) == expectedUnnamed.functions.map(\.address))
        #expect(unnamed.functions.map { $0.context?.summary } == expectedUnnamed.functions.map { $0.context?.summary })
        #expect(unnamed.functions.allSatisfy { $0.name == nil && $0.context != nil })
    }

    @Test("Functions without a limit lists the first 200, incomplete, with a note naming how many there are and how to get the rest")
    func functionsToolListsAtMostTheDefaultLimit() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "MCPCrossReferenceToolTests.functions-default-limit")
        let provider = MockMCPBridgeDocumentProvider()
        provider.contexts = [Self.context(engine: engine)]
        let server = MCPBridgeServer(documentProvider: provider)
        let everyFunction = try await engine.functions(inImageAt: Self.libobjcPath)
        try #require(everyFunction.matchedCount > 200)

        let response = try await server.functions(windowIdentifier: Self.windowIdentifier, imagePath: Self.libobjcPath)

        #expect(response.functions.count == 200)
        #expect(response.functions.map(\.address) == everyFunction.functions.prefix(200).map(\.address))
        #expect(!response.isComplete)
        #expect(response.matchedCount == everyFunction.matchedCount)
        let note = try #require(response.note)
        #expect(note.contains(String(everyFunction.matchedCount)))
        for parameter in ["limit", "nameContains", "unnamedOnly"] {
            #expect(note.contains(parameter), "the note does not mention \(parameter)")
        }
    }

    @Test("Disassemble returns MachOSwiftSection's annotated text for a function picked by name or by an address inside it, word for word")
    func disassembleToolReturnsAnnotatedText() async throws {
        let analyzer = try #require(CrossReferenceAnalyzer())
        let imageIndex = try #require(analyzer.imagePaths.firstIndex(of: Self.foundationPath))
        let function = try #require(analyzer.functions(inImageAt: imageIndex).first { $0.name == .symbol("-[NSOperation start]") })
        let expectedText = try analyzer.disassembly(of: function).annotatedText()

        let engine = RuntimeEngine(source: .local, engineID: "MCPCrossReferenceToolTests.disassemble")
        // A short name is looked up in the engine's image list, which a new
        // engine fills in the background.
        await engine.reloadData(isReloadImageNodes: false)
        let provider = MockMCPBridgeDocumentProvider()
        provider.contexts = [Self.context(engine: engine)]
        let server = MCPBridgeServer(documentProvider: provider)

        let byName = try await server.disassemble(windowIdentifier: Self.windowIdentifier, imageName: "Foundation", name: "-[NSOperation start]")
        #expect(byName.text == expectedText)
        #expect(byName.error == nil)
        #expect(byName.function.address == "0x" + String(function.location.address, radix: 16))
        #expect(byName.function.size == function.size)
        #expect(byName.function.name == "-[NSOperation start]")
        #expect(byName.function.nameSource == "symbol")
        #expect(byName.function.imagePath == Self.foundationPath)
        #expect(byName.function.context == nil)

        let byAddress = try await server.disassemble(windowIdentifier: Self.windowIdentifier, imagePath: Self.foundationPath, address: "0x" + String(function.location.address + 8, radix: 16))
        #expect(byAddress.text == expectedText)
        #expect(byAddress.function.address == byName.function.address)

        await #expect(throws: RuntimeCrossReferenceError.functionNameNotFound(name: "-[NSNothing nothing]", imagePath: Self.foundationPath)) {
            try await server.disassemble(windowIdentifier: Self.windowIdentifier, imagePath: Self.foundationPath, name: "-[NSNothing nothing]")
        }
    }

    @Test("Disassemble with compact true returns MachOSwiftSection's compact text word for word, and with compact false the aligned text")
    func disassembleToolReturnsCompactTextWhenAsked() async throws {
        let analyzer = try #require(CrossReferenceAnalyzer())
        let imageIndex = try #require(analyzer.imagePaths.firstIndex(of: Self.foundationPath))
        let function = try #require(analyzer.functions(inImageAt: imageIndex).first { $0.name == .symbol("-[NSOperation start]") })
        let functionDisassembly = try analyzer.disassembly(of: function)
        let expectedCompactText = functionDisassembly.annotatedText(style: .compact)
        let expectedAlignedText = functionDisassembly.annotatedText()
        // The two styles must differ for the comparison to say which one the
        // tool returned.
        try #require(expectedCompactText != expectedAlignedText)

        let provider = MockMCPBridgeDocumentProvider()
        provider.contexts = [Self.context(engine: RuntimeEngine(source: .local, engineID: "MCPCrossReferenceToolTests.disassembleCompact"))]
        let server = MCPBridgeServer(documentProvider: provider)

        let compact = try await server.disassemble(windowIdentifier: Self.windowIdentifier, imagePath: Self.foundationPath, name: "-[NSOperation start]", compact: true)
        #expect(compact.text == expectedCompactText)
        #expect(compact.error == nil)
        #expect(compact.function.address == "0x" + String(function.location.address, radix: 16))
        #expect(compact.function.name == "-[NSOperation start]")

        let aligned = try await server.disassemble(windowIdentifier: Self.windowIdentifier, imagePath: Self.foundationPath, name: "-[NSOperation start]", compact: false)
        #expect(aligned.text == expectedAlignedText)
    }
    #endif

    @Test("Disassemble advertises compact as an optional parameter, and its description tells a client to pass it for a shorter text")
    func disassembleToolAdvertisesCompact() async throws {
        let server = MCPBridgeServer(documentProvider: MockMCPBridgeDocumentProvider())
        await server.registerCrossReferenceToolsIfAvailable()
        let tool = try #require(await server.mcpToolMetadata.first { $0.name == "Disassemble" })
        let compact = try #require(tool.parameters.first { $0.name == "compact" })
        #expect(compact.isOptional)
        #expect(compact.description?.contains("the instruction's offset into the function (+0x1c)") == true)
        // swift-section no longer has a disassemble command to compare with.
        #expect(compact.description?.contains("swift-section") == false)
        #expect(tool.description?.contains("Pass compact true") == true)
        // An offset is no address `address` takes: the description must say
        // how to turn one into an address before it is passed back.
        #expect(tool.description?.contains("add it to the heading's start") == true)
    }

    private static let windowIdentifier = "window"
    private static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"
    private static let libobjcPath = "/usr/lib/libobjc.A.dylib"
    private static let concurrencyPath = "/usr/lib/swift/libswift_Concurrency.dylib"

    private static func context(engine: RuntimeEngine) -> MCPBridgeDocumentContext {
        MCPBridgeDocumentContext(identifier: windowIdentifier, displayName: nil, isKeyWindow: true, selectedRuntimeObject: nil, selectedImageNode: nil, runtimeEngine: engine)
    }

    private static func keys(of value: some Encodable) throws -> Set<String> {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any]
        return Set(object?.keys ?? [:].keys)
    }
}
#endif
