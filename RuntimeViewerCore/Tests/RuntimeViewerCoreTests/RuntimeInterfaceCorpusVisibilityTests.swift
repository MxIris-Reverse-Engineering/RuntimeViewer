import Foundation
import Testing
@testable import RuntimeViewerCore

/// The Find corpus, read under some Generation Options, is the content pane's
/// text under them: each corpus entry, projected with the options a search
/// carries, equals the interface the engine prints for the content pane with
/// the same options. Checked for libobjc and Foundation — Objective-C
/// classes, protocols and categories, C structs, Swift types and extensions —
/// under the options a user may plausibly run with.
///
/// The corpus orders Swift members by category whatever the options say (a
/// reordering is not something a region expresses), so every option set
/// here does too.
///
/// An Objective-C class is parsed when it is printed, as it is in memory then
/// (proposal `index-memory-slimming`), and the Swift runtime rewrites a Swift
/// class whose layout it settles at run time when it first initializes it.
/// Such a class initialized between the corpus build and the display reads
/// differently in the two, so a Swift class that does not match is printed
/// for the corpus again and compared once more: the projection has to match
/// the display made at the same moment.
@Suite("Find corpus under the Generation Options", .serialized)
struct RuntimeInterfaceCorpusVisibilityTests {
    private enum Anchors {
        static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Foundation"
        static let libobjcPath = "/usr/lib/libobjc.A.dylib"
    }

    private static func objcOptions(stripping: Bool, commenting: Bool, exportedOnly: Bool = false) -> ObjCGenerationOptions {
        ObjCGenerationOptions(
            stripProtocolConformance: stripping,
            stripOverrides: stripping,
            stripSynthesizedIvars: stripping,
            stripSynthesizedMethods: stripping,
            stripCtorMethod: stripping,
            stripDtorMethod: stripping,
            addIvarOffsetComments: commenting,
            addPropertyAttributesComments: commenting,
            addMethodIMPAddressComments: commenting,
            addPropertyAccessorAddressComments: commenting,
            printExportedDeclarationsOnly: exportedOnly
        )
    }

    /// Nothing extra; everything; what the user reported with (every strip
    /// and every detail on); a mix that pulls the two halves apart; and the
    /// defaults and everything with only exported declarations, which leaves
    /// whole definitions out and so the blank lines between them, and empties
    /// the Objective-C classes an image does not export.
    private static let optionSets: [(label: String, options: RuntimeObjectInterface.GenerationOptions)] = {
        let everythingOn = SwiftGenerationOptions(
            printStrippedSymbolicItem: true,
            printFieldOffset: true,
            printExpandedFieldOffset: true,
            printVTableOffset: true,
            printPWTOffset: true,
            printMemberAddress: true,
            printTypeLayout: true,
            printEnumLayout: true,
            synthesizeOpaqueType: true,
            memberSortOrder: .byCategory,
            infersObjCOverridesFromSelectorNames: true
        )
        let mixed = SwiftGenerationOptions(
            printStrippedSymbolicItem: false,
            printFieldOffset: true,
            printExpandedFieldOffset: false,
            printVTableOffset: false,
            printPWTOffset: true,
            printMemberAddress: false,
            printTypeLayout: true,
            printEnumLayout: false,
            synthesizeOpaqueType: false,
            memberSortOrder: .byCategory,
            infersObjCOverridesFromSelectorNames: true
        )
        var exportedOnly = SwiftGenerationOptions()
        exportedOnly.printExportedDeclarationsOnly = true
        var everythingOnExportedOnly = everythingOn
        everythingOnExportedOnly.printExportedDeclarationsOnly = true
        return [
            ("defaults", RuntimeObjectInterface.GenerationOptions()),
            ("everything shown", RuntimeObjectInterface.GenerationOptions(objcHeaderOptions: objcOptions(stripping: false, commenting: true), swiftInterfaceOptions: everythingOn)),
            ("strips and details on", RuntimeObjectInterface.GenerationOptions(objcHeaderOptions: objcOptions(stripping: true, commenting: true), swiftInterfaceOptions: everythingOn)),
            ("mixed", RuntimeObjectInterface.GenerationOptions(objcHeaderOptions: objcOptions(stripping: true, commenting: false), swiftInterfaceOptions: mixed)),
            ("exported only", RuntimeObjectInterface.GenerationOptions(objcHeaderOptions: objcOptions(stripping: false, commenting: false, exportedOnly: true), swiftInterfaceOptions: exportedOnly)),
            ("everything shown, exported only", RuntimeObjectInterface.GenerationOptions(objcHeaderOptions: objcOptions(stripping: false, commenting: true, exportedOnly: true), swiftInterfaceOptions: everythingOnExportedOnly)),
        ]
    }()

