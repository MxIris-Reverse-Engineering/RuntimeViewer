import AppKit
import Foundation
import Testing
import RuntimeViewerUI

/// The rows `StatefulOutlineView` expands for a filter, and the ones it gives back when the filter
/// ends or when the expansion is restored from autosave.
///
/// Each of these expands many rows at once. One `expandItem` at a time rebuilds the row table
/// below the item every time — 85 ms for 540 rows in a 20,000-row list — so they expand inside one
/// `beginUpdates` / `endUpdates`, level by level where a row expands under another that is being
/// expanded (proposal `sidebar-outline-refresh-performance`). These pin what the rows end up as,
/// whichever way they are expanded.
@Suite("StatefulOutlineViewFiltering", .serialized)
@MainActor
struct StatefulOutlineViewFilteringTests {
    @Test("a reload while filtering expands every row")
    func aReloadWhileFilteringExpandsEveryRow() {
        let fixture = Fixture()

        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()

        let collapsedNodes = fixture.allNodesWithChildren.filter { !fixture.outlineView.isItemExpanded($0) }
        #expect(collapsedNodes.isEmpty, "\(collapsedNodes.count) rows with children stayed collapsed: \(collapsedNodes.prefix(3).map(\.title))")
    }

    @Test("ending filtering expands again the rows expanded before it, and only those")
    func endingFilteringRestoresTheRowsExpandedBeforeIt() {
        let fixture = Fixture()
        let nodesExpandedBeforeFiltering = [fixture.parents[1], fixture.parents[3], fixture.parents[8]]
        for node in nodesExpandedBeforeFiltering {
            fixture.outlineView.expandItem(node)
        }

        fixture.filterAndEndFiltering()

        let expandedNodes = fixture.allNodesWithChildren.filter { fixture.outlineView.isItemExpanded($0) }
        #expect(expandedNodes.map(\.title) == nodesExpandedBeforeFiltering.map(\.title))
    }

    @Test("ending filtering leaves every row collapsed when none was expanded before it")
    func endingFilteringLeavesEveryRowCollapsedWhenNoneWasExpandedBeforeIt() {
        let fixture = Fixture()

        fixture.filterAndEndFiltering()

        let expandedNodes = fixture.allNodesWithChildren.filter { fixture.outlineView.isItemExpanded($0) }
        #expect(expandedNodes.isEmpty, "\(expandedNodes.count) rows stayed expanded: \(expandedNodes.prefix(3).map(\.title))")
    }

    /// The user clears the filter field and types again at once: the second filter begins before the
    /// list has been reloaded for the end of the first.
    @Test("a filter begun before the last one's end is shown expands every row, and ending it restores the rows expanded before the first")
    func filteringAgainBeforeTheRestoreKeepsTheExpansionFromBeforeTheFirstFilter() throws {
        let fixture = Fixture()
        let nodeExpandedBeforeFiltering = fixture.parents[1]
        fixture.outlineView.expandItem(nodeExpandedBeforeFiltering)
        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()
        let rowSelectedWhileFiltering = fixture.outlineView.row(forItem: fixture.parents[4].children[0].children[1])
        try #require(rowSelectedWhileFiltering >= 0)
        fixture.outlineView.selectRowIndexes(IndexSet(integer: rowSelectedWhileFiltering), byExtendingSelection: false)

        fixture.outlineView.endFiltering()
        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()

        let nodesCollapsedInTheSecondFilter = fixture.allNodesWithChildren.filter { !fixture.outlineView.isItemExpanded($0) }
        #expect(nodesCollapsedInTheSecondFilter.isEmpty, "\(nodesCollapsedInTheSecondFilter.count) rows of the second filter stayed collapsed")

        fixture.outlineView.deselectAll(nil)
        fixture.outlineView.endFiltering()
        fixture.outlineView.reloadData()

        let expandedNodes = fixture.allNodesWithChildren.filter { fixture.outlineView.isItemExpanded($0) }
        #expect(expandedNodes.map(\.title) == [nodeExpandedBeforeFiltering.title])
    }

    @Test("ending filtering expands again a nested row expanded before it")
    func endingFilteringRestoresNestedExpandedRows() {
        let fixture = Fixture()
        let parent = fixture.parents[2]
        let nestedNode = parent.children[0]
        fixture.outlineView.expandItem(parent)
        fixture.outlineView.expandItem(nestedNode)

        fixture.filterAndEndFiltering()

        #expect(fixture.outlineView.isItemExpanded(nestedNode), "\(nestedNode.title) came back collapsed")
    }

    /// A row the user collapses while filtering keeps the rows under it expanded inside the outline,
    /// as AppKit's collapse does. They must not come back expanded when the filter ends: before it
    /// began they were collapsed.
    @Test("ending filtering leaves collapsed the rows under a row collapsed while filtering, expanded again")
    func endingFilteringCollapsesTheRowsUnderARowCollapsedWhileFilteringThatComesBackExpanded() {
        let fixture = Fixture()
        let parent = fixture.parents[6]
        let nestedNode = parent.children[0]
        fixture.outlineView.expandItem(parent)
        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()
        fixture.outlineView.collapseItem(parent)

        fixture.outlineView.endFiltering()
        fixture.outlineView.reloadData()

        #expect(fixture.outlineView.isItemExpanded(parent), "\(parent.title), expanded before the filter, came back collapsed")
        #expect(!fixture.outlineView.isItemExpanded(nestedNode), "\(nestedNode.title), collapsed before the filter, came back expanded")
    }

