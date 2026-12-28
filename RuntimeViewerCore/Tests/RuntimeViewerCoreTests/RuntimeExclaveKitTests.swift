import Foundation
import Testing
@testable import RuntimeViewerCore

@Suite("RuntimeExclaveKit")
struct RuntimeExclaveKitTests {
    @Test("isAvailable matches the MachOExclaveKit trait and private module availability")
    func availabilityMatchesTrait() {
        #if canImport(MachOExclaveKit)
        let linksExclaveKit = true
        #else
        let linksExclaveKit = false
        #endif
        #if canImport(MachOExclaveKitTestingSupport)
        let linksExclaveKitTestingSupport = true
        #else
        let linksExclaveKitTestingSupport = false
        #endif
        #if MachOExclaveKit
        let traitIsOn = true
        #else
        let traitIsOn = false
        #endif
        #expect(RuntimeExclaveKit.isAvailable == traitIsOn)
        #expect(RuntimeExclaveKit.isAvailable == linksExclaveKit)
        #expect(RuntimeExclaveKit.isAvailable == linksExclaveKitTestingSupport)
    }

    @Test("imageRootNodeName and unpackedBundleCacheDirectoryURL return valid values")
    func constantsAndCacheDirectoryAreValid() {
        #expect(RuntimeExclaveKit.imageRootNodeName == "ExclaveKit Cache")
        let cacheDirectoryURL = RuntimeExclaveKit.unpackedBundleCacheDirectoryURL()
        #expect(cacheDirectoryURL.isFileURL)
        #expect(!cacheDirectoryURL.path.isEmpty)
        #expect(
            cacheDirectoryURL.lastPathComponent == "ExclaveBundles"
                || cacheDirectoryURL.lastPathComponent == "MachOExclaveKit"
        )
    }

    #if MachOExclaveKit
    @Test("hostCacheURL(rootURL:fileManager:) locates a simulated host cache and returns nil for an empty directory")
    func hostCacheURLFromRootLocatesSimulatedCache() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        #expect(RuntimeExclaveKit.hostCacheURL(rootURL: temporaryDirectory) == nil)

        let cacheFileURL = temporaryDirectory
            .appendingPathComponent("System/Library/dyld/dyld_shared_cache_arm64e", isDirectory: false)
        try Self.writePlaceholderSharedCacheFile(at: cacheFileURL)

        let locatedURL = try #require(RuntimeExclaveKit.hostCacheURL(rootURL: temporaryDirectory))
        #expect(locatedURL.standardizedFileURL == cacheFileURL.standardizedFileURL)
    }

    @Test("locateSiblingCacheURL pairs nested frameworks with their volume's ExclaveKit shared cache")
    func locateSiblingCacheURLFindsVolumeCache() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let unrelatedDirectory = temporaryDirectory.appendingPathComponent("Unrelated", isDirectory: true)
        try FileManager.default.createDirectory(at: unrelatedDirectory, withIntermediateDirectories: true)
        #expect(RuntimeExclaveKit.locateSiblingCacheURL(for: unrelatedDirectory) == nil)

        let volumeRoot = temporaryDirectory.appendingPathComponent("ExclaveOSVolume", isDirectory: true)
        let sharedCacheURL = volumeRoot
            .appendingPathComponent("System/ExclaveKit/System/Library/dyld/dyld_shared_cache_arm64e", isDirectory: false)
        try Self.writePlaceholderSharedCacheFile(at: sharedCacheURL)

        let frameworkBinaryURL = volumeRoot
            .appendingPathComponent("System/ExclaveKit/System/Library/Frameworks/Sample.framework/Sample", isDirectory: false)
        try FileManager.default.createDirectory(at: frameworkBinaryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 64).write(to: frameworkBinaryURL)

        let locatedFromFramework = try #require(RuntimeExclaveKit.locateSiblingCacheURL(for: frameworkBinaryURL))
        #expect(locatedFromFramework.standardizedFileURL == sharedCacheURL.standardizedFileURL)

        let locatedFromVolumeRoot = try #require(RuntimeExclaveKit.locateSiblingCacheURL(for: volumeRoot))
        #expect(locatedFromVolumeRoot.standardizedFileURL == sharedCacheURL.standardizedFileURL)
    }

    @Test("hostRuntimeFile handles nil, non-cache files, and readable dyld shared caches")
    func hostRuntimeFileValidationAndConstruction() throws {
        #expect(try RuntimeExclaveKit.hostRuntimeFile(at: nil) == nil)

        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let plainMachOURL = temporaryDirectory.appendingPathComponent("PlainBinary", isDirectory: false)
        try Self.writeMinimalMachO(to: plainMachOURL)
        #expect(throws: RuntimeFileError.unsupportedContent(plainMachOURL)) {
            _ = try RuntimeExclaveKit.hostRuntimeFile(at: plainMachOURL)
        }

        #if os(macOS)
        if let systemCacheURL = RuntimeDriverKitSharedCache.hostDyldSharedCacheFileURL() {
            let hostFile = try #require(try RuntimeExclaveKit.hostRuntimeFile(at: systemCacheURL))
            #expect(hostFile.content == .dyldSharedCache)
            #expect(hostFile.displayName == RuntimeExclaveKit.imageRootNodeName)
            #expect(hostFile.dependencyCache == nil)
            #expect(!hostFile.isKernelExtension)
            #expect(hostFile.isExclaveKitBinary)
        }
        #endif
    }
    #else
    @Test("open-source builds return nil from hostCacheURL, locateSiblingCacheURL, and hostRuntimeFile")
    func openSourceDiscoveryReturnsNil() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let cacheFileURL = temporaryDirectory
            .appendingPathComponent("System/Library/dyld/dyld_shared_cache_arm64e", isDirectory: false)
        try Self.writePlaceholderSharedCacheFile(at: cacheFileURL)

        #expect(RuntimeExclaveKit.hostCacheURL() == nil)
        #expect(RuntimeExclaveKit.hostCacheURL(rootURL: temporaryDirectory) == nil)
        #expect(RuntimeExclaveKit.locateSiblingCacheURL(for: temporaryDirectory) == nil)
        #expect(try RuntimeExclaveKit.hostRuntimeFile() == nil)
        #expect(try RuntimeExclaveKit.hostRuntimeFile(at: cacheFileURL) == nil)
    }
    #endif

    // MARK: - Fixtures

    private static func makeTemporaryDirectory() throws -> URL {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuntimeExclaveKitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        return directoryURL
    }

    private static func writePlaceholderSharedCacheFile(at fileURL: URL) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("dyld_v1  arm64e\0".utf8).write(to: fileURL)
    }

    #if MachOExclaveKit
    private static func writeMinimalMachO(to fileURL: URL) throws {
        let headerWords: [UInt32] = [
            0xFEED_FACF, // MH_MAGIC_64
            0x0100_000C, // CPU_TYPE_ARM64
            2,           // CPU_SUBTYPE_ARM64E
            0x0000_0006, // MH_DYLIB
            0,           // ncmds
            0,           // sizeofcmds
            0,           // flags
            0,           // reserved
        ]
        var machOData = Data()
        for word in headerWords {
            withUnsafeBytes(of: word.littleEndian) { machOData.append(contentsOf: $0) }
        }
        try machOData.write(to: fileURL)
    }
    #endif
}
