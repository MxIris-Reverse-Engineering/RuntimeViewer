import Foundation
import Testing
import TypeRelationships
@testable import RuntimeViewerCore

/// The relationship graph follows the sections: an image's tables are in it
/// while the image has sections, each factory minds its own language's, and a
/// query answers from the graph as it was when the query began.
///
/// The walks themselves are tested in MachOSwiftSection
/// (`TypeRelationshipsTests`).
@Suite("Relationship graph store", .serialized)
struct RuntimeRelationshipGraphStoreTests {
    private enum Anchors {
        static let libobjcPath = "/usr/lib/libobjc.A.dylib"
        static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"
        static let appKitPath = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
    }

    private static let rootClass = RelatedType(kind: .objcClass, name: "NSObject", qualifiedName: "NSObject", imagePath: Anchors.libobjcPath)

    /// The two factories of an engine over one store, with no engine.
    private struct Factories {
        let relationshipGraphStore = RuntimeRelationshipGraphStore()

        let objcSectionFactory: RuntimeObjCSectionFactory<RuntimeLoadedImageReading>

        let swiftSectionFactory: RuntimeSwiftSectionFactory<RuntimeLoadedImageReading>

        init() {
            objcSectionFactory = RuntimeObjCSectionFactory(catalog: RuntimeProcessImageCatalog(), relationshipGraphStore: relationshipGraphStore)
            swiftSectionFactory = RuntimeSwiftSectionFactory(catalog: RuntimeProcessImageCatalog(), placeholderImage: .current(), relationshipGraphStore: relationshipGraphStore)
        }

        /// A Swift class of the image with a Swift class deriving from it, for
        /// its subclasses to be asked about. Looked up rather than named: which
        /// classes Foundation declares in Swift changes with the system.
        func swiftSuperclass(in imagePath: String) async throws -> RelatedType {
            let graph = relationshipGraphStore.currentGraph
            let section = try #require(await swiftSectionFactory.existingSection(for: imagePath))
            let swiftClasses = try await section.allObjects().filter { $0.kind == .swift(.type(.class)) }.compactMap(RelatedType.init)
            return try #require(swiftClasses.first { !graph.directSubclasses(of: $0).isEmpty }, "\(imagePath) declares no Swift class with a direct subclass")
        }
    }

    @Test("an image indexed while a query runs changes nothing about its answer")
    func queriesKeepTheGraphTheyBeganWith() async throws {
        let factories = Factories()
        _ = try await factories.objcSectionFactory.section(for: Anchors.libobjcPath)
        // What a query holds from its start to its end.
        let graph = factories.relationshipGraphStore.currentGraph
        let subclasses = graph.directSubclasses(of: Self.rootClass)
        let descendants = try graph.descendants(of: Self.rootClass)

        _ = try await factories.objcSectionFactory.section(for: Anchors.foundationPath)

        #expect(graph.imagePaths == [Anchors.libobjcPath])
        #expect(graph.directSubclasses(of: Self.rootClass) == subclasses)
        #expect(try graph.descendants(of: Self.rootClass) == descendants)
        // The image is there for the next one.
        let nextSubclasses = factories.relationshipGraphStore.currentGraph.directSubclasses(of: Self.rootClass)
        #expect(nextSubclasses.count > subclasses.count)
        #expect(nextSubclasses.contains { $0.name == "NSFormatter" })
    }

