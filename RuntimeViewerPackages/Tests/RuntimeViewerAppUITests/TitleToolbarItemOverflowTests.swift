import AppKit
import Foundation
@testable import IDEKit
import Testing
import RuntimeViewerUI

/// Regression suite for a long toolbar title pushing the items after it into the overflow menu.
///
/// History: NSToolbar works out an item's minimum width by pulling the item's view to zero width
/// at priority 200, and decides which items go into the overflow menu from those minimums alone.
/// The labels of `TitleToolbarItem` resisted compression at `.defaultLow` (250), so their whole
/// text became the item's minimum width: a long title or subtitle in the main window moved the
/// source picker and every button after it into the overflow menu. Making the labels give way
/// below 200 was not enough on its own — the item then measured zero points wide, which the toolbar
/// answers by laying it out zero points wide, and its text stack squeezed the wider label down to
/// the narrower one. Background:
/// `Documentations/ResolvedIssues/2026-10-02-long-toolbar-title-pushed-items-into-overflow.md`.
///
/// The main window's own title in Xcode 26's style and the classic toolbar turned that around: it keeps
/// its text whole and has the buttons go into the overflow menu instead (`prefersWholeText`), and is cut
/// short only when its text is wider than the room left with every button gone — for which it answers
/// AppKit's `compressedMinSize`, so that it is not moved into the overflow menu itself. Background:
/// `Documentations/ResolvedIssues/2026-12-08-toolbar-title-squeezed-to-an-ellipsis.md`.
///
/// The fixture is shaped like the main window's toolbar: the title item, a flexible space, then a
/// row of buttons, in a unified toolbar. Whether a label is cut short is read off the label itself —
/// its frame against its intrinsic width — rather than off a measurement of the item, which the
/// squeezing above got wrong too.
@Suite("TitleToolbarItemOverflow", .serialized)
@MainActor
struct TitleToolbarItemOverflowTests {
    /// Which of the two labels carries the text wider than the window.
    enum LongLabel: CaseIterable, Sendable {
        case title
        case subtitle
    }

    private static let textWiderThanTheWindow = String(repeating: "NSToolbarItemViewerOverflowFix ", count: 12)

    private static func texts(withLong longLabel: LongLabel) -> (title: String, subtitle: String) {
        (
            title: longLabel == .title ? textWiderThanTheWindow : "AppKit",
            subtitle: longLabel == .subtitle ? textWiderThanTheWindow : "NSControl"
        )
    }

    @Test("a long title or subtitle leaves every button on the toolbar", arguments: LongLabel.allCases)
    func longLabelLeavesEveryButtonOnTheToolbar(longLabel: LongLabel) {
        let fixture = Fixture()
        defer { fixture.tearDown() }

        let texts = Self.texts(withLong: longLabel)
        fixture.show(title: texts.title, subtitle: texts.subtitle)

        let overflowedIdentifiers = fixture.buttonIdentifiersInTheOverflowMenu()
        #expect(overflowedIdentifiers.isEmpty, "in the overflow menu instead of on the toolbar: \(overflowedIdentifiers)")
    }

