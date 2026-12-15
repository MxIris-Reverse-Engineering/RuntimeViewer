import Foundation
import FoundationToolbox
import ObjCIndexing

/// The field name harvests of this process, one per dyld shared cache: every
/// engine of the process on the same cache waits for the same harvest
/// (`RuntimeObjCSectionFactory.fieldNameIndex()`).
///
/// A harvest reads every image of the cache for a second or two in a release
/// build, behind a lock in MachOKitExtensions that the whole process shares.
/// Most processes serve one engine, but a process can hold several — a test
/// process holds dozens — and with one harvest per engine they would read the
/// same cache once each, all at the same time, queueing on that lock and
/// taking the cores from everything else. A harvest's result depends on
/// nothing but its cache, so one is enough.
///
/// **A result lives as long as the process**: one cache, one result, kept
/// after every engine that asked for it is gone. It holds the field names of
/// one cache, and an engine on the same cache made later reads it at once.
///
/// Process-wide state behind a lock, like `RuntimeDerivedData`'s switches:
/// RuntimeViewerCore has no dependency container to put it behind, and nothing
/// replaces it — a test that wants a harvest of its own gives the factory a
/// harvest closure, which never comes here.
enum RuntimeSharedCacheFieldNameHarvests {
    /// The harvests started so far, by the UUID of the cache's main file.
    private static let harvestsByCacheUUID = Mutex<[UUID: Task<ObjCFieldNameIndex, Never>]>([:])

    /// The field names the instance variables of `imageFiles`' cache name,
    /// harvested once for the process: waits for the harvest of that cache,
    /// starting it unless it has started. An empty index when there is no
    /// cache.
    static func fieldNameIndex(of imageFiles: RuntimeSharedCacheImageFiles?) async -> ObjCFieldNameIndex {
        guard let imageFiles else { return ObjCFieldNameIndex() }
        return await harvest(ofCacheIdentifiedBy: imageFiles.cacheUUID) {
            ObjCFieldNameIndex.harvestingInstanceVariables(ofSharedCacheImages: imageFiles.imageFiles)
        }
        .value
    }

    /// The harvest of the cache `cacheUUID` names: the one already started,
    /// or a new one that runs `harvest` detached, at utility priority —
    /// nothing but a struct print waits for it. `harvest` runs at most once
    /// per cache UUID; a later caller's is dropped.
    ///
    /// `fieldNameIndex(of:)` is the way in; a test calls this directly with a
    /// UUID of its own and a harvest it counts.
    static func harvest(
        ofCacheIdentifiedBy cacheUUID: UUID,
        harvesting harvest: @escaping @Sendable () -> ObjCFieldNameIndex
    ) -> Task<ObjCFieldNameIndex, Never> {
        harvestsByCacheUUID.withLock { harvests in
            if let startedHarvest = harvests[cacheUUID] {
                return startedHarvest
            }
            let newHarvest = Task.detached(priority: .utility) {
                harvest()
            }
            harvests[cacheUUID] = newHarvest
            return newHarvest
        }
    }
}
