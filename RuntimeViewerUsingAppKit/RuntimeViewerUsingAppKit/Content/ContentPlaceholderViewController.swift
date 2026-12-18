import AppKit
import AppKitPlus
import RuntimeViewerUI
import RuntimeViewerCore
import RuntimeViewerArchitectures
import RuntimeViewerApplication

/// An editor pane with nothing open: the start page — Xcode 27.2's initial editor, an Open Quickly
/// field over the engine's recent images, or the recent objects of the image the sidebar is in
/// (proposal `editor-start-page`) — or, while the window's file is still being read, a spinner that
/// says so, and while the sidebar's object list of its image is still loading it, that list's
/// progress alone.
///
/// An image page shows one too once its image is indexed, inside `ContentImageViewController` and
/// listing that image's recent objects (proposal `image-page-start-page`).
final class ContentPlaceholderViewController: BaseViewController<ContentPlaceholderViewModel> {
    // MARK: - Relays

    private let recentItemOpenedRelay = PublishRelay<ContentStartPageItemOpening>()

    /// The Open Quickly field's text and commands, which reach the controller as the text field's
    /// delegate: no control accessor reports an arrow key or Escape in a field.
    private let searchTextRelay = PublishRelay<String>()

    private let searchSelectionMovedRelay = PublishRelay<Int>()

    private let searchCommittedRelay = PublishRelay<SelectionRoute.Destination>()

    private let searchCancelledRelay = PublishRelay<Void>()

    private let searchResultOpenedRelay = PublishRelay<ContentStartPageItemOpening>()

    // MARK: - Start Page

    private let startPageView = StartPageView()

    private let searchField = OpenQuicklyField().then {
        $0.placeholderString = "Open Quickly"
    }

    private let recentItemsTitleLabel = Label().then {
        $0.font = .preferredFont(forTextStyle: .title1)
        $0.textColor = .labelColor
    }

    private let showAllButton = NSButton(title: "", target: nil, action: nil).then {
        $0.isBordered = false
        $0.setButtonType(.momentaryChange)
        $0.isHidden = true
    }

    private let (recentItemsScrollView, recentItemsTableView): (ScrollView, RecentItemsTableView) = RecentItemsTableView.scrollableTableView()

    // MARK: - Search Results

    /// The results of the Open Quickly field, floating over the recent items just under the
    /// field, on glass as Xcode's are.
    private let searchResultsPlatterView = FloatingPlatterView(cornerRadius: OpenQuicklyFieldMetrics.cornerRadius)

    private let (searchResultsScrollView, searchResultsTableView): (ScrollView, SearchResultsTableView) = SearchResultsTableView.scrollableTableView()

    private var searchResultsHeightConstraint: Constraint?

    /// What the search shows now; the results show only while the field is typed in in the key
    /// window, as Xcode's do.
    private var search: ContentPlaceholderViewModel.Search = .inactive

    /// The recent items the list shows, as last applied: what each row stands for, which the
    /// table itself forgets — it keeps a selection by row, and a list reordered by another window
    /// would otherwise leave it on whatever object moved into that row.
    private var shownRecentItems: [ContentStartPageItemCellViewModel] = []

    // MARK: - Reading a File

    private let readingIndicator = NSProgressIndicator().then {
        $0.style = .spinning
        $0.controlSize = .regular
        $0.isDisplayedWhenStopped = false
    }

    private let readingLabel = Label().then {
        $0.font = .systemFont(ofSize: 20, weight: .regular)
        $0.textColor = .secondaryLabelColor
    }

    private lazy var readingStackView = VStackView(alignment: .center, spacing: 12) {
        readingIndicator
        readingLabel
    }

    // MARK: - Waiting for the Sidebar's Object List

    /// In place of the whole page while the sidebar's object list of its image is still loading
    /// it: the list's own progress, as the sidebar and the image page show it.
    private let imageListLoadingView = ImageIndexingProgressView().then {
        $0.isHidden = true
    }

    override var containerViewUsingSafeArea: Bool { true }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        containerView.hierarchy {
            startPageView
            readingStackView
            imageListLoadingView
        }

        startPageView.hierarchy {
            searchField
            recentItemsTitleLabel
            showAllButton
            recentItemsScrollView
            searchResultsPlatterView
        }
        searchResultsPlatterView.contentView = searchResultsScrollView

        startPageView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        readingStackView.snp.makeConstraints { make in
            make.center.equalTo(containerView)
        }

        imageListLoadingView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        // One centred column, 200 to 700 points wide, 32 points from either side of the page.
        searchField.snp.makeConstraints { make in
            make.top.equalToSuperview().inset(Metrics.pageTopInset)
            make.centerX.equalToSuperview()
            make.width.equalToSuperview().offset(-2 * Metrics.pageHorizontalInset).priority(.high)
            make.width.lessThanOrEqualTo(Metrics.maximumColumnWidth)
            make.width.greaterThanOrEqualTo(Metrics.minimumColumnWidth)
        }

