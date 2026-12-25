import Foundation
import RuntimeViewerCore
import Testing
import UIFoundationSettings

@testable import RuntimeViewerSettings

/// The Filter Scope earlier builds kept for each image in a file of their own turns into the image's
/// override once (proposal `filter-scope-global`). Every case runs on a file and a user defaults
/// suite of its own, never the app's.
@Suite("Legacy Filter Scopes migration")
@MainActor
struct LegacyFilterScopesMigrationTests {
    private static let migrationFlagKey = "didMigrateLegacyFilterScopes"
    private static let localEngineKey = "scope:v1:local::"
    private static let libobjcPath = "/usr/lib/libobjc.A.dylib"
    private static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"

    /// A file and a user defaults suite that go away with the test.
    private final class LegacyStorage {
        let suiteName = "RuntimeViewerSettingsTests.LegacyFilterScopes.\(UUID().uuidString)"
        let userDefaults: UserDefaults
        let fileURL: URL

        init(storedObject: Any?) throws {
            userDefaults = UserDefaults(suiteName: suiteName)!
            fileURL = FileManager.default.temporaryDirectory.appending(path: "\(suiteName).json")
            if let storedObject {
                try JSONSerialization.data(withJSONObject: storedObject).write(to: fileURL)
            }
        }

        deinit {
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: fileURL)
        }

