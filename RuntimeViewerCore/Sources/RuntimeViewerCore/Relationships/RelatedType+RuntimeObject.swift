import TypeRelationships

// `RuntimeObject.name` and `RelatedType.name` are the same string: the runtime
// name of an Objective-C type, the mangled name of a Swift one.

extension RelatedType {
    /// The type `object` stands for, to ask a relationship graph about; `nil`
    /// for an object with no place in a hierarchy: an extension, a category, a
    /// type alias, a C or C++ type.
    init?(_ object: RuntimeObject) {
        let kind: Kind
        switch object.kind {
        case .objc(.type(.class)): kind = .objcClass
        case .objc(.type(.protocol)): kind = .objcProtocol
        case .swift(.type(.class)): kind = .swiftClass
        case .swift(.type(.struct)): kind = .swiftStruct
        case .swift(.type(.enum)): kind = .swiftEnum
        case .swift(.type(.protocol)): kind = .swiftProtocol
        default: return nil
        }
        // The qualified name only answers for a type the graph does not know
        // by its name, as one another engine's images declare.
        self.init(kind: kind, name: object.name, qualifiedName: object.displayName, imagePath: object.imagePath)
    }
}

extension RuntimeRelationshipNode.TypeKind {
    /// `nil` for a struct or enum, which is neither.
    init?(of type: RelatedType) {
        switch type.kind {
        case .objcClass, .swiftClass: self = .class
        case .objcProtocol, .swiftProtocol: self = .protocol
        case .swiftStruct, .swiftEnum: return nil
        }
    }
}
