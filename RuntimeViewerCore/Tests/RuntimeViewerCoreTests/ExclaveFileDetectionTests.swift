import Foundation
import MachOKit
import Testing
@testable import RuntimeViewerCore
#if MachOExclaveKit
import MachOExclaveKit
import MachOExclaveKitTestingSupport
#endif

@Suite("ExclaveFileDetection")
struct ExclaveFileDetectionTests {
    // MARK: - Shared Behavior (Official & Open-Source)

    @Test("files beginning with the AEA1 magic throw encryptedExclaveArchive with ipsw fw aea guidance")
    func encryptedAppleArchiveMagicThrowsEncryptedExclaveArchive() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let archiveURL = temporaryDirectory.appendingPathComponent("Ap,ExclaveOS.dmg.aea", isDirectory: false)
        try Data([0x41, 0x45, 0x41, 0x31, 0x00, 0x01, 0x02, 0x03]).write(to: archiveURL)
        let standardizedArchiveURL = archiveURL.standardizedFileURL.resolvingSymlinksInPath()

        #expect(RuntimeExclaveKit.isEncryptedAppleArchive(at: archiveURL))
        do {
            _ = try RuntimeFile(contentsOf: archiveURL)
            Issue.record("expected AEA1 file to throw RuntimeFileError.encryptedExclaveArchive")
        } catch let error as RuntimeFileError {
            #expect(error == .encryptedExclaveArchive(standardizedArchiveURL))
            let description = error.localizedDescription
            #expect(description.contains("AEA1"))
            #expect(description.contains("ipsw fw aea"))
        }

        let shortFileURL = temporaryDirectory.appendingPathComponent("short.bin", isDirectory: false)
        try Data([0x41, 0x45, 0x41]).write(to: shortFileURL)
        #expect(!RuntimeExclaveKit.isEncryptedAppleArchive(at: shortFileURL))
        #expect(!RuntimeExclaveKit.isEncryptedAppleArchive(at: temporaryDirectory))

