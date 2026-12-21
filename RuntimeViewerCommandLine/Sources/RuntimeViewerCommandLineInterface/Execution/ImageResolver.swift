import Foundation
import RuntimeViewerCore

/// Turns the `--image` argument into loaded image paths.
///
/// Resolution order for a short name follows `MCPBridgeServer.resolveImagePaths`
/// and adds the engine's image catalog at the end, so a framework that is not
/// mapped into the host (`--image AppKit` on a fresh host) still resolves:
///
/// 1. loaded images, exact name without extension, then substring
/// 2. images mapped into the host, exact then substring
/// 3. the engine's catalog (shared cache and framework directories), exact then substring
///
/// A name that is none of these is not tried as a path: the client turns the
/// paths it recognises into absolute ones, and resolving what is left against
/// the host's own working directory would answer for a directory the caller
/// never chose.
struct ImageResolver {
    let engine: RuntimeEngine

    /// The paths a command should search, each loaded into the engine.
    func resolveImagePaths(_ image: String?) async throws -> [String] {
        guard let image, !image.isEmpty else {
            let loaded = await engine.loadedImagePaths
            guard !loaded.isEmpty else {
                throw CommandFailure(
                    code: .imageNotFound,
                    message: "No image is loaded. Pass --image <path or name>, or run `load <path>` first."
                )
            }
            return loaded.sorted()
        }
        if image.hasPrefix("/") {
            try await ensureLoaded(image)
            return [image]
        }
        if let path = try await resolveShortName(image) {
            try await ensureLoaded(path)
            return [path]
        }
        throw CommandFailure(
            code: .imageNotFound,
            message: "No image matches '\(image)'. Pass an absolute path, or a short name of a loaded or system image (see `images`)."
        )
    }

    /// Resolves a short name to a path without loading it.
    func resolveShortName(_ name: String) async throws -> String? {
        let loaded = await engine.loadedImagePaths.sorted()
        if let match = Self.match(name, in: loaded) { return match }
        let mapped = await engine.imageList
        if let match = Self.match(name, in: mapped) { return match }
        let catalog = catalogPaths()
        if let match = Self.match(name, in: catalog) { return match }
        return nil
    }

    /// Loads an image into the engine if the host has not mapped it yet.
    func ensureLoaded(_ path: String) async throws {
        let isLoaded: Bool
        do {
            isLoaded = try await engine.isImageLoaded(path: path)
        } catch {
            throw CommandFailure(code: .imageLoadFailed, message: "Could not check whether '\(path)' is loaded: \(error.localizedDescription)")
        }
        guard !isLoaded else { return }
        do {
            try await engine.loadImage(at: path)
        } catch {
            throw CommandFailure(code: .imageLoadFailed, message: "Could not load '\(path)': \(error.localizedDescription)")
        }
    }

    /// Every leaf of the engine's image catalog as an absolute path.
    func catalogPaths() -> [String] {
        var paths: [String] = []
        for root in engine.imageNodes {
            Self.collectLeafPaths(of: root, into: &paths)
        }
        return paths
    }

    /// Exact match on the full path (for bundle identifiers like
    /// `com.apple.kernel`), then exact base name without extension, then exact
    /// trailing dot-separated component of a non-filesystem bundle identifier
    /// (so `IOSurface` picks `com.apple.iokit.IOSurface`), then substring.
    ///
    /// Sorted first: `imageList` arrives in dyld order and the catalog in tree
    /// order, so without this the image a substring picks depends on which
    /// stage answered and on how warm the host is — the same command resolving
    /// to a different framework between runs.
    static func match(_ name: String, in paths: [String]) -> String? {
        let needle = name.lowercased()
        let ordered = paths.sorted()
        if let exactPath = ordered.first(where: { $0.lowercased() == needle }) {
            return exactPath
        }
        if let exact = ordered.first(where: { Self.baseName(of: $0).lowercased() == needle }) {
            return exact
        }
        if let exactBundleTail = ordered.first(where: { path in
            !path.contains("/") && path.split(separator: ".").last?.lowercased() == needle
        }) {
            return exactBundleTail
        }
        return ordered.first { ($0 as NSString).lastPathComponent.lowercased().contains(needle) }
    }

    static func baseName(of path: String) -> String {
        path.runtimeImageDisplayName
    }

    private static func collectLeafPaths(of node: RuntimeImageNode, into paths: inout [String]) {
        if node.isLeaf {
            paths.append(node.path)
            return
        }
        for child in node.children {
            collectLeafPaths(of: child, into: &paths)
        }
    }
}

extension RuntimeObject {
    /// Depth-first lookup by exact `name`, then exact `displayName`, then a
    /// case-insensitive match on either, descending into specializations.
    static func find(named name: String, in objects: [RuntimeObject]) -> RuntimeObject? {
        if let exact = firstMatch(in: objects, where: { $0.name == name || $0.displayName == name }) {
            return exact
        }
        let lowercased = name.lowercased()
        return firstMatch(in: objects, where: { $0.name.lowercased() == lowercased || $0.displayName.lowercased() == lowercased })
    }

    private static func firstMatch(in objects: [RuntimeObject], where predicate: (RuntimeObject) -> Bool) -> RuntimeObject? {
        for object in objects {
            if predicate(object) { return object }
            if let found = firstMatch(in: object.children, where: predicate) { return found }
        }
        return nil
    }

    /// `object`, then every Swift extension and conformance entry in `objects` with its `name`,
    /// depth first. An image lists a C-imported type and its own extensions and conformances of
    /// it under the type's name, and a type of another module as an extension entry and a
    /// conformance entry of one name (proposal `c-imported-type-filter`); `interface` and
    /// `members` answer for all of them. An Objective-C class and a protocol of one name are
    /// never joined: only Swift extension and conformance entries follow.
    static func entries(sharingNameWith object: RuntimeObject, in objects: [RuntimeObject]) -> [RuntimeObject] {
        var entries = [object]
        collectSwiftExtensionEntries(named: object.name, besides: object, in: objects, into: &entries)
        return entries
    }

    private static func collectSwiftExtensionEntries(named name: String, besides object: RuntimeObject, in objects: [RuntimeObject], into entries: inout [RuntimeObject]) {
        for candidate in objects {
            if candidate.name == name, candidate != object, candidate.kind.isSwiftExtensionOrConformance {
                entries.append(candidate)
            }
            collectSwiftExtensionEntries(named: name, besides: object, in: candidate.children, into: &entries)
        }
    }
}

extension RuntimeObjectKind {
    /// A Swift extension or conformance entry, which an image may list under the name of a type it
    /// also lists.
    fileprivate var isSwiftExtensionOrConformance: Bool {
        switch self {
        case .swift(.extension), .swift(.conformance): true
        default: false
        }
    }
}

extension TypeInfo {
    init(_ object: RuntimeObject) {
        self.init(
            name: object.name,
            displayName: object.kind.isCPlusPlus ? object.name : object.displayName,
            kind: object.kind.description,
            imagePath: object.imagePath,
            imageName: object.imageName
        )
    }
}
