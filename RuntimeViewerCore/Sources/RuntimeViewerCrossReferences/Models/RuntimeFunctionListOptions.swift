/// Which of an image's functions ``RuntimeEngine/functions(inImageAt:options:)``
/// lists.
public struct RuntimeFunctionListOptions: Hashable, Codable, Sendable {
    /// List only the functions nothing names — no symbol, no Objective-C
    /// method list, no Swift metadata — each with who calls it and where its
    /// address is taken.
    public var listsOnlyUnnamedFunctions: Bool
    /// When set, list only the named functions whose display name, as
    /// ``RuntimeFunctionRow/displayName`` prints it, contains these
    /// characters, case-sensitively. A function nothing names never matches.
    public var displayNameSubstring: String?
    /// List at most this many, the first in address order; the list is then
    /// incomplete.
    public var resultLimit: Int?

    public init(listsOnlyUnnamedFunctions: Bool = false, displayNameSubstring: String? = nil, resultLimit: Int? = nil) {
        self.listsOnlyUnnamedFunctions = listsOnlyUnnamedFunctions
        self.displayNameSubstring = displayNameSubstring
        self.resultLimit = resultLimit
    }
}
