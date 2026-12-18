
import Foundation
import RuntimeViewerCore
import RuntimeViewerArchitectures

public final class InspectorRelationshipsCellViewModel: NSObject, @unchecked Sendable {
    public let runtimeObject: RuntimeObject

    public let appearance: RuntimeObjectCellAppearance

    /// Never told anything: the appearance is fixed at `init`.
    public var appearanceObserver = RuntimeObjectCellAppearanceObserver()

    public init(runtimeObject: RuntimeObject) {
        self.runtimeObject = runtimeObject
        self.appearance = .inspectorRow(for: runtimeObject)
        super.init()
    }
}

extension InspectorRelationshipsCellViewModel: Differentiable {
    public var differenceIdentifier: RuntimeObjectKey { runtimeObject.key }

    public func isContentEqual(to source: InspectorRelationshipsCellViewModel) -> Bool {
        runtimeObject.hasSameContent(as: source.runtimeObject)
    }
}

extension InspectorRelationshipsCellViewModel: RuntimeObjectCellDisplayable {}
