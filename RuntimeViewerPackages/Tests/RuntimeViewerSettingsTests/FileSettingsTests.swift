import Foundation
import Testing
import RuntimeViewerCore
@testable import RuntimeViewerSettings

/// Which dyld shared cache a file is paired with when the user
/// has not picked one.
@Suite("File dependency cache selection")
struct FileSettingsTests {
    private static func file(
        platform: String?,
        version: String = "27.0",
        content: RuntimeFile.Content = .machO(slice: nil),
        isKernelExtension: Bool = false
    ) -> RuntimeFile {
        RuntimeFile(
            url: URL(fileURLWithPath: "/tmp/Foo.framework"),
            content: content,
            platform: platform.map { RuntimeFile.Platform(name: $0, version: version) },
            displayName: "Foo.framework",
            isKernelExtension: isKernelExtension
        )
    }

    private static func cache(_ platformName: String, _ version: String) -> Settings.File.DependencyCache {
        Settings.File.DependencyCache(
            path: "/Caches/\(platformName)-\(version)/dyld_shared_cache_arm64e",
            platformName: platformName,
            version: version,
            architecture: "arm64e",
            uuid: UUID().uuidString
        )
    }

    private static func path(of choice: RuntimeFile.DependencyCache?) -> String? {
        guard case .dyldSharedCache(let url) = choice else { return nil }
        return url.path
    }

    @Test("A file built for macOS or Mac Catalyst reads this Mac's cache, registered caches or not")
    func macFilesPairWithThisMac() {
        let fileSettings = Settings.File(dependencyCaches: [Self.cache("iOS", "27.0")])

        #expect(fileSettings.defaultDependencyCache(for: Self.file(platform: "macOS")) == .systemDyldSharedCache)
        #expect(fileSettings.defaultDependencyCache(for: Self.file(platform: "macCatalyst")) == .systemDyldSharedCache)
    }

    @Test("Among the platform's caches, the oldest one no older than the file's SDK is picked")
    func oldestCacheNoOlderThanTheSDK() {
        let fileSettings = Settings.File(dependencyCaches: [Self.cache("iOS", "27.0"), Self.cache("iOS", "26"), Self.cache("iOS", "26.4")])

        #expect(Self.path(of: fileSettings.defaultDependencyCache(for: Self.file(platform: "iOS", version: "26.2"))) == Self.cache("iOS", "26.4").path)
        #expect(Self.path(of: fileSettings.defaultDependencyCache(for: Self.file(platform: "iOS", version: "26.0"))) == Self.cache("iOS", "26").path)
    }

    @Test("When every cache of the platform is older than the file's SDK, the newest is picked")
    func newestWhenAllAreOlder() {
        let fileSettings = Settings.File(dependencyCaches: [Self.cache("iOS", "26.0"), Self.cache("iOS", "27.0")])

        #expect(Self.path(of: fileSettings.defaultDependencyCache(for: Self.file(platform: "iOS", version: "28.0"))) == Self.cache("iOS", "27.0").path)
    }

    @Test("A simulator's file pairs only with that simulator's caches")
    func simulatorFilesPairWithSimulatorCaches() {
        let deviceOnly = Settings.File(dependencyCaches: [Self.cache("iOS", "27.0")])
        let withSimulator = Settings.File(dependencyCaches: [Self.cache("iOS", "27.0"), Self.cache("iOSSimulator", "27.0")])

        #expect(deviceOnly.defaultDependencyCache(for: Self.file(platform: "iOSSimulator")) == nil)
        #expect(Self.path(of: withSimulator.defaultDependencyCache(for: Self.file(platform: "iOSSimulator"))) == Self.cache("iOSSimulator", "27.0").path)
    }

