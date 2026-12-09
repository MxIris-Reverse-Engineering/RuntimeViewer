#if os(macOS)

import AppKit
import UIFoundation

open class StatefulOutlineView: OutlineView {
    private var savedExpandedItems = Set<AnyHashable>()
    private var savedSelectedItem: AnyHashable?

    private enum FilteringState {
        case idle
        case filtering
        case pendingRestore
    }

    private var filteringState: FilteringState = .idle
    private var isReloadingData = false

    /// Keeps the selection on the same item across `reloadData()`. AppKit keeps the selected row
    /// *index*, so a reload that inserts rows above the selection moves the highlight onto another
    /// item. Needs items whose `==` is their identity, so the item that replaces the selected one
    /// finds its row; the selection goes when no row has it any more. The list is not scrolled to
    /// it: the user's place stays where it was. Off by default; the Report navigator and the
    /// runtime-object lists, whose view models keep their cells across reloads, turn it on.
    open var preservesSelectedItemAcrossReloads = false

    /// The cell views on screen when the last `reloadData()` started, by identifier, taken off
    /// their rows and handed out again by `makeView(withIdentifier:owner:)` before AppKit makes new
    /// ones; dropped once the next display is over, and added to by a reload before it. See
    /// *Reusing the Cells on Screen*.
    private var cellViewsKeptAcrossReload: [NSUserInterfaceItemIdentifier: [NSView]] = [:]

    // MARK: - Expansion Autosave Configuration
    //
    // Manual replacement for NSOutlineView's `autosaveExpandedItems`. The
    // built-in mechanism only attempts to restore once, at the first moment all
    // of `autosaveName != nil` / `dataSource` responding to
    // `itemForPersistentObject:` / `numberOfRows > 0` are simultaneously true.
    // When the data source is installed after the initial async data load,
    // that single restore window has already passed and the persisted state is
    // silently ignored. This implementation keeps wire-compatible UserDefaults
    // storage (key `"NSOutlineView Items \(name)"`, value `[String]`) while
    // letting the caller control when to restore.

    /// When non-nil, expand/collapse changes are persisted to UserDefaults under
    /// the AppKit-compatible key `"NSOutlineView Items \(expansionAutosaveName)"`.
    open var expansionAutosaveName: String? {
        didSet {
            guard oldValue != expansionAutosaveName else { return }
            updateExpansionAutosaveObservers()
        }
    }

    /// Converts an item into a stable String key. Return nil to skip the item.
    open var persistentObjectForExpansion: ((Any) -> String?)?

    /// Resolves a persisted String key back into an item. Return nil if the item
    /// is not yet available (e.g. background indexing has not finished).
    open var itemForExpansionPersistentObject: ((String) -> Any?)?

    private var expansionAutosaveObservers: [NSObjectProtocol] = []
    private var isApplyingExpansionAutosave = false

    /// Whether a coalesced autosave flush is already queued on the main
    /// queue. Expand/collapse notifications arrive once per item — an
    /// option-click "expand all" posts one per descendant — and each used
    /// to trigger a full row walk plus a `UserDefaults` write, turning
    /// the burst into O(rows²). One queued flush per burst keeps the
    /// total cost at a single O(rows) walk.
    private var isExpansionPersistScheduled = false

    /// Monotonic counter of structural data changes, bumped by every
    /// `NSOutlineView` entry point that can replace or reshape the item
    /// tree. A queued persist samples it at schedule time and refuses to
    /// flush against a different value.
    ///
    /// Without that check the coalescing window is long enough for a tree
    /// rebuild to land between the expand and the walk. The rebuilt tree
    /// comes back fully collapsed — the sidebar maps every `$nodes`
    /// emission through a fresh cell view model and its `Differentiable`
    /// conformance resolves `differenceIdentifier` to `self`, so every row
    /// is a new item — and the walk then wrote an empty array over the
    /// user's saved state. `restoreExpansionFromAutosave()` runs once per
    /// document, so nothing recovers it.
    ///
    /// Expand / collapse notifications are delivered synchronously
    /// (`NotificationCenter` runs the block inline when the observer queue
    /// is the posting queue), so the sample always describes the tree the
    /// user acted on.
    private var dataStructureVersion = 0

