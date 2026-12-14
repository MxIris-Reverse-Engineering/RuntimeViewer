#if os(iOS) || os(visionOS)

import UIKit

extension TabStripView {
    /// One tab: a capsule with an icon and a title, filled while the tab is selected. The selected
    /// tab carries a close button at its leading edge; another tab shows one while the pointer hovers
    /// over it (iPad with a pointer), as the Mac's tabs show theirs under the mouse.
    final class Cell: UICollectionViewCell {
        static let reuseIdentifier = "TabStripView.Cell"

        private let capsuleView = CapsuleView()

        private let closeButton = UIButton(type: .system)

        private let iconView = UIImageView()

        private let titleLabel = UILabel()

        private var closeHandler: (() -> Void)?

        /// The selected tab's title: the footnote size, semibold, scaled with Dynamic Type. A weight
        /// added to a text style's descriptor is not always honoured, so the font is made at the size
        /// and scaled instead.
        private static var selectedTitleFont: UIFont {
            let footnoteSize = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .footnote, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
            return UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: footnoteSize, weight: .semibold))
        }

        private var isSelectedTab = false

        private var isHovered = false {
            didSet {
                guard isHovered != oldValue else { return }
                updateCloseButtonVisibility()
            }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            setup()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func setup() {
            contentView.addSubview(capsuleView)
            capsuleView.addSubview(closeButton)
            capsuleView.addSubview(iconView)
            capsuleView.addSubview(titleLabel)

            var closeConfiguration = UIButton.Configuration.plain()
            closeConfiguration.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
            closeConfiguration.contentInsets = .zero
            closeConfiguration.baseForegroundColor = .secondaryLabel
            closeButton.configuration = closeConfiguration
            closeButton.accessibilityLabel = "Close Tab"
            closeButton.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                closeHandler?()
            }, for: .primaryActionTriggered)

            iconView.contentMode = .scaleAspectFit
            iconView.setContentHuggingPriority(.required, for: .horizontal)
            iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

            titleLabel.font = .preferredFont(forTextStyle: .footnote)
            titleLabel.adjustsFontForContentSizeCategory = true
            titleLabel.lineBreakMode = .byTruncatingTail
            titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            capsuleView.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }
            closeButton.snp.makeConstraints { make in
                make.leading.equalToSuperview().inset(6)
                make.centerY.equalToSuperview()
                make.size.equalTo(22)
            }
            // The icon and the title sit in the middle of the capsule, clear of the close button on
            // either side, as the Mac's tab titles do.
            let contentGuide = UILayoutGuide()
            capsuleView.addLayoutGuide(contentGuide)
            contentGuide.snp.makeConstraints { make in
                make.centerX.equalToSuperview()
                make.centerY.equalToSuperview()
                make.leading.greaterThanOrEqualTo(closeButton.snp.trailing).offset(2)
                make.trailing.lessThanOrEqualToSuperview().inset(30)
            }
            iconView.snp.makeConstraints { make in
                make.leading.equalTo(contentGuide)
                make.centerY.equalTo(contentGuide)
                make.size.equalTo(16)
            }
            titleLabel.snp.makeConstraints { make in
                make.leading.equalTo(iconView.snp.trailing).offset(5)
                make.trailing.equalTo(contentGuide)
                make.top.bottom.equalTo(contentGuide)
            }

            #if os(iOS)
            addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hoverChanged(_:))))
            #endif

            isAccessibilityElement = true
            accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: "Close Tab") { [weak self] _ in
                    guard let self else { return false }
                    closeHandler?()
                    return true
                },
            ]
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            closeHandler = nil
            isHovered = false
        }

        func configure(title: String, image: UIImage?, isSelected: Bool, closeHandler: @escaping () -> Void) {
            self.closeHandler = closeHandler
            isSelectedTab = isSelected
            titleLabel.text = title
            iconView.image = image
            iconView.isHidden = image == nil
            iconView.snp.updateConstraints { make in
                make.size.equalTo(image == nil ? 0 : 16)
            }
            titleLabel.snp.updateConstraints { make in
                make.leading.equalTo(iconView.snp.trailing).offset(image == nil ? 0 : 5)
            }
            capsuleView.backgroundColor = isSelected ? .secondarySystemFill : .clear
            titleLabel.textColor = isSelected ? .label : .secondaryLabel
            titleLabel.font = isSelected ? Self.selectedTitleFont : .preferredFont(forTextStyle: .footnote)
            accessibilityLabel = title
            accessibilityTraits = isSelected ? [.button, .selected] : .button
            updateCloseButtonVisibility()
        }

        private func updateCloseButtonVisibility() {
            closeButton.isHidden = !(isSelectedTab || isHovered)
        }

        #if os(iOS)
        @objc private func hoverChanged(_ recognizer: UIHoverGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed:
                isHovered = true
            default:
                isHovered = false
            }
        }
        #endif
    }

    /// A view rounded into a capsule at whatever height it is laid out to. It rounds itself in its own
    /// layout pass: the cell's runs first, before Auto Layout has given this view its frame, so a
    /// radius taken there is that of an empty frame and the selected tab came out square.
    private final class CapsuleView: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            layer.cornerCurve = .continuous
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = bounds.height / 2
        }
    }
}

#endif
