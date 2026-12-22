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

    /// Someone edits the file by hand and leaves it broken. The store reads the change back, cannot, and stops saving, so
    /// quitting would lose every change of the session and the next launch would start from the defaults.
    @Test("a settings file broken while the app runs is kept beside the settings saved over it")
    func settingsFileBrokenWhileRunningIsKept() throws {
        let fixture = try Fixture()
        try JSONEncoder().encode(Settings()).write(to: fixture.settingsFileURL)
        let settingsAccess = fixture.settingsAccess()
        settingsAccess.loadSynchronously()
        settingsAccess.general.showsWelcomeWindowAtLaunch.toggle()
        let changedValue = settingsAccess.general.showsWelcomeWindowAtLaunch
        let brokenContents = Data(#"{"general": {"showsWelcomeWindowAtLaunch": tru"#.utf8)
        try brokenContents.write(to: fixture.settingsFileURL)

        settingsAccess.flushSynchronously()

        let keptFileURLs = try fixture.filesBesideTheSettingsFile()
        #expect(keptFileURLs.count == 1, "the broken file was not kept: \(keptFileURLs.map(\.lastPathComponent))")
        #expect(try keptFileURLs.first.map { try Data(contentsOf: $0) } == brokenContents)
        let savedSettings = try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: fixture.settingsFileURL))
        #expect(savedSettings?.general.showsWelcomeWindowAtLaunch == changedValue, "the change of the session was not saved")
    }

    /// The directory cannot be written while the settings load, so the unreadable file stays where it is and nothing may
    /// be saved over it. By the time the app quits it can be.
    @Test("an unreadable settings file that could not be moved at launch is moved aside when the settings are flushed")
    func unreadableSettingsFileThatCouldNotBeMovedIsMovedOnFlush() throws {
        let fixture = try Fixture()
        let unreadableContents = Data(#"{"general": not settings"#.utf8)
        try unreadableContents.write(to: fixture.settingsFileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: fixture.directoryURL.path)
        let settingsAccess = fixture.settingsAccess()
        settingsAccess.loadSynchronously()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.directoryURL.path)
        #expect(try fixture.filesBesideTheSettingsFile().isEmpty)
        #expect(try Data(contentsOf: fixture.settingsFileURL) == unreadableContents)

        settingsAccess.flushSynchronously()

        #expect(try fixture.filesBesideTheSettingsFile().first.map { try Data(contentsOf: $0) } == unreadableContents)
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
