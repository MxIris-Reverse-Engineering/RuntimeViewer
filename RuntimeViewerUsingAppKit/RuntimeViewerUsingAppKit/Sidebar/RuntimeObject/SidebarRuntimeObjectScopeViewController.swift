import AppKit
import RxAppKit
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication
import RuntimeViewerCore
import RuntimeViewerSettings

/// Popover host for the sidebar scope picker. Lets the user narrow an
/// image's list by `RuntimeObjectKind` (per-group tristate plus per-kind
/// checkboxes) and by `RuntimeObject.Properties` (per-property
/// Any/Only/Exclude). It shows the global Filter Scope with what the image
/// overrides of it: an edit is the image's override and filters the list at
/// once, and an overridden row is bold, with a button that puts it back on the
/// global scope (proposal `filter-scope-global`). A click outside closes it.
///
/// `preferredContentSize` updates flow through standard `NSViewController` KVO
/// directly to `NSPopover`. The UXKit-era version had to be presented through
/// `UXPopoverController`, which KVOed `preferredContentSize` on its own and
/// re-emitted intermediate values to `NSPopover.contentSize` whenever the
/// property was animated — producing the "popover collapses to zero before
/// growing" glitch during disclosure expansion. AppKitPlus's navigation stack
/// takes plain `NSViewController`s, so that bridge is gone.
final class SidebarRuntimeObjectScopeViewController: BaseViewController<SidebarRuntimeObjectScopeViewModel> {
    // MARK: - Header

    private let titleLabel = Label("Filter Scope")
    private let imageNameLabel = Label()

    // MARK: - Suspension

    /// Shown while a reveal has suspended the scope: the rows below say what
    /// the list is filtered by, which it is not just then.
    private let suspensionLabel = Label("Paused to show the revealed object.")
    private let resumeButton = NSButton()
    private lazy var suspensionRow = HStackView(distribution: .fill, alignment: .center, spacing: 8) {
        suspensionLabel
        NSView()
        resumeButton
    }

    // MARK: - Kind section

    private let kindHeaderLabel = Label("Kind")
    private lazy var groupRows: [RuntimeObjectScope.KindGroup: KindGroupRow] = {
        var rows: [RuntimeObjectScope.KindGroup: KindGroupRow] = [:]
        for group in RuntimeObjectScope.KindGroup.allCases {
            rows[group] = KindGroupRow(group: group)
        }
        return rows
    }()

    // MARK: - Property section

    private let propertySeparator = Divider()
    private let propertyHeaderLabel = Label("Properties")
    private let propertyRows = RuntimeObjectScope.Property.allCases.map { PropertyRow(property: $0) }
    private lazy var propertyStack = VStackView(distribution: .fill, alignment: .fill, spacing: 6) {
        propertyHeaderLabel
        for propertyRow in propertyRows {
            propertyRow
        }
    }

    // MARK: - Buttons

    private let revertAllButton = PushButton(title: "Revert All", titleFont: .systemFont(ofSize: 13))
    private let globalScopeButton = PushButton(title: "Global Scope…", titleFont: .systemFont(ofSize: 13))
    private lazy var buttonBar = HStackView(spacing: 8) {
        revertAllButton
        NSView()
        globalScopeButton
    }

    // MARK: - Layout

    /// Room for the widest property title in bold, its revert button and the
    /// segmented control.
    private static let contentWidth: CGFloat = 340