        recentItemsTitleLabel.snp.makeConstraints { make in
            make.top.equalTo(searchField.snp.bottom).offset(Metrics.sectionTopSpacing)
            make.leading.equalTo(searchField).inset(Metrics.sectionHorizontalInset)
        }

        showAllButton.snp.makeConstraints { make in
            make.firstBaseline.equalTo(recentItemsTitleLabel)
            make.leading.greaterThanOrEqualTo(recentItemsTitleLabel.snp.trailing).offset(Metrics.sectionHorizontalInset)
            make.trailing.equalTo(searchField).inset(Metrics.sectionHorizontalInset)
        }

        recentItemsScrollView.snp.makeConstraints { make in
            make.top.equalTo(recentItemsTitleLabel.snp.bottom).offset(Metrics.listTopSpacing)
            make.leading.equalTo(searchField).inset(Metrics.sectionHorizontalInset + Metrics.listLeadingInset)
            make.trailing.equalTo(searchField).inset(Metrics.sectionHorizontalInset)
            make.bottom.equalToSuperview()
        }

        recentItemsScrollView.do {
            $0.drawsBackground = false
            $0.hasVerticalScroller = true
            $0.autohidesScrollers = true
        }

        // Xcode's list is SwiftUI's default `List`, which on macOS is `InsetListStyle`, handed to
        // AppKit as the inset table style (SwiftUI 27.2, `DefaultListStyle.Body.value` 0x19A828344,
        // `InsetListStyle`'s list root 0x19AAE8164): the rows' rounded selection keeps off the
        // list's edges. The hairlines are the rows' own (`RecentItemTableRowView`).
        recentItemsTableView.do {
            $0.headerView = nil
            $0.backgroundColor = .clear
            $0.style = .inset
            $0.rowHeight = Metrics.rowHeight
            $0.intercellSpacing = .zero
            $0.gridStyleMask = []
            $0.allowsEmptySelection = true
            $0.allowsMultipleSelection = false
        }
        recentItemsTableView.returnKeyPressed = { [weak self] row, modifierFlags in
            guard let self else { return }
            openRecentItem(atRow: row, modifierFlags: modifierFlags)
        }

        searchResultsPlatterView.snp.makeConstraints { make in
            make.top.equalTo(searchField.snp.bottom).offset(Metrics.searchResultsTopSpacing)
            make.leading.trailing.equalTo(searchField)
            searchResultsHeightConstraint = make.height.equalTo(0).constraint
        }
        searchResultsPlatterView.isHidden = true

        // No content insets of its own: the inset table style already keeps a single column's rows
        // 10 points off the top and the bottom (`searchResultsVerticalPadding`), as Xcode's list does.
        searchResultsScrollView.do {
            $0.drawsBackground = false
            $0.hasVerticalScroller = true
            $0.autohidesScrollers = true
            $0.automaticallyAdjustsContentInsets = false
        }

        // Xcode's Open Quickly list is an inset table too, which puts a single column's cell 16 points
        // in from either end of the row (`OpenQuicklyResultCellView` lays its content out from there).
        searchResultsTableView.do {
            $0.headerView = nil
            $0.backgroundColor = .clear
            $0.rowHeight = Metrics.searchResultRowHeight
            $0.intercellSpacing = .zero
            $0.gridStyleMask = []
            $0.allowsEmptySelection = true
            $0.allowsMultipleSelection = false
            // The field keeps the focus while the arrow keys move through the results.
            $0.refusesFirstResponder = true
        }

        searchField.textField.delegate = self
        searchField.isLitDidChange = { [weak self] _ in
            guard let self else { return }
            updateSearchResultsVisibility()
        }

