import Foundation
import Testing
@testable import RuntimeViewerCore

/// Which of an image's encoded records its C++ section claims, and where each
/// goes (proposal `cplusplus-records-from-objc-encodings`, step 3): the rules
/// on made-up trees, and what a real image's Objective-C section hands them.
@Suite("C++ claim of encoded records")
struct CPlusPlusEncodedRecordClaimTests {
    private typealias Scope = CPlusPlusObjectTreeBuilder.Scope

    private static let imagePath = "/System/Library/PrivateFrameworks/Example.framework/Versions/A/Example"

    private static func scope(_ path: [String], _ kind: Scope.Kind, baseName: String? = nil, children: [Scope] = []) -> Scope {
        Scope(path: path, baseName: baseName ?? path.last ?? "", kind: kind, hasMembers: { true }, children: children)
    }

    /// The tree `CPlusPlusObjectTreeBuilder` makes of `scopes` at global scope
    /// and of `classPaths`, classes with run-time type information.
    private static func tree(_ scopes: [Scope], classPaths: [[String]] = []) -> [RuntimeObject] {
        CPlusPlusObjectTreeBuilder(imagePath: imagePath).objects(
            globalScope: Scope(path: [], baseName: "", kind: .namespace, hasMembers: { false }, children: scopes),
            classes: classPaths.map { CPlusPlusObjectTreeBuilder.ClassName(path: $0, baseName: $0.last ?? "") }
        )
    }

    private static func record(_ name: String, _ kind: RuntimeObjCEncodedRecord.Kind = .struct, isCPlusPlus: Bool) -> RuntimeObjCEncodedRecord {
        RuntimeObjCEncodedRecord(name: name, kind: kind, isCPlusPlusByEncoding: isCPlusPlus)
    }

    private static func claim(_ records: [RuntimeObjCEncodedRecord], in objects: [RuntimeObject]) -> CPlusPlusEncodedRecordClaim {
        CPlusPlusEncodedRecordClaim(records: records, objects: objects, imagePath: imagePath)
    }

    /// Every object below `objects`, keyed by name.
    private static func flattened(_ objects: [RuntimeObject]) -> [String: RuntimeObject] {
        var result: [String: RuntimeObject] = [:]
        func visit(_ object: RuntimeObject) {
            result[object.name] = object
            object.children.forEach(visit)
        }
        objects.forEach(visit)
        return result
    }

    /// Whether the two trees have the same objects, with the same names and
    /// children, all the way down.
    private static func areIdentical(_ leftObjects: [RuntimeObject], _ rightObjects: [RuntimeObject]) -> Bool {
        leftObjects.count == rightObjects.count && zip(leftObjects, rightObjects).allSatisfy { leftObject, rightObject in
            leftObject.hasSameContent(as: rightObject) && areIdentical(leftObject.children, rightObject.children)
        }
    }

    // MARK: - Merging

    @Test("a record naming one class merges into it and adds no object")
    func aRecordNamingOneClassMergesIntoIt() {
        let objects = Self.tree([
            Self.scope(["_NUIGridArrangement"], .type),
            Self.scope(["nui"], .namespace, children: [Self.scope(["nui", "Widget"], .type)]),
        ])
        let gridArrangement = Self.record("_NUIGridArrangement", isCPlusPlus: true)
        let widget = Self.record("Widget", isCPlusPlus: true)
        let claim = Self.claim([gridArrangement, widget], in: objects)

        #expect(Self.areIdentical(claim.objects, objects))
        #expect(claim.recordsByClassName == ["_NUIGridArrangement": gridArrangement, "nui::Widget": widget])
        #expect(claim.claimedRecords == [gridArrangement, widget])
        #expect(claim.standaloneClassNames.isEmpty)
    }

    @Test("a record whose encodings look like C merges into the one class of its name too")
    func aCRecordNamingOneClassMergesToo() {
        let objects = Self.tree([Self.scope(["nui_size_cache"], .type)])
        let sizeCache = Self.record("nui_size_cache", isCPlusPlus: false)
        let claim = Self.claim([sizeCache], in: objects)

        #expect(Self.areIdentical(claim.objects, objects))
        #expect(claim.recordsByClassName == ["nui_size_cache": sizeCache])
        #expect(claim.claimedRecords == [sizeCache])
    }