    /// `dataStructureVersion` sampled when the pending persist was
    /// scheduled; nil when no flush is queued.
    private var scheduledExpansionPersistStructureVersion: Int?

    /// Number of persist walks actually performed. Regression seam for
    /// the coalescing behavior (see `StatefulOutlineViewAutosaveTests`).
    package private(set) var expansionAutosavePersistCount = 0

    open func beginFiltering() {
        guard filteringState == .idle else { return }
        saveExpansionState()
        filteringState = .filtering
    }

    open func endFiltering() {
        guard filteringState == .filtering else { return }

        // Save the selected item while everything is still expanded,
        // so parent(forItem:) can traverse the full ancestor chain
        saveSelectedItemDuringFiltering()

        if savedExpandedItems.isEmpty && savedSelectedItem == nil {
            filteringState = .idle
        } else {
            filteringState = .pendingRestore
            // Fallback: if reloadData is not called by the data driver
            // (e.g. when the root-level array doesn't change),
            // force a reload on the next run loop iteration
            DispatchQueue.main.async { [weak self] in
                guard let self, self.filteringState == .pendingRestore else { return }
                self.reloadData()
            }
        }
    }

    // MARK: - Expansion State

    private func saveExpansionState() {
        savedExpandedItems.removeAll()

        let totalRows = numberOfRows

        guard totalRows > 0 else { return }

        for rowIndex in 0 ..< totalRows {
            guard let item = item(atRow: rowIndex) else { continue }

            if isItemExpanded(item), let hashableItem = item as? AnyHashable {
                savedExpandedItems.insert(hashableItem)
            }
        }
    }

    /// Gives the rows back the expansion saved when filtering began. Only the rows the filter
    /// expanded and the user had not are collapsed, each with the rows under it; a row that stays
    /// expanded is left alone. Collapsing everything and expanding the saved rows again rebuilt the
    /// row table twice over — in the sidebar, every section of a 20,000-row list — which kept
    /// ending a filter at 63 ms after everything else had been made fast. The saved rows include
    /// every row above a saved one (`saveExpansionState()` reads the row table, which has a row
    /// for an item only while every row above it is expanded, and
    /// `saveSelectedItemDuringFiltering()` adds the selection's ancestors), so no saved row sits
    /// under a row that collapses.
    private func restoreExpansionState() {
        var topmostRowsToCollapse: [Any] = []
        var levelOfTheLastRowToCollapse: Int?
        for row in 0 ..< numberOfRows {
            let rowLevel = level(forRow: row)
            if let levelOfTheLastRowToCollapse, rowLevel > levelOfTheLastRowToCollapse {
                continue
            }
            levelOfTheLastRowToCollapse = nil
            guard let item = item(atRow: row), isItemExpanded(item) else { continue }
            if let hashableItem = item as? AnyHashable, savedExpandedItems.contains(hashableItem) { continue }
            topmostRowsToCollapse.append(item)
            levelOfTheLastRowToCollapse = rowLevel
        }
        performInOneRowUpdate {
            for item in topmostRowsToCollapse {
                collapseItem(item, collapseChildren: true)
            }
        }
        expandLevelByLevel(savedExpandedItems.filter { !isItemExpanded($0.base) })
        savedExpandedItems.removeAll()
    }

    // MARK: - Expanding Many Rows

