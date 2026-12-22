public import Foundation
import MachOKit
import MachOKitExtensions

/// What a dyld shared cache's header says about it: enough to show the cache
/// and to pair files with it, without opening it again.
public struct RuntimeDyldSharedCacheSummary: Sendable, Hashable {
    /// The cache's main file — not a subcache, nor its symbols file.
    public let mainFileURL: URL

    /// The operating system the cache belongs to, and its version.
    public let platform: RuntimeFile.Platform?

    /// The architecture its magic names, such as `arm64e`.
    public let architecture: String

    public let uuid: UUID

    /// Whether the names of the local symbols the cache keeps out of its
    /// images can be read, as an iOS cache's can from the `.symbols` file
    /// beside it. `false` for a cache that keeps them in its images, as this
    /// Mac's does.
    public let hasUnmappedLocalSymbols: Bool

    init(
        mainFileURL: URL,
        platform: RuntimeFile.Platform?,
        architecture: String,
        uuid: UUID,
        hasUnmappedLocalSymbols: Bool = false
    ) {
        self.mainFileURL = mainFileURL
        self.platform = platform
        self.architecture = architecture
        self.uuid = uuid
        self.hasUnmappedLocalSymbols = hasUnmappedLocalSymbols
    }

    /// Reads the header of the cache at `url`, which may name the main file,
    /// a subcache or the symbols file. Throws `RuntimeFileError` when
    /// it is no dyld shared cache.
    public init(contentsOf url: URL) throws {
        let file = try RuntimeFile(contentsOf: url)
        guard case .dyldSharedCache = file.content else {
            throw RuntimeFileError.unsupportedContent(url)
        }
        let cache: DyldCache
        do {
            cache = try DyldCache(url: file.url)
        } catch {
            throw RuntimeFileError.unreadable(file.url)
        }
        self.mainFileURL = file.url
        self.platform = file.platform
        self.architecture = cache.header.magic
            .replacingOccurrences(of: "dyld_v1", with: "")
            .trimmingCharacters(in: .whitespaces)
        self.uuid = cache.header.uuid
        self.hasUnmappedLocalSymbols = cache.hasUnmappedLocalSymbols
    }
}
