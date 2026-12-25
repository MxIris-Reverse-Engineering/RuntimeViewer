public import Foundation
import FoundationToolbox
#if MachOKernelCache
import MachOKernelCache
import CPlusPlusSymbols
#endif

/// Thin official-build bridge to the private `MachOKernelCache` package.
///
/// Open-source builds compile without the `MachOKernelCache` trait:
/// ``isAvailable`` is `false`, ``mainFileURL()`` returns `nil`, and no
/// kernelcache probing or host Preboot discovery runs.
@Loggable(.private)
public enum RuntimeKernelCache {
    /// Whether this build carries the private `MachOKernelCache` capability.
    public static var isAvailable: Bool {
        #if MachOKernelCache
        true
        #else
        false
        #endif
    }

    /// Sidebar root node name for this Mac's active boot kernelcache.
    public static let imageRootNodeName = "Kernel Cache"

    /// Main file URL of this Mac's active boot kernelcache, or `nil` when
    /// unavailable (including all open-source builds), off macOS, or unreadable.
    public static func mainFileURL() -> URL? {
        #if MachOKernelCache
        KernelCache.hostMainFileURL()
        #else
        nil
        #endif
    }

    /// Persistent cache directory for unpacked raw Mach-O kernelcache images:
    /// `~/Library/Caches/<enclosing app bundle id>/KernelCache` inside a
    /// RuntimeViewer application bundle, falling back to a temporary directory
    /// in standalone tools and tests.
    public static func unpackedCacheDirectoryURL() -> URL {
        if let location = RuntimeDerivedDataLocation.enclosingApplication(of: .main) {
            return location.rootURL
                .deletingLastPathComponent()
                .appendingPathComponent("KernelCache", isDirectory: true)
        }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("MachOKernelCache", isDirectory: true)
    }

    /// Lightweight header-only check for whether `url` is a multi-image
    /// kernelcache (`MH_FILESET` or compressed container). Always `false` in
    /// open-source builds.
    public static func isKernelCacheFile(at url: URL) -> Bool {
        #if MachOKernelCache
        KernelCacheContainer.isKernelCacheFile(at: url)
        #else
        false
        #endif
    }

    /// Builds the `RuntimeFile` describing this Mac's active boot kernelcache
    /// for the built-in system source, with `displayName` set to
    /// ``imageRootNodeName``. Returns `nil` in open-source builds or when no
    /// readable host kernelcache is present.
    public static func runtimeFile(at url: URL? = mainFileURL()) throws -> RuntimeFile? {
        #if MachOKernelCache
        guard let url else { return nil }
        let inspectedFile = try RuntimeFile(contentsOf: url)
        guard case .kernelCache = inspectedFile.content else {
            throw RuntimeFileError.unsupportedContent(url)
        }
        return RuntimeFile(
            url: inspectedFile.url,
            content: .kernelCache,
            dependencyCache: nil,
            platform: inspectedFile.platform,
            displayName: imageRootNodeName,
            isKernelExtension: false
        )
        #else
        return nil
        #endif
    }

    /// Ensures the IOKit / non-RTTI C++ class provider is registered with
    /// `CPlusPlusClassIndexStore.shared`, independent of static-framework dead
    /// stripping of C constructors, and has the names a kernel image leaves
    /// out filled in: from an installed Kernel Debug Kit, or for a kernelcache
    /// without symbols from this Mac's own kernel. Neither is looked for until
    /// an image needs it.
    static func registerClassProviderIfAvailable() {
        #if MachOKernelCache
        IOKitClassIndexStore.registerWithCPlusPlusClassIndexStore(.shared)
        IOKitClassIndexStore.enableNameRecovery(cacheDirectory: unpackedCacheDirectoryURL())
        #endif
    }

    /// Whether `url` points to the same file as this Mac's active boot
    /// kernelcache.
    static func isHostKernelCacheFile(at url: URL, hostKernelCacheURL: URL? = mainFileURL()) -> Bool {
        guard let hostKernelCacheURL else { return false }
        return url.standardizedFileURL.resolvingSymlinksInPath() == hostKernelCacheURL.standardizedFileURL.resolvingSymlinksInPath()
    }

    #if MachOKernelCache
    /// This Mac's active boot kernelcache opened once per process on first
    /// demand; `nil` when unavailable or unreadable. Never accessed at launch.
    static var cachedHost: KernelCache? {
        _cachedHost
    }

    private static let _cachedHost: KernelCache? = {
        registerClassProviderIfAvailable()
        guard let url = mainFileURL() else { return nil }
        do {
            return try KernelCache(url: url, cacheDirectory: unpackedCacheDirectoryURL())
        } catch {
            #log(.error, "Could not open host kernelcache at \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }()
    #endif
}
