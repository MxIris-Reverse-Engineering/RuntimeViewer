import Foundation
import Testing
import UIFoundationSettings

@testable import RuntimeViewerSettings

/// A settings file this build cannot read is kept, not written over (CA.38 of the 2026-12-04
/// codebase audit). The store goes on with the default settings when its file does not decode, and
/// the app saves them as it quits (`flushSynchronously()`): over the file, which held the only copy
/// of the user's settings. The store's own promise for a failed load is that the stored data is left
/// untouched, and from UIFoundation 0.54.0 on it saves nothing until it is told to go on, which moving
/// the file aside has to do.
@Suite("Unreadable settings file")
@MainActor
struct SettingsUnreadableFileTests {
    @Test("an unreadable settings file is kept beside the defaults saved after it")
    func unreadableSettingsFileIsKept() throws {
        let fixture = try Fixture()
        let unreadableContents = Data(#"{"general": not settings"#.utf8)
        try unreadableContents.write(to: fixture.settingsFileURL)
        let settingsAccess = fixture.settingsAccess()

        settingsAccess.loadSynchronously()
        settingsAccess.flushSynchronously()

        let keptFileURLs = try fixture.filesBesideTheSettingsFile()
        #expect(keptFileURLs.count == 1, "the unreadable file was not kept: \(keptFileURLs.map(\.lastPathComponent))")
        #expect(try keptFileURLs.first.map { try Data(contentsOf: $0) } == unreadableContents)
        #expect(throws: Never.self) {
            try JSONDecoder().decode(Settings.self, from: Data(contentsOf: fixture.settingsFileURL))
        }
    }

    @Test("a readable settings file is not kept aside")
    func readableSettingsFileIsNotKeptAside() throws {
        let fixture = try Fixture()
        let storedSettings = Settings()
        storedSettings.general.showsWelcomeWindowAtLaunch.toggle()
        try JSONEncoder().encode(storedSettings).write(to: fixture.settingsFileURL)
        let settingsAccess = fixture.settingsAccess()

        settingsAccess.loadSynchronously()
        settingsAccess.flushSynchronously()

        #expect(try fixture.filesBesideTheSettingsFile().isEmpty)
        #expect(settingsAccess.general.showsWelcomeWindowAtLaunch == storedSettings.general.showsWelcomeWindowAtLaunch)
    }

    /// A settings file in a directory of the test's own, and user defaults of its own for the
    /// migrations; a debounce far longer than the test, so nothing is written but an explicit flush.
    private final class Fixture {
        let directoryURL: URL
        let settingsFileURL: URL
        let legacyUserDefaultsSuiteName = "RuntimeViewerSettingsTests.UnreadableFile.\(UUID().uuidString)"
        let legacyUserDefaults: UserDefaults

        init() throws {
            directoryURL = FileManager.default.temporaryDirectory
                .appending(path: "SettingsUnreadableFileTests-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            settingsFileURL = directoryURL.appending(path: "settings.json")
            legacyUserDefaults = UserDefaults(suiteName: legacyUserDefaultsSuiteName)!
        }

        deinit {
            try? FileManager.default.removeItem(at: directoryURL)
            legacyUserDefaults.removePersistentDomain(forName: legacyUserDefaultsSuiteName)
        }

        @MainActor
        func settingsAccess() -> SettingsAccess {
            let store = SettingsStore(
                defaultValue: Settings(),
                storage: FileSystemSettingsStorage(fileURL: settingsFileURL),
                autoSaveDelay: .seconds(60)
            )
            return SettingsAccess(store: store, legacyUserDefaults: legacyUserDefaults, settingsFileURL: settingsFileURL)
        }

        /// Every file in the directory but the settings file itself.
        func filesBesideTheSettingsFile() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent != settingsFileURL.lastPathComponent }
        }
    }
}
