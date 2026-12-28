import Foundation
import Testing
@_spi(Support) import MachOKit
import MachOKitExtensions
@testable import RuntimeViewerCore

/// A generic type this test bundle declares, for the file engine to
/// specialize.
struct FileSpecializationFixture<Element> {
    var element: Element
    var count: Int
}

/// A generic type with nested ones, which are specialized along with it.
struct FileNestedSpecializationFixture<Element> {
    struct Zeroth { var element: Element }
    struct First { var elements: [Element] }
    enum Second { case element(Element) }
    var zeroth: Zeroth
}

/// A Swift struct with stored properties, printed by both engines below.
struct FilePrintFixture {
    var name: String
    var identifiers: [Int]
    var isEnabled: Bool
}

/// File mode reads a file on disk — a Mach-O file, a bundle, a dyld shared
/// cache — without loading it. These anchor on this test bundle, which is a
/// file this process also has loaded, so the file engine can be held up
/// against the in-process one, and on this Mac's own dyld shared cache file.
@Suite("Files", .serialized)
struct FileEngineTests {
    /// This test bundle's binary.
    private static let testBundleBinaryPath: String = {
        var information = Dl_info()
        guard dladdr(#dsohandle, &information) != 0, let fileName = information.dli_fname else { return "" }
        return URL(fileURLWithPath: String(cString: fileName)).standardizedFileURL.resolvingSymlinksInPath().path
    }()

    /// The `.xctest` bundle around it.
    private static var testBundleURL: URL {
        var url = URL(fileURLWithPath: testBundleBinaryPath)
        while url.pathExtension != "xctest", url.path != "/" {
            url.deleteLastPathComponent()
        }
        return url
    }

    private static let libobjcPath = "/usr/lib/libobjc.A.dylib"

    private static func flattened(_ runtimeObjects: [RuntimeObject]) -> [RuntimeObject] {
        runtimeObjects.flatMap { [$0] + flattened($0.children) }
    }

    /// An engine reading this test bundle's binary, paired with this Mac's
    /// dyld shared cache.
    private static func pairedTestBundleEngine(engineID: String) async throws -> RuntimeEngine {
        var file = try RuntimeFile(contentsOf: URL(fileURLWithPath: testBundleBinaryPath))
        file.dependencyCache = .systemDyldSharedCache
        let engine = try RuntimeEngine(reading: file, engineID: engineID)
        try await engine.connect()
        return engine
    }

    // MARK: - What a file is

    @Test("a thin Mach-O file is read whole, as built for macOS")
    func thinMachOFile() throws {
        let file = try RuntimeFile(contentsOf: URL(fileURLWithPath: Self.testBundleBinaryPath))
        #expect(file.content == .machO(slice: nil))
        #expect(file.platform?.name == "macOS")
        #expect(file.source == .file(name: "anything", url: URL(fileURLWithPath: Self.testBundleBinaryPath)))
    }

    @Test("a fat file is read through the slice this Mac prefers")
    func fatFilePicksPreferredSlice() throws {
        let file = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        guard case .machO(let slice?) = file.content else {
            Issue.record("/usr/bin/true was not read as a fat file: \(file.content)")
            return
        }
        #expect(slice.cpuType == 0x0100_000C)
        #expect(slice.cpuSubtype & 0xFF == 2)
    }

    @Test("a file that is neither Mach-O, a bundle nor a dyld shared cache is refused")
    func refusesOtherFiles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FileEngineTests-\(UUID().uuidString).txt")
        try Data("not a binary".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: RuntimeFileError.unsupportedContent(url.standardizedFileURL.resolvingSymlinksInPath())) {
            try RuntimeFile(contentsOf: url)
        }
    }

    @Test("a bundle lists its executable first and sorts the sidebar under its name")
    func bundleListsExecutableFirst() async throws {
        let file = try RuntimeFile(contentsOf: Self.testBundleURL)
        #expect(file.content == .bundle)
        let engine = try RuntimeEngine(reading: file, engineID: "FileEngineTests.bundle")
        try await engine.connect()
        #expect(await engine.imageList.first == Self.testBundleBinaryPath)
        #expect(engine.imageNodes.map(\.name) == [file.displayName])
        #expect(engine.imageNodes.first?.path == Self.testBundleURL.path, "the group stands for the bundle")
        #expect(engine.imageNodes.first?.children.map(\.name) == ["Contents"], "the group starts at the bundle, not at /")
    }

