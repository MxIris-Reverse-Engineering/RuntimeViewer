import Foundation
import MachODependencies
import MachOKit
import Testing
@testable import RuntimeViewerCore
#if MachOExclaveKit
import MachOExclaveKit
import MachOExclaveKitTestingSupport
#endif

@Suite("ExclaveFileMode")
struct ExclaveFileModeTests {
    // MARK: - Shared Behavior (Official & Open-Source)

    @Test("runtimeImageDisplayName and RuntimeObject.imageName extract compartment leaf names from logical paths")
    func compartmentLogicalPathDisplayNames() {
        let expectations: [(logicalPath: String, expectedDisplayName: String)] = [
            ("SYSTEM/kernel", "kernel"),
            ("APP/roottask", "roottask"),
            ("APP/hib_server", "hib_server"),
            ("APP/pmm_exclave", "pmm_exclave"),
            ("APP/sharedcache", "sharedcache"),
            ("APP/com.apple.exclave.service", "com.apple.exclave.service"),
        ]

        for expectation in expectations {
            #expect(expectation.logicalPath.runtimeImageDisplayName == expectation.expectedDisplayName)

            let runtimeObject = RuntimeObject(
                name: "SampleType",
                displayName: "SampleType",
                kind: .swift(.type(.struct)),
                imagePath: expectation.logicalPath,
                children: []
            )
            #expect(runtimeObject.imageName == expectation.expectedDisplayName)
        }
    }

    @Test("RuntimeImageNode child(named:explicitPath:) preserves two-level compartment paths and preservesChildOrder through Codable")
    func twoLevelCompartmentNodeRoundTrip() throws {
        let rootNode = RuntimeImageNode("exclavecore_bundle.t8150.RELEASE.im4p", preservesChildOrder: true)
        let systemGroupNode = rootNode.child(named: "SYSTEM", explicitPath: "SYSTEM")
        let kernelLeafNode = systemGroupNode.child(named: "kernel", explicitPath: "SYSTEM/kernel")
        let applicationGroupNode = rootNode.child(named: "APP", explicitPath: "APP")
        let roottaskLeafNode = applicationGroupNode.child(named: "roottask", explicitPath: "APP/roottask")

        #expect(rootNode.preservesChildOrder)
        #expect(rootNode.children.map(\.name) == ["SYSTEM", "APP"])
        #expect(rootNode.displayOrderedChildren.map(\.name) == ["SYSTEM", "APP"])
        #expect(systemGroupNode.parent === rootNode)
        #expect(systemGroupNode.path == "SYSTEM")
        #expect(kernelLeafNode.parent === systemGroupNode)
        #expect(kernelLeafNode.isLeaf)
        #expect(kernelLeafNode.path == "SYSTEM/kernel")
        #expect(kernelLeafNode.absolutePath == "/exclavecore_bundle.t8150.RELEASE.im4p/SYSTEM/kernel")
        #expect(applicationGroupNode.path == "APP")
        #expect(roottaskLeafNode.parent === applicationGroupNode)
        #expect(roottaskLeafNode.isLeaf)
        #expect(roottaskLeafNode.path == "APP/roottask")

        // Round-tripping root preserves preservesChildOrder while default nodes stay alphabetically sorted.
        let decodedRootNode = try JSONDecoder().decode(RuntimeImageNode.self, from: try JSONEncoder().encode(rootNode))
        #expect(decodedRootNode.preservesChildOrder)
        #expect(decodedRootNode.displayOrderedChildren.map(\.name) == ["SYSTEM", "APP"])
        #expect(decodedRootNode == rootNode)

        let defaultOrderRoot = RuntimeImageNode("regular-folder")
        defaultOrderRoot.child(named: "SYSTEM")
        defaultOrderRoot.child(named: "APP")
        #expect(!defaultOrderRoot.preservesChildOrder)
        #expect(defaultOrderRoot.displayOrderedChildren.map(\.name) == ["APP", "SYSTEM"])

        // Detached leaf bookmark round-trips without gaining a leading "/".
        let encodedLeafData = try JSONEncoder().encode(roottaskLeafNode)
        let decodedLeafNode = try JSONDecoder().decode(RuntimeImageNode.self, from: encodedLeafData)
        #expect(decodedLeafNode.name == "roottask")
        #expect(decodedLeafNode.path == "APP/roottask")
        #expect(decodedLeafNode.absolutePath == roottaskLeafNode.absolutePath)
        #expect(decodedLeafNode == roottaskLeafNode)
        #expect(decodedLeafNode.hashValue == roottaskLeafNode.hashValue)
    }

