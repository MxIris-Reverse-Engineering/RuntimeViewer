#if SwiftDisassembler
import CrossReferenceAnalysis

extension RuntimeFunctionRow {
    /// `displayName` is the function's, already spelled when a filter read
    /// it; `nil` spells it here.
    init(_ function: CodeFunction, imagePath: String, displayName: String? = nil, context: UnnamedFunctionContext?) {
        let nameSource: String? = switch function.name {
        case .symbol?: "symbol"
        case .objectiveCMethod?: "objc"
        case .swiftMetadata?: "swift"
        case .swiftRuntimeHelper?: "shape"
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
#endif
