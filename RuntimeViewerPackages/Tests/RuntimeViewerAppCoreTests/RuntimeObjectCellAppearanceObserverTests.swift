import Foundation
import RuntimeViewerCore
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// The one cell a runtime object's row is shown in, told of the row's appearance changes
/// (`RuntimeObjectCellAppearanceObserver`), as `RuntimeObjectCellView.bind(to:)` uses it.
@Suite("Runtime object cell appearance observer")
@MainActor
struct RuntimeObjectCellAppearanceObserverTests {
    /// Stands in for a cell view.
    private final class CellStandIn {
        var receivedAppearances: [RuntimeObjectCellAppearance] = []

        func observe(_ row: SidebarRuntimeObjectCellViewModel) {
            row.appearanceObserver.observe(by: self) { [weak self] appearance in
                guard let self else { return }
                receivedAppearances.append(appearance)
            }
        }
    }

    private static func appearance(titled title: String) -> RuntimeObjectCellAppearance {
        RuntimeObjectCellAppearance(title: RowText(title))
    }

    @Test("the observer hears each appearance it is told of")
    func notifies() {
        var observer = RuntimeObjectCellAppearanceObserver()
        let cell = CellStandIn()
        observer.observe(by: cell) { cell.receivedAppearances.append($0) }

        observer.notify(Self.appearance(titled: "First"))
        observer.notify(Self.appearance(titled: "Second"))

        #expect(cell.receivedAppearances.map(\.title.string) == ["First", "Second"])
        #expect(observer.isObserved)
    }

    @Test("a cell that stops observing after another took the row over leaves the newer cell observing")
    func staleCellStopsLate() {
        var observer = RuntimeObjectCellAppearanceObserver()
        let oldCell = CellStandIn()
        let newCell = CellStandIn()
        observer.observe(by: oldCell) { oldCell.receivedAppearances.append($0) }
        observer.observe(by: newCell) { newCell.receivedAppearances.append($0) }

        observer.stopObserving(by: oldCell)
        observer.notify(Self.appearance(titled: "Changed"))

        #expect(oldCell.receivedAppearances.isEmpty)
        #expect(newCell.receivedAppearances.map(\.title.string) == ["Changed"])
    }

    @Test("a cell that stops observing hears nothing more")
    func stopObserving() {
        var observer = RuntimeObjectCellAppearanceObserver()
        let cell = CellStandIn()
        observer.observe(by: cell) { cell.receivedAppearances.append($0) }

        observer.stopObserving(by: cell)
        observer.notify(Self.appearance(titled: "Changed"))

        #expect(cell.receivedAppearances.isEmpty)
        #expect(!observer.isObserved)
    }

    @Test("an observer whose cell is gone is not called")
    func ownerGone() {
        var observer = RuntimeObjectCellAppearanceObserver()
        var callCount = 0
        do {
            let cell = CellStandIn()
            observer.observe(by: cell) { _ in callCount += 1 }
        }

        observer.notify(Self.appearance(titled: "Changed"))

        #expect(callCount == 0)
        #expect(!observer.isObserved)
    }

    @Test("an object row tells its cell of a change, and of nothing when its appearance stays the same")
    func sidebarRowPublishesChangesOnly() {
        let name = "TestFramework.GeneratedType"
        let row = SidebarRuntimeObjectCellViewModel(runtimeObject: Fixtures.runtimeObject(name: name))
        let cell = CellStandIn()
        cell.observe(row)

        row.runtimeObject = Fixtures.runtimeObject(name: name, properties: [.isGeneric])
        #expect(cell.receivedAppearances.count == 1)
        #expect(cell.receivedAppearances.last == row.appearance)
        #expect(row.appearance.tertiaryIcon != nil)

        row.runtimeObject = Fixtures.runtimeObject(name: name, properties: [.isGeneric])
        #expect(cell.receivedAppearances.count == 1)
    }
}
