public import Foundation
public import RuntimeViewerCommunication
import MachOKit
import MachODependencies

/// A file that file mode reads — a Mach-O file, a bundle, a folder or a dyld
/// shared cache on disk — and where the images it links come from when they
/// are not inside it.
///
/// What a file engine is made of. It travels from the app to the process
/// that reads the file as that process's launch payload, so it is `Codable`.
/// The engine's identity is the URL alone (`RuntimeSource.file`); everything
/// else here is configuration, so pairing a file with another dyld shared
/// cache keeps its bookmarks and settings.
public struct RuntimeFile: Sendable, Hashable, Codable {
    /// What kind of file `url` names.
    public enum Content: Sendable, Hashable, Codable {
        /// A thin Mach-O file, or one slice of a fat one.
        case machO(slice: Slice?)
        /// A bundle: its main executable and every Mach-O image inside it.
        case bundle
        /// A folder — a directory that is no bundle: every Mach-O image inside
        /// it and inside the apps, frameworks and folders below it.
        case folder
        /// The main file of a dyld shared cache; its subcaches lie next to it.
        case dyldSharedCache
        /// An Apple kernelcache (`MH_FILESET` or compressed container).
        case kernelCache
        /// An Apple ExclaveCore firmware bundle (`IMG4`, `IM4P(excl)`, or raw `BUND`).
        case exclaveCoreBundle
    }

    /// One slice of a fat file, by its CPU type and subtype.
    public struct Slice: Sendable, Hashable, Codable {
        public let cpuType: Int32
        public let cpuSubtype: Int32

        public init(cpuType: Int32, cpuSubtype: Int32) {
            self.cpuType = cpuType
            self.cpuSubtype = cpuSubtype
        }
    }

    /// Where the images a Mach-O file, a bundle or a folder links come from,
    /// when they are not inside it.
    public enum DependencyCache: Sendable, Hashable, Codable {
        /// This Mac's dyld shared cache.
        case systemDyldSharedCache
        /// This Mac's DriverKit dyld shared cache.
        case systemDriverKitDyldSharedCache
        /// This Mac's active boot kernelcache (official builds only).
        case systemKernelCache
        /// This Mac's ExclaveKit dyld shared cache (official builds on Exclave-capable Macs, M5 / A18 Pro and later).
        case systemExclaveKitDyldSharedCache
        /// A dyld shared cache read from disk, by the URL of its main file.
        case dyldSharedCache(URL)
    }

    /// The platform a file was built for and a version: the SDK's for a Mach-O
    /// file, a bundle or a folder, the operating system's for a dyld shared
    /// cache.
    public struct Platform: Sendable, Hashable, Codable {
        /// `macOS`, `macCatalyst`, `iOS`, `iOSSimulator`, `tvOS`, `watchOS`,
        /// `visionOS`, their simulators, `driverKit`, their ExclaveCore and
        /// ExclaveKit variants — or the load command's own description for a
        /// platform outside that list.
        public let name: String
        public let version: String

        public init(name: String, version: String) {
            self.name = name
            self.version = version
        }

        /// Human-readable platform name (`"driverKit"` -> `"DriverKit"`,
        /// `"iOSSimulator"` -> `"iOS Simulator"`,
        /// `"macOSExclaveKit"` -> `"macOS ExclaveKit"`).
        public var displayName: String {
            Self.displayName(for: name)
        }

        private static let exclaveKitPlatformNames: Set<String> = [
            "macOSExclaveKit",
            "iOSExclaveKit",
            "tvOSExclaveKit",
            "watchOSExclaveKit",
            "visionOSExclaveKit",
        ]

        /// Whether this platform is one of Apple's ExclaveKit platforms
        /// (`macOSExclaveKit`, `iOSExclaveKit`, `tvOSExclaveKit`,
        /// `watchOSExclaveKit`, or `visionOSExclaveKit`).
        public var isExclaveKit: Bool {
            Self.exclaveKitPlatformNames.contains(name)
        }

