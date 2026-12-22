#if os(macOS)

import Foundation
import Testing
import Dependencies
import RuntimeViewerArchitectures
import RuntimeViewerCore
@testable import RuntimeViewerCommunication
@testable import RuntimeViewerEngineManagement
@testable import RuntimeViewerAppCore
@testable import RuntimeViewerSettings
import RuntimeViewerAppTestingSupport

/// AppCore integration for the built-in DriverKit cache engine and DriverKit
/// dependency-cache pairing: source switching wakes a suspended DriverKit
/// engine on demand, Dependency Cache choices expose this Mac's DriverKit
/// shared cache, Sidebar treats DriverKit as on this Mac, and letting go in
/// in-process file mode never removes the built-in DriverKit system source.
@Suite("DriverKit AppCore integration", .serialized)
@MainActor
struct DriverKitAppCoreTests {
    @Test("Switching to a suspended DriverKit cache engine wakes it and triggers the main route immediately")
    func switchSourceWakesSuspendedDriverKitEngine() async throws {
        let stubFile = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        host.activate()
        defer { Task { await host.stop() } }

        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { file in
                    .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
                }
            ),
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .unavailable,
            sharedCacheEligibility: .unavailable
        )
        await manager.launchSystemRuntimeEngines()
        let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)
        #expect(manager.isFileEngineSuspended(driverKitEngine))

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

        switchSource.accept(driverKitEngine.engineID)

        let switched = await pollUntil(timeout: .seconds(15)) {
            router.triggeredRoutes.contains { route in
                if case .main(let targetEngine) = route { return targetEngine === driverKitEngine }
                return false
            } && driverKitEngine.state == .connected
        }
        #expect(switched, "switching to DriverKit cache should wake the engine and route the window to it")
        #expect(!manager.isFileEngineSuspended(driverKitEngine))
    }

    @Test("Sidebar treats DriverKit cache as on this Mac")
    func sidebarTreatsDriverKitAsOnThisMac() {
        #expect(SidebarRootViewModel.isOnThisMac(.driverKitCache))
    }

    @Test("Dependency Cache choices exclude the built-in DriverKit cache itself, and include this Mac's DriverKit cache for folders when installed")
    func dependencyCacheChoicesForDriverKit() async throws {
        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .live,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .unavailable,
            sharedCacheEligibility: .unavailable
        )
        manager.fileReading = .inThisProcess

        await manager.launchSystemRuntimeEngines()
        if let driverKitEngine = manager.currentDriverKitCacheRuntimeEngine {
            let choicesForBuiltInCache = RuntimeFileDependencyCaches.choices(
                for: driverKitEngine,
                runtimeEngineManager: manager,
                settings: .preview
            )
            #expect(choicesForBuiltInCache.isEmpty, "a dyld shared cache itself has no dependency cache choices")
        }

        // Open a folder containing a binary so `choices(for:)` offers every
        // applicable system cache on this Mac.
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appending(path: "DriverKitAppCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: "/usr/bin/true"),
            to: temporaryDirectory.appending(path: "true")
        )

        let folderFile = try RuntimeFile(contentsOf: temporaryDirectory)
        let folderEngine = try await manager.runtimeEngine(reading: folderFile)
        defer { manager.terminateRuntimeEngine(for: folderEngine.source) }

        let folderChoices = RuntimeFileDependencyCaches.choices(
            for: folderEngine,
            runtimeEngineManager: manager,
            settings: .preview
        )
        let expectsDriverKitChoice = RuntimeDriverKitSharedCache.mainFileURL() != nil
        #expect(
            folderChoices.contains {
                $0.title == "This Mac's DriverKit Shared Cache" && $0.dependencyCache == .systemDriverKitDyldSharedCache
            } == expectsDriverKitChoice
        )

        // Registered caches in folder mode should also use human-readable platform names.
        let settings = SettingsAccess.preview
        settings.file.dependencyCaches = [
            Settings.File.DependencyCache(
                path: "/Caches/DriverKit-26.0/dyld_shared_cache_arm64e",
                platformName: "driverKit",
                version: "26.0",
                architecture: "arm64e",
                uuid: UUID().uuidString
            ),
        ]
        let folderChoicesWithRegistered = RuntimeFileDependencyCaches.choices(
            for: folderEngine,
            runtimeEngineManager: manager,
            settings: settings
        )
        #expect(folderChoicesWithRegistered.contains { $0.title.hasPrefix("DriverKit 26.0 (arm64e)") })
    }

    @Test("Letting go of the built-in DriverKit engine in in-process mode leaves it listed in systemRuntimeEngines")
    func letGoOfDriverKitInProcessDoesNotRemoveSystemSource() async throws {
        let stubFile = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { _ in nil }
            ),
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .unavailable,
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
        let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)

        await opener.letGoOfFile(readBy: driverKitEngine)

        #expect(manager.systemRuntimeEngines.contains { $0 === driverKitEngine })
        #expect(manager.currentDriverKitCacheRuntimeEngine === driverKitEngine)
    }
}

#endif
