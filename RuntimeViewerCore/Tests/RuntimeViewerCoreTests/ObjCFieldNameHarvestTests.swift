#if os(macOS)
import Foundation
import Testing
import MachOKit
import MachOKitExtensions
@testable import RuntimeViewerCore

/// Each engine harvests the field names of C structs and unions from the
/// instance variables of its dyld shared cache once, the first time it prints
/// a struct or union, and prints every struct and union with them (proposal
/// `objc-struct-field-names-from-shared-cache`).
///
/// Foundation is the fixture: it lists `CGPoint` from its method signatures
/// alone, so its own encodings name no field of it, while AppKit's
/// `NSView._frame` names `CGRect`, `CGPoint` and `CGSize`. Harvesting AppKit
/// alone stands in for the whole cache wherever a test only needs names to
/// borrow: a debug build reads the whole cache for about ten seconds.
@Suite("Struct and union field names harvested from the shared cache", .serialized)
struct ObjCFieldNameHarvestTests {
    private static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Foundation"

    /// The images of this Mac's dyld shared cache, read once for the suite.
    private static let hostCacheImageFiles: [MachOFile] = RuntimeProcessImageCatalog().sharedCacheImageFiles()

    /// What AppKit's instance variables name, harvested once for the suite.
    private static let appKitFieldNameIndex: ObjCFieldNameIndex = {
        let appKitFiles = hostCacheImageFiles.filter { $0.imagePath.hasSuffix("/AppKit.framework/Versions/C/AppKit") }
        return ObjCFieldNameIndex(harvestingInstanceVariablesOf: appKitFiles)
    }()

    /// Counts the harvests a factory starts.
    private actor HarvestCounter {
        private(set) var harvestCount = 0

        func recordHarvest() {
            harvestCount += 1
        }
    }

    /// A factory over this process's images whose harvest returns `index`
    /// and is counted by `counter`.
    private static func factory(
        harvesting index: ObjCFieldNameIndex,
        countedBy counter: HarvestCounter
    ) -> RuntimeObjCSectionFactory<RuntimeLoadedImageReading> {
        RuntimeObjCSectionFactory(
            catalog: RuntimeProcessImageCatalog(),
            placeholderImage: .current(),
            harvestFieldNameIndex: {
                await counter.recordHarvest()
                return index
            }
        )
    }

    private static func foundationSection(
        of factory: RuntimeObjCSectionFactory<RuntimeLoadedImageReading>
    ) async throws -> (section: RuntimeObjCSection<RuntimeLoadedImageReading>, objects: [RuntimeObject]) {
        let section = try await factory.section(for: foundationPath).section
        let objects = try await section.allObjects()
        return (section, objects)
    }

    private static func interfaceText(
        of object: RuntimeObject,
        in section: RuntimeObjCSection<RuntimeLoadedImageReading>
    ) async throws -> String {
        let options = RuntimeObjectInterface.GenerationOptions()
        let interface = try await section.interface(
            for: object,
            using: options.objcHeaderOptions,
            transformer: options.transformer.objc,
            marksCommentStructure: false
        )
        return interface.interfaceString.string
    }

    // MARK: - Where the harvest reads from

    @Test("The process catalogs list every image of this Mac's dyld shared cache")
    func processCatalogListsHostSharedCacheFiles() throws {
        let hostCache = try #require(FullDyldCache.cachedHost, "this system exposes no dyld shared cache file")
        var expectedImagePaths: [String] = []
        var seenImagePaths: Set<String> = []
        for machOFile in hostCache.machOFiles() where seenImagePaths.insert(machOFile.imagePath).inserted {
            expectedImagePaths.append(machOFile.imagePath)
        }

        let processImagePaths = Self.hostCacheImageFiles.map(\.imagePath)
        #expect(!processImagePaths.isEmpty)
        #expect(processImagePaths == expectedImagePaths)
        #expect(processImagePaths.contains { $0.hasSuffix("/Foundation.framework/Versions/C/Foundation") })

        let frameworkInstanceCatalog = RuntimeFrameworkInstanceImageCatalog(baselineImagePaths: [])
        #expect(frameworkInstanceCatalog.sharedCacheImageFiles().map(\.imagePath) == processImagePaths)
    }

    @Test("A file catalog lists the images of the dyld shared cache it is paired with")
    func fileCatalogListsItsCacheImageFiles() throws {
        var file = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        file.dependencyCache = .systemDyldSharedCache
        let catalog = try RuntimeFileImageCatalog(file: file)

        let cacheImagePaths = catalog.sharedCacheImageFiles().map(\.imagePath)
        #expect(!cacheImagePaths.isEmpty)
        #expect(cacheImagePaths == catalog.imagePaths().filter { catalog.isSharedCacheImage($0) })
        #expect(!cacheImagePaths.contains(file.url.path), "the file's own image is no cache image")
        #expect(cacheImagePaths == Self.hostCacheImageFiles.map(\.imagePath))

        var unpairedFile = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        unpairedFile.dependencyCache = nil
        #expect(try RuntimeFileImageCatalog(file: unpairedFile).sharedCacheImageFiles().isEmpty)
    }

