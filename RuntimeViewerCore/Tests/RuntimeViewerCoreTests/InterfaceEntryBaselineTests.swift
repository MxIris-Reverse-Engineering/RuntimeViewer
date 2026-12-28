#if os(macOS)
import CryptoKit
import Demangling
import Foundation
import MachOKit
import MachOKitExtensions
import Testing
import SwiftDeclaration
@_spi(Support) import SwiftIndexing
@testable import RuntimeViewerCore

/// What an image's Swift side is listed as, what each entry prints and which
/// members it has, and the same of its Objective-C side but for what it
/// prints, over real frameworks. Which entries there are and which
/// definitions each one prints is MachOSwiftSection's answer (its proposal
/// `member-addresses-and-type-interface`), so a change there shows here.
///
/// Both ways of reading an image are recorded, each image on an engine of its
/// own: the one loaded in this process, and this Mac's dyld shared cache read
/// as a file.
///
/// ## The snapshot format
///
/// `Snapshots/interface-entry-<reader>-<image>.txt` keeps digests, because the
/// outputs of one image run to tens of megabytes. After the header:
///
/// - `## outputs`: one line per output file, `<file> <lines> <SHA-256>`.
/// - `## entries by kind`: how many entries of each kind, nested ones included.
/// - `## printed by no entry`: the definitions a whole interface of the image
///   prints and no entry does.
/// - `## printed by several entries`: the definitions more than one entry, or
///   one entry more than once, prints.
/// - `## printed by an entry only`: the definitions an entry prints and a whole
///   interface does not.
/// - `## completed by printing`: the entries whose definitions changed once
///   the entry had been printed.
///
/// To see what a digest stands for, run the suite with
/// `RUNTIMEVIEWER_INTERFACE_ENTRY_OUTPUT_DIRECTORY` naming a directory: it
/// writes the outputs and the snapshot under `<reader>/<image>/` there and
/// compares nothing, so two versions are compared with `diff -r`:
///
/// - `entries.txt`: each entry's kind, name, display name and properties,
///   nested ones indented under their parent.
/// - `definitions.txt`: the definitions each entry prints, in order.
/// - `interfaces.txt`: each entry's interface with the default Generation
///   Options.
/// - `members.txt`: each entry's member addresses.
/// - `objc-entries.txt`: each Objective-C class's, protocol's and category's
///   kind, name and properties.
/// - `objc-members.txt`: each one's member addresses.
///
/// The names are the system's, so a snapshot is compared only on the macOS
/// build it was recorded on, as `RelationshipBaselineTests` does.
@Suite("Interface entry baseline", .serialized)
struct InterfaceEntryBaselineTests {
    private static let outputDirectoryEnvironmentKey = "RUNTIMEVIEWER_INTERFACE_ENTRY_OUTPUT_DIRECTORY"

    private static var outputDirectoryURL: URL? {
        guard let path = ProcessInfo.processInfo.environment[outputDirectoryEnvironmentKey], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    @Test("an image's entries, their definitions, interfaces and members are what the baseline recorded", arguments: Reader.allCases, Image.allCases)
    func matchesBaseline(reader: Reader, image: Image) async throws {
        let snapshot = SystemImageBaselineSnapshot(fileName: "interface-entry-\(reader.rawValue)-\(image.name).txt")
        let macOSBuild = try SystemImageBaselineSnapshot.currentMacOSBuild()
        let imageOutputDirectoryURL = Self.outputDirectoryURL?
            .appendingPathComponent(reader.rawValue, isDirectory: true)
            .appendingPathComponent(image.name, isDirectory: true)
        // Before anything is indexed, which is what takes the time.
        if imageOutputDirectoryURL == nil, let recordedBuild = snapshot.recordedMacOSBuild, recordedBuild != macOSBuild {
            let reason: Comment = "Not compared: \(snapshot.fileName) was recorded on macOS build \(recordedBuild), and this Mac runs \(macOSBuild), whose frameworks declare other types."
            // The console says nothing about a cancelled case, and a baseline
            // that compared nothing must not look like one that matched.
            Issue.record(reason, severity: .warning)
            try Test.cancel(reason)
        }

        let header = """
        # Interface entry baseline: \(image.name), \(reader.summary).
        # The format is described in InterfaceEntryBaselineTests.swift.
        \(SystemImageBaselineSnapshot.macOSBuildPrefix)\(macOSBuild)


        """
        let report = header + (try await reader.report(on: image, writingOutputsTo: imageOutputDirectoryURL))
        if let imageOutputDirectoryURL {
            try report.write(to: imageOutputDirectoryURL.appendingPathComponent(snapshot.fileName), atomically: true, encoding: .utf8)
        } else {
            try snapshot.compare(with: report)
        }
    }
}

// MARK: - Readers and Images

extension InterfaceEntryBaselineTests {
    /// The two ways an engine reads an image.
    enum Reader: String, CaseIterable, Sendable {
        case process
        case file

