#if os(iOS) || os(visionOS)

import UIKit

/// A row of tabs for UIKit, the counterpart of the Mac editor pane's tab bar (proposal
/// `ios-editor-tab-strip`): every tab a capsule with an icon and a title, the selected one filled and
/// carrying a close button at its leading edge, an add button at the strip's trailing end. A tap
/// selects a tab, a long press brings up the menu `menuProvider` gives, and a long press that moves
/// drags the tab to another place in the row.
///
/// The strip decides little: it reports what the user does through its handlers and shows what
/// `apply(items:selectedIdentifier:animated:)` hands it. A tab the user closes stays until the next
/// `apply` leaves it out. A drag moves the tab in the row as it drops and reports the new order, which
/// the owner's next list confirms; an owner that turns the move down hands the old order back with a
/// new list. Items are matched by `identifier`, so a tab
/// whose title changes keeps its cell. The row and the add button keep inside the strip's safe area,
/// clear of a landscape iPhone's sensor housing.
///
/// How wide the tabs are is the owner's to say (`Metrics.itemWidth`): the iOS family's metrics live
/// in RuntimeViewerAppCore, where they are tested, and this view knows nothing of the app.
public final class TabStripView: UIView {
    /// One tab: what identifies it to the owner, and what it shows.
    public struct Item: Hashable {
        public let identifier: AnyHashable
        public let title: String
        public let image: UIImage?

        public init(identifier: AnyHashable, title: String, image: UIImage?) {
            self.identifier = identifier
            self.title = title
            self.image = image
        }
    }

    /// The strip's measurements, and the rule that makes the tabs' width from their number and the
    /// width of their row.
    public struct Metrics {
        public var height: CGFloat
        public var itemSpacing: CGFloat
        public var horizontalInset: CGFloat
        public var verticalInset: CGFloat
        public var addButtonWidth: CGFloat
        public var itemWidth: (_ itemCount: Int, _ rowWidth: CGFloat) -> CGFloat

        public init(
            height: CGFloat,
            itemSpacing: CGFloat,
            horizontalInset: CGFloat,
            verticalInset: CGFloat,
            addButtonWidth: CGFloat,
            itemWidth: @escaping (_ itemCount: Int, _ rowWidth: CGFloat) -> CGFloat
        ) {
            self.height = height
            self.itemSpacing = itemSpacing
            self.horizontalInset = horizontalInset
            self.verticalInset = verticalInset
            self.addButtonWidth = addButtonWidth
            self.itemWidth = itemWidth
        }
    }

    /// A tab the user tapped that was not the selected one.
    public var selectionHandler: ((AnyHashable) -> Void)?

    /// A tab whose close button the user tapped, or that the user closed with VoiceOver.
    public var closeHandler: ((AnyHashable) -> Void)?

    /// The tabs in the order a drag left them.
    public var reorderHandler: (([AnyHashable]) -> Void)?

    /// The add button.
    public var addHandler: (() -> Void)?

    /// The menu of a tab the user long-pressed; `nil` for none.
    public var menuProvider: ((AnyHashable) -> UIMenu?)?

    private let metrics: Metrics

    private var items: [Item] = []

    private var itemsByIdentifier: [AnyHashable: Item] = [:]

    private var selectedIdentifier: AnyHashable?

