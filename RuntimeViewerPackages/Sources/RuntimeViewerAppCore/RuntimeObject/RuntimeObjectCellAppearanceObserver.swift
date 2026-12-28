import Foundation

/// The one cell a runtime object's row is shown in, told of every change of the row's appearance
/// after the cell bound the row. Each `RuntimeObjectCellDisplayable` keeps one, and its view model
/// calls `notify(_:)` when it publishes a new appearance.
///
/// It stands in for an Rx relay on purpose. A relay costs a `BehaviorRelay` and a lock the first
/// time a row is bound, and every bind subscribes and disposes again; dragging the sidebar's
/// scroller knob through a long list binds a whole screen of rows never shown before on every
/// frame, and that was a measurable part of a frame (proposal `sidebar-scrolling-new-row-cost`).
/// One slot is enough: a row is shown by one cell at a time, and a cell moving to another row
/// stops observing this one first. A cell that stops after another has taken the row over leaves
/// the newer cell observing.
public struct RuntimeObjectCellAppearanceObserver {
    private weak var owner: AnyObject?

    private var handler: ((RuntimeObjectCellAppearance) -> Void)?

    public init() {}

    /// Makes `owner` the one observer, replacing any other.
    public mutating func observe(by owner: AnyObject, _ handler: @escaping (RuntimeObjectCellAppearance) -> Void) {
        self.owner = owner
        self.handler = handler
    }

    /// Removes the observer, but only while it is still `owner`'s.
    public mutating func stopObserving(by owner: AnyObject) {
        guard self.owner === owner else { return }
        self.owner = nil
        handler = nil
    }

    /// Hands `appearance` to the observer while its owner is alive. Call it on the main thread: the
    /// observer is a cell view, which applies the appearance there and then.
    public func notify(_ appearance: RuntimeObjectCellAppearance) {
        guard owner != nil else { return }
        handler?(appearance)
    }

    /// Whether a cell observes the row; for tests.
    package var isObserved: Bool {
        owner != nil && handler != nil
    }
}
