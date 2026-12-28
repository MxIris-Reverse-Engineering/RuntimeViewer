import Foundation
import Testing
import RxSwift
@testable import RuntimeViewerCore
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// What a window showing its content in one column — the iOS family's — does with each
/// `SelectionRoute` once the document has applied it: whether the route brings the content column
/// forward (`bringsContentForward`), and whether it builds the top page again when the page shows the
/// step already (`rebuildsTopPage`), as the Mac's content coordinator rebinds on an explicit opening.
@Suite("SelectionRoute in a content column")
@MainActor
struct SelectionRouteContentColumnTests {
    private static let object = RuntimeObject(name: "NSObject", displayName: "NSObject", kind: .objc(.type(.class)), imagePath: "/usr/lib/libobjc.A.dylib", children: [])

    private static let highlightRequest = ContentHighlightRequest(lineNumber: 3, lineText: "- (id)init;", matchRangeInLine: nil, query: "init", isCaseSensitive: false)

    /// One of every route, each with whether it brings the content forward and whether it rebuilds
    /// the top page.
    private static func everyRoute() -> [(route: SelectionRoute, bringsContentForward: Bool, rebuildsTopPage: Bool)] {
        let tabIdentifier = DocumentTabIdentifier()
        let paneIdentifier = EditorPaneIdentifier()
        return [
            (.switchEngine(RuntimeEngine(source: .local, engineID: "SelectionRouteContentColumnTests.engine")), false, false),
            (.switchImage(nil), false, false),
            (.open(object, in: .focusedTab), true, true),
            (.open(object, in: .newTab), true, true),
            (.open(object, in: .nextEditorPane), true, true),
            (.open(object, in: .focusedTab, highlighting: highlightRequest), true, true),
            (.open(object, in: .focusedTab, interfaceLanguage: .swift), true, true),
            (.openImage("/usr/lib/libobjc.A.dylib", in: .focusedTab), true, false),
            (.selectAtRoot(object), true, true),
            (.backward, false, false),
            (.forward, false, false),
            (.jump(toIndex: 0), false, false),
            (.newTab, true, false),
            (.switchTab(tabIdentifier), true, false),
            (.closeTab(tabIdentifier), false, false),
            (.moveTab(tabIdentifier, toIndex: 0), false, false),
            (.newEditorPane(.onRight), false, false),
            (.closeEditorPane(paneIdentifier), false, false),
            (.closeOtherEditorPanes, false, false),
            (.focusEditorPane(paneIdentifier), false, false),
            (.changeEditorOrientation, false, false),
        ]
    }

    @Test("the routes that open something or change the tab on screen bring the content forward, and only they")
    func routesThatBringTheContentForward() {
        for (route, bringsContentForward, _) in Self.everyRoute() {
            #expect(route.bringsContentForward == bringsContentForward, "\(route)")
        }
    }

    @Test("an explicit opening of an object builds the top page again, and nothing else does")
    func routesThatRebuildTheTopPage() {
        for (route, _, rebuildsTopPage) in Self.everyRoute() {
            #expect(route.rebuildsTopPage == rebuildsTopPage, "\(route)")
        }
    }

    @Test("Open in New Tab of an object another tab shows comes out as that tab, which still brings the content forward")
    func openingInANewTabWhatAnotherTabShowsBringsTheContentForward() {
        let documentState = DocumentState()
        let otherObject = Fixtures.runtimeObject(name: "Other")
        documentState.selectionRouter.trigger(.open(Self.object, in: .focusedTab))
        documentState.selectionRouter.trigger(.open(otherObject, in: .newTab))
        var sentRoutes: [SelectionRoute] = []
        let disposable = documentState.routeSignal.emitOnNext { sentRoutes.append($0) }
        defer { disposable.dispose() }

        documentState.selectionRouter.trigger(.open(Self.object, in: .newTab))

        let sentRoute = sentRoutes.last
        #expect(sentRoute?.isSwitchTab == true)
        #expect(sentRoute?.bringsContentForward == true)
    }
}
