import AppKit
import Foundation
@testable import IDEKit
import Testing
@testable import RuntimeViewerUI

/// Regression suite for a long toolbar title pushing the toolbar's centered item aside.
///
/// History: when a toolbar section has a centered item, NSToolbar lays the section out in three groups —
/// the items before the centered item, the item itself and the items after it — and shares the room
/// they leave among the three, each group up to the widest it can be
/// (`-[NSBarLayout _centerRectGivenItems:leadingItems:trailingItems:inRect:]`, the same on macOS 27.0 and
/// 27.2). The centered item stays midway between the sidebar and the inspector only while the group
/// before it ends short of where it would start; past that it slides towards the items after it. The
/// title's widest was the width of its text, so a long title or subtitle took all of that room, and the
/// runtime source picker — Xcode 26's activity capsule in the other style — was pushed against the
/// buttons after it. Background:
/// `Documentations/ResolvedIssues/2026-11-05-long-toolbar-title-pushed-the-centered-item-aside.md`.
///
/// That still holds in Xcode 27's style. In Xcode 26's the main window's title keeps its text whole
/// instead (`TitleToolbarItem.prefersWholeText`): a long title narrows the activity capsule and moves it
/// aside, down to the capsule's narrowest, then moves the buttons into the overflow menu, and is cut
/// short only when it is wider than the room left with every button gone. Background:
/// `Documentations/ResolvedIssues/2026-12-08-toolbar-title-squeezed-to-an-ellipsis.md`.
///
/// The fixture is shaped like the main window: a sidebar, the content and an inspector, and above the
/// content the navigation control, the title, a flexible space, the centered item, a flexible space and
/// four buttons, in a unified toolbar.
@Suite("ToolbarCenteredItem", .serialized)
@MainActor
struct ToolbarCenteredItemTests {
    /// The two toolbar styles that center an item.
    enum Style: CaseIterable, Sendable, CustomTestStringConvertible {
        /// Xcode 27's: the title with its activity ring, and the runtime source picker in the middle at
        /// its own width.
        case windowTitle

        /// Xcode 26's: the plain title, which keeps its text whole, and the activity capsule in the middle
        /// at 40 % of the toolbar.
        case activityCapsule

        var testDescription: String {
            switch self {
            case .windowTitle: "Xcode 27's style"
            case .activityCapsule: "Xcode 26's style"
            }
        }
    }

    /// Which of the two labels carries the text wider than the window.
    enum LongLabel: CaseIterable, Sendable {
        case title
        case subtitle
    }

    private static let textWiderThanTheWindow = String(repeating: "__C.UITextFormattingViewControllerTextAlignment ", count: 12)

    private static let shortTitle = "UIKitCore"

    private static let shortSubtitle = "UIView"

    private static func texts(withLong longLabel: LongLabel) -> (title: String, subtitle: String) {
        (
            title: longLabel == .title ? textWiderThanTheWindow : shortTitle,
            subtitle: longLabel == .subtitle ? textWiderThanTheWindow : shortSubtitle
        )
    }

