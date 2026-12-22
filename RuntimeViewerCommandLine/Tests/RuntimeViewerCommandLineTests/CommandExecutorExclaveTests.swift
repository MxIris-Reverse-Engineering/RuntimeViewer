import ArgumentParser
import Combine
import Foundation
import Testing
import RuntimeViewerCore
@testable import RuntimeViewerCommandLineInterface
@testable import RuntimeViewerCommunication
#if os(macOS)
@testable import RuntimeViewerEngineManagement
#endif

/// `--source exclavekit` selector parsing, `sources` availability, help-text
/// gating, `detach` rejection, app/standalone host demand leases, and
/// non-kernel C++ default behavior in `runtime-viewer-cli`.
@Suite("ExclaveKit CLI commands", .serialized, .timeLimit(.minutes(2)))
struct CommandExecutorExclaveTests {
    private static let stubBinaryPath = "/usr/bin/true"

    private static func stubCacheFile() throws -> RuntimeFile {
        try RuntimeFile(contentsOf: URL(fileURLWithPath: stubBinaryPath))
    }

    // MARK: - Selector parsing & rendering

    @Test("SourceSelector parses exclavekit and exclave aliases case-insensitively and prints canonical exclavekit", arguments: [
        "exclavekit",
        "ExclaveKit",
        "  exclavekit  ",
        "exclave",
        "Exclave",
        "EXCLAVE",
        "exclavekitcache",
        "ExclaveKitCache",
    ])
    func sourceSelectorParsesAliasesAndPrintsCanonicalForm(text: String) throws {
        let selector = try #require(SourceSelector(text))
        #expect(selector == .exclaveKit)
        #expect(selector.description == "exclavekit")
        let encoded = try JSONEncoder().encode([selector])
        #expect(String(decoding: encoded, as: UTF8.self) == "[\"exclavekit\"]")
        #expect(try JSONDecoder().decode([SourceSelector].self, from: encoded) == [.exclaveKit])
    }

