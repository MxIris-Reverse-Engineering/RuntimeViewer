#if os(macOS)
import Darwin
import Foundation
import Semantic
import Testing
@testable import RuntimeViewerCore

/// The output snapshot of proposal `index-memory-slimming`: everything the
/// Objective-C and Swift indexes feed into, written out for a fixed set of
/// images so that each step of the proposal can be compared, byte for byte,
/// with a baseline recorded before it (`diff -r <baseline> <step>`).
///
/// For each image it writes, one file per kind of output, every object under a
/// `### <kind>|<name>` header so a difference can be traced to the object:
///
/// - `objects.txt` — the objects the image lists, nested ones indented under
///   their parent, with their properties.
/// - `struct-union-names.txt` — the C structs and unions among them.
/// - `objc-header-default.txt` / `.spans.txt` — each Objective-C object's
///   header as the content pane asks for it with the default Generation
///   Options, its text and its semantic spans.
/// - `objc-header-marked.txt` — each Objective-C object's header marked for
///   every combination of the Generation Options, as the section prints it for
///   the corpus: the text and its visibility regions.
/// - `swift-interface.txt` / `.spans.txt` — each Swift object's interface with
///   the default Generation Options.
/// - `corpus.txt` — the image's Find corpus as a corpus build leaves it in the
///   store: each entry's text, visibility regions and located members.
/// - `objc-member-addresses.txt` — each Objective-C object's member addresses,
///   as offsets from the image's base address.
/// - `class-hierarchy.txt` — each class's superclass names.
/// - `relationships.txt` — each class's subclasses and superclass chain, each
///   protocol's conforming types and refined protocol tree.
///
/// and `indexed-images.txt` at the top: the images indexed once everything
/// has been written.
///
/// Runs only with `RUNTIMEVIEWER_INDEX_OUTPUT_SNAPSHOT_DIRECTORY` naming the
/// directory to write to, which must be empty or not exist yet. The image's
/// top-level objects — and so the corpus entries — are written ordered by kind
/// and name, not in the order the image lists them: an Objective-C section
/// lists its classes, protocols and categories in the order of a dictionary,
/// which differs from process to process. The snapshot
/// runs in a process of its own (an exit test), so nothing another test
/// indexed or loaded reaches it.
@Suite(
    "Index output snapshot",
    .enabled(if: IndexOutputSnapshot.directoryURL != nil, "set RUNTIMEVIEWER_INDEX_OUTPUT_SNAPSHOT_DIRECTORY to run")
)
struct IndexOutputSnapshotTests {
    @Test("writes the output snapshot of the fixed image set")
    func writesSnapshot() async {
        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            try await IndexOutputSnapshot.write()
        }
        if let standardOutputContent = result?.standardOutputContent {
            print(String(decoding: standardOutputContent, as: UTF8.self), terminator: "")
        }
    }
}

enum IndexOutputSnapshot {
    static let directoryEnvironmentKey = "RUNTIMEVIEWER_INDEX_OUTPUT_SNAPSHOT_DIRECTORY"

    /// The images snapshotted, in the order they are loaded, spelled as dyld
    /// reports them: their objects carry these paths, and their base address
    /// is looked up by them.
    static let imagePaths = [
        "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
        "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
        "/System/Library/Frameworks/CoreData.framework/Versions/A/CoreData",
        "/System/Library/Frameworks/SwiftUI.framework/Versions/A/SwiftUI",
        "/usr/lib/swift/libswiftCore.dylib",
    ]

