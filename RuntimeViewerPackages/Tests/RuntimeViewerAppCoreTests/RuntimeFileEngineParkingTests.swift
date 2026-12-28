#if os(macOS)

import Foundation
import Testing
import Dependencies
import RuntimeViewerCore
@testable import RuntimeViewerCommunication
@testable import RuntimeViewerEngineManagement
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// Letting a file engine's process go while no document is on it. The
/// documents coming and going are the background-work registry's occupancy
/// changes, sent here directly; the engine reads its file from a
/// `RuntimeFileServiceHost` over an anonymous listener, as in the manager's
/// own suite.
@Suite("RuntimeFileEngineParking", .serialized)
@MainActor
struct RuntimeFileEngineParkingTests {
    private struct Fixture {
        let manager: RuntimeEngineManager
        let parking: RuntimeFileEngineParking
        let registry: RuntimeEngineBackgroundWorkRegistry
        let host: RuntimeFileServiceHost
    }

    /// - Parameter readingInThisProcess: Read files as the iOS apps do, in
    ///   this process, rather than in a file service instance.
    private static func makeFixture(readingInThisProcess: Bool = false) throws -> Fixture {
        let manager = RuntimeEngineManager(configuration: .application, startupHandler: { _ in })
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        host.activate()
        if readingInThisProcess {
            manager.fileReading = .inThisProcess
        } else {
            manager.fileReading = .inFileService { file in
                .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
            }
        }
        return try withDependencies {
            $0.runtimeEngineManager = manager
        } operation: {
            // The parking lets a file go through the opener, on the same manager.
            let opener = RuntimeFileOpener()
            return try withDependencies {
                $0.runtimeFileOpener = opener
            } operation: {
                @Dependency(\.runtimeEngineBackgroundWorkRegistry) var registry
                let parking = RuntimeFileEngineParking()
                parking.gracePeriod = .milliseconds(100)
                parking.start()
                return Fixture(manager: manager, parking: parking, registry: registry, host: host)
            }
        }
    }

    private static func file() throws -> RuntimeFile {
        try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
    }

    @Test("A file engine nobody is on is suspended once the grace period is over")
    func vacatedEngineIsSuspended() async throws {
        let fixture = try Self.makeFixture()
        defer { Task { await fixture.host.stop() } }
        let engine = try await fixture.manager.runtimeEngine(reading: try Self.file())

        fixture.registry.occupancyChanges.send(.vacated(engine))

        #expect(fixture.parking.isSuspensionPending(for: engine))
        let suspended = await pollUntil { fixture.manager.isFileEngineSuspended(engine) }
        #expect(suspended, "the engine was not suspended after the grace period")
        #expect(!fixture.parking.isSuspensionPending(for: engine))
        #expect(fixture.manager.fileRuntimeEngines.contains { $0 === engine })
    }

    @Test("A document coming back within the grace period keeps the engine running")
    func occupiedAgainInTimeKeepsTheEngine() async throws {
        let fixture = try Self.makeFixture()
        defer { Task { await fixture.host.stop() } }
        let engine = try await fixture.manager.runtimeEngine(reading: try Self.file())

        fixture.registry.occupancyChanges.send(.vacated(engine))
        fixture.registry.occupancyChanges.send(.occupied(engine))
        try await Task.sleep(for: .milliseconds(300))

        #expect(!fixture.manager.isFileEngineSuspended(engine))
        #expect(!fixture.parking.isSuspensionPending(for: engine))
        #expect(engine.state == .connected)
    }

    @Test("An engine that is not a file one is left alone")
    func otherEnginesAreLeftAlone() async throws {
        let fixture = try Self.makeFixture()
        defer { Task { await fixture.host.stop() } }
        let engine = RuntimeEngine(source: .local, engineID: "file-engine-parking-test.local")

        fixture.registry.occupancyChanges.send(.vacated(engine))

        #expect(!fixture.parking.isSuspensionPending(for: engine))
    }

    /// The iOS apps read files in their own process, where an engine cannot
    /// be suspended: a closed file would hold its parsed images and file
    /// descriptors until the app quit (proposal `window-model-on-ios`).
    @Test("A file engine that read its file in this process is taken off the list once the grace period is over")
    func inProcessEngineIsTakenOffTheList() async throws {
        let fixture = try Self.makeFixture(readingInThisProcess: true)
        defer { Task { await fixture.host.stop() } }
        let engine = try await fixture.manager.runtimeEngine(reading: try Self.file())
        #expect(fixture.manager.fileRuntimeEngines.contains { $0 === engine })

        fixture.registry.occupancyChanges.send(.vacated(engine))

        let takenOff = await pollUntil { !fixture.manager.fileRuntimeEngines.contains { $0 === engine } }
        #expect(takenOff, "the engine was still listed after the grace period")
        #expect(fixture.manager.file(of: engine) == nil)
        #expect(!fixture.parking.isSuspensionPending(for: engine))
    }