    private static let contentInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)

    private lazy var headerStack = VStackView(distribution: .fill, alignment: .fill, spacing: 2) {
        titleLabel
        imageNameLabel
    }

    /// No spacing: the group rows bring the room between them, so that a click
    /// there opens one too.
    private lazy var kindStack = VStackView(distribution: .fill, alignment: .fill, spacing: 0) {
        kindHeaderLabel
        for group in RuntimeObjectScope.KindGroup.allCases {
            groupRows[group]!
        }
    }

    private lazy var contentStack = VStackView(distribution: .fill, alignment: .fill, spacing: 14) {
        headerStack
        suspensionRow
        Divider()
            .box
            .size(height: 1)
        kindStack
        propertySeparator
            .box
            .size(height: 1)
        propertyStack
        Divider()
            .box
            .size(height: 1)
        buttonBar
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        configureHeader()
        configureKindSection()
        configurePropertySection()

        view.hierarchy {
            contentStack
        }

        contentStack.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(Self.contentInsets)
        }

        // Constrain width so the row layouts (which depend on label
        // intrinsic widths) collapse to a stable popover size rather than
        // expanding to match each Swift kind row.
        contentStack.snp.makeConstraints { make in
            make.width.equalTo(Self.contentWidth)
        }

        preferredContentSize = fittingContentSize()
    }

    /// The size of the rows showing, measured on their stack: `view.fittingSize` would keep the height of every row
    /// hidden since `preferredContentSize` was first set (`fittingSize(insetBy:)`).
    private func fittingContentSize() -> NSSize {
        contentStack.box.fittingSize(insetBy: Self.contentInsets)
    }

    private func configureHeader() {
        titleLabel.do {
            $0.font = .systemFont(ofSize: 13, weight: .semibold)
            $0.textColor = .labelColor
        }
        imageNameLabel.do {
            $0.font = .systemFont(ofSize: 11)
            $0.textColor = .secondaryLabelColor
            $0.lineBreakMode = .byTruncatingMiddle
            $0.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        suspensionLabel.do {
            $0.font = .systemFont(ofSize: 11)
            $0.textColor = .secondaryLabelColor
        }
        resumeButton.do {
            $0.title = "Resume"
            $0.bezelStyle = .accessoryBarAction
            $0.isBordered = true
            $0.controlSize = .small
            $0.toolTip = "Filter the list by the scope again"
        }
        suspensionRow.isHidden = true
        revertAllButton.toolTip = "Put every item of this image back on the global scope"
        globalScopeButton.toolTip = "Open the scope every image follows, in Settings"
    }

    private func configureKindSection() {
        kindHeaderLabel.do {
            $0.font = .systemFont(ofSize: 11, weight: .medium)
            $0.textColor = .secondaryLabelColor
        }
        kindStack.setCustomSpacing(3, after: kindHeaderLabel)
    }

    private func configurePropertySection() {
        propertyHeaderLabel.do {
            $0.font = .systemFont(ofSize: 11, weight: .medium)
            $0.textColor = .secondaryLabelColor
        }
    }

    // MARK: - Bindings

    override func setupBindings(for viewModel: SidebarRuntimeObjectScopeViewModel) {
        super.setupBindings(for: viewModel)

        showRows(of: viewModel)

        let rowEntries = groupRows.values
        let toggleKindStream = Observable.merge(rowEntries.map { $0.toggleKind })
        let toggleGroupStream = Observable.merge(rowEntries.map { $0.toggleGroup })
        let disclosureChangedStream = Observable.merge(rowEntries.map { $0.disclosureChanged })
        let revertStream = Observable.merge(rowEntries.map(\.revert) + propertyRows.map(\.revert))

        let input = SidebarRuntimeObjectScopeViewModel.Input(
            toggleKind: toggleKindStream.asSignal(onErrorSignalWith: .empty()),
            toggleGroup: toggleGroupStream.asSignal(onErrorSignalWith: .empty()),
            setPropertyState: Observable.merge(propertyRows.map(\.stateChanged)).asSignal(onErrorSignalWith: .empty()),
            revert: revertStream.asSignal(onErrorSignalWith: .empty()),
            revertAll: revertAllButton.rx.click.asSignal(),
            resume: resumeButton.rx.click.asSignal(),
            showGlobalScope: globalScopeButton.rx.click.asSignal()
        )

        let output = viewModel.transform(input)

        output.imageName.drive(imageNameLabel.rx.stringValue).disposed(by: rx.disposeBag)
        output.canRevertAll.drive(revertAllButton.rx.isEnabled).disposed(by: rx.disposeBag)

        Driver.combineLatest(output.scope, output.overriddenItems)
            .driveOnNext { [weak self] scope, overriddenItems in
                guard let self else { return }
                apply(scope, overriddenItems: overriddenItems)
            }
            .disposed(by: rx.disposeBag)

        output.isSuspended
            .driveOnNext { [weak self] isSuspended in
                guard let self else { return }
                suspensionRow.isHidden = !isSuspended
                view.layoutSubtreeIfNeeded()
                preferredContentSize = fittingContentSize()
            }
            .disposed(by: rx.disposeBag)

        disclosureChangedStream
            .asSignal(onErrorSignalWith: .empty())
            .emitOnNextMainActor { [weak self] in
                guard let self else { return }
                // 1. Flip body state SYNCHRONOUSLY, OUTSIDE any animation
                //    context. Setting `bodyStack.isHidden = true` inside
                //    an `allowsImplicitAnimation = true` block makes
                //    AppKit treat it as an animator-proxy alpha fade and
                //    leaves NSStackView's `detachesHiddenViews` mechanism
                //    in the OLD arrangement until the animation completes
                //    — so `fittingContentSize()` keeps returning the
                //    pre-collapse size and the popover never shrinks.
                //    Synchronous assignment lets NSStackView re-arrange
                //    immediately, so the layout pass below reads the
                //    correct natural size.
                for row in self.groupRows.values {
                    row.applyDisclosureState()
                }
                self.view.layoutSubtreeIfNeeded()
                let newSize = self.fittingContentSize()

                // 2. Animate the popover resize. Plain NSPopover (now
                //    that the VC is a regular NSViewController) observes
                //    `preferredContentSize` via standard KVO and runs
                //    its own resize animation when the value changes
                //    inside an open CATransaction. `allowsImplicitAnimation`
                //    is fine here — the popover is the only animatable
                //    consumer left in this block.
                NSAnimationContext.runAnimationGroup { [self] context in
                    context.duration = KindGroupRow.disclosureAnimationDuration
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    context.allowsImplicitAnimation = true
                    self.preferredContentSize = newSize
                }
            }
            .disposed(by: rx.disposeBag)
    }

    /// One-shot at popover-open time: show the rows the view model has for the
    /// image (`visibleKinds(in:)`, `visibleProperties`) and hide the others.
    private func showRows(of viewModel: SidebarRuntimeObjectScopeViewModel) {
        for (group, row) in groupRows {
            let visibleKinds = viewModel.visibleKinds(in: group)
            row.isHidden = visibleKinds.isEmpty
            row.applyVisibleKinds(visibleKinds)
        }
        let visibleProperties = viewModel.visibleProperties
        for propertyRow in propertyRows {
            propertyRow.isHidden = !visibleProperties.contains(propertyRow.property)
        }
        // With no row left — a plain C or Objective-C image — the section
        // would otherwise be a heading over nothing.
        let isPropertySectionEmpty = propertyRows.allSatisfy(\.isHidden)
        propertySeparator.isHidden = isPropertySectionEmpty
        propertyStack.isHidden = isPropertySectionEmpty
    }

    private func apply(_ scope: RuntimeObjectScope, overriddenItems: Set<RuntimeObjectScope.Item>) {
        for (group, row) in groupRows {
            row.apply(scope: scope, group: group, overriddenItems: overriddenItems)
        }
        for propertyRow in propertyRows {
            propertyRow.apply(scope: scope, isOverridden: overriddenItems.contains(.property(propertyRow.property)))
        }
        preferredContentSize = fittingContentSize()
    }

    /// The button beside an overridden row's title, hidden until the row is.
    /// Its fixed size keeps the row's height as it comes and goes.
    fileprivate static func makeRevertButton() -> NSButton {
        NSButton().then {
            $0.isBordered = false
            $0.bezelStyle = .accessoryBar
            $0.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: "Use the Global Value")
            $0.imagePosition = .imageOnly
            $0.imageScaling = .scaleProportionallyDown
            $0.toolTip = "Use the global value"
            $0.isHidden = true
            $0.snp.makeConstraints { make in
                make.size.equalTo(16)
            }
        }
    }
}