    static var directoryURL: URL? {
        guard let path = ProcessInfo.processInfo.environment[directoryEnvironmentKey], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    // MARK: - The snapshot

    static func write() async throws {
        let directoryURL = try #require(directoryURL)
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: directoryURL.path) {
            let contents = try fileManager.contentsOfDirectory(atPath: directoryURL.path)
            try #require(contents.isEmpty, "\(directoryURL.path) is to be empty; it holds \(contents.count) entries")
        } else {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }

        let clock = ContinuousClock()
        let startInstant = clock.now
        func report(_ message: String) {
            let elapsed = clock.now - startInstant
            print("[\(elapsed.components.seconds) s] \(message)")
        }

        let engine = RuntimeEngine(source: .local, engineID: "index-output-snapshot")
        try await engine.connect()
        // Nothing a corpus build leaves is evicted before it is written.
        try await engine.setInterfaceCorpusResidentByteLimit(.max)

        // Every image is indexed before any output is taken: relationships
        // are unions over the indexed images.
        var objectsByImagePath: [String: [RuntimeObject]] = [:]
        for imagePath in imagePaths {
            try await engine.loadImage(at: imagePath)
            objectsByImagePath[imagePath] = try await engine.objects(in: imagePath)
            report("indexed \(imagePath)")
        }

        for imagePath in imagePaths {
            let objects = inSnapshotOrder(objectsByImagePath[imagePath] ?? [], key: \.self)
            let flattenedObjects = objects.flatMap(\.corpusFamily)
            let imageDirectoryURL = directoryURL.appendingPathComponent((imagePath as NSString).lastPathComponent, isDirectory: true)
            try fileManager.createDirectory(at: imageDirectoryURL, withIntermediateDirectories: true)

            try writeObjects(objects, to: imageDirectoryURL)
            try writeStructAndUnionNames(flattenedObjects, to: imageDirectoryURL)
            try await writeRelationships(of: flattenedObjects, on: engine, to: imageDirectoryURL)
            try await writeClassHierarchies(of: flattenedObjects, on: engine, to: imageDirectoryURL)
            try await writeObjCMemberAddresses(of: flattenedObjects, imagePath: imagePath, on: engine, to: imageDirectoryURL)
            report("wrote the lists, relationships and addresses of \(imagePath)")
            try await writeObjCHeaders(of: flattenedObjects, on: engine, to: imageDirectoryURL)
            report("wrote the Objective-C headers of \(imagePath)")
            try await writeMarkedObjCHeaders(of: flattenedObjects, imagePath: imagePath, on: engine, to: imageDirectoryURL)
            report("wrote the marked Objective-C headers of \(imagePath)")
            try await writeSwiftInterfaces(of: flattenedObjects, on: engine, to: imageDirectoryURL)
            report("wrote the Swift interfaces of \(imagePath)")
            try await writeCorpus(ofImageAt: imagePath, on: engine, to: imageDirectoryURL)
            report("wrote the corpus of \(imagePath)")
        }

        let indexedImagePaths = try await engine.indexedImagePathList().sorted()
        let indexedImagesWriter = try SnapshotFileWriter(url: directoryURL.appendingPathComponent("indexed-images.txt"))
        for indexedImagePath in indexedImagePaths {
            indexedImagesWriter.appendLine(indexedImagePath)
        }
        try indexedImagesWriter.close()
        report("done")
        withExtendedLifetime(engine) {}
    }

    // MARK: - Objects

    /// `values` ordered by their object's kind and name, which do not change
    /// from process to process as the order the image lists them in does.
    private static func inSnapshotOrder<Value>(_ values: [Value], key objectKeyPath: KeyPath<Value, RuntimeObject>) -> [Value] {
        values
            .map { value in (sortKey: snapshotSortKey(of: value[keyPath: objectKeyPath]), value: value) }
            .sorted { left, right in left.sortKey < right.sortKey }
            .map(\.value)
    }

    private static func snapshotSortKey(of object: RuntimeObject) -> String {
        "\(object.kind)|\(object.name)|\(object.displayName)"
    }

    private static func writeObjects(_ objects: [RuntimeObject], to imageDirectoryURL: URL) throws {
        let writer = try SnapshotFileWriter(url: imageDirectoryURL.appendingPathComponent("objects.txt"))
        func append(_ object: RuntimeObject, depth: Int) {
            let privateDeclarations = object.privateDeclarations.map { "\($0)" }.joined(separator: ",")
            writer.appendLine(String(repeating: "  ", count: depth) + "\(object.kind)|\(object.name)|\(object.displayName)|properties \(object.properties.rawValue)|private [\(privateDeclarations)]")
            for child in object.children {
                append(child, depth: depth + 1)
            }
        }
        for object in objects {
            append(object, depth: 0)
        }
        try writer.close()
    }