    @Test("a record naming several classes stands alone only when its encodings are C++")
    func aRecordNamingSeveralClassesStandsAloneOnlyWhenItsEncodingIsCPlusPlus() throws {
        let objects = Self.tree([
            Self.scope(["first"], .namespace, children: [Self.scope(["first", "Cell"], .type)]),
            Self.scope(["second"], .namespace, children: [Self.scope(["second", "Cell"], .type)]),
        ])

        let cPlusPlusCell = Self.record("Cell", isCPlusPlus: true)
        let standalone = Self.claim([cPlusPlusCell], in: objects)
        let standaloneCell = try #require(standalone.objects.first { $0.name == "Cell" })
        #expect(standaloneCell.kind == .cPlusPlus(.class))
        #expect(standaloneCell.displayName == "Cell")
        #expect(standaloneCell.imagePath == Self.imagePath)
        #expect(standalone.recordsByClassName == ["Cell": cPlusPlusCell])
        #expect(standalone.claimedRecords == [cPlusPlusCell])
        #expect(standalone.standaloneClassNames == ["Cell"])
        // Neither class is guessed at.
        #expect(Self.flattened(standalone.objects)["first::Cell"]?.children.isEmpty == true)
        #expect(standalone.recordsByClassName["first::Cell"] == nil)
        #expect(standalone.recordsByClassName["second::Cell"] == nil)

        let cCell = Self.record("Cell", isCPlusPlus: false)
        let left = Self.claim([cCell], in: objects)
        #expect(Self.areIdentical(left.objects, objects))
        #expect(left.claimedRecords.isEmpty)
        #expect(left.recordsByClassName.isEmpty)
        #expect(left.uniqueClassName(withComponent: "Cell") == nil)
    }

    @Test("names compare without white space and without libc++'s inline namespace")
    func namesCompareWithoutWhiteSpaceAndTheLibcxxInlineNamespace() {
        #expect(CPlusPlusEncodedRecordClaim.comparableName("vector<CALayer *, std::allocator<CALayer *>>") == "vector<CALayer*,std::allocator<CALayer*>>")
        #expect(CPlusPlusEncodedRecordClaim.comparableName("vector<CALayer*, std::__1::allocator<CALayer*>>") == "vector<CALayer*,std::allocator<CALayer*>>")

        let specialization = "vector<CALayer*, std::__1::allocator<CALayer*>>"
        let objects = Self.tree([
            Self.scope(["std"], .namespace, children: [
                Self.scope(["std", "__1"], .namespace, children: [
                    Self.scope(["std", "__1", specialization], .type, baseName: "vector"),
                ]),
            ]),
        ])
        let layers = Self.record("vector<CALayer *, std::allocator<CALayer *>>", isCPlusPlus: true)
        let claim = Self.claim([layers], in: objects)

        #expect(claim.recordsByClassName == ["std::__1::\(specialization)": layers])
        #expect(claim.standaloneClassNames.isEmpty)
        #expect(Self.areIdentical(claim.objects, objects))
        #expect(claim.uniqueClassName(withComponent: "vector<CALayer *, std::allocator<CALayer *>>") == "std::__1::\(specialization)")
    }

    // MARK: - Standalone records

    private static let mapOfDouble = "map<NSView *, double, std::less<NSView *>, std::allocator<std::pair<NSView *const, double>>>"

    private static let mapOfRanges = "map<NSView *, const std::pair<_NSRange, _NSRange>, std::less<NSView *>, std::allocator<std::pair<NSView *const, const std::pair<_NSRange, _NSRange>>>>"

    @Test("standalone specializations gather under their template at the top of the tree")
    func standaloneSpecializationsGatherUnderTheirTemplateAtTheTop() throws {
        let objects = Self.tree([Self.scope(["nui"], .namespace, children: [Self.scope(["nui", "Widget"], .type)])])
        let claim = Self.claim([
            Self.record(Self.mapOfDouble, isCPlusPlus: true),
            Self.record(Self.mapOfRanges, isCPlusPlus: true),
            Self.record("_NUIBoxArrangement", isCPlusPlus: true),
        ], in: objects)

        let template = try #require(claim.objects.first { $0.name == "map" })
        #expect(template.kind == .cPlusPlus(.classTemplate))
        #expect(template.displayName == "map")
        #expect(template.children.map(\.name) == [Self.mapOfRanges, Self.mapOfDouble].sorted())
        #expect(template.children.allSatisfy { $0.kind == .cPlusPlus(.class) && $0.displayName == $0.name })
        // Classes, then template nodes, then namespaces, as the tree sorts them.
        #expect(claim.objects.map(\.name) == ["_NUIBoxArrangement", "map", "nui"])
        #expect(claim.standaloneClassNames == [Self.mapOfDouble, Self.mapOfRanges, "_NUIBoxArrangement"])
        #expect(Set(claim.recordsByClassName.keys) == claim.standaloneClassNames)
    }

