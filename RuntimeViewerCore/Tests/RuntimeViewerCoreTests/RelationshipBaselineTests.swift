import Darwin
import Foundation
import MachOKit
import MachOKitExtensions
import Testing
@testable import RuntimeViewerCore

/// What the relationship queries answer about real frameworks. The answers come
/// from MachOObjCSection's and MachOSwiftSection's relationship tables
/// (MachOSwiftSection's proposal `type-relationship-queries`), so a change there
/// shows here line by line.
///
/// Both ways of reading an image are recorded, over the same five images: the
/// ones loaded in this process, and this Mac's dyld shared cache read as a
/// file. Everything goes through `RuntimeEngine`'s public queries.
///
/// ## The snapshot format
///
/// `Snapshots/relationship-baseline-<reader>-<group>.txt`. Lines beginning with
/// `# ` are the header; `# macOS build:` names the system the images came from.
/// A section begins with `## <question> | <anchor>`, followed by what the engine
/// answered, one line per node, in the order the engine returned it:
///
///     <indentation><kind> <name> <image>
///
/// - `indentation`: two spaces per level. A tree's root — the type the query
///   settled on, which may be another copy or the other face of the anchor — is
///   not indented.
/// - `kind`: `objcClass`, `objcProtocol`, `swiftClass`, `swiftStruct`,
///   `swiftEnum`, `swiftProtocol`; for a node no indexed image declares, what is
///   known of it: `class`, `protocol` or `unknown`.
/// - `name`: `RuntimeObject.name` — the runtime name of an Objective-C type, the
///   mangled name of a Swift one — or the node's own name for a type no indexed
///   image declares, which may contain spaces.
/// - `image`: the last component of the declaring image's path, or `-`.
///
/// The `hierarchy` question is answered in bare names, so its lines hold a name
/// and nothing else. A section with no lines is an empty answer.
///
/// The names are the system's, so a snapshot is compared only on the macOS build
/// it was recorded on; elsewhere the test is cancelled, with a warning that says
/// why. To record again, delete the file and run the suite: the missing file is written
/// and the test fails once.
@Suite("Relationship baseline", .serialized)
struct RelationshipBaselineTests {
    // MARK: - Snapshots

    @Test("the relationship queries answer what the baseline recorded", arguments: Reader.allCases, AnchorGroup.allCases)
    func matchesBaseline(reader: Reader, group: AnchorGroup) async throws {
        let snapshot = RelationshipBaselineSnapshot(fileName: "relationship-baseline-\(reader.rawValue)-\(group.rawValue).txt")
        let macOSBuild = try Self.currentMacOSBuild()
        // Before anything is indexed, which is what takes the time.
        if let recordedBuild = snapshot.recordedMacOSBuild, recordedBuild != macOSBuild {
            let reason: Comment = "Not compared: \(snapshot.fileName) was recorded on macOS build \(recordedBuild), and this Mac runs \(macOSBuild), whose frameworks declare other types."
            // The console says nothing about a cancelled case, and a baseline
            // that compared nothing must not look like one that matched.
            Issue.record(reason, severity: .warning)
            try Test.cancel(reason)
        }

        let engine = try await reader.sharedEngine()
        var report = Self.header(reader: reader, group: group, macOSBuild: macOSBuild)
        for anchor in group.anchors {
            report += try await Self.sections(for: anchor, in: engine)
        }
        for scopedQuery in group.scopedQueries {
            report += try await Self.section(for: scopedQuery, in: engine)
        }
        try snapshot.compare(with: report)
    }

    // MARK: - Relatives

    /// A category's adoption is recorded in the category's image, and the class
    /// in its own. AppKit's categories make Foundation's `NSString` and
    /// `NSAttributedString` adopt `NSPasteboardWriting`.
    @Test("a class another image's category makes adopt a protocol is one of its conformers", arguments: Reader.allCases)
    func conformersIncludeClassesAdoptingThroughAnotherImagesCategory(reader: Reader) async throws {
        let engine = try await reader.sharedEngine()
        let pasteboardWriting = try await Anchor(.objcProtocol, "NSPasteboardWriting", in: .appKit).object(in: engine)
        let conformingTypes = try await engine.relationships(for: pasteboardWriting).conformingTypes
        let conformerTree = try #require(try await Self.tree(.conformers, of: pasteboardWriting, in: engine))

        // One of AppKit's own, for comparison.
        #expect(conformingTypes.contains { $0.name == "NSImage" })
        for className in ["NSString", "NSAttributedString"] {
            let adoptingClass = try await Anchor(.objcClass, className, in: .foundation).object(in: engine)
            #expect(try await Self.appKitCategories(of: className, adopting: "NSPasteboardWriting", in: engine).isEmpty == false)

            // Once each, under the image declaring the class.
            #expect(conformingTypes.filter { $0.name == className } == [adoptingClass])
            #expect(conformerTree.nodes.filter { $0.name == className }.map(\.object) == [adoptingClass])
        }
    }

