#if os(macOS)

import Dependencies
import Foundation
import RuntimeViewerCore
import Testing
import RuntimeViewerHelperClient
@testable import RuntimeViewerEngineManagement

/// Contract suite for how `RuntimeProcessAttacher` decides the transport a
/// target is reached through.
///
/// The decision is the part of the attach flow that used to be inline in
/// `AttachToProcessViewModel` and had no test: everything after it needs the
/// helper daemon and a live target, everything in it is a function of the
/// payload slice and two probes.
@Suite("RuntimeProcessAttacher")
@MainActor
struct RuntimeProcessAttacherTests {
    private let target = RuntimeProcessAttacher.Target(name: "Finder", processIdentifier: 4321)
    private let simulatorDeviceID = "20DAFF33-83CA-4C2F-AD0E-809B05501803"

    private func route(
        payloadPlatform: PayloadPlatform,
        isMachLookupBlocked: Bool = false,
        environment: [String: String]? = nil
    ) throws -> RuntimeProcessAttacher.Route {
        try RuntimeProcessAttacher.route(
            for: target,
            payloadPlatform: payloadPlatform,
            sandboxProbe: { _ in isMachLookupBlocked },
            environmentProbe: { _ in environment }
        )
    }

    @Test("A Mac target that can look up the Mach service is reached over XPC")
    func macTargetWithMachLookupUsesXPC() throws {
        #expect(try route(payloadPlatform: .macOS, isMachLookupBlocked: false) == .xpc)
    }

    @Test("A Mac target whose sandbox denies mach-lookup falls back to the localhost socket")
    func sandboxedMacTargetUsesLocalSocket() throws {
        #expect(try route(payloadPlatform: .macOS, isMachLookupBlocked: true) == .localSocket)
    }

    @Test("A simulator target is reached over Bonjour on the device its environment names")
    func simulatorTargetUsesBonjourOnItsDevice() throws {
        #expect(
            try route(payloadPlatform: .iOSSimulator, environment: ["SIMULATOR_UDID": simulatorDeviceID])
                == .simulatorBonjour(deviceID: simulatorDeviceID)
        )
    }

    @Test("A simulator target never consults the sandbox probe")
    func simulatorTargetSkipsSandboxProbe() throws {
        // The probe chooses between XPC and the socket; a simulator payload
        // takes neither, so asking would be a wasted kernel round-trip at best
        // and a wrong answer at worst.
        var probed = false
        _ = try RuntimeProcessAttacher.route(
            for: target,
            payloadPlatform: .iOSSimulator,
            sandboxProbe: { _ in
                probed = true
                return true
            },
            environmentProbe: { _ in ["SIMULATOR_UDID": simulatorDeviceID] }
        )
        #expect(probed == false)
    }

    @Test("A simulator target whose device cannot be identified is refused before anything is installed", arguments: [
        nil,
        [:],
        ["SIMULATOR_UDID": ""],
    ] as [[String: String]?])
    func simulatorTargetWithoutDeviceIsRefused(environment: [String: String]?) {
        #expect {
            try route(payloadPlatform: .iOSSimulator, environment: environment)
        } throws: { error in
            guard case RuntimeEngineManager.AttachedEngineHandshakeError.simulatorDeviceUnidentifiable(let name, let processIdentifier) = error else {
                return false
            }
            return name == target.name && processIdentifier == target.processIdentifier
        }
    }

    /// A payload is injected into a process once: loading it again runs none of its code, so a
    /// second engine for the process would never be connected to, while the first one answered the
    /// check for it and the attach reported success. The codebase audit's CA.52.
    ///
    /// The process identifier is past the largest one the system hands out, so an attach that
    /// does not stop at the engine there is fails reading the process instead of injecting into one.
    @Test("Attaching to a process attached already gives the engine there is, and adds none", arguments: [false, true])
    func attachingAgainGivesTheEngineThereIs(isSandbox: Bool) async throws {
        try await withDependencies {
            $0.context = .live
        } operation: {
            @Dependency(\.runtimeInjectClient) var runtimeInjectClient
            let manager = RuntimeEngineManager(
                configuration: .deviceApplication,
                startupHandler: { _ in },
                macCatalystLaunching: nil,
                driverKitCacheLaunching: .unavailable,
                kernelCacheLaunching: .unavailable,
                exclaveKitCacheLaunching: .unavailable,
                sharedCacheEligibility: .unavailable
            )
            let attachedTarget = RuntimeProcessAttacher.Target(name: "Attached", processIdentifier: 999_999)
            let attachedEngine = RuntimeEngine(source: isSandbox
                ? .localSocket(name: "Attached", identifier: "999999", role: .client)
                : .remote(name: "Attached", identifier: "999999", role: .client))
            let otherEngine = RuntimeEngine(source: .remote(name: "Other", identifier: "999998", role: .client))
            manager.attachedRuntimeEngines = [otherEngine, attachedEngine]
            let attacher = RuntimeProcessAttacher(
                engineManager: manager,
                injectClient: runtimeInjectClient,
                sandboxProbe: { _ in isSandbox },
                environmentProbe: { _ in nil }
            )
            var phases: [RuntimeProcessAttacher.Phase] = []

            let outcome = try await attacher.attach(attachedTarget) { phases.append($0) }

            #expect(outcome.engine === attachedEngine)
            #expect(outcome.transport == (isSandbox ? .localSocket : .xpc))
            #expect(outcome.payloadPlatform == .macOS)
            #expect(phases.isEmpty, "nothing is installed or injected")
            #expect(manager.attachedRuntimeEngines.count == 2)
        }
    }

    @Test("Every route reports the transport the outcome will carry")
    func routesMapToTransports() {
        #expect(RuntimeProcessAttacher.Route.xpc.transport == .xpc)
        #expect(RuntimeProcessAttacher.Route.localSocket.transport == .localSocket)
        #expect(RuntimeProcessAttacher.Route.simulatorBonjour(deviceID: simulatorDeviceID).transport == .simulatorBonjour)
    }
}

#endif