        var summary: String {
            switch self {
            case .process: "loaded in the test process"
            case .file: "from this Mac's dyld shared cache read as a file"
            }
        }

        func report(on image: Image, writingOutputsTo directoryURL: URL?) async throws -> String {
            let engineID = "InterfaceEntryBaselineTests.\(rawValue).\(image.name)"
            let engine: RuntimeEngine
            switch self {
            case .process:
                engine = RuntimeEngine(source: .local, engineID: engineID)
            case .file:
                let cacheURL = try #require(FullDyldCache.cachedHost?.url)
                engine = try RuntimeEngine(reading: RuntimeFile(contentsOf: cacheURL), engineID: engineID)
            }
            try await engine.connect()
            try await engine.loadImage(at: image.path)
            let section = try #require(await engine.swiftSectionFactory.existingSection(for: image.path), "\(image.name) has no Swift section")
            let objcSection = try #require(await engine.objcSectionFactory.existingSection(for: image.path), "\(image.name) has no Objective-C section")
            let report = switch self {
            case .process:
                try await InterfaceEntryReport(section: #require(section as? RuntimeSwiftSection<RuntimeLoadedImageReading>), objcSection: objcSection, directoryURL: directoryURL).write()
            case .file:
                try await InterfaceEntryReport(section: #require(section as? RuntimeSwiftSection<RuntimeFileImageReading>), objcSection: objcSection, directoryURL: directoryURL).write()
            }
            withExtendedLifetime(engine) {}
            return report
        }
    }

    enum Image: String, CaseIterable, Sendable {
        case swiftCore = "/usr/lib/swift/libswiftCore.dylib"
        case foundation = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"
        case appKit = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
        case swiftUICore = "/System/Library/Frameworks/SwiftUICore.framework/Versions/A/SwiftUICore"
        case swiftUI = "/System/Library/Frameworks/SwiftUI.framework/Versions/A/SwiftUI"

        var path: String { rawValue }

        var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
    }
}

// MARK: - Report

/// One image's outputs and the report about them.
private struct InterfaceEntryReport<Reading: RuntimeImageReading> {
    let section: RuntimeSwiftSection<Reading>
    let objcSection: any RuntimeObjCSectioning
    let directoryURL: URL?