    @Test("isHostExclaveKitCacheFile matches standardized and symlink-resolved URLs and rejects nil or unrelated files")
    func isHostExclaveKitCacheFileResolution() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let realCacheURL = temporaryDirectory.appendingPathComponent("dyld_shared_cache_arm64e", isDirectory: false)
        let otherCacheURL = temporaryDirectory.appendingPathComponent("other_cache", isDirectory: false)
        let symlinkCacheURL = temporaryDirectory.appendingPathComponent("cache-link", isDirectory: false)
        try Data("dyld_v1  arm64e\0".utf8).write(to: realCacheURL)
        try Data("dyld_v1  arm64e\0".utf8).write(to: otherCacheURL)
        try FileManager.default.createSymbolicLink(at: symlinkCacheURL, withDestinationURL: realCacheURL)

        let unnormalizedURL = temporaryDirectory
            .appendingPathComponent("subdir", isDirectory: true)
            .appendingPathComponent("..", isDirectory: true)
            .appendingPathComponent("dyld_shared_cache_arm64e", isDirectory: false)

        #expect(RuntimeExclaveKit.isHostExclaveKitCacheFile(at: realCacheURL, hostCacheURL: realCacheURL))
        #expect(RuntimeExclaveKit.isHostExclaveKitCacheFile(at: symlinkCacheURL, hostCacheURL: realCacheURL))
        #expect(RuntimeExclaveKit.isHostExclaveKitCacheFile(at: unnormalizedURL, hostCacheURL: realCacheURL))
        #expect(!RuntimeExclaveKit.isHostExclaveKitCacheFile(at: otherCacheURL, hostCacheURL: realCacheURL))
        #expect(!RuntimeExclaveKit.isHostExclaveKitCacheFile(at: realCacheURL, hostCacheURL: nil))
    }

    #if os(macOS)
    @Test("currentExclaveKit(cacheURL:) and RuntimeDerivedData build macOSExclaveKit system identity participating in OS-upgrade cleanup")
    func currentExclaveKitDerivedDataIdentity() throws {
        #expect(RuntimeDerivedDataSystemIdentity.currentExclaveKit(cacheURL: nil) == nil)
        #expect(RuntimeDerivedDataSystemIdentity.currentExclaveKit(cacheURL: URL(fileURLWithPath: "/usr/bin/true")) == nil)

        let sampleCacheURL = try #require(FullDyldCache.host?.url)
        let summary = try RuntimeDyldSharedCacheSummary(contentsOf: sampleCacheURL)
        let identity = try #require(RuntimeDerivedDataSystemIdentity.currentExclaveKit(cacheURL: sampleCacheURL))

        #expect(!identity.isFileCache)
        #expect(identity.platform == .macOSExclaveKit)
        #expect(identity.sharedCacheUUID == summary.uuid)
        #expect(!identity.operatingSystemBuild.isEmpty)
        #expect(identity.directoryName.hasPrefix("macOSExclaveKit-"))
        #expect(!RuntimeDerivedDataSystemIdentity.isFileCacheDirectory(named: identity.directoryName))
        #expect(RuntimeDerivedDataSystemIdentity.operatingSystemBuild(ofDirectoryNamed: identity.directoryName) == identity.operatingSystemBuild)

        // Opening the host ExclaveKit cache directly yields the system identity;
        // opening the same cache when not matching the host URL yields a file-cache identity.
        let cacheFile = RuntimeFile(
            url: sampleCacheURL,
            content: .dyldSharedCache,
            dependencyCache: nil,
            platform: summary.platform,
            displayName: RuntimeExclaveKit.imageRootNodeName,
            isExclaveKitBinary: true
        )
        #expect(
            RuntimeDerivedData.systemIdentity(forCacheImagesOf: cacheFile, hostExclaveKitCacheURLProvider: { sampleCacheURL }) == identity
        )
        let offlineIdentity = try #require(
            RuntimeDerivedData.systemIdentity(forCacheImagesOf: cacheFile, hostExclaveKitCacheURLProvider: { nil })
        )
        #expect(offlineIdentity.isFileCache)

        // Pairing a standalone ExclaveKit binary with .systemExclaveKitDyldSharedCache
        // uses the same macOSExclaveKit system identity.
        let pairedBinary = RuntimeFile(
            url: URL(fileURLWithPath: "/tmp/SampleExclaveKit.dylib"),
            content: .machO(slice: nil),
            dependencyCache: .systemExclaveKitDyldSharedCache,
            platform: RuntimeFile.Platform(name: "macOSExclaveKit", version: "27.0"),
            displayName: "SampleExclaveKit.dylib",
            isExclaveKitBinary: true
        )
        #expect(
            RuntimeDerivedData.systemIdentity(forCacheImagesOf: pairedBinary, hostExclaveKitCacheURLProvider: { sampleCacheURL }) == identity
        )
        #expect(
            RuntimeDerivedData.systemIdentity(forCacheImagesOf: pairedBinary, hostExclaveKitCacheURLProvider: { nil }) == nil
        )
    }
    #endif

    // MARK: - Official Build (`MachOExclaveKit` trait enabled)

    #if MachOExclaveKit
    @Test("compartment kind comparator orders SYSTEM, APP, then future kinds alphabetically and is irreflexive")
    func compartmentKindOrdering() {
        let customAlpha = ExclaveCompartmentKind(rawValue: "ALPHA")
        let customZebra = ExclaveCompartmentKind(rawValue: "ZEBRA")

        #expect(!RuntimeFileImageCatalog.isExclaveCompartmentKindOrderedBefore(.system, .system))
        #expect(!RuntimeFileImageCatalog.isExclaveCompartmentKindOrderedBefore(.application, .application))
        #expect(!RuntimeFileImageCatalog.isExclaveCompartmentKindOrderedBefore(customAlpha, customAlpha))

        #expect(RuntimeFileImageCatalog.isExclaveCompartmentKindOrderedBefore(.system, .application))
        #expect(!RuntimeFileImageCatalog.isExclaveCompartmentKindOrderedBefore(.application, .system))
        #expect(RuntimeFileImageCatalog.isExclaveCompartmentKindOrderedBefore(.system, customAlpha))
        #expect(RuntimeFileImageCatalog.isExclaveCompartmentKindOrderedBefore(.application, customAlpha))
        #expect(!RuntimeFileImageCatalog.isExclaveCompartmentKindOrderedBefore(customAlpha, .application))
        #expect(RuntimeFileImageCatalog.isExclaveCompartmentKindOrderedBefore(customAlpha, customZebra))
        #expect(!RuntimeFileImageCatalog.isExclaveCompartmentKindOrderedBefore(customZebra, customAlpha))

        let makeCompartment: (Int, ExclaveCompartmentKind, String) -> ExclaveCompartment = { applicationIdentifier, kind, name in
            ExclaveCompartment(
                descriptor: ExclaveCompartmentDescriptor(
                    applicationIdentifier: applicationIdentifier,
                    name: name,
                    kind: kind,
                    segments: [],
                    sections: []
                ),
                fileURL: URL(fileURLWithPath: "/tmp/\(kind.rawValue)/\(name)")
            )
        }

        let scrambledCompartments = [
            makeCompartment(7, customZebra, "zeta"),
            makeCompartment(2, .application, "roottask"),
            makeCompartment(6, customAlpha, "beta"),
            makeCompartment(4, .application, "sharedcache"),
            makeCompartment(3, .application, "pmm_exclave"),
            makeCompartment(5, customAlpha, "alpha"),
            makeCompartment(1, .system, "kernel"),
            makeCompartment(8, .application, "hib_server"),
            // Duplicate logical path should be ignored while keeping the first entry.
            makeCompartment(99, .application, "roottask"),
        ]

        let groups = RuntimeFileImageCatalog.orderedCompartmentGroups(of: scrambledCompartments)
        #expect(groups.map(\.kind) == [.system, .application, customAlpha, customZebra])
        #expect(groups[0].compartments.map(\.name) == ["kernel"])
        #expect(groups[1].compartments.map(\.name) == ["hib_server", "pmm_exclave", "roottask", "sharedcache"])
        #expect(groups[2].compartments.map(\.name) == ["alpha", "beta"])
        #expect(groups[3].compartments.map(\.name) == ["zeta"])
    }

    @Test("RuntimeFileImageCatalog builds two-level SYSTEM/APP compartment trees and lazily loads MachOFiles for Type 3 and Type 4 bundles")
    func catalogOpensType3AndType4BundlesWithTwoLevelTreeAndLazyMachO() throws {
        let fixtures: [(fileName: String, fixture: SyntheticExclaveBundleBuilder.ReconstructableBundleFixture, expectedApplicationNames: [String])] = [
            (
                fileName: "exclavecore_bundle.type3.im4p",
                fixture: SyntheticExclaveBundleBuilder.makeReconstructableType3IM4PFixture(),
                expectedApplicationNames: ["roottask", "sharedcache"]
            ),
            (
                fileName: "exclavecore_bundle.type3.bund",
                fixture: SyntheticExclaveBundleBuilder.makeReconstructableType3Fixture(),
                expectedApplicationNames: ["roottask", "sharedcache"]
            ),
            (
                fileName: "exclavecore_bundle.type4.im4p",
                fixture: SyntheticExclaveBundleBuilder.makeReconstructableType4IM4PFixture(),
                expectedApplicationNames: ["hib_server", "roottask", "sharedcache"]
            ),
            (
                fileName: "exclavecore_bundle.type4.bund",
                fixture: SyntheticExclaveBundleBuilder.makeReconstructableType4Fixture(),
                expectedApplicationNames: ["hib_server", "roottask", "sharedcache"]
            ),
        ]

        for entry in fixtures {
            let temporaryDirectory = try Self.makeTemporaryDirectory()
            defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

            let bundleURL = temporaryDirectory.appendingPathComponent(entry.fileName, isDirectory: false)
            let cacheDirectory = temporaryDirectory.appendingPathComponent("ExclaveCache", isDirectory: true)
            try entry.fixture.data.write(to: bundleURL)

            let file = try RuntimeFile(contentsOf: bundleURL)
            #expect(file.content == .exclaveCoreBundle)

            let catalog = try RuntimeFileImageCatalog(
                file: file,
                exclaveBundleCacheDirectory: cacheDirectory
            )

            let expectedPaths = ["SYSTEM/kernel"] + entry.expectedApplicationNames.map { "APP/\($0)" }
            #expect(catalog.imagePaths() == expectedPaths)
            #expect(catalog.mainExecutablePath().isEmpty)
            #expect(catalog.sharedCacheImageFiles() == nil)
            #expect(catalog.dependencySearchPaths(forImageAt: "APP/roottask").isEmpty)
            #expect(catalog.listedImagePath(forResolvedPath: "SYSTEM/kernel") == "SYSTEM/kernel")

            let rootNodes = catalog.rootNodes()
            #expect(rootNodes.count == 1)
            let rootNode = try #require(rootNodes.first)
            #expect(rootNode.name == entry.fileName)
            #expect(rootNode.preservesChildOrder)
            #expect(rootNode.children.map(\.name) == ["SYSTEM", "APP"])
            #expect(rootNode.displayOrderedChildren.map(\.name) == ["SYSTEM", "APP"])

            let systemGroup = rootNode.children[0]
            #expect(systemGroup.parent === rootNode)
            #expect(!systemGroup.isLeaf)
            #expect(systemGroup.path == "SYSTEM")
            #expect(!systemGroup.path.hasPrefix("/"))
            #expect(systemGroup.children.map(\.name) == ["kernel"])
            #expect(systemGroup.children.map(\.path) == ["SYSTEM/kernel"])
            #expect(systemGroup.children[0].parent === systemGroup)
            #expect(systemGroup.children[0].isLeaf)

            let applicationGroup = rootNode.children[1]
            #expect(applicationGroup.parent === rootNode)
            #expect(!applicationGroup.isLeaf)
            #expect(applicationGroup.path == "APP")
            #expect(!applicationGroup.path.hasPrefix("/"))
            #expect(applicationGroup.children.map(\.name) == entry.expectedApplicationNames)
            #expect(applicationGroup.children.map(\.path) == entry.expectedApplicationNames.map { "APP/\($0)" })
            for leafNode in applicationGroup.children {
                #expect(leafNode.parent === applicationGroup)
                #expect(leafNode.isLeaf)
                #expect(!leafNode.path.hasPrefix("/"))
            }

            // Prove lazy loading: removing the never-opened APP/sharedcache on-disk binary
            // after catalog init does not affect opening APP/roottask, while requesting the
            // deleted APP/sharedcache returns nil cleanly.
            let inspectedBundle = try ExclaveBundle(url: bundleURL, cacheDirectory: cacheDirectory)
            let sharedCacheCompartmentURL = try #require(inspectedBundle.compartment(at: "APP/sharedcache")?.fileURL)
            try FileManager.default.removeItem(at: sharedCacheCompartmentURL)

            // Lazy Mach-O loading and chained fixups validation on APP/roottask.
            let kernelMachO = try #require(catalog.machO(forImagePath: "SYSTEM/kernel"))
            #expect(kernelMachO.is64Bit)
            #expect(kernelMachO.header.cpuType == .arm64)
            #expect(kernelMachO.header.fileType == .preload)

            let roottaskMachO = try #require(catalog.machO(forImagePath: "APP/roottask"))
            #expect(roottaskMachO.is64Bit)
            #expect(roottaskMachO.header.cpuType == .arm64)
            #expect(roottaskMachO.header.fileType == .execute)
            let chainedFixups = try #require(roottaskMachO.dyldChainedFixups)
            #expect(chainedFixups.header != nil)
            let expectedSymbol = try #require(entry.fixture.expectedChainedFixupSymbolByPath["APP/roottask"])
            #expect(chainedFixups.imports.count == 1)
            #expect(chainedFixups.symbolName(for: chainedFixups.imports[0].info.nameOffset) == expectedSymbol)

            // Subsequent lookup returns the cached MachOFile instance.
            let cachedRoottaskMachO = try #require(catalog.machO(forImagePath: "APP/roottask"))
            #expect(ObjectIdentifier(roottaskMachO) == ObjectIdentifier(cachedRoottaskMachO))

            // The deleted, never-opened APP/sharedcache compartment returns nil cleanly.
            #expect(catalog.machO(forImagePath: "APP/sharedcache") == nil)

            // Unknown compartment path returns nil.
            #expect(catalog.machO(forImagePath: "APP/does_not_exist") == nil)
            #expect(catalog.machO(forImagePath: "/SYSTEM/kernel") == nil)
        }
    }

    @Test("exclaveCoreBundle ignores dependencyCache and never attaches a paired cache group")
    func exclaveCoreBundleIgnoresDependencyCache() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let bundleURL = temporaryDirectory.appendingPathComponent("self-contained.im4p", isDirectory: false)
        let cacheDirectory = temporaryDirectory.appendingPathComponent("ExclaveCache", isDirectory: true)
        try SyntheticExclaveBundleBuilder.makeReconstructableType3IM4PFixture().data.write(to: bundleURL)

        var file = try RuntimeFile(contentsOf: bundleURL)
        file.dependencyCache = .systemExclaveKitDyldSharedCache

        // Even with hostExclaveKitCacheURL == nil and dependencyCache set, opening succeeds
        // and mounts no paired cache group because ExclaveCore compartments are self-contained.
        let catalog = try RuntimeFileImageCatalog(
            file: file,
            exclaveBundleCacheDirectory: cacheDirectory,
            hostExclaveKitCacheURLProvider: { nil }
        )
        #expect(catalog.rootNodes().count == 1)
        #expect(catalog.imagePaths() == ["SYSTEM/kernel", "APP/roottask", "APP/sharedcache"])
        #expect(catalog.sharedCacheImageFiles() == nil)
        #expect(catalog.dependencySearchPaths(forImageAt: "APP/roottask").isEmpty)
    }

    @Test("corrupted exclaveCoreBundle surfaces RuntimeFileError.unreadableContent")
    func corruptedExclaveCoreBundleThrowsUnreadableContent() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let brokenBundleURL = temporaryDirectory.appendingPathComponent("broken.bund", isDirectory: false)
        let cacheDirectory = temporaryDirectory.appendingPathComponent("ExclaveCache", isDirectory: true)
        try SyntheticExclaveBundleBuilder.makeRawType4BundleStub(additionalBodySize: 64).write(to: brokenBundleURL)

        let file = try RuntimeFile(contentsOf: brokenBundleURL)
        #expect(file.content == .exclaveCoreBundle)

        do {
            _ = try RuntimeFileImageCatalog(
                file: file,
                exclaveBundleCacheDirectory: cacheDirectory
            )
            Issue.record("expected truncated BUND stub to fail unpacking in RuntimeFileImageCatalog")
        } catch let error as RuntimeFileError {
            guard case .unreadableContent(let errorURL, let reason) = error else {
                Issue.record("expected .unreadableContent, got \(error)")
                return
            }
            #expect(errorURL == file.url)
            #expect(!reason.isEmpty)
        }
    }

    @Test("RuntimeEngine opens a synthetic ExclaveCore bundle in-process, lists compartments, and reads compartment images")
    func runtimeEngineOpensSyntheticExclaveCoreBundleInProcess() async throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let bundleURL = temporaryDirectory.appendingPathComponent("engine-type4.im4p", isDirectory: false)
        let cacheDirectory = temporaryDirectory.appendingPathComponent("ExclaveCache", isDirectory: true)
        try SyntheticExclaveBundleBuilder.makeReconstructableType4IM4PFixture().data.write(to: bundleURL)

        let file = try RuntimeFile(contentsOf: bundleURL)
        let engine = try RuntimeEngine(
            reading: file,
            engineID: "ExclaveFileModeTests.engine",
            exclaveBundleCacheDirectory: cacheDirectory
        )
        try await engine.connect()
        do {
            let expectedPaths = ["SYSTEM/kernel", "APP/hib_server", "APP/roottask", "APP/sharedcache"]
            #expect(await engine.imageList == expectedPaths)

            let rootNode = try #require(engine.imageNodes.first)
            #expect(engine.imageNodes.count == 1)
            #expect(rootNode.name == "engine-type4.im4p")
            #expect(rootNode.children.map(\.name) == ["SYSTEM", "APP"])
            #expect(rootNode.children[1].children.map(\.path) == ["APP/hib_server", "APP/roottask", "APP/sharedcache"])

            #expect(await engine.canOpenImage(at: "SYSTEM/kernel"))
            #expect(await engine.canOpenImage(at: "APP/roottask"))
            #expect(await engine.canOpenImage(at: "APP/hib_server"))
            #expect(!(await engine.canOpenImage(at: "APP/does_not_exist")))

            let roottaskObjects = try await engine.objects(in: "APP/roottask")
            #expect(roottaskObjects.isEmpty)

            await engine.stop()
        } catch {
            await engine.stop()
            throw error
        }
    }

    #if os(macOS)
    @Test("standalone ExclaveKit binary paired with .systemExclaveKitDyldSharedCache mounts the ExclaveKit Cache dependency group and loads cache images")
    func standaloneBinaryPairedWithSystemExclaveKitCache() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let binaryURL = temporaryDirectory.appendingPathComponent("SampleExclaveKit.dylib", isDirectory: false)
        try Self.writeHeaderOnlyMachO(platform: .macOSExclaveKit, to: binaryURL)

        var file = try RuntimeFile(contentsOf: binaryURL)
        #expect(file.isExclaveKitBinary)
        file.dependencyCache = .systemExclaveKitDyldSharedCache

        // Missing host ExclaveKit cache fails with dependencyCacheUnavailable.
        do {
            _ = try RuntimeFileImageCatalog(file: file, hostExclaveKitCacheURLProvider: { nil })
            Issue.record("expected nil hostExclaveKitCacheURL to throw dependencyCacheUnavailable")
        } catch let error as RuntimeFileError {
            guard case .dependencyCacheUnavailable = error else {
                Issue.record("expected .dependencyCacheUnavailable, got \(error)")
                return
            }
        }

        // Non-cache file at hostExclaveKitCacheURL fails with dependencyCacheUnavailable.
        do {
            _ = try RuntimeFileImageCatalog(file: file, hostExclaveKitCacheURLProvider: { binaryURL })
            Issue.record("expected non-cache hostExclaveKitCacheURL to throw dependencyCacheUnavailable")
        } catch let error as RuntimeFileError {
            guard case .dependencyCacheUnavailable = error else {
                Issue.record("expected .dependencyCacheUnavailable, got \(error)")
                return
            }
        }

        // Valid dyld shared cache mounts as a second root group named RuntimeExclaveKit.imageRootNodeName.
        let validCacheURL = try #require(
            RuntimeDriverKitSharedCache.mainFileURL() ?? FullDyldCache.host?.url
        )
        let catalog = try RuntimeFileImageCatalog(
            file: file,
            hostExclaveKitCacheURLProvider: { validCacheURL }
        )

        #expect(catalog.rootNodes().map(\.name) == [file.displayName, RuntimeExclaveKit.imageRootNodeName])
        let pairedImagePath = try #require(catalog.imagePaths().first(where: { $0 != file.url.path }))
        #expect(catalog.isSharedCacheImage(pairedImagePath))
        #expect(!catalog.isSharedCacheImage(file.url.path))
        #expect(catalog.machO(forImagePath: pairedImagePath) != nil)
        #expect(catalog.sharedCacheImageFiles() != nil)
        let searchPaths = catalog.dependencySearchPaths(forImageAt: file.url.path)
        #expect(searchPaths.contains(.dyldSharedCache(path: validCacheURL.standardizedFileURL.resolvingSymlinksInPath().path))
            || searchPaths.contains(.dyldSharedCache(path: validCacheURL.path)))
    }
    #endif
    #endif

    // MARK: - Open-Source Build (`MachOExclaveKit` trait disabled)

    #if !MachOExclaveKit
    @Test("open-source build rejects exclaveCoreBundle and systemExclaveKitDyldSharedCache in RuntimeFileImageCatalog")
    func openSourceCatalogRejectsExclaveFilesAndDependencyCache() throws {
        let temporaryDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        #expect(RuntimeExclaveKit.cachedHostFullCache == nil)

        let exclaveFile = RuntimeFile(
            url: temporaryDirectory.appendingPathComponent("exclavecore_bundle.im4p", isDirectory: false),
            content: .exclaveCoreBundle,
            dependencyCache: nil,
            platform: nil,
            displayName: "exclavecore_bundle.im4p"
        )
        #expect(throws: RuntimeFileError.exclaveSupportUnavailableInThisBuild(exclaveFile.url)) {
            _ = try RuntimeFileImageCatalog(file: exclaveFile)
        }

        let binaryURL = temporaryDirectory.appendingPathComponent("SampleExclaveKit.dylib", isDirectory: false)
        try Self.writeHeaderOnlyMachO(platform: .macOSExclaveKit, to: binaryURL)
        var pairedFile = try RuntimeFile(contentsOf: binaryURL)
        pairedFile.dependencyCache = .systemExclaveKitDyldSharedCache

        do {
            _ = try RuntimeFileImageCatalog(file: pairedFile)
            Issue.record("expected .systemExclaveKitDyldSharedCache to throw dependencyCacheUnavailable in open-source build")
        } catch let error as RuntimeFileError {
            guard case .dependencyCacheUnavailable = error else {
                Issue.record("expected .dependencyCacheUnavailable, got \(error)")
                return
            }
        }
    }
    #endif

    // MARK: - Fixtures

    private static func makeTemporaryDirectory() throws -> URL {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExclaveFileModeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        return directoryURL
    }

    private static func writeHeaderOnlyMachO(platform: MachOKit.Platform, to fileURL: URL) throws {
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
        machOData.append(Data(count: 4096 - machOData.count))
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try machOData.write(to: fileURL)
    }
}

