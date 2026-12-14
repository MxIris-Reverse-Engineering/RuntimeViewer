import RuntimeViewerAppCore
#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// The title and symbol of each command in an editor tab's menu — the Mac's tab bar and the iOS
/// family's tab strip alike (proposal `ios-editor-tab-strip`).
extension EditorTabCommand {
    /// Xcode's titles for the closing commands; the object commands keep the title they have in
    /// every other menu.
    public var menuTitle: String {
        switch self {
        case .close: "Close Tab"
        case .closeOthers: "Close Other Tabs"
        case .closeToTheRight: "Close Tabs to the Right"
        case .runtimeObjectAction(let action): action.menuTitle
        }
    }

    /// No image for the closing commands, as in Xcode; an object command's own otherwise.
    public var menuImage: NSUIImage? {
        switch self {
        case .close, .closeOthers, .closeToTheRight: nil
        case .runtimeObjectAction(let action): action.menuImage
        }
    }
}