    @Test("with a short title the centered item sits midway between the sidebar and the inspector", arguments: Style.allCases)
    func shortTitleLeavesTheCenteredItemInTheMiddle(style: Style) throws {
        let fixture = Fixture(style: style)
        defer { fixture.tearDown() }

        fixture.show(title: Self.shortTitle, subtitle: Self.shortSubtitle)

        let centeredItemFrame = try #require(fixture.centeredItemFrame())
        let middleX = fixture.middleBetweenTheSidebarAndTheInspector()
        #expect(
            abs(centeredItemFrame.midX - middleX) <= 1.5,
            "the centered item's middle is at \(centeredItemFrame.midX) pt, midway between the panes' edges is \(middleX) pt"
        )
    }

    @Test(
        "in Xcode 27's style a long title or subtitle leaves the centered item where a short one does and is cut short before it",
        arguments: [Style.windowTitle], LongLabel.allCases
    )
    func longLabelLeavesTheCenteredItemInPlace(style: Style, longLabel: LongLabel) throws {
        let fixture = Fixture(style: style)
        defer { fixture.tearDown() }

        fixture.show(title: Self.shortTitle, subtitle: Self.shortSubtitle)
        let shortTitleFrame = try #require(fixture.centeredItemFrame())

        let texts = Self.texts(withLong: longLabel)
        fixture.show(title: texts.title, subtitle: texts.subtitle)
        let longTitleFrame = try #require(fixture.centeredItemFrame())

        #expect(
            abs(longTitleFrame.midX - shortTitleFrame.midX) <= 0.5,
            "the centered item's middle moved from \(shortTitleFrame.midX) pt to \(longTitleFrame.midX) pt"
        )
        #expect(
            abs(longTitleFrame.width - shortTitleFrame.width) <= 0.5,
            "the centered item went from \(shortTitleFrame.width) pt to \(longTitleFrame.width) pt wide"
        )

        let longTextLabel = try #require(fixture.shownTitleLabels().first { $0.stringValue == Self.textWiderThanTheWindow })
        #expect(
            longTextLabel.frame.width < longTextLabel.intrinsicContentSize.width,
            "not cut short: \(longTextLabel.frame.width) pt shown of \(longTextLabel.intrinsicContentSize.width) pt"
        )
        let titleContentFrame = try #require(fixture.titleContentFrame())
        #expect(
            titleContentFrame.maxX <= longTitleFrame.minX,
            "the title runs to \(titleContentFrame.maxX) pt, past the centered item's leading edge at \(longTitleFrame.minX) pt"
        )
    }

    @Test("a click between the title and the centered item goes to neither of them", arguments: Style.allCases)
    func clickBetweenTheTitleAndTheCenteredItemMissesBoth(style: Style) throws {
        let fixture = Fixture(style: style)
        defer { fixture.tearDown() }

        fixture.show(title: Self.shortTitle, subtitle: Self.shortSubtitle)

        let titleContentFrame = try #require(fixture.titleContentFrame())
        let centeredItemFrame = try #require(fixture.centeredItemFrame())
        try #require(
            centeredItemFrame.minX - titleContentFrame.maxX > 20,
            "only \(centeredItemFrame.minX - titleContentFrame.maxX) pt between the title and the centered item"
        )
        let point = NSPoint(x: (titleContentFrame.maxX + centeredItemFrame.minX) / 2, y: titleContentFrame.midY)
        let hitView = fixture.hitView(atWindowPoint: point)
        let titleItemView = try #require(fixture.titleItem.view)

        let hitViewDescription = hitView.map { "\(type(of: $0))" } ?? "nothing"
        #expect(hitView.map { !$0.isDescendant(of: titleItemView) } ?? true, "the click hit \(hitViewDescription), in the title item")
        #expect(hitView.map { !$0.isDescendant(of: fixture.centeredItemView) } ?? true, "the click hit \(hitViewDescription), in the centered item")
    }

    @Test("in Xcode 26's style a title wider than the room beside the capsule is shown whole, and the capsule narrows for it")
    func titleWiderThanTheRoomBesideTheCapsuleNarrowsIt() throws {
        let fixture = Fixture(style: .activityCapsule)
        defer { fixture.tearDown() }

        let shortTitleRoom = try fixture.measureShortTitleRoom()
        // 60 points more than the room beside the capsule at its share of the toolbar: far less than the
        // capsule can give up.
        let longTitle = Self.text(atLeast: shortTitleRoom.besideTheCenteredItem + 60, wideIn: shortTitleRoom.titleFont)

        fixture.show(title: longTitle, subtitle: Self.shortSubtitle)

        #expect(fixture.buttonIdentifiersInTheOverflowMenu().isEmpty, "the capsule had room to give, yet buttons went into the overflow menu")
        let titleLabel = try #require(fixture.shownTitleLabels().first { $0.stringValue == longTitle })
        #expect(
            titleLabel.frame.width >= titleLabel.intrinsicContentSize.width - 0.5,
            "cut short: \(titleLabel.frame.width) pt shown of \(titleLabel.intrinsicContentSize.width) pt"
        )
        let capsuleFrame = try #require(fixture.centeredItemFrame())
        #expect(
            capsuleFrame.width < shortTitleRoom.centeredItemFrame.width - 0.5,
            "the capsule stayed \(capsuleFrame.width) pt wide beside a longer title"
        )
        #expect(capsuleFrame.width >= ToolbarActivityView.minimumWidth - 0.5, "the capsule is \(capsuleFrame.width) pt wide")
        let titleContentFrame = try #require(fixture.titleContentFrame())
        #expect(
            titleContentFrame.maxX <= capsuleFrame.minX,
            "the title runs to \(titleContentFrame.maxX) pt, past the capsule's leading edge at \(capsuleFrame.minX) pt"
        )
    }

    @Test("in Xcode 26's style a title too wide for the capsule at its narrowest is shown whole, with buttons in the overflow menu")
    func titleTooWideForTheNarrowestCapsuleMovesButtonsAway() throws {
        let fixture = Fixture(style: .activityCapsule)
        defer { fixture.tearDown() }

        let shortTitleRoom = try fixture.measureShortTitleRoom()
        // Wider than all the room the title could have with the capsule at its narrowest and every button
        // still there, by less than the buttons take.
        let roomBesideTheNarrowestCapsule = shortTitleRoom.besideTheCenteredItem
            + (shortTitleRoom.centeredItemFrame.width - ToolbarActivityView.minimumWidth)
            + shortTitleRoom.afterTheCenteredItem
        let longTitle = Self.text(atLeast: roomBesideTheNarrowestCapsule + 20, wideIn: shortTitleRoom.titleFont)
        try #require(
            Self.width(of: longTitle, in: shortTitleRoom.titleFont) < roomBesideTheNarrowestCapsule + 100,
            "the title is too wide to be shown whole"
        )

        fixture.show(title: longTitle, subtitle: Self.shortSubtitle)

        #expect(!fixture.buttonIdentifiersInTheOverflowMenu().isEmpty, "every button stayed beside a title wider than the room they leave")
        #expect(fixture.isTitleItemOnTheToolbar(), "the title went into the overflow menu")
        let titleLabel = try #require(fixture.shownTitleLabels().first { $0.stringValue == longTitle })
        #expect(
            titleLabel.frame.width >= titleLabel.intrinsicContentSize.width - 0.5,
            "cut short: \(titleLabel.frame.width) pt shown of \(titleLabel.intrinsicContentSize.width) pt"
        )
        let capsuleFrame = try #require(fixture.centeredItemFrame(), "the capsule went into the overflow menu")
        #expect(
            abs(capsuleFrame.width - ToolbarActivityView.minimumWidth) <= 1,
            "the capsule is \(capsuleFrame.width) pt wide, not at its narrowest"
        )
    }

    @Test("in Xcode 26's style a title or subtitle wider than the window is cut short beside the capsule, with every button in the overflow menu", arguments: LongLabel.allCases)
    func textWiderThanTheWindowIsCutShortBesideTheCapsule(longLabel: LongLabel) throws {
        let fixture = Fixture(style: .activityCapsule)
        defer { fixture.tearDown() }

        let texts = Self.texts(withLong: longLabel)
        fixture.show(title: texts.title, subtitle: texts.subtitle)

        #expect(fixture.isTitleItemOnTheToolbar(), "the title went into the overflow menu")
        #expect(
            fixture.buttonIdentifiersInTheOverflowMenu() == Fixture.buttonItemIdentifiers.map(\.rawValue),
            "in the overflow menu: \(fixture.buttonIdentifiersInTheOverflowMenu())"
        )
        let capsuleFrame = try #require(fixture.centeredItemFrame(), "the capsule went into the overflow menu")
        let longTextLabel = try #require(fixture.shownTitleLabels().first { $0.stringValue == Self.textWiderThanTheWindow })
        #expect(
            longTextLabel.frame.width > 0 && longTextLabel.frame.width < longTextLabel.intrinsicContentSize.width,
            "\(longTextLabel.frame.width) pt shown of \(longTextLabel.intrinsicContentSize.width) pt"
        )
        let titleContentFrame = try #require(fixture.titleContentFrame())
        #expect(titleContentFrame.height > 0, "the title is laid out \(titleContentFrame.height) pt high")
        #expect(
            titleContentFrame.maxX <= capsuleFrame.minX,
            "the title runs to \(titleContentFrame.maxX) pt, past the capsule's leading edge at \(capsuleFrame.minX) pt"
        )
    }

    /// A class name repeated until the text is at least `width` wide in `font`.
    private static func text(atLeast width: CGFloat, wideIn font: NSFont) -> String {
        var text = ""
        while Self.width(of: text, in: font) < width {
            text += "UITextFormattingViewController "
        }
        return text
    }

    private static func width(of text: String, in font: NSFont) -> CGFloat {
        NSAttributedString(string: text, attributes: [.font: font]).size().width
    }

    /// Before macOS 26 the capsule draws a textured button behind it. Pinned to the capsule's edges, the
    /// button's content hugging (250) outweighed the toolbar's pull when it measures an item's widest
    /// (200), so the capsule's widest was its 160-point minimum, the 40 % never applied, and the runtime
    /// source picker in it was cut down to "My M" on macOS 15.
    @Test("the activity capsule takes its share of the toolbar before macOS 26's design as from it")
    func activityCapsuleBeforeTheGlassDesignIsAsWideAsWithIt() throws {
        let glassFixture = Fixture(style: .activityCapsule, capsuleUsesGlassDesign: true)
        defer { glassFixture.tearDown() }
        let legacyFixture = Fixture(style: .activityCapsule, capsuleUsesGlassDesign: false)
        defer { legacyFixture.tearDown() }

        glassFixture.show(title: Self.shortTitle, subtitle: Self.shortSubtitle)
        legacyFixture.show(title: Self.shortTitle, subtitle: Self.shortSubtitle)

        let glassFrame = try #require(glassFixture.centeredItemFrame())
        let legacyFrame = try #require(legacyFixture.centeredItemFrame())
        #expect(
            glassFrame.width > ToolbarActivityView.minimumWidth,
            "the capsule is \(glassFrame.width) pt wide with the glass design, no wider than its minimum"
        )
        #expect(
            abs(legacyFrame.width - glassFrame.width) <= 0.5,
            "the capsule is \(legacyFrame.width) pt wide before the glass design, \(glassFrame.width) pt with it"
        )
    }
}

