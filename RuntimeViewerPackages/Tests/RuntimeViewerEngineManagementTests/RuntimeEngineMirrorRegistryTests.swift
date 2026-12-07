import Testing
import Foundation
import OrderedCollections
import RuntimeViewerCore
import RuntimeViewerCommunication
@testable import RuntimeViewerEngineManagement

@Suite("RuntimeEngineMirrorRegistry")
@MainActor
struct RuntimeEngineMirrorRegistryTests {

    // MARK: - Helpers

    private func descriptor(
        engineID: String,
        originChain: [String] = ["origin-host"],
        hostName: String = "TestHost",
        host: String = "127.0.0.1",
        port: UInt16 = 0,
        iconData: Data? = nil
    ) -> RuntimeRemoteEngineDescriptor {
        RuntimeRemoteEngineDescriptor(
            engineID: engineID,
            source: .directTCP(name: engineID, host: host, port: port, role: .server),
            hostName: hostName,
            originChain: originChain,
            directTCPHost: host,
            directTCPPort: port,
            iconData: iconData
        )
    }

    private nonisolated func makeEngine(for descriptor: RuntimeRemoteEngineDescriptor) -> RuntimeEngine {
        RuntimeEngine(
            source: .directTCP(
                name: descriptor.source.description,
                host: descriptor.directTCPHost,
                port: descriptor.directTCPPort,
                role: .client
            ),
            hostInfo: RuntimeHostInfo(
                hostID: descriptor.originChain.first ?? "",
                hostName: descriptor.hostName
            ),
            originChain: descriptor.originChain
        )
    }

    // MARK: - Reconcile

