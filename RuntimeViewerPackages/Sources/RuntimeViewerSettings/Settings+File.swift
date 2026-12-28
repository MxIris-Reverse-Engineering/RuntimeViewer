import Foundation
import MetaCodable
public import RuntimeViewerCore

extension Settings {
    /// Reading Mach-O files, bundles, dyld shared caches, kernelcaches and
    /// ExclaveCore bundles from disk.
    ///
    /// A file built for macOS or Mac Catalyst reads what it links from this
    /// Mac's dyld shared cache, a DriverKit file reads from this Mac's
    /// DriverKit dyld shared cache when installed, a standalone kernel
    /// extension reads from this Mac's kernelcache when available, and an
    /// ExclaveKit binary reads from a sibling ExclaveKit shared cache on the
    /// same volume or this Mac's ExclaveKit shared cache when available. A file
    /// built for another platform reads it from a cache registered here, picked
    /// by ``defaultDependencyCache(for:)``.
    @Codable
    @MemberInit
    public struct File: Sendable {
        /// The dyld shared caches files built for other platforms are paired
        /// with, in the order they were registered.
        @Default([DependencyCache]())
        public var dependencyCaches: [DependencyCache]

        public static let `default` = Self()

        /// A registered dyld shared cache: its main file, and what its header
        /// said when it was registered — enough to show it and to pick it
        /// without opening it again.
        @Codable
        @MemberInit
        public struct DependencyCache: Sendable, Hashable, Identifiable {
            /// The path of the cache's main file.
            public var path: String

            /// `RuntimeFile.Platform.name`: `iOS`, `iOSSimulator`, …
            public var platformName: String

            /// The operating system version, such as `27.0`.
            public var version: String

            /// Such as `arm64e`.
            public var architecture: String

            /// The cache's UUID, as text.
            public var uuid: String

            public var id: String { path }

            /// The entry for a cache whose header was just read.
            public init(summary: RuntimeDyldSharedCacheSummary) {
                self.init(
                    path: summary.mainFileURL.path,
                    platformName: summary.platform?.name ?? "",
                    version: summary.platform?.version ?? "",
                    architecture: summary.architecture,
                    uuid: summary.uuid.uuidString
                )
            }
        }
    }
}

extension Settings.File {
    /// The dyld shared cache `file` reads what it links from, unless the user
    /// picks another.
    ///
    /// A file built for this device's platform (``platformNamesPairedWithThisDevice``):
    /// this device's cache. On macOS, a file built for DriverKit
    /// (``platformNamesPairedWithThisDevicesDriverKitCache``): this Mac's
    /// DriverKit cache when installed. Otherwise the registered caches of the
    /// file's platform — a simulator's file only pairs with that simulator's
    /// caches — and among them the oldest one no older than the SDK the file
    /// was built with, or the newest when all are older. `nil` — the file
    /// alone — when no registered cache matches, the file says nothing about
    /// its platform, or it is a cache itself.
    public func defaultDependencyCache(for file: RuntimeFile) -> RuntimeFile.DependencyCache? {
        let hostExclaveKitCacheURL = RuntimeExclaveKit.hostCacheURL()
        return defaultDependencyCache(
            for: file,
            hasThisDevicesDriverKitCache: RuntimeDriverKitSharedCache.mainFileURL() != nil,
            hasThisDevicesKernelCache: RuntimeKernelCache.mainFileURL() != nil,
            isExclaveKitAvailable: RuntimeExclaveKit.isAvailable,
            hasThisDevicesExclaveKitCache: hostExclaveKitCacheURL != nil,
            hostExclaveKitCacheURL: hostExclaveKitCacheURL,
            locateSiblingExclaveKitCacheURL: { fileURL in
                RuntimeExclaveKit.locateSiblingCacheURL(for: fileURL)
            }
        )
    }

