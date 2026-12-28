import AppKit
import RuntimeViewerUI
import RuntimeViewerApplication

/// A result of Open Quickly — a match of the start page's field and of File › Open Quickly…'s bar —
/// drawn as Xcode 27.2 draws a row of its Open Quickly list, which its start page floats under the
/// field too (`IDEOpenQuicklyPrimaryTableCellView` in IDEKit; `/Volumes/RE/Xcode/27.2-27B52/README.md`,
/// "Open Quickly results row" §3–§6). In a 56-point row: the item's icon in a 30-point square 4 points
/// in from the cell's leading edge and 13 down; from 47 points in, its name at 17 points (8 down,
/// 21 tall) over its path at 15 points (30 down, 19 tall), both 10 points short of the trailing edge,
/// with −0.2 points of tracking and cut in the middle. The name shows what the query matched as
/// `RowTextStyle.openQuicklyResult(isSelected:)` draws it; the path is the first component's icon,
/// then the components joined with a chevron, in the secondary label colour.
///
/// A selected row — Xcode gives its cells the emphasized background style there — turns the name's
/// match and the path white and the rest of the name white at 75 %, and AppKit draws a template icon
/// white, as Xcode draws the icon's highlighted image.
///
/// The recent items of the start page keep `ContentStartPageItemCellView`, Xcode's recent file row.
final class OpenQuicklyResultCellView: TableCellView {
    /// The 30-point square the icon is laid out in. The icon keeps its own size and sits in its
    /// middle, as Xcode's `DVTIconView` places an icon in its bounds without clipping it, so a wide
    /// symbol — the framework's — runs a little past the sides instead of being cut off.
    private let iconSlotGuide = NSLayoutGuide()

    private let iconView = ImageView().then {
        $0.imageScaling = .scaleNone
        $0.imageAlignment = .alignCenter
    }

    private let titleLabel = Label().then {
        $0.lineBreakMode = .byTruncatingMiddle
        $0.maximumNumberOfLines = 1
    }

    /// The path's first icon, which Xcode puts in the path's text as an attachment, followed by a
    /// space: a 12-point square whose bottom is 2 points under the text's baseline, a symbol — an
    /// engine's machine — drawn at its own size in its middle. A view of its own here, laid out at the
    /// image's own size around that square's middle.
    private let pathIconView = ImageView().then {
        $0.imageScaling = .scaleNone
        $0.imageAlignment = .alignCenter
    }

    private let pathLabel = Label().then {
        $0.lineBreakMode = .byTruncatingMiddle
        $0.maximumNumberOfLines = 1
    }

    /// What the row shows, kept to draw its text again when the row is selected or deselected.
    private var rowAppearance: ContentStartPageItemCellViewModel.Appearance?

    /// The path's label starts after the path's icon while there is one; without, it falls back to
    /// where the name starts.
    private var pathLeadingAfterIconConstraint: Constraint?