    /// With Foundation not indexed, AppKit's categories still name `NSString`
    /// as adopting `NSPasteboardWriting`, and the relationship graph answers
    /// with the name alone. A list shows objects, and there is none to build.
    @Test("a conformer whose image is not indexed is left out of the list", arguments: Reader.allCases)
    func conformersOfAnImageNotIndexedAreLeftOut(reader: Reader) async throws {
        let engine = try await reader.makeEngine(indexing: [.appKit], engineID: "RelationshipBaselineTests.\(reader.rawValue).appKit")
        let pasteboardWriting = try await Anchor(.objcProtocol, "NSPasteboardWriting", in: .appKit).object(in: engine)
        #expect(try await Self.appKitCategories(of: "NSString", adopting: "NSPasteboardWriting", in: engine).isEmpty == false)

        let conformingTypes = try await engine.relationships(for: pasteboardWriting).conformingTypes
        let conformerTree = try #require(try await Self.tree(.conformers, of: pasteboardWriting, in: engine))

        #expect(conformingTypes.contains { $0.name == "NSImage" })
        #expect(!conformingTypes.contains { $0.name == "NSString" })
        // No row without a name, and none from an image that is not there.
        #expect(conformingTypes.allSatisfy { !$0.displayName.isEmpty && $0.imagePath == Image.appKit.path })
        #expect(conformerTree.nodes.allSatisfy { $0.isResolved })
        #expect(conformerTree.nodes.compactMap(\.object) == conformingTypes)
    }

    /// A generic Swift class has no class object, so only its Swift metadata
    /// says what it derives from. `SwiftUI.NSHostingView<Content>` derives from
    /// `NSView`.
    @Test("a generic Swift class is one of its Objective-C superclass's subclasses", arguments: Reader.allCases)
    func subclassesIncludeGenericSwiftClasses(reader: Reader) async throws {
        let engine = try await reader.sharedEngine()
        let view = try await Anchor(.objcClass, "NSView", in: .appKit).object(in: engine)
        let hostingView = try await Anchor(.swiftClass, "SwiftUI.NSHostingView", in: .swiftUI).object(in: engine)
        #expect(try await engine.superclassChain(for: hostingView).first?.object == view)

        let subclasses = try await engine.relationships(for: view).subclasses
        let descendantTree = try #require(try await Self.tree(.descendants, of: view, in: engine))

        #expect(subclasses.filter { $0 == hostingView }.count == 1)
        #expect(descendantTree.nodes.filter { $0.object == hostingView }.count == 1)
        // A class both kinds of metadata record is listed once.
        #expect(subclasses.filter { $0.displayName == "AppKit.NSScrollPocket" }.count == 1)
    }

    /// `AppKit._NSBlockBasedAssertion` is a Swift class registered with the
    /// Objective-C runtime, and `_NSWindowDeferredStyleMaskAssertion` derives
    /// from it in Objective-C, which Objective-C metadata alone records.
    @Test("a class has the same subclasses from its Swift face and its Objective-C one", arguments: Reader.allCases)
    func bothFacesOfAClassHaveTheSameSubclasses(reader: Reader) async throws {
        let engine = try await reader.sharedEngine()
        let blockBasedAssertion = try await Anchor(.swiftClass, "AppKit._NSBlockBasedAssertion", in: .appKit).object(in: engine)
        let registeredClass = try #require(try await engine.counterpart(for: blockBasedAssertion))
        let subclass = try await Anchor(.objcClass, "_NSWindowDeferredStyleMaskAssertion", in: .appKit).object(in: engine)

        #expect(try await engine.relationships(for: blockBasedAssertion).subclasses == [subclass])
        #expect(try await engine.relationships(for: registeredClass).subclasses == [subclass])
        let descendantTree = try #require(try await Self.tree(.descendants, of: blockBasedAssertion, in: engine))
        #expect(descendantTree.nodes.map(\.object) == [subclass])
    }