    /// Runs `changes` — expansions and collapses — as one update of the row table. Do not unwrap
    /// the calls that go through it.
    ///
    /// Outside an update every `expandItem(_:)` rebuilds the rows below the item it expands, so
    /// expanding many rows one by one grows with the rows times the expansions: 540 expansions in a
    /// 20,000-row list took 85 ms one at a time and 9.8 ms inside one update (proposal
    /// `sidebar-outline-refresh-performance`). A filter reload expands every row it shows, and
    /// ending a filter or restoring from autosave expands every saved row.
    private func performInOneRowUpdate(_ changes: () -> Void) {
        beginUpdates()
        changes()
        endUpdates()
    }

    /// Expands `items`, in whatever order they come, in one row update per level of the tree
    /// (`expandLevelByLevel(_:)`), never one row at a time. An item has a row, and so can be
    /// expanded, only once every item above it is expanded: an item below a collapsed row that is
    /// not among `items`, or one no longer in the tree, is left out.
    ///
    /// The image list's double-click hands it the rows a smart expansion opens
    /// (proposal `sidebar-smart-folder-expansion`).
    public func expandItems<Item: Hashable>(_ items: some Sequence<Item>) {
        expandLevelByLevel(Set(items.map { AnyHashable($0) }))
    }

    /// Expands `items`, parents first, in one row update per level of the tree. An item can be
    /// expanded only once it has a row, which a nested item gets when the row above it expands, so
    /// each pass expands the items that have a row now; an item that never gets one — gone from the
    /// tree — is left out.
    private func expandLevelByLevel(_ items: Set<AnyHashable>) {
        var itemsLeftToExpand = items
        while !itemsLeftToExpand.isEmpty {
            let itemsWithRows = (0 ..< numberOfRows)
                .compactMap { item(atRow: $0) as? AnyHashable }
                .filter { itemsLeftToExpand.contains($0) }
            guard !itemsWithRows.isEmpty else { break }
            performInOneRowUpdate {
                for item in itemsWithRows {
                    expandItem(item)
                }
            }
            itemsLeftToExpand.subtract(itemsWithRows)
        }
    }

    // MARK: - Selection State

    private func saveSelectedItemDuringFiltering() {
        guard selectedRow >= 0, let selected = item(atRow: selectedRow) else {
            savedSelectedItem = nil
            return
        }

        savedSelectedItem = selected as? AnyHashable

        // Add all ancestors to savedExpandedItems so they will be
        // expanded during restore, making the selected item reachable
        var current: Any = selected
        while let parentItem = parent(forItem: current) {
            if let hashableParent = parentItem as? AnyHashable {
                savedExpandedItems.insert(hashableParent)
            }
            current = parentItem
        }
    }

    private func restoreSelectedItem() {
        guard let selectedItem = savedSelectedItem else { return }
        savedSelectedItem = nil

        let row = row(forItem: selectedItem)
        guard row >= 0 else { return }

        selectRowBringingIntoView(row)
    }

    // MARK: - Bringing a Row Into View