// MARK: - Kind group row

extension SidebarRuntimeObjectScopeViewController {
    /// Header + collapsible body for one of the three coarse kind groups.
    /// The header carries a tristate checkbox; clicking the disclosure
    /// chevron, or anywhere in the header beside its controls, expands the
    /// body where every individual kind has its own checkbox.
    ///
    /// Click events are forwarded as Observables (`toggleGroup`,
    /// `toggleKind`, `revert`, `disclosureChanged`). The aggregation through internal
    /// `PublishRelay`s is necessary because the row owns multiple per-kind
    /// child buttons — the parent does not subscribe to each child
    /// directly, it consumes the row's merged stream. This is the
    /// "dynamically rebuilt child views" exception called out in CLAUDE.md.
    fileprivate final class KindGroupRow: NSView {
        var toggleGroup: Observable<RuntimeObjectScope.KindGroup> {
            toggleGroupRelay.asObservable()
        }

        var toggleKind: Observable<RuntimeObjectKind> {
            toggleKindRelay.asObservable()
        }

        /// The items to put back on the global scope: one kind, or every kind
        /// of the group.
        var revert: Observable<Set<RuntimeObjectScope.Item>> {
            revertRelay.asObservable()
        }

        var disclosureChanged: Observable<Void> {
            disclosureChangedRelay.asObservable()
        }

        private let toggleGroupRelay = PublishRelay<RuntimeObjectScope.KindGroup>()
        private let toggleKindRelay = PublishRelay<RuntimeObjectKind>()
        private let revertRelay = PublishRelay<Set<RuntimeObjectScope.Item>>()
        private let disclosureChangedRelay = PublishRelay<Void>()

        private let group: RuntimeObjectScope.KindGroup
        private let headerCheckbox = NSButton()
        private let disclosureButton = NSButton()
        private let titleLabel = Label()
        /// Fills the header under its controls and holds the title: a click on
        /// it opens and closes the body. The controls are its siblings, not its
        /// subviews, because a click recognizer above them would hold back
        /// their mouse-down.
        private let headerClickArea = HeaderClickArea()
        private let headerClickGestureRecognizer = NSClickGestureRecognizer()
        private let revertButton = SidebarRuntimeObjectScopeViewController.makeRevertButton()
        private let bodyStack = NSStackView()
        private var contentStackView: NSStackView?

        /// Takes the clicks on the title for itself, and the click that makes
        /// the popover's window key, as the buttons beside it do.
        private final class HeaderClickArea: NSView {
            override func hitTest(_ point: NSPoint) -> NSView? {
                super.hitTest(point) == nil ? nil : self
            }

            override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
                true
            }
        }

