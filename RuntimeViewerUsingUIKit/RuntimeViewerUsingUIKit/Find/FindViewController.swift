#if canImport(UIKit)

import UIKit
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication

/// The Find navigator of the iOS family (proposal `ios-sidebar-navigators`), bound to the same
/// `FindViewModel` as the Mac's page and laid out from the top:
///
/// - the mode path, a pull-down per component (`Find › Text › Containing`);
/// - the scope button, the Match Case toggle and, in Members mode, the member kind;
/// - the query field, whose magnifying glass lists the recent queries; Return searches;
/// - the summary, while there are results;
/// - the results' filter field, with Show Runtime Calls beside it in Callees mode;
/// - the results, an outline list.
///
/// A tapped result opens as a sidebar row does: beside the content it is a step of the tab's history,
/// in one column it starts the history over, so Back leads back here. A long press offers the row's
/// cross references, Open in New Tab and Copy. Find patterns have no field on UIKit, so a recent query
/// with patterns runs again as it was and the field shows each pattern by its name.
final class FindViewController<Route: FindNavigatorRoutable>: UIKitViewController<FindViewModel<Route>>, UICollectionViewDelegate, UITextFieldDelegate {
    // MARK: - Relays

    private let modePathChoiceSelectedRelay = PublishRelay<FindModePathChoice>()
    private let memberKindFilterSelectedRelay = PublishRelay<FindMemberKindFilter>()
    private let caseSensitiveToggledRelay = PublishRelay<Bool>()
    private let scopeMenuChoiceSelectedRelay = PublishRelay<FindScopeMenuChoice>()
    private let searchCommittedRelay = PublishRelay<FindQueryTerm>()
    private let recentQuerySelectedRelay = PublishRelay<FindQuery>()
    private let clearRecentQueriesSelectedRelay = PublishRelay<Void>()
    private let filterRelay = BehaviorRelay<NavigatorTextFilter>(value: NavigatorTextFilter(typedText: ""))
    private let resultClickedRelay = PublishRelay<FindResultNode>()
    private let resultClickedInCollapsedColumnRelay = PublishRelay<FindResultNode>()
    private let resultOpenedInNewTabRelay = PublishRelay<FindResultNode>()
    private let resultCollapsedRelay = PublishRelay<FindResultNode>()
    private let resultExpandedRelay = PublishRelay<FindResultNode>()
    private let resultsSelectedRelay = PublishRelay<[FindResultNode]>()
    private let crossReferenceCommandSelectedRelay = PublishRelay<FindCrossReferenceCommand>()
    private let runtimeHelperCallsToggledRelay = PublishRelay<Bool>()
    private let resultCopiedRelay = PublishRelay<FindResultNode>()

    // MARK: - Query Parameters

    private let modePathStackView = UIStackView()
    private let scopeButton = UIButton(type: .system)
    private let caseSensitiveButton = UIButton(type: .system)
    private let memberKindButton = UIButton(type: .system)
    private let queryField = UISearchTextField()
    private let recentQueriesButton = UIButton(type: .system)
    private let searchingIndicator = UIActivityIndicatorView(style: .medium)

    // MARK: - Results

    private let summaryLabel = UILabel()
    private let filterBar = UISearchBar()
    private let runtimeCallsButton = UIButton(type: .system)

    private lazy var resultsView: UICollectionView = {
        #if os(tvOS)
        var configuration = UICollectionLayoutListConfiguration(appearance: .grouped)
        #else
        var configuration = UICollectionLayoutListConfiguration(appearance: .sidebar)
        #endif
        configuration.backgroundColor = .clear
        return UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
    }()

    private lazy var resultsDataSource = makeResultsDataSource()

    /// What a row showed when it was last configured: its appearance and whether it had children.
    private struct ConfiguredRow: Equatable {
        var appearance: FindResultCellAppearance
        var hasChildren: Bool

        init(_ node: FindResultNode) {
            appearance = node.appearance
            hasChildren = !node.children.isEmpty
        }
    }

    /// Each shown row as it was last configured, to configure again only the rows that changed: rows
    /// are matched by identifier, so a row that keeps its identifier keeps its cell — and its
    /// disclosure, which has to follow children that came or went. Rows no longer shown are dropped.
    private var configuredRows: [String: ConfiguredRow] = [:]

    /// The latest node of each identifier in the results. The data source may keep the node it was
    /// first given under an identifier, so cells and the reports to the view model take this one.
    private var latestNodes: [String: FindResultNode] = [:]

