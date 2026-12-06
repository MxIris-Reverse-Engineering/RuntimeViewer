/// One function's annotated disassembly, as
/// ``RuntimeEngine/disassembly(of:inImageAt:)`` returns it and the command
/// line and the MCP tools print it.
public struct RuntimeFunctionDisassembly: Hashable, Codable, Sendable {
    /// The function's heading: where it is, its size, what names it — and,
    /// for a function nothing names, who calls it and where its address is
    /// taken.
    public let function: RuntimeFunctionRow
    /// MachOSwiftSection's annotated text, the one `swift-section
    /// disassemble` prints: a header line, then one line per instruction,
    /// a call's or a branch's target replaced by a name and every other
    /// address an instruction makes explained at the end of its line.
    public let text: String

    public init(function: RuntimeFunctionRow, text: String) {
        self.function = function
        self.text = text
    }
}