// MARK: - Fixture

extension ToolbarCenteredItemTests {
    /// A 1400-point window outside every display with a 200-point sidebar and a 200-point inspector,
    /// whose toolbar holds the middle of the main window's toolbar above the content: room for every
    /// item and a short title beside the centered item at the width it wants, not for text wider than
    /// the window.
    @MainActor
    final class Fixture: NSObject, NSToolbarDelegate {
        static let navigationItemIdentifier = NSToolbarItem.Identifier("navigation")

        static let titleItemIdentifier = NSToolbarItem.Identifier("title")

        static let centeredItemIdentifier = NSToolbarItem.Identifier("centered")

        static let buttonItemIdentifiers = (1 ... 4).map { NSToolbarItem.Identifier("button\($0)") }

        static let windowWidth: CGFloat = 1400

        static let windowHeight: CGFloat = 600

        static let sidebarWidth: CGFloat = 200

        static let inspectorWidth: CGFloat = 200

        /// The capsule's share of the toolbar's width, as `MainToolbarController` sets it.
        static let activityCapsuleWidthRatio: CGFloat = 0.4

        static let sourceTitle = "My Mac (Mac Catalyst)"

        let window: NSWindow

        let toolbar = NSToolbar()

        let splitViewController = NSSplitViewController()

        let titleItem: TitleToolbarItem