    // MARK: - Harvesting

    @Test("Harvesting in chunks on a task group equals harvesting one image after another")
    func concurrentHarvestEqualsSequentialHarvest() async throws {
        let images = Array(Self.hostCacheImageFiles.prefix(300))
        try #require(images.count == 300)

        let sequential = ObjCFieldNameIndex(harvestingInstanceVariablesOf: images)
        let concurrent = await ObjCFieldNameIndex.harvestingInstanceVariables(concurrentlyOf: images, chunkSize: 16)
        let concurrentInOneChunk = await ObjCFieldNameIndex.harvestingInstanceVariables(concurrentlyOf: images, chunkSize: 1000)

        #expect(!sequential.isEmpty)
        #expect(concurrent == sequential)
        #expect(concurrentInOneChunk == sequential)
        #expect(await ObjCFieldNameIndex.harvestingInstanceVariables(concurrentlyOf: []).isEmpty)
    }

    // MARK: - Printing

    @Test("A factory harvests once for every struct and union it prints")
    func factoryHarvestsOnceForManyStructPrints() async throws {
        let counter = HarvestCounter()
        let factory = Self.factory(harvesting: Self.appKitFieldNameIndex, countedBy: counter)
        let (section, objects) = try await Self.foundationSection(of: factory)
        let cObjects = objects.filter { object in
            if case .c = object.kind { return true }
            return false
        }
        try #require(cObjects.count > 1)

        try await withThrowingTaskGroup(of: String.self) { group in
            for object in cObjects + cObjects {
                group.addTask { try await Self.interfaceText(of: object, in: section) }
            }
            for try await _ in group {}
        }

        #expect(await counter.harvestCount == 1)
        #expect(await factory.fieldNameIndex() == Self.appKitFieldNameIndex)
        #expect(await counter.harvestCount == 1)
    }

    @Test("Printing a class, a protocol or a category starts no harvest")
    func classInterfaceDoesNotWaitForHarvest() async throws {
        let counter = HarvestCounter()
        let factory = Self.factory(harvesting: Self.appKitFieldNameIndex, countedBy: counter)
        let (section, objects) = try await Self.foundationSection(of: factory)

        let someClass = try #require(objects.first { $0.kind == .objc(.type(.class)) })
        let someProtocol = try #require(objects.first { $0.kind == .objc(.type(.protocol)) })
        let someCategory = try #require(objects.first { $0.kind == .objc(.category(.class)) })
        for object in [someClass, someProtocol, someCategory] {
            #expect(try await !Self.interfaceText(of: object, in: section).isEmpty)
            _ = try await section.corpusPrint(for: object, transformer: .default)
        }

        #expect(await counter.harvestCount == 0)
    }

    @Test("A struct prints with the names the harvest found")
    func structInterfaceUsesHarvestedNames() async throws {
        let counter = HarvestCounter()
        let (section, objects) = try await Self.foundationSection(of: Self.factory(harvesting: Self.appKitFieldNameIndex, countedBy: counter))
        let point = try #require(objects.first { $0.name == "CGPoint" && $0.kind == .c(.struct) }, "Foundation lists CGPoint")

        let pointText = try await Self.interfaceText(of: point, in: section)
        #expect(pointText.contains("double x;"))
        #expect(pointText.contains("double y;"))
        #expect(!pointText.contains("x0"))

        let (sectionWithoutNames, _) = try await Self.foundationSection(of: Self.factory(harvesting: ObjCFieldNameIndex(), countedBy: HarvestCounter()))
        let unnamedPointText = try await Self.interfaceText(of: point, in: sectionWithoutNames)
        #expect(unnamedPointText.contains("double x0;"), "without a harvest Foundation names no field of CGPoint")
    }

    @Test("A struct's corpus print reads as its interface")
    func corpusPrintOfStructMatchesItsInterface() async throws {
        let counter = HarvestCounter()
        let (section, objects) = try await Self.foundationSection(of: Self.factory(harvesting: Self.appKitFieldNameIndex, countedBy: counter))
        let point = try #require(objects.first { $0.name == "CGPoint" && $0.kind == .c(.struct) })

        let corpusPrint = try #require(try await section.corpusPrint(for: point, transformer: .default))
        let interfaceText = try await Self.interfaceText(of: point, in: section)

        #expect(corpusPrint.interface.text == interfaceText)
        #expect(corpusPrint.interface.text.contains("double x;"))
        #expect(await counter.harvestCount == 1)
    }
}
#endif