    /// Moves the selection to `row`, bringing the row on screen first.
    ///
    /// The order matters. `NSOutlineView` materializes a row view only as the row is scrolled
    /// into view, and applies the emphasized (accent-colored) selection style on a pass after
    /// that. Selecting before scrolling therefore draws the row once with the inactive grey
    /// highlight and flips it to the accent color on the next frame — a visible blink every time
    /// the list has to travel to reach the row, which is exactly what happens when a selection
    /// arrives from the Inspector or the history. Scrolling first, and forcing the layout the raw
    /// clip-view scroll would otherwise defer, means the row view already exists when the
    /// selection lands, so selection and emphasis are drawn in the same pass.
    ///
    /// "On screen" means where nothing pinned over the list covers it — see
    /// `bringRowOutFromUnderPinnedContent(_:)`.
    public func selectRowBringingIntoView(_ row: Int) {
        guard row >= 0, row < numberOfRows else { return }
        bringRowOutFromUnderPinnedContent(row)
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    /// Scrolls `row` to the middle of the part of the list nothing pinned covers, unless it lies
    /// wholly inside that part already.
    ///
    /// Two things are pinned over a sidebar list from macOS 26 on: the bars it runs under — the
    /// toolbar and the tab switcher's bar above, the filter bar below — which reach it as the clip
    /// view's content insets (`NavigatorScrollViewLayout`), and the header of the row's section,
    /// which a list whose group rows float pins right under the top bars while the section scrolls
    /// beneath it. All of the visible rect counts as visible to AppKit, so a row under any of them
    /// used to be taken for one on screen and left covered, and a row near the top of the list was
    /// scrolled no further up than the document's top edge, under the bars.
    private func bringRowOutFromUnderPinnedContent(_ row: Int) {
        guard let scrollView = enclosingScrollView else { return }
        let clipView = scrollView.contentView
        let contentInsets = clipView.contentInsets
        let rowRect = rect(ofRow: row)
        let coveredTopHeight = contentInsets.top + pinnedSectionHeaderHeight(over: row)
        let uncoveredMinY = clipView.bounds.minY + coveredTopHeight
        let uncoveredMaxY = clipView.bounds.maxY - contentInsets.bottom
        guard rowRect.minY < uncoveredMinY || rowRect.maxY > uncoveredMaxY else { return }

        let uncoveredHeight = clipView.bounds.height - coveredTopHeight - contentInsets.bottom
        var proposedBounds = clipView.bounds
        proposedBounds.origin.y = rowRect.midY - uncoveredHeight / 2 - coveredTopHeight
        // The clip view keeps the bounds where it can scroll to, which with content insets starts
        // above the document's top edge, so the first rows can come out from under the top bars.
        let scrolledBounds = clipView.constrainBoundsRect(proposedBounds)
        clipView.scroll(to: scrolledBounds.origin)
        scrollView.reflectScrolledClipView(clipView)
        layoutSubtreeIfNeeded()
    }

    /// The height of the section header that is pinned over `row` while the row's section scrolls
    /// under the top bars: the row of the top-level group item the row sits under, when group rows
    /// float. Zero for a group row itself, and for a row of a list without floating group rows.
    private func pinnedSectionHeaderHeight(over row: Int) -> CGFloat {
        guard floatsGroupRows, var topLevelItem = item(atRow: row) else { return 0 }
        while let parentItem = parent(forItem: topLevelItem) {
            topLevelItem = parentItem
        }
        let headerRow = self.row(forItem: topLevelItem)
        guard headerRow >= 0, headerRow != row, delegate?.outlineView?(self, isGroupItem: topLevelItem) == true else { return 0 }
        return rect(ofRow: headerRow).height
    }

    // MARK: - Row Height Estimation

    /// Turns AppKit's row height estimation back off after every change of delegate. Do not remove
    /// it.
    ///
    /// A source list outline with group rows has rows of different heights — AppKit adds spacing
    /// above every group row but the first — and such a table places the rows it has not measured
    /// yet at an estimated position. `-[NSOutlineView setDelegate:]` turns that estimation on at the
    /// end of every change of delegate, including the resets RxCocoa's delegate proxy performs on
    /// its own. While it is on, a reload or an expansion far down the list leaves part of the
    /// visible rows at the old estimate, and the next scroll draws rows over them: the sidebar
    /// showed two names on one row after filtering, or after a jump to an object far down the list.
    ///
    /// Estimation goes off in the same setter call that turned it on, before any row is laid out
    /// from it. Keep it that way: switching discards the row geometry without moving the row views
    /// already on screen, so switching a list that shows estimated rows misplaces them until the
    /// next `reloadData()`. What it costs: every reload measures all rows, 3–6 ms for a
    /// 14,000-row list. `StatefulOutlineViewRowGeometryTests` fails if the estimation comes back.
    /// Background: `Documentations/ResolvedIssues/2026-09-27-sidebar-rows-drawn-over-each-other.md`.
    open override var delegate: (any NSOutlineViewDelegate)? {
        didSet {
            box.estimatesRowHeights = false
        }
    }

    // MARK: - Mouse Tracking

    /// Overridden only so that AppKit keeps this outline on the mouse tracking loop instead of its
    /// gesture recognizers; the body is just `super`. Do not remove it.
    ///
    /// From macOS 27 every `NSTableView` and `NSOutlineView` handles the mouse with gesture
    /// recognizers, whatever SDK the app links against, and their drag handler
    /// (`-[NSTableView _handleDragSelectionGestureRecognizer:]`) moves the selection with the
    /// pointer only when `allowsMultipleSelection` is on. In a single-selection list such as the
    /// sidebar's, pressing a row and dragging leaves the selection where the drag began, even while
    /// the list autoscrolls under the pointer. macOS 26's tracking loop in `-[NSTableView mouseDown:]`
    /// moved the selection to whichever row the pointer was over.
    ///
    /// AppKit installs none of those recognizers in a table subclass that overrides `mouseDown:` —
    /// the compatibility fallback TN3212 describes — and logs an error for each such view, "Gesture
    /// recognizer support has been disabled because NSTableView subclass … overrides either
    /// mouseDown: or mouseDragged:". That is expected. The tracking loop also makes the outline
    /// first responder on every click, as on macOS 26. What it costs: no native Sidecar touch
    /// handling for these lists (touches reach them through the system's mouse emulation), and none
    /// of what AppKit later adds to the gesture path. There is deliberately no test pinning this:
    /// the only observable handle on it is the set of private `NSTableView.*` gesture recognizers,
    /// and macOS 27.2 renamed them — `mousePanGestureRecognizer` split into
    /// `dragPanGestureRecognizer` and `extendSelectionGestureRecognizer` — so a test over them
    /// reports Apple's renames rather than this project's regressions. Background:
    /// `Documentations/ResolvedIssues/2026-09-25-single-selection-drag-stopped-following-the-pointer.md`.
    open override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
    }