    /// Who adopts an `@objc` protocol and what it refines is recorded in
    /// Objective-C metadata alone, under its runtime name.
    @Test("an @objc protocol answers the same from its Swift face and its Objective-C one", arguments: Reader.allCases)
    func bothFacesOfAnObjCProtocolAnswerAlike(reader: Reader) async throws {
        let engine = try await reader.sharedEngine()
        struct Answers: Equatable {
            let conformingTypes: [String]
            let refinedProtocols: [String]
        }
        func answers(for protocolObject: RuntimeObject) async throws -> Answers {
            Answers(
                conformingTypes: try await engine.relationships(for: protocolObject).conformingTypes.map(\.displayName),
                refinedProtocols: Self.lines(for: try await engine.refinedProtocolTree(for: protocolObject))
            )
        }

        // Adopted by a Swift class.
        let refreshControlHosting = try await Anchor(.swiftProtocol, "AppKit.NSRefreshControlHosting", in: .appKit).object(in: engine)
        let refreshControlHostingRecord = try #require(try await engine.counterpart(for: refreshControlHosting))
        let refreshControlHostingAnswers = try await answers(for: refreshControlHosting)
        #expect(refreshControlHostingAnswers == Answers(conformingTypes: ["AppKit._NSRefreshControlScrollViewHost"], refinedProtocols: []))
        #expect(try await answers(for: refreshControlHostingRecord) == refreshControlHostingAnswers)

        // Adopted by a category on NSObject, and refines a protocol.
        let accessibilityElement = try await Anchor(.swiftProtocol, "SwiftUI.PlatformAccessibilityElementProtocol", in: .swiftUICore).object(in: engine)
        let accessibilityElementRecord = try #require(try await engine.counterpart(for: accessibilityElement))
        let accessibilityElementAnswers = try await answers(for: accessibilityElement)
        #expect(accessibilityElementAnswers == Answers(conformingTypes: ["NSObject"], refinedProtocols: ["objcProtocol NSObject SwiftUICore"]))
        #expect(try await answers(for: accessibilityElementRecord) == accessibilityElementAnswers)
    }

    /// Two source files of SwiftUI each declare a private `RootRendererHost`,
    /// and the discriminator in the mangled name is all that tells them apart.
    /// `NSHostingView` conforms to both.
    @Test("two private protocols of one qualified name are told apart", arguments: Reader.allCases)
    func privateProtocolsOfOneNameAreToldApart(reader: Reader) async throws {
        let engine = try await reader.sharedEngine()
        let hostingView = try await Anchor(.swiftClass, "SwiftUI.NSHostingView", in: .swiftUI).object(in: engine)
        let rootRendererHosts = try await engine.objects(in: Image.swiftUI.path).filter {
            $0.kind == .swift(.type(.protocol)) && $0.displayName == "SwiftUI.RootRendererHost"
        }
        try #require(Set(rootRendererHosts.map(\.name)).count == 2, "SwiftUI no longer has two protocols of this name")

        let ancestorTree = try #require(try await Self.tree(.ancestors, of: hostingView, in: engine))
        let conformedProtocolNames = ancestorTree.nodes.compactMap(\.object).filter { $0.displayName == "SwiftUI.RootRendererHost" }.map(\.name)
        #expect(conformedProtocolNames.sorted() == rootRendererHosts.map(\.name).sorted())
        for rootRendererHost in rootRendererHosts {
            #expect(try await engine.relationships(for: rootRendererHost).conformingTypes == [hostingView], "\(rootRendererHost.name)")
        }
    }

    // MARK: - Superclasses

    /// `hierarchy(for:)` is the superclass chain in names, after the class's
    /// own.
    @Test("hierarchy(for:) begins with the class itself and goes on as superclassChain(for:)", arguments: Reader.allCases)
    func hierarchyFollowsTheSuperclassChain(reader: Reader) async throws {
        let engine = try await reader.sharedEngine()
        let expectedHierarchies: [(anchor: Anchor, hierarchy: [String])] = [
            (Anchor(.objcClass, "NSFormatter", in: .foundation), ["NSFormatter", "NSObject"]),
            // Past the first Objective-C superclass, up to the root.
            (Anchor(.swiftClass, "AppKit.NSScrollPocket", in: .appKit), ["NSScrollPocket", "NSView", "NSResponder", "NSObject"]),
            // Generic: no metadata exists without arguments.
            (Anchor(.swiftClass, "SwiftUI.NSHostingView", in: .swiftUI), ["NSHostingView", "NSView", "NSResponder", "NSObject"]),
            // A class of Swift alone ends at its last Swift superclass: the
            // runtime's root class, `Swift._SwiftObject`, is not one of them.
            (Anchor(.swiftClass, "AppKit.UpdateMenuAction", in: .appKit), ["UpdateMenuAction", "AppKit.IncrementalUpdateAction"]),
            // The same from both faces of a class: only its own name differs.
            (Anchor(.swiftClass, "Foundation.ICUNumberFormatter", in: .foundation), ["ICUNumberFormatter", "Foundation.ICUNumberFormatterBase"]),
            (Anchor(.objcClass, "_TtC10Foundation18ICUNumberFormatter", in: .foundation), ["_TtC10Foundation18ICUNumberFormatter", "Foundation.ICUNumberFormatterBase"]),
            // A Core Foundation type, whose descriptor drops the `Ref`.
            (Anchor(.swiftClass, "__C.CFErrorRef", in: .foundation), ["CFError"]),
        ]
        for (anchor, expectedHierarchy) in expectedHierarchies {
            let object = try await anchor.object(in: engine)
            #expect(try await engine.hierarchy(for: object) == expectedHierarchy, "\(anchor)")
        }

        var differingClasses: [String] = []
        for image in Image.allCases {
            for object in try await Self.everyObject(of: engine.objects(in: image.path)) where AnchorKind(object.kind)?.isClass == true {
                let hierarchy = try await engine.hierarchy(for: object)
                let superclassNames = try await engine.superclassChain(for: object).map(\.name)
                if hierarchy.isEmpty || Array(hierarchy.dropFirst()) != superclassNames {
                    differingClasses.append(object.name)
                }
            }
        }
        #expect(differingClasses.isEmpty, "\(differingClasses.count) classes, such as \(differingClasses.prefix(5))")
    }