        /// One kind's checkbox, the button that reverts it, and the row of both.
        private struct KindRow {
            let checkbox: NSButton
            let revertButton: NSButton
            let view: NSView
        }

        private var kindRows: [RuntimeObjectKind: KindRow] = [:]
        /// Kinds the parent VC has flagged as "actually present in the
        /// image." Hidden rows still live in `kindRows` so the
        /// tristate header logic can ignore them. Empty until the VC calls
        /// `applyVisibleKinds(_:)` once at popover-open time; before that
        /// every kind is treated as visible (defensive default for unit
        /// tests / previews).
        private var visibleKinds: Set<RuntimeObjectKind>?

        init(group: RuntimeObjectScope.KindGroup) {
            self.group = group
            super.init(frame: .zero)

            configureSubviews()
            buildLayout()
            wireActions()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override var intrinsicContentSize: NSSize {
            guard let contentStackView else { return super.intrinsicContentSize }
            return NSSize(width: NSView.noIntrinsicMetric, height: contentStackView.fittingSize.height)
        }

        private func configureSubviews() {
            titleLabel.do {
                $0.stringValue = group.title
                $0.font = .systemFont(ofSize: 12, weight: .medium)
                $0.textColor = .labelColor
            }

            headerCheckbox.do {
                $0.setButtonType(.switch)
                $0.title = ""
                $0.allowsMixedState = true
                $0.toolTip = "Toggle all \(group.title) kinds"
            }

            disclosureButton.do {
                $0.bezelStyle = .disclosure
                $0.setButtonType(.onOff)
                $0.title = ""
                $0.state = .off
            }

            bodyStack.do {
                $0.translatesAutoresizingMaskIntoConstraints = false
                $0.distribution = .fill
                $0.orientation = .vertical
                $0.alignment = .leading
                $0.spacing = 6
                $0.edgeInsets = NSEdgeInsets(top: 2, left: 28, bottom: 7, right: 0)
            }

            for kind in group.kinds {
                let checkbox = NSButton().then {
                    $0.setButtonType(.switch)
                    $0.title = kind.scopeTitle
                    $0.translatesAutoresizingMaskIntoConstraints = false
                    $0.setContentHuggingPriority(.required, for: .vertical)
                    $0.setContentCompressionResistancePriority(.required, for: .vertical)
                }
                let revertButton = SidebarRuntimeObjectScopeViewController.makeRevertButton()
                let rowView = HStackView(alignment: .center, spacing: 4) {
                    checkbox
                    revertButton
                }
                rowView.translatesAutoresizingMaskIntoConstraints = false
                // A stack view's own horizontal hugging (~250) ties with the body
                // stack's pull on its rows' trailing edges, which would leave the
                // width ambiguous and could put the button at the row's far end.
                rowView.setHuggingPriority(.defaultHigh, for: .horizontal)
                kindRows[kind] = KindRow(checkbox: checkbox, revertButton: revertButton, view: rowView)
            }
        }

        private func buildLayout() {
            headerClickArea.addGestureRecognizer(headerClickGestureRecognizer)
            headerClickArea.hierarchy {
                titleLabel
            }

            let headerRow = NSView()
            headerRow.hierarchy {
                headerClickArea
                disclosureButton
                headerCheckbox
                revertButton
            }

            let contentStackView = VStackView(distribution: .fill, alignment: .fill, spacing: 3) {
                headerRow
                bodyStack
            }
            self.contentStackView = contentStackView

            addSubview(contentStackView)
            contentStackView.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }
            headerRow.snp.makeConstraints { make in
                make.height.equalTo(Self.headerHeight)
            }
            headerClickArea.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }
            disclosureButton.snp.makeConstraints { make in
                make.leading.centerY.equalToSuperview()
            }
            headerCheckbox.snp.makeConstraints { make in
                make.leading.equalTo(disclosureButton.snp.trailing).offset(Self.headerSpacing)
                make.centerY.equalToSuperview()
            }
            titleLabel.snp.makeConstraints { make in
                make.leading.equalTo(headerCheckbox.snp.trailing).offset(Self.headerSpacing)
                make.centerY.equalToSuperview()
            }
            revertButton.snp.makeConstraints { make in
                make.leading.equalTo(titleLabel.snp.trailing).offset(Self.headerSpacing)
                make.centerY.equalToSuperview()
                make.trailing.lessThanOrEqualToSuperview()
            }
        }

        private func wireActions() {
            // Header click → emit group identifier (model handles the
            // tristate semantics; the checkbox state is reconciled in
            // `apply(scope:group:overriddenItems:)`).
            headerCheckbox.rx.click
                .map { [group] in group }
                .bind(to: toggleGroupRelay)
                .disposed(by: rx.disposeBag)

            // Per-kind clicks → emit the kind. Each child button has its
            // own rx subscription; RxAppKit's ActionProxy lets them coexist
            // on the same control if needed.
            for (kind, row) in kindRows {
                row.checkbox.rx.click
                    .map { kind }
                    .bind(to: toggleKindRelay)
                    .disposed(by: rx.disposeBag)
                row.revertButton.rx.click
                    .map { Set([RuntimeObjectScope.Item.kind(kind)]) }
                    .bind(to: revertRelay)
                    .disposed(by: rx.disposeBag)
            }

            revertButton.rx.click
                .map { [group] in Set(group.kinds.map(RuntimeObjectScope.Item.kind)) }
                .bind(to: revertRelay)
                .disposed(by: rx.disposeBag)

            // Forward disclosure clicks so the parent VC can drive the
            // animation. The row deliberately does NOT animate its own
            // body inside a separate `NSAnimationContext` because that can
            // run a frame ahead of the popover resize.
            disclosureButton.rx.click
                .bind(to: disclosureChangedRelay)
                .disposed(by: rx.disposeBag)

            headerClickGestureRecognizer.rx.event
                .asSignal()
                .emitOnNextMainActor { [weak self] _ in
                    guard let self else { return }
                    disclosureButton.setNextState()
                    disclosureChangedRelay.accept(())
                }
                .disposed(by: rx.disposeBag)

            // Initial state: collapsed.
            applyDisclosureState()
        }

        /// Sync `bodyStack`'s visibility with the disclosure button's
        /// current state. This is called synchronously before the parent
        /// view controller measures the target popover size.
        fileprivate func applyDisclosureState() {
            if disclosureButton.state == .on {
                rebuildBodyStackArrangedSubviews()
                bodyStack.isHidden = false
            } else {
                bodyStack.isHidden = true
                removeBodyStackArrangedSubviews()
            }
            invalidateLayoutSizing()
        }

        fileprivate static let disclosureAnimationDuration: TimeInterval = 0.2

        /// The controls' 16 points and the room to the rows above and below.
        private static let headerHeight: CGFloat = 22

        private static let headerSpacing: CGFloat = 6

        /// Hide every child checkbox whose kind isn't in `kinds`. Called
        /// once by the parent VC at popover-open time so the row only
        /// surfaces kinds the current image actually carries.
        func applyVisibleKinds(_ kinds: Set<RuntimeObjectKind>) {
            visibleKinds = kinds
            if disclosureButton.state == .on {
                rebuildBodyStackArrangedSubviews()
            }
            invalidateLayoutSizing()
        }

        func apply(scope: RuntimeObjectScope, group: RuntimeObjectScope.KindGroup, overriddenItems: Set<RuntimeObjectScope.Item>) {
            let allKinds = Set(group.kinds)
            // No kind constraint ticks every checkbox: the user-intuitive
            // "everything is in" state.
            let effective = allKinds.filter(scope.includes)
            var isAnyKindOverridden = false
            for (kind, row) in kindRows {
                let isOverridden = overriddenItems.contains(.kind(kind))
                isAnyKindOverridden = isAnyKindOverridden || isOverridden
                row.checkbox.state = effective.contains(kind) ? .on : .off
                row.checkbox.font = isOverridden ? .boldSystemFont(ofSize: NSFont.systemFontSize) : .systemFont(ofSize: NSFont.systemFontSize)
                row.revertButton.isHidden = !isOverridden
            }
            titleLabel.font = .systemFont(ofSize: 12, weight: isAnyKindOverridden ? .bold : .medium)
            revertButton.isHidden = !isAnyKindOverridden

            // Header tristate is computed over the visible kinds only so a
            // group that happens to contain an unavailable kind still
            // shows `.on` when every checkbox the user can see is ticked.
            let consideredKinds = visibleKinds ?? allKinds
            let effectiveVisible = effective.intersection(consideredKinds)
            if consideredKinds.isEmpty || effectiveVisible.isEmpty {
                headerCheckbox.state = .off
            } else if effectiveVisible == consideredKinds {
                headerCheckbox.state = .on
            } else {
                headerCheckbox.state = .mixed
            }
        }

        private func invalidateLayoutSizing() {
            bodyStack.invalidateIntrinsicContentSize()
            contentStackView?.invalidateIntrinsicContentSize()
            invalidateIntrinsicContentSize()
            superview?.invalidateIntrinsicContentSize()
        }

        private func rebuildBodyStackArrangedSubviews() {
            removeBodyStackArrangedSubviews()

            let currentlyVisibleKinds = visibleKinds ?? Set(group.kinds)
            for kind in group.kinds where currentlyVisibleKinds.contains(kind) {
                guard let row = kindRows[kind] else { continue }
                bodyStack.addArrangedSubview(row.view)
            }
        }

        private func removeBodyStackArrangedSubviews() {
            for arrangedSubview in bodyStack.arrangedSubviews {
                bodyStack.removeArrangedSubview(arrangedSubview)
                arrangedSubview.removeFromSuperview()
            }
        }
    }
}