    private func latestNode(for node: FindResultNode) -> FindResultNode {
        latestNodes[node.identifier] ?? node
    }

    /// The latest values the menus are built from when they open.
    private var query = FindQuery()
    private var modePath: [FindModePathComponent] = []
    private var scopeMenuItems: [FindScopeMenuItem] = []
    private var recentQueries: [FindQuery] = []
    private var showsRuntimeHelperCalls = false

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        let parameterRow = UIStackView(arrangedSubviews: [scopeButton, UIView(), memberKindButton, caseSensitiveButton]).then {
            $0.axis = .horizontal
            $0.spacing = 8
            $0.alignment = .center
        }
        let filterRow = UIStackView(arrangedSubviews: [filterBar, runtimeCallsButton]).then {
            $0.axis = .horizontal
            $0.spacing = 4
            $0.alignment = .center
        }

        hierarchy {
            modePathStackView
            parameterRow
            queryField
            summaryLabel
            filterRow
            resultsView
        }

        modePathStackView.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide).offset(8)
            make.leading.equalTo(view.safeAreaLayoutGuide).inset(16)
            make.trailing.lessThanOrEqualTo(view.safeAreaLayoutGuide).inset(16)
        }
        parameterRow.snp.makeConstraints { make in
            make.top.equalTo(modePathStackView.snp.bottom).offset(6)
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide).inset(16)
        }
        queryField.snp.makeConstraints { make in
            make.top.equalTo(parameterRow.snp.bottom).offset(8)
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide).inset(12)
        }
        summaryLabel.snp.makeConstraints { make in
            make.top.equalTo(queryField.snp.bottom).offset(8)
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide).inset(16)
        }
        filterRow.snp.makeConstraints { make in
            make.top.equalTo(summaryLabel.snp.bottom).offset(4)
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide).inset(4)
        }
        resultsView.snp.makeConstraints { make in
            make.top.equalTo(filterRow.snp.bottom)
            make.leading.trailing.bottom.equalToSuperview()
        }

        modePathStackView.do {
            $0.axis = .horizontal
            $0.spacing = 2
            $0.alignment = .center
        }
        scopeButton.do {
            $0.showsMenuAsPrimaryAction = true
            $0.titleLabel?.font = .preferredFont(forTextStyle: .footnote)
            $0.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else { return completion([]) }
                completion(FindMenus.menu(for: scopeMenuItems) { [scopeMenuChoiceSelectedRelay] choice in scopeMenuChoiceSelectedRelay.accept(choice) }.children)
            }])
        }
        memberKindButton.do {
            $0.showsMenuAsPrimaryAction = true
            $0.titleLabel?.font = .preferredFont(forTextStyle: .footnote)
            $0.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else { return completion([]) }
                completion(FindMenus.menu(forMemberKindFilter: query.memberKindFilter) { [memberKindFilterSelectedRelay] filter in memberKindFilterSelectedRelay.accept(filter) }.children)
            }])
        }
        caseSensitiveButton.do {
            $0.setTitle("Aa", for: .normal)
            $0.titleLabel?.font = .preferredFont(forTextStyle: .footnote).withSize(13)
            $0.accessibilityLabel = "Match Case"
            $0.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                caseSensitiveToggledRelay.accept(!query.isCaseSensitive)
            }, for: .primaryActionTriggered)
        }
        queryField.do {
            $0.delegate = self
            $0.returnKeyType = .search
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
            $0.smartQuotesType = .no
            $0.smartDashesType = .no
            // The spinner takes the trailing place only while a search runs, leaving it to the
            // clear button otherwise.
            $0.rightViewMode = .always
        }
        recentQueriesButton.do {
            $0.setImage(UIImage(systemName: "magnifyingglass"), for: .normal)
            $0.tintColor = .secondaryLabel
            $0.accessibilityLabel = "Recent Searches"
            $0.showsMenuAsPrimaryAction = true
            $0.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else { return completion([]) }
                completion(FindMenus.recentQueriesMenu(
                    for: recentQueries,
                    querySelected: { [weak self] query in
                        guard let self else { return }
                        // The chosen query replaces whatever was being typed, so the field shows it and
                        // Return runs it.
                        queryField.resignFirstResponder()
                        queryField.text = query.term.textWithPatternTitles
                        recentQuerySelectedRelay.accept(query)
                    },
                    clearSelected: { [clearRecentQueriesSelectedRelay] in clearRecentQueriesSelectedRelay.accept(()) }
                ).children)
            }])
        }
        queryField.leftView = recentQueriesButton
        queryField.leftViewMode = .always
        searchingIndicator.hidesWhenStopped = true

        summaryLabel.do {
            $0.font = .preferredFont(forTextStyle: .footnote)
            $0.textColor = .secondaryLabel
            $0.isHidden = true
        }
        filterBar.do {
            $0.placeholder = "Filter"
            $0.searchBarStyle = .minimal
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
        }
        runtimeCallsButton.do {
            $0.accessibilityLabel = "Show Runtime Calls"
            $0.isHidden = true
            $0.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                runtimeHelperCallsToggledRelay.accept(!showsRuntimeHelperCalls)
            }, for: .primaryActionTriggered)
        }

        resultsView.delegate = self
        _ = resultsDataSource
    }

    // MARK: - Bindings

    override func setupBindings(for viewModel: FindViewModel<Route>) {
        super.setupBindings(for: viewModel)
        // The coordinator binds the page before it first comes on screen; `viewDidLoad` sets the
        // controls' first state, which the bindings then take over, so it has to run first.
        loadViewIfNeeded()

        let input = FindViewModel<Route>.Input(
            modePathChoiceSelected: modePathChoiceSelectedRelay.asSignal(),
            memberKindFilterSelected: memberKindFilterSelectedRelay.asSignal(),
            caseSensitiveToggled: caseSensitiveToggledRelay.asSignal(),
            scopeMenuChoiceSelected: scopeMenuChoiceSelectedRelay.asSignal(),
            searchCommitted: searchCommittedRelay.asSignal(),
            recentQuerySelected: recentQuerySelectedRelay.asSignal(),
            clearRecentQueriesSelected: clearRecentQueriesSelectedRelay.asSignal(),
            filter: filterRelay.asDriver(),
            resultClicked: resultClickedRelay.asSignal(),
            resultClickedInCollapsedColumn: resultClickedInCollapsedColumnRelay.asSignal(),
            resultOpenedInNewTab: resultOpenedInNewTabRelay.asSignal(),
            resultCollapsed: resultCollapsedRelay.asSignal(),
            resultExpanded: resultExpandedRelay.asSignal(),
            resultsSelected: resultsSelectedRelay.asSignal(),
            crossReferenceCommandSelected: crossReferenceCommandSelectedRelay.asSignal(),
            runtimeHelperCallsToggled: runtimeHelperCallsToggledRelay.asSignal(),
            resultCopied: resultCopiedRelay.asSignal()
        )
        let output = viewModel.transform(input)

        filterBar.rx.text.asDriver().filterNil().map { NavigatorTextFilter(typedText: $0) }.coalescingKeystrokes()
            .drive(filterRelay)
            .disposed(by: rx.disposeBag)

        output.query.driveOnNext { [weak self] query in
            guard let self else { return }
            self.query = query
            caseSensitiveButton.tintColor = query.isCaseSensitive ? nil : .secondaryLabel
            caseSensitiveButton.accessibilityValue = query.isCaseSensitive ? "On" : "Off"
            memberKindButton.isHidden = query.mode != .members
            memberKindButton.setTitle(query.memberKindFilter.title, for: .normal)
            // The field shows the query unless the user is typing another one.
            if !queryField.isEditing {
                queryField.text = query.term.textWithPatternTitles
            }
        }
        .disposed(by: rx.disposeBag)

        output.modePath.driveOnNext { [weak self] modePath in
            guard let self else { return }
            self.modePath = modePath
            showModePath(modePath)
        }
        .disposed(by: rx.disposeBag)

        Driver.combineLatest(output.scopeTitle, output.isScopeAccented).driveOnNext { [weak self] scopeTitle, isScopeAccented in
            guard let self else { return }
            scopeButton.setTitle(scopeTitle, for: .normal)
            scopeButton.tintColor = isScopeAccented ? nil : .label
        }
        .disposed(by: rx.disposeBag)

        output.scopeMenuItems.driveOnNext { [weak self] scopeMenuItems in
            guard let self else { return }
            self.scopeMenuItems = scopeMenuItems
        }
        .disposed(by: rx.disposeBag)

        output.isScopeEnabled.drive(scopeButton.rx.isEnabled).disposed(by: rx.disposeBag)

        output.searchFieldPlaceholder.driveOnNext { [weak self] placeholder in
            guard let self else { return }
            queryField.placeholder = placeholder
        }
        .disposed(by: rx.disposeBag)

        output.recentQueries.driveOnNext { [weak self] recentQueries in
            guard let self else { return }
            self.recentQueries = recentQueries
        }
        .disposed(by: rx.disposeBag)

        output.presentation.driveOnNext { [weak self] presentation in
            guard let self else { return }
            apply(presentation)
        }
        .disposed(by: rx.disposeBag)

        output.summary.driveOnNext { [weak self] summary in
            guard let self else { return }
            summaryLabel.text = summary
            summaryLabel.isHidden = summary == nil
        }
        .disposed(by: rx.disposeBag)

        output.isSearching.driveOnNext { [weak self] isSearching in
            guard let self else { return }
            if isSearching {
                queryField.rightView = searchingIndicator
                searchingIndicator.startAnimating()
            } else {
                searchingIndicator.stopAnimating()
                queryField.rightView = nil
            }
        }
        .disposed(by: rx.disposeBag)

        output.focusSearchField.emitOnNext { [weak self] in
            guard let self else { return }
            queryField.becomeFirstResponder()
        }
        .disposed(by: rx.disposeBag)

        output.isFilterEnabled.driveOnNext { [weak self] isFilterEnabled in
            guard let self else { return }
            filterBar.isUserInteractionEnabled = isFilterEnabled
            filterBar.alpha = isFilterEnabled ? 1 : 0.4
        }
        .disposed(by: rx.disposeBag)

        output.isRuntimeHelperCallsToggleShown.not().drive(runtimeCallsButton.rx.isHidden).disposed(by: rx.disposeBag)

        output.showsRuntimeHelperCalls.driveOnNext { [weak self] showsRuntimeHelperCalls in
            guard let self else { return }
            self.showsRuntimeHelperCalls = showsRuntimeHelperCalls
            runtimeCallsButton.setImage(UIImage(systemName: showsRuntimeHelperCalls ? "gearshape.2.fill" : "gearshape.2"), for: .normal)
            runtimeCallsButton.accessibilityValue = showsRuntimeHelperCalls ? "On" : "Off"
        }
        .disposed(by: rx.disposeBag)
    }

    // MARK: - Query Field

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        // A query with patterns shows them as text; returned unchanged, it searches as it was.
        searchCommittedRelay.accept(FindQueryTerm.committed(fieldText: textField.text ?? "", showing: query.term))
        textField.resignFirstResponder()
        return true
    }

    // MARK: - Mode Path

    /// A pull-down per component of the path, `›` between them; a component without choices is a label.
    private func showModePath(_ modePath: [FindModePathComponent]) {
        for arrangedSubview in modePathStackView.arrangedSubviews {
            modePathStackView.removeArrangedSubview(arrangedSubview)
            arrangedSubview.removeFromSuperview()
        }
        for (componentIndex, component) in modePath.enumerated() {
            if componentIndex > 0 {
                let separatorLabel = UILabel()
                separatorLabel.text = "›"
                separatorLabel.textColor = .tertiaryLabel
                separatorLabel.font = .preferredFont(forTextStyle: .footnote)
                modePathStackView.addArrangedSubview(separatorLabel)
            }
            let componentButton = UIButton(type: .system)
            componentButton.setTitle(component.title, for: .normal)
            componentButton.titleLabel?.font = .preferredFont(forTextStyle: .footnote)
            componentButton.tintColor = component.isAccented ? nil : .label
            if let menu = FindMenus.menu(for: component, handler: { [modePathChoiceSelectedRelay] choice in modePathChoiceSelectedRelay.accept(choice) }) {
                componentButton.menu = menu
                componentButton.showsMenuAsPrimaryAction = true
            } else {
                componentButton.isEnabled = false
                componentButton.setTitleColor(.secondaryLabel, for: .disabled)
            }
            modePathStackView.addArrangedSubview(componentButton)
        }
    }

    // MARK: - Results

    private func makeResultsDataSource() -> UICollectionViewDiffableDataSource<Int, FindResultNode> {
        let cellRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, FindResultNode> { [weak self] cell, _, node in
            guard let self else { return }
            configure(cell, for: latestNode(for: node))
        }
        let dataSource = UICollectionViewDiffableDataSource<Int, FindResultNode>(collectionView: resultsView) { collectionView, indexPath, node in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: node)
        }
        dataSource.sectionSnapshotHandlers.willExpandItem = { [weak self] node in
            guard let self else { return }
            resultExpandedRelay.accept(latestNode(for: node))
        }
        dataSource.sectionSnapshotHandlers.willCollapseItem = { [weak self] node in
            guard let self else { return }
            resultCollapsedRelay.accept(latestNode(for: node))
        }
        return dataSource
    }

    private func configure(_ cell: UICollectionViewListCell, for node: FindResultNode) {
        let appearance = node.appearance
        configuredRows[node.identifier] = ConfiguredRow(node)
        var content = cell.defaultContentConfiguration()
        content.attributedText = appearance.title.attributedString(in: .findResult(.navigator))
        content.textProperties.numberOfLines = appearance.allowsWrapping ? 0 : 1
        content.image = appearance.icon?.image(size: FindResultCellStyle.Metrics.navigator.iconSize)
        content.imageProperties.tintColor = appearance.iconColor?.color ?? FindResultCellStyle.iconTintColor
        content.imageProperties.maximumSize = CGSize(width: FindResultCellStyle.Metrics.navigator.iconSize, height: FindResultCellStyle.Metrics.navigator.iconSize)
        cell.contentConfiguration = content
        cell.contentView.alpha = appearance.isSecondary ? 0.6 : 1
        cell.accessories = node.children.isEmpty ? [] : [.outlineDisclosure()]
    }

    /// Shows the presentation's rows, expands what it names and puts the selection back. A row on
    /// screen whose appearance or children changed under the same identifier is configured again in
    /// place — not through a reconfiguring snapshot, which would be a flat one over the outline's
    /// section snapshot; a row off screen is configured from the latest node when it comes on.
    private func apply(_ presentation: FindResultsPresentation) {
        var nodesByIdentifier: [String: FindResultNode] = [:]
        func record(_ nodes: [FindResultNode]) {
            for node in nodes {
                nodesByIdentifier[node.identifier] = node
                record(node.children)
            }
        }
        record(presentation.nodes)
        latestNodes = nodesByIdentifier
        configuredRows = configuredRows.filter { nodesByIdentifier[$0.key] != nil }
        resultsDataSource.apply(presentation.sectionSnapshot(), to: 0, animatingDifferences: false) { [weak self] in
            guard let self else { return }
            for indexPath in resultsView.indexPathsForVisibleItems {
                guard let shownNode = resultsDataSource.itemIdentifier(for: indexPath),
                      let configuredRow = configuredRows[shownNode.identifier],
                      let cell = resultsView.cellForItem(at: indexPath) as? UICollectionViewListCell
                else { continue }
                let node = latestNode(for: shownNode)
                if configuredRow != ConfiguredRow(node) {
                    configure(cell, for: node)
                }
            }
            presentation.applySelection(to: resultsView, dataSource: resultsDataSource)
        }
    }

    /// Whether the results share one column with the content: a tapped row then starts the tab's
    /// history over, so Back leads back to the results. A page outside a split view counts as one
    /// column.
    private var sharesColumnWithContent: Bool {
        splitViewController?.isCollapsed ?? true
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let shownNode = resultsDataSource.itemIdentifier(for: indexPath) else { return }
        let node = latestNode(for: shownNode)
        resultsSelectedRelay.accept([node])
        if sharesColumnWithContent {
            resultClickedInCollapsedColumnRelay.accept(node)
        } else {
            resultClickedRelay.accept(node)
        }
    }

    #if !os(tvOS)
    /// A row's long-press menu, as the Mac's: the cross references the row can start from, then Open
    /// in New Tab where the row opens something, then Copy.
    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard indexPaths.count == 1, let shownNode = resultsDataSource.itemIdentifier(for: indexPaths[0]) else { return nil }
        let node = latestNode(for: shownNode)
        let crossReferenceActions: [UIMenuElement] = node.crossReferenceModes.map { mode in
            UIAction(title: "Find \(mode.title)") { [weak self] _ in
                guard let self else { return }
                crossReferenceCommandSelectedRelay.accept(FindCrossReferenceCommand(node: node, mode: mode))
            }
        }
        var otherActions: [UIMenuElement] = []
        if node.canOpenInNewTab {
            otherActions.append(UIAction(title: RuntimeObjectAction.openInNewTab.menuTitle, image: RuntimeObjectAction.openInNewTab.menuImage) { [weak self] _ in
                guard let self else { return }
                resultOpenedInNewTabRelay.accept(node)
            })
        }
        otherActions.append(UIAction(title: "Copy", image: RuntimeObjectAction.copyName.menuImage) { [weak self] _ in
            guard let self else { return }
            resultCopiedRelay.accept(node)
        })
        return UIContextMenuConfiguration(actionProvider: { _ in
            UIMenu(children: [
                UIMenu(options: .displayInline, children: crossReferenceActions),
                UIMenu(options: .displayInline, children: otherActions),
            ])
        })
    }
    #endif
}

#endif
