import AppKit
import Foundation
import RuntimeViewerCrossReferences
import RuntimeViewerArchitectures
import RuntimeViewerCore
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// The Find navigator page's contract: the mode path and the toggles edit the
/// query without searching, Return searches, results group hits by type,
/// clicks navigate and leave the content pane its highlight, and the bottom
/// filter narrows what is shown.
///
/// Engine-backed cases run on the shared test engine (libobjc + Foundation);
/// the Foundation corpus is built once per process by whichever case gets
/// there first, and the store hands every later request the same corpus.
@Suite("FindViewModel", .serialized)
@MainActor
struct FindViewModelTests {
    private let router = MockRouter<SidebarRootRoute>()
    private let modePathChoiceSelectedRelay = PublishRelay<FindModePathChoice>()
    private let memberKindFilterSelectedRelay = PublishRelay<FindMemberKindFilter>()
    private let caseSensitiveToggledRelay = PublishRelay<Bool>()
    private let scopeMenuChoiceSelectedRelay = PublishRelay<FindScopeMenuChoice>()
    private let searchCommittedRelay = PublishRelay<FindQueryTerm>()
    private let recentQuerySelectedRelay = PublishRelay<FindQuery>()
    private let clearRecentQueriesSelectedRelay = PublishRelay<Void>()
    private let filterStringRelay = BehaviorRelay<String>(value: "")
    private let resultClickedRelay = PublishRelay<FindResultNode>()
    private let resultClickedInCollapsedColumnRelay = PublishRelay<FindResultNode>()
    private let resultOpenedInNewTabRelay = PublishRelay<FindResultNode>()
    private let resultCollapsedRelay = PublishRelay<FindResultNode>()
    private let resultExpandedRelay = PublishRelay<FindResultNode>()
    private let resultsSelectedRelay = PublishRelay<[FindResultNode]>()
    private let crossReferenceCommandSelectedRelay = PublishRelay<FindCrossReferenceCommand>()
    private let runtimeHelperCallsToggledRelay = PublishRelay<Bool>()

    private static func makeEnvironmentWithCorpus() async throws -> ViewModelTestEnvironment {
        let engine = try await TestRuntimeEngine.shared()
        _ = try await engine.buildInterfaceCorpus(for: TestImages.foundation, transformer: .default)
        return ViewModelTestEnvironment(runtimeEngine: engine)
    }

    // MARK: - Query editing

    @Test("mode, match style, member kind and case edits change the query without searching")
    func editsChangeQueryWithoutSearching() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        modePathChoiceSelectedRelay.accept(.mode(.members))
        #expect(try await nextValue(from: output.query) { $0.mode == .members }.mode == .members)
        #expect(try await nextValue(from: output.searchFieldPlaceholder) { $0 == "Member Name" } == "Member Name")

        memberKindFilterSelectedRelay.accept(.kind(.swiftFunction))
        #expect(try await nextValue(from: output.query) { $0.memberKindFilter == .kind(.swiftFunction) }.memberKindFilter == .kind(.swiftFunction))

        modePathChoiceSelectedRelay.accept(.mode(.text))
        modePathChoiceSelectedRelay.accept(.textMatchStyle(.matchingWord))
        caseSensitiveToggledRelay.accept(true)
        let query = try await nextValue(from: output.query) { $0.textMatchStyle == .matchingWord && $0.isCaseSensitive }
        #expect(query.mode == .text)