        // Named pipes (FIFO) are rejected without blocking in both official and open-source probes.
        let namedPipeURL = temporaryDirectory.appendingPathComponent("exclave-probe.fifo", isDirectory: false)
        #expect(mkfifo(namedPipeURL.path, 0o600) == 0)
        #expect(!RuntimeExclaveKit.isEncryptedAppleArchive(at: namedPipeURL))
        #if MachOExclaveKit
        #expect(throws: RuntimeFileError.unreadable(namedPipeURL)) {
            _ = try RuntimeExclaveKit.inspectExclaveCoreBundle(at: namedPipeURL)
        }
        #else
        #expect(try RuntimeExclaveKit.inspectExclaveCoreBundle(at: namedPipeURL) == .notExclaveCoreBundle)
        #endif
        let standardizedNamedPipeURL = namedPipeURL.standardizedFileURL.resolvingSymlinksInPath()
        #expect(throws: RuntimeFileError.unsupportedContent(standardizedNamedPipeURL)) {
            _ = try RuntimeFile(contentsOf: namedPipeURL)
        }
    }

    @Test("Mach-O files, bundles, and folders built for ExclaveKit platforms set isExclaveKitBinary while other platforms do not")
    func isExclaveKitBinaryDetectionAcrossPlatformsAndContainers() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let exclaveKitPlatforms: [MachOKit.Platform] = [
            .macOSExclaveKit,
            .iOSExclaveKit,
            .tvOSExclaveKit,
            .watchOSExclaveKit,
            .visionOSExclaveKit,
        ]
        for platform in exclaveKitPlatforms {
            let binaryURL = temporaryDirectory.appendingPathComponent("\(RuntimeFile.Platform.name(of: platform)).dylib")
            try Self.writeHeaderOnlyMachO(platform: platform, to: binaryURL)
            let file = try RuntimeFile(contentsOf: binaryURL)
            #expect(file.content == .machO(slice: nil))
            #expect(file.platform?.isExclaveKit == true)
            #expect(file.isExclaveKitBinary)
            #expect(!file.isKernelExtension)
        }

        let nonExclaveKitPlatforms: [MachOKit.Platform] = [
            .macOS,
            .iOS,
            .driverKit,
            .macOSExclaveCore,
            .iOSExclaveCore,
        ]
        for platform in nonExclaveKitPlatforms {
            let binaryURL = temporaryDirectory.appendingPathComponent("\(RuntimeFile.Platform.name(of: platform)).dylib")
            try Self.writeHeaderOnlyMachO(platform: platform, to: binaryURL)
            let file = try RuntimeFile(contentsOf: binaryURL)
            #expect(file.content == .machO(slice: nil))
            #expect(file.platform?.isExclaveKit == false)
            #expect(!file.isExclaveKitBinary)
        }

        // Bundle whose executable targets macOSExclaveKit.
        let bundleURL = temporaryDirectory.appendingPathComponent("SampleExclaveKit.bundle", isDirectory: true)
        try Self.writePropertyList(
            [
                "CFBundleExecutable": "SampleExclaveKit",
                "CFBundleIdentifier": "com.example.SampleExclaveKit",
                "CFBundlePackageType": "BNDL",
            ],
            to: bundleURL.appendingPathComponent("Contents/Info.plist")
        )
        try Self.writeHeaderOnlyMachO(
            platform: .macOSExclaveKit,
            to: bundleURL.appendingPathComponent("Contents/MacOS/SampleExclaveKit")
        )
        let bundleFile = try RuntimeFile(contentsOf: bundleURL)
        #expect(bundleFile.content == .bundle)
        #expect(bundleFile.platform?.name == "macOSExclaveKit")
        #expect(bundleFile.isExclaveKitBinary)

        // Plain folder whose first Mach-O image targets iOSExclaveKit.
        let folderURL = temporaryDirectory.appendingPathComponent("ExclaveKitFrameworks", isDirectory: true)
        try Self.writeHeaderOnlyMachO(
            platform: .iOSExclaveKit,
            to: folderURL.appendingPathComponent("libSampleExclaveKit.dylib")
        )
        let folderFile = try RuntimeFile(contentsOf: folderURL)
        #expect(folderFile.content == .folder)
        #expect(folderFile.platform?.name == "iOSExclaveKit")
        #expect(folderFile.isExclaveKitBinary)
    }

    @Test("RuntimeFile decodes legacy JSON without isExclaveKitBinary as false and round-trips new Exclave cases")
    func runtimeFileBackwardCompatibleDecodingAndRoundTrip() throws {
        let originalFile = RuntimeFile(
            url: URL(fileURLWithPath: "/usr/bin/true"),
            content: .machO(slice: nil),
            dependencyCache: nil,
            platform: RuntimeFile.Platform(name: "macOS", version: "27.0"),
            displayName: "true"
        )
        let encodedData = try JSONEncoder().encode(originalFile)
        var jsonObject = try #require(try JSONSerialization.jsonObject(with: encodedData) as? [String: Any])
        jsonObject.removeValue(forKey: "isExclaveKitBinary")
        let legacyData = try JSONSerialization.data(withJSONObject: jsonObject)
        let decodedLegacyFile = try JSONDecoder().decode(RuntimeFile.self, from: legacyData)
        #expect(decodedLegacyFile.url == originalFile.url)
        #expect(decodedLegacyFile.content == originalFile.content)
        #expect(!decodedLegacyFile.isExclaveKitBinary)

        let exclaveCoreFile = RuntimeFile(
            url: URL(fileURLWithPath: "/tmp/exclavecore_bundle.t8150.RELEASE.im4p"),
            content: .exclaveCoreBundle,
            dependencyCache: nil,
            platform: nil,
            displayName: "exclavecore_bundle.t8150.RELEASE.im4p"
        )
        let decodedExclaveCoreFile = try JSONDecoder().decode(
            RuntimeFile.self,
            from: try JSONEncoder().encode(exclaveCoreFile)
        )
        #expect(decodedExclaveCoreFile == exclaveCoreFile)

        let pairedExclaveKitFile = RuntimeFile(
            url: URL(fileURLWithPath: "/tmp/DeviceProximityDetection"),
            content: .machO(slice: nil),
            dependencyCache: .systemExclaveKitDyldSharedCache,
            platform: RuntimeFile.Platform(name: "macOSExclaveKit", version: "27.0"),
            displayName: "DeviceProximityDetection",
            isKernelExtension: false,
            isExclaveKitBinary: true
        )
        let decodedPairedFile = try JSONDecoder().decode(
            RuntimeFile.self,
            from: try JSONEncoder().encode(pairedExclaveKitFile)
        )
        #expect(decodedPairedFile == pairedExclaveKitFile)
        #expect(decodedPairedFile.isExclaveKitBinary)
        #expect(decodedPairedFile.dependencyCache == .systemExclaveKitDyldSharedCache)
    }

    @Test("RuntimeDerivedData returns nil for exclaveCoreBundle files")
    func derivedDataReturnsNilForExclaveCoreBundle() {
        let bundleFile = RuntimeFile(
            url: URL(fileURLWithPath: "/tmp/exclavecore_bundle.im4p"),
            content: .exclaveCoreBundle,
            dependencyCache: nil,
            platform: nil,
            displayName: "exclavecore_bundle.im4p"
        )
        #expect(RuntimeDerivedData.systemIdentity(forCacheImagesOf: bundleFile) == nil)
    }

    @Test("unsupportedContent and exclaveSupportUnavailableInThisBuild error descriptions reflect build capabilities")
    func errorDescriptionsReflectBuildCapabilities() {
        let unsupportedError = RuntimeFileError.unsupportedContent(URL(fileURLWithPath: "/tmp/unknown.bin"))
        #expect(unsupportedError.localizedDescription.contains("ExclaveCore") == RuntimeExclaveKit.isAvailable)

        let unavailableError = RuntimeFileError.exclaveSupportUnavailableInThisBuild(
            URL(fileURLWithPath: "/tmp/exclavecore_bundle.im4p")
        )
        #expect(unavailableError.localizedDescription.contains("exclavecore_bundle.im4p"))
        #expect(unavailableError.localizedDescription.lowercased().contains("official"))
    }

    // MARK: - Official Build Detection (`MachOExclaveKit` trait enabled)

    #if MachOExclaveKit
    @Test("official build identifies IM4P(excl), IMG4(excl), and raw BUND Type 3 & Type 4 as exclaveCoreBundle without unpacking")
    func officialBuildDetectsValidExclaveCoreBundlesWithoutUnpacking() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let cacheDirectoryURL = RuntimeExclaveKit.unpackedBundleCacheDirectoryURL()
        let cacheEntriesBefore = (try? FileManager.default.contentsOfDirectory(atPath: cacheDirectoryURL.path)) ?? []

        let fixtures: [(fileName: String, data: Data)] = [
            (
                "exclavecore_bundle.type3.im4p",
                SyntheticExclaveBundleBuilder.makeIM4P(
                    payloadType: "excl",
                    payload: SyntheticExclaveBundleBuilder.makeRawType3BundleStub(additionalBodySize: 64),
                    includeSamplePayloadProperties: true
                )
            ),
            (
                "exclavecore_bundle.type4.im4p",
                SyntheticExclaveBundleBuilder.makeIM4P(
                    payloadType: "excl",
                    payload: SyntheticExclaveBundleBuilder.makeRawType4BundleStub(additionalBodySize: 64),
                    includeSamplePayloadProperties: true
                )
            ),
            (
                "exclavecore_bundle.type4.img4",
                SyntheticExclaveBundleBuilder.makeIMG4(
                    payloadType: "excl",
                    payload: SyntheticExclaveBundleBuilder.makeRawType4BundleStub(additionalBodySize: 64),
                    includeSamplePayloadProperties: true,
                    manifestData: SyntheticExclaveBundleBuilder.makeSampleManifest()
                )
            ),
            (
                "exclavecore_bundle.type3.bund",
                SyntheticExclaveBundleBuilder.makeRawType3BundleStub(additionalBodySize: 64)
            ),
            (
                "exclavecore_bundle.type4.bund",
                SyntheticExclaveBundleBuilder.makeRawType4BundleStub(
                    additionalBodySize: 64,
                    branchInstruction: 0x1400_0230 // Low byte 0x30 collides with ASN.1 SEQUENCE tag
                )
            ),
        ]

        for fixture in fixtures {
            let fileURL = temporaryDirectory.appendingPathComponent(fixture.fileName, isDirectory: false)
            try fixture.data.write(to: fileURL)

            let file = try RuntimeFile(contentsOf: fileURL)
            #expect(file.content == .exclaveCoreBundle, "expected .exclaveCoreBundle for \(fixture.fileName)")
            #expect(file.platform == nil)
            #expect(file.dependencyCache == nil)
            #expect(file.displayName == fixture.fileName)
            #expect(!file.isKernelExtension)
            #expect(!file.isExclaveKitBinary)
        }

        let cacheEntriesAfter = (try? FileManager.default.contentsOfDirectory(atPath: cacheDirectoryURL.path)) ?? []
        #expect(cacheEntriesAfter == cacheEntriesBefore)
    }

    @Test("official build does not misclassify IM4P(krnl) as exclaveCoreBundle")
    func officialBuildDoesNotMisclassifyKernelIM4P() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let kernelIM4PURL = temporaryDirectory.appendingPathComponent("kernelcache.release.im4p", isDirectory: false)
        let kernelIM4PData = SyntheticExclaveBundleBuilder.makeIM4P(
            payloadType: "krnl",
            payloadDescription: "KernelCacheBuilder",
            payload: Self.minimalMachOHeaderData(platform: .macOS)
        )
        try kernelIM4PData.write(to: kernelIM4PURL)

        #if MachOKernelCache
        let file = try RuntimeFile(contentsOf: kernelIM4PURL)
        #expect(file.content == .kernelCache)
        #expect(!file.isExclaveKitBinary)
        #else
        let standardizedKernelURL = kernelIM4PURL.standardizedFileURL.resolvingSymlinksInPath()
        #expect(throws: RuntimeFileError.unsupportedContent(standardizedKernelURL)) {
            _ = try RuntimeFile(contentsOf: kernelIM4PURL)
        }
        #endif
    }

    @Test("official build rejects encrypted IM4P(excl) carrying keybags with unreadableContent")
    func officialBuildRejectsEncryptedExclaveIM4P() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let encryptedURL = temporaryDirectory.appendingPathComponent("exclavecore_bundle.encrypted.im4p", isDirectory: false)
        let encryptedData = SyntheticExclaveBundleBuilder.makeIM4P(
            payloadType: "excl",
            payload: SyntheticExclaveBundleBuilder.makeRawType4BundleStub(additionalBodySize: 64),
            keybag: SyntheticExclaveBundleBuilder.makeSampleKeybag()
        )
        try encryptedData.write(to: encryptedURL)
        let standardizedEncryptedURL = encryptedURL.standardizedFileURL.resolvingSymlinksInPath()

        do {
            _ = try RuntimeFile(contentsOf: encryptedURL)
            Issue.record("expected encrypted IM4P(excl) to throw RuntimeFileError.unreadableContent")
        } catch let error as RuntimeFileError {
            guard case .unreadableContent(let errorURL, let reason) = error else {
                Issue.record("expected .unreadableContent, got \(error)")
                return
            }
            #expect(errorURL == standardizedEncryptedURL)
            let loweredReason = reason.lowercased()
            #expect(loweredReason.contains("keybag") || loweredReason.contains("encrypt") || loweredReason.contains("kbag"))
        }
    }

    @Test("official build rejects truncated or malformed IM4P(excl) payloads with unreadableContent instead of unsupportedContent")
    func officialBuildRejectsMalformedExclaveIM4PWithUnreadableContent() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fixtures: [(fileName: String, payload: Data)] = [
            ("exclavecore_bundle.truncated.im4p", Data([0x01, 0x02, 0x03, 0x04])),
            ("exclavecore_bundle.bad_magic.im4p", Data(repeating: 0xAA, count: 64)),
        ]

        for fixture in fixtures {
            let malformedURL = temporaryDirectory.appendingPathComponent(fixture.fileName, isDirectory: false)
            let malformedData = SyntheticExclaveBundleBuilder.makeIM4P(
                payloadType: "excl",
                payload: fixture.payload
            )
            try malformedData.write(to: malformedURL)
            let standardizedURL = malformedURL.standardizedFileURL.resolvingSymlinksInPath()

            do {
                _ = try RuntimeFile(contentsOf: malformedURL)
                Issue.record("expected malformed IM4P(excl) \(fixture.fileName) to throw RuntimeFileError.unreadableContent")
            } catch let error as RuntimeFileError {
                guard case .unreadableContent(let errorURL, let reason) = error else {
                    Issue.record("expected .unreadableContent for \(fixture.fileName), got \(error)")
                    continue
                }
                #expect(errorURL == standardizedURL)
                #expect(!reason.isEmpty)
            }
        }
    }

    @Test("official build rejects unsupported BUND format versions with unreadableContent")
    func officialBuildRejectsUnsupportedBundleVersion() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let unsupportedVersionURL = temporaryDirectory.appendingPathComponent("exclavecore_bundle.v99.bund", isDirectory: false)
        let unsupportedVersionData = SyntheticExclaveBundleBuilder.makeRawBundleHeader(
            version: ExclaveBundleVersion(rawValue: 99),
            trailingBody: Data(count: 64)
        )
        try unsupportedVersionData.write(to: unsupportedVersionURL)
        let standardizedURL = unsupportedVersionURL.standardizedFileURL.resolvingSymlinksInPath()

        do {
            _ = try RuntimeFile(contentsOf: unsupportedVersionURL)
            Issue.record("expected unsupported BUND version to throw RuntimeFileError.unreadableContent")
        } catch let error as RuntimeFileError {
            guard case .unreadableContent(let errorURL, let reason) = error else {
                Issue.record("expected .unreadableContent, got \(error)")
                return
            }
            #expect(errorURL == standardizedURL)
            #expect(reason.contains("99"))
        }
    }

    @Test("official build hostCacheURL(rootURL:fileManager:) resolves simulated ExclaveKit cache and returns nil when empty")
    func officialBuildHostCacheURLResolution() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        #expect(RuntimeExclaveKit.hostCacheURL(rootURL: temporaryDirectory) == nil)

        let simulatedCacheURL = temporaryDirectory
            .appendingPathComponent("System/Library/dyld/dyld_shared_cache_arm64e", isDirectory: false)
        try FileManager.default.createDirectory(at: simulatedCacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("dyld_v1  arm64e\0".utf8).write(to: simulatedCacheURL)

        let locatedURL = try #require(RuntimeExclaveKit.hostCacheURL(rootURL: temporaryDirectory))
        #expect(locatedURL.standardizedFileURL == simulatedCacheURL.standardizedFileURL)
    }
    #endif

    // MARK: - Open-Source Build Detection (`MachOExclaveKit` trait disabled)

    #if !MachOExclaveKit
    @Test("open-source build throws exclaveSupportUnavailableInThisBuild for IM4P(excl), IMG4(excl), and raw BUND")
    func openSourceRejectsExclaveCoreBundles() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let im4pExclaveData = Self.encodeDERSequence([
            Self.encodeDERIA5String("IM4P"),
            Self.encodeDERIA5String("excl"),
            Self.encodeDERIA5String("1"),
            Self.encodeDEROctetString(Data(count: 32)),
        ])
        let img4ExclaveData = Self.encodeDERSequence([
            Self.encodeDERIA5String("IMG4"),
            im4pExclaveData,
        ])
        let rawBundleData = Self.makeRawBundleHeaderBytes(leadingByte: 0x00)
        let rawBundleStartingWithSequenceTag = Self.makeRawBundleHeaderBytes(leadingByte: 0x30)

        let fixtures: [(fileName: String, data: Data)] = [
            ("exclavecore_bundle.im4p", im4pExclaveData),
            ("exclavecore_bundle.img4", img4ExclaveData),
            ("exclavecore_bundle.bund", rawBundleData),
            ("exclavecore_bundle.sequence_tag.bund", rawBundleStartingWithSequenceTag),
        ]

        for fixture in fixtures {
            let fileURL = temporaryDirectory.appendingPathComponent(fixture.fileName, isDirectory: false)
            try fixture.data.write(to: fileURL)
            let standardizedURL = fileURL.standardizedFileURL.resolvingSymlinksInPath()

            #expect(throws: RuntimeFileError.exclaveSupportUnavailableInThisBuild(standardizedURL)) {
                _ = try RuntimeFile(contentsOf: fileURL)
            }
        }
    }

    @Test("open-source build never misclassifies IM4P(krnl) as an ExclaveCore bundle")
    func openSourceDoesNotMisclassifyKernelIM4P() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        // Even if the description text happens to mention "excl", the payload type is "krnl".
        let kernelIM4PData = Self.encodeDERSequence([
            Self.encodeDERIA5String("IM4P"),
            Self.encodeDERIA5String("krnl"),
            Self.encodeDERIA5String("excl-unrelated-description"),
            Self.encodeDEROctetString(Self.minimalMachOHeaderData(platform: .macOS)),
        ])
        let kernelIM4PURL = temporaryDirectory.appendingPathComponent("kernelcache.im4p", isDirectory: false)
        try kernelIM4PData.write(to: kernelIM4PURL)

        #if MachOKernelCache
        let file = try RuntimeFile(contentsOf: kernelIM4PURL)
        #expect(file.content == .kernelCache)
        #else
        let standardizedKernelURL = kernelIM4PURL.standardizedFileURL.resolvingSymlinksInPath()
        #expect(throws: RuntimeFileError.unsupportedContent(standardizedKernelURL)) {
            _ = try RuntimeFile(contentsOf: kernelIM4PURL)
        }
        #endif
    }

    @Test("open-source build hostCacheURL and hostCacheURL(rootURL:fileManager:) return nil")
    func openSourceHostCacheURLReturnsNil() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let simulatedCacheURL = temporaryDirectory
            .appendingPathComponent("System/Library/dyld/dyld_shared_cache_arm64e", isDirectory: false)
        try FileManager.default.createDirectory(at: simulatedCacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("dyld_v1  arm64e\0".utf8).write(to: simulatedCacheURL)

        #expect(RuntimeExclaveKit.hostCacheURL() == nil)
        #expect(RuntimeExclaveKit.hostCacheURL(rootURL: temporaryDirectory) == nil)
    }
    #endif

    // MARK: - Fixtures

    private static func makeTemporaryDirectory() throws -> URL {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExclaveFileDetectionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        return directoryURL
    }

    private static func minimalMachOHeaderData(platform: MachOKit.Platform, totalSize: Int = 4096) -> Data {
        let buildVersionWords: [UInt32] = [
            0x0000_0032,       // LC_BUILD_VERSION
            24,                // cmdsize
            platform.rawValue, // platform
            0x001A_0000,       // minos (26.0.0)
            0x001A_0500,       // sdk (26.5.0)
            0,                 // ntools
        ]
        var loadCommandsData = Data()
        for word in buildVersionWords {
            withUnsafeBytes(of: word.littleEndian) { loadCommandsData.append(contentsOf: $0) }
        }

        let headerWords: [UInt32] = [
            0xFEED_FACF,                    // MH_MAGIC_64
            0x0100_000C,                    // CPU_TYPE_ARM64
            2,                              // CPU_SUBTYPE_ARM64E
            0x0000_0006,                    // MH_DYLIB
            1,                              // ncmds
            UInt32(loadCommandsData.count), // sizeofcmds
            0,                              // flags
            0,                              // reserved
        ]
        var machOData = Data()
        for word in headerWords {
            withUnsafeBytes(of: word.littleEndian) { machOData.append(contentsOf: $0) }
        }
        machOData.append(loadCommandsData)
        if totalSize > machOData.count {
            machOData.append(Data(count: totalSize - machOData.count))
        }
        return machOData
    }

    private static func writeHeaderOnlyMachO(platform: MachOKit.Platform, to fileURL: URL) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try minimalMachOHeaderData(platform: platform).write(to: fileURL)
    }

    private static func writePropertyList(_ propertyList: [String: String], to fileURL: URL) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: propertyList, format: .xml, options: 0)
        try data.write(to: fileURL)
    }

    #if !MachOExclaveKit
    private static func makeRawBundleHeaderBytes(leadingByte: UInt8) -> Data {
        var bytes: [UInt8] = [
            leadingByte, 0x02, 0x00, 0x14, // Leading ARM64 branch instruction
            0x00, 0x00, 0x00, 0x00,        // Reserved
            0x44, 0x4E, 0x55, 0x42,        // "DNUB" (reversed "BUND")
            0x00, 0x00, 0x04, 0x00,        // Type 4 version
        ]
        bytes.append(contentsOf: repeatElement(UInt8(0), count: 48))
        return Data(bytes)
    }

    private static func encodeDERElement(tag: UInt8, content: Data) -> Data {
        var output = Data([tag])
        if content.count < 0x80 {
            output.append(UInt8(content.count))
        } else {
            var remaining = content.count
            var lengthBytes: [UInt8] = []
            while remaining > 0 {
                lengthBytes.append(UInt8(remaining & 0xFF))
                remaining >>= 8
            }
            lengthBytes.reverse()
            output.append(0x80 | UInt8(lengthBytes.count))
            output.append(contentsOf: lengthBytes)
        }
        output.append(content)
        return output
    }

    private static func encodeDERSequence(_ elements: [Data]) -> Data {
        var content = Data()
        for element in elements {
            content.append(element)
        }
        return encodeDERElement(tag: 0x30, content: content)
    }

    private static func encodeDERIA5String(_ string: String) -> Data {
        encodeDERElement(tag: 0x16, content: Data(string.utf8))
    }

    private static func encodeDEROctetString(_ bytes: Data) -> Data {
        encodeDERElement(tag: 0x04, content: bytes)
    }
    #endif
}
