import Foundation
import RuntimeViewerCore

extension DocumentState {
    /// Opens a row of File › Open Quickly… or of an empty pane's start page in `destination`, from
    /// the focused pane: an object in the form a tab shows it already, when one does
    /// (`EditorArea.shownForm(of:)`); an image as its image page, with the sidebar going into the
    /// image as a click on its row there would — the image's objects are chosen in the sidebar.
    ///
    /// The sidebar's page of another image gives way to it. An image the engine does not list
    /// (`RuntimeEngine.listedImageNode(forImagePath:)`), such as a recent one the engine has not
    /// listed yet, opens its image page alone.
    func open(_ item: ContentStartPageItemCellViewModel.Item, in destination: SelectionRoute.Destination) {
        switch item {
        case .object(let object):
            selectionRouter.trigger(.open(editorArea.shownForm(of: object) ?? object, in: destination))
        case .image(let imagePath):
            selectionRouter.trigger(.openImage(imagePath, in: destination))
            if let imageNode = runtimeEngine.listedImageNode(forImagePath: imagePath) {
                selectionRouter.trigger(.switchImage(imageNode))
            }
        }
    }
}
