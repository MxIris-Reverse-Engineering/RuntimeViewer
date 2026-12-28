import Foundation
import RuntimeViewerCrossReferences
import Testing
import RxSwift
import RuntimeViewerArchitectures
@testable import RuntimeViewerCore
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// An editor tab's context menu and the order a drag leaves the tabs in
/// (proposal `context-menus`).
@Suite("Editor tab commands")
@MainActor
struct EditorTabCommandTests {
    private let router = MockRouter<EditorAreaRoute>()
    private let tabCommandChosenRelay = PublishRelay<(command: EditorTabCommand, tabIdentifier: DocumentTabIdentifier)>()
    private let tabsReorderedRelay = PublishRelay<[DocumentTabIdentifier]>()
    private let adjacentTabRequestedRelay = PublishRelay<EditorTabDirection>()

    private let nsObject = Fixtures.runtimeObject(name: "NSObject", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)
    private let nsCopying = Fixtures.runtimeObject(name: "NSCopying", kind: .objc(.type(.protocol)), imagePath: TestImages.libobjc)
    private let nsString = Fixtures.runtimeObject(name: "NSString", kind: .objc(.type(.class)), imagePath: TestImages.foundation)

    @Test("a lone tab offers Close Tab and the commands on its object, less the two that act on the focused tab")
    func loneTabCommands() {
        let environment = ViewModelTestEnvironment()
        environment.documentState.selectionRouter.trigger(.open(nsObject, in: .focusedTab))
        let viewModel = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        let tabIdentifier = environment.documentState.editorArea.focusedPane.tabs[0].id

        // A build without cross references offers no Find Type References (`CrossReferenceAvailabilityTests`).
        let findTypeReferences: [EditorTabCommand] = RuntimeCrossReferences.isAvailable ? [.runtimeObjectAction(.findTypeReferences)] : []
        let expectedCommands: [EditorTabCommand] = [.close, .runtimeObjectAction(.openInNextEditorPane)] + findTypeReferences + [.runtimeObjectAction(.copyName)]
        #expect(viewModel.commands(forTab: tabIdentifier) == expectedCommands)
    }

    @Test("the closing commands follow the tabs around the one clicked")
    func closingCommandsFollowTheNeighbours() {
        let environment = openThreeTabs()
        let viewModel = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let tabIdentifiers = environment.documentState.editorArea.focusedPane.tabs.map(\.id)

        #expect(viewModel.commands(forTab: tabIdentifiers[0]).prefix(3) == [.close, .closeOthers, .closeToTheRight])
        #expect(viewModel.commands(forTab: tabIdentifiers[2]).prefix(2) == [.close, .closeOthers])
        #expect(!viewModel.commands(forTab: tabIdentifiers[2]).contains(.closeToTheRight))
    }

