import TypeRelationships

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
