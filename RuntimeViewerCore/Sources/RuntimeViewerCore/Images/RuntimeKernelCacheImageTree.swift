import Foundation

/// How the images of a kernelcache are arranged in the image list: the kernel, then every kernel
/// extension that contains others, each with its plug-ins, then every other image (proposal
/// `kernelcache-plugin-kext-groups`).
///
/// A kernelcache holds its images in one flat list, named by bundle identifier, and only records
/// where each kernel extension's bundle was when it was built. A host is a node of its own, named
/// after its bundle (`IOUSBHostFamily.kext`), and its own image is the first one in it: an image is
/// always a leaf of the tree, which everything that reads one relies on.
///
/// Knows nothing of the private package that reads a kernelcache, so it is built and tested in every
/// configuration.
struct RuntimeKernelCacheImageTree: Sendable {
    struct Image: Hashable, Sendable {
        /// The image's path in the engine (`com.apple.iokit.IOSurface`). A lone kernel or kernel
        /// extension, which has no such list, goes by the path of its file instead.
        let bundleIdentifier: String

        /// Where the bundle was on disk, or `nil` when the kernelcache records no path; the image is
        /// then no plug-in and no host.
        let bundlePath: String?
    }

    /// A kernel extension that contains others, and the images in it.
    private struct HostGroup {
        let bundlePath: String
        let name: String
        /// The host's own image, when the kernelcache has one, then the plug-ins'.
        let imagePaths: [String]
    }

    private static let kernelBundleIdentifier = "com.apple.kernel"

    /// Every image once, the kernel first and the others by name: the engine's list of images, which
    /// the arrangement does not touch.
    let imagePaths: [String]

    private let hostGroups: [HostGroup]

    /// The images in no group, in the order of `imagePaths`.
    private let ungroupedImagePaths: [String]

    init(images: [Image]) {
        var listedBundleIdentifiers: Set<String> = []
        let orderedImages = images
            .filter { listedBundleIdentifiers.insert($0.bundleIdentifier).inserted }
            .sorted { Self.isOrderedBefore($0.bundleIdentifier, $1.bundleIdentifier) }

        var imagePathsByBundlePath: [String: [String]] = [:]
        var plugInImagePathsByHostBundlePath: [String: [String]] = [:]
        for image in orderedImages where image.bundleIdentifier != Self.kernelBundleIdentifier {
            guard let bundlePath = image.bundlePath else { continue }
            if let hostBundlePath = Self.hostBundlePath(ofBundleAt: bundlePath) {
                plugInImagePathsByHostBundlePath[hostBundlePath, default: []].append(image.bundleIdentifier)
            } else {
                imagePathsByBundlePath[Self.normalized(bundlePath), default: []].append(image.bundleIdentifier)
            }
        }

        // A node has one child of a name, so of two hosts called the same only the first has a group,
        // and a host called like an image has none; the images left over stay ungrouped.
        var takenNames = listedBundleIdentifiers
        self.hostGroups = plugInImagePathsByHostBundlePath.keys.sorted()
            .compactMap { hostBundlePath in
                let hostName = (hostBundlePath as NSString).lastPathComponent
                guard takenNames.insert(hostName).inserted else { return nil }
                return HostGroup(
                    bundlePath: hostBundlePath,
                    name: hostName,
                    imagePaths: imagePathsByBundlePath[hostBundlePath, default: []] + plugInImagePathsByHostBundlePath[hostBundlePath, default: []]
                )
            }
            .sorted { Self.isOrderedBefore($0.name, $1.name) }
        self.imagePaths = orderedImages.map(\.bundleIdentifier)
        let groupedImagePaths = Set(hostGroups.flatMap(\.imagePaths))
        self.ungroupedImagePaths = imagePaths.filter { !groupedImagePaths.contains($0) }
    }

    /// The arrangement as a tree under a root named `name`, in display order.
    func rootNode(named name: String) -> RuntimeImageNode {
        let rootNode = RuntimeImageNode(name, preservesChildOrder: true)
        for imagePath in ungroupedImagePaths where imagePath == Self.kernelBundleIdentifier {
            rootNode.child(named: imagePath, explicitPath: imagePath)
        }
        for hostGroup in hostGroups {
            let hostNode = rootNode.child(named: hostGroup.name, explicitPath: hostGroup.bundlePath, preservesChildOrder: true)
            for imagePath in hostGroup.imagePaths {
                hostNode.child(named: imagePath, explicitPath: imagePath)
            }
        }
        for imagePath in ungroupedImagePaths where imagePath != Self.kernelBundleIdentifier {
            // A bundle identifier is its own last component; a file is a row of its name alone.
            rootNode.child(named: (imagePath as NSString).lastPathComponent, explicitPath: imagePath)
        }
        return rootNode
    }

    /// The outermost `.kext` that contains the bundle at `bundlePath`, or `nil` when none does.
    static func hostBundlePath(ofBundleAt bundlePath: String) -> String? {
        let pathComponents = bundlePath.split(separator: "/")
        guard let hostIndex = pathComponents.firstIndex(where: { ($0 as NSString).pathExtension.lowercased() == "kext" }),
              hostIndex < pathComponents.index(before: pathComponents.endIndex) else {
            return nil
        }
        return "/" + pathComponents[...hostIndex].joined(separator: "/")
    }

    /// The order of names in the list: the kernel first, then as the Finder sorts them.
    static func isOrderedBefore(_ leftName: String, _ rightName: String) -> Bool {
        if leftName == rightName { return false }
        if leftName == kernelBundleIdentifier { return true }
        if rightName == kernelBundleIdentifier { return false }
        return leftName.localizedStandardCompare(rightName) == .orderedAscending
    }

    /// `bundlePath` spelled as `hostBundlePath(ofBundleAt:)` spells a host's.
    private static func normalized(_ bundlePath: String) -> String {
        "/" + bundlePath.split(separator: "/").joined(separator: "/")
    }
}
