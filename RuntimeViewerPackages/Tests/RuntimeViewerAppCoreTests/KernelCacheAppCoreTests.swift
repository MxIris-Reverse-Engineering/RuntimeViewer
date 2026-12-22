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
            exclaveKitCacheLaunching: .unavailable,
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
            exclaveKitCacheLaunching: .unavailable,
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
        let kernelEngine = try #require(manager.currentKernelCacheRuntimeEngine)

        await opener.letGoOfFile(readBy: kernelEngine)

        #expect(manager.systemRuntimeEngines.contains { $0 === kernelEngine })
        #expect(manager.currentKernelCacheRuntimeEngine === kernelEngine)
    }

    @Test("Sidebar never offers Show in Finder for non-filesystem bundle ID nodes even on a file source when a same-named entry exists in CWD")
    func sidebarNeverOffersShowInFinderForNonFilesystemBundleIDNodes() throws {
        let fileEngine = try RuntimeEngine(
            reading: try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true")),
            engineID: "kernel-appcore.file-show-in-finder"
        )
        let environment = ViewModelTestEnvironment(runtimeEngine: fileEngine)
        let router = MockRouter<SidebarRootRoute>()
        let viewModel = environment.make {
            SidebarRootViewModel(documentState: environment.documentState, router: router, nodesSource: .empty())
        }
        // "Package.swift" exists as a relative path in the package's current working directory,
        // simulating a non-filesystem bundle ID colliding with an entry in CWD.
        let nonFilesystemRoot = RuntimeImageNode.rootNode(for: ["Package.swift"], name: "Kernel Cache")
        let leaf = try #require(nonFilesystemRoot.children.first)
        #expect(leaf.path == "Package.swift")
        #expect(!leaf.path.hasPrefix("/"))

        let actions = viewModel.imageActions(for: leaf)
        #expect(!actions.contains(.showInFinder))
    }

    /// The tree RuntimeViewerCore builds for a kernelcache: a plug-in under the kernel extension that
    /// contains it (proposal `kernelcache-plugin-kext-groups`).
    private func makeKernelCacheRootNode() -> RuntimeImageNode {
        let rootNode = RuntimeImageNode("Kernel Cache", preservesChildOrder: true)
        rootNode.child(named: "com.apple.kernel", explicitPath: "com.apple.kernel")
        let hostNode = rootNode.child(
            named: "IOUSBHostFamily.kext",
            explicitPath: "/System/Library/Extensions/IOUSBHostFamily.kext",
            preservesChildOrder: true
        )
        for imagePath in ["com.apple.iokit.IOUSBHostFamily", "com.apple.driver.usb.AppleUSBHub"] {
            hostNode.child(named: imagePath, explicitPath: imagePath)
        }
        rootNode.child(named: "com.apple.driver.AppleAVD", explicitPath: "com.apple.driver.AppleAVD")
        return rootNode
    }

    @Test("a kernel extension with plug-ins is a kernel extension row that only copies its path, and the images in it are images")
    func hostRow() throws {
        let environment = ViewModelTestEnvironment(runtimeEngine: nil)
        let viewModel = environment.make {
            SidebarRootViewModel(documentState: environment.documentState, router: MockRouter<SidebarRootRoute>(), nodesSource: .empty())
        }
        // A node holds its parent weakly, and its displayed path is made from its parents.
        let rootNode = makeKernelCacheRootNode()
        defer { withExtendedLifetime(rootNode) {} }
        let hostNode = try #require(rootNode.children.first { !$0.isLeaf })

        #expect(hostNode.kind == .kernelExtension)
        #expect(viewModel.imageActions(for: hostNode) == [.copyPath, .copyFullPath])
        #expect(hostNode.displayedPath == "IOUSBHostFamily.kext")
        #expect(hostNode.fullPath == "/System/Library/Extensions/IOUSBHostFamily.kext")

        let plugInNode = try #require(hostNode.children.last)
        #expect(plugInNode.kind == .kernelExtension)
        #expect(viewModel.imageActions(for: plugInNode).contains(.open))
        #expect(plugInNode.displayedPath == "IOUSBHostFamily.kext/com.apple.driver.usb.AppleUSBHub")
        #expect(plugInNode.fullPath == "com.apple.driver.usb.AppleUSBHub")
    }

    @Test("the sidebar lists the kernel first and a host's own image ahead of its plug-ins, not by name")
    func rowOrder() throws {
        let rootCell = SidebarRootCellViewModel(node: makeKernelCacheRootNode())

        #expect(rootCell.children.map(\.node.name) == ["com.apple.kernel", "IOUSBHostFamily.kext", "com.apple.driver.AppleAVD"])
        #expect(rootCell.children[1].children.map(\.node.name) == ["com.apple.iokit.IOUSBHostFamily", "com.apple.driver.usb.AppleUSBHub"])
    }

    @Test(
        "filtering finds a plug-in by its bundle identifier under its host, and a host's name finds everything in it",
        arguments: [
            ("AppleUSBHub", ["com.apple.driver.usb.AppleUSBHub"]),
            ("IOUSBHostFamily", ["com.apple.iokit.IOUSBHostFamily", "com.apple.driver.usb.AppleUSBHub"]),
        ]
    )
    func filtering(typedText: String, expectedImageNames: [String]) throws {
        let rootCells = [SidebarRootCellViewModel(node: makeKernelCacheRootNode())]
        let verdict = SidebarRootFilterPipeline.verdicts(
            for: SidebarRootFilterPipeline.snapshot(of: rootCells),
            matcher: NavigatorTextFilter(typedText: typedText).makeMatcher()
        )
        let filteredCells = try #require(SidebarRootFilterPipeline.apply(verdict, to: rootCells))

        let hostCells = try #require(filteredCells.first).children
        #expect(hostCells.map(\.node.name) == ["IOUSBHostFamily.kext"])
        #expect(hostCells.first?.children.map(\.node.name) == expectedImageNames)
    }

    @Test("NamingWordCloudViewModel and NamingWordCountsExport preserve full kernelcache bundle identifiers")
    func namingWordCloudPreservesKernelBundleIdentifiers() throws {
        let environment = ViewModelTestEnvironment(runtimeEngine: nil)
        let router = MockRouter<NamingWordCloudRoute>()
        let viewModel = environment.make {
            NamingWordCloudViewModel(
                imagePath: "com.apple.iokit.IOSurface",
                documentState: environment.documentState,
                router: router
            )
        }
        #expect(viewModel.imageName == "com.apple.iokit.IOSurface")
        #expect(viewModel.windowSubtitle == "com.apple.iokit.IOSurface")

        let jsonData = try NamingWordCountsExport.json(
            of: [],
            context: NamingWordCountsExport.Context(
                imagePath: "com.apple.iokit.IOSurface",
                measure: .typeWords,
                memberGroup: nil,
                removedTypePrefix: nil,
                ignoresCommonWords: true,
                mergesCompoundWords: false
            )
        )
        let jsonObject = try #require(try JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        #expect(jsonObject["image"] as? String == "com.apple.iokit.IOSurface")
    }
}

#endif
