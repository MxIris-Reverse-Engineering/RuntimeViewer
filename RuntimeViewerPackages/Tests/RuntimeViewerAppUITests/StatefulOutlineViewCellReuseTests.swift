import AppKit
import Foundation
import Testing
import RuntimeViewerUI

/// `StatefulOutlineView.reloadData()` hands the cells on screen to the reloaded rows.
///
/// AppKit's `reloadData()` throws the cells on screen away and makes a new one for every row the
/// next layout shows — 37 new cells, each laid out four or five times, on every keystroke in the
/// sidebar's filter field, which was most of a keystroke's 40 to 75 ms. `StatefulOutlineView`
/// takes the cells off their rows before the reload and hands them out again from
/// `makeView(withIdentifier:owner:)`, which every list reaches through `box.makeView(ofClass:)`.
/// Proposal `sidebar-outline-refresh-performance`.
@Suite("StatefulOutlineViewCellReuse", .serialized)
@MainActor
struct StatefulOutlineViewCellReuseTests {
    @Test("a reload hands the cells on screen to the reloaded rows")
    func reloadDataHandsTheCellsOnScreenToTheReloadedRows() throws {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }
        let cellsBeforeReload = Set(fixture.cellViewsOnScreen().map(ObjectIdentifier.init))
        try #require(cellsBeforeReload.count > 10)

        fixture.creationCounter.reset()
        fixture.replaceItems(with: Fixture.makeItems(count: 200, prefix: "Second"))

        #expect(fixture.creationCounter.createdCellCount == 0, "the reload made \(fixture.creationCounter.createdCellCount) new cells")
        let cellsAfterReload = Set(fixture.cellViewsOnScreen().map(ObjectIdentifier.init))
        #expect(cellsAfterReload.isSubset(of: cellsBeforeReload))
    }

    /// The flat object list reloads twice in one run loop turn, once through its adapter and once
    /// on `didChangeFiltering`; the second reload finds no cell on screen.
    @Test("two reloads before the next layout still hand the cells on screen to the rows")
    func twoReloadsBeforeTheNextLayoutStillHandTheCellsBack() throws {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }
        try #require(fixture.cellViewsOnScreen().count > 10)

        fixture.creationCounter.reset()
        fixture.replaceItemsWithoutLayout(with: Fixture.makeItems(count: 200, prefix: "Second"))
        fixture.replaceItemsWithoutLayout(with: Fixture.makeItems(count: 200, prefix: "Third"))
        fixture.layoutAndDisplay()

        #expect(fixture.creationCounter.createdCellCount == 0, "the reloads made \(fixture.creationCounter.createdCellCount) new cells")
    }

    @Test("a reused cell shows the row it was handed to")
    func aReusedCellShowsTheRowItWasHandedTo() throws {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }

        fixture.replaceItems(with: Fixture.makeItems(count: 200, prefix: "Second"))

        let mismatches = fixture.visibleRows().compactMap { row -> String? in
            guard let item = fixture.outlineView.item(atRow: row) as? Item,
                  let cellView = fixture.outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? TitleCellView
            else { return "row \(row) has no cell" }
            return cellView.titleLabel.stringValue == item.title ? nil : "row \(row) shows \(cellView.titleLabel.stringValue), not \(item.title)"
        }
        #expect(mismatches.isEmpty, "\(mismatches.prefix(3))")
    }

    @Test("a reused cell is prepared for reuse before it is handed out")
    func aReusedCellIsPreparedForReuseFirst() throws {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }
        let cellsBeforeReload = fixture.cellViewsOnScreen()
        let preparationCountsBeforeReload = cellsBeforeReload.map(\.preparationForReuseCount)

        fixture.replaceItems(with: Fixture.makeItems(count: 200, prefix: "Second"))

        let cellsOnScreenAfterReload = Set(fixture.cellViewsOnScreen().map(ObjectIdentifier.init))
        let unpreparedReusedCells = zip(cellsBeforeReload, preparationCountsBeforeReload).filter { cellView, countBeforeReload in
            cellsOnScreenAfterReload.contains(ObjectIdentifier(cellView)) && cellView.preparationForReuseCount == countBeforeReload
        }
        #expect(unpreparedReusedCells.isEmpty, "\(unpreparedReusedCells.count) reused cells were not prepared for reuse")
    }

    @Test("a reload leaves one cell on each row and none anywhere else", arguments: [200, 5])
    func aReloadLeavesOneCellPerRow(rowCountAfterReload: Int) {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }

        fixture.replaceItems(with: Fixture.makeItems(count: rowCountAfterReload, prefix: "Second"))

        let rowsWithoutOneCell = fixture.rowViewsOnScreen().filter { rowView in
            rowView.subviews.filter { $0 is LabelCellView }.count != 1
        }
        #expect(rowsWithoutOneCell.isEmpty, "\(rowsWithoutOneCell.count) rows have no cell or more than one")
        let cellViewsInTheOutline = fixture.allCellViewsInTheOutline()
        #expect(
            cellViewsInTheOutline.count == fixture.visibleRows().count,
            "\(cellViewsInTheOutline.count) cells in the outline for \(fixture.visibleRows().count) rows on screen"
        )
    }

    @Test("a cell is never handed out under another identifier")
    func aCellIsNeverHandedOutUnderAnotherIdentifier() {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First", subtitledEvery: 3))
        defer { fixture.tearDown() }

        fixture.replaceItems(with: Fixture.makeItems(count: 200, prefix: "Second", subtitledEvery: 2))

        let rowsWithTheWrongCell = fixture.visibleRows().filter { row in
            guard let item = fixture.outlineView.item(atRow: row) as? Item else { return true }
            let cellView = fixture.outlineView.view(atColumn: 0, row: row, makeIfNecessary: false)
            return item.isSubtitled ? !(cellView is SubtitleCellView) : !(cellView is TitleCellView)
        }
        #expect(rowsWithTheWrongCell.isEmpty, "rows \(rowsWithTheWrongCell.prefix(5)) got a cell of the other kind")
    }

    @Test("scrolling still reuses the cells that scroll off")
    func scrollingStillReusesCellsAsBefore() {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }
        let visibleRowCount = fixture.visibleRows().count

        fixture.creationCounter.reset()
        fixture.scroll(toOriginY: fixture.scrollView.contentView.bounds.height * 3)

        #expect(fixture.creationCounter.createdCellCount < visibleRowCount / 2, "a scroll by a page made \(fixture.creationCounter.createdCellCount) new cells for \(visibleRowCount) rows")
    }
}