    @Test("DriverKit cache woken on demand with no document is suspended after the grace period, and stays listed")
    func driverKitDemandWakeupWithoutWindowSuspendsAfterGracePeriod() async throws {
        let stubFile = try Self.file()
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        host.activate()
        defer { Task { await host.stop() } }

        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { file in
                    .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
                }
            ),
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .unavailable,
            sharedCacheEligibility: .unavailable
        )
        let (parking, registry) = withDependencies {
            $0.runtimeEngineManager = manager
        } operation: {
            let opener = RuntimeFileOpener()
            return withDependencies {
                $0.runtimeFileOpener = opener
            } operation: {
                @Dependency(\.runtimeEngineBackgroundWorkRegistry) var registry
                let parking = RuntimeFileEngineParking()
                parking.gracePeriod = .milliseconds(100)
                parking.start()
                return (parking, registry)
            }
        }
        _ = registry

        await manager.launchSystemRuntimeEngines()
        let driverKitEngine = try #require(await manager.prepareDriverKitCacheEngine())
        #expect(!manager.isFileEngineSuspended(driverKitEngine))
        #expect(parking.isSuspensionPending(for: driverKitEngine))

        let suspended = await pollUntil { manager.isFileEngineSuspended(driverKitEngine) }
        #expect(suspended, "DriverKit cache woken by CLI without a window was not suspended after grace period")
        #expect(manager.systemRuntimeEngines.contains { $0 === driverKitEngine })
        #expect(!parking.isSuspensionPending(for: driverKitEngine))
    }

    @Test("DriverKit cache woken on demand while a document occupies it stays running until vacated")
    func driverKitDemandWakeupWhileOccupiedDoesNotSuspend() async throws {
        let stubFile = try Self.file()
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        host.activate()
        defer { Task { await host.stop() } }

        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { file in
                    .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
                }
            ),
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .unavailable,
            sharedCacheEligibility: .unavailable
        )
        let (parking, registry) = withDependencies {
            $0.runtimeEngineManager = manager
        } operation: {
            let opener = RuntimeFileOpener()
            return withDependencies {
                $0.runtimeFileOpener = opener
            } operation: {
                @Dependency(\.runtimeEngineBackgroundWorkRegistry) var registry
                let parking = RuntimeFileEngineParking()
                parking.gracePeriod = .milliseconds(100)
                parking.start()
                return (parking, registry)
            }
        }

        await manager.launchSystemRuntimeEngines()
        let driverKitEngine = try #require(manager.currentDriverKitCacheRuntimeEngine)
        let memberToken = NSObject()
        let work = withDependencies {
            $0.settings = .preview
        } operation: {
            registry.join(driverKitEngine, as: ObjectIdentifier(memberToken))
        }
        defer { registry.leave(work, as: ObjectIdentifier(memberToken)) }

        _ = try await manager.prepareDriverKitCacheEngine()
        #expect(!parking.isSuspensionPending(for: driverKitEngine))
        try await Task.sleep(for: .milliseconds(250))
        #expect(!manager.isFileEngineSuspended(driverKitEngine))
    }

    @Test("An in-flight CLI command holding a DriverKit demand lease is never suspended mid-flight, and parks only after it ends")
    func driverKitInFlightDemandLeasePreventsMidFlightSuspension() async throws {
        let stubFile = try Self.file()
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        host.activate()
        defer { Task { await host.stop() } }

        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { file in
                    .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
                }
            ),
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .unavailable,
            sharedCacheEligibility: .unavailable
        )
        let (parking, registry) = withDependencies {
            $0.runtimeEngineManager = manager
        } operation: {
            let opener = RuntimeFileOpener()
            return withDependencies {
                $0.runtimeFileOpener = opener
            } operation: {
                @Dependency(\.runtimeEngineBackgroundWorkRegistry) var registry
                let parking = RuntimeFileEngineParking()
                parking.gracePeriod = .milliseconds(100)
                parking.start()
                return (parking, registry)
            }
        }

        await manager.launchSystemRuntimeEngines()
        let driverKitEngine = try #require(await manager.beginDriverKitCacheDemand())
        #expect(driverKitEngine.state == .connected)
        #expect(!parking.isSuspensionPending(for: driverKitEngine))

        // Even if a window vacates while the CLI command is running, and even
        // after more than 2x the grace period elapses, the active lease must
        // keep the engine connected.
        registry.occupancyChanges.send(.vacated(driverKitEngine))
        try await Task.sleep(for: .milliseconds(250))
        #expect(!manager.isFileEngineSuspended(driverKitEngine))
        #expect(driverKitEngine.state == .connected)
        #expect(!parking.isSuspensionPending(for: driverKitEngine))

        // Only after the command ends does the idle grace period begin.
        manager.endDriverKitCacheDemand(for: driverKitEngine)
        #expect(parking.isSuspensionPending(for: driverKitEngine))

        let suspended = await pollUntil { manager.isFileEngineSuspended(driverKitEngine) }
        #expect(suspended, "DriverKit cache was not suspended after the CLI demand ended")
    }

    @Test("Kernel cache woken on demand with no document stays running while CLI demand is active, and parks after it ends")
    func kernelCacheDemandWakeupParksAfterDemandEnds() async throws {
        let stubFile = try Self.file()
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        host.activate()
        defer { Task { await host.stop() } }

        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { file in
                    .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
                }
            ),
            exclaveKitCacheLaunching: .unavailable,
            sharedCacheEligibility: .unavailable
        )
        let (parking, registry) = withDependencies {
            $0.runtimeEngineManager = manager
        } operation: {
            let opener = RuntimeFileOpener()
            return withDependencies {
                $0.runtimeFileOpener = opener
            } operation: {
                @Dependency(\.runtimeEngineBackgroundWorkRegistry) var registry
                let parking = RuntimeFileEngineParking()
                parking.gracePeriod = .milliseconds(100)
                parking.start()
                return (parking, registry)
            }
        }

        await manager.launchSystemRuntimeEngines()
        let kernelEngine = try #require(await manager.beginKernelCacheDemand())
        #expect(kernelEngine.state == .connected)
        #expect(!parking.isSuspensionPending(for: kernelEngine))

        registry.occupancyChanges.send(.vacated(kernelEngine))
        try await Task.sleep(for: .milliseconds(250))
        #expect(!manager.isFileEngineSuspended(kernelEngine))
        #expect(!parking.isSuspensionPending(for: kernelEngine))

        manager.endKernelCacheDemand(for: kernelEngine)
        #expect(parking.isSuspensionPending(for: kernelEngine))

        let suspended = await pollUntil { manager.isFileEngineSuspended(kernelEngine) }
        #expect(suspended, "Kernel cache was not suspended after the CLI demand ended")
        #expect(manager.systemRuntimeEngines.contains { $0 === kernelEngine })
    }

    @Test("ExclaveKit cache woken on demand with no document stays running while CLI demand is active, and parks after it ends")
    func exclaveKitCacheDemandWakeupParksAfterDemandEnds() async throws {
        let stubFile = try Self.file()
        let (listener, endpoint) = try RuntimeXPCServiceListenerConnection.anonymous()
        let host = RuntimeFileServiceHost(connection: listener)
        host.activate()
        defer { Task { await host.stop() } }

        let manager = RuntimeEngineManager(
            configuration: .application,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .init(
                locateCache: { stubFile },
                credential: { file in
                    .xpcService(.anonymousListener(endpoint.carryingLaunchPayload(try RuntimeFileService.launchPayload(for: file))))
                }
            ),
            sharedCacheEligibility: .unavailable
        )
        let (parking, registry) = withDependencies {
            $0.runtimeEngineManager = manager
        } operation: {
            let opener = RuntimeFileOpener()
            return withDependencies {
                $0.runtimeFileOpener = opener
            } operation: {
                @Dependency(\.runtimeEngineBackgroundWorkRegistry) var registry
                let parking = RuntimeFileEngineParking()
                parking.gracePeriod = .milliseconds(100)
                parking.start()
                return (parking, registry)
            }
        }

        await manager.launchSystemRuntimeEngines()
        let exclaveKitEngine = try #require(await manager.beginExclaveKitCacheDemand())
        #expect(exclaveKitEngine.state == .connected)
        #expect(!parking.isSuspensionPending(for: exclaveKitEngine))

        registry.occupancyChanges.send(.vacated(exclaveKitEngine))
        try await Task.sleep(for: .milliseconds(250))
        #expect(!manager.isFileEngineSuspended(exclaveKitEngine))
        #expect(!parking.isSuspensionPending(for: exclaveKitEngine))

        manager.endExclaveKitCacheDemand(for: exclaveKitEngine)
        #expect(parking.isSuspensionPending(for: exclaveKitEngine))

        let suspended = await pollUntil { manager.isFileEngineSuspended(exclaveKitEngine) }
        #expect(suspended, "ExclaveKit cache was not suspended after the CLI demand ended")
        #expect(manager.systemRuntimeEngines.contains { $0 === exclaveKitEngine })
    }
}

private func pollUntil(
    timeout: Duration = .seconds(10),
    _ condition: () async -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return await condition()
}

#endif
