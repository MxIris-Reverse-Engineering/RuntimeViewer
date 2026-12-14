#if canImport(UIKit)

import UIKit
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication

/// The Report navigator of the iOS family (proposal `ios-sidebar-navigators`), bound to the same
/// `ReportViewModel` as the Mac's page: the engine's background work as an outline — each engine, each
/// kind of work, its batches and their images — with progress, Cancel and Eject on the rows that have
/// them. Above it a filter field and a menu: Only Show Work in Progress, Cancel All and Clear History.
/// A tap on a "Turned off in Settings" row opens the settings, as a double-click does on the Mac.
final class ReportViewController<Route: Routable>: UIKitViewController<ReportViewModel<Route>>, UICollectionViewDelegate {
    private let isVisibleRelay = BehaviorRelay<Bool>(value: false)
    private let cancelRelay = PublishRelay<ReportNode>()
    private let cancelAllRelay = PublishRelay<Void>()
    private let clearHistoryRelay = PublishRelay<Void>()
    private let openSettingsRelay = PublishRelay<Void>()
    private let tappedNodeRelay = PublishRelay<ReportNode>()
    private let filterRelay = BehaviorRelay<NavigatorTextFilter>(value: NavigatorTextFilter(typedText: ""))
    private let showsOnlyInProgressRelay = BehaviorRelay<Bool>(value: false)
    private let ejectRelay = PublishRelay<ReportNode>()

    private let filterBar = UISearchBar()
    private let moreButton = UIButton(type: .system)
    /// Hidden until the view model says the Report is empty: the binding runs before the view loads,
    /// so nothing in `viewDidLoad` may set it again.
    private let emptyLabel = UILabel().then { $0.isHidden = true }

    private lazy var reportsView: UICollectionView = {
        #if os(tvOS)
        var configuration = UICollectionLayoutListConfiguration(appearance: .grouped)
        #else
        var configuration = UICollectionLayoutListConfiguration(appearance: .sidebar)
        #endif
        configuration.backgroundColor = .clear
        return UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
    }()

    private lazy var reportsDataSource = makeReportsDataSource()

    /// The rows the view model asked to open that the outline has not shown yet. Each is opened once,
    /// the first time it is shown; after that the row stays as the user leaves it. And whether the
    /// filter is narrowing the outline, which opens every row.
    private var nodesPendingExpansion: Set<ReportNodeIdentifier> = []

    /// The latest node of each identifier in the outline. The data source may keep the node it was
    /// first given under an identifier, so cells bind, and taps report, this one.
    private var latestNodes: [ReportNodeIdentifier: ReportNode] = [:]

    private func latestNode(for node: ReportNode) -> ReportNode {
        latestNodes[node.identifier] ?? node
    }
    private var isFiltering = false
    private var hasCancellableWork = false
    private var hasHistory = false

