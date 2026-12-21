import Foundation
import Testing
@testable import RuntimeViewerCore
import RuntimeViewerCommunication

@Suite("RuntimeKernelCache")
struct RuntimeKernelCacheTests {
    @Test("isAvailable matches the MachOKernelCache trait")
    func availabilityMatchesTrait() throws {
        #if MachOKernelCache
        #expect(RuntimeKernelCache.isAvailable)
        #else
        #expect(!RuntimeKernelCache.isAvailable)
        #expect(RuntimeKernelCache.mainFileURL() == nil)
        #expect(try RuntimeKernelCache.runtimeFile() == nil)
        #endif
    }

    @Test("RuntimeFile decodes legacy JSON without isKernelExtension as false")
    func runtimeFileDecodesLegacyJSONWithoutIsKernelExtension() throws {
        let file = RuntimeFile(
            url: URL(fileURLWithPath: "/usr/bin/true"),
            content: .machO(slice: nil),
            dependencyCache: nil,
            platform: RuntimeFile.Platform(name: "macOS", version: "27.0"),
            displayName: "true"
        )
        let encoded = try JSONEncoder().encode(file)
        var jsonObject = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        jsonObject.removeValue(forKey: "isKernelExtension")
        let legacyData = try JSONSerialization.data(withJSONObject: jsonObject)
        let decoded = try JSONDecoder().decode(RuntimeFile.self, from: legacyData)
        #expect(decoded.url == file.url)
        #expect(decoded.content == file.content)
        #expect(!decoded.isKernelExtension)
    }

    @Test("RuntimeDerivedData returns nil for kernelCache content and systemKernelCache dependency")
    func derivedDataReturnsNilForKernelCache() {
        let kernelFile = RuntimeFile(
            url: URL(fileURLWithPath: "/tmp/kernelcache"),
            content: .kernelCache,
            dependencyCache: nil,
            platform: nil,
            displayName: RuntimeKernelCache.imageRootNodeName
        )
        #expect(RuntimeDerivedData.systemIdentity(forCacheImagesOf: kernelFile) == nil)

        let pairedKext = RuntimeFile(
            url: URL(fileURLWithPath: "/tmp/Example.kext"),
            content: .bundle,
            dependencyCache: .systemKernelCache,
            platform: RuntimeFile.Platform(name: "macOS", version: "27.0"),
            displayName: "Example.kext",
            isKernelExtension: true
        )
        #expect(RuntimeDerivedData.systemIdentity(forCacheImagesOf: pairedKext) == nil)
    }

    @Test("unpackedCacheDirectoryURL returns a valid directory URL")
    func unpackedCacheDirectoryURLIsValid() {
        let url = RuntimeKernelCache.unpackedCacheDirectoryURL()
        #expect(url.isFileURL)
        #expect(!url.path.isEmpty)
    }

    #if MachOKernelCache && os(macOS)
    @Test("host Preboot kernelcache opens lazily, orders com.apple.kernel first, and builds IOSurface C++ section")
    func hostPrebootKernelCacheOpensAndIndexesIOSurface() async throws {
        guard let kernelCacheURL = RuntimeKernelCache.mainFileURL() else {
            return
        }
        #expect(RuntimeKernelCache.isKernelCacheFile(at: kernelCacheURL))

        let file = try #require(try RuntimeKernelCache.runtimeFile(at: kernelCacheURL))
        #expect(file.content == .kernelCache)
        #expect(file.displayName == RuntimeKernelCache.imageRootNodeName)
        #expect(!file.isKernelExtension)

        let engine = try RuntimeEngine(reading: file, source: .kernelCache, engineID: "RuntimeKernelCacheTests.host")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        let imagePaths = await engine.imageList
        #expect(imagePaths.count > 200)
        #expect(imagePaths.first == "com.apple.kernel")
        #expect(imagePaths.contains("com.apple.iokit.IOSurface"))

        let rootNode = try #require(engine.imageNodes.first)
        #expect(rootNode.name == RuntimeKernelCache.imageRootNodeName)
        #expect(rootNode.children.first?.path == "com.apple.kernel")
        let ioSurfaceNode = try #require(rootNode.children.first { $0.name == "com.apple.iokit.IOSurface" })
        #expect(ioSurfaceNode.path == "com.apple.iokit.IOSurface")

        let objects = try await engine.objects(in: "com.apple.iokit.IOSurface", includesCPlusPlusObjects: true)
        let flattened = Self.flattened(objects)
        let surfaceRoot = try #require(flattened.first { $0.name == "IOSurfaceRoot" })
        #expect(surfaceRoot.kind == .cPlusPlus(.class))
        #expect(surfaceRoot.imageName == "com.apple.iokit.IOSurface")
        #expect(flattened.contains { $0.name == "IOSurfaceRoot::MetaClass" })
    }

    @Test("standalone .kext bundle marks isKernelExtension and pairs with systemKernelCache")
    func standaloneKextMarksKernelExtensionAndPairsWithSystemKernelCache() async throws {
        guard RuntimeKernelCache.mainFileURL() != nil else { return }
        let extensionsDirectory = URL(fileURLWithPath: "/System/Library/Extensions", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: extensionsDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        var sampleKextFile: RuntimeFile?
        for entry in entries where entry.pathExtension == "kext" {
            if let inspected = try? RuntimeFile(contentsOf: entry), inspected.isKernelExtension {
                sampleKextFile = inspected
                break
            }
        }
        guard var kextFile = sampleKextFile else { return }
        #expect(kextFile.content == .bundle)
        #expect(kextFile.isKernelExtension)

        kextFile.dependencyCache = .systemKernelCache
        let engine = try RuntimeEngine(reading: kextFile, engineID: "RuntimeKernelCacheTests.kext")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        #expect(engine.imageNodes.count == 2)
        #expect(engine.imageNodes.last?.name == RuntimeKernelCache.imageRootNodeName)
        #expect(await engine.imageList.contains("com.apple.kernel"))
    }

    private static func flattened(_ objects: [RuntimeObject]) -> [RuntimeObject] {
        objects.flatMap { [$0] + flattened($0.children) }
    }
    #endif
}
