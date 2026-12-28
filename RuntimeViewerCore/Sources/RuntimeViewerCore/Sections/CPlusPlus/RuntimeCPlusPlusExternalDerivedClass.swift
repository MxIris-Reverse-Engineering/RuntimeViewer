import Foundation

/// A class in another C++ section whose direct base is declared outside its own image.
struct RuntimeCPlusPlusExternalDerivedClass: Sendable, Hashable {
    let object: RuntimeObject
    let baseInstallName: String?
}
