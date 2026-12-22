#if os(macOS)

import Combine
import Foundation
import Testing
import RuntimeViewerCore
@testable import RuntimeViewerCommunication
@testable import RuntimeViewerEngineManagement

extension LocalEngineManagerSuites {
    /// On-demand registration, ordering, suspension, demand wakeup (both file
    /// service and standalone CLI in-process paths), proxy filtering, and
    /// shared-cache isolation for the built-in Kernel cache system engine.
    @Suite("RuntimeEngineManager Kernel cache", .serialized)
    @MainActor
    struct KernelCacheEngineManagementTests {
        private static let stubBinaryPath = "/usr/bin/true"

        private static func stubCacheFile() throws -> RuntimeFile {
            try RuntimeFile(contentsOf: URL(fileURLWithPath: stubBinaryPath))
        }

        @Test("Launch registers Kernel as a suspended system engine with zero processes, ordered after Mac Catalyst and DriverKit")
        func launchRegistersSuspendedEngineOrderedAfterDriverKit() async throws {
            let stubFile = try Self.stubCacheFile()
            var credentialCalls = 0
            let macCatalystEngine = RuntimeEngine(
                source: .macCatalystClient,
                engineID: "kernel-tests.catalyst.\(UUID().uuidString)"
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
                    credential: { _ in
                        credentialCalls += 1
                        return nil
                    }
                ),
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()

            let kernelEngine = try #require(manager.currentKernelCacheRuntimeEngine)
            #expect(credentialCalls == 0, "launch must not spawn a file service process")
            #expect(manager.systemRuntimeEngines.map(\.source) == [.local, .driverKitCache, .kernelCache])
            #expect(manager.isFileEngineSuspended(kernelEngine))
            #expect(manager.file(of: kernelEngine) == stubFile)
            #expect(manager.fileRuntimeEngines.isEmpty)
            #expect(kernelEngine.hostInfo.hostID == RuntimeEngine.local.hostInfo.hostID)

            await manager.waitForMacCatalystLaunch()
            await manager.waitForSharedCacheOwnersUpdate()

            #expect(manager.systemRuntimeEngines.map(\.source) == [.local, .macCatalystClient, .driverKitCache, .kernelCache])
            let localSection = try #require(manager.runtimeEngineSections.first { $0.hostID == RuntimeEngine.local.hostInfo.hostID })
            #expect(localSection.engines.map(\.source) == [.local, .macCatalystClient, .driverKitCache, .kernelCache])
        }

        @Test("When DriverKit is absent and Kernel is present, Mac Catalyst still inserts before Kernel")
        func macCatalystInsertsBeforeKernelWithoutDriverKit() async throws {
            let stubFile = try Self.stubCacheFile()
            let macCatalystEngine = RuntimeEngine(
                source: .macCatalystClient,
                engineID: "kernel-tests.catalyst-no-dk.\(UUID().uuidString)"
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
                kernelCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { _ in nil }
                ),
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            await manager.waitForMacCatalystLaunch()
            await manager.waitForSharedCacheOwnersUpdate()

            #expect(manager.systemRuntimeEngines.map(\.source) == [.local, .macCatalystClient, .kernelCache])
        }

        @Test("When no kernelcache is located, no engine is registered and prepare returns nil")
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

            #expect(manager.currentKernelCacheRuntimeEngine == nil)
            #expect(manager.systemRuntimeEngines.map(\.source) == [.local])
            #expect(try await manager.prepareKernelCacheEngine() == nil)
        }

        @Test("Resuming wakes the Kernel engine in the file service; suspending stops it while keeping it listed")
        func resumeAndSuspendInFileService() async throws {
            let instances = KernelFileServiceInstances()
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let kernelEngine = try #require(manager.currentKernelCacheRuntimeEngine)
            #expect(instances.count == 0)

            try manager.beginResumingFileEngine(kernelEngine)
            try await manager.waitUntilFileIsRead(by: kernelEngine)

            #expect(instances.count == 1)
            #expect(!manager.isFileEngineSuspended(kernelEngine))
            #expect(kernelEngine.state == .connected)

            await manager.suspendFileEngine(kernelEngine)

            #expect(manager.isFileEngineSuspended(kernelEngine))
            #expect(kernelEngine.state == .disconnected(error: nil))
            #expect(manager.systemRuntimeEngines.contains { $0 === kernelEngine })

            try await manager.resumeFileEngine(kernelEngine)

            #expect(instances.count == 2)
            #expect(!manager.isFileEngineSuspended(kernelEngine))
            #expect(kernelEngine.state == .connected)
            #expect(manager.currentKernelCacheRuntimeEngine === kernelEngine)
        }

        @Test("Demand leases track active Kernel CLI consumers independently of DriverKit and block suspension while active")
        func demandLeasesTrackActivityAndBlockSuspension() async throws {
            let instances = KernelFileServiceInstances()
            defer { Task { await instances.stopAll() } }
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { file in try instances.credential(for: file) }
                ),
                exclaveKitCacheLaunching: .unavailable,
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
            let kernelEngine = try #require(manager.currentKernelCacheRuntimeEngine)

