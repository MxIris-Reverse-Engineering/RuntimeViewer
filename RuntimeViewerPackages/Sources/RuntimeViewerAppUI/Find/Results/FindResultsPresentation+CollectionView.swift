#if os(iOS) || os(visionOS)

import UIKit
import RuntimeViewerAppCore

extension FindResultsPresentation {
    /// The rows as one section of an outline list (proposal `ios-sidebar-navigators`): every node under
    /// its parent, `nodesToExpand` expanded and every other row with children collapsed — what the Mac's
    /// `apply(to:)` does to an `NSOutlineView`.
    public func sectionSnapshot() -> NSDiffableDataSourceSectionSnapshot<FindResultNode> {
        var sectionSnapshot = NSDiffableDataSourceSectionSnapshot<FindResultNode>()
        func append(_ nodes: [FindResultNode], to parent: FindResultNode?) {
            sectionSnapshot.append(nodes, to: parent)
            for node in nodes where !node.children.isEmpty {
                append(node.children, to: node)
            }
        }
        append(nodes, to: nil)
        sectionSnapshot.expand(nodesToExpand)
        return sectionSnapshot
    }

    /// Puts the user's selection back on `nodesToSelect` without scrolling, once the data source holds
    /// `sectionSnapshot()`: the user may have scrolled away from it.
    @MainActor
    public func applySelection(to collectionView: UICollectionView, dataSource: UICollectionViewDiffableDataSource<Int, FindResultNode>) {
        let indexPathsToSelect = Set(nodesToSelect.compactMap { dataSource.indexPath(for: $0) })
        let selectedIndexPaths = Set(collectionView.indexPathsForSelectedItems ?? [])
        guard indexPathsToSelect != selectedIndexPaths else { return }
        for indexPath in selectedIndexPaths.subtracting(indexPathsToSelect) {
            collectionView.deselectItem(at: indexPath, animated: false)
        }
        for indexPath in indexPathsToSelect.subtracting(selectedIndexPaths) {
            collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        }
    }
}

#endif
