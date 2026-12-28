/// An image's functions, as ``RuntimeEngine/functions(inImageAt:options:)``
/// lists them.
public struct RuntimeFunctionList: Hashable, Codable, Sendable {
    /// In address order.
    public let functions: [RuntimeFunctionRow]
    /// How many functions the options matched, before
    /// ``RuntimeFunctionListOptions/resultLimit`` cut the list.
    public let matchedCount: Int
    /// `false` when ``RuntimeFunctionListOptions/resultLimit`` left functions
    /// out.
    public let isComplete: Bool

    public init(functions: [RuntimeFunctionRow], matchedCount: Int, isComplete: Bool) {
        self.functions = functions
        self.matchedCount = matchedCount
        self.isComplete = isComplete
    }
}