    override func viewDidLoad() {
        super.viewDidLoad()

        let filterRow = UIStackView(arrangedSubviews: [filterBar, moreButton]).then {
            $0.axis = .horizontal
            $0.spacing = 4
            $0.alignment = .center
        }

        hierarchy {
            filterRow
            reportsView
            emptyLabel
        }

        filterRow.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide)
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide).inset(4)
        }
        reportsView.snp.makeConstraints { make in
            make.top.equalTo(filterRow.snp.bottom)
            make.leading.trailing.bottom.equalToSuperview()
        }
        emptyLabel.snp.makeConstraints { make in
            make.center.equalTo(reportsView.safeAreaLayoutGuide)
        }

        filterBar.do {
            $0.placeholder = "Filter"
            $0.searchBarStyle = .minimal
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
        }
        moreButton.do {
            $0.setImage(UIImage(systemName: "ellipsis.circle"), for: .normal)
            $0.accessibilityLabel = "More"
            $0.showsMenuAsPrimaryAction = true
            $0.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else { return completion([]) }
                completion(makeMoreMenuElements())
            }])
        }
        emptyLabel.do {
            $0.text = "No Reports"
            $0.textColor = .secondaryLabel
            $0.font = .preferredFont(forTextStyle: .body)
        }

        reportsView.delegate = self
        _ = reportsDataSource
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        isVisibleRelay.accept(true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isVisibleRelay.accept(false)
    }

    override func setupBindings(for viewModel: ReportViewModel<Route>) {
        super.setupBindings(for: viewModel)

        filterBar.rx.text.asDriver().filterNil().map { NavigatorTextFilter(typedText: $0) }.coalescingKeystrokes()
            .drive(filterRelay)
            .disposed(by: rx.disposeBag)

        let input = ReportViewModel<Route>.Input(
            isVisible: isVisibleRelay.asDriver(),
            cancel: cancelRelay.asSignal(),
            cancelAll: cancelAllRelay.asSignal(),
            clearHistory: clearHistoryRelay.asSignal(),
            openSettings: openSettingsRelay.asSignal(),
            doubleClickedNode: tappedNodeRelay.asSignal(),
            filter: filterRelay.asDriver(),
            showsOnlyInProgress: showsOnlyInProgressRelay.asDriver(),
            eject: ejectRelay.asSignal()
        )
        let output = viewModel.transform(input)

        output.filteringChanged.emitOnNext { [weak self] isFiltering in
            guard let self else { return }
            self.isFiltering = isFiltering
        }
        .disposed(by: rx.disposeBag)

        output.nodes.driveOnNext { [weak self] nodes in
            guard let self else { return }
            apply(nodes)
        }
        .disposed(by: rx.disposeBag)

        output.nodesToExpand.driveOnNext { [weak self] nodesToExpand in
            guard let self, !nodesToExpand.isEmpty else { return }
            nodesPendingExpansion.formUnion(nodesToExpand.map(\.identifier))
            expandPendingNodes()
        }
        .disposed(by: rx.disposeBag)

        output.isEmpty.not().drive(emptyLabel.rx.isHidden).disposed(by: rx.disposeBag)

        output.hasCancellableWork.driveOnNext { [weak self] hasCancellableWork in
            guard let self else { return }
            self.hasCancellableWork = hasCancellableWork
        }
        .disposed(by: rx.disposeBag)

        output.hasHistory.driveOnNext { [weak self] hasHistory in
            guard let self else { return }
            self.hasHistory = hasHistory
        }
        .disposed(by: rx.disposeBag)
    }

    // MARK: - Menu

    private func makeMoreMenuElements() -> [UIMenuElement] {
        let onlyInProgress = UIAction(title: "Only Show Work in Progress", image: UIImage(systemName: "clock")) { [weak self] _ in
            guard let self else { return }
            showsOnlyInProgressRelay.accept(!showsOnlyInProgressRelay.value)
        }
        onlyInProgress.state = showsOnlyInProgressRelay.value ? .on : .off
        let cancelAll = UIAction(title: "Cancel All", attributes: hasCancellableWork ? [] : .disabled) { [weak self] _ in
            guard let self else { return }
            cancelAllRelay.accept(())
        }
        let clearHistory = UIAction(title: "Clear History", attributes: hasHistory ? [] : .disabled) { [weak self] _ in
            guard let self else { return }
            clearHistoryRelay.accept(())
        }
        return [
            UIMenu(options: .displayInline, children: [onlyInProgress]),
            UIMenu(options: .displayInline, children: [cancelAll, clearHistory]),
        ]
    }

    // MARK: - Outline

    private func makeReportsDataSource() -> UICollectionViewDiffableDataSource<Int, ReportNode> {
        let cellRegistration = UICollectionView.CellRegistration<ReportCell, ReportNode> { [weak self] cell, _, node in
            guard let self else { return }
            bind(cell, to: latestNode(for: node))
        }
        return UICollectionViewDiffableDataSource<Int, ReportNode>(collectionView: reportsView) { collectionView, indexPath, node in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: node)
        }
    }

    private func bind(_ cell: ReportCell, to node: ReportNode) {
        cell.bind(
            to: node,
            cancelHandler: { [cancelRelay] in cancelRelay.accept(node) },
            ejectHandler: { [ejectRelay] in ejectRelay.accept(node) }
        )
    }

    /// Shows `nodes`, keeping open what was open: the rows the view model asked to open, the rows the
    /// user opened, and every row while the filter narrows the outline. A row on screen whose cell
    /// view model changed under the same identifier, or whose children came or went, binds again in
    /// place — not through a reconfiguring snapshot, which would be a flat one over the outline's
    /// section snapshot; a row off screen binds the latest node when it comes on.
    private func apply(_ nodes: [ReportNode]) {
        let previousSnapshot = reportsDataSource.snapshot(for: 0)
        let previouslyExpanded = Set(previousSnapshot.items.filter { previousSnapshot.isExpanded($0) }.map(\.identifier))
        let previousNodes = latestNodes

        var sectionSnapshot = NSDiffableDataSourceSectionSnapshot<ReportNode>()
        var nodesByIdentifier: [ReportNodeIdentifier: ReportNode] = [:]
        var nodesToExpand: [ReportNode] = []
        var reboundIdentifiers: Set<ReportNodeIdentifier> = []
        func append(_ nodes: [ReportNode], to parent: ReportNode?) {
            sectionSnapshot.append(nodes, to: parent)
            for node in nodes {
                nodesByIdentifier[node.identifier] = node
                if let previousNode = previousNodes[node.identifier],
                   previousNode.cellViewModel !== node.cellViewModel || previousNode.children.isEmpty != node.children.isEmpty {
                    reboundIdentifiers.insert(node.identifier)
                }
                guard !node.children.isEmpty else { continue }
                if isFiltering || previouslyExpanded.contains(node.identifier) || nodesPendingExpansion.remove(node.identifier) != nil {
                    nodesToExpand.append(node)
                }
                append(node.children, to: node)
            }
        }
        append(nodes, to: nil)
        latestNodes = nodesByIdentifier
        sectionSnapshot.expand(nodesToExpand)
        reportsDataSource.apply(sectionSnapshot, to: 0, animatingDifferences: false) { [weak self] in
            guard let self, !reboundIdentifiers.isEmpty else { return }
            for indexPath in reportsView.indexPathsForVisibleItems {
                guard let shownNode = reportsDataSource.itemIdentifier(for: indexPath),
                      reboundIdentifiers.contains(shownNode.identifier),
                      let cell = reportsView.cellForItem(at: indexPath) as? ReportCell
                else { continue }
                bind(cell, to: latestNode(for: shownNode))
            }
        }
    }

    /// Opens the rows the view model asked to open that the outline shows already.
    private func expandPendingNodes() {
        var sectionSnapshot = reportsDataSource.snapshot(for: 0)
        let nodesToExpand = sectionSnapshot.items.filter { node in
            !latestNode(for: node).children.isEmpty && nodesPendingExpansion.contains(node.identifier)
        }
        guard !nodesToExpand.isEmpty else { return }
        nodesPendingExpansion.subtract(nodesToExpand.map(\.identifier))
        sectionSnapshot.expand(nodesToExpand)
        reportsDataSource.apply(sectionSnapshot, to: 0, animatingDifferences: false)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let node = reportsDataSource.itemIdentifier(for: indexPath) else { return }
        tappedNodeRelay.accept(latestNode(for: node))
    }
}

