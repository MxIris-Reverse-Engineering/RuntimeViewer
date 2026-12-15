/// One function's annotated disassembly, as
/// ``RuntimeEngine/disassembly(of:inImageAt:style:)`` returns it and the command
/// line and the MCP tools print it.
public struct RuntimeFunctionDisassembly: Hashable, Codable, Sendable {
    /// The function's heading: where it is, its size, what names it — and,
    /// for a function nothing names, who calls it and where its address is
    /// taken.
    public let function: RuntimeFunctionRow
    /// swift-disassembler's annotated text, the one `swift-disassembler
    /// disassemble` prints: a header line, then one line per instruction,
    /// Capstone's operands, addresses included, and a comment at the end
    /// of each line naming what a call or a branch reaches and every other
    /// address an instruction makes — laid out in the
    /// ``RuntimeDisassemblyTextStyle`` the request asked for.
    public let text: String

    public init(function: RuntimeFunctionRow, text: String) {
        self.function = function
        self.text = text
    }
}
