import AppKit
import RuntimeViewerUI
import RuntimeViewerApplication

/// A row of the start page — a recent object or a match of its Open Quickly field — and of the
/// File › Open Quickly… bar, as Xcode's initial editor draws a recent file: the item's icon in a
/// 32-point slot, and beside it its name and, under the name, its path — the first component's
/// icon, then the components joined with a compact chevron. The hairline under a recent row is
/// the start page list's row view's (`ContentPlaceholderViewController.RecentItemTableRowView`),
/// which starts it at `textLeadingInset`.
final class ContentStartPageItemCellView: TableCellView {
    /// The 32-point square the icon is laid out in. The icon keeps its own size and sits in its
    /// middle, as Xcode's `IconView` places an icon in its layout rect, so a wide symbol — the
    /// framework's is 35 points — runs a little past the sides instead of being cut off.
    private let iconSlotGuide = NSLayoutGuide()

    private let iconView = ImageView().then {
        $0.imageScaling = .scaleNone
        $0.imageAlignment = .alignCenter
    }

    private let titleLabel = Label().then {
        $0.font = .systemFont(ofSize: Metrics.titleFontSize, weight: .regular)
        $0.textColor = .labelColor
        $0.lineBreakMode = .byTruncatingMiddle
        $0.maximumNumberOfLines = 1
    }

    private let pathIconView = ImageView()

    private let pathLabel = Label().then {
        $0.font = .systemFont(ofSize: Metrics.pathFontSize, weight: .regular)
        $0.textColor = .secondaryLabelColor
        $0.lineBreakMode = .byTruncatingMiddle
        $0.maximumNumberOfLines = 1
    }

    /// How far the icon keeps from the row's leading end.
    var contentHorizontalInset: CGFloat = 0 {
        didSet {
            guard contentHorizontalInset != oldValue else { return }
            iconLeadingConstraint?.update(inset: contentHorizontalInset)
        }
    }

    /// Where the name and the path start, from the cell's leading edge: the icon's slot and the
    /// space after it. SwiftUI starts a list row's separator there (the row's `leadingText`
    /// alignment).
    var textLeadingInset: CGFloat {
        contentHorizontalInset + Metrics.iconSlotSide + Metrics.iconToTextSpacing
    }

    private var iconLeadingConstraint: Constraint?

    override func setup() {
        super.setup()

        let pathStackView = HStackView(alignment: .top, spacing: Metrics.pathIconToTextSpacing) {
            pathIconView
            pathLabel
        }

        let textStackView = VStackView(alignment: .leading, spacing: 1) {
            titleLabel
            pathStackView
        }

        hierarchy {
            iconView
            textStackView
        }
        addLayoutGuide(iconSlotGuide)

        // The icon slot's top lines up with the text's, as in Xcode's row, and the two together
        // sit in the middle of the row, whatever its height.
        iconSlotGuide.snp.makeConstraints { make in
            iconLeadingConstraint = make.leading.equalToSuperview().inset(contentHorizontalInset).constraint
            make.top.equalTo(textStackView)
            make.centerY.equalToSuperview().priority(.low)
            make.top.greaterThanOrEqualToSuperview()
            make.size.equalTo(Metrics.iconSlotSide)
        }

        iconView.snp.makeConstraints { make in
            make.center.equalTo(iconSlotGuide)
        }

        pathIconView.snp.makeConstraints { make in
            make.width.equalTo(Metrics.pathIconSide)
            make.height.equalTo(Metrics.pathIconFrameHeight)
        }

        textStackView.snp.makeConstraints { make in
            make.leading.equalTo(iconSlotGuide.snp.trailing).offset(Metrics.iconToTextSpacing)
            make.trailing.lessThanOrEqualToSuperview().inset(Metrics.rowTrailingInset)
        }
    }

    func configure(with cellViewModel: ContentStartPageItemCellViewModel) {
        let appearance = cellViewModel.appearance
        iconView.image = Self.iconImage(for: appearance.icon)
        // An image's symbol is a template tinted per kind, as Xcode tints a file's; a selected row
        // turns it white. An object's glyph carries its own colours.
        iconView.contentTintColor = appearance.iconColor?.color
        titleLabel.stringValue = appearance.title
        pathIconView.image = appearance.pathIcon?.image(size: Metrics.pathIconSide)
        pathIconView.isHidden = appearance.pathIcon == nil
        pathLabel.attributedStringValue = Self.pathText(joining: appearance.pathComponents)
    }

    /// The row's icon in its 32-point slot: an object's glyph at `ContentStartPageItemCellViewModel.iconSize`,
    /// an image's symbol as Xcode draws a symbol in a slot that size.
    private static func iconImage(for icon: IconDescriptor) -> NSImage {
        if case .imageKind(let kind) = icon {
            return kind.icon(inIconSlotOfSide: Metrics.iconSlotSide)
        }
        return icon.image(size: ContentStartPageItemCellViewModel.iconSize)
    }

    /// The path's components with Xcode's separator between each two: a space, SF Symbols'
    /// `chevron.compact.right` at the line's size and colour, and a space.
    private static func pathText(joining pathComponents: [String]) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: Metrics.pathFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let pathText = NSMutableAttributedString()
        for (componentIndex, component) in pathComponents.enumerated() {
            if componentIndex > 0 {
                pathText.append(NSAttributedString(string: " ", attributes: attributes))
                pathText.append(chevron(attributes: attributes))
                pathText.append(NSAttributedString(string: " ", attributes: attributes))
            }
            pathText.append(NSAttributedString(string: component, attributes: attributes))
        }
        return pathText
    }

    private static func chevron(attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let configuration = NSImage.SymbolConfiguration(pointSize: Metrics.pathFontSize, weight: .regular)
            .applying(.init(hierarchicalColor: .secondaryLabelColor))
        guard let image = NSImage(systemSymbolName: "chevron.compact.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        else { return NSAttributedString(string: "›", attributes: attributes) }
        let attachment = NSTextAttachment()
        attachment.image = image
        let chevron = NSMutableAttributedString(attachment: attachment)
        chevron.addAttributes(attributes, range: NSRange(location: 0, length: chevron.length))
        return chevron
    }
}

extension ContentStartPageItemCellView {
    /// The row's measurements: Xcode 27.2's `RecentItemView` and `ItemPathView` in IDEKit (the
    /// proposal `editor-start-page` lists the addresses).
    fileprivate enum Metrics {
        /// The square Xcode's row lays its icon out in (`IconView` with a 32 × 32 layout size); an
        /// object's glyph is drawn smaller inside it, at `ContentStartPageItemCellViewModel.iconSize`,
        /// and an image's symbol at 18 points, as Xcode draws a symbol there.
        static let iconSlotSide: CGFloat = 32
        static let iconToTextSpacing: CGFloat = 4
        static let rowTrailingInset: CGFloat = 4
        static let titleFontSize: CGFloat = 13
        static let pathFontSize: CGFloat = 11
        static let pathIconSide: CGFloat = 12
        static let pathIconFrameHeight: CGFloat = 14
        static let pathIconToTextSpacing: CGFloat = 2
    }
}
