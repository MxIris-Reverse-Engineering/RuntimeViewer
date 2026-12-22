#if SwiftDisassembler
import CrossReferenceAnalysis

extension ObjectiveCMethodName {
    /// Every Objective-C method `function` is, by its names: one, or several
    /// when identical code folding gave one body to several methods.
    static func all(of function: CodeFunction?) -> [ObjectiveCMethodName] {
        guard let function else { return [] }
        var names: [ObjectiveCMethodName] = []
        switch function.name {
        case .symbol(let symbol)?:
            if let name = ObjectiveCMethodName(symbol: symbol) { names.append(name) }
        case .objectiveCMethod(let className, let selector, let isClassMethod)?:
            names.append(ObjectiveCMethodName(className: className, selector: selector, isClassMethod: isClassMethod))
        case .swiftMetadata?, .swiftRuntimeHelper?, nil:
            break
        }
        names.append(contentsOf: function.foldedSymbolNames.compactMap(ObjectiveCMethodName.init(symbol:)))
        return names
    }
}
#endif