    @Test("SourceKind.exclaveKit and TextRenderer format My Mac (ExclaveKit) rows consistently")
    func sourceKindAndTextRendererFormatExclaveKitSource() {
        let engine = TestEngines.exclaveKit()
        let sourceInfo = SourceInfo(engine: engine)

        #expect(SourceKind.exclaveKit.rawValue == "exclaveKit")
        #expect(sourceInfo?.kind == .exclaveKit)
        #expect(sourceInfo?.selector == .exclaveKit)
        #expect(sourceInfo?.displayName == "My Mac (ExclaveKit)")
        #expect(sourceInfo?.stableIdentity == "v1:exclaveKitCache::")
        #expect(sourceInfo?.isConnected == false)

        let rendered = TextRenderer.render(.sources(SourcesResult(hosts: [
            SourceHost(hostIdentifier: "host.local", hostName: "This Mac", sources: [
                SourceInfo(engineIdentifier: "engine.local", displayName: "My Mac", kind: .local, selector: .local, stableIdentity: nil, isConnected: true),
                SourceInfo(engineIdentifier: "engine.exclavekit", displayName: "My Mac (ExclaveKit)", kind: .exclaveKit, selector: .exclaveKit, stableIdentity: "v1:exclaveKitCache::", isConnected: false),
            ]),
        ])))

        #expect(rendered.output == """
            This Mac [host.local]
              SELECTOR    KIND        NAME                 CONNECTED
              local       local       My Mac               yes
              exclavekit  exclaveKit  My Mac (ExclaveKit)  no

            """)
    }

    // MARK: - Sources listing & availability

    #if os(macOS)
    @Test("sources lists exclavekit when a host cache is injected and omits it when unavailable")
    @MainActor
    func sourcesListsExclaveKitWhenCacheIsInjectedAndOmitsWhenUnavailable() async throws {
        let stubFile = try Self.stubCacheFile()
        let availableManager = TestEngineManagers.makeIsolated(
            configuration: .application,
            driverKitCacheLaunching: .init(locateCache: { stubFile }, credential: { _ in nil }),
            kernelCacheLaunching: .init(locateCache: { stubFile }, credential: { _ in nil }),
            exclaveKitCacheLaunching: .init(locateCache: { stubFile }, credential: { _ in nil })
        )
        await availableManager.launchSystemRuntimeEngines()

        let availableCatalog = RuntimeEngineManagerCatalog(engineManager: availableManager)
        let availableResolver = EngineManagerSourceResolver(
            catalog: availableCatalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )
        let availableSources = await availableResolver.listSources()
        let localHost = try #require(availableSources.hosts.first)
        #expect(localHost.sources.map(\.selector) == [.local, .driverKit, .kernel, .exclaveKit])

        let exclaveSource = try #require(localHost.sources.last)
        #expect(exclaveSource.kind == .exclaveKit)
        #expect(exclaveSource.displayName == "My Mac (ExclaveKit)")
        #expect(exclaveSource.stableIdentity == "v1:exclaveKitCache::")
        #expect(!exclaveSource.isConnected)

        let unavailableManager = TestEngineManagers.makeIsolated(
            configuration: .application,
            exclaveKitCacheLaunching: .unavailable
        )
        await unavailableManager.launchSystemRuntimeEngines()

        let unavailableCatalog = RuntimeEngineManagerCatalog(engineManager: unavailableManager)
        let unavailableResolver = EngineManagerSourceResolver(
            catalog: unavailableCatalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )
        let unavailableSources = await unavailableResolver.listSources()
        #expect(!unavailableSources.sources.contains { $0.selector == .exclaveKit })
    }

    @Test("sources with live ExclaveKit launching honors official build availability and host ExclaveOS presence")
    @MainActor
    func sourcesWithLiveLaunchingFollowsTraitAndHostAvailability() async {
        let manager = TestEngineManagers.makeIsolated(
            configuration: .application,
            exclaveKitCacheLaunching: .live
        )
        await manager.launchSystemRuntimeEngines()

        let catalog = RuntimeEngineManagerCatalog(engineManager: manager)
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )
        let listedSources = await resolver.listSources()
        let shouldListExclaveKit = RuntimeExclaveKit.isAvailable && RuntimeExclaveKit.hostCacheURL() != nil
        #expect(listedSources.sources.contains { $0.selector == .exclaveKit } == shouldListExclaveKit)
    }
    #endif

    // MARK: - Help text & open-source / official availability errors

    @Test("GlobalOptions and Sources help discussions reflect all four Kernel / ExclaveKit trait combinations")
    func helpTextDiscussionFollowsKernelAndExclaveKitTraitQuadrants() {
        let openSourceGlobal = GlobalOptions.sourceDiscussion(isKernelCacheAvailable: false, isExclaveKitAvailable: false)
        #expect(!openSourceGlobal.contains("kernel"))
        #expect(!openSourceGlobal.contains("exclavekit"))

        let kernelOnlyGlobal = GlobalOptions.sourceDiscussion(isKernelCacheAvailable: true, isExclaveKitAvailable: false)
        #expect(kernelOnlyGlobal.contains("driverkit, kernel, pid:"))
        #expect(!kernelOnlyGlobal.contains("exclavekit"))

        let exclaveOnlyGlobal = GlobalOptions.sourceDiscussion(isKernelCacheAvailable: false, isExclaveKitAvailable: true)
        #expect(!exclaveOnlyGlobal.contains("kernel"))
        #expect(exclaveOnlyGlobal.contains("driverkit, exclavekit, pid:"))

        let officialGlobal = GlobalOptions.sourceDiscussion(isKernelCacheAvailable: true, isExclaveKitAvailable: true)
        #expect(officialGlobal.contains("driverkit, kernel, exclavekit, pid:"))

        let openSourceSources = RuntimeViewerCommandLineTool.Sources.sourcesDiscussion(isKernelCacheAvailable: false, isExclaveKitAvailable: false)
        #expect(!openSourceSources.contains("kernel"))
        #expect(!openSourceSources.contains("exclavekit"))

        let kernelOnlySources = RuntimeViewerCommandLineTool.Sources.sourcesDiscussion(isKernelCacheAvailable: true, isExclaveKitAvailable: false)
        #expect(kernelOnlySources.contains("driverkit, kernel, attached processes"))
        #expect(!kernelOnlySources.contains("exclavekit"))

        let exclaveOnlySources = RuntimeViewerCommandLineTool.Sources.sourcesDiscussion(isKernelCacheAvailable: false, isExclaveKitAvailable: true)
        #expect(!exclaveOnlySources.contains("kernel"))
        #expect(exclaveOnlySources.contains("driverkit, exclavekit, attached processes"))

        let officialSources = RuntimeViewerCommandLineTool.Sources.sourcesDiscussion(isKernelCacheAvailable: true, isExclaveKitAvailable: true)
        #expect(officialSources.contains("driverkit, kernel, exclavekit, attached processes"))
    }

    @Test("Open-source builds hide exclavekit from help text and reject --source exclavekit immediately", .enabled(if: !RuntimeExclaveKit.isAvailable))
    func openSourceHidesExclaveKitFromHelpAndFailsImmediately() async {
        let sourcesHelp = RuntimeViewerCommandLineTool.Sources.helpMessage(columns: 400)
        #expect(!sourcesHelp.contains("exclavekit"))
        let imagesHelp = RuntimeViewerCommandLineTool.Images.helpMessage(columns: 400)
        #expect(!imagesHelp.contains("exclavekit"))

        let catalog = StaticSourceCatalog(snapshot: .grouping(systemEngines: [TestEngines.local()]))
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .seconds(5), retryInterval: .milliseconds(50))
        )
        let startedAt = ContinuousClock.now
        do {
            _ = try await resolver.resolve(.exclaveKit)
            Issue.record("Open-source build must reject --source exclavekit")
        } catch let failure as CommandFailure {
            let elapsed = ContinuousClock.now - startedAt
            #expect(failure.code == .sourceUnavailable)
            #expect(failure.message.contains("official releases"))
            #expect(elapsed < .seconds(1), "Compile-time unavailable exclavekit source must fail immediately instead of waiting out startupGracePeriod (\(elapsed))")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("Official builds show exclavekit in help text and report host-missing error when this Mac has no ExclaveKit cache", .enabled(if: RuntimeExclaveKit.isAvailable))
    func officialBuildShowsExclaveKitInHelpAndExplainsHostUnavailability() {
        let sourcesHelp = RuntimeViewerCommandLineTool.Sources.helpMessage(columns: 400)
        #expect(sourcesHelp.contains("exclavekit"))
        let imagesHelp = RuntimeViewerCommandLineTool.Images.helpMessage(columns: 400)
        #expect(imagesHelp.contains("exclavekit"))

        guard case .missing(let failure) = EngineManagerSourceResolver.lookup(.exclaveKit, in: SourceCatalogSnapshot()) else {
            Issue.record("Expected .missing lookup result when official build has no ExclaveKit cache on this Mac")
            return
        }
        #expect(failure.code == .sourceUnavailable)
        #expect(failure.message.contains("ExclaveKit dyld shared cache"))
    }

    // MARK: - Detach rejection & error mapping

    @Test("detach rejects exclavekit whether passed as positional target, --source, or engine identifier")
    func detachSubcommandAndResolverRejectExclaveKit() async throws {
        let positionalDetach = try RuntimeViewerCommandLineTool.Detach.parse(["exclavekit"])
        #expect(positionalDetach.target == "exclavekit")

        let flagDetach = try RuntimeViewerCommandLineTool.Detach.parse(["--source", "exclavekit"])
        #expect(flagDetach.globalOptions.source == .exclaveKit)

        let placeholder = TestEngines.exclaveKit(engineID: "engine.exclavekit.detach")
        let catalog = StaticSourceCatalog(snapshot: .grouping(systemEngines: [placeholder]))
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )

        for selector in [SourceSelector.exclaveKit, .engine(identifier: placeholder.engineID)] {
            do {
                _ = try await resolver.detach(selector)
                Issue.record("detach \(selector) must be rejected")
            } catch let failure as CommandFailure {
                #expect(failure.code == .invalidArgument)
                #expect(failure.message.contains("cannot be detached"))
            }
        }
        #expect(catalog.terminated.isEmpty)
    }

    @Test("ExclaveKit preparation failures name the ExclaveKit cache and cancellations map to .cancelled")
    func preparationFailureAndCancellationSurfaceExpectedCodes() async {
        let failingPlaceholder = TestEngines.exclaveKit(engineID: "engine.exclavekit.failing")
        let failingCatalog = StaticSourceCatalog(
            snapshot: .grouping(systemEngines: [failingPlaceholder]),
            prepareHandler: { _ in throw StubError(message: "cryptex unreadable") }
        )
        let failingResolver = EngineManagerSourceResolver(
            catalog: failingCatalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .seconds(5), retryInterval: .milliseconds(50))
        )

        let startedAt = ContinuousClock.now
        do {
            _ = try await failingResolver.resolve(.exclaveKit)
            Issue.record("Expected ExclaveKit preparation failure to throw")
        } catch let failure as CommandFailure {
            #expect(failure.code == .sourceUnavailable)
            #expect(failure.message.contains("ExclaveKit dyld shared cache"))
            #expect(failure.message.contains("cryptex unreadable"))
            #expect(ContinuousClock.now - startedAt < .seconds(2))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        let cancelledPlaceholder = TestEngines.exclaveKit(engineID: "engine.exclavekit.cancelled")
        let cancelledCatalog = StaticSourceCatalog(
            snapshot: .grouping(systemEngines: [cancelledPlaceholder]),
            prepareHandler: { _ in throw CancellationError() }
        )
        let cancelledResolver = EngineManagerSourceResolver(
            catalog: cancelledCatalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .seconds(5), retryInterval: .milliseconds(50))
        )
        let executor = CommandExecutor(sourceResolver: cancelledResolver)

        do {
            _ = try await executor.execute(.listImages(ListImagesCommand(source: .exclaveKit)))
            Issue.record("Expected cancelled ExclaveKit preparation to fail")
        } catch let failure as CommandFailure {
            #expect(failure.code == .cancelled)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    // MARK: - App host & standalone CLI host demand leases

    #if os(macOS)
    @Test("App host path wakes ExclaveKit in the file service on demand and balances demand leases across success and failure")
    @MainActor
    func appHostPathWakesOnDemandAndBalancesDemandLeases() async throws {
        let instances = ExclaveKitCLIFileServiceInstances()
        defer { Task { @MainActor in await instances.stopAll() } }

        let stubFile = try Self.stubCacheFile()
        let manager = TestEngineManagers.makeIsolated(
            configuration: .application,
            exclaveKitCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { file in try instances.credential(for: file) }
            )
        )

        var recordedActivities: [String] = []
        let subscription = manager.onDemandSystemCacheDemandActivity.sink { activity in
            switch activity {
            case .began(let engine):
                recordedActivities.append("began:\(engine.source.identifier)")
            case .ended(let engine):
                recordedActivities.append("ended:\(engine.source.identifier)")
            }
        }
        defer { subscription.cancel() }

        await manager.launchSystemRuntimeEngines()
        let exclaveKitEngine = try #require(manager.currentExclaveKitCacheRuntimeEngine)
        #expect(manager.isFileEngineSuspended(exclaveKitEngine))
        #expect(instances.count == 0)

        let catalog = RuntimeEngineManagerCatalog(engineManager: manager)
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )
        let executor = CommandExecutor(sourceResolver: resolver)

        let imagesResult = try await executor.execute(.listImages(ListImagesCommand(source: .exclaveKit)))
        guard case .imageList(let imageList) = imagesResult else {
            Issue.record("Expected imageList result")
            return
        }
        #expect(imageList.images.contains { $0.path == Self.stubBinaryPath })
        #expect(instances.count == 1)
        #expect(!manager.isFileEngineSuspended(exclaveKitEngine))
        #expect(!manager.hasActiveExclaveKitCacheDemand)
        #expect(recordedActivities == ["began:exclaveKitCache", "ended:exclaveKitCache"])

        do {
            _ = try await executor.execute(.interface(InterfaceCommand(source: .exclaveKit, image: Self.stubBinaryPath, typeName: "NoSuchType")))
            Issue.record("Expected missing type query to fail")
        } catch let failure as CommandFailure {
            #expect(failure.code == .typeNotFound)
        }
        #expect(instances.count == 1)
        #expect(!manager.hasActiveExclaveKitCacheDemand)
        #expect(recordedActivities == ["began:exclaveKitCache", "ended:exclaveKitCache", "began:exclaveKitCache", "ended:exclaveKitCache"])
    }

    @Test("Standalone CLI host path loads ExclaveKit in-process, preserves engine identifier, and releases demand")
    @MainActor
    func standaloneHostPathLoadsInProcessPreservesIdentifierAndBalancesDemand() async throws {
        let stubFile = try Self.stubCacheFile()
        let manager = TestEngineManagers.makeIsolated(
            configuration: .headlessHost,
            exclaveKitCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { _ in nil }
            )
        )

        await manager.launchSystemRuntimeEngines()
        let initialEngine = try #require(manager.currentExclaveKitCacheRuntimeEngine)
        let initialEngineIdentifier = initialEngine.engineID

        let catalog = RuntimeEngineManagerCatalog(engineManager: manager)
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )
        let executor = CommandExecutor(sourceResolver: resolver)

        let beforeSourcesResult = try await executor.execute(.listSources(ListSourcesCommand()))
        guard case .sources(let beforeSources) = beforeSourcesResult else {
            Issue.record("Expected sources result")
            return
        }
        let listedBefore = try #require(beforeSources.sources.first { $0.selector == .exclaveKit })
        #expect(listedBefore.engineIdentifier == initialEngineIdentifier)
        #expect(!listedBefore.isConnected)

        let imagesResult = try await executor.execute(.listImages(ListImagesCommand(source: .exclaveKit)))
        guard case .imageList(let imageList) = imagesResult else {
            Issue.record("Expected imageList result")
            return
        }
        #expect(imageList.images.contains { $0.path == Self.stubBinaryPath })
        #expect(!manager.hasActiveExclaveKitCacheDemand)

        let readyEngine = try #require(manager.currentExclaveKitCacheRuntimeEngine)
        #expect(readyEngine.engineID == initialEngineIdentifier)
        #expect(readyEngine.state == .localOnly)
        #expect(!manager.isFileEngineSuspended(readyEngine))

        let afterSourcesResult = try await executor.execute(.listSources(ListSourcesCommand()))
        guard case .sources(let afterSources) = afterSourcesResult else {
            Issue.record("Expected sources result")
            return
        }
        let listedAfter = try #require(afterSources.sources.first { $0.selector == .exclaveKit })
        #expect(listedAfter.engineIdentifier == initialEngineIdentifier)
        #expect(listedAfter.isConnected)
    }
    #endif

    // MARK: - Non-kernel C++ default behavior

    @Test("ExclaveKit source does not force C++ objects by default and honors --include-cpp, --kind cpp-*, auto-fallback, and export --cpp")
    func exclaveKitDoesNotForceCPlusPlusObjectsByDefault() async throws {
        var pairedFile = try RuntimeFile(contentsOf: URL(fileURLWithPath: Self.stubBinaryPath))
        pairedFile.dependencyCache = .systemDyldSharedCache
        let readyEngine = try RuntimeEngine(
            reading: pairedFile,
            source: .exclaveKitCache,
            engineID: "engine.exclavekit.cpp-defaults"
        )
        try await readyEngine.connect()
        defer { Task { await readyEngine.stop() } }

        let catalog = StaticSourceCatalog(
            snapshot: .grouping(systemEngines: [readyEngine]),
            prepareHandler: { _ in readyEngine }
        )
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )
        let executor = CommandExecutor(sourceResolver: resolver)
        let libcxxabiPath = "/usr/lib/libc++abi.dylib"
        let libobjcPath = "/usr/lib/libobjc.A.dylib"

        // 1. types without --include-cpp omits C++ classes; --include-cpp and --kind cpp-class include them.
        let defaultTypesResult = try await executor.execute(.listTypes(ListTypesCommand(source: .exclaveKit, image: libcxxabiPath)))
        guard case .typeList(let defaultTypes) = defaultTypesResult else {
            Issue.record("Expected typeList result")
            return
        }
        #expect(!defaultTypes.types.contains { $0.name == "std::bad_alloc" })

        let includedCPlusPlusResult = try await executor.execute(.listTypes(ListTypesCommand(source: .exclaveKit, image: libcxxabiPath, includesCPlusPlusObjects: true)))
        guard case .typeList(let includedCPlusPlusTypes) = includedCPlusPlusResult else {
            Issue.record("Expected typeList result")
            return
        }
        #expect(includedCPlusPlusTypes.types.contains { $0.name == "std::bad_alloc" })

        let cPlusPlusKindResult = try await executor.execute(.listTypes(ListTypesCommand(source: .exclaveKit, image: libcxxabiPath, kinds: [.cPlusPlusClass])))
        guard case .typeList(let cPlusPlusKindTypes) = cPlusPlusKindResult else {
            Issue.record("Expected typeList result")
            return
        }
        #expect(cPlusPlusKindTypes.types.contains { $0.name == "std::bad_alloc" })

        // 2. search omits C++ by default and finds std::bad_alloc with --include-cpp.
        let defaultSearchResult = try await executor.execute(.searchTypes(SearchTypesCommand(source: .exclaveKit, image: libcxxabiPath, query: "bad_alloc")))
        guard case .typeList(let defaultSearchTypes) = defaultSearchResult else {
            Issue.record("Expected typeList result")
            return
        }
        #expect(!defaultSearchTypes.types.contains { $0.name == "std::bad_alloc" })

        let includedSearchResult = try await executor.execute(.searchTypes(SearchTypesCommand(source: .exclaveKit, image: libcxxabiPath, query: "bad_alloc", includesCPlusPlusObjects: true)))
        guard case .typeList(let includedSearchTypes) = includedSearchResult else {
            Issue.record("Expected typeList result")
            return
        }
        #expect(includedSearchTypes.types.contains { $0.name == "std::bad_alloc" })

        // 3. Single-type interface auto-falls back to C++.
        let interfaceResult = try await executor.execute(.interface(InterfaceCommand(source: .exclaveKit, image: libcxxabiPath, typeName: "std::bad_array_new_length")))
        guard case .interface(let printedInterface) = interfaceResult else {
            Issue.record("Expected interface result")
            return
        }
        #expect(printedInterface.interfaceText.contains("bad_array_new_length"))

        // 4. Objective-C types remain available without C++ flags.
        let objcTypesResult = try await executor.execute(.listTypes(ListTypesCommand(source: .exclaveKit, image: libobjcPath, kinds: [.objcClass])))
        guard case .typeList(let objcTypes) = objcTypesResult else {
            Issue.record("Expected typeList result")
            return
        }
        #expect(objcTypes.types.contains { $0.name == "NSObject" })

        // 5. export omits C++ by default and writes C++ when --cpp is passed.
        let defaultExportDirectory = FileManager.default.temporaryDirectory
            .appending(path: "RuntimeViewerExclaveKitCLIExportDefault-\(UUID().uuidString)", directoryHint: .isDirectory)
        let cPlusPlusExportDirectory = FileManager.default.temporaryDirectory
            .appending(path: "RuntimeViewerExclaveKitCLIExportCPlusPlus-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer {
            try? FileManager.default.removeItem(at: defaultExportDirectory)
            try? FileManager.default.removeItem(at: cPlusPlusExportDirectory)
        }

        let defaultExport = try await executor.execute(.export(ExportCommand(
            source: .exclaveKit,
            image: libcxxabiPath,
            outputDirectory: defaultExportDirectory.path
        )))
        guard case .export(let defaultExportResult) = defaultExport else {
            Issue.record("Expected export result")
            return
        }
        #expect(defaultExportResult.cPlusPlusCount == 0)

        let cPlusPlusExport = try await executor.execute(.export(ExportCommand(
            source: .exclaveKit,
            image: libcxxabiPath,
            outputDirectory: cPlusPlusExportDirectory.path,
            cPlusPlusLayout: .single
        )))
        guard case .export(let cPlusPlusExportResult) = cPlusPlusExport else {
            Issue.record("Expected export result")
            return
        }
        #expect(cPlusPlusExportResult.cPlusPlusCount > 0)
    }
}

#if os(macOS)
@MainActor
private final class ExclaveKitCLIFileServiceInstances {
    private var hosts: [RuntimeFileServiceHost] = []

    var count: Int { hosts.count }

    func credential(for file: RuntimeFile) throws -> RuntimeConnectionCredential? {
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        host.activate()
        hosts.append(host)
        return .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
    }

    func stopAll() async {
        for host in hosts {
            await host.stop()
        }
    }
}
#endif