        // Text typed on the page's background goes to the field, as it would have before the
        // click that took the focus from it.
        startPageView.keyTyped = { [weak self] event in
            // Text only: the arrows, Page Up and Down, Home, End and the function keys are special
            // keys whose characters lie outside the control characters.
            guard let self,
                  event.modifierFlags.intersection([.command, .control]).isEmpty,
                  event.specialKey == nil,
                  let characters = event.characters, characters.unicodeScalars.contains(where: { !CharacterSet.controlCharacters.contains($0) }),
                  view.window?.makeFirstResponder(searchField.textField) == true,
                  let fieldEditor = searchField.textField.currentEditor()
            else { return false }
            // The field selects all of its text when it takes the focus; typing goes after it.
            fieldEditor.selectedRange = NSRange(location: (fieldEditor.string as NSString).length, length: 0)
            fieldEditor.keyDown(with: event)
            return true
        }
    }

    // MARK: - Bindings

    override func setupBindings(for viewModel: ContentPlaceholderViewModel) {
        super.setupBindings(for: viewModel)

        recentItemsTableView.rx.itemDoubleClicked()
            .asSignal()
            .emitOnNext { [weak self] index in
                guard let self else { return }
                openRecentItem(atRow: index.row, modifierFlags: NSApp.currentEvent?.modifierFlags ?? [])
            }
            .disposed(by: rx.disposeBag)

        searchResultsTableView.rx.itemClicked()
            .asSignal()
            .emitOnNext { [weak self] index in
                guard let self else { return }
                openSearchResult(atRow: index.row, modifierFlags: NSApp.currentEvent?.modifierFlags ?? [])
            }
            .disposed(by: rx.disposeBag)

        let input = ContentPlaceholderViewModel.Input(
            pageWillAppear: rx.viewWillAppear.asSignal(),
            showAllClicked: showAllButton.rx.click.asSignal(),
            recentItemOpened: recentItemOpenedRelay.asSignal(),
            searchText: searchTextRelay.asSignal(),
            searchSelectionMoved: searchSelectionMovedRelay.asSignal(),
            searchCommitted: searchCommittedRelay.asSignal(),
            searchResultOpened: searchResultOpenedRelay.asSignal(),
            searchCancelled: searchCancelledRelay.asSignal()
        )
        let output = viewModel.transform(input)

        output.placeholder.driveOnNext { [weak self] placeholder in
            guard let self else { return }
            switch placeholder {
            case .noSelection:
                startPageView.isHidden = false
                readingStackView.isHidden = true
                readingIndicator.stopAnimation(nil)
                imageListLoadingView.isHidden = true
            case .readingFile(let name):
                resignFocus(within: startPageView)
                startPageView.isHidden = true
                readingStackView.isHidden = false
                readingLabel.stringValue = "Reading “\(name)”…"
                readingIndicator.startAnimation(nil)
                imageListLoadingView.isHidden = true
            case .waitingForImageList:
                resignFocus(within: startPageView)
                startPageView.isHidden = true
                readingStackView.isHidden = true
                readingIndicator.stopAnimation(nil)
                imageListLoadingView.isHidden = false
            }
        }
        .disposed(by: rx.disposeBag)

        // Three subscriptions to one driver, in this order on purpose: a driver delivers to its
        // subscribers in the order they subscribed, and `rx.items` applies each list to the table
        // there and then. So the first sees the table still showing the previous list, and the
        // last sees it showing the new one.
        var recentItemSelectedBeforeUpdate: ContentStartPageItemCellViewModel.Item?
        output.recentItems.driveOnNext { [weak self] _ in
            guard let self else { return }
            let selectedRow = recentItemsTableView.selectedRow
            recentItemSelectedBeforeUpdate = shownRecentItems.indices.contains(selectedRow) ? shownRecentItems[selectedRow].item : nil
        }
        .disposed(by: rx.disposeBag)

        // Both lists hand their row views to `rx.items`: RxAppKit's delegate proxy takes
        // `tableView(_:rowViewForRow:)` from the items' adapter alone and never forwards it to a
        // delegate set with `rx.setDelegate(_:)`.
        let recentItemCellProvider: Reactive<NSTableView>.TableCellViewProvider<ContentStartPageItemCellViewModel> = { tableView, _, _, cellViewModel in
            let cellView = tableView.box.makeView(ofClass: ContentStartPageItemCellView.self)
            cellView.configure(with: cellViewModel)
            return cellView
        }
        let recentItemRowProvider: Reactive<NSTableView>.TableRowViewProvider<ContentStartPageItemCellViewModel> = { tableView, _, _ in
            tableView.box.makeView(ofClass: RecentItemTableRowView.self)
        }
        recentItemsTableView.rx.items(output.recentItems.asObservable())(recentItemCellProvider, recentItemRowProvider)
            .disposed(by: rx.disposeBag)

        output.recentItemsTitle.drive(recentItemsTitleLabel.rx.stringValue).disposed(by: rx.disposeBag)

        output.recentItems.driveOnNext { [weak self] recentItems in
            guard let self else { return }
            shownRecentItems = recentItems
            recentItemsTitleLabel.isHidden = recentItems.isEmpty
            recentItemsScrollView.isHidden = recentItems.isEmpty
            // Which row is the last, and so has no hairline, changes with the rows Show All and
            // Show Less add and take away; the rows kept are not drawn again by themselves.
            recentItemsTableView.enumerateAvailableRowViews { rowView, _ in
                rowView.needsDisplay = true
            }
            // The selection follows its object, wherever the new list puts it; an object the list
            // let go of — Show Less hides it — leaves the focused list on its first row, so that
            // Return still has something to open.
            if let selectedItem = recentItemSelectedBeforeUpdate, let row = recentItems.firstIndex(where: { $0.item == selectedItem }) {
                if row != recentItemsTableView.selectedRow {
                    recentItemsTableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                }
            } else {
                recentItemsTableView.deselectAll(nil)
                recentItemsTableView.selectFirstRowIfFocusedWithoutSelection()
            }
        }
        .disposed(by: rx.disposeBag)

        output.imageListLoadingProgress.driveOnNext { [weak self] progress in
            guard let self else { return }
            imageListLoadingView.show(fraction: progress.fraction, description: progress.description, itemCount: progress.itemCount)
        }
        .disposed(by: rx.disposeBag)

        output.startedOver.emitOnNext { [weak self] in
            guard let self else { return }
            recentItemsTableView.deselectAll(nil)
        }
        .disposed(by: rx.disposeBag)

        let searchResultRows = output.search
            .map { search -> [ContentStartPageItemCellViewModel] in
                guard case .results(let rows, _) = search else { return [] }
                return rows
            }
            .distinctUntilChanged()
        let searchResultCellProvider: Reactive<NSTableView>.TableCellViewProvider<ContentStartPageItemCellViewModel> = { tableView, _, _, cellViewModel in
            let cellView = tableView.box.makeView(ofClass: OpenQuicklyResultCellView.self)
            cellView.configure(with: cellViewModel)
            return cellView
        }
        let searchResultRowProvider: Reactive<NSTableView>.TableRowViewProvider<ContentStartPageItemCellViewModel> = { tableView, _, _ in
            tableView.box.makeView(ofClass: OpenQuicklyResultRowView.self)
        }
        searchResultsTableView.rx.items(searchResultRows.asObservable())(searchResultCellProvider, searchResultRowProvider)
            .disposed(by: rx.disposeBag)

        // After the rows above: the selected index addresses the rows just applied.
        output.search.driveOnNext { [weak self] search in
            guard let self else { return }
            self.search = search
            searchField.isSearching = search == .loading
            if case .results(let rows, let selectedIndex) = search {
                if let selectedIndex, rows.indices.contains(selectedIndex) {
                    searchResultsTableView.selectRowIndexes(IndexSet(integer: selectedIndex), byExtendingSelection: false)
                    searchResultsTableView.scrollRowToVisible(selectedIndex)
                } else {
                    searchResultsTableView.deselectAll(nil)
                }
            }
            updateSearchResultsVisibility()
        }
        .disposed(by: rx.disposeBag)

        output.clearSearchField.emitOnNext { [weak self] in
            guard let self else { return }
            searchField.textField.stringValue = ""
        }
        .disposed(by: rx.disposeBag)

        output.showAllButton.driveOnNext { [weak self] button in
            guard let self else { return }
            showAllButton.isHidden = button.title == nil
            showAllButton.attributedTitle = NSAttributedString(
                string: button.title ?? "",
                attributes: [
                    .font: NSFont.systemFont(ofSize: Metrics.showAllFontSize),
                    .foregroundColor: NSColor.controlAccentColor,
                ]
            )
        }
        .disposed(by: rx.disposeBag)

        // A recent object gone from its image: nothing opened, and the HUD a link to a type that
        // cannot be found shows, with a word on why.
        output.runtimeObjectNotFound.emitOnNextMainActor { [weak self] in
            guard let self else { return }
            var configuration = HUDView.Configuration.standard()
            configuration.title = "Object Not Found"
            configuration.image = SFSymbols(systemName: .questionmark, pointSize: 80, weight: .light).nsuiImage
            view.window?.showHUD(with: configuration)
        }
        .disposed(by: rx.disposeBag)
    }

    // MARK: - Actions

    /// Opens the recent item in `row` where the modifier keys say: a list's double-click or
    /// Return opens in the pane's tab, with ⌥ in the next pane, with ⇧⌥ in a new tab.
    private func openRecentItem(atRow row: Int, modifierFlags: NSEvent.ModifierFlags) {
        guard (0 ..< recentItemsTableView.numberOfRows).contains(row),
              let item: ContentStartPageItemCellViewModel = try? recentItemsTableView.rx.model(at: row)
        else { return }
        recentItemOpenedRelay.accept(.init(item: item, destination: SelectionRoute.Destination(listClickModifierFlags: modifierFlags)))
    }

    /// Opens the search result in `row` where the modifier keys say, as a list click does.
    private func openSearchResult(atRow row: Int, modifierFlags: NSEvent.ModifierFlags) {
        guard (0 ..< searchResultsTableView.numberOfRows).contains(row),
              let item: ContentStartPageItemCellViewModel = try? searchResultsTableView.rx.model(at: row)
        else { return }
        searchResultOpenedRelay.accept(.init(item: item, destination: SelectionRoute.Destination(listClickModifierFlags: modifierFlags)))
    }

    /// Shows the results under the field while there are any and the field is typed in in the key
    /// window, at the height of their rows: seven and a half at most, then the list scrolls.
    private func updateSearchResultsVisibility() {
        guard case .results(let rows, _) = search, !rows.isEmpty, searchField.isLit else {
            searchResultsPlatterView.isHidden = true
            searchResultsHeightConstraint?.update(offset: 0)
            return
        }
        let rowsHeight = min(CGFloat(rows.count) * Metrics.searchResultRowHeight, Metrics.maximumSearchResultsRowsHeight)
        let height = rowsHeight + 2 * Metrics.searchResultsVerticalPadding
        let wasHidden = searchResultsPlatterView.isHidden
        searchResultsPlatterView.isHidden = false
        guard let heightConstraint = searchResultsHeightConstraint?.layoutConstraints.first else { return }
        if wasHidden {
            heightConstraint.constant = height
        } else if heightConstraint.constant != height {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Metrics.searchResultsResizeDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                heightConstraint.animator().constant = height
            }
        }
    }

    /// Takes the keyboard focus away from `containerView` when a view inside it — the field's field
    /// editor included — has it, so that keys typed after it is hidden go nowhere unseen.
    private func resignFocus(within containerView: NSView) {
        guard let window = view.window,
              let firstResponder = window.firstResponder as? NSView,
              firstResponder.isDescendant(of: containerView)
        else { return }
        window.makeFirstResponder(nil)
    }
}

