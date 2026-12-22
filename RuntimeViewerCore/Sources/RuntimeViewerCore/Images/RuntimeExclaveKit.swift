public import Foundation
import FoundationToolbox
public import MachOKit
import MachOKitExtensions
#if MachOExclaveKit
import MachOExclaveKit
#endif

/// Thin official-build bridge to the private `MachOExclaveKit` package.
///
/// Open-source builds compile without the `MachOExclaveKit` trait:
/// ``isAvailable`` is `false`, host and sibling ExclaveKit shared cache
/// discovery returns `nil`, and no ExclaveCore bundle unpacking runs.
@Loggable(.private)
public enum RuntimeExclaveKit {
    /// Whether this build carries the private `MachOExclaveKit` capability.
    public static var isAvailable: Bool {
        #if MachOExclaveKit
        true
        #else
        false
        #endif
    }

    /// Sidebar root node name for this Mac's ExclaveKit dyld shared cache.
    public static let imageRootNodeName = "ExclaveKit Cache"

    #if MachOExclaveKit && (os(macOS) || targetEnvironment(macCatalyst))
    private static let cachedHostCacheURL: URL? = ExclaveKitSharedCache
        .locateHostCache()?
        .sharedCacheURL
    #endif

    /// Main file URL of this Mac's ExclaveKit dyld shared cache, or `nil`
    /// when unavailable (including all open-source builds and Macs without ExclaveOS),
    /// off macOS, or unreadable.
    ///
    /// Computed once per process on first access.
    public static func hostCacheURL() -> URL? {
        #if MachOExclaveKit && (os(macOS) || targetEnvironment(macCatalyst))
        cachedHostCacheURL
        #else
        nil
        #endif
    }

    /// This machine's ExclaveKit dyld shared cache opened once per process on
    /// first demand; `nil` when unavailable (including all open-source builds
    /// and Macs without ExclaveOS), off macOS, or unreadable. Never accessed at launch.
    ///
    /// Mirrors ``RuntimeDriverKitSharedCache/cachedHost``: pre-warms mapping
    /// tables and the symbol cache before sharing so concurrent readers only
    /// read immutable state.
    public static var cachedHostFullCache: FullDyldCache? {
        #if MachOExclaveKit && (os(macOS) || targetEnvironment(macCatalyst))
        _cachedHostFullCache
        #else
        nil
        #endif
    }

    #if MachOExclaveKit && (os(macOS) || targetEnvironment(macCatalyst))
    nonisolated(unsafe) private static let _cachedHostFullCache: FullDyldCache? = loadHostFullCache()

