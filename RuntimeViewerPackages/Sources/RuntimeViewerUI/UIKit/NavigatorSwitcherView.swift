#if os(iOS) || os(visionOS)

import UIKit

/// The navigator switcher at the top of a sidebar level, the counterpart of the segmented control at
/// the top of the Mac's sidebar (proposal `ios-sidebar-navigators`): a segmented control with one
/// symbol per navigator, the selected segment filled with the tint colour and its symbol filled and
/// white, as the Mac's selected segment is drawn in the accent colour; and a small activity mark on a
/// navigator whose work is in progress — the Report's.
///
/// The view decides nothing: a tap reports the segment's index through `selectionHandler`, and the
/// owner sets `selectedIndex` once the navigator is on screen.
public final class NavigatorSwitcherView: UIView {
    /// One navigator: its symbol, the filled symbol it shows while selected, and its name for VoiceOver.
    public struct Item {
        public let image: UIImage?
        public let selectedImage: UIImage?
        public let accessibilityLabel: String

        public init(image: UIImage?, selectedImage: UIImage?, accessibilityLabel: String) {
            self.image = image
            self.selectedImage = selectedImage
            self.accessibilityLabel = accessibilityLabel
        }
    }

    /// A segment the user tapped, by its index.
    public var selectionHandler: ((Int) -> Void)?

    /// The navigator on screen.
    public var selectedIndex: Int = 0 {
        didSet {
            guard selectedIndex != oldValue else { return }
            updateSegments()
        }
    }

    private let items: [Item]

    private let segmentedControl = UISegmentedControl()

    private var activityIndicators: [UIActivityIndicatorView] = []

    /// The navigators whose activity mark is on, by index.
    private var indexesShowingActivity: Set<Int> = []

    /// How far the segmented control is inset from the view's edges: 16 points at the sides, as the
    /// lists' rows are, and a little room above and below.
    private static let controlInsets = UIEdgeInsets(top: 4, left: 16, bottom: 4, right: 16)

    /// The symbols' size inside the segments.
    private static let symbolConfiguration = UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)

    public init(items: [Item]) {
        self.items = items
        super.init(frame: .zero)
        setup()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        for index in items.indices {
            segmentedControl.insertSegment(with: nil, at: index, animated: false)
        }
        segmentedControl.setTitleTextAttributes([.foregroundColor: UIColor.secondaryLabel], for: .normal)
        segmentedControl.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
        segmentedControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let index = segmentedControl.selectedSegmentIndex
            guard items.indices.contains(index) else { return }
            selectionHandler?(index)
        }, for: .valueChanged)
        addSubview(segmentedControl)
        segmentedControl.snp.makeConstraints { make in
            make.top.equalToSuperview().inset(Self.controlInsets.top)
            make.bottom.equalToSuperview().inset(Self.controlInsets.bottom)
            make.leading.equalTo(safeAreaLayoutGuide).inset(Self.controlInsets.left)
            make.trailing.equalTo(safeAreaLayoutGuide).inset(Self.controlInsets.right)
        }

        for _ in items {
            let activityIndicator = UIActivityIndicatorView(style: .medium)
            activityIndicator.hidesWhenStopped = true
            activityIndicator.transform = CGAffineTransform(scaleX: 0.55, y: 0.55)
            activityIndicator.isUserInteractionEnabled = false
            // The segment says it is in progress; the mark would say it again as an element of its own.
            activityIndicator.isAccessibilityElement = false
            activityIndicator.accessibilityElementsHidden = true
            addSubview(activityIndicator)
            activityIndicators.append(activityIndicator)
        }
        updateSegments()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        // Each mark sits at the top trailing corner of its segment's symbol. The segments share the
        // control's width equally.
        guard !items.isEmpty else { return }
        let controlFrame = segmentedControl.frame
        let segmentWidth = controlFrame.width / CGFloat(items.count)
        for (index, activityIndicator) in activityIndicators.enumerated() {
            activityIndicator.center = CGPoint(
                x: controlFrame.minX + segmentWidth * (CGFloat(index) + 0.5) + 13,
                y: controlFrame.midY - 7
            )
        }
    }

    /// Shows or hides the activity mark on the navigator at `index`.
    public func setShowsActivity(_ showsActivity: Bool, at index: Int) {
        guard activityIndicators.indices.contains(index) else { return }
        let activityIndicator = activityIndicators[index]
        if showsActivity {
            indexesShowingActivity.insert(index)
            activityIndicator.startAnimating()
        } else {
            indexesShowingActivity.remove(index)
            activityIndicator.stopAnimating()
        }
        updateSegments()
    }

    private func updateSegments() {
        segmentedControl.selectedSegmentIndex = items.indices.contains(selectedIndex) ? selectedIndex : UISegmentedControl.noSegment
        segmentedControl.selectedSegmentTintColor = tintColor
        for (index, item) in items.enumerated() {
            let isSelected = index == selectedIndex
            let image = (isSelected ? (item.selectedImage ?? item.image) : item.image)?
                .withConfiguration(Self.symbolConfiguration)
            // A segment's image is what VoiceOver reads for it.
            let accessibilityLabel = indexesShowingActivity.contains(index)
                ? "\(item.accessibilityLabel), In Progress"
                : item.accessibilityLabel
            image?.accessibilityLabel = accessibilityLabel
            // The control keeps an image equal to the one it shows, and with it the old label: the
            // same symbol is equal whatever it is labelled, so the segment is cleared first.
            if segmentedControl.imageForSegment(at: index)?.accessibilityLabel != accessibilityLabel {
                segmentedControl.setImage(nil, forSegmentAt: index)
            }
            segmentedControl.setImage(image, forSegmentAt: index)
        }
    }

    public override func tintColorDidChange() {
        super.tintColorDidChange()
        updateSegments()
    }
}

#endif
