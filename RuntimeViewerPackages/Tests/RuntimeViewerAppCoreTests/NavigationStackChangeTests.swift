import Testing
@testable import RuntimeViewerCore
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// A navigation stack that shows a tab's history a page per step, as the iOS family's content column
/// does: the steps its pages show (`NavigationStackStep`), how the stack follows the history
/// (`NavigationStackChange`), and the route that brings the history back to a stack the user
/// shortened (`EditorArea.historyRoute(afterStackShrankTo:)`).
@Suite("Navigation stack change")
struct NavigationStackChangeTests {
    private let firstObject = Fixtures.runtimeObject(name: "First")
    private let secondObject = Fixtures.runtimeObject(name: "Second")
    private let thirdObject = Fixtures.runtimeObject(name: "Third")
    private let fourthObject = Fixtures.runtimeObject(name: "Fourth")

    private func tab(showing objects: [RuntimeObject]) -> RuntimeDocumentTab {
        var history = RuntimeNavigationHistory()
        for object in objects {
            history.record(NavigationEntry(object: object))
        }
        return RuntimeDocumentTab(history: history)
    }

    // MARK: - Steps

    @Test("a tab that has shown nothing is one placeholder page")
    func stepsOfEmptyTabAreOnePlaceholder() {
        let emptyTab = RuntimeDocumentTab()

        let steps = RuntimeNavigationStackStep.steps(showing: emptyTab)

        #expect(steps == [RuntimeNavigationStackStep(tabIdentifier: emptyTab.id, index: 0, entry: nil)])
    }