    @Test("A folder is offered every registered cache and this Mac's, whatever its first binary was built for")
    func foldersAreOfferedEveryCache() {
        let fileSettings = Settings.File(dependencyCaches: [Self.cache("iOS", "27.0"), Self.cache("tvOS", "27.0")])
        let folder = Self.file(platform: "iOS", content: .folder)

        #expect(fileSettings.dependencyCaches(for: folder).map(\.platformName) == ["iOS", "tvOS"])
        #expect(Settings.File.canPairWithThisDevicesCache(folder))
    }

    @Test("A file or a bundle is offered the caches of its own platform, and this Mac's only when it was built for macOS or Mac Catalyst")
    func filesAreOfferedTheirPlatformsCaches() {
        let fileSettings = Settings.File(dependencyCaches: [Self.cache("iOS", "27.0"), Self.cache("tvOS", "27.0")])

        #expect(fileSettings.dependencyCaches(for: Self.file(platform: "iOS", content: .bundle)).map(\.platformName) == ["iOS"])
        #expect(!Settings.File.canPairWithThisDevicesCache(Self.file(platform: "iOS", content: .bundle)))
        #expect(Settings.File.canPairWithThisDevicesCache(Self.file(platform: "macCatalyst")))
        #expect(!Settings.File.canPairWithThisDevicesCache(Self.file(platform: "macOS", content: .dyldSharedCache)), "a cache is its own")
    }

    @Test("A DriverKit file pairs with this Mac's DriverKit cache when installed, and falls back to registered caches otherwise")
    func driverKitFilesPairWithThisMacsDriverKitCache() {
        let registered = Self.cache("driverKit", "27.0")
        let fileSettings = Settings.File(dependencyCaches: [registered])
        let dext = Self.file(platform: "driverKit", version: "27.0", content: .bundle)

        #expect(fileSettings.defaultDependencyCache(for: dext, hasThisDevicesDriverKitCache: true) == .systemDriverKitDyldSharedCache)
        #expect(Self.path(of: fileSettings.defaultDependencyCache(for: dext, hasThisDevicesDriverKitCache: false)) == registered.path)
        #expect(Settings.File().defaultDependencyCache(for: dext, hasThisDevicesDriverKitCache: false) == nil)
    }

    @Test("DriverKit cache pairing is offered to DriverKit binaries and folders only when this Mac has a DriverKit cache")
    func canPairWithThisDevicesDriverKitCache() {
        let dext = Self.file(platform: "driverKit", content: .bundle)
        let machO = Self.file(platform: "driverKit", content: .machO(slice: nil))
        let folder = Self.file(platform: "iOS", content: .folder)
        let macBinary = Self.file(platform: "macOS", content: .machO(slice: nil))
        let cacheFile = Self.file(platform: "driverKit", content: .dyldSharedCache)

        #expect(Settings.File.canPairWithThisDevicesDriverKitCache(dext, hasThisDevicesDriverKitCache: true))
        #expect(Settings.File.canPairWithThisDevicesDriverKitCache(machO, hasThisDevicesDriverKitCache: true))
        #expect(Settings.File.canPairWithThisDevicesDriverKitCache(folder, hasThisDevicesDriverKitCache: true))
        #expect(!Settings.File.canPairWithThisDevicesDriverKitCache(macBinary, hasThisDevicesDriverKitCache: true))
        #expect(!Settings.File.canPairWithThisDevicesDriverKitCache(cacheFile, hasThisDevicesDriverKitCache: true))

        #expect(!Settings.File.canPairWithThisDevicesDriverKitCache(dext, hasThisDevicesDriverKitCache: false))
        #expect(!Settings.File.canPairWithThisDevicesDriverKitCache(folder, hasThisDevicesDriverKitCache: false))
    }

