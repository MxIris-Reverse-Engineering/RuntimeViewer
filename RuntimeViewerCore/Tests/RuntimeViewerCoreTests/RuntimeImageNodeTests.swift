import Testing
import Foundation
import RuntimeViewerCore

@Suite("RuntimeImageNode")
struct RuntimeImageNodeTests {
    // MARK: - Initialization

    @Test("init sets name and defaults")
    func initDefaults() {
        let node = RuntimeImageNode("Root")
        #expect(node.name == "Root")
        #expect(node.parent == nil)
        #expect(node.children.isEmpty)
        #expect(node.isLeaf == true)
    }

    @Test("init with parent sets parent reference")
    func initWithParent() {
        let parent = RuntimeImageNode("Parent")
        let child = RuntimeImageNode("Child", parent: parent)
        #expect(child.parent === parent)
    }

    // MARK: - absolutePath

    @Test("absolutePath for root node starts with /")
    func absolutePathRoot() {
        let root = RuntimeImageNode("root")
        #expect(root.absolutePath == "/root")
    }

    @Test("absolutePath builds full path from parent chain")
    func absolutePathChain() {
        let root = RuntimeImageNode("System")
        let lib = RuntimeImageNode("Library", parent: root)
        let frameworks = RuntimeImageNode("Frameworks", parent: lib)
        #expect(frameworks.absolutePath == "/System/Library/Frameworks")
    }

    // MARK: - path

    @Test("path removes first component from absolutePath")
    func pathRemovesFirstComponent() {
        let root = RuntimeImageNode("System")
        let lib = RuntimeImageNode("Library", parent: root)
        let frameworks = RuntimeImageNode("Frameworks", parent: lib)
        // absolutePath = "/System/Library/Frameworks"
        // removeFirstPathComponent: "/Library/Frameworks"
        #expect(frameworks.path == "/Library/Frameworks")
    }

    // MARK: - isLeaf

    @Test("isLeaf is true for nodes without children")
    func isLeafTrue() {
        let node = RuntimeImageNode("Leaf")
        #expect(node.isLeaf == true)
    }

    @Test("isLeaf is false for nodes with children")
    func isLeafFalse() {
        let node = RuntimeImageNode("Parent")
        _ = node.child(named: "Child")
        #expect(node.isLeaf == false)
    }

    // MARK: - child(named:)

    @Test("child(named:) creates new child if not exists")
    func childCreatesNew() {
        let root = RuntimeImageNode("root")
        let child = root.child(named: "usr")
        #expect(child.name == "usr")
        #expect(child.parent === root)
        #expect(root.children.count == 1)
        #expect(root.children[0] === child)
    }

    @Test("child(named:) returns existing child if already exists")
    func childReturnsExisting() {
        let root = RuntimeImageNode("root")
        let first = root.child(named: "usr")
        let second = root.child(named: "usr")
        #expect(first === second)
        #expect(root.children.count == 1)
    }

    @Test("child(named:) creates distinct children for different names")
    func childDistinct() {
        let root = RuntimeImageNode("root")
        let usr = root.child(named: "usr")
        let lib = root.child(named: "lib")
        #expect(usr !== lib)
        #expect(root.children.count == 2)
    }

    // MARK: - rootNode(for:)

    @Test("rootNode builds tree from single path")
    func rootNodeSinglePath() {
        let root = RuntimeImageNode.rootNode(for: ["/usr/lib/libobjc.A.dylib"])
        #expect(root.name == "")
        #expect(root.children.count == 1)
        #expect(root.children[0].name == "usr")

        let lib = root.children[0].children[0]
        #expect(lib.name == "lib")

        let dylib = lib.children[0]
        #expect(dylib.name == "libobjc.A.dylib")
        #expect(dylib.isLeaf == true)
    }

