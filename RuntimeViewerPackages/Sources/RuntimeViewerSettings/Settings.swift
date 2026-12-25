import Foundation
import FoundationToolbox
import MetaCodable
import Observation
import UIFoundationSettings
import RuntimeViewerCore

@Observable
@Codable
@Loggable
public final class Settings {
    @Default(General.default)
    public var general: General = .init()

    @Default(Editor.default)
    public var editor: Editor = .init()

    @Default(Notifications.default)
    public var notifications: Notifications = .init()

    @Default(TransformerSettings.default)
    public var transformer: TransformerSettings = .init()

    /// The Generation Options, global and per image (proposal `generation-options-image-overrides`).
    @Default(GenerationOptionsSettings.default)
    public var generationOptions: GenerationOptionsSettings = .init()

    /// The sidebar's Filter Scope, global and per image (proposal `filter-scope-global`).
    @Default(FilterScopeSettings.default)
    public var filterScope: FilterScopeSettings = .init()

    @Default(MCP.default)
    public var mcp: MCP = .init()

    @Default(Indexing.default)
    public var indexing: Indexing = .init()

    @Default(Search.default)
    public var search: Search = .init()

    @Default(Update.default)
    public var update: Update = .init()

    @Default(Theme.default)
    public var theme: Theme = .init()

    @Default(Developer.default)
    public var developer: Developer = .init()

    @Default(File.default)
    public var file: File = .init()

    internal init() {}

    /// The directory under Application Support the application keeps its
    /// files in: `RuntimeViewer-Debug` for a Debug build, so a Debug app
    /// running beside the released one never shares a file with it. On iOS
    /// Application Support is inside the app's container, but the jailbroken
    /// variant may be installed without one, so the split matters there too.
    #if DEBUG
    public static let applicationDirectoryName = "RuntimeViewer-Debug"
    #else
    public static let applicationDirectoryName = "RuntimeViewer"
    #endif

    /// `~/Library/Application Support/<applicationDirectoryName>`.
    public static var applicationDirectoryURL: URL {
        URL.applicationSupportDirectory.appending(path: applicationDirectoryName, directoryHint: .isDirectory)
    }

    /// `~/Library/Application Support/<applicationDirectoryName>/settings.json`, the file ``store``
    /// keeps the settings in.
    public static var settingsFileURL: URL {
        applicationDirectoryURL.appending(path: "settings.json")
    }

    @MainActor
    public static let store = SettingsStore(
        defaultValue: Settings(),
        storage: FileSystemSettingsStorage(fileURL: settingsFileURL)
    )
}

extension Settings: PersistentSettings {
    /// Reads every encoded top-level property so `SettingsStore` can register
    /// one persistence observer without collapsing business observation onto a
    /// synthetic root value.
    @MainActor
    public func accessPersistedValues() {
        _ = general
        _ = editor
        _ = notifications
        _ = transformer
        _ = generationOptions
        _ = filterScope
        _ = mcp
        _ = indexing
        _ = search
        _ = update
        _ = theme
        _ = developer
        _ = file
    }
}

/// RuntimeViewer's dependency-injection boundary over the single settings
/// store owned by ``Settings``.
///
/// The dynamic-member surface preserves existing `settings.theme` call sites
/// while every read and write still reaches the current `@Observable Settings`
/// object owned by the store. Observation therefore retains the model's
/// top-level property granularity.
@MainActor
@Loggable
@dynamicMemberLookup
public final class SettingsAccess {
    fileprivate static let shared = SettingsAccess(
        store: Settings.store,
        settingsFileURL: Settings.settingsFileURL,
        legacyFilterScopesFileURL: URL.applicationSupportDirectory
            .appending(path: "AppStorage/runtimeObjectScopesByEngineAndImagePath.json")
    )

    private let store: SettingsStore<Settings>

    /// Where the one-shot migrations read what earlier builds kept in user defaults, and record
    /// that they ran: the standard defaults, or a suite of a test's own.
    private let legacyUserDefaults: UserDefaults

    /// The file `store` keeps the settings in, which a load that cannot read it moves aside; `nil`
    /// for a store that keeps them elsewhere, such as in memory.
    private let settingsFileURL: URL?

    /// The file earlier builds kept each image's Filter Scope in, which `load()` turns into image
    /// overrides once; `nil` for no such file.
    private let legacyFilterScopesFileURL: URL?

    init(
        store: SettingsStore<Settings>,
        legacyUserDefaults: UserDefaults = .standard,
        settingsFileURL: URL? = nil,
        legacyFilterScopesFileURL: URL? = nil
    ) {
        self.store = store
        self.legacyUserDefaults = legacyUserDefaults
        self.settingsFileURL = settingsFileURL
        self.legacyFilterScopesFileURL = legacyFilterScopesFileURL
    }

