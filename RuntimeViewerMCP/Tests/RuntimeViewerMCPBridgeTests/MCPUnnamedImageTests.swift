import Dependencies
import Foundation
import RuntimeViewerCore
import Testing
@testable import RuntimeViewerMCPBridge

/// What a tool reads when its call names no image. The window's sidebar is
/// nearly always in some image, and the tools used to read that one alone
/// while they said they had searched every loaded image, so a client was told
/// a type exists nowhere when it was in the image beside it. The codebase
/// audit's CA.50.
///
/// The window's sidebar is in `libswiftCoreAudio` here, and `NSObject` is in
/// `libobjc`, which the window's engine has indexed too.
@Suite("MCP calls naming no image", .serialized)
struct MCPUnnamedImageTests {
    private static let selectedImagePath = "/usr/lib/swift/libswiftCoreAudio.dylib"

    private static let otherImagePath = "/usr/lib/libobjc.A.dylib"

    private static func makeServer(engineID: String, indexing otherImagePaths: [String] = [otherImagePath]) async throws -> MCPBridgeServer {
        let engine = RuntimeEngine(source: .local, engineID: "MCPUnnamedImageTests.\(engineID)")
        try await engine.connect()
        for imagePath in [selectedImagePath] + otherImagePaths {
            try await engine.loadImage(at: imagePath)
        }
        let provider = MockMCPBridgeDocumentProvider()
        provider.contexts = [
            MCPBridgeDocumentContext(
                identifier: "window",
                displayName: "window",
                isKeyWindow: true,
                selectedRuntimeObject: nil,
                selectedImageNode: RuntimeImageNode("libswiftCoreAudio.dylib", explicitPath: selectedImagePath),
                runtimeEngine: engine
            ),
        ]
        return MCPBridgeServer(documentProvider: provider)
    }

    @Test("searchTypes finds a type of an indexed image other than the one the sidebar is in")
    func searchTypesReadsEveryIndexedImage() async throws {
        let server = try await Self.makeServer(engineID: "searchTypes")

        let response = try await server.searchTypes(windowIdentifier: "window", query: "NSObject")

        #expect(response.types.contains { $0.name == "NSObject" && $0.imagePath == Self.otherImagePath })
    }

    @Test("typeInterface finds a type of an indexed image other than the one the sidebar is in")
    func typeInterfaceReadsEveryIndexedImage() async throws {
        let server = try await Self.makeServer(engineID: "typeInterface")

        // `typeInterface` reads the Generation Options from `\.settings`, which the `.preview`
        // context keeps in memory.
        let response = try await withDependencies {
            $0.context = .preview
        } operation: {
            try await server.typeInterface(windowIdentifier: "window", typeName: "NSObject")
        }

        #expect(response.imagePath == Self.otherImagePath)
        #expect(response.interfaceText?.contains("NSObject") == true)
    }

    /// `libswiftAccelerate` extends `Float` and comes before `libswiftCore`, which declares it.
    private static let extendingImagePath = "/usr/lib/swift/libswiftAccelerate.dylib"

    private static let declaringImagePath = "/usr/lib/swift/libswiftCore.dylib"

    @Test("an image that only extends a type never stands for the type while an indexed image holds it")
    func imageHoldingTheTypeComesBeforeOneExtendingIt() async throws {
        let server = try await Self.makeServer(engineID: "extended", indexing: [Self.extendingImagePath, Self.declaringImagePath])

        let response = try await withDependencies {
            $0.context = .preview
        } operation: {
            try await server.typeInterface(windowIdentifier: "window", typeName: "Swift.Float")
        }

        #expect(response.imagePath == Self.declaringImagePath)
        #expect(response.interfaceText?.contains("struct Float") == true)
    }

    @Test("an image that only extends a type answers for it while no indexed image holds the type")
    func imageExtendingTheTypeAnswersWhenNoneHoldsIt() async throws {
        let server = try await Self.makeServer(engineID: "extendedOnly", indexing: [Self.extendingImagePath])

        let response = try await withDependencies {
            $0.context = .preview
        } operation: {
            try await server.typeInterface(windowIdentifier: "window", typeName: "Swift.Float")
        }

        #expect(response.imagePath == Self.extendingImagePath)
    }

    @Test("memberAddresses finds a type of an indexed image other than the one the sidebar is in")
    func memberAddressesReadsEveryIndexedImage() async throws {
        let server = try await Self.makeServer(engineID: "memberAddresses")

        let response = try await server.memberAddresses(windowIdentifier: "window", typeName: "NSObject", memberName: "description")

        #expect(!response.members.isEmpty)
    }

    @Test("listTypes stays with the image the sidebar is in: every type of every indexed image is no answer a client can read")
    func listTypesReadsTheSelectedImage() async throws {
        let server = try await Self.makeServer(engineID: "listTypes")

        let response = try await server.listTypes(windowIdentifier: "window")

        #expect(!response.types.isEmpty)
        #expect(response.types.allSatisfy { $0.imagePath == Self.selectedImagePath })
    }
}