    @Test("rootNode builds tree from multiple paths sharing common prefix")
    func rootNodeMultiplePaths() {
        let root = RuntimeImageNode.rootNode(for: [
            "/usr/lib/libobjc.A.dylib",
            "/usr/lib/libSystem.B.dylib",
            "/usr/local/bin/tool",
        ])
        #expect(root.children.count == 1) // "usr"
        let usr = root.children[0]
        #expect(usr.name == "usr")
        #expect(usr.children.count == 2) // "lib" and "local"
    }

    @Test("rootNode handles multiple distinct root paths")
    func rootNodeDistinctRoots() {
        let root = RuntimeImageNode.rootNode(for: [
            "/System/Library/Frameworks/AppKit.framework/AppKit",
            "/usr/lib/libobjc.A.dylib",
        ])
        #expect(root.children.count == 2) // "System" and "usr"
    }

    @Test("rootNode with custom name")
    func rootNodeCustomName() {
        let root = RuntimeImageNode.rootNode(for: ["/a/b"], name: "CustomRoot")
        #expect(root.name == "CustomRoot")
    }

    @Test("rootNode handles dot path components")
    func rootNodeDotComponents() {
        let root = RuntimeImageNode.rootNode(for: ["/usr/./lib/test"])
        // "." should be skipped
        let usr = root.children[0]
        #expect(usr.name == "usr")
        #expect(usr.children[0].name == "lib")
    }

    @Test("rootNode handles dotdot path components")
    func rootNodeDotDotComponents() {
        let root = RuntimeImageNode.rootNode(for: ["/usr/local/../lib/test"])
        // "/usr/local/../lib/test" -> usr, then local, then back to usr, then lib, then test
        let usr = root.children[0]
        #expect(usr.name == "usr")
        // After ".." we go back to usr, then "lib" is a child of usr
        #expect(usr.children.contains(where: { $0.name == "lib" }))
    }

    @Test("rootNode with empty paths array")
    func rootNodeEmptyPaths() {
        let root = RuntimeImageNode.rootNode(for: [])
        #expect(root.children.isEmpty)
        #expect(root.isLeaf == true)
    }

    // MARK: - rootNode(for:startingAt:)

    private static let openedFolderImagePaths = [
        "/Volumes/RE/iWork/Numbers/Numbers 3.0.1/Numbers.app/Contents/MacOS/Numbers",
        "/Volumes/RE/iWork/Numbers/libFixture.dylib",
    ]

    private static func leafPaths(of node: RuntimeImageNode) -> [String] {
        node.isLeaf ? [node.path] : node.children.flatMap { leafPaths(of: $0) }
    }

    @Test("rootNode starting at a directory lists what is below it, and every node keeps its whole path")
    func rootNodeStartingAtDirectory() throws {
        let root = RuntimeImageNode.rootNode(for: Self.openedFolderImagePaths, name: "Numbers", startingAt: "/Volumes/RE/iWork/Numbers")

        #expect(root.name == "Numbers")
        #expect(root.path == "/Volumes/RE/iWork/Numbers", "the root stands for the directory")
        #expect(root.children.map(\.name) == ["Numbers 3.0.1", "libFixture.dylib"])
        let applicationFolder = try #require(root.children.first)
        #expect(applicationFolder.path == "/Volumes/RE/iWork/Numbers/Numbers 3.0.1")
        #expect(Self.leafPaths(of: root) == Self.openedFolderImagePaths)
    }

    @Test("rootNode ignores a trailing separator of the directory it starts at")
    func rootNodeStartingAtDirectoryWithTrailingSeparator() {
        let root = RuntimeImageNode.rootNode(for: Self.openedFolderImagePaths, name: "Numbers", startingAt: "/Volumes/RE/iWork/Numbers/")

        #expect(root.children.map(\.name) == ["Numbers 3.0.1", "libFixture.dylib"])
        #expect(Self.leafPaths(of: root) == Self.openedFolderImagePaths)
    }

