import FoundationToolbox
import ObjCIndexing
import TypeRelationships

/// The type relationships of an engine's indexed images: one graph, which both
/// section factories keep up to date and both relationship resolvers read.
///
/// An engine has one store (`RuntimeImageIndex`), because a relationship can
/// cross from an Objective-C table to a Swift one and back. Each factory files
/// the table of an image when it registers the image's section and takes it out
/// when it drops the section, and touches the tables of its own language only.
///
/// A query takes `currentGraph` once and walks that copy to the end. The graph
/// is a value, so no lock is held during the walk, and an image registered or
/// dropped meanwhile changes nothing about the answer. This is why the store is
/// not an actor: filing a table must not wait for a walk, and neither side has
/// anything to suspend for.
///
/// `@unchecked Sendable`: the graph is `@Mutex`-guarded.
final class RuntimeRelationshipGraphStore: @unchecked Sendable {
    @Mutex
    private var graph = RelationshipGraph()

    /// The graph as it is now, to ask as many questions of as belong to one
    /// query.
    var currentGraph: RelationshipGraph {
        graph
    }

    /// Files the table under its image, in place of an earlier one.
    func insert(_ table: ObjCRelationshipTable) {
        graph.insert(table)
    }

    /// Files the table under its image, in place of an earlier one.
    func insert(_ table: SwiftRelationshipTable) {
        graph.insert(table)
    }

    func removeObjCTable(forImagePath imagePath: String) {
        graph.removeObjCTable(forImagePath: imagePath)
    }

    func removeSwiftTable(forImagePath imagePath: String) {
        graph.removeSwiftTable(forImagePath: imagePath)
    }
}
