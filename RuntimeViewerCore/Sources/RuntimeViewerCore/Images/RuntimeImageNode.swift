import Foundation

public final class RuntimeImageNode: Codable {
    private enum CodingKeys: String, CodingKey {
        case name
        case children
        case absolutePath
        case explicitPath = "imagePath"
        case preservesChildOrder
    }

    public let name: String

    public private(set) weak var parent: RuntimeImageNode?

    public private(set) var children: [RuntimeImageNode] = []

    /// Whether UI tree presentations should keep `children` in insertion order
    /// (for example ExclaveCore `SYSTEM` before `APP` groups) instead of
    /// sorting them alphabetically by `name`.
    public let preservesChildOrder: Bool

    /// Explicit image identifier for non-filesystem entries (such as
    /// kernelcache bundle identifiers like `"com.apple.iokit.IOSurface"`).
    /// `nil` for standard filesystem `/` paths, leaving their serialized JSON
    /// byte-identical.
    private var explicitPath: String?

    /// Absolute path from the tree root.
    ///
    /// This is serialized explicitly rather than left to the lazy derivation below. A
    /// `RuntimeImageBookmark` persists a single node detached from its ancestors, so on decode
    /// `parent` is nil and the derivation collapses to `"/" + name` — turning `path` into `"/"`
    /// and breaking image loading. Never remove `.absolutePath` from `CodingKeys`.
    public private(set) lazy var absolutePath: String = {
        guard let parent else { return "/" + name }
        let directory = parent.absolutePath
        return directory + "/" + name
    }()

    public init(_ name: String, parent: RuntimeImageNode? = nil, explicitPath: String? = nil, preservesChildOrder: Bool = false) {
        self.parent = parent
        self.name = name
        self.explicitPath = explicitPath
        self.preservesChildOrder = preservesChildOrder
    }

    public var path: String { explicitPath ?? absolutePath.removeFirstPathComponent() }

    public var isLeaf: Bool { children.isEmpty }

    /// Children in display order: insertion order when ``preservesChildOrder``
    /// is `true`, otherwise sorted alphabetically by `name`.
    public var displayOrderedChildren: [RuntimeImageNode] {
        preservesChildOrder ? children : children.sorted { $0.name < $1.name }
    }

    /// The child named `name`, made when there is none. `preservesChildOrder` only applies to a
    /// child made here.
    @discardableResult
    public func child(named name: String, explicitPath: String? = nil, preservesChildOrder: Bool = false) -> RuntimeImageNode {
        if let existing = children.first(where: { $0.name == name }) {
            if let explicitPath {
                existing.explicitPath = explicitPath
            }
            return existing
        }
        let child = RuntimeImageNode(name, parent: self, explicitPath: explicitPath, preservesChildOrder: preservesChildOrder)
        children.append(child)
        return child
    }

    /// A tree of `imagePaths` under a root named `name`, one node per path component.
    ///
    /// With `directoryPath`, the tree starts at that directory instead of at `/`: the root stands
    /// for the directory, and its children are what the paths name below it. Every node's `path`
    /// is still its whole path, and so is the root's, which is the directory's. When one of the
    /// paths is not below the directory, the tree starts at `/` as it does without one.
    public static func rootNode(for imagePaths: [String], name: String = "", startingAt directoryPath: String? = nil) -> RuntimeImageNode {
        let root = RuntimeImageNode(name)
        var directoryPrefixLength = 0
        if let directoryPath {
            // A trailing separator is dropped; `/` itself leaves nothing to start below.
            var directoryPrefix = directoryPath
            while directoryPrefix.hasSuffix("/") {
                directoryPrefix.removeLast()
            }
            if !directoryPrefix.isEmpty, imagePaths.allSatisfy({ $0.hasPrefix(directoryPrefix + "/") }) {
                // The root's own path is the directory, so every node below derives its whole path.
                root.absolutePath = "/" + name + directoryPrefix
                directoryPrefixLength = directoryPrefix.count
            }
        }
        for path in imagePaths {
            if !path.isEmpty, !path.hasPrefix("/"), !path.contains("/") {
                root.child(named: path, explicitPath: path)
                continue
            }
            var current = root
            for pathComponent in path.dropFirst(directoryPrefixLength).split(separator: "/") {
                switch pathComponent {
                case ".":
                    break // current
                case "..":
                    if let parent = current.parent {
                        current = parent
                    }
                default:
                    current = current.child(named: String(pathComponent))
                }
            }
        }
        return root
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(children, forKey: .children)
        try container.encode(absolutePath, forKey: .absolutePath)
        try container.encodeIfPresent(explicitPath, forKey: .explicitPath)
        if preservesChildOrder {
            try container.encode(true, forKey: .preservesChildOrder)
        }
    }

    public required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try container.decode(String.self, forKey: .name)
        self.children = try container.decode([RuntimeImageNode].self, forKey: .children)
        self.explicitPath = try container.decodeIfPresent(String.self, forKey: .explicitPath)
        self.preservesChildOrder = try container.decodeIfPresent(Bool.self, forKey: .preservesChildOrder) ?? false

        // Only assign when the payload actually carries a path. Leaving the lazy var
        // unmaterialized on the nil branch lets descendants of a node written without
        // `.absolutePath` still derive from the parent restored just below, instead of
        // freezing at `"/" + name`.
        if let decodedAbsolutePath = try container.decodeIfPresent(String.self, forKey: .absolutePath) {
            self.absolutePath = decodedAbsolutePath
        }

        for child in children {
            child.parent = self
        }
    }
}

extension RuntimeImageNode: Hashable {
    public static func == (leftNode: RuntimeImageNode, rightNode: RuntimeImageNode) -> Bool {
        leftNode.name == rightNode.name
            && leftNode.children == rightNode.children
            && leftNode.absolutePath == rightNode.absolutePath
            && leftNode.explicitPath == rightNode.explicitPath
            && leftNode.preservesChildOrder == rightNode.preservesChildOrder
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(children)
        hasher.combine(absolutePath)
        hasher.combine(explicitPath)
        hasher.combine(preservesChildOrder)
    }
}
