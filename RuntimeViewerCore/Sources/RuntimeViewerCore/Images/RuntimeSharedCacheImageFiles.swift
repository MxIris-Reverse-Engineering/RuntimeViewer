import Foundation
import MachOKit

/// The images of one dyld shared cache, read from the cache's files, with the
/// UUID of its main cache file: what a catalog hands the field name harvest
/// (`RuntimeImageCatalog.sharedCacheImageFiles()`). The UUID names the cache,
/// so every engine of a process on the same cache shares one harvest of it
/// (`RuntimeSharedCacheFieldNameHarvests`).
///
/// `@unchecked Sendable`: `MachOFile` is not `Sendable`, and the harvest reads
/// these images on a task of its own. Nothing writes to them; reading a cache
/// file from several threads is what every engine already does.
struct RuntimeSharedCacheImageFiles: @unchecked Sendable {
    /// The UUID in the header of the cache's main file.
    let cacheUUID: UUID

    /// The cache's images, one per install name, in the cache's order.
    let imageFiles: [MachOFile]

    /// The images of `cache`, one per install name, in the cache's order.
    init(of cache: FullDyldCache) {
        var seenImagePaths: Set<String> = []
        self.init(
            cacheUUID: cache.mainCacheHeader.uuid,
            imageFiles: cache.machOFiles().filter { machOFile in
                seenImagePaths.insert(machOFile.imagePath).inserted
            }
        )
    }

    init(cacheUUID: UUID, imageFiles: [MachOFile]) {
        self.cacheUUID = cacheUUID
        self.imageFiles = imageFiles
    }
}
