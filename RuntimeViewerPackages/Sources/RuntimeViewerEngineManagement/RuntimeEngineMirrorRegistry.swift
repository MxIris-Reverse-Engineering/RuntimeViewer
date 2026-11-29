import Foundation
import OrderedCollections
import RuntimeViewerCore
import RuntimeViewerCommunication

/// Pure state container for the per-source mirror reconcile logic.
///
/// Splits the dictionary writes that used to live inline in
/// `RuntimeEngineManager.handleEngineListChanged` and the two cleanup paths,
/// so the reconcile rules can be exercised by unit tests without spinning up
/// the full network stack.
///
/// Threading: every method is `@MainActor` isolated. All callers must hop to
/// the main actor before invoking; the type does not provide its own lock.
@MainActor
public final class RuntimeEngineMirrorRegistry {

    public typealias EngineFactory = (RuntimeRemoteEngineDescriptor) -> RuntimeEngine

    /// Mirrored engine instances keyed by descriptor `engineID`.
    public private(set) var engines: OrderedDictionary<String, RuntimeEngine> = [:]

    /// Maps a mirrored engine's `engineID` to the direct upstream that reported it
    /// (i.e. the peer we received the descriptor from), by the upstream's key — the
    /// caller's name for the route the list came over, never the host behind it.
    /// Two mirrored engines with the same originating host may have different owners
    /// if they arrived via different peers. First-come-first-served: if two peers
    /// report the same engineID, the first one owns it and subsequent duplicates are
    /// ignored until the owner drops it.
    ///
    /// One key per route, because several peers can share a host: every
    /// RuntimeViewer on one Mac advertises that Mac's device ID. Filed under it,
    /// each one's list read as the other's having shrunk, and the two kept
    /// removing and rebuilding each other's mirrors.
    public private(set) var ownership: [String: String] = [:]

    /// Last descriptor ID set received from each direct upstream, keyed by the
    /// upstream's key (see `ownership`). Used for per-source dedup: a repeat push from
    /// source B that matches B's previous payload is skipped, without any interaction
    /// with other sources' state.
    public private(set) var lastDescriptorIDsBySource: [String: Set<String>] = [:]

    public init() {}

    // MARK: - Reconcile

    public enum ReconcileOutcome: Equatable {
        case skippedDuplicate
        case applied(removed: [Removal], added: [Addition])

        public struct Removal: Equatable {
            public let engineID: String
            public let engine: RuntimeEngine
            public static func == (leftRemoval: Removal, rightRemoval: Removal) -> Bool {
                leftRemoval.engineID == rightRemoval.engineID && leftRemoval.engine === rightRemoval.engine
            }
        }

        public struct Addition: Equatable {
            public let descriptor: RuntimeRemoteEngineDescriptor
            public let engine: RuntimeEngine
            public static func == (leftAddition: Addition, rightAddition: Addition) -> Bool {
                leftAddition.descriptor.engineID == rightAddition.descriptor.engineID && leftAddition.engine === rightAddition.engine
            }
        }
    }

    /// Reconcile descriptors from a single direct upstream, named by `upstream`
    /// (see `ownership` for what the key must identify).
    ///
    /// Steps:
    /// 1. Drop descriptors whose `originChain` already names this host (cycle).
    ///    A chain names us by `localInstanceID` — or by `advertisedServiceName`,
    ///    because a peer that browsed us before our TXT record arrived had no
    ///    instance ID to record and fell back to the service name. Older peers
    ///    never stop doing that, so the check on the receiving side is what
    ///    keeps their ghost of us from mirroring back in.
    /// 2. Per-source dedup: if this source's last payload was identical, skip everything.
    /// 3. Per-source reconcile: remove engines previously owned by this source that no
    ///    longer appear in the new payload.
    /// 4. Add new engines (first-come-first-served — skip if engineID already owned).
    @discardableResult
    public func reconcile(
        descriptors: [RuntimeRemoteEngineDescriptor],
        fromUpstream upstream: String,
        localInstanceID: String,
        advertisedServiceName: String? = nil,
        engineFactory: EngineFactory
    ) -> ReconcileOutcome {
        let filteredDescriptors = descriptors.filter { descriptor in
            if descriptor.originChain.contains(localInstanceID) { return false }
            if let advertisedServiceName, descriptor.originChain.contains(advertisedServiceName) { return false }
            return true
        }

        let newIDSet = Set(filteredDescriptors.map(\.engineID))
        let previousIDSet = lastDescriptorIDsBySource[upstream] ?? []
        if newIDSet == previousIDSet {
            return .skippedDuplicate
        }
        lastDescriptorIDsBySource[upstream] = newIDSet

        let currentIDsFromThisSource = Set(
            ownership.compactMap { (id, owner) in
                owner == upstream ? id : nil
            }
        )

        var removals: [ReconcileOutcome.Removal] = []
        for id in currentIDsFromThisSource.subtracting(newIDSet) {
            if let engine = engines.removeValue(forKey: id) {
                removals.append(.init(engineID: id, engine: engine))
            }
            ownership.removeValue(forKey: id)
        }

        var additions: [ReconcileOutcome.Addition] = []
        for descriptor in filteredDescriptors {
            guard engines[descriptor.engineID] == nil else { continue }
            let engine = engineFactory(descriptor)
            engines[descriptor.engineID] = engine
            ownership[descriptor.engineID] = upstream
            additions.append(.init(descriptor: descriptor, engine: engine))
        }

        return .applied(removed: removals, added: additions)
    }