    @Test("empty registry accepts all descriptors and records ownership")
    func emptyRegistryAcceptsAll() {
        let registry = RuntimeEngineMirrorRegistry()
        let descriptors = [
            descriptor(engineID: "host-A/e1"),
            descriptor(engineID: "host-A/e2"),
        ]

        let outcome = registry.reconcile(
            descriptors: descriptors,
            fromUpstream: "host-A",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        guard case .applied(let removed, let added) = outcome else {
            Issue.record("expected .applied, got \(outcome)")
            return
        }
        #expect(removed.isEmpty)
        #expect(added.map(\.descriptor.engineID) == ["host-A/e1", "host-A/e2"])
        #expect(registry.engines.keys.elements == ["host-A/e1", "host-A/e2"])
        #expect(registry.ownership == ["host-A/e1": "host-A", "host-A/e2": "host-A"])
        #expect(registry.lastDescriptorIDsBySource["host-A"] == ["host-A/e1", "host-A/e2"])
    }

    @Test("identical re-push from same source is deduplicated")
    func identicalPushIsDedup() {
        let registry = RuntimeEngineMirrorRegistry()
        let descriptors = [descriptor(engineID: "host-A/e1")]

        _ = registry.reconcile(
            descriptors: descriptors,
            fromUpstream: "host-A",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        let second = registry.reconcile(
            descriptors: descriptors,
            fromUpstream: "host-A",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        #expect(second == .skippedDuplicate)
        #expect(registry.engines.count == 1)
    }

    @Test("source A's update never wipes source B's mirrors")
    func crossSourceIsolation() {
        let registry = RuntimeEngineMirrorRegistry()

        _ = registry.reconcile(
            descriptors: [descriptor(engineID: "host-A/e1"), descriptor(engineID: "host-A/e2")],
            fromUpstream: "host-A",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        _ = registry.reconcile(
            descriptors: [descriptor(engineID: "host-B/e1")],
            fromUpstream: "host-B",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        // Now host-A drops one of its descriptors.
        let outcome = registry.reconcile(
            descriptors: [descriptor(engineID: "host-A/e1")],
            fromUpstream: "host-A",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        guard case .applied(let removed, let added) = outcome else {
            Issue.record("expected .applied")
            return
        }
        #expect(removed.map(\.engineID) == ["host-A/e2"])
        #expect(added.isEmpty)
        // Host-B's mirror must still be present.
        #expect(registry.engines["host-B/e1"] != nil)
        #expect(registry.ownership["host-B/e1"] == "host-B")
    }

    @Test("first source to report an engineID owns it; later duplicates ignored")
    func firstComeFirstServed() {
        let registry = RuntimeEngineMirrorRegistry()
        let shared = descriptor(engineID: "shared/e1")

        _ = registry.reconcile(
            descriptors: [shared],
            fromUpstream: "host-A",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        let secondOutcome = registry.reconcile(
            descriptors: [shared],
            fromUpstream: "host-B",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        guard case .applied(let removed, let added) = secondOutcome else {
            Issue.record("expected .applied for new source")
            return
        }
        #expect(removed.isEmpty)
        // The duplicate engineID is silently skipped.
        #expect(added.isEmpty)
        // Host-A still owns it; host-B's dedup cache reflects what it tried to push.
        #expect(registry.ownership["shared/e1"] == "host-A")
        #expect(registry.lastDescriptorIDsBySource["host-B"] == ["shared/e1"])
    }

    @Test("descriptors whose originChain contains localInstanceID are filtered as cycles")
    func cycleDetectionFiltersDescriptor() {
        let registry = RuntimeEngineMirrorRegistry()
        let cyclic = descriptor(engineID: "cyclic", originChain: ["host-A", "local"])
        let normal = descriptor(engineID: "normal")

        let outcome = registry.reconcile(
            descriptors: [cyclic, normal],
            fromUpstream: "host-A",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        guard case .applied(_, let added) = outcome else {
            Issue.record("expected .applied")
            return
        }
        #expect(added.map(\.descriptor.engineID) == ["normal"])
        #expect(registry.engines.keys.contains("cyclic") == false)
    }

    /// The ghost-device shape. A peer that browsed us before our TXT record
    /// arrived had no instance ID to record, so the engine it built for us
    /// carries our *advertised service name* as its origin — and when that
    /// peer forwards the descriptor back, a cycle check that only knows our
    /// instance ID lets our own advertisement in as a foreign device. Old
    /// peers never stop forwarding that entry, so the receiving side must
    /// recognize the name as itself.
    @Test("descriptors whose originChain contains the advertised service name are filtered as cycles")
    func cycleDetectionCoversServiceNameFallback() {
        let registry = RuntimeEngineMirrorRegistry()
        let ghost = descriptor(
            engineID: "ghost",
            originChain: ["JH's Mac Studio Ultra (RuntimeViewer)", "peer-instance"]
        )
        let normal = descriptor(engineID: "normal")

        let outcome = registry.reconcile(
            descriptors: [ghost, normal],
            fromUpstream: "peer-instance",
            localInstanceID: "local",
            advertisedServiceName: "JH's Mac Studio Ultra (RuntimeViewer)",
            engineFactory: makeEngine
        )

        guard case .applied(_, let added) = outcome else {
            Issue.record("expected .applied")
            return
        }
        #expect(added.map(\.descriptor.engineID) == ["normal"])
        #expect(registry.engines.keys.contains("ghost") == false)
    }

    // MARK: - Cleanup

    @Test("clearOwnMirror removes only the matching mirror entry")
    func clearOwnMirrorIsScoped() {
        let registry = RuntimeEngineMirrorRegistry()
        _ = registry.reconcile(
            descriptors: [
                descriptor(engineID: "e1"),
                descriptor(engineID: "e2"),
            ],
            fromUpstream: "host-A",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        let target = registry.engines["e1"]!
        let removed = registry.clearOwnMirror(matching: target)

        #expect(removed.map(\.engineID) == ["e1"])
        #expect(registry.engines.keys.elements == ["e2"])
        #expect(registry.ownership == ["e2": "host-A"])
        // Dedup cache stays intact (only direct-peer disconnect should clear it).
        #expect(registry.lastDescriptorIDsBySource["host-A"] == ["e1", "e2"])
    }

    @Test("clearAllOwnedBy removes only the disconnected peer's mirrors and clears its dedup cache")
    func clearAllOwnedByIsScoped() {
        let registry = RuntimeEngineMirrorRegistry()

        _ = registry.reconcile(
            descriptors: [descriptor(engineID: "host-A/e1"), descriptor(engineID: "host-A/e2")],
            fromUpstream: "host-A",
            localInstanceID: "local",
            engineFactory: makeEngine
        )
        _ = registry.reconcile(
            descriptors: [descriptor(engineID: "host-B/e1")],
            fromUpstream: "host-B",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        let removed = registry.clearAllOwnedBy(upstream: "host-A")

        #expect(Set(removed.map(\.engineID)) == ["host-A/e1", "host-A/e2"])
        #expect(registry.engines.keys.elements == ["host-B/e1"])
        #expect(registry.ownership == ["host-B/e1": "host-B"])
        #expect(registry.lastDescriptorIDsBySource["host-A"] == nil)
        #expect(registry.lastDescriptorIDsBySource["host-B"] == ["host-B/e1"])
    }

    @Test("clearAllOwnedBy keeps transitive mirrors that an unrelated peer reported")
    func clearAllOwnedByDoesNotTouchTransitiveOwnedByOthers() {
        // Topology: same engineID 'X/orphan' was reported by host-A first (so A owns it)
        // and then by host-B. Disconnecting host-B should NOT remove the mirror;
        // host-A still owns it.
        let registry = RuntimeEngineMirrorRegistry()
        let shared = descriptor(engineID: "X/orphan", originChain: ["X"])

        _ = registry.reconcile(
            descriptors: [shared],
            fromUpstream: "host-A",
            localInstanceID: "local",
            engineFactory: makeEngine
        )
        _ = registry.reconcile(
            descriptors: [shared],
            fromUpstream: "host-B",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        _ = registry.clearAllOwnedBy(upstream: "host-B")

        #expect(registry.engines["X/orphan"] != nil)
        #expect(registry.ownership["X/orphan"] == "host-A")
    }

    @Test("clearAllWithHostID removes everything namespaced under the host, regardless of ownership")
    func clearAllWithHostIDMatchesByEngineIDPrefix() {
        // Topology: leaf 'C' is reachable to us both directly (C pushes its own engines,
        // so ownership=C) and via intermediate 'B' (B forwards C's engines, so ownership=B,
        // but engineID still starts with 'C/'). Plus an unrelated host 'D' whose entries
        // must survive.
        let registry = RuntimeEngineMirrorRegistry()
        _ = registry.reconcile(
            descriptors: [
                descriptor(engineID: "C/e1", originChain: ["C"]),
                descriptor(engineID: "C/e2", originChain: ["C"]),
            ],
            fromUpstream: "C",
            localInstanceID: "local",
            engineFactory: makeEngine
        )
        _ = registry.reconcile(
            descriptors: [descriptor(engineID: "C/e3", originChain: ["C", "B"])],
            fromUpstream: "B",
            localInstanceID: "local",
            engineFactory: makeEngine
        )
        _ = registry.reconcile(
            descriptors: [descriptor(engineID: "D/e1", originChain: ["D"])],
            fromUpstream: "D",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        let removed = registry.clearAllWithHostID(hostID: "C")

        #expect(Set(removed.map(\.engineID)) == ["C/e1", "C/e2", "C/e3"])
        #expect(registry.engines.keys.elements == ["D/e1"])
        #expect(registry.ownership == ["D/e1": "D"])
        // Dedup caches are untouched — clearAllWithHostID is keyed on the leaf's hostID,
        // which is unrelated to which forwarder's cache should be invalidated.
        #expect(registry.lastDescriptorIDsBySource["C"] == ["C/e1", "C/e2"])
        #expect(registry.lastDescriptorIDsBySource["B"] == ["C/e3"])
        #expect(registry.lastDescriptorIDsBySource["D"] == ["D/e1"])
    }

    @Test("a disconnected peer's mirrors are cleared under both of its host identities")
    func clearForDisconnectedPeerCoversDeviceAndInstanceNamespaces() {
        // The shape the device-level identity rework introduced. Peer A is a Mac
        // reachable to us two ways at once:
        //
        //   - directly over Bonjour, where our engine for A carries
        //     `hostInfo.hostID = A's *device* ID` (read from the TXT record);
        //   - via intermediate B, which forwards A's own engines — and those are
        //     namespaced `"{A's *instance* ID}/…"`, because A stamped its
        //     `RuntimeEngine.init` default `hostInfo.hostID` into the descriptor.
        //
        // When our direct route to A drops we are told A's device ID. Matching
        // only on that leaves A's forwarded mirrors in the registry, and the
        // sidebar keeps showing a peer that is gone.
        let registry = RuntimeEngineMirrorRegistry()
        _ = registry.reconcile(
            descriptors: [descriptor(engineID: "A-instance/local", originChain: ["A-instance", "B-device"])],
            fromUpstream: "B-device",
            localInstanceID: "local",
            engineFactory: makeEngine
        )
        _ = registry.reconcile(
            descriptors: [descriptor(engineID: "D-device/local", originChain: ["D-instance"])],
            fromUpstream: "D-device",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        let removed = registry.clearAllForDisconnectedPeer(upstream: "bonjour.A-device-100", hostID: "A-device", originInstanceID: "A-instance")

        #expect(Set(removed.map(\.engineID)) == ["A-instance/local"])
        #expect(registry.engines.keys.elements == ["D-device/local"])
    }

    @Test("a disconnected peer whose mirrors are namespaced by device ID is still covered")
    func clearForDisconnectedPeerStillCoversDeviceNamespace() {
        // The other half: what B forwards about *its own* Bonjour routes is
        // already device-namespaced, so the pre-existing match must keep working.
        // An iPhone or simulator peer only ever lands here.
        let registry = RuntimeEngineMirrorRegistry()
        _ = registry.reconcile(
            descriptors: [descriptor(engineID: "A-device/local", originChain: ["A-instance", "B-device"])],
            fromUpstream: "B-device",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        let removed = registry.clearAllForDisconnectedPeer(upstream: "bonjour.A-device-100", hostID: "A-device", originInstanceID: "A-instance")

        #expect(Set(removed.map(\.engineID)) == ["A-device/local"])
        #expect(registry.engines.isEmpty)
    }

    @Test("clearAllWithHostID returns empty when no engineID is namespaced under the host")
    func clearAllWithHostIDIsEmptyWhenNoMatch() {
        let registry = RuntimeEngineMirrorRegistry()
        _ = registry.reconcile(
            descriptors: [descriptor(engineID: "host-A/e1", originChain: ["host-A"])],
            fromUpstream: "host-A",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        #expect(registry.clearAllWithHostID(hostID: "missing-host").isEmpty)
        #expect(registry.engines.keys.elements == ["host-A/e1"])
    }

    @Test("leaf disconnect via union(clearAllOwnedBy, clearAllWithHostID) drops both routes")
    func leafDisconnectDropsForwardedMirrors() {
        // Mirrors the manager-side cleanup: a leaf peer C disconnects. Entries can be
        // either directly owned by C or forwarded through some other peer; both groups
        // must go away in a single disconnect handler. clearAllOwnedBy alone would miss
        // the forwarded mirror; clearAllWithHostID alone would miss the dedup-cache
        // invalidation. The union covers both.
        let registry = RuntimeEngineMirrorRegistry()
        // C's own engine, forwarded directly by C.
        _ = registry.reconcile(
            descriptors: [descriptor(engineID: "C/local", originChain: ["C"])],
            fromUpstream: "C",
            localInstanceID: "local",
            engineFactory: makeEngine
        )
        // B forwards C's other engine alongside its own — must arrive in a single
        // reconcile, otherwise B's second push without C/forwarded would clear it.
        _ = registry.reconcile(
            descriptors: [
                descriptor(engineID: "C/forwarded", originChain: ["C", "B"]),
                descriptor(engineID: "B/local", originChain: ["B"]),
            ],
            fromUpstream: "B",
            localInstanceID: "local",
            engineFactory: makeEngine
        )

        let peer = registry.clearAllOwnedBy(upstream: "C")
        let origin = registry.clearAllWithHostID(hostID: "C")
        let all = peer + origin

        #expect(Set(all.map(\.engineID)) == ["C/local", "C/forwarded"])
        #expect(registry.engines.keys.elements == ["B/local"])
        #expect(registry.ownership == ["B/local": "B"])
        // C's dedup cache went away with clearAllOwnedBy; B's stays.
        #expect(registry.lastDescriptorIDsBySource["C"] == nil)
        #expect(registry.lastDescriptorIDsBySource["B"] == ["C/forwarded", "B/local"])
    }

    // MARK: - Concurrency

    /// Race-condition regression test. The crash that motivated this refactor came from
    /// `handleEngineListChanged` running on the cooperative pool while the main actor
    /// also wrote into the same dictionaries. Now that all mutation goes through this
    /// `@MainActor` registry, the same workload — many tasks concurrently calling
    /// `reconcile` and `clearAllOwnedBy` — must serialize cleanly and leave the
    /// state self-consistent (no orphan ownership, no duplicate engines, no crash).
    ///
    /// Run this test under TSan to catch any latent unsafe access.
    @Test("concurrent reconcile + cleanup keeps internal state consistent")
    func concurrentReconcileIsConsistent() async {
        let registry = RuntimeEngineMirrorRegistry()
        let sources = (0..<8).map { "host-\($0)" }
        let descriptorsPerSource = 16

        await withTaskGroup(of: Void.self) { group in
            for source in sources {
                let descriptors = (0..<descriptorsPerSource).map { idx in
                    descriptor(
                        engineID: "\(source)/e\(idx)",
                        originChain: [source]
                    )
                }
                // Push the full set, then drop half, then push full again — all on
                // independent detached tasks that race for the main actor.
                for variant in 0..<3 {
                    let payload: [RuntimeRemoteEngineDescriptor] = {
                        switch variant {
                        case 0: return descriptors
                        case 1: return Array(descriptors.prefix(descriptorsPerSource / 2))
                        default: return descriptors
                        }
                    }()
                    group.addTask {
                        await Task.detached { @MainActor in
                            _ = registry.reconcile(
                                descriptors: payload,
                                fromUpstream: source,
                                localInstanceID: "local",
                                engineFactory: { descriptor in
                                    RuntimeEngine(
                                        source: .directTCP(
                                            name: descriptor.source.description,
                                            host: descriptor.directTCPHost,
                                            port: descriptor.directTCPPort,
                                            role: .client
                                        ),
                                        hostInfo: RuntimeHostInfo(
                                            hostID: descriptor.originChain.first ?? "",
                                            hostName: descriptor.hostName
                                        ),
                                        originChain: descriptor.originChain
                                    )
                                }
                            )
                        }.value
                    }
                }
                // Also race a peer-disconnect cleanup against the reconciles.
                group.addTask {
                    await Task.detached { @MainActor in
                        _ = registry.clearAllOwnedBy(upstream: source)
                    }.value
                }
            }
        }

        // Internal invariants — independent of which task happened to win each race.
        // Every owned engine must exist in `engines`, and vice versa.
        for (engineID, _) in registry.ownership {
            #expect(registry.engines[engineID] != nil, "ownership references missing engine \(engineID)")
        }
        for (engineID, _) in registry.engines {
            #expect(registry.ownership[engineID] != nil, "engine \(engineID) is present without ownership")
        }
        // No engineID can appear under two owners (impossible by construction, but
        // verifies the invariant holds after the race).
        let ownerCounts = Dictionary(grouping: registry.ownership.keys, by: { $0 }).mapValues(\.count)
        #expect(ownerCounts.values.allSatisfy { $0 == 1 })
    }
}
