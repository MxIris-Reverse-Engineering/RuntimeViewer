import Foundation
import FoundationToolbox
import MachOKit
import ObjCIndexing

extension ObjCFieldNameIndex {
    /// Harvests the instance variables of `images`, the images of a dyld
    /// shared cache, one after another, inside a signpost interval, and logs
    /// how many images it read and how long it took.
    ///
    /// Serial on purpose: reading a cache file takes a process-wide lock in
    /// MachOKitExtensions for every address it translates, so harvesting on
    /// several threads takes longer than harvesting on one (about 2.0 to 2.6
    /// seconds against 1.6 for the whole cache in a release build). The engine
    /// starts the harvest in the background with its first section build, so
    /// it is usually done before the first struct is printed.
    static func harvestingInstanceVariables(ofSharedCacheImages images: [MachOFile]) -> ObjCFieldNameIndex {
        ObjCFieldNameHarvest.harvest(images)
    }
}

// MARK: - Harvest

/// `@Loggable`'s and `@Signpostable`'s members are private to the type that
/// declares them, and the extended type is the library's.
@Loggable(.private)
@Signpostable(.private)
private enum ObjCFieldNameHarvest {
    static func harvest(_ images: [MachOFile]) -> ObjCFieldNameIndex {
        // `ContinuousClock` needs macOS 13; this package goes back to 10.15.
        let startTime = DispatchTime.now()
        let index = #signpostInterval("Harvest struct and union field names") {
            ObjCFieldNameIndex(harvestingInstanceVariablesOf: images)
        }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - startTime.uptimeNanoseconds) / 1_000_000_000
        #log(.info, category: .fieldNameHarvest, "Read the instance variables of \(images.count, privacy: .public) images in \(String(format: "%.3f", seconds), privacy: .public) seconds; found named definitions: \(!index.isEmpty, privacy: .public)")
        return index
    }
}

// MARK: - Log Categories

// `#log(category:)` logs to the category and names it in front of each message: `[FieldNameHarvest] …`.
private extension LogCategory {
    static let fieldNameHarvest = LogCategory("FieldNameHarvest", prefixesMessages: true)
}
