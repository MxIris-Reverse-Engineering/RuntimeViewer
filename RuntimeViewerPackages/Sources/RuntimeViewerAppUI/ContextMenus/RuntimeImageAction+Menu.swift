import RuntimeViewerAppCore
#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// The title and symbol of each image command, the same in the Mac's image list and in the iOS
/// family's (proposal `ios-sidebar-navigators`).
extension RuntimeImageAction {
    public var menuTitle: String {
        switch self {
        case .open: "Open"
        case .findInImage: "Find in This Image…"
        case .showNamingWordCloud: "Show Naming Word Cloud"
        case .copyName: "Copy Name"
        case .copyPath: "Copy Path"
        case .copyFullPath: "Copy Full Path"
        case .showInFinder: "Show in Finder"
        }
    }

    /// The command's symbol at the system's default size, as a menu item shows it.
    @MainActor
    public var menuImage: NSUIImage? {
        menuSymbol.image
    }

    /// The system symbol `menuImage` draws.
    private var menuSymbol: SystemSymbol {
        switch self {
        case .open: .arrowRightCircle
        case .findInImage: .magnifyingglass
        case .showNamingWordCloud: .cloud
        case .copyName, .copyPath, .copyFullPath: .docOnDoc
        case .showInFinder: .folder
        }
    }
}
