import Foundation
import Testing
@testable import RuntimeViewerCore

// MARK: - Fixtures

protocol MemberAddressRowProtocolFixture {
    func required()
    func defaulted()
}

extension MemberAddressRowProtocolFixture {
    func defaulted() { required() }
    func onlyInAnExtension() { required() }
}

class MemberAddressRowClassFixture {
    nonisolated(unsafe) static var storedStatic = 1
    static var computedStatic: Int { 2 }

    var computed: Int {
        get { storage }
        set { storage = newValue }
    }

    private var storage: Int

    init(seed: Int) { storage = seed }

    deinit { print(storage) }

    subscript(offset: Int) -> Int {
        get { storage + offset }
        set { storage = newValue - offset }
    }

    func method() {}

    static func make() -> MemberAddressRowClassFixture { MemberAddressRowClassFixture(seed: 3) }
}

extension MemberAddressRowClassFixture: MemberAddressRowProtocolFixture {
    func required() {}
}

extension MemberAddressRowClassFixture: CustomStringConvertible {
    var description: String { "\(storage)" }
}

// MARK: - Tests

/// The rows `RuntimeSwiftSection.memberAddresses(for:memberName:)` gives for a
/// type and a protocol this test bundle declares. Which members there are is
/// MachOSwiftSection's answer; the kind strings are this package's own, on the
/// wire and matched as text by the cross references (`MemberAddressMatching`).
@Suite("Swift member address rows")
struct SwiftMemberAddressRowTests {
    private static func rows(ofDeclarationNamed name: String, memberName: String? = nil) async throws -> [RuntimeMemberAddress] {
        var information = Dl_info()
        try #require(dladdr(#dsohandle, &information) != 0)
        let path = String(cString: try #require(information.dli_fname))
        let section = try await RuntimeSwiftSectionFactory().section(for: path).section
        let object = try #require(try await section.allObjects().first { $0.displayName.hasSuffix(name) })
        return try await section.memberAddresses(for: object, memberName: memberName)
    }

    private static func kindsByName(_ rows: [RuntimeMemberAddress]) -> [String: Set<String>] {
        Dictionary(grouping: rows, by: \.name).mapValues { Set($0.map(\.kind)) }
    }

    @Test("each function behind a member has a row of its own kind")
    func kinds() async throws {
        let rows = try await Self.rows(ofDeclarationNamed: "MemberAddressRowClassFixture")
        let kindsByName = Self.kindsByName(rows)
        #expect(kindsByName["method"] == ["func"])
        #expect(kindsByName["make"] == ["static func"])
        #expect(kindsByName["init"] == ["allocator"])
        #expect(kindsByName["deinit"] == ["deinit", "destructor"])
        #expect(kindsByName["computed"]?.isSuperset(of: ["getter", "setter"]) == true)
        #expect(kindsByName["computedStatic"] == ["static getter"])
        #expect(kindsByName["storedStatic"]?.contains("static storage") == true)
        #expect(kindsByName["subscript"]?.isSuperset(of: ["subscript.getter", "subscript.setter"]) == true)
        #expect(rows.allSatisfy { $0.address.hasPrefix("0x") && !$0.symbolName.isEmpty })
    }

    @Test("a type's rows hold its extensions' and conformances' members")
    func typeRowsHoldItsExtensions() async throws {
        let names = Set(try await Self.rows(ofDeclarationNamed: "MemberAddressRowClassFixture").map(\.name))
        #expect(names.isSuperset(of: ["required", "description"]))
    }

    /// A requirement has a row only where the image names its record, as one
    /// built with library evolution does.
    @Test("a protocol's rows hold its default implementations")
    func protocolRowsHoldItsDefaults() async throws {
        let names = Set(try await Self.rows(ofDeclarationNamed: "MemberAddressRowProtocolFixture").map(\.name))
        #expect(names == ["defaulted", "onlyInAnExtension"])
    }

    @Test("a member name picks its rows, whatever its case, an initializer's by the name init")
    func memberNameFilter() async throws {
        let computedRows = try await Self.rows(ofDeclarationNamed: "MemberAddressRowClassFixture", memberName: "COMPUTEDSTATIC")
        #expect(!computedRows.isEmpty && computedRows.allSatisfy { $0.name == "computedStatic" })
        let initializerRows = try await Self.rows(ofDeclarationNamed: "MemberAddressRowClassFixture", memberName: "init")
        #expect(initializerRows.map(\.kind).contains("allocator"))
        #expect(initializerRows.allSatisfy { $0.name.contains("init") })
    }
}