    package func defaultDependencyCache(
        for file: RuntimeFile,
        hasThisDevicesDriverKitCache: Bool,
        hasThisDevicesKernelCache: Bool = false,
        isExclaveKitAvailable: Bool = RuntimeExclaveKit.isAvailable,
        hasThisDevicesExclaveKitCache: Bool = false,
        hostExclaveKitCacheURL: URL? = nil,
        locateSiblingExclaveKitCacheURL: (URL) -> URL? = { RuntimeExclaveKit.locateSiblingCacheURL(for: $0) }
    ) -> RuntimeFile.DependencyCache? {
        switch file.content {
        case .dyldSharedCache, .kernelCache, .exclaveCoreBundle:
            return nil
        case .machO, .bundle, .folder:
            break
        }
        #if os(macOS)
        if hasThisDevicesKernelCache, file.isKernelExtension {
            return .systemKernelCache
        }
        #endif
        if file.isExclaveKitBinary {
            if isExclaveKitAvailable, let siblingCacheURL = locateSiblingExclaveKitCacheURL(file.url) {
                #if os(macOS)
                if hasThisDevicesExclaveKitCache,
                   RuntimeExclaveKit.isHostExclaveKitCacheFile(at: siblingCacheURL, hostCacheURL: hostExclaveKitCacheURL) {
                    return .systemExclaveKitDyldSharedCache
                }
                #endif
                return .dyldSharedCache(siblingCacheURL)
            }
            guard let platform = file.platform, platform.isExclaveKit else { return nil }
            #if os(macOS)
            if isExclaveKitAvailable,
               hasThisDevicesExclaveKitCache,
               Self.platformNamesPairedWithThisDevicesExclaveKitCache.contains(platform.name) {
                return .systemExclaveKitDyldSharedCache
            }
            #endif
            return Self.bestRegisteredDependencyCache(in: dependencyCaches, for: platform)
        }
        guard let platform = file.platform else { return nil }
        if Self.platformNamesPairedWithThisDevice.contains(platform.name) {
            return .systemDyldSharedCache
        }
        if hasThisDevicesDriverKitCache, Self.platformNamesPairedWithThisDevicesDriverKitCache.contains(platform.name) {
            return .systemDriverKitDyldSharedCache
        }
        return Self.bestRegisteredDependencyCache(in: dependencyCaches, for: platform)
    }

    /// The registered caches a file of `platformName` can be paired with.
    public func dependencyCaches(forPlatformNamed platformName: String) -> [DependencyCache] {
        dependencyCaches.filter { $0.platformName == platformName }
    }

    /// The registered caches `file` can be paired with: those of its
    /// platform, or every one for a folder. A folder can hold binaries of
    /// several platforms — an `.xcframework` does — and the platform it was
    /// paired by is only its first binary's.
    public func dependencyCaches(for file: RuntimeFile) -> [DependencyCache] {
        switch file.content {
        case .folder:
            return dependencyCaches
        case .dyldSharedCache, .kernelCache, .exclaveCoreBundle:
            return []
        case .machO, .bundle:
            return dependencyCaches(forPlatformNamed: file.platform?.name ?? "")
        }
    }

    /// Whether `file` can be paired with this device's own dyld shared cache:
    /// a file built for this device's platform, or a folder, whatever its
    /// first binary was built for.
    public static func canPairWithThisDevicesCache(_ file: RuntimeFile) -> Bool {
        switch file.content {
        case .folder:
            true
        case .dyldSharedCache, .kernelCache, .exclaveCoreBundle:
            false
        case .machO, .bundle:
            file.platform.map { platformNamesPairedWithThisDevice.contains($0.name) } ?? false
        }
    }

    /// Whether `file` can be paired with this Mac's DriverKit dyld shared cache:
    /// a file built for DriverKit, or a folder, when this Mac has a readable
    /// DriverKit dyld shared cache.
    public static func canPairWithThisDevicesDriverKitCache(_ file: RuntimeFile) -> Bool {
        canPairWithThisDevicesDriverKitCache(
            file,
            hasThisDevicesDriverKitCache: RuntimeDriverKitSharedCache.mainFileURL() != nil
        )
    }

    package static func canPairWithThisDevicesDriverKitCache(
        _ file: RuntimeFile,
        hasThisDevicesDriverKitCache: Bool
    ) -> Bool {
        guard hasThisDevicesDriverKitCache, !platformNamesPairedWithThisDevicesDriverKitCache.isEmpty else {
            return false
        }
        switch file.content {
        case .folder:
            return true
        case .dyldSharedCache, .kernelCache, .exclaveCoreBundle:
            return false
        case .machO, .bundle:
            return file.platform.map { platformNamesPairedWithThisDevicesDriverKitCache.contains($0.name) } ?? false
        }
    }