    @Test("A standalone kernel extension pairs with this Mac's kernelcache when available, while a regular macOS binary still pairs with the dyld shared cache")
    func kernelExtensionsPairWithThisMacsKernelCache() {
        let fileSettings = Settings.File()
        let kextBundle = Self.file(platform: "macOS", content: .bundle, isKernelExtension: true)
        let kextBinary = Self.file(platform: nil, content: .machO(slice: nil), isKernelExtension: true)
        let macBinary = Self.file(platform: "macOS", content: .machO(slice: nil), isKernelExtension: false)
        let kernelCacheFile = Self.file(platform: "macOS", content: .kernelCache)

        #expect(fileSettings.defaultDependencyCache(for: kextBundle, hasThisDevicesDriverKitCache: false, hasThisDevicesKernelCache: true) == .systemKernelCache)
        #expect(fileSettings.defaultDependencyCache(for: kextBinary, hasThisDevicesDriverKitCache: false, hasThisDevicesKernelCache: true) == .systemKernelCache)
        #expect(fileSettings.defaultDependencyCache(for: kextBundle, hasThisDevicesDriverKitCache: false, hasThisDevicesKernelCache: false) == .systemDyldSharedCache)
        #expect(fileSettings.defaultDependencyCache(for: macBinary, hasThisDevicesDriverKitCache: false, hasThisDevicesKernelCache: true) == .systemDyldSharedCache)
        #expect(fileSettings.defaultDependencyCache(for: kernelCacheFile, hasThisDevicesDriverKitCache: true, hasThisDevicesKernelCache: true) == nil)
    }

    @Test("Kernelcache pairing is offered to standalone kernel extensions and folders only when this Mac has a kernelcache")
    func canPairWithThisDevicesKernelCache() {
        let kextBundle = Self.file(platform: "macOS", content: .bundle, isKernelExtension: true)
        let kextBinary = Self.file(platform: nil, content: .machO(slice: nil), isKernelExtension: true)
        let folder = Self.file(platform: "iOS", content: .folder)
        let macBinary = Self.file(platform: "macOS", content: .machO(slice: nil))
        let dyldCacheFile = Self.file(platform: "macOS", content: .dyldSharedCache)
        let kernelCacheFile = Self.file(platform: "macOS", content: .kernelCache)

        #expect(Settings.File.canPairWithThisDevicesKernelCache(kextBundle, hasThisDevicesKernelCache: true))
        #expect(Settings.File.canPairWithThisDevicesKernelCache(kextBinary, hasThisDevicesKernelCache: true))
        #expect(Settings.File.canPairWithThisDevicesKernelCache(folder, hasThisDevicesKernelCache: true))
        #expect(!Settings.File.canPairWithThisDevicesKernelCache(macBinary, hasThisDevicesKernelCache: true))
        #expect(!Settings.File.canPairWithThisDevicesKernelCache(dyldCacheFile, hasThisDevicesKernelCache: true))
        #expect(!Settings.File.canPairWithThisDevicesKernelCache(kernelCacheFile, hasThisDevicesKernelCache: true))

        #expect(!Settings.File.canPairWithThisDevicesKernelCache(kextBundle, hasThisDevicesKernelCache: false))
        #expect(!Settings.File.canPairWithThisDevicesKernelCache(folder, hasThisDevicesKernelCache: false))

        #expect(!Settings.File.canPairWithThisDevicesCache(kernelCacheFile))
        #expect(!Settings.File.canPairWithThisDevicesDriverKitCache(kernelCacheFile, hasThisDevicesDriverKitCache: true))
    }

    @Test("A cache, a file of another platform with nothing registered, or a file that names no platform reads alone")
    func otherwiseTheFileReadsAlone() {
        let fileSettings = Settings.File(dependencyCaches: [Self.cache("iOS", "27.0")])

        #expect(fileSettings.defaultDependencyCache(for: Self.file(platform: "iOS", content: .dyldSharedCache)) == nil)
        #expect(fileSettings.defaultDependencyCache(for: Self.file(platform: "tvOS")) == nil)
        #expect(fileSettings.defaultDependencyCache(for: Self.file(platform: nil)) == nil)
    }
}
