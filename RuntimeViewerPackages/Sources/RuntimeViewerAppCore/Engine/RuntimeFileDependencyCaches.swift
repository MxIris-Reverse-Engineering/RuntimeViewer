import Foundation
import FoundationToolbox
import RuntimeViewerCore
import RuntimeViewerSettings
import RuntimeViewerEngineManagement

/// What a file engine's file can read its dependencies from, as the runtime source picker's
/// Dependency Cache level lists it, and the pairing a choice there does.
@Loggable
@MainActor
enum RuntimeFileDependencyCaches {
    /// Offline sibling ExclaveKit shared cache URLs discovered off the main
    /// actor (or previously active on an open ExclaveKit file), keyed by the
    /// file's standardized URL. Keeping this in memory lets ``choices(for:runtimeEngineManager:settings:isExclaveKitAvailable:hasThisDevicesExclaveKitCache:hostExclaveKitCacheURL:)``
    /// list and re-select an unregistered sibling cache after switching to
    /// `None` without ever touching the filesystem on `@MainActor`.
    private static var rememberedSiblingExclaveKitCachesByFileURL: [URL: URL] = [:]

    /// Records or clears the background-discovered offline sibling ExclaveKit
    /// cache for `fileURL` so the Dependency Cache menu can show it with zero
    /// main-actor disk I/O without ever confusing it with a registered cache.
    static func setRememberedSiblingExclaveKitCache(_ cacheURL: URL?, forFileAt fileURL: URL) {
        let key = fileURL.standardizedFileURL
        if let cacheURL {
            rememberedSiblingExclaveKitCachesByFileURL[key] = cacheURL
        } else {
            rememberedSiblingExclaveKitCachesByFileURL.removeValue(forKey: key)
        }
    }

    /// Clears remembered sibling ExclaveKit cache entries between tests.
    static func resetRememberedSiblingExclaveKitCaches() {
        rememberedSiblingExclaveKitCachesByFileURL.removeAll()
    }

