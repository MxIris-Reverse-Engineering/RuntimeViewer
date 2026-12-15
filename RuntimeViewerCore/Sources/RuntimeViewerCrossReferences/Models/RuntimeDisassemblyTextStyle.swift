import Foundation
import RuntimeViewerCore

/// How a disassembly's text is laid out, one of the two styles of
/// swift-disassembler's annotated disassembly
/// (`FunctionDisassembly.AnnotatedTextStyle`). The raw values are the wire
/// form.
public enum RuntimeDisassemblyTextStyle: String, Codable, Sendable, Hashable {
    /// Every line starts with its instruction's address; the mnemonic, the
    /// operands and the comment start in aligned columns, and the operands
    /// are Capstone's, unchanged.
    case aligned
    /// Every line starts with its instruction's offset into the function
    /// (`+0x1c`), one space between the fields. A branch to an instruction
    /// of the function goes to that offset, a target outside it keeps its
    /// address, and a message send's comment names the method alone. Every
    /// name the aligned style prints is still there.
    case compact
}
