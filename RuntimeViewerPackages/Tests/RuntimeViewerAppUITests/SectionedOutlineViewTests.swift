import AppKit
import QuartzCore
import Testing
import RuntimeViewerUI

/// What `SectionedOutlineView` does for the sidebar's object list: room between the line under the pinned section
/// header and the first object.
///
/// History: the header's row was made 8 points taller to part a section's title from its first object, and the line the
/// scroll pocket draws under the pinned header moved down with the row's bottom edge, 3.5 points above the first
/// object's icon as before. The tests of that change measured the rows and not the line, so they passed. These measure
/// the line.
///
/// The list is bound as the sidebar binds it. That matters: AppKit asks the outline for the headers' row views only
/// because RxAppKit's delegate proxy has none to give for them.
@Suite("SectionedOutlineView", .serialized)
@MainActor
struct SectionedOutlineViewTests {
    private static let sectionRowHeight: CGFloat = 27
    private static let sectionHeaderHeight: CGFloat = 22

    /// AppKit's own behavior, which the class works around. A failure here means AppKit changed.
    @available(macOS 27.0, *)
    @Test("the line under a pinned header as tall as its row lies against the first object's row")
    func lineUnderFullHeightHeaderLiesAgainstTheFirstObject() throws {
        let fixture = PinnedHeaderFixture(sectionHeaderHeight: nil)
        defer { fixture.tearDown() }

        let lineFrame = try #require(fixture.pinnedHeaderLineFrame())
        #expect(abs(fixture.frameInScrollView(ofRow: 1).minY - lineFrame.maxY) <= 0.5)
    }

    @available(macOS 27.0, *)
    @Test("the line under a pinned header leaves the rest of the header's row clear above the first object")
    func lineUnderPinnedHeaderLeavesRoomAboveTheFirstObject() throws {
        let fixture = PinnedHeaderFixture(sectionHeaderHeight: Self.sectionHeaderHeight)
        defer { fixture.tearDown() }

        let lineFrame = try #require(fixture.pinnedHeaderLineFrame())
        let room = fixture.frameInScrollView(ofRow: 1).minY - lineFrame.maxY
        #expect(abs(room - (Self.sectionRowHeight - Self.sectionHeaderHeight)) <= 0.5)

        // Pinned, not merely in its place at the top of the list.
        fixture.scroll(toDistance: 300)
        #expect(fixture.pinnedHeaderLineFrame() == lineFrame)
    }

    @Test("a header keeps its height through layouts, reloads and pinning, at the top of its row")
    func headerKeepsItsHeightAtTheTopOfItsRow() throws {
        let fixture = PinnedHeaderFixture(sectionHeaderHeight: Self.sectionHeaderHeight)
        defer { fixture.tearDown() }
        let fullHeightFixture = PinnedHeaderFixture(sectionHeaderHeight: nil)
        defer { fullHeightFixture.tearDown() }

        let secondHeaderRow = fixture.rowOfSecondHeader
        let distanceShowingSecondHeader = fixture.outlineView.rect(ofRow: secondHeaderRow).minY - 200
        fullHeightFixture.scroll(toDistance: distanceShowingSecondHeader)
        let fullHeightHeader = try #require(fullHeightFixture.outlineView.rowView(atRow: secondHeaderRow, makeIfNecessary: false))
        let fullHeightHeaderCell = try #require(fullHeightHeader.view(atColumn: 0) as? NSView)
        #expect(fullHeightHeader.frame.height == Self.sectionRowHeight)

        for _ in 0 ..< 3 {
            fixture.scroll(toDistance: 0)
            #expect(fixture.pinnedHeader?.frame.height == Self.sectionHeaderHeight)

            fixture.scroll(toDistance: distanceShowingSecondHeader)
            fixture.republishSections()
            let header = try #require(fixture.outlineView.rowView(atRow: secondHeaderRow, makeIfNecessary: false))
            let headerCell = try #require(header.view(atColumn: 0) as? NSView)
            #expect(header.frame.height == Self.sectionHeaderHeight)
            #expect(header.frame.minY == fixture.outlineView.rect(ofRow: secondHeaderRow).minY)
            #expect(headerCell.frame.minY == fullHeightHeaderCell.frame.minY)

            let object = try #require(fixture.outlineView.rowView(atRow: secondHeaderRow + 1, makeIfNecessary: false))
            #expect(object.frame == fixture.outlineView.rect(ofRow: secondHeaderRow + 1))
        }
    }

