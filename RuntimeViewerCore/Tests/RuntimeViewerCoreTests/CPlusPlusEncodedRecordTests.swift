#if os(macOS)
import Foundation
import Testing
@testable import RuntimeViewerCore

/// The records of AppSupportUI's Objective-C type encodings that its C++
/// section claims, read through an engine of this process (proposal
/// `cplusplus-records-from-objc-encodings`). AppSupportUI's encodings define
/// fourteen structs: seven are C++ by their encodings — three classes of its
/// own, three `map` specializations and a `vector` — one more,
/// `nui_size_cache`, names a class of its C++ section, and six are C.
///
/// Serialized: the two stores MachOKitExtensions keeps C++ indexes in are
/// shared by the whole process.
@Suite("C++ records of Objective-C type encodings", .serialized)
struct CPlusPlusEncodedRecordTests {
    private struct Missing: Swift.Error, CustomStringConvertible {
        let description: String
    }

    static let appSupportUIPath = "/System/Library/PrivateFrameworks/AppSupportUI.framework/Versions/A/AppSupportUI"

    /// The C structs AppSupportUI lists beside its C++ objects on macOS 27.2.
    static let appSupportUICStructNames: Set<String> = [
        "CGPoint", "CGRect", "CGSize", "NSEdgeInsets", "NUIDirectionalEdgeInsets", "_NSRange",
    ]

    /// An engine of this process with AppSupportUI loaded, which the process
    /// does not link. `buildsSections` off loads it with `dlopen` alone, so
    /// that the engine has no section of it yet; on, through the engine, which
    /// builds its Objective-C and Swift sections.
    private static func makeEngine(_ label: String, buildsSections: Bool = true) async throws -> RuntimeEngine {
        let engine = RuntimeEngine(source: .local, engineID: "CPlusPlusEncodedRecordTests.\(label)")
        try await engine.connect()
        if buildsSections {
            try await engine.loadImage(at: appSupportUIPath)
        } else {
            try #require(dlopen(appSupportUIPath, RTLD_LAZY) != nil, "AppSupportUI could not be loaded into the test process")
        }
        return engine
    }

    private static func cStructNames(in objects: [RuntimeObject]) -> [String] {
        objects.filter { $0.kind == .c(.struct) }.map(\.name)
    }

    private static func canonicalPath(on engine: RuntimeEngine) -> String {
        engine.imageCatalog.canonicalImagePath(appSupportUIPath)
    }

    private static func cPlusPlusSection(on engine: RuntimeEngine) async throws -> any RuntimeCPlusPlusSectioning {
        guard let section = await engine.cPlusPlusSectionFactory.existingSection(for: canonicalPath(on: engine)) else {
            throw Missing(description: "The engine has no C++ section of AppSupportUI")
        }
        return section
    }

    /// AppSupportUI's records the C list shows, from its Objective-C section.
    private static func encodedRecords(on engine: RuntimeEngine) async throws -> [RuntimeObjCEncodedRecord] {
        guard let section = await engine.objcSectionFactory.existingSection(for: canonicalPath(on: engine)) else {
            throw Missing(description: "The engine has no Objective-C section of AppSupportUI")
        }
        return section.encodedRecords()
    }

    private static func mapRecordNames(on engine: RuntimeEngine) async throws -> Set<String> {
        Set(try await encodedRecords(on: engine).map(\.name).filter { $0.hasPrefix("map<") })
    }

    // MARK: - The C list

    @Test("with C++ objects, AppSupportUI lists the six C structs its encodings and C++ section leave")
    func appSupportUIListsSixCStructsWithCPlusPlusObjects() async throws {
        let engine = try await Self.makeEngine("six")
        defer { Task { await engine.stop() } }
        let objects = try await engine.objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: true)
        let cStructNames = Self.cStructNames(in: objects)
        print("AppSupportUI's C structs with C++ objects: \(cStructNames.sorted())")
        #expect(Set(cStructNames) == Self.appSupportUICStructNames)
        #expect(cStructNames.count == Self.appSupportUICStructNames.count)

