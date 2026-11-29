import Testing
import Foundation
import RuntimeViewerCommunication
@testable import RuntimeViewerEngineManagement

/// Which Bonjour peers the browser leaves alone because they are another
/// RuntimeViewer for Mac on this Mac: such a peer reaches the same runtime as
/// this process, so mirroring it only shows this Mac a second time.
@Suite("Bonjour peers on this Mac")
struct SameMacBonjourPeerTests {
    private static let localDeviceID = "00006022-001A2B3C4D5E602E"

    private static let otherDeviceID = "00008112-000E1D2C3B4A5F6E"

    private static let macApplication = RuntimeDeviceMetadata(modelIdentifier: "Mac15,14", osVersion: "macOS 27.2.1")

    @Test("another RuntimeViewer for Mac on this Mac is left alone")
    func anotherApplicationOnThisMacIsSkipped() {
        #expect(RuntimeEngineManager.isAnotherApplicationOnThisMac(
            deviceID: Self.localDeviceID,
            deviceMetadata: Self.macApplication,
            localDeviceID: Self.localDeviceID
        ))
    }

    @Test("a RuntimeViewer for Mac on another Mac is connected to")
    func applicationOnAnotherMacIsConnected() {
        #expect(!RuntimeEngineManager.isAnotherApplicationOnThisMac(
            deviceID: Self.otherDeviceID,
            deviceMetadata: Self.macApplication,
            localDeviceID: Self.localDeviceID
        ))
    }

    @Test(
        "a peer on this Mac that is not a Mac app is connected to",
        arguments: [
            // The iOS app running on this Mac: its runtime is its own process's.
            RuntimeDeviceMetadata(modelIdentifier: "Mac15,14", osVersion: "iOS 27.2.1"),
            RuntimeDeviceMetadata(modelIdentifier: "Mac15,14", osVersion: "macCatalyst 27.2.1"),
        ]
    )
    func otherPlatformsOnThisMacAreConnected(metadata: RuntimeDeviceMetadata) {
        #expect(!RuntimeEngineManager.isAnotherApplicationOnThisMac(
            deviceID: Self.localDeviceID,
            deviceMetadata: metadata,
            localDeviceID: Self.localDeviceID
        ))
    }

    @Test("a peer that publishes no device ID or no metadata is connected to")
    func peerWithoutIdentityIsConnected() {
        #expect(!RuntimeEngineManager.isAnotherApplicationOnThisMac(
            deviceID: nil,
            deviceMetadata: Self.macApplication,
            localDeviceID: Self.localDeviceID
        ))
        #expect(!RuntimeEngineManager.isAnotherApplicationOnThisMac(
            deviceID: Self.localDeviceID,
            deviceMetadata: nil,
            localDeviceID: Self.localDeviceID
        ))
    }
}