    /// `SwiftUI.HoverResponder` derives from SwiftUICore's
    /// `DefaultLayoutViewResponder`, which has three superclasses of its own.
    /// With SwiftUICore not indexed, nothing says so: a class object would lead
    /// past the image, and `HoverResponder` has none.
    @Test("the hierarchy of a class without a class object ends at the first superclass no indexed image declares", arguments: Reader.allCases)
    func hierarchyEndsAtASuperclassOfAnImageNotIndexed(reader: Reader) async throws {
        let engine = try await reader.makeEngine(indexing: [.appKit, .swiftUI], engineID: "RelationshipBaselineTests.\(reader.rawValue).appKitAndSwiftUI")
        let hoverResponder = try await Anchor(.swiftClass, "SwiftUI.HoverResponder", in: .swiftUI).object(in: engine)
        #expect(!hoverResponder.properties.contains(.isObjCClass))

        let superclassChain = try await engine.superclassChain(for: hoverResponder)

        #expect(superclassChain.map(\.name) == ["SwiftUI.DefaultLayoutViewResponder"])
        #expect(superclassChain.last?.isResolved == false)
        #expect(try await engine.hierarchy(for: hoverResponder) == ["HoverResponder"] + superclassChain.map(\.name))
    }

    private static func everyObject(of objects: [RuntimeObject]) -> [RuntimeObject] {
        objects.flatMap { [$0] + everyObject(of: $0.children) }
    }

    // MARK: - Readers

    /// A Swift class's class object leads to its type descriptor whichever way
    /// the image is read, so a file pairs the class with the Objective-C class
    /// it is registered as, `@objc(NSScrollPocket)` here, as a loaded image
    /// does.
    @Test("a Swift class is paired with the Objective-C class it is registered as", arguments: Reader.allCases)
    func swiftClassIsPairedWithItsObjCClass(reader: Reader) async throws {
        let engine = try await reader.sharedEngine()
        let scrollPocket = try await Anchor(.swiftClass, "AppKit.NSScrollPocket", in: .appKit).object(in: engine)
        let registeredClass = try await Anchor(.objcClass, "NSScrollPocket", in: .appKit).object(in: engine)
        let rootClass = try await Anchor(.objcClass, "NSObject", in: .libobjc).object(in: engine)
        let refreshControlHosting = try await Anchor(.swiftProtocol, "AppKit.NSRefreshControlHosting", in: .appKit).object(in: engine)

        let swiftSubclassCount = try await engine.relationships(for: rootClass).subclasses.count { $0.kind == .swift(.type(.class)) }
        // Adopted by the Swift class AppKit._NSRefreshControlScrollViewHost.
        let conformerTree = try #require(try await Self.tree(.conformers, of: refreshControlHosting, in: engine))

        #expect(swiftSubclassCount > 0)
        #expect(conformerTree.nodes.map(\.name) == ["AppKit._NSRefreshControlScrollViewHost"])
        #expect(try await engine.counterpart(for: scrollPocket) == registeredClass)
        #expect(try await engine.counterpart(for: registeredClass) == scrollPocket)
    }

    /// What a class derives from and who conforms to a protocol does not depend
    /// on how the image is read. Compares the recorded files, which
    /// `matchesBaseline(reader:group:)` compares with the answers.
    @Test("both readers were recorded with the same answers", arguments: AnchorGroup.allCases)
    func readersAnswerAlike(group: AnchorGroup) throws {
        func recordedSections(of reader: Reader) throws -> [String] {
            try RelationshipBaselineSnapshot(fileName: "relationship-baseline-\(reader.rawValue)-\(group.rawValue).txt").recordedSections()
        }

        let processSections = try recordedSections(of: .process)
        let fileSections = try recordedSections(of: .file)
        #expect(!processSections.isEmpty)
        #expect(processSections.count == fileSections.count)
        for (processSection, fileSection) in zip(processSections, fileSections) where processSection != fileSection {
            Issue.record("In process:\n\(processSection)\nFrom a file:\n\(fileSection)")
        }
    }

