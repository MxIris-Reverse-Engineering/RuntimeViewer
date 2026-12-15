import Foundation
import Testing
import RuntimeViewerCrossReferences
@testable import RuntimeViewerMCPBridge

/// The tools a server offers in the two builds: an official build registers
/// the six cross-reference tools, a build from the public sources lists none
/// of them and answers a call to one as an unknown tool (proposal
/// `cross-references-official-builds-only`). The server is set up as
/// `MCPService` sets it up, through `registerCrossReferenceToolsIfAvailable()`.
@Suite("MCP tool list by build")
struct MCPToolListTests {
    private static let crossReferenceToolNames = ["Callers", "Callees", "TypeReferences", "Symbolicate", "Functions", "Disassemble"]

    private static func registeredServer() async -> MCPBridgeServer {
        let server = MCPBridgeServer(documentProvider: MockMCPBridgeDocumentProvider())
        await server.registerCrossReferenceToolsIfAvailable()
        return server
    }

    private static func failureOfCalling(_ toolName: String, on server: MCPBridgeServer) async -> String? {
        do {
            _ = try await server.callTool(toolName, arguments: [:])
            return nil
        } catch {
            return String(describing: error)
        }
    }

    @Test("A build without the analysis lists none of the cross-reference tools, keeps the others, and calls them unknown", .enabled(if: !RuntimeCrossReferences.isAvailable))
    func mcpToolListOmitsCrossReferenceToolsWhenUnavailable() async {
        let server = await Self.registeredServer()
        let toolNames = Set(await server.mcpToolMetadata.map(\.name))
        #expect(toolNames.isDisjoint(with: Self.crossReferenceToolNames), "tools: \(toolNames.sorted())")
        #expect(toolNames.isSuperset(of: ["ListWindows", "TypeInterface", "MemberAddresses", "LoadImage"]), "tools: \(toolNames.sorted())")
        for toolName in Self.crossReferenceToolNames {
            let failure = await Self.failureOfCalling(toolName, on: server)
            #expect(failure?.contains("unknownTool") == true, "\(toolName): \(failure ?? "answered")")
        }
    }

    @Test("An official build lists each cross-reference tool once, under its PascalCase name, and dispatches a call to it", .enabled(if: RuntimeCrossReferences.isAvailable))
    func mcpToolListIncludesThemInOfficialBuilds() async {
        let unregistered = MCPBridgeServer(documentProvider: MockMCPBridgeDocumentProvider())
        let unregisteredNames = Set(await unregistered.mcpToolMetadata.map(\.name))
        #expect(unregisteredNames.isDisjoint(with: Self.crossReferenceToolNames), "the server's own tools: \(unregisteredNames.sorted())")

        let server = await Self.registeredServer()
        // Registering twice changes nothing: register(in:) is idempotent.
        await server.registerCrossReferenceToolsIfAvailable()
        let toolNames = await server.mcpToolMetadata.map(\.name)
        for toolName in Self.crossReferenceToolNames {
            #expect(toolNames.filter { $0 == toolName }.count == 1, "\(toolName) in \(toolNames)")
            // Without arguments the call fails on its missing parameters, not
            // as an unknown tool.
            let failure = await Self.failureOfCalling(toolName, on: server)
            #expect(failure?.contains("unknownTool") == false, "\(toolName): \(failure ?? "answered")")
        }
        #expect(Set(toolNames).count == toolNames.count)
    }

    /// `swift-section` no longer has the `functions` and `disassemble`
    /// commands the Functions and Disassemble tools once compared their text
    /// with: they moved into the private swift-disassembler with the analysis.
    /// The check reads the tool list as a client receives it — descriptions,
    /// parameters and output schemas — in both builds.
    @Test("No tool's description, parameter or output schema names swift-section")
    func mcpToolListNamesNoSwiftSectionCommand() async throws {
        let server = await Self.registeredServer()
        let tools = await server.mcpToolMetadata.convertedToTools()
        let encodedToolList = try #require(String(data: try JSONEncoder().encode(tools), encoding: .utf8))
        // The encoding has to hold the descriptions for the check to mean anything.
        #expect(encodedToolList.contains("obtained from listWindows"))
        if RuntimeCrossReferences.isAvailable {
            #expect(encodedToolList.contains("\"Disassemble\""))
        }
        for tool in tools {
            let encodedTool = try #require(String(data: try JSONEncoder().encode(tool), encoding: .utf8))
            #expect(!encodedTool.contains("swift-section"), "\(tool.name): \(encodedTool)")
        }
    }
}