    @Test("a projected corpus entry reads as the content pane's interface under the same options")
    func projectionMatchesTheDisplayedInterface() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "test-corpus-visibility")
        try await engine.connect()
        try await engine.loadImage(at: Anchors.libobjcPath)
        try await engine.loadImage(at: Anchors.foundationPath)
        defer { Task { await engine.stop() } }

        var mismatches: [String] = []
        var comparedCount = 0
        // An Objective-C class the sidebar marks Not Exported prints nothing
        // with only exported declarations, in the corpus as in the pane.
        var unexportedClassCount = 0
        for imagePath in [Anchors.libobjcPath, Anchors.foundationPath] {
            _ = try await engine.buildInterfaceCorpus(for: imagePath, transformer: .default)
            let entries = try #require(await engine.interfaceCorpusStore.corpus(for: imagePath)?.entries)
            // Every Objective-C and C entry — cheap to print — and a spread of
            // the Swift ones, which are not.
            var swiftIndex = 0
            let sampledEntries = entries.filter { entry in
                guard entry.object.kind.isSwift else { return true }
                swiftIndex += 1
                return swiftIndex % 4 == 0
            }
            for (label, options) in Self.optionSets {
                let visibility = RuntimeInterfaceVisibility(options)
                for builtEntry in sampledEntries {
                    var entry = builtEntry
                    guard var displayed = try await engine.interface(for: entry.object, options: options)?.interfaceString else { continue }
                    var projected = entry.projection(under: visibility)?.text ?? entry.interface
                    if projected != displayed,
                       entry.object.kind == .objc(.type(.class)),
                       entry.object.properties.contains(.isSwiftClass),
                       let reprintedEntry = try await Self.corpusEntryPrintedNow(for: entry.object, on: engine),
                       let redisplayed = try await engine.interface(for: entry.object, options: options)?.interfaceString {
                        entry = reprintedEntry
                        displayed = redisplayed
                        projected = entry.projection(under: visibility)?.text ?? entry.interface
                    }
                    comparedCount += 1
                    if projected.string != displayed.string {
                        mismatches.append("\(entry.object.name) (\(entry.object.kind)) under \(label):\n\(projected.string)\n--- displayed ---\n\(displayed.string)")
                    } else if projected != displayed {
                        mismatches.append("\(entry.object.name) (\(entry.object.kind)) under \(label): same text, different spans or identifiers")
                    }
                    if options.objcHeaderOptions.printExportedDeclarationsOnly,
                       entry.object.kind == .objc(.type(.class)),
                       entry.object.properties.contains(.isNotExported) {
                        unexportedClassCount += 1
                        if !displayed.isEmpty {
                            mismatches.append("\(entry.object.name) is marked Not Exported but prints under \(label):\n\(displayed.string)")
                        }
                    }
                    if mismatches.count >= 5 { break }
                }
                if mismatches.count >= 5 { break }
            }
        }
        #expect(comparedCount > 1000)
        #expect(unexportedClassCount > 0)
        #expect(mismatches.isEmpty, "\(mismatches.joined(separator: "\n\n"))")
    }

    /// `object`'s corpus entry printed now, with the notes the content pane
    /// prints its header with, as a corpus build prints and assembles it.
    private static func corpusEntryPrintedNow(for object: RuntimeObject, on engine: RuntimeEngine) async throws -> RuntimeInterfaceCorpusEntry? {
        guard let objcSection = await engine.objcSectionFactory.existingSection(for: object.imagePath) else { return nil }
        let swiftImportNotes = (try? await engine.swiftSectionFactory.existingSection(for: object.imagePath)?.objcSwiftImportNotes(for: object)) ?? ObjCSwiftImportNotes()
        guard let objectPrint = try await objcSection.corpusPrint(for: object, transformer: .default, swiftImportNotes: swiftImportNotes, resolutionSession: nil) else { return nil }
        return RuntimeInterfaceCorpusAssembly.entries(from: [objectPrint]).first
    }
}