    // MARK: - Cleanup

    /// Case 1: the disconnected engine is itself a mirrored entry.
    /// Removes only that specific entry; does not touch dedup cache or other ownership.
    @discardableResult
    public func clearOwnMirror(matching engine: RuntimeEngine) -> [ReconcileOutcome.Removal] {
        let ownIDs = engines.compactMap { (id, mirroredEngine) in
            mirroredEngine === engine ? id : nil
        }
        var removals: [ReconcileOutcome.Removal] = []
        for id in ownIDs {
            if let mirrored = engines.removeValue(forKey: id) {
                removals.append(.init(engineID: id, engine: mirrored))
            }
            ownership.removeValue(forKey: id)
        }
        return removals
    }

    /// Removes every mirrored engine whose recorded direct upstream is `upstream` —
    /// i.e. entries this peer forwarded to us. Also clears the dedup cache for that
    /// source so a later reconnect re-pushes a fresh payload.
    ///
    /// Suitable for the **intermediate-node disconnect** half of a direct-peer
    /// disconnect (A → B → C, B disconnects → drop B's forwarded mirror of C).
    /// On its own this is **not** sufficient when the disconnected peer is the leaf
    /// (C in the chain above): mirrors of C reached us with `ownership = B`, not C,
    /// so they survive this call. Pair with `clearAllWithHostID(hostID:)` for the
    /// leaf half.
    @discardableResult
    public func clearAllOwnedBy(upstream: String) -> [ReconcileOutcome.Removal] {
        let affectedIDs = ownership.compactMap { (id, owner) in
            owner == upstream ? id : nil
        }
        var removals: [ReconcileOutcome.Removal] = []
        for id in affectedIDs {
            if let mirrored = engines.removeValue(forKey: id) {
                removals.append(.init(engineID: id, engine: mirrored))
            }
            ownership.removeValue(forKey: id)
        }
        lastDescriptorIDsBySource.removeValue(forKey: upstream)
        return removals
    }

    /// Everything a direct-peer disconnect must drop, across every identity that
    /// peer's mirrors can be namespaced under.
    ///
    /// Three deliberately overlapping matches:
    ///
    /// - `ownership == upstream` — entries this peer forwarded to us
    ///   (intermediate-node disconnect).
    /// - `engineID` prefixed `"{hostID}/"` — mirrors *of* this peer that reached
    ///   us through some other forwarder (leaf-node disconnect).
    /// - `engineID` prefixed `"{originInstanceID}/"` — the same leaf case, for the
    ///   peer's *own* engines.
    ///
    /// That third match exists because a peer has two identities and stamps a
    /// different one into each kind of descriptor. `buildEngineDescriptors` copies
    /// `engine.hostInfo.hostID`, which is the *device* ID for a Bonjour route that
    /// peer opened, but `RuntimeEngine.init` still defaults `hostInfo.hostID` to
    /// `localInstanceID` — so a Mac's own engines arrive namespaced under its
    /// instance ID while our direct Bonjour route to it is keyed by its device ID.
    /// The two used to coincide (one installation per device); they stopped when
    /// Bonjour identity moved to device level. Without this third match a leaf
    /// Mac's forwarded mirrors outlive the Mac.
    ///
    /// Removing an entry twice is harmless — the later pass no longer sees it.
    @discardableResult
    public func clearAllForDisconnectedPeer(
        upstream: String,
        hostID: String,
        originInstanceID: String?
    ) -> [ReconcileOutcome.Removal] {
        var removals = clearAllOwnedBy(upstream: upstream)
        removals += clearAllWithHostID(hostID: hostID)
        if let originInstanceID, originInstanceID != hostID {
            removals += clearAllWithHostID(hostID: originInstanceID)
        }
        return removals
    }

    /// Removes every mirrored engine whose `engineID` is namespaced under `hostID`
    /// (recall `engineID = "{hostID}/{localID}"`), regardless of which forwarder
    /// pushed the descriptor.
    ///
    /// Suitable for the **leaf-node disconnect** half of a direct-peer disconnect
    /// (A → B → C, C disconnects → drop every mirror of C, even those forwarded by B
    /// whose `ownership = B`). Does **not** touch `lastDescriptorIDsBySource`: that
    /// cache keys on the direct upstream (forwarder), which is unrelated to the leaf
    /// going away — if B re-pushes later without C's entries, normal reconcile takes
    /// care of it.
    @discardableResult
    public func clearAllWithHostID(hostID: String) -> [ReconcileOutcome.Removal] {
        let prefix = "\(hostID)/"
        let affectedIDs = engines.keys.filter { $0.hasPrefix(prefix) }
        var removals: [ReconcileOutcome.Removal] = []
        for id in affectedIDs {
            if let mirrored = engines.removeValue(forKey: id) {
                removals.append(.init(engineID: id, engine: mirrored))
            }
            ownership.removeValue(forKey: id)
        }
        return removals
    }
}