    /// Whether `file` can be paired with this Mac's active kernelcache:
    /// a standalone kernel extension (`.kext` bundle or `MH_KEXT_BUNDLE`), or a
    /// folder, when this Mac has a readable kernelcache and kernelcache support
    /// is available in this build.
    public static func canPairWithThisDevicesKernelCache(_ file: RuntimeFile) -> Bool {
        canPairWithThisDevicesKernelCache(
            file,
            hasThisDevicesKernelCache: RuntimeKernelCache.mainFileURL() != nil
        )
    }

    package static func canPairWithThisDevicesKernelCache(
        _ file: RuntimeFile,
        hasThisDevicesKernelCache: Bool
    ) -> Bool {
        #if os(macOS)
        guard hasThisDevicesKernelCache else { return false }
        switch file.content {
        case .folder:
            return true
        case .dyldSharedCache, .kernelCache, .exclaveCoreBundle:
            return false
        case .machO, .bundle:
            return file.isKernelExtension
        }
        #else
        return false
        #endif
    }

    /// Whether `file` can be paired with this Mac's ExclaveKit dyld shared
    /// cache: an ExclaveKit binary or bundle, or a folder, when Exclave support
    /// is available in this build and this Mac has a readable ExclaveKit cache.
    public static func canPairWithThisDevicesExclaveKitCache(_ file: RuntimeFile) -> Bool {
        canPairWithThisDevicesExclaveKitCache(
            file,
            isExclaveKitAvailable: RuntimeExclaveKit.isAvailable,
            hasThisDevicesExclaveKitCache: RuntimeExclaveKit.hostCacheURL() != nil
        )
    }

    package static func canPairWithThisDevicesExclaveKitCache(
        _ file: RuntimeFile,
        isExclaveKitAvailable: Bool = RuntimeExclaveKit.isAvailable,
        hasThisDevicesExclaveKitCache: Bool
    ) -> Bool {
        #if os(macOS)
        guard isExclaveKitAvailable, hasThisDevicesExclaveKitCache else { return false }
        switch file.content {
        case .folder:
            return true
        case .dyldSharedCache, .kernelCache, .exclaveCoreBundle:
            return false
        case .machO, .bundle:
            return file.isExclaveKitBinary
        }
        #else
        return false
        #endif
    }

    /// Platforms whose files read this device's own dyld shared cache: macOS
    /// and Mac Catalyst on a Mac, iOS on an iPhone or iPad, visionOS on a
    /// Vision Pro.
    public static let platformNamesPairedWithThisDevice: Set<String> = {
        #if os(macOS)
        ["macOS", "macCatalyst"]
        #elseif os(visionOS)
        ["visionOS"]
        #elseif os(iOS)
        ["iOS"]
        #else
        []
        #endif
    }()

    /// Platforms whose files read this Mac's DriverKit dyld shared cache.
    public static let platformNamesPairedWithThisDevicesDriverKitCache: Set<String> = {
        #if os(macOS)
        ["driverKit"]
        #else
        []
        #endif
    }()

    /// Platforms whose files default to this Mac's ExclaveKit dyld shared cache
    /// when no sibling cache is found alongside the file.
    public static let platformNamesPairedWithThisDevicesExclaveKitCache: Set<String> = {
        #if os(macOS)
        ["macOSExclaveKit"]
        #else
        []
        #endif
    }()

    private static func bestRegisteredDependencyCache(
        in dependencyCaches: [DependencyCache],
        for platform: RuntimeFile.Platform
    ) -> RuntimeFile.DependencyCache? {
        let candidates = dependencyCaches
            .filter { $0.platformName == platform.name }
            .sorted { Self.versionComponents($0.version).lexicographicallyPrecedes(Self.versionComponents($1.version)) }
        let fileVersion = Self.versionComponents(platform.version)
        let chosen = candidates.first { !Self.versionComponents($0.version).lexicographicallyPrecedes(fileVersion) } ?? candidates.last
        return chosen.map { .dyldSharedCache(URL(fileURLWithPath: $0.path)) }
    }

    /// `27.0.1` as `[27, 0, 1]`, padded so `27` and `27.0` compare equal.
    private static func versionComponents(_ version: String) -> [Int] {
        var components = version.split(separator: ".").map { Int($0) ?? 0 }
        while components.count < 3 {
            components.append(0)
        }
        return components
    }
}
