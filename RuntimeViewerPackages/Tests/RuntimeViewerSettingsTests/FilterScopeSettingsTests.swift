import Foundation
import RuntimeViewerCore
import Testing

@testable import RuntimeViewerSettings

/// How the scope an image's list is filtered by comes out of the global one and the image's override
/// (proposal `filter-scope-global`).
@Suite("Filter Scope settings")
struct FilterScopeSettingsTests {
    private static let engine = Settings.Indexing.EngineReference(key: "scope:local", name: "My Mac", hostName: "Mac")
    private static let otherEngine = Settings.Indexing.EngineReference(key: "process:Finder", name: "Finder", hostName: "Mac")
    private static let imagePath = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
    private static let otherImagePath = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"

    private static let swiftClass = RuntimeObjectKind.swift(.type(.class))
    private static let swiftClassExtension = RuntimeObjectKind.swift(.extension(.class))
    private static let cStruct = RuntimeObjectKind.c(.struct)
    private static let cUnion = RuntimeObjectKind.c(.union)

    /// The settings with a global scope that leaves out C and what is not exported.
    private static var settingsWithGlobalScope: Settings.FilterScopeSettings {
        var settings = Settings.FilterScopeSettings()
        settings.global.toggleGroup(.c)
        settings.global[.notExported] = .exclude
        return settings
    }

    // MARK: - Effective scope

    @Test("an image without an override follows the global scope")
    func imageWithoutOverrideFollowsGlobal() {
        let settings = Self.settingsWithGlobalScope

        #expect(settings.effectiveScope(forImageAt: Self.imagePath, engineKey: Self.engine.key) == settings.global)
    }

    @Test("the global scope lists everything until it is set")
    func globalScopeStartsInactive() {
        #expect(!Settings.FilterScopeSettings().global.isActive)
    }

    @Test("an overridden item has the image's value, and every other item follows the global scope")
    func overriddenItemsKeepTheImagesValue() {
        var settings = Self.settingsWithGlobalScope
        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { scope in
            scope.toggleKind(Self.swiftClassExtension)
            scope[.generic] = .only
        }

        settings.global.toggleGroup(.cPlusPlus)
        settings.global[.notExported] = .any
        settings.global[.cImported] = .exclude

        let effectiveScope = settings.effectiveScope(forImageAt: Self.imagePath, engineKey: Self.engine.key)
        #expect(!effectiveScope.includes(Self.swiftClassExtension))
        #expect(effectiveScope[.generic] == .only)
        #expect(!effectiveScope.includes(.cPlusPlus(.class)), "a kind the image does not override did not follow")
        #expect(effectiveScope[.notExported] == .any, "a property the image does not override did not follow")
        #expect(effectiveScope[.cImported] == .exclude)
        #expect(effectiveScope.includes(Self.swiftClass))
    }

    @Test("an image lifts a global constraint with Any and with a kind listed again")
    func imageIsWiderThanTheGlobalScope() {
        var settings = Self.settingsWithGlobalScope
        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { scope in
            scope[.notExported] = .any
            scope.toggleGroup(.c)
        }

        #expect(settings.effectiveScope(forImageAt: Self.imagePath, engineKey: Self.engine.key) == RuntimeObjectScope())
        #expect(settings.imageOverrides.first?.overriddenItems == [.property(.notExported), .kind(Self.cStruct), .kind(Self.cUnion)])
    }

    @Test("an override is the image's on its engine, and no other's")
    func overrideBelongsToOneImageOfOneEngine() {
        var settings = Settings.FilterScopeSettings()
        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { $0[.generic] = .only }

        #expect(settings.effectiveScope(forImageAt: Self.otherImagePath, engineKey: Self.engine.key) == RuntimeObjectScope())
        #expect(settings.effectiveScope(forImageAt: Self.imagePath, engineKey: Self.otherEngine.key) == RuntimeObjectScope())
    }

    @Test("a global scope and an override that leave no kind between them list every kind, and a kind can be unticked from there")
    func noKindLeftListsEveryKind() {
        var settings = Settings.FilterScopeSettings()
        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { $0.toggleGroup(.swift) }
        settings.global.toggleGroup(.c)
        settings.global.toggleGroup(.cPlusPlus)
        settings.global.toggleGroup(.objectiveC)

        #expect(!settings.effectiveScope(forImageAt: Self.imagePath, engineKey: Self.engine.key).isActive)

        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { $0.toggleKind(Self.swiftClass) }

        let effectiveScope = settings.effectiveScope(forImageAt: Self.imagePath, engineKey: Self.engine.key)
        #expect(effectiveScope.includedKinds == RuntimeObjectScope.allRepresentableKinds.subtracting([Self.swiftClass]))
    }

    // MARK: - Changing an override

    @Test("setting an item to the global value again takes its override away, and the last one the image's")
    func globalValueRemovesTheOverride() {
        var settings = Self.settingsWithGlobalScope
        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { scope in
            scope[.notExported] = .any
            scope.toggleKind(Self.swiftClass)
        }

        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { $0.toggleKind(Self.swiftClass) }
        #expect(settings.imageOverrides.map(\.overriddenItems) == [[.property(.notExported)]])

        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { $0[.notExported] = .exclude }
        #expect(settings.imageOverrides.isEmpty)
    }

    @Test("a change that changes nothing records nothing")
    func unchangedScopeRecordsNothing() {
        var settings = Self.settingsWithGlobalScope

        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { $0[.notExported] = .exclude }

        #expect(settings.imageOverrides.isEmpty)
    }

