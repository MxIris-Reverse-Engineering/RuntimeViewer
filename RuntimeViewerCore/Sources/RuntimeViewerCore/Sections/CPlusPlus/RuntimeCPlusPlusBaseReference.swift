import Foundation

/// A base of a C++ class, as far as following it needs: its name, the
/// mangling its typeinfo goes by, whether the class's own image defines it,
/// and the target image path / bundle identifier when already resolved.
struct RuntimeCPlusPlusBaseReference: Hashable, Sendable {
    var qualifiedName: String
    var mangledTypeName: String
    var isInSameImage: Bool
    var installName: String? = nil
}
