#if os(macOS) && arch(arm64)

import Foundation
import RuntimeViewerCommunication
import Testing
@testable import RuntimeViewerCore

// What an attached process's own image can say about the shared cache's types:
// protocols its extensions add to them, at more than one level of a superclass
// chain, and classes deriving from them with and without a class object.

protocol SharedCacheAdoptionFixtureProtocol {}

@objc(SharedCacheAdoptionObjCFixtureProtocol) protocol SharedCacheAdoptionObjCFixtureProtocol {}

/// The nearest superclass of the fixture classes, which the owner declares.
extension ByteCountFormatter: SharedCacheAdoptionFixtureProtocol {}

/// A superclass further up, which the image declaring neither never names.
extension Formatter: SharedCacheAdoptionObjCFixtureProtocol {}

extension AffineTransform: SharedCacheAdoptionFixtureProtocol {}

final class SharedCacheAdoptionFixtureFormatter: ByteCountFormatter, @unchecked Sendable {}

/// Has no class object, so its image names its nearest superclass and nothing
/// above it.
final class SharedCacheAdoptionGenericFixtureFormatter<Element>: ByteCountFormatter, @unchecked Sendable {}

/// Protocols a borrowing engine's own images add to the shared cache's types,
/// and the superclasses above them.
///
/// The yardstick is an engine that borrows from no one and has indexed the same
/// images: the borrower and its owner must answer together what it answers
/// alone.
@Suite("Shared cache: what the borrower's images say about the owner's types", .serialized)
struct SharedCacheAdoptedProtocolTests {
    private static let libobjcPath = "/usr/lib/libobjc.A.dylib"

    private static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"

