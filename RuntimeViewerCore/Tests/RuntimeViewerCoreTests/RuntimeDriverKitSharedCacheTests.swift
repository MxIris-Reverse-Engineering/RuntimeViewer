import Foundation
import Testing
@_spi(Support) import MachOKit
@testable import RuntimeViewerCore

@Suite("RuntimeDriverKitSharedCache")
struct RuntimeDriverKitSharedCacheTests {
    private static let driverKitFrameworkPath = "/System/DriverKit/System/Library/Frameworks/DriverKit.framework/DriverKit"
    private static let driverKitSwiftCorePath = "/System/DriverKit/usr/lib/swift/libswiftCore.dylib"
    private static let sampleDextPath = "/System/Library/DriverExtensions/com.apple.DriverKit-AppleUSBFTDI.dext"

    private static func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuntimeDriverKitSharedCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func writeFakeCacheFile(at url: URL, magic: String = "dyld_v1  arm64e\0") throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(magic.utf8).write(to: url)
    }

    // MARK: - Path location

    @Test("Derives the sibling DriverKit shared cache path from the host Cryptex cache URL")
    func derivesSiblingFromHostCacheURL() throws {
        let root = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let hostCacheURL = root.appendingPathComponent("System/Library/dyld/dyld_shared_cache_arm64e")
        let siblingDriverKitURL = root.appendingPathComponent("System/DriverKit/System/Library/dyld/dyld_shared_cache_arm64e")
        let fallbackDirectory = root.appendingPathComponent("Fallback")
        let fallbackURL = fallbackDirectory.appendingPathComponent("dyld_shared_cache_arm64e")

        try Self.writeFakeCacheFile(at: hostCacheURL)
        try Self.writeFakeCacheFile(at: siblingDriverKitURL)
        try Self.writeFakeCacheFile(at: fallbackURL)

        let located = RuntimeDriverKitSharedCache.mainFileURL(
            hostCacheURL: hostCacheURL,
            candidateDirectories: [fallbackDirectory],
            preferredArchitectures: ["arm64e"],
            fileManager: .default
        )

        #expect(located == siblingDriverKitURL.standardizedFileURL.resolvingSymlinksInPath())
    }

    @Test("Falls back to candidate directories in priority order and respects architecture preference")
    func fallsBackToCandidateDirectoriesAndPreferredArchitecture() throws {
        let root = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let missingDirectory = root.appendingPathComponent("Missing")
        let populatedDirectory = root.appendingPathComponent("Populated")
        let x86URL = populatedDirectory.appendingPathComponent("dyld_shared_cache_x86_64")
        let arm64eURL = populatedDirectory.appendingPathComponent("dyld_shared_cache_arm64e")
        let symbolsURL = populatedDirectory.appendingPathComponent("dyld_shared_cache_arm64e.symbols")
        let subcacheURL = populatedDirectory.appendingPathComponent("dyld_shared_cache_arm64e.01")
        let bogusMainURL = populatedDirectory.appendingPathComponent("dyld_shared_cache_arm64ex1")

        try Self.writeFakeCacheFile(at: x86URL)
        try Self.writeFakeCacheFile(at: arm64eURL)
        try Self.writeFakeCacheFile(at: symbolsURL)
        try Self.writeFakeCacheFile(at: subcacheURL)
        try Self.writeFakeCacheFile(at: bogusMainURL, magic: "not_a_dyld_cache")

        let located = RuntimeDriverKitSharedCache.mainFileURL(
            hostCacheURL: nil,
            candidateDirectories: [missingDirectory, populatedDirectory],
            preferredArchitectures: ["arm64ex1", "arm64e", "x86_64"],
            fileManager: .default
        )

        #expect(located == arm64eURL.standardizedFileURL.resolvingSymlinksInPath())
    }

    @Test("Returns nil when no readable DriverKit shared cache exists")
    func returnsNilWhenAbsent() throws {
        let root = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let located = RuntimeDriverKitSharedCache.mainFileURL(
            hostCacheURL: root.appendingPathComponent("System/Library/dyld/dyld_shared_cache_arm64e"),
            candidateDirectories: [root.appendingPathComponent("Empty")],
            preferredArchitectures: ["arm64e"],
            fileManager: .default
        )

        #expect(located == nil)
    }

    // MARK: - Display name formatting

    @Test("Platform displayName formats internal platform names for users")
    func platformDisplayNames() {
        #expect(RuntimeFile.Platform(name: "driverKit", version: "27.2").displayName == "DriverKit")
        #expect(RuntimeFile.Platform(name: "macCatalyst", version: "27.2").displayName == "Mac Catalyst")
        #expect(RuntimeFile.Platform(name: "iOSSimulator", version: "27.2").displayName == "iOS Simulator")
        #expect(RuntimeFile.Platform(name: "macOS", version: "27.2").displayName == "macOS")
    }

    // MARK: - Live host DriverKit cache

    @Test("Locating the host DriverKit shared cache resolves dyld_shared_cache_file_path() without reopening the macOS shared cache")
    func mainFileURLIsCachedWithoutReopeningHostSharedCache() throws {
        #if os(macOS) || targetEnvironment(macCatalyst)
        let hostCacheURL = try #require(RuntimeDriverKitSharedCache.hostDyldSharedCacheFileURL())
        #expect(hostCacheURL.lastPathComponent.hasPrefix("dyld_shared_cache_"))
        #endif

        let first = RuntimeDriverKitSharedCache.mainFileURL()
        let started = ContinuousClock.now
        for _ in 0 ..< 1_000 {
            #expect(RuntimeDriverKitSharedCache.mainFileURL() == first)
        }
        let elapsed = ContinuousClock.now - started
        // Cached process-wide: 1,000 calls must finish in microseconds rather
        // than opening and mapping ~82 macOS dyld subcache files per call.
        #expect(elapsed < .milliseconds(5), "1,000 mainFileURL() calls took \(elapsed)")
    }

    @Test("Reads this Mac's DriverKit shared cache, lists its images, and indexes C++ and Swift objects")
    func readsHostDriverKitSharedCache() async throws {
        let mainFileURL = try #require(RuntimeDriverKitSharedCache.mainFileURL(), "this Mac exposes no DriverKit dyld shared cache")

        let inspectedExternalFile = try RuntimeFile(contentsOf: mainFileURL)
        #expect(inspectedExternalFile.content == .dyldSharedCache)
        #expect(inspectedExternalFile.platform?.name == "driverKit")
        #expect(inspectedExternalFile.displayName.hasPrefix("DriverKit "))

        let systemFile = try #require(try RuntimeDriverKitSharedCache.runtimeFile(at: mainFileURL))
        #expect(systemFile.displayName == RuntimeDriverKitSharedCache.imageRootNodeName)

        let engine = try RuntimeEngine(reading: systemFile, source: .driverKitCache, engineID: "RuntimeDriverKitSharedCacheTests.host")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        let imageList = await engine.imageList
        #expect(imageList.contains(Self.driverKitFrameworkPath))
        #expect(imageList.contains(Self.driverKitSwiftCorePath))
        #expect(engine.imageNodes.map(\.name) == [RuntimeDriverKitSharedCache.imageRootNodeName])

        let driverKitObjects = try await engine.objects(in: Self.driverKitFrameworkPath, includesCPlusPlusObjects: true)
        #expect(!driverKitObjects.isEmpty)
        #expect(driverKitObjects.contains {
            if case .cPlusPlus = $0.kind { return true }
            return false
        })

        let swiftCoreObjects = try await engine.objects(in: Self.driverKitSwiftCorePath)
        #expect(!swiftCoreObjects.isEmpty)
    }

    @Test("A .dext paired with .systemDriverKitDyldSharedCache resolves dependencies against the shared host opening")
    func dextPairedWithHostDriverKitCache() async throws {
        guard FileManager.default.fileExists(atPath: Self.sampleDextPath),
              let sharedDriverKitCache = RuntimeDriverKitSharedCache.cachedHost
        else { return }

        var dextFile = try RuntimeFile(contentsOf: URL(fileURLWithPath: Self.sampleDextPath))
        #expect(dextFile.platform?.name == "driverKit")
        dextFile.dependencyCache = .systemDriverKitDyldSharedCache

        let catalog = try RuntimeFileImageCatalog(file: dextFile)
        #expect(catalog.rootNodes().map(\.name) == [dextFile.displayName, RuntimeDriverKitSharedCache.imageRootNodeName])

        let driverKitMachO = try #require(catalog.machO(forImagePath: Self.driverKitFrameworkPath))
        #expect(driverKitMachO._cachedFullCache === sharedDriverKitCache)

        let engine = try RuntimeEngine(reading: dextFile, engineID: "RuntimeDriverKitSharedCacheTests.dext")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        let mainExecutablePath = catalog.mainExecutablePath()
        let dependencies = try await engine.dependencies(for: mainExecutablePath, ancestorRpaths: [], mainExecutablePath: mainExecutablePath)
        #expect(dependencies.contains { $0.resolvedPath == Self.driverKitFrameworkPath })
        #expect(await engine.canOpenImage(at: Self.driverKitFrameworkPath))
    }
}
