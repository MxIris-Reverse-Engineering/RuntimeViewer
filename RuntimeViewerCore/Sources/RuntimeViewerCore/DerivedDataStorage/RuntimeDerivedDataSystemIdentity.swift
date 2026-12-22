public import Foundation
import MachOKit

/// The system a piece of derived data was produced on: what makes the images
/// of the dyld shared cache the ones it was produced from. Its
/// `directoryName` is the name of the directory that data is kept under, so
/// a system update — a new build, a new shared cache — finds nothing stored.
public struct RuntimeDerivedDataSystemIdentity: Hashable, Sendable {
    /// Raw values match `RuntimeFile.Platform.name`.
    public enum Platform: String, Hashable, Sendable, CaseIterable {
        case macOS
        case macCatalyst
        case iOS
        case iOSSimulator
        case tvOS
        case tvOSSimulator
        case watchOS
        case watchOSSimulator
        case visionOS
        case visionOSSimulator
        case driverKit
        case macOSExclaveKit
        case iOSExclaveKit
        case tvOSExclaveKit
        case watchOSExclaveKit
        case visionOSExclaveKit

        /// Maps a Mach-O build platform to its derived-data shared cache
        /// platform, or `nil` for platforms without dyld shared cache derived
        /// data (such as ExclaveCore).
        init?(_ machOPlatform: MachOKit.Platform) {
            self.init(rawValue: RuntimeFile.Platform.name(of: machOPlatform))
        }

        /// Whether this Mac's own processes or built-in caches belong to this
        /// system's OS build: the platforms of a system directory, as opposed
        /// to an external file cache's.
        var isThisMacsOwn: Bool {
            self == .macOS || self == .macCatalyst || self == .driverKit || self == .macOSExclaveKit
        }
    }

    /// What every file cache's directory name begins with.
    public static let fileDirectoryNamePrefix = "File-"

    /// The platform of the process: a Mac Catalyst process reads the same
    /// shared cache through other images, `/System/iOSSupport` among them.
    public let platform: Platform

    /// `ProcessInfo.operatingSystemVersion`, such as "27.2" — for people
    /// reading the directory name; the build decides.
    public let operatingSystemVersion: String

    /// `sysctl kern.osversion`, such as "26B5112a".
    public let operatingSystemBuild: String

    /// `DyldCacheLoaded.current?.mainCacheHeader.uuid`.
    public let sharedCacheUUID: UUID

    /// Whether this is a dyld shared cache read from disk by the file
    /// service rather than the one this Mac runs: a cache header carries no
    /// build, so its UUID tells it apart, and its directory is no system
    /// update's to clean up.
    public let isFileCache: Bool

    /// Whether a file cache's images were read with the names its `.symbols`
    /// file gives their local symbols. The interfaces printed without them
    /// say less, and the file can be put beside the cache later, so the two
    /// are kept apart.
    public let hasUnmappedLocalSymbols: Bool

    public init(platform: Platform, operatingSystemVersion: String, operatingSystemBuild: String, sharedCacheUUID: UUID) {
        self.init(platform: platform, operatingSystemVersion: operatingSystemVersion, operatingSystemBuild: operatingSystemBuild, sharedCacheUUID: sharedCacheUUID, isFileCache: false, hasUnmappedLocalSymbols: false)
    }

    private init(platform: Platform, operatingSystemVersion: String, operatingSystemBuild: String, sharedCacheUUID: UUID, isFileCache: Bool, hasUnmappedLocalSymbols: Bool) {
        self.platform = platform
        self.operatingSystemVersion = Self.directoryNameComponent(operatingSystemVersion)
        self.operatingSystemBuild = Self.directoryNameComponent(operatingSystemBuild)
        self.sharedCacheUUID = sharedCacheUUID
        self.isFileCache = isFileCache
        self.hasUnmappedLocalSymbols = hasUnmappedLocalSymbols
    }

    /// The identity of a dyld shared cache read from disk, from its header;
    /// `nil` for a platform derived data does not name.
    public static func fileCache(_ summary: RuntimeDyldSharedCacheSummary) -> RuntimeDerivedDataSystemIdentity? {
        guard let platformName = summary.platform?.name, let platform = Platform(rawValue: platformName) else { return nil }
        return RuntimeDerivedDataSystemIdentity(
            platform: platform,
            operatingSystemVersion: summary.platform?.version ?? "",
            operatingSystemBuild: "",
            sharedCacheUUID: summary.uuid,
            isFileCache: true,
            hasUnmappedLocalSymbols: summary.hasUnmappedLocalSymbols
        )
    }

    /// "<platform>-<version>-<build>-<shared cache UUID>", or for a file
    /// cache "File-<platform>-<version>-<shared cache UUID>", followed by
    /// "-Symbols" when its local symbols' names were read.
    public var directoryName: String {
        if isFileCache {
            let symbolsSuffix = hasUnmappedLocalSymbols ? "-Symbols" : ""
            return "\(Self.fileDirectoryNamePrefix)\(platform.rawValue)-\(operatingSystemVersion)-\(sharedCacheUUID.uuidString)\(symbolsSuffix)"
        }
        return "\(platform.rawValue)-\(operatingSystemVersion)-\(operatingSystemBuild)-\(sharedCacheUUID.uuidString)"
    }