    @Test("Close Other Tabs leaves only the tab clicked")
    func closeOtherTabsLeavesTheClickedTab() async throws {
        let environment = openThreeTabs()
        let viewModel = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let tabIdentifiers = environment.documentState.editorArea.focusedPane.tabs.map(\.id)

        tabCommandChosenRelay.accept((.closeOthers, tabIdentifiers[1]))

        let editorArea = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.tabs.count == 1 }
        #expect(editorArea.focusedPane.tabs.map(\.id) == [tabIdentifiers[1]])
    }

    @Test("Close Tabs to the Right closes the tabs after the one clicked")
    func closeTabsToTheRightClosesTheLaterTabs() async throws {
        let environment = openThreeTabs()
        let viewModel = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let tabIdentifiers = environment.documentState.editorArea.focusedPane.tabs.map(\.id)

        tabCommandChosenRelay.accept((.closeToTheRight, tabIdentifiers[0]))

        let editorArea = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.tabs.count == 1 }
        #expect(editorArea.focusedPane.tabs.map(\.id) == [tabIdentifiers[0]])
    }

    @Test("a command on the object is carried out on the tab's own object")
    func objectCommandActsOnTheTabsObject() {
        let environment = openThreeTabs()
        let viewModel = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let tabIdentifiers = environment.documentState.editorArea.focusedPane.tabs.map(\.id)

        tabCommandChosenRelay.accept((.runtimeObjectAction(.copyName), tabIdentifiers[1]))

        #expect(environment.pasteboard.copiedStrings == [nsCopying.displayName])
    }

    @Test("dragging a tab moves it in the pane")
    func draggingATabMovesIt() async throws {
        let environment = openThreeTabs()
        let viewModel = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let tabIdentifiers = environment.documentState.editorArea.focusedPane.tabs.map(\.id)

        tabsReorderedRelay.accept([tabIdentifiers[2], tabIdentifiers[0], tabIdentifiers[1]])

        let editorArea = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.tabs.first?.id == tabIdentifiers[2] }
        #expect(editorArea.focusedPane.tabs.map(\.id) == [tabIdentifiers[2], tabIdentifiers[0], tabIdentifiers[1]])
    }

    @Test("the tab a drag moved is the one without which both orders agree")
    func movedTabIsTheOneWithoutWhichTheOrdersAgree() {
        let first = DocumentTabIdentifier()
        let second = DocumentTabIdentifier()
        let third = DocumentTabIdentifier()

        let movedToFront = EditorPaneViewModel.movedTab(from: [first, second, third], to: [third, first, second])
        #expect(movedToFront?.tabIdentifier == third)
        #expect(movedToFront?.destinationIndex == 0)

        let movedToBack = EditorPaneViewModel.movedTab(from: [first, second, third], to: [second, third, first])
        #expect(movedToBack?.tabIdentifier == first)
        #expect(movedToBack?.destinationIndex == 2)

        #expect(EditorPaneViewModel.movedTab(from: [first, second], to: [first, second]) == nil)
        #expect(EditorPaneViewModel.movedTab(from: [first, second], to: [first, third]) == nil)
    }

    @Test("a tab in a window with one pane offers what such a window can do, without Open in Next Editor Pane")
    func singlePaneWindowTabCommands() {
        let environment = ViewModelTestEnvironment()
        environment.documentState.selectionRouter.trigger(.open(nsObject, in: .focusedTab))
        let viewModel = makeViewModel(in: environment, allowsMultipleEditorPanes: false)
        defer { withExtendedLifetime(viewModel) {} }

        let tabIdentifier = environment.documentState.editorArea.focusedPane.tabs[0].id
        let expectedObjectCommands = RuntimeObjectAction.actionsInSinglePaneWindow(for: nsObject)
            .filter { $0 != .openInNewTab && $0 != .openGeneratedInterface }
            .map(EditorTabCommand.runtimeObjectAction)

        #expect(viewModel.commands(forTab: tabIdentifier) == [.close] + expectedObjectCommands)
        #expect(!viewModel.commands(forTab: tabIdentifier).contains(.runtimeObjectAction(.openInNextEditorPane)))
        #expect(viewModel.commands(forTab: tabIdentifier).contains(.runtimeObjectAction(.copyName)))
    }

    @Test("Show Next Tab goes to the tab after the active one and wraps around from the last")
    func nextTabWrapsAround() async throws {
        let environment = openThreeTabs()
        let viewModel = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let tabIdentifiers = environment.documentState.editorArea.focusedPane.tabs.map(\.id)
        #expect(environment.documentState.editorArea.focusedPane.activeTabIdentifier == tabIdentifiers[2])

        adjacentTabRequestedRelay.accept(.next)
        let wrapped = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.activeTabIdentifier == tabIdentifiers[0] }
        #expect(wrapped.focusedPane.activeTabIdentifier == tabIdentifiers[0])

        adjacentTabRequestedRelay.accept(.next)
        let advanced = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.activeTabIdentifier == tabIdentifiers[1] }
        #expect(advanced.focusedPane.activeTabIdentifier == tabIdentifiers[1])
    }

    @Test("Show Previous Tab goes to the tab before the active one and wraps around from the first")
    func previousTabWrapsAround() async throws {
        let environment = openThreeTabs()
        environment.documentState.selectionRouter.trigger(.switchTab(environment.documentState.editorArea.focusedPane.tabs[0].id))
        let viewModel = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let tabIdentifiers = environment.documentState.editorArea.focusedPane.tabs.map(\.id)

        adjacentTabRequestedRelay.accept(.previous)
        let wrapped = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.activeTabIdentifier == tabIdentifiers[2] }
        #expect(wrapped.focusedPane.activeTabIdentifier == tabIdentifiers[2])
    }

    @Test("Show Next Tab with a single tab changes nothing")
    func adjacentTabWithOneTabDoesNothing() {
        let environment = ViewModelTestEnvironment()
        environment.documentState.selectionRouter.trigger(.open(nsObject, in: .focusedTab))
        let viewModel = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let pane = environment.documentState.editorArea.focusedPane

        // No neighbour to show, so the view model triggers no route at all — not even a
        // `.switchTab` to the tab on screen, which the document would swallow without a sign.
        #expect(EditorPaneViewModel.adjacentTabIdentifier(in: pane, direction: .next) == nil)
        #expect(EditorPaneViewModel.adjacentTabIdentifier(in: pane, direction: .previous) == nil)

        adjacentTabRequestedRelay.accept(.next)
        adjacentTabRequestedRelay.accept(.previous)

        #expect(environment.documentState.editorArea.focusedPane.activeTabIdentifier == pane.activeTabIdentifier)
        #expect(environment.documentState.editorArea.focusedPane.tabs.map(\.id) == pane.tabs.map(\.id))
    }

    @Test("the adjacent tab wraps around in both directions")
    func adjacentTabIdentifierWrapsAround() {
        let environment = openThreeTabs()
        let pane = environment.documentState.editorArea.focusedPane
        let tabIdentifiers = pane.tabs.map(\.id)

        #expect(EditorPaneViewModel.adjacentTabIdentifier(in: pane, direction: .next) == tabIdentifiers[0])
        #expect(EditorPaneViewModel.adjacentTabIdentifier(in: pane, direction: .previous) == tabIdentifiers[1])
    }

    // MARK: - Helpers

    /// NSObject, NSCopying and NSString, each in a tab of its own.
    private func openThreeTabs() -> ViewModelTestEnvironment {
        let environment = ViewModelTestEnvironment()
        environment.documentState.selectionRouter.trigger(.open(nsObject, in: .focusedTab))
        environment.documentState.selectionRouter.trigger(.open(nsCopying, in: .newTab))
        environment.documentState.selectionRouter.trigger(.open(nsString, in: .newTab))
        return environment
    }

    private func makeViewModel(in environment: ViewModelTestEnvironment, allowsMultipleEditorPanes: Bool = true) -> EditorPaneViewModel {
        let viewModel = environment.make {
            EditorPaneViewModel(
                paneIdentifier: environment.documentState.editorArea.focusedPaneIdentifier,
                documentState: environment.documentState,
                router: router,
                allowsMultipleEditorPanes: allowsMultipleEditorPanes
            )
        }
        _ = viewModel.transform(.init(
            tabSelected: .empty(),
            tabClosed: .empty(),
            closeButtonClicked: .empty(),
            backgroundClicked: .empty(),
            tabCommandChosen: tabCommandChosenRelay.asSignal(),
            tabsReordered: tabsReorderedRelay.asSignal(),
            adjacentTabRequested: adjacentTabRequestedRelay.asSignal()
        ))
        return viewModel
    }
}