        /// Canonical persisted platform name for a Mach-O build platform.
        static func name(of platform: MachOKit.Platform) -> String {
            switch platform {
            case .macOS: "macOS"
            case .macCatalyst: "macCatalyst"
            case .iOS: "iOS"
            case .iOSSimulator: "iOSSimulator"
            case .tvOS: "tvOS"
            case .tvOSSimulator: "tvOSSimulator"
            case .watchOS: "watchOS"
            case .watchOSSimulator: "watchOSSimulator"
            case .visionOS: "visionOS"
            case .visionOSSimulator: "visionOSSimulator"
            case .driverKit: "driverKit"
            case .macOSExclaveCore: "macOSExclaveCore"
            case .macOSExclaveKit: "macOSExclaveKit"
            case .iOSExclaveCore: "iOSExclaveCore"
            case .iOSExclaveKit: "iOSExclaveKit"
            case .tvOSExclaveCore: "tvOSExclaveCore"
            case .tvOSExclaveKit: "tvOSExclaveKit"
            case .watchOSExclaveCore: "watchOSExclaveCore"
            case .watchOSExclaveKit: "watchOSExclaveKit"
            case .visionOSExclaveCore: "visionOSExclaveCore"
            case .visionOSExclaveKit: "visionOSExclaveKit"
            default: platform.description
            }
        }

        /// Formats a persisted ``name`` for user-facing labels.
        public static func displayName(for platformName: String) -> String {
            switch platformName {
            case "macCatalyst": "Mac Catalyst"
            case "iOSSimulator": "iOS Simulator"
            case "tvOSSimulator": "tvOS Simulator"
            case "watchOSSimulator": "watchOS Simulator"
            case "visionOSSimulator": "visionOS Simulator"
            case "driverKit": "DriverKit"
            case "macOSExclaveCore": "macOS ExclaveCore"
            case "macOSExclaveKit": "macOS ExclaveKit"
            case "iOSExclaveCore": "iOS ExclaveCore"
            case "iOSExclaveKit": "iOS ExclaveKit"
            case "tvOSExclaveCore": "tvOS ExclaveCore"
            case "tvOSExclaveKit": "tvOS ExclaveKit"
            case "watchOSExclaveCore": "watchOS ExclaveCore"
            case "watchOSExclaveKit": "watchOS ExclaveKit"
            case "visionOSExclaveCore": "visionOS ExclaveCore"
            case "visionOSExclaveKit": "visionOS ExclaveKit"
            default: platformName
            }
        }
    }

    /// The file, standardized, with symbolic links resolved.
    public let url: URL

    public let content: Content

    /// `nil` reads the file alone. Ignored for a dyld shared cache, which is
    /// its own.
    public var dependencyCache: DependencyCache?

    /// What the file says it was built for, or `nil` when it says nothing. A
    /// folder says what the first image a breadth-first walk of it meets says;
    /// see `RuntimeDirectoryImageScanner.firstImage(in:)`.
    public let platform: Platform?

    /// What menus show: the bundle's, the folder's or the file's name, or the
    /// platform, version and architecture of a dyld shared cache.
    public let displayName: String

    /// Whether this file is a standalone kernel extension (`MH_KEXT_BUNDLE` or
    /// `.kext` bundle), which pairs by default with `.systemKernelCache` on
    /// official macOS builds.
    public let isKernelExtension: Bool

    /// Whether this file (or a folder's first image) targets one of Apple's
    /// ExclaveKit platforms (`macOSExclaveKit`, `iOSExclaveKit`,
    /// `tvOSExclaveKit`, `watchOSExclaveKit`, or `visionOSExclaveKit`).
    public let isExclaveKitBinary: Bool

    private enum CodingKeys: String, CodingKey {
        case url
        case content
        case dependencyCache
        case platform
        case displayName
        case isKernelExtension
        case isExclaveKitBinary
    }