    @Test("dropping an image's sections takes its types out of the graph and frees its index")
    func droppedImageLeavesTheGraph() async throws {
        let factories = Factories()
        for imagePath in [Anchors.libobjcPath, Anchors.foundationPath] {
            _ = try await factories.objcSectionFactory.section(for: imagePath)
            _ = try await factories.swiftSectionFactory.section(for: imagePath)
        }
        weak var objcIndexer = await factories.objcSectionFactory.existingSection(for: Anchors.foundationPath)?.objcIndexer
        weak var swiftIndexer = await factories.swiftSectionFactory.existingSection(for: Anchors.foundationPath)?.indexer
        #expect(objcIndexer != nil)
        #expect(swiftIndexer != nil)
        #expect(factories.relationshipGraphStore.currentGraph.directSubclasses(of: Self.rootClass).contains { $0.imagePath == Anchors.foundationPath })

        await factories.objcSectionFactory.removeSection(for: Anchors.foundationPath)
        await factories.swiftSectionFactory.removeSection(for: Anchors.foundationPath)

        let graph = factories.relationshipGraphStore.currentGraph
        #expect(graph.imagePaths == [Anchors.libobjcPath])
        #expect(!graph.directSubclasses(of: Self.rootClass).contains { $0.imagePath == Anchors.foundationPath })
        #expect(graph.types(named: "NSFormatter").isEmpty)
        // A table is a value, so what can be watched is its other holder: with
        // the indexers gone and the image out of the graph, nothing has it.
        #expect(objcIndexer == nil)
        #expect(swiftIndexer == nil)
    }

    @Test("each factory files and removes its own language's table of one image")
    func factoriesMindTheirOwnTables() async throws {
        let factories = Factories()
        let store = factories.relationshipGraphStore
        _ = try await factories.objcSectionFactory.section(for: Anchors.foundationPath)
        let objcOnlySubclasses = store.currentGraph.directSubclasses(of: Self.rootClass)
        #expect(!objcOnlySubclasses.isEmpty)

        _ = try await factories.swiftSectionFactory.section(for: Anchors.foundationPath)
        let swiftSuperclass = try await factories.swiftSuperclass(in: Anchors.foundationPath)
        #expect(store.currentGraph.imagePaths == [Anchors.foundationPath])
        // With both tables, a Swift class is listed as well, by its Swift side.
        let subclasses = store.currentGraph.directSubclasses(of: Self.rootClass)
        #expect(subclasses.contains { $0.kind == .swiftClass })
        #expect(!objcOnlySubclasses.contains { $0.kind == .swiftClass })

        await factories.swiftSectionFactory.removeSection(for: Anchors.foundationPath)
        #expect(store.currentGraph.directSubclasses(of: swiftSuperclass).isEmpty)
        #expect(store.currentGraph.directSubclasses(of: Self.rootClass) == objcOnlySubclasses)

        // Indexed again, the image has the table it had.
        _ = try await factories.swiftSectionFactory.section(for: Anchors.foundationPath)
        #expect(!store.currentGraph.directSubclasses(of: swiftSuperclass).isEmpty)
        #expect(store.currentGraph.directSubclasses(of: Self.rootClass) == subclasses)

        await factories.objcSectionFactory.removeAllSections()
        // The Swift table names an Objective-C superclass by itself.
        let swiftOnlySubclasses = store.currentGraph.directSubclasses(of: Self.rootClass)
        #expect(!swiftOnlySubclasses.isEmpty)
        #expect(swiftOnlySubclasses.allSatisfy { $0.kind == .swiftClass })
        #expect(!store.currentGraph.directSubclasses(of: swiftSuperclass).isEmpty)

        await factories.swiftSectionFactory.removeAllSections()
        #expect(store.currentGraph.imagePaths.isEmpty)
    }