// MARK: - Property row

extension SidebarRuntimeObjectScopeViewController {
    /// One property row: title on the left, Any / Only / Exclude segmented
    /// control on the right. The control width matches across rows so the
    /// rightmost edges line up visually, which is why the revert button of an
    /// overridden row goes beside the title. Like `KindGroupRow` with its
    /// group, the row knows its `property` and reports it with every state
    /// change.
    fileprivate final class PropertyRow: NSView {
        let property: RuntimeObjectScope.Property

        var stateChanged: Observable<(RuntimeObjectScope.Property, RuntimeObjectScope.PropertyState)> {
            stateChangedRelay.asObservable()
        }

        /// The row's property, to put back on the global scope.
        var revert: Observable<Set<RuntimeObjectScope.Item>> {
            revertButton.rx.click.asObservable().map { [property] in [.property(property)] }
        }

        private let stateChangedRelay = PublishRelay<(RuntimeObjectScope.Property, RuntimeObjectScope.PropertyState)>()

        private let titleLabel = Label()
        private let revertButton = SidebarRuntimeObjectScopeViewController.makeRevertButton()
        private let segmented = NSSegmentedControl()
        private var rowStackView: NSStackView?

        init(property: RuntimeObjectScope.Property) {
            self.property = property
            super.init(frame: .zero)

            titleLabel.do {
                $0.stringValue = property.title
                // After `stringValue`, which `Label` mirrors into its tooltip.
                $0.toolTip = property.explanation
                $0.font = .systemFont(ofSize: 12)
                $0.textColor = .labelColor
            }

            segmented.do {
                $0.segmentStyle = .rounded
                $0.segmentCount = 3
                $0.setLabel("Any", forSegment: 0)
                $0.setLabel("Only", forSegment: 1)
                $0.setLabel("Exclude", forSegment: 2)
                $0.selectedSegment = 0
                $0.trackingMode = .selectOne
                $0.controlSize = .small
                $0.font = .systemFont(ofSize: 11)
            }

            let rowStackView = HStackView(distribution: .fill, alignment: .center, spacing: 8) {
                titleLabel
                revertButton
                NSView()
                segmented
            }
            self.rowStackView = rowStackView

            addSubview(rowStackView)
            rowStackView.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }

            // User clicks a segment → look up the new selection and emit
            // the mapped state. `rx.click` fires after the control flips
            // `selectedSegment`, so reading it inside the bind closure
            // returns the post-click value.
            segmented.rx.click
                .compactMap { [weak segmented, property] _ -> (RuntimeObjectScope.Property, RuntimeObjectScope.PropertyState)? in
                    guard let segmented else { return nil }
                    switch segmented.selectedSegment {
                    case 1: return (property, .only)
                    case 2: return (property, .exclude)
                    default: return (property, .any)
                    }
                }
                .bind(to: stateChangedRelay)
                .disposed(by: rx.disposeBag)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override var intrinsicContentSize: NSSize {
            guard let rowStackView else { return super.intrinsicContentSize }
            return NSSize(width: NSView.noIntrinsicMetric, height: rowStackView.fittingSize.height)
        }

        func apply(scope: RuntimeObjectScope, isOverridden: Bool) {
            switch scope[property] {
            case .any: segmented.selectedSegment = 0
            case .only: segmented.selectedSegment = 1
            case .exclude: segmented.selectedSegment = 2
            }
            titleLabel.font = .systemFont(ofSize: 12, weight: isOverridden ? .bold : .regular)
            revertButton.isHidden = !isOverridden
        }
    }
}