    /// AppKit's categories on `className` whose declaration lists `protocolName`.
    private static func appKitCategories(of className: String, adopting protocolName: String, in engine: RuntimeEngine) async throws -> [String] {
        var categoryNames: [String] = []
        for object in try await engine.objects(in: Image.appKit.path) where object.kind == .objc(.category(.class)) && object.name.hasPrefix(className + "(") {
            guard let interface = try await engine.interface(for: object, options: .init())?.interfaceString.string,
                  let declaration = interface.split(separator: "\n").first(where: { $0.hasPrefix("@interface") }),
                  declaration.contains(protocolName)
            else { continue }
            categoryNames.append(object.name)
        }
        return categoryNames
    }

    // MARK: - Report

    private static func header(reader: Reader, group: AnchorGroup, macOSBuild: String) -> String {
        """
        # Relationship baseline: \(group.rawValue) anchors, \(reader.summary).
        # The format is described in RelationshipBaselineTests.swift.
        # Images: \(Image.allCases.map(\.name).joined(separator: ", "))
        \(RelationshipBaselineSnapshot.macOSBuildPrefix)\(macOSBuild)


        """
    }

    /// Every question that applies to `anchor`.
    private static func sections(for anchor: Anchor, in engine: RuntimeEngine) async throws -> String {
        let object = try await anchor.object(in: engine)
        var sections = ""
        func append(_ question: String, _ lines: [String]) {
            sections += "## \(question) | \(anchor.description)\n" + lines.map { $0 + "\n" }.joined() + "\n"
        }

        if anchor.recordsTrees {
            append("ancestors", lines(for: try await tree(.ancestors, of: object, in: engine)))
        }
        if anchor.kind.isClass || anchor.kind.isProtocol {
            let relationships = try await engine.relationships(for: object)
            if anchor.recordsTrees {
                append("descendants", lines(for: try await tree(.descendants, of: object, in: engine)))
            }
            if anchor.kind.isClass {
                append("direct subclasses", relationships.subclasses.map { line(for: $0) })
                append("superclass chain", lines(for: try await engine.superclassChain(for: object)))
                append("hierarchy", try await engine.hierarchy(for: object))
            } else {
                append("conforming types", relationships.conformingTypes.map { line(for: $0) })
                append("conformers", lines(for: try await tree(.conformers, of: object, in: engine)))
                append("refined protocols", lines(for: try await engine.refinedProtocolTree(for: object)))
            }
            append("counterpart", try await engine.counterpart(for: object).map { [line(for: $0)] } ?? [])
        }
        return sections
    }

    private static func section(for scopedQuery: ScopedQuery, in engine: RuntimeEngine) async throws -> String {
        let object = try await scopedQuery.anchor.object(in: engine)
        let imagePaths = Set(scopedQuery.images.map(\.path))
        let scopedTree = try await tree(scopedQuery.relationship, of: object, limitedTo: imagePaths, in: engine)
        let imageNames = scopedQuery.images.map(\.name).joined(separator: ", ")
        return "## \(scopedQuery.relationship.rawValue) in \(imageNames) | \(scopedQuery.anchor.description)\n"
            + lines(for: scopedTree).map { $0 + "\n" }.joined() + "\n"
    }

