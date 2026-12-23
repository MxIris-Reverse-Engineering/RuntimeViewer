import Foundation
import Testing
import RxSwift
import RuntimeViewerArchitectures
@testable import RuntimeViewerCore
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// What one editor pane's view model shows (proposal `editor-panes`): its tab bar while any pane
/// has a second tab, its jump bar (proposal `editor-jump-bar`), whether it has the focus, and the
/// button that closes it.
@Suite("EditorPaneViewModel")
@MainActor
struct EditorPaneViewModelTests {
    private let router = MockRouter<EditorAreaRoute>()
    private let tabSelectedRelay = PublishRelay<DocumentTabIdentifier>()
    private let tabClosedRelay = PublishRelay<DocumentTabIdentifier>()
    private let closeButtonClickedRelay = PublishRelay<Void>()
    private let backgroundClickedRelay = PublishRelay<Void>()
    private let jumpBarChoiceRelay = PublishRelay<EditorJumpBarChoice>()
    private let jumpBarPathCopiedRelay = PublishRelay<String>()
    private let forwardClickedRelay = PublishRelay<Void>()
    private let navigationHistorySelectedRelay = PublishRelay<Int>()
    private let newTabClickedRelay = PublishRelay<Void>()

    private func makeViewModel(
        for paneIdentifier: EditorPaneIdentifier,
        in environment: ViewModelTestEnvironment
    ) -> (EditorPaneViewModel, EditorPaneViewModel.Output) {
        let viewModel = environment.make {
            EditorPaneViewModel(paneIdentifier: paneIdentifier, documentState: environment.documentState, router: router)
        }
        let output = viewModel.transform(.init(
            tabSelected: tabSelectedRelay.asSignal(),
            tabClosed: tabClosedRelay.asSignal(),
            closeButtonClicked: closeButtonClickedRelay.asSignal(),
            backgroundClicked: backgroundClickedRelay.asSignal(),
            jumpBarChoiceSelected: jumpBarChoiceRelay.asSignal(),
            jumpBarPathCopied: jumpBarPathCopiedRelay.asSignal(),
            forwardClicked: forwardClickedRelay.asSignal(),
            navigationHistorySelected: navigationHistorySelectedRelay.asSignal(),
            newTabClicked: newTabClickedRelay.asSignal()
        ))
        return (viewModel, output)
    }

    @Test("the only pane with one tab hides its tab bar and its close button")
    func theOnlyPaneShowsNoBar() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(for: environment.documentState.editorArea.focusedPaneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        #expect(try await nextValue(from: output.isTabBarHidden) == true)
        #expect(try await nextValue(from: output.isCloseButtonHidden) == true)
    }

    @Test("the only pane shows its tab bar from its second tab on")
    func theOnlyPaneShowsTheBarFromTheSecondTab() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(for: environment.documentState.editorArea.focusedPaneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        environment.documentState.selectionRouter.trigger(.newTab)

        #expect(try await nextValue(from: output.isTabBarHidden) == false)
        #expect(try await nextValue(from: output.tabBarSnapshot).items.count == 2)
        #expect(try await nextValue(from: output.isCloseButtonHidden) == false, "closing the pane would close its tabs")
    }

