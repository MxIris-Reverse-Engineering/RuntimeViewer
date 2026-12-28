#if canImport(UIKit)

import UIKit
import RuntimeViewerApplication
import RuntimeViewerArchitectures

typealias EditorAreaTransition = Transition<ContentNavigationController>

/// The window's editor area, the counterpart of the Mac's coordinator of the same name: it binds the
/// one pane's `EditorPaneViewModel` to the content column's navigation controller and has the
/// `ContentCoordinator` line the column's pages up with the pane's active tab.
///
/// `MainCoordinator` hands it every `SelectionRoute` that reaches the editor area, after the route
/// has changed the document (`.apply`). The window has one pane, whose ID it takes as it is made: the
/// editor area is replaced only by `.switchEngine`, which this window does not send yet. Its root is
/// the content coordinator's — the content column's navigation controller — which is what the
/// window's split view shows.
final class EditorAreaCoordinator: ViewCoordinator<EditorAreaRoute, EditorAreaTransition> {
    let documentState: DocumentState

    let contentCoordinator: ContentCoordinator

    init(documentState: DocumentState) {
        self.documentState = documentState
        let contentCoordinator = ContentCoordinator(documentState: documentState)
        self.contentCoordinator = contentCoordinator
        super.init(rootViewController: contentCoordinator.contentNavigationController, initialRoute: nil)
        addChild(contentCoordinator)
        // One pane, so the tabs' menus offer only what a window with one pane can do.
        let viewModel = EditorPaneViewModel(
            paneIdentifier: documentState.editorArea.focusedPaneIdentifier,
            documentState: documentState,
            router: self,
            allowsMultipleEditorPanes: false
        )
        rootViewController.setupBindings(for: viewModel)
    }

    override func prepareTransition(for route: EditorAreaRoute) -> EditorAreaTransition {
        switch route {
        case .sync:
            contentCoordinator.synchronize(after: nil)
        case .apply(let selectionRoute):
            contentCoordinator.synchronize(after: selectionRoute)
        }
        return .none()
    }
}

#endif
