import Foundation

/// Which neighbour of a pane's active tab to show: the one before it or the one after it, wrapping
/// around at either end (Show Previous Tab ⌘⇧[ and Show Next Tab ⌘⇧], `EditorPaneViewModel.Input.adjacentTabRequested`).
public enum EditorTabDirection: Hashable, Sendable {
    case previous
    case next
}
