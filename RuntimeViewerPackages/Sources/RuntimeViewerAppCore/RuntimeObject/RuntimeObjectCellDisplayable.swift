/// A row a `RuntimeObjectCellView` shows: what it shows now, and the cell to tell when that
/// changes. The cell applies `appearance` when it binds the row and observes through
/// `appearanceObserver` — no relay and no subscription, which a long list pays for every row it
/// brings on screen (`RuntimeObjectCellAppearanceObserver`). A view model whose appearance can
/// change calls `appearanceObserver.notify(_:)` after publishing the new one, on the main thread —
/// the cell applies it where it is told, as the `Driver` this replaces did on the main scheduler;
/// one whose appearance is fixed at `init` never does.
public protocol RuntimeObjectCellDisplayable: AnyObject {
    var appearance: RuntimeObjectCellAppearance { get }

    var appearanceObserver: RuntimeObjectCellAppearanceObserver { get set }
}
