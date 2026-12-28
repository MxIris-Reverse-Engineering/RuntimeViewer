import Testing
import Foundation
import Dependencies
import RuntimeViewerCore
@testable import RuntimeViewerMCPBridge

/// An image lists a C-imported type and its own extensions and conformances of it as entries of
/// one name (proposal `c-imported-type-filter`). `typeInterface` and `memberAddresses` answer for
/// all of them, as they did while the image's extensions were folded into the type's entry.
/// `libswiftCoreAudio` lists the C struct `AudioChannelLayout` and its own extension of it, which
/// adds `sizeInBytes(maximumDescriptions:)`.
@Suite("MCP entries of one name", .serialized)
struct MCPSameNamedEntriesTests {
    private static let coreAudioPath = "/usr/lib/swift/libswiftCoreAudio.dylib"

    private static func makeServer(engineID: String) async throws -> MCPBridgeServer {
        let engine = RuntimeEngine(source: .local, engineID: engineID)
        try await engine.connect()
        try await engine.loadImage(at: coreAudioPath)
        let provider = MockMCPBridgeDocumentProvider()
        provider.contexts = [
            MCPBridgeDocumentContext(
                identifier: "window",
                displayName: "window",
                isKeyWindow: true,
                selectedRuntimeObject: nil,
                selectedImageNode: nil,
                runtimeEngine: engine
            ),
        ]
        return MCPBridgeServer(documentProvider: provider)
    }

    @Test("typeInterface of a C-imported type prints the image's own extension of it after the type")
    func typeInterfaceIncludesTheImagesOwnExtension() async throws {
        let server = try await Self.makeServer(engineID: "MCPSameNamedEntriesTests.typeInterface")

        // `typeInterface` reads the Generation Options from `\.settings`, which the `.preview`
        // context keeps in memory.
        let response = try await withDependencies {
            $0.context = .preview
        } operation: {
            try await server.typeInterface(windowIdentifier: "window", typeName: "__C.AudioChannelLayout", imagePath: Self.coreAudioPath)
        }

        let interfaceText = try #require(response.interfaceText)
        #expect(interfaceText.contains("struct AudioChannelLayout"), "\(interfaceText)")
        #expect(interfaceText.contains("sizeInBytes"), "\(interfaceText)")
        #expect(response.displayName == "__C.AudioChannelLayout")
    }

    @Test("memberAddresses of a C-imported type include the image's own extension's members")
    func memberAddressesIncludeTheImagesOwnExtension() async throws {
        let server = try await Self.makeServer(engineID: "MCPSameNamedEntriesTests.memberAddresses")

        let response = try await server.memberAddresses(windowIdentifier: "window", typeName: "__C.AudioChannelLayout", imagePath: Self.coreAudioPath, memberName: "sizeInBytes")

        #expect(!response.members.isEmpty)
    }
}
