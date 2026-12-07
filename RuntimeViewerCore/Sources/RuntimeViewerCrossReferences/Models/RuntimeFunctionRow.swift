import Foundation
import CrossReferenceAnalysis

/// One function of an image as the function list, a disassembly's heading,
/// the command line's `--json` and the MCP tools report it: flat, every
/// address a hexadecimal string, like ``RuntimeCrossReferenceRow``.
///
/// The one place these field names are spelled. The names and the context
/// are MachOSwiftSection's spelling — the one `swift-section functions` and
/// the annotated disassembly print — so a Swift name is demangled with its
/// module and a C symbol keeps its leading underscore.
public struct RuntimeFunctionRow: Hashable, Codable, Sendable {
    /// A function a context names: where it starts and what names it.
    public struct Mention: Hashable, Codable, Sendable {
        /// The function's first instruction, unslid.
        public let address: String
        /// Its display name; `nil` when nothing names it either.
        public let name: String?

        public init(address: String, name: String?) {
            self.address = address
            self.name = name
        }
    }

    /// Who calls a function nothing names, and where its address is taken —
    /// found in its own image alone, since a function nothing names is never
    /// exported.
    public struct Context: Hashable, Codable, Sendable {
        /// `only called from -[NSCache initWithName:]`, `address taken in
        /// -[NSOperation start]`, `no caller found`.
        public let summary: String
        /// The functions that call or tail-call it, in address order.
        public let callers: [Mention]
        /// The functions that build its address, in address order.
        public let addressTakers: [Mention]

        public init(summary: String, callers: [Mention], addressTakers: [Mention]) {
            self.summary = summary
            self.callers = callers
            self.addressTakers = addressTakers
        }
    }

    public let imagePath: String
    /// The image's file name without extension.
    public let imageName: String
    /// The first instruction, unslid.
    public let address: String
    /// Bytes up to the next function's start.
    public let size: Int
    /// The name as the image spells it: a symbol (`_CFRelease`, `_$s…`), a
    /// method as `-[Class selector]`, a Swift name rebuilt from metadata
    /// mangled (`$s…`, no underscore); `nil` when nothing names the function.
    public let name: String?
    /// Where the name came from: `symbol` (the symbol table or the export
    /// trie), `objc` (an Objective-C method list) or `swift` (Swift
    /// metadata); `nil` when nothing names the function.
    public let nameSource: String?
    /// The name as printed: a Swift name demangled; `nil` when nothing names
    /// the function.
    public let displayName: String?
    /// For a function nothing names, who calls it and where its address is
    /// taken — empty when nothing was found; `nil` for a named one.
    public let context: Context?

    public init(imagePath: String, address: String, size: Int, name: String?, nameSource: String?, displayName: String?, context: Context?) {
        self.imagePath = imagePath
        self.imageName = RuntimeCrossReferenceRow.imageName(ofPath: imagePath)
        self.address = address
        self.size = size
        self.name = name
        self.nameSource = nameSource
        self.displayName = displayName
        self.context = context
    }

    /// `displayName` is the function's, already spelled when a filter read
    /// it; `nil` spells it here.
    init(_ function: CodeFunction, imagePath: String, displayName: String? = nil, context: UnnamedFunctionContext?) {
        let nameSource: String? = switch function.name {
        case .symbol?: "symbol"
        case .objectiveCMethod?: "objc"
        case .swiftMetadata?: "swift"
        case nil: nil
        }
        self.init(
            imagePath: imagePath,
            address: RuntimeCrossReferenceRow.hexadecimal(function.location.address),
            size: function.size,
            name: function.name?.spelling,
            nameSource: nameSource,
            displayName: displayName ?? function.name?.displayName(),
            context: context.map { context in
                Context(
                    summary: context.summary(),
                    callers: context.callers.map(Mention.init),
                    addressTakers: context.addressTakers.map(Mention.init)
                )
            }
        )
    }
}

extension RuntimeFunctionRow.Mention {
    init(_ function: CodeFunction) {
        self.init(address: RuntimeCrossReferenceRow.hexadecimal(function.location.address), name: function.name?.displayName())
    }
}
