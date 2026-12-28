#if os(macOS)

import Combine
import Foundation
import Synchronization
import Testing
import RuntimeViewerCore
@testable import RuntimeViewerCommunication
@testable import RuntimeViewerEngineManagement

extension LocalEngineManagerSuites {
    /// On-demand registration, ordering, suspension, demand wakeup (both file
    /// service and standalone CLI in-process paths), proxy filtering, and
    /// shared-cache isolation for the built-in DriverKit dyld shared cache
    /// system engine.
    @Suite("RuntimeEngineManager DriverKit cache", .serialized)
    @MainActor
    struct DriverKitCacheEngineManagementTests {
        private static let stubBinaryPath = "/usr/bin/true"

        private static func stubCacheFile() throws -> RuntimeFile {
            try RuntimeFile(contentsOf: URL(fileURLWithPath: stubBinaryPath))
        }

        @Test("Launch registers DriverKit as a suspended system engine with zero processes, ordered after Mac Catalyst")
        func launchRegistersSuspendedEngineOrderedAfterMacCatalyst() async throws {
            let stubFile = try Self.stubCacheFile()
            var credentialCalls = 0
            let macCatalystEngine = RuntimeEngine(
                source: .macCatalystClient,
                engineID: "driverkit-tests.catalyst.\(UUID().uuidString)"
            )
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: .init(
                    makeConnectedEngine: {
                        try? await Task.sleep(for: .milliseconds(50))
                        return macCatalystEngine
                    },
                    helperApplication: nil
                ),
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { _ in
                        credentialCalls += 1
                        return nil
                    }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()

            let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)
            #expect(credentialCalls == 0, "launch must not spawn a file service process")
            #expect(manager.systemRuntimeEngines.map(\.source) == [.local, .driverKitCache])
            #expect(manager.isFileEngineSuspended(driverKitEngine))
            #expect(manager.file(of: driverKitEngine) == stubFile)
            #expect(manager.fileRuntimeEngines.isEmpty)
            #expect(driverKitEngine.hostInfo.hostID == RuntimeEngine.local.hostInfo.hostID)

            await manager.waitForMacCatalystLaunch()
            await manager.waitForSharedCacheOwnersUpdate()

            #expect(manager.systemRuntimeEngines.map(\.source) == [.local, .macCatalystClient, .driverKitCache])
            let localSection = try #require(manager.runtimeEngineSections.first { $0.hostID == RuntimeEngine.local.hostInfo.hostID })
            #expect(localSection.engines.map(\.source) == [.local, .macCatalystClient, .driverKitCache])
        }

        @Test("When no DriverKit cache is located, no engine is registered and prepare returns nil")
        func unavailableCacheRegistersNothing() async throws {
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            await manager.waitForSharedCacheOwnersUpdate()

            #expect(manager.currentDriverKitCacheRuntimeEngine == nil)
            #expect(manager.systemRuntimeEngines.map(\.source) == [.local])
            #expect(try await manager.prepareDriverKitCacheEngine() == nil)
        }

        @Test("Resuming wakes the DriverKit engine in the file service; suspending stops it while keeping it listed")
        func resumeAndSuspendInFileService() async throws {
            let instances = DriverKitFileServiceInstances()
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)
            #expect(instances.count == 0)

            try manager.beginResumingFileEngine(driverKitEngine)
            try await manager.waitUntilFileIsRead(by: driverKitEngine)

            #expect(instances.count == 1)
            #expect(!manager.isFileEngineSuspended(driverKitEngine))
            #expect(driverKitEngine.state == .connected)
            #expect(await pollUntil { await driverKitEngine.imageList == [Self.stubBinaryPath] })

            await manager.suspendFileEngine(driverKitEngine)

            #expect(manager.isFileEngineSuspended(driverKitEngine))
            #expect(driverKitEngine.state == .disconnected(error: nil))
            #expect(manager.systemRuntimeEngines.contains { $0 === driverKitEngine })

            try await manager.resumeFileEngine(driverKitEngine)