    private static func writeStructAndUnionNames(_ objects: [RuntimeObject], to imageDirectoryURL: URL) throws {
        let writer = try SnapshotFileWriter(url: imageDirectoryURL.appendingPathComponent("struct-union-names.txt"))
        for object in objects {
            switch object.kind {
            case .c(.struct):
                writer.appendLine("struct \(object.name)")
            case .c(.union):
                writer.appendLine("union \(object.name)")
            default:
                continue
            }
        }
        try writer.close()
    }

    // MARK: - Relationships

    private static func writeRelationships(of objects: [RuntimeObject], on engine: RuntimeEngine, to imageDirectoryURL: URL) async throws {
        let writer = try SnapshotFileWriter(url: imageDirectoryURL.appendingPathComponent("relationships.txt"))
        for object in objects {
            let isClass = object.kind == .objc(.type(.class)) || object.kind == .swift(.type(.class))
            let isProtocol = object.kind == .objc(.type(.protocol)) || object.kind == .swift(.type(.protocol))
            guard isClass || isProtocol else { continue }
            writer.appendHeader(for: object)
            let relationships = try await engine.relationships(for: object)
            if isClass {
                writer.appendLine("subclasses (\(relationships.subclasses.count)):")
                for subclass in orderedAcrossImages(relationships.subclasses) {
                    writer.appendLine("  " + describe(subclass))
                }
                writer.appendLine("superclass chain:")
                for level in try await engine.superclassChain(for: object) {
                    appendNode(level, depth: 1, to: writer)
                }
            }
            if isProtocol {
                writer.appendLine("conforming types (\(relationships.conformingTypes.count)):")
                for conformingType in orderedAcrossImages(relationships.conformingTypes) {
                    writer.appendLine("  " + describe(conformingType))
                }
                writer.appendLine("refined protocols:")
                for node in try await engine.refinedProtocolTree(for: object) {
                    appendNode(node, depth: 1, to: writer)
                }
            }
        }
        try writer.close()
    }

    /// The engine unions the results of the indexed images in the order of a
    /// set, which differs from process to process; each image's results keep
    /// the order the image gave them in.
    private static func orderedAcrossImages(_ objects: [RuntimeObject]) -> [RuntimeObject] {
        objects.enumerated()
            .sorted { left, right in
                left.element.imagePath != right.element.imagePath
                    ? left.element.imagePath < right.element.imagePath
                    : left.offset < right.offset
            }
            .map(\.element)
    }

    private static func appendNode(_ node: RuntimeRelationshipNode, depth: Int, to writer: SnapshotFileWriter) {
        let object = node.object.map(describe) ?? "no object"
        writer.appendLine(String(repeating: "  ", count: depth) + "\(node.name)|\(node.typeKind?.rawValue ?? "no kind")|\(object)")
        for child in node.children {
            appendNode(child, depth: depth + 1, to: writer)
        }
    }

    private static func describe(_ object: RuntimeObject) -> String {
        "\(object.kind)|\(object.name)|\(object.displayName)|\(object.imagePath)|properties \(object.properties.rawValue)"
    }

    private static func writeClassHierarchies(of objects: [RuntimeObject], on engine: RuntimeEngine, to imageDirectoryURL: URL) async throws {
        let writer = try SnapshotFileWriter(url: imageDirectoryURL.appendingPathComponent("class-hierarchy.txt"))
        for object in objects where object.kind == .objc(.type(.class)) || object.kind == .swift(.type(.class)) {
            writer.appendHeader(for: object)
            for name in try await engine.hierarchy(for: object) {
                writer.appendLine("  " + name)
            }
        }
        try writer.close()
    }

    // MARK: - Member addresses

    private static func writeObjCMemberAddresses(of objects: [RuntimeObject], imagePath: String, on engine: RuntimeEngine, to imageDirectoryURL: URL) async throws {
        let baseAddress = try #require(unslidBaseAddress(ofImageAt: imagePath), "dyld has no image at \(imagePath)")
        let writer = try SnapshotFileWriter(url: imageDirectoryURL.appendingPathComponent("objc-member-addresses.txt"))
        for object in objects {
            switch object.kind {
            case .objc(.type(.class)), .objc(.type(.protocol)), .objc(.category(.class)):
                break
            default:
                continue
            }
            writer.appendHeader(for: object)
            for memberAddress in try await engine.memberAddresses(for: object, memberName: nil) {
                writer.appendLine("  \(memberAddress.kind)|\(memberAddress.name)|\(memberAddress.symbolName)|\(offsetDescription(ofAddress: memberAddress.address, baseAddress: baseAddress))")
            }
        }
        try writer.close()
    }

