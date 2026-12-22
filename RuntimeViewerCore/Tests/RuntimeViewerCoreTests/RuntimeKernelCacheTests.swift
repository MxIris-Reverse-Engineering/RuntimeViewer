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

    @Test("dependencyCacheUnavailable error description stays neutral for kernelcache reasons")
    func dependencyCacheUnavailableErrorDescriptionIsNeutral() {
        let error = RuntimeFileError.dependencyCacheUnavailable("this Mac has no readable kernelcache")
        let description = error.localizedDescription
        #expect(description.contains("this Mac has no readable kernelcache"))
        #expect(!description.lowercased().contains("dyld shared cache"))
    }

    @Test("unsupportedContent error description mentions kernelcache only in official builds")
    func unsupportedContentErrorDescriptionMatchesKernelCacheAvailability() {
        let error = RuntimeFileError.unsupportedContent(URL(fileURLWithPath: "/tmp/unknown.bin"))
        let description = error.localizedDescription.lowercased()
        #expect(description.contains("kernelcache") == RuntimeKernelCache.isAvailable)
    }

    #if !MachOKernelCache
    @Test("open-source build refuses compressed kernelcache containers and never classifies MH_FILESET as kernelCache")
    func openSourceRefusesKernelCacheContainers() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuntimeKernelCacheOpenSource-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let im4pURL = temporaryDirectory.appendingPathComponent("kernelcache.im4p")
        // Minimal DER SEQUENCE { IA5String "IM4P", IA5String "krnl", ... }
        let im4pHeader = Data([0x30, 0x10, 0x16, 0x04, 0x49, 0x4D, 0x34, 0x50, 0x16, 0x04, 0x6B, 0x72, 0x6E, 0x6C, 0x04, 0x02, 0x00, 0x00])
        try im4pHeader.write(to: im4pURL)
        let standardizedIM4PURL = im4pURL.standardizedFileURL.resolvingSymlinksInPath()
        #expect(throws: RuntimeFileError.unsupportedContent(standardizedIM4PURL)) {
            try RuntimeFile(contentsOf: im4pURL)
        }

        let filesetURL = temporaryDirectory.appendingPathComponent("kernelcache.fileset")
        try Self.minimalMachOHeaderData(fileType: 12).write(to: filesetURL)
        let parsedFileset = try RuntimeFile(contentsOf: filesetURL)
        #expect(parsedFileset.content != .kernelCache)
        #expect(parsedFileset.content == .machO(slice: nil))
    }
    #endif

    #if os(macOS)
    @Test("cross-image C++ relationships exclude classes deriving from same-named bases in another image")
    func crossImageCPlusPlusRelationshipsFilterByBaseLocation() async throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuntimeCPlusPlusRelationships-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let imageAURL = temporaryDirectory.appendingPathComponent("libImageA.dylib")
        let imageBURL = temporaryDirectory.appendingPathComponent("libImageB.dylib")
        let imageCURL = temporaryDirectory.appendingPathComponent("libImageC.dylib")

        try Self.compileDynamicLibrary(
            source: """
            struct SharedBaseName {
                virtual ~SharedBaseName();
                virtual int tag();
            };
            SharedBaseName::~SharedBaseName() {}
            int SharedBaseName::tag() { return 1; }
            """,
            outputURL: imageAURL,
            extraArguments: ["-install_name", imageAURL.path]
        )
        try Self.compileDynamicLibrary(
            source: """
            struct SharedBaseName {
                virtual ~SharedBaseName();
                virtual int tag();
            };
            SharedBaseName::~SharedBaseName() {}
            int SharedBaseName::tag() { return 2; }
            struct DerivedFromBLocal : SharedBaseName {
                int tag() override;
            };
            int DerivedFromBLocal::tag() { return 20; }
            """,
            outputURL: imageBURL,
            extraArguments: ["-install_name", imageBURL.path]
        )
        try Self.compileDynamicLibrary(
            source: """
            struct SharedBaseName {
                virtual ~SharedBaseName();
                virtual int tag();
            };
            struct DerivedFromAExternal : SharedBaseName {
                int tag() override;
            };
            int DerivedFromAExternal::tag() { return 30; }
            """,
            outputURL: imageCURL,
            extraArguments: ["-install_name", imageCURL.path, imageAURL.path]
        )

        let folderFile = try RuntimeFile(contentsOf: temporaryDirectory)
        let engine = try RuntimeEngine(reading: folderFile, engineID: "RuntimeKernelCacheTests.cross-image-relationships")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        let standardizedA = imageAURL.standardizedFileURL.resolvingSymlinksInPath().path
        let standardizedB = imageBURL.standardizedFileURL.resolvingSymlinksInPath().path
        let standardizedC = imageCURL.standardizedFileURL.resolvingSymlinksInPath().path

        let objectsA = try await engine.objects(in: standardizedA, includesCPlusPlusObjects: true)
        let objectsB = try await engine.objects(in: standardizedB, includesCPlusPlusObjects: true)
        _ = try await engine.objects(in: standardizedC, includesCPlusPlusObjects: true)

        let baseInA = try #require(Self.flattened(objectsA).first { $0.name == "SharedBaseName" })
        let baseInB = try #require(Self.flattened(objectsB).first { $0.name == "SharedBaseName" })

        let relationshipsOfA = try await engine.relationships(for: baseInA)
        #expect(relationshipsOfA.subclasses.contains { $0.name == "DerivedFromAExternal" && $0.imagePath == standardizedC })
        #expect(!relationshipsOfA.subclasses.contains { $0.name == "DerivedFromBLocal" })

        let relationshipsOfB = try await engine.relationships(for: baseInB)
        #expect(relationshipsOfB.subclasses.contains { $0.name == "DerivedFromBLocal" && $0.imagePath == standardizedB })
        #expect(!relationshipsOfB.subclasses.contains { $0.name == "DerivedFromAExternal" })

        let sameNameNamespace = RuntimeObject(
            name: "SharedBaseName",
            displayName: "SharedBaseName",
            kind: .cPlusPlus(.namespace),
            imagePath: standardizedA,
            children: []
        )
        let sameNameTemplate = RuntimeObject(
            name: "SharedBaseName",
            displayName: "SharedBaseName",
            kind: .cPlusPlus(.classTemplate),
            imagePath: standardizedA,
            children: []
        )
        #expect(try await engine.relationships(for: sameNameNamespace).subclasses.isEmpty)
        #expect(try await engine.relationships(for: sameNameTemplate).subclasses.isEmpty)
    }
    #endif

    #if MachOKernelCache && os(macOS)
    @Test("opening an encrypted IM4P kernelcache surfaces a localized RuntimeFileError describing the encryption failure")
    func openingEncryptedKernelCacheThrowsLocalizedRuntimeFileError() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuntimeKernelCacheEncrypted-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        func der(_ tag: UInt8, _ payload: Data) -> Data {
            var encoded = Data([tag, UInt8(payload.count)])
            encoded.append(payload)
            return encoded
        }
        let fakeKeybag = der(0x30, Data([0x02, 0x01, 0x01, 0x04, 0x04, 0x11, 0x11, 0x11, 0x11]))
        var im4pBody = Data()
        im4pBody.append(der(0x16, Data("IM4P".utf8)))
        im4pBody.append(der(0x16, Data("krnl".utf8)))
        im4pBody.append(der(0x16, Data("test".utf8)))
        im4pBody.append(der(0x04, Data(repeating: 0xAA, count: 16)))
        im4pBody.append(der(0x04, fakeKeybag))
        let encryptedIM4P = der(0x30, im4pBody)

        let fileURL = temporaryDirectory.appendingPathComponent("kernelcache.encrypted")
        try encryptedIM4P.write(to: fileURL)

        let kernelFile = try RuntimeFile(contentsOf: fileURL)
        #expect(kernelFile.content == .kernelCache)

        do {
            _ = try RuntimeFileImageCatalog(file: kernelFile)
            Issue.record("expected opening an encrypted kernelcache to fail")
        } catch let error as RuntimeFileError {
            let description = error.localizedDescription.lowercased()
            #expect(description.contains("encrypt") || description.contains("keybag") || description.contains("kbag"))
            #expect(!error.localizedDescription.contains("KernelCacheError error"))
        } catch {
            Issue.record("expected RuntimeFileError, got \(type(of: error)): \(error.localizedDescription)")
        }
    }
    @Test("non-kernel folder catalog does not scan ordinary binaries for C++ classes")
    func nonKernelFolderCatalogDoesNotScanForCPlusPlusClasses() async throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuntimeNonKernelCatalog-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let probeDylibURL = temporaryDirectory.appendingPathComponent("libNonKernelProbe.dylib")
        try Self.compileDynamicLibrary(
            source: """
            struct NonKernelProbeBase {
                virtual ~NonKernelProbeBase();
            };
            NonKernelProbeBase::~NonKernelProbeBase() {}
            """,
            outputURL: probeDylibURL,
            extraArguments: ["-install_name", probeDylibURL.path]
        )

        let folderFile = try RuntimeFile(contentsOf: temporaryDirectory)
        #expect(folderFile.content == .folder)
        #expect(!folderFile.isKernelExtension)

        let catalog = try RuntimeFileImageCatalog(file: folderFile)
        let found = await catalog.image(definingCPlusPlusClassNamed: "NonKernelProbeBase")
        #expect(found == nil)
    }

    @Test("official build recognizes standalone MH_KEXT_BUNDLE and MH_FILESET headers")
    func officialBuildRecognizesMinimalKextAndFilesetHeaders() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuntimeKernelCacheMinimalHeaders-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let kextBinaryURL = temporaryDirectory.appendingPathComponent("SampleKextBinary")
        try Self.minimalMachOHeaderData(fileType: 11).write(to: kextBinaryURL)
        let kextFile = try RuntimeFile(contentsOf: kextBinaryURL)
        #expect(kextFile.content == .machO(slice: nil))
        #expect(kextFile.isKernelExtension)

        let filesetURL = temporaryDirectory.appendingPathComponent("SampleKernelCache")
        try Self.minimalMachOHeaderData(fileType: 12).write(to: filesetURL)
        let filesetFile = try RuntimeFile(contentsOf: filesetURL)
        #expect(filesetFile.content == .kernelCache)
        #expect(!filesetFile.isKernelExtension)
    }

    @Test("host Preboot kernelcache opens lazily, orders com.apple.kernel first, and builds IOSurface C++ section")
    func hostPrebootKernelCacheOpensAndIndexesIOSurface() async throws {
        let hasPrebootVolume = FileManager.default.fileExists(atPath: "/System/Volumes/Preboot")
        guard hasPrebootVolume else { return }
        let kernelCacheURL = try #require(
            RuntimeKernelCache.mainFileURL(),
            "host Preboot kernelcache must resolve on macOS hosts with /System/Volumes/Preboot"
        )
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

        // The tree arranges the same images: each once, the plug-ins under their host.
        let listedImagePaths = Self.leafPaths(of: rootNode)
        #expect(listedImagePaths.sorted() == imagePaths.sorted())
        #expect(rootNode.displayOrderedChildren.first?.path == "com.apple.kernel")
        let usbHostNode = try #require(rootNode.children.first { $0.name == "IOUSBHostFamily.kext" })
        #expect(usbHostNode.path == "/System/Library/Extensions/IOUSBHostFamily.kext")
        #expect(usbHostNode.displayOrderedChildren.first?.path == "com.apple.iokit.IOUSBHostFamily")
        #expect(usbHostNode.children.count > 1)

        let objects = try await engine.objects(in: "com.apple.iokit.IOSurface", includesCPlusPlusObjects: true)
        let flattened = Self.flattened(objects)
        let surfaceRoot = try #require(flattened.first { $0.name == "IOSurfaceRoot" })
        #expect(surfaceRoot.kind == .cPlusPlus(.class))
        #expect(surfaceRoot.imageName == "com.apple.iokit.IOSurface")
        #expect(flattened.contains { $0.name == "IOSurfaceRoot::MetaClass" })
    }

    @Test("standalone .kext bundle marks isKernelExtension, pairs with systemKernelCache, and resolves base classes into com.apple.kernel")
    func standaloneKextMarksKernelExtensionAndPairsWithSystemKernelCache() async throws {
        guard FileManager.default.fileExists(atPath: "/System/Volumes/Preboot") else { return }
        _ = try #require(RuntimeKernelCache.mainFileURL())

        // Verify the non-RTTI catalog fallback resolves kernel base classes (e.g. IOService)
        // into com.apple.kernel when a standalone MH_KEXT_BUNDLE is paired with .systemKernelCache.
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuntimeKernelCacheKextPairing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let syntheticKextBinaryURL = temporaryDirectory.appendingPathComponent("SyntheticKext")
        try Self.minimalMachOHeaderData(fileType: 11).write(to: syntheticKextBinaryURL)
        var syntheticKextFile = try RuntimeFile(contentsOf: syntheticKextBinaryURL)
        #expect(syntheticKextFile.isKernelExtension)
        syntheticKextFile.dependencyCache = .systemKernelCache

        let pairedCatalog = try RuntimeFileImageCatalog(file: syntheticKextFile)
        let resolvedIOService = try #require(await pairedCatalog.image(definingCPlusPlusClassNamed: "IOService"))
        #expect(resolvedIOService.imagePath == "com.apple.kernel")

        // Exploratory lookups for nonexistent classes must not fail or retain spurious hits.
        #expect(await pairedCatalog.image(definingCPlusPlusClassNamed: "DefinitelyNonExistentKernelClassR24") == nil)

        // When a host /System/Library/Extensions/*.kext bundle with an on-disk binary is
        // present, also verify bundle inspection and cross-image pairing on the engine.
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
        // The paired kernelcache is arranged as one opened by itself is.
        #expect(engine.imageNodes.last?.displayOrderedChildren.first?.path == "com.apple.kernel")
        #expect(engine.imageNodes.last?.children.contains { $0.name == "IOUSBHostFamily.kext" && !$0.isLeaf } == true)
        #expect(await engine.imageList.contains("com.apple.kernel"))

        if let kextImagePath = await engine.imageList.first(where: { $0 != "com.apple.kernel" && $0.hasPrefix("/") }),
           let kextObjects = try? await engine.objects(in: kextImagePath, includesCPlusPlusObjects: true) {
            let ioKitSubclasses = Self.flattened(kextObjects).filter {
                $0.kind == .cPlusPlus(.class) && !$0.name.hasSuffix("::MetaClass")
            }
            if !ioKitSubclasses.isEmpty {
                var resolvedKernelAncestor = false
                for candidate in ioKitSubclasses {
                    let chain = try await engine.superclassChain(for: candidate)
                    if chain.contains(where: { $0.object?.imagePath == "com.apple.kernel" }) {
                        resolvedKernelAncestor = true
                        break
                    }
                }
                #expect(resolvedKernelAncestor, "expected at least one IOKit class in \(kextImagePath) to resolve its ancestor in com.apple.kernel via .systemKernelCache")
            }
        }
    }

    @Test("standalone host kernel.release Mach-O opens and recovers IOKit classes when installed")
    func standaloneHostKernelRecoversIOKitClasses() async throws {
        let kernelsDirectory = URL(fileURLWithPath: "/System/Library/Kernels", isDirectory: true)
        guard let kernelURL = (try? FileManager.default.contentsOfDirectory(
            at: kernelsDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ))?.first(where: { $0.lastPathComponent.hasPrefix("kernel.release.") }) else {
            return
        }

        let kernelFile = try RuntimeFile(contentsOf: kernelURL)
        #expect(kernelFile.content == .machO(slice: nil))
        #expect(!kernelFile.isKernelExtension)

        let engine = try RuntimeEngine(reading: kernelFile, engineID: "RuntimeKernelCacheTests.standalone-kernel")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        let imagePath = try #require(await engine.imageList.first)
        let objects = try await engine.objects(in: imagePath, includesCPlusPlusObjects: true)
        let flattened = Self.flattened(objects)
        #expect(flattened.contains { $0.name == "IOService" && $0.kind == .cPlusPlus(.class) })
    }
    #endif

    /// The path of every image below `node`, one for each leaf.
    private static func leafPaths(of node: RuntimeImageNode) -> [String] {
        node.children.flatMap { $0.isLeaf ? [$0.path] : leafPaths(of: $0) }
    }

    private static func flattened(_ objects: [RuntimeObject]) -> [RuntimeObject] {
        objects.flatMap { [$0] + flattened($0.children) }
    }

    /// Builds a minimal valid 64-bit arm64 Mach-O header (`mach_header_64`, 32 bytes)
    /// with the specified `filetype` (11 = `MH_KEXT_BUNDLE`, 12 = `MH_FILESET`).
    private static func minimalMachOHeaderData(fileType: UInt32) -> Data {
        var bytes = Data()
        func appendLittleEndian(_ value: UInt32) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { bytes.append(contentsOf: $0) }
        }
        appendLittleEndian(0xFEED_FACF) // MH_MAGIC_64
        appendLittleEndian(0x0100_000C) // CPU_TYPE_ARM64
        appendLittleEndian(0x0000_0000) // CPU_SUBTYPE_ARM64_ALL
        appendLittleEndian(fileType)    // filetype
        appendLittleEndian(0)           // ncmds
        appendLittleEndian(0)           // sizeofcmds
        appendLittleEndian(0)           // flags
        appendLittleEndian(0)           // reserved
        return bytes
    }

    #if os(macOS)
    private static func compileDynamicLibrary(
        source: String,
        outputURL: URL,
        extraArguments: [String] = []
    ) throws {
        let sourceURL = outputURL.deletingPathExtension().appendingPathExtension("mm")
        try source.write(to: sourceURL, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/clang++")
        process.arguments = [
            "-std=c++17",
            "-dynamiclib",
            sourceURL.path,
            "-o", outputURL.path,
        ] + extraArguments
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let errorText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            struct CompilationError: Error, CustomStringConvertible {
                let description: String
            }
            throw CompilationError(description: "clang++ failed (\(process.terminationStatus)): \(errorText)")
        }
    }
    #endif
}