    @Test("an override stays when the global scope comes to the same value")
    func overrideOutlivesAnEqualGlobalValue() {
        var settings = Settings.FilterScopeSettings()
        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { $0[.cImported] = .exclude }

        settings.global[.cImported] = .exclude
        #expect(settings.imageOverrides.map(\.overriddenItems) == [[.property(.cImported)]])

        settings.global[.cImported] = .any
        #expect(settings.effectiveScope(forImageAt: Self.imagePath, engineKey: Self.engine.key)[.cImported] == .exclude)
    }

    @Test("an override takes the engine's current names")
    func overrideTakesTheEnginesCurrentNames() {
        var settings = Settings.FilterScopeSettings()
        settings.updateOverride(forImageAt: Self.imagePath, engine: Settings.Indexing.EngineReference(key: Self.engine.key, name: "Old", hostName: "Old")) { $0[.generic] = .only }

        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { $0[.specialized] = .only }

        #expect(settings.imageOverrides.map(\.engine) == [Self.engine])
    }

    @Test("reverting a group's kinds leaves the image's other items")
    func revertingAGroupLeavesTheRest() {
        var settings = Settings.FilterScopeSettings()
        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { scope in
            scope.toggleGroup(.c)
            scope.toggleKind(Self.swiftClass)
            scope[.generic] = .only
        }

        settings.revert([.kind(Self.cStruct), .kind(Self.cUnion)], forImageAt: Self.imagePath, engineKey: Self.engine.key)

        #expect(settings.imageOverrides.first?.overriddenItems == [.kind(Self.swiftClass), .property(.generic)])
        #expect(settings.effectiveScope(forImageAt: Self.imagePath, engineKey: Self.engine.key).includes(Self.cStruct))
    }

    @Test("removing an override leaves the other images'")
    func removingAnOverrideLeavesTheOthers() {
        var settings = Settings.FilterScopeSettings()
        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { $0[.generic] = .only }
        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.otherEngine) { $0[.generic] = .only }
        settings.updateOverride(forImageAt: Self.otherImagePath, engine: Self.engine) { $0[.generic] = .only }

        settings.removeOverride(forImageAt: Self.imagePath, engineKey: Self.engine.key)

        #expect(settings.imageOverrides.map(\.id).count == 2)
        #expect(settings.override(forImageAt: Self.imagePath, engineKey: Self.engine.key) == nil)
    }

    // MARK: - Listing

    @Test("a language group overridden to one value is one entry, and a mixed one an entry for each kind")
    func entriesGatherAWholeGroup() {
        let override = Settings.ImageFilterScopeOverride(
            engine: Self.engine,
            imagePath: Self.imagePath,
            kindInclusions: [Self.cStruct: false, Self.cUnion: false, Self.swiftClassExtension: false, Self.swiftClass: true],
            propertyStates: [.notExported: .any, .generic: .only]
        )

        #expect(override.entries == [
            .group(.c, isIncluded: false),
            .kind(Self.swiftClass, isIncluded: true),
            .kind(Self.swiftClassExtension, isIncluded: false),
            .property(.generic, .only),
            .property(.notExported, .any),
        ])
        #expect(override.entries.map(\.title) == ["C", "Swift Class", "Swift Class Extension", "Generic", "Not Exported"])
        #expect(override.entries.map(\.displayValue) == ["Hidden", "Shown", "Hidden", "Only", "Any"])
        #expect(override.entries.reduce(into: Set<RuntimeObjectScope.Item>()) { $0.formUnion($1.items) } == override.overriddenItems)
    }

    @Test("a group whose kinds are overridden to different values is not gathered")
    func entriesKeepAMixedGroupApart() {
        let override = Settings.ImageFilterScopeOverride(engine: Self.engine, imagePath: Self.imagePath, kindInclusions: [Self.cStruct: false, Self.cUnion: true])

        #expect(override.entries == [.kind(Self.cStruct, isIncluded: false), .kind(Self.cUnion, isIncluded: true)])
    }

    // MARK: - Storage

    @Test("the settings come back from their stored form unchanged, Any included")
    func settingsRoundTrip() throws {
        var settings = Self.settingsWithGlobalScope
        settings.updateOverride(forImageAt: Self.imagePath, engine: Self.engine) { scope in
            scope[.notExported] = .any
            scope.toggleKind(Self.cStruct)
            scope.toggleKind(Self.swiftClass)
        }

        let decodedSettings = try JSONDecoder().decode(Settings.FilterScopeSettings.self, from: JSONEncoder().encode(settings))

        #expect(decodedSettings == settings)
        #expect(decodedSettings.imageOverrides.first?.propertyStates == [.notExported: .any])
    }

    @Test("a kind, a property or a state this release does not know costs only that item")
    func unknownItemsCostOnlyThemselves() throws {
        let unionKind = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode([Self.cUnion])) as? [Any])
        let storedObject: [String: Any] = [
            "engine": ["key": Self.engine.key],
            "imagePath": Self.imagePath,
            "excludedKinds": unionKind + [["kindFromALaterRelease": [String: Any]()]],
            "propertyStates": [
                "notExported": "any",
                "propertyFromALaterRelease": "only",
                "generic": "stateFromALaterRelease",
            ],
        ]

        let override = try JSONDecoder().decode(Settings.ImageFilterScopeOverride.self, from: JSONSerialization.data(withJSONObject: storedObject))

        #expect(override.overriddenItems == [.kind(Self.cUnion), .property(.notExported)])
    }
}
