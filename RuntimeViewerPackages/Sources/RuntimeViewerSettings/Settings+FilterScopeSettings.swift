import Foundation
import MetaCodable
import RuntimeViewerCore

extension Settings {
    /// The Filter Scope of the sidebar's object lists: the global one, and what each image of each
    /// engine overrides of it (proposal `filter-scope-global`).
    ///
    /// Settings › Filter Scope edits ``global`` and lists ``imageOverrides``; the scope popover of an
    /// image's list edits that image's override. A list is filtered by
    /// ``effectiveScope(forImageAt:engineKey:)``.
    ///
    /// Until this branch existed each image had a whole scope of its own in
    /// `AppStorage/runtimeObjectScopesByEngineAndImagePath.json`; `SettingsAccess` turns those into
    /// overrides once.
    @Codable
    @MemberInit
    public struct FilterScopeSettings: Hashable, Sendable {
        /// What every image's list is filtered by, unless the image overrides an item.
        @Default(RuntimeObjectScope())
        public var global: RuntimeObjectScope

        /// The images that override some of ``global``, at most one per engine and image.
        @Default([Settings.ImageFilterScopeOverride]())
        public var imageOverrides: [Settings.ImageFilterScopeOverride]

        /// Whether `SettingsAccess` has turned the scopes earlier builds kept into overrides. Kept
        /// here rather than in the user defaults: a Debug and a Debug-arm64e build share this file
        /// and not those, and a second migration would bring back overrides the user removed.
        @Default(false)
        public internal(set) var hasMigratedLegacyScopes: Bool

        public static let `default` = Self()

        /// The override of the image at `imagePath` of the engine with `engineKey`.
        public func override(forImageAt imagePath: String, engineKey: String) -> ImageFilterScopeOverride? {
            imageOverrides.first { $0.engine.key == engineKey && $0.imagePath == imagePath }
        }

        /// The scope the image's list is filtered by: ``global``, with the items its override holds
        /// replaced by the override's values.
        public func effectiveScope(forImageAt imagePath: String, engineKey: String) -> RuntimeObjectScope {
            guard let override = override(forImageAt: imagePath, engineKey: engineKey) else { return global }
            var propertyStates: [RuntimeObjectScope.Property: RuntimeObjectScope.PropertyState] = [:]
            for property in RuntimeObjectScope.Property.allCases {
                propertyStates[property] = override.propertyStates[property] ?? global[property]
            }
            return RuntimeObjectScope(listing: listedKinds(with: override), propertyStates: propertyStates)
        }

        /// Applies `body` to the image's effective scope and records each item it changed: as an
        /// override where the new value differs from ``global``, by removing the item's override
        /// where it is the global value again. An override left with no item is removed. The override
        /// takes `engine`'s current names.
        public mutating func updateOverride(
            forImageAt imagePath: String,
            engine: Indexing.EngineReference,
            _ body: (inout RuntimeObjectScope) -> Void
        ) {
            let previousScope = effectiveScope(forImageAt: imagePath, engineKey: engine.key)
            var updatedScope = previousScope
            body(&updatedScope)
            var override = override(forImageAt: imagePath, engineKey: engine.key)
                ?? ImageFilterScopeOverride(engine: engine, imagePath: imagePath)

            if updatedScope.includedKinds != previousScope.includedKinds {
                // Compared with what the global kinds and the override come to, not with the
                // previous scope: where those two leave no kind at all, the scope lists every kind,
                // and a kind unticked from there has to bring the others back.
                let previouslyListedKinds = listedKinds(with: override)
                for kind in RuntimeObjectScope.allRepresentableKinds {
                    let isIncluded = updatedScope.includes(kind)
                    guard isIncluded != previouslyListedKinds.contains(kind) else { continue }
                    override.kindInclusions[kind] = isIncluded == global.includes(kind) ? nil : isIncluded
                }
            }
            for property in RuntimeObjectScope.Property.allCases where updatedScope[property] != previousScope[property] {
                let state = updatedScope[property]
                override.propertyStates[property] = state == global[property] ? nil : state
            }

            override.engine = engine
            store(override)
        }

        /// Makes `items` of the image follow ``global`` again.
        public mutating func revert(_ items: Set<RuntimeObjectScope.Item>, forImageAt imagePath: String, engineKey: String) {
            guard var override = override(forImageAt: imagePath, engineKey: engineKey) else { return }
            for item in items {
                switch item {
                case .kind(let kind): override.kindInclusions[kind] = nil
                case .property(let property): override.propertyStates[property] = nil
                }
            }
            store(override)
        }

        /// Makes every item of the image follow ``global`` again.
        public mutating func removeOverride(forImageAt imagePath: String, engineKey: String) {
            imageOverrides.removeAll { $0.engine.key == engineKey && $0.imagePath == imagePath }
        }

        /// The kinds ``global`` lists, with those `override` holds put in or taken out. Empty where
        /// the two leave none, which a scope cannot say (`RuntimeObjectScope.init(listing:propertyStates:)`).
        private func listedKinds(with override: ImageFilterScopeOverride) -> Set<RuntimeObjectKind> {
            RuntimeObjectScope.allRepresentableKinds.filter { override.kindInclusions[$0] ?? global.includes($0) }
        }

        /// Puts `override` in place of the image's, where the image's was, or removes the image's
        /// when `override` overrides nothing.
        private mutating func store(_ override: ImageFilterScopeOverride) {
            let existingIndex = imageOverrides.firstIndex { $0.engine.key == override.engine.key && $0.imagePath == override.imagePath }
            switch (existingIndex, override.isEmpty) {
            case (let existingIndex?, true):
                imageOverrides.remove(at: existingIndex)
            case (let existingIndex?, false):
                if imageOverrides[existingIndex] != override {
                    imageOverrides[existingIndex] = override
                }
            case (nil, true):
                break
            case (nil, false):
                imageOverrides.append(override)
            }
        }
    }
}