// MARK: - Metrics

extension ContentPlaceholderViewController {
    /// The start page's measurements: Xcode 27.2's initial editor (`InitialEditorView`,
    /// `RecentItemsSection`, `RecentItemView` in IDEKit; the proposal lists the addresses).
    fileprivate enum Metrics {
        static let pageTopInset: CGFloat = 80
        static let pageHorizontalInset: CGFloat = 32
        static let minimumColumnWidth: CGFloat = 200
        static let maximumColumnWidth: CGFloat = 700
        static let sectionTopSpacing: CGFloat = 65
        static let sectionHorizontalInset: CGFloat = 4
        static let listLeadingInset: CGFloat = 4
        static let listTopSpacing: CGFloat = 12
        static let showAllFontSize: CGFloat = 11
        /// SwiftUI's `List` row around a 32-point icon slot beside two lines of text, as Xcode draws
        /// it (`ContentStartPageItemCellView`).
        static let rowHeight: CGFloat = 38
        static let searchResultsTopSpacing: CGFloat = 5
        static let searchResultRowHeight: CGFloat = 56
        /// Seven and a half rows.
        static let maximumSearchResultsRowsHeight: CGFloat = 420
        /// What the inset table style keeps above a single column's first row and below its last
        /// (AppKit's `-[NSTableView _styleInsetsIncludingContentPadding:]`), which Xcode adds to its
        /// panel's height: the rows' height plus 20.
        static let searchResultsVerticalPadding: CGFloat = 10
        static let searchResultsResizeDuration: TimeInterval = 0.25
    }
}

