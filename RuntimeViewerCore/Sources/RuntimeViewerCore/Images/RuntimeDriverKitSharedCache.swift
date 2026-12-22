public import Foundation
import FoundationToolbox
public import MachOKit
import MachOKitExtensions
#if canImport(Darwin)
import Darwin
#endif

/// Locates and shares this machine's installed DriverKit dyld shared cache.
///
/// Ordinary macOS processes cannot map or `dlopen` DriverKit binaries
/// (`LC_BUILD_VERSION` platform `driverKit`), so the host's DriverKit shared
/// cache is always read from disk as a `FullDyldCache`. On Cryptex-based
/// macOS builds it lives beside the active macOS shared cache under
/// `<cryptex>/System/DriverKit/System/Library/dyld/`; older layouts place it
/// under `/System/DriverKit/System/Library/dyld/`.
@Loggable(.private)
public enum RuntimeDriverKitSharedCache {
    /// Sidebar root node name for the host's DriverKit dyld shared cache.
    public static let imageRootNodeName = "DriverKit Shared Cache"

    private static let cacheFileNamePrefix = "dyld_shared_cache_"
    private static let dyldMagicPrefix = Array("dyld_v1".utf8)
    private static let driverKitRelativeDirectory = "/System/DriverKit/System/Library/dyld"
    private static let hostCacheDirectorySuffixes = [
        "/System/Library/dyld",
        "/System/Library/Caches/com.apple.dyld",
    ]

    /// Standard system directories dyld searches for installed DriverKit
    /// shared caches, mirroring Apple's `dyld::ProcessAtlas`.
    static let defaultCandidateDirectories: [URL] = [
        URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/OS/System/DriverKit/System/Library/dyld", isDirectory: true),
        URL(fileURLWithPath: "/private/preboot/Cryptexes/OS/System/DriverKit/System/Library/dyld", isDirectory: true),
        URL(fileURLWithPath: "/System/DriverKit/System/Library/dyld", isDirectory: true),
    ]

    /// Preferred cache architecture suffixes for this process's host CPU.
    static let preferredArchitectures: [String] = {
        #if arch(arm64)
        ["arm64ex1", "arm64e", "arm64", "x86_64h", "x86_64"]
        #else
        ["x86_64h", "x86_64", "arm64ex1", "arm64e", "arm64"]
        #endif
    }()

    /// Returns this process's host dyld shared cache file path directly from
    /// dyld without opening or mapping any cache files (unlike
    /// `FullDyldCache.host`, which mmaps every subcache).
    static func hostDyldSharedCacheFileURL() -> URL? {
        #if canImport(Darwin)
        typealias DyldSharedCacheFilePathFunction = @convention(c) () -> UnsafePointer<CChar>?
        // `RTLD_DEFAULT` is `#define RTLD_DEFAULT ((void *) -2)` in `<dlfcn.h>`,
        // which Swift's Clang importer does not expose directly.
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(rtldDefault, "dyld_shared_cache_file_path") else {
            return nil
        }
        let filePathFunction = unsafeBitCast(symbol, to: DyldSharedCacheFilePathFunction.self)
        guard let rawPath = filePathFunction() else {
            return nil
        }
        return URL(fileURLWithPath: String(cString: rawPath), isDirectory: false)
        #else
        return nil
        #endif
    }

    private static let _mainFileURL: URL? = {
        #if os(macOS) || targetEnvironment(macCatalyst)
        return mainFileURL(
            hostCacheURL: hostDyldSharedCacheFileURL(),
            candidateDirectories: defaultCandidateDirectories,
            preferredArchitectures: preferredArchitectures,
            fileManager: .default
        )
        #else
        return nil
        #endif
    }()

    /// Main file URL of this machine's DriverKit dyld shared cache, or `nil`
    /// when none is installed or readable.
    ///
    /// Computed once per process from `dyld_shared_cache_file_path()` without
    /// opening or mapping the macOS shared cache.
    public static func mainFileURL() -> URL? {
        _mainFileURL
    }