    @Test("a tab's pages run from its first step through the one on screen, not the steps ahead")
    func stepsRunThroughTheCurrentEntry() {
        var shownTab = tab(showing: [firstObject, secondObject, thirdObject])
        shownTab.history.goBackward()

        let steps = RuntimeNavigationStackStep.steps(showing: shownTab)

        #expect(steps == [
            RuntimeNavigationStackStep(tabIdentifier: shownTab.id, index: 0, entry: NavigationEntry(object: firstObject)),
            RuntimeNavigationStackStep(tabIdentifier: shownTab.id, index: 1, entry: NavigationEntry(object: secondObject)),
        ])
    }

    // MARK: - Changes

    @Test("a stack showing the desired steps already changes nothing")
    func sameStepsChangeNothing() {
        let steps = RuntimeNavigationStackStep.steps(showing: tab(showing: [firstObject, secondObject]))

        #expect(RuntimeNavigationStackChange(from: steps, to: steps) == .none)
    }

    @Test("one step more on top of the current ones pushes a page")
    func oneMoreStepPushes() {
        let shownTab = tab(showing: [firstObject, secondObject, thirdObject])
        let desiredSteps = RuntimeNavigationStackStep.steps(showing: shownTab)

        let change = RuntimeNavigationStackChange(from: Array(desiredSteps.prefix(2)), to: desiredSteps)

        #expect(change == .push(desiredSteps[2]))
    }

    @Test("desired steps that are a shorter prefix of the current ones pop back to the last of them")
    func shorterPrefixPops() {
        let currentSteps = RuntimeNavigationStackStep.steps(showing: tab(showing: [firstObject, secondObject, thirdObject]))

        let change = RuntimeNavigationStackChange(from: currentSteps, to: Array(currentSteps.prefix(1)))

        #expect(change == .pop(keepingCount: 1))
    }

    @Test("another tab's steps replace the whole stack without animation")
    func otherTabReplacesWithoutAnimation() {
        let currentSteps = RuntimeNavigationStackStep.steps(showing: tab(showing: [firstObject, secondObject]))
        let desiredSteps = RuntimeNavigationStackStep.steps(showing: tab(showing: [firstObject]))

        let change = RuntimeNavigationStackChange(from: currentSteps, to: desiredSteps)

        #expect(change == .replace(keepingCount: 0, appending: desiredSteps, isAnimated: false))
    }

    @Test("the same tab going another way, or several steps ahead, keeps the common pages and replaces the rest animated")
    func sameTabDivergingReplacesAnimated() {
        var shownTab = tab(showing: [firstObject, secondObject, thirdObject])
        let currentSteps = RuntimeNavigationStackStep.steps(showing: shownTab)
        shownTab.history.goBackward()
        shownTab.history.record(NavigationEntry(object: fourthObject))
        let divergingSteps = RuntimeNavigationStackStep.steps(showing: shownTab)

        #expect(RuntimeNavigationStackChange(from: currentSteps, to: divergingSteps) == .replace(keepingCount: 2, appending: [divergingSteps[2]], isAnimated: true))
        #expect(RuntimeNavigationStackChange(from: Array(currentSteps.prefix(1)), to: currentSteps) == .replace(keepingCount: 1, appending: Array(currentSteps[1...]), isAnimated: true))
    }

    @Test("rebuilding the top page replaces it without animation even when the stack shows the desired steps, and only then")
    func rebuildingTopPageReplacesTheTop() {
        let steps = RuntimeNavigationStackStep.steps(showing: tab(showing: [firstObject, secondObject]))
        let oneStep = Array(steps.prefix(1))

        // The same step gets a new page: no push animation, as nothing was navigated to.
        #expect(RuntimeNavigationStackChange(from: steps, to: steps, rebuildingTopPage: true) == .replace(keepingCount: 1, appending: [steps[1]], isAnimated: false))
        #expect(RuntimeNavigationStackChange(from: oneStep, to: oneStep, rebuildingTopPage: true) == .replace(keepingCount: 0, appending: oneStep, isAnimated: false))
        #expect(RuntimeNavigationStackChange(from: Array(steps.prefix(1)), to: steps, rebuildingTopPage: true) == .push(steps[1]))
        #expect(RuntimeNavigationStackChange(from: [], to: [], rebuildingTopPage: true) == .none)
    }

    @Test("rebuilding the top page builds it anew when the stack goes back to it, too")
    func rebuildingTopPageWhileGoingBackReplacesTheTop() {
        let steps = RuntimeNavigationStackStep.steps(showing: tab(showing: [firstObject, secondObject]))
        let oneStep = Array(steps.prefix(1))

        // Opened explicitly while a later page covered it: popping to the old page would neither retry
        // its interface nor reveal the hit it was opened for.
        #expect(RuntimeNavigationStackChange(from: steps, to: oneStep, rebuildingTopPage: true) == .replace(keepingCount: 0, appending: oneStep, isAnimated: true))
        #expect(RuntimeNavigationStackChange(from: steps, to: oneStep) == .pop(keepingCount: 1))
    }

    @Test("a stack with no page pushes a single first step, as the iPhone's column does after Back to the list")
    func emptyStackPushesTheFirstStep() {
        let steps = RuntimeNavigationStackStep.steps(showing: tab(showing: [firstObject]))

        #expect(RuntimeNavigationStackChange(from: [], to: steps) == .push(steps[0]))
    }

    // MARK: - Reporting a shortened stack

    /// A document whose focused tab has shown the first to the fourth object, the fourth on screen.
    @MainActor
    private func documentShowingFourObjects() -> DocumentState {
        let documentState = DocumentState()
        for object in [firstObject, secondObject, thirdObject, fourthObject] {
            documentState.selectionRouter.trigger(.open(object, in: .focusedTab))
        }
        return documentState
    }

    @MainActor
    private func currentSteps(of documentState: DocumentState) -> [RuntimeNavigationStackStep] {
        RuntimeNavigationStackStep.steps(showing: documentState.editorArea.focusedPane.activeTab)
    }

    @Test("a stack the user shortened jumps the active tab's history back to the page left on top")
    @MainActor
    func shrunkStackJumpsBackToTheTopPage() {
        let documentState = documentShowingFourObjects()
        let steps = currentSteps(of: documentState)

        let route = documentState.editorArea.historyRoute(afterStackShrankTo: steps[1])

        guard case .jump(let index) = route else {
            Issue.record("expected a jump, got \(String(describing: route))")
            return
        }
        #expect(index == 1)
    }

    @Test("several pages leaving at once jump once, whatever order their reports come in", arguments: [[2, 3], [3, 2], [1, 2, 3]])
    @MainActor
    func secondReportAfterAPopIsNil(leavingPageIndexes: [Int]) throws {
        let documentState = documentShowingFourObjects()
        let steps = currentSteps(of: documentState)
        // Back from the fourth page to the page below the first one leaving. Each leaving page
        // reports the page left on top of the stack — the same one whichever reports first.
        let topStep = steps[try #require(leavingPageIndexes.min()) - 1]

        var jumpIndexes: [Int] = []
        for _ in leavingPageIndexes {
            guard let route = documentState.editorArea.historyRoute(afterStackShrankTo: topStep) else { continue }
            guard case .jump(let index) = route else {
                Issue.record("expected a jump, got \(route)")
                continue
            }
            jumpIndexes.append(index)
            documentState.selectionRouter.trigger(route)
        }

        #expect(jumpIndexes == [topStep.index], "the first report jumps there, the others find the history there already")
        #expect(documentState.editorArea.focusedPane.activeTab.history.currentIndex == topStep.index)
        for leavingPageIndex in leavingPageIndexes {
            #expect(documentState.editorArea.historyRoute(afterStackShrankTo: steps[leavingPageIndex]) == nil, "a page that has left jumps nothing either")
        }
    }

    @Test("pages the coordinator replaced report nothing: the page left on top is the new history's step")
    @MainActor
    func replacedStackReportsNothing() {
        let documentState = documentShowingFourObjects()
        let replacedSteps = currentSteps(of: documentState)

        documentState.selectionRouter.trigger(.selectAtRoot(secondObject))
        let resetTopStep = currentSteps(of: documentState).last
        #expect(documentState.editorArea.historyRoute(afterStackShrankTo: resetTopStep) == nil)

        documentState.selectionRouter.trigger(.open(thirdObject, in: .focusedTab))
        #expect(documentState.editorArea.historyRoute(afterStackShrankTo: replacedSteps[0]) == nil, "a page of the replaced history stands for no step of the new one")

        documentState.selectionRouter.trigger(.open(firstObject, in: .newTab))
        let newTabTopStep = currentSteps(of: documentState).last
        #expect(documentState.editorArea.historyRoute(afterStackShrankTo: newTabTopStep) == nil)
    }

    @Test("a page of another tab than the active one, or no page at all, reports nothing")
    @MainActor
    func otherTabsPageReportsNothing() {
        let documentState = documentShowingFourObjects()
        let firstTabSteps = currentSteps(of: documentState)
        documentState.selectionRouter.trigger(.newTab)
        documentState.selectionRouter.trigger(.open(firstObject, in: .focusedTab))
        documentState.selectionRouter.trigger(.open(secondObject, in: .focusedTab))
        documentState.selectionRouter.trigger(.open(thirdObject, in: .focusedTab))

        #expect(documentState.editorArea.historyRoute(afterStackShrankTo: firstTabSteps[0]) == nil)
        #expect(documentState.editorArea.historyRoute(afterStackShrankTo: nil) == nil)
    }
}
