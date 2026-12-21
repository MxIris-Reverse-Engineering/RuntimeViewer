import ArgumentParser
import Foundation
import Testing
import RuntimeViewerCore
@testable import RuntimeViewerCommandLineInterface

/// C++ type filters, bundle-ID image resolution, help-text gating, and kernel
/// source demand / detach rules in the command-line tool.
@Suite("Kernel source and C++ CLI commands")
struct CommandExecutorCPlusPlusTests {
    @Test("TypeKindFilter matches C++ classes, templates, and namespaces")
    func typeKindFilterMatchesCPlusPlus() {
        #expect(TypeKindFilter.cPlusPlusClass.matches(.cPlusPlus(.class)))
        #expect(!TypeKindFilter.cPlusPlusClass.matches(.cPlusPlus(.namespace)))
        #expect(TypeKindFilter.cPlusPlusClassTemplate.matches(.cPlusPlus(.classTemplate)))
        #expect(TypeKindFilter.cPlusPlusNamespace.matches(.cPlusPlus(.namespace)))
        #expect(TypeKindFilter.cPlusPlusClass.isCPlusPlus)
        #expect(TypeKindFilter.cPlusPlusClassTemplate.isCPlusPlus)
        #expect(TypeKindFilter.cPlusPlusNamespace.isCPlusPlus)
        #expect(!TypeKindFilter.objcClass.isCPlusPlus)
    }

    @Test("ImageResolver matches kernelcache bundle identifiers by exact path, trailing component, and keeps full display name")
    func imageResolverHandlesKernelBundleIdentifiers() {
        let paths = [
            "com.apple.driver.AppleIOSurfaceHelper",
            "com.apple.iokit.IOSurface",
            "com.apple.kernel",
            "com.apple.kernel.6.0",
            "/usr/lib/libobjc.A.dylib",
        ]

        #expect(ImageResolver.baseName(of: "com.apple.iokit.IOSurface") == "com.apple.iokit.IOSurface")
        #expect(ImageResolver.baseName(of: "com.apple.kernel") == "com.apple.kernel")
        #expect(ImageResolver.baseName(of: "/usr/lib/libobjc.A.dylib") == "libobjc.A")

        #expect(ImageResolver.match("com.apple.kernel", in: paths) == "com.apple.kernel")
        #expect(ImageResolver.match("com.apple.iokit.IOSurface", in: paths) == "com.apple.iokit.IOSurface")
        #expect(ImageResolver.match("IOSurface", in: paths) == "com.apple.iokit.IOSurface")
        #expect(ImageResolver.match("kernel", in: paths) == "com.apple.kernel")
    }

    @Test("TypeInfo prints qualified C++ names in flat CLI tables")
    func typeInfoUsesQualifiedNameForNestedCPlusPlusObject() {
        let nestedMetaClass = RuntimeObject(
            name: "IOFence::MetaClass",
            displayName: "MetaClass",
            kind: .cPlusPlus(.class),
            imagePath: "com.apple.iokit.IOSurface",
            children: []
        )
        let info = TypeInfo(nestedMetaClass)
        #expect(info.name == "IOFence::MetaClass")
        #expect(info.displayName == "IOFence::MetaClass")
        #expect(info.imageName == "com.apple.iokit.IOSurface")
    }

    @Test("Resolving kernel prepares the on-demand engine and refuses detach")
    func kernelSourcePreparesOnDemandAndRefusesDetach() async throws {
        let placeholder = TestEngines.kernel(engineID: "engine.kernel.suspended")
        let readyEngine = try RuntimeEngine(
            reading: try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true")),
            source: .kernelCache,
            engineID: "engine.kernel.ready"
        )
        try await readyEngine.connect()

        let catalog = StaticSourceCatalog(
            snapshot: .grouping(systemEngines: [placeholder]),
            prepareHandler: { _ in readyEngine }
        )
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )

        let resolved = try await resolver.resolve(.kernel)
        #expect(resolved === readyEngine)
        #expect(catalog.prepared.map(\.engineID) == [placeholder.engineID])