    /// The address the image's header has before the slide: what a member
    /// address, which the section reports unslid, counts from.
    private static func unslidBaseAddress(ofImageAt imagePath: String) -> UInt64? {
        for imageIndex in 0 ..< _dyld_image_count() {
            guard let name = _dyld_get_image_name(imageIndex), String(cString: name) == imagePath,
                  let header = _dyld_get_image_header(imageIndex)
            else { continue }
            let slide = _dyld_get_image_vmaddr_slide(imageIndex)
            return UInt64(bitPattern: Int64(Int(bitPattern: header) - slide))
        }
        return nil
    }

    /// `+0x…` from the base for an address the section formatted as hex; any
    /// other text — an invalid address — as it is.
    private static func offsetDescription(ofAddress address: String, baseAddress: UInt64) -> String {
        guard address.hasPrefix("0x"), let value = UInt64(address.dropFirst(2), radix: 16) else { return address }
        guard value >= baseAddress else { return "-0x" + String(baseAddress - value, radix: 16, uppercase: true) }
        return "+0x" + String(value - baseAddress, radix: 16, uppercase: true)
    }

    // MARK: - Interfaces

    private static func writeObjCHeaders(of objects: [RuntimeObject], on engine: RuntimeEngine, to imageDirectoryURL: URL) async throws {
        let textWriter = try SnapshotFileWriter(url: imageDirectoryURL.appendingPathComponent("objc-header-default.txt"))
        let spansWriter = try SnapshotFileWriter(url: imageDirectoryURL.appendingPathComponent("objc-header-default.spans.txt"))
        for object in objects where object.kind.isObjCOrC {
            try await appendInterface(of: object, on: engine, textWriter: textWriter, spansWriter: spansWriter)
        }
        try textWriter.close()
        try spansWriter.close()
    }

    private static func writeSwiftInterfaces(of objects: [RuntimeObject], on engine: RuntimeEngine, to imageDirectoryURL: URL) async throws {
        let textWriter = try SnapshotFileWriter(url: imageDirectoryURL.appendingPathComponent("swift-interface.txt"))
        let spansWriter = try SnapshotFileWriter(url: imageDirectoryURL.appendingPathComponent("swift-interface.spans.txt"))
        for object in objects {
            guard case .swift = object.kind else { continue }
            try await appendInterface(of: object, on: engine, textWriter: textWriter, spansWriter: spansWriter)
        }
        try textWriter.close()
        try spansWriter.close()
    }

    /// The interface the content pane asks for with the default Generation
    /// Options: its text, and its spans one per line — length, type code and
    /// identifier.
    private static func appendInterface(of object: RuntimeObject, on engine: RuntimeEngine, textWriter: SnapshotFileWriter, spansWriter: SnapshotFileWriter) async throws {
        textWriter.appendHeader(for: object)
        spansWriter.appendHeader(for: object)
        let interface: RuntimeObjectInterface?
        do {
            interface = try await engine.interface(for: object, options: RuntimeObjectInterface.GenerationOptions())
        } catch {
            textWriter.appendLine("error: \(error)")
            return
        }
        guard let interface else {
            textWriter.appendLine("no interface")
            return
        }
        let interfaceString = interface.interfaceString
        textWriter.appendLine(interfaceString.text)
        for span in interfaceString.spans {
            let identifier = interfaceString.identifier(at: span.identifierIndex).map { String(reflecting: $0) } ?? "-"
            spansWriter.appendLine("\(span.length) \(span.typeCode) \(identifier)")
        }
    }

