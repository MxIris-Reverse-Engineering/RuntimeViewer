import Foundation
import MetaCodable

/// The Generation Options of the C++ pseudo-headers `CPlusPlusInterfacePrinter` prints. The data
/// members a class takes from its image's Objective-C type encodings are printed by the image's
/// Objective-C section and follow `ObjCGenerationOptions`.
@Codable
@MemberInit
public struct CPlusPlusGenerationOptions: Sendable, Equatable, Hashable {
    /// Print the address of each function, virtual function and variable after its declaration, and
    /// those of a class's typeinfo, metaclass and vtable in its header comment. Slot numbers, and
    /// what a slot overrides or inherits, print either way. Off in options saved before it existed,
    /// when `ObjCGenerationOptions.addMethodIMPAddressComments` decided it.
    @Default(false)
    public var printMemberAddress: Bool

    public static let `default` = Self()
}
