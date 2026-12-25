import Foundation
import IDEKitCore
import RuntimeViewerCore

/// What a document's window shows: the engine it is on, and the step on screen in each editor pane.
///
/// Work the user starts and has to wait for — a recent object whose image is indexed first, a
/// member whose declaration is looked up — takes one when it starts and asks for the document's
/// again before it opens anything. If the window has moved on, what the user went to meanwhile stays
/// on screen (codebase audit CA.56).
struct DocumentScreen {
    /// One pane's active tab and what it shows; no entry for an empty tab.
    private struct PaneStep: Hashable {
        let tabIdentifier: DocumentTabIdentifier
        let entry: NavigationEntry?
    }

    private let engineIdentifier: ObjectIdentifier

    private let paneSteps: Set<PaneStep>

    @MainActor
    fileprivate init(of documentState: DocumentState) {
        engineIdentifier = ObjectIdentifier(documentState.runtimeEngine)
        paneSteps = Set(documentState.editorArea.panes.values.map { pane in
            PaneStep(tabIdentifier: pane.activeTab.id, entry: pane.activeTab.currentEntry)
        })
    }

    /// Whether `other` shows something this one does not: another engine, or a pane on another tab
    /// or another step of its tab. A pane that was closed, and the focus going from one pane to
    /// another, show nothing new.
    fileprivate func hasMovedOn(to other: DocumentScreen) -> Bool {
        engineIdentifier != other.engineIdentifier || !other.paneSteps.isSubset(of: paneSteps)
    }
}

extension DocumentState {
    /// What the window shows now.
    var screen: DocumentScreen {
        DocumentScreen(of: self)
    }

    /// Whether the user has gone to something else since the window showed `screen`.
    func hasMovedOn(from screen: DocumentScreen) -> Bool {
        screen.hasMovedOn(to: self.screen)
    }
}
