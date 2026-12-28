#if canImport(UIKit)

import UIKit
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication

/// The Find navigator's Custom Scope… sheet in the iOS family (proposal `ios-sidebar-navigators`),
/// bound to the same `FindScopeChooserViewModel` as the Mac's: the images that can be searched, each
/// with what it holds, checked for the scope; a filter field above them; Cancel and Done in the
/// navigation bar, Done dimmed while nothing is checked.
final class FindScopeChooserViewController<Route: FindNavigatorRoutable>: UIKitViewController<FindScopeChooserViewModel<Route>>, UICollectionViewDelegate {
    private let filterStringRelay = BehaviorRelay<String>(value: "")
    private let selectionChangedRelay = PublishRelay<Set<String>>()
    private let doneRelay = PublishRelay<Void>()
    private let cancelRelay = PublishRelay<Void>()

    private let filterBar = UISearchBar()

    private lazy var imagesView: UICollectionView = {
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.backgroundColor = .clear
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
        collectionView.allowsMultipleSelection = true
        return collectionView
    }()

    private lazy var imagesDataSource = makeImagesDataSource()

    private var rowsByImagePath: [String: FindScopeImageCellViewModel] = [:]

    /// The images checked, as the view model last said; a selection the list puts back is not reported.
    private var selectedImagePaths: Set<String> = []

    private lazy var doneItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
        guard let self else { return }
        doneRelay.accept(())
    })

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Custom Scope"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            cancelRelay.accept(())
        })
        navigationItem.rightBarButtonItem = doneItem

        hierarchy {
            filterBar
            imagesView
        }
        filterBar.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide)
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide)
        }
        imagesView.snp.makeConstraints { make in
            make.top.equalTo(filterBar.snp.bottom)
            make.leading.trailing.bottom.equalToSuperview()
        }
        filterBar.do {
            $0.placeholder = "Filter"
            $0.searchBarStyle = .minimal
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
        }
        imagesView.delegate = self
        _ = imagesDataSource
    }

    override func setupBindings(for viewModel: FindScopeChooserViewModel<Route>) {
        super.setupBindings(for: viewModel)

        filterBar.rx.text.asDriver().filterNil().drive(filterStringRelay).disposed(by: rx.disposeBag)

        let output = viewModel.transform(FindScopeChooserViewModel<Route>.Input(
            filterString: filterStringRelay.asDriver(),
            selectionChanged: selectionChangedRelay.asSignal(),
            okClicked: doneRelay.asSignal(),
            cancelClicked: cancelRelay.asSignal(),
            rowDoubleClicked: .empty()
        ))

        output.rows.driveOnNext { [weak self] rows in
            guard let self else { return }
            rowsByImagePath = Dictionary(rows.map { ($0.imagePath, $0) }, uniquingKeysWith: { first, _ in first })
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(rows.map(\.imagePath), toSection: 0)
            imagesDataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
                guard let self else { return }
                showSelection()
            }
        }
        .disposed(by: rx.disposeBag)

        output.selectedImagePaths.driveOnNext { [weak self] selectedImagePaths in
            guard let self else { return }
            self.selectedImagePaths = selectedImagePaths
            showSelection()
        }
        .disposed(by: rx.disposeBag)

        output.isOKEnabled.drive(doneItem.rx.isEnabled).disposed(by: rx.disposeBag)

        output.revealedImagePath.emitOnNext { [weak self] imagePath in
            guard let self, let indexPath = imagesDataSource.indexPath(for: imagePath) else { return }
            imagesView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        }
        .disposed(by: rx.disposeBag)
    }

    private func makeImagesDataSource() -> UICollectionViewDiffableDataSource<Int, String> {
        let cellRegistration = UICollectionView.CellRegistration<FindScopeImageCell, String> { [weak self] cell, _, imagePath in
            guard let self, let row = rowsByImagePath[imagePath] else { return }
            cell.bind(to: row)
        }
        return UICollectionViewDiffableDataSource<Int, String>(collectionView: imagesView) { collectionView, indexPath, imagePath in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: imagePath)
        }
    }

    /// Checks the rows of `selectedImagePaths` that the filter shows, without reporting it.
    private func showSelection() {
        let indexPathsToSelect = Set(selectedImagePaths.compactMap { imagesDataSource.indexPath(for: $0) })
        let selectedIndexPaths = Set(imagesView.indexPathsForSelectedItems ?? [])
        for indexPath in selectedIndexPaths.subtracting(indexPathsToSelect) {
            imagesView.deselectItem(at: indexPath, animated: false)
        }
        for indexPath in indexPathsToSelect.subtracting(selectedIndexPaths) {
            imagesView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        }
    }

    private func reportSelection() {
        let selectedImagePaths = Set((imagesView.indexPathsForSelectedItems ?? []).compactMap { imagesDataSource.itemIdentifier(for: $0) })
        selectionChangedRelay.accept(selectedImagePaths)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        reportSelection()
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        reportSelection()
    }
}

/// A row of the Custom Scope… sheet: the image's name, and under it what the image holds as it changes
/// — waiting, building, not indexed — following its cell view model's `status`.
private final class FindScopeImageCell: UICollectionViewListCell {
    private var disposeBag = DisposeBag()

    func bind(to row: FindScopeImageCellViewModel) {
        disposeBag = DisposeBag()
        accessories = [.multiselect(displayed: .always)]
        row.$status.asDriver().driveOnNext { [weak self] status in
            guard let self else { return }
            var content = defaultContentConfiguration()
            content.text = row.name
            content.secondaryText = status.isEmpty ? nil : status
            content.secondaryTextProperties.color = .secondaryLabel
            contentConfiguration = content
        }
        .disposed(by: disposeBag)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        disposeBag = DisposeBag()
    }
}

#endif
