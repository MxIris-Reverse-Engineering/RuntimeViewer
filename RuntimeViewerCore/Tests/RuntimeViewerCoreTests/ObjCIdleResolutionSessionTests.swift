#if os(macOS)
import Darwin
import Foundation
import MachOKit
import ObjCInterface
import Semantic
import Testing
@testable import ObjCIndexing
@testable import RuntimeViewerCore

/// Step 10 of proposal `index-memory-slimming`: the single Objective-C prints
/// of one image — an export's, one request per object — share a resolution
/// session while they keep coming, and the session goes once they stop.
///
/// Most tests decide themselves when the idle time is over through a release
/// scheduler that only records what it was asked to run
/// (`RecordingReleaseScheduler`), so they do not depend on how fast the
/// machine is. CoreData is the image printed: classes descending from
/// Foundation's, protocols adopting other protocols, and categories, in an
/// image small enough to print whole.
@Suite("Objective-C prints sharing an idle resolution session", .serialized)
struct ObjCIdleResolutionSessionTests {
    private struct MissingFixture: Swift.Error {
        let description: String
    }

    private static let coreDataPath = "/System/Library/Frameworks/CoreData.framework/Versions/A/CoreData"

    /// Keeps the releases a holder schedules instead of running them, until
    /// the test runs them.
    private final class RecordingReleaseScheduler: @unchecked Sendable {
        private let lock = NSLock()
        private var pendingReleases: [@Sendable () -> Void] = []

        var scheduler: RuntimeObjCIdleResolutionSession.ReleaseScheduler {
            { [self] _, release in
                lock.withLock { pendingReleases.append(release) }
            }
        }

        var pendingReleaseCount: Int {
            lock.withLock { pendingReleases.count }
        }

        /// Runs the oldest scheduled release, as if its idle time were over.
        func runOldestRelease() {
            let release = lock.withLock { pendingReleases.isEmpty ? nil : pendingReleases.removeFirst() }
            release?()
        }

        func runAllReleases() {
            while pendingReleaseCount > 0 {
                runOldestRelease()
            }
        }
    }

    /// A section over CoreData of its own, with `idleResolutionSession`, and
    /// its Objective-C objects.
    private static func coreDataSection(idleResolutionSession: RuntimeObjCIdleResolutionSession) async throws -> (section: RuntimeObjCSection<RuntimeLoadedImageReading>, machO: MachOImage, objects: [RuntimeObject]) {
        guard dlopen(coreDataPath, RTLD_LAZY) != nil else {
            throw MissingFixture(description: "CoreData could not be loaded into the test process")
        }
        let factory = RuntimeObjCSectionFactory()
        guard let machO = RuntimeProcessImageCatalog().machO(forImagePath: coreDataPath) else {
            throw MissingFixture(description: "CoreData is not among the images loaded into the test process")
        }
        let section = try await RuntimeObjCSection(imagePath: coreDataPath, machO: machO, factory: factory, idleResolutionSession: idleResolutionSession)
        let objects = try await section.allObjects()
        return (section, machO, objects)
    }

    private static let generationOptions = RuntimeObjectInterface.GenerationOptions()

    private static func print(_ object: RuntimeObject, with section: RuntimeObjCSection<RuntimeLoadedImageReading>, marksCommentStructure: Bool = false) async throws -> RuntimeObjectInterface {
        try await section.interface(
            for: object,
            using: generationOptions.objcHeaderOptions,
            transformer: generationOptions.transformer.objc,
            marksCommentStructure: marksCommentStructure
        )
    }

    /// `object` printed through the builder with no session at all, as
    /// `RuntimeObjCSection.interface(for:using:transformer:marksCommentStructure:swiftImportNotes:)`
    /// would print it without one.
    private static func printWithoutSession(_ object: RuntimeObject, section: RuntimeObjCSection<RuntimeLoadedImageReading>, machO: MachOImage, marksCommentStructure: Bool) throws -> RuntimeObjectInterface {
        let builder = ObjCInterfaceBuilder(indexer: section.objcIndexer.upstream, machO: machO, marksCommentStructure: marksCommentStructure)
        let (cTypeReplacements, ivarOffsetCommentBuilder) = RuntimeObjCSection<RuntimeLoadedImageReading>.builderInputs(for: generationOptions.transformer.objc)
        let options = generationOptions.objcHeaderOptions
        let interfaceString = switch object.kind {
        case .objc(.type(.class)):
            builder.classInterface(named: object.name, options: options, cTypeReplacements: cTypeReplacements, ivarOffsetCommentBuilder: ivarOffsetCommentBuilder, session: nil)
        case .objc(.type(.protocol)):
            builder.protocolInterface(named: object.name, options: options, cTypeReplacements: cTypeReplacements, ivarOffsetCommentBuilder: ivarOffsetCommentBuilder, session: nil)
        case .objc(.category(.class)):
            builder.categoryInterface(uniqueName: object.name, options: options, cTypeReplacements: cTypeReplacements, ivarOffsetCommentBuilder: ivarOffsetCommentBuilder, session: nil)
        default:
            nil as SemanticString?
        }
        let printed = try #require(interfaceString, "\(object.name)")
        if marksCommentStructure {
            return RuntimeObjectInterface(object: object, markedInterfaceString: printed.frozen(), interfaceLanguage: .objectiveC)
        }
        return RuntimeObjectInterface(object: object, interfaceString: printed, interfaceLanguage: .objectiveC)
    }