    public init(
        url: URL,
        content: Content,
        dependencyCache: DependencyCache? = nil,
        platform: Platform?,
        displayName: String,
        isKernelExtension: Bool = false,
        isExclaveKitBinary: Bool = false
    ) {
        self.url = url
        self.content = content
        self.dependencyCache = dependencyCache
        self.platform = platform
        self.displayName = displayName
        self.isKernelExtension = isKernelExtension
        self.isExclaveKitBinary = isExclaveKitBinary
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.url = try container.decode(URL.self, forKey: .url)
        self.content = try container.decode(Content.self, forKey: .content)
        self.dependencyCache = try container.decodeIfPresent(DependencyCache.self, forKey: .dependencyCache)
        self.platform = try container.decodeIfPresent(Platform.self, forKey: .platform)
        self.displayName = try container.decode(String.self, forKey: .displayName)
        self.isKernelExtension = try container.decodeIfPresent(Bool.self, forKey: .isKernelExtension) ?? false
        self.isExclaveKitBinary = try container.decodeIfPresent(Bool.self, forKey: .isExclaveKitBinary) ?? false
    }

    /// Inspects what is at `url`: a bundle — a directory that names an
    /// executable — or else a folder, a dyld shared cache — a subcache stands
    /// for its main file — an ExclaveCore bundle, a kernelcache, or a Mach-O
    /// file, picking the slice of a fat one this Mac prefers. Reads headers
    /// and load commands only, never an image's metadata or payload; of a
    /// folder, only as far as its first image. `dependencyCache` starts out
    /// `nil`.
    ///
    /// Throws `RuntimeFileError`.
    public init(contentsOf url: URL) throws {
        let fileURL = url.standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory) else {
            throw RuntimeFileError.unreadable(fileURL)
        }
        if isDirectory.boolValue {
            if let executableURL = Bundle(url: fileURL)?.executableURL {
                let executable = try Self.machOFile(at: executableURL, preferring: nil)
                let platform = Self.platform(of: executable)
                let isKernelExtension = executable.header.fileType == .kextBundle
                    || fileURL.pathExtension.lowercased() == "kext"
                self.init(
                    url: fileURL,
                    content: .bundle,
                    platform: platform,
                    displayName: fileURL.lastPathComponent,
                    isKernelExtension: isKernelExtension,
                    isExclaveKitBinary: platform?.isExclaveKit == true
                )
                return
            }
            guard let firstImage = RuntimeDirectoryImageScanner.firstImage(in: fileURL) else {
                throw RuntimeFileError.folderWithoutMachOFiles(fileURL)
            }
            let platform = Self.platform(of: firstImage.machOFile)
            self.init(
                url: fileURL,
                content: .folder,
                platform: platform,
                displayName: fileURL.lastPathComponent,
                isExclaveKitBinary: platform?.isExclaveKit == true
            )
            return
        }
        guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw RuntimeFileError.unsupportedContent(fileURL)
        }
        let leadingBytes = try Self.leadingBytes(of: fileURL)
        if RuntimeExclaveKit.isEncryptedAppleArchive(at: fileURL) {
            throw RuntimeFileError.encryptedExclaveArchive(fileURL)
        }
        if leadingBytes.starts(with: Array("dyld_v1".utf8)) {
            let mainCacheURL = Self.mainCacheURL(for: fileURL)
            let cache = try DyldCache(url: mainCacheURL)
            let platform = Self.platform(ofCacheHeader: cache.header)
            let architecture = cache.header.magic
                .replacingOccurrences(of: "dyld_v1", with: "")
                .trimmingCharacters(in: .whitespaces)
            let platformDescription = platform.map { $0.version.isEmpty ? $0.displayName : "\($0.displayName) \($0.version)" } ?? "Unknown Platform"
            self.init(
                url: mainCacheURL,
                content: .dyldSharedCache,
                platform: platform,
                displayName: "\(platformDescription) dyld cache (\(architecture))",
                isExclaveKitBinary: platform?.isExclaveKit == true
            )
            return
        }
        // Inspect ExclaveCore bundles BEFORE kernelcaches so IM4P(excl) is never
        // misrouted through kernelcache container inspection.
        if try RuntimeExclaveKit.inspectExclaveCoreBundle(at: fileURL) == .exclaveCoreBundle {
            self.init(
                url: fileURL,
                content: .exclaveCoreBundle,
                platform: nil,
                displayName: fileURL.lastPathComponent
            )
            return
        }
        #if MachOKernelCache
        if RuntimeKernelCache.isKernelCacheFile(at: fileURL) {
            self.init(
                url: fileURL,
                content: .kernelCache,
                platform: nil,
                displayName: fileURL.lastPathComponent
            )
            return
        }
        #endif
        guard Self.isMachOOrFatMagic(leadingBytes) else {
            throw RuntimeFileError.unsupportedContent(fileURL)
        }
        let machOFile = try Self.machOFile(at: fileURL, preferring: nil)
        let slice: Slice? = Self.isFatMagic(leadingBytes) ? Slice(cpuType: machOFile.header.layout.cputype, cpuSubtype: machOFile.header.layout.cpusubtype) : nil
        let platform = Self.platform(of: machOFile)
        self.init(
            url: fileURL,
            content: .machO(slice: slice),
            platform: platform,
            displayName: fileURL.lastPathComponent,
            isKernelExtension: machOFile.header.fileType == .kextBundle,
            isExclaveKitBinary: platform?.isExclaveKit == true
        )
    }

    public var source: RuntimeSource {
        .file(name: displayName, url: url)
    }
}

