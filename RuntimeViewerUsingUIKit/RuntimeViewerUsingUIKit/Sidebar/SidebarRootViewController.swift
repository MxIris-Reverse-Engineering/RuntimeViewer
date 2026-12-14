#if canImport(UIKit)

import UIKit
import RuntimeViewerCore
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication

/// A list of images: the image list's navigator and the bookmarks' (proposal `ios-sidebar-navigators`).
/// A tap on an image switches the document's image; a long press on a row brings up the image commands
/// a window of the iOS family can carry out (`imageActionsInIOSFamilyWindow(for:)`), then the page's
/// own (`additionalMenuElements(for:)`) — Add to Bookmarks on the image list, the bookmark commands on
/// the bookmarks.
class SidebarRootViewController<ViewModel: SidebarRootViewModel>: UIKitViewController<ViewModel>, UICollectionViewDelegate {
    let collectionView: UICollectionView = {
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
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
        return collectionView
    }()

    /// Shown over the list while it has no rows: the bookmarks' "No Bookmarks". Hidden until a binding
    /// says otherwise: the bindings run before the view loads, so nothing in `viewDidLoad` may set it.
    let emptyLabel = UILabel().then { $0.isHidden = true }

    private let imageActionRequestedRelay = PublishRelay<(action: RuntimeImageAction, node: RuntimeImageNode)>()

    override func viewDidLoad() {
        super.viewDidLoad()

        hierarchy {
            collectionView
            emptyLabel
        }

        // Down to the bottom edge: the list scrolls under the home indicator, its safe area keeping
        // the last row clear of it.
        collectionView.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide)
            make.leading.trailing.bottom.equalToSuperview()
        }

        emptyLabel.snp.makeConstraints { make in
            make.center.equalTo(view.safeAreaLayoutGuide)
        }

        emptyLabel.do {
            $0.textColor = .secondaryLabel
            $0.font = .preferredFont(forTextStyle: .body)
        }

        if #unavailable(iOS 26.0) {
            if traitCollection.userInterfaceIdiom == .phone {
                view.backgroundColor = .systemBackground
                collectionView.backgroundColor = .systemBackground
            } else {
                view.backgroundColor = .secondarySystemBackground
                collectionView.backgroundColor = .secondarySystemBackground
            }
        }
    }

    override func setupBindings(for viewModel: ViewModel) {
        super.setupBindings(for: viewModel)

        // The rows' long-press menu (`collectionView(_:contextMenuConfigurationForItemsAt:point:)`),
        // behind RxCocoa's delegate proxy, which `modelSelected` observes too.
        collectionView.rx.setDelegate(self).disposed(by: rx.disposeBag)

        let input = SidebarRootViewModel.Input(
            clickedNode: collectionView.rx.modelSelected(SidebarRootCellViewModel.self).asSignal(),
            selectedNode: .never(),
            filter: .never(),
            imageActionRequested: imageActionRequestedRelay.asSignal()
        )

        let output = viewModel.transform(input)

        output.nodes.drive(collectionView.rx.nodes(source:)) { (collectionView: UICollectionView, indexPath: IndexPath, viewModel: SidebarRootCellViewModel, cell: UICollectionViewListCell) in
            var content = cell.defaultContentConfiguration()
            content.textProperties.allowsDefaultTighteningForTruncation = false
            content.attributedText = viewModel.appearance.name.attributedString(in: .list)
            content.image = viewModel.appearance.icon?.image
            content.imageProperties.tintColor = viewModel.appearance.iconColor.color
            cell.contentConfiguration = content
            cell.indentationWidth = 8
        }
        .disposed(by: rx.disposeBag)

        output.nodes.map { Optional.some($0) }.drive(collectionView.rx.filteredNodes).disposed(by: rx.disposeBag)
    }

    /// The commands the page adds after the image commands on `cellViewModel`'s row; none by default.
    func additionalMenuElements(for cellViewModel: SidebarRootCellViewModel) -> [UIMenuElement] {
        []
    }

    #if !os(tvOS)
    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard indexPaths.count == 1, let indexPath = indexPaths.first,
              let viewModel,
              let cellViewModel: SidebarRootCellViewModel = try? collectionView.rx.model(at: indexPath)
        else { return nil }
        let node = cellViewModel.node
        let imageActions = viewModel.imageActionsInIOSFamilyWindow(for: node).map { action in
            UIAction(title: action.menuTitle, image: action.menuImage) { [weak self] _ in
                guard let self else { return }
                imageActionRequestedRelay.accept((action, node))
            }
        }
        let additionalElements = additionalMenuElements(for: cellViewModel)
        guard !imageActions.isEmpty || !additionalElements.isEmpty else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in
            UIMenu(children: [
                UIMenu(options: .displayInline, children: imageActions),
                UIMenu(options: .displayInline, children: additionalElements),
            ])
        })
    }
    #endif
}