        let centeredItemView: NSView

        var splitView: NSSplitView { splitViewController.splitView }

        /// - Parameter capsuleUsesGlassDesign: In Xcode 26's style, whether the capsule takes the macOS 26
        ///   design or the one before it, whatever system the test runs on.
        init(style: Style, capsuleUsesGlassDesign: Bool = ToolbarMetrics.usesGlassToolbarMetrics) {
            switch style {
            case .windowTitle:
                titleItem = TitleToolbarItem(itemIdentifier: Self.titleItemIdentifier, showsActivity: true)
                let pickerView = ToolbarPopoverPickerToolbarView()
                pickerView.picker.title = Self.sourceTitle
                centeredItemView = pickerView
            case .activityCapsule:
                // As `MainToolbarController` makes the title of this style.
                let wholeTextTitleItem = TitleToolbarItem(itemIdentifier: Self.titleItemIdentifier)
                wholeTextTitleItem.prefersWholeText = true
                titleItem = wholeTextTitleItem
                let activityView = ToolbarActivityView(showsLeadingPicker: true, usesGlassDesign: capsuleUsesGlassDesign)
                activityView.leadingPicker?.title = Self.sourceTitle
                centeredItemView = activityView
            }
            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: Self.windowWidth, height: Self.windowHeight),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            super.init()