    /// The tree the Find navigator's query builds for `object`, found by its
    /// full name; `nil` when the query's images leave nothing of it. One
    /// candidate is enough: the types named exactly like the query come first.
    private static func tree(
        _ relationship: RuntimeTypeRelationship,
        of object: RuntimeObject,
        limitedTo imagePaths: Set<String>? = nil,
        in engine: RuntimeEngine
    ) async throws -> RuntimeRelationshipTree? {
        let query = RuntimeTypeRelationshipsQuery(
            text: object.displayName,
            matchMode: .containing,
            relationship: relationship,
            isCaseSensitive: true,
            candidateLimit: 1,
            imagePaths: imagePaths
        )
        guard let tree = try await engine.typeRelationships(query).first else { return nil }
        if tree.root.name != object.name || tree.root.kind != object.kind {
            let counterpart = try await engine.counterpart(for: object)
            try #require(
                tree.root.name == counterpart?.name && tree.root.kind == counterpart?.kind,
                "The query for \(object.displayName) settled on \(tree.root.kind) \(tree.root.name)"
            )
        }
        return tree
    }

    private static func lines(for tree: RuntimeRelationshipTree?) -> [String] {
        guard let tree else { return [] }
        return [line(for: tree.root)] + lines(for: tree.nodes, depth: 1)
    }

    private static func lines(for nodes: [RuntimeRelationshipNode], depth: Int = 0) -> [String] {
        nodes.flatMap { node in
            let indentation = String(repeating: "  ", count: depth)
            let ownLine = node.object.map { line(for: $0) } ?? "\(node.typeKind?.rawValue ?? "unknown") \(node.name) -"
            return [indentation + ownLine] + lines(for: node.children, depth: depth + 1)
        }
    }

    private static func line(for object: RuntimeObject) -> String {
        "\(AnchorKind(object.kind)?.rawValue ?? "unknown") \(object.name) \(URL(fileURLWithPath: object.imagePath).lastPathComponent)"
    }

    private static func currentMacOSBuild() throws -> String {
        var byteCount = 0
        try #require(sysctlbyname("kern.osversion", nil, &byteCount, nil, 0) == 0)
        var bytes = [UInt8](repeating: 0, count: byteCount)
        try #require(sysctlbyname("kern.osversion", &bytes, &byteCount, nil, 0) == 0)
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}

// MARK: - Readers and Images

extension RelationshipBaselineTests {
    /// The two ways an engine reads an image.
    enum Reader: String, CaseIterable, Sendable {
        case process
        case file

        var summary: String {
            switch self {
            case .process: "images loaded in the test process"
            case .file: "this Mac's dyld shared cache read as a file"
            }
        }

        /// One engine per reader for the whole suite, with every image indexed.
        func sharedEngine() async throws -> RuntimeEngine {
            switch self {
            case .process: try await Self.processEngine.value
            case .file: try await Self.fileEngine.value
            }
        }

        private static let processEngine = Task<RuntimeEngine, any Error> {
            try await Reader.process.makeEngine(indexing: Image.allCases, engineID: "RelationshipBaselineTests.process")
        }

        private static let fileEngine = Task<RuntimeEngine, any Error> {
            try await Reader.file.makeEngine(indexing: Image.allCases, engineID: "RelationshipBaselineTests.file")
        }

        /// A new engine with `images` indexed one after another, in that order.
        func makeEngine(indexing images: [Image], engineID: String) async throws -> RuntimeEngine {
            let engine: RuntimeEngine
            switch self {
            case .process:
                engine = RuntimeEngine(source: .local, engineID: engineID)
            case .file:
                let cacheURL = try #require(FullDyldCache.cachedHost?.url)
                engine = try RuntimeEngine(reading: RuntimeFile(contentsOf: cacheURL), engineID: engineID)
            }
            try await engine.connect()
            for image in images {
                try await engine.loadImage(at: image.path)
            }
            return engine
        }
    }

    enum Image: String, CaseIterable, Sendable {
        case libobjc = "/usr/lib/libobjc.A.dylib"
        case foundation = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"
        case appKit = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
        case swiftUICore = "/System/Library/Frameworks/SwiftUICore.framework/Versions/A/SwiftUICore"
        case swiftUI = "/System/Library/Frameworks/SwiftUI.framework/Versions/A/SwiftUI"

        var path: String { rawValue }

        var name: String { URL(fileURLWithPath: path).lastPathComponent }
    }
}

// MARK: - Anchors

extension RelationshipBaselineTests {
    enum AnchorKind: String, Sendable {
        case objcClass
        case objcProtocol
        case swiftClass
        case swiftStruct
        case swiftEnum
        case swiftProtocol

        init?(_ kind: RuntimeObjectKind) {
            switch kind {
            case .objc(.type(.class)): self = .objcClass
            case .objc(.type(.protocol)): self = .objcProtocol
            case .swift(.type(.class)): self = .swiftClass
            case .swift(.type(.struct)): self = .swiftStruct
            case .swift(.type(.enum)): self = .swiftEnum
            case .swift(.type(.protocol)): self = .swiftProtocol
            default: return nil
            }
        }

        var isClass: Bool { self == .objcClass || self == .swiftClass }

        var isProtocol: Bool { self == .objcProtocol || self == .swiftProtocol }
    }

    /// A type to ask about: an Objective-C type by its runtime name, a Swift one
    /// by its qualified name without generic arguments.
    struct Anchor: Sendable, CustomStringConvertible {
        let kind: AnchorKind
        let name: String
        let image: Image
        /// `false` for a type whose descendants are most of the system.
        let recordsTrees: Bool

