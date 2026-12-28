import RuntimeViewerAppCore
#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// The title and symbol of each runtime object command, the same in every
/// context menu that offers it, on the Mac and in the iOS family's apps.
extension RuntimeObjectAction {
    public var menuTitle: String {
        switch self {
        case .openInNewTab: "Open in New Tab"
        case .openInNextEditorPane: "Open in Next Editor Pane"
        case .openGeneratedInterface: "Open Generated Interface"
        case .findTypeReferences: "Find Type References"
        case .copyName: "Copy Name"
        }
    }

    /// The command's symbol at the system's default size, as a menu item shows it.
    public var menuImage: NSUIImage? {
        menuSymbol.image
    }

    /// The system symbol `menuImage` draws.
    package var menuSymbol: SystemSymbol {
        switch self {
        case .openInNewTab: .plusSquareOnSquare
        case .openInNextEditorPane: .insetFilledRighthalfRectangle
        case .openGeneratedInterface: .swift
        case .findTypeReferences: .magnifyingglass
        case .copyName: .docOnDoc
        }
    }
}