            let firstLease = try await manager.beginKernelCacheDemand()
            #expect(firstLease === kernelEngine)
            #expect(instances.count == 1)
            #expect(manager.hasActiveKernelCacheDemand)
            #expect(manager.hasActiveOnDemandCacheDemand(for: kernelEngine))
            #expect(!manager.hasActiveDriverKitCacheDemand)

            await manager.suspendFileEngine(kernelEngine)
            #expect(!manager.isFileEngineSuspended(kernelEngine))
            #expect(kernelEngine.state == .connected)

            let secondLease = try await manager.beginKernelCacheDemand()
            #expect(secondLease === kernelEngine)
            #expect(instances.count == 1)

            manager.endKernelCacheDemand(for: kernelEngine)
            #expect(manager.hasActiveKernelCacheDemand)
            #expect(events == ["began:kernelCache", "began:kernelCache"])

            manager.endKernelCacheDemand(for: kernelEngine)
            #expect(!manager.hasActiveKernelCacheDemand)
            #expect(!manager.hasActiveOnDemandCacheDemand(for: kernelEngine))
            #expect(events == ["began:kernelCache", "began:kernelCache", "ended:kernelCache"])
        }

        @Test("Without a file service (standalone CLI host), prepare loads in-process once and preserves engineID and section order")
        func prepareWithoutFileServiceReadsInProcessOnce() async throws {
            let stubFile = try Self.stubCacheFile()
            let manager = RuntimeEngineManager(
                configuration: .headlessHost,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { _ in nil }
                ),
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )

            await manager.launchSystemRuntimeEngines()
            let initialEngineID = try #require(manager.currentKernelCacheRuntimeEngine).engineID

            async let firstRequest = manager.prepareKernelCacheEngine()
            async let secondRequest = manager.prepareKernelCacheEngine()
            let (firstEngine, secondEngine) = try await (firstRequest, secondRequest)

            let readyEngine = try #require(firstEngine)
            #expect(secondEngine === readyEngine)
            #expect(readyEngine.engineID == initialEngineID)
            #expect(readyEngine.source == .kernelCache)
            #expect(readyEngine.state == .localOnly)
            #expect(!(await readyEngine.forwardsRequests))
            #expect(!manager.isFileEngineSuspended(readyEngine))
            #expect(manager.currentKernelCacheRuntimeEngine === readyEngine)
            #expect(manager.systemRuntimeEngines.map(\.source) == [.local, .kernelCache])

            await manager.suspendFileEngine(readyEngine)
            #expect(!manager.isFileEngineSuspended(readyEngine))
            #expect(readyEngine.state == .localOnly)
        }

        @Test("Kernel engine never creates a proxy server, is never mirrored, and never borrows macOS shared cache owners")
        func kernelEngineIsNotMirroredAndDoesNotBorrowSharedCache() async throws {
            let stubFile = try Self.stubCacheFile()
            let macCatalystEngine = RuntimeEngine(
                source: .macCatalystClient,
                engineID: "kernel-tests.shared-cache-catalyst.\(UUID().uuidString)"
            )
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: .init(makeConnectedEngine: { macCatalystEngine }, helperApplication: nil),
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .init(
                    locateCache: { stubFile },
                    credential: { _ in nil }
                ),
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .live
            )

            await manager.launchSystemRuntimeEngines()
            await manager.waitForMacCatalystLaunch()
            await manager.waitForSharedCacheOwnersUpdate()

            let kernelEngine = try #require(manager.currentKernelCacheRuntimeEngine)
            #expect(kernelEngine.sharedCacheOwners == nil)

            manager.updateProxyServers(for: [kernelEngine])
            #expect(manager.proxyServerIdentifiers.isEmpty)

            let descriptors = await manager.buildEngineDescriptors()
            #expect(!descriptors.contains { $0.source == .kernelCache })

            manager.sharesSharedCacheImages = false
            await manager.waitForSharedCacheOwnersUpdate()
        }

        @Test("Live KernelCacheLaunching registers My Mac (Kernel) only when RuntimeKernelCache.isAvailable is true")
        func liveKernelCacheLaunchingHonorsTraitAvailability() async {
            let manager = RuntimeEngineManager(
                configuration: .application,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .live,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )
            await manager.launchSystemRuntimeEngines()
            if !RuntimeKernelCache.isAvailable {
                #expect(manager.currentKernelCacheRuntimeEngine == nil)
            }
        }
    }
}

@MainActor
private final class KernelFileServiceInstances {
    private var hosts: [RuntimeFileServiceHost] = []

    var count: Int { hosts.count }

    func credential(for file: RuntimeFile) throws -> RuntimeConnectionCredential? {
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        host.activate()
        hosts.append(host)
        return .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
    }

    func stopAll() async {
        for host in hosts {
            await host.stop()
        }
    }
}

#endif
