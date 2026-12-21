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

/// AppCore integration for the built-in Kernel cache engine and kernelcache
/// dependency-cache pairing: source switching wakes a suspended Kernel engine
/// on demand, Dependency Cache choices expose this Mac's Kernel Cache for
/// folders and standalone `.kext`s only when kernelcache support is available,
/// Sidebar omits "Show in Finder" for bundle-ID kernel entries, and letting go
/// in in-process file mode never removes the built-in Kernel system source.
@Suite("KernelCache AppCore integration", .serialized)
@MainActor
struct KernelCacheAppCoreTests {
    @Test("Switching to a suspended Kernel cache engine wakes it and triggers the main route immediately")
    func switchSourceWakesSuspendedKernelEngine() async throws {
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
            kernelCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { file in
                    .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
                }
            ),
            sharedCacheEligibility: .unavailable
        )
        await manager.launchSystemRuntimeEngines()
        let kernelEngine = try #require(manager.currentKernelCacheRuntimeEngine)
        #expect(manager.isFileEngineSuspended(kernelEngine))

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

        switchSource.accept(kernelEngine.engineID)

        let switched = await pollUntil(timeout: .seconds(15)) {
            router.triggeredRoutes.contains { route in
                if case .main(let targetEngine) = route { return targetEngine === kernelEngine }
                return false
            } && kernelEngine.state == .connected
        }
        #expect(switched, "switching to Kernel cache should wake the engine and route the window to it")
        #expect(!manager.isFileEngineSuspended(kernelEngine))
    }

    @Test("Sidebar omits Show in Finder for Kernel cache bundle-ID entries")
    func sidebarOmitsShowInFinderForKernelCache() {
        #expect(!SidebarRootViewModel.isOnThisMac(.kernelCache))
    }

    @Test("Dependency Cache choices exclude kernelCache itself, and include this Mac's Kernel Cache for folders only when available")
    func dependencyCacheChoicesForKernelCache() async throws {
        let kernelCacheFile = RuntimeFile(
            url: URL(fileURLWithPath: "/System/Volumes/Preboot/kernelcache"),
            content: .kernelCache,
            platform: RuntimeFile.Platform(name: "macOS", version: ""),
            displayName: "kernelcache"
        )
        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .init(
                locateCache: { kernelCacheFile },
                credential: { _ in nil }
            ),
            sharedCacheEligibility: .unavailable
        )
        manager.fileReading = .inThisProcess

        await manager.launchSystemRuntimeEngines()
        let kernelEngine = try #require(manager.currentKernelCacheRuntimeEngine)
        let choicesForBuiltInCache = RuntimeFileDependencyCaches.choices(
            for: kernelEngine,
            runtimeEngineManager: manager,
            settings: .preview
        )
        #expect(choicesForBuiltInCache.isEmpty, "a kernelcache itself has no dependency cache choices")

        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appending(path: "KernelCacheAppCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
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
        let expectsKernelChoice = RuntimeKernelCache.isAvailable && RuntimeKernelCache.mainFileURL() != nil
        #expect(
            folderChoices.contains {
                $0.title == "This Mac's Kernel Cache" && $0.dependencyCache == .systemKernelCache
            } == expectsKernelChoice
        )
    }

    @Test("Letting go of the built-in Kernel engine in in-process mode leaves it listed in systemRuntimeEngines")
    func letGoOfKernelInProcessDoesNotRemoveSystemSource() async throws {
        let stubFile = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .init(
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
        let kernelEngine = try #require(manager.currentKernelCacheRuntimeEngine)

        await opener.letGoOfFile(readBy: kernelEngine)

        #expect(manager.systemRuntimeEngines.contains { $0 === kernelEngine })
        #expect(manager.currentKernelCacheRuntimeEngine === kernelEngine)
    }
}

#endif
