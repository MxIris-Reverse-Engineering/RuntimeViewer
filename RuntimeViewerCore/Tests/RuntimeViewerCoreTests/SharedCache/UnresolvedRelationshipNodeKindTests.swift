import Foundation
import Testing
@testable import RuntimeViewerCore

/// How the nodes a borrowing engine could not resolve are matched with the
/// trees its owners answer: by name and by kind.
@Suite("Unresolved relationship nodes resolve by name and kind")
struct UnresolvedRelationshipNodeKindTests {
    private static func object(named name: String = "NSObject", _ kind: RuntimeObjectKind, in imagePath: String) -> RuntimeObject {
        RuntimeObject(name: name, displayName: name, kind: kind, imagePath: imagePath, children: [])
    }

    private static let classTree = RuntimeRelationshipTree(
        root: object(.objc(.type(.class)), in: "/usr/lib/libobjc.A.dylib"),
        nodes: []
    )

    private static let protocolTree = RuntimeRelationshipTree(
        root: object(.objc(.type(.protocol)), in: "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"),
        nodes: []
    )

    private static let resolvedTrees: [RuntimeRelationshipNode.UnresolvedType: RuntimeRelationshipTree] = [
        .init(name: "NSObject", kind: .class): classTree,
        .init(name: "NSObject", kind: .protocol): protocolTree,
    ]

    @Test("a class node takes the class's tree and a protocol node the protocol's")
    func eachNodeTakesTheTreeOfItsKind() {
        let nodes = [
            RuntimeRelationshipNode(name: "NSObject", typeKind: .class, object: nil, children: [
                RuntimeRelationshipNode(name: "NSObject", typeKind: .protocol, object: nil, children: []),
            ]),
        ]

        let resolved = nodes.resolving(Self.resolvedTrees)

        #expect(resolved.first?.object == Self.classTree.root)
        #expect(resolved.first?.typeKind == .class)
        // What was underneath the node stays, resolved in turn.
        #expect(resolved.first?.children.map(\.object) == [Self.protocolTree.root])
        #expect(nodes.unresolvedTypes().elements == [
            .init(name: "NSObject", kind: .class),
            .init(name: "NSObject", kind: .protocol),
        ])
        #expect(nodes[0].children.resolving(Self.resolvedTrees).first?.object == Self.protocolTree.root)
    }

    /// The protocols the engine's own images add to a class it does not
    /// declare are all it knows of the class; the owner knows the rest.
    @Test("a resolved node lists its owner's protocols, then its own, then the superclass")
    func resolvedNodeKeepsTheProtocolsUnderneathIt() {
        let owner = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
        let attachedProcess = "/Applications/Example.app/Contents/MacOS/Example"
        let ownersNodes = [
            RuntimeRelationshipNode(object: Self.object(named: "NSUserInterfaceItemIdentification", .objc(.type(.protocol)), in: owner)),
            RuntimeRelationshipNode(object: Self.object(named: "NSResponder", .objc(.type(.class)), in: owner), children: [
                RuntimeRelationshipNode(object: Self.object(named: "NSCoding", .objc(.type(.protocol)), in: owner)),
            ]),
        ]
        let nodes = [
            RuntimeRelationshipNode(name: "NSView", typeKind: .class, object: nil, children: [
                RuntimeRelationshipNode(object: Self.object(named: "Example.Highlightable", .swift(.type(.protocol)), in: attachedProcess)),
                RuntimeRelationshipNode(name: "NSObject", typeKind: .protocol, object: nil, children: []),
            ]),
        ]

        let resolved = nodes.resolving([
            .init(name: "NSView", kind: .class): RuntimeRelationshipTree(root: Self.object(named: "NSView", .objc(.type(.class)), in: owner), nodes: ownersNodes),
            .init(name: "NSObject", kind: .protocol): Self.protocolTree,
        ])

        #expect(resolved.map(\.name) == ["NSView"])
        #expect(resolved.first?.children.map(\.name) == ["NSUserInterfaceItemIdentification", "Example.Highlightable", "NSObject", "NSResponder"])
        #expect(resolved.first?.children.first { $0.name == "NSObject" }?.object == Self.protocolTree.root)
        #expect(resolved.first?.children.last?.children.map(\.name) == ["NSCoding"])
    }

    /// An attached process's image and its owner's each carry a copy.
    @Test("the copies of an Objective-C protocol on one level become one, and a protocol of a class's name stays apart")
    func copiesOfAProtocolMerge() {
        let owner = "/usr/lib/libobjc.A.dylib"
        let attachedProcess = "/Applications/Example.app/Contents/MacOS/Example"
        let ownersCopy = Self.object(named: "NSSecureCoding", .objc(.type(.protocol)), in: owner)
        let ownCopy = Self.object(named: "NSSecureCoding", .objc(.type(.protocol)), in: attachedProcess)
        let ownRefinement = Self.object(named: "ExampleCoding", .objc(.type(.protocol)), in: attachedProcess)
        let nodes = [
            RuntimeRelationshipNode(object: ownersCopy, children: [RuntimeRelationshipNode(object: Self.protocolTree.root)]),
            RuntimeRelationshipNode(object: Self.classTree.root),
            RuntimeRelationshipNode(object: ownCopy, children: [
                RuntimeRelationshipNode(object: Self.object(.objc(.type(.protocol)), in: attachedProcess)),
                RuntimeRelationshipNode(object: ownRefinement),
            ]),
            RuntimeRelationshipNode(object: Self.protocolTree.root),
        ]

        let merged = nodes.mergingRepeatedTypes()

        #expect(merged.map(\.object) == [ownersCopy, Self.classTree.root, Self.protocolTree.root])
        #expect(merged.first?.children.map(\.object) == [Self.protocolTree.root, ownRefinement])
        // Cut to the process's images before that, its own copy is the one left.
        #expect(nodes.leading { $0 == attachedProcess }.mergingRepeatedTypes().map(\.object) == [ownCopy])
    }

    @Test("a node that does not say its kind takes the kind its caller assumes")
    func nodeWithoutKindTakesTheAssumedKind() {
        let nodes = [RuntimeRelationshipNode(name: "NSObject", typeKind: nil, object: nil, children: [])]

        #expect(nodes.resolving(Self.resolvedTrees, assumingKind: .class).first?.object == Self.classTree.root)
        #expect(nodes.resolving(Self.resolvedTrees, assumingKind: .protocol).first?.object == Self.protocolTree.root)
        #expect(nodes.resolving(Self.resolvedTrees).first?.object == nil)
    }

    @Test("an object is the type an unresolved node stands for only when the kinds agree")
    func objectMatchesByNameAndKind() {
        #expect(Self.classTree.root.isType(.init(name: "NSObject", kind: .class)))
        #expect(!Self.classTree.root.isType(.init(name: "NSObject", kind: .protocol)))
        #expect(Self.protocolTree.root.isType(.init(name: "NSObject", kind: nil)))
        #expect(!Self.protocolTree.root.isType(.init(name: "NSString", kind: .protocol)))
    }

    @Test("a node from a peer of an earlier release, without a kind, still decodes")
    func nodeWithoutKindDecodes() throws {
        let encoded = Data(#"{"name":"NSObject","children":[]}"#.utf8)

        let node = try JSONDecoder().decode(RuntimeRelationshipNode.self, from: encoded)

        #expect(node.name == "NSObject")
        #expect(node.typeKind == nil)
        #expect(node.object == nil)
    }
}
