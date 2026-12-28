import RuntimeViewerCore
import Testing
@testable import RuntimeViewerCrossReferences

/// The rows of the member list that stand for no accessor of a property.
/// Compiled in every build, as `MemberAddressMatching` is; the rest of its
/// rules are in `CrossReferenceMatchingTests`, which needs the analysis.
@Suite("Member address matching")
struct MemberAddressMatchingTests {
    private func matches(_ kind: String, of name: String, memberKind: RuntimeMemberKind, isStatic: Bool = false) -> Bool {
        let object = RuntimeObject(name: "4Demo5OwnerC", displayName: "Demo.Owner", kind: .swift(.type(.class)), imagePath: "/Demo", children: [])
        return MemberAddressMatching.matches(
            RuntimeMemberAddress(name: name, kind: kind, symbolName: "", address: "0x1000"),
            RuntimeMemberReference(object: object, name: name, kind: memberKind, isStatic: isStatic)
        )
    }

    /// A property can carry the name in backticks.
    @Test("a deinit's rows are no accessors of a property", arguments: ["deinit", "destructor"])
    func deinitializerIsNoVariable(kind: String) {
        #expect(!matches(kind, of: "deinit", memberKind: .swiftVariable))
        #expect(matches("getter", of: "deinit", memberKind: .swiftVariable))
    }

    @Test("a static property's storage is no code")
    func storageIsNoAccessor() {
        #expect(!matches("static storage", of: "shared", memberKind: .swiftVariable, isStatic: true))
        #expect(matches("static getter", of: "shared", memberKind: .swiftVariable, isStatic: true))
        #expect(!matches("static subscript.storage", of: "subscript", memberKind: .swiftSubscript, isStatic: true))
    }

    @Test("a target named after a row takes the member the row belongs to, and none for a deinit")
    func rowKindsSpellMembers() throws {
        #expect(RuntimeCrossReferenceTargetResolution.memberKind(ofRowKind: "deinit") == nil)
        #expect(RuntimeCrossReferenceTargetResolution.memberKind(ofRowKind: "destructor") == nil)
        let storage = try #require(RuntimeCrossReferenceTargetResolution.memberKind(ofRowKind: "static storage"))
        #expect(storage.0 == .swiftVariable && storage.isStatic)
    }
}