    private static func objectiveCObjects(in objects: [RuntimeObject]) -> [RuntimeObject] {
        objects.filter { object in
            switch object.kind {
            case .objc(.type(.class)), .objc(.type(.protocol)), .objc(.category(.class)):
                return true
            default:
                return false
            }
        }
    }

    @Test("prints that follow each other share one session")
    func consecutivePrintsShareTheSession() async throws {
        let releaseScheduler = RecordingReleaseScheduler()
        let idleResolutionSession = RuntimeObjCIdleResolutionSession(releaseScheduler: releaseScheduler.scheduler)
        let (section, _, objects) = try await Self.coreDataSection(idleResolutionSession: idleResolutionSession)
        let classes = objects.filter { $0.kind == .objc(.type(.class)) }
        try #require(classes.count >= 2)
        #expect(idleResolutionSession.currentSession == nil, "no print has run yet")

        _ = try await Self.print(classes[0], with: section)
        let firstSession = try #require(idleResolutionSession.currentSession, "the first print should leave its session for the next")
        _ = try await Self.print(classes[1], with: section)

        #expect(idleResolutionSession.currentSession === firstSession, "the second print should have taken the first one's session")
        #expect(idleResolutionSession.madeSessionCount == 1)
    }

    // MARK: - The prints hand the session to the builder

    /// A class print hands the idle session to the builder, which keeps the
    /// superclasses it parsed there — `NSPersistentStore` and `NSObject` for
    /// `NSAtomicStore` — and a second print of the class reads them back
    /// instead of keeping them again. No class of that chain is a Swift
    /// class, so the runtime does not rewrite one between the two prints.
    @Test("a class print keeps its superclasses in the idle session and the next print reuses them")
    func classPrintsUseTheIdleSession() async throws {
        let releaseScheduler = RecordingReleaseScheduler()
        let idleResolutionSession = RuntimeObjCIdleResolutionSession(releaseScheduler: releaseScheduler.scheduler)
        let (section, _, objects) = try await Self.coreDataSection(idleResolutionSession: idleResolutionSession)
        let atomicStore = try #require(objects.first { $0.kind == .objc(.type(.class)) && $0.name == "NSAtomicStore" })
        #expect(section.objcIndexer.classInfoChain(forName: atomicStore.name)?.map(\.name) == ["NSAtomicStore", "NSPersistentStore", "NSObject"])

        _ = try await Self.print(atomicStore, with: section)
        let session = try #require(idleResolutionSession.currentSession)
        #expect(session.cachedValueCount == 2, "the print should have kept both superclasses in the idle session")

        _ = try await Self.print(atomicStore, with: section)
        #expect(idleResolutionSession.currentSession === session)
        #expect(session.cachedValueCount == 2, "the second print should have read the superclasses from the session")
    }

    /// A protocol print hands the idle session to the builder, which keeps
    /// the protocol there; a second print reads it back.
    @Test("a protocol print keeps the protocol in the idle session and the next print reuses it")
    func protocolPrintsUseTheIdleSession() async throws {
        let releaseScheduler = RecordingReleaseScheduler()
        let idleResolutionSession = RuntimeObjCIdleResolutionSession(releaseScheduler: releaseScheduler.scheduler)
        let (section, _, objects) = try await Self.coreDataSection(idleResolutionSession: idleResolutionSession)
        let someProtocol = try #require(objects.filter { $0.kind == .objc(.type(.protocol)) }.min { $0.name < $1.name })

        _ = try await Self.print(someProtocol, with: section)
        let session = try #require(idleResolutionSession.currentSession)
        #expect(session.cachedValueCount == 1, "the print of \(someProtocol.name) should have kept the protocol in the idle session")

        _ = try await Self.print(someProtocol, with: section)
        #expect(idleResolutionSession.currentSession === session)
        #expect(session.cachedValueCount == 1, "the second print of \(someProtocol.name) should have read the protocol from the session")
    }