/// The image list's navigator: the engine's images, which Add to Bookmarks files under the engine.
final class SidebarRootDirectoryViewController: SidebarRootViewController<SidebarRootDirectoryViewModel> {
    private let addBookmarkRelay = PublishRelay<SidebarRootCellViewModel>()

    override func setupBindings(for viewModel: SidebarRootDirectoryViewModel) {
        super.setupBindings(for: viewModel)
        _ = viewModel.transform(SidebarRootDirectoryViewModel.Input(addBookmark: addBookmarkRelay.asSignal()))
    }

    override func additionalMenuElements(for cellViewModel: SidebarRootCellViewModel) -> [UIMenuElement] {
        guard cellViewModel.node.isLeaf else { return [] }
        return [
            UIAction(title: "Add to Bookmarks", image: UIImage(systemName: "bookmark")) { [weak self] _ in
                guard let self else { return }
                addBookmarkRelay.accept(cellViewModel)
            },
        ]
    }
}

/// The bookmarks navigator: the images bookmarked under the engine, which a row's menu removes or moves.
final class SidebarRootBookmarkViewController: SidebarRootViewController<SidebarRootBookmarkViewModel> {
    private let moveBookmarkRelay = PublishRelay<ListMove>()

    private let removeBookmarkRelay = PublishRelay<SidebarRootCellViewModel>()

    private var isMoveBookmarkEnabled = false

    override func setupBindings(for viewModel: SidebarRootBookmarkViewModel) {
        super.setupBindings(for: viewModel)
        emptyLabel.text = "No Bookmarks"
        let output = viewModel.transform(SidebarRootBookmarkViewModel.Input(
            moveBookmark: moveBookmarkRelay.asSignal(),
            removeBookmark: removeBookmarkRelay.asSignal()
        ))
        output.isBookmarkEmpty.not().drive(emptyLabel.rx.isHidden).disposed(by: rx.disposeBag)
        output.isMoveBookmarkEnabled.driveOnNext { [weak self] isMoveBookmarkEnabled in
            guard let self else { return }
            self.isMoveBookmarkEnabled = isMoveBookmarkEnabled
        }
        .disposed(by: rx.disposeBag)
    }

    override func additionalMenuElements(for cellViewModel: SidebarRootCellViewModel) -> [UIMenuElement] {
        bookmarkMenuElements(
            rowIndex: viewModel?.nodes.firstIndex { $0 === cellViewModel },
            rowCount: viewModel?.nodes.count ?? 0,
            isMoveEnabled: isMoveBookmarkEnabled,
            move: { [moveBookmarkRelay] listMove in moveBookmarkRelay.accept(listMove) },
            remove: { [removeBookmarkRelay] in removeBookmarkRelay.accept(cellViewModel) }
        )
    }
}

/// A bookmark row's commands: Move Up and Move Down while the list is not filtered and the row can
/// move, then Remove from Bookmarks. None for a row that is no bookmark itself (`rowIndex` is `nil`),
/// such as a specialization listed under one.
func bookmarkMenuElements(rowIndex: Int?, rowCount: Int, isMoveEnabled: Bool, move: @escaping (ListMove) -> Void, remove: @escaping () -> Void) -> [UIMenuElement] {
    guard let rowIndex else { return [] }
    var elements: [UIMenuElement] = []
    if isMoveEnabled {
        let moveUp = UIAction(title: "Move Up", image: UIImage(systemName: "arrow.up"), attributes: rowIndex > 0 ? [] : .disabled) { _ in
            move(ListMove(sourceOffsets: IndexSet(integer: rowIndex), destinationOffset: rowIndex - 1))
        }
        let moveDown = UIAction(title: "Move Down", image: UIImage(systemName: "arrow.down"), attributes: rowIndex < rowCount - 1 ? [] : .disabled) { _ in
            move(ListMove(sourceOffsets: IndexSet(integer: rowIndex), destinationOffset: rowIndex + 2))
        }
        elements.append(UIMenu(options: .displayInline, children: [moveUp, moveDown]))
    }
    elements.append(UIAction(title: "Remove from Bookmarks", image: UIImage(systemName: "bookmark.slash"), attributes: .destructive) { _ in remove() })
    return elements
}

#endif
