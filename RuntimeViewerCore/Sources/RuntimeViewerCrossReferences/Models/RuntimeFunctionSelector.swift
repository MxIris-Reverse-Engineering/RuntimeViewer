/// How ``RuntimeEngine/disassembly(of:inImageAt:)`` picks a function of an
/// image.
public enum RuntimeFunctionSelector: Hashable, Codable, Sendable {
    /// The function holding this unslid address — its first instruction or
    /// any later one.
    case address(UInt64)
    /// The function with this name: equal to it as the image spells it
    /// (`_CFRelease`, `$s…`, `-[NSOperation start]`) or as it prints
    /// demangled (`Foundation.Engine.reset()`), never only containing it.
    case name(String)
}
