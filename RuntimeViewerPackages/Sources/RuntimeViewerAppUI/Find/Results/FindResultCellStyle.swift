#if os(macOS)
import AppKit
#else
import UIKit
#endif
import RuntimeViewerCore
import RuntimeViewerCrossReferences
import RuntimeViewerAppCore

/// Every font and colour a Find result row is drawn with, so tuning the
/// rows means changing a value here and nowhere else. `FindResultNode` (in
/// RuntimeViewerAppCore) describes each row in roles; `RowTextStyle.findResult(_:)`
/// draws the roles in these, and `FindResultCellView` sizes and tints its
/// icon from them. The iOS family's Find page draws its rows in the same
/// fonts, with the system's label colours where Xcode has colours of its own
/// (proposal `ios-sidebar-navigators`).
public enum FindResultCellStyle {
    // MARK: - Sizes

    /// The sizes a row is drawn at. The Find navigator's are Xcode's; the
    /// Inspector's References tab lists the same cross-reference rows a size
    /// down, beside text of its own set in the small system font. A hit's line
    /// keeps the navigator's fonts: only the navigator lists hits.
    public struct Metrics {
        /// The icon's frame, and the size a type's badge is drawn at. The
        /// glyphs below keep their own point size inside it and are scaled
        /// down only when they do not fit.
        public let iconSize: CGFloat

        /// A name: a type's, a function's.
        let titleFont: NSUIFont

        /// What follows a name: the image it is in, and for a cross-reference
        /// how many references it stands for and how sure they are.
        let subtitleFont: NSUIFont

        /// The Find navigator's: 16-point icons and 13-point text, as Xcode
        /// draws its rows.
        public static let navigator = Metrics(iconSize: 16, fontSize: 13)

        /// The Inspector's: 11-point text, the small system font the rest of
        /// the tab is set in, and 14-point icons, as tall as a line of it.
        public static let inspector = Metrics(iconSize: 14, fontSize: smallSystemFontSize)

        /// AppKit's small system font size, which UIKit does not name.
        private static var smallSystemFontSize: CGFloat {
            #if os(macOS)
            NSFont.smallSystemFontSize
            #else
            11
            #endif
        }

        private init(iconSize: CGFloat, fontSize: CGFloat) {
            self.iconSize = iconSize
            self.titleFont = .systemFont(ofSize: fontSize, weight: .medium)
            self.subtitleFont = .systemFont(ofSize: fontSize)
        }
    }

    // MARK: - Icon Tints

    /// Tints the glyphs; a type's badge is drawn in its own colours and
    /// ignores it. Which icon a row shows is `FindResultIcon`'s.
    public static let iconTintColor: NSUIColor = .secondaryLabelColor

    public static let unresolvedIconTintColor: NSUIColor = .tertiaryLabelColor

    // MARK: - Type Rows

    /// A type's name, in `Metrics.titleFont`.
    static let titleColor: NSUIColor = .labelColor

    /// The image the type is in, after its name, in `Metrics.subtitleFont`.
    static let subtitleColor: NSUIColor = .secondaryLabelColor


    /// An unresolved relationship node's name, set in `Metrics.titleFont`.
    static let unresolvedTitleColor: NSUIColor = .secondaryLabelColor

    /// One line, cut at its end with an ellipsis. A title is an attributed string, which AppKit
    /// breaks by its own paragraph style: the label's `lineBreakMode` applies to plain strings
    /// alone (`NSCell.wraps`). Without it a title too long for its row wrapped by word, and the
    /// row drew its first line only — `-` for an Objective-C method.
    static let titleParagraphStyle: NSParagraphStyle = {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byTruncatingTail
        return paragraphStyle
    }()

    // MARK: - Hit Rows

    /// A hit's line, or a member's declaration, outside the hit itself.
    static let hitLineFont: NSUIFont = .systemFont(ofSize: 13)

    #if os(macOS)
    static let hitLineColor: NSColor = .filterResultNonMatchingTextColor
    #else
    static let hitLineColor: UIColor = .secondaryLabel
    #endif

    /// The hit itself.
    static let emphasisFont: NSUIFont = .systemFont(ofSize: 13, weight: .bold)

    #if os(macOS)
    static let emphasisColor: NSColor = .filterResultMatchingTextColor
    #else
    static let emphasisColor: UIColor = .label
    #endif
}