    @Test("ending filtering leaves collapsed the rows under a row collapsed while filtering that stays collapsed")
    func endingFilteringCollapsesTheRowsUnderARowCollapsedWhileFilteringThatStaysCollapsed() {
        let fixture = Fixture()
        let parent = fixture.parents[7]
        let nestedNode = parent.children[0]
        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()
        fixture.outlineView.collapseItem(parent)

        fixture.outlineView.endFiltering()
        fixture.outlineView.reloadData()
        fixture.outlineView.expandItem(parent)

        #expect(!fixture.outlineView.isItemExpanded(nestedNode), "\(nestedNode.title), collapsed before the filter, shows expanded under \(parent.title)")
    }

    @Test("ending filtering selects again the row selected while filtering")
    func endingFilteringRestoresTheSelection() throws {
        let fixture = Fixture()
        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()
        let selectedNode = fixture.parents[4].children[0].children[1]
        let rowWhileFiltering = fixture.outlineView.row(forItem: selectedNode)
        try #require(rowWhileFiltering >= 0)
        fixture.outlineView.selectRowIndexes(IndexSet(integer: rowWhileFiltering), byExtendingSelection: false)

        fixture.outlineView.endFiltering()
        fixture.outlineView.reloadData()

        let selectedItem = fixture.outlineView.item(atRow: fixture.outlineView.selectedRow) as? Node
        #expect(selectedItem === selectedNode, "selected \(selectedItem?.title ?? "nothing"), not \(selectedNode.title)")
    }

    /// Rows are persisted in row order, a parent before the rows under it, but nothing guarantees
    /// that order to the reader: a nested row read before its parent is expanded on the pass after
    /// the parent's.
    @Test("restoring the expansion from autosave expands nested rows", arguments: [false, true])
    func restoringFromAutosaveExpandsNestedItems(isNestedRowPersistedFirst: Bool) {
        let fixture = Fixture()
        let autosaveName = "StatefulOutlineViewFilteringTests-\(UUID().uuidString)"
        let userDefaultsKey = "NSOutlineView Items \(autosaveName)"
        defer { UserDefaults.standard.removeObject(forKey: userDefaultsKey) }
        let parent = fixture.parents[5]
        let nestedNode = parent.children[0]
        let persistedTitles = isNestedRowPersistedFirst ? [nestedNode.title, parent.title] : [parent.title, nestedNode.title]
        UserDefaults.standard.set(persistedTitles, forKey: userDefaultsKey)
        let nodesByTitle = Dictionary(uniqueKeysWithValues: fixture.allNodes.map { ($0.title, $0) })
        fixture.outlineView.persistentObjectForExpansion = { ($0 as? Node)?.title }
        fixture.outlineView.itemForExpansionPersistentObject = { nodesByTitle[$0] }
        fixture.outlineView.expansionAutosaveName = autosaveName

        fixture.outlineView.restoreExpansionFromAutosave()

        #expect(fixture.outlineView.isItemExpanded(parent), "\(parent.title) stayed collapsed")
        #expect(fixture.outlineView.isItemExpanded(nestedNode), "\(nestedNode.title) stayed collapsed")
    }
}

// MARK: - Fixture

extension StatefulOutlineViewFilteringTests {
    /// Twenty parents, each with three rows under it, the first of which has two rows of its own.
    @MainActor
    final class Fixture {
        let outlineView: StatefulOutlineView
        let parents: [Node]

        private let dataSource: DataSource

        init() {
            parents = (0 ..< 20).map { parentIndex in
                Node(
                    title: "Parent \(parentIndex)",
                    children: (0 ..< 3).map { childIndex in
                        Node(
                            title: "Child \(parentIndex).\(childIndex)",
                            children: childIndex == 0
                                ? (0 ..< 2).map { Node(title: "Grandchild \(parentIndex).\(childIndex).\($0)", children: []) }
                                : []
                        )
                    }
                )
            }
            outlineView = StatefulOutlineView()
            let column = NSTableColumn(identifier: .init("primary"))
            outlineView.addTableColumn(column)
            outlineView.outlineTableColumn = column
            dataSource = DataSource(parents: parents)
            outlineView.dataSource = dataSource
            outlineView.reloadData()
        }

        var allNodes: [Node] {
            var nodes: [Node] = []
            var nodesToVisit = Array(parents.reversed())
            while let node = nodesToVisit.popLast() {
                nodes.append(node)
                nodesToVisit.append(contentsOf: node.children.reversed())
            }
            return nodes
        }

        var allNodesWithChildren: [Node] {
            allNodes.filter { !$0.children.isEmpty }
        }

        /// What the sidebar does over a text filter: it starts, the filtered list arrives, it
        /// ends, and the unfiltered list arrives.
        func filterAndEndFiltering() {
            outlineView.beginFiltering()
            outlineView.reloadData()
            outlineView.endFiltering()
            outlineView.reloadData()
        }
    }

    final class Node: NSObject {
        let title: String
        let children: [Node]

        init(title: String, children: [Node]) {
            self.title = title
            self.children = children
        }
    }

    final class DataSource: NSObject, NSOutlineViewDataSource {
        private let parents: [Node]

        init(parents: [Node]) {
            self.parents = parents
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? Node)?.children.count ?? parents.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            (item as? Node)?.children[index] ?? parents[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            !((item as? Node)?.children.isEmpty ?? true)
        }
    }
}
