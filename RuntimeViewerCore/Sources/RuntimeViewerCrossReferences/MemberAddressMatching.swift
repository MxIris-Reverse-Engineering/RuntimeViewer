import Foundation
import FoundationToolbox
import MachO
import RuntimeViewerCore

/// Picks a member's rows out of `RuntimeEngine.memberAddresses(for:memberName:)`,
/// which matches names loosely — it serves a search box.
///
/// Outside `Analysis/` because it needs nothing of the analysis: the spanning
/// callers command, compiled in every build, picks a member's functions with it.
enum MemberAddressMatching {
    static func matches(_ memberAddress: RuntimeMemberAddress, _ member: RuntimeMemberReference) -> Bool {
        guard !isProtocolRequirement(memberAddress) else { return false }
        let kind = memberAddress.kind
        switch member.kind {
        case .objcMethod:
            return memberAddress.name == member.name && kind == (member.isStatic ? "class method" : "method")
        case .objcProperty:
            return memberAddress.name == member.name && kind.hasPrefix(member.isStatic ? "class property " : "property ")
        case .swiftFunction:
            return memberAddress.name == member.name && kind == (member.isStatic ? "static func" : "func")
        case .swiftInitializer:
            // Every initializer is named `init`; its rows are told apart from
            // other members' by the kind.
            return kind == "init" || kind == "allocator"
        case .swiftVariable:
            let (isStatic, accessor) = split(kind)
            return memberAddress.name == member.name && isStatic == member.isStatic
                && !nonAccessorKinds.contains(accessor) && !accessor.hasPrefix("subscript.")
        case .swiftSubscript:
            let (isStatic, accessor) = split(kind)
            return isStatic == member.isStatic && accessor.hasPrefix("subscript.") && accessor != "subscript.storage"
        case .objcIvar, .swiftField, .swiftEnumCase:
            // Storage, not code.
            return false
        }
    }

    /// The kinds of row that name no accessor of a property: functions, a
    /// `deinit`'s two, and `storage`, where a static property's value lies.
    private static let nonAccessorKinds: Set<Substring> = ["func", "init", "allocator", "deinit", "destructor", "storage"]

    /// Whether the row is a protocol's requirement, whose address is that of
    /// its record in the protocol's descriptor: the symbol there is the one a
    /// method descriptor has (`…Tq`). A default implementation of it has a row
    /// of its own.
    private static func isProtocolRequirement(_ memberAddress: RuntimeMemberAddress) -> Bool {
        memberAddress.symbolName.hasSuffix("Tq")
    }

    /// The unslid address a row prints as hexadecimal.
    static func address(of memberAddress: RuntimeMemberAddress) -> UInt64? {
        var digits = Substring(memberAddress.address)
        if digits.hasPrefix("0x") || digits.hasPrefix("0X") { digits = digits.dropFirst(2) }
        return UInt64(digits, radix: 16)
    }

    private static func split(_ kind: String) -> (isStatic: Bool, rest: Substring) {
        kind.hasPrefix("static ") ? (true, kind.dropFirst("static ".count)) : (false, Substring(kind))
    }
}
