#if canImport(UIKit)

import UIKit
import RuntimeViewerCore
import RuntimeViewerUI
import RuntimeViewerApplication
import RuntimeViewerArchitectures

class SidebarRuntimeObjectViewController<ViewModel: SidebarRuntimeObjectViewModel>: UIKitViewController<ViewModel>, UICollectionViewDelegate {
    @MagicViewLoading
    var imageTabBarController = UITabBarController()

    let imageNotLoadedView = ImageLoadableView()

    let imageLoadingView = ImageLoadingView()

    let imageLoadedView = ImageLoadedView()

    let imageLoadErrorView = ImageLoadableView()

    private let runtimeObjectClickedRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()

    private let runtimeObjectClickedInCollapsedColumnRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()

    private let runtimeObjectActionRequestedRelay = PublishRelay<RuntimeObjectActionRequest>()

    private let runtimeObjectActionRequestedInCollapsedColumnRelay = PublishRelay<RuntimeObjectActionRequest>()

    /// Whether the list and the content share one column — an iPhone, or an iPad window too narrow
    /// for both. Read when a row is clicked or a command chosen in its menu, since a window can change
    /// between the two at any time.
    /// A list outside a split view counts as sharing one: Back from the object then leads back to it.
    private var sharesColumnWithContent: Bool {
        splitViewController?.isCollapsed ?? true
    }

    /// Whether the list groups its objects under a header per kind. The bookmarks keep the order
    /// they are stored in, which Move Up and Move Down follow, so they show one flat list, as the
    /// Mac's bookmarks do.
    var groupsObjectsByKind: Bool { true }

    /// The text over an empty list when it is not the view model's: the bookmarks' "No Bookmarks".
    var emptyListText: String? { nil }

    override func viewDidLoad() {
        super.viewDidLoad()

        hierarchy {
            imageTabBarController
        }

        // Down to the bottom edge: the list scrolls under the home indicator, its safe area keeping
        // the last row clear of it.
        imageTabBarController.view.snp.makeConstraints { make in
            make.top.leading.trailing.equalTo(view.safeAreaLayoutGuide)
            make.bottom.equalToSuperview()
        }

        if #available(iOS 18.0, *) {
            imageTabBarController.isTabBarHidden = true
        } else {
            imageTabBarController.tabBar.isHidden = true
        }

        imageTabBarController.view.backgroundColor = .clear

        imageTabBarController.viewControllers = [
            UIViewController(view: imageNotLoadedView),
            UIViewController(view: imageLoadingView),
            UIViewController(view: imageLoadedView),
            UIViewController(view: imageLoadErrorView),
        ]

