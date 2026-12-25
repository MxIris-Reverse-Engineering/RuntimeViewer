#if os(macOS)

import Dependencies
import Foundation
import RuntimeViewerCommunication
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

    /// A manager with `engines` attached that starts nothing of its own.
    private static func manager(withAttached engines: [RuntimeEngine]) -> RuntimeEngineManager {
        let manager = RuntimeEngineManager(
            configuration: .deviceApplication,
            startupHandler: { _ in },
            macCatalystLaunching: nil,
            driverKitCacheLaunching: .unavailable,
            kernelCacheLaunching: .unavailable,
            exclaveKitCacheLaunching: .unavailable,
            sharedCacheEligibility: .unavailable
        )
        manager.attachedRuntimeEngines = engines
        return manager
    }

    /// Past the largest process identifier the system hands out: an attach that goes on to the
    /// process fails reading it, and never installs anything or injects into one.
    private static let unusedProcessIdentifier: pid_t = 999_999

    private static func engine(attachedTo processIdentifier: pid_t, isSandbox: Bool) -> RuntimeEngine {
        let identifier = RuntimeSource.Identifier(rawValue: processIdentifier.description)
        return RuntimeEngine(source: isSandbox
            ? .localSocket(name: "Attached", identifier: identifier, role: .client)
            : .remote(name: "Attached", identifier: identifier, role: .client))
    }

    /// A payload is injected into a process once: loading it again runs none of its code, so a
    /// second engine for the process would never be connected to, while the first one answered the
    /// check for it and the attach reported success. The codebase audit's CA.52.
    @Test("Attaching to a process attached already gives the engine there is, and adds none", arguments: [false, true])
    func attachingAgainGivesTheEngineThereIs(isSandbox: Bool) async throws {
        try await withDependencies {
            $0.context = .live
        } operation: {
            @Dependency(\.runtimeInjectClient) var runtimeInjectClient
            let attachedEngine = Self.engine(attachedTo: Self.unusedProcessIdentifier, isSandbox: isSandbox)
            let otherEngine = Self.engine(attachedTo: Self.unusedProcessIdentifier - 1, isSandbox: isSandbox)
            let manager = Self.manager(withAttached: [otherEngine, attachedEngine])
            let attacher = RuntimeProcessAttacher(
                engineManager: manager,
                injectClient: runtimeInjectClient,
                sandboxProbe: { _ in isSandbox },
                environmentProbe: { _ in nil },
                peerAnswerProbe: { $0 === attachedEngine }
            )
            var phases: [RuntimeProcessAttacher.Phase] = []

            let outcome = try await attacher.attach(.init(name: "Attached", processIdentifier: Self.unusedProcessIdentifier)) { phases.append($0) }

            #expect(outcome.engine === attachedEngine)
            #expect(outcome.transport == (isSandbox ? .localSocket : .xpc))
            #expect(outcome.payloadPlatform == .macOS)
            #expect(phases.isEmpty, "nothing is installed or injected")
            #expect(manager.attachedRuntimeEngines.count == 2)
        }
    }

    /// The process an engine was attached to can be gone and its identifier another process's, as
    /// with a record of a sandboxed process read back at launch. The engine here is no sandboxed
    /// process's: taking one of those down rewrites the user's own records.
    @Test("An engine whose process does not answer is taken down, and the attach goes on to the process")
    func attachingPastAnEngineThatDoesNotAnswer() async throws {
        try await withDependencies {
            $0.context = .live
        } operation: {
            @Dependency(\.runtimeInjectClient) var runtimeInjectClient
            let staleEngine = Self.engine(attachedTo: Self.unusedProcessIdentifier, isSandbox: false)
            let otherEngine = Self.engine(attachedTo: Self.unusedProcessIdentifier - 1, isSandbox: false)
            let manager = Self.manager(withAttached: [staleEngine, otherEngine])
            let attacher = RuntimeProcessAttacher(
                engineManager: manager,
                injectClient: runtimeInjectClient,
                sandboxProbe: { _ in false },
                environmentProbe: { _ in nil },
                peerAnswerProbe: { _ in false }
            )

            await #expect(throws: RuntimeInjectClient.Error.self) {
                _ = try await attacher.attach(.init(name: "Attached", processIdentifier: Self.unusedProcessIdentifier))
            }

            #expect(manager.attachedRuntimeEngines.count == 1)
            #expect(manager.attachedRuntimeEngines.first === otherEngine)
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
