import Foundation
import Testing

@testable import RuntimeViewerSettings

/// Settings › Indexing's Keep Indexes of Dependencies (proposal `corpus-first-search-indexing`):
/// off unless the user turns it on, and off for a settings file written before the switch existed.
/// It lives inside `indexing`, which `Settings.accessPersistedValues()` already reads, so the file
/// keeps the top-level keys it had.
@Suite("Keep Indexes of Dependencies setting")
struct KeepIndexesOfDependenciesSettingTests {
    @Test("the switch is off by default")
    func keepsDependencyIndexesDefaultsToOff() {
        #expect(!Settings.Indexing.default.keepsDependencyIndexes)
        #expect(!Settings().indexing.keepsDependencyIndexes)
    }

    @Test("settings saved before the switch existed read it as off")
    func settingsWithoutTheKeyDecodeAsOff() throws {
        let indexingSavedBeforeTheSwitch = Data(
            #"{"isEnabled": true, "maxConcurrency": 2, "heuristic": {"isEnabled": true, "depth": 5}}"#.utf8
        )
        let indexing = try JSONDecoder().decode(Settings.Indexing.self, from: indexingSavedBeforeTheSwitch)
        #expect(!indexing.keepsDependencyIndexes)
        #expect(indexing.isEnabled, "the stored values around it are kept")
        #expect(indexing.heuristic.depth == 5, "the stored values around it are kept")

        let settingsSavedBeforeTheSwitch = Data(#"{"indexing": {"isEnabled": true}}"#.utf8)
        let settings = try JSONDecoder().decode(Settings.self, from: settingsSavedBeforeTheSwitch)
        #expect(!settings.indexing.keepsDependencyIndexes)
    }

    @Test("the switch turned on is saved and read back on")
    func keepsDependencyIndexesRoundTripsThroughTheSettingsFile() throws {
        var indexing = Settings.Indexing.default
        indexing.keepsDependencyIndexes = true

        let decodedIndexing = try JSONDecoder().decode(Settings.Indexing.self, from: JSONEncoder().encode(indexing))

        #expect(decodedIndexing.keepsDependencyIndexes)
    }
}
