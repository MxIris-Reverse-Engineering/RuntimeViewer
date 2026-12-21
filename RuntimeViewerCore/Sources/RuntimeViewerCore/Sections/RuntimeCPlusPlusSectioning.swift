import Foundation
import Semantic

/// A class in another C++ section whose direct base is declared outside its own image.
struct RuntimeCPlusPlusExternalDerivedClass: Sendable, Hashable {
    let object: RuntimeObject
    let baseInstallName: String?
}

/// What the engine asks an image's C++ section.
protocol RuntimeCPlusPlusSectioning: Actor {
    nonisolated var imagePath: String { get }

    /// The image's C++ classes and namespaces, nested ones as children.
    func allObjects() -> [RuntimeObject]

    /// The class or namespace named `qualifiedName` — the global namespace's
    /// object too — anywhere in the tree; `nil` when the image has none.
    func object(named qualifiedName: String) -> RuntimeObject?

    /// The mangled type name of a base of one of the image's classes, by the
    /// base's qualified name: how a jump to a base in another image starts.
    func mangledTypeName(ofBaseNamed qualifiedName: String) -> String?

    /// The target image path or bundle identifier recorded for a base in
    /// another image (e.g. `"com.apple.kernel"`), if already known.
    func definingImagePath(ofBaseNamed qualifiedName: String) -> String?

    /// `object` printed as a pseudo-header (`CPlusPlusInterfacePrinter`).
    ///
    /// `dataMembers` are the fields of the encoded record a class claimed
    /// (``encodedRecord(ofClassNamed:)``), as the image's Objective-C section
    /// prints them (`RuntimeObjCSectioning.dataMembers(of:using:transformer:)`),
    /// which the engine asks for because this section holds no Objective-C
    /// section; `nil` prints none. A class known from encodings only says so,
    /// and one that claimed a union is declared `union`, either way.
    func interface(for object: RuntimeObject, options: RuntimeObjectInterface.GenerationOptions, dataMembers: SemanticString?) throws -> RuntimeObjectInterface

    /// The primary base of the class named `qualifiedName`: the first direct
    /// base that is not virtual and sits at offset zero. `nil` for a class
    /// without one, and for anything that is not a class with run-time type
    /// information.
    func primaryBase(ofClassNamed qualifiedName: String) -> RuntimeCPlusPlusBaseReference?

    /// The classes of the image deriving directly from the class `object`
    /// names.
    func derivedClasses(of object: RuntimeObject) -> [RuntimeObject]

    /// Classes of this image whose direct base list references an external
    /// (`otherImage`) class named `qualifiedName`, along with the base's
    /// recorded defining image path or bundle identifier when known. Same-image
    /// bases are excluded so private same-named classes in another image never
    /// leak across images.
    func externalDirectDerivedClasses(ofClassNamed qualifiedName: String) -> [RuntimeCPlusPlusExternalDerivedClass]

    /// Runtime addresses of the vtable slots and symbol-table members of a C++
    /// class or namespace, optionally filtered by `memberName`.
    func memberAddresses(for object: RuntimeObject, memberName: String?) -> [RuntimeMemberAddress]

    // MARK: - Records of Objective-C type encodings

    /// Whether the section has claimed its image's encoded records
    /// (``adoptEncodedRecords(_:)``).
    var hasAdoptedEncodedRecords: Bool { get }

    /// Claims those of `records` — the structs and unions of the image's
    /// Objective-C type encodings — that are C++ (`CPlusPlusEncodedRecordClaim`):
    /// merged into the one class of their name, or listed as classes of their
    /// own at the top of the tree, which ``allObjects()`` and
    /// ``object(named:)`` show from then on. A second call does nothing.
    func adoptEncodedRecords(_ records: [RuntimeObjCEncodedRecord])

    /// The records the section claimed: what the C list leaves out. Empty
    /// before ``adoptEncodedRecords(_:)``.
    func claimedRecords() -> Set<RuntimeObjCEncodedRecord>

    /// The record the class `qualifiedName` names prints the data members of;
    /// `nil` for a class that claimed none.
    func encodedRecord(ofClassNamed qualifiedName: String) -> RuntimeObjCEncodedRecord?

    /// The class that claimed `record`; `nil` for a record not claimed.
    func object(claiming record: RuntimeObjCEncodedRecord) -> RuntimeObject?

    /// The one class of the image whose last name component is `component`,
    /// compared as the claim compares names
    /// (`CPlusPlusEncodedRecordClaim.comparableName(_:)`); `nil` for none or
    /// several. Classes known from encodings only are not asked.
    func uniqueClass(withComponent component: String) -> RuntimeObject?
}