/// A row of the Report: its icon and title, the detail under them, and on the trailing edge what the
/// work allows — a spinner while it runs, Cancel, Eject — following its cell view model's appearance.
private final class ReportCell: UICollectionViewListCell {
    /// What the trailing accessories show. They are set again only when it changes, so a progress
    /// update does not take a Cancel button away from under a finger.
    private struct AccessoryState: Equatable {
        var isRunning: Bool
        var showsEjectButton: Bool
        var isCancellable: Bool
        var hasChildren: Bool
    }

    private var disposeBag = DisposeBag()

    private var accessoryState: AccessoryState?

    private var cancelHandler: (() -> Void)?

    private var ejectHandler: (() -> Void)?

    private let activityIndicator = UIActivityIndicatorView(style: .medium)

    private lazy var cancelButton = makeAccessoryButton(systemName: "xmark.circle", accessibilityLabel: "Cancel") { [weak self] in
        guard let self else { return }
        cancelHandler?()
    }

    private lazy var ejectButton = makeAccessoryButton(systemName: "eject.circle", accessibilityLabel: "Eject") { [weak self] in
        guard let self else { return }
        ejectHandler?()
    }

    func bind(to node: ReportNode, cancelHandler: @escaping () -> Void, ejectHandler: @escaping () -> Void) {
        disposeBag = DisposeBag()
        self.cancelHandler = cancelHandler
        self.ejectHandler = ejectHandler
        let cellViewModel = node.cellViewModel
        cellViewModel.$appearance.asDriver().driveOnNext { [weak self] appearance in
            guard let self else { return }
            apply(appearance, isCancellable: cellViewModel.isCancellable, hasChildren: !node.children.isEmpty)
        }
        .disposed(by: disposeBag)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        disposeBag = DisposeBag()
    }

    private func apply(_ appearance: ReportCellViewModel.Appearance, isCancellable: Bool, hasChildren: Bool) {
        var content = defaultContentConfiguration()
        content.text = appearance.title
        content.textProperties.font = .preferredFont(forTextStyle: .subheadline)
        switch appearance.status {
        case .failed(let message):
            content.secondaryText = appearance.detail.isEmpty ? message : "\(appearance.detail) — \(message)"
            content.secondaryTextProperties.color = .systemRed
        case .none, .running:
            content.secondaryText = appearance.detail.isEmpty ? nil : appearance.detail
            content.secondaryTextProperties.color = .secondaryLabel
        }
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1)
        content.image = appearance.icon?.image
        content.imageProperties.tintColor = appearance.iconColor?.color
        content.imageProperties.maximumSize = CGSize(width: 18, height: 18)
        contentConfiguration = content
        accessibilityHint = appearance.toolTip

        let isRunning = if case .running = appearance.status { true } else { false }
        let newAccessoryState = AccessoryState(isRunning: isRunning, showsEjectButton: appearance.showsEjectButton, isCancellable: isCancellable, hasChildren: hasChildren)
        guard newAccessoryState != accessoryState else { return }
        accessoryState = newAccessoryState
        var accessories: [UICellAccessory] = []
        if isRunning {
            activityIndicator.startAnimating()
            accessories.append(.customView(configuration: .init(customView: activityIndicator, placement: .trailing())))
        } else {
            activityIndicator.stopAnimating()
        }
        if newAccessoryState.showsEjectButton {
            accessories.append(.customView(configuration: .init(customView: ejectButton, placement: .trailing())))
        }
        if isCancellable {
            accessories.append(.customView(configuration: .init(customView: cancelButton, placement: .trailing())))
        }
        if hasChildren {
            accessories.append(.outlineDisclosure())
        }
        self.accessories = accessories
    }

    private func makeAccessoryButton(systemName: String, accessibilityLabel: String, handler: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: systemName), for: .normal)
        button.tintColor = .secondaryLabel
        button.accessibilityLabel = accessibilityLabel
        button.addAction(UIAction { _ in handler() }, for: .primaryActionTriggered)
        button.sizeToFit()
        return button
    }
}

#endif