    @Test("rootNode starts at / when a path is outside the directory, or the directory is /")
    func rootNodeStartingAtDirectoryFallsBack() {
        let outside = RuntimeImageNode.rootNode(
            for: Self.openedFolderImagePaths + ["/usr/lib/libobjc.A.dylib"],
            name: "Numbers",
            startingAt: "/Volumes/RE/iWork/Numbers"
        )
        #expect(outside.children.map(\.name) == ["Volumes", "usr"])
        #expect(Self.leafPaths(of: outside) == Self.openedFolderImagePaths + ["/usr/lib/libobjc.A.dylib"])

        let namePrefix = RuntimeImageNode.rootNode(for: Self.openedFolderImagePaths, name: "Num", startingAt: "/Volumes/RE/iWork/Num")
        #expect(namePrefix.children.map(\.name) == ["Volumes"], "a directory whose name only begins another's is not above it")

        let systemRoot = RuntimeImageNode.rootNode(for: ["/true"], name: "true", startingAt: "/")
        #expect(systemRoot.children.map(\.name) == ["true"])
        #expect(Self.leafPaths(of: systemRoot) == ["/true"])
    }

    @Test("a tree starting at a directory keeps its whole paths through encoding")
    func rootNodeStartingAtDirectoryCodable() throws {
        let root = RuntimeImageNode.rootNode(for: Self.openedFolderImagePaths, name: "Numbers", startingAt: "/Volumes/RE/iWork/Numbers")

        let data = try JSONEncoder().encode(root)
        let decoded = try JSONDecoder().decode(RuntimeImageNode.self, from: data)

        #expect(decoded.path == "/Volumes/RE/iWork/Numbers")
        #expect(Self.leafPaths(of: decoded) == Self.openedFolderImagePaths)
    }

    // MARK: - Codable

    @Test("encodes and decodes correctly")
    func codable() throws {
        let root = RuntimeImageNode("root")
        let child = root.child(named: "child")
        // Trigger lazy absolutePath
        _ = root.absolutePath
        _ = child.absolutePath

        let data = try JSONEncoder().encode(root)
        let decoded = try JSONDecoder().decode(RuntimeImageNode.self, from: data)

        #expect(decoded.name == "root")
        #expect(decoded.children.count == 1)
        #expect(decoded.children[0].name == "child")
        #expect(decoded.children[0].parent === decoded) // parent restored
    }

    @Test("decoded nodes restore parent references")
    func codableParentRestored() throws {
        let root = RuntimeImageNode.rootNode(for: ["/a/b/c"])
        _ = root.absolutePath

        let data = try JSONEncoder().encode(root)
        let decoded = try JSONDecoder().decode(RuntimeImageNode.self, from: data)

        let a = decoded.children[0]
        let b = a.children[0]
        let c = b.children[0]

        #expect(a.parent === decoded)
        #expect(b.parent === a)
        #expect(c.parent === b)
    }

    @Test("detached non-root node round-trips its absolute path")
    func codableDetachedNodePreservesAbsolutePath() throws {
        // `root` must stay in scope for the whole test: `parent` is weak, so releasing the
        // tree early would collapse `absolutePath` and make the assertions vacuously pass.
        let root = RuntimeImageNode.rootNode(
            for: ["/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"],
            name: "Dyld Shared Cache"
        )
        var leaf = root
        while let next = leaf.children.first { leaf = next }

        #expect(leaf.absolutePath == "/Dyld Shared Cache/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit")
        #expect(leaf.path == "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit")

        let data = try JSONEncoder().encode(leaf)
        let decoded = try JSONDecoder().decode(RuntimeImageNode.self, from: data)

        #expect(decoded.absolutePath == leaf.absolutePath)
        #expect(decoded.path == leaf.path)
        #expect(decoded == leaf)
        #expect(decoded.hashValue == leaf.hashValue)
    }