    /// A category is parsed afresh on every print, a session or not
    /// (MachOObjCSection's `ObjCInterfaceIndexer.categoryInfo(forName:in:)`),
    /// so a category print leaves the idle session as it found it.
    @Test("a category print keeps nothing in the idle session")
    func categoryPrintsKeepNothingInTheIdleSession() async throws {
        let releaseScheduler = RecordingReleaseScheduler()
        let idleResolutionSession = RuntimeObjCIdleResolutionSession(releaseScheduler: releaseScheduler.scheduler)
        let (section, _, objects) = try await Self.coreDataSection(idleResolutionSession: idleResolutionSession)
        let someCategory = try #require(objects.filter { $0.kind == .objc(.category(.class)) }.min { $0.name < $1.name })

        _ = try await Self.print(someCategory, with: section)
        let session = try #require(idleResolutionSession.currentSession)
        #expect(session.cachedValueCount == 0, "the print of \(someCategory.name) kept something in the idle session")

        _ = try await Self.print(someCategory, with: section)
        #expect(idleResolutionSession.currentSession === session)
        #expect(session.cachedValueCount == 0, "the second print of \(someCategory.name) kept something in the idle session")
    }

    @Test("a print reads the same with the idle session as without any", arguments: [false, true])
    func printsMatchWithAndWithoutTheIdleSession(marksCommentStructure: Bool) async throws {
        let releaseScheduler = RecordingReleaseScheduler()
        let idleResolutionSession = RuntimeObjCIdleResolutionSession(releaseScheduler: releaseScheduler.scheduler)
        let (section, machO, objects) = try await Self.coreDataSection(idleResolutionSession: idleResolutionSession)
        let objectiveCObjects = Self.objectiveCObjects(in: objects)
        try #require(objectiveCObjects.contains { $0.kind == .objc(.type(.class)) })
        try #require(objectiveCObjects.contains { $0.kind == .objc(.type(.protocol)) })
        try #require(objectiveCObjects.contains { $0.kind == .objc(.category(.class)) })

        for object in objectiveCObjects {
            let withIdleSession = try await Self.print(object, with: section, marksCommentStructure: marksCommentStructure)
            let withoutSession = try Self.printWithoutSession(object, section: section, machO: machO, marksCommentStructure: marksCommentStructure)
            #expect(withIdleSession.interfaceString.string == withoutSession.interfaceString.string, "\(object.name)")
            #expect(withIdleSession.commentStructure == withoutSession.commentStructure, "\(object.name)")
        }
        // Every print went through one session that was never released in
        // between, so the later ones read what the earlier ones parsed.
        #expect(idleResolutionSession.madeSessionCount == 1)
        #expect(releaseScheduler.pendingReleaseCount == objectiveCObjects.count)
    }

    @Test("a section's session is released once its prints have been idle")
    func sectionReleasesTheSessionOnceIdle() async throws {
        let releaseScheduler = RecordingReleaseScheduler()
        let idleResolutionSession = RuntimeObjCIdleResolutionSession(releaseScheduler: releaseScheduler.scheduler)
        let (section, _, objects) = try await Self.coreDataSection(idleResolutionSession: idleResolutionSession)
        let someClass = try #require(objects.first { $0.kind == .objc(.type(.class)) })

        _ = try await Self.print(someClass, with: section)
        weak let printedSession = idleResolutionSession.currentSession
        #expect(printedSession != nil)
        #expect(releaseScheduler.pendingReleaseCount == 1)

        releaseScheduler.runAllReleases()

        #expect(idleResolutionSession.currentSession == nil)
        #expect(printedSession == nil, "the released session is still alive")
    }

    @Test("the session is released after the idle duration on its own")
    func sessionIsReleasedAfterTheIdleDuration() async throws {
        let idleResolutionSession = RuntimeObjCIdleResolutionSession(idleDuration: 0.05)
        weak var usedSession: ObjCResolutionSession?
        idleResolutionSession.withSession { session in
            usedSession = session
        }

        let deadline = Date().addingTimeInterval(10)
        while usedSession != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(usedSession == nil, "the session outlived its idle duration by ten seconds")
        #expect(idleResolutionSession.currentSession == nil)
    }