// MARK: - Recent Items Table

extension ContentPlaceholderViewController {
    /// The recent items' list. As in Xcode's, a click only selects; Return opens the selected row,
    /// as a double-click does, and taking the focus from the keyboard with nothing selected selects
    /// the first row.
    fileprivate final class RecentItemsTableView: SingleColumnTableView {
        /// Return on the selected row, with the modifier keys held.
        var returnKeyPressed: ((_ row: Int, _ modifierFlags: NSEvent.ModifierFlags) -> Void)?

        /// Keeps AppKit from installing its table gesture recognizers, so that a click takes the
        /// keyboard focus as it did before macOS 27: there a click on a row only selects it, the
        /// focus stays in the Open Quickly field, the row shows in the unfocused grey and Return
        /// goes to the field instead of opening the row. `StatefulOutlineView` keeps the same
        /// override for the same reason (`RuntimeViewerUsingAppKit/AGENTS.md`, *Diagnosing UI
        /// Flicker*); AppKit logs that gesture recognizer support is disabled for this class.
        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
        }

        override func keyDown(with event: NSEvent) {
            let modifierFlags = event.modifierFlags.intersection([.shift, .control, .option, .command])
            if Self.returnKeyCodes.contains(event.keyCode), modifierFlags.isSubset(of: [.option, .shift]), selectedRow >= 0 {
                returnKeyPressed?(selectedRow, modifierFlags)
                return
            }
            super.keyDown(with: event)
        }

        /// Only a focus taken from the keyboard selects the first row: a click takes the focus
        /// before it selects the clicked row, and selecting the first row in between would show it
        /// for a frame.
        override func becomeFirstResponder() -> Bool {
            let didBecomeFirstResponder = super.becomeFirstResponder()
            if didBecomeFirstResponder, NSApp.currentEvent?.type == .keyDown {
                selectFirstRowIfFocusedWithoutSelection()
            }
            return didBecomeFirstResponder
        }

        /// Selects the first row while the list has the keyboard focus and nothing selected.
        func selectFirstRowIfFocusedWithoutSelection() {
            guard window?.firstResponder === self, selectedRow < 0, numberOfRows > 0 else { return }
            selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }

        /// Return (36) and the keypad's Enter (76).
        private static let returnKeyCodes: Set<UInt16> = [36, 76]
    }
}

// MARK: - Open Quickly Field

extension ContentPlaceholderViewController {
    /// The large rounded query field at the top of the start page: Xcode 27.2's initial editor shows
    /// Open Quickly's query field there (`OpenQuicklyQueryUI` and `IDESearchWindowQueryView` in
    /// IDEKit; the proposal lists the numbers). A 47-point capsule with continuous corners, a
    /// magnifying glass in a 32-point box 16 points in, the text from 62 points in, 20-point medium.
    /// While the field is typed in in the key window the capsule's fill goes and a 3-point ring in the
    /// accent colour takes its place, half of it outside the capsule; otherwise the faint fill shows
    /// and no ring.
    ///
    /// The view only draws the field. The controller reads and clears `textField`, and takes its
    /// commands — the arrow keys, Return, Escape — as the text field's delegate.
    private final class OpenQuicklyField: NSView {
        /// The text typed into the field.
        var textField: NSTextField { focusReportingTextField }

