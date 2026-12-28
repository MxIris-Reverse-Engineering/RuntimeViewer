import Foundation
import RuntimeViewerCore
import RuntimeViewerCrossReferences
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// A click on a cross-reference row that found a function waits for the corpus to say where the
/// function's member is declared before it opens it. What the user opened meanwhile, and the engine
/// the window moved to, have to stay as they are: the sibling of the start page's recent objects in
/// the codebase audit's CA.56.
@Suite("Cross-reference row navigation")
@MainActor
struct FindCrossReferenceNavigationTests {
    private static let member = RuntimeMemberReference(
        object: Fixtures.runtimeObject(name: "Caller"),
        name: "callsIt",
        kind: .objcMethod,
        isStatic: false
    )

    private func openMember(in environment: ViewModelTestEnvironment, whileWaiting: () -> Void) async throws {
        let lookup = try #require(FindCrossReferenceNavigation.open(
            Self.member,
            declaration: nil,
            placement: .destination(.focusedTab),
            in: environment.documentState,
            generationOptions: .init()
        ))
        whileWaiting()
        await lookup.value
    }

    @Test("the member's type opens once the lookup is over")
    func memberOpens() async throws {
        let environment = ViewModelTestEnvironment()

        try await openMember(in: environment) {}

        #expect(environment.documentState.selectedRuntimeObject == Self.member.object)
    }

    @Test("a lookup that ends after the user opened something else leaves that on screen")
    func lateLookupLeavesWhatWasOpenedMeanwhile() async throws {
        let environment = ViewModelTestEnvironment()
        let openedMeanwhile = Fixtures.runtimeObject(name: "OpenedMeanwhile")

        try await openMember(in: environment) {
            environment.documentState.selectionRouter.trigger(.open(openedMeanwhile, in: .focusedTab))
        }

        #expect(environment.documentState.selectedRuntimeObject == openedMeanwhile)
    }

    @Test("a lookup that ends after the window moved to another engine opens nothing there")
    func lateLookupOpensNothingOnAnotherEngine() async throws {
        let environment = ViewModelTestEnvironment()
        let otherEngine = RuntimeEngine(source: .local, engineID: "FindCrossReferenceNavigationTests.movedTo")

        try await openMember(in: environment) {
            environment.documentState.selectionRouter.trigger(.switchEngine(otherEngine))
        }

        #expect(environment.documentState.editorArea.hasShownNothing)
    }
}
