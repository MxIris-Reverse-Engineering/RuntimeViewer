import Foundation
import Testing
@testable import RuntimeViewerAppCore

/// `Array.move(_:)`, the bookmark lists' reordering on every platform. It replaced RxAppKit's
/// `OutlineMove.applyToRoots(_:)`, which only the Mac links; `ListMoveOutlineMoveTests`
/// (RuntimeViewerAppUITests) checks the two agree move for move.
@Suite("ListMove")
struct ListMoveTests {
    private func moved(_ elements: [String], _ listMove: ListMove) -> [String] {
        var elements = elements
        elements.move(listMove)
        return elements
    }

    @Test("a row moved down lands in front of the row that was at the destination")
    func listMoveMovesRowsDownPastTheirOwnOffsets() {
        #expect(moved(["a", "b", "c"], ListMove(sourceOffsets: [0], destinationOffset: 2)) == ["b", "a", "c"])
        #expect(moved(["a", "b", "c"], ListMove(sourceOffsets: [0], destinationOffset: 3)) == ["b", "c", "a"])
    }

    @Test("a row moved up lands in front of the row that was at the destination")
    func listMoveMovesRowsUp() {
        #expect(moved(["a", "b", "c"], ListMove(sourceOffsets: [2], destinationOffset: 0)) == ["c", "a", "b"])
        #expect(moved(["a", "b", "c", "d"], ListMove(sourceOffsets: [3], destinationOffset: 1)) == ["a", "d", "b", "c"])
    }

    @Test("several rows move together and keep their order")
    func listMoveKeepsTheMovedRowsInOrder() {
        #expect(moved(["a", "b", "c", "d", "e"], ListMove(sourceOffsets: [0, 2], destinationOffset: 4)) == ["b", "d", "a", "c", "e"])
        #expect(moved(["a", "b", "c", "d", "e"], ListMove(sourceOffsets: [1, 4], destinationOffset: 0)) == ["b", "e", "a", "c", "d"])
    }

    @Test("a row dropped where it already is stays there")
    func listMoveOntoItselfChangesNothing() {
        #expect(moved(["a", "b", "c"], ListMove(sourceOffsets: [1], destinationOffset: 1)) == ["a", "b", "c"])
        #expect(moved(["a", "b", "c"], ListMove(sourceOffsets: [1], destinationOffset: 2)) == ["a", "b", "c"])
    }

    @Test("a move that names no row, or a row out of range, changes nothing")
    func listMoveIgnoresOffsetsOutOfRange() {
        #expect(moved(["a", "b", "c"], ListMove(sourceOffsets: [], destinationOffset: 0)) == ["a", "b", "c"])
        #expect(moved(["a", "b", "c"], ListMove(sourceOffsets: [3], destinationOffset: 0)) == ["a", "b", "c"])
        #expect(moved(["a", "b", "c"], ListMove(sourceOffsets: [0, 7], destinationOffset: 2)) == ["a", "b", "c"])
    }

    @Test("a destination past either end is clamped to the list")
    func listMoveClampsTheDestination() {
        #expect(moved(["a", "b", "c"], ListMove(sourceOffsets: [0], destinationOffset: 10)) == ["b", "c", "a"])
        #expect(moved(["a", "b", "c"], ListMove(sourceOffsets: [2], destinationOffset: -4)) == ["c", "a", "b"])
    }
}
