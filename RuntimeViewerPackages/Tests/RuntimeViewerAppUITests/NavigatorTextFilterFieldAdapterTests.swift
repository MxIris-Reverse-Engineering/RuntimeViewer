import AppKit
import AppKitPlus
import Dependencies
import Foundation
@testable import IDEKit
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport
@testable import RuntimeViewerAppUI

/// `NavigatorTextFilterFieldAdapter`: a sidebar page's token field set up as Xcode's navigator filter — text tokens, the
/// four comparisons with their value marks, no ANY / ALL — reporting a `NavigatorTextFilter`, and keeping one list of
/// recent filters for each group of pages. The fields are real ones, off screen, and every test has a store of its own.
/// Serialized because one test posts a menu action, which makes every live page save.
@Suite("NavigatorTextFilterFieldAdapter", .serialized)
@MainActor
struct NavigatorTextFilterFieldAdapterTests {
    /// Internal, not private: a parameterized test takes it as its argument.
    typealias Term = NavigatorTextFilter.Term

    private typealias RecentFiltersGroup = NavigatorRecentFiltersGroup

    private static let beginsWithNS = Term(comparison: .beginsWith, value: "NS")

    private static let excludingController = Term(comparison: .doesNotContain, value: "Controller")

    private static let containingView = Term(comparison: .contains, value: "View")

    private func makePage(
        group: RecentFiltersGroup = .runtimeObjectList,
        endsTokensAtCommas: Bool = true,
        appDefaults: AppDefaults
    ) -> (filterField: NSFilterTokenField, adapter: NavigatorTextFilterFieldAdapter) {
        let filterField = NSFilterTokenField(frame: NSRect(x: 0, y: 0, width: 240, height: 22))
        let adapter = withDependencies {
            $0.appDefaults = appDefaults
        } operation: {
            NavigatorTextFilterFieldAdapter(filterField: filterField, recentFiltersGroup: group, endsTokensAtCommas: endsTokensAtCommas)
        }
        return (filterField, adapter)
    }