    // MARK: - Keyboard

    /// Offered every key press before the outline handles it; returning `true` takes the press,
    /// and the outline never sees it. Lets a page give keys the outline leaves unhandled a meaning
    /// on its rows — Return opens the selected image, Delete removes the selected bookmark —
    /// without a subclass per page. Arrow keys and type-select still reach the outline when the
    /// handler returns `false`.
    open var keyDownHandler: ((NSEvent) -> Bool)?

    open override func keyDown(with event: NSEvent) {
        if keyDownHandler?(event) == true { return }
        super.keyDown(with: event)
    }

    // MARK: - Reload

    open override func reloadData() {
        guard !isReloadingData else { return }
        isReloadingData = true
        defer { isReloadingData = false }

        // Filtering saves and restores the selection itself.
        let selectedItemBeforeReload: AnyHashable? = if preservesSelectedItemAcrossReloads, filteringState == .idle, selectedRow >= 0 {
            item(atRow: selectedRow) as? AnyHashable
        } else {
            nil
        }

        keepCellViewsOnScreen()
        dataStructureVersion &+= 1
        super.reloadData()

        switch filteringState {
        case .idle:
            break
        case .filtering:
            performInOneRowUpdate {
                expandItem(nil, expandChildren: true)
            }
        case .pendingRestore:
            restoreExpansionState()
            restoreSelectedItem()
            filteringState = .idle
        }

        if let selectedItemBeforeReload {
            let rowAfterReload = row(forItem: selectedItemBeforeReload)
            if rowAfterReload < 0 {
                deselectAll(nil)
            } else if rowAfterReload != selectedRow {
                selectRowIndexes(IndexSet(integer: rowAfterReload), byExtendingSelection: false)
            }
        }
    }

    // MARK: - Reusing the Cells on Screen