    @Test("a long title or subtitle takes the room the buttons leave and is cut short there", arguments: LongLabel.allCases)
    func longLabelFillsTheRoomTheButtonsLeave(longLabel: LongLabel) throws {
        let fixture = Fixture()
        defer { fixture.tearDown() }

        let texts = Self.texts(withLong: longLabel)
        fixture.show(title: texts.title, subtitle: texts.subtitle)

        let longTextLabel = try #require(fixture.shownTitleLabels().first { $0.stringValue == Self.textWiderThanTheWindow })
        #expect(
            longTextLabel.frame.width < longTextLabel.intrinsicContentSize.width,
            "not cut short: \(longTextLabel.frame.width) pt shown of \(longTextLabel.intrinsicContentSize.width) pt"
        )
        // Measured: 12 pt of item spacing when the title takes the room, over 400 pt when it
        // stops short of it.
        let gap = try #require(fixture.gapBetweenTitleAndFirstButton())
        #expect(gap < 40, "\(gap) pt left empty between the cut-short title and the first button")
    }

    @Test("a title that fits is shown at its full width and no wider", arguments: [false, true])
    func fittingTitleTakesItsTextWidth(prefersWholeText: Bool) throws {
        let fixture = Fixture(prefersWholeText: prefersWholeText)
        defer { fixture.tearDown() }

        fixture.show(title: "AppKit", subtitle: "NSControl")

        #expect(fixture.buttonIdentifiersInTheOverflowMenu().isEmpty)
        let shownLabels = fixture.shownTitleLabels()
        let cutShortLabels = shownLabels.filter { label in
            label.frame.width < label.intrinsicContentSize.width - 0.5
        }
        #expect(
            cutShortLabels.isEmpty,
            "cut short: \(cutShortLabels.map { "\($0.stringValue) \($0.frame.width) of \($0.intrinsicContentSize.width) pt" })"
        )
        // The part that shows the title, and takes the pointer, is no wider than its text; the item's
        // view around it takes the rest of the room and no clicks (`ToolbarCenteredItemTests`).
        // Without its maximum width the title stretched over all of it: 467 pt for 54 pt of text.
        let textWidth = try #require(shownLabels.map(\.intrinsicContentSize.width).max())
        let insets = fixture.titleItem.insets
        let titleContentWidth = try #require(fixture.titleContentView()).frame.width
        #expect(
            titleContentWidth <= insets.left + textWidth + insets.right + 0.5,
            "the title is \(titleContentWidth) pt wide for \(textWidth) pt of text"
        )
    }

    @Test("a title that prefers its whole text keeps it whole and moves buttons into the overflow menu")
    func wholeTextTitleMovesButtonsIntoTheOverflowMenu() throws {
        let fixture = Fixture(prefersWholeText: true)
        defer { fixture.tearDown() }

        // The room the title has beside every button, measured, and a title 40 points wider: too wide
        // for every button to stay, narrow enough to be shown whole once some have gone.
        fixture.show(title: "AppKit", subtitle: "NSControl")
        let roomBesideEveryButton = try #require(fixture.titleItemFrame()).width
        let titleFont = try #require(fixture.shownTitleLabels().first { $0.stringValue == "AppKit" }?.font)
        let longTitle = Self.text(atLeast: roomBesideEveryButton + 40, wideIn: titleFont)
        try #require(Self.width(of: longTitle, in: titleFont) < Fixture.windowWidth - 200, "the title is too wide to be shown whole")

        fixture.show(title: longTitle, subtitle: "NSControl")

        #expect(!fixture.buttonIdentifiersInTheOverflowMenu().isEmpty, "every button stayed beside a title wider than the room they leave")
        #expect(fixture.isTitleItemOnTheToolbar(), "the title went into the overflow menu")
        let titleLabel = try #require(fixture.shownTitleLabels().first { $0.stringValue == longTitle })
        #expect(
            titleLabel.frame.width >= titleLabel.intrinsicContentSize.width - 0.5,
            "cut short: \(titleLabel.frame.width) pt shown of \(titleLabel.intrinsicContentSize.width) pt"
        )
    }

    @Test("a title that prefers its whole text but is wider than the window stays on the toolbar, cut short", arguments: LongLabel.allCases)
    func wholeTextTitleWiderThanTheWindowStaysCutShort(longLabel: LongLabel) throws {
        let fixture = Fixture(prefersWholeText: true)
        defer { fixture.tearDown() }

        let texts = Self.texts(withLong: longLabel)
        fixture.show(title: texts.title, subtitle: texts.subtitle)

        #expect(fixture.isTitleItemOnTheToolbar(), "the title went into the overflow menu")
        #expect(
            fixture.buttonIdentifiersInTheOverflowMenu() == Fixture.buttonItemIdentifiers.map(\.rawValue),
            "on the toolbar beside a title wider than the window: \(Fixture.buttonItemIdentifiers.map(\.rawValue).filter { !fixture.buttonIdentifiersInTheOverflowMenu().contains($0) })"
        )
        let longTextLabel = try #require(fixture.shownTitleLabels().first { $0.stringValue == Self.textWiderThanTheWindow })
        #expect(
            longTextLabel.frame.width > 0 && longTextLabel.frame.width < longTextLabel.intrinsicContentSize.width,
            "\(longTextLabel.frame.width) pt shown of \(longTextLabel.intrinsicContentSize.width) pt"
        )
        let titleItemFrame = try #require(fixture.titleItemFrame())
        #expect(titleItemFrame.height > 0, "the title is laid out \(titleItemFrame.height) pt high")
        // The room the buttons left goes to the title: it reaches past the middle of the window.
        #expect(titleItemFrame.maxX > Fixture.windowWidth / 2, "the title ends at \(titleItemFrame.maxX) pt")
    }

    @Test("an item of high visibility priority after a title that prefers its whole text stays on the toolbar")
    func highPriorityItemStaysBesideAWholeTextTitle() {
        let highPriorityIdentifier = Fixture.buttonItemIdentifiers[0]
        let fixture = Fixture(prefersWholeText: true, highPriorityButtonIdentifiers: [highPriorityIdentifier])
        defer { fixture.tearDown() }

        fixture.show(title: Self.textWiderThanTheWindow, subtitle: "NSControl")

        #expect(fixture.isTitleItemOnTheToolbar(), "the title went into the overflow menu")
        #expect(
            !fixture.buttonIdentifiersInTheOverflowMenu().contains(highPriorityIdentifier.rawValue),
            "the item of high visibility priority went into the overflow menu"
        )
    }

    /// The buttons in the main window's toolbar send their actions through a target the window sets
    /// on the button, not through the toolbar item; the overflow menu has to reach it.
    @Test("a button the toolbar moved into the overflow menu sends its action from its menu item")
    func overflowedButtonSendsItsActionFromItsMenuItem() throws {
        let fixture = Fixture(prefersWholeText: true)
        defer { fixture.tearDown() }

        fixture.show(title: Self.textWiderThanTheWindow, subtitle: "NSControl")

        let identifier = try #require(Fixture.buttonItemIdentifiers.last)
        try #require(fixture.buttonIdentifiersInTheOverflowMenu().contains(identifier.rawValue))
        let item = try #require(fixture.toolbar.items.first { $0.itemIdentifier == identifier })
        let menuItem = try #require(item.menuFormRepresentation, "the item has no menu item for the overflow menu")
        let action = try #require(menuItem.action, "the menu item has no action")
        let target = try #require(
            menuItem.target as? NSObject,
            "the menu item sends \(action) to \(menuItem.target.map { "\(type(of: $0))" } ?? "the responder chain")"
        )
        _ = target.perform(action, with: menuItem)

        #expect(fixture.pressCount(of: identifier) == 1, "\(action) to \(type(of: target)) pressed the button \(fixture.pressCount(of: identifier)) times")
    }

    /// A class name repeated until the text is at least `width` wide in `font`.
    private static func text(atLeast width: CGFloat, wideIn font: NSFont) -> String {
        var text = ""
        while Self.width(of: text, in: font) < width {
            text += "NSToolbarItemViewer "
        }
        return text
    }

    private static func width(of text: String, in font: NSFont) -> CGFloat {
        NSAttributedString(string: text, attributes: [.font: font]).size().width
    }
}