    /// A window of its own for `filterField`, off screen, so that the field can be edited. Order it out at the end.
    private func makeWindow(holding filterField: NSFilterTokenField) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 40),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(filterField)
        window.orderFrontRegardless()
        return window
    }

    /// Makes the field its window's first responder, as a click into it does, and answers its field editor.
    private func beginEditing(_ filterField: NSFilterTokenField) throws -> NSTextView {
        filterField.window?.makeFirstResponder(filterField)
        return try #require(filterField.currentEditor() as? NSTextView)
    }

    /// Types `text` at the end of the field editor one character at a time, as a keyboard does.
    private func type(_ text: String, into fieldEditor: NSTextView) {
        for character in text {
            let endOfText = NSRange(location: (fieldEditor.string as NSString).length, length: 0)
            fieldEditor.selectedRange = endOfText
            fieldEditor.insertText(String(character), replacementRange: endOfText)
        }
    }

    private func tokens(_ terms: Term...) -> [NSFilterToken] {
        terms.map(NavigatorTextFilterFieldAdapter.token(for:))
    }

    /// The recent filters of a saved field state, newest first, each as the text of its tokens.
    ///
    /// The field has no API that lists them, so they are read from the state itself: its root object is AppKitPlus's
    /// private `_NSFilterTokenFieldState`, whose `recentFilterItems` are the recent filters and whose `objectValue`
    /// holds a filter's tokens.
    private func recentFilters(in state: Data?) throws -> [[String]] {
        guard let state else { return [] }
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: state)
        unarchiver.requiresSecureCoding = false
        let rootObject = try #require(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? NSObject)
        let recentFilterItems = rootObject.value(forKey: "recentFilterItems") as? [NSObject] ?? []
        return recentFilterItems.map { recentFilterItem in
            (recentFilterItem.value(forKey: "objectValue") as? [Any] ?? [])
                .compactMap { $0 as? NSFilterToken }
                .map { NavigatorTextFilter.editingString(for: NavigatorTextFilterFieldAdapter.term(for: $0)) }
        }
    }

    private func savedState(of group: RecentFiltersGroup = .runtimeObjectList, in appDefaults: AppDefaults) -> Data? {
        appDefaults.navigatorFilterFieldStates[group.rawValue]
    }

    // MARK: - The field

    @Test("the field gets one untitled token type, the four comparisons with Xcode's value marks, and no operator or completions")
    func configuresTheFieldAsXcodesNavigatorFilter() {
        let (filterField, adapter) = makePage(appDefaults: .isolated())
        defer { withExtendedLifetime(adapter) {} }

        #expect((filterField.delegate as AnyObject?) === adapter)
        #expect(filterField.tokenTypes.map(\.identifier) == ["text"])
        #expect(filterField.tokenTypes.first?.title == "")
        #expect(filterField.defaultTokenType?.identifier == "text")
        #expect(filterField.comparisonTypes.map(\.identifier) == ["contains", "doesNotContain", "beginsWith", "endsWith"])
        #expect(filterField.comparisonTypes.map(\.title) == ["Contains", "Does Not Contain", "Begins With", "Ends With"])
        #expect(filterField.comparisonTypes.map(\.isExclusion) == [false, true, false, false])
        #expect(filterField.comparisonTypes.map(\.valuePrefix) == [nil, nil, nil, "\u{22EF}"])
        #expect(filterField.comparisonTypes.map(\.valueSuffix) == [nil, nil, "\u{22EF}", nil])
        #expect(filterField.defaultComparisonType?.identifier == "contains")
        #expect(filterField.operatorDisplayMode == .never)
        #expect(filterField.recentFiltersEnabled)
        #expect(!adapter.responds(to: NSSelectorFromString("filterTokenField:completionsForString:completionHandler:")))
    }

    // MARK: - Text and tokens

    @Test("typed text turns into Xcode's text tokens, and a pattern's comparison is not one the field offers")
    func typedTextTurnsIntoTextTokens() throws {
        let (filterField, adapter) = makePage(appDefaults: .isolated())
        defer { withExtendedLifetime(adapter) {} }

        let tokens = try #require(adapter.filterTokenField(filterField, tokensFor: "loo !bar baz* *qux lib*Core"))
        #expect(tokens.map(\.type.identifier) == ["text", "text", "text", "text", "text"])
        #expect(tokens.map { $0.comparisonType?.identifier } == ["contains", "doesNotContain", "beginsWith", "endsWith", "like"])
        #expect(tokens.map(\.value) == ["loo", "bar", "baz", "qux", "lib*Core"])
        // A token whose comparison the field does not offer gets no menu.
        let patternComparisonType = try #require(tokens.last?.comparisonType)
        #expect(!filterField.comparisonTypes.contains(patternComparisonType))
        #expect(adapter.filterTokenField(filterField, tokensFor: "   ") == [])
    }

    @Test("a token's editing string parses back into the same token, a space in its value included", arguments: [
        Term(comparison: .contains, value: "loo"),
        Term(comparison: .doesNotContain, value: "loo"),
        Term(comparison: .beginsWith, value: "loo"),
        Term(comparison: .endsWith, value: "loo"),
        Term(comparison: .like, value: "lib*Co?e"),
        Term(comparison: .contains, value: "big view"),
        // `!foo*` and then Contains from the token's menu.
        Term(comparison: .contains, value: "!foo"),
    ])
    func editingStringsParseBack(term: Term) throws {
        let (filterField, adapter) = makePage(appDefaults: .isolated())
        defer { withExtendedLifetime(adapter) {} }

        let editingString = try #require(adapter.filterTokenField(filterField, editingStringFor: NavigatorTextFilterFieldAdapter.token(for: term)))
        let reparsedTokens = try #require(adapter.filterTokenField(filterField, tokensFor: editingString))
        #expect(reparsedTokens.map(NavigatorTextFilterFieldAdapter.term(for:)) == [term], "editing string: \(editingString)")
    }

    @Test("a token from another field reads as Contains, or as Does Not Contain when it is an exclusion")
    func foreignTokensReadAsContains() {
        let kindType = NSFilterTokenType(identifier: "kind", title: "Kind")
        let isNot = NSFilterTokenComparisonType(identifier: "isNot", title: "is not", exclusion: true)
        let isEqual = NSFilterTokenComparisonType(identifier: "is", title: "is", exclusion: false)

        #expect(NavigatorTextFilterFieldAdapter.term(for: NSFilterToken(type: kindType, comparisonType: isNot, value: "error")) == Term(comparison: .doesNotContain, value: "error"))
        #expect(NavigatorTextFilterFieldAdapter.term(for: NSFilterToken(type: kindType, comparisonType: isEqual, value: "error")) == Term(comparison: .contains, value: "error"))
        #expect(NavigatorTextFilterFieldAdapter.term(for: NSFilterToken(type: kindType, comparisonType: nil, value: "error")) == Term(comparison: .contains, value: "error"))
    }

    @Test("a comma ends a token in a field of names, and stays in the text in a field of code until Return")
    func commasEndTokensOnlyInFieldsOfNames() async throws {
        let (namesFilterField, namesAdapter) = makePage(appDefaults: .isolated())
        let namesWindow = makeWindow(holding: namesFilterField)
        let (codeFilterField, codeAdapter) = makePage(group: .findResults, endsTokensAtCommas: false, appDefaults: .isolated())
        let codeWindow = makeWindow(holding: codeFilterField)
        defer {
            withExtendedLifetime((namesAdapter, codeAdapter)) {}
            namesWindow.orderOut(nil)
            codeWindow.orderOut(nil)
        }

        type("String,", into: try beginEditing(namesFilterField))
        let namesTokenized = await pollUntil(timeout: .seconds(5)) {
            namesFilterField.filterTokens.map(NavigatorTextFilterFieldAdapter.term(for:)) == [Term(comparison: .contains, value: "String")]
        }
        #expect(namesTokenized, "tokens: \(namesFilterField.filterTokens.map(\.value))")

        let codeFieldEditor = try beginEditing(codeFilterField)
        type("String,", into: codeFieldEditor)
        let codeKeptTheComma = await pollUntil(timeout: .seconds(5)) { codeFilterField.editingString == "String," }
        #expect(codeKeptTheComma, "text: \(codeFilterField.editingString), tokens: \(codeFilterField.filterTokens.map(\.value))")
        #expect(codeFilterField.filterTokens.isEmpty)

        codeFieldEditor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        let codeTokenized = await pollUntil(timeout: .seconds(5)) {
            codeFilterField.filterTokens.map(NavigatorTextFilterFieldAdapter.term(for:)) == [Term(comparison: .contains, value: "String,")]
        }
        #expect(codeTokenized, "tokens: \(codeFilterField.filterTokens.map(\.value))")
    }

    // MARK: - Reporting

    @Test("a change of tokens is reported as the filter, and clearing empties the field and reports the empty filter")
    func reportsTheFilterAndClears() async throws {
        let (filterField, adapter) = makePage(appDefaults: .isolated())
        defer { withExtendedLifetime(adapter) {} }
        var reportedFilters: [NavigatorTextFilter] = []
        adapter.onFilterChange = { reportedFilters.append($0) }

        filterField.filterTokens = tokens(Self.beginsWithNS, Self.excludingController)
        let expectedFilter = NavigatorTextFilter(terms: [Self.beginsWithNS, Self.excludingController])
        let reported = await pollUntil(timeout: .seconds(5)) { reportedFilters.last == expectedFilter }
        #expect(reported, "reported: \(reportedFilters)")
        #expect(adapter.currentFilter == expectedFilter)

        adapter.clear()
        let cleared = await pollUntil(timeout: .seconds(5)) { reportedFilters.last == .empty }
        #expect(cleared, "reported: \(reportedFilters)")
        #expect(filterField.filterTokens.isEmpty)
    }

    // MARK: - Recent filters

    @Test("a change of tokens saves the field's state for its group")
    func savesTheStateWhenTheTokensChange() {
        let appDefaults = AppDefaults.isolated()
        let (filterField, adapter) = makePage(appDefaults: appDefaults)
        defer { withExtendedLifetime(adapter) {} }

        #expect(savedState(in: appDefaults) == nil)
        filterField.filterTokens = tokens(Self.beginsWithNS)
        // A read waits for the write before it.
        #expect(savedState(in: appDefaults) == filterField.encodedState)
    }

    @Test("a new page reads its group's recent filters, and the filter in use joins them instead of coming back")
    func newPageReadsTheRecentFilters() throws {
        let appDefaults = AppDefaults.isolated()
        let (firstFilterField, firstAdapter) = makePage(appDefaults: appDefaults)
        defer { withExtendedLifetime(firstAdapter) {} }
        firstFilterField.filterTokens = tokens(Self.beginsWithNS)
        firstFilterField.filterTokens = tokens(Self.excludingController)
        #expect(try recentFilters(in: savedState(in: appDefaults)) == [["NS*"]])

        let (secondFilterField, secondAdapter) = makePage(appDefaults: appDefaults)
        defer { withExtendedLifetime(secondAdapter) {} }

        #expect(secondFilterField.filterTokens.isEmpty)
        #expect(secondAdapter.currentFilter == .empty)
        #expect(try recentFilters(in: secondFilterField.encodedState) == [["!Controller"], ["NS*"]])
    }

    /// Every version up to 3.0 wrote a field's `encodedState` into `AppDefaults` itself, under these keys.
    @Test("the recent filters an earlier version saved are read under the keys it saved them under")
    func readsWhatEarlierVersionsSaved() throws {
        #expect(RecentFiltersGroup.allCases.map(\.rawValue) == ["imageList", "runtimeObjectList", "findResults", "report"])
        let earlierFilterField = NSFilterTokenField(frame: NSRect(x: 0, y: 0, width: 240, height: 22))
        earlierFilterField.recentFiltersEnabled = true
        earlierFilterField.filterTokens = tokens(Self.beginsWithNS)
        earlierFilterField.filterTokens = tokens(Self.excludingController)
        let appDefaults = AppDefaults.isolated()
        appDefaults.navigatorFilterFieldStates["runtimeObjectList"] = earlierFilterField.encodedState

        let (filterField, adapter) = makePage(appDefaults: appDefaults)
        defer { withExtendedLifetime(adapter) {} }

        #expect(filterField.filterTokens.isEmpty)
        #expect(try recentFilters(in: filterField.encodedState) == [["!Controller"], ["NS*"]])
    }

    @Test("Clear Recents, which the field does not report, is saved after the menu action")
    func clearRecentsIsSavedAfterTheMenuAction() async throws {
        let appDefaults = AppDefaults.isolated()
        let (filterField, adapter) = makePage(appDefaults: appDefaults)
        defer { withExtendedLifetime(adapter) {} }
        filterField.filterTokens = tokens(Self.beginsWithNS)
        filterField.filterTokens = tokens(Self.excludingController)

        filterField.clearRecentFilters()
        // The field tells its delegate nothing: the saved list is the old one until a menu action.
        #expect(try recentFilters(in: savedState(in: appDefaults)) == [["NS*"]])

        NotificationCenter.default.post(name: NSMenu.didSendActionNotification, object: NSMenu())
        let saved = try await pollUntil(timeout: .seconds(5)) {
            try recentFilters(in: savedState(in: appDefaults)).isEmpty
        }
        let savedRecentFilters = try recentFilters(in: savedState(in: appDefaults))
        #expect(saved, "saved: \(savedRecentFilters)")
    }

    /// On macOS nothing behind the field coalesces keystrokes — the sidebar lists, Find's results and the reports filter
    /// on every report — so the field's own pause is all that keeps typing from filtering a long list at every key.
    @Test("typed text is reported once, after the user pauses, not at every key")
    func typingIsReportedAfterAPause() async throws {
        let (filterField, adapter) = makePage(appDefaults: .isolated())
        let window = makeWindow(holding: filterField)
        defer { window.orderOut(nil) }
        var reportedTexts: [String] = []
        adapter.onFilterChange = { reportedTexts.append($0.typedText) }
        let fieldEditor = try beginEditing(filterField)

        type("NSVi", into: fieldEditor)
        #expect(reportedTexts.isEmpty)

        #expect(await pollUntil(timeout: .seconds(5)) { !reportedTexts.isEmpty })
        #expect(reportedTexts == ["NSVi"])
    }

    /// Every menu action makes every page save, and saving reads the field's whole value while the user may be typing.
    /// AppKitPlus keeps its own reads of that value from reporting while it adds tokens; reading it here leaves the text
    /// being typed as it is, so the save needs no such care (known issue PR127.1, a false positive).
    @Test("a menu action while the field is being edited leaves the text being typed as it is")
    func menuActionWhileEditingLeavesTheTypedText() async throws {
        let (filterField, adapter) = makePage(appDefaults: .isolated())
        let window = makeWindow(holding: filterField)
        defer {
            withExtendedLifetime(adapter) {}
            window.orderOut(nil)
        }
        let fieldEditor = try beginEditing(filterField)
        type("NSVi", into: fieldEditor)

        NotificationCenter.default.post(name: NSMenu.didSendActionNotification, object: NSMenu())

        // A page hears the menu action a main-actor turn later, so the test watches for a second — past the field's
        // 0.2-second typing pause too.
        let touchedTheText = await pollUntil(timeout: .seconds(1)) {
            !filterField.filterTokens.isEmpty || fieldEditor.string != "NSVi"
        }
        #expect(!touchedTheText, "tokens: \(filterField.filterTokens.map(\.value)), text: \(fieldEditor.string.debugDescription)")
    }

    @Test("an empty page takes up the recent filters another page of its group saves")
    func emptyPageTakesUpRecentFiltersSavedElsewhere() async throws {
        let appDefaults = AppDefaults.isolated()
        let (firstFilterField, firstAdapter) = makePage(appDefaults: appDefaults)
        let (secondFilterField, secondAdapter) = makePage(appDefaults: appDefaults)
        defer { withExtendedLifetime((firstAdapter, secondAdapter)) {} }

        firstFilterField.filterTokens = tokens(Self.beginsWithNS)
        firstFilterField.filterTokens = tokens(Self.excludingController)

        let tookUp = try await pollUntil(timeout: .seconds(5)) {
            try recentFilters(in: secondFilterField.encodedState) == [["!Controller"], ["NS*"]]
        }
        let secondRecentFilters = try recentFilters(in: secondFilterField.encodedState)
        #expect(tookUp, "second page: \(secondRecentFilters)")
        #expect(secondFilterField.filterTokens.isEmpty)
    }

    @Test("a page with a filter keeps its filter and its own recent filters when another page saves")
    func pageWithAFilterKeepsItsOwn() async throws {
        let appDefaults = AppDefaults.isolated()
        let (firstFilterField, firstAdapter) = makePage(appDefaults: appDefaults)
        let (secondFilterField, secondAdapter) = makePage(appDefaults: appDefaults)
        // Empty, so it shows when the saved state has reached the pages made before it.
        let (thirdFilterField, thirdAdapter) = makePage(appDefaults: appDefaults)
        defer { withExtendedLifetime((firstAdapter, secondAdapter, thirdAdapter)) {} }
        secondFilterField.filterTokens = tokens(Self.containingView)

        firstFilterField.filterTokens = tokens(Self.beginsWithNS)
        firstFilterField.filterTokens = tokens(Self.excludingController)
        let reachedThePages = try await pollUntil(timeout: .seconds(5)) {
            try recentFilters(in: thirdFilterField.encodedState) == [["!Controller"], ["NS*"]]
        }
        #expect(reachedThePages)

        #expect(secondFilterField.filterTokens.map(NavigatorTextFilterFieldAdapter.term(for:)) == [Self.containingView])
        #expect(try recentFilters(in: secondFilterField.encodedState).isEmpty)
    }

    @Test("each group keeps a list of its own")
    func groupsKeepSeparateLists() throws {
        let appDefaults = AppDefaults.isolated()
        let (imageListFilterField, imageListAdapter) = makePage(group: .imageList, appDefaults: appDefaults)
        defer { withExtendedLifetime(imageListAdapter) {} }
        imageListFilterField.filterTokens = tokens(Self.beginsWithNS)
        imageListFilterField.filterTokens = tokens(Self.excludingController)

        let (reportFilterField, reportAdapter) = makePage(group: .report, appDefaults: appDefaults)
        defer { withExtendedLifetime(reportAdapter) {} }

        #expect(try recentFilters(in: reportFilterField.encodedState).isEmpty)
        #expect(savedState(of: .report, in: appDefaults) == nil)
        #expect(try recentFilters(in: savedState(of: .imageList, in: appDefaults)) == [["NS*"]])
    }
}
