// The tools answer only in a build with the analysis, which the
// SwiftDisassembler trait brings.
#if SwiftDisassembler
import Foundation
import Testing
import RuntimeViewerCore
import RuntimeViewerCrossReferences
@testable import RuntimeViewerMCPBridge

/// The Callers, Callees, TypeReferences, Symbolicate and Functions tools:
/// how long a call waits, what it answers then, and the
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
    }

    @Test("Functions answers for a window, names an image and takes a positive limit")
    func functionsToolChecksItsArguments() async throws {
        let provider = MockMCPBridgeDocumentProvider()
        provider.contexts = [Self.context(engine: RuntimeEngine(source: .local, engineID: "MCPCrossReferenceToolTests.arguments"))]
        let server = MCPBridgeServer(documentProvider: provider)

        await #expect(throws: MCPBridgeDocumentProviderError.self) {
            _ = try await server.functions(windowIdentifier: "no-such-window", imagePath: Self.libobjcPath)
        }
        await #expect(throws: MCPBridgeError.self) {
            _ = try await server.functions(windowIdentifier: Self.windowIdentifier)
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
    #endif

    private static let windowIdentifier = "window"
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
