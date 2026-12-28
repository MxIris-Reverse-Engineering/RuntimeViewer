import TypeRelationships

/// The `RuntimeObject`s of the types a relationship graph answers with, each
/// built once by the section of the image declaring it.
///
/// One per query: a hierarchy names the same type many times over, as `NSObject`
/// under every protocol refining it, and each one costs a hop to a section.
struct RuntimeRelatedTypeObjects<Reading: RuntimeImageReading> {
    private let objcSectionFactory: RuntimeObjCSectionFactory<Reading>

    private let swiftSectionFactory: RuntimeSwiftSectionFactory<Reading>

    private var objectsByType: [RelatedType: RuntimeObject?] = [:]

    init(objcSectionFactory: RuntimeObjCSectionFactory<Reading>, swiftSectionFactory: RuntimeSwiftSectionFactory<Reading>) {
        self.objcSectionFactory = objcSectionFactory
        self.swiftSectionFactory = swiftSectionFactory
    }

    /// The object the sidebar of `type`'s image lists it under. `nil` when no
    /// indexed image declares the type, and when its image has lost its section
    /// since the graph was read.
    ///
    /// Going through the section of `type.imagePath` is what labels the object
    /// with the right image: a section stamps its own path onto what it builds.
    mutating func object(for type: RelatedType) async -> RuntimeObject? {
        if let object = objectsByType[type] { return object }
        let object = await makeObject(for: type)
        objectsByType.updateValue(object, forKey: type)
        return object
    }

    /// The objects of `types` as a list of relatives shows them: by display
    /// name, and without the types that have none.
    mutating func listedObjects(for types: [RelatedType]) async -> [RuntimeObject] {
        var objects: [RuntimeObject] = []
        objects.reserveCapacity(types.count)
        for type in types {
            guard let object = await object(for: type) else { continue }
            objects.append(object)
        }
        return objects.sorted { left, right in
            left.displayName.localizedCaseInsensitiveCompare(right.displayName) == .orderedAscending
        }
    }

    private func makeObject(for type: RelatedType) async -> RuntimeObject? {
        guard let imagePath = type.imagePath else { return nil }
        switch type.kind {
        case .objcClass:
            return await objcSectionFactory.existingSection(for: imagePath)?.makeRuntimeObject(forClassName: type.name)
        case .objcProtocol:
            return await objcSectionFactory.existingSection(for: imagePath)?.makeRuntimeObject(forProtocolName: type.name)
        case .swiftClass, .swiftStruct, .swiftEnum:
            return await swiftSectionFactory.existingSection(for: imagePath)?.makeRuntimeObject(forMangledTypeName: type.name)
        case .swiftProtocol:
            return await swiftSectionFactory.existingSection(for: imagePath)?.makeRuntimeObject(forMangledProtocolName: type.name)
        }
    }
}
