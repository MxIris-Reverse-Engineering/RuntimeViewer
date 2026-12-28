#if os(macOS)

import Foundation
import MachOKit
import Testing
import Dependencies
import RuntimeViewerArchitectures
import RuntimeViewerCore
@testable import RuntimeViewerCommunication
@testable import RuntimeViewerEngineManagement
@testable import RuntimeViewerAppCore
@testable import RuntimeViewerSettings
import RuntimeViewerAppTestingSupport

/// AppCore integration for the built-in ExclaveKit cache engine, ExclaveCore
/// bundles, and ExclaveKit dependency-cache pairing: source switching wakes a
/// suspended ExclaveKit engine on demand, Load Frameworks is disabled on
/// `.exclaveKitCache`, ContentPlaceholder shows `Reading "My Mac (ExclaveKit)"…`,
/// Dependency Cache choices return empty for `.exclaveCoreBundle` and include
/// `"This Mac's ExclaveKit Cache"` for pairable ExclaveKit binaries and folders
/// when available, Sidebar omits "Show in Finder" for non-filesystem ExclaveCore
/// compartment nodes, `RuntimeImageKind` classifies compartment groups and leaves
/// accurately, and letting go in in-process mode preserves the built-in system source.
@Suite("ExclaveKit AppCore integration", .serialized)
@MainActor
struct ExclaveKitAppCoreTests {
    @Test("Switching to a suspended ExclaveKit cache engine wakes it and triggers the main route immediately")
    func switchSourceWakesSuspendedExclaveKitEngine() async throws {
        let stubFile = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        host.activate()
        defer { Task { await host.stop() } }

        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { file in
                    .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
                }
            ),
            sharedCacheEligibility: .unavailable
        )
        await manager.launchSystemRuntimeEngines()
        let exclaveKitEngine = try #require(manager.currentExclaveKitCacheRuntimeEngine)
        #expect(manager.isFileEngineSuspended(exclaveKitEngine))

        let environment = ViewModelTestEnvironment(runtimeEngine: nil)
        let router = MockRouter<MainRoute>()
        let viewModel = withDependencies {
            $0.runtimeEngineManager = manager
        } operation: {
            environment.make { MainViewModel(documentState: environment.documentState, router: router) }
        }
        let switchSource = PublishRelay<String>()
        let output = viewModel.transform(MainViewModel.Input(
            sidebarBackClick: .empty(),
            navigationPreviousClick: .empty(),
            navigationNextClick: .empty(),
            navigationHistorySelected: .empty(),
            saveClick: .empty(),
            switchSource: switchSource.asSignal(),
            generationOptionsClick: .empty(),
            increaseFontSize: .empty(),
            decreaseFontSize: .empty(),
            resetFontSize: .empty(),
            loadFrameworksClick: .empty(),
            attachToProcessClick: .empty(),
            mcpStatusClick: .empty(),
            activityClick: .empty(),
            frameworksSelected: .empty(),
            saveLocationSelected: .empty(),
            dependencyCacheSelected: .empty()
        ))
        defer { withExtendedLifetime((environment, viewModel, output)) {} }

        switchSource.accept(exclaveKitEngine.engineID)

        let switched = await pollUntil(timeout: .seconds(15)) {
            router.triggeredRoutes.contains { route in
                if case .main(let targetEngine) = route { return targetEngine === exclaveKitEngine }
                return false
            } && exclaveKitEngine.state == .connected
        }
        #expect(switched, "switching to ExclaveKit cache should wake the engine and route the window to it")
        #expect(!manager.isFileEngineSuspended(exclaveKitEngine))
    }

    @Test("MainViewModel disables Load Frameworks on ExclaveKit cache and ignores selected framework URLs")
    func loadFrameworksIsDisabledOnExclaveKitCache() async throws {
        let engine = RuntimeEngine(source: .exclaveKitCache, engineID: "ExclaveKitAppCoreTests.load-frameworks.\(UUID().uuidString)")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let router = MockRouter<MainRoute>()
        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .unavailable,
            sharedCacheEligibility: .unavailable
        )
        let viewModel = withDependencies {
            $0.runtimeEngineManager = manager
        } operation: {
            environment.make { MainViewModel(documentState: environment.documentState, router: router) }
        }
        let frameworksSelected = PublishRelay<[URL]>()
        let output = viewModel.transform(MainViewModel.Input(
            sidebarBackClick: .empty(),
            navigationPreviousClick: .empty(),
            navigationNextClick: .empty(),
            navigationHistorySelected: .empty(),
            saveClick: .empty(),
            switchSource: .empty(),
            generationOptionsClick: .empty(),
            increaseFontSize: .empty(),
            decreaseFontSize: .empty(),
            resetFontSize: .empty(),
            loadFrameworksClick: .empty(),
            attachToProcessClick: .empty(),
            mcpStatusClick: .empty(),
            activityClick: .empty(),
            frameworksSelected: frameworksSelected.asSignal(),
            saveLocationSelected: .empty(),
            dependencyCacheSelected: .empty()
        ))
        defer { withExtendedLifetime((environment, viewModel, output)) {} }

        frameworksSelected.accept([URL(fileURLWithPath: "/usr/bin/true")])

        #expect(try await nextValue(from: output.isLoadFrameworksEnabled) == false)
        #expect(router.triggeredRoutes.isEmpty)
    }

    @Test("ContentPlaceholder shows Reading My Mac (ExclaveKit) while the ExclaveKit cache engine connects")
    func contentPlaceholderShowsReadingExclaveKitWhileConnecting() async throws {
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        let stubFile = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        let engine = RuntimeEngine(source: .exclaveKitCache, engineID: "ExclaveKitAppCoreTests.placeholder")
        let recorder = ExclavePlaceholderRecorder()
        let subscription = ContentPlaceholderViewModel.placeholders(for: engine).subscribeOnNext { placeholder in
            recorder.record(placeholder)
        }
        defer {
            subscription.dispose()
            Task { await host.stop() }
        }

        let credential = RuntimeConnectionCredential.xpcService(
            .anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: stubFile)))
        )
        let connectingTask = Task { try await engine.connect(credential: credential) }

        #expect(await pollUntil(timeout: .seconds(15)) {
            recorder.placeholders.last == .readingFile(named: "My Mac (ExclaveKit)")
        })

        host.activate()
        try await connectingTask.value

        #expect(await pollUntil(timeout: .seconds(15)) {
            recorder.placeholders.last == .noSelection
        })
        #expect(recorder.placeholders.contains(.readingFile(named: "My Mac (ExclaveKit)")))
    }

    @Test("Dependency Cache choices return empty for ExclaveCore bundles and built-in ExclaveKit caches, and include This Mac's ExclaveKit Cache when pairable and available")
    func dependencyCacheChoicesForExclaveCoreAndExclaveKit() async throws {
        let builtInExclaveKitCacheFile = RuntimeFile(
            url: URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/ExclaveOS/System/ExclaveKit/System/Library/dyld/dyld_shared_cache_arm64e"),
            content: .dyldSharedCache,
            dependencyCache: nil,
            platform: RuntimeFile.Platform(name: "macOSExclaveKit", version: "27.0"),
            displayName: RuntimeExclaveKit.imageRootNodeName,
            isExclaveKitBinary: true
        )
        let builtInCacheManager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { builtInExclaveKitCacheFile },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        await builtInCacheManager.launchSystemRuntimeEngines()
        let builtInCacheEngine = try #require(builtInCacheManager.currentExclaveKitCacheRuntimeEngine)
        let builtInCacheChoices = RuntimeFileDependencyCaches.choices(
            for: builtInCacheEngine,
            runtimeEngineManager: builtInCacheManager,
            settings: .preview,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: true
        )
        #expect(builtInCacheChoices.isEmpty, "a dyld shared cache itself has no dependency cache choices")

        let exclaveCoreBundleFile = RuntimeFile(
            url: URL(fileURLWithPath: "/tmp/exclavecore_bundle.t8150.RELEASE.im4p"),
            content: .exclaveCoreBundle,
            dependencyCache: nil,
            platform: nil,
            displayName: "exclavecore_bundle.t8150.RELEASE.im4p"
        )
        let bundleManager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { exclaveCoreBundleFile },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        await bundleManager.launchSystemRuntimeEngines()
        let bundleEngine = try #require(bundleManager.currentExclaveKitCacheRuntimeEngine)
        let bundleChoices = RuntimeFileDependencyCaches.choices(
            for: bundleEngine,
            runtimeEngineManager: bundleManager,
            settings: .preview,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: true
        )
        #expect(bundleChoices.isEmpty, "ExclaveCore bundles are self-contained and offer no dependency cache choices")

        let standaloneExclaveKitBinary = RuntimeFile(
            url: URL(fileURLWithPath: "/tmp/DeviceProximityDetection"),
            content: .machO(slice: nil),
            dependencyCache: .systemExclaveKitDyldSharedCache,
            platform: RuntimeFile.Platform(name: "macOSExclaveKit", version: "27.0"),
            displayName: "DeviceProximityDetection",
            isExclaveKitBinary: true
        )
        let binaryManager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { standaloneExclaveKitBinary },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        await binaryManager.launchSystemRuntimeEngines()
        let binaryEngine = try #require(binaryManager.currentExclaveKitCacheRuntimeEngine)

        let binaryChoicesWhenAvailable = RuntimeFileDependencyCaches.choices(
            for: binaryEngine,
            runtimeEngineManager: binaryManager,
            settings: .preview,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: true
        )
        #expect(binaryChoicesWhenAvailable.contains {
            $0.title == "This Mac's ExclaveKit Cache"
                && $0.dependencyCache == .systemExclaveKitDyldSharedCache
                && $0.isCurrent
        })

        let binaryChoicesWithoutHostCache = RuntimeFileDependencyCaches.choices(
            for: binaryEngine,
            runtimeEngineManager: binaryManager,
            settings: .preview,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: false
        )
        #expect(!binaryChoicesWithoutHostCache.contains { $0.dependencyCache == .systemExclaveKitDyldSharedCache })

        let binaryChoicesInOpenSource = RuntimeFileDependencyCaches.choices(
            for: binaryEngine,
            runtimeEngineManager: binaryManager,
            settings: .preview,
            isExclaveKitAvailable: false,
            hasThisDevicesExclaveKitCache: true
        )
        #expect(!binaryChoicesInOpenSource.contains { $0.dependencyCache == .systemExclaveKitDyldSharedCache })

        let standardMacOSBinary = RuntimeFile(
            url: URL(fileURLWithPath: "/usr/bin/true"),
            content: .machO(slice: nil),
            dependencyCache: .systemDyldSharedCache,
            platform: RuntimeFile.Platform(name: "macOS", version: "27.0"),
            displayName: "true",
            isExclaveKitBinary: false
        )
        let macOSBinaryManager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { standardMacOSBinary },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        await macOSBinaryManager.launchSystemRuntimeEngines()
        let macOSBinaryEngine = try #require(macOSBinaryManager.currentExclaveKitCacheRuntimeEngine)
        let macOSBinaryChoices = RuntimeFileDependencyCaches.choices(
            for: macOSBinaryEngine,
            runtimeEngineManager: macOSBinaryManager,
            settings: .preview,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: true
        )
        #expect(!macOSBinaryChoices.contains { $0.dependencyCache == .systemExclaveKitDyldSharedCache })

        // Folder mode also offers This Mac's ExclaveKit Cache when available and formats registered ExclaveKit caches.
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appending(path: "ExclaveKitAppCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: "/usr/bin/true"),
            to: temporaryDirectory.appending(path: "true")
        )

        let folderManager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .unavailable,
            sharedCacheEligibility: .unavailable
        )
        folderManager.fileReading = .inThisProcess
        let folderFile = try RuntimeFile(contentsOf: temporaryDirectory)
        let folderEngine = try await folderManager.runtimeEngine(reading: folderFile)
        defer { folderManager.terminateRuntimeEngine(for: folderEngine.source) }

        let settings = SettingsAccess.preview
        settings.file.dependencyCaches = [
            Settings.File.DependencyCache(
                path: "/Caches/ExclaveKit-27.0/dyld_shared_cache_arm64e",
                platformName: "macOSExclaveKit",
                version: "27.0",
                architecture: "arm64e",
                uuid: UUID().uuidString
            ),
        ]

        let folderChoicesWhenAvailable = RuntimeFileDependencyCaches.choices(
            for: folderEngine,
            runtimeEngineManager: folderManager,
            settings: settings,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: true
        )
        #expect(folderChoicesWhenAvailable.contains {
            $0.title == "This Mac's ExclaveKit Cache"
                && $0.dependencyCache == .systemExclaveKitDyldSharedCache
                && !$0.isCurrent
        })
        #expect(folderChoicesWhenAvailable.contains { $0.title.hasPrefix("macOS ExclaveKit 27.0 (arm64e)") })

        let defaultFolderChoices = RuntimeFileDependencyCaches.choices(
            for: folderEngine,
            runtimeEngineManager: folderManager,
            settings: settings
        )
        let expectsDefaultExclaveChoice = RuntimeExclaveKit.isAvailable && RuntimeExclaveKit.hostCacheURL() != nil
        #expect(
            defaultFolderChoices.contains {
                $0.title == "This Mac's ExclaveKit Cache" && $0.dependencyCache == .systemExclaveKitDyldSharedCache
            } == expectsDefaultExclaveChoice
        )
    }

    @Test("Sidebar treats ExclaveKit cache as on this Mac and omits Show in Finder for ExclaveCore compartment nodes")
    func sidebarTreatsExclaveKitAsOnThisMacAndOmitsShowInFinderForCompartments() throws {
        #expect(SidebarRootViewModel.isOnThisMac(.exclaveKitCache))

        let fileEngine = try RuntimeEngine(
            reading: try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true")),
            engineID: "ExclaveKitAppCoreTests.sidebar-actions"
        )
        let environment = ViewModelTestEnvironment(runtimeEngine: fileEngine)
        let router = MockRouter<SidebarRootRoute>()
        let viewModel = environment.make {
            SidebarRootViewModel(documentState: environment.documentState, router: router, nodesSource: .empty())
        }

        let rootNode = RuntimeImageNode("exclavecore_bundle.t8150.RELEASE.im4p")
        let systemGroup = rootNode.child(named: "SYSTEM")
        let kernelLeaf = systemGroup.child(named: "kernel", explicitPath: "SYSTEM/kernel")
        let applicationGroup = rootNode.child(named: "APP")
        let roottaskLeaf = applicationGroup.child(named: "roottask", explicitPath: "APP/roottask")

        #expect(!viewModel.imageActions(for: kernelLeaf).contains(.showInFinder))
        #expect(!viewModel.imageActions(for: roottaskLeaf).contains(.showInFinder))
        #expect(viewModel.imageActions(for: kernelLeaf).contains(.open))
    }

    @Test("Letting go of the built-in ExclaveKit engine in in-process mode leaves it listed in systemRuntimeEngines")
    func letGoOfExclaveKitInProcessDoesNotRemoveSystemSource() async throws {
        let stubFile = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        manager.fileReading = .inThisProcess
        let opener = withDependencies {
            $0.runtimeEngineManager = manager
            $0.settings = .preview
        } operation: {
            RuntimeFileOpener()
        }

        await manager.launchSystemRuntimeEngines()
        let exclaveKitEngine = try #require(manager.currentExclaveKitCacheRuntimeEngine)

        await opener.letGoOfFile(readBy: exclaveKitEngine)

        #expect(manager.systemRuntimeEngines.contains { $0 === exclaveKitEngine })
        #expect(manager.currentExclaveKitCacheRuntimeEngine === exclaveKitEngine)
    }

    @Test("ExclaveCore compartment group nodes and leaf paths resolve to folder and image kinds without misclassifying as kernelExtension")
    func exclaveCoreCompartmentImageKindsAndNamingWordCloud() throws {
        let rootNode = RuntimeImageNode("exclavecore_bundle.t8150.RELEASE.im4p")
        let systemGroup = rootNode.child(named: "SYSTEM")
        let kernelLeaf = systemGroup.child(named: "kernel", explicitPath: "SYSTEM/kernel")
        let applicationGroup = rootNode.child(named: "APP")
        let hibServerLeaf = applicationGroup.child(named: "hib_server", explicitPath: "APP/hib_server")
        let pmmExclaveLeaf = applicationGroup.child(named: "pmm_exclave", explicitPath: "APP/pmm_exclave")
        let roottaskLeaf = applicationGroup.child(named: "roottask", explicitPath: "APP/roottask")
        let sharedCacheLeaf = applicationGroup.child(named: "sharedcache", explicitPath: "APP/sharedcache")
        let dottedCompartmentLeaf = applicationGroup.child(named: "com.apple.exclave.service", explicitPath: "APP/com.apple.exclave.service")

        #expect(rootNode.kind == .folder)
        #expect(systemGroup.kind == .folder)
        #expect(applicationGroup.kind == .folder)

        for compartmentLeaf in [kernelLeaf, hibServerLeaf, pmmExclaveLeaf, roottaskLeaf, sharedCacheLeaf, dottedCompartmentLeaf] {
            #expect(compartmentLeaf.kind == .image)
            #expect(RuntimeImageKind(ofImageAt: compartmentLeaf.path) == .image)
            #expect(RuntimeImageKind(imageFileAt: compartmentLeaf.path) == .image)
        }

        let environment = ViewModelTestEnvironment(runtimeEngine: nil)
        let router = MockRouter<NamingWordCloudRoute>()
        let wordCloudViewModel = environment.make {
            NamingWordCloudViewModel(
                imagePath: "APP/roottask",
                documentState: environment.documentState,
                router: router
            )
        }
        #expect(wordCloudViewModel.imageName == "roottask")
        #expect(wordCloudViewModel.windowSubtitle == "roottask")
    }

    @Test("ExclaveCore two-level tree keeps SYSTEM before APP in sidebar cells and batch export tree")
    func exclaveCoreTreePreservesSystemBeforeAppInSidebarAndBatchExport() {
        let rootNode = RuntimeImageNode("exclavecore_bundle.t8150.RELEASE.im4p", preservesChildOrder: true)
        let systemGroup = rootNode.child(named: "SYSTEM", explicitPath: "SYSTEM")
        systemGroup.child(named: "kernel", explicitPath: "SYSTEM/kernel")
        let applicationGroup = rootNode.child(named: "APP", explicitPath: "APP")
        applicationGroup.child(named: "pmm_exclave", explicitPath: "APP/pmm_exclave")
        applicationGroup.child(named: "roottask", explicitPath: "APP/roottask")
        applicationGroup.child(named: "sharedcache", explicitPath: "APP/sharedcache")

        let sidebarRootCell = SidebarRootCellViewModel(node: rootNode)
        #expect(sidebarRootCell.children.map(\.node.name) == ["SYSTEM", "APP"])

        var exportedImageNodes: [BatchExportingImageTreeNode] = []
        let batchExportRoot = BatchExportingImageTreeNode(rootImageNode: rootNode, imageNodes: &exportedImageNodes)
        #expect(batchExportRoot.allChildren.map(\.name) == ["SYSTEM", "APP"])
        #expect(exportedImageNodes.map(\.imagePath) == ["SYSTEM/kernel", "APP/pmm_exclave", "APP/roottask", "APP/sharedcache"])

        // Default nodes (preservesChildOrder == false) continue sorting alphabetically.
        let standardRootNode = RuntimeImageNode("standard-folder")
        standardRootNode.child(named: "SYSTEM")
        standardRootNode.child(named: "APP")
        #expect(SidebarRootCellViewModel(node: standardRootNode).children.map(\.node.name) == ["APP", "SYSTEM"])
    }

    @Test("Offline unregistered sibling ExclaveKit cache appears checked in Dependency Cache choices and stays selectable after switching to None")
    func offlineUnregisteredSiblingExclaveKitCacheAppearsCheckedAndReselectable() async throws {
        RuntimeFileDependencyCaches.resetRememberedSiblingExclaveKitCaches()
        defer { RuntimeFileDependencyCaches.resetRememberedSiblingExclaveKitCaches() }

        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExclaveKitAppCoreTests-Sibling-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let dyldDirectory = temporaryDirectory
            .appendingPathComponent("System/ExclaveKit/System/Library/dyld", isDirectory: true)
        let frameworkDirectory = temporaryDirectory
            .appendingPathComponent("System/ExclaveKit/System/Library/PrivateFrameworks/SampleExclave.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: dyldDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: frameworkDirectory, withIntermediateDirectories: true)

        let siblingCacheURL = dyldDirectory.appendingPathComponent("dyld_shared_cache_arm64e", isDirectory: false)
        try Data("dyld_v1  arm64e\0".utf8).write(to: siblingCacheURL)
        let frameworkBinaryURL = frameworkDirectory.appendingPathComponent("SampleExclave", isDirectory: false)
        try Data(repeating: 0, count: 16).write(to: frameworkBinaryURL)

        let pairedFile = RuntimeFile(
            url: frameworkBinaryURL,
            content: .machO(slice: nil),
            dependencyCache: .dyldSharedCache(siblingCacheURL),
            platform: RuntimeFile.Platform(name: "iOSExclaveKit", version: "26.5"),
            displayName: "SampleExclave",
            isExclaveKitBinary: true
        )
        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { pairedFile },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        await manager.launchSystemRuntimeEngines()
        let engine = try #require(manager.currentExclaveKitCacheRuntimeEngine)

        // 1. Offline unregistered sibling cache is listed and checked when active,
        //    and remembered in memory without touching disk on MainActor.
        let activeChoices = RuntimeFileDependencyCaches.choices(
            for: engine,
            runtimeEngineManager: manager,
            settings: .preview,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: false
        )
        let activeSiblingChoices = activeChoices.filter { $0.dependencyCache == .dyldSharedCache(siblingCacheURL) }
        #expect(activeSiblingChoices.count == 1)
        #expect(activeSiblingChoices.first?.title == "Sibling ExclaveKit Cache — dyld_shared_cache_arm64e")
        #expect(activeSiblingChoices.first?.isCurrent == true)
        #expect(activeChoices.last?.dependencyCache == nil)
        #expect(activeChoices.last?.isCurrent == false)

        // 2. After switching to None (even if the sibling file is no longer probed on disk),
        //    the remembered sibling cache stays offered from memory so the user can re-select it.
        try FileManager.default.removeItem(at: siblingCacheURL)
        let unpairedFile = RuntimeFile(
            url: frameworkBinaryURL,
            content: .machO(slice: nil),
            dependencyCache: nil,
            platform: RuntimeFile.Platform(name: "iOSExclaveKit", version: "26.5"),
            displayName: "SampleExclave",
            isExclaveKitBinary: true
        )
        let unpairedManager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { unpairedFile },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        await unpairedManager.launchSystemRuntimeEngines()
        let unpairedEngine = try #require(unpairedManager.currentExclaveKitCacheRuntimeEngine)
        let unpairedChoices = RuntimeFileDependencyCaches.choices(
            for: unpairedEngine,
            runtimeEngineManager: unpairedManager,
            settings: .preview,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: false
        )
        let reselectableSiblingChoice = unpairedChoices.first { $0.dependencyCache == .dyldSharedCache(siblingCacheURL) }
        #expect(reselectableSiblingChoice != nil)
        #expect(reselectableSiblingChoice?.title == "Sibling ExclaveKit Cache — dyld_shared_cache_arm64e")
        #expect(reselectableSiblingChoice?.isCurrent == false)
        #expect(unpairedChoices.last?.dependencyCache == nil)
        #expect(unpairedChoices.last?.isCurrent == true)

        // 3. When the sibling cache is already registered in Settings, do not list a duplicate entry.
        let settingsWithRegisteredSibling = SettingsAccess.preview
        settingsWithRegisteredSibling.file.dependencyCaches = [
            Settings.File.DependencyCache(
                path: siblingCacheURL.path,
                platformName: "iOSExclaveKit",
                version: "26.5",
                architecture: "arm64e",
                uuid: UUID().uuidString
            ),
        ]
        let registeredChoices = RuntimeFileDependencyCaches.choices(
            for: engine,
            runtimeEngineManager: manager,
            settings: settingsWithRegisteredSibling,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: false
        )
        #expect(registeredChoices.filter { $0.dependencyCache == .dyldSharedCache(siblingCacheURL) }.count == 1)
        #expect(registeredChoices.first { $0.dependencyCache == .dyldSharedCache(siblingCacheURL) }?.isCurrent == true)

        // 4. When the sibling cache IS this Mac's host ExclaveKit cache, do not duplicate "This Mac's ExclaveKit Cache".
        let hostPairedFile = RuntimeFile(
            url: frameworkBinaryURL,
            content: .machO(slice: nil),
            dependencyCache: .systemExclaveKitDyldSharedCache,
            platform: RuntimeFile.Platform(name: "macOSExclaveKit", version: "27.0"),
            displayName: "SampleExclave",
            isExclaveKitBinary: true
        )
        let hostManager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { hostPairedFile },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        await hostManager.launchSystemRuntimeEngines()
        let hostEngine = try #require(hostManager.currentExclaveKitCacheRuntimeEngine)
        let hostChoices = RuntimeFileDependencyCaches.choices(
            for: hostEngine,
            runtimeEngineManager: hostManager,
            settings: .preview,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: true,
            hostExclaveKitCacheURL: siblingCacheURL
        )
        #expect(hostChoices.contains { $0.dependencyCache == .systemExclaveKitDyldSharedCache && $0.isCurrent })
        #expect(!hostChoices.contains { $0.dependencyCache == .dyldSharedCache(siblingCacheURL) })
    }

    @Test("Dependency Cache choices never scan the filesystem synchronously on MainActor for unremembered ExclaveKit binaries")
    func choicesDoesNotScanFilesystemSynchronouslyOnMainActor() async throws {
        RuntimeFileDependencyCaches.resetRememberedSiblingExclaveKitCaches()
        defer { RuntimeFileDependencyCaches.resetRememberedSiblingExclaveKitCaches() }
        guard RuntimeExclaveKit.isAvailable else { return }

        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExclaveKitAppCoreTests-NoMainActorIO-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let dyldDirectory = temporaryDirectory
            .appendingPathComponent("System/ExclaveKit/System/Library/dyld", isDirectory: true)
        let frameworkDirectory = temporaryDirectory
            .appendingPathComponent("System/ExclaveKit/System/Library/PrivateFrameworks/UnopenedExclave.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: dyldDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: frameworkDirectory, withIntermediateDirectories: true)

        let siblingCacheURL = dyldDirectory.appendingPathComponent("dyld_shared_cache_arm64e", isDirectory: false)
        try Data("dyld_v1  arm64e\0".utf8).write(to: siblingCacheURL)
        let frameworkBinaryURL = frameworkDirectory.appendingPathComponent("UnopenedExclave", isDirectory: false)
        try Data(repeating: 0, count: 16).write(to: frameworkBinaryURL)

        let unpairedFile = RuntimeFile(
            url: frameworkBinaryURL,
            content: .machO(slice: nil),
            dependencyCache: nil,
            platform: RuntimeFile.Platform(name: "iOSExclaveKit", version: "26.5"),
            displayName: "UnopenedExclave",
            isExclaveKitBinary: true
        )
        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { unpairedFile },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        await manager.launchSystemRuntimeEngines()
        let engine = try #require(manager.currentExclaveKitCacheRuntimeEngine)

        // Calling choices(for:) with default arguments must NOT synchronously traverse
        // parent directories on MainActor to discover siblingCacheURL on disk.
        let choices = RuntimeFileDependencyCaches.choices(
            for: engine,
            runtimeEngineManager: manager,
            settings: .preview,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: false
        )
        #expect(
            !choices.contains { choice in
                if case .dyldSharedCache(let url) = choice.dependencyCache {
                    return url.standardizedFileURL.resolvingSymlinksInPath() == siblingCacheURL.standardizedFileURL.resolvingSymlinksInPath()
                }
                return false
            },
            "choices(for:) must not synchronously scan disk on MainActor"
        )
    }

    @Test("Sibling ExclaveKit cache survives S -> R -> None switches, never mislabels registered caches, and clears when reopened without sibling")
    func siblingExclaveKitCacheSurvivesRegisteredSwitchesAndStaysAccurate() async throws {
        RuntimeFileDependencyCaches.resetRememberedSiblingExclaveKitCaches()
        defer { RuntimeFileDependencyCaches.resetRememberedSiblingExclaveKitCaches() }

        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExclaveKitAppCoreTests-R31-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let dyldDirectory = temporaryDirectory
            .appendingPathComponent("System/ExclaveKit/System/Library/dyld", isDirectory: true)
        let frameworkDirectory = temporaryDirectory
            .appendingPathComponent("System/ExclaveKit/System/Library/PrivateFrameworks/SwitchExclave.framework", isDirectory: true)
        let registeredDirectory = temporaryDirectory
            .appendingPathComponent("RegisteredCaches", isDirectory: true)
        try FileManager.default.createDirectory(at: dyldDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: frameworkDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: registeredDirectory, withIntermediateDirectories: true)

        let siblingCacheURL = dyldDirectory
            .appendingPathComponent("dyld_shared_cache_arm64e", isDirectory: false)
            .standardizedFileURL.resolvingSymlinksInPath()
        try Data("dyld_v1  arm64e\0".utf8).write(to: siblingCacheURL)
        let registeredCacheURL = registeredDirectory
            .appendingPathComponent("dyld_shared_cache_registered", isDirectory: false)
            .standardizedFileURL.resolvingSymlinksInPath()
        try Data("dyld_v1  arm64e\0".utf8).write(to: registeredCacheURL)
        let frameworkBinaryURL = frameworkDirectory
            .appendingPathComponent("SwitchExclave", isDirectory: false)
            .standardizedFileURL.resolvingSymlinksInPath()
        try Self.writeHeaderOnlyIOSExclaveKitMachO(to: frameworkBinaryURL)

        let settingsWithRegistered = SettingsAccess.preview
        settingsWithRegistered.file.dependencyCaches = [
            Settings.File.DependencyCache(
                path: registeredCacheURL.path,
                platformName: "iOSExclaveKit",
                version: "26.5",
                architecture: "arm64e",
                uuid: UUID().uuidString
            ),
        ]

        // 1. S -> R -> None must keep sibling S selectable instead of overwriting it with registered R.
        let initialSiblingFile = RuntimeFile(
            url: frameworkBinaryURL,
            content: .machO(slice: nil),
            dependencyCache: .dyldSharedCache(siblingCacheURL),
            platform: RuntimeFile.Platform(name: "iOSExclaveKit", version: "26.5"),
            displayName: "SwitchExclave",
            isExclaveKitBinary: true
        )
        let siblingManager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { initialSiblingFile },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        await siblingManager.launchSystemRuntimeEngines()
        let siblingEngine = try #require(siblingManager.currentExclaveKitCacheRuntimeEngine)

        let initialChoices = RuntimeFileDependencyCaches.choices(
            for: siblingEngine,
            runtimeEngineManager: siblingManager,
            settings: settingsWithRegistered,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: false
        )
        #expect(initialChoices.contains { $0.dependencyCache == .dyldSharedCache(siblingCacheURL) && $0.isCurrent })

        // Now switch from registered R to None via RuntimeFileDependencyCaches.pair(_:with:runtimeEngineManager:).
        // Because dependencyCache becomes nil, in-process opening reads only the 4 KB Mach-O header and succeeds.
        let filePairedWithRegistered = RuntimeFile(
            url: frameworkBinaryURL,
            content: .machO(slice: nil),
            dependencyCache: .dyldSharedCache(registeredCacheURL),
            platform: RuntimeFile.Platform(name: "iOSExclaveKit", version: "26.5"),
            displayName: "SwitchExclave",
            isExclaveKitBinary: true
        )
        let switchManager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { filePairedWithRegistered },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        switchManager.fileReading = .inThisProcess
        await switchManager.launchSystemRuntimeEngines()
        let registeredEngine = try #require(switchManager.currentExclaveKitCacheRuntimeEngine)
        try await RuntimeFileDependencyCaches.pair(registeredEngine, with: nil, runtimeEngineManager: switchManager)
        let unpairedEngine = try #require(switchManager.fileRuntimeEngines.first)
        defer { switchManager.terminateRuntimeEngine(for: unpairedEngine.source) }

        let choicesAfterRegisteredToNone = RuntimeFileDependencyCaches.choices(
            for: unpairedEngine,
            runtimeEngineManager: switchManager,
            settings: settingsWithRegistered,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: false
        )
        #expect(
            choicesAfterRegisteredToNone.contains {
                $0.dependencyCache == .dyldSharedCache(siblingCacheURL)
                    && $0.title == "Sibling ExclaveKit Cache — dyld_shared_cache_arm64e"
                    && !$0.isCurrent
            },
            "switching S -> R -> None must preserve offline sibling cache S in choices"
        )

        // 2. Opening a standalone iOSExclaveKit binary with NO sibling cache (in an isolated temp tree)
        //    via RuntimeFileOpener falls back to registered R; deleting R from Settings must NEVER
        //    mislabel R as a sibling ExclaveKit cache.
        let standaloneDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExclaveKitAppCoreTests-Standalone-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: standaloneDirectory) }
        try FileManager.default.createDirectory(at: standaloneDirectory, withIntermediateDirectories: true)
        let standaloneBinaryURL = standaloneDirectory
            .appendingPathComponent("StandaloneExclave", isDirectory: false)
            .standardizedFileURL.resolvingSymlinksInPath()
        try Self.writeHeaderOnlyIOSExclaveKitMachO(to: standaloneBinaryURL)
        let inspectedStandalone = try RuntimeFile(contentsOf: standaloneBinaryURL)
        #expect(inspectedStandalone.isExclaveKitBinary)
        #expect(inspectedStandalone.platform?.name == "iOSExclaveKit")

        let openerManager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .unavailable,
            sharedCacheEligibility: .unavailable
        )
        let openerSettings = SettingsAccess.preview
        openerSettings.file.dependencyCaches = settingsWithRegistered.file.dependencyCaches
        let opener = withDependencies {
            $0.runtimeEngineManager = openerManager
            $0.settings = openerSettings
        } operation: {
            RuntimeFileOpener()
        }

        // fileToRead(at:) runs in full (resolving defaultDependencyCache to registeredCacheURL) before
        // startReading(_:) tries to connect to the file XPC service (absent in unit tests, avoiding
        // in-process DyldCache parsing on the 16-byte stub).
        _ = try? await opener.startReading(fileAt: standaloneBinaryURL)
        openerManager.fileReading = .inThisProcess
        var standaloneUnpairedFile = try RuntimeFile(contentsOf: standaloneBinaryURL)
        standaloneUnpairedFile.dependencyCache = nil
        let standaloneEngine = try await openerManager.runtimeEngine(reading: standaloneUnpairedFile)
        defer { openerManager.terminateRuntimeEngine(for: standaloneEngine.source) }

        openerSettings.file.dependencyCaches = []
        let standaloneChoicesAfterDeletingRegistered = RuntimeFileDependencyCaches.choices(
            for: standaloneEngine,
            runtimeEngineManager: openerManager,
            settings: openerSettings,
            isExclaveKitAvailable: true,
            hasThisDevicesExclaveKitCache: false
        )
        #expect(
            !standaloneChoicesAfterDeletingRegistered.contains { $0.title.hasPrefix("Sibling ExclaveKit Cache") },
            "fallback registered cache R must never be remembered or labeled as a sibling ExclaveKit cache"
        )

        // 3. After sibling S is removed from disk and the file is reopened via RuntimeFileOpener,
        //    stale remembered sibling S must be cleared so choices no longer offer it.
        if RuntimeExclaveKit.isAvailable {
            RuntimeFileDependencyCaches.resetRememberedSiblingExclaveKitCaches()
            let reopenManager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )
            let reopenOpener = withDependencies {
                $0.runtimeEngineManager = reopenManager
                $0.settings = .preview
            } operation: {
                RuntimeFileOpener()
            }

            // First open runs fileToRead(at:) off-main, discovering and remembering sibling S
            // (XPC launch fails harmlessly in unit tests without parsing the 16-byte stub).
            _ = try? await reopenOpener.startReading(fileAt: frameworkBinaryURL)
            // Verify sibling S actually got remembered before we delete it from disk.
            let preRemovalUnpairedFile = RuntimeFile(
                url: frameworkBinaryURL,
                content: .machO(slice: nil),
                dependencyCache: nil,
                platform: RuntimeFile.Platform(name: "iOSExclaveKit", version: "26.5"),
                displayName: "SwitchExclave",
                isExclaveKitBinary: true
            )
            let checkManager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .init(
                    locateCache: { preRemovalUnpairedFile },
                    credential: { _ in nil }
                ),
                sharedCacheEligibility: .unavailable
            )
            await checkManager.launchSystemRuntimeEngines()
            let checkEngine = try #require(checkManager.currentExclaveKitCacheRuntimeEngine)
            let choicesBeforeRemoval = RuntimeFileDependencyCaches.choices(
                for: checkEngine,
                runtimeEngineManager: checkManager,
                settings: .preview,
                isExclaveKitAvailable: true,
                hasThisDevicesExclaveKitCache: false
            )
            #expect(choicesBeforeRemoval.contains { $0.dependencyCache == .dyldSharedCache(siblingCacheURL) })

            // Remove sibling S from disk, then reopen the file via RuntimeFileOpener so fileToRead clears stale memory.
            try FileManager.default.removeItem(at: siblingCacheURL)
            reopenManager.fileReading = .inThisProcess
            let reopenedEngine = try await reopenOpener.startReading(fileAt: frameworkBinaryURL)
            defer { reopenManager.terminateRuntimeEngine(for: reopenedEngine.source) }

            let choicesAfterSiblingRemoved = RuntimeFileDependencyCaches.choices(
                for: reopenedEngine,
                runtimeEngineManager: reopenManager,
                settings: .preview,
                isExclaveKitAvailable: true,
                hasThisDevicesExclaveKitCache: false
            )
            #expect(
                !choicesAfterSiblingRemoved.contains { $0.title.hasPrefix("Sibling ExclaveKit Cache") },
                "reopening after sibling cache S was removed from disk must clear stale remembered entry"
            )
        }
    }

    private static func writeHeaderOnlyIOSExclaveKitMachO(to fileURL: URL) throws {
        let buildVersionWords: [UInt32] = [
            0x0000_0032,                               // LC_BUILD_VERSION
            24,                                        // cmdsize
            MachOKit.Platform.iOSExclaveKit.rawValue,  // PLATFORM_IOSEXCLAVEKIT
            0x001A_0000,                               // minos (26.0.0)
            0x001A_0500,                               // sdk (26.5.0)
            0,                                         // ntools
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
        try machOData.write(to: fileURL)
    }
}

private final class ExclavePlaceholderRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedPlaceholders: [ContentPlaceholderViewModel.Placeholder] = []

    var placeholders: [ContentPlaceholderViewModel.Placeholder] {
        lock.withLock { storedPlaceholders }
    }

    func record(_ placeholder: ContentPlaceholderViewModel.Placeholder) {
        lock.withLock { storedPlaceholders.append(placeholder) }
    }
}

#endif