// MARK: - Fixture

extension TitleToolbarItemOverflowTests {
    /// The title item, a flexible space and six buttons in an 800-point window outside every
    /// display: room for every button and a short title, not for text wider than the window.
    @MainActor
    final class Fixture: NSObject, NSToolbarDelegate {
        static let titleItemIdentifier = NSToolbarItem.Identifier("title")

        static let buttonItemIdentifiers = (1 ... 6).map { NSToolbarItem.Identifier("button\($0)") }

        static let windowWidth: CGFloat = 800

        let window: NSWindow
        let toolbar = NSToolbar()
        let titleItem = TitleToolbarItem(itemIdentifier: Fixture.titleItemIdentifier)

        /// The buttons that get `NSToolbarItem.VisibilityPriority.high`, as the classic toolbar's
        /// runtime source pop-up does.
        private let highPriorityButtonIdentifiers: Set<NSToolbarItem.Identifier>

        /// Each button's target, which counts the button's presses.
        private var buttonPressCounters: [NSToolbarItem.Identifier: ButtonPressCounter] = [:]

        init(prefersWholeText: Bool = false, highPriorityButtonIdentifiers: Set<NSToolbarItem.Identifier> = []) {
            self.highPriorityButtonIdentifiers = highPriorityButtonIdentifiers
            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: Self.windowWidth, height: 400),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            super.init()

            titleItem.prefersWholeText = prefersWholeText
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false

            window.isReleasedWhenClosed = false
            window.titleVisibility = .hidden
            window.toolbarStyle = .unified
            window.toolbar = toolbar
            window.orderFrontRegardless()
            layoutAndDisplay()
        }

