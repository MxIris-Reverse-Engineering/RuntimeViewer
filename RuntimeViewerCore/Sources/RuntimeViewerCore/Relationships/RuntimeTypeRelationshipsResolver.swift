import Demangling
import Foundation
import OrderedCollections
import TypeRelationships

/// The Find navigator's relationship views — Ancestor Types, Descendant
/// Types, Conforming Types — as trees over every indexed image, and the
/// Inspector's hierarchies: a class's superclasses as one flat chain
/// (`superclassChain(of:)`), a protocol's refined protocols as a tree
/// (`refinedProtocolTree(of:)`).
///
/// The walks are MachOSwiftSection's: `RelationshipGraph` says which types a
/// type leads to, across images and across the language boundary, which copy of
/// an Objective-C protocol and which face of a Swift class stands for it, where
/// a walk ends, and what is left of a tree cut down to some images. Its module
/// document lists the rules. This resolver does the two things only
/// RuntimeViewer can:
///
/// - it finds the types a query's text names, by the names the sidebar lists
///   them under;
/// - it turns the types of an answer into `RuntimeObject`s. A type no indexed
///   image declares is still a node, unresolved — a chain ending at `NSObject`
///   shows `NSObject` even when libobjc was never indexed.
///
/// Every query reads the graph once and answers from that copy, so an image
/// indexed or dropped meanwhile never shows in half of an answer.
actor RuntimeTypeRelationshipsResolver<Reading: RuntimeImageReading>: RuntimeTypeRelationshipsResolving {
    private let relationshipGraphStore: RuntimeRelationshipGraphStore

    private let objcSectionFactory: RuntimeObjCSectionFactory<Reading>

    private let swiftSectionFactory: RuntimeSwiftSectionFactory<Reading>

    private let regularExpressionTimeLimit: TimeInterval

    init(
        relationshipGraphStore: RuntimeRelationshipGraphStore,
        objcSectionFactory: RuntimeObjCSectionFactory<Reading>,
        swiftSectionFactory: RuntimeSwiftSectionFactory<Reading>,
        regularExpressionTimeLimit: TimeInterval = RuntimeInterfaceTextMatcher.RegularExpressionBudget.defaultTimeLimit
    ) {
        self.relationshipGraphStore = relationshipGraphStore
        self.objcSectionFactory = objcSectionFactory
        self.swiftSectionFactory = swiftSectionFactory
        self.regularExpressionTimeLimit = regularExpressionTimeLimit
    }

    // MARK: - Trees

    /// Throws when the query is a regular expression that does not compile,
    /// and `CancellationError` when the task asking is cancelled — a walk cut
    /// short is never handed out as if it were the whole tree.
    func trees(for query: RuntimeTypeRelationshipsQuery) async throws -> [RuntimeRelationshipTree] {
        let matchingObjects = try await objects(matching: query)
        // Read after the scan, so that it holds the images the scan went
        // through.
        let graph = relationshipGraphStore.currentGraph
        var relatedObjects = makeRelatedTypeObjects()

        // Only an engine that borrows images can say what such a conformer is.
        let listsUndeclaredConformers = query.externalRoots != nil

        var trees: [RuntimeRelationshipTree] = []
        for candidate in try await candidates(standingFor: matchingObjects, in: graph, limitedBy: query, relatedObjects: &relatedObjects) {
            let nodes = try await self.nodes(for: query.relationship, of: candidate.type, in: graph, limitedTo: query.imagePaths, listsUndeclaredConformers: listsUndeclaredConformers, relatedObjects: &relatedObjects)
            if query.imagePaths != nil, nodes.isEmpty { continue }
            trees.append(RuntimeRelationshipTree(root: candidate.object, nodes: nodes))
        }

        // What this engine's images say about types it has not indexed itself,
        // handed over by an engine that borrows them from their owner: the
        // descendants and conformers they hold of them, or the protocols they
        // add to them. The graph knows such a type by name alone, through the
        // relationships its images record. One they say nothing about gets no
        // tree.
        for externalRoot in query.externalRoots ?? [] {
            guard let type = RelatedType(externalRoot) else { continue }
            let nodes = try await self.nodes(for: query.relationship, of: type, in: graph, limitedTo: nil, listsUndeclaredConformers: listsUndeclaredConformers, relatedObjects: &relatedObjects)
            guard !nodes.isEmpty else { continue }
            trees.append(RuntimeRelationshipTree(root: externalRoot, nodes: nodes))
        }
        return trees
    }

    /// The first level below `type` and everything under it. Limited to some
    /// images, only their types and the nodes leading to them, a protocol
    /// counting as theirs when any of them carries a copy.
    ///
    /// A conformer no indexed image declares has no object and is left out,
    /// unless `listsUndeclaredConformers`: then it comes after the others,
    /// unresolved.
    private func nodes(
        for relationship: RuntimeTypeRelationship,
        of type: RelatedType,
        in graph: RelationshipGraph,
        limitedTo imagePaths: Set<String>?,
        listsUndeclaredConformers: Bool,
        relatedObjects: inout RuntimeRelatedTypeObjects<Reading>
    ) async throws -> [RuntimeRelationshipNode] {
        try Task.checkCancellation()
        func limited(_ nodes: [RelationshipNode]) -> [RelationshipNode] {
            imagePaths.map { graph.nodes(nodes, leadingInto: $0) } ?? nodes
        }
        switch relationship {
        case .ancestors:
            return try await runtimeNodes(for: limited(graph.ancestors(of: type)), relatedObjects: &relatedObjects)
        case .descendants:
            return try await Self.sortedByName(runtimeNodes(for: limited(graph.descendants(of: type)), relatedObjects: &relatedObjects))
        case .conformers:
            // One level, where cutting it down to some images is leaving the
            // others' types out.
            let conformers = graph.conformers(to: type).filter { conformer in
                guard let imagePaths else { return true }
                return conformer.imagePath.map(imagePaths.contains) ?? false
            }
            let undeclaredConformers = listsUndeclaredConformers ? conformers.filter { $0.imagePath == nil } : []
            return await relatedObjects.listedObjects(for: conformers).map { RuntimeRelationshipNode(object: $0) }
                + undeclaredConformers.map { Self.runtimeNode(for: $0, object: nil, children: []) }
        }
    }

    // MARK: - Hierarchies

    /// The protocols `object` refines, each with the protocols it refines in
    /// turn underneath: the Inspector's protocol hierarchy below the protocol
    /// itself. Empty for anything that is not a protocol.
    ///
    /// Throws `CancellationError` when the task asking is cancelled, rather
    /// than hand out the tree as far as it got.
    func refinedProtocolTree(of object: RuntimeObject) async throws -> [RuntimeRelationshipNode] {
        guard let type = RelatedType(object) else { return [] }
        var relatedObjects = makeRelatedTypeObjects()
        return try await runtimeNodes(for: relationshipGraphStore.currentGraph.refinedProtocols(of: type), relatedObjects: &relatedObjects)
    }

    /// `object`'s superclasses, nearest first, one node each and none with
    /// children: the Inspector's class hierarchy below the class itself. A
    /// superclass no indexed image declares is still a level, unresolved, and
    /// so are the ones above it. Empty for a root class and for anything that
    /// is not a class.
    ///
    /// Throws `CancellationError` when the task asking is cancelled, rather
    /// than hand out the chain as far as it got.
    func superclassChain(of object: RuntimeObject) async throws -> [RuntimeRelationshipNode] {
        guard let type = RelatedType(object) else { return [] }
        var relatedObjects = makeRelatedTypeObjects()
        var chain: [RuntimeRelationshipNode] = []
        for superclass in try relationshipGraphStore.currentGraph.superclassChain(of: type) {
            chain.append(Self.runtimeNode(for: superclass, object: await relatedObjects.object(for: superclass), children: []))
        }
        return chain
    }

    // MARK: - Candidates

    /// A type a query settled on: the object its tree is listed under, and the
    /// type the graph is asked about.
    private struct Candidate {
        let object: RuntimeObject

        let type: RelatedType
    }

    /// The objects a query's text matches, in the order they were found.
    private struct MatchingObjects {
        /// Named by the query itself.
        var exact: OrderedSet<RuntimeObject> = []

        var partial: OrderedSet<RuntimeObject> = []

        /// The object as the sidebar lists it, when it matched as well.
        func listedObject(for object: RuntimeObject) -> RuntimeObject {
            if let index = exact.firstIndex(of: object) { return exact[index] }
            if let index = partial.firstIndex(of: object) { return partial[index] }
            return object
        }
    }

    /// The types whose name matches the query under its match style. The match
    /// style runs over a type's own name, so `View` finds `SwiftUI.View` and
    /// the module or an enclosing type matches nothing by itself; a query with
    /// a dot in it runs over the qualified name (`RuntimeInterfaceTextMatcher
    /// .typeNameMatches(_:pattern:budget:)`).
    private func objects(matching query: RuntimeTypeRelationshipsQuery) async throws -> MatchingObjects {
        var matchingObjects = MatchingObjects()
        let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return matchingObjects }
        let pattern = try RuntimeInterfaceTextMatcher.Pattern(text: text, matchMode: query.matchMode, isCaseSensitive: query.isCaseSensitive)
        let options: String.CompareOptions = query.isCaseSensitive ? [] : [.caseInsensitive]

        // One budget for the whole candidate scan. A relationship search has
        // no partial result to keep, so a regular expression that spends it
        // fails the query, in words.
        var regularExpressionBudget = RuntimeInterfaceTextMatcher.RegularExpressionBudget(timeLimit: regularExpressionTimeLimit)
        func consider(_ object: RuntimeObject) throws {
            guard RelatedType(object) != nil,
                  try RuntimeInterfaceTextMatcher.typeNameMatches(object.displayName, pattern: pattern, budget: &regularExpressionBudget)
            else { return }
            let ownName = RuntimeInterfaceTextMatcher.ownTypeName(of: object.displayName)
            if object.displayName.compare(text, options: options) == .orderedSame || ownName.compare(text, options: options) == .orderedSame {
                matchingObjects.exact.append(object)
            } else {
                matchingObjects.partial.append(object)
            }
        }
        func considerTree(_ object: RuntimeObject) throws {
            try consider(object)
            for child in object.children {
                try considerTree(child)
            }
        }

        // Every image costs a hop to its section, and `try?` below would read
        // a cancellation from underneath as "no objects", so the task is
        // checked here, once per image.
        for imagePath in await objcSectionFactory.cachedImagePaths.sorted() {
            try Task.checkCancellation()
            guard let section = await objcSectionFactory.existingSection(for: imagePath),
                  let objects = try? await section.allObjects()
            else { continue }
            for object in objects {
                try considerTree(object)
            }
        }
        for imagePath in await swiftSectionFactory.cachedImagePaths.sorted() {
            try Task.checkCancellation()
            guard let section = await swiftSectionFactory.existingSection(for: imagePath),
                  let objects = try? await section.allObjects()
            else { continue }
            for object in objects {
                try considerTree(object)
            }
        }
        try Task.checkCancellation()
        return matchingObjects
    }

    /// The types a query builds trees for, those named by the query itself
    /// first, then by name, and at most its candidate limit of them. A query
    /// limited to some images puts their types first among the exact matches
    /// and among the rest, so the limit is spent on them before the types whose
    /// trees may have nothing left in those images.
    ///
    /// One candidate per type, whichever of its faces and copies matched: the
    /// graph says which one stands for it.
    private func candidates(
        standingFor matchingObjects: MatchingObjects,
        in graph: RelationshipGraph,
        limitedBy query: RuntimeTypeRelationshipsQuery,
        relatedObjects: inout RuntimeRelatedTypeObjects<Reading>
    ) async throws -> [Candidate] {
        // An exact match wins over a partial one standing for the same type.
        var exactMatches: OrderedSet<RuntimeObject> = []
        for object in matchingObjects.exact {
            try Task.checkCancellation()
            exactMatches.append(await representative(of: object, among: matchingObjects, in: graph, preferring: query.imagePaths, relatedObjects: &relatedObjects))
        }
        var partialMatches: OrderedSet<RuntimeObject> = []
        for object in matchingObjects.partial {
            try Task.checkCancellation()
            let representativeObject = await representative(of: object, among: matchingObjects, in: graph, preferring: query.imagePaths, relatedObjects: &relatedObjects)
            guard !exactMatches.contains(representativeObject) else { continue }
            partialMatches.append(representativeObject)
        }

        let sortedPartialMatches = partialMatches.sorted { left, right in
            left.displayName.localizedCaseInsensitiveCompare(right.displayName) == .orderedAscending
        }
        func inImagesFirst(_ objects: [RuntimeObject]) -> [RuntimeObject] {
            guard let imagePaths = query.imagePaths else { return objects }
            return objects.filter { imagePaths.contains($0.imagePath) } + objects.filter { !imagePaths.contains($0.imagePath) }
        }
        return (inImagesFirst(Array(exactMatches)) + inImagesFirst(sortedPartialMatches))
            .prefix(max(0, query.candidateLimit))
            .compactMap { object in RelatedType(object).map { Candidate(object: object, type: $0) } }
    }

    /// The object of the type that stands for `object`'s: `object` itself, the
    /// chosen copy of an Objective-C protocol, or the other face of a type both
    /// languages know. It keeps the spelling the sidebar lists it under when it
    /// matched the query too.
    private func representative(
        of object: RuntimeObject,
        among matchingObjects: MatchingObjects,
        in graph: RelationshipGraph,
        preferring imagePaths: Set<String>?,
        relatedObjects: inout RuntimeRelatedTypeObjects<Reading>
    ) async -> RuntimeObject {
        guard let type = RelatedType(object) else { return object }
        let representativeType = graph.representative(of: type, preferring: imagePaths)
        if representativeType.kind == type.kind, representativeType.name == type.name, representativeType.imagePath == type.imagePath {
            return object
        }
        guard let representativeObject = await relatedObjects.object(for: representativeType) else { return object }
        return matchingObjects.listedObject(for: representativeObject)
    }

    // MARK: - Nodes

    private func makeRelatedTypeObjects() -> RuntimeRelatedTypeObjects<Reading> {
        RuntimeRelatedTypeObjects(objcSectionFactory: objcSectionFactory, swiftSectionFactory: swiftSectionFactory)
    }

    /// `nodes` with their types resolved to objects, in the same shape and
    /// order. A type without an object stays a node, or everything it leads to
    /// would go with it.
    private func runtimeNodes(for nodes: [RelationshipNode], relatedObjects: inout RuntimeRelatedTypeObjects<Reading>) async throws -> [RuntimeRelationshipNode] {
        var runtimeNodes: [RuntimeRelationshipNode] = []
        runtimeNodes.reserveCapacity(nodes.count)
        for node in nodes {
            try Task.checkCancellation()
            let object = await relatedObjects.object(for: node.type)
            let children = try await self.runtimeNodes(for: node.children, relatedObjects: &relatedObjects)
            runtimeNodes.append(Self.runtimeNode(for: node.type, object: object, children: children))
        }
        return runtimeNodes
    }

    private static func runtimeNode(for type: RelatedType, object: RuntimeObject?, children: [RuntimeRelationshipNode]) -> RuntimeRelationshipNode {
        RuntimeRelationshipNode(
            name: object?.displayName ?? unresolvedName(of: type),
            typeKind: RuntimeRelationshipNode.TypeKind(of: type),
            object: object,
            children: children
        )
    }

    /// What a type without an object is called. An engine that borrows shared
    /// cache images looks such a node up in the images' owners by this name, so
    /// it is the one the owner lists the type under.
    private static func unresolvedName(of type: RelatedType) -> String {
        type.kind == .objcClass ? displayName(ofObjCClassNamed: type.name) : type.qualifiedName
    }

    /// How a class known only by its Objective-C runtime name is shown: a
    /// Swift class's mangled runtime name (`_TtC6AppKit14NSScrollPocket`)
    /// demangled and printed the way the Swift tables print a superclass, any
    /// other name as it is.
    static func displayName(ofObjCClassNamed className: String) -> String {
        guard className.hasPrefix("_Tt"),
              let node = try? demangleAsNodeTransient(className)
        else { return className }
        return node.print(using: .interfaceTypeBuilderOnly)
    }

    /// Descendant Types with every level by the name it shows, the way the
    /// Inspector lists subclasses. The graph sorts by qualified name, which is
    /// not always the name shown: a type declared in a function goes by a
    /// shorter one. Names that compare equal ignoring case fall back to their
    /// exact spelling, then to the graph's order.
    private static func sortedByName(_ nodes: [RuntimeRelationshipNode]) -> [RuntimeRelationshipNode] {
        nodes
            .map { $0.replacingChildren(sortedByName($0.children)) }
            .sorted { left, right in
                let comparison = left.name.localizedCaseInsensitiveCompare(right.name)
                return comparison == .orderedSame ? left.name < right.name : comparison == .orderedAscending
            }
    }
}