    /// This test bundle's image.
    private static let testBundlePath: String = {
        var information = Dl_info()
        guard dladdr(#dsohandle, &information) != 0, let fileName = information.dli_fname else { return "" }
        return String(cString: fileName)
    }()

    private struct Engines: Sendable {
        let borrower: RuntimeEngine
        let owners: RuntimeSharedCacheOwners
        /// Has indexed what the borrower and its owner have between them.
        let standalone: RuntimeEngine
    }

    private struct SetupError: Error {}

    /// One set for the whole suite: indexing the images takes seconds.
    private static let engines = Task<Engines, any Error> {
        guard let partition = RuntimeSharedCachePartition.current() else { throw SetupError() }
        let owner = RuntimeEngine(source: .local, engineID: "shared-cache-adoption.owner")
        let borrower = RuntimeEngine(source: .local, engineID: "shared-cache-adoption.borrower")
        let standalone = RuntimeEngine(source: .local, engineID: "shared-cache-adoption.standalone")
        for engine in [owner, borrower, standalone] {
            try await engine.connect()
        }
        let owners = RuntimeSharedCacheOwners(partition: partition, macOS: owner, macCatalyst: nil)
        await borrower.setSharedCacheOwners(owners)
        for engine in [borrower, standalone] {
            for imagePath in [libobjcPath, foundationPath, testBundlePath] {
                _ = try await engine.objects(in: imagePath)
            }
        }
        return Engines(borrower: borrower, owners: owners, standalone: standalone)
    }

    private static func fixture(_ name: String, of engine: RuntimeEngine) async throws -> RuntimeObject {
        try #require(try await engine.objects(in: testBundlePath).first { object in
            object.kind.isSwift && object.displayName.hasSuffix(".\(name)")
        }, "\(name) is not listed")
    }

    private static func tree(
        _ relationship: RuntimeTypeRelationship,
        of name: String,
        limitedTo imagePaths: Set<String>? = nil,
        on engine: RuntimeEngine
    ) async throws -> RuntimeRelationshipTree? {
        try await engine.typeRelationships(.init(
            text: name,
            matchMode: .matchingWord,
            relationship: relationship,
            isCaseSensitive: true,
            imagePaths: imagePaths
        ))
        .first { RuntimeInterfaceTextMatcher.ownTypeName(of: $0.root.displayName) == name }
    }

    /// The names and kinds of a tree, indented by level.
    private static func lines(for nodes: [RuntimeRelationshipNode]?, depth: Int = 0) -> [String] {
        (nodes ?? []).flatMap { node in
            let resolution = node.isResolved ? "" : " (unresolved)"
            let line = String(repeating: "  ", count: depth) + "\(node.typeKind?.rawValue ?? "type") \(node.name)\(resolution)"
            return [line] + lines(for: node.children, depth: depth + 1)
        }
    }

    private static func node(named name: String, in nodes: [RuntimeRelationshipNode]) -> RuntimeRelationshipNode? {
        for node in nodes {
            if node.name == name { return node }
            if let descendant = self.node(named: name, in: node.children) { return descendant }
        }
        return nil
    }

    private static func leaves(of nodes: [RuntimeRelationshipNode]) -> [RuntimeRelationshipNode] {
        nodes.flatMap { $0.children.isEmpty ? [$0] : leaves(of: $0.children) }
    }

    private static func isNamed(_ node: RuntimeRelationshipNode, _ name: String) -> Bool {
        RuntimeInterfaceTextMatcher.ownTypeName(of: node.name).hasSuffix(name)
    }

    // MARK: - Ancestors

    @Test("Ancestor Types of the borrower's class has the protocols its image adds to shared cache superclasses, at every level")
    func ancestorsHaveTheProtocolsTheBorrowerAdds() async throws {
        let engines = try await Self.engines.value

        let tree = try #require(try await Self.tree(.ancestors, of: "SharedCacheAdoptionFixtureFormatter", on: engines.borrower))
        let standaloneTree = try await Self.tree(.ancestors, of: "SharedCacheAdoptionFixtureFormatter", on: engines.standalone)

        let nearestSuperclass = try #require(Self.node(named: "NSByteCountFormatter", in: tree.nodes))
        #expect(nearestSuperclass.object?.imagePath == Self.foundationPath)
        #expect(nearestSuperclass.children.contains { Self.isNamed($0, "SharedCacheAdoptionFixtureProtocol") && $0.object?.imagePath == Self.testBundlePath })
        #expect(nearestSuperclass.children.last?.name == "NSFormatter")
        let superclassAbove = try #require(Self.node(named: "NSFormatter", in: tree.nodes))
        #expect(superclassAbove.children.contains { Self.isNamed($0, "SharedCacheAdoptionObjCFixtureProtocol") })
        #expect(superclassAbove.children.last?.name == "NSObject")
        #expect(Self.lines(for: tree.nodes) == Self.lines(for: standaloneTree?.nodes))
    }

    @Test("Limited to the borrower's image, the branch leading to a protocol the image adds stays")
    func limitedAncestorsKeepTheProtocolsTheBorrowerAdds() async throws {
        let engines = try await Self.engines.value

        let tree = try #require(try await Self.tree(.ancestors, of: "SharedCacheAdoptionFixtureFormatter", limitedTo: [Self.testBundlePath], on: engines.borrower))

        let nearestSuperclass = try #require(tree.nodes.first { $0.name == "NSByteCountFormatter" })
        #expect(nearestSuperclass.children.contains { Self.isNamed($0, "SharedCacheAdoptionFixtureProtocol") })
        let superclassAbove = try #require(nearestSuperclass.children.first { $0.name == "NSFormatter" })
        #expect(superclassAbove.children.contains { Self.isNamed($0, "SharedCacheAdoptionObjCFixtureProtocol") })
        // Every branch ends in the image the query names.
        #expect(Self.leaves(of: tree.nodes).allSatisfy { $0.object?.imagePath == Self.testBundlePath })
    }

    @Test("Ancestor Types of an owner's own type has the protocols the borrower's image adds to it", arguments: ["NSByteCountFormatter", "NSFormatter", "AffineTransform"])
    func ancestorsOfAnOwnersTypeHaveTheProtocolsTheBorrowerAdds(name: String) async throws {
        let engines = try await Self.engines.value

        let tree = try #require(try await Self.tree(.ancestors, of: name, on: engines.borrower))
        let standaloneTree = try await Self.tree(.ancestors, of: name, on: engines.standalone)

        #expect(tree.root.imagePath == Self.foundationPath)
        #expect(tree.nodes.allObjects.contains { $0.imagePath == Self.testBundlePath })
        #expect(Self.lines(for: tree.nodes) == Self.lines(for: standaloneTree?.nodes))
    }

    // MARK: - Conformers

    @Test("Conforming Types of the borrower's protocol has the shared cache types its image adds it to")
    func conformersHaveTheOwnersTypes() async throws {
        let engines = try await Self.engines.value

        let tree = try #require(try await Self.tree(.conformers, of: "SharedCacheAdoptionFixtureProtocol", on: engines.borrower))
        let standaloneTree = try await Self.tree(.conformers, of: "SharedCacheAdoptionFixtureProtocol", on: engines.standalone)

        #expect(tree.nodes.contains { $0.object?.name == "NSByteCountFormatter" && $0.object?.imagePath == Self.foundationPath })
        #expect(Set(Self.lines(for: tree.nodes)) == Set(Self.lines(for: standaloneTree?.nodes)))
        #expect(tree.nodes.count == standaloneTree?.nodes.count)
    }

    @Test("The Inspector's conforming types of the borrower's protocol has the shared cache types its image adds it to")
    func relationshipsHaveTheOwnersTypes() async throws {
        let engines = try await Self.engines.value
        let fixtureProtocol = try await Self.fixture("SharedCacheAdoptionFixtureProtocol", of: engines.borrower)

        let conformingTypes = try await engines.borrower.relationships(for: fixtureProtocol).conformingTypes
        let standaloneConformingTypes = try await engines.standalone.relationships(for: fixtureProtocol).conformingTypes

        #expect(conformingTypes.contains { $0.name == "NSByteCountFormatter" && $0.imagePath == Self.foundationPath })
        #expect(Set(conformingTypes) == Set(standaloneConformingTypes))
        #expect(conformingTypes.count == standaloneConformingTypes.count)
    }

    // MARK: - Hierarchy

    @Test("hierarchy(for:) goes on above a shared cache superclass, as superclassChain(for:) does", arguments: ["SharedCacheAdoptionFixtureFormatter", "SharedCacheAdoptionGenericFixtureFormatter"])
    func hierarchyGoesOnAsTheSuperclassChain(name: String) async throws {
        let engines = try await Self.engines.value
        let fixtureClass = try #require(try await engines.borrower.objects(in: Self.testBundlePath).first { object in
            object.kind == .swift(.type(.class)) && object.name.contains("\(name)C")
        })

        let hierarchy = try await engines.borrower.hierarchy(for: fixtureClass)
        let chain = try await engines.borrower.superclassChain(for: fixtureClass)

        #expect(Array(hierarchy.dropFirst()) == ["NSByteCountFormatter", "NSFormatter", "NSObject"])
        #expect(Array(hierarchy.dropFirst()) == chain.map(\.name))
        #expect(try await hierarchy == engines.standalone.hierarchy(for: fixtureClass))
    }

    @Test("hierarchy(for:) stays empty for a type that is not a class")
    func hierarchyOfAProtocolIsEmpty() async throws {
        let engines = try await Self.engines.value
        let fixtureProtocol = try await Self.fixture("SharedCacheAdoptionFixtureProtocol", of: engines.borrower)

        #expect(try await engines.borrower.hierarchy(for: fixtureProtocol).isEmpty)
    }

    /// The Inspector falls back to these names when such a peer has no
    /// superclass chain to give.
    @Test("A borrowing engine served by a peer that predates the superclass chain still has the peer's own names")
    func hierarchyOfAnOlderPeerIsItsOwnNames() async throws {
        let engines = try await Self.engines.value
        let pair = try await RemoteEnginePair.make(.socket, label: "shared-cache-adoption.older-peer", serving: engines.standalone) { connection in
            let commandName = RuntimeEngine.SuperclassChainCommand.commandName
            connection.setMessageHandler(name: commandName) { (_: RuntimeEngine.SuperclassChainCommand) async throws -> [RuntimeRelationshipNode] in
                throw RuntimeNetworkRequestError.unknownCommand(named: commandName)
            }
        }
        await pair.client.setSharedCacheOwners(engines.owners)
        let fixtureClass = try await Self.fixture("SharedCacheAdoptionFixtureFormatter", of: engines.standalone)

        await #expect(throws: RuntimeNetworkRequestError.self) {
            _ = try await pair.client.superclassChain(for: fixtureClass)
        }
        #expect(try await pair.client.hierarchy(for: fixtureClass) == engines.standalone.hierarchy(for: fixtureClass))

        await pair.client.setSharedCacheOwners(nil)
        await pair.stop()
    }
}

#endif
