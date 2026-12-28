#if os(macOS)
import Foundation
import Testing
import MachOKit
import MachOKitExtensions
@testable import RuntimeViewerCore

/// Each engine harvests the field names of C structs and unions from the
/// instance variables of its dyld shared cache once, in the background from
/// its first section build on, and prints every struct and union with them
/// (proposal `objc-struct-field-names-from-shared-cache`).
///
/// Foundation is the fixture: it lists `CGPoint` from its method signatures
/// alone, so its own encodings name no field of it, while AppKit's
/// `NSView._frame` names `CGRect`, `CGPoint` and `CGSize`. Harvesting AppKit
/// alone stands in for the whole cache wherever a test only needs names to
/// borrow: a debug build reads the whole cache for about ten seconds. Only
/// `factoriesOnOneCacheShareTheProcessHarvest` reads it whole, once for the
/// process, as every other engine of a test process does anyway.
@Suite("Struct and union field names harvested from the shared cache", .serialized)
struct ObjCFieldNameHarvestTests {
    private static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Foundation"

    /// The images of this Mac's dyld shared cache, read once for the suite.
    private static let hostCacheImageFiles: [MachOFile] = RuntimeProcessImageCatalog().sharedCacheImageFiles()?.imageFiles ?? []

    /// What AppKit's instance variables name, harvested once for the suite.
    private static let appKitFieldNameIndex: ObjCFieldNameIndex = {
        let appKitFiles = hostCacheImageFiles.filter { $0.imagePath.hasSuffix("/AppKit.framework/Versions/C/AppKit") }
        return ObjCFieldNameIndex(harvestingInstanceVariablesOf: appKitFiles)
    }()

    /// Counts the harvests a factory starts, and lets a test wait for the
    /// first.
    private actor HarvestCounter {
        private(set) var harvestCount = 0

        private var waiters: [CheckedContinuation<Void, Never>] = []

        func recordHarvest() {
            harvestCount += 1
            releaseWaiters()
        }

        /// Returns once a harvest is recorded, or `releaseWaiters()` gives up.
        func waitForAHarvest() async {
            if harvestCount > 0 {
                return
            }
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }

        func releaseWaiters() {
            let releasedWaiters = waiters
            waiters.removeAll()
            for waiter in releasedWaiters {
                waiter.resume()
            }
        }
    }

    /// Counts harvests run synchronously, as the process's shared table runs
    /// them.
    private final class SynchronousHarvestCounter: @unchecked Sendable {
        private let lock = NSLock()

        private var count = 0

        var harvestCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }

        func recordHarvest() {
            lock.lock()
            defer { lock.unlock() }
            count += 1
        }
    }

    /// Holds a harvest back until the test opens it.
    private actor HarvestGate {
        private(set) var isOpen = false

        private var waiters: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            if isOpen {
                return
            }
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }

        func open() {
            isOpen = true
            let releasedWaiters = waiters
            waiters.removeAll()
            for waiter in releasedWaiters {
                waiter.resume()
            }
        }
    }

    /// A factory over this process's images whose harvest returns `index`,
    /// is counted by `counter` and, when there is a `gate`, finishes only once
    /// the gate opens.
    private static func factory(
        harvesting index: ObjCFieldNameIndex,
        countedBy counter: HarvestCounter,
        heldBy gate: HarvestGate? = nil
    ) -> RuntimeObjCSectionFactory<RuntimeLoadedImageReading> {
        RuntimeObjCSectionFactory(
            catalog: RuntimeProcessImageCatalog(),
            relationshipGraphStore: RuntimeRelationshipGraphStore(),
            harvestFieldNameIndex: {
                await counter.recordHarvest()
                await gate?.wait()
                return index
            }
        )
    }

    /// Waits for `counter` to record a harvest, which a factory starts
    /// detached, and returns how many it recorded. Two minutes without one is
    /// a factory that started none: the wait gives up then, so the test
    /// fails instead of hanging.
    private static func harvestCount(afterAHarvestStartsIn counter: HarvestCounter) async -> Int {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await counter.waitForAHarvest()
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 120_000_000_000)
                await counter.releaseWaiters()
            }
            await group.next()
            group.cancelAll()
        }
        return await counter.harvestCount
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

        #expect(RuntimeProcessImageCatalog().sharedCacheImageFiles()?.cacheUUID == hostCache.mainCacheHeader.uuid)

        let frameworkInstanceCatalog = RuntimeFrameworkInstanceImageCatalog(baselineImagePaths: [])
        let frameworkInstanceCacheImageFiles = try #require(frameworkInstanceCatalog.sharedCacheImageFiles())
        #expect(frameworkInstanceCacheImageFiles.imageFiles.map(\.imagePath) == processImagePaths)
        #expect(frameworkInstanceCacheImageFiles.cacheUUID == hostCache.mainCacheHeader.uuid)
    }

    @Test("A file catalog lists the images of the dyld shared cache it is paired with")
    func fileCatalogListsItsCacheImageFiles() throws {
        var file = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        file.dependencyCache = .systemDyldSharedCache
        let catalog = try RuntimeFileImageCatalog(file: file)

        let cacheImageFiles = try #require(catalog.sharedCacheImageFiles())
        let cacheImagePaths = cacheImageFiles.imageFiles.map(\.imagePath)
        #expect(!cacheImagePaths.isEmpty)
        #expect(cacheImageFiles.cacheUUID == FullDyldCache.cachedHost?.mainCacheHeader.uuid, "paired with this Mac's cache, it shares this Mac's harvest")
        #expect(cacheImagePaths == catalog.imagePaths().filter { catalog.isSharedCacheImage($0) })
        #expect(!cacheImagePaths.contains(file.url.path), "the file's own image is no cache image")
        #expect(cacheImagePaths == Self.hostCacheImageFiles.map(\.imagePath))

        var unpairedFile = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        unpairedFile.dependencyCache = nil
        #expect(try RuntimeFileImageCatalog(file: unpairedFile).sharedCacheImageFiles() == nil)
    }

    // MARK: - One harvest per process and cache

    @Test("The process harvests each cache once, however many ask for it")
    func processHarvestsEachCacheOnce() async {
        let counter = SynchronousHarvestCounter()
        let cacheUUID = UUID()
        let otherCacheUUID = UUID()
        let harvestIndex = Self.appKitFieldNameIndex

        let firstHarvest = RuntimeSharedCacheFieldNameHarvests.harvest(ofCacheIdentifiedBy: cacheUUID) {
            counter.recordHarvest()
            return harvestIndex
        }
        let secondHarvest = RuntimeSharedCacheFieldNameHarvests.harvest(ofCacheIdentifiedBy: cacheUUID) {
            counter.recordHarvest()
            return ObjCFieldNameIndex()
        }
        #expect(await firstHarvest.value == harvestIndex)
        #expect(await secondHarvest.value == harvestIndex, "the second asker waits for the first harvest")
        #expect(counter.harvestCount == 1)

        let otherCacheHarvest = RuntimeSharedCacheFieldNameHarvests.harvest(ofCacheIdentifiedBy: otherCacheUUID) {
            counter.recordHarvest()
            return ObjCFieldNameIndex()
        }
        #expect(await otherCacheHarvest.value.isEmpty)
        #expect(counter.harvestCount == 2, "another cache gets a harvest of its own")

        #expect(await RuntimeSharedCacheFieldNameHarvests.fieldNameIndex(of: nil).isEmpty, "no cache, nothing to harvest")
    }

    @Test("Two factories on this Mac's cache share the process's harvest of it")
    func factoriesOnOneCacheShareTheProcessHarvest() async throws {
        let hostCacheUUID = try #require(FullDyldCache.cachedHost?.mainCacheHeader.uuid)
        let firstFactory = RuntimeObjCSectionFactory<RuntimeLoadedImageReading>()
        let secondFactory = RuntimeObjCSectionFactory<RuntimeLoadedImageReading>()

        // Whichever engine of this process asked first, the harvest of this
        // Mac's cache is under its UUID now.
        let firstFieldNameIndex = await firstFactory.fieldNameIndex()
        let secondFieldNameIndex = await secondFactory.fieldNameIndex()
        let counter = SynchronousHarvestCounter()
        let processHarvest = RuntimeSharedCacheFieldNameHarvests.harvest(ofCacheIdentifiedBy: hostCacheUUID) {
            counter.recordHarvest()
            return ObjCFieldNameIndex()
        }

        #expect(!firstFieldNameIndex.isEmpty)
        #expect(secondFieldNameIndex == firstFieldNameIndex)
        #expect(await processHarvest.value == firstFieldNameIndex)
        #expect(counter.harvestCount == 0, "the factories already harvested this Mac's cache, under its UUID")
    }

    // MARK: - Harvesting

    @Test("A factory starts its harvest with its first section build, before any struct is printed")
    func factoryStartsHarvestWithItsFirstSectionBuild() async throws {
        let counter = HarvestCounter()
        let factory = Self.factory(harvesting: Self.appKitFieldNameIndex, countedBy: counter)
        #expect(await counter.harvestCount == 0)

        let (section, objects) = try await Self.foundationSection(of: factory)
        #expect(await Self.harvestCount(afterAHarvestStartsIn: counter) == 1, "building a section starts the harvest")

        _ = try await factory.section(for: "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation")
        let point = try #require(objects.first { $0.name == "CGPoint" && $0.kind == .c(.struct) })
        #expect(try await Self.interfaceText(of: point, in: section).contains("double x;"))
        #expect(await factory.fieldNameIndex() == Self.appKitFieldNameIndex)
        #expect(await counter.harvestCount == 1, "a second section build and a struct print start no other harvest")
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

    @Test("A class, a protocol or a category prints while the harvest is still running")
    func classInterfaceDoesNotWaitForHarvest() async throws {
        let counter = HarvestCounter()
        let gate = HarvestGate()
        let factory = Self.factory(harvesting: Self.appKitFieldNameIndex, countedBy: counter, heldBy: gate)
        let (section, objects) = try await Self.foundationSection(of: factory)
        #expect(await Self.harvestCount(afterAHarvestStartsIn: counter) == 1)

        let someClass = try #require(objects.first { $0.kind == .objc(.type(.class)) })
        let someProtocol = try #require(objects.first { $0.kind == .objc(.type(.protocol)) })
        let someCategory = try #require(objects.first { $0.kind == .objc(.category(.class)) })

        // A print that waited for the harvest would wait for the gate; the
        // timeout opens it, so a failing test fails instead of hanging.
        let printedBeforeTheGateOpened = try await withThrowingTaskGroup(of: Bool?.self) { group in
            group.addTask {
                for object in [someClass, someProtocol, someCategory] {
                    #expect(try await !Self.interfaceText(of: object, in: section).isEmpty)
                    _ = try await section.corpusPrint(for: object, transformer: .default)
                }
                return await !gate.isOpen
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                await gate.open()
                return nil
            }
            var printedBeforeTheGateOpened = false
            for try await childResult in group {
                if let childResult {
                    printedBeforeTheGateOpened = childResult
                    group.cancelAll()
                    break
                }
            }
            return printedBeforeTheGateOpened
        }
        await gate.open()

        #expect(printedBeforeTheGateOpened, "classes, protocols and categories print without waiting for the harvest")
        #expect(await factory.fieldNameIndex() == Self.appKitFieldNameIndex)
        #expect(await counter.harvestCount == 1)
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