        /// What the field says while it is empty.
        var placeholderString: String = "" {
            didSet { updatePlaceholder() }
        }

        /// Whether the catalog of the first search is being read: a small spinner at the trailing
        /// end says so.
        var isSearching = false {
            didSet {
                guard isSearching != oldValue else { return }
                if isSearching {
                    searchingIndicator.startAnimation(nil)
                } else {
                    searchingIndicator.stopAnimation(nil)
                }
            }
        }

        /// Whether the field is typed in in the key window: the ring shows, and so may the results.
        private(set) var isLit = false {
            didSet {
                guard isLit != oldValue else { return }
                updateAppearance()
                isLitDidChange?(isLit)
            }
        }

        var isLitDidChange: ((Bool) -> Void)?

        private let capsuleView = CapsuleView()

        private let ringView = CapsuleView()

        private let magnifyingGlassView = ImageView()

        private let focusReportingTextField = FocusReportingTextField()

        private let searchingIndicator = NSProgressIndicator().then {
            $0.style = .spinning
            $0.controlSize = .small
            $0.isDisplayedWhenStopped = false
        }

        /// Whether the field is being typed in.
        private var isEditing = false {
            didSet { updateIsLit() }
        }

        /// Follows whether the field's window is key; replaced when the field moves to another
        /// window, and gone with the field.
        private var windowKeyObservation: WindowKeyObservation?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)

            capsuleView.do {
                $0.cornerRadius = OpenQuicklyFieldMetrics.cornerRadius
                $0.backgroundColor = OpenQuicklyFieldMetrics.fillColor
            }

            ringView.do {
                $0.cornerRadius = OpenQuicklyFieldMetrics.cornerRadius + OpenQuicklyFieldMetrics.ringWidth / 2
                $0.borderWidth = OpenQuicklyFieldMetrics.ringWidth
                $0.borderPositions = .all
                $0.borderColor = NSColor.controlAccentColor.withAlphaComponent(OpenQuicklyFieldMetrics.ringOpacity)
                $0.isHidden = true
            }

            magnifyingGlassView.do {
                $0.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
                $0.symbolConfiguration = .init(pointSize: OpenQuicklyFieldMetrics.magnifyingGlassPointSize, weight: .regular)
                $0.contentTintColor = .secondaryLabelColor
                $0.imageAlignment = .alignCenter
                $0.imageScaling = .scaleNone
                $0.setAccessibilityElement(false)
            }

            focusReportingTextField.focusDidChange = { [weak self] isEditing in
                guard let self else { return }
                self.isEditing = isEditing
            }

            hierarchy {
                capsuleView
                ringView
                magnifyingGlassView
                focusReportingTextField
                searchingIndicator
            }