        if #unavailable(iOS 26.0) {
            if traitCollection.userInterfaceIdiom == .phone {
                view.backgroundColor = .systemBackground
            } else {
                view.backgroundColor = .secondarySystemBackground
            }
        }
    }

    override func setupBindings(for viewModel: ViewModel) {
        super.setupBindings(for: viewModel)

        // Beside the content a click adds a step to the tab's history; sharing one column with it,
        // the object replaces the history, so Back leads straight back to this list.
        imageLoadedView.listView.rx.modelSelected(SidebarRuntimeObjectCellViewModel.self).asSignal()
            .emitOnNextMainActor { [weak self] cellViewModel in
                guard let self else { return }
                if sharesColumnWithContent {
                    runtimeObjectClickedInCollapsedColumnRelay.accept(cellViewModel)
                } else {
                    runtimeObjectClickedRelay.accept(cellViewModel)
                }
            }
            .disposed(by: rx.disposeBag)

        // The rows' context menu (`collectionView(_:contextMenuConfigurationForItemsAt:point:)`).
        // The data source binding below forwards the list's delegate through RxCocoa's proxy, which
        // `modelSelected` observes too; this view controller sits behind it.
        imageLoadedView.listView.rx.setDelegate(self).disposed(by: rx.disposeBag)

        let input = ViewModel.Input(
            runtimeObjectClicked: runtimeObjectClickedRelay.asSignal(),
            runtimeObjectClickedInCollapsedColumn: runtimeObjectClickedInCollapsedColumnRelay.asSignal(),
            // Open in New Tab comes through `runtimeObjectActionRequested` with the other commands.
            runtimeObjectOpenedInNewTab: .empty(),
            loadImageClicked: Signal.of(
                imageNotLoadedView.loadImageButton.rx.tap.asSignal(),
                imageLoadErrorView.loadImageButton.rx.tap.asSignal()
            ).merge(),
            filter: imageLoadedView.filterField.rx.text.asDriver().filterNil().map { NavigatorTextFilter(typedText: $0) }.coalescingKeystrokes(),
            // No Match Case control on iOS, so pin it off: case-insensitive
            // search, the platform default. This constant has to flip with
            // any change to the flag's polarity — it was missed the last
            // time (PR #88 review) and shipped iOS a case-sensitive search.
            isSearchCaseSensitive: .just(false),
            runtimeObjectActionRequested: runtimeObjectActionRequestedRelay.asSignal(),
            runtimeObjectActionRequestedInCollapsedColumn: runtimeObjectActionRequestedInCollapsedColumnRelay.asSignal()
        )

        let output = viewModel.transform(input)

        let configureCell = { (_: UICollectionView, _: IndexPath, viewModel: SidebarRuntimeObjectCellViewModel, cell: UICollectionViewListCell) in
            var content = cell.defaultContentConfiguration()
            content.textProperties.allowsDefaultTighteningForTruncation = false
            content.attributedText = viewModel.appearance.title.attributedString(in: .list)
            content.image = viewModel.appearance.primaryIcon?.image
            cell.contentConfiguration = content
        }

        if groupsObjectsByKind {
            let sectionsSource = output.runtimeObjectSections
                .asObservable()
                .map { sections in
                    sections.map { CollectionViewOutlineSection(id: $0, nodes: $0.objects) }
                }

            imageLoadedView.listView.rx.sections(source: sectionsSource)(
                { (headerCell: UICollectionViewListCell, section: SidebarRuntimeObjectSection) in
                    #if os(tvOS)
                    var content = UIListContentConfiguration.groupedHeader()
                    #else
                    var content = UIListContentConfiguration.sidebarHeader()
                    #endif
                    content.text = section.title
                    headerCell.contentConfiguration = content
                },
                configureCell
            )
            .disposed(by: rx.disposeBag)
        } else {
            imageLoadedView.listView.collectionViewLayout = ImageLoadedView.makeListLayout(showsSectionHeaders: false)
            imageLoadedView.listView.rx.nodes(source: output.runtimeObjects.asObservable())(configureCell).disposed(by: rx.disposeBag)
        }

        output.errorText.drive(imageLoadErrorView.titleLabel.rx.text).disposed(by: rx.disposeBag)

        output.notLoadedText.drive(imageNotLoadedView.titleLabel.rx.text).disposed(by: rx.disposeBag)

        if let emptyListText {
            imageLoadedView.emptyLabel.text = emptyListText
        } else {
            output.emptyText.drive(imageLoadedView.emptyLabel.rx.text).disposed(by: rx.disposeBag)
        }

        output.isEmpty.drive(imageLoadedView.filterField.rx.isHidden).disposed(by: rx.disposeBag)

        output.isEmpty.not().drive(imageLoadedView.emptyLabel.rx.isHidden).disposed(by: rx.disposeBag)

        output.loadState.map { $0.index }.drive(imageTabBarController.rx.selectedIndex).disposed(by: rx.disposeBag)
    }

    #if !os(tvOS)
    /// A row's long-press menu: the commands a window with one editor pane offers on its object
    /// (`RuntimeObjectAction.actionsInSinglePaneWindow(for:)`). Only for one object's row — never for
    /// several selected at once. A command chosen while the list shares one column with the content
    /// goes through the view model's collapsed-column input, so Back from what it opens leads back
    /// to this list.
    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard indexPaths.count == 1, let indexPath = indexPaths.first,
              let cellViewModel: SidebarRuntimeObjectCellViewModel = try? collectionView.rx.model(at: indexPath)
        else { return nil }
        let runtimeObject = cellViewModel.runtimeObject
        let actions = RuntimeObjectAction.actionsInSinglePaneWindow(for: runtimeObject)
        let additionalElements = additionalMenuElements(for: cellViewModel)
        guard !actions.isEmpty || !additionalElements.isEmpty else { return nil }
        let objectActions = actions.map { action in
            UIAction(title: action.menuTitle, image: action.menuImage) { [weak self] _ in
                guard let self else { return }
                let request = RuntimeObjectActionRequest(action: action, runtimeObject: runtimeObject)
                if sharesColumnWithContent {
                    runtimeObjectActionRequestedInCollapsedColumnRelay.accept(request)
                } else {
                    runtimeObjectActionRequestedRelay.accept(request)
                }
            }
        }
        return UIContextMenuConfiguration(actionProvider: { _ in
            UIMenu(children: [
                UIMenu(options: .displayInline, children: objectActions),
                UIMenu(options: .displayInline, children: additionalElements),
            ])
        })
    }
    #endif

    /// The commands the page adds after the object commands on `cellViewModel`'s row: Add to
    /// Bookmarks on the object list, the bookmark commands on the bookmarks (proposal
    /// `ios-sidebar-navigators`); none by default.
    func additionalMenuElements(for cellViewModel: SidebarRuntimeObjectCellViewModel) -> [UIMenuElement] {
        []
    }
}