    /// Whether the last ``load()`` or ``loadSynchronously()`` found stored
    /// settings, readable or not. Only someone who has used the app before has
    /// them, so this is how a first launch is told apart without storing a
    /// flag of its own that could disagree with the file. It describes the
    /// load, not the store: a save afterwards does not change it.
    public private(set) var didFindStoredSettingsOnLoad = false

    /// Reads the stored settings into the model and runs the one-shot data
    /// migrations behind it. The macOS app calls this once at launch, before
    /// anything reads a value.
    ///
    /// Nothing else starts this. Loading used to be a side effect of building
    /// the shared instance, which made "have the user's settings been read?"
    /// depend on whichever service happened to touch `\.settings` first — so
    /// reordering launch could have left every page showing defaults, and the
    /// first edit would then have written those defaults over the stored file.
    public func load() async {
        recordLoadOutcome(await store.load())
        runMigrations()
    }

    /// The same read and migrations as ``load()``, finished before the call
    /// returns.
    ///
    /// The iOS app calls this first thing at launch: its first scene
    /// connects right after `application(_:didFinishLaunchingWithOptions:)`
    /// returns and reads settings as it does, which can be before a task
    /// started there to call ``load()`` has run.
    public func loadSynchronously() {
        // Resolves to the store's synchronous load() overload — this method
        // is not async, so the compiler cannot pick the async one.
        recordLoadOutcome(store.load())
        runMigrations()
    }

    private func recordLoadOutcome(_ outcome: SettingsStore<Settings>.LoadOutcome) {
        switch outcome {
        case .loaded:
            didFindStoredSettingsOnLoad = true
            #log(.debug, "Settings loaded successfully.")
        case .noStoredData:
            didFindStoredSettingsOnLoad = false
            #log(.debug, "No saved settings found, using defaults.")
        case .failed(let error):
            // The file is there, only unreadable: someone has used the app.
            didFindStoredSettingsOnLoad = true
            #log(.error, "Failed to load settings, using defaults. (\(error, privacy: .public))")
            keepUnreadableSettingsFile()
        }
    }

    /// Renames a settings file that did not decode aside, `settings.corrupted-<time>.json` beside
    /// it, before anything is saved over it (CA.38 of the 2026-12-04 codebase audit). The store goes
    /// on with the defaults and saves nothing while it holds a file it cannot read, the only copy of
    /// the user's settings, which a later build or a person could still read. Once the file is aside
    /// there is nothing left to protect, and saving has to go on at once: left to the store, it
    /// resumes when its file watching reports the file gone, and what is changed before that, or the
    /// app quitting, saves nothing. A file that cannot be moved keeps saving off, until
    /// `flushSynchronously()` has another try.
    /// Named as `ResilientFileStorage` names the files of `AppDefaults` it cannot read, and never
    /// over an earlier one.
    private func keepUnreadableSettingsFile() {
        guard let settingsFileURL else { return }
        let timestamp = Self.unreadableFileTimestampFormatter.string(from: Date())
        let baseURL = settingsFileURL.deletingPathExtension()
        var keptFileURL = baseURL.appendingPathExtension("corrupted-\(timestamp)").appendingPathExtension("json")
        var attempt = 2
        while FileManager.default.fileExists(atPath: keptFileURL.path) {
            keptFileURL = baseURL.appendingPathExtension("corrupted-\(timestamp)-\(attempt)").appendingPathExtension("json")
            attempt += 1
        }
        do {
            try FileManager.default.moveItem(at: settingsFileURL, to: keptFileURL)
            store.resumeSaving()
            #log(.error, "Kept the unreadable settings as \(keptFileURL.path, privacy: .public)")
        } catch {
            #log(.error, "Could not keep the unreadable settings aside: \(error, privacy: .public)")
        }
    }

    private static let unreadableFileTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    private func runMigrations() {
        migrateLegacyThemeProfileIfNeeded()
        migrateResidentLimitDefaultsIfNeeded()
        migrateLegacyGenerationOptionsIfNeeded()
        migrateLegacyFilterScopesIfNeeded()
    }

