import AppKit
import Testing
@testable import RuntimeViewerAppCore
@testable import RuntimeViewerAppUI

/// The titles and images of an editor tab's menu, which the Mac's tab bar and the iOS family's tab
/// strip share (proposal `ios-editor-tab-strip`). They moved from the Mac's pane view controller
/// unchanged: Xcode's titles for the closing commands, the object commands' own elsewhere.
@Suite("Editor tab command menu items")
struct EditorTabCommandMenuTests {
    @Test("the closing commands carry Xcode's titles and no image")
    func closingCommandsMatchXcode() {
        #expect(EditorTabCommand.close.menuTitle == "Close Tab")
        #expect(EditorTabCommand.closeOthers.menuTitle == "Close Other Tabs")
        #expect(EditorTabCommand.closeToTheRight.menuTitle == "Close Tabs to the Right")
    }

    @MainActor
    @Test("the closing commands have no image, the object commands their own")
    func imagesFollowTheCommand() {
        #expect(EditorTabCommand.close.menuImage == nil)
        #expect(EditorTabCommand.closeOthers.menuImage == nil)
        #expect(EditorTabCommand.closeToTheRight.menuImage == nil)
        let copyName = EditorTabCommand.runtimeObjectAction(.copyName)
        #expect(copyName.menuTitle == RuntimeObjectAction.copyName.menuTitle)
        #expect(copyName.menuImage?.size == RuntimeObjectAction.copyName.menuImage?.size)
    }
}