#if MachOExclaveKit
@Suite("Exclave real-firmware end-to-end integration", .serialized)
struct ExclaveRealFirmwareIntegrationTests {
    @Test("Opens real ExclaveCore Type 3 and Type 4 bundles through RuntimeEngine, builds two-level trees, and prints Swift interfaces")
    func opensRealExclaveCoreBundlesAndPrintsSwiftInterfaces() async throws {
        let environment = ProcessInfo.processInfo.environment
        let candidateFixtures: [(label: String, path: String?, expectsHibServer: Bool)] = [
            ("iOS Type 3", environment["RUNTIME_VIEWER_REAL_EXCLAVE_IOS_BUNDLE_PATH"], false),
            ("macOS Type 4", environment["RUNTIME_VIEWER_REAL_EXCLAVE_MACOS_BUNDLE_PATH"], true),
        ]
        let availableFixtures = candidateFixtures.compactMap { fixture -> (label: String, url: URL, expectsHibServer: Bool)? in
            guard let path = fixture.path, !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
            return (fixture.label, URL(fileURLWithPath: path), fixture.expectsHibServer)
        }
        guard !availableFixtures.isEmpty else { return }

        for fixture in availableFixtures {
            let temporaryCacheDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("ExclaveRealFirmware-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: temporaryCacheDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temporaryCacheDirectory) }

            let file = try RuntimeFile(contentsOf: fixture.url)
            #expect(file.content == .exclaveCoreBundle)

            let engine = try RuntimeEngine(
                reading: file,
                exclaveBundleCacheDirectory: temporaryCacheDirectory
            )
            try await engine.connect()
            do {
                let imageNodes = engine.imageNodes
                let rootNode = try #require(imageNodes.first)
                #expect(rootNode.preservesChildOrder)
                #expect(rootNode.children.map(\.name) == ["SYSTEM", "APP"])
                #expect(rootNode.displayOrderedChildren.map(\.name) == ["SYSTEM", "APP"])

                let systemLeaves = rootNode.children[0].children
                let applicationLeaves = rootNode.children[1].children
                #expect(systemLeaves.map(\.path) == ["SYSTEM/kernel"])
                #expect(applicationLeaves.map(\.path).contains("APP/roottask"))
                #expect(applicationLeaves.map(\.path).contains("APP/sharedcache"))
                #expect(applicationLeaves.map(\.path).contains("APP/hib_server") == fixture.expectsHibServer)

                for (compartmentPath, minimumSwiftCount) in [("APP/roottask", 500), ("APP/sharedcache", 2000)] {
                    try await engine.loadImage(at: compartmentPath)
                    let objects = try await engine.objects(in: compartmentPath)
                    let swiftObjects = objects.filter(\.kind.isSwift)
                    #expect(swiftObjects.count >= minimumSwiftCount, "\(fixture.label) \(compartmentPath) swift count \(swiftObjects.count) < \(minimumSwiftCount)")
                    let sampleSwiftObject = try #require(swiftObjects.first)
                    let interface = try #require(try await engine.interface(for: sampleSwiftObject, options: RuntimeObjectInterface.GenerationOptions()))
                    #expect(!interface.interfaceString.string.isEmpty)
                }
                await engine.stop()
            } catch {
                await engine.stop()
                throw error
            }
        }
    }

    @Test("Rejects real encrypted ExclaveOS AEA archive with encryptedExclaveArchive error")
    func rejectsRealEncryptedExclaveArchive() throws {
        guard let encryptedArchivePath = ProcessInfo.processInfo.environment["RUNTIME_VIEWER_REAL_EXCLAVE_AEA_PATH"],
              !encryptedArchivePath.isEmpty,
              FileManager.default.fileExists(atPath: encryptedArchivePath) else {
            return
        }
        let archiveURL = URL(fileURLWithPath: encryptedArchivePath)
        let standardizedArchiveURL = archiveURL.standardizedFileURL.resolvingSymlinksInPath()
        #expect(throws: RuntimeFileError.encryptedExclaveArchive(standardizedArchiveURL)) {
            _ = try RuntimeFile(contentsOf: archiveURL)
        }
    }

