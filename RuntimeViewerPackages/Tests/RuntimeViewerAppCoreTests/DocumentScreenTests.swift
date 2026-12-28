import Foundation
import RuntimeViewerCore
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// Which routes count as the user going to something else, for work that opens something once it is
/// done waiting.
@Suite("Document screen")
@MainActor
struct DocumentScreenTests {
    private let environment = ViewModelTestEnvironment()

    private var documentState: DocumentState {
        environment.documentState
    }

    private func open(_ name: String, in destination: SelectionRoute.Destination = .focusedTab) {
        documentState.selectionRouter.trigger(.open(Fixtures.runtimeObject(name: name), in: destination))
    }

    /// Whether `action` takes the window to something else.
    private func movesOn(_ action: () -> Void) -> Bool {
        let screen = documentState.screen
        action()
        return documentState.hasMovedOn(from: screen)
    }

    @Test("opening an object, in the tab on screen or in a new one, moves the window on")
    func openingMovesOn() {
        #expect(movesOn { open("First") })
        #expect(movesOn { open("Second") })
        #expect(movesOn { open("Third", in: .newTab) })
    }

    @Test("opening an image, going back, and choosing another tab move the window on")
    func navigatingMovesOn() {
        open("First")
        open("Second")
        #expect(movesOn { documentState.selectionRouter.trigger(.backward) })
        #expect(movesOn { documentState.selectionRouter.trigger(.openImage(Fixtures.sampleImagePath, in: .newTab)) })
        let firstTabIdentifier = documentState.editorArea.focusedPane.tabs[0].id
        #expect(movesOn { documentState.selectionRouter.trigger(.switchTab(firstTabIdentifier)) })
    }

    @Test("moving to another engine moves the window on, with nothing open before or after")
    func switchingTheEngineMovesOn() {
        #expect(movesOn { documentState.selectionRouter.trigger(.switchEngine(RuntimeEngine(source: .local, engineID: "DocumentScreenTests.other"))) })
    }

    @Test("an object shown in one pane and opened in another moves the window on")
    func openingInAnotherPaneMovesOn() {
        open("First")
        documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        documentState.selectionRouter.trigger(.newTab)

        #expect(movesOn { open("First") })
    }

    @Test("splitting the editor, a new empty tab, the focus and a closed pane leave the window where it is")
    func arrangingTheEditorDoesNotMoveOn() throws {
        open("First")
        let firstPaneIdentifier = documentState.editorArea.focusedPaneIdentifier

        #expect(!movesOn { documentState.selectionRouter.trigger(.newEditorPane(.onRight)) })
        #expect(!movesOn { documentState.selectionRouter.trigger(.focusEditorPane(firstPaneIdentifier)) })
        #expect(!movesOn { documentState.selectionRouter.trigger(.newTab) })
        let secondPaneIdentifier = try #require(documentState.editorArea.orderedPanes.map(\.id).first { $0 != firstPaneIdentifier })
        #expect(!movesOn { documentState.selectionRouter.trigger(.closeEditorPane(secondPaneIdentifier)) })
    }
}
