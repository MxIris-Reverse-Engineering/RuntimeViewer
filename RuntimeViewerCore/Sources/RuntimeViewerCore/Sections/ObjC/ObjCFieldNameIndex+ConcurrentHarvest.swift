import Foundation
import FoundationToolbox
import MachOKit
import ObjCIndexing

extension ObjCFieldNameIndex {
    /// Harvests the instance variables of `images` in chunks of `chunkSize`
    /// on a task group and merges the chunks in order, so the result equals
    /// `ObjCFieldNameIndex(harvestingInstanceVariablesOf: images)`.
    ///
    /// The library harvests one image after another; reading a whole dyld
    /// shared cache that way takes about 1.7 seconds in a release build, which
    /// the first struct an engine prints waits for. Spread over the cores, the
    /// wait drops under a second.
    static func harvestingInstanceVariables(
        concurrentlyOf images: [MachOFile],
        chunkSize: Int = 64
    ) async -> ObjCFieldNameIndex {
        await ObjCFieldNameHarvest.harvest(images, chunkSize: chunkSize)
    }
}

// MARK: - Harvest

/// `@Loggable`'s and `@Signpostable`'s members are private to the type that
/// declares them, and the extended type is the library's.
@Loggable(.private)
@Signpostable(.private)
private enum ObjCFieldNameHarvest {
    /// A run of images carried to the child task that reads it. `MachOFile`
    /// is not `Sendable`; each chunk is read by its task alone.
    private struct Chunk: @unchecked Sendable {
        let images: ArraySlice<MachOFile>
    }

    static func harvest(_ images: [MachOFile], chunkSize: Int) async -> ObjCFieldNameIndex {
        // `ContinuousClock` needs macOS 13; this package goes back to 10.15.
        let startTime = DispatchTime.now()
        let index = await #signpostInterval("Harvest struct and union field names") {
            await harvestInChunks(images, chunkSize: max(chunkSize, 1))
        }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - startTime.uptimeNanoseconds) / 1_000_000_000
        #log(.info, category: .fieldNameHarvest, "Read the instance variables of \(images.count, privacy: .public) images in \(String(format: "%.3f", seconds), privacy: .public) seconds; found named definitions: \(!index.isEmpty, privacy: .public)")
        return index
    }

    private static func harvestInChunks(_ images: [MachOFile], chunkSize: Int) async -> ObjCFieldNameIndex {
        let chunkStarts = Array(stride(from: images.startIndex, to: images.endIndex, by: chunkSize))
        var indexesByChunk = [ObjCFieldNameIndex?](repeating: nil, count: chunkStarts.count)
        await withTaskGroup(of: (chunkNumber: Int, index: ObjCFieldNameIndex).self) { group in
            for (chunkNumber, chunkStart) in chunkStarts.enumerated() {
                let chunk = Chunk(images: images[chunkStart ..< min(chunkStart + chunkSize, images.endIndex)])
                group.addTask {
                    (chunkNumber, ObjCFieldNameIndex(harvestingInstanceVariablesOf: chunk.images))
                }
            }
            for await chunkResult in group {
                indexesByChunk[chunkResult.chunkNumber] = chunkResult.index
            }
        }
        var mergedIndex = ObjCFieldNameIndex()
        for chunkIndex in indexesByChunk {
            if let chunkIndex {
                mergedIndex.merge(chunkIndex)
            }
        }
        return mergedIndex
    }
}

// MARK: - Log Categories

// `#log(category:)` logs to the category and names it in front of each message: `[FieldNameHarvest] …`.
private extension LogCategory {
    static let fieldNameHarvest = LogCategory("FieldNameHarvest", prefixesMessages: true)
}