    @Test("Opens real decrypted ExclaveKit dyld shared cache, persists Find corpus to DerivedData, and hits cache on reopen")
    func opensRealExclaveKitSharedCacheAndPersistsDerivedData() async throws {
        guard let cachePath = ProcessInfo.processInfo.environment["RUNTIME_VIEWER_REAL_EXCLAVEKIT_CACHE_PATH"],
              !cachePath.isEmpty,
              FileManager.default.fileExists(atPath: cachePath) else {
            return
        }
        let cacheURL = URL(fileURLWithPath: cachePath)
        let file = try RuntimeFile(contentsOf: cacheURL)
        #expect(file.content == .dyldSharedCache)
        #expect(file.isExclaveKitBinary)
        #expect(file.platform?.name == RuntimeFile.Platform.name(of: .macOSExclaveKit))

        let derivedDataSystemIdentity = try #require(RuntimeDerivedData.systemIdentity(forCacheImagesOf: file))
        #expect(derivedDataSystemIdentity.platform == .macOSExclaveKit)

        let derivedDataDirectory = try DerivedDataTestDirectory()
        let derivedDataStore = DerivedDataTestIdentities.store(
            in: derivedDataDirectory,
            system: derivedDataSystemIdentity
        )

        let firstEngine = try RuntimeEngine(reading: file)
        try await firstEngine.connect()
        let targetImagePath: String
        let summary: RuntimeInterfaceCorpusBuildSummary
        do {
            await firstEngine.useDerivedDataStore(derivedDataStore)

            let imageList = await firstEngine.imageList
            #expect(imageList.count > 50)
            targetImagePath = try #require(
                imageList.first(where: { $0.hasSuffix("/libobjc.A.dylib") })
                    ?? imageList.first(where: { $0.contains("/Foundation.framework/") })
                    ?? imageList.first
            )

            try await firstEngine.loadImage(at: targetImagePath)
            summary = try await firstEngine.buildInterfaceCorpus(for: targetImagePath, transformer: .default)
            #expect(summary.objectCount > 0)
            await firstEngine.stop()
        } catch {
            await firstEngine.stop()
            throw error
        }

        let secondEngine = try RuntimeEngine(reading: file)
        try await secondEngine.connect()
        do {
            await secondEngine.useDerivedDataStore(derivedDataStore)
            #expect(try await !secondEngine.isImageIndexed(path: targetImagePath))
            let restoreResult = try await secondEngine.restoreInterfaceCorpora(for: [targetImagePath], transformer: .default)
            #expect(restoreResult.restoredImagesByImagePath[targetImagePath]?.summary == summary)
            await secondEngine.stop()
        } catch {
            await secondEngine.stop()
            throw error
        }
    }
}
#endif
