import AppKit
import AppKitPlus
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication

/// A runtime object's row: up to three icons, the title with an optional subtitle under it, and
/// the tags at the trailing edge. Shown by the sidebar's object lists, four of the Inspector's pages
/// and the specialization type picker.
///
/// Its subviews are placed by hand in `layout()` (`RuntimeObjectCellLayout`), and it reports the
/// height they need as its intrinsic height, for the tables that size their rows automatically.
/// Keep it free of stack views and constraints: dragging the sidebar's scroller knob through a
/// long list brings a whole screen of new rows on every frame, and solving the constraints of the
/// stack views this cell used to have was the largest part of a new row's cost (proposal
/// `sidebar-scrolling-new-row-cost`).
final class RuntimeObjectCellView<ViewModel: RuntimeObjectCellDisplayable>: TableCellView {
    private let primaryIconImageView = ImageView()

    private let secondaryIconImageView = ImageView()

    private let tertiaryIconImageView = ImageView()

    private let titleLabel = Label()

    private let subtitleLabel = Label()

    /// The appearance's tags, after the title: one `TagButton` each, updated only when the tags
    /// change. Made as rows need them and kept; the ones beyond the current tags are hidden.
    private var tagButtons: [TagButton] = []

    private var appliedTags: [RuntimeObjectCellTag] = []

    /// Clicks on the buttons of the tags currently applied; replaced with them.
    private var tagButtonDisposeBag = DisposeBag()

    /// The tag buttons are rebuilt with the row's data, so their clicks are
    /// gathered here rather than exposed one control at a time.
    private let tagClickedRelay = PublishRelay<RuntimeObjectCellTag.Identifier>()

    /// Lives as long as the cell: forwards the relay to `tagClickHandler`.
    private let tagClickForwardingDisposeBag = DisposeBag()

    /// Told the identifier of each clickable tag a click lands on. The list's cell provider sets
    /// it on every bind, pairing the click with the row the cell shows — a closure rather than a
    /// signal, so that a bind subscribes to nothing.
    var tagClickHandler: ((RuntimeObjectCellTag.Identifier) -> Void)?

    /// The row this cell shows, which tells the cell when its appearance changes.
    private weak var boundViewModel: ViewModel?

    let contentInsets: NSEdgeInsets

    let minimumHeight: CGFloat?

    /// The height of a line of the title's font, and of the subtitle's while it shows.
    private var titleLineHeight: CGFloat = 0

    private var subtitleLineHeight: CGFloat?

    /// What `RuntimeObjectCellLayout` gives the parts on show, reported as the intrinsic height.
    private var contentHeight: CGFloat = NSView.noIntrinsicMetric

    convenience init() {
        self.init(contentInsets: .init())
    }

    init(contentInsets: NSEdgeInsets, minimumHeight: CGFloat? = nil) {
        self.contentInsets = contentInsets
        self.minimumHeight = minimumHeight
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    @MainActor required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setup() {
        super.setup()

        hierarchy {
            primaryIconImageView
            secondaryIconImageView
            tertiaryIconImageView
            titleLabel
            subtitleLabel
        }
        // Placed by frame in `layout()`; nothing here takes part in Auto Layout.
        for subview in [primaryIconImageView, secondaryIconImageView, tertiaryIconImageView, titleLabel, subtitleLabel] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = true
        }

        primaryIconImageView.do {
            $0.contentTintColor = .controlAccentColor
        }

        for item in [secondaryIconImageView, tertiaryIconImageView] {
            item.contentTintColor = .controlAccentColor
            item.isHidden = true
        }

        titleLabel.do {
            $0.alignment = .left
            $0.maximumNumberOfLines = 1
        }

        subtitleLabel.do {
            $0.alignment = .left
            $0.maximumNumberOfLines = 1
            $0.isHidden = true
        }

        let viewsWithTooltip: [NSView] = [primaryIconImageView, secondaryIconImageView, tertiaryIconImageView, titleLabel, subtitleLabel]
        for viewWithTooltip in viewsWithTooltip {
            viewWithTooltip.customTooltipStyle = .runtimeObjectCell
        }

        titleLineHeight = RuntimeObjectCellLayout.lineHeight(of: titleLabel.font ?? .systemFont(ofSize: NSFont.systemFontSize))
        contentHeight = RuntimeObjectCellLayout.height(for: layoutInput())

        tagClickedRelay.asSignal().emitOnNext { [weak self] tagIdentifier in
            guard let self else { return }
            tagClickHandler?(tagIdentifier)
        }
        .disposed(by: tagClickForwardingDisposeBag)
    }