        @MainActor
        func settingsAccess(storing storedSettings: Settings? = nil) throws -> (SettingsAccess, InMemorySettingsStorage) {
            let storage = InMemorySettingsStorage()
            if let storedSettings {
                try storage.save(JSONEncoder().encode(storedSettings))
            }
            let store = SettingsStore(defaultValue: Settings(), storage: storage, autoSaveDelay: .seconds(60))
            return (SettingsAccess(store: store, legacyUserDefaults: userDefaults, legacyFilterScopesFileURL: fileURL), storage)
        }
    }

    /// What an earlier build stored for a scope.
    private static func storedObject(for scope: RuntimeObjectScope) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(scope))
    }

    private static var scopeWithoutCAndNotExported: RuntimeObjectScope {
        var scope = RuntimeObjectScope()
        scope.toggleGroup(.c)
        scope[.notExported] = .exclude
        return scope
    }

    @Test("each stored scope becomes an override that filters as it did, once, and the file stays")
    func storedScopesBecomeOverridesOnce() async throws {
        let legacyStorage = try LegacyStorage(storedObject: [
            Self.localEngineKey: [Self.libobjcPath: Self.storedObject(for: Self.scopeWithoutCAndNotExported)],
        ])
        defer { withExtendedLifetime(legacyStorage) {} }
        let (settingsAccess, storage) = try legacyStorage.settingsAccess()

        await settingsAccess.load()

        #expect(settingsAccess.filterScope.effectiveScope(forImageAt: Self.libobjcPath, engineKey: Self.localEngineKey) == Self.scopeWithoutCAndNotExported)
        #expect(!settingsAccess.filterScope.global.isActive)
        #expect(settingsAccess.filterScope.imageOverrides.map(\.engine.name) == ["My Mac"])
        #expect(FileManager.default.fileExists(atPath: legacyStorage.fileURL.path), "kept for a build from before")

        // A second launch after the user removed the override does not bring it back.
        settingsAccess.filterScope.removeOverride(forImageAt: Self.libobjcPath, engineKey: Self.localEngineKey)
        settingsAccess.flushSynchronously()
        let (relaunchedSettingsAccess, _) = try legacyStorage.settingsAccess(storing: storage.decodedSettings())
        await relaunchedSettingsAccess.load()
        #expect(relaunchedSettingsAccess.filterScope.imageOverrides.isEmpty)
    }

    @Test("a stored scope that does not decode costs its image, not the others")
    func undecodableScopeCostsItsImage() async throws {
        let legacyStorage = try LegacyStorage(storedObject: [
            Self.localEngineKey: [
                Self.libobjcPath: "not a scope",
                Self.foundationPath: Self.storedObject(for: Self.scopeWithoutCAndNotExported),
            ],
            "process:Finder": "not a dictionary of images",
        ])
        defer { withExtendedLifetime(legacyStorage) {} }
        let (settingsAccess, _) = try legacyStorage.settingsAccess()

        await settingsAccess.load()

        #expect(settingsAccess.filterScope.imageOverrides.map(\.imagePath) == [Self.foundationPath])
    }

    @Test("an image that has an override already keeps it")
    func existingOverrideStays() async throws {
        let legacyStorage = try LegacyStorage(storedObject: [
            Self.localEngineKey: [Self.libobjcPath: Self.storedObject(for: Self.scopeWithoutCAndNotExported)],
        ])
        let storedSettings = Settings()
        storedSettings.filterScope.updateOverride(forImageAt: Self.libobjcPath, engine: Settings.Indexing.EngineReference(key: Self.localEngineKey)) { $0[.generic] = .only }
        defer { withExtendedLifetime(legacyStorage) {} }
        let (settingsAccess, _) = try legacyStorage.settingsAccess(storing: storedSettings)

        await settingsAccess.load()

        #expect(settingsAccess.filterScope == storedSettings.filterScope)
    }

    @Test("nothing stored leaves the settings alone, and is not looked for again")
    func missingFileChangesNothing() async throws {
        let legacyStorage = try LegacyStorage(storedObject: nil)
        defer { withExtendedLifetime(legacyStorage) {} }
        let (settingsAccess, _) = try legacyStorage.settingsAccess()

        await settingsAccess.load()

        #expect(settingsAccess.filterScope == Settings.FilterScopeSettings())
        #expect(legacyStorage.userDefaults.bool(forKey: Self.migrationFlagKey))
    }

    @Test(
        "an engine is named after its key where the key tells, and not at all where it does not",
        arguments: [
            ("process:Finder", "Finder"),
            ("scope:v1:local::", "My Mac"),
            ("scope:v1:driverKitCache::", "My Mac (DriverKit)"),
            ("scope:v1:file::/tmp/Folder/Tool", "Tool"),
            ("scope:My Mac (Mac Catalyst)", ""),
            ("somethingElse", ""),
        ]
    )
    func engineIsNamedAfterItsKey(key: String, name: String) {
        #expect(Settings.Indexing.EngineReference(namedAfterKey: key) == Settings.Indexing.EngineReference(key: key, name: name, hostName: ""))
    }

    /// The acceptance check on a real file: set to a copy of one an earlier build wrote.
    @Test(
        "a file an earlier build wrote migrates",
        .enabled(if: ProcessInfo.processInfo.environment["RUNTIME_VIEWER_LEGACY_FILTER_SCOPES"] != nil, "set RUNTIME_VIEWER_LEGACY_FILTER_SCOPES to a copy of the file")
    )
    func fileOfAnEarlierBuildMigrates() async throws {
        let filePath = try #require(ProcessInfo.processInfo.environment["RUNTIME_VIEWER_LEGACY_FILTER_SCOPES"])
        let storedObject = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(filePath: filePath)))
        let storedImageCount = try #require(storedObject as? [String: [String: Any]]).values.reduce(0) { $0 + $1.count }
        let legacyStorage = try LegacyStorage(storedObject: storedObject)
        defer { withExtendedLifetime(legacyStorage) {} }
        let (settingsAccess, _) = try legacyStorage.settingsAccess()

        await settingsAccess.load()

        #expect(settingsAccess.filterScope.imageOverrides.count == storedImageCount)
        for override in settingsAccess.filterScope.imageOverrides {
            print("migrated \(override.engine.name) \(override.imageName): \(override.entries.map { "\($0.title) = \($0.displayValue)" })")
        }
    }
}
