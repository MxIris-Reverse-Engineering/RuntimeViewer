#if os(iOS) || os(visionOS)

import UIKit

/// A row of navigator buttons, the counterpart of the segmented control at the top of the Mac's
/// sidebar (proposal `ios-sidebar-navigators`): one symbol per navigator, the selected one filled and
/// tinted, and a small activity mark on a navigator whose work is in progress — the Report's.
///
/// The view decides nothing: a tap reports the button's index through `selectionHandler`, and the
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

    /// The row's height.
    public static let height: CGFloat = 36

    /// A button the user tapped, by its index.
    public var selectionHandler: ((Int) -> Void)?

    /// The navigator on screen.
    public var selectedIndex: Int = 0 {
        didSet {
            guard selectedIndex != oldValue else { return }
            updateButtons()
        }
    }

    private let items: [Item]

    private var buttons: [UIButton] = []

    private var activityIndicators: [UIActivityIndicatorView] = []

    private let buttonStackView = UIStackView()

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
        buttonStackView.axis = .horizontal
        buttonStackView.distribution = .fillEqually
        buttonStackView.alignment = .center
        addSubview(buttonStackView)
        buttonStackView.snp.makeConstraints { make in
            make.leading.trailing.equalTo(safeAreaLayoutGuide).inset(8)
            make.top.bottom.equalToSuperview()
        }

        for (index, item) in items.enumerated() {
            let button = UIButton(type: .system)
            button.accessibilityLabel = item.accessibilityLabel
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                selectionHandler?(index)
            }, for: .primaryActionTriggered)
            buttonStackView.addArrangedSubview(button)
            button.snp.makeConstraints { make in
                make.height.equalTo(Self.height)
            }
            buttons.append(button)

            let activityIndicator = UIActivityIndicatorView(style: .medium)
            activityIndicator.hidesWhenStopped = true
            activityIndicator.transform = CGAffineTransform(scaleX: 0.55, y: 0.55)
            activityIndicator.isUserInteractionEnabled = false
            button.addSubview(activityIndicator)
            activityIndicator.snp.makeConstraints { make in
                make.centerX.equalTo(button.snp.centerX).offset(13)
                make.centerY.equalTo(button.snp.centerY).offset(-9)
            }
            activityIndicators.append(activityIndicator)
        }
        updateButtons()
    }

    public override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.height)
    }

    /// Shows or hides the activity mark on the navigator at `index`.
    public func setShowsActivity(_ showsActivity: Bool, at index: Int) {
        guard activityIndicators.indices.contains(index) else { return }
        let activityIndicator = activityIndicators[index]
        if showsActivity {
            activityIndicator.startAnimating()
        } else {
            activityIndicator.stopAnimating()
        }
        buttons[index].accessibilityValue = showsActivity ? "In progress" : nil
    }

    private func updateButtons() {
        for (index, button) in buttons.enumerated() {
            let isSelected = index == selectedIndex
            let item = items[index]
            button.setImage(isSelected ? (item.selectedImage ?? item.image) : item.image, for: .normal)
            button.tintColor = isSelected ? tintColor : .secondaryLabel
            button.accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
    }

    public override func tintColorDidChange() {
        super.tintColorDidChange()
        updateButtons()
    }
}

#endif