        #expect(try await nextValue(from: output.nodes).isEmpty)
        #expect(try await nextValue(from: output.summary) == nil)
        #expect(environment.documentState.findSession.isSearching == false)
    }

    @Test("committing an empty query clears the results")
    func emptyQueryClears() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        searchCommittedRelay.accept("   ")
        try await settleMainQueue()

        #expect(try await nextValue(from: output.nodes).isEmpty)
        #expect(try await nextValue(from: output.summary) == nil)
        #expect(try await nextValue(from: output.isSearching) == false)
    }

    // MARK: - Mode path

    @Test("the mode path is Find, the mode and its match style, the defaults unaccented")
    func modePathForDefaultQuery() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        let path = try await nextValue(from: output.modePath)

        #expect(path.map(\.title) == ["Find", "Text", "Containing"])
        #expect(path.map(\.isAccented) == [false, false, false])
        #expect(path[0].menuChoices.isEmpty)
        #expect(path[1].choice == .mode(.text))
        // A build without cross references leaves their three modes out (`CrossReferenceAvailabilityTests`).
        let crossReferenceModeTitles: [String] = RuntimeCrossReferences.isAvailable ? ["Call Hierarchy", "Callees", "Type References"] : []
        let expectedModeTitles: [String] = ["Text", "Regular Expression", "Ancestor Types", "Descendent Types", "Conforming Types", "Members"] + crossReferenceModeTitles
        #expect(path[1].menuChoices.map(\.title) == expectedModeTitles)
        #expect(path[2].choice == .textMatchStyle(.containing))
        #expect(path[2].menuChoices.map(\.title) == ["Containing", "Matching Word", "Starting With", "Ending With"])
    }

    @Test("a mode without match styles ends the path, and a choice other than the default is accented")
    func modePathAccentsChoicesOtherThanTheDefault() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        modePathChoiceSelectedRelay.accept(.mode(.regularExpression))
        let regularExpressionPath = try await nextValue(from: output.modePath) { $0.count == 2 }
        #expect(regularExpressionPath.map(\.title) == ["Find", "Regular Expression"])
        #expect(regularExpressionPath.map(\.isAccented) == [false, true])

        modePathChoiceSelectedRelay.accept(.mode(.text))
        modePathChoiceSelectedRelay.accept(.textMatchStyle(.startingWith))
        let textPath = try await nextValue(from: output.modePath) { $0.last?.choice == .textMatchStyle(.startingWith) }
        #expect(textPath.map(\.title) == ["Find", "Text", "Starting With"])
        #expect(textPath.map(\.isAccented) == [false, false, true])
    }

    @Test("Members mode offers the member match styles, the regular expression set apart")
    func modePathForMembers() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        modePathChoiceSelectedRelay.accept(.mode(.members))
        let path = try await nextValue(from: output.modePath) { $0.count == 3 && $0[1].choice == .mode(.members) }

        #expect(path.map(\.title) == ["Find", "Members", "Containing"])
        #expect(path.map(\.isAccented) == [false, true, false])
        #expect(path[2].menuChoices.map(\.title) == ["Containing", "Matching Word", "Starting With", "Ending With", "Regular Expression"])
        #expect(path[2].menuChoices.map(\.isPrecededBySeparator) == [false, false, false, false, true])
    }

    @Test("the relationship modes offer Text's match styles and keep the one chosen there")
    func modePathForRelationshipModes() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        modePathChoiceSelectedRelay.accept(.textMatchStyle(.matchingWord))
        modePathChoiceSelectedRelay.accept(.mode(.ancestorTypes))
        let path = try await nextValue(from: output.modePath) { $0.count == 3 && $0[1].choice == .mode(.ancestorTypes) }

        #expect(path.map(\.title) == ["Find", "Ancestor Types", "Matching Word"])
        #expect(path.map(\.isAccented) == [false, true, true])
        #expect(path[2].menuChoices.map(\.title) == ["Containing", "Matching Word", "Starting With", "Ending With"])

        for mode in [FindMode.descendantTypes, .conformingTypes] {
            modePathChoiceSelectedRelay.accept(.mode(mode))
            let modePath = try await nextValue(from: output.modePath) { $0.count == 3 && $0[1].choice == .mode(mode) }
            #expect(modePath[2].choice == .textMatchStyle(.matchingWord))
        }
    }

    // MARK: - Text search

    @Test("a text search groups hits by type and reports a summary")
    func textSearchGroupsHits() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        caseSensitiveToggledRelay.accept(true)
        searchCommittedRelay.accept("NSMutableString")
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { nodes in
            nodes.contains { node in
                if case .object(let object) = node.content { return object.name == "NSMutableString" && object.kind == .objc(.type(.class)) }
                return false
            }
        }
        let typeNode = try #require(nodes.first { node in
            if case .object(let object) = node.content { return object.name == "NSMutableString" && object.kind == .objc(.type(.class)) }
            return false
        })
        #expect(!typeNode.children.isEmpty)
        for child in typeNode.children {
            guard case .textMatch(let match) = child.content else {
                Issue.record("a type's children are its hits")
                continue
            }
            #expect(match.lineNumber >= 1)
        }

        let summary = try await nextValue(from: output.summary, timeout: 60) { $0?.contains("results in") == true }
        #expect(summary?.contains("types") == true)
        #expect(try await nextValue(from: output.isSearching) { !$0 } == false)
    }

    @Test("clicking a hit pushes its type and leaves the content pane its highlight")
    func clickingHitPushesAndHighlights() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        searchCommittedRelay.accept("initWithFormat:")
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty }
        let hit = try #require(nodes.first?.children.first)
        guard case .textMatch(let match) = hit.content else {
            Issue.record("expected a text hit")
            return
        }

        let routes = try await selectionRoutes(of: environment) {
            resultClickedRelay.accept(hit)
        }

        #expect(environment.documentState.selectedRuntimeObject == match.object)
        let (object, highlight) = try #require(Self.highlightingPush(in: routes))
        #expect(object == match.object)
        #expect(highlight.lineNumber == match.lineNumber)
        #expect(highlight.lineText == match.lineText)
        #expect(highlight.matchRangeInLine == match.matchRangeInLine)
        #expect(highlight.query == "initWithFormat:")
        #expect(highlight.showsQueryInFindBar, "a text hit's other matches belong in the content pane's find bar")
        #expect(router.triggeredRoutes.isEmpty)
    }

    @Test("in one column, clicking a hit makes its type the tab's only step and leaves the content pane its highlight")
    func clickingHitInCollapsedColumnStartsTheHistoryOver() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        environment.documentState.selectionRouter.trigger(.open(Fixtures.runtimeObject(name: "Earlier"), in: .focusedTab))

        searchCommittedRelay.accept("initWithFormat:")
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty }
        let hit = try #require(nodes.first?.children.first)
        guard case .textMatch(let match) = hit.content else {
            Issue.record("expected a text hit")
            return
        }

        let routes = try await selectionRoutes(of: environment) {
            resultClickedInCollapsedColumnRelay.accept(hit)
        }

        guard case .selectAtRoot(let object, let highlight?)? = routes.last else {
            Issue.record("expected a highlighting selectAtRoot, got \(routes)")
            return
        }
        #expect(object == match.object)
        #expect(highlight.lineNumber == match.lineNumber)
        #expect(environment.documentState.selectedRuntimeObject == match.object)
        #expect(environment.documentState.editorArea.focusedPane.activeTab.history.entries.count == 1, "Back leads to the results, not to the object before")
    }

    /// In one column the results cover the content, so the hit clicked before is not on screen
    /// when the user comes Back to the results: clicking it again has to bring it forward again,
    /// as a sidebar row does.
    @Test("in one column, clicking the hit shown before brings it forward again")
    func clickingSameHitAgainInCollapsedColumnShowsItAgain() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        searchCommittedRelay.accept("initWithFormat:")
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty }
        let hit = try #require(nodes.first?.children.first)
        _ = try await selectionRoutes(of: environment) {
            resultClickedInCollapsedColumnRelay.accept(hit)
        }

        let routes = try await selectionRoutes(of: environment) {
            resultClickedInCollapsedColumnRelay.accept(hit)
        }

        #expect(routes.contains { route in
            if case .selectAtRoot = route { return true }
            return false
        }, "got \(routes)")
    }

    /// The highlight a click hands the content pane used to take its case
    /// sensitivity and its mode from the query being edited, not from the
    /// search whose rows are on screen (PR121.39).
    @Test("a click highlights with the case sensitivity of the search on screen, not the toggle being edited")
    func clickHighlightsWithTheShownSearchesQuery() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        searchCommittedRelay.accept("initwithformat:")
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty }
        let hit = try #require(nodes.first?.children.first)
        guard case .textMatch(let match) = hit.content else {
            Issue.record("expected a text hit")
            return
        }

        // Toggled, not run.
        caseSensitiveToggledRelay.accept(true)
        let routes = try await selectionRoutes(of: environment) {
            resultClickedRelay.accept(hit)
        }

        let (object, highlight) = try #require(Self.highlightingPush(in: routes))
        #expect(object == match.object)
        #expect(highlight.isCaseSensitive == false, "the highlight took the case sensitivity being edited")
        #expect(highlight.query == "initwithformat:")
    }

    @Test("clicking a type row pushes it with no highlight; opening in a new tab adds a tab")
    func clickingTypeRow() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        searchCommittedRelay.accept("NSMutableString")
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty }
        let typeNode = try #require(nodes.first)
        guard case .object(let object) = typeNode.content else {
            Issue.record("expected a type row")
            return
        }

        let routes = try await selectionRoutes(of: environment) {
            resultClickedRelay.accept(typeNode)
        }
        #expect(environment.documentState.selectedRuntimeObject == object)
        // A plain push: nothing for the content pane to highlight.
        guard routes.count == 1, case .open(let pushedObject, .focusedTab, .none, .none) = routes[0] else {
            Issue.record("expected one plain push, got \(routes)")
            return
        }
        #expect(pushedObject == object)

        // Put another object on screen, so the object is not open already and does get a tab of its own (an open one is brought forward instead).
        environment.documentState.selectionRouter.trigger(.open(Fixtures.runtimeObject(name: "Elsewhere", kind: .objc(.type(.class))), in: .focusedTab))
        let tabCount = environment.documentState.editorArea.focusedPane.tabs.count
        resultOpenedInNewTabRelay.accept(typeNode)
        try await settleMainQueue()
        #expect(environment.documentState.editorArea.focusedPane.tabs.count == tabCount + 1)
    }

    @Test("the filter bar narrows the results to the rows that match it")
    func filterNarrowsResults() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        searchCommittedRelay.accept("NSString")
        let unfiltered = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty && $0.count > 1 }

        filterStringRelay.accept("NSMutableString")
        let filtered = try await nextValue(from: output.nodes) { $0.count < unfiltered.count }
        #expect(filtered.allSatisfy { $0.filterableText.localizedCaseInsensitiveContains("NSMutableString") || $0.children.contains { $0.filterableText.localizedCaseInsensitiveContains("NSMutableString") } })

        filterStringRelay.accept("")
        #expect(try await nextValue(from: output.nodes) { $0.count == unfiltered.count }.count == unfiltered.count)
    }

    // MARK: - Expansion and selection

    /// The page used to expand every row after every update, so a type the user collapsed opened
    /// again with the next batch (PR121.07); the outline is now told what to expand.
    @Test("rows stay expanded except the ones the user collapsed, until a new search")
    func expansionFollowsTheUsersCollapse() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        searchCommittedRelay.accept("initWithFormat:")
        let first = try await nextValue(from: output.presentation, timeout: 60) { !$0.nodes.isEmpty }
        let collapsedType = try #require(first.nodes.first)
        #expect(first.nodesToExpand.contains(collapsedType))

        resultCollapsedRelay.accept(collapsedType)
        // Any update publishes the tree again; the filter bar is the simplest one to make.
        filterStringRelay.accept("init")
        let afterCollapse = try await nextValue(from: output.presentation) { $0.nodes.contains(collapsedType) }
        #expect(!afterCollapse.nodesToExpand.contains(collapsedType))

        resultExpandedRelay.accept(collapsedType)
        filterStringRelay.accept("initWith")
        let afterExpand = try await nextValue(from: output.presentation) { $0.nodes.contains(collapsedType) }
        #expect(afterExpand.nodesToExpand.contains(collapsedType))

        resultCollapsedRelay.accept(collapsedType)
        filterStringRelay.accept("")
        searchCommittedRelay.accept("initWithFormat:")
        _ = try await nextValue(from: output.presentation, timeout: 60) { $0.nodes.isEmpty }
        let afterNewSearch = try await nextValue(from: output.presentation, timeout: 60) { !$0.nodes.isEmpty }
        #expect(afterNewSearch.nodesToExpand.contains(collapsedType))
    }

    @Test("the hit the user selected is selected again after an update, and forgotten by a new search")
    func selectionFollowsTheUsersChoice() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        searchCommittedRelay.accept("initWithFormat:")
        let first = try await nextValue(from: output.presentation, timeout: 60) { !$0.nodes.isEmpty }
        let selectedHit = try #require(first.nodes.last?.children.first)
        resultsSelectedRelay.accept([selectedHit])

        filterStringRelay.accept("initWithFormat")
        let filtered = try await nextValue(from: output.presentation) { !$0.nodesToSelect.isEmpty }
        #expect(filtered.nodesToSelect.map(\.identifier) == [selectedHit.identifier])

        filterStringRelay.accept("")
        searchCommittedRelay.accept("NSMutableString")
        let afterNewSearch = try await nextValue(from: output.presentation, timeout: 60) { !$0.nodes.isEmpty }
        #expect(afterNewSearch.nodesToSelect.isEmpty)
    }

    /// Decided with the review (PR121.07): a click on the hit whose type is already on screen
    /// because of it — the second click of a double-click, or the row clicked again — does not
    /// navigate again. Once the document has moved on, the same row navigates back to it.
    @Test("clicking the hit on screen again goes nowhere; after the document moved on it navigates back")
    func clickingTheShownHitAgainGoesNowhere() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        searchCommittedRelay.accept("initWithFormat:")
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty }
        let hit = try #require(nodes.first?.children.first)
        var routes: [SelectionRoute] = []
        let routeSubscription = environment.documentState.routeSignal.emitOnNext { routes.append($0) }
        defer { routeSubscription.dispose() }

        resultClickedRelay.accept(hit)
        try await settleMainQueue()
        #expect(routes.count == 1)

        resultClickedRelay.accept(hit)
        try await settleMainQueue()
        #expect(routes.count == 1, "the second click navigated again: \(routes)")

        environment.documentState.selectionRouter.trigger(.open(Fixtures.runtimeObject(name: "Elsewhere", kind: .objc(.type(.class))), in: .focusedTab))
        resultClickedRelay.accept(hit)
        try await settleMainQueue()
        #expect(routes.count == 3)
        #expect(environment.documentState.selectedRuntimeObject == hit.navigationTarget)
    }

    // MARK: - Members

    @Test("a member search lists members of the chosen kind and highlights their declaration line")
    func memberSearch() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        modePathChoiceSelectedRelay.accept(.mode(.members))
        memberKindFilterSelectedRelay.accept(.kind(.objcMethod))
        caseSensitiveToggledRelay.accept(true)
        searchCommittedRelay.accept("initWithFormat:")
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty }
        let member = try #require(nodes.flatMap(\.children).first { node in
            if case .member(let match) = node.content { return match.member.lineNumber != nil }
            return false
        })
        guard case .member(let match) = member.content else { return }
        #expect(match.member.kind == .objcMethod)
        #expect(match.member.name.contains("initWithFormat:"))

        let routes = try await selectionRoutes(of: environment) {
            resultClickedRelay.accept(member)
        }
        let (_, highlight) = try #require(Self.highlightingPush(in: routes))
        #expect(highlight.lineNumber == match.member.lineNumber)
        #expect(highlight.query == match.member.name)
        #expect(!highlight.showsQueryInFindBar, "a member hit names one declaration and opens no find bar")
    }

    @Test("a member hit's highlight lands on the member's name, not inside a type name before it")
    func memberHighlightLandsOnTheName() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        modePathChoiceSelectedRelay.accept(.mode(.members))
        memberKindFilterSelectedRelay.accept(.kind(.objcProperty))
        caseSensitiveToggledRelay.accept(true)
        searchCommittedRelay.accept("URL")
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty }
        let member = try #require(nodes.flatMap(\.children).first { node in
            guard case .member(let match) = node.content else { return false }
            return match.member.name == "URL" && match.member.lineNumber != nil && match.member.declarationText.contains("NSURL *URL")
        })
        guard case .member(let match) = member.content else { return }

        let routes = try await selectionRoutes(of: environment) {
            resultClickedRelay.accept(member)
        }
        let (_, highlight) = try #require(Self.highlightingPush(in: routes))
        let declarationText = match.member.declarationText as NSString
        #expect(highlight.locate(in: match.member.declarationText) == NSRange(location: declarationText.range(of: "*URL").location + 1, length: 3))
    }

    // MARK: - Relationships

    @Test("a relationship search builds one tree per matching type")
    func relationshipSearch() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        modePathChoiceSelectedRelay.accept(.mode(.ancestorTypes))
        caseSensitiveToggledRelay.accept(true)
        searchCommittedRelay.accept("NSMutableString")
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty }
        let tree = try #require(nodes.first { node in
            if case .object(let object) = node.content { return object.name == "NSMutableString" }
            return false
        })
        let superclass = try #require(tree.children.first { node in
            if case .relationship(let name, let object) = node.content { return name == "NSString" && object != nil }
            return false
        })
        #expect(!superclass.children.isEmpty)
        let summary = try await nextValue(from: output.summary, timeout: 60) { $0 != nil }
        #expect(summary?.contains("types for") == true)
    }

    @Test("a relationship search starts from the types its match style finds")
    func relationshipSearchMatchStyle() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, _) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let session = environment.documentState.findSession

        modePathChoiceSelectedRelay.accept(.mode(.descendantTypes))
        modePathChoiceSelectedRelay.accept(.textMatchStyle(.matchingWord))
        searchCommittedRelay.accept("NSString")
        _ = try await nextValue(from: session.$isSearching.asDriver(), timeout: 60) { !$0 }

        // The whole name only: NSString's tree, and not NSMutableString's.
        let rootNames = session.results.nodes.compactMap { node -> String? in
            if case .object(let object) = node.content { return object.displayName }
            return nil
        }
        #expect(rootNames.contains("NSString"))
        #expect(rootNames.allSatisfy { $0 == "NSString" }, "\(rootNames)")
    }

    @Test("an unresolved relationship node goes nowhere when clicked")
    func unresolvedNodeGoesNowhere() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, _) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        let node = FindResultNode(content: .relationship(name: "Swift.Error", object: nil), identifier: "unresolved")
        resultClickedRelay.accept(node)
        try await settleMainQueue()

        #expect(environment.documentState.selectedRuntimeObject == nil)
    }

    // MARK: - Failure and focus

    @Test("a search the engine cannot serve reports the failure in the summary")
    func unreachableEngineReportsFailure() async throws {
        let environment = ViewModelTestEnvironment(runtimeEngine: TestRuntimeEngine.makeUnreachable())
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        searchCommittedRelay.accept("anything")
        let summary = try await nextValue(from: output.summary, timeout: 30) { $0?.hasPrefix("Search failed") == true }
        #expect(summary != nil)
        #expect(try await nextValue(from: output.isSearching) { !$0 } == false)
    }

    @Test("the session's focus request reaches the page")
    func focusRequestReachesPage() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        async let focused: Void = nextValue(from: output.focusSearchField)
        try await settleMainQueue()
        environment.documentState.findSession.focusSearchFieldRelay.accept(())
        try await focused
    }

    // MARK: - Member match styles

    @Test("the member match style is an edit of its own, kept apart from the text match style")
    func memberMatchStyleEdit() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        modePathChoiceSelectedRelay.accept(.mode(.members))
        modePathChoiceSelectedRelay.accept(.memberMatchStyle(.regularExpression))
        let query = try await nextValue(from: output.query) { $0.memberMatchStyle == .regularExpression }

        #expect(query.textMatchStyle == .containing)
        #expect(environment.documentState.findSession.isSearching == false)
    }

    @Test("a member search matches names with the chosen match style")
    func memberSearchMatchStyle() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, _) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let session = environment.documentState.findSession

        modePathChoiceSelectedRelay.accept(.mode(.members))
        memberKindFilterSelectedRelay.accept(.kind(.objcProperty))
        modePathChoiceSelectedRelay.accept(.memberMatchStyle(.matchingWord))
        searchCommittedRelay.accept("length")
        _ = try await nextValue(from: session.$isSearching.asDriver(), timeout: 60) { !$0 }

        // Whole words only: `length`, never `expectedContentLength`.
        let names = Self.memberNames(in: session.results.nodes)
        #expect(names.contains("length"))
        #expect(names.allSatisfy { $0.caseInsensitiveCompare("length") == .orderedSame }, "\(Set(names).sorted())")
    }

    // MARK: - Scope

    @Test("the scope menu lists the scopes, Current Find Results and Custom Scopes…, the scope in use checked")
    func scopeMenuForDefaultScope() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        let menu = try await nextValue(from: output.scopeMenuItems) { !$0.isEmpty }
        #expect(menu.map(\.choice) == [.allSearchableImages, .allIndexedImages, .currentImage, .currentFindResults, .customScopes])
        #expect(menu.map(\.title) == ["Searchable Images", "Indexed Images", "Current Image", "Current Find Results", "Custom Scopes…"])
        #expect(menu.map(\.isChecked) == [true, false, false, false, false])
        // No image in the sidebar and no results: neither can make a scope.
        #expect(menu.map(\.isEnabled) == [true, true, false, false, true])
        #expect(menu.map(\.isPrecededBySeparator) == [false, false, false, true, true])
    }

    @Test("choosing the current image makes it the scope once the sidebar lists one, and the menu checks it")
    func scopeMenuChoosesCurrentImage() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let documentState = environment.documentState
        let session = documentState.findSession

        scopeMenuChoiceSelectedRelay.accept(.currentImage)
        try await settleMainQueue()
        #expect(session.query.scope == .allSearchableImages)

        // The tree has to outlive the assertions: a node reaches its path
        // through its parent, which it holds weakly.
        let imageTree = Fixtures.imageTree(rootName: "Images", imagePaths: [TestImages.libobjc])
        documentState.selectionRouter.trigger(.switchImage(try #require(imageTree.leaf(forImagePath: TestImages.libobjc))))
        let menu = try await nextValue(from: output.scopeMenuItems) { $0.first { $0.choice == .currentImage }?.isEnabled == true }
        #expect(menu.first { $0.choice == .currentImage }?.title == "Current Image (libobjc.A.dylib)")

        scopeMenuChoiceSelectedRelay.accept(.currentImage)
        #expect(session.query.scope == .currentImage)
        let checkedMenu = try await nextValue(from: output.scopeMenuItems) { $0.first { $0.choice == .currentImage }?.isChecked == true }
        #expect(checkedMenu.filter(\.isChecked).map(\.choice) == [.currentImage])
        // Choosing a scope is an edit of the query, not a search.
        #expect(session.isSearching == false)

        scopeMenuChoiceSelectedRelay.accept(.allIndexedImages)
        #expect(session.query.scope == .allIndexedImages)
        let indexedImagesMenu = try await nextValue(from: output.scopeMenuItems) { $0.first { $0.choice == .allIndexedImages }?.isChecked == true }
        #expect(indexedImagesMenu.filter(\.isChecked).map(\.choice) == [.allIndexedImages])

        scopeMenuChoiceSelectedRelay.accept(.allSearchableImages)
        #expect(session.query.scope == .allSearchableImages)
        withExtendedLifetime(imageTree) {}
    }

    @Test("a scope picked in the chooser has no item, so the menu checks none")
    func scopeMenuForPickedImages() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        environment.documentState.findSession.update { $0.scope = .images([TestImages.foundation]) }
        let menu = try await nextValue(from: output.scopeMenuItems) { !$0.isEmpty && !$0.contains(where: \.isChecked) }
        #expect(menu.map(\.choice) == [.allSearchableImages, .allIndexedImages, .currentImage, .currentFindResults, .customScopes])
    }

    @Test("Current Find Results takes the images of the rows on screen, after the filter bar")
    func scopeMenuCurrentFindResults() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        _ = try await environment.documentState.runtimeEngine.buildInterfaceCorpus(for: TestImages.libobjc, transformer: .default)
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let session = environment.documentState.findSession

        caseSensitiveToggledRelay.accept(true)
        searchCommittedRelay.accept("NSObject")
        _ = try await nextValue(from: session.$isSearching.asDriver(), timeout: 60) { !$0 }
        let nodes = try await nextValue(from: output.nodes)
        let resultImagePaths = Set(nodes.compactMap(Self.imagePath(of:)))
        try #require(resultImagePaths == [TestImages.libobjc, TestImages.foundation])
        let menu = try await nextValue(from: output.scopeMenuItems) { $0.first { $0.choice == .currentFindResults }?.isEnabled == true }
        #expect(menu.first { $0.choice == .currentFindResults }?.isChecked == false)

        scopeMenuChoiceSelectedRelay.accept(.currentFindResults)
        #expect(session.query.scope == .images(resultImagePaths))

        // What the filter bar hides is not on screen, so it is not taken.
        filterStringRelay.accept("NSString")
        let filteredNodes = try await nextValue(from: output.nodes) { $0.count < nodes.count }
        try #require(Set(filteredNodes.compactMap(Self.imagePath(of:))) == [TestImages.foundation])
        scopeMenuChoiceSelectedRelay.accept(.currentFindResults)
        #expect(session.query.scope == .images([TestImages.foundation]))
        // Taking a scope from the results is an edit of the query, not a search.
        #expect(session.isSearching == false)
    }

    @Test("Custom Scopes… asks the sidebar level for the scope chooser")
    func customScopesOpensChooser() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, _) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        scopeMenuChoiceSelectedRelay.accept(.customScopes)
        try await settleMainQueue()

        #expect(router.triggeredRoutes.contains { route in
            if case .findScopeChooser = route { return true }
            return false
        })
        #expect(environment.documentState.findSession.query.scope == .allSearchableImages)
    }

    @Test("the scope button names the scope, accented unless it is every searchable image, and its tool tip the images in it")
    func scopeButtonNamesTheScope() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let session = environment.documentState.findSession

        #expect(try await nextValue(from: output.scopeTitle) == "In Searchable Images")
        #expect(try await nextValue(from: output.isScopeAccented) == false)
        #expect(try await nextValue(from: output.scopeToolTip) == nil)

        session.update { $0.scope = .allIndexedImages }
        #expect(try await nextValue(from: output.scopeTitle) { $0 != "In Searchable Images" } == "In Indexed Images")
        #expect(try await nextValue(from: output.isScopeAccented) { $0 } == true)
        #expect(try await nextValue(from: output.scopeToolTip) == nil)

        session.update { $0.scope = .images([TestImages.foundation]) }
        #expect(try await nextValue(from: output.scopeTitle) { $0 != "In Indexed Images" } == "In Foundation")
        #expect(try await nextValue(from: output.isScopeAccented) { $0 } == true)

        session.update { $0.scope = .images([TestImages.libobjc, TestImages.foundation]) }
        #expect(try await nextValue(from: output.scopeTitle) { $0 == "In 2 Images" } == "In 2 Images")
        #expect(try await nextValue(from: output.scopeToolTip) { $0?.contains("\n") == true } == "Foundation\nlibobjc.A.dylib")

        session.update { $0.scope = .currentImage }
        #expect(try await nextValue(from: output.scopeTitle) { $0 == "In Current Image" } == "In Current Image")
        #expect(try await nextValue(from: output.scopeToolTip) { $0?.contains("\n") == false } == "No image is open in the sidebar")
    }

    @Test("a search limited to picked images finds only their types")
    func searchInPickedImages() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        _ = try await environment.documentState.runtimeEngine.buildInterfaceCorpus(for: TestImages.libobjc, transformer: .default)
        let (viewModel, _) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let session = environment.documentState.findSession

        session.update { $0.scope = .images([TestImages.libobjc]) }
        caseSensitiveToggledRelay.accept(true)
        searchCommittedRelay.accept("NSObject")
        _ = try await nextValue(from: session.$isSearching.asDriver(), timeout: 60) { !$0 }

        #expect(Set(session.results.nodes.compactMap(Self.imagePath(of:))) == [TestImages.libobjc])
    }

    /// An image prepared for search without its index (proposal `corpus-first-search-indexing`) is
    /// searchable, so Searchable Images reads it; Indexed Images reads only what is indexed.
    @Test("Searchable Images reads an image searchable without its index, Indexed Images only the indexed images")
    func indexedImagesScopeLeavesOutImagesWithoutIndex() async throws {
        let fixture = try DerivedDataFixture()
        let environment = ViewModelTestEnvironment()
        let engine = try await fixture.makeEngine("FindViewModelTests.indexedImagesScope")
        environment.make { environment.documentState.selectionRouter.trigger(.switchEngine(engine)) }
        let transformer = environment.settings.transformer
        _ = try await engine.prepareImageForSearch(at: TestImages.libobjc, transformer: transformer, keepsIndex: false)
        _ = try await engine.prepareImageForSearch(at: TestImages.foundation, transformer: transformer, keepsIndex: true)
        try #require(try await !engine.isImageIndexed(path: TestImages.libobjc), "the preparation kept libobjc's index; nothing is left to tell the scopes apart")
        try #require(try await engine.isImageIndexed(path: TestImages.foundation))
        let (viewModel, _) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let session = environment.documentState.findSession

        caseSensitiveToggledRelay.accept(true)
        searchCommittedRelay.accept("NSObject")
        _ = try await nextValue(from: session.$isSearching.asDriver(), timeout: 60) { !$0 }
        #expect(Set(session.results.nodes.compactMap(Self.imagePath(of:))) == [TestImages.libobjc, TestImages.foundation])

        scopeMenuChoiceSelectedRelay.accept(.allIndexedImages)
        searchCommittedRelay.accept("NSObject")
        _ = try await nextValue(from: session.$isSearching.asDriver(), timeout: 60) { !$0 }
        #expect(Set(session.results.nodes.compactMap(Self.imagePath(of:))) == [TestImages.foundation])

        modePathChoiceSelectedRelay.accept(.mode(.members))
        scopeMenuChoiceSelectedRelay.accept(.allSearchableImages)
        searchCommittedRelay.accept("retain")
        _ = try await nextValue(from: session.$isSearching.asDriver(), timeout: 60) { !$0 }
        #expect(Set(session.results.nodes.compactMap(Self.imagePath(of:))).contains(TestImages.libobjc))

        scopeMenuChoiceSelectedRelay.accept(.allIndexedImages)
        searchCommittedRelay.accept("retain")
        _ = try await nextValue(from: session.$isSearching.asDriver(), timeout: 60) { !$0 }
        #expect(!Set(session.results.nodes.compactMap(Self.imagePath(of:))).contains(TestImages.libobjc))
        await engine.stop()
    }

    @Test("the current image scope searches the image the sidebar lists, and says so when it lists none")
    func currentImageScope() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        _ = try await environment.documentState.runtimeEngine.buildInterfaceCorpus(for: TestImages.libobjc, transformer: .default)
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let documentState = environment.documentState
        let session = documentState.findSession

        session.update { $0.scope = .currentImage }
        caseSensitiveToggledRelay.accept(true)
        searchCommittedRelay.accept("NSObject")
        #expect(try await nextValue(from: output.summary) { $0 != nil } == "No current image")

        // The tree has to outlive the search: a node reaches its path through
        // its parent, which it holds weakly.
        let imageTree = Fixtures.imageTree(rootName: "Images", imagePaths: [TestImages.libobjc])
        documentState.selectionRouter.trigger(.switchImage(try #require(imageTree.leaf(forImagePath: TestImages.libobjc))))
        searchCommittedRelay.accept("NSObject")
        _ = try await nextValue(from: session.$isSearching.asDriver(), timeout: 60) { !$0 }

        #expect(Set(session.results.nodes.compactMap(Self.imagePath(of:))) == [TestImages.libobjc])
        withExtendedLifetime(imageTree) {}
    }

    @Test("a relationship search limited to picked images lists their types and the paths to them")
    func relationshipSearchInPickedImages() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        environment.documentState.findSession.update { $0.scope = .images([TestImages.foundation]) }
        modePathChoiceSelectedRelay.accept(.mode(.descendantTypes))
        caseSensitiveToggledRelay.accept(true)
        searchCommittedRelay.accept("NSObject")
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty }

        // NSObject itself is libobjc's; what is listed under it is Foundation's.
        let tree = try #require(nodes.first { node in
            if case .object(let object) = node.content { return object.name == "NSObject" && object.kind == .objc(.type(.class)) }
            return false
        })
        func everyNode(of nodes: [FindResultNode]) -> [FindResultNode] {
            nodes.flatMap { [$0] + everyNode(of: $0.children) }
        }
        let relatedObjects = everyNode(of: tree.children).compactMap { node -> RuntimeObject? in
            if case .relationship(_, let object) = node.content { return object }
            return nil
        }
        #expect(relatedObjects.contains { $0.name == "NSString" })
        #expect(!relatedObjects.contains { $0.name == "Protocol" && $0.imagePath == TestImages.libobjc })
    }

    // MARK: - Helpers

    /// The selection routes `action` sets off, as the main coordinator hears them: a hit's
    /// highlight travels on the route, to the content pane.
    private func selectionRoutes(of environment: ViewModelTestEnvironment, during action: () -> Void) async throws -> [SelectionRoute] {
        var routes: [SelectionRoute] = []
        let routeSubscription = environment.documentState.routeSignal.emitOnNext { routes.append($0) }
        defer { routeSubscription.dispose() }
        action()
        try await settleMainQueue()
        return routes
    }

    /// The object and highlight of the last route when it is a highlighting push.
    private static func highlightingPush(in routes: [SelectionRoute]) -> (RuntimeObject, ContentHighlightRequest)? {
        guard case .open(let object, .focusedTab, let highlight?, _)? = routes.last else { return nil }
        return (object, highlight)
    }

    private static func imagePath(of node: FindResultNode) -> String? {
        if case .object(let object) = node.content {
            return object.imagePath
        }
        return nil
    }

    private static func memberNames(in nodes: [FindResultNode]) -> [String] {
        nodes.flatMap(\.children).compactMap { node in
            if case .member(let match) = node.content { return match.member.name }
            return nil
        }
    }

    // MARK: - Find patterns

    @Test("a query with patterns finds what its regular expression matches, and a click highlights with that expression")
    func patternQueryFindsAndHighlights() async throws {
        let environment = try await Self.makeEnvironmentWithCorpus()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        let word = FindPattern.anyWordCharacters(identifier: "word")
        modePathChoiceSelectedRelay.accept(.textMatchStyle(.matchingWord))
        caseSensitiveToggledRelay.accept(true)
        searchCommittedRelay.accept(FindQueryTerm(components: [.text("NSMutable"), .pattern(word)]))
        let nodes = try await nextValue(from: output.nodes, timeout: 60) { !$0.isEmpty }
        let hits = nodes.flatMap(\.children).compactMap { node -> RuntimeInterfaceSearchMatch? in
            if case .textMatch(let match) = node.content { return match }
            return nil
        }
        #expect(!hits.isEmpty)
        for hit in hits {
            let matchedText = (hit.lineText as NSString).substring(with: NSRange(location: hit.matchRangeInLine.location, length: hit.matchRangeInLine.length))
            #expect(matchedText.hasPrefix("NSMutable") && matchedText.count > "NSMutable".count, "“\(matchedText)” is not NSMutable and a word")
        }

        let hitNode = try #require(nodes.first?.children.first)
        let routes = try await selectionRoutes(of: environment) {
            resultClickedRelay.accept(hitNode)
        }
        let (_, highlight) = try #require(Self.highlightingPush(in: routes))
        #expect(highlight.matchMode == .regularExpression)
        #expect(highlight.query == RuntimeTextPattern.regularExpression(#"NSMutable(\w+)"#, boundedAs: .matchingWord))
    }

    @Test("patterns can be inserted in Text mode alone")
    func patternsCanBeInsertedInTextModeAlone() async throws {
        let environment = ViewModelTestEnvironment()
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        #expect(try await nextValue(from: output.allowsPatternInsertion) == true)
        for mode in FindMode.allCases where mode != .text {
            modePathChoiceSelectedRelay.accept(.mode(mode))
            #expect(try await nextValue(from: output.allowsPatternInsertion) { !$0 } == false, "\(mode)")
            modePathChoiceSelectedRelay.accept(.mode(.text))
            #expect(try await nextValue(from: output.allowsPatternInsertion) { $0 } == true)
        }
    }

    // MARK: - Recent queries

    @Test("Return records the query for the document's source, latest first, and only a query that searches something")
    func returnRecordsTheQuery() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        #expect(try await nextValue(from: output.recentQueries).isEmpty)
        searchCommittedRelay.accept("NSObject")
        caseSensitiveToggledRelay.accept(true)
        searchCommittedRelay.accept("NSString")
        searchCommittedRelay.accept("   ")
        let recentQueries = try await nextValue(from: output.recentQueries) { $0.count == 2 }
        #expect(recentQueries == [FindQuery(text: "NSString", isCaseSensitive: true), FindQuery(text: "NSObject")])
        try await settleMainQueue()
        #expect(environment.appDefaults.findRecentQueriesByScope.keys.sorted() == [engine.bookmarkScope.bookmarkKey])
    }

    @Test("choosing a recent query runs it as it was — mode, term, styles, kinds, case and scope — and moves it first")
    func choosingARecentQueryRunsIt() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let olderQuery = FindQuery(mode: .members, text: "frame", memberMatchStyle: .matchingWord, memberKindFilter: .kind(.objcProperty), isCaseSensitive: true, scope: .images([TestImages.foundation]))
        let newerQuery = FindQuery(text: "NSObject")
        environment.appDefaults.findRecentQueriesByScope = [engine.bookmarkScope.bookmarkKey: [newerQuery, olderQuery]]
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        recentQuerySelectedRelay.accept(olderQuery)
        #expect(try await nextValue(from: output.query) { $0 == olderQuery } == olderQuery)
        #expect(try await nextValue(from: output.recentQueries) { $0.first == olderQuery } == [olderQuery, newerQuery])
        #expect(environment.documentState.findSession.results.query == olderQuery, "the restored query did not run")
        _ = try await nextValue(from: output.isSearching, timeout: 60) { !$0 }
    }

    @Test("Clear Recents empties the source's list; another source's list is neither shown nor cleared")
    func clearRecentsKeepsToTheSource() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let otherSourceQueries = [FindQuery(text: "elsewhere")]
        environment.appDefaults.findRecentQueriesByScope = [
            engine.bookmarkScope.bookmarkKey: [FindQuery(text: "here")],
            "another source": otherSourceQueries,
        ]
        let (viewModel, output) = makeViewModel(in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        #expect(try await nextValue(from: output.recentQueries) == [FindQuery(text: "here")])
        clearRecentQueriesSelectedRelay.accept(())
        #expect(try await nextValue(from: output.recentQueries) { $0.isEmpty }.isEmpty)
        #expect(environment.appDefaults.findRecentQueriesByScope == ["another source": otherSourceQueries])
    }

    private func makeViewModel(in environment: ViewModelTestEnvironment) -> (FindViewModel<SidebarRootRoute>, FindViewModel<SidebarRootRoute>.Output) {
        let viewModel = environment.make {
            FindViewModel<SidebarRootRoute>(documentState: environment.documentState, router: router)
        }
        let output = viewModel.transform(.init(
            modePathChoiceSelected: modePathChoiceSelectedRelay.asSignal(),
            memberKindFilterSelected: memberKindFilterSelectedRelay.asSignal(),
            caseSensitiveToggled: caseSensitiveToggledRelay.asSignal(),
            scopeMenuChoiceSelected: scopeMenuChoiceSelectedRelay.asSignal(),
            searchCommitted: searchCommittedRelay.asSignal(),
            recentQuerySelected: recentQuerySelectedRelay.asSignal(),
            clearRecentQueriesSelected: clearRecentQueriesSelectedRelay.asSignal(),
            filter: filterStringRelay.asDriver().map { NavigatorTextFilter(typedText: $0) },
            resultClicked: resultClickedRelay.asSignal(),
            resultClickedInCollapsedColumn: resultClickedInCollapsedColumnRelay.asSignal(),
            resultOpenedInNewTab: resultOpenedInNewTabRelay.asSignal(),
            resultCollapsed: resultCollapsedRelay.asSignal(),
            resultExpanded: resultExpandedRelay.asSignal(),
            resultsSelected: resultsSelectedRelay.asSignal(),
            crossReferenceCommandSelected: crossReferenceCommandSelectedRelay.asSignal(),
            runtimeHelperCallsToggled: runtimeHelperCallsToggledRelay.asSignal()
        ))
        return (viewModel, output)
    }
}