// MARK: - Reading Headers

extension RuntimeFile {
    /// The Mach-O file at `url`: the file itself, or the slice of a fat one
    /// `slice` names — the one this Mac prefers when `slice` is `nil`.
    static func machOFile(at url: URL, preferring slice: Slice?) throws -> MachOFile {
        let file: File
        do {
            file = try File.loadFromFile(url: url)
        } catch {
            throw RuntimeFileError.unsupportedContent(url)
        }
        switch file {
        case .machO(let machOFile):
            return machOFile
        case .fat(let fatFile):
            guard let machOFiles = try? fatFile.machOFiles(), !machOFiles.isEmpty else {
                throw RuntimeFileError.noSupportedSlice(url)
            }
            if let slice {
                guard let matching = machOFiles.first(where: { Self.cpuSubtypeMatches($0, slice) }) else {
                    throw RuntimeFileError.noSupportedSlice(url)
                }
                return matching
            }
            guard let preferred = machOFiles.min(by: { Self.slicePreference(of: $0) < Self.slicePreference(of: $1) }),
                  Self.slicePreference(of: preferred) < Int.max
            else {
                throw RuntimeFileError.noSupportedSlice(url)
            }
            return preferred
        }
    }

    /// The order slices are picked in: arm64e, arm64, x86_64; everything
    /// else is never picked by itself.
    private static func slicePreference(of machOFile: MachOFile) -> Int {
        let cpuType = machOFile.header.layout.cputype
        let cpuSubtype = machOFile.header.layout.cpusubtype & ~Int32(bitPattern: 0xFF00_0000)
        switch (cpuType, cpuSubtype) {
        case (Self.cpuTypeARM64, Self.cpuSubtypeARM64E): return 0
        case (Self.cpuTypeARM64, _): return 1
        case (Self.cpuTypeX86_64, _): return 2
        default: return .max
        }
    }

    /// `CPU_TYPE_ARM64`, `CPU_SUBTYPE_ARM64E` and `CPU_TYPE_X86_64` from
    /// `<mach/machine.h>`, whose macros do not import into Swift.
    private static var cpuTypeARM64: Int32 { 0x0100_000C }
    private static var cpuSubtypeARM64E: Int32 { 2 }
    private static var cpuTypeX86_64: Int32 { 0x0100_0007 }

