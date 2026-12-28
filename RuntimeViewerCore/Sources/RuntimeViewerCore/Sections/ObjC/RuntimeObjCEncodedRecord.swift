import Foundation

/// A struct or union an image's Objective-C type encodings define, as the
/// image's C++ section claims it: the encodings do not tell C from C++, so a
/// C++ class an instance variable, a property or a method passes around shows
/// up among the C structs and unions (proposal `cplusplus-records-from-objc-encodings`).
struct RuntimeObjCEncodedRecord: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case `struct`
        case union
    }

    /// The tag as the encodings spell it, template arguments included.
    let name: String
    let kind: Kind
    /// The encodings alone show a C++ record
    /// (`ObjCInterfaceIndexer.isCPlusPlusStruct(named:)`): a tag with template
    /// arguments, or a virtual table pointer field, in it or anywhere below
    /// it. `false` says nothing about the language.
    let isCPlusPlusByEncoding: Bool

    /// The kind of object the C list makes of it.
    var cObjectKind: RuntimeObjectKind {
        kind == .struct ? .c(.struct) : .c(.union)
    }
}