    @Test("a print during the idle time puts the release off")
    func printDuringIdleTimePutsTheReleaseOff() {
        let releaseScheduler = RecordingReleaseScheduler()
        let idleResolutionSession = RuntimeObjCIdleResolutionSession(releaseScheduler: releaseScheduler.scheduler)

        weak var firstSession: ObjCResolutionSession?
        idleResolutionSession.withSession { session in
            firstSession = session
        }
        #expect(releaseScheduler.pendingReleaseCount == 1)

        let secondSessionIdentifier = idleResolutionSession.withSession { ObjectIdentifier($0) }
        #expect(firstSession.map { ObjectIdentifier($0) } == secondSessionIdentifier, "the print during the idle time should take the idle session")
        #expect(releaseScheduler.pendingReleaseCount == 2)

        // The release the first print scheduled was overtaken by the second.
        releaseScheduler.runOldestRelease()
        #expect(firstSession != nil, "the session went while a later print's idle time was not over")

        releaseScheduler.runOldestRelease()
        #expect(firstSession == nil, "the session outlived the idle time of the last print")
        #expect(idleResolutionSession.madeSessionCount == 1)
    }

    @Test("overlapping prints share one session, released only after the last ends")
    func overlappingPrintsKeepTheSessionUntilTheLastEnds() async throws {
        let releaseScheduler = RecordingReleaseScheduler()
        let idleResolutionSession = RuntimeObjCIdleResolutionSession(releaseScheduler: releaseScheduler.scheduler)
        let longPrintEntered = DispatchSemaphore(value: 0)
        let longPrintMayEnd = DispatchSemaphore(value: 0)
        let longPrintEnded = DispatchSemaphore(value: 0)
        // Lets the long print end however the test ends.
        defer { longPrintMayEnd.signal() }

        let longPrintSession = SessionBox()
        DispatchQueue.global().async {
            idleResolutionSession.withSession { session in
                longPrintSession.session = session
                longPrintEntered.signal()
                longPrintMayEnd.wait()
            }
            longPrintEnded.signal()
        }
        await Self.wait(for: longPrintEntered)

        // Many short prints come and go while the long one holds the session.
        let shortPrintSessionIdentifiers = IdentifierCollector()
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            shortPrintSessionIdentifiers.insert(idleResolutionSession.withSession { ObjectIdentifier($0) })
        }
        let longPrintSessionIdentifier = try #require(longPrintSession.session.map { ObjectIdentifier($0) })
        #expect(shortPrintSessionIdentifiers.identifiers == [longPrintSessionIdentifier])
        #expect(releaseScheduler.pendingReleaseCount == 0, "a release was scheduled while a print still held the session")

        longPrintMayEnd.signal()
        await Self.wait(for: longPrintEnded)
        #expect(releaseScheduler.pendingReleaseCount == 1)
        #expect(idleResolutionSession.currentSession != nil)

        weak let sharedSession = longPrintSession.session
        longPrintSession.session = nil
        releaseScheduler.runAllReleases()
        #expect(sharedSession == nil, "the session outlived the last print's idle time")
        #expect(idleResolutionSession.madeSessionCount == 1)
    }

    @Test("a corpus build prints with its own session and leaves the idle one alone")
    func corpusBuildLeavesTheIdleSessionAlone() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "ObjCIdleResolutionSessionTests")
        try await engine.connect()
        try await engine.loadImage(at: Self.coreDataPath)
        let section = try #require(await engine.objcSectionFactory.existingSection(for: Self.coreDataPath) as? RuntimeObjCSection<RuntimeLoadedImageReading>)
        let idleResolutionSession = section.idleResolutionSession

        let summary = try await engine.buildInterfaceCorpus(for: Self.coreDataPath, transformer: .default)
        #expect(summary.objectCount > 0)
        #expect(idleResolutionSession.madeSessionCount == 0, "the corpus build printed through the idle session")

        // A corpus print given no session parses afresh rather than take the
        // idle one.
        let objects = try await section.allObjects()
        let someClass = try #require(objects.first { $0.kind == .objc(.type(.class)) })
        _ = try await section.corpusPrint(for: someClass, transformer: .default, resolutionSession: nil)
        _ = try await section.corpusPrint(for: someClass, transformer: .default, resolutionSession: ObjCResolutionSession())
        #expect(idleResolutionSession.madeSessionCount == 0, "a corpus print took the idle session")

        // The probe works: the engine's single print goes through it.
        _ = try await engine.interface(for: someClass, options: Self.generationOptions)
        #expect(idleResolutionSession.madeSessionCount == 1)
    }

    private final class SessionBox: @unchecked Sendable {
        var session: ObjCResolutionSession?
    }

    private final class IdentifierCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var collectedIdentifiers: Set<ObjectIdentifier> = []

        func insert(_ identifier: ObjectIdentifier) {
            lock.withLock { _ = collectedIdentifiers.insert(identifier) }
        }

        var identifiers: Set<ObjectIdentifier> {
            lock.withLock { collectedIdentifiers }
        }
    }

    /// Waits for `semaphore` off the test's own thread.
    private static func wait(for semaphore: DispatchSemaphore) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                semaphore.wait()
                continuation.resume()
            }
        }
    }
}
#endif