    /// Whether a system directory's name is a file cache's.
    static func isFileCacheDirectory(named directoryName: String) -> Bool {
        directoryName.hasPrefix(fileDirectoryNamePrefix)
    }

    /// This process's system; `nil` when the process maps no shared cache,
    /// cannot read its build, or runs on a platform derived data does not
    /// serve.
    public static func current() -> RuntimeDerivedDataSystemIdentity? {
        #if os(macOS) || targetEnvironment(macCatalyst)
        guard let sharedCache = DyldCacheLoaded.current,
              let operatingSystemBuild = Self.kernelString(named: "kern.osversion"), !operatingSystemBuild.isEmpty
        else { return nil }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let versionString = version.patchVersion == 0
            ? "\(version.majorVersion).\(version.minorVersion)"
            : "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        return RuntimeDerivedDataSystemIdentity(
            // A runtime question, not `targetEnvironment(macCatalyst)`: the
            // Mac Catalyst service runs this code from a plug-in built for
            // macOS.
            platform: ProcessInfo.processInfo.isMacCatalystApp ? .macCatalyst : .macOS,
            operatingSystemVersion: versionString,
            operatingSystemBuild: operatingSystemBuild,
            sharedCacheUUID: sharedCache.mainCacheHeader.uuid
        )
        #else
        return nil
        #endif
    }

    /// This Mac's DriverKit shared cache identity under the running OS build;
    /// `nil` when no DriverKit shared cache is installed or readable, or when
    /// the build cannot be read.
    public static func currentDriverKit(cacheURL: URL? = RuntimeDriverKitSharedCache.mainFileURL()) -> RuntimeDerivedDataSystemIdentity? {
        #if os(macOS) || targetEnvironment(macCatalyst)
        guard let cacheURL,
              let summary = try? RuntimeDyldSharedCacheSummary(contentsOf: cacheURL),
              let operatingSystemBuild = Self.kernelString(named: "kern.osversion"), !operatingSystemBuild.isEmpty
        else { return nil }
        let versionString: String
        if let summaryVersion = summary.platform?.version, !summaryVersion.isEmpty {
            versionString = summaryVersion
        } else {
            let version = ProcessInfo.processInfo.operatingSystemVersion
            versionString = version.patchVersion == 0
                ? "\(version.majorVersion).\(version.minorVersion)"
                : "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        }
        return RuntimeDerivedDataSystemIdentity(
            platform: .driverKit,
            operatingSystemVersion: versionString,
            operatingSystemBuild: operatingSystemBuild,
            sharedCacheUUID: summary.uuid
        )
        #else
        return nil
        #endif
    }

    /// This Mac's ExclaveKit shared cache identity under the running OS build;
    /// `nil` when no ExclaveKit shared cache is installed or readable (including
    /// all open-source builds and Macs without ExclaveOS), or when the build cannot be read.
    public static func currentExclaveKit(cacheURL: URL? = RuntimeExclaveKit.hostCacheURL()) -> RuntimeDerivedDataSystemIdentity? {
        #if os(macOS) || targetEnvironment(macCatalyst)
        guard let cacheURL,
              let summary = try? RuntimeDyldSharedCacheSummary(contentsOf: cacheURL),
              let operatingSystemBuild = Self.kernelString(named: "kern.osversion"), !operatingSystemBuild.isEmpty
        else { return nil }
        let versionString: String
        if let summaryVersion = summary.platform?.version, !summaryVersion.isEmpty {
            versionString = summaryVersion
        } else {
            let version = ProcessInfo.processInfo.operatingSystemVersion
            versionString = version.patchVersion == 0
                ? "\(version.majorVersion).\(version.minorVersion)"
                : "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        }
        return RuntimeDerivedDataSystemIdentity(
            platform: .macOSExclaveKit,
            operatingSystemVersion: versionString,
            operatingSystemBuild: operatingSystemBuild,
            sharedCacheUUID: summary.uuid
        )
        #else
        return nil
        #endif
    }

    /// The build in a name `directoryName` made, `nil` for any other name —
    /// what the cleanup decides a system directory by.
    static func operatingSystemBuild(ofDirectoryNamed directoryName: String) -> String? {
        let components = directoryName.split(separator: "-", omittingEmptySubsequences: false)
        // The UUID string itself holds four hyphens.
        guard components.count == 8,
              Platform(rawValue: String(components[0]))?.isThisMacsOwn == true,
              UUID(uuidString: components[3...].joined(separator: "-")) != nil,
              !components[2].isEmpty
        else { return nil }
        return String(components[2])
    }

    /// Letters, digits and dots only, so a name always splits back into its
    /// four parts.
    private static func directoryNameComponent(_ string: String) -> String {
        String(string.map { character in
            character.isASCII && (character.isLetter || character.isNumber || character == ".") ? character : "_"
        })
    }

    private static func kernelString(named name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}
