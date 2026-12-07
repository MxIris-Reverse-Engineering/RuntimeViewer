import Foundation
import Testing
import RuntimeViewerAppCore
import RuntimeViewerAppUI
import RuntimeViewerArchitectures

/// The Mac bookmark pages' outline reports an `OutlineMove`, which `ListMove(_:)` turns into the
/// move the bookmark view models take. Before `ListMove`, the view models applied the outline's move
/// with RxAppKit's `applyToRoots(_:)`; the moves below come out the same both ways.
@Suite("ListMove from OutlineMove")
struct ListMoveOutlineMoveTests {
    private static func firstLevelMove(_ sourceIndexes: IndexSet, to destinationIndex: Int) -> OutlineMove {
        OutlineMove(sourceParentPath: nil, sourceIndexes: sourceIndexes, destinationParentPath: nil, destinationIndex: destinationIndex, isDropOnItem: false)
    }

    @Test("a move among the first level's rows becomes the same list move")
    func outlineMoveAtTheFirstLevelBecomesAListMove() {
        let listMove = ListMove(Self.firstLevelMove([0, 2], to: 4))
        #expect(listMove == ListMove(sourceOffsets: [0, 2], destinationOffset: 4))
    }

    @Test("a move into, out of or inside a row's children has no list move")
    func outlineMoveInsideAGroupBecomesNil() {
        let intoGroup = OutlineMove(sourceParentPath: nil, sourceIndexes: [0], destinationParentPath: [1], destinationIndex: 0, isDropOnItem: true)
        let outOfGroup = OutlineMove(sourceParentPath: [1], sourceIndexes: [0], destinationParentPath: nil, destinationIndex: 0, isDropOnItem: false)
        let insideGroup = OutlineMove(sourceParentPath: [1], sourceIndexes: [0], destinationParentPath: [1], destinationIndex: 2, isDropOnItem: false)
        #expect(ListMove(intoGroup) == nil)
        #expect(ListMove(outOfGroup) == nil)
        #expect(ListMove(insideGroup) == nil)
    }

    @Test(
        "moving the rows of a list gives what applyToRoots gave",
        arguments: [
            (IndexSet([0]), 2), (IndexSet([0]), 3), (IndexSet([2]), 0), (IndexSet([1]), 1), (IndexSet([1]), 2),
            (IndexSet([0, 2]), 4), (IndexSet([1, 4]), 0), (IndexSet([3, 4]), 1), (IndexSet([0, 1, 2]), 5),
            (IndexSet([4]), 9), (IndexSet([2, 3]), 3),
        ]
    )
    func listMoveMatchesOutlineMoveApplyToRoots(sourceIndexes: IndexSet, destinationIndex: Int) throws {
        let rows = ["a", "b", "c", "d", "e"]
        let outlineMove = Self.firstLevelMove(sourceIndexes, to: destinationIndex)

        var appliedByOutlineMove = rows
        outlineMove.applyToRoots(&appliedByOutlineMove)
        var appliedByListMove = rows
        appliedByListMove.move(try #require(ListMove(outlineMove)))

        #expect(appliedByListMove == appliedByOutlineMove)
    }
}