    private static func loadHostFullCache() -> FullDyldCache? {
        guard let url = hostCacheURL() else { return nil }
        do {
            let cache = try FullDyldCache(url: url)
            _ = cache.mappingInfos
            _ = cache.mappingAndSlideInfos
            _ = cache.hasUnmappedLocalSymbols
            return cache
        } catch {
            #log(.error, "Could not open host ExclaveKit shared cache at \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
    #endif

    /// Whether `url` points to the same file as this Mac's installed
    /// ExclaveKit dyld shared cache.
    public static func isHostExclaveKitCacheFile(
        at url: URL,
        hostCacheURL: URL? = RuntimeExclaveKit.hostCacheURL()
    ) -> Bool {
        guard let hostCacheURL else { return false }
        return url.standardizedFileURL.resolvingSymlinksInPath() == hostCacheURL.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// Pure, testable overload for locating an ExclaveKit dyld shared cache
    /// under `rootURL`. Always `nil` in open-source builds.
    static func hostCacheURL(
        rootURL: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        #if MachOExclaveKit
        ExclaveKitSharedCache
            .locateHostCache(rootURL: rootURL, fileManager: fileManager)?
            .sharedCacheURL
        #else
        nil
        #endif
    }

    /// Locates the sibling ExclaveKit dyld shared cache belonging to the same
    /// volume or directory tree as `url` (such as a standalone ExclaveKit
    /// framework or folder). Always `nil` in open-source builds.
    public static func locateSiblingCacheURL(
        for url: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        #if MachOExclaveKit
        ExclaveKitSharedCache
            .locateCache(inRoot: url, fileManager: fileManager)?
            .sharedCacheURL
        #else
        nil
        #endif
    }

    /// Persistent cache directory for unpacked ExclaveCore compartment Mach-O
    /// images: `~/Library/Caches/<enclosing app bundle id>/ExclaveBundles`
    /// inside a RuntimeViewer application bundle, falling back to a temporary
    /// directory in standalone tools and tests.
    public static func unpackedBundleCacheDirectoryURL() -> URL {
        if let location = RuntimeDerivedDataLocation.enclosingApplication(of: .main) {
            return location.rootURL
                .deletingLastPathComponent()
                .appendingPathComponent("ExclaveBundles", isDirectory: true)
        }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("MachOExclaveKit", isDirectory: true)
    }

    /// Builds the `RuntimeFile` describing this Mac's ExclaveKit dyld shared
    /// cache for the built-in system source, with `displayName` set to
    /// ``imageRootNodeName``. Returns `nil` in open-source builds or when no
    /// readable host ExclaveKit shared cache is present.
    public static func hostRuntimeFile(at url: URL? = hostCacheURL()) throws -> RuntimeFile? {
        #if MachOExclaveKit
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
            displayName: imageRootNodeName,
            isKernelExtension: false,
            isExclaveKitBinary: true
        )
        #else
        return nil
        #endif
    }

    /// Whether `url` points to a readable regular file beginning with the
    /// Apple Encrypted Archive `"AEA1"` magic bytes.
    static func isEncryptedAppleArchive(at url: URL) -> Bool {
        #if MachOExclaveKit
        ExclaveKitSharedCache.isEncryptedAppleArchive(at: url)
        #else
        guard let leadingBytes = readRegularFilePrefix(at: url, maximumByteCount: appleEncryptedArchiveMagicBytes.count),
              leadingBytes.count >= appleEncryptedArchiveMagicBytes.count
        else { return false }
        return leadingBytes.starts(with: appleEncryptedArchiveMagicBytes)
        #endif
    }

    /// Header-only classification result for ExclaveCore bundle probing.
    enum BundleInspectionResult: Equatable {
        /// Valid unencrypted ExclaveCore container (`IMG4`, `IM4P(excl)`, or raw `BUND`).
        case exclaveCoreBundle
        /// Not an ExclaveCore container (for example, `IM4P(krnl)`, Mach-O, or another file).
        case notExclaveCoreBundle
    }

    /// Inspects `url` with O(1) header reads only (never decompressing or
    /// writing to disk) to determine whether it is an ExclaveCore bundle.
    ///
    /// - Returns: `.exclaveCoreBundle` when `url` is a supported unencrypted
    ///   ExclaveCore container in an official build; `.notExclaveCoreBundle`
    ///   when `url` is another format (such as `IM4P(krnl)` or Mach-O).
    /// - Throws: `RuntimeFileError.exclaveSupportUnavailableInThisBuild` in
    ///   open-source builds when `url` matches an ExclaveCore bundle header;
    ///   `RuntimeFileError.unreadableContent` in official builds when `url` is
    ///   recognized as an ExclaveCore bundle that is encrypted, unsupported,
    ///   or malformed.
    static func inspectExclaveCoreBundle(at url: URL) throws -> BundleInspectionResult {
        #if MachOExclaveKit
        do {
            _ = try ExclaveBundleContainer.inspect(url: url)
            return .exclaveCoreBundle
        } catch let error as ExclaveError {
            switch error.code {
            case .invalidContainer:
                if looksLikeExclaveCoreBundleHeader(at: url) {
                    throw RuntimeFileError.unreadableContent(url, error.localizedDescription)
                }
                return .notExclaveCoreBundle
            case .unexpectedPayloadType:
                return .notExclaveCoreBundle
            case .unreadableFile:
                throw RuntimeFileError.unreadable(url)
            default:
                throw RuntimeFileError.unreadableContent(url, error.localizedDescription)
            }
        } catch {
            throw RuntimeFileError.unreadableContent(url, error.localizedDescription)
        }
        #else
        if looksLikeExclaveCoreBundleHeader(at: url) {
            throw RuntimeFileError.exclaveSupportUnavailableInThisBuild(url)
        }
        return .notExclaveCoreBundle
        #endif
    }

    #if !MachOExclaveKit
    private static let appleEncryptedArchiveMagicBytes: [UInt8] = [0x41, 0x45, 0x41, 0x31] // "AEA1"
    #endif
    private static let rawBundleReversedMagicBytes: [UInt8] = [0x44, 0x4E, 0x55, 0x42] // "DNUB"
    private static let image4PayloadMagicBytes: [UInt8] = [0x49, 0x4D, 0x34, 0x50] // "IM4P"
    private static let exclavePayloadTypeBytes: [UInt8] = [0x65, 0x78, 0x63, 0x6C] // "excl"
    private static let rawBundleMagicOffset = 8
    private static let rawBundleCommonHeaderSize = 16
    private static let headerProbeByteCount = 64

    private static func readRegularFilePrefix(at url: URL, maximumByteCount: Int) -> [UInt8]? {
        guard url.isFileURL, maximumByteCount > 0 else { return nil }
        let resolvedURL = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let resourceValues = try? resolvedURL.resourceValues(forKeys: [.isRegularFileKey]),
              resourceValues.isRegularFile == true,
              let fileHandle = try? FileHandle(forReadingFrom: resolvedURL)
        else { return nil }
        defer { try? fileHandle.close() }
        guard let prefixData = try? fileHandle.read(upToCount: maximumByteCount) else { return nil }
        return Array(prefixData)
    }

    private static func looksLikeExclaveCoreBundleHeader(at url: URL) -> Bool {
        guard let headerBytes = readRegularFilePrefix(at: url, maximumByteCount: headerProbeByteCount) else {
            return false
        }
        return looksLikeExclaveCoreBundleHeader(headerBytes)
    }

    private static func looksLikeExclaveCoreBundleHeader(_ headerBytes: [UInt8]) -> Bool {
        // Raw BUND carries "DNUB" at byte offsets 8..<12 of its 16-byte common header.
        if headerBytes.count >= rawBundleCommonHeaderSize,
           headerBytes[rawBundleMagicOffset ..< (rawBundleMagicOffset + rawBundleReversedMagicBytes.count)]
           .elementsEqual(rawBundleReversedMagicBytes) {
            return true
        }
        // IMG4 / IM4P starts with an ASN.1 SEQUENCE (0x30) and places "IM4P"
        // followed immediately by a DER string header (<tag>, 0x04) and "excl"
        // within the leading 64 bytes.
        guard headerBytes.first == 0x30 else {
            return false
        }
        let probeLimit = min(headerBytes.count, headerProbeByteCount)
        let requiredRemainingBytes = image4PayloadMagicBytes.count + 2 + exclavePayloadTypeBytes.count
        guard probeLimit >= requiredRemainingBytes else {
            return false
        }
        let lastPossibleStartIndex = probeLimit - requiredRemainingBytes
        for startIndex in 0 ... lastPossibleStartIndex {
            guard headerBytes[startIndex ..< (startIndex + image4PayloadMagicBytes.count)]
                .elementsEqual(image4PayloadMagicBytes) else {
                continue
            }
            let payloadTypeTag = headerBytes[startIndex + image4PayloadMagicBytes.count]
            let payloadTypeLength = headerBytes[startIndex + image4PayloadMagicBytes.count + 1]
            let isASN1StringTag = payloadTypeTag == 0x16 || payloadTypeTag == 0x0C || payloadTypeTag == 0x13
            guard isASN1StringTag, payloadTypeLength == UInt8(exclavePayloadTypeBytes.count) else {
                continue
            }
            let payloadTypeStartIndex = startIndex + image4PayloadMagicBytes.count + 2
            let payloadTypeEndIndex = payloadTypeStartIndex + exclavePayloadTypeBytes.count
            if headerBytes[payloadTypeStartIndex ..< payloadTypeEndIndex].elementsEqual(exclavePayloadTypeBytes) {
                return true
            }
        }
        return false
    }
}