    /// Whether the row is selected, as its row view says through the background style.
    private var isSelected: Bool {
        backgroundStyle == .emphasized
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            guard backgroundStyle != oldValue else { return }
            updateText()
        }
    }

    override func setup() {
        super.setup()

        hierarchy {
            iconView
            titleLabel
            pathIconView
            pathLabel
        }
        addLayoutGuide(iconSlotGuide)

        iconSlotGuide.snp.makeConstraints { make in
            make.leading.equalToSuperview().inset(Metrics.iconSlotLeadingInset)
            make.top.equalToSuperview().inset(Metrics.iconSlotTopInset)
            make.size.equalTo(Metrics.iconSlotSide)
        }

        iconView.snp.makeConstraints { make in
            make.center.equalTo(iconSlotGuide)
        }

        titleLabel.snp.makeConstraints { make in
            make.leading.equalToSuperview().inset(Metrics.textLeadingInset)
            make.trailing.equalToSuperview().inset(Metrics.textTrailingInset)
            make.top.equalToSuperview().inset(Metrics.titleTopInset)
            make.height.equalTo(Metrics.titleHeight)
        }

        // The icon starts the path's text, as Xcode's attachment does: a text field draws its text
        // 2 points inside its frame. Its height comes from the path's font, not from the label's
        // `firstBaseline`, which AppKit puts about 4 points under the baseline the text is drawn on.
        pathIconView.snp.makeConstraints { make in
            make.leading.equalToSuperview().inset(Metrics.textLeadingInset + Metrics.textFieldTextInset)
            make.centerY.equalTo(snp.top).offset(Metrics.pathIconCenterY)
        }

        pathLabel.snp.makeConstraints { make in
            pathLeadingAfterIconConstraint = make.leading.equalTo(pathIconView.snp.trailing).offset(Metrics.pathIconToTextSpacing).constraint
            make.leading.equalToSuperview().inset(Metrics.textLeadingInset).priority(.low)
            make.trailing.equalToSuperview().inset(Metrics.textTrailingInset)
            make.top.equalToSuperview().inset(Metrics.pathTopInset)
            make.height.equalTo(Metrics.pathHeight)
        }

        // Xcode's row height; the File › Open Quickly… bar sizes its rows to their cells.
        snp.makeConstraints { make in
            make.height.equalTo(Metrics.rowHeight).priority(.high)
        }
    }

    func configure(with cellViewModel: ContentStartPageItemCellViewModel) {
        let appearance = cellViewModel.appearance
        rowAppearance = appearance
        iconView.image = Self.iconImage(for: appearance.icon)
        // An image's symbol is a template tinted per kind, as Xcode tints a file's; a selected row
        // turns it white. An object's glyph carries its own colours.
        iconView.contentTintColor = appearance.iconColor?.color
        pathIconView.image = appearance.pathIcon?.inlineImage(symbolConfiguration: Metrics.pathSymbolConfiguration, pictureSide: Metrics.pathIconSide)
        let hasPathIcon = appearance.pathIcon != nil
        pathIconView.isHidden = !hasPathIcon
        if hasPathIcon {
            pathLeadingAfterIconConstraint?.activate()
        } else {
            pathLeadingAfterIconConstraint?.deactivate()
        }
        updateText()
    }

    private func updateText() {
        guard let appearance = rowAppearance else { return }
        titleLabel.attributedStringValue = appearance.titleText.attributedString(in: .openQuicklyResult(isSelected: isSelected))
        pathLabel.attributedStringValue = Self.pathText(joining: appearance.pathComponents, isSelected: isSelected)
    }

    /// The row's icon in its 30-point slot: an image's symbol at 22 points, medium, at the medium
    /// scale, the configuration Xcode's row gives its icon view; an object's glyph at
    /// `ContentStartPageItemCellViewModel.iconSize`, as the start page's other rows draw it.
    private static func iconImage(for icon: IconDescriptor) -> NSImage {
        if case .imageKind(let kind) = icon {
            return kind.icon.withSymbolConfiguration(Metrics.imageSymbolConfiguration) ?? kind.icon
        }
        return icon.image(size: ContentStartPageItemCellViewModel.iconSize)
    }

    /// The path's components with Xcode's separator between each two: a space, SF Symbols'
    /// `chevron.compact.right` at its own size in the line's colour, and a space; the line at 15
    /// points with monospaced digits, white in a selected row and in the secondary label colour
    /// otherwise.
    private static func pathText(joining pathComponents: [String], isSelected: Bool) -> NSAttributedString {
        let color: NSColor = isSelected ? .white : .secondaryLabelColor
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Metrics.pathFont,
            .foregroundColor: color,
            .tracking: Metrics.tracking,
            .paragraphStyle: Metrics.middleTruncatingParagraphStyle,
        ]
        let pathText = NSMutableAttributedString()
        for (componentIndex, component) in pathComponents.enumerated() {
            if componentIndex > 0 {
                pathText.append(NSAttributedString(string: " ", attributes: attributes))
                pathText.append(chevron(color: color, attributes: attributes))
                pathText.append(NSAttributedString(string: " ", attributes: attributes))
            }
            pathText.append(NSAttributedString(string: component, attributes: attributes))
        }
        return pathText
    }

    private static func chevron(color: NSColor, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        guard let image = NSImage(systemSymbolName: "chevron.compact.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(hierarchicalColor: color))
        else { return NSAttributedString(string: "›", attributes: attributes) }
        let attachment = NSTextAttachment()
        attachment.image = image
        let chevron = NSMutableAttributedString(attachment: attachment)
        chevron.addAttributes(attributes, range: NSRange(location: 0, length: chevron.length))
        return chevron
    }
}

extension OpenQuicklyResultCellView {
    /// Xcode 27.2's `-[IDEOpenQuicklyPrimaryTableCellView initWithFrame:]` and `arrangeSubviews`
    /// (IDEKit 0x2AAE78, 0x2AB1D4) and the path's attributed string (`IDEOpenQuicklyDisplayPath`,
    /// 0x87F160, and its icon attachment, 0x2A971C).
    fileprivate enum Metrics {
        static let rowHeight: CGFloat = 56
        static let iconSlotLeadingInset: CGFloat = 4
        static let iconSlotTopInset: CGFloat = 13
        static let iconSlotSide: CGFloat = 30
        static let imageSymbolConfiguration = NSImage.SymbolConfiguration(pointSize: 22, weight: .medium, scale: .medium)
        static let textLeadingInset: CGFloat = 47
        static let textTrailingInset: CGFloat = 10
        static let titleTopInset: CGFloat = 8
        static let titleHeight: CGFloat = 21
        static let pathTopInset: CGFloat = 30
        static let pathHeight: CGFloat = 19
        static let pathFont = NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        static let tracking: CGFloat = -0.2
        /// The path icon attachment's layout size: a picture is drawn in this square.
        static let pathIconSide: CGFloat = 12
        /// A symbol in the path, at the path's point size, bold, at the small scale: the configuration
        /// Xcode builds from the path's font for its icon attachment.
        static let pathSymbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .bold, scale: .small)
        /// How far the path's icon reaches below the text's baseline: its attachment's baseline
        /// adjustment.
        static let pathIconDepthUnderBaseline: CGFloat = 2
        /// How far inside its frame a text field draws its text.
        static let textFieldTextInset: CGFloat = 2
        /// The middle of the path icon's square, from the cell's top: the square ends
        /// `pathIconDepthUnderBaseline` under the path's baseline, which a borderless text field draws
        /// its font's ascender below the field's top — 44.3 points down, where Xcode's lies.
        static let pathIconCenterY: CGFloat = pathTopInset + pathFont.ascender + pathIconDepthUnderBaseline - pathIconSide / 2
        /// From the path's icon to the path's label: the space Xcode puts after the icon, less the text
        /// field's inset, since the label's frame starts before its text.
        static let pathIconToTextSpacing: CGFloat = {
            let spaceWidth = NSAttributedString(string: " ", attributes: [.font: pathFont, .tracking: tracking]).size().width
            return spaceWidth - textFieldTextInset
        }()
        static let middleTruncatingParagraphStyle: NSParagraphStyle = {
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineBreakMode = .byTruncatingMiddle
            return paragraphStyle
        }()
    }
}