    /// Shows `viewModel`'s row: applies its appearance now and again whenever it changes. The row
    /// this cell showed before stops telling it about its changes. Nothing is subscribed: a long
    /// list binds a whole screen of rows on every frame while its scroller's knob is dragged
    /// (`RuntimeObjectCellAppearanceObserver`).
    func bind(to viewModel: ViewModel) {
        boundViewModel?.appearanceObserver.stopObserving(by: self)
        boundViewModel = viewModel
        apply(viewModel.appearance)
        viewModel.appearanceObserver.observe(by: self) { [weak self] appearance in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.apply(appearance)
            }
        }
    }

    private func apply(_ appearance: RuntimeObjectCellAppearance) {
        primaryIconImageView.image = appearance.primaryIcon?.image
        primaryIconImageView.toolTip = appearance.primaryTooltip

        secondaryIconImageView.image = appearance.secondaryIcon?.image
        secondaryIconImageView.toolTip = appearance.secondaryTooltip
        secondaryIconImageView.isHidden = appearance.secondaryIcon == nil

        tertiaryIconImageView.image = appearance.tertiaryIcon?.image
        tertiaryIconImageView.toolTip = appearance.tertiaryTooltip
        tertiaryIconImageView.isHidden = appearance.tertiaryIcon == nil

        let title = appearance.title.attributedString(in: .list)
        titleLabel.attributedStringValue = title
        titleLineHeight = Self.lineHeight(of: title, fallbackFont: titleLabel.font)

        let subtitle = appearance.subtitle?.attributedString(in: .list)
        subtitleLabel.attributedStringValue = subtitle ?? NSAttributedString()
        subtitleLabel.isHidden = subtitle == nil
        subtitleLineHeight = subtitle.map { Self.lineHeight(of: $0, fallbackFont: subtitleLabel.font) }

        apply(appearance.tags)

        let height = RuntimeObjectCellLayout.height(for: layoutInput())
        if height != contentHeight {
            contentHeight = height
            invalidateIntrinsicContentSize()
        }
        needsLayout = true
    }

    private func apply(_ tags: [RuntimeObjectCellTag]) {
        guard tags != appliedTags else { return }
        appliedTags = tags
        tagButtonDisposeBag = DisposeBag()
        while tagButtons.count < tags.count {
            let tagButton = TagButton()
            tagButton.customTooltipStyle = .runtimeObjectCell
            tagButton.translatesAutoresizingMaskIntoConstraints = true
            hierarchy {
                tagButton
            }
            tagButtons.append(tagButton)
        }
        for (index, tagButton) in tagButtons.enumerated() {
            tagButton.isHidden = index >= tags.count
        }
        for (tagButton, tag) in zip(shownTagButtons, tags) {
            tagButton.title = tag.title
            tagButton.toolTip = tag.toolTip
            tagButton.isClickable = tag.isClickable
            tagButton.rx.click
                .asSignal()
                .map { tag.identifier }
                .emit(to: tagClickedRelay)
                .disposed(by: tagButtonDisposeBag)
        }
    }

    // MARK: - Layout

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: contentHeight)
    }

    override func layout() {
        super.layout()
        let frames = RuntimeObjectCellLayout.frames(in: bounds, for: layoutInput())
        for (iconImageView, iconFrame) in zip(shownIconImageViews, frames.iconFrames) {
            iconImageView.frame = iconFrame
        }
        titleLabel.frame = frames.titleFrame
        if let subtitleFrame = frames.subtitleFrame {
            subtitleLabel.frame = subtitleFrame
        }
        for (tagButton, tagFrame) in zip(shownTagButtons, frames.tagFrames) {
            tagButton.frame = tagFrame
        }
    }

    /// The primary icon always takes its place, even without an image; the other two only while
    /// they show one.
    private var shownIconImageViews: [ImageView] {
        [primaryIconImageView, secondaryIconImageView, tertiaryIconImageView].filter { !$0.isHidden }
    }

    private var shownTagButtons: ArraySlice<TagButton> {
        tagButtons.prefix(appliedTags.count)
    }

    private func layoutInput() -> RuntimeObjectCellLayout.Input {
        RuntimeObjectCellLayout.Input(
            contentInsets: contentInsets,
            minimumHeight: minimumHeight,
            iconSizes: shownIconImageViews.map { $0.image?.size ?? .zero },
            tagSizes: shownTagButtons.map(\.intrinsicContentSize),
            titleLineHeight: titleLineHeight,
            subtitleLineHeight: subtitleLineHeight
        )
    }

    /// A row's text is set at one size throughout (`RowText`); a filter's emphasized runs change only
    /// the weight, which leaves a line's height alone (`RuntimeObjectCellLayoutTests`), so the first
    /// character's font gives the line's height.
    private static func lineHeight(of text: NSAttributedString, fallbackFont: NSFont?) -> CGFloat {
        let font = text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil
        return RuntimeObjectCellLayout.lineHeight(of: font ?? fallbackFont ?? .systemFont(ofSize: NSFont.systemFontSize))
    }

    /// The button showing the tag `identifier` names, for a popover to anchor at.
    func tagView(for identifier: RuntimeObjectCellTag.Identifier) -> NSView? {
        zip(tagButtons, appliedTags).first { _, tag in tag.identifier == identifier }?.0
    }

    /// The primary icon's frame in the cell's own coordinates, for a row view
    /// that draws beside it: the Class page's hierarchy runs its timeline
    /// through the middle of each level's icon.
    var primaryIconFrame: NSRect {
        convert(primaryIconImageView.bounds, from: primaryIconImageView)
    }
}

extension ToolTipStyle {
    /// Every tooltip in a runtime-object cell: the three icons, both labels
    /// and the tags. Built on `.default`, not `.system`: a corner radius makes
    /// UIFoundation swap the system's blurred background for a plain layer,
    /// and a style without a colour of its own would then have that layer
    /// filled with AppKit's private `toolTipColor`, which is made to go with
    /// the blur. `.default` brings a solid background, a hairline border and a
    /// light shadow.
    fileprivate static let runtimeObjectCell = ToolTipStyle.default.with {
        $0.cornerRadius = 8
    }
}