    private static func cpuSubtypeMatches(_ machOFile: MachOFile, _ slice: Slice) -> Bool {
        let capabilityMask = ~Int32(bitPattern: 0xFF00_0000)
        return machOFile.header.layout.cputype == slice.cpuType
            && machOFile.header.layout.cpusubtype & capabilityMask == slice.cpuSubtype & capabilityMask
    }

    static func platform(of machO: some MachORepresentable) -> Platform? {
        let platforms = DependencyPlatforms.platforms(of: machO)
        // A zippered image declares macOS and Mac Catalyst; it is a macOS one.
        let chosen: MachOKit.Platform? = platforms.contains(.macOS) ? .macOS : platforms.sorted { $0.rawValue < $1.rawValue }.first
        guard let chosen else { return nil }
        let loadCommands = machO.loadCommands
        let sdk: MachOKit.Version? = loadCommands.infos(of: LoadCommand.buildVersion).first { $0.platform == chosen }?.sdk
            ?? loadCommands.info(of: LoadCommand.versionMinMacosx)?.sdk
            ?? loadCommands.info(of: LoadCommand.versionMinIphoneos)?.sdk
            ?? loadCommands.info(of: LoadCommand.versionMinTvos)?.sdk
            ?? loadCommands.info(of: LoadCommand.versionMinWatchos)?.sdk
        return Platform(name: Self.name(of: chosen), version: sdk.map(Self.versionString) ?? "")
    }

    static func platform(ofCacheHeader header: DyldCacheHeader) -> Platform? {
        guard header.platform != .unknown else { return nil }
        return Platform(name: Self.name(of: header.platform), version: Self.versionString(header.osVersion))
    }

    static func name(of platform: MachOKit.Platform) -> String {
        Platform.name(of: platform)
    }

    static func versionString(_ version: MachOKit.Version) -> String {
        version.patch == 0 ? "\(version.major).\(version.minor)" : "\(version.major).\(version.minor).\(version.patch)"
    }

    private static func leadingBytes(of url: URL) throws -> [UInt8] {
        guard let fileHandle = try? FileHandle(forReadingFrom: url) else {
            throw RuntimeFileError.unreadable(url)
        }
        defer { try? fileHandle.close() }
        return Array((try? fileHandle.read(upToCount: 16)) ?? Data())
    }

    /// Whether `bytes`, a file's first eight, begin a thin or a fat Mach-O
    /// file.
    static func isMachOOrFatMagic(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 4 else { return false }
        let magics: Set<[UInt8]> = [
            [0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE], // MH_MAGIC_64, MH_MAGIC (little-endian)
            [0xFE, 0xED, 0xFA, 0xCF], [0xFE, 0xED, 0xFA, 0xCE], // big-endian
        ]
        return magics.contains(Array(bytes.prefix(4))) || isFatMagic(bytes)
    }

    /// `FAT_MAGIC` or `FAT_MAGIC_64`, with an architecture count no Java class
    /// file — which shares the magic — would carry.
    private static func isFatMagic(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 8 else { return false }
        let magic = Array(bytes.prefix(4))
        guard magic == [0xCA, 0xFE, 0xBA, 0xBE] || magic == [0xCA, 0xFE, 0xBA, 0xBF] else { return false }
        let architectureCount = UInt32(bytes[4]) << 24 | UInt32(bytes[5]) << 16 | UInt32(bytes[6]) << 8 | UInt32(bytes[7])
        return architectureCount > 0 && architectureCount < 32
    }

    /// A subcache — `dyld_shared_cache_arm64e.01`, `.symbols` — stands for the
    /// main cache file next to it.
    private static func mainCacheURL(for url: URL) -> URL {
        let pathExtension = url.pathExtension
        guard !pathExtension.isEmpty,
              pathExtension == "symbols" || pathExtension.allSatisfy(\.isNumber)
        else { return url }
        let mainURL = url.deletingPathExtension()
        return FileManager.default.fileExists(atPath: mainURL.path) ? mainURL : url
    }
}