        init(_ kind: AnchorKind, _ name: String, in image: Image, recordsTrees: Bool = true) {
            self.kind = kind
            self.name = name
            self.image = image
            self.recordsTrees = recordsTrees
        }

        var description: String { "\(kind.rawValue) \(name) \(image.name)" }

        func object(in engine: RuntimeEngine) async throws -> RuntimeObject {
            let objects = try await engine.objects(in: image.path)
            return try #require(Self.firstObject(in: objects) { AnchorKind($0.kind) == kind && isNamed($0) }, "\(image.name) no longer declares \(name)")
        }

        private func isNamed(_ object: RuntimeObject) -> Bool {
            switch kind {
            case .objcClass, .objcProtocol: object.name == name
            case .swiftClass, .swiftStruct, .swiftEnum, .swiftProtocol: object.displayName == name || object.displayName.hasPrefix(name + "<")
            }
        }

        private static func firstObject(in objects: [RuntimeObject], where matches: (RuntimeObject) -> Bool) -> RuntimeObject? {
            for object in objects {
                if matches(object) { return object }
                if let child = firstObject(in: object.children, where: matches) { return child }
            }
            return nil
        }
    }

    /// A query limited to the types of some images.
    struct ScopedQuery: Sendable {
        let relationship: RuntimeTypeRelationship
        let anchor: Anchor
        let images: [Image]
    }

    /// The anchors of one snapshot file, each there for what it is.
    enum AnchorGroup: String, CaseIterable, Sendable {
        case objc
        case swift
        case imageScope = "image-scope"

        var anchors: [Anchor] {
            switch self {
            case .objc:
                [
                    // Subclasses in every image; too many descendants for a tree.
                    Anchor(.objcClass, "NSObject", in: .libobjc, recordsTrees: false),
                    // Subclasses of both languages, in AppKit and SwiftUI.
                    Anchor(.objcClass, "NSView", in: .appKit),
                    // A chain and a tree inside one image.
                    Anchor(.objcClass, "NSFormatter", in: .foundation),
                    // Adopted in classes and in categories, with a copy in every
                    // image, and refined by NSSecureCoding.
                    Anchor(.objcProtocol, "NSCoding", in: .foundation),
                    // Refines another protocol.
                    Anchor(.objcProtocol, "NSTableViewDelegate", in: .appKit),
                    // Adopted by other images' classes through categories.
                    Anchor(.objcProtocol, "NSPasteboardWriting", in: .appKit),
                    // Refined by the Swift protocol TextFieldSelectionDelegate.
                    Anchor(.objcProtocol, "NSTextFieldDelegate", in: .appKit),
                ]
            case .swift:
                [
                    // Registered with the Objective-C runtime, under a name
                    // spelled in `@objc(…)` and under a mangled one.
                    Anchor(.swiftClass, "AppKit.NSScrollPocket", in: .appKit),
                    Anchor(.swiftClass, "SwiftUI.AppKitWindow", in: .swiftUI),
                    // Its superclass, CALayer, is in an image not indexed.
                    Anchor(.swiftClass, "AppKit._MultiShadowLayer", in: .appKit),
                    // Swift only, with subclasses in a second image.
                    Anchor(.swiftClass, "SwiftUI.DefaultLayoutViewResponder", in: .swiftUICore),
                    // Generic superclasses, and a class deriving from one bound
                    // to arguments.
                    Anchor(.swiftClass, "AppKit.IncrementalUpdateAction", in: .appKit),
                    Anchor(.swiftClass, "AppKit.UpdateMenuAction", in: .appKit),
                    Anchor(.swiftClass, "SwiftUI.AnyLocation", in: .swiftUICore),
                    // Generic, below an Objective-C class.
                    Anchor(.swiftClass, "SwiftUI.NSHostingView", in: .swiftUI),
                    // `@objc` protocols declared in Swift: one a Swift class
                    // adopts, and one that refines NSObject, has a copy in a
                    // second image and is adopted by a category on NSObject.
                    Anchor(.swiftProtocol, "AppKit.NSRefreshControlHosting", in: .appKit),
                    Anchor(.swiftProtocol, "SwiftUI.PlatformAccessibilityElementProtocol", in: .swiftUICore),
                    // Swift protocols: conformers of one image and of several,
                    // refining and refined ones, one refining an Objective-C
                    // protocol.
                    Anchor(.swiftProtocol, "Foundation.FormatStyle", in: .foundation),
                    Anchor(.swiftProtocol, "SwiftUI.View", in: .swiftUICore),
                    Anchor(.swiftProtocol, "SwiftUI.Shape", in: .swiftUICore),
                    Anchor(.swiftProtocol, "SwiftUI.TextFieldSelectionDelegate", in: .swiftUI),
                    Anchor(.swiftStruct, "Foundation.Date", in: .foundation),
                    Anchor(.swiftStruct, "SwiftUI.Text", in: .swiftUICore),
                    Anchor(.swiftEnum, "SwiftUI.ColorScheme", in: .swiftUICore),
                ]
            case .imageScope:
                []
            }
        }

