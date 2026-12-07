import Foundation

extension DocumentState {
    /// The image the toolbar's Generation Options button acts on (proposals
    /// `generation-options-image-overrides` and `generation-options-toolbar-popover`): the one the
    /// focused editor pane's tab shows — the image its object is in, or the image of an image page —
    /// or, on an empty tab, the image the sidebar has open. `nil` when there is none, which disables
    /// the button.
    public var imagePathForGenerationOptions: String? {
        if let entry = editorArea.focusedPane.activeTab.currentEntry {
            return entry.object?.imagePath ?? entry.imagePath
        }
        return currentImageNode?.path
    }
}