    /// Turns the Filter Scope earlier builds kept for each image, in a file of
    /// `AppDefaults` (`[engine key: [image path: scope]]`), into the image's override, once
    /// (proposal `filter-scope-global`).
    ///
    /// Such a scope holds only what differs from the empty one, which the global scope starts out
    /// as, so each list stays filtered as it was. Tried once for each settings file, whatever comes
    /// of it; an image that has an override already keeps it. The file stays: a build from before
    /// still finds its scopes after a downgrade, and the Debug builds, which have settings of their
    /// own but shared this file with the released one, migrate it for themselves.
    private func migrateLegacyFilterScopesIfNeeded() {
        guard let legacyFilterScopesFileURL, !store.value.filterScope.hasMigratedLegacyScopes else { return }
        defer { store.value.filterScope.hasMigratedLegacyScopes = true }

        guard let legacyData = try? Data(contentsOf: legacyFilterScopesFileURL) else { return }
        guard let storedScopesByEngineKey = (try? JSONSerialization.jsonObject(with: legacyData)) as? [String: Any] else {
            #log(.error, "The Filter Scopes stored in \(legacyFilterScopesFileURL.path, privacy: .public) no longer decode; every image follows the global one")
            return
        }
        var filterScope = store.value.filterScope
        let previousOverrideCount = filterScope.imageOverrides.count
        for (engineKey, storedScopes) in storedScopesByEngineKey.sorted(by: { $0.key < $1.key }) {
            guard let storedScopesByImagePath = storedScopes as? [String: Any] else { continue }
            let engine = Settings.Indexing.EngineReference(namedAfterKey: engineKey)
            for (imagePath, storedScope) in storedScopesByImagePath.sorted(by: { $0.key < $1.key }) {
                guard filterScope.override(forImageAt: imagePath, engineKey: engineKey) == nil else { continue }
                // One by one, so that a scope that does not decode costs its own image only.
                guard let scopeObject = storedScope as? [String: Any],
                      let scopeData = try? JSONSerialization.data(withJSONObject: scopeObject),
                      let scope = try? JSONDecoder().decode(RuntimeObjectScope.self, from: scopeData)
                else {
                    #log(.error, "Dropped the Filter Scope of \(imagePath, privacy: .public), which no longer decodes")
                    continue
                }
                filterScope.updateOverride(forImageAt: imagePath, engine: engine) { $0 = scope }
            }
        }
        let migratedImageCount = filterScope.imageOverrides.count - previousOverrideCount
        guard migratedImageCount > 0 else { return }
        store.value.filterScope = filterScope
        #log(.info, "Turned the Filter Scopes of \(migratedImageCount, privacy: .public) images into overrides of the global one")
    }

    /// Moves the Generation Options earlier builds kept in user defaults, under `generationOptions`
    /// (`AppDefaults.options`), into `generationOptions.global`, once (proposal
    /// `generation-options-image-overrides`).
    ///
    /// Tried once, whatever comes of it, like the theme migration below. The old value is written
    /// only over global options still at their defaults, so it never replaces options changed in a
    /// build that already has this branch; and the old key stays, so a build from before still
    /// finds its options after a downgrade.
    private func migrateLegacyGenerationOptionsIfNeeded() {
        let legacyKey = "generationOptions"
        let migrationFlagKey = "didMigrateLegacyGenerationOptions"

        guard !legacyUserDefaults.bool(forKey: migrationFlagKey) else { return }
        defer { legacyUserDefaults.set(true, forKey: migrationFlagKey) }

        guard let legacyData = legacyUserDefaults.data(forKey: legacyKey) else { return }
        guard let legacyOptions = try? JSONDecoder().decode(RuntimeObjectInterface.GenerationOptions.self, from: legacyData) else {
            #log(.error, "The Generation Options stored under \(legacyKey, privacy: .public) no longer decode; the defaults stay")
            return
        }
        guard store.value.generationOptions.global == RuntimeObjectInterface.GenerationOptions() else { return }
        store.value.generationOptions.global = legacyOptions
        #log(.info, "Moved the Generation Options from user defaults into the settings")
    }

    /// Writes pending changes immediately instead of waiting out the store's
    /// auto-save delay, and cancels the pending write — without suspending.
    ///
    /// The macOS app calls this from `applicationShouldTerminate(_:)`, before
    /// replying `.terminateNow`; the iOS app as it enters the background and
    /// when it is about to terminate. Auto-save debounces by a second and
    /// every edit restarts that timer, so changing a value and quitting
    /// straight away otherwise loses the change.
    ///
    /// Synchronous on purpose — the write must not be deferred behind
    /// `.terminateLater`: the replying task is a main-queue job, and when
    /// `terminate(_:)` was itself invoked from a main-queue block — the
    /// helper-reinstall relaunch does exactly that — AppKit's nested
    /// wait-for-reply run loop cannot drain the main queue, so the reply
    /// never arrives and the app can only be force-quit.
    ///
    /// The store writes nothing over a file it cannot read, one someone broke
    /// by hand while the app runs included. That file is moved aside here, as
    /// one unreadable at launch is, so that the settings of this session are
    /// saved: left where it is, it would lose them, and the next launch would
    /// start from the defaults.
    public func flushSynchronously() {
        do {
            // Resolves to the store's synchronous save() overload — this
            // method is not async, so the compiler cannot pick the async one.
            do {
                try store.save()
            } catch SettingsStore<Settings>.SaveError.storedDataNotLoaded {
                keepUnreadableSettingsFile()
                try store.save()
            }
        } catch {
            #log(.error, "Failed to flush settings: \(error, privacy: .public)")
        }
    }

