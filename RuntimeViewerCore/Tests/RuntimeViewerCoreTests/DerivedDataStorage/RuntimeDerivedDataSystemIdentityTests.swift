import Foundation
import MachOKit
import Testing
@testable import RuntimeViewerCore

@Suite("RuntimeDerivedDataSystemIdentity")
struct RuntimeDerivedDataSystemIdentityTests {
    // MARK: - ExclaveKit DerivedData System Identities

    @Test("fileCache(_:) builds a valid file-cache identity for every ExclaveKit platform")
    func fileCacheIdentityForAllExclaveKitPlatforms() throws {
        let cases: [(machOPlatform: MachOKit.Platform, expectedPlatform: RuntimeDerivedDataSystemIdentity.Platform, version: String)] = [
            (.macOSExclaveKit, .macOSExclaveKit, "27.0"),
            (.iOSExclaveKit, .iOSExclaveKit, "26.5"),
            (.tvOSExclaveKit, .tvOSExclaveKit, "26.5"),
            (.watchOSExclaveKit, .watchOSExclaveKit, "26.5"),
            (.visionOSExclaveKit, .visionOSExclaveKit, "26.5"),
        ]

        for platformCase in cases {
            let sharedCacheUUID = UUID()
            let filePlatform = RuntimeFile.Platform(
                name: RuntimeFile.Platform.name(of: platformCase.machOPlatform),
                version: platformCase.version
            )
            let summary = RuntimeDyldSharedCacheSummary(
                mainFileURL: URL(fileURLWithPath: "/tmp/\(platformCase.expectedPlatform.rawValue)/dyld_shared_cache_arm64e"),
                platform: filePlatform,
                architecture: "arm64e",
                uuid: sharedCacheUUID
            )

            let mappedPlatform = try #require(RuntimeDerivedDataSystemIdentity.Platform(platformCase.machOPlatform))
            #expect(mappedPlatform == platformCase.expectedPlatform)

            let identity = try #require(RuntimeDerivedDataSystemIdentity.fileCache(summary))
            #expect(identity.platform == platformCase.expectedPlatform)
            #expect(identity.operatingSystemVersion == platformCase.version)
            #expect(identity.operatingSystemBuild.isEmpty)
            #expect(identity.sharedCacheUUID == sharedCacheUUID)
            #expect(identity.isFileCache)
            #expect(
                identity.directoryName == "File-\(platformCase.expectedPlatform.rawValue)-\(platformCase.version)-\(sharedCacheUUID.uuidString)"
            )
            #expect(RuntimeDerivedDataSystemIdentity.isFileCacheDirectory(named: identity.directoryName))
            #expect(RuntimeDerivedDataSystemIdentity.operatingSystemBuild(ofDirectoryNamed: identity.directoryName) == nil)
        }
    }

    @Test("ExclaveCore platforms do not produce dyld shared cache derived-data identities")
    func exclaveCorePlatformsHaveNoFileCacheIdentity() {
        let exclaveCorePlatforms: [MachOKit.Platform] = [
            .macOSExclaveCore,
            .iOSExclaveCore,
            .tvOSExclaveCore,
            .watchOSExclaveCore,
            .visionOSExclaveCore,
        ]

        for machOPlatform in exclaveCorePlatforms {
            #expect(RuntimeDerivedDataSystemIdentity.Platform(machOPlatform) == nil)
            let summary = RuntimeDyldSharedCacheSummary(
                mainFileURL: URL(fileURLWithPath: "/tmp/exclavecore"),
                platform: RuntimeFile.Platform(name: RuntimeFile.Platform.name(of: machOPlatform), version: "26.5"),
                architecture: "arm64e",
                uuid: UUID()
            )
            #expect(RuntimeDerivedDataSystemIdentity.fileCache(summary) == nil)
        }
    }

    @Test("isThisMacsOwn includes macOSExclaveKit and excludes non-macOS ExclaveKit platforms")
    func isThisMacsOwnIncludesOnlyMacOSExclaveKit() {
        #expect(RuntimeDerivedDataSystemIdentity.Platform.macOS.isThisMacsOwn)
        #expect(RuntimeDerivedDataSystemIdentity.Platform.macCatalyst.isThisMacsOwn)
        #expect(RuntimeDerivedDataSystemIdentity.Platform.driverKit.isThisMacsOwn)
        #expect(RuntimeDerivedDataSystemIdentity.Platform.macOSExclaveKit.isThisMacsOwn)

        #expect(!RuntimeDerivedDataSystemIdentity.Platform.iOSExclaveKit.isThisMacsOwn)
        #expect(!RuntimeDerivedDataSystemIdentity.Platform.tvOSExclaveKit.isThisMacsOwn)
        #expect(!RuntimeDerivedDataSystemIdentity.Platform.watchOSExclaveKit.isThisMacsOwn)
        #expect(!RuntimeDerivedDataSystemIdentity.Platform.visionOSExclaveKit.isThisMacsOwn)
    }

    @Test("macOSExclaveKit system directory names round-trip their build, while non-macOS ExclaveKit directories do not")
    func operatingSystemBuildParsingForExclaveKitDirectories() {
        let sharedCacheUUID = DerivedDataTestIdentities.sharedCacheUUID
        let macOSExclaveKitIdentity = RuntimeDerivedDataSystemIdentity(
            platform: .macOSExclaveKit,
            operatingSystemVersion: "27.0",
            operatingSystemBuild: "26A428",
            sharedCacheUUID: sharedCacheUUID
        )
        #expect(macOSExclaveKitIdentity.directoryName == "macOSExclaveKit-27.0-26A428-\(sharedCacheUUID.uuidString)")
        #expect(RuntimeDerivedDataSystemIdentity.operatingSystemBuild(ofDirectoryNamed: macOSExclaveKitIdentity.directoryName) == "26A428")

        let externalPlatforms: [RuntimeDerivedDataSystemIdentity.Platform] = [
            .iOSExclaveKit,
            .tvOSExclaveKit,
            .watchOSExclaveKit,
            .visionOSExclaveKit,
        ]
        for externalPlatform in externalPlatforms {
            let externalIdentity = RuntimeDerivedDataSystemIdentity(
                platform: externalPlatform,
                operatingSystemVersion: "26.5",
                operatingSystemBuild: "23F84",
                sharedCacheUUID: sharedCacheUUID
            )
            #expect(RuntimeDerivedDataSystemIdentity.operatingSystemBuild(ofDirectoryNamed: externalIdentity.directoryName) == nil)
        }
    }

    @Test("Derived data maintenance keeps current-build macOSExclaveKit and offline File-iOSExclaveKit caches while removing stale macOSExclaveKit builds")
    func maintenanceHandlesExclaveKitDirectories() throws {
        let testDirectory = try DerivedDataTestDirectory()
        let rootURL = testDirectory.location().rootURL
        let fileManager = FileManager.default
        let currentSystem = DerivedDataTestIdentities.system
        let producerDirectoryName = DerivedDataTestIdentities.producer.directoryName

        let currentExclaveKit = RuntimeDerivedDataSystemIdentity(
            platform: .macOSExclaveKit,
            operatingSystemVersion: currentSystem.operatingSystemVersion,
            operatingSystemBuild: currentSystem.operatingSystemBuild,
            sharedCacheUUID: UUID()
        )
        let staleExclaveKit = RuntimeDerivedDataSystemIdentity(
            platform: .macOSExclaveKit,
            operatingSystemVersion: "27.0",
            operatingSystemBuild: "26A100a",
            sharedCacheUUID: UUID()
        )
        let offlineExclaveKitURL = rootURL.appendingPathComponent("File-iOSExclaveKit-26.5-\(UUID().uuidString)", isDirectory: true)

        for directoryURL in [
            rootURL.appendingPathComponent(currentSystem.directoryName, isDirectory: true),
            rootURL.appendingPathComponent(currentExclaveKit.directoryName, isDirectory: true),
            rootURL.appendingPathComponent(staleExclaveKit.directoryName, isDirectory: true),
            offlineExclaveKitURL,
        ] {
            let producerURL = directoryURL.appendingPathComponent(producerDirectoryName, isDirectory: true)
            try fileManager.createDirectory(at: producerURL, withIntermediateDirectories: true)
            let lastUsedURL = producerURL.appendingPathComponent("LastUsed")
            fileManager.createFile(atPath: lastUsedURL.path, contents: nil)
        }

        RuntimeDerivedDataMaintenance.cleanUp(
            rootURL: rootURL,
            currentSystemDirectoryName: currentSystem.directoryName,
            currentOperatingSystemBuild: currentSystem.operatingSystemBuild,
            currentProducerDirectoryName: producerDirectoryName,
            now: Date(),
            isProcessRunning: { _ in false }
        )

        #expect(fileManager.fileExists(atPath: rootURL.appendingPathComponent(currentExclaveKit.directoryName).path))
        #expect(!fileManager.fileExists(atPath: rootURL.appendingPathComponent(staleExclaveKit.directoryName).path))
        #expect(fileManager.fileExists(atPath: offlineExclaveKitURL.path))
    }

    // MARK: - RuntimeFile.Platform Exclave Names & Display Names

    private static let allExclavePlatformExpectations: [(platform: MachOKit.Platform, name: String, displayName: String)] = [
        (.macOSExclaveCore, "macOSExclaveCore", "macOS ExclaveCore"),
        (.macOSExclaveKit, "macOSExclaveKit", "macOS ExclaveKit"),
        (.iOSExclaveCore, "iOSExclaveCore", "iOS ExclaveCore"),
        (.iOSExclaveKit, "iOSExclaveKit", "iOS ExclaveKit"),
        (.tvOSExclaveCore, "tvOSExclaveCore", "tvOS ExclaveCore"),
        (.tvOSExclaveKit, "tvOSExclaveKit", "tvOS ExclaveKit"),
        (.watchOSExclaveCore, "watchOSExclaveCore", "watchOS ExclaveCore"),
        (.watchOSExclaveKit, "watchOSExclaveKit", "watchOS ExclaveKit"),
        (.visionOSExclaveCore, "visionOSExclaveCore", "visionOS ExclaveCore"),
        (.visionOSExclaveKit, "visionOSExclaveKit", "visionOS ExclaveKit"),
    ]

    @Test("RuntimeFile.Platform maps all ten Exclave platforms to canonical names and readable display names")
    func runtimeFilePlatformNamesAndDisplayNamesForAllExclavePlatforms() throws {
        let testDirectory = try DerivedDataTestDirectory()

        for expectation in Self.allExclavePlatformExpectations {
            let platformName = RuntimeFile.Platform.name(of: expectation.platform)
            #expect(platformName == expectation.name)
            #expect(RuntimeFile.name(of: expectation.platform) == expectation.name)
            #expect(RuntimeFile.Platform.displayName(for: platformName) == expectation.displayName)
            #expect(RuntimeFile.Platform(name: platformName, version: "26.5").displayName == expectation.displayName)

            let machOFileURL = testDirectory.url.appendingPathComponent("\(expectation.name).dylib")
            try Self.writeHeaderOnlyMachO(platform: expectation.platform, to: machOFileURL)
            let machOFile = try MachOFile(url: machOFileURL)
            let detectedPlatform = try #require(RuntimeFile.platform(of: machOFile))
            #expect(detectedPlatform.name == expectation.name)
            #expect(detectedPlatform.displayName == expectation.displayName)
            #expect(detectedPlatform.version == "26.5")
        }
    }

    // MARK: - RuntimeTypeNames Exclave Guard

    @Test("RuntimeTypeNames.platformName(of:) returns nil for all ten Exclave platforms without triggering SDK indexing")
    func runtimeTypeNamesReturnsNilForAllExclavePlatforms() throws {
        #expect(!RuntimeTypeNames.isEnabledInThisProcess)
        let testDirectory = try DerivedDataTestDirectory()

        for expectation in Self.allExclavePlatformExpectations {
            #expect(RuntimeTypeNames.platformName(for: expectation.platform) == nil)

            let machOFileURL = testDirectory.url.appendingPathComponent("type-names-\(expectation.name).dylib")
            try Self.writeHeaderOnlyMachO(platform: expectation.platform, to: machOFileURL)
            let machOFile = try MachOFile(url: machOFileURL)
            #expect(RuntimeTypeNames.platformName(of: machOFile) == nil)
        }

        // Sanity check that the synthetic header helper yields a real SDK platform for macOS.
        let macOSFileURL = testDirectory.url.appendingPathComponent("type-names-macOS.dylib")
        try Self.writeHeaderOnlyMachO(platform: .macOS, to: macOSFileURL)
        let macOSFile = try MachOFile(url: macOSFileURL)
        #expect(RuntimeTypeNames.platformName(of: macOSFile) == "macosx")
    }

    // MARK: - Synthetic Mach-O Fixture

    private static func writeHeaderOnlyMachO(platform: MachOKit.Platform, to fileURL: URL) throws {
        let buildVersionWords: [UInt32] = [
            0x0000_0032,         // LC_BUILD_VERSION
            24,                  // cmdsize (six 32-bit words, ntools == 0)
            platform.rawValue,   // platform
            0x001A_0000,         // minos (26.0.0)
            0x001A_0500,         // sdk (26.5.0)
            0,                   // ntools
        ]
        var loadCommandsData = Data()
        for word in buildVersionWords {
            withUnsafeBytes(of: word.littleEndian) { loadCommandsData.append(contentsOf: $0) }
        }

        let headerWords: [UInt32] = [
            0xFEED_FACF,                 // MH_MAGIC_64
            0x0100_000C,                 // CPU_TYPE_ARM64
            2,                           // CPU_SUBTYPE_ARM64E
            0x0000_0006,                 // MH_DYLIB
            1,                           // ncmds
            UInt32(loadCommandsData.count), // sizeofcmds
            0,                           // flags
            0,                           // reserved
        ]
        var machOData = Data()
        for word in headerWords {
            withUnsafeBytes(of: word.littleEndian) { machOData.append(contentsOf: $0) }
        }
        machOData.append(loadCommandsData)
        machOData.append(Data(count: 4096 - machOData.count))
        try machOData.write(to: fileURL)
    }
}