    /// Hands out a cell kept from the cells on screen when the last `reloadData()` started, ahead
    /// of AppKit's own reuse queue. Do not remove it, nor the call in `reloadData()` that keeps
    /// the cells.
    ///
    /// AppKit's `reloadData()` throws away the cells on screen and makes a new one for every row
    /// the next layout shows: the sidebar's object list made 37 cells, each laid out four or five
    /// times, on every keystroke in its filter field — about 39 ms of the 48 to 74 ms a keystroke
    /// took, whatever the number of rows. Handed back, the same cells are only rebound and laid out
    /// twice, and a reload took about half as long (proposal
    /// `sidebar-outline-refresh-performance`). Every list reaches this through
    /// `box.makeView(ofClass:)`, which asks the table first. A kept cell goes out only under the
    /// identifier it had, after `prepareForReuse()`, as one from AppKit's queue would; a cell's
    /// binding must therefore replace everything the previous row set, as it must for scrolling.
    /// `StatefulOutlineViewCellReuseTests` fails if a reload makes new cells again.
    open override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        if let keptCellView = cellViewsKeptAcrossReload[identifier]?.popLast() {
            keptCellView.prepareForReuse()
            return keptCellView
        }
        return super.makeView(withIdentifier: identifier, owner: owner)
    }

    /// Drops the kept cells no row took. The rows ask for their cells while the window lays out or
    /// prepares to draw after a reload, so by the end of this the cells still kept have no row.
    /// Until then the cells stay kept, and a second reload adds the cells on screen to them rather
    /// than replacing them: two reloads in one run loop turn — the flat object list reloads again
    /// on `didChangeFiltering` — find no cell on screen the second time, and would otherwise lose
    /// the first reload's. A list that does not draw, hidden or out of its window, keeps at most
    /// the cells it had on screen until it next does.
    open override func viewWillDraw() {
        super.viewWillDraw()
        cellViewsKeptAcrossReload.removeAll()
    }

    /// Takes the cells on screen off their rows and keeps them by identifier. They come off their
    /// rows because AppKit may hand the discarded row views out again, and a cell left on one would
    /// make a second cell on that row; a cell without an identifier could not be handed back under
    /// the right one, so it stays where it is.
    private func keepCellViewsOnScreen() {
        enumerateAvailableRowViews { rowView, _ in
            for columnIndex in 0 ..< rowView.numberOfColumns {
                guard let cellView = rowView.view(atColumn: columnIndex) as? NSView,
                      let identifier = cellView.identifier
                else { continue }
                cellView.removeFromSuperview()
                cellViewsKeptAcrossReload[identifier, default: []].append(cellView)
            }
        }
    }

    // The incremental counterparts of `reloadData()`. A diffing adapter
    // reaches for these whenever it can — RxAppKit only falls back to
    // `reloadData()` when the changeset carries `elementUpdated` entries or
    // exceeds its animation threshold — so hooking the full-reload path
    // alone would miss the common tree replacement.

    open override func insertItems(
        at indexes: IndexSet,
        inParent parent: Any?,
        withAnimation animationOptions: NSTableView.AnimationOptions = []
    ) {
        dataStructureVersion &+= 1
        super.insertItems(at: indexes, inParent: parent, withAnimation: animationOptions)
    }

    open override func removeItems(
        at indexes: IndexSet,
        inParent parent: Any?,
        withAnimation animationOptions: NSTableView.AnimationOptions = []
    ) {
        dataStructureVersion &+= 1
        super.removeItems(at: indexes, inParent: parent, withAnimation: animationOptions)
    }

    open override func moveItem(at fromIndex: Int, inParent oldParent: Any?, to toIndex: Int, inParent newParent: Any?) {
        dataStructureVersion &+= 1
        super.moveItem(at: fromIndex, inParent: oldParent, to: toIndex, inParent: newParent)
    }

    open override func reloadItem(_ item: Any?, reloadChildren: Bool) {
        // `reloadChildren: false` only re-reads one row's display values;
        // the subtree, and therefore the expansion state, is untouched.
        if reloadChildren {
            dataStructureVersion &+= 1
        }
        super.reloadItem(item, reloadChildren: reloadChildren)
    }

    // MARK: - Expansion Autosave

    private var expansionAutosaveUserDefaultsKey: String? {
        expansionAutosaveName.map { "NSOutlineView Items \($0)" }
    }

    private func updateExpansionAutosaveObservers() {
        for token in expansionAutosaveObservers {
            NotificationCenter.default.removeObserver(token)
        }
        expansionAutosaveObservers.removeAll()

        guard expansionAutosaveName != nil else { return }

        let center = NotificationCenter.default
        let didExpand = center.addObserver(
            forName: NSOutlineView.itemDidExpandNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleExpansionPersist()
        }
        let didCollapse = center.addObserver(
            forName: NSOutlineView.itemDidCollapseNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleExpansionPersist()
        }
        expansionAutosaveObservers = [didExpand, didCollapse]
    }

    /// Coalesces a burst of expand/collapse notifications into one
    /// persist walk on the next main-queue turn. The full precondition
    /// set re-runs at flush time because the state can change within the
    /// coalescing window (a filter starting, the autosave name clearing).
    /// Best-effort by design: a flush pending when the view deallocates
    /// is dropped, losing at most the burst from the final runloop turn.
    private func scheduleExpansionPersist() {
        guard !isApplyingExpansionAutosave,
              filteringState == .idle,
              expansionAutosaveUserDefaultsKey != nil,
              persistentObjectForExpansion != nil,
              !isExpansionPersistScheduled else { return }
        isExpansionPersistScheduled = true
        scheduledExpansionPersistStructureVersion = dataStructureVersion
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isExpansionPersistScheduled = false
            defer { self.scheduledExpansionPersistStructureVersion = nil }
            self.persistExpansionStateIfNeeded()
        }
    }

    private func persistExpansionStateIfNeeded() {
        // Skip during filter-induced expand/collapse churn and during programmatic
        // restore; only user-driven changes in the idle state should be persisted.
        //
        // The structure version must still match the one sampled at schedule
        // time: the walk below describes whatever tree is installed *now*,
        // and persisting a tree the user never acted on destroys their saved
        // state. Note the guard is on the data changing, not on the walk
        // coming back empty — collapsing every row is a legitimate way to
        // persist an empty set.
        guard !isApplyingExpansionAutosave,
              filteringState == .idle,
              scheduledExpansionPersistStructureVersion == dataStructureVersion,
              let key = expansionAutosaveUserDefaultsKey,
              let persistentObjectForExpansion else { return }

        expansionAutosavePersistCount += 1
        var persistentObjects: [String] = []
        let totalRows = numberOfRows
        for rowIndex in 0 ..< totalRows {
            guard let item = item(atRow: rowIndex), isItemExpanded(item) else { continue }
            if let object = persistentObjectForExpansion(item) {
                persistentObjects.append(object)
            }
        }
        UserDefaults.standard.set(persistentObjects, forKey: key)
    }

    /// Reads the persisted expansion state and applies it. Call after data has
    /// loaded and `itemForExpansionPersistentObject` can successfully resolve
    /// items — for example after the background indexing pass completes.
    open func restoreExpansionFromAutosave() {
        guard let key = expansionAutosaveUserDefaultsKey,
              let itemForExpansionPersistentObject,
              let persistentObjects = UserDefaults.standard.array(forKey: key) as? [String] else {
            return
        }

        isApplyingExpansionAutosave = true
        defer { isApplyingExpansionAutosave = false }

        var hashableItems = Set<AnyHashable>()
        var otherItems: [Any] = []
        for object in persistentObjects {
            guard let item = itemForExpansionPersistentObject(object) else { continue }
            if let hashableItem = item as? AnyHashable {
                hashableItems.insert(hashableItem)
            } else {
                otherItems.append(item)
            }
        }
        expandLevelByLevel(hashableItems)
        for item in otherItems {
            expandItem(item)
        }
    }

    deinit {
        for token in expansionAutosaveObservers {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

#endif
