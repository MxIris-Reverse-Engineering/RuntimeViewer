import Foundation
import Testing
import RuntimeViewerCore
@testable import RuntimeViewerAppCore

/// `ContentRoute(_:)`, how an editor pane shows what a `SelectionRoute` opens in it. It was the Mac
/// editor area's private `contentRoute(for:)` until the iOS family's window needed the same mapping
/// (proposal `app-core-off-macos-gate`); every case below is what that function returned.
@Suite("ContentRoute from SelectionRoute")
@MainActor
struct ContentRouteSelectionRouteTests {
    private static let object = RuntimeObject(name: "NSObject", displayName: "NSObject", kind: .objc(.type(.class)), imagePath: "/usr/lib/libobjc.A.dylib", children: [])

    private static let highlightRequest = ContentHighlightRequest(lineNumber: 3, lineText: "- (id)init;", matchRangeInLine: nil, query: "init", isCaseSensitive: false)

    @Test("an object opened in a new tab is the tab's first step")
    func openingInANewTabIsTheRoot() throws {
        guard case .root(let object) = try #require(ContentRoute(.open(Self.object, in: .newTab))) else {
            Issue.record("not .root"); return
        }
        #expect(object == Self.object)
        guard case .rootHighlighting(let highlightedObject, let highlightRequest) = try #require(ContentRoute(.open(Self.object, in: .newTab, highlighting: Self.highlightRequest))) else {
            Issue.record("not .rootHighlighting"); return
        }
        #expect(highlightedObject == Self.object)
        #expect(highlightRequest == Self.highlightRequest)
    }

    @Test("an object opened anywhere else is pushed onto the history", arguments: [SelectionRoute.Destination.focusedTab, .nextEditorPane])
    func openingElsewhereIsTheNextStep(destination: SelectionRoute.Destination) throws {
        guard case .next(let object) = try #require(ContentRoute(.open(Self.object, in: destination))) else {
            Issue.record("not .next"); return
        }
        #expect(object == Self.object)
        guard case .nextHighlighting(let highlightedObject, let highlightRequest) = try #require(ContentRoute(.open(Self.object, in: destination, highlighting: Self.highlightRequest))) else {
            Issue.record("not .nextHighlighting"); return
        }
        #expect(highlightedObject == Self.object)
        #expect(highlightRequest == Self.highlightRequest)
    }

    @Test("an object opened as its Generated Interface maps as any other opening")
    func generatedInterfaceOpensLikeAnyOther() throws {
        guard case .next(let object) = try #require(ContentRoute(.open(Self.object, in: .focusedTab, interfaceLanguage: .swift))) else {
            Issue.record("not .next"); return
        }
        #expect(object == Self.object)
    }

    @Test("an image opened from the jump bar is the image page")
    func openingAnImageIsTheImagePage() throws {
        guard case .image(let imagePath) = try #require(ContentRoute(.openImage("/usr/lib/libobjc.A.dylib", in: .focusedTab))) else {
            Issue.record("not .image"); return
        }
        #expect(imagePath == "/usr/lib/libobjc.A.dylib")
    }

    @Test("selectAtRoot makes the object the history's only step")
    func selectAtRootIsTheRoot() throws {
        guard case .root(let object) = try #require(ContentRoute(.selectAtRoot(Self.object))) else {
            Issue.record("not .root"); return
        }
        #expect(object == Self.object)
    }

    @Test("selectAtRoot with a highlight makes the object the history's only step and reveals the highlight there")
    func selectAtRootHighlighting() throws {
        guard case .rootHighlighting(let object, let highlightRequest) = try #require(ContentRoute(.selectAtRoot(Self.object, highlighting: Self.highlightRequest))) else {
            Issue.record("not .rootHighlighting"); return
        }
        #expect(object == Self.object)
        #expect(highlightRequest == Self.highlightRequest)
    }

    @Test(
        "routes that only show the active tab, or change no pane, map to nothing",
        arguments: [
            SelectionRoute.backward, .forward, .jump(toIndex: 0), .newTab, .switchImage(nil), .closeOtherEditorPanes, .changeEditorOrientation,
        ]
    )
    func otherRoutesMapToNothing(selectionRoute: SelectionRoute) {
        #expect(ContentRoute(selectionRoute) == nil)
    }
}