    private static func writeMarkedObjCHeaders(of objects: [RuntimeObject], imagePath: String, on engine: RuntimeEngine, to imageDirectoryURL: URL) async throws {
        let section = try #require(await engine.objcSectionFactory.existingSection(for: imagePath))
        let writer = try SnapshotFileWriter(url: imageDirectoryURL.appendingPathComponent("objc-header-marked.txt"))
        // One session for the image's prints, as a corpus build shares one.
        let resolutionSession = ObjCResolutionSession()
        for object in objects where object.kind.isObjCOrC {
            writer.appendHeader(for: object)
            do {
                guard let objectPrint = try await section.corpusPrint(for: object, transformer: .default, swiftImportNotes: ObjCSwiftImportNotes(), resolutionSession: resolutionSession) else {
                    writer.appendLine("no print")
                    continue
                }
                writer.appendLine(objectPrint.interface.text)
                appendVisibilityRegions(objectPrint.visibilityRegions, to: writer)
            } catch {
                writer.appendLine("error: \(error)")
            }
        }
        try writer.close()
    }

    // MARK: - Corpus

    private static func writeCorpus(ofImageAt imagePath: String, on engine: RuntimeEngine, to imageDirectoryURL: URL) async throws {
        let summary = try await engine.buildInterfaceCorpus(for: imagePath, transformer: .default)
        let corpus = try #require(await engine.interfaceCorpusStore.corpus(for: imagePath), "the corpus of \(imagePath) is not in memory")
        let writer = try SnapshotFileWriter(url: imageDirectoryURL.appendingPathComponent("corpus.txt"))
        // Not the byte count: what the corpus takes in memory is no output.
        writer.appendLine("objects \(summary.objectCount), skipped \(summary.skippedCount), entries \(corpus.entries.count)")
        for entry in inSnapshotOrder(corpus.entries, key: \.object) {
            writer.appendHeader(for: entry.object)
            writer.appendLine(entry.interface.text)
            appendVisibilityRegions(entry.visibilityRegions, to: writer)
            writer.appendLine("members (\(entry.members.count)):")
            for (memberIndex, member) in entry.members.enumerated() {
                let lineRange = entry.memberDeclarationLineRanges[memberIndex].map { "\($0.lowerBound)..<\($0.upperBound)" } ?? "no line"
                let lineNumber = member.lineNumber.map(String.init) ?? "-"
                writer.appendLine("  \(member.kind.rawValue)|\(member.isStatic ? "static" : "instance")|\(member.name)|line \(lineNumber)|\(lineRange)")
            }
            if !entry.nestedDefinitionRanges.isEmpty {
                writer.appendLine("nested definitions: " + entry.nestedDefinitionRanges.map { "\($0.lowerBound)..<\($0.upperBound)" }.joined(separator: ", "))
            }
        }
        try writer.close()
        try await engine.evictInterfaceCorpus(for: imagePath)
    }

    private static func appendVisibilityRegions(_ table: VisibilityRegionTable, to writer: SnapshotFileWriter) {
        writer.appendLine("regions (\(table.regions.count)):")
        for region in table.regions {
            let condition = table.conditions[Int(region.conditionIndex)]
            writer.appendLine("  \(region.utf8Offset)+\(region.utf8Length) \(describe(condition))")
        }
    }

    private static func describe(_ condition: VisibilityCondition) -> String {
        if condition.alternatives.isEmpty { return "never" }
        return condition.alternatives.map { requirements in
            requirements.isEmpty ? "always" : requirements.map { ($0.isEnabled ? "+" : "!") + $0.option }.joined(separator: " & ")
        }
        .joined(separator: " | ")
    }
}

extension RuntimeObjectKind {
    fileprivate var isObjCOrC: Bool {
        switch self {
        case .objc, .c: true
        default: false
        }
    }
}

/// A snapshot file written as it is appended to, in chunks, so no image's
/// output is ever held whole.
private final class SnapshotFileWriter {
    private static let flushThreshold = 1 << 20

    private let handle: FileHandle

    private var pending = ""

    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }

    func appendLine(_ line: String) {
        pending += line
        pending += "\n"
        if pending.utf8.count >= Self.flushThreshold {
            flush()
        }
    }

    func appendHeader(for object: RuntimeObject) {
        appendLine("### \(object.kind)|\(object.name)")
    }

    func close() throws {
        flush()
        try handle.close()
    }

    private func flush() {
        guard !pending.isEmpty else { return }
        handle.write(Data(pending.utf8))
        pending = ""
    }
}
#endif