    /// What `engine`'s file can read its dependencies from: this Mac's cache
    /// for a macOS or Mac Catalyst file, this Mac's DriverKit, Kernel, or
    /// ExclaveKit cache when pairable and available, the registered caches of
    /// its platform, any remembered offline sibling ExclaveKit cache (or
    /// currently paired unregistered cache), and nothing — the file alone. A
    /// folder, which can hold binaries of several platforms, is offered this
    /// Mac's applicable caches and every registered one, each named with its
    /// platform. Empty for a dyld shared cache, kernelcache, or ExclaveCore
    /// bundle (each is self-contained), and for an engine that reads no file.
    ///
    /// Never performs filesystem traversal or symlink resolution on
    /// `@MainActor`; all comparisons use pure URL standardization.
    static func choices(
        for engine: RuntimeEngine,
        runtimeEngineManager: RuntimeEngineManager,
        settings: SettingsAccess,
        isExclaveKitAvailable: Bool = RuntimeExclaveKit.isAvailable,
        hasThisDevicesExclaveKitCache: Bool? = nil,
        hostExclaveKitCacheURL: URL? = nil
    ) -> [RuntimeSourcePickerContent.DependencyCacheChoice] {
        guard let file = runtimeEngineManager.file(of: engine) else { return [] }
        switch file.content {
        case .dyldSharedCache, .kernelCache, .exclaveCoreBundle:
            return []
        case .machO, .bundle, .folder:
            break
        }
        let resolvedHostExclaveKitCacheURL: URL? = {
            if let hostExclaveKitCacheURL {
                return hostExclaveKitCacheURL
            }
            if hasThisDevicesExclaveKitCache == false {
                return nil
            }
            return RuntimeExclaveKit.hostCacheURL()
        }()
        let resolvedHasThisDevicesExclaveKitCache = hasThisDevicesExclaveKitCache ?? (resolvedHostExclaveKitCacheURL != nil)
        let normalizedHostExclaveKitCacheURL = resolvedHostExclaveKitCacheURL?.standardizedFileURL
        let currentExternalCacheURL: URL? = {
            guard case .dyldSharedCache(let url) = file.dependencyCache else { return nil }
            return url
        }()
        let normalizedCurrentExternalCacheURL = currentExternalCacheURL?.standardizedFileURL

        var choices: [RuntimeSourcePickerContent.DependencyCacheChoice] = []
        if Settings.File.canPairWithThisDevicesCache(file) {
            choices.append(.init(title: "This Mac's Dyld Shared Cache", dependencyCache: .systemDyldSharedCache, isCurrent: file.dependencyCache == .systemDyldSharedCache))
        }
        if Settings.File.canPairWithThisDevicesDriverKitCache(file) {
            choices.append(.init(title: "This Mac's DriverKit Shared Cache", dependencyCache: .systemDriverKitDyldSharedCache, isCurrent: file.dependencyCache == .systemDriverKitDyldSharedCache))
        }
        if RuntimeKernelCache.isAvailable, Settings.File.canPairWithThisDevicesKernelCache(file) {
            choices.append(.init(title: "This Mac's Kernel Cache", dependencyCache: .systemKernelCache, isCurrent: file.dependencyCache == .systemKernelCache))
        }
        let offeredSystemExclaveKitCache = isExclaveKitAvailable && Settings.File.canPairWithThisDevicesExclaveKitCache(
            file,
            isExclaveKitAvailable: isExclaveKitAvailable,
            hasThisDevicesExclaveKitCache: resolvedHasThisDevicesExclaveKitCache
        )
        if offeredSystemExclaveKitCache {
            choices.append(.init(title: "This Mac's ExclaveKit Cache", dependencyCache: .systemExclaveKitDyldSharedCache, isCurrent: file.dependencyCache == .systemExclaveKitDyldSharedCache))
        }
        let namesPlatforms = file.content == .folder
        var listedExternalCacheURLs: Set<URL> = []
        for cache in settings.file.dependencyCaches(for: file) {
            let cacheURL = URL(fileURLWithPath: cache.path)
            let normalizedCacheURL = cacheURL.standardizedFileURL
            listedExternalCacheURLs.insert(normalizedCacheURL)
            let dependencyCache = RuntimeFile.DependencyCache.dyldSharedCache(cacheURL)
            let isCurrent = file.dependencyCache == dependencyCache
                || (normalizedCurrentExternalCacheURL != nil && normalizedCurrentExternalCacheURL == normalizedCacheURL)
            let version = namesPlatforms ? "\(RuntimeFile.Platform.displayName(for: cache.platformName)) \(cache.version)" : cache.version
            choices.append(.init(title: "\(version) (\(cache.architecture)) — \(cacheURL.deletingLastPathComponent().lastPathComponent)", dependencyCache: dependencyCache, isCurrent: isCurrent))
        }
        if isExclaveKitAvailable, file.isExclaveKitBinary {
            let normalizedFileURL = file.url.standardizedFileURL
            if rememberedSiblingExclaveKitCachesByFileURL[normalizedFileURL] == nil,
               let currentExternalCacheURL,
               let normalizedCurrentExternalCacheURL,
               !listedExternalCacheURLs.contains(normalizedCurrentExternalCacheURL),
               !(offeredSystemExclaveKitCache && normalizedHostExclaveKitCacheURL == normalizedCurrentExternalCacheURL) {
                rememberedSiblingExclaveKitCachesByFileURL[normalizedFileURL] = currentExternalCacheURL
            }
            if let rememberedSiblingURL = rememberedSiblingExclaveKitCachesByFileURL[normalizedFileURL] {
                let normalizedSiblingURL = rememberedSiblingURL.standardizedFileURL
                let isDuplicateOfSystemExclaveKitCache = offeredSystemExclaveKitCache
                    && normalizedHostExclaveKitCacheURL == normalizedSiblingURL
                if !isDuplicateOfSystemExclaveKitCache, !listedExternalCacheURLs.contains(normalizedSiblingURL) {
                    listedExternalCacheURLs.insert(normalizedSiblingURL)
                    let isCurrent = normalizedCurrentExternalCacheURL == normalizedSiblingURL
                    let choiceURL = isCurrent ? (currentExternalCacheURL ?? rememberedSiblingURL) : rememberedSiblingURL
                    choices.append(.init(
                        title: "Sibling ExclaveKit Cache — \(rememberedSiblingURL.lastPathComponent)",
                        dependencyCache: .dyldSharedCache(choiceURL),
                        isCurrent: isCurrent
                    ))
                }
            }
        }
        if let currentExternalCacheURL,
           let normalizedCurrentExternalCacheURL,
           !listedExternalCacheURLs.contains(normalizedCurrentExternalCacheURL) {
            choices.append(.init(
                title: "\(currentExternalCacheURL.lastPathComponent) — \(currentExternalCacheURL.deletingLastPathComponent().lastPathComponent)",
                dependencyCache: .dyldSharedCache(currentExternalCacheURL),
                isCurrent: true
            ))
        }
        choices.append(.init(title: "None", dependencyCache: nil, isCurrent: file.dependencyCache == nil))
        return choices
    }

    /// Reads `engine`'s file again, paired with `dependencyCache`, and waits
    /// until it has. The engine stays the same object, so every window on it
    /// stays, saying it is reading meanwhile; its new instance lists the
    /// images anew.
    static func pair(
        _ engine: RuntimeEngine,
        with dependencyCache: RuntimeFile.DependencyCache?,
        runtimeEngineManager: RuntimeEngineManager
    ) async throws {
        guard var file = runtimeEngineManager.file(of: engine), file.dependencyCache != dependencyCache else { return }
        file.dependencyCache = dependencyCache
        _ = try await runtimeEngineManager.runtimeEngine(reading: file)
        #log(.info, "Paired \(file.displayName, privacy: .public) with another dependency cache")
    }
}
