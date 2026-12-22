#if os(macOS)

import Combine
import Foundation
import Testing
import RuntimeViewerCore
@testable import RuntimeViewerCommunication
@testable import RuntimeViewerEngineManagement

extension LocalEngineManagerSuites {
    /// On-demand registration, ordering, suspension, demand wakeup (both file
    /// service and standalone CLI in-process paths), concurrent wakeup
    /// deduplication, disconnect recovery, proxy filtering, and shared-cache
    /// isolation for the built-in ExclaveKit dyld shared cache system engine.
    @Suite("RuntimeEngineManager ExclaveKit cache", .serialized)
    @MainActor
    struct ExclaveKitEngineManagementTests {
        private static let stubBinaryPath = "/usr/bin/true"

        private static func stubCacheFile() throws -> RuntimeFile {
            try RuntimeFile(contentsOf: URL(fileURLWithPath: stubBinaryPath))
        }

        @Test("Launch registers ExclaveKit as a suspended system engine with zero processes, ordered after Mac Catalyst, DriverKit, and Kernel")
        func launchRegistersSuspendedEngineOrderedAfterKernel() async throws {
            let stubFile = try Self.stubCacheFile()
            var credentialCalls = 0
            let macCatalystEngine = RuntimeEngine(
                source: .macCatalystClient,
                engineID: "exclavekit-tests.catalyst.\(UUID().uuidString)"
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
                    credential: { _ in nil }
                ),
                kernelCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { _ in nil }
                ),
                exclaveKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { _ in
                        credentialCalls += 1
                        return nil
                    }
                ),
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()

            let exclaveKitEngine = try #require(manager.currentExclaveKitCacheRuntimeEngine)
            #expect(credentialCalls == 0, "launch must not spawn a file service process")
            #expect(manager.systemRuntimeEngines.map(\.source) == [.local, .driverKitCache, .kernelCache, .exclaveKitCache])
            #expect(manager.isFileEngineSuspended(exclaveKitEngine))
            #expect(manager.file(of: exclaveKitEngine) == stubFile)
            #expect(manager.fileRuntimeEngines.isEmpty)
            #expect(exclaveKitEngine.hostInfo.hostID == RuntimeEngine.local.hostInfo.hostID)

            await manager.waitForMacCatalystLaunch()
            await manager.waitForSharedCacheOwnersUpdate()

