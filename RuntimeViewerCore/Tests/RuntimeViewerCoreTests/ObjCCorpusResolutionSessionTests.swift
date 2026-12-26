#if os(macOS)
import Darwin
import Foundation
import Testing
@testable import RuntimeViewerCore

/// The Objective-C side of a corpus build once the index keeps records and no
/// members (proposal `index-memory-slimming`): each print parses its object,
/// the build shares one `ObjCResolutionSession` among its prints, and the
/// session goes with the build. The class hierarchy is read off the
/// relationship table instead of a parsed chain.
///
/// CoreData is the fixture: classes descending from Foundation's, protocols
/// adopting other protocols, and categories, in an image small enough to
/// print whole twice.
@Suite("Objective-C corpus prints and their resolution session", .serialized)
struct ObjCCorpusResolutionSessionTests {
    private struct MissingFixture: Error {
        let description: String
    }

    private static let coreDataPath = "/System/Library/Frameworks/CoreData.framework/Versions/A/CoreData"

    /// CoreData's section, read out of this process, and its Objective-C
    /// objects.
    private static let sharedSection = Task<(section: RuntimeObjCSection<RuntimeLoadedImageReading>, objects: [RuntimeObject]), any Error> {
        guard dlopen(coreDataPath, RTLD_LAZY) != nil else {
            throw MissingFixture(description: "CoreData could not be loaded into the test process")
        }
        let factory = RuntimeObjCSectionFactory()
        let section = try await factory.section(for: coreDataPath).section
        let objects = try await section.allObjects()
        return (section, objects)
    }

    /// Hands out the engine's printing and keeps a weak reference to the
    /// resolution session of the last one it handed out.
    private final class SessionWatchingBuilder: RuntimeInterfaceCorpusBuilding, @unchecked Sendable {
        private let engine: RuntimeEngine
        private let lock = NSLock()
        private weak var lastSession: ObjCResolutionSession?
        private var handedOutPrintingCount = 0

        init(engine: RuntimeEngine) {
            self.engine = engine
        }

        var watchedSession: ObjCResolutionSession? {
            lock.withLock { lastSession }
        }

        var printingCount: Int {
            lock.withLock { handedOutPrintingCount }
        }

        func corpusPrinting(forImageAt imagePath: String) async throws -> any RuntimeInterfaceCorpusPrinting {
            let printing = try await engine.corpusPrinting(forImageAt: imagePath)
            let session = (printing as? RuntimeEngine.InterfaceCorpusPrinting)?.objcResolutionSession
            lock.withLock {
                lastSession = session
                if session != nil {
                    handedOutPrintingCount += 1
                }
            }
            return printing
        }
    }

    @Test("a corpus build's resolution session is released when the build ends")
    func sessionGoesWithTheBuild() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "ObjCCorpusResolutionSessionTests")
        try await engine.connect()
        try await engine.loadImage(at: Self.coreDataPath)
        let builder = SessionWatchingBuilder(engine: engine)
        let store = RuntimeInterfaceCorpusStore(builder: builder, printingWidth: 4)

        let summary = try await store.build(imagePath: Self.coreDataPath, transformer: .default)

        #expect(summary.objectCount > 0)
        #expect(builder.printingCount == 1, "the build should have printed through one session")
        #expect(builder.watchedSession == nil, "the build's resolution session outlived the build")
    }

    @Test("a print shares the session and reads as one without it")
    func printsMatchWithAndWithoutSession() async throws {
        let (section, objects) = try await Self.sharedSection.value
        let objcObjects = objects.filter { object in
            switch object.kind {
            case .objc, .c:
                return true
            default:
                return false
            }
        }
        try #require(objcObjects.contains { $0.kind == .objc(.type(.class)) })
        try #require(objcObjects.contains { $0.kind == .objc(.type(.protocol)) })
        try #require(objcObjects.contains { $0.kind == .objc(.category(.class)) })

        let resolutionSession = ObjCResolutionSession()
        for object in objcObjects {
            let withoutSession = try #require(try await section.corpusPrint(for: object, transformer: .default))
            let withSession = try #require(try await section.corpusPrint(for: object, transformer: .default, resolutionSession: resolutionSession))
            #expect(withSession.interface.text == withoutSession.interface.text, "\(object.name)")
            #expect(withSession.visibilityRegions == withoutSession.visibilityRegions, "\(object.name)")
            #expect(withSession.members == withoutSession.members, "\(object.name)")
            #expect(withSession.members == section.memberDeclarations(for: object), "\(object.name)")
        }
    }

    /// Of the classes written in Objective-C: one written in Swift lists its
    /// Swift superclasses by their Swift names, where the parsed chain has
    /// runtime names (`RelationshipBaselineTests`).
    @Test("the class hierarchy is the parsed superclass chain's names")
    func classHierarchyMatchesTheParsedChain() async throws {
        let (section, objects) = try await Self.sharedSection.value
        let engine = RuntimeEngine(source: .local, engineID: "ObjCCorpusResolutionSessionTests.hierarchy")
        try await engine.connect()
        try await engine.loadImage(at: Self.coreDataPath)
        let classes = objects.filter { $0.kind == .objc(.type(.class)) && !$0.properties.contains(.isSwiftClass) }
        try #require(!classes.isEmpty)
        for object in classes {
            let hierarchy = try await engine.hierarchy(for: object)
            let parsedChain = try #require(section.objcIndexer.classInfoChain(forName: object.name), "\(object.name)")
            #expect(hierarchy == parsedChain.map(\.name), "\(object.name)")
        }
    }
}
#endif