    @Test("the only pane shows its close button while it shows something, and closing it leaves one empty tab")
    func theOnlyPaneClosesToAnEmptyTab() async throws {
        let environment = ViewModelTestEnvironment()
        let paneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let (viewModel, output) = makeViewModel(for: paneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        environment.documentState.selectionRouter.trigger(.open(Fixtures.runtimeObject(name: "Shown"), in: .focusedTab))
        #expect(try await nextValue(from: output.isCloseButtonHidden) == false)

        closeButtonClickedRelay.accept(())
        #expect(environment.documentState.editorArea.layout.paneIdentifiers == [paneIdentifier])
        #expect(environment.documentState.editorArea.hasShownNothing)
        #expect(try await nextValue(from: output.isCloseButtonHidden) == true)
        #expect(try await nextValue(from: output.isJumpBarHidden) == true)
    }

    @Test("with a second pane every pane shows its close button, but no tab bar over one tab")
    func aSecondPaneShowsEveryBar() async throws {
        let environment = ViewModelTestEnvironment()
        let firstPaneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let (viewModel, output) = makeViewModel(for: firstPaneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        environment.documentState.selectionRouter.trigger(.newEditorPane(.onRight))

        #expect(try await nextValue(from: output.isTabBarHidden) == true, "one tab in each pane: the close button sits in the jump bar, where it shows")
        #expect(try await nextValue(from: output.isCloseButtonHidden) == false)
        #expect(try await nextValue(from: output.isFocused) == false, "the new pane took the focus")
    }

    @Test("a second tab in any pane shows every pane's tab bar, as Xcode does")
    func aSecondTabAnywhereShowsEveryTabBar() async throws {
        let environment = ViewModelTestEnvironment()
        let firstPaneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let (viewModel, output) = makeViewModel(for: firstPaneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        environment.documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        #expect(environment.documentState.editorArea.focusedPaneIdentifier != firstPaneIdentifier)

        environment.documentState.selectionRouter.trigger(.newTab)

        #expect(try await nextValue(from: output.isTabBarHidden) == false, "the other pane's second tab shows this pane's tab bar too")
    }

    @Test("clicking a pane's background focuses it, and its close button closes it")
    func clicksFocusAndClose() async throws {
        let environment = ViewModelTestEnvironment()
        let firstPaneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let (viewModel, output) = makeViewModel(for: firstPaneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        environment.documentState.selectionRouter.trigger(.newEditorPane(.onRight))

        backgroundClickedRelay.accept(())
        #expect(environment.documentState.editorArea.focusedPaneIdentifier == firstPaneIdentifier)
        #expect(try await nextValue(from: output.isFocused) == true)

        closeButtonClickedRelay.accept(())
        #expect(environment.documentState.editorArea.layout.paneIdentifiers.count == 1)
        #expect(environment.documentState.editorArea[firstPaneIdentifier] == nil)
    }

    @Test("selecting and closing tabs act on the tab named, in its pane")
    func tabClicksActOnTheirTab() async throws {
        let environment = ViewModelTestEnvironment()
        let paneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let firstTabIdentifier = environment.documentState.editorArea.focusedPane.activeTabIdentifier
        let (viewModel, _) = makeViewModel(for: paneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        environment.documentState.selectionRouter.trigger(.newTab)
        let secondTabIdentifier = environment.documentState.editorArea.focusedPane.activeTabIdentifier

        tabSelectedRelay.accept(firstTabIdentifier)
        #expect(environment.documentState.editorArea.focusedPane.activeTabIdentifier == firstTabIdentifier)

        tabClosedRelay.accept(secondTabIdentifier)
        #expect(environment.documentState.editorArea.focusedPane.tabs.map(\.id) == [firstTabIdentifier])
    }

    // MARK: - Jump bar

    @Test("the jump bar points at what the pane's active tab shows")
    func jumpBarFollowsTheActiveTab() async throws {
        let environment = ViewModelTestEnvironment()
        let paneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let (viewModel, output) = makeViewModel(for: paneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let object = Fixtures.runtimeObject(name: "Shown")

        #expect(try await nextValue(from: output.jumpBarLocation) == .nothing)

        environment.documentState.selectionRouter.trigger(.open(object, in: .focusedTab))
        #expect(try await nextValue(from: output.jumpBarLocation) == .object(object))

        environment.documentState.selectionRouter.trigger(.openImage(Fixtures.sampleImagePath, in: .focusedTab))
        #expect(try await nextValue(from: output.jumpBarLocation) == .image(path: Fixtures.sampleImagePath))
    }

    @Test("the jump bar shows only while the active tab shows an image or an object")
    func jumpBarHiddenOverAnEmptyTab() async throws {
        let environment = ViewModelTestEnvironment()
        let paneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let firstTabIdentifier = environment.documentState.editorArea.focusedPane.activeTabIdentifier
        let (viewModel, output) = makeViewModel(for: paneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        #expect(try await nextValue(from: output.isJumpBarHidden) == true, "a new document's tab shows nothing")

        environment.documentState.selectionRouter.trigger(.open(Fixtures.runtimeObject(name: "Shown"), in: .focusedTab))
        #expect(try await nextValue(from: output.isJumpBarHidden) == false)

        environment.documentState.selectionRouter.trigger(.newTab)
        #expect(try await nextValue(from: output.isJumpBarHidden) == true, "the new tab shows nothing")

        environment.documentState.selectionRouter.trigger(.openImage(Fixtures.sampleImagePath, in: .focusedTab))
        #expect(try await nextValue(from: output.isJumpBarHidden) == false, "an image's page shows it")

        environment.documentState.selectionRouter.trigger(.newTab)
        tabSelectedRelay.accept(firstTabIdentifier)
        #expect(try await nextValue(from: output.isJumpBarHidden) == false, "back on the tab showing the object")
    }

    @Test("a choice in the jump bar of a pane without the focus focuses that pane and opens there")
    func jumpBarChoiceOpensInItsPane() async throws {
        let environment = ViewModelTestEnvironment()
        let firstPaneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let (viewModel, _) = makeViewModel(for: firstPaneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        environment.documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        #expect(environment.documentState.editorArea.focusedPaneIdentifier != firstPaneIdentifier)
        let object = Fixtures.runtimeObject(name: "Chosen")

        jumpBarChoiceRelay.accept(EditorJumpBarChoice(target: .image(path: Fixtures.sampleImagePath), destination: .focusedTab))
        #expect(environment.documentState.editorArea.focusedPaneIdentifier == firstPaneIdentifier)
        #expect(environment.documentState.editorArea[firstPaneIdentifier]?.activeTab.imagePath == Fixtures.sampleImagePath)
        #expect(environment.documentState.currentImageNode == nil, "the sidebar stays where it was")

        jumpBarChoiceRelay.accept(EditorJumpBarChoice(target: .object(object), destination: .newTab))
        #expect(environment.documentState.editorArea[firstPaneIdentifier]?.tabs.count == 2)
        #expect(environment.documentState.selectedRuntimeObject == object)
    }

    // MARK: - History and tabs (the iOS family's pane buttons)

    /// Opens `objects` one after another in the focused pane's active tab.
    private func open(_ objects: [RuntimeObject], in environment: ViewModelTestEnvironment) {
        for object in objects {
            environment.documentState.selectionRouter.trigger(.open(object, in: .focusedTab))
        }
    }

    @Test("Forward in a pane without the focus focuses that pane and goes forward in its tab")
    func forwardClickFocusesPaneThenGoesForward() {
        let environment = ViewModelTestEnvironment()
        let firstPaneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let (viewModel, _) = makeViewModel(for: firstPaneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let first = Fixtures.runtimeObject(name: "First")
        let second = Fixtures.runtimeObject(name: "Second")
        open([first, second], in: environment)
        environment.documentState.selectionRouter.trigger(.backward)
        environment.documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        #expect(environment.documentState.editorArea.focusedPaneIdentifier != firstPaneIdentifier)

        forwardClickedRelay.accept(())

        #expect(environment.documentState.editorArea.focusedPaneIdentifier == firstPaneIdentifier)
        #expect(environment.documentState.editorArea[firstPaneIdentifier]?.activeTab.object == second)
    }

    @Test("a step chosen in a pane's history menu is jumped to in that pane")
    func historySelectionJumpsInThisPane() {
        let environment = ViewModelTestEnvironment()
        let firstPaneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let (viewModel, _) = makeViewModel(for: firstPaneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let objects = ["First", "Second", "Third"].map { Fixtures.runtimeObject(name: $0) }
        open(objects, in: environment)
        environment.documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        let secondPaneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        #expect(secondPaneIdentifier != firstPaneIdentifier)

        navigationHistorySelectedRelay.accept(0)

        #expect(environment.documentState.editorArea.focusedPaneIdentifier == firstPaneIdentifier)
        #expect(environment.documentState.editorArea[firstPaneIdentifier]?.activeTab.history.currentIndex == 0)
        #expect(environment.documentState.editorArea[secondPaneIdentifier]?.activeTab.object == objects[2], "the other pane stays where it was")
    }

    @Test("New Tab in a pane without the focus adds the tab to that pane")
    func newTabClickAddsTabToThisPane() {
        let environment = ViewModelTestEnvironment()
        let firstPaneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let (viewModel, _) = makeViewModel(for: firstPaneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        open([Fixtures.runtimeObject(name: "Shown")], in: environment)
        environment.documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        let secondPaneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier

        newTabClickedRelay.accept(())

        let firstPane = environment.documentState.editorArea[firstPaneIdentifier]
        #expect(environment.documentState.editorArea.focusedPaneIdentifier == firstPaneIdentifier)
        #expect(firstPane?.tabs.count == 2)
        #expect(firstPane?.activeTab.history.entries.isEmpty == true, "the new tab is the active one and shows nothing")
        #expect(environment.documentState.editorArea[secondPaneIdentifier]?.tabs.count == 1)
    }

    @Test("whether Forward is enabled follows this pane's active tab, not the focused pane's")
    func canGoForwardFollowsThisPanesActiveTab() async throws {
        let environment = ViewModelTestEnvironment()
        let firstPaneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let (viewModel, output) = makeViewModel(for: firstPaneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        #expect(try await nextValue(from: output.canGoForward) == false, "a new document's tab has nowhere to go")

        open([Fixtures.runtimeObject(name: "First"), Fixtures.runtimeObject(name: "Second")], in: environment)
        environment.documentState.selectionRouter.trigger(.backward)
        #expect(try await nextValue(from: output.canGoForward) == true)

        environment.documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        #expect(environment.documentState.editorArea.focusedPane.activeTab.history.canGoForward == false)
        #expect(try await nextValue(from: output.canGoForward) == true, "the focused pane's tab cannot go forward, this one still can")

        environment.documentState.selectionRouter.trigger(.focusEditorPane(firstPaneIdentifier))
        environment.documentState.selectionRouter.trigger(.newTab)
        #expect(try await nextValue(from: output.canGoForward) == false, "this pane's new tab has nowhere to go")
    }

    @Test("the history the pane offers is its active tab's, and follows a switch of tab")
    func navigationHistoryFollowsTabSwitch() async throws {
        let environment = ViewModelTestEnvironment()
        let paneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let firstTabIdentifier = environment.documentState.editorArea.focusedPane.activeTabIdentifier
        let (viewModel, output) = makeViewModel(for: paneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let first = Fixtures.runtimeObject(name: "First")
        let second = Fixtures.runtimeObject(name: "Second")
        let third = Fixtures.runtimeObject(name: "Third")

        let emptyHistory = try await nextValue(from: output.navigationHistory)
        #expect(emptyHistory.items.isEmpty)
        #expect(emptyHistory.currentIndex == -1)

        open([first, second], in: environment)
        let firstTabHistory = try await nextValue(from: output.navigationHistory)
        #expect(firstTabHistory.items.map(\.displayName) == ["First", "Second"])
        #expect(firstTabHistory.currentIndex == 1)

        environment.documentState.selectionRouter.trigger(.newTab)
        open([third], in: environment)
        let secondTabHistory = try await nextValue(from: output.navigationHistory)
        #expect(secondTabHistory.items.map(\.displayName) == ["Third"])
        #expect(secondTabHistory.currentIndex == 0)

        tabSelectedRelay.accept(firstTabIdentifier)
        #expect(try await nextValue(from: output.navigationHistory) == firstTabHistory)
    }

    @Test("a tab's icon descriptor is its object's glyph at the menus' size, its image's kind, or none")
    func tabIconDescriptorMatchesEntry() async throws {
        let environment = ViewModelTestEnvironment()
        let paneIdentifier = environment.documentState.editorArea.focusedPaneIdentifier
        let (viewModel, output) = makeViewModel(for: paneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let object = Fixtures.runtimeObject(name: "Shown", kind: .objc(.type(.class)))

        environment.documentState.selectionRouter.trigger(.open(object, in: .focusedTab))
        environment.documentState.selectionRouter.trigger(.newTab)
        environment.documentState.selectionRouter.trigger(.openImage(Fixtures.sampleImagePath, in: .focusedTab))
        environment.documentState.selectionRouter.trigger(.newTab)

        let items = try await nextValue(from: output.tabBarSnapshot).items
        #expect(items.map { $0.icon?.iconDescriptor } == [
            .runtimeObject(.objc(.type(.class)), size: NavigationHistorySnapshot.iconSize),
            .imageKind(RuntimeImageKind(ofImageAt: Fixtures.sampleImagePath)),
            nil,
        ])
    }

    @Test("a path copied from the jump bar's context menu goes on the pasteboard")
    func jumpBarPathCopiedGoesOnThePasteboard() {
        let environment = ViewModelTestEnvironment()
        let (viewModel, _) = makeViewModel(for: environment.documentState.editorArea.focusedPaneIdentifier, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        jumpBarPathCopiedRelay.accept("usr/lib/libobjc.A.dylib")
        jumpBarPathCopiedRelay.accept("/usr/lib/libobjc.A.dylib")

        #expect(environment.pasteboard.copiedStrings == ["usr/lib/libobjc.A.dylib", "/usr/lib/libobjc.A.dylib"])
    }
}