    @Test("decodes payloads that carry absolutePath")
    func codableDecodesPersistedAbsolutePath() throws {
        let payload = #"{"name":"AppKit","absolutePath":"/Dyld Shared Cache/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit","children":[]}"#
        let decoded = try JSONDecoder().decode(RuntimeImageNode.self, from: Data(payload.utf8))

        #expect(decoded.absolutePath == "/Dyld Shared Cache/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit")
        #expect(decoded.path == "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit")
    }

    @Test("decodes payloads missing absolutePath by falling back to lazy derivation")
    func codableMissingAbsolutePathFallsBack() throws {
        let payload = #"{"name":"Versions","children":[{"name":"C","children":[]}]}"#
        let decoded = try JSONDecoder().decode(RuntimeImageNode.self, from: Data(payload.utf8))

        #expect(decoded.absolutePath == "/Versions")
        // The descendant derives from the parent restored on decode rather than collapsing to "/C".
        #expect(decoded.children[0].absolutePath == "/Versions/C")
    }

    // MARK: - Hashable / Equatable

    @Test("equal nodes have same hash")
    func hashEquality() {
        let a = RuntimeImageNode("test")
        let b = RuntimeImageNode("test")
        _ = a.absolutePath
        _ = b.absolutePath
        #expect(a == b)
        #expect(a.hashValue == b.hashValue)
    }

    @Test("different nodes are not equal")
    func hashInequality() {
        let a = RuntimeImageNode("foo")
        let b = RuntimeImageNode("bar")
        _ = a.absolutePath
        _ = b.absolutePath
        #expect(a != b)
    }

    // MARK: - Bundle identifier nodes & display names

    @Test("rootNode keeps non-filesystem bundle identifiers flat without leading slash and round-trips detached")
    func rootNodeFlatBundleIdentifiers() throws {
        let root = RuntimeImageNode.rootNode(
            for: ["com.apple.kernel", "com.apple.iokit.IOSurface"],
            name: "Kernel Cache"
        )
        #expect(root.name == "Kernel Cache")
        #expect(root.children.map(\.name) == ["com.apple.kernel", "com.apple.iokit.IOSurface"])
        #expect(root.children.map(\.path) == ["com.apple.kernel", "com.apple.iokit.IOSurface"])

        let ioSurface = try #require(root.children.last)
        #expect(ioSurface.absolutePath == "/Kernel Cache/com.apple.iokit.IOSurface")

        let detachedData = try JSONEncoder().encode(ioSurface)
        let decoded = try JSONDecoder().decode(RuntimeImageNode.self, from: detachedData)
        #expect(decoded.name == "com.apple.iokit.IOSurface")
        #expect(decoded.path == "com.apple.iokit.IOSurface")
        #expect(decoded == ioSurface)
        #expect(decoded.hashValue == ioSurface.hashValue)

        // Standard filesystem nodes omit the optional "imagePath" JSON key.
        let filesystemRoot = RuntimeImageNode.rootNode(for: ["/usr/lib/libobjc.A.dylib"], name: "Dyld Shared Cache")
        let filesystemData = try JSONEncoder().encode(filesystemRoot)
        let filesystemJSON = try #require(String(data: filesystemData, encoding: .utf8))
        #expect(!filesystemJSON.contains("\"imagePath\""))
    }

    @Test("runtimeImageDisplayName preserves reverse-DNS bundle identifiers while trimming binary extensions")
    func runtimeImageDisplayNameNormalization() {
        #expect("/usr/lib/libobjc.A.dylib".runtimeImageDisplayName == "libobjc.A")
        #expect("/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit".runtimeImageDisplayName == "AppKit")
        #expect("com.apple.kernel".runtimeImageDisplayName == "com.apple.kernel")
        #expect("com.apple.iokit.IOSurface".runtimeImageDisplayName == "com.apple.iokit.IOSurface")
        #expect("libExample.dylib".runtimeImageDisplayName == "libExample")
    }
}
