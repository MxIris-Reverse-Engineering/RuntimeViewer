import Foundation
import RuntimeViewerCore
import RuntimeViewerCommunication
import RuntimeViewerAppCore

/// The system symbol that stands for an engine in the iOS family, where no picture of a device or a
/// process is at hand (proposal `ios-sidebar-navigators`): the Mac's `RuntimeEngineIconProvider` draws
/// devices from their model codes through CoreTypes, which iOS does not have.
///
/// This device is the device its interface idiom names; a process attached on this device is a generic
/// app; another device, reached over the network, is its platform's device; a file read from disk is a
/// document and frameworks loaded into an instance a package.
public enum RuntimeEngineSymbol {
    /// The symbol of an engine of `source`, served by the host `hostIdentifier` that runs `operatingSystemVersion`
    /// (`RuntimeDeviceMetadata.osVersion`, such as `iOS 27.2`) on the model `modelIdentifier`
    /// (`RuntimeDeviceMetadata.modelIdentifier`, such as `iPad16,3`). `localHostIdentifier` is this
    /// process's own instance (`RuntimeNetworkBonjour.localInstanceID`), and `localDeviceSymbol` the symbol
    /// of the device the app runs on.
    public static func symbol(
        forSource source: RuntimeSource,
        hostIdentifier: String,
        operatingSystemVersion: String,
        modelIdentifier: String,
        localHostIdentifier: String,
        localDeviceSymbol: SystemSymbol
    ) -> SystemSymbol {
        switch source {
        case .local, .driverKitCache, .kernelCache, .exclaveKitCache:
            return localDeviceSymbol
        case .file:
            return .doc
        case .frameworkInstance:
            return .shippingbox
        default:
            // An engine served from this device that is not its own runtime is a process attached here.
            guard hostIdentifier != localHostIdentifier else { return .appDashed }
            return deviceSymbol(forOperatingSystemVersion: operatingSystemVersion, modelIdentifier: modelIdentifier)
        }
    }

    /// The device family a host's system version names — an iPad by its model, since it runs iOS too;
    /// a Mac for anything else, as the Mac's picker falls back to a display.
    private static func deviceSymbol(forOperatingSystemVersion operatingSystemVersion: String, modelIdentifier: String) -> SystemSymbol {
        if modelIdentifier.hasPrefix("iPad") {
            return .ipad
        }
        return switch operatingSystemVersion.prefix(while: { $0 != " " }) {
        case "iOS": .iphone
        case "visionOS": .visionpro
        case "tvOS": .appletv
        case "watchOS": .applewatch
        default: .desktopcomputer
        }
    }
}