    @Test("a Mach-O file's group starts at the directory it is in and holds the file under its whole path")
    func machOFileGroupStartsAtItsDirectory() async throws {
        let file = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        let engine = try RuntimeEngine(reading: file, engineID: "FileEngineTests.machOFileGroup")
        try await engine.connect()
        #expect(engine.imageNodes.map(\.name) == [file.displayName])
        let fileNode = try #require(engine.imageNodes.first?.children.first)
        #expect(engine.imageNodes.first?.children.count == 1)
        #expect(fileNode.name == "true")
        #expect(fileNode.isLeaf)
        #expect(fileNode.path == "/usr/bin/true")
    }

    // MARK: - The handle on a file another process reads

    /// What the app holds while the file service reads the file: a window
    /// is open on it before its connection exists, and must never be answered
    /// from the app's own images in the meantime.
    @Test("an engine made for a file it does not read forwards from the start, answering nothing from this process")
    func engineForAFileReadElsewhereForwardsFromTheStart() async throws {
        let file = try RuntimeFile(contentsOf: URL(fileURLWithPath: Self.testBundleBinaryPath))
        let engine = RuntimeEngine(source: file.source, engineID: "FileEngineTests.handle")

        #expect(await engine.forwardsRequests)
        await #expect(throws: (any Error).self) {
            _ = try await engine.objects(in: Self.testBundleBinaryPath)
        }
    }

    @Test("an engine made for the DriverKit shared cache forwards from the start and supports search preparation")
    func engineForDriverKitCacheForwardsFromTheStart() async throws {
        let engine = RuntimeEngine(source: .driverKitCache, engineID: "FileEngineTests.driverKitHandle")

        #expect(await engine.forwardsRequests)
        #expect(engine.preparesImagesForSearch)
        #expect(!engine.diagnosesImageLoadsOnRequest)
        #expect(!RuntimeEngine.asksForServingDyldRootPath(on: .driverKitCache))
        #expect(engine.bookmarkScope == .identified(.driverKitCache))
        await #expect(throws: (any Error).self) {
            _ = try await engine.objects(in: Self.testBundleBinaryPath)
        }
    }

    @Test("an engine made for the kernelcache forwards from the start and disables search preparation")
    func engineForKernelCacheForwardsFromTheStart() async throws {
        let engine = RuntimeEngine(source: .kernelCache, engineID: "FileEngineTests.kernelCacheHandle")

        #expect(await engine.forwardsRequests)
        #expect(!engine.preparesImagesForSearch)
        #expect(!engine.diagnosesImageLoadsOnRequest)
        #expect(!RuntimeEngine.asksForServingDyldRootPath(on: .kernelCache))
        #expect(engine.bookmarkScope == .identified(.kernelCache))
        await #expect(throws: (any Error).self) {
            _ = try await engine.objects(in: Self.testBundleBinaryPath)
        }
    }

    @Test("an engine made for the ExclaveKit shared cache forwards from the start and supports search preparation")
    func engineForExclaveKitCacheForwardsFromTheStart() async throws {
        let engine = RuntimeEngine(source: .exclaveKitCache, engineID: "FileEngineTests.exclaveKitHandle")

        #expect(await engine.forwardsRequests)
        #expect(engine.preparesImagesForSearch)
        #expect(!engine.diagnosesImageLoadsOnRequest)
        #expect(!RuntimeEngine.asksForServingDyldRootPath(on: .exclaveKitCache))
        #expect(engine.bookmarkScope == .identified(.exclaveKitCache))
        await #expect(throws: (any Error).self) {
            _ = try await engine.objects(in: Self.testBundleBinaryPath)
        }
    }

    // MARK: - Reading the same image both ways

    @Test("the file engine lists what the in-process engine lists for the same image")
    func listsWhatTheInProcessEngineLists() async throws {
        let fileEngine = try await Self.pairedTestBundleEngine(engineID: "FileEngineTests.objects.file")
        let processEngine = RuntimeEngine(source: .local, engineID: "FileEngineTests.objects.process")
        try await processEngine.connect()

        let fileObjects = try await fileEngine.objects(in: Self.testBundleBinaryPath)
        let processObjects = try await processEngine.objects(in: Self.testBundleBinaryPath)

        let fileIdentities = Set(Self.flattened(fileObjects).map { "\($0.kind) \($0.name)" })
        let processIdentities = Set(Self.flattened(processObjects).map { "\($0.kind) \($0.name)" })
        #expect(!fileIdentities.isEmpty)
        #expect(fileIdentities.subtracting(processIdentities).isEmpty, "listed by the file engine only: \(fileIdentities.subtracting(processIdentities).sorted())")
        #expect(processIdentities.subtracting(fileIdentities).isEmpty, "listed in process only: \(processIdentities.subtracting(fileIdentities).sorted())")
    }

    @Test("the file engine prints a Swift struct the way the in-process engine does")
    func printsWhatTheInProcessEnginePrints() async throws {
        let fileEngine = try await Self.pairedTestBundleEngine(engineID: "FileEngineTests.print.file")
        let processEngine = RuntimeEngine(source: .local, engineID: "FileEngineTests.print.process")
        try await processEngine.connect()

        let fileFixture = try #require(Self.flattened(try await fileEngine.objects(in: Self.testBundleBinaryPath)).first { $0.displayName == "FilePrintFixture" || $0.displayName.hasSuffix(".FilePrintFixture") })
        let processFixture = try #require(Self.flattened(try await processEngine.objects(in: Self.testBundleBinaryPath)).first { $0.displayName == "FilePrintFixture" || $0.displayName.hasSuffix(".FilePrintFixture") })

        let fileInterface = try #require(try await fileEngine.interface(for: fileFixture, options: .init()))
        let processInterface = try #require(try await processEngine.interface(for: processFixture, options: .init()))
        #expect(fileInterface.interfaceString.string == processInterface.interfaceString.string)
        #expect(fileInterface.interfaceString.string.contains("var identifiers"))
    }

    @Test("a generic type is specialized from the file, with no metadata to instantiate")
    func specializesFile() async throws {
        let engine = try await Self.pairedTestBundleEngine(engineID: "FileEngineTests.specialize")
        try await engine.loadImage(at: "/usr/lib/swift/libswiftCore.dylib")
        let objects = Self.flattened(try await engine.objects(in: Self.testBundleBinaryPath))
        let generic = try #require(objects.first { $0.displayName == "FileSpecializationFixture" || $0.displayName.hasSuffix(".FileSpecializationFixture") })

        let request = try await engine.specializationRequest(for: generic)
        let parameter = try #require(request.parameters.first)
        let intCandidate = try #require(parameter.candidates.first { $0.displayName == "Int" || $0.displayName == "Swift.Int" })
        let specialized = try await engine.specialize(generic, with: RuntimeSpecializationSelection(arguments: [parameter.name: .candidate(intCandidate)]))

        #expect(specialized.displayName.contains("Int"))
        let interface = try #require(try await engine.interface(for: specialized, options: .init()))
        #expect(interface.interfaceString.string.contains("Int"))
    }

    /// The list an image's rows come from is built once. A specialization made
    /// afterwards has to be in it all the same: the sidebar reads the list again
    /// whenever an indexing batch ends or the user comes back to the image, and
    /// a row the user made must not vanish then. The codebase audit's CA.48.
    @Test("a specialization is listed under its generic type from then on, once, and after the ones made before it")
    func specializationStaysInTheImagesList() async throws {
        let engine = try await Self.pairedTestBundleEngine(engineID: "FileEngineTests.specializationList")
        try await engine.loadImage(at: "/usr/lib/swift/libswiftCore.dylib")
        let isFixture: (RuntimeObject) -> Bool = { $0.displayName == "FileSpecializationFixture" || $0.displayName.hasSuffix(".FileSpecializationFixture") }
        let generic = try #require(Self.flattened(try await engine.objects(in: Self.testBundleBinaryPath)).first(where: isFixture))
        #expect(generic.children.isEmpty)
        let parameter = try #require(try await engine.specializationRequest(for: generic).parameters.first)
        func specialize(with typeName: String) async throws -> RuntimeObject {
            let candidate = try #require(parameter.candidates.first { $0.displayName == typeName || $0.displayName == "Swift.\(typeName)" })
            return try await engine.specialize(generic, with: RuntimeSpecializationSelection(arguments: [parameter.name: .candidate(candidate)]))
        }

        let specializedWithInt = try await specialize(with: "Int")
        let specializedWithBool = try await specialize(with: "Bool")

        let listedGeneric = try #require(Self.flattened(try await engine.objects(in: Self.testBundleBinaryPath)).first(where: isFixture))
        #expect(listedGeneric.children == [specializedWithInt, specializedWithBool])
        #expect(listedGeneric.children.allSatisfy { $0.properties.contains(.isSpecialized) })
    }

    @Test("a specialization lists its nested types in the order the source declares them")
    func specializationKeepsTheOrderOfItsNestedTypes() async throws {
        let engine = try await Self.pairedTestBundleEngine(engineID: "FileEngineTests.nestedSpecialization")
        try await engine.loadImage(at: "/usr/lib/swift/libswiftCore.dylib")
        let objects = try await engine.objects(in: Self.testBundleBinaryPath)
        let generic = try #require(objects.first { $0.displayName.hasSuffix("FileNestedSpecializationFixture") })
        func ownNames(_ children: [RuntimeObject]) -> [String] {
            children.map { child in ["Zeroth", "First", "Second"].first { child.displayName.hasSuffix($0) } ?? child.displayName }
        }
        #expect(ownNames(generic.children) == ["Zeroth", "First", "Second"])

        let parameter = try #require(try await engine.specializationRequest(for: generic).parameters.first)
        let intCandidate = try #require(parameter.candidates.first { $0.displayName == "Int" || $0.displayName == "Swift.Int" })
        let specialized = try await engine.specialize(generic, with: RuntimeSpecializationSelection(arguments: [parameter.name: .candidate(intCandidate)]))
        #expect(ownNames(specialized.children) == ["Zeroth", "First", "Second"])
        for child in specialized.children {
            #expect(try await engine.interface(for: child, options: .init()) != nil)
        }
    }

    // MARK: - Dependencies

    @Test("a file's dependencies resolve into the dyld shared cache it is paired with")
    func dependenciesResolveIntoThePairedCache() async throws {
        let engine = try await Self.pairedTestBundleEngine(engineID: "FileEngineTests.dependencies")
        let dependencies = try await engine.dependencies(for: Self.testBundleBinaryPath, ancestorRpaths: [], mainExecutablePath: Self.testBundleBinaryPath)
        #expect(dependencies.contains { $0.resolvedPath == Self.libobjcPath })
        #expect(await engine.canOpenImage(at: Self.libobjcPath))
    }

    /// The cache's images and the dependency closures of the Swift layout
    /// engine read one opening of this Mac's cache. A catalog that opened a
    /// copy of its own mapped all of its eighty-odd files a second time, in a
    /// service that starts with room for 256 descriptors.
    @Test("a file paired with this Mac's dyld shared cache reads the opening of it this process shares")
    func thePairedSystemCacheIsTheProcessSharedOpening() throws {
        var file = try RuntimeFile(contentsOf: URL(fileURLWithPath: Self.testBundleBinaryPath))
        file.dependencyCache = .systemDyldSharedCache

        let catalog = try RuntimeFileImageCatalog(file: file)

        let libobjc = try #require(catalog.machO(forImagePath: Self.libobjcPath))
        let sharedHostCache = try #require(FullDyldCache.cachedHost)
        #expect(libobjc._cachedFullCache === sharedHostCache)
    }

    // MARK: - A dyld shared cache

    @Test("an Objective-C class is found by name in the cache image that exports it")
    func findsAClassInTheImageThatExportsIt() async throws {
        let cacheURL = try #require(FullDyldCache.host?.url)
        let file = try RuntimeFile(contentsOf: cacheURL)
        #expect(file.content == .dyldSharedCache)
        let engine = try RuntimeEngine(reading: file, engineID: "FileEngineTests.cache")
        try await engine.connect()
        #expect(await engine.imageList.contains(Self.libobjcPath))

        let reference = RuntimeObject(name: "NSObject", displayName: "NSObject", kind: .objc(.type(.class)), imagePath: "", children: [])
        let interface = try #require(try await engine.interface(for: reference, options: .init()))

        #expect(interface.object.imagePath == Self.libobjcPath)
        #expect(interface.interfaceString.string.contains("@interface NSObject"))
    }
}
