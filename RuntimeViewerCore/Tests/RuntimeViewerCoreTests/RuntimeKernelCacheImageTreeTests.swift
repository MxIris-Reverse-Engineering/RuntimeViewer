import Foundation
import Testing
@testable import RuntimeViewerCore

/// How the images of a kernelcache are arranged in the image list (proposal
/// `kernelcache-plugin-kext-groups`): plug-in kernel extensions under the one that contains them, by
/// the paths the kernelcache records.
@Suite("RuntimeKernelCacheImageTree")
struct RuntimeKernelCacheImageTreeTests {
    private typealias Image = RuntimeKernelCacheImageTree.Image

    private static let extensionsDirectory = "/System/Library/Extensions"

    private static let kernel = Image(bundleIdentifier: "com.apple.kernel", bundlePath: nil)
    private static let audio = Image(bundleIdentifier: "com.apple.driver.AppleAVD", bundlePath: "\(extensionsDirectory)/AppleAVD.kext")
    private static let pthread = Image(bundleIdentifier: "com.apple.kec.pthread", bundlePath: "/System/KernelKit/System/Library/Extensions/pthread.kext")
    private static let usbHost = Image(bundleIdentifier: "com.apple.iokit.IOUSBHostFamily", bundlePath: "\(extensionsDirectory)/IOUSBHostFamily.kext")
    private static let usbHub = Image(bundleIdentifier: "com.apple.driver.usb.AppleUSBHub", bundlePath: "\(extensionsDirectory)/IOUSBHostFamily.kext/Contents/PlugIns/AppleUSBHub.kext")
    private static let usbRecovery = Image(bundleIdentifier: "com.apple.driver.usb.AppleUSBRecoveryHost", bundlePath: "\(extensionsDirectory)/IOUSBHostFamily.kext/Contents/PlugIns/AppleUSBRecoveryHost.kext")
    /// Its host has no code, so the kernelcache holds no image of the host.
    private static let storage = Image(bundleIdentifier: "com.apple.driver.AppleUSBTDM", bundlePath: "\(extensionsDirectory)/AppleStorageDrivers.kext/Contents/PlugIns/AppleUSBTDM.kext")

    private static let images = [usbRecovery, audio, usbHost, pthread, storage, usbHub, kernel]

    /// The tree below the root as indented names, one line for each row of the sidebar.
    private func outline(of rootNode: RuntimeImageNode) -> [String] {
        func lines(of node: RuntimeImageNode, depth: Int) -> [String] {
            node.displayOrderedChildren.flatMap { child in
                [String(repeating: "  ", count: depth) + child.name] + lines(of: child, depth: depth + 1)
            }
        }
        return lines(of: rootNode, depth: 0)
    }

    private func leafPaths(of rootNode: RuntimeImageNode) -> [String] {
        rootNode.children.flatMap { $0.isLeaf ? [$0.path] : leafPaths(of: $0) }
    }