        // The request with progress lists the same.
        var progressObjects: [RuntimeObject]?
        for try await event in await engine.objectsWithProgress(in: Self.appSupportUIPath, includesCPlusPlusObjects: true) {
            if case .completed(let completedObjects) = event {
                progressObjects = completedObjects
            }
        }
        let listedWithProgress = try #require(progressObjects)
        #expect(Set(Self.cStructNames(in: listedWithProgress)) == Self.appSupportUICStructNames)
    }

    @Test("without C++ objects, AppSupportUI lists all fourteen C structs, after a request with them too")
    func appSupportUIListsFourteenCStructsWithoutCPlusPlusObjects() async throws {
        let engine = try await Self.makeEngine("fourteen")
        defer { Task { await engine.stop() } }
        let before = Self.cStructNames(in: try await engine.objects(in: Self.appSupportUIPath))
        #expect(before.count == 14)
        #expect(Self.appSupportUICStructNames.isSubset(of: before))
        #expect(before.contains("_NUIGridArrangement"))
        #expect(before.contains("nui_size_cache"))

        _ = try await engine.objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: true)
        #expect(await (try Self.cPlusPlusSection(on: engine)).hasAdoptedEncodedRecords)
        let after = Self.cStructNames(in: try await engine.objects(in: Self.appSupportUIPath))
        #expect(after == before)
        let afterWithProgress = try await engine._objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: false) { _ in }
        #expect(Self.cStructNames(in: afterWithProgress) == before)
    }

    // MARK: - The C++ tree

    @Test("a merged record adds no object: its class stays the one the symbols show")
    func aMergedRecordAddsNoObject() async throws {
        let engine = try await Self.makeEngine("merged")
        defer { Task { await engine.stop() } }
        // The C++ section alone first: the tree as the symbols make it.
        let canonicalPath = Self.canonicalPath(on: engine)
        let unclaimedObjects = try await engine.cPlusPlusSectionFactory.section(for: canonicalPath).section.allObjects()
        let unclaimedNames = Set(CPlusPlusSectionTests.flattened(unclaimedObjects).keys)

        let objects = try await engine.objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: true)
        let cPlusPlusObjects = CPlusPlusSectionTests.flattened(objects.filter(\.kind.isCPlusPlus))
        let section = try await Self.cPlusPlusSection(on: engine)
        #expect(await section.hasAdoptedEncodedRecords)

        for className in ["_NUIGridArrangement", "nui_size_cache"] {
            let namesakes = cPlusPlusObjects.values.filter { $0.displayName == className }
            #expect(namesakes.count == 1, "\(className): \(namesakes.map(\.name))")
            let gridClass = try #require(namesakes.first)
            #expect(gridClass.kind == .cPlusPlus(.class))
            #expect(unclaimedNames.contains(gridClass.name))
            let record = try #require(await section.encodedRecord(ofClassNamed: gridClass.name))
            #expect(record.name == className)
            #expect(record.kind == .struct)
            #expect(await section.claimedRecords().contains(record))
            #expect(await section.object(claiming: record)?.name == gridClass.name)
            #expect(await section.uniqueClass(withComponent: className)?.name == gridClass.name)
        }

        // Every object the symbols made is still there; what is new is the
        // standalone records and the template node gathering them.
        let addedNames = Set(cPlusPlusObjects.keys).subtracting(unclaimedNames)
        #expect(unclaimedNames.isSubset(of: Set(cPlusPlusObjects.keys)))
        let mapRecordNames = try await Self.mapRecordNames(on: engine)
        #expect(mapRecordNames.isSubset(of: addedNames))
        for addedName in addedNames {
            let addedObject = try #require(cPlusPlusObjects[addedName])
            if addedObject.kind == .cPlusPlus(.class) {
                let record = try #require(await section.encodedRecord(ofClassNamed: addedName), "\(addedName) claims no record")
                #expect(record.isCPlusPlusByEncoding)
            } else {
                #expect(addedObject.kind == .cPlusPlus(.classTemplate), "\(addedName) is a \(addedObject.kind)")
            }
        }
    }

    @Test("the standalone map specializations gather under a map class template at the top")
    func standaloneMapsGatherUnderAMapTemplate() async throws {
        let engine = try await Self.makeEngine("maps")
        defer { Task { await engine.stop() } }
        let objects = try await engine.objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: true)
        let mapRecordNames = try await Self.mapRecordNames(on: engine)
        #expect(mapRecordNames.count == 3)

        let mapTemplate = try #require(objects.first { $0.kind == .cPlusPlus(.classTemplate) && $0.name == "map" })
        #expect(mapTemplate.displayName == "map")
        #expect(Set(mapTemplate.children.map(\.name)) == mapRecordNames)
        #expect(mapTemplate.children.count == 3)
        for specialization in mapTemplate.children {
            #expect(specialization.kind == .cPlusPlus(.class))
            #expect(specialization.displayName == specialization.name)
            #expect(specialization.imagePath == Self.canonicalPath(on: engine))
        }
        // None is left among the C structs, nor at the top beside its node.
        #expect(Set(Self.cStructNames(in: objects)).isDisjoint(with: mapRecordNames))
        #expect(!objects.contains { mapRecordNames.contains($0.name) })

        // The section finds them by name, as an interface request does.
        let section = try await Self.cPlusPlusSection(on: engine)
        #expect(await section.object(named: "map")?.kind == .cPlusPlus(.classTemplate))
        for mapRecordName in mapRecordNames {
            #expect(await section.object(named: mapRecordName)?.kind == .cPlusPlus(.class))
        }
    }

    @Test("a requester that knows no class template nodes gets the standalone specializations")
    func aRequesterWithoutTemplateNodesGetsTheSpecializations() async throws {
        let engine = try await Self.makeEngine("without-template-nodes")
        defer { Task { await engine.stop() } }
        let mapRecordNames = try await {
            _ = try await engine.objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: true)
            return try await Self.mapRecordNames(on: engine)
        }()
        #expect(mapRecordNames.count == 3)

        let listings = [
            try await engine._objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: true, includesCPlusPlusClassTemplates: false),
            try await engine._objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: true, includesCPlusPlusClassTemplates: false) { _ in },
        ]
        for objects in listings {
            #expect(!CPlusPlusSectionTests.flattened(objects).values.contains { $0.kind == .cPlusPlus(.classTemplate) })
            let topLevelClassNames = Set(objects.filter { $0.kind == .cPlusPlus(.class) }.map(\.name))
            #expect(mapRecordNames.isSubset(of: topLevelClassNames))
            #expect(Set(Self.cStructNames(in: objects)) == Self.appSupportUICStructNames)
        }
    }

    // MARK: - The page

    private static func options() throws -> RuntimeObjectInterface.GenerationOptions {
        try JSONDecoder().decode(RuntimeObjectInterface.GenerationOptions.self, from: Data("{}".utf8))
    }

    static let dataMembersTitle = "    // Data members (from Objective-C type encodings)"

    /// The lines of a C++ page's data member section, without its title: up
    /// to the blank line ending the section or the class's closing brace.
    static func dataMemberLines(ofCPlusPlusPage text: String) -> [String]? {
        let lines = text.components(separatedBy: "\n")
        guard let titleIndex = lines.firstIndex(of: dataMembersTitle) else { return nil }
        return Array(lines[(titleIndex + 1)...].prefix { !$0.isEmpty && $0 != "};" })
    }

    /// The lines between a C struct's or union's braces, as its page prints it.
    static func memberLines(ofCPage text: String) -> [String]? {
        let lines = text.components(separatedBy: "\n")
        guard let openingIndex = lines.firstIndex(where: { ($0.hasPrefix("struct ") || $0.hasPrefix("union ")) && $0.hasSuffix("{") }),
              let closingIndex = lines.lastIndex(where: { $0.hasPrefix("}") }),
              openingIndex < closingIndex
        else { return nil }
        return Array(lines[(openingIndex + 1) ..< closingIndex])
    }

    @Test("_NUIGridArrangement's page has its fields first, then its functions")
    func gridArrangementPageHasItsFieldsAndItsFunctions() async throws {
        let engine = try await Self.makeEngine("grid-page")
        defer { Task { await engine.stop() } }
        let objects = try await engine.objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: true)
        let gridClass = try #require(CPlusPlusSectionTests.flattened(objects.filter(\.kind.isCPlusPlus)).values.first { $0.displayName == "_NUIGridArrangement" })
        let interface = try #require(try await engine.interface(for: gridClass, options: Self.options()))
        let text = interface.interfaceString.string
        print("_NUIGridArrangement's C++ page:\n\(text)")
        #expect(interface.interfaceLanguage == .cPlusPlus)
        #expect(interface.object.name == gridClass.name)

        let dataMembersRange = try #require(text.range(of: Self.dataMembersTitle))
        let cellsRange = try #require(text.range(of: "} cells;"))
        let functionsRange = try #require(
            ["    // Virtual functions", "    // Constructors and destructors", "    // Member functions"]
                .compactMap { text.range(of: $0) }
                .min { $0.lowerBound < $1.lowerBound }
        )
        #expect(dataMembersRange.upperBound <= cellsRange.lowerBound)
        #expect(cellsRange.upperBound <= functionsRange.lowerBound)
        #expect(text.contains("\nclass \(gridClass.name)"))
        #expect(!text.contains("Known only from Objective-C type encodings"))
    }

    @Test("a claimed record's data members are the lines its C struct page prints between the braces")
    func dataMembersMatchTheCStructPrint() async throws {
        let engine = try await Self.makeEngine("members-match")
        defer { Task { await engine.stop() } }
        let options = try Self.options()
        // The C pages first, while the image has no C++ section: what the C
        // list opened before.
        let records = try await Self.encodedRecords(on: engine)
        #expect(await engine.cPlusPlusSectionFactory.existingSection(for: Self.canonicalPath(on: engine)) == nil)
        var cMemberLinesByRecord: [RuntimeObjCEncodedRecord: [String]] = [:]
        for record in records {
            let cObject = RuntimeObject(name: record.name, displayName: record.name, kind: record.cObjectKind, imagePath: Self.canonicalPath(on: engine), children: [])
            let cInterface = try #require(try await engine.interface(for: cObject, options: options), "C page of \(record.name)")
            cMemberLinesByRecord[record] = try #require(Self.memberLines(ofCPage: cInterface.interfaceString.string), "C page of \(record.name)")
        }

        _ = try await engine.objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: true)
        let section = try await Self.cPlusPlusSection(on: engine)
        let claimedRecords = await section.claimedRecords()
        #expect(claimedRecords.count == 8)
        var claimingNames: Set<String> = []
        for record in claimedRecords {
            let cPlusPlusObject = try #require(await section.object(claiming: record), "no class claims \(record.name)")
            claimingNames.insert(cPlusPlusObject.name)
            let text = try #require(try await engine.interface(for: cPlusPlusObject, options: options)).interfaceString.string
            let dataMemberLines = try #require(Self.dataMemberLines(ofCPlusPlusPage: text), "\(cPlusPlusObject.name) prints no data members")
            let cMemberLines = try #require(cMemberLinesByRecord[record])
            #expect(!dataMemberLines.isEmpty, "\(record.name)")
            #expect(dataMemberLines == cMemberLines, "\(record.name)")
            // The standalone maps say where they come from; the merged classes do not.
            let isKnownFromEncodingsOnly = text.contains("\n// Known only from Objective-C type encodings: no symbol or run-time type information of the image names it, and an encoding records no namespace.\n")
            if record.name.hasPrefix("map<") {
                #expect(isKnownFromEncodingsOnly, "\(record.name)")
                #expect(text.contains("\nclass \(record.name) {\n\(Self.dataMembersTitle)\n"), "\(record.name)")
            } else if ["_NUIGridArrangement", "nui_size_cache"].contains(record.name) {
                #expect(!isKnownFromEncodingsOnly, "\(record.name)")
            }
        }

        // A class claiming no record prints no data members.
        let objects = CPlusPlusSectionTests.flattened(try await engine.objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: true))
        let unclaimingClass = try #require(objects.values.first { $0.kind == .cPlusPlus(.class) && !claimingNames.contains($0.name) })
        let unclaimingText = try #require(try await engine.interface(for: unclaimingClass, options: options)).interfaceString.string
        #expect(!unclaimingText.contains("Data members"), "\(unclaimingClass.name)")
    }

    // MARK: - When the claim happens

    @Test("a C++ section built before the image's Objective-C section claims the records once the image is listed")
    func aSectionBuiltForABaseLookupAdoptsWhenItsImageIsListed() async throws {
        let engine = try await Self.makeEngine("base-lookup", buildsSections: false)
        defer { Task { await engine.stop() } }
        let canonicalPath = Self.canonicalPath(on: engine)
        // As a base lookup builds it for another image: the C++ section, and no
        // Objective-C section.
        let section = try await engine.cPlusPlusSectionFactory.section(for: canonicalPath).section
        #expect(await engine.objcSectionFactory.existingSection(for: canonicalPath) == nil)

        await engine.adoptEncodedRecordsIfPossible(forImageAt: Self.appSupportUIPath)
        #expect(!(await section.hasAdoptedEncodedRecords))
        #expect(await section.claimedRecords().isEmpty)
        // Claiming never builds the Objective-C section.
        #expect(await engine.objcSectionFactory.existingSection(for: canonicalPath) == nil)

        let objects = try await engine.objects(in: Self.appSupportUIPath, includesCPlusPlusObjects: true)
        #expect(await section.hasAdoptedEncodedRecords)
        #expect(Set(Self.cStructNames(in: objects)) == Self.appSupportUICStructNames)
        #expect(objects.contains { $0.kind == .cPlusPlus(.classTemplate) && $0.name == "map" })
    }
}
#endif