            let expectedLocalOrder: [RuntimeSource] = [.local, .macCatalystClient, .driverKitCache, .kernelCache, .exclaveKitCache]
            #expect(manager.systemRuntimeEngines.map(\.source) == expectedLocalOrder)
            let localSection = try #require(manager.runtimeEngineSections.first { $0.hostID == RuntimeEngine.local.hostInfo.hostID })
            #expect(localSection.engines.map(\.source) == expectedLocalOrder)
        }

        @Test("When DriverKit and Kernel are absent and ExclaveKit is present, Mac Catalyst still inserts before ExclaveKit")
        func macCatalystInsertsBeforeExclaveKitWithoutOtherCaches() async throws {
            let stubFile = try Self.stubCacheFile()
            let macCatalystEngine = RuntimeEngine(
                source: .macCatalystClient,
                engineID: "exclavekit-tests.catalyst-only.\(UUID().uuidString)"
            )
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: .init(
                    makeConnectedEngine: {
                        try? await Task.sleep(for: .milliseconds(30))
                        return macCatalystEngine
                    },
                    helperApplication: nil
                ),
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { _ in nil }
                ),
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            await manager.waitForMacCatalystLaunch()
            await manager.waitForSharedCacheOwnersUpdate()

            #expect(manager.systemRuntimeEngines.map(\.source) == [.local, .macCatalystClient, .exclaveKitCache])
        }

        @Test("When no ExclaveKit cache is located, no engine is registered and prepare/demand return nil")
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

            #expect(manager.currentExclaveKitCacheRuntimeEngine == nil)
            #expect(manager.systemRuntimeEngines.map(\.source) == [.local])
            #expect(try await manager.prepareExclaveKitCacheEngine() == nil)
            #expect(try await manager.beginExclaveKitCacheDemand() == nil)
            #expect(!manager.hasActiveExclaveKitCacheDemand)
        }

        @Test("Resuming wakes the ExclaveKit engine in the file service; suspending stops it while keeping it listed")
        func resumeAndSuspendInFileService() async throws {
            let instances = ExclaveKitFileServiceInstances()
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let exclaveKitEngine = try #require(manager.currentExclaveKitCacheRuntimeEngine)
            #expect(instances.count == 0)

            try manager.beginResumingFileEngine(exclaveKitEngine)
            try await manager.waitUntilFileIsRead(by: exclaveKitEngine)

            #expect(instances.count == 1)
            #expect(!manager.isFileEngineSuspended(exclaveKitEngine))
            #expect(exclaveKitEngine.state == .connected)

            await manager.suspendFileEngine(exclaveKitEngine)

            #expect(manager.isFileEngineSuspended(exclaveKitEngine))
            #expect(exclaveKitEngine.state == .disconnected(error: nil))
            #expect(manager.systemRuntimeEngines.contains { $0 === exclaveKitEngine })

            try await manager.resumeFileEngine(exclaveKitEngine)

            #expect(instances.count == 2)
            #expect(!manager.isFileEngineSuspended(exclaveKitEngine))
            #expect(exclaveKitEngine.state == .connected)
            #expect(manager.currentExclaveKitCacheRuntimeEngine === exclaveKitEngine)
        }

        @Test("A failed read keeps the ExclaveKit engine listed in systemRuntimeEngines and restores it to suspended")
        func readFailureKeepsEngineListedAndSuspended() async throws {
            let instances = ExclaveKitFileServiceInstances()
            defer { Task { await instances.stopAll() } }
            let missingFile = RuntimeFile(
                url: URL(fileURLWithPath: "/nonexistent/ExclaveKitEngineManagementTests"),
                content: .machO(slice: nil),
                platform: RuntimeFile.Platform(name: "macOSExclaveKit", version: "27.0"),
                displayName: RuntimeExclaveKit.imageRootNodeName,
                isExclaveKitBinary: true
            )
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .init(
                    locateCache: { missingFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let exclaveKitEngine = try #require(manager.currentExclaveKitCacheRuntimeEngine)

            await #expect(throws: (any Error).self) {
                try await manager.resumeFileEngine(exclaveKitEngine)
            }

            #expect(manager.systemRuntimeEngines.contains { $0 === exclaveKitEngine })
            #expect(manager.currentExclaveKitCacheRuntimeEngine === exclaveKitEngine)
            #expect(manager.isFileEngineSuspended(exclaveKitEngine))
            #expect(exclaveKitEngine.state == .disconnected(error: nil))
        }

        @Test("Demand leases track active ExclaveKit CLI consumers independently of DriverKit and Kernel and block suspension while active")
        func demandLeasesTrackActivityAndBlockSuspension() async throws {
            let instances = ExclaveKitFileServiceInstances()
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                sharedCacheEligibility: .unavailable
            )

            var events: [String] = []
            let subscription = manager.onDemandSystemCacheDemandActivity.sink { activity in
                switch activity {
                case .began(let engine): events.append("began:\(engine.source.identifier)")
                case .ended(let engine): events.append("ended:\(engine.source.identifier)")
                }
            }
            defer { subscription.cancel() }

            await manager.launchSystemRuntimeEngines()
            let exclaveKitEngine = try #require(manager.currentExclaveKitCacheRuntimeEngine)

            let firstLease = try await manager.beginExclaveKitCacheDemand()
            #expect(firstLease === exclaveKitEngine)
            #expect(instances.count == 1)
            #expect(manager.hasActiveExclaveKitCacheDemand)
            #expect(manager.hasActiveOnDemandCacheDemand(for: exclaveKitEngine))
            #expect(!manager.hasActiveDriverKitCacheDemand)
            #expect(!manager.hasActiveKernelCacheDemand)

            await manager.suspendFileEngine(exclaveKitEngine)
            #expect(!manager.isFileEngineSuspended(exclaveKitEngine))
            #expect(exclaveKitEngine.state == .connected)

            let secondLease = try await manager.beginExclaveKitCacheDemand()
            #expect(secondLease === exclaveKitEngine)
            #expect(instances.count == 1)

            manager.endExclaveKitCacheDemand(for: exclaveKitEngine)
            #expect(manager.hasActiveExclaveKitCacheDemand)
            #expect(events == ["began:exclaveKitCache", "began:exclaveKitCache"])

            manager.endExclaveKitCacheDemand(for: exclaveKitEngine)
            #expect(!manager.hasActiveExclaveKitCacheDemand)
            #expect(!manager.hasActiveOnDemandCacheDemand(for: exclaveKitEngine))
            #expect(events == ["began:exclaveKitCache", "began:exclaveKitCache", "ended:exclaveKitCache"])
        }

        @Test("Concurrent wakeups after suspend or unexpected disconnect spawn only one file service instance")
        func concurrentWakeupsSpawnSingleFileServiceInstance() async throws {
            let instances = ExclaveKitFileServiceInstances(startsHosts: false)
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let exclaveKitEngine = try #require(manager.currentExclaveKitCacheRuntimeEngine)

            // Two concurrent CLI wakeups while suspended must share one file service instance.
            let firstWake = Task { try await manager.beginExclaveKitCacheDemand() }
            let secondWake = Task { try await manager.beginExclaveKitCacheDemand() }
            try await Task.sleep(for: .milliseconds(50))
            instances.startHosts()
            let (firstEngine, secondEngine) = try await (firstWake.value, secondWake.value)
            #expect(firstEngine === exclaveKitEngine)
            #expect(secondEngine === exclaveKitEngine)
            #expect(instances.count == 1, "concurrent wakeups after suspend must share one file service instance")
            manager.endExclaveKitCacheDemand(for: exclaveKitEngine)
            manager.endExclaveKitCacheDemand(for: exclaveKitEngine)

            // Simulate an unexpected file service disconnect (not suspended) and wake concurrently again.
            await exclaveKitEngine.stop()
            #expect(!manager.isFileEngineSuspended(exclaveKitEngine))
            #expect(!exclaveKitEngine.state.isReady)

            let thirdWake = Task { try await manager.beginExclaveKitCacheDemand() }
            let fourthWake = Task { try await manager.beginExclaveKitCacheDemand() }
            try await Task.sleep(for: .milliseconds(50))
            instances.startHosts()
            let (thirdEngine, fourthEngine) = try await (thirdWake.value, fourthWake.value)
            #expect(thirdEngine === exclaveKitEngine)
            #expect(fourthEngine === exclaveKitEngine)
            #expect(instances.count == 2, "concurrent wakeups after unexpected disconnect must share one recovery file service instance")
            #expect(exclaveKitEngine.state == .connected)
            manager.endExclaveKitCacheDemand(for: exclaveKitEngine)
            manager.endExclaveKitCacheDemand(for: exclaveKitEngine)
        }

        @Test("prepareExclaveKitCacheEngine recovers when the file service disconnected without going through suspend")
        func prepareRecoversAfterUnexpectedFileServiceDisconnect() async throws {
            let instances = ExclaveKitFileServiceInstances()
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let exclaveKitEngine = try #require(await manager.prepareExclaveKitCacheEngine())
            #expect(exclaveKitEngine.state == .connected)
            #expect(instances.count == 1)

            await exclaveKitEngine.stop()
            #expect(!manager.isFileEngineSuspended(exclaveKitEngine))
            #expect(!exclaveKitEngine.state.isReady)

            let recoveredEngine = try #require(await manager.prepareExclaveKitCacheEngine())
            #expect(recoveredEngine === exclaveKitEngine)
            #expect(recoveredEngine.state == .connected)
            #expect(instances.count == 2, "a fresh file service instance must replace the disconnected one")
        }

        @Test("Without a file service (standalone CLI host), prepare loads in-process once and preserves engineID and section order")
        func prepareWithoutFileServiceReadsInProcessOnce() async throws {
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .headlessHost,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { _ in nil }
                ),
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let initialEngineID = try #require(manager.currentExclaveKitCacheRuntimeEngine).engineID

            async let firstRequest = manager.prepareExclaveKitCacheEngine()
            async let secondRequest = manager.prepareExclaveKitCacheEngine()
            let (firstEngine, secondEngine) = try await (firstRequest, secondRequest)

            let readyEngine = try #require(firstEngine)
            #expect(secondEngine === readyEngine)
            #expect(readyEngine.engineID == initialEngineID)
            #expect(readyEngine.source == .exclaveKitCache)
            #expect(readyEngine.state == .localOnly)
            #expect(!(await readyEngine.forwardsRequests))
            #expect(!manager.isFileEngineSuspended(readyEngine))
            #expect(manager.currentExclaveKitCacheRuntimeEngine === readyEngine)
            #expect(manager.systemRuntimeEngines.map(\.source) == [.local, .exclaveKitCache])

            await manager.suspendFileEngine(readyEngine)
            #expect(!manager.isFileEngineSuspended(readyEngine))
            #expect(readyEngine.state == .localOnly)
        }

        @Test("ExclaveKit engine never creates a proxy server, is never mirrored, and never borrows macOS shared cache owners")
        func exclaveKitEngineIsNotMirroredAndDoesNotBorrowSharedCache() async throws {
            let stubFile = try Self.stubCacheFile()
            let macCatalystEngine = RuntimeEngine(
                source: .macCatalystClient,
                engineID: "exclavekit-tests.shared-cache-catalyst.\(UUID().uuidString)"
            )
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: .init(makeConnectedEngine: { macCatalystEngine }, helperApplication: nil),
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { _ in nil }
                ),
                sharedCacheEligibility: .live
            )

            await manager.launchSystemRuntimeEngines()
            await manager.waitForMacCatalystLaunch()
            await manager.waitForSharedCacheOwnersUpdate()

            let exclaveKitEngine = try #require(manager.currentExclaveKitCacheRuntimeEngine)
            #expect(exclaveKitEngine.sharedCacheOwners == nil)

            manager.updateProxyServers(for: [exclaveKitEngine])
            #expect(manager.proxyServerIdentifiers.isEmpty)

            let descriptors = await manager.buildEngineDescriptors()
            #expect(!descriptors.contains { $0.source == .exclaveKitCache })

            manager.sharesSharedCacheImages = false
            await manager.waitForSharedCacheOwnersUpdate()
        }

        @Test("Live ExclaveKitCacheLaunching registers My Mac (ExclaveKit) only when RuntimeExclaveKit is available and a host cache exists")
        func liveExclaveKitCacheLaunchingHonorsTraitAndHostAvailability() async {
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .live,
                sharedCacheEligibility: .unavailable
            )
            await manager.launchSystemRuntimeEngines()
            if !RuntimeExclaveKit.isAvailable || RuntimeExclaveKit.hostCacheURL() == nil {
                #expect(manager.currentExclaveKitCacheRuntimeEngine == nil)
                #expect(!manager.systemRuntimeEngines.contains { $0.source == .exclaveKitCache })
            } else {
                #expect(manager.currentExclaveKitCacheRuntimeEngine != nil)
            }
        }
    }
}

@MainActor
private final class ExclaveKitFileServiceInstances {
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

#endif
