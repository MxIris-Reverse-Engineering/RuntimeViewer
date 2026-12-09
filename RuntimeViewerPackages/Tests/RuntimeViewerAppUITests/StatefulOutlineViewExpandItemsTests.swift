import AppKit
import Testing
import RuntimeViewerUI

/// `StatefulOutlineView.expandItems(_:)`, which the image list's double-click hands the rows a
/// smart expansion opens (proposal `sidebar-smart-folder-expansion`).
@Suite("StatefulOutlineView expandItems")
@MainActor
struct StatefulOutlineViewExpandItemsTests {
    @Test("nested items open together, one row update per level, parents first or not")
    func expandItemsExpandsNestedItemsInOneRowUpdatePerLevel() {
        let tree = ExpansionTree()
        let outlineView = makeOutlineView(showing: tree)

        let rowUpdatesBefore = outlineView.rowUpdateCount

        // Children before parents: the outline still has to open each row once the row above it has.
        // Five items on four levels, so one update per item and one per level give different counts.
        outlineView.expandItems([tree.nestedBundles, tree.current, tree.resources, tree.versions, tree.framework])

        // Four levels, four row updates; expanding row by row would open none.
        #expect(outlineView.rowUpdateCount - rowUpdatesBefore == 4)

        #expect(outlineView.isItemExpanded(tree.framework))
        #expect(outlineView.isItemExpanded(tree.versions))
        #expect(outlineView.isItemExpanded(tree.resources))
        #expect(outlineView.isItemExpanded(tree.current))
        #expect(outlineView.isItemExpanded(tree.nestedBundles))
        #expect(outlineView.isItemExpanded(tree.nestedBundle) == false)
        #expect(visibleIdentifiers(in: outlineView) == [
            "framework", "versions", "current", "binary", "nestedBundles", "nestedBundle", "resources", "resourceBinary",
        ])
        withExtendedLifetime(tree) {}
    }

    @Test("rows of one level open in a single row update")
    func expandItemsExpandsSiblingsInOneRowUpdate() {
        let tree = ExpansionTree()
        let outlineView = makeOutlineView(showing: tree)
        let rowUpdatesBefore = outlineView.rowUpdateCount

        outlineView.expandItems([tree.framework, tree.versions, tree.resources])

        #expect(outlineView.isItemExpanded(tree.versions))
        #expect(outlineView.isItemExpanded(tree.resources))
        #expect(outlineView.rowUpdateCount - rowUpdatesBefore == 2)
        withExtendedLifetime(tree) {}
    }

    @Test("an item below a collapsed row it was not given, or outside the tree, is left out")
    func expandItemsSkipsItemsNotInTheTree() {
        let tree = ExpansionTree()
        let outlineView = makeOutlineView(showing: tree)
        let strangerItem = ExpansionTreeItem("stranger", children: [ExpansionTreeItem("strangerChild")])

        // `current` has no row while `versions` stays collapsed.
        outlineView.expandItems([tree.framework, tree.current, strangerItem])

        #expect(outlineView.isItemExpanded(tree.framework))
        #expect(outlineView.isItemExpanded(tree.versions) == false)
        #expect(visibleIdentifiers(in: outlineView) == ["framework", "versions", "resources"])
        withExtendedLifetime(tree) {}
    }

    // MARK: - Helpers

    private func makeOutlineView(showing tree: ExpansionTree) -> RowUpdateCountingOutlineView {
        let outlineView = RowUpdateCountingOutlineView()
        let column = NSTableColumn(identifier: .init("primary"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.dataSource = tree.dataSource
        outlineView.reloadData()
        return outlineView
    }

    private func visibleIdentifiers(in outlineView: NSOutlineView) -> [String] {
        (0 ..< outlineView.numberOfRows).compactMap { (outlineView.item(atRow: $0) as? ExpansionTreeItem)?.identifier }
    }
}

// MARK: - Fixture outline and tree

/// Counts the row updates (`beginUpdates()`) run on it from the moment it is made.
private final class RowUpdateCountingOutlineView: StatefulOutlineView {
    private(set) var rowUpdateCount = 0

    override func beginUpdates() {
        rowUpdateCount += 1
        super.beginUpdates()
    }
}

/// framework
/// ├─ versions
/// │  └─ current
/// │     ├─ binary
/// │     └─ nestedBundles
/// │        └─ nestedBundle
/// │           └─ nestedBinary
/// └─ resources
///    └─ resourceBinary
private final class ExpansionTree {
    let nestedBundle = ExpansionTreeItem("nestedBundle", children: [ExpansionTreeItem("nestedBinary")])
    let nestedBundles: ExpansionTreeItem
    let current: ExpansionTreeItem
    let versions: ExpansionTreeItem
    let resources = ExpansionTreeItem("resources", children: [ExpansionTreeItem("resourceBinary")])
    let framework: ExpansionTreeItem
    /// Held here because an outline view does not retain its data source.
    let dataSource: ExpansionTreeDataSource

    init() {
        nestedBundles = ExpansionTreeItem("nestedBundles", children: [nestedBundle])
        current = ExpansionTreeItem("current", children: [ExpansionTreeItem("binary"), nestedBundles])
        versions = ExpansionTreeItem("versions", children: [current])
        framework = ExpansionTreeItem("framework", children: [versions, resources])
        dataSource = ExpansionTreeDataSource(roots: [framework])
    }
}

private final class ExpansionTreeItem: NSObject {
    let identifier: String
    let children: [ExpansionTreeItem]

    init(_ identifier: String, children: [ExpansionTreeItem] = []) {
        self.identifier = identifier
        self.children = children
    }
}

private final class ExpansionTreeDataSource: NSObject, NSOutlineViewDataSource {
    private let roots: [ExpansionTreeItem]

    init(roots: [ExpansionTreeItem]) {
        self.roots = roots
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let treeItem = item as? ExpansionTreeItem else { return roots.count }
        return treeItem.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let treeItem = item as? ExpansionTreeItem else { return roots[index] }
        return treeItem.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let treeItem = item as? ExpansionTreeItem else { return false }
        return !treeItem.children.isEmpty
    }
}
