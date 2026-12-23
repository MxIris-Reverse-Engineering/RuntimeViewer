import Foundation
@_exported import IDEKitCore
import RuntimeViewerCore

// The editor area's model is IDEKitCore's, generic over what a step of a tab's history shows; here
// that is a `NavigationEntry`. The names below carry a prefix because the library's own names reach
// the app a second way, through RuntimeViewerUI's IDEKit: an alias called `EditorArea` would be
// ambiguous in every file that imports both.

/// The content area of a document's window: its editor panes, how they are arranged, and the focused one.
public typealias RuntimeEditorArea = EditorArea<NavigationEntry>

/// One editor pane, with its tabs.
public typealias RuntimeEditorPane = EditorPane<NavigationEntry>

/// One tab of an editor pane, with its own history.
public typealias RuntimeDocumentTab = DocumentTab<NavigationEntry>

/// What one tab has shown, and the step on screen.
public typealias RuntimeNavigationHistory = NavigationHistory<NavigationEntry>

/// One page of the iOS family's content column: a step of the active tab's history.
public typealias RuntimeNavigationStackStep = NavigationStackStep<NavigationEntry>

/// How the content column's pages become the steps the active tab shows.
public typealias RuntimeNavigationStackChange = NavigationStackChange<NavigationEntry>

extension DocumentTab where Entry == NavigationEntry {
    /// The object on screen, or `nil` for an empty tab and for a tab showing an image.
    public var object: RuntimeObject? {
        currentEntry?.object
    }

    /// The language the object on screen is shown in: `nil` for its own, `.swift` for an
    /// Objective-C object shown as Swift imports it.
    public var interfaceLanguage: RuntimeInterfaceLanguage? {
        currentEntry?.interfaceLanguage
    }

    /// The path of the image on screen while the tab shows an image rather than one of its objects
    /// (proposal `editor-jump-bar`); `nil` otherwise.
    public var imagePath: String? {
        currentEntry?.imagePath
    }

    /// Title shown on the tab: what is on screen, or a neutral label for an empty tab.
    public var title: String {
        currentEntry?.displayName ?? "New Tab"
    }
}

extension EditorArea where Entry == NavigationEntry {
    /// Shows `object` where `destination` says, in `interfaceLanguage` (`nil` for its own), and
    /// returns the pane it is shown in, which has the focus afterwards.
    @discardableResult
    mutating func open(_ object: RuntimeObject, in destination: EditorOpenDestination, interfaceLanguage: RuntimeInterfaceLanguage? = nil) -> EditorPaneIdentifier {
        open(NavigationEntry(object: object, interfaceLanguage: interfaceLanguage), in: destination)
    }

    /// `object` in the form a tab shows it now, in whatever language, looked for in the order
    /// `tabIdentifier(showing:)` looks — the focused pane first, each pane's active tab before its others;
    /// `nil` while no tab shows it. Open Quickly and the start page open an object in this form: theirs
    /// can lack children a tab's has — specializations the sidebar spliced in — and opening it where
    /// that tab shows the object would put the poorer form in its place.
    func shownForm(of object: RuntimeObject) -> RuntimeObject? {
        shownEntry { $0.object == object }?.object
    }

    /// The focused tab's history becomes `object` alone.
    mutating func resetFocusedTab(to object: RuntimeObject) {
        resetFocusedTab(to: NavigationEntry(object: object))
    }

    /// The route that brings the focused pane's active tab back to `topStep`, the last page still on
    /// a navigation stack the user shortened — Back, the swipe, the back button's menu: `.jump` to its
    /// index while the active tab is that page's tab and its history stands past it; `nil` otherwise,
    /// and for a stack left with no page of this tab.
    ///
    /// Every page that leaves reports, but only the first report finds the history past the page left
    /// on top: the jump it returns puts the history there, and the reports after it return `nil`,
    /// whatever order they come in. A page whose step is not the history's step at its index any
    /// more — the history was replaced under it — returns `nil` too.
    public func historyRoute(afterStackShrankTo topStep: RuntimeNavigationStackStep?) -> SelectionRoute? {
        historyIndex(afterStackShrankTo: topStep).map { .jump(toIndex: $0) }
    }
}