        var scopedQueries: [ScopedQuery] {
            switch self {
            case .objc, .swift:
                []
            case .imageScope:
                [
                    // Classes outside the image stay for what they lead to.
                    ScopedQuery(relationship: .descendants, anchor: Anchor(.objcClass, "NSView", in: .appKit), images: [.swiftUI]),
                    ScopedQuery(relationship: .ancestors, anchor: Anchor(.swiftClass, "AppKit.NSScrollPocket", in: .appKit), images: [.libobjc]),
                    ScopedQuery(relationship: .ancestors, anchor: Anchor(.swiftClass, "SwiftUI.NSHostingView", in: .swiftUI), images: [.appKit, .swiftUICore]),
                    // Protocol copies move onto the ones inside the images.
                    ScopedQuery(relationship: .ancestors, anchor: Anchor(.objcProtocol, "NSTableViewDelegate", in: .appKit), images: [.swiftUI]),
                    ScopedQuery(relationship: .descendants, anchor: Anchor(.objcProtocol, "NSCoding", in: .foundation), images: [.swiftUICore]),
                    ScopedQuery(relationship: .conformers, anchor: Anchor(.objcProtocol, "NSCoding", in: .foundation), images: [.appKit]),
                    ScopedQuery(relationship: .conformers, anchor: Anchor(.swiftProtocol, "SwiftUI.View", in: .swiftUICore), images: [.appKit]),
                    ScopedQuery(relationship: .descendants, anchor: Anchor(.swiftProtocol, "SwiftUI.View", in: .swiftUICore), images: [.swiftUI]),
                    // Nothing of the tree is left.
                    ScopedQuery(relationship: .descendants, anchor: Anchor(.objcClass, "NSFormatter", in: .foundation), images: [.libobjc]),
                ]
            }
        }
    }
}

// MARK: - Snapshot Files

/// One recorded file, next to this source file.
private struct RelationshipBaselineSnapshot {
    static let macOSBuildPrefix = "# macOS build: "

    let fileName: String

    private var url: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Snapshots", isDirectory: true)
            .appendingPathComponent(fileName)
    }

    /// `nil` when there is no recorded file.
    var recordedMacOSBuild: String? {
        guard let recorded = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return recorded.split(separator: "\n").first { $0.hasPrefix(Self.macOSBuildPrefix) }.map { String($0.dropFirst(Self.macOSBuildPrefix.count)) }
    }

    /// The recorded sections, each beginning with its title, without the
    /// header, which names the reader.
    func recordedSections() throws -> [String] {
        try Array(String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n## ").dropFirst())
    }

    /// Writes `report` when nothing is recorded yet, and fails; otherwise fails
    /// on any difference, order and repetition included.
    func compare(with report: String) throws {
        guard let recorded = try? String(contentsOf: url, encoding: .utf8) else {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try report.write(to: url, atomically: true, encoding: .utf8)
            Issue.record("No baseline existed; one was just written to \(url.path). Review it, commit it and run again: this failure is expected once.")
            return
        }
        guard recorded != report else { return }

        let recordedLines = recorded.components(separatedBy: "\n")
        let reportLines = report.components(separatedBy: "\n")
        let firstDifference = zip(recordedLines, reportLines).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(recordedLines.count, reportLines.count)
        func differingLine(of lines: [String]) -> String { lines.indices.contains(firstDifference) ? lines[firstDifference] : "(the end)" }
        let sectionTitle = recordedLines.prefix(firstDifference + 1).last { $0.hasPrefix("## ") } ?? "the header"
        let missingLines = Set(recordedLines).subtracting(reportLines).sorted()
        let unexpectedLines = Set(reportLines).subtracting(recordedLines).sorted()

        let reportURL = FileManager.default.temporaryDirectory.appendingPathComponent("actual-" + fileName)
        try report.write(to: reportURL, atomically: true, encoding: .utf8)
        Issue.record(
            """
            \(fileName) differs from line \(firstDifference + 1) on, in "\(sectionTitle)".
            Recorded there: \(differingLine(of: recordedLines))
            Answered there: \(differingLine(of: reportLines))
            All answers of this run: \(reportURL.path)
            Recorded only (\(missingLines.count)): \(missingLines.prefix(20).joined(separator: "; "))
            Answered only (\(unexpectedLines.count)): \(unexpectedLines.prefix(20).joined(separator: "; "))
            """
        )
    }
}