extension RuntimeImageLoadState {
    var index: Int {
        switch self {
        case .notLoaded:
            0
        case .loading:
            1
        case .loaded:
            2
        case .loadError:
            3
        case .unknown:
            4
        }
    }
}

extension SidebarRuntimeObjectViewController {
    class ImageLoadingView: XiblessView {
        let loadingIndicator: MaterialLoadingIndicator = .init(radius: 25, color: .tintColor)

        override init(frame frameRect: CGRect) {
            super.init(frame: frameRect)

            hierarchy {
                loadingIndicator
            }

            loadingIndicator.snp.makeConstraints { make in
                make.center.equalToSuperview()
                make.size.equalTo(50)
            }

            loadingIndicator.startAnimating()
        }
    }

    class ImageLoadedView: XiblessView {
        #if os(tvOS)
        let filterField = UISearchBar.make()
        #else
        /// The field every navigator filters with, in the lists' 16-point margins.
        let filterField = NavigatorFilterField()
        #endif

        let listView = UICollectionView(frame: .zero, collectionViewLayout: makeListLayout(showsSectionHeaders: true))

        /// The list's layout, with a header per kind section (see `runtimeObjectSections`) or none.
        static func makeListLayout(showsSectionHeaders: Bool) -> UICollectionViewLayout {
            #if os(tvOS)
            var configuration = UICollectionLayoutListConfiguration(appearance: .grouped)
            #else
            var configuration = UICollectionLayoutListConfiguration(appearance: .sidebar)
            #endif
            if #available(iOS 26.0, *) {
                configuration.backgroundColor = .clear
            } else {
                configuration.backgroundColor = UIDevice.current.userInterfaceIdiom == .phone ? .systemBackground : .secondarySystemBackground
            }
            configuration.headerMode = showsSectionHeaders ? .supplementary : .none
            return UICollectionViewCompositionalLayout.list(using: configuration)
        }