        do {
            _ = try await resolver.detach(.kernel)
            Issue.record("detach kernel must be rejected")
        } catch let failure as CommandFailure {
            #expect(failure.code == .invalidArgument)
            #expect(failure.message.contains("cannot be detached"))
        }
    }

    @Test("CommandExecutor balances kernel demand leases across success and failure")
    func commandExecutorBalancesKernelDemandLease() async throws {
        let placeholder = TestEngines.kernel(engineID: "engine.kernel.lease-placeholder")
        let readyEngine = try RuntimeEngine(
            reading: try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true")),
            source: .kernelCache,
            engineID: "engine.kernel.lease-ready"
        )
        try await readyEngine.connect()

        let catalog = StaticSourceCatalog(
            snapshot: .grouping(systemEngines: [placeholder]),
            prepareHandler: { _ in readyEngine }
        )
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )
        let executor = CommandExecutor(sourceResolver: resolver)

        _ = try await executor.execute(.listImages(ListImagesCommand(source: .kernel)))
        #expect(catalog.beganUsing.count == 1)
        #expect(catalog.endedUsing.count == 1)

        await #expect(throws: CommandFailure.self) {
            try await executor.execute(.interface(InterfaceCommand(source: .kernel, image: "/usr/bin/true", typeName: "NoSuchType")))
        }
        #expect(catalog.beganUsing.count == 2)
        #expect(catalog.endedUsing.count == 2)
    }

    @Test("loadImage reports wasAlreadyLoaded == false for an unloaded image resolved by short name")
    func loadImageWithShortNameReportsNotAlreadyLoadedWhenUnloaded() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "engine.local.load-short-name")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        let imageResolver = ImageResolver(engine: engine)
        let loadedPaths = Set(await engine.imageList)
        let candidatePaths = imageResolver.catalogPaths().filter { path in
            path.hasPrefix("/usr/lib/lib")
                && path.hasSuffix(".dylib")
                && !loadedPaths.contains(path)
        }
        let unloadedPath = try #require(
            candidatePaths.first { path in
                let shortName = ImageResolver.baseName(of: path)
                return ImageResolver.match(shortName, in: imageResolver.catalogPaths()) == path
            },
            "expected at least one unloaded /usr/lib dylib in the local system catalog"
        )
        let shortName = ImageResolver.baseName(of: unloadedPath)
        #expect(!(try await engine.isImageLoaded(path: unloadedPath)))

        let catalog = StaticSourceCatalog(snapshot: .grouping(systemEngines: [engine]))
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )
        let executor = CommandExecutor(sourceResolver: resolver)

        let result = try await executor.execute(.loadImage(LoadImageCommand(source: .local, imagePath: shortName)))
        guard case .imageLoaded(let loadResult) = result else {
            Issue.record("expected imageLoaded result")
            return
        }
        #expect(loadResult.imagePath == unloadedPath)
        #expect(!loadResult.wasAlreadyLoaded)

        let secondResult = try await executor.execute(.loadImage(LoadImageCommand(source: .local, imagePath: shortName)))
        guard case .imageLoaded(let secondLoadResult) = secondResult else {
            Issue.record("expected imageLoaded result on second call")
            return
        }
        #expect(secondLoadResult.wasAlreadyLoaded)
    }

    @Test("loadImage rejects an empty imagePath even when another image is already loaded")
    func loadImageRejectsEmptyPathWhenOtherImagesAreLoaded() async throws {
        let engine = try RuntimeEngine(
            reading: try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true")),
            source: .kernelCache,
            engineID: "engine.kernel.load-empty"
        )
        try await engine.connect()
        defer { Task { await engine.stop() } }

        let catalog = StaticSourceCatalog(snapshot: .grouping(systemEngines: [engine]))
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )
        let executor = CommandExecutor(sourceResolver: resolver)

        _ = try await executor.execute(.loadImage(LoadImageCommand(source: .kernel, imagePath: "/usr/bin/true")))

        do {
            _ = try await executor.execute(.loadImage(LoadImageCommand(source: .kernel, imagePath: "")))
            Issue.record("loadImage must reject an empty imagePath")
        } catch let failure as CommandFailure {
            #expect(failure.code == .imageNotFound)
        }
    }

    @Test("Load subcommand preserves a kernel bundle identifier even when targeting --source engine:<id>")
    func loadSubcommandPreservesKernelBundleIdentifierWithEngineSelector() throws {
        let command = try RuntimeViewerCommandLineTool.Load.parse([
            "--source", "engine:kernel-engine-id",
            "com.apple.iokit.IOSurface",
        ])
        #expect(command.resolvedImagePath(isRegularFile: { _ in false }) == "com.apple.iokit.IOSurface")
    }

    @Test("Open-source builds hide kernel from help text and fail --source kernel cleanly", .enabled(if: !RuntimeKernelCache.isAvailable))
    func openSourceHidesKernelFromHelpAndRejectsSource() async {
        let sourcesHelp = RuntimeViewerCommandLineTool.Sources.helpMessage(columns: 400)
        #expect(!sourcesHelp.contains("kernel"))
        let loadHelp = RuntimeViewerCommandLineTool.Load.helpMessage(columns: 400)
        #expect(!loadHelp.contains("kernel"))

        let catalog = StaticSourceCatalog(snapshot: .grouping(systemEngines: [TestEngines.local()]))
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )
        do {
            _ = try await resolver.resolve(.kernel)
            Issue.record("open-source build must reject --source kernel")
        } catch let failure as CommandFailure {
            #expect(failure.code == .sourceUnavailable)
            #expect(failure.message.contains("official releases"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("TextRenderer prints C++ export count only when non-zero")
    func textRendererFormatsExportResultWithCPlusPlusCount() {
        let withoutCpp = ExportResult(
            imagePath: "/usr/lib/libobjc.A.dylib",
            imageName: "libobjc.A",
            outputDirectory: "/tmp/out",
            succeeded: 10,
            failed: 0,
            objcCount: 10,
            swiftCount: 0,
            cPlusPlusCount: 0,
            totalDuration: 1.0
        )
        let withCpp = ExportResult(
            imagePath: "com.apple.iokit.IOSurface",
            imageName: "com.apple.iokit.IOSurface",
            outputDirectory: "/tmp/out",
            succeeded: 25,
            failed: 0,
            objcCount: 0,
            swiftCount: 0,
            cPlusPlusCount: 25,
            totalDuration: 0.5
        )
        #expect(!TextRenderer.render(.export(withoutCpp)).output.contains("C++"))
        #expect(TextRenderer.render(.export(withCpp)).output.contains("C++ 25"))
    }

    #if MachOKernelCache && os(macOS)
    @Test("Kernel source executes end-to-end images, types, interface, hierarchy, members, and export against the host Preboot kernelcache")
    func hostPrebootKernelCacheEndToEndCLIExecution() async throws {
        guard FileManager.default.fileExists(atPath: "/System/Volumes/Preboot") else { return }
        let kernelFile = try #require(
            try RuntimeKernelCache.runtimeFile(),
            "host Preboot kernelcache must resolve on macOS hosts with /System/Volumes/Preboot"
        )
        let readyEngine = try RuntimeEngine(reading: kernelFile, source: .kernelCache, engineID: "engine.kernel.live-cli-test")
        try await readyEngine.connect()
        defer { Task { await readyEngine.stop() } }

        let catalog = StaticSourceCatalog(snapshot: .grouping(systemEngines: [readyEngine]))
        let resolver = EngineManagerSourceResolver(
            catalog: catalog,
            attacher: nil,
            configuration: .init(startupGracePeriod: .zero)
        )
        let executor = CommandExecutor(sourceResolver: resolver)

        let imagesResult = try await executor.execute(.listImages(ListImagesCommand(source: .kernel, query: "IOSurface")))
        guard case .imageList(let imageList) = imagesResult else {
            Issue.record("expected imageList")
            return
        }
        #expect(imageList.images.contains { $0.path == "com.apple.iokit.IOSurface" && $0.name == "com.apple.iokit.IOSurface" })

        let typesResult = try await executor.execute(.listTypes(ListTypesCommand(source: .kernel, image: "IOSurface", kinds: [.cPlusPlusClass])))
        guard case .typeList(let typeList) = typesResult else {
            Issue.record("expected typeList")
            return
        }
        #expect(typeList.types.contains { $0.name == "IOSurfaceRoot" })

        let interfaceResult = try await executor.execute(.interface(InterfaceCommand(source: .kernel, image: "com.apple.iokit.IOSurface", typeName: "IOSurfaceRoot", options: .full)))
        guard case .interface(let printed) = interfaceResult else {
            Issue.record("expected interface")
            return
        }
        #expect(printed.interfaceText.contains("class IOSurfaceRoot : public IOService"))
        #expect(printed.interfaceText.contains("metaclass 0x"))

        let hierarchyResult = try await executor.execute(.hierarchy(HierarchyCommand(source: .kernel, image: "com.apple.iokit.IOSurface", typeName: "IOSurfaceRoot")))
        guard case .hierarchy(let hierarchy) = hierarchyResult else {
            Issue.record("expected hierarchy")
            return
        }
        #expect(hierarchy.hierarchy.prefix(4) == ["IOSurfaceRoot", "IOService", "IORegistryEntry", "OSObject"])

        let membersResult = try await executor.execute(.memberAddresses(MemberAddressesCommand(source: .kernel, image: "com.apple.iokit.IOSurface", typeName: "IOSurfaceRoot", memberName: "start")))
        guard case .memberAddresses(let members) = membersResult else {
            Issue.record("expected memberAddresses")
            return
        }
        #expect(!members.members.isEmpty)

        let exportDirectory = FileManager.default.temporaryDirectory
            .appending(path: "RuntimeViewerKernelCLIExport-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: exportDirectory) }

        let exportResult = try await executor.execute(.export(ExportCommand(
            source: .kernel,
            image: "com.apple.iokit.IOSurface",
            outputDirectory: exportDirectory.path
        )))
        guard case .export(let exported) = exportResult else {
            Issue.record("expected export")
            return
        }
        #expect(exported.cPlusPlusCount > 0)
        #expect(exported.succeeded == exported.cPlusPlusCount)
        #expect(exported.failed == 0)
    }
    #endif
}