    /// The engine drops an image's sections one factory after the other, and
    /// answers about the image go with them.
    @Test("an engine no longer answers with an image whose index it removed")
    func engineForgetsAnImageWhoseIndexItRemoved() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "relationship-graph-store.removal")
        try await engine.connect()
        try await engine.loadImage(at: Anchors.libobjcPath)
        try await engine.loadImage(at: Anchors.foundationPath)
        let foundationPath = engine.canonicalImagePath(Anchors.foundationPath)
        let rootClass = try #require(try await engine.objects(in: Anchors.libobjcPath).first { $0.name == "NSObject" && $0.kind == .objc(.type(.class)) })
        let subclasses = try await engine.relationships(for: rootClass).subclasses
        #expect(subclasses.contains { $0.imagePath == foundationPath })

        await engine.removeIndex(ofImageAt: Anchors.foundationPath)

        #expect(try await !engine.relationships(for: rootClass).subclasses.contains { $0.imagePath == foundationPath })
        let objcSectionFactory = try #require(await engine.objcSectionFactory as? RuntimeObjCSectionFactory<RuntimeLoadedImageReading>)
        let store = await objcSectionFactory.relationshipGraphStore
        #expect(!store.currentGraph.imagePaths.contains(foundationPath))

        try await engine.loadImage(at: Anchors.foundationPath)
        #expect(try await engine.relationships(for: rootClass).subclasses == subclasses)
    }

    /// An engine that borrows shared cache images asks the serving process about
    /// types of images only their owner indexed.
    @Test("a type of an image never indexed here is answered by name")
    func externalRootsAreAnsweredByName() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "relationship-graph-store.external-roots")
        try await engine.connect()
        try await engine.loadImage(at: Anchors.appKitPath)
        func externalType(_ name: String, _ kind: RuntimeObjectKind.ObjectiveC.Kind) -> RuntimeObject {
            RuntimeObject(name: name, displayName: name, kind: .objc(.type(kind)), imagePath: "/elsewhere/Owner", children: [])
        }
        let formatter = externalType("NSFormatter", .class)
        let keyedUnarchiver = externalType("NSKeyedUnarchiver", .class)
        let copying = externalType("NSCopying", .protocol)
        let nothingDerivesFromIt = externalType("NoSuchClass", .class)

        func trees(_ relationship: RuntimeTypeRelationship, of externalRoots: [RuntimeObject]) async throws -> [RuntimeRelationshipTree] {
            try await engine.typeRelationships(RuntimeTypeRelationshipsQuery(
                text: "NoTypeHasThisName",
                matchMode: .matchingWord,
                relationship: relationship,
                isCaseSensitive: true,
                externalRoots: externalRoots
            ))
        }

        let descendantTrees = try await trees(.descendants, of: [nothingDerivesFromIt, keyedUnarchiver, formatter])
        #expect(descendantTrees.first { $0.root == keyedUnarchiver }?.nodes.contains { $0.name == "NSPersistentUIKeyedUnarchiver" } == true)
        #expect(!descendantTrees.contains { $0.root == nothingDerivesFromIt })

        let conformerTrees = try await trees(.conformers, of: [copying])
        #expect(conformerTrees.first?.root == copying)
        #expect(conformerTrees.first?.nodes.contains { $0.name == "NSImage" } == true)

        // The superclasses are the owner's to answer, and the protocols this
        // image's categories add are not.
        let string = externalType("NSString", .class)
        let ancestorTrees = try await trees(.ancestors, of: [string, nothingDerivesFromIt])
        #expect(ancestorTrees.map(\.root) == [string])
        #expect(ancestorTrees.first?.nodes.contains { $0.name == "NSPasteboardWriting" } == true)
        #expect(ancestorTrees.first?.nodes.contains { $0.typeKind == .class } == false)

        // The same category read from the protocol: a conformer to look up by
        // name for whoever asked about external roots, and nobody else's.
        let pasteboardWriting = externalType("NSPasteboardWriting", .protocol)
        let stringNode = try await trees(.conformers, of: [pasteboardWriting]).first?.nodes.first { $0.name == "NSString" }
        #expect(stringNode?.typeKind == .class)
        #expect(stringNode?.isResolved == false)
        let conformerTree = try await engine.typeRelationships(RuntimeTypeRelationshipsQuery(text: "NSPasteboardWriting", relationship: .conformers)).first { $0.root.name == "NSPasteboardWriting" }
        #expect(conformerTree?.nodes.isEmpty == false)
        #expect(conformerTree?.nodes.allSatisfy(\.isResolved) == true)
    }
}