    @Test("a click just under a pinned header reaches the object there")
    func clickUnderPinnedHeaderReachesTheObjectThere() throws {
        let fixture = PinnedHeaderFixture(sectionHeaderHeight: Self.sectionHeaderHeight)
        defer { fixture.tearDown() }
        fixture.scroll(toDistance: 300)

        let pinnedHeader = try #require(fixture.pinnedHeader)
        let headerFrame = fixture.scrollView.convert(pinnedHeader.bounds, from: pinnedHeader)
        #expect(fixture.rowView(at: NSPoint(x: 60, y: headerFrame.maxY - 2)) === pinnedHeader)
        let rowViewUnderHeader = try #require(fixture.rowView(at: NSPoint(x: 60, y: headerFrame.maxY + 2)))
        #expect(rowViewUnderHeader !== pinnedHeader)
        #expect(fixture.outlineView.item(atRow: fixture.outlineView.row(for: rowViewUnderHeader)) is StatefulOutlineViewRowGeometryTests.Node)
    }

    @Test("the next header takes over from the pinned one, and gives way again on the way back")
    func nextHeaderTakesOver() {
        let fixture = PinnedHeaderFixture(sectionHeaderHeight: Self.sectionHeaderHeight)
        defer { fixture.tearDown() }
        let distanceOfSecondHeader = fixture.outlineView.rect(ofRow: fixture.rowOfSecondHeader).minY

        fixture.scroll(toDistance: distanceOfSecondHeader - 100)
        #expect(fixture.pinnedHeaderTitle == "Section 0")
        fixture.scroll(toDistance: distanceOfSecondHeader)
        #expect(fixture.pinnedHeaderTitle == "Section 1")
        fixture.scroll(toDistance: distanceOfSecondHeader - 100)
        #expect(fixture.pinnedHeaderTitle == "Section 0")
    }
}

// MARK: - Fixture

extension SectionedOutlineViewTests {
    /// The row geometry suite's list with the sidebar's 27-point section rows, under a bar as a sidebar page's list is.
    @MainActor
    struct PinnedHeaderFixture {
        private let listFixture: StatefulOutlineViewRowGeometryTests.Fixture

        var scrollView: NSScrollView { listFixture.scrollView }
        var outlineView: SectionedOutlineView { listFixture.outlineView }

        init(sectionHeaderHeight: CGFloat?) {
            listFixture = StatefulOutlineViewRowGeometryTests.Fixture(
                sectionHeaderHeight: SectionedOutlineViewTests.sectionRowHeight,
                sectionHeaderViewHeight: sectionHeaderHeight,
                topBarDepth: 36
            )
            scroll(toDistance: 0)
        }

        func tearDown() {
            listFixture.tearDown()
        }

        func republishSections() {
            listFixture.republishSections()
            settle()
        }

        /// Scrolls the list `distance` points down from its top.
        func scroll(toDistance distance: CGFloat) {
            listFixture.scroll(toOriginY: distance - scrollView.contentView.contentInsets.top)
            settle()
        }

        /// The end of a run loop turn, with the Core Animation commit in which AppKit updates the pocket's layers.
        private func settle() {
            listFixture.layoutAndDisplay()
            CATransaction.flush()
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }

        /// The first section is followed by the second one's header: none of its objects has nested types.
        var rowOfSecondHeader: Int { listFixture.sections[0].nodes.count + 1 }

        /// The header over the list: AppKit moves its row view out of the outline while it is pinned.
        var pinnedHeader: NSTableRowView? {
            scrollView.subviews.lazy.flatMap(\.subviews).compactMap { $0 as? NSTableRowView }.first
        }

        var pinnedHeaderTitle: String? {
            (pinnedHeader?.view(atColumn: 0) as? StatefulOutlineViewRowGeometryTests.TitleCellView)?.titleLabel.stringValue
        }

        /// The line under the pinned header, by the names AppKit 27.2 gives the pocket's layers.
        func pinnedHeaderLineFrame() -> CGRect? {
            guard let scrollViewLayer = scrollView.layer,
                  let pocketLayers = scrollView.box.scrollPocket(on: .top)?.layer?.sublayers?.first(where: { $0.name == "v8" }),
                  let lineLayer = pocketLayers.sublayers?.first(where: { $0.name == "Separator" }),
                  lineLayer.opacity > 0
            else { return nil }
            return lineLayer.convert(lineLayer.bounds, to: scrollViewLayer)
        }

        func frameInScrollView(ofRow row: Int) -> CGRect {
            scrollView.convert(outlineView.rect(ofRow: row), from: outlineView)
        }

        /// The row view a click at `point`, in the scroll view's coordinates, goes to.
        func rowView(at point: NSPoint) -> NSTableRowView? {
            guard let superview = scrollView.superview else { return nil }
            var view = scrollView.hitTest(scrollView.convert(point, to: superview))
            while let currentView = view, !(currentView is NSTableRowView) {
                view = currentView.superview
            }
            return view as? NSTableRowView
        }
    }
}
