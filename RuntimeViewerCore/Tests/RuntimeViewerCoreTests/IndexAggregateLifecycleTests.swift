import Testing
import Foundation
import TypeRelationships
@testable import RuntimeViewerCore

/// What an engine keeps across images outlives every section: it lives as long
/// as the owning `RuntimeEngine`. So whatever a section adds to it when it is
/// registered has to go when the section is removed, or it pins that image's
/// index for the engine's lifetime and `removeSection(for:)` frees nothing
/// however carefully it drops its own entry.
///
/// These tests pin that for the relationship graph, asked the way the
/// relationship resolvers ask it, one factory at a time.
/// `RuntimeRelationshipGraphStoreTests` has the two factories on one graph.
@Suite("Index aggregate lifecycle")
struct IndexAggregateLifecycleTests {
    private enum Anchors {
        static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Foundation"

        static let rootClass = RelatedType(kind: .objcClass, name: "NSObject", qualifiedName: "NSObject", imagePath: nil)
    }

    @Test("ObjC: removing a section detaches it from the aggregate")
    func objcRemoveSectionDetachesFromAggregate() async throws {
        let factory = RuntimeObjCSectionFactory()
        _ = try await factory.section(for: Anchors.foundationPath)

        // Foundation contributes plenty of direct NSObject subclasses, and the
        // graph can only be answering from the table just filed.
        let beforeRemoval = await factory.relationshipGraphStore.currentGraph.directSubclasses(of: Anchors.rootClass)
        #expect(!beforeRemoval.isEmpty, "The graph answered nothing while the section was registered.")

        await factory.removeSection(for: Anchors.foundationPath)

        let afterRemoval = await factory.relationshipGraphStore.currentGraph.directSubclasses(of: Anchors.rootClass)
        #expect(afterRemoval.isEmpty, "The graph still answers for a section that was removed — its table was not taken out.")
    }

    @Test("ObjC: removing all sections detaches every one of them")
    func objcRemoveAllSectionsDetachesEverything() async throws {
        let factory = RuntimeObjCSectionFactory()
        _ = try await factory.section(for: Anchors.foundationPath)
        #expect(await !factory.relationshipGraphStore.currentGraph.directSubclasses(of: Anchors.rootClass).isEmpty)

        await factory.removeAllSections()

        #expect(await factory.relationshipGraphStore.currentGraph.directSubclasses(of: Anchors.rootClass).isEmpty)
    }

    @Test("Swift: removing a section detaches it from the aggregate")
    func swiftRemoveSectionDetachesFromAggregate() async throws {
        let factory = RuntimeSwiftSectionFactory()
        let (_, section) = try await factory.section(for: Anchors.foundationPath)

        // Pick a superclass the image actually names, rather than assuming one:
        // which Swift classes the Foundation overlay declares is not something
        // this test should hard-code.
        let graph = await factory.relationshipGraphStore.currentGraph
        let swiftClasses = try await section.allObjects().filter { $0.kind == .swift(.type(.class)) }.compactMap(RelatedType.init)
        let superclass = try #require(swiftClasses.first { !graph.directSubclasses(of: $0).isEmpty }, "No Swift class with a direct subclass found in the Foundation overlay.")

        #expect(await !factory.relationshipGraphStore.currentGraph.directSubclasses(of: superclass).isEmpty)

        await factory.removeSection(for: Anchors.foundationPath)

        #expect(
            await factory.relationshipGraphStore.currentGraph.directSubclasses(of: superclass).isEmpty,
            "The graph still answers for a section that was removed — its table was not taken out."
        )
    }
}