            capsuleView.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }

            // Centred on the capsule's edge, as Xcode strokes it: half the ring lies outside.
            ringView.snp.makeConstraints { make in
                make.edges.equalToSuperview().inset(-OpenQuicklyFieldMetrics.ringWidth / 2)
            }

            magnifyingGlassView.snp.makeConstraints { make in
                make.leading.equalToSuperview().inset(OpenQuicklyFieldMetrics.magnifyingGlassBoxLeadingInset)
                make.centerY.equalToSuperview()
                make.size.equalTo(OpenQuicklyFieldMetrics.magnifyingGlassBoxSide)
            }

            focusReportingTextField.snp.makeConstraints { make in
                make.leading.equalToSuperview().inset(OpenQuicklyFieldMetrics.textLeadingInset)
                make.trailing.equalTo(searchingIndicator.snp.leading).offset(-OpenQuicklyFieldMetrics.searchingIndicatorSpacing)
                make.centerY.equalToSuperview()
            }

            searchingIndicator.snp.makeConstraints { make in
                make.trailing.equalToSuperview().inset(OpenQuicklyFieldMetrics.textTrailingInset)
                make.centerY.equalToSuperview()
            }

            snp.makeConstraints { make in
                make.height.equalTo(OpenQuicklyFieldMetrics.height)
            }

            updatePlaceholder()
            updateAppearance()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        /// A click anywhere on the capsule types into the field; a click while it is being typed in
        /// leaves the text and the insertion point alone.
        override func mouseDown(with event: NSEvent) {
            guard focusReportingTextField.currentEditor() == nil else { return }
            window?.makeFirstResponder(focusReportingTextField)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowKeyObservation = window.map { window in
                WindowKeyObservation(window: window) { [weak self] in
                    guard let self else { return }
                    updateIsLit()
                }
            }
            updateIsLit()
        }

        private func updateIsLit() {
            isLit = isEditing && window?.isKeyWindow == true
        }

        private func updateAppearance() {
            capsuleView.backgroundColor = isLit ? .clear : OpenQuicklyFieldMetrics.fillColor
            ringView.isHidden = !isLit
        }

        private func updatePlaceholder() {
            focusReportingTextField.placeholderAttributedString = NSAttributedString(
                string: placeholderString,
                attributes: [
                    .font: OpenQuicklyFieldMetrics.font,
                    .foregroundColor: NSColor.placeholderTextColor,
                ]
            )
        }
    }

    /// A rounded layer with continuous corners: the field's capsule and its ring.
    private final class CapsuleView: LayerBackedView {
        override func setup() {
            super.setup()
            layer?.cornerCurve = .continuous
        }

        /// Takes no clicks: they go to the field.
        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }

    /// Calls `keyStateDidChange` on the main actor whenever `window` becomes or stops being the key
    /// window, for as long as the observation lives: the observers go when it does, whichever way
    /// its owner goes.
    private final class WindowKeyObservation {
        private let observers: [NSObjectProtocol]

        init(window: NSWindow, keyStateDidChange: @escaping @MainActor () -> Void) {
            observers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { notificationName in
                NotificationCenter.default.addObserver(forName: notificationName, object: window, queue: .main) { _ in
                    MainActor.assumeIsolated {
                        keyStateDidChange()
                    }
                }
            }
        }

        deinit {
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }

    /// The query field's measurements, after Xcode 27.2's initial editor.
    fileprivate enum OpenQuicklyFieldMetrics {
        static let height: CGFloat = 47
        static let cornerRadius: CGFloat = 24
        static let ringWidth: CGFloat = 3
        static let ringOpacity: CGFloat = 0.6
        /// `WelcomeListCellBackground` in IDEKit's asset catalog.
        static let fillColor = NSColor(
            light: NSColor(srgbRed: 0.373, green: 0.373, blue: 0.373, alpha: 0.12),
            dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.04)
        )
        static let font = NSFont.systemFont(ofSize: 20, weight: .medium)
        static let magnifyingGlassBoxLeadingInset: CGFloat = 16
        static let magnifyingGlassBoxSide: CGFloat = 32
        /// Draws SF Symbols' magnifying glass about as large as Xcode's 23-point glyph.
        static let magnifyingGlassPointSize: CGFloat = 21
        static let textLeadingInset: CGFloat = 62
        static let textTrailingInset: CGFloat = 20
        static let searchingIndicatorSpacing: CGFloat = 8
    }

    /// A borderless text field that says when typing in it starts and ends: the field editor takes
    /// the first responder over as soon as the field gets it, so the field itself only hears both
    /// ends. It neither hugs nor resists its width, so the capsule's width alone decides it.
    private final class FocusReportingTextField: TextField {
        var focusDidChange: ((Bool) -> Void)?

        override func setup() {
            super.setup()
            isBordered = false
            isBezeled = false
            drawsBackground = false
            focusRingType = .none
            isEditable = true
            isSelectable = true
            usesSingleLineMode = true
            lineBreakMode = .byTruncatingTail
            cell?.isScrollable = true
            cell?.wraps = false
            font = OpenQuicklyFieldMetrics.font
            textColor = .labelColor
            setContentHuggingPriority(.defaultLow, for: .horizontal)
            setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        override func becomeFirstResponder() -> Bool {
            let didBecomeFirstResponder = super.becomeFirstResponder()
            if didBecomeFirstResponder {
                focusDidChange?(true)
            }
            return didBecomeFirstResponder
        }

        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            focusDidChange?(false)
        }
    }
}

// MARK: - Start Page View

extension ContentPlaceholderViewController {
    /// The start page's own view: a click on it, outside the field and the list, takes the focus
    /// from the field, as a click inside Xcode's initial editor does — onto the page itself, so the
    /// focus stays in this pane and the pane becomes the focused one. It is no stop of the Tab key,
    /// and typing on it types into the field.
    private final class StartPageView: NSView {
        /// Takes a key typed while the page has the focus, and says whether it did.
        var keyTyped: ((NSEvent) -> Bool)?

        override var acceptsFirstResponder: Bool { true }

        override var canBecomeKeyView: Bool { false }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
        }

        override func keyDown(with event: NSEvent) {
            if keyTyped?(event) == true { return }
            super.keyDown(with: event)
        }
    }
}

// MARK: - Search Results Table

extension ContentPlaceholderViewController {
    /// The Open Quickly field's results. It never takes the focus — the field keeps it while the
    /// arrow keys move the selection — so its rows draw their selection as a focused list's would.
    fileprivate final class SearchResultsTableView: SingleColumnTableView {}

    /// A results row as Xcode 27.2's Open Quickly list draws one (`IDEOpenQuicklyRowView` in IDEKit:
    /// `initWithFrame:` 0x2ABCE4, `setEmphasized:` 0x2AC0C0, `drawSelectionInRect:` 0x2AC0F8;
    /// `/Volumes/RE/Xcode/27.2-27B52/README.md`, "Open Quickly results row" §2): always emphasized,
    /// although its list never has the focus, so the selection is in the accent colour and the cell
    /// gets the emphasized background style; the selection the row's whole height, 10 points in from
    /// either end, with continuous corners of 18 points.
    private final class OpenQuicklyResultRowView: NSTableRowView {
        override var isEmphasized: Bool {
            get { true }
            set {}
        }

