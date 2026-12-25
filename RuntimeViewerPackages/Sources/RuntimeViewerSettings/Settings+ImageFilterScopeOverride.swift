import Foundation
import RuntimeViewerCore

extension Settings {
    /// The Filter Scope items one image of one engine sets for itself (proposal
    /// `filter-scope-global`).
    ///
    /// Every item it does not hold follows `FilterScopeSettings.global`, changes to it included. An
    /// item is taken only while its value differs from the global one, so an override never starts
    /// out holding an item that changes nothing, and one left with no item is removed.
    ///
    /// The values are stored themselves, unlike `ImageGenerationOptionsOverride`'s, which lie in a
    /// whole set of options beside the names of those that count: a `RuntimeObjectScope` stores no
    /// `.any`, so it could not tell a property overridden to Any from one that is not overridden.
    ///
    /// Written by hand rather than with MetaCodable so that a stored kind, property or state this
    /// release does not know is dropped instead of failing the whole override.
    public struct ImageFilterScopeOverride: Codable, Hashable, Sendable, Identifiable {
        /// The engine's key (`Settings.Indexing.EngineReference.key(for:)`) and the names it carried
        /// when the override last changed, for Settings › Filter Scope to show while the engine is
        /// not connected.
        public var engine: Indexing.EngineReference

        /// The image's path as the sidebar's image tree spells it (`RuntimeImageNode.path`). Only the
        /// sidebar looks an override up, always by that spelling.
        public var imagePath: String

        /// The kinds the image overrides, and whether it lists each.
        public internal(set) var kindInclusions: [RuntimeObjectKind: Bool]

        /// The properties the image overrides. `.any` is a value like the others here: it lifts a
        /// global constraint.
        public internal(set) var propertyStates: [RuntimeObjectScope.Property: RuntimeObjectScope.PropertyState]

        public init(
            engine: Indexing.EngineReference,
            imagePath: String,
            kindInclusions: [RuntimeObjectKind: Bool] = [:],
            propertyStates: [RuntimeObjectScope.Property: RuntimeObjectScope.PropertyState] = [:]
        ) {
            self.engine = engine
            self.imagePath = imagePath
            self.kindInclusions = kindInclusions
            self.propertyStates = propertyStates
        }

        public var id: String { engine.key + "\u{0}" + imagePath }

        /// The last path component of ``imagePath``, as a list names the image.
        public var imageName: String {
            (imagePath as NSString).lastPathComponent
        }

        /// The items the image overrides.
        public var overriddenItems: Set<RuntimeObjectScope.Item> {
            Set(kindInclusions.keys.map(RuntimeObjectScope.Item.kind))
                .union(propertyStates.keys.map(RuntimeObjectScope.Item.property))
        }

        var isEmpty: Bool {
            kindInclusions.isEmpty && propertyStates.isEmpty
        }

        private enum CodingKeys: String, CodingKey {
            case engine
            case imagePath
            case includedKinds
            case excludedKinds
            case propertyStates
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            engine = try container.decodeIfPresent(Indexing.EngineReference.self, forKey: .engine) ?? Indexing.EngineReference()
            imagePath = try container.decodeIfPresent(String.self, forKey: .imagePath) ?? ""
            kindInclusions = [:]
            for (key, isIncluded) in [(CodingKeys.includedKinds, true), (CodingKeys.excludedKinds, false)] {
                let storedKinds = try container.decodeIfPresent([RuntimeObjectScope.LenientlyDecodedKind].self, forKey: key) ?? []
                for kind in storedKinds.compactMap(\.kind) {
                    kindInclusions[kind] = isIncluded
                }
            }
            propertyStates = [:]
            for (propertyName, stateName) in try container.decodeIfPresent([String: String].self, forKey: .propertyStates) ?? [:] {
                guard let property = RuntimeObjectScope.Property(rawValue: propertyName),
                      let state = RuntimeObjectScope.PropertyState(rawValue: stateName)
                else { continue }
                propertyStates[property] = state
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(engine, forKey: .engine)
            try container.encode(imagePath, forKey: .imagePath)
            for (key, isIncluded) in [(CodingKeys.includedKinds, true), (CodingKeys.excludedKinds, false)] {
                // Sorted, so the same override always writes the same text.
                let kinds = kindInclusions.filter { $0.value == isIncluded }.keys.sorted()
                if !kinds.isEmpty {
                    try container.encode(kinds, forKey: key)
                }
            }
            if !propertyStates.isEmpty {
                try container.encode(
                    Dictionary(uniqueKeysWithValues: propertyStates.map { ($0.key.rawValue, $0.value.rawValue) }),
                    forKey: .propertyStates
                )
            }
        }
    }
}

extension Settings.ImageFilterScopeOverride {
    /// One row of what Settings › Filter Scope lists of an override.
    public enum Entry: Hashable, Sendable {
        /// Every kind of a language group, all overridden to one value.
        case group(RuntimeObjectScope.KindGroup, isIncluded: Bool)
        case kind(RuntimeObjectKind, isIncluded: Bool)
        case property(RuntimeObjectScope.Property, RuntimeObjectScope.PropertyState)

        public var title: String {
            switch self {
            case .group(let group, _): group.title
            case .kind(let kind, _): "\(RuntimeObjectScope.KindGroup.of(kind).title) \(kind.scopeTitle)"
            case .property(let property, _): property.title
            }
        }

        /// The value the image has instead of the global one.
        public var displayValue: String {
            switch self {
            case .group(_, let isIncluded), .kind(_, let isIncluded): isIncluded ? "Shown" : "Hidden"
            case .property(_, let state): state.title
            }
        }

        /// The items the row stands for, which reverting it reverts.
        public var items: Set<RuntimeObjectScope.Item> {
            switch self {
            case .group(let group, _): Set(group.kinds.map { .kind($0) })
            case .kind(let kind, _): [.kind(kind)]
            case .property(let property, _): [.property(property)]
            }
        }
    }

    /// The override as Settings lists it, in the scope popover's order: a language group whose kinds
    /// are all overridden to one value is one row, every other item a row of its own.
    public var entries: [Entry] {
        var entries: [Entry] = []
        for group in RuntimeObjectScope.KindGroup.allCases {
            let inclusions = group.kinds.compactMap { kindInclusions[$0] }
            if inclusions.count == group.kinds.count, let isIncluded = inclusions.first, Set(inclusions).count == 1 {
                entries.append(.group(group, isIncluded: isIncluded))
                continue
            }
            for kind in group.kinds {
                guard let isIncluded = kindInclusions[kind] else { continue }
                entries.append(.kind(kind, isIncluded: isIncluded))
            }
        }
        for property in RuntimeObjectScope.Property.allCases {
            guard let state = propertyStates[property] else { continue }
            entries.append(.property(property, state))
        }
        return entries
    }
}