// MARK: - Fixture

extension StatefulOutlineViewCellReuseTests {
    /// A flat list of `Item`s in a `StatefulOutlineView`, in a window outside every display, bound
    /// by a data source of its own that makes cells the way the app's lists do, through
    /// `box.makeView(ofClass:)`.
    @MainActor
    final class Fixture {
        let window: NSWindow
        let scrollView: NSScrollView
        let outlineView: StatefulOutlineView
        let creationCounter = CreationCounter()

        private let dataSource: DataSource

        init(items: [Item]) {
            let (scrollView, outlineView): (NSScrollView, StatefulOutlineView) = StatefulOutlineView.scrollableSingleColumnOutlineView()
            self.scrollView = scrollView
            self.outlineView = outlineView
            outlineView.rowHeight = 24
            scrollView.frame = NSRect(x: 0, y: 0, width: 300, height: 480)

            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 480),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = scrollView
            window.orderFrontRegardless()

            dataSource = DataSource(items: items, creationCounter: creationCounter)
            outlineView.dataSource = dataSource
            outlineView.delegate = dataSource
            outlineView.reloadData()
            layoutAndDisplay()
        }

        func tearDown() {
            window.orderOut(nil)
        }

        func replaceItems(with items: [Item]) {
            replaceItemsWithoutLayout(with: items)
            layoutAndDisplay()
        }

        func replaceItemsWithoutLayout(with items: [Item]) {
            dataSource.items = items
            outlineView.reloadData()
        }

        func scroll(toOriginY originY: CGFloat) {
            let clipView = scrollView.contentView
            clipView.scroll(to: NSPoint(x: 0, y: originY))
            scrollView.reflectScrolledClipView(clipView)
            layoutAndDisplay()
        }

        /// What the window does at the end of a run loop turn.
        func layoutAndDisplay() {
            outlineView.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        func visibleRows() -> Range<Int> {
            let rows = outlineView.rows(in: outlineView.visibleRect)
            return rows.location ..< rows.location + rows.length
        }

        func rowViewsOnScreen() -> [NSTableRowView] {
            visibleRows().compactMap { outlineView.rowView(atRow: $0, makeIfNecessary: false) }
        }

        func cellViewsOnScreen() -> [TitleCellView] {
            visibleRows().compactMap { outlineView.view(atColumn: 0, row: $0, makeIfNecessary: false) as? TitleCellView }
        }

        /// Every cell anywhere under the outline, whether a row shows it or not.
        func allCellViewsInTheOutline() -> [NSView] {
            var cellViews: [NSView] = []
            var viewsToVisit: [NSView] = outlineView.subviews
            while let view = viewsToVisit.popLast() {
                if view is LabelCellView {
                    cellViews.append(view)
                } else {
                    viewsToVisit.append(contentsOf: view.subviews)
                }
            }
            return cellViews
        }

        static func makeItems(count: Int, prefix: String, subtitledEvery subtitleInterval: Int? = nil) -> [Item] {
            (0 ..< count).map { index in
                Item(title: "\(prefix) \(index)", isSubtitled: subtitleInterval.map { index % $0 == 0 } ?? false)
            }
        }
    }

    final class Item: NSObject {
        let title: String
        let isSubtitled: Bool

        init(title: String, isSubtitled: Bool) {
            self.title = title
            self.isSubtitled = isSubtitled
        }
    }

    /// Counts the cells the data source had to make because none was there to reuse.
    final class CreationCounter {
        private(set) var createdCellCount = 0

        func countCreation() {
            createdCellCount += 1
        }

        func reset() {
            createdCellCount = 0
        }
    }

    final class DataSource: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        var items: [Item]

        private let creationCounter: CreationCounter

        init(items: [Item], creationCounter: CreationCounter) {
            self.items = items
            self.creationCounter = creationCounter
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            item == nil ? items.count : 0
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            items[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            false
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let item = item as? Item else { return nil }
            let creationCounter = creationCounter
            if item.isSubtitled {
                let cellView = outlineView.box.makeView(ofClass: SubtitleCellView.self, viewBuilder: {
                    creationCounter.countCreation()
                    return SubtitleCellView()
                })
                cellView.titleLabel.stringValue = item.title
                return cellView
            }
            let cellView = outlineView.box.makeView(ofClass: TitleCellView.self, viewBuilder: {
                creationCounter.countCreation()
                return TitleCellView()
            })
            cellView.titleLabel.stringValue = item.title
            return cellView
        }
    }

    /// The two kinds of cell share this base but not a class, so that a cell handed out under the
    /// other kind's identifier is told apart by its class.
    class LabelCellView: NSTableCellView {
        let titleLabel = NSTextField(labelWithString: "")

        private(set) var preparationForReuseCount = 0

        init() {
            super.init(frame: .zero)
            addSubview(titleLabel)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            preparationForReuseCount += 1
        }
    }

    final class TitleCellView: LabelCellView {}

    final class SubtitleCellView: LabelCellView {}
}
