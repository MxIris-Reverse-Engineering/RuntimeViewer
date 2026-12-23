import Testing
@testable import RuntimeViewerCore
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// What lining the iOS family's content column up with the history asks of its top page, for one
/// route and for the routes that waited together for a transition to end
/// (`NavigationStackSynchronizationRequest`).
@Suite("Navigation stack synchronization request")
@MainActor
struct NavigationStackSynchronizationRequestTests {
    private let firstObject = Fixtures.runtimeObject(name: "First")
    private let secondObject = Fixtures.runtimeObject(name: "Second")

    private let firstHighlightRequest = ContentHighlightRequest(lineNumber: 3, lineText: "func first()", matchRangeInLine: nil, query: "first", isCaseSensitive: false)
    private let secondHighlightRequest = ContentHighlightRequest(lineNumber: 7, lineText: "func second()", matchRangeInLine: nil, query: "second", isCaseSensitive: false)

    /// The steps of a tab that has shown `objects`, the last on screen.
    private func steps(showing objects: [RuntimeObject]) -> [RuntimeNavigationStackStep] {
        var history = RuntimeNavigationHistory()
        for object in objects {
            history.record(NavigationEntry(object: object))
        }
        return RuntimeNavigationStackStep.steps(showing: RuntimeDocumentTab(history: history))
    }

    @Test("an explicit opening rebuilds the page of the step it opened and reveals its highlight there")
    func openingRebuildsItsStep() {
        let topStep = steps(showing: [firstObject]).last

        let request = NavigationStackSynchronizationRequest(after: .open(firstObject, in: .focusedTab, highlighting: firstHighlightRequest), showing: topStep)

        #expect(request.rebuildsTopPage(showing: topStep))
        #expect(request.highlightRequest(forTopPageShowing: topStep) == firstHighlightRequest)
        #expect(NavigationStackSynchronizationRequest(after: .selectAtRoot(firstObject), showing: topStep).rebuildsTopPage(showing: topStep))
    }

    @Test("a history started over with a highlight reveals the highlight on its one page")
    func selectAtRootCarriesItsHighlight() {
        let topStep = steps(showing: [firstObject]).last

        let request = NavigationStackSynchronizationRequest(after: .selectAtRoot(firstObject, highlighting: firstHighlightRequest), showing: topStep)

        #expect(request.rebuildsTopPage(showing: topStep))
        #expect(request.highlightRequest(forTopPageShowing: topStep) == firstHighlightRequest)
        #expect(NavigationStackSynchronizationRequest(after: .selectAtRoot(firstObject), showing: topStep).highlightRequest(forTopPageShowing: topStep) == nil)
    }

    @Test("a route that opens nothing, or the first lining up, asks nothing of the top page")
    func otherRoutesAskNothing() {
        let topStep = steps(showing: [firstObject]).last

        for selectionRoute in [nil, SelectionRoute.backward, .jump(toIndex: 0), .newTab] {
            let request = NavigationStackSynchronizationRequest(after: selectionRoute, showing: topStep)
            #expect(!request.rebuildsTopPage(showing: topStep))
            #expect(request.highlightRequest(forTopPageShowing: topStep) == nil)
        }
    }

    @Test("an opening whose step is no longer on top rebuilds nothing and reveals nothing")
    func openingOfAStepNoLongerOnTop() {
        let shownSteps = steps(showing: [firstObject, secondObject])

        let request = NavigationStackSynchronizationRequest(after: .open(secondObject, in: .focusedTab, highlighting: secondHighlightRequest), showing: shownSteps[1])

        #expect(!request.rebuildsTopPage(showing: shownSteps[0]))
        #expect(request.highlightRequest(forTopPageShowing: shownSteps[0]) == nil)
    }

    @Test("a later route that opens nothing keeps the earlier opening")
    func laterRouteOpeningNothingKeepsTheOpening() {
        let topStep = steps(showing: [firstObject]).last
        let openingRequest = NavigationStackSynchronizationRequest(after: .open(firstObject, in: .focusedTab, highlighting: firstHighlightRequest), showing: topStep)

        let mergedRequest = openingRequest.merging(NavigationStackSynchronizationRequest(after: .jump(toIndex: 0), showing: topStep))

        #expect(mergedRequest.rebuildsTopPage(showing: topStep))
        #expect(mergedRequest.highlightRequest(forTopPageShowing: topStep) == firstHighlightRequest)
    }

    @Test("a later opening replaces the earlier one, highlight and all, as a long press's Open Generated Interface follows its reset in one column")
    func laterOpeningReplacesTheEarlierOne() {
        let shownSteps = steps(showing: [firstObject, secondObject])
        let firstOpeningRequest = NavigationStackSynchronizationRequest(after: .open(firstObject, in: .focusedTab, highlighting: firstHighlightRequest), showing: shownSteps[0])

        let mergedRequest = firstOpeningRequest.merging(NavigationStackSynchronizationRequest(after: .open(secondObject, in: .focusedTab), showing: shownSteps[1]))

        #expect(mergedRequest.rebuildsTopPage(showing: shownSteps[1]))
        #expect(mergedRequest.highlightRequest(forTopPageShowing: shownSteps[1]) == nil, "the first object's highlight is not the second's")
        #expect(!mergedRequest.rebuildsTopPage(showing: shownSteps[0]))

        let sameStepRequest = firstOpeningRequest.merging(NavigationStackSynchronizationRequest(after: .open(firstObject, in: .focusedTab), showing: shownSteps[0]))
        #expect(sameStepRequest.rebuildsTopPage(showing: shownSteps[0]))
        #expect(sameStepRequest.highlightRequest(forTopPageShowing: shownSteps[0]) == nil, "opening it again without a place to reveal reveals none, as on the Mac")
    }
}
