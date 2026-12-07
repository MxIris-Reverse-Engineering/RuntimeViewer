import Testing
import Foundation
import RuntimeViewerCore
import RuntimeViewerCommunication
@testable import RuntimeViewerEngineManagement

/// Several RuntimeViewers on one Mac — a release build and a debug build side
/// by side, say — all advertise that Mac's device ID, so every Bonjour route an
/// observer opens to them carries the same `hostInfo.hostID`. The engines each
/// of them forwards must still be kept apart. While the mirror registry filed
/// them under that shared ID, each engine list one of them pushed removed and
/// stopped the other's mirrors as "no longer reported", and the other's next
/// push or heartbeat brought them back: the instances kept tearing mirrors
/// down, building them again and sending each other their full image lists.
@Suite("Mirrors forwarded by several RuntimeViewers on one Mac", .serialized)
@MainActor
struct SameMacForwarderMirroringTests {
    private static let inertConfiguration = RuntimeEngineManagerConfiguration(
        advertisesOverBonjour: false,
        sharesEnginesWithPeers: false,
        launchesSystemEngines: false,
        reconnectsInjectedEngines: false,
    )

    /// The device ID both forwarders publish: they run on the same Mac.
    private static let sharedDeviceID = "00006022-001A2B3C4D5E602E"

    private static let releaseInstanceID = "8C2E5A41-7B3D-4F6E-9A1C-0D2B4E6F8A10"

    private static let debugInstanceID = "3F9B1D27-5C4A-4E8B-B6D0-7A2C9E1F3B54"

    /// Nothing listens there, so a mirror's connection attempt fails at once;
    /// the assertions run before it is made.
    private static let unusedPort: UInt16 = 9

    /// The Bonjour route an observer opens to one RuntimeViewer on the Mac,
    /// built the way `connectToBonjourEndpoint` builds it: the host ID is the
    /// device's, the identifier and the origin chain are the process's own.
    private static func route(toInstance instanceID: String, processIdentifier: Int32) -> RuntimeEngine {
        RuntimeEngine(
            source: .bonjour(
                name: "RuntimeViewer",
                identifier: .init(rawValue: "\(sharedDeviceID)-\(processIdentifier)"),
                role: .client
            ),
            hostInfo: RuntimeHostInfo(hostID: sharedDeviceID, hostName: "Mac"),
            originChain: [instanceID]
        )
    }

    /// An engine a RuntimeViewer shares of its own — My Mac or Mac Catalyst —
    /// described the way `buildEngineDescriptors` describes it.
    private static func ownEngine(of instanceID: String, localIdentifier: String) -> RuntimeRemoteEngineDescriptor {
        RuntimeRemoteEngineDescriptor(
            engineID: "\(instanceID)/\(localIdentifier)",
            source: .directTCP(name: localIdentifier, host: "127.0.0.1", port: unusedPort, role: .server),
            hostID: instanceID,
            hostName: "Mac",
            originChain: [instanceID, instanceID],
            directTCPHost: "127.0.0.1",
            directTCPPort: unusedPort
        )
    }

    @Test("each forwarder's engine list leaves the other forwarder's mirrors alone")
    func forwardersOnOneMacKeepEachOthersMirrors() {
        let manager = RuntimeEngineManager(configuration: Self.inertConfiguration, startupHandler: { _ in })
        let releaseRoute = Self.route(toInstance: Self.releaseInstanceID, processIdentifier: 101)
        let debugRoute = Self.route(toInstance: Self.debugInstanceID, processIdentifier: 202)
        let releaseEngines = [
            Self.ownEngine(of: Self.releaseInstanceID, localIdentifier: "local"),
            Self.ownEngine(of: Self.releaseInstanceID, localIdentifier: "macCatalyst"),
        ]
        let debugEngines = [
            Self.ownEngine(of: Self.debugInstanceID, localIdentifier: "local"),
            Self.ownEngine(of: Self.debugInstanceID, localIdentifier: "macCatalyst"),
        ]
        let everyEngineID = Set((releaseEngines + debugEngines).map(\.engineID))

        manager.handleEngineListChanged(releaseEngines, from: releaseRoute)
        manager.handleEngineListChanged(debugEngines, from: debugRoute)

        #expect(Set(manager.mirroredEngines.keys) == everyEngineID)
        let firstMirrors = manager.mirroredEngines

        // Each forwarder repeats its list unchanged, as its heartbeat does
        // every 30 seconds: nothing is to be removed or built again.
        manager.handleEngineListChanged(releaseEngines, from: releaseRoute)
        manager.handleEngineListChanged(debugEngines, from: debugRoute)

        #expect(Set(manager.mirroredEngines.keys) == everyEngineID)
        for (engineID, mirror) in firstMirrors {
            #expect(manager.mirroredEngines[engineID] === mirror, "the mirror of \(engineID) was built again")
        }
    }
}
