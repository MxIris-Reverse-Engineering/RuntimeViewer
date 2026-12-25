import AppKit
import Foundation
import RuntimeViewerCore
import RuntimeViewerSettings
import RuntimeViewerArchitectures
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// Guards what the sidebar's rows cost when nothing shows them. An image row's appearance is an
/// `@RxObserved` property, which allocates its `BehaviorRelay` on the first `$property` access
/// (proposal *`@RxObserved` 惰性创建 relay*), so the bulk paths that visit every row — the text
/// filter, the scope filter, type-select — must stay on `wrappedValue`. An object row has no relay
/// at all (proposal `sidebar-scrolling-new-row-cost`): only binding a cell installs its observer,
/// so the bulk paths must install none, and a change they make still reaches the cell showing it.
@Suite("SidebarFilterRelayMaterialization")
@MainActor
struct SidebarFilterRelayMaterializationTests {
    /// Stands in for the cell view a row is bound to.
    private final class CellStandIn {
        var receivedAppearances: [RuntimeObjectCellAppearance] = []
    }

    @Test("text and scope filtering over an object tree observe no row")
    func objectTreeFilteringObservesNoRow() throws {
        let cells = makeTreeRuntimeObjects(parentCount: 200, childrenPerParent: 3)
            .map { SidebarRuntimeObjectCellViewModel(runtimeObject: $0) }

        let contexts = [
            FilterContext(query: "Needle", isCaseInsensitive: true, mode: nil),
            FilterContext(query: "Needle", isCaseInsensitive: false, mode: .fuzzySearch),
            FilterContext(query: "", isCaseInsensitive: true, mode: nil),
        ]
        for context in contexts {
            for scope in [RuntimeObjectScope(), RuntimeObjectScope(propertyStates: [.generic: .only])] {
                let snapshotForest = SidebarRuntimeObjectFilterPipeline.snapshot(of: cells, scope: scope)
                let verdictForest = SidebarRuntimeObjectFilterPipeline.verdicts(for: snapshotForest, context: context, nameMatcher: .empty)
                _ = try #require(
                    SidebarRuntimeObjectFilterPipeline.apply(verdictForest, to: cells, context: context, scope: scope, nameMatcher: .empty)
                )
            }
        }
        // What type-select does for every row AppKit visits.
        for cell in allRows(in: cells) {
            _ = cell.appearance.title.string
        }

        #expect(observedRows(in: cells).isEmpty)
    }

    @Test("binding a cell observes only the bound row")
    func bindingObservesOnlyTheBoundRow() {
        let cells = makeTreeRuntimeObjects(parentCount: 10, childrenPerParent: 2)
            .map { SidebarRuntimeObjectCellViewModel(runtimeObject: $0) }
        let cellStandIn = CellStandIn()

        // What `RuntimeObjectCellView.bind(to:)` does.
        cells[3].appearanceObserver.observe(by: cellStandIn) { [cellStandIn] appearance in
            cellStandIn.receivedAppearances.append(appearance)
        }

        #expect(observedRows(in: cells) == [cells[3].runtimeObject.displayName])
    }

    @Test("a filter's change to a row reaches the cell showing it, and an unchanged row tells nothing")
    func filterChangesReachTheObservingCells() throws {
        let cells = makeTreeRuntimeObjects(parentCount: 200, childrenPerParent: 3)
            .map { SidebarRuntimeObjectCellViewModel(runtimeObject: $0) }
        let rows = allRows(in: cells)
        let cellStandIns = rows.map { row in
            let cellStandIn = CellStandIn()
            row.appearanceObserver.observe(by: cellStandIn) { [cellStandIn] appearance in
                cellStandIn.receivedAppearances.append(appearance)
            }
            return cellStandIn
        }
        let appearancesBefore = rows.map(\.appearance)

        let context = FilterContext(query: "Needle", isCaseInsensitive: false, mode: .fuzzySearch)
        let snapshotForest = SidebarRuntimeObjectFilterPipeline.snapshot(of: cells, scope: RuntimeObjectScope())
        let verdictForest = SidebarRuntimeObjectFilterPipeline.verdicts(for: snapshotForest, context: context, nameMatcher: .empty)
        _ = try #require(
            SidebarRuntimeObjectFilterPipeline.apply(verdictForest, to: cells, context: context, scope: RuntimeObjectScope(), nameMatcher: .empty)
        )

        var changedRowCount = 0
        for (row, (cellStandIn, appearanceBefore)) in zip(rows, zip(cellStandIns, appearancesBefore)) {
            if row.appearance == appearanceBefore {
                #expect(cellStandIn.receivedAppearances.isEmpty, "\(row.runtimeObject.displayName)")
            } else {
                changedRowCount += 1
                #expect(cellStandIn.receivedAppearances.last == row.appearance, "\(row.runtimeObject.displayName)")
            }
        }
        #expect(changedRowCount > 0)
    }

    @Test("image list filtering materializes no appearance relay")
    func imageListFilteringMaterializesNoRelay() throws {
        let imagePaths = (0 ..< 300).map { "/System/Library/Frameworks/Generated\($0).framework/Generated\($0)" }
        let rootCell = SidebarRootCellViewModel(node: Fixtures.imageTree(rootName: "Others", imagePaths: imagePaths))
        let cells = [rootCell]

        for query in ["Generated1", "Generated"] {
            let snapshotForest = SidebarRootFilterPipeline.snapshot(of: cells)
            let verdictForest = SidebarRootFilterPipeline.verdicts(for: snapshotForest, matcher: NavigatorTextFilter(typedText: query).makeMatcher())
            _ = try #require(SidebarRootFilterPipeline.apply(verdictForest, to: cells))
        }
        SidebarRootFilterPipeline.resetToUnfiltered(cells)
        // What type-select does for every row AppKit visits.
        for cell in allRootRows(in: cells) {
            _ = cell.appearance.name.string
        }

        let rows = allRootRows(in: cells)
        #expect(rows.filter { $0.node.isLeaf }.count == 300)
        #expect(rows.allSatisfy { !$0.hasMaterializedAppearanceRelay })
    }

    // MARK: - Helpers

    private func allRows(in cells: [SidebarRuntimeObjectCellViewModel]) -> [SidebarRuntimeObjectCellViewModel] {
        cells.flatMap { [$0] + allRows(in: $0.unfilteredChildren) }
    }

    private func observedRows(in cells: [SidebarRuntimeObjectCellViewModel]) -> [String] {
        allRows(in: cells)
            .filter { $0.appearanceObserver.isObserved }
            .map { $0.runtimeObject.displayName }
    }

    private func allRootRows(in cells: [SidebarRootCellViewModel]) -> [SidebarRootCellViewModel] {
        cells.flatMap { [$0] + allRootRows(in: $0.unfilteredChildren) }
    }

    private func makeTreeRuntimeObjects(parentCount: Int, childrenPerParent: Int) -> [RuntimeObject] {
        (0 ..< parentCount).map { parentIndex in
            let children = (0 ..< childrenPerParent).map { childIndex -> RuntimeObject in
                let marker = (parentIndex.isMultiple(of: 100) && childIndex == 0) ? "Needle" : ""
                return Fixtures.runtimeObject(name: "TestFramework.GeneratedParent\(parentIndex).\(marker)Child\(childIndex)")
            }
            return Fixtures.runtimeObject(
                name: "TestFramework.GeneratedParent\(parentIndex)",
                children: children,
                properties: parentIndex.isMultiple(of: 3) ? [.isGeneric] : []
            )
        }
    }
}