    @Test("a standalone specialization joins the template node already at the top")
    func aStandaloneSpecializationJoinsTheTemplateNodeAlreadyAtTheTop() throws {
        let objects = Self.tree([Self.scope(["Box<int>"], .type, baseName: "Box")])
        let claim = Self.claim([Self.record("Box<char>", isCPlusPlus: true)], in: objects)

        #expect(claim.objects.map(\.name) == ["Box"])
        let template = try #require(claim.objects.first)
        #expect(template.kind == .cPlusPlus(.classTemplate))
        #expect(template.children.map(\.name) == ["Box<char>", "Box<int>"])
    }

    @Test("no template node is made when an object at the top has the template's name")
    func noTemplateNodeWhenATopLevelSiblingHasItsName() {
        let objects = Self.tree([Self.scope(["map"], .namespace)])
        let claim = Self.claim([Self.record(Self.mapOfDouble, isCPlusPlus: true)], in: objects)

        #expect(claim.objects.map(\.name) == [Self.mapOfDouble, "map"])
        #expect(claim.objects.first?.kind == .cPlusPlus(.class))
        #expect(!claim.objects.contains { $0.kind == .cPlusPlus(.classTemplate) })
        #expect(claim.standaloneClassNames == [Self.mapOfDouble])
    }

    @Test("a standalone record whose name an object at the top already has is not claimed")
    func aStandaloneRecordWhoseNameIsTakenIsNotClaimed() {
        // `Cell` names two classes, one of them at the top: listing the record
        // too would make two objects of one name.
        let objects = Self.tree([
            Self.scope(["Cell"], .type),
            Self.scope(["nui"], .namespace, children: [Self.scope(["nui", "Cell"], .type)]),
        ])
        let cell = Self.record("Cell", isCPlusPlus: true)
        let claim = Self.claim([cell], in: objects)

        #expect(Self.areIdentical(claim.objects, objects))
        #expect(claim.claimedRecords.isEmpty)
        #expect(claim.standaloneClassNames.isEmpty)
    }

    @Test("a record whose encodings look like C and that names no class is not claimed")
    func aCRecordWithNoNamesakeIsNotClaimed() {
        let objects = Self.tree([Self.scope(["_NUIGridArrangement"], .type)])
        let claim = Self.claim([Self.record("CGRect", isCPlusPlus: false), Self.record("_NSRange", .union, isCPlusPlus: false)], in: objects)

        #expect(Self.areIdentical(claim.objects, objects))
        #expect(claim.claimedRecords.isEmpty)
        #expect(claim.recordsByClassName.isEmpty)
        #expect(claim.standaloneClassNames.isEmpty)
    }

    // MARK: - The Objective-C section's records

    #if os(macOS)
    private static let appSupportUIPath = "/System/Library/PrivateFrameworks/AppSupportUI.framework/Versions/A/AppSupportUI"

    /// The structs of AppSupportUI's type encodings on macOS 27.2, as
    /// MachOObjCSection's `CPlusPlusRecordTests` judges them.
    private static let appSupportUICPlusPlusStructNames: Set<String> = [
        "_NUIBoxArrangement",
        "_NUIFlowArrangement",
        "_NUIGridArrangement",
        "map<NSView *, _NUIContainerViewArrangedSubview, std::less<NSView *>, std::allocator<std::pair<NSView *const, _NUIContainerViewArrangedSubview>>>",
        mapOfRanges,
        mapOfDouble,
        "vector<CALayer *, std::allocator<CALayer *>>",
    ]

    private static let appSupportUICStructNames: Set<String> = [
        "nui_size_cache", "CGPoint", "CGRect", "CGSize", "NSEdgeInsets", "NUIDirectionalEdgeInsets", "_NSRange",
    ]

    @Test("the Objective-C section's records carry the encodings' judgment, in the C list's order")
    func encodedRecordsCarryTheEncodingsJudgment() async throws {
        // The section reads the image out of this process, which does not
        // link AppSupportUI.
        try #require(dlopen(Self.appSupportUIPath, RTLD_LAZY) != nil, "AppSupportUI could not be loaded into the test process")
        let section = try await RuntimeObjCSectionFactory().section(for: Self.appSupportUIPath).section
        let records = section.encodedRecords()

        let structs = records.filter { $0.kind == .struct }
        #expect(Set(structs.filter(\.isCPlusPlusByEncoding).map(\.name)) == Self.appSupportUICPlusPlusStructNames)
        #expect(Set(structs.filter { !$0.isCPlusPlusByEncoding }.map(\.name)) == Self.appSupportUICStructNames)
        #expect(records.filter { $0.kind == .union }.allSatisfy { !$0.isCPlusPlusByEncoding })

        let cObjects = try await section.allObjects().filter { $0.kind == .c(.struct) || $0.kind == .c(.union) }
        #expect(records.map(\.name) == cObjects.map(\.name))
        #expect(records.map(\.cObjectKind) == cObjects.map(\.kind))
    }
    #endif
}