    @Test("the kernel comes first, then each host with its own image ahead of its plug-ins, then every other image")
    func arrangement() {
        let rootNode = RuntimeKernelCacheImageTree(images: Self.images).rootNode(named: "Kernel Cache")

        #expect(rootNode.name == "Kernel Cache")
        #expect(outline(of: rootNode) == [
            "com.apple.kernel",
            "AppleStorageDrivers.kext",
            "  com.apple.driver.AppleUSBTDM",
            "IOUSBHostFamily.kext",
            "  com.apple.iokit.IOUSBHostFamily",
            "  com.apple.driver.usb.AppleUSBHub",
            "  com.apple.driver.usb.AppleUSBRecoveryHost",
            "com.apple.driver.AppleAVD",
            "com.apple.kec.pthread",
        ])
    }

    @Test("a host's row stands for the bundle on disk, and an image's for its bundle identifier wherever it is")
    func nodePaths() throws {
        let rootNode = RuntimeKernelCacheImageTree(images: Self.images).rootNode(named: "Kernel Cache")

        let hostNode = try #require(rootNode.children.first { $0.name == "IOUSBHostFamily.kext" })
        #expect(hostNode.path == "/System/Library/Extensions/IOUSBHostFamily.kext")
        #expect(leafPaths(of: hostNode) == [Self.usbHost, Self.usbHub, Self.usbRecovery].map(\.bundleIdentifier))
        #expect(hostNode.children.allSatisfy { $0.name == $0.path })
    }

    @Test("without paths the images are one list with the kernel first")
    func withoutPaths() {
        let images = Self.images.map { Image(bundleIdentifier: $0.bundleIdentifier, bundlePath: nil) }
        let imageTree = RuntimeKernelCacheImageTree(images: images)

        #expect(outline(of: imageTree.rootNode(named: "Kernel Cache")) == [
            "com.apple.kernel",
            "com.apple.driver.AppleAVD",
            "com.apple.driver.AppleUSBTDM",
            "com.apple.driver.usb.AppleUSBHub",
            "com.apple.driver.usb.AppleUSBRecoveryHost",
            "com.apple.iokit.IOUSBHostFamily",
            "com.apple.kec.pthread",
        ])
    }

    @Test("the flat list of images does not depend on the paths")
    func imagePaths() {
        let imagePathsWithoutPaths = RuntimeKernelCacheImageTree(
            images: Self.images.map { Image(bundleIdentifier: $0.bundleIdentifier, bundlePath: nil) }
        ).imagePaths

        #expect(RuntimeKernelCacheImageTree(images: Self.images).imagePaths == imagePathsWithoutPaths)
        #expect(imagePathsWithoutPaths.first == "com.apple.kernel")
        #expect(imagePathsWithoutPaths.count == Self.images.count)
    }

    @Test("an identifier listed twice is one image")
    func repeatedIdentifier() {
        let imageTree = RuntimeKernelCacheImageTree(images: Self.images + [Self.audio, Self.usbHub])

        #expect(imageTree.imagePaths.count == Self.images.count)
        #expect(leafPaths(of: imageTree.rootNode(named: "Kernel Cache")).count == Self.images.count)
    }

    @Test("of two hosts with one name, the first by path has the group, and no image is lost or listed twice")
    func hostsWithOneName() {
        let otherHost = Image(bundleIdentifier: "com.example.IOUSBHostFamily", bundlePath: "/Library/Extensions/IOUSBHostFamily.kext")
        let otherPlugIn = Image(bundleIdentifier: "com.example.PlugIn", bundlePath: "/Library/Extensions/IOUSBHostFamily.kext/Contents/PlugIns/PlugIn.kext")
        let images = [Self.kernel, Self.usbHost, Self.usbHub, otherHost, otherPlugIn]
        let rootNode = RuntimeKernelCacheImageTree(images: images).rootNode(named: "Kernel Cache")

        #expect(outline(of: rootNode) == [
            "com.apple.kernel",
            "IOUSBHostFamily.kext",
            "  com.example.IOUSBHostFamily",
            "  com.example.PlugIn",
            "com.apple.driver.usb.AppleUSBHub",
            "com.apple.iokit.IOUSBHostFamily",
        ])
        #expect(leafPaths(of: rootNode).sorted() == images.map(\.bundleIdentifier).sorted())
    }

    @Test("a host named like an image has no group, so neither the image nor what is in the host is lost")
    func hostNamedLikeAnImage() {
        let image = Image(bundleIdentifier: "com.example.driver.kext", bundlePath: "/Library/Extensions/Example.kext")
        let host = Image(bundleIdentifier: "com.example.Host", bundlePath: "/Library/Extensions/com.example.driver.kext")
        let plugIn = Image(bundleIdentifier: "com.example.PlugIn", bundlePath: "/Library/Extensions/com.example.driver.kext/Contents/PlugIns/PlugIn.kext")
        let rootNode = RuntimeKernelCacheImageTree(images: [Self.kernel, image, host, plugIn]).rootNode(named: "Kernel Cache")

        #expect(outline(of: rootNode) == ["com.apple.kernel", "com.example.driver.kext", "com.example.Host", "com.example.PlugIn"])
        #expect(leafPaths(of: rootNode) == outline(of: rootNode))
    }

    /// A compressed kernelcache can hold a lone kernel, whose one image goes by the path of the
    /// unpacked file.
    @Test("an image that goes by a path is one row, named after its file")
    func imageNamedByPath() throws {
        let unpackedKernelPath = "/Users/user/Library/Caches/com.JH.RuntimeViewer/KernelCache/0123abcd.macho"
        let imageTree = RuntimeKernelCacheImageTree(images: [Image(bundleIdentifier: unpackedKernelPath, bundlePath: nil)])
        let imageNode = try #require(imageTree.rootNode(named: "kernelcache").children.first)

        #expect(imageTree.imagePaths == [unpackedKernelPath])
        #expect(imageNode.isLeaf)
        #expect(imageNode.name == "0123abcd.macho")
        #expect(imageNode.path == unpackedKernelPath)
    }

    @Test("the arrangement survives encoding, as the file service sends it to the app")
    func encoding() throws {
        let rootNode = RuntimeKernelCacheImageTree(images: Self.images).rootNode(named: "Kernel Cache")
        let decodedRootNode = try JSONDecoder().decode(RuntimeImageNode.self, from: JSONEncoder().encode(rootNode))

        #expect(outline(of: decodedRootNode) == outline(of: rootNode))
        #expect(leafPaths(of: decodedRootNode) == leafPaths(of: rootNode))
        #expect(decodedRootNode == rootNode)
    }

    @Test("a kernelcache without images gives an empty root")
    func noImages() {
        let imageTree = RuntimeKernelCacheImageTree(images: [])

        #expect(imageTree.imagePaths.isEmpty)
        #expect(imageTree.rootNode(named: "Kernel Cache").children.isEmpty)
    }

    @Test(
        "a bundle's host is the outermost kernel extension that contains it",
        arguments: [
            ("/System/Library/Extensions/IOUSBHostFamily.kext/Contents/PlugIns/AppleUSBHub.kext", "/System/Library/Extensions/IOUSBHostFamily.kext"),
            ("/System/Library/Extensions/System.kext/PlugIns/Libkern.kext", "/System/Library/Extensions/System.kext"),
            ("/System/Library/Extensions/Outer.kext/Contents/PlugIns/Middle.kext/Contents/PlugIns/Inner.kext", "/System/Library/Extensions/Outer.kext"),
            ("/Library/Extensions/Shouting.KEXT/Contents/PlugIns/PlugIn.kext", "/Library/Extensions/Shouting.KEXT"),
            ("/System/Library/Extensions/IOSurface.kext", nil),
            ("/System/Library/Extensions/IOSurface.kext/", nil),
            ("/System/Library/DriverExtensions/Driver.dext", nil),
            ("", nil),
        ] as [(String, String?)]
    )
    func hostBundlePath(bundlePath: String, expectedHostBundlePath: String?) {
        #expect(RuntimeKernelCacheImageTree.hostBundlePath(ofBundleAt: bundlePath) == expectedHostBundlePath)
    }

    @Test("the order puts the kernel first and is a strict weak ordering")
    func order() {
        #expect(!RuntimeKernelCacheImageTree.isOrderedBefore("com.apple.kernel", "com.apple.kernel"))
        #expect(!RuntimeKernelCacheImageTree.isOrderedBefore("com.apple.iokit.IOSurface", "com.apple.iokit.IOSurface"))
        #expect(RuntimeKernelCacheImageTree.isOrderedBefore("com.apple.kernel", "com.apple.driver.AppleSMC"))
        #expect(!RuntimeKernelCacheImageTree.isOrderedBefore("com.apple.driver.AppleSMC", "com.apple.kernel"))
    }
}