        let emptyLabel = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)

            hierarchy {
                filterField
                listView
                emptyLabel
            }

            filterField.snp.makeConstraints { make in
                make.top.equalToSuperview()
                make.left.right.equalToSuperview().inset(16)
            }

            // The list spans the page's width and reaches its bottom edge, as the image list does:
            // its sidebar appearance insets the rows by itself.
            listView.snp.makeConstraints { make in
                make.top.equalTo(filterField.snp.bottom).offset(8)
                make.bottom.left.right.equalToSuperview()
            }

            emptyLabel.snp.makeConstraints { make in
                make.center.equalToSuperview()
                make.left.right.equalToSuperview().inset(16)
            }

            emptyLabel.do {
                $0.textAlignment = .center
                $0.numberOfLines = 0
            }

            #if os(tvOS)
            filterField.do {
                $0.backgroundImage = .image(withColor: .clear)
            }
            #endif
        }
    }

    class ImageLoadableView: XiblessView {
        let titleLabel = UILabel()

        let loadImageButton = UIButton(type: .system)

        lazy var contentView = VStackView(alignment: .center, spacing: 10) {
            titleLabel
            loadImageButton
        }

        override init(frame frameRect: CGRect) {
            super.init(frame: frameRect)

            hierarchy {
                contentView
            }

            contentView.snp.makeConstraints { make in
                make.center.equalToSuperview()
                make.width.equalTo(200)
            }

            titleLabel.do {
                $0.textAlignment = .center
                $0.numberOfLines = 0
            }

            loadImageButton.do {
                $0.configuration = .tinted()
                $0.setTitle("Load now", for: .normal)
            }
        }
    }
}

/// An image's object list, which Add to Bookmarks files under the image.
final class SidebarRuntimeObjectListViewController: SidebarRuntimeObjectViewController<SidebarRuntimeObjectListViewModel> {
    private let addBookmarkRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()

    override func setupBindings(for viewModel: SidebarRuntimeObjectListViewModel) {
        super.setupBindings(for: viewModel)
        _ = viewModel.transform(SidebarRuntimeObjectListViewModel.Input(addBookmark: addBookmarkRelay.asSignal()))
    }

    override func additionalMenuElements(for cellViewModel: SidebarRuntimeObjectCellViewModel) -> [UIMenuElement] {
        [
            UIAction(title: "Add to Bookmarks", image: UIImage(systemName: "bookmark")) { [weak self] _ in
                guard let self else { return }
                addBookmarkRelay.accept(cellViewModel)
            },
        ]
    }
}

/// An image's bookmarked objects, in the order they are stored, which a row's menu removes or moves.
final class SidebarRuntimeObjectBookmarkViewController: SidebarRuntimeObjectViewController<SidebarRuntimeObjectBookmarkViewModel> {
    override var groupsObjectsByKind: Bool { false }

    override var emptyListText: String? { "No Bookmarks" }

    private let moveBookmarkRelay = PublishRelay<ListMove>()

    private let removeBookmarkRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()

    private var isMoveBookmarkEnabled = false

    override func setupBindings(for viewModel: SidebarRuntimeObjectBookmarkViewModel) {
        super.setupBindings(for: viewModel)
        let output = viewModel.transform(SidebarRuntimeObjectBookmarkViewModel.Input(
            moveBookmark: moveBookmarkRelay.asSignal(),
            removeBookmark: removeBookmarkRelay.asSignal()
        ))
        output.isMoveBookmarkEnabled.driveOnNext { [weak self] isMoveBookmarkEnabled in
            guard let self else { return }
            self.isMoveBookmarkEnabled = isMoveBookmarkEnabled
        }
        .disposed(by: rx.disposeBag)
    }

    override func additionalMenuElements(for cellViewModel: SidebarRuntimeObjectCellViewModel) -> [UIMenuElement] {
        bookmarkMenuElements(
            rowIndex: viewModel?.nodes.firstIndex { $0 === cellViewModel },
            rowCount: viewModel?.nodes.count ?? 0,
            isMoveEnabled: isMoveBookmarkEnabled,
            move: { [moveBookmarkRelay] listMove in moveBookmarkRelay.accept(listMove) },
            remove: { [removeBookmarkRelay] in removeBookmarkRelay.accept(cellViewModel) }
        )
    }
}

#endif
