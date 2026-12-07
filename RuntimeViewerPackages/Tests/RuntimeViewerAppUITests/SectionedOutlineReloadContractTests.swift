import AppKit
import Foundation
import Testing
import RuntimeViewerArchitectures
import RuntimeViewerUI

/// What the sidebar's object list counts on from RxAppKit's sections adapter.
///
/// The object list's view controller reloads the outline on `didChangeFiltering` only for the flat
/// list: the flat list's adapter skips a list whose top level did not change, and a filter may have
/// changed only the rows under a row. The sectioned list leaves its reloads to the sections adapter
/// (proposal `sidebar-outline-refresh-performance`), which holds only while that adapter reloads on
/// every list it gets — even one whose sections and rows are the objects it had, with other rows
/// under a row. An adapter that compared the lists first would leave such a filter on screen
/// unapplied; this fails before that ships.
@Suite("SectionedOutlineReloadContract")
@MainActor
struct SectionedOutlineReloadContractTests {
    @Test("the sections adapter reloads a list that changed only under a row")
    func sectionsAdapterReloadsAListChangedOnlyUnderARow() throws {
        let node = Node(title: "Type", children: [Node(title: "Nested 0"), Node(title: "Nested 1")])
        let section = Section(index: 0, nodes: [node])
        let sectionsRelay = BehaviorRelay<[Section]>(value: [section])
        let disposeBag = DisposeBag()
        let outlineView = StatefulOutlineView()
        let column = NSTableColumn(identifier: .init("primary"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column

        let sectionHeaderProvider: Reactive<NSOutlineView>.OutlineSectionHeaderViewProvider<Section> = { _, _, _ in NSTableCellView() }
        let cellProvider: Reactive<NSOutlineView>.OutlineCellViewProvider<Node> = { _, _, _ in NSTableCellView() }
        let sectionsSource = sectionsRelay.asObservable().map { sections in
            sections.map { ArraySection(model: $0, elements: $0.nodes) }
        }
        outlineView.rx.sections(source: sectionsSource)(sectionHeaderProvider, cellProvider, nil).disposed(by: disposeBag)
        // Expanded, so the outline keeps the rows under it until something reloads them.
        outlineView.expandItem(node)
        try #require(outlineView.numberOfChildren(ofItem: node) == 2)
        try #require(outlineView.numberOfRows == 4)

        node.children = [node.children[0]]
        sectionsRelay.accept([section])

        #expect(outlineView.numberOfRows == 3, "the outline still lists the row taken out from under \(node.title)")
    }

    /// While a filter is on, `StatefulOutlineView` expands every row of a list only in its own
    /// `reloadData()`. An adapter that reloaded some other way — `reloadItem(nil, reloadChildren:)`,
    /// or inserting and removing rows — would leave a filtered list's rows collapsed, and the
    /// sectioned object list has no second reload any more to make up for it.
    @Test("the sections adapter reloads through reloadData, which expands a filtered list's rows")
    func sectionsAdapterReloadsThroughReloadData() throws {
        let node = Node(title: "Type", children: [Node(title: "Nested 0")])
        let sectionsRelay = BehaviorRelay<[Section]>(value: [])
        let disposeBag = DisposeBag()
        let outlineView = StatefulOutlineView()
        let column = NSTableColumn(identifier: .init("primary"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column

        let sectionHeaderProvider: Reactive<NSOutlineView>.OutlineSectionHeaderViewProvider<Section> = { _, _, _ in NSTableCellView() }
        let cellProvider: Reactive<NSOutlineView>.OutlineCellViewProvider<Node> = { _, _, _ in NSTableCellView() }
        let sectionsSource = sectionsRelay.asObservable().map { sections in
            sections.map { ArraySection(model: $0, elements: $0.nodes) }
        }
        outlineView.rx.sections(source: sectionsSource)(sectionHeaderProvider, cellProvider, nil).disposed(by: disposeBag)

        outlineView.beginFiltering()
        sectionsRelay.accept([Section(index: 0, nodes: [node])])

        #expect(outlineView.isItemExpanded(node), "\(node.title)'s row came in collapsed while filtering")
    }
}

extension SectionedOutlineReloadContractTests {
    /// A kind section, compared by its index alone, like `SidebarRuntimeObjectSection`.
    struct Section: Hashable, Differentiable {
        let index: Int
        let nodes: [Node]

        static func == (leftSection: Section, rightSection: Section) -> Bool {
            leftSection.index == rightSection.index
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(index)
        }

        var differenceIdentifier: Int { index }

        func isContentEqual(to source: Section) -> Bool { index == source.index }
    }

    /// A row whose rows can change while it stays the same object, as a filter changes the rows
    /// under a `SidebarRuntimeObjectCellViewModel`.
    final class Node: NSObject, OutlineNodeType, Differentiable {
        let title: String
        var children: [Node]

        init(title: String, children: [Node] = []) {
            self.title = title
            self.children = children
        }

        var differenceIdentifier: ObjectIdentifier { ObjectIdentifier(self) }

        func isContentEqual(to source: Node) -> Bool { self === source }
    }
}
