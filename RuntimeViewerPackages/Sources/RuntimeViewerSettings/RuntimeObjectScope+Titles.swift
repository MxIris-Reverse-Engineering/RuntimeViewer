import RuntimeViewerCore

// What the scope popover and Settings › Filter Scope call each item.

extension RuntimeObjectScope.Property {
    /// The row's title.
    public var title: String {
        switch self {
        case .generic: "Generic"
        case .specialized: "Specialized"
        case .objcImplementation: "@objc @implementation"
        case .bridgedSwiftClass: "Bridged Swift Class"
        case .bridgedSwiftProtocol: "Bridged Swift Protocol"
        case .swiftDefined: "Defined in Swift"
        case .localType: "Local"
        case .positionNamedLocalType: "Position-Named Local"
        case .notExported: "Not Exported"
        case .cImported: "Imported from C"
        }
    }

    /// What the row selects, shown over its title.
    public var explanation: String {
        switch self {
        case .generic:
            "Generic types"
        case .specialized:
            "Generic types specialized with concrete type arguments"
        case .objcImplementation:
            "Objective-C classes implemented in Swift through @objc @implementation, and the Swift extensions implementing them"
        case .bridgedSwiftClass:
            "Swift classes the Objective-C runtime also lists, both as Objective-C classes and as Swift classes"
        case .bridgedSwiftProtocol:
            "@objc protocols defined in Swift, both as Objective-C protocols and as Swift protocols"
        case .swiftDefined:
            "Objective-C classes and protocols defined in Swift; their Swift entries are not included"
        case .localType:
            "Swift types declared in a function or closure"
        case .positionNamedLocalType:
            "Local types whose function or closure the binary does not name; their names carry the address of the anonymous context around them"
        case .notExported:
            "Swift types and protocols, and Objective-C classes, their image does not export; extensions, categories, and declarations whose export cannot be judged, are not included"
        case .cImported:
            "Swift types imported from C and Objective-C headers: structs, enums and Core Foundation types; the image's own extensions and conformances of them are listed separately and are not included"
        }
    }
}

extension RuntimeObjectScope.PropertyState {
    /// The segment's title.
    public var title: String {
        switch self {
        case .any: "Any"
        case .only: "Only"
        case .exclude: "Exclude"
        }
    }
}

extension RuntimeObjectKind {
    /// The kind's name under its language group's title, without the language
    /// ("Class", not "Swift Class").
    public var scopeTitle: String {
        switch self {
        case .c(.struct): "Struct"
        case .c(.union): "Union"
        case .objc(.type(.class)): "Class"
        case .objc(.type(.protocol)): "Protocol"
        case .objc(.category(.class)): "Class Category"
        case .objc(.category(.protocol)): "Protocol Category"
        case .swift(.type(let kind)): kind.scopeTitle
        case .swift(.extension(let kind)): "\(kind.scopeTitle) Extension"
        case .swift(.conformance(let kind)): "\(kind.scopeTitle) Conformance"
        case .cPlusPlus(.class): "Class"
        // Never drawn: class template nodes have no checkbox
        // (`RuntimeObjectScope.allRepresentableKinds`).
        case .cPlusPlus(.classTemplate): "Class Template"
        case .cPlusPlus(.namespace): "Namespace"
        }
    }
}

extension RuntimeObjectKind.Swift.Kind {
    fileprivate var scopeTitle: String {
        switch self {
        case .enum: "Enum"
        case .struct: "Struct"
        case .class: "Class"
        case .protocol: "Protocol"
        case .typeAlias: "TypeAlias"
        }
    }
}
