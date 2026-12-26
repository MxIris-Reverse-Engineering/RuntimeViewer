import Foundation
import Dependencies
import Testing
@testable import RuntimeViewerMCPBridge

/// The MCP server listens on the loopback address, which every web page the
/// user has open can send requests to. A browser names the page in the
/// `Origin` header, and a native client sends none, so the server refuses any
/// request that carries one: a page must not read the user's windows or call
/// a tool. The codebase audit's CA.47.
@Suite("MCP requests from web pages", .serialized)
@MainActor
struct MCPServiceOriginTests {
    private static let initializeRequestBody = Data(#"""
    {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"MCPServiceOriginTests","version":"1.0"}}}
    """#.utf8)

    /// The status the server at `port` answers a request with, sent the way
    /// a page at `origin` would send it, or as a native client when `nil`.
    private static func status(ofRequest method: String, path: String, body: Data? = nil, origin: String?, port: UInt16) async throws -> Int {
        let configuration = URLSessionConfiguration.ephemeral
        // Straight to the loopback address, whatever proxy the system uses.
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(port)\(path)")))
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let origin {
            request.setValue(origin, forHTTPHeaderField: "Origin")
        }
        // The answer's head is enough, and an event stream never ends.
        let (_, response) = try await session.bytes(for: request)
        return try #require(response as? HTTPURLResponse).statusCode
    }

    /// Runs `body` with the port of a server that is up.
    private static func withRunningServer(_ body: (UInt16) async throws -> Void) async throws {
        try await withDependencies {
            $0.context = .preview
        } operation: {
            let portFilePath = FileManager.default.temporaryDirectory
                .appendingPathComponent("mcp-origin-tests-\(UUID().uuidString)")
                .path
            defer { try? FileManager.default.removeItem(atPath: portFilePath) }
            let service = MCPService(portFilePath: portFilePath)
            await service.startTransport(on: 0, for: MockMCPBridgeDocumentProvider())
            guard case .running(let port) = service.serverState else {
                Issue.record("the server never came up: \(service.serverState)")
                return
            }
            defer { service.stop() }
            try await body(port)
        }
    }

    @Test("a web page is refused: its preflight, its requests and its event stream", arguments: ["https://example.com", "http://localhost:8080", "null"])
    func webPagesAreRefused(origin: String) async throws {
        try await Self.withRunningServer { port in
            let preflightStatus = try await Self.status(ofRequest: "OPTIONS", path: "/mcp", origin: origin, port: port)
            let requestStatus = try await Self.status(ofRequest: "POST", path: "/mcp", body: Self.initializeRequestBody, origin: origin, port: port)
            let eventStreamStatus = try await Self.status(ofRequest: "GET", path: "/sse", origin: origin, port: port)

            #expect(preflightStatus == 403)
            #expect(requestStatus == 403)
            #expect(eventStreamStatus == 403)
        }
    }

    @Test("a native client, which names no origin, is served")
    func nativeClientsAreServed() async throws {
        try await Self.withRunningServer { port in
            let requestStatus = try await Self.status(ofRequest: "POST", path: "/mcp", body: Self.initializeRequestBody, origin: nil, port: port)

            #expect(requestStatus == 200)
        }
    }
}