            let sidebarItem = NSSplitViewItem(sidebarWithViewController: Self.makePaneViewController())
            sidebarItem.minimumThickness = Self.sidebarWidth
            sidebarItem.holdingPriority = NSLayoutConstraint.Priority(261)
            let contentItem = NSSplitViewItem(viewController: Self.makePaneViewController())
            contentItem.holdingPriority = NSLayoutConstraint.Priority(250)
            let inspectorItem = NSSplitViewItem(inspectorWithViewController: Self.makePaneViewController())
            inspectorItem.minimumThickness = Self.inspectorWidth
            inspectorItem.holdingPriority = NSLayoutConstraint.Priority(261)
            splitViewController.splitViewItems = [sidebarItem, contentItem, inspectorItem]

            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            toolbar.centeredItemIdentifiers = [Self.centeredItemIdentifier]
            if style == .activityCapsule {
                // Before the toolbar goes into the window, as `MainToolbarController` sets it.
                toolbar.box.preferredCenteredItemWidthRatio = Self.activityCapsuleWidthRatio
            }

            window.isReleasedWhenClosed = false
            window.titleVisibility = .hidden
            window.toolbarStyle = .unified
            // The window takes its content view controller's view's size, so that view needs one first.
            splitViewController.view.frame = NSRect(x: 0, y: 0, width: Self.windowWidth, height: Self.windowHeight)
            window.contentViewController = splitViewController
            window.toolbar = toolbar
            window.orderFrontRegardless()
            layoutAndDisplay()

            splitView.setPosition(Self.sidebarWidth, ofDividerAt: 0)
            splitView.setPosition(splitView.bounds.width - Self.inspectorWidth - splitView.dividerThickness, ofDividerAt: 1)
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

        /// The centered item's view in window coordinates; `nil` when it is not in the window.
        func centeredItemFrame() -> NSRect? {
            guard centeredItemView.window === window else { return nil }
            return centeredItemView.convert(centeredItemView.bounds, to: nil)
        }

        /// The room the title has with a short title and subtitle on show, measured in window coordinates.
        struct ShortTitleRoom {
            /// The centered item's view.
            let centeredItemFrame: NSRect

            /// From where the title's text starts to the centered item's leading edge.
            let besideTheCenteredItem: CGFloat

            /// From the centered item's trailing edge to the first button's leading edge.
            let afterTheCenteredItem: CGFloat

            /// The title's font with a subtitle on show.
            let titleFont: NSFont
        }

        /// Shows the short title and subtitle and measures the room around them.
        func measureShortTitleRoom() throws -> ShortTitleRoom {
            show(title: ToolbarCenteredItemTests.shortTitle, subtitle: ToolbarCenteredItemTests.shortSubtitle)
            let centeredItemFrame = try #require(centeredItemFrame())
            let titleLabel = try #require(shownTitleLabels().first { $0.stringValue == ToolbarCenteredItemTests.shortTitle })
            let titleFont = try #require(titleLabel.font)
            let titleTextStart = titleLabel.convert(titleLabel.bounds, to: nil).minX
            let firstButtonFrame = try #require(buttonFrame(of: Self.buttonItemIdentifiers[0]))
            return ShortTitleRoom(
                centeredItemFrame: centeredItemFrame,
                besideTheCenteredItem: centeredItemFrame.minX - titleTextStart,
                afterTheCenteredItem: firstButtonFrame.minX - centeredItemFrame.maxX,
                titleFont: titleFont
            )
        }

        /// The view of the button of `identifier` in window coordinates; `nil` when it is not in the window.
        func buttonFrame(of identifier: NSToolbarItem.Identifier) -> NSRect? {
            guard let buttonView = toolbar.items.first(where: { $0.itemIdentifier == identifier })?.view,
                  buttonView.window === window
            else { return nil }
            return buttonView.convert(buttonView.bounds, to: nil)
        }

        /// The buttons the toolbar does not show, in toolbar order.
        func buttonIdentifiersInTheOverflowMenu() -> [String] {
            let visibleIdentifiers = Set((toolbar.visibleItems ?? []).map(\.itemIdentifier))
            return Self.buttonItemIdentifiers
                .filter { identifier in !visibleIdentifiers.contains(identifier) }
                .map(\.rawValue)
        }