        func tearDown() {
            window.orderOut(nil)
        }

        func show(title: String, subtitle: String) {
            titleItem.displayTitle = title
            titleItem.displaySubtitle = subtitle
            layoutAndDisplay()
        }

        /// What the window does at the end of a run loop turn.
        func layoutAndDisplay() {
            window.layoutIfNeeded()
            window.displayIfNeeded()
        }

        /// The buttons the toolbar does not show, in toolbar order.
        func buttonIdentifiersInTheOverflowMenu() -> [String] {
            let visibleIdentifiers = Set((toolbar.visibleItems ?? []).map(\.itemIdentifier))
            return Self.buttonItemIdentifiers
                .filter { identifier in !visibleIdentifiers.contains(identifier) }
                .map(\.rawValue)
        }

        /// The labels the title item has on screen, as laid out.
        func shownTitleLabels() -> [NSTextField] {
            guard let titleView = titleItem.view else { return [] }
            return Self.descendants(of: titleView)
                .compactMap { $0 as? NSTextField }
                .filter { label in !label.isHiddenOrHasHiddenAncestor }
        }

        /// The part of the title item that shows the title: the view holding the image and the stack
        /// of labels.
        func titleContentView() -> NSView? {
            shownTitleLabels().first { $0.stringValue == titleItem.displayTitle }?.superview?.superview
        }

        /// Whether the toolbar shows the title item rather than listing it in the overflow menu.
        func isTitleItemOnTheToolbar() -> Bool {
            (toolbar.visibleItems ?? []).contains { $0 === titleItem }
        }

        /// The title item's view in window coordinates; `nil` when it is not in the window.
        func titleItemFrame() -> NSRect? {
            guard let titleView = titleItem.view, titleView.window === window else { return nil }
            return titleView.convert(titleView.bounds, to: nil)
        }

        /// How many times the button of `identifier` has sent its action.
        func pressCount(of identifier: NSToolbarItem.Identifier) -> Int {
            buttonPressCounters[identifier]?.pressCount ?? 0
        }

        /// The empty width between the title item's view and the first button, in window
        /// coordinates; `nil` when either of them is not in the window.
        func gapBetweenTitleAndFirstButton() -> CGFloat? {
            guard let titleView = titleItem.view, titleView.window === window,
                  let firstButton = toolbar.items.first(where: { $0.itemIdentifier == Self.buttonItemIdentifiers[0] })?.view,
                  firstButton.window === window
            else { return nil }
            let titleFrame = titleView.convert(titleView.bounds, to: nil)
            let firstButtonFrame = firstButton.convert(firstButton.bounds, to: nil)
            return firstButtonFrame.minX - titleFrame.maxX
        }

        private static func descendants(of view: NSView) -> [NSView] {
            view.subviews.flatMap { subview in [subview] + descendants(of: subview) }
        }

        // MARK: - NSToolbarDelegate

        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            [Self.titleItemIdentifier, .flexibleSpace] + Self.buttonItemIdentifiers
        }

        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            toolbarDefaultItemIdentifiers(toolbar)
        }

        func toolbar(
            _ toolbar: NSToolbar,
            itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
            willBeInsertedIntoToolbar flag: Bool
        ) -> NSToolbarItem? {
            if itemIdentifier == Self.titleItemIdentifier {
                return titleItem
            }
            let buttonItem = NSToolbarItem(itemIdentifier: itemIdentifier)
            buttonItem.label = itemIdentifier.rawValue
            if highPriorityButtonIdentifiers.contains(itemIdentifier) {
                buttonItem.visibilityPriority = .high
            }
            // The target is set on the button, as the main window's bindings set theirs, not on the item.
            let pressCounter = ButtonPressCounter()
            buttonPressCounters[itemIdentifier] = pressCounter
            let button = NSButton(title: "", target: pressCounter, action: #selector(ButtonPressCounter.buttonPressed(_:)))
            button.image = NSImage(systemSymbolName: "square", accessibilityDescription: nil)
            button.bezelStyle = .toolbar
            buttonItem.view = button
            return buttonItem
        }
    }

    /// A button's target, counting the button's presses.
    final class ButtonPressCounter: NSObject {
        private(set) var pressCount = 0

        @objc func buttonPressed(_ sender: Any?) {
            pressCount += 1
        }
    }
}