            #expect(instances.count == 2)
            #expect(!manager.isFileEngineSuspended(driverKitEngine))
            #expect(driverKitEngine.state == .connected)
            #expect(manager.currentDriverKitCacheRuntimeEngine === driverKitEngine)
        }

        @Test("A failed read keeps the DriverKit engine listed in systemRuntimeEngines and restores it to suspended")
        func readFailureKeepsEngineListedAndSuspended() async throws {
            let instances = DriverKitFileServiceInstances()
            defer { Task { await instances.stopAll() } }
            let missingFile = RuntimeFile(
                url: URL(fileURLWithPath: "/nonexistent/DriverKitCacheEngineManagementTests"),
                content: .machO(slice: nil),
                platform: RuntimeFile.Platform(name: "driverKit", version: "27.2"),
                displayName: "DriverKit Shared Cache"
            )
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .init(
                    locateCache: { missingFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)

            await #expect(throws: (any Error).self) {
                try await manager.resumeFileEngine(driverKitEngine)
            }

            #expect(manager.systemRuntimeEngines.contains { $0 === driverKitEngine })
            #expect(manager.currentDriverKitCacheRuntimeEngine === driverKitEngine)
            #expect(manager.isFileEngineSuspended(driverKitEngine))
            #expect(driverKitEngine.state == .disconnected(error: nil))
        }

        @Test("beginDriverKitCacheDemand / endDriverKitCacheDemand track active CLI leases and emit began/ended activity")
        func demandLeasesTrackActivityAndReferenceCount() async throws {
            let instances = DriverKitFileServiceInstances()
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            var events: [String] = []
            let subscription = manager.driverKitCacheDemandActivity.sink { activity in
                switch activity {
                case .began: events.append("began")
                case .ended: events.append("ended")
                }
            }
            defer { subscription.cancel() }

            await manager.launchSystemRuntimeEngines()
            let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)

            let firstLease = try await manager.beginDriverKitCacheDemand()
            #expect(firstLease === driverKitEngine)
            #expect(instances.count == 1)
            #expect(manager.hasActiveDriverKitCacheDemand)
            #expect(events == ["began"])

            let secondLease = try await manager.beginDriverKitCacheDemand()
            #expect(secondLease === driverKitEngine)
            #expect(instances.count == 1, "already ready engine should not spawn another instance")
            #expect(manager.hasActiveDriverKitCacheDemand)
            #expect(events == ["began", "began"])

            manager.endDriverKitCacheDemand(for: driverKitEngine)
            #expect(manager.hasActiveDriverKitCacheDemand, "one lease is still active")
            #expect(events == ["began", "began"])

            manager.endDriverKitCacheDemand(for: driverKitEngine)
            #expect(!manager.hasActiveDriverKitCacheDemand)
            #expect(events == ["began", "began", "ended"])
        }

        @Test("Without a file service (standalone CLI host), prepare loads in-process once and preserves section order")
        func prepareWithoutFileServiceReadsInProcessOnce() async throws {
            let stubFile = try Self.stubCacheFile()
            let macCatalystEngine = RuntimeEngine(
                source: .macCatalystClient,
                engineID: "driverkit-tests.standalone-catalyst.\(UUID().uuidString)"
            )
            let manager = RuntimeEngineManager(
                configuration: .headlessHost,
                startupHandler: { _ in },
                macCatalystLaunching: .init(makeConnectedEngine: { macCatalystEngine }, helperApplication: nil),
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { _ in nil }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            await manager.waitForMacCatalystLaunch()
            #expect(manager.systemRuntimeEngines.map(\.source) == [.local, .macCatalystClient, .driverKitCache])

            let initialEngineID = try #require(manager.currentDriverKitCacheRuntimeEngine).engineID
            async let firstRequest = manager.prepareDriverKitCacheEngine()
            async let secondRequest = manager.prepareDriverKitCacheEngine()
            let (firstEngine, secondEngine) = try await (firstRequest, secondRequest)

            let readyEngine = try #require(firstEngine)
            #expect(secondEngine === readyEngine)
            #expect(readyEngine.engineID == initialEngineID, "standalone in-process load must keep the placeholder engineID reported by `sources`")
            #expect(readyEngine.source == .driverKitCache)
            #expect(readyEngine.state == .localOnly)
            #expect(!(await readyEngine.forwardsRequests))
            #expect(await readyEngine.imageList == [Self.stubBinaryPath])
            #expect(!manager.isFileEngineSuspended(readyEngine))
            #expect(manager.currentDriverKitCacheRuntimeEngine === readyEngine)
            #expect(manager.systemRuntimeEngines.map(\.source) == [.local, .macCatalystClient, .driverKitCache])

            // No file service process exists to suspend.
            await manager.suspendFileEngine(readyEngine)
            #expect(!manager.isFileEngineSuspended(readyEngine))
            #expect(readyEngine.state == .localOnly)
        }

        @Test("DriverKit engine never creates a proxy server, is never mirrored, and never borrows macOS shared cache owners")
        func driverKitEngineIsNotMirroredAndDoesNotBorrowSharedCache() async throws {
            let stubFile = try Self.stubCacheFile()
            let macCatalystEngine = RuntimeEngine(
                source: .macCatalystClient,
                engineID: "driverkit-tests.shared-cache-catalyst.\(UUID().uuidString)"
            )
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: .init(makeConnectedEngine: { macCatalystEngine }, helperApplication: nil),
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { _ in nil }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .live
            )

            await manager.launchSystemRuntimeEngines()
            await manager.waitForMacCatalystLaunch()
            await manager.waitForSharedCacheOwnersUpdate()

            let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)
            #expect(driverKitEngine.sharedCacheOwners == nil)

            manager.updateProxyServers(for: [driverKitEngine])
            #expect(manager.proxyServerIdentifiers.isEmpty)

            let descriptors = await manager.buildEngineDescriptors()
            #expect(!descriptors.contains { $0.source == .driverKitCache })

            // Clean up shared cache owners on the singleton local engine for subsequent tests.
            manager.sharesSharedCacheImages = false
            await manager.waitForSharedCacheOwnersUpdate()
        }

        @Test("prepareDriverKitCacheEngine recovers when the file service disconnected without going through suspend")
        func prepareRecoversAfterUnexpectedFileServiceDisconnect() async throws {
            let instances = DriverKitFileServiceInstances()
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let driverKitEngine = try #require(await manager.prepareDriverKitCacheEngine())
            #expect(driverKitEngine.state == .connected)
            #expect(instances.count == 1)

            // Simulate the file service crashing and exhausting reattach retries
            // without `suspendFileEngine(_:)` having marked the engine suspended.
            await driverKitEngine.stop()
            #expect(!manager.isFileEngineSuspended(driverKitEngine))
            #expect(!driverKitEngine.state.isReady)

            let recovered = try #require(await manager.prepareDriverKitCacheEngine())
            #expect(recovered === driverKitEngine)
            #expect(recovered.state == .connected)
            #expect(instances.count == 2, "a fresh file service instance must replace the disconnected one")
        }

        @Test("Terminating the DriverKit engine during an in-process standalone read does not resurrect it")
        func terminatingDuringInProcessReadDoesNotResurrectEngine() async throws {
            let cacheFile = try RuntimeDriverKitSharedCache.runtimeFile() ?? Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .headlessHost,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .init(
                    locateCache: { cacheFile },
                    credential: { _ in nil }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            #expect(manager.currentDriverKitCacheRuntimeEngine != nil)

            let preparation = Task { try await manager.prepareDriverKitCacheEngine() }
            // Let `prepareDriverKitCacheEngine` enter the detached read before
            // termination arrives on the main actor.
            try await Task.sleep(for: .milliseconds(10))
            manager.terminateRuntimeEngine(for: .driverKitCache)

            _ = await preparation.result

            #expect(manager.currentDriverKitCacheRuntimeEngine == nil)
            #expect(!manager.systemRuntimeEngines.contains { $0.source == .driverKitCache })
        }

        @Test("Concurrent wakeups after suspend or unexpected disconnect spawn only one file service instance")
        func concurrentWakeupsSpawnSingleFileServiceInstance() async throws {
            let instances = DriverKitFileServiceInstances(startsHosts: false)
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)

            // First wake and connect, then suspend so `state == .disconnected(error: nil)`.
            let initialWake = Task { try await manager.prepareDriverKitCacheEngine() }
            try await Task.sleep(for: .milliseconds(30))
            instances.startHosts()
            _ = try await initialWake.value
            #expect(instances.count == 1)

            await manager.suspendFileEngine(driverKitEngine)
            #expect(driverKitEngine.state == .disconnected(error: nil))

            // Two concurrent CLI wakeups while suspended (and before `connect` sets `.connecting`).
            let firstWake = Task { try await manager.beginDriverKitCacheDemand() }
            let secondWake = Task { try await manager.beginDriverKitCacheDemand() }
            try await Task.sleep(for: .milliseconds(50))
            instances.startHosts()
            let (firstEngine, secondEngine) = try await (firstWake.value, secondWake.value)
            #expect(firstEngine === driverKitEngine)
            #expect(secondEngine === driverKitEngine)
            #expect(instances.count == 2, "concurrent wakeups after suspend must share one file service instance")
            manager.endDriverKitCacheDemand(for: driverKitEngine)
            manager.endDriverKitCacheDemand(for: driverKitEngine)

            // Now simulate an unexpected disconnect (not suspended) and wake concurrently again.
            await driverKitEngine.stop()
            #expect(!manager.isFileEngineSuspended(driverKitEngine))
            let thirdWake = Task { try await manager.beginDriverKitCacheDemand() }
            let fourthWake = Task { try await manager.beginDriverKitCacheDemand() }
            try await Task.sleep(for: .milliseconds(50))
            instances.startHosts()
            let (thirdEngine, fourthEngine) = try await (thirdWake.value, fourthWake.value)
            #expect(thirdEngine === driverKitEngine)
            #expect(fourthEngine === driverKitEngine)
            #expect(instances.count == 3, "concurrent wakeups after unexpected disconnect must share one file service instance")
            manager.endDriverKitCacheDemand(for: driverKitEngine)
            manager.endDriverKitCacheDemand(for: driverKitEngine)
        }

        @Test("suspendFileEngine refuses to suspend DriverKit while a CLI demand lease is active")
        func suspendWhileDemandLeaseIsActiveIsIgnored() async throws {
            let instances = DriverKitFileServiceInstances()
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let driverKitEngine = try #require(await manager.beginDriverKitCacheDemand())
            defer { manager.endDriverKitCacheDemand(for: driverKitEngine) }

            await manager.suspendFileEngine(driverKitEngine)

            #expect(!manager.isFileEngineSuspended(driverKitEngine))
            #expect(driverKitEngine.state == .connected)
        }

        @Test("Terminating DriverKit while a file-service wakeup is in flight stops the engine and does not leave a live connection")
        func terminatingDuringFileServiceWakeupStopsEngine() async throws {
            let instances = DriverKitFileServiceInstances(startsHosts: false)
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)

            let wakeTask = Task { try await manager.beginDriverKitCacheDemand() }
            try await Task.sleep(for: .milliseconds(30))
            manager.terminateRuntimeEngine(for: .driverKitCache)
            instances.startHosts()

            do {
                _ = try await wakeTask.value
                Issue.record("expected wakeup of a terminated DriverKit engine to fail")
            } catch is CancellationError {
                // expected
            } catch {
                // also acceptable if underlying connection stopped first
            }
            #expect(manager.currentDriverKitCacheRuntimeEngine == nil)
            #expect(!manager.systemRuntimeEngines.contains { $0 === driverKitEngine })
            #expect(driverKitEngine.state == .disconnected(error: nil))
        }

        @Test("Resuming a DriverKit engine while a suspend is queued behind an in-flight read leaves it connected")
        func resumingWhileSuspendIsQueuedBehindInFlightReadLeavesEngineConnected() async throws {
            let instances = DriverKitFileServiceInstances(startsHosts: false)
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)

            // Queue read1 (held until startHosts).
            try manager.beginResumingFileEngine(driverKitEngine)
            #expect(instances.count == 1)

            // Queue suspend behind read1 before read1 finishes.
            let suspendTask = Task { await manager.suspendFileEngine(driverKitEngine) }
            #expect(await pollUntil { manager.isFileEngineSuspended(driverKitEngine) })

            // Window switches back before read1 finishes: needsFileEngineResume must
            // still be true so read2 is queued after the pending stop.
            #expect(manager.needsFileEngineResume(driverKitEngine))
            try manager.beginResumingFileEngine(driverKitEngine)
            #expect(instances.count == 2)

            instances.startHosts()
            await suspendTask.value
            try await manager.waitUntilFileIsRead(by: driverKitEngine)

            #expect(!manager.isFileEngineSuspended(driverKitEngine))
            #expect(driverKitEngine.state == .connected)
        }

        @Test("CLI demand arriving while a suspend is queued behind an in-flight read queues a fresh wakeup instead of returning a connection about to stop")
        func cliDemandWhileSuspendIsQueuedBehindInFlightReadQueuesFreshWakeup() async throws {
            let instances = DriverKitFileServiceInstances(startsHosts: false)
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)

            // Window starts read1 (held), then idle parking queues suspend behind read1.
            try manager.beginResumingFileEngine(driverKitEngine)
            let suspendTask = Task { await manager.suspendFileEngine(driverKitEngine) }
            #expect(await pollUntil { manager.isFileEngineSuspended(driverKitEngine) })

            // CLI demand arrives while read1 + queued stop are still pending.
            let demandTask = Task { try await manager.beginDriverKitCacheDemand() }
            try await Task.sleep(for: .milliseconds(30))

            instances.startHosts()
            let readyEngine = try #require(try await demandTask.value)
            defer { manager.endDriverKitCacheDemand(for: readyEngine) }
            await suspendTask.value

            #expect(readyEngine === driverKitEngine)
            #expect(instances.count == 2)
            #expect(!manager.isFileEngineSuspended(driverKitEngine))
            #expect(driverKitEngine.state == .connected)
        }

        @Test("Concurrent CLI waiters encountering a transient disconnect right after an in-flight read share a single recovery instance")
        func concurrentWaitersAfterTransientDisconnectShareSingleRecoveryInstance() async throws {
            let instances = DriverKitFileServiceInstances(startsHosts: false)
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)

            // Start read1 (held) and attach two concurrent CLI waiters to it.
            try manager.beginResumingFileEngine(driverKitEngine)
            let firstWake = Task { try await manager.beginDriverKitCacheDemand() }
            let secondWake = Task { try await manager.beginDriverKitCacheDemand() }
            try await Task.sleep(for: .milliseconds(30))
            #expect(instances.count == 1)

            // Force a deterministic transient disconnect right as read1 completes
            // off-MainActor, before the waiters re-evaluate `engine.state.isReady`.
            let disconnectCompleted = DispatchSemaphore(value: 0)
            let droppedOnce = Mutex(false)
            let stateCancellable = driverKitEngine.statePublisher.sink { state in
                guard state == .connected else { return }
                let shouldDrop = droppedOnce.withLock { alreadyDropped in
                    guard !alreadyDropped else { return false }
                    alreadyDropped = true
                    return true
                }
                guard shouldDrop else { return }
                Task.detached(priority: .high) {
                    // Let both `connectAsClient` and `observeConnectionState`
                    // finish posting `.connected` while MainActor is still
                    // paused on `disconnectCompleted`, then stop the engine so
                    // both waiters observe `.disconnected` when `read1` resumes.
                    try? await Task.sleep(for: .milliseconds(30))
                    await driverKitEngine.stop()
                    disconnectCompleted.signal()
                }
            }
            defer { stateCancellable.cancel() }

            instances.startHosts()
            let waitResult = disconnectCompleted.wait(timeout: .now() + .seconds(10))
            #expect(waitResult == .success)
            #expect(driverKitEngine.state == .disconnected(error: nil))

            // Give the waiters a turn on MainActor to observe the disconnect and
            // enqueue recovery before activating the recovery host(s).
            try await Task.sleep(for: .milliseconds(50))
            instances.startHosts()

            let firstEngine = try #require(try await firstWake.value)
            let secondEngine = try #require(try await secondWake.value)
            defer {
                manager.endDriverKitCacheDemand(for: firstEngine)
                manager.endDriverKitCacheDemand(for: secondEngine)
            }

            #expect(firstEngine === driverKitEngine)
            #expect(secondEngine === driverKitEngine)
            #expect(instances.count == 2, "concurrent waiters after a transient disconnect must share one recovery file service instance")
            #expect(driverKitEngine.state == .connected)
        }
    }
}

@MainActor
private final class DriverKitFileServiceInstances {
    private var hosts: [RuntimeFileServiceHost] = []
    private var waitingHosts: [RuntimeFileServiceHost] = []
    private let startsHosts: Bool

    init(startsHosts: Bool = true) {
        self.startsHosts = startsHosts
    }

    var count: Int { hosts.count }

    func credential(for file: RuntimeFile) throws -> RuntimeConnectionCredential? {
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        if startsHosts {
            host.activate()
        } else {
            waitingHosts.append(host)
        }
        hosts.append(host)
        return .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
    }

    func startHosts() {
        for host in waitingHosts {
            host.activate()
        }
        waitingHosts.removeAll()
    }

    func stopAll() async {
        for host in hosts {
            await host.stop()
        }
    }
}

private func pollUntil(
    timeout: Duration = .seconds(30),
    _ condition: () async -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    return await condition()
}

#endif
