import Foundation
import Testing
import RuntimeViewerCore
import RuntimeViewerCommunication
@testable import RuntimeViewerAppCore
@testable import RuntimeViewerAppUI

/// The system symbol that stands for an engine in the iOS family (proposal `ios-sidebar-navigators`):
/// this device, a process attached on it, another device by its platform, a file, loaded frameworks.
@Suite("Runtime engine symbols")
struct RuntimeEngineSymbolTests {
    private static let localHostIdentifier = "local-host"
    private static let otherHostIdentifier = "other-host"

    private static func symbol(for source: RuntimeSource, hostIdentifier: String = otherHostIdentifier, operatingSystemVersion: String = "macOS 27.2", modelIdentifier: String = "Mac16,9") -> SystemSymbol {
        RuntimeEngineSymbol.symbol(
            forSource: source,
            hostIdentifier: hostIdentifier,
            operatingSystemVersion: operatingSystemVersion,
            modelIdentifier: modelIdentifier,
            localHostIdentifier: localHostIdentifier,
            localDeviceSymbol: .ipad
        )
    }

    @Test("this device's own runtime, DriverKit cache, Kernel cache, and ExclaveKit cache are the device the app runs on")
    func localEngineIsThisDevice() {
        #expect(Self.symbol(for: .local, hostIdentifier: Self.localHostIdentifier) == .ipad)
        #expect(Self.symbol(for: .driverKitCache, hostIdentifier: Self.localHostIdentifier) == .ipad)
        #expect(Self.symbol(for: .kernelCache, hostIdentifier: Self.localHostIdentifier) == .ipad)
        #expect(Self.symbol(for: .exclaveKitCache, hostIdentifier: Self.localHostIdentifier) == .ipad)
    }

    @Test("a process attached on this device is a generic app")
    func attachedProcessIsAnApp() {
        let source = RuntimeSource.injectedTCP(name: "Mail", host: "127.0.0.1", port: 1234, identifier: "mail", role: .client)
        #expect(Self.symbol(for: source, hostIdentifier: Self.localHostIdentifier, operatingSystemVersion: "iOS 27.2") == .appDashed)
    }

    @Test("another device is its platform's device, a Mac for anything unknown")
    func otherDevicesByPlatform() {
        let source = RuntimeSource.bonjour(name: "Desk", identifier: "desk", role: .client)
        #expect(Self.symbol(for: source, operatingSystemVersion: "macOS 27.2") == .desktopcomputer)
        #expect(Self.symbol(for: source, operatingSystemVersion: "iOS 27.2") == .iphone)
        #expect(Self.symbol(for: source, operatingSystemVersion: "visionOS 27.0") == .visionpro)
        #expect(Self.symbol(for: source, operatingSystemVersion: "tvOS 27.0") == .appletv)
        #expect(Self.symbol(for: source, operatingSystemVersion: "watchOS 27.0") == .applewatch)
        #expect(Self.symbol(for: source, operatingSystemVersion: "macCatalyst 27.2") == .desktopcomputer)
        #expect(Self.symbol(for: source, operatingSystemVersion: "") == .desktopcomputer)
    }

    /// An iPad describes its system as iOS, as an iPhone does; only its model tells them apart.
    @Test("a device reached over the network that runs iOS is an iPad or an iPhone by its model")
    func iPadByItsModel() {
        let source = RuntimeSource.bonjour(name: "Tablet", identifier: "tablet", role: .client)
        #expect(Self.symbol(for: source, operatingSystemVersion: "iOS 27.2", modelIdentifier: "iPad16,3") == .ipad)
        #expect(Self.symbol(for: source, operatingSystemVersion: "iOS 27.2", modelIdentifier: "iPhone18,1") == .iphone)
    }

    @Test("a file read from disk is a document, frameworks loaded into an instance a package")
    func filesAndFrameworks() {
        let fileURL = URL(fileURLWithPath: "/tmp/Example.dylib")
        #expect(Self.symbol(for: .file(name: "Example", url: fileURL), hostIdentifier: Self.localHostIdentifier) == .doc)
        #expect(Self.symbol(for: .frameworkInstance(name: "Example", frameworkURL: fileURL, identifier: "instance"), hostIdentifier: Self.localHostIdentifier) == .shippingbox)
    }
}