    private lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = metrics.itemSpacing
        layout.minimumInteritemSpacing = 0
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = false
        collectionView.contentInset = .zero
        // The strip lays the row out inside its own safe area; the row adds none of its own.
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.delegate = self
        collectionView.dragDelegate = self
        collectionView.dropDelegate = self
        collectionView.dragInteractionEnabled = true
        collectionView.reorderingCadence = .immediate
        collectionView.register(Cell.self, forCellWithReuseIdentifier: Cell.reuseIdentifier)
        return collectionView
    }()

    private lazy var dataSource: UICollectionViewDiffableDataSource<Int, AnyHashable> = {
        let dataSource = UICollectionViewDiffableDataSource<Int, AnyHashable>(collectionView: collectionView) { [weak self] collectionView, indexPath, identifier in
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: Cell.reuseIdentifier, for: indexPath)
            guard let self, let cell = cell as? Cell, let item = self.itemsByIdentifier[identifier] else { return cell }
            configure(cell, with: item)
            return cell
        }
        return dataSource
    }()

    private let addButton = UIButton(type: .system)

    /// The width the layout was last made for, to make it again when the strip's width changes.
    private var lastLaidOutWidth: CGFloat = 0

    public init(metrics: Metrics) {
        self.metrics = metrics
        super.init(frame: .zero)
        setup()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = .clear
        // The capsules are a fixed height; past this size a title would no longer fit on its line.
        maximumContentSizeCategory = .extraExtraExtraLarge
        addSubview(collectionView)
        addSubview(addButton)

        addButton.setImage(UIImage(systemName: "plus"), for: .normal)
        addButton.accessibilityLabel = "New Tab"
        addButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            addHandler?()
        }, for: .primaryActionTriggered)

        collectionView.snp.makeConstraints { make in
            make.leading.equalTo(safeAreaLayoutGuide).inset(metrics.horizontalInset)
            make.top.bottom.equalToSuperview()
            make.trailing.equalTo(addButton.snp.leading).offset(-metrics.horizontalInset)
        }
        addButton.snp.makeConstraints { make in
            make.trailing.equalTo(safeAreaLayoutGuide).inset(metrics.horizontalInset)
            make.centerY.equalToSuperview()
            make.width.equalTo(metrics.addButtonWidth)
            make.height.equalTo(metrics.height)
        }
        _ = dataSource
    }

    public override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: metrics.height)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if collectionView.bounds.width != lastLaidOutWidth {
            lastLaidOutWidth = collectionView.bounds.width
            collectionView.collectionViewLayout.invalidateLayout()
            scrollSelectedItemIntoView(animated: false)
        }
    }

    /// Shows `items` in their order with the tab of `selectedIdentifier` selected, animating the tabs
    /// that came, went or moved, and brings the selected tab into view.
    public func apply(items: [Item], selectedIdentifier: AnyHashable?, animated: Bool) {
        // A list the row shows already — the owner confirming the order a drag left — changes nothing.
        guard items != self.items || selectedIdentifier != self.selectedIdentifier else { return }
        let previousIdentifiers = self.items.map(\.identifier)
        let previousSelectedIdentifier = self.selectedIdentifier
        let previousItemsByIdentifier = itemsByIdentifier
        self.items = items
        itemsByIdentifier = Dictionary(items.map { ($0.identifier, $0) }, uniquingKeysWith: { _, last in last })
        self.selectedIdentifier = selectedIdentifier

        var snapshot = NSDiffableDataSourceSnapshot<Int, AnyHashable>()
        snapshot.appendSections([0])
        snapshot.appendItems(items.map(\.identifier), toSection: 0)
        // A tab whose title or icon changed, and the tabs whose selection changed, show it again in
        // their own cells.
        let reconfiguredIdentifiers = items.map(\.identifier).filter { identifier in
            previousItemsByIdentifier[identifier] != nil
                && (previousItemsByIdentifier[identifier] != itemsByIdentifier[identifier]
                    || identifier == selectedIdentifier
                    || identifier == previousSelectedIdentifier)
        }
        snapshot.reconfigureItems(reconfiguredIdentifiers)

        let itemCountChanged = previousIdentifiers.count != items.count
        dataSource.apply(snapshot, animatingDifferences: animated && window != nil) { [weak self] in
            guard let self else { return }
            scrollSelectedItemIntoView(animated: animated)
        }
        if itemCountChanged {
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    private func configure(_ cell: Cell, with item: Item) {
        let identifier = item.identifier
        cell.configure(
            title: item.title,
            image: item.image,
            isSelected: identifier == selectedIdentifier,
            closeHandler: { [weak self] in
                guard let self else { return }
                closeHandler?(identifier)
            }
        )
    }

    private func scrollSelectedItemIntoView(animated: Bool) {
        guard let selectedIdentifier, let indexPath = dataSource.indexPath(for: selectedIdentifier) else { return }
        guard let attributes = collectionView.layoutAttributesForItem(at: indexPath) else { return }
        let visibleRect = CGRect(origin: collectionView.contentOffset, size: collectionView.bounds.size)
        guard !visibleRect.contains(attributes.frame) else { return }
        collectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: animated)
    }
}

// MARK: - Layout, taps and menus

extension TabStripView: UICollectionViewDelegateFlowLayout {
    public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let itemCount = collectionView.numberOfItems(inSection: indexPath.section)
        let width = metrics.itemWidth(itemCount, collectionView.bounds.width)
        return CGSize(width: width, height: max(0, metrics.height - metrics.verticalInset * 2))
    }

    public func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        true
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        // The strip keeps no selection of the collection view's: the owner says which tab is
        // selected through the next `apply`.
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let identifier = dataSource.itemIdentifier(for: indexPath), identifier != selectedIdentifier else { return }
        selectionHandler?(identifier)
    }

    public func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard indexPaths.count == 1, let identifier = dataSource.itemIdentifier(for: indexPaths[0]) else { return nil }
        guard let menu = menuProvider?(identifier) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in menu })
    }
}

// MARK: - Dragging a tab to another place

extension TabStripView: UICollectionViewDragDelegate, UICollectionViewDropDelegate {
    public func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        guard let identifier = dataSource.itemIdentifier(for: indexPath) else { return [] }
        let dragItem = UIDragItem(itemProvider: NSItemProvider())
        dragItem.localObject = identifier
        return [dragItem]
    }

    public func collectionView(_ collectionView: UICollectionView, dragSessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
        true
    }

    public func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: UIDropSession, withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        // Only a tab of this strip moves here; nothing from elsewhere drops in.
        guard collectionView.hasActiveDrag, session.localDragSession != nil else {
            return UICollectionViewDropProposal(operation: .forbidden)
        }
        return UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    public func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
        // The tab moves in the row now, so that the drop lands where the user let go; the owner hears
        // of the new order after the row shows it, and its next list confirms it or puts it back.
        guard let dropItem = coordinator.items.first,
              let sourceIndexPath = dropItem.sourceIndexPath,
              let destinationIndexPath = coordinator.destinationIndexPath,
              items.indices.contains(sourceIndexPath.item)
        else { return }
        var reorderedItems = items
        let movedItem = reorderedItems.remove(at: sourceIndexPath.item)
        let destinationIndex = min(destinationIndexPath.item, reorderedItems.count)
        reorderedItems.insert(movedItem, at: destinationIndex)
        items = reorderedItems

        var snapshot = NSDiffableDataSourceSnapshot<Int, AnyHashable>()
        snapshot.appendSections([0])
        snapshot.appendItems(reorderedItems.map(\.identifier), toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)
        coordinator.drop(dropItem.dragItem, toItemAt: IndexPath(item: destinationIndex, section: 0))
        reorderHandler?(reorderedItems.map(\.identifier))
    }
}

#endif