        /// Whether the toolbar shows the title item rather than listing it in the overflow menu.
        func isTitleItemOnTheToolbar() -> Bool {
            (toolbar.visibleItems ?? []).contains { $0 === titleItem }
        }

        /// Midway between the sidebar's trailing edge and the inspector's leading edge, in window
        /// coordinates.
        func middleBetweenTheSidebarAndTheInspector() -> CGFloat {
            let sidebarView = splitView.arrangedSubviews[0]
            let inspectorView = splitView.arrangedSubviews[2]
            let sidebarEnd = splitView.convert(NSPoint(x: sidebarView.frame.maxX, y: 0), to: nil).x
            let inspectorStart = splitView.convert(NSPoint(x: inspectorView.frame.minX, y: 0), to: nil).x
            return (sidebarEnd + inspectorStart) / 2
        }

        /// The labels the title item has on screen, as laid out.
        func shownTitleLabels() -> [NSTextField] {
            guard let titleView = titleItem.view else { return [] }
            return Self.descendants(of: titleView)
                .compactMap { $0 as? NSTextField }
                .filter { label in !label.isHiddenOrHasHiddenAncestor }
        }

        /// The part of the title item that shows the title — the view holding the icon slot and the
        /// stack of labels — in window coordinates; `nil` when it is not in the window. Found from the
        /// title's label, since the activity ring holds a label of its own.
        func titleContentFrame() -> NSRect? {
            guard let label = shownTitleLabels().first(where: { $0.stringValue == titleItem.displayTitle }),
                  let contentView = label.superview?.superview,
                  contentView.window === window
            else { return nil }
            return contentView.convert(contentView.bounds, to: nil)
        }

        /// The view a click at `point` reaches, as the window finds it.
        func hitView(atWindowPoint point: NSPoint) -> NSView? {
            guard let frameView = window.contentView?.superview else { return nil }
            return frameView.hitTest(point)
        }

        private static func makePaneViewController() -> NSViewController {
            let viewController = NSViewController()
            viewController.view = NSView()
            return viewController
        }

        private static func descendants(of view: NSView) -> [NSView] {
            view.subviews.flatMap { subview in [subview] + descendants(of: subview) }
        }

        // MARK: - NSToolbarDelegate

        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            [
                .sidebarTrackingSeparator,
                Self.navigationItemIdentifier,
                Self.titleItemIdentifier,
                .flexibleSpace,
                Self.centeredItemIdentifier,
                .flexibleSpace,
            ] + Self.buttonItemIdentifiers + [
                .inspectorTrackingSeparator,
            ]
        }

        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            toolbarDefaultItemIdentifiers(toolbar)
        }

        func toolbar(
            _ toolbar: NSToolbar,
            itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
            willBeInsertedIntoToolbar flag: Bool
        ) -> NSToolbarItem? {
            switch itemIdentifier {
            case Self.titleItemIdentifier:
                return titleItem
            case Self.navigationItemIdentifier:
                let navigationItem = NSToolbarItem(itemIdentifier: itemIdentifier)
                navigationItem.isNavigational = true
                let segmentedControl = NSSegmentedControl()
                segmentedControl.segmentCount = 2
                segmentedControl.trackingMode = .momentary
                segmentedControl.setImage(NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: nil), forSegment: 0)
                segmentedControl.setImage(NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: nil), forSegment: 1)
                navigationItem.view = segmentedControl
                return navigationItem
            case Self.centeredItemIdentifier:
                let centeredItem = NSToolbarItem(itemIdentifier: itemIdentifier)
                centeredItem.label = "Centered"
                centeredItem.visibilityPriority = .high
                centeredItem.view = centeredItemView
                return centeredItem
            case let identifier where Self.buttonItemIdentifiers.contains(identifier):
                let buttonItem = NSToolbarItem(itemIdentifier: identifier)
                buttonItem.label = identifier.rawValue
                let button = NSButton(title: "", target: nil, action: nil)
                button.image = NSImage(systemSymbolName: "square", accessibilityDescription: nil)
                button.bezelStyle = .toolbar
                buttonItem.view = button
                return buttonItem
            default:
                return nil
            }
        }
    }
}
