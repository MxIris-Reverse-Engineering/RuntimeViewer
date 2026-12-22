import Foundation
import Testing
import MachOKit
@testable import RuntimeViewerCore

/// Whose identity the derived data of an engine reading a file is kept under.
@Suite("File derived data identity")
struct FileDerivedDataIdentityTests {
    private static var hostCacheURL: URL? {
        FullDyldCache.host?.url
    }

    @Test("A cache read from disk is named by its platform, version and UUID, apart from any system")
    func fileCacheIdentity() throws {
        let cacheURL = try #require(Self.hostCacheURL)
        let summary = try RuntimeDyldSharedCacheSummary(contentsOf: cacheURL)

        let identity = try #require(RuntimeDerivedDataSystemIdentity.fileCache(summary))

        #expect(identity.isFileCache)
        #expect(identity.directoryName == "File-macOS-\(identity.operatingSystemVersion)-\(summary.uuid.uuidString)")
        #expect(RuntimeDerivedDataSystemIdentity.isFileCacheDirectory(named: identity.directoryName))
        // The cleanup reads no build out of it, so it never takes it for another system's.
        #expect(RuntimeDerivedDataSystemIdentity.operatingSystemBuild(ofDirectoryNamed: identity.directoryName) == nil)
    }

    @Test("A cache read with its local symbols' names is kept apart from the same cache read without them")
    func fileCacheIdentityWithLocalSymbols() throws {
        func identity(hasUnmappedLocalSymbols: Bool) throws -> RuntimeDerivedDataSystemIdentity {
            let summary = RuntimeDyldSharedCacheSummary(
                mainFileURL: URL(fileURLWithPath: "/caches/dyld_shared_cache_arm64e"),
                platform: RuntimeFile.Platform(name: "iOS", version: "26.0"),
                architecture: "arm64e",
                uuid: try #require(UUID(uuidString: "11111111-2222-3333-4444-555555555555")),
                hasUnmappedLocalSymbols: hasUnmappedLocalSymbols
            )
            return try #require(RuntimeDerivedDataSystemIdentity.fileCache(summary))
        }
        let withoutSymbols = try identity(hasUnmappedLocalSymbols: false)
        let withSymbols = try identity(hasUnmappedLocalSymbols: true)

        #expect(withoutSymbols.directoryName == "File-iOS-26.0-11111111-2222-3333-4444-555555555555")
        #expect(withSymbols.directoryName == "File-iOS-26.0-11111111-2222-3333-4444-555555555555-Symbols")
        #expect(RuntimeDerivedDataSystemIdentity.isFileCacheDirectory(named: withSymbols.directoryName))
        #expect(RuntimeDerivedDataSystemIdentity.operatingSystemBuild(ofDirectoryNamed: withSymbols.directoryName) == nil)
    }

    @Test("A file's cache images are a cache's own, this Mac's when paired with it, and nobody's when read alone")
    func cacheImagesOfAFile() throws {
        let cacheURL = try #require(Self.hostCacheURL)
        let cache = try RuntimeFile(contentsOf: cacheURL)
        var executable = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))

        #expect(RuntimeDerivedData.systemIdentity(forCacheImagesOf: cache)?.isFileCache == true)
        #expect(RuntimeDerivedData.systemIdentity(forCacheImagesOf: executable) == nil)
        executable.dependencyCache = .systemDyldSharedCache
        #expect(RuntimeDerivedData.systemIdentity(forCacheImagesOf: executable) == RuntimeDerivedDataSystemIdentity.current())
        executable.dependencyCache = .dyldSharedCache(cacheURL)
        #expect(RuntimeDerivedData.systemIdentity(forCacheImagesOf: executable)?.isFileCache == true)
    }

    @Test("Without the file service's switch, and outside an application, an engine reading a file keeps nothing")
    func fileStoreIsOffByDefault() throws {
        var executable = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        executable.dependencyCache = .systemDyldSharedCache

        #expect(RuntimeDerivedData.fileStore(for: executable, isSharedCacheImage: { _ in true }) == nil)
    }

    @Test("The host DriverKit shared cache and files paired with it share this Mac's DriverKit system identity")
    func hostDriverKitCacheUsesSystemIdentity() throws {
        let driverKitURL = try #require(RuntimeDriverKitSharedCache.mainFileURL(), "this Mac exposes no DriverKit dyld shared cache")
        let expectedIdentity = try #require(RuntimeDerivedDataSystemIdentity.currentDriverKit(cacheURL: driverKitURL))
        #expect(!expectedIdentity.isFileCache)
        #expect(expectedIdentity.platform == .driverKit)
        #expect(RuntimeDerivedDataSystemIdentity.operatingSystemBuild(ofDirectoryNamed: expectedIdentity.directoryName) == expectedIdentity.operatingSystemBuild)

        let cacheFile = try #require(try RuntimeDriverKitSharedCache.runtimeFile(at: driverKitURL))
        #expect(RuntimeDerivedData.systemIdentity(forCacheImagesOf: cacheFile) == expectedIdentity)

        var executable = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        executable.dependencyCache = .systemDriverKitDyldSharedCache
        #expect(RuntimeDerivedData.systemIdentity(forCacheImagesOf: executable) == expectedIdentity)
    }
}