    func write() async throws -> String {
        if let directoryURL {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }
        func makeOutput(_ fileName: String) throws -> BaselineOutput {
            try BaselineOutput(fileName: fileName, directoryURL: directoryURL)
        }
        let entriesOutput = try makeOutput("entries.txt")
        let definitionsOutput = try makeOutput("definitions.txt")
        let interfacesOutput = try makeOutput("interfaces.txt")
        let membersOutput = try makeOutput("members.txt")
        let objcEntriesOutput = try makeOutput("objc-entries.txt")
        let objcMembersOutput = try makeOutput("objc-members.txt")

        let entries = try await section.allObjects()
        var entryCountsByKind: [String: Int] = [:]
        func appendEntry(_ entry: RuntimeObject, depth: Int) {
            entryCountsByKind["\(entry.kind)", default: 0] += 1
            let privateDeclarations = entry.privateDeclarations.map { "\($0)" }.joined(separator: ",")
            entriesOutput.append(String(repeating: "  ", count: depth) + "\(entry.kind)|\(entry.name)|\(entry.displayName)|properties \(entry.properties.rawValue)|private [\(privateDeclarations)]")
            for child in entry.children {
                appendEntry(child, depth: depth + 1)
            }
        }
        for entry in entries {
            appendEntry(entry, depth: 0)
        }

        var definitionPrintCount: [PrintedDefinitionIdentity: Int] = [:]
        var entriesCompletedByPrinting: [String] = []
        for entry in entries.flatMap(\.corpusFamily) {
            let title = "### \(entry.kind)|\(entry.name)"
            // Read before the entry is printed, and again after: the first
            // print must not lack what a later one shows.
            let definitions = try await definitionLines(for: entry)
            definitionsOutput.append(title)
            for definition in definitions {
                definitionsOutput.append("  " + definition)
            }

            interfacesOutput.append(title)
            do {
                interfacesOutput.append(try await section.interface(for: entry, options: .init()).interfaceString.string)
            } catch {
                interfacesOutput.append("error: \(error)")
            }

            membersOutput.append(title)
            for member in try await section.memberAddresses(for: entry, memberName: nil) {
                membersOutput.append("  \(member.kind)|\(member.name)|\(member.symbolName)|\(member.address)")
            }

            if try await definitionLines(for: entry) != definitions {
                entriesCompletedByPrinting.append("\(entry.kind) \(entry.name)")
            }
            for identity in try await printedIdentities(for: entry) {
                definitionPrintCount[identity, default: 0] += 1
            }
        }

        // The indexer lists them in no order of its own. The C structs and
        // unions are left out: they have no members.
        let objcEntries = try await objcSection.allObjects()
            .filter { if case .objc = $0.kind { true } else { false } }
            .sorted { ("\($0.kind)", $0.name) < ("\($1.kind)", $1.name) }
        for entry in objcEntries {
            entryCountsByKind["\(entry.kind)", default: 0] += 1
            objcEntriesOutput.append("\(entry.kind)|\(entry.name)|properties \(entry.properties.rawValue)")
            objcMembersOutput.append("### \(entry.kind)|\(entry.name)")
            for member in try await objcSection.memberAddresses(for: entry, memberName: nil) {
                objcMembersOutput.append("  \(member.kind)|\(member.name)|\(member.symbolName)|\(member.address)")
            }
        }

        let wholeInterfaceIdentities = try wholeInterfaceIdentities()
        let unprinted = wholeInterfaceIdentities.filter { definitionPrintCount[$0] == nil }
        let printedRepeatedly = definitionPrintCount.filter { $0.value > 1 }
        let unknown = Set(definitionPrintCount.keys).subtracting(wholeInterfaceIdentities)

        var report = "## outputs\n"
        for output in [entriesOutput, definitionsOutput, interfacesOutput, membersOutput, objcEntriesOutput, objcMembersOutput] {
            report += try output.close() + "\n"
        }
        func appendSection(_ title: String, _ lines: [String]) {
            report += "\n## \(title)\n" + lines.sorted().map { $0 + "\n" }.joined()
        }
        appendSection("entries by kind", entryCountsByKind.map { "\($0.key) \($0.value)" })
        appendSection("printed by no entry", unprinted.map(\.description))
        appendSection("printed by several entries", printedRepeatedly.map { "\($0.key.description) (\($0.value) times)" })
        appendSection("printed by an entry only", unknown.map(\.description))
        appendSection("completed by printing", entriesCompletedByPrinting)
        return report
    }

    // MARK: - Definitions

    /// The definitions `entry` prints, one line each, in order.
    private func definitionLines(for entry: RuntimeObject) async throws -> [String] {
        try await section.printedDefinitions(for: entry).map { definition in
            switch definition {
            case .type(let typeDefinition):
                try "type \(mangleAsString(typeDefinition.typeName.node))"
            case .protocol(let protocolDefinition):
                try "protocol \(mangleAsString(protocolDefinition.protocolName.node)) with \(protocolDefinition.defaultImplementationExtensions.count) default implementation extensions"
            case .extension(let extensionDefinition):
                try PrintedDefinitionIdentity(extensionDefinition).description
            case .objcProtocol(let objcProtocolDefinition):
                try "objcProtocol \(mangleAsString(objcProtocolDefinition.protocolName.node)) with \(objcProtocolDefinition.defaultImplementationExtensions.count) default implementation extensions"
            case .objcCategoryConformance(let conformance, let isNotExported):
                try PrintedDefinitionIdentity(conformance).description + (isNotExported ? " not exported" : "")
            }
        }
    }

    /// Everything `entry` prints at the top level of its interface: its
    /// definitions, and the default implementations the printer puts after a
    /// protocol's declaration.
    private func printedIdentities(for entry: RuntimeObject) async throws -> [PrintedDefinitionIdentity] {
        try await section.printedDefinitions(for: entry).flatMap { definition in
            switch definition {
            case .type(let typeDefinition):
                [try PrintedDefinitionIdentity(typeDefinition)]
            case .protocol(let protocolDefinition):
                [try PrintedDefinitionIdentity(protocolDefinition)]
                    + (protocolDefinition.printsDefaultImplementationExtensionsAfterDeclaration ? try protocolDefinition.defaultImplementationExtensions.map(PrintedDefinitionIdentity.init) : [])
            case .extension(let extensionDefinition):
                [try PrintedDefinitionIdentity(extensionDefinition)]
            case .objcProtocol(let objcProtocolDefinition):
                [try PrintedDefinitionIdentity(objcProtocolDefinition)] + (try objcProtocolDefinition.defaultImplementationExtensions.map(PrintedDefinitionIdentity.init))
            case .objcCategoryConformance(let conformance, _):
                [try PrintedDefinitionIdentity(conformance)]
            }
        }
    }