        override func drawSelection(in dirtyRect: NSRect) {
            guard selectionHighlightStyle != .none else { return }
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: Self.selectionHorizontalInset, dy: 0), cornerRadius: Self.selectionCornerRadius).fill()
        }

        private static let selectionHorizontalInset: CGFloat = 10

        private static let selectionCornerRadius: CGFloat = 18
    }
}

// MARK: - Recent Items Row

extension ContentPlaceholderViewController {
    /// A recent items row, which draws the hairline under its text as the row view of Xcode's list
    /// does — SwiftUI 27.2's `ListTableRowView` (`drawsSeparator` 0x19B14F2F0, `_separatorRect`
    /// 0x19B14F7BC, `drawSeparator(in:)` 0x19B14FDC0): one point tall at the bottom of the row,
    /// from where the row's text starts to the cell's trailing edge, filled with the table rows'
    /// default separator colour (`NSColor.separatorColor`, AppKit's `+[NSTableView
    /// _defaultGridColor]`). There is none under the last row, and none where exactly one of this
    /// row and the next is selected, so the selection never has a line along it: neither the
    /// selected row nor the row above it draws one.
    ///
    /// The line stops at the cell's trailing edge, not the row's, so it never runs past the
    /// selection. In the inset style the selection keeps `rowBackgroundInset` (10 points) off each
    /// end of the row (`-[NSTableRowView _selectionViewRect]` 0x18AF5A6E8), and AppKit's own
    /// separator ends `rowContentInset` plus `rowContentPadding` (10 + 6 points) before the row's
    /// trailing edge (`-[NSTableRowView _separatorRect]` 0x18A5D9B84) — exactly where the table
    /// puts a single column's cell (`-[NSTableViewStyleData
    /// tableColumnInsetsWithIntercellSpacingWidth:isFullWidthColumn:isFirstColumn:isLastColumn:]`
    /// 0x18A789024; the values in `-[NSTableViewStyleData _updateProperties]` 0x18A788934; AppKit,
    /// macOS 27.2). Xcode's line ends the same way, a few points inside the selection.
    ///
    /// The row draws the line itself rather than through `drawSeparator(in:)`, which AppKit calls
    /// only while the table's `gridStyleMask` has horizontal lines — and with those the table also
    /// rules the empty space under the last row.
    private final class RecentItemTableRowView: NSTableRowView {
        override var isSelected: Bool {
            didSet {
                guard isSelected != oldValue else { return }
                needsDisplay = true
            }
        }

        override var isNextRowSelected: Bool {
            didSet {
                guard isNextRowSelected != oldValue else { return }
                needsDisplay = true
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard let separatorRect, separatorRect.intersects(dirtyRect) else { return }
            NSColor.separatorColor.setFill()
            separatorRect.fill(using: .sourceOver)
        }

        /// Where the hairline goes, or `nil` when the row has none.
        private var separatorRect: NSRect? {
            guard isSelected == isNextRowSelected,
                  let tableView = superview as? NSTableView
            else { return nil }
            let row = tableView.row(for: self)
            guard row >= 0, row < tableView.numberOfRows - 1,
                  let cellView = view(atColumn: 0) as? ContentStartPageItemCellView
            else { return nil }
            let leadingX = cellView.frame.minX + cellView.textLeadingInset
            let separatorRect = NSRect(
                x: leadingX,
                y: isFlipped ? bounds.maxY - Self.separatorThickness : bounds.minY,
                width: cellView.frame.maxX - leadingX,
                height: Self.separatorThickness
            )
            return separatorRect.isEmpty ? nil : separatorRect
        }

        private static let separatorThickness: CGFloat = 1
    }
}

// MARK: - Open Quickly Field Delegate

extension ContentPlaceholderViewController: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        searchTextRelay.accept(searchField.textField.stringValue)
    }

    /// The keys Xcode's field takes: the arrows move through the results while there are any (and
    /// move the insertion point otherwise), Return opens the selected one (⌥↩ too, which goes to
    /// the next pane here as ⌥ always does), Escape clears the field.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        let hasResults: Bool
        if case .results(let rows, _) = search {
            hasResults = !rows.isEmpty
        } else {
            hasResults = false
        }
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)) where hasResults:
            searchSelectionMovedRelay.accept(-1)
        case #selector(NSResponder.moveDown(_:)) where hasResults:
            searchSelectionMovedRelay.accept(1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            searchCommittedRelay.accept(SelectionRoute.Destination(listClickModifierFlags: NSApp.currentEvent?.modifierFlags ?? []))
        case #selector(NSResponder.cancelOperation(_:)):
            searchCancelledRelay.accept(())
        default:
            return false
        }
        return true
    }
}

// MARK: - Editor Pane Content

extension ContentPlaceholderViewController: EditorPaneContent {
    /// The Open Quickly field, as Xcode's initial editor takes the focus into its field; nothing
    /// while a file is being read.
    var focusableView: NSView? {
        startPageView.isHidden ? nil : searchField.textField
    }
}
