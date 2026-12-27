import Foundation
import TypeRelationships

/// The one-level relationships behind the Inspector's Relationships tab: a
/// class's direct subclasses, a protocol's direct conformers, across every
/// indexed image.
///
/// The relationships come from the engine's graph
/// (`RuntimeRelationshipGraphStore`), which MachOSwiftSection's
/// `TypeRelationships` walks. What is left here is naming the types found as
/// the `RuntimeObject`s the sidebar lists.
actor RuntimeRelationshipsResolver<Reading: RuntimeImageReading>: RuntimeRelationshipsResolving {
    private let relationshipGraphStore: RuntimeRelationshipGraphStore

    private let objcSectionFactory: RuntimeObjCSectionFactory<Reading>

    private let swiftSectionFactory: RuntimeSwiftSectionFactory<Reading>

    init(
        relationshipGraphStore: RuntimeRelationshipGraphStore,
        objcSectionFactory: RuntimeObjCSectionFactory<Reading>,
        swiftSectionFactory: RuntimeSwiftSectionFactory<Reading>
    ) {
        self.relationshipGraphStore = relationshipGraphStore
        self.objcSectionFactory = objcSectionFactory
        self.swiftSectionFactory = swiftSectionFactory
    }

    /// `object`'s direct subclasses when it is a class, its direct conformers
    /// when it is a protocol, each list by display name; empty for anything
    /// else. An image that is loaded but not indexed contributes nothing.
    ///
    /// The answer is the same for either face of a class or an `@objc` protocol:
    /// the graph looks a type up under the names of both.
    func relationships(for object: RuntimeObject) async -> RuntimeRelationships {
        guard let type = RelatedType(object) else { return .empty }
        let graph = relationshipGraphStore.currentGraph
        var objects = RuntimeRelatedTypeObjects(objcSectionFactory: objcSectionFactory, swiftSectionFactory: swiftSectionFactory)
        return await RuntimeRelationships(
            subclasses: objects.listedObjects(for: graph.directSubclasses(of: type)),
            conformingTypes: objects.listedObjects(for: graph.conformers(to: type))
        )
    }
}