    /// Pure, testable overload for locating the DriverKit shared cache main
    /// file.
    ///
    /// First tries the sibling `/System/DriverKit/System/Library/dyld/<name>`
    /// next to `hostCacheURL` so the active Cryptex volume and exact
    /// architecture slice win; falls back to scanning `candidateDirectories`
    /// in order and picking the highest-priority architecture from
    /// `preferredArchitectures`.
    static func mainFileURL(
        hostCacheURL: URL?,
        candidateDirectories: [URL],
        preferredArchitectures: [String],
        fileManager: FileManager
    ) -> URL? {
        if let hostCacheURL,
           let siblingURL = siblingDriverKitCacheURL(forHostCacheURL: hostCacheURL),
           isReadableMainCacheFile(at: siblingURL, fileManager: fileManager) {
            return siblingURL.standardizedFileURL.resolvingSymlinksInPath()
        }

        for directoryURL in candidateDirectories {
            guard let entries = try? fileManager.contentsOfDirectory(atPath: directoryURL.path) else {
                continue
            }
            let matchingCandidates = entries.compactMap { entry -> (architecture: String, url: URL)? in
                guard let architecture = mainCacheArchitecture(fromFileName: entry) else { return nil }
                let candidateURL = directoryURL.appendingPathComponent(entry, isDirectory: false)
                guard isReadableMainCacheFile(at: candidateURL, fileManager: fileManager) else { return nil }
                return (architecture, candidateURL)
            }
            if let chosen = matchingCandidates.min(by: { leftCandidate, rightCandidate in
                let leftRank = preferredArchitectures.firstIndex(of: leftCandidate.architecture) ?? Int.max
                let rightRank = preferredArchitectures.firstIndex(of: rightCandidate.architecture) ?? Int.max
                if leftRank != rightRank {
                    return leftRank < rightRank
                }
                return leftCandidate.architecture < rightCandidate.architecture
            }) {
                return chosen.url.standardizedFileURL.resolvingSymlinksInPath()
            }
        }

        return nil
    }

    /// This machine's DriverKit dyld shared cache opened once per process;
    /// `nil` when no DriverKit cache is installed or readable.
    ///
    /// Mirrors `FullDyldCache.cachedHost`: pre-warms mapping tables and the
    /// symbol cache before sharing so concurrent readers only read immutable
    /// state.
    public static var cachedHost: FullDyldCache? {
        _cachedHost
    }

    nonisolated(unsafe) private static let _cachedHost: FullDyldCache? = {
        guard let url = mainFileURL() else { return nil }
        do {
            let cache = try FullDyldCache(url: url)
            _ = cache.mappingInfos
            _ = cache.mappingAndSlideInfos
            _ = cache.hasUnmappedLocalSymbols
            return cache
        } catch {
            #log(.error, "Could not open host DriverKit shared cache at \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }()

    /// Builds the `RuntimeFile` that describes this machine's DriverKit dyld
    /// shared cache for the built-in system source, with `displayName` set to
    /// ``imageRootNodeName``.
    public static func runtimeFile(at url: URL? = mainFileURL()) throws -> RuntimeFile? {
        guard let url else { return nil }
        let inspectedFile = try RuntimeFile(contentsOf: url)
        guard case .dyldSharedCache = inspectedFile.content else {
            throw RuntimeFileError.unsupportedContent(url)
        }
        return RuntimeFile(
            url: inspectedFile.url,
            content: .dyldSharedCache,
            dependencyCache: nil,
            platform: inspectedFile.platform,
            displayName: imageRootNodeName
        )
    }

    /// Whether `url` points to the same file as this machine's installed
    /// DriverKit dyld shared cache.
    static func isHostDriverKitCacheFile(at url: URL, hostDriverKitCacheURL: URL? = mainFileURL()) -> Bool {
        guard let hostDriverKitCacheURL else { return false }
        return url.standardizedFileURL.resolvingSymlinksInPath() == hostDriverKitCacheURL.standardizedFileURL.resolvingSymlinksInPath()
    }

    private static func siblingDriverKitCacheURL(forHostCacheURL hostCacheURL: URL) -> URL? {
        let standardizedURL = hostCacheURL.standardizedFileURL
        let fileName = standardizedURL.lastPathComponent
        guard mainCacheArchitecture(fromFileName: fileName) != nil else { return nil }
        let directoryPath = standardizedURL.deletingLastPathComponent().path
        for suffix in hostCacheDirectorySuffixes where directoryPath.hasSuffix(suffix) {
            let prefix = String(directoryPath.dropLast(suffix.count))
            let driverKitDirectoryPath = prefix + driverKitRelativeDirectory
            return URL(fileURLWithPath: driverKitDirectoryPath, isDirectory: true)
                .appendingPathComponent(fileName, isDirectory: false)
        }
        return nil
    }

    private static func mainCacheArchitecture(fromFileName fileName: String) -> String? {
        guard fileName.hasPrefix(cacheFileNamePrefix) else { return nil }
        let suffix = String(fileName.dropFirst(cacheFileNamePrefix.count))
        guard !suffix.isEmpty, !suffix.contains("."),
              suffix.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
        else { return nil }
        return suffix
    }

    private static func isReadableMainCacheFile(at url: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              fileManager.isReadableFile(atPath: url.path),
              let handle = try? FileHandle(forReadingFrom: url)
        else { return false }
        defer { try? handle.close() }
        guard let leadingBytes = try? handle.read(upToCount: dyldMagicPrefix.count) else { return false }
        return Array(leadingBytes) == dyldMagicPrefix
    }
}