    /// Brings the two resident limits to the defaults of
    /// `Settings.Search.currentResidentLimitDefaultsRevision`, once: a limit
    /// still at the old default of 256 MB is taken for one the user never
    /// changed and moved to 64 MB (proposal
    /// `on-demand-corpora-and-cross-references`); any other value stays. The
    /// revision is stored with the limits, so a file that has been through
    /// this is left alone, and a limit set back to 256 afterwards stays.
    private func migrateResidentLimitDefaultsIfNeeded() {
        let currentRevision = Settings.Search.currentResidentLimitDefaultsRevision
        guard store.value.search.residentLimitDefaultsRevision < currentRevision else { return }
        var search = store.value.search
        let defaults = Settings.Search.default
        if search.residentByteLimitMegabytes == Settings.Search.legacyResidentLimitMegabytes {
            search.residentByteLimitMegabytes = defaults.residentByteLimitMegabytes
        }
        if search.crossReferenceResidentByteLimitMegabytes == Settings.Search.legacyResidentLimitMegabytes {
            search.crossReferenceResidentByteLimitMegabytes = defaults.crossReferenceResidentByteLimitMegabytes
        }
        search.residentLimitDefaultsRevision = currentRevision
        store.value.search = search
        #log(.info, "Brought the resident limits to revision \(currentRevision, privacy: .public) of their defaults: \(search.residentByteLimitMegabytes, privacy: .public) MB for interfaces, \(search.crossReferenceResidentByteLimitMegabytes, privacy: .public) MB for cross references")
    }

    /// One-shot migration from the pre-data-driven theme storage. Earlier
    /// builds persisted `XcodePresentationTheme` under the UserDefaults key
    /// `themeProfile`, which carried the user's customized font size. Pulls
    /// that font size into the new `theme.fontSize` slot exactly once.
    ///
    /// Whether the migration has run is tracked by a dedicated
    /// `didMigrateLegacyThemeProfile` flag rather than by comparing
    /// `theme.fontSize` against the default value — otherwise a user who
    /// explicitly sets the new font size back to the default would have it
    /// silently overwritten by the legacy value on the next launch.
    ///
    /// Writes through `store`, the same one ``load()`` just populated, so an
    /// injected store migrates itself rather than the process-wide one.
    private func migrateLegacyThemeProfileIfNeeded() {
        let legacyKey = "themeProfile"
        let migrationFlagKey = "didMigrateLegacyThemeProfile"
        let defaults = legacyUserDefaults

        guard !defaults.bool(forKey: migrationFlagKey) else { return }
        // Mark the migration as attempted unconditionally so a malformed
        // blob does not retry on every launch; the legacy data itself is
        // only removed once we have successfully consumed it.
        defer { defaults.set(true, forKey: migrationFlagKey) }

        guard let legacyData = defaults.data(forKey: legacyKey) else { return }

        struct LegacyThemeProfile: Decodable {
            let fontSize: Double
        }
        guard let legacy = try? JSONDecoder().decode(LegacyThemeProfile.self, from: legacyData) else {
            // Decode failed: leave the legacy blob in place so a future
            // build that extends `LegacyThemeProfile` can still recover it.
            return
        }

        if legacy.fontSize >= 8.0, legacy.fontSize <= 32.0 {
            store.value.theme.fontSize = legacy.fontSize
        }
        defaults.removeObject(forKey: legacyKey)
    }

    public var current: Settings {
        get { store.value }
        set { store.value = newValue }
    }

    public subscript<Value>(dynamicMember keyPath: ReferenceWritableKeyPath<Settings, Value>) -> Value {
        get { current[keyPath: keyPath] }
        set { current[keyPath: keyPath] = newValue }
    }

    /// A throwaway instance that persists nowhere.
    ///
    /// Backs the dependency's preview value. Without one, a preview resolves
    /// the live value, which attaches the real settings file — so touching a
    /// control in a rendered settings page would write to the developer's own
    /// stored settings once the auto-save delay elapsed.
    package static var preview: SettingsAccess {
        SettingsAccess(store: SettingsStore(defaultValue: Settings(), storage: InMemorySettingsStorage()))
    }
}

import Dependencies
import DependenciesMacros

extension DependencyValues {
    @DependencyEntry(
        liveValue: MainActor.assumeIsolated { SettingsAccess.shared },
        previewValue: MainActor.assumeIsolated { SettingsAccess.preview },
    )
    public var settings: SettingsAccess
}