    /// Everything `SwiftInterfaceBuilder.printRoot()` prints of this image but
    /// its globals, nested types and protocols included. Read once every entry
    /// has been printed, and so indexed.
    private func wholeInterfaceIdentities() throws -> Set<PrintedDefinitionIdentity> {
        let indexer = section.indexer.upstream
        var identities: [PrintedDefinitionIdentity] = []
        identities += try indexer.allTypeDefinitions.values.map(PrintedDefinitionIdentity.init)
        for protocolDefinition in indexer.allProtocolDefinitions.values {
            identities.append(try PrintedDefinitionIdentity(protocolDefinition))
            identities += try protocolDefinition.defaultImplementationExtensions.map(PrintedDefinitionIdentity.init)
        }
        for objcProtocolDefinition in indexer.objcProtocolDefinitions.values {
            identities.append(try PrintedDefinitionIdentity(objcProtocolDefinition))
            identities += try objcProtocolDefinition.defaultImplementationExtensions.map(PrintedDefinitionIdentity.init)
        }
        for extensionTable in [indexer.typeExtensionDefinitions, indexer.protocolExtensionDefinitions, indexer.typeAliasExtensionDefinitions, indexer.conformanceExtensionDefinitions] {
            identities += try extensionTable.values.joined().filter { !$0.isAttachedToProtocolDefinition }.map(PrintedDefinitionIdentity.init)
        }
        identities += try indexer.objcCategoryConformances.map(PrintedDefinitionIdentity.init)
        return Set(identities)
    }
}

/// One definition, told apart from another of the same name.
private struct PrintedDefinitionIdentity: Hashable {
    /// The definition object; `nil` for a category conformance, a value its
    /// class and protocols identify.
    let definitionIdentifier: ObjectIdentifier?
    let description: String

    init(_ typeDefinition: TypeDefinition) throws {
        definitionIdentifier = ObjectIdentifier(typeDefinition)
        description = try "type \(mangleAsString(typeDefinition.typeName.node))"
    }

    init(_ protocolDefinition: ProtocolDefinition) throws {
        definitionIdentifier = ObjectIdentifier(protocolDefinition)
        description = try "protocol \(mangleAsString(protocolDefinition.protocolName.node))"
    }

    init(_ objcProtocolDefinition: ObjCProtocolDefinition) throws {
        definitionIdentifier = ObjectIdentifier(objcProtocolDefinition)
        description = try "objcProtocol \(mangleAsString(objcProtocolDefinition.protocolName.node))"
    }

    init(_ extensionDefinition: ExtensionDefinition) throws {
        definitionIdentifier = ObjectIdentifier(extensionDefinition)
        let conformedProtocol = try extensionDefinition.conformingProtocolName.map { try " conforming to \(mangleAsString($0.node))" } ?? ""
        let signature = extensionDefinition.genericSignature.map { " where \($0.print(using: .default))" } ?? ""
        description = try "extension \(mangleAsString(extensionDefinition.extensionName.node))" + conformedProtocol + signature
    }

    init(_ conformance: ObjCCategoryConformance) throws {
        definitionIdentifier = nil
        description = try "categoryConformance \(mangleAsString(conformance.extendedTypeName.node)) adopting \(conformance.protocolNames.map { try mangleAsString($0.node) }.joined(separator: ", "))"
    }
}

/// An output file's lines, digested as they are appended and written to the
/// output directory when there is one.
private final class BaselineOutput {
    private let fileName: String
    private let handle: FileHandle?
    private var hash = SHA256()
    private var lineCount = 0

    init(fileName: String, directoryURL: URL?) throws {
        self.fileName = fileName
        if let directoryURL {
            let url = directoryURL.appendingPathComponent(fileName)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            handle = try FileHandle(forWritingTo: url)
        } else {
            handle = nil
        }
    }

    func append(_ text: String) {
        let bytes = Data((text + "\n").utf8)
        lineCount += bytes.count { $0 == UInt8(ascii: "\n") }
        hash.update(data: bytes)
        handle?.write(bytes)
    }

    /// Ends the file and returns its line of the report.
    func close() throws -> String {
        try handle?.close()
        return "\(fileName) \(lineCount) \(hash.finalize().map { String(format: "%02x", $0) }.joined())"
    }
}
#endif
