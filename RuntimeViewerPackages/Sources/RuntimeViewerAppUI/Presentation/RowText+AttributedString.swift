import Foundation
import RuntimeViewerAppCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// How a list draws `RowText`'s roles: the font, colour and paragraph style of each.
public struct RowTextStyle {
    fileprivate let attributes: (_ role: RowText.Role, _ fontSize: CGFloat?) -> [NSAttributedString.Key: Any]

    /// A navigator's, an inspector's or Open Quickly's row: the system font at the row's size (13 points
    /// when it names none), left-aligned and cut at its end. The name is in the label colour, a subtitle
    /// in the secondary one, what a filter did not match in the secondary or tertiary one, and what it
    /// matched in the label colour, semibold — as `NSAttributedString(rowText:fontSize:color:)` draws
    /// them.
    public static let list = RowTextStyle { role, fontSize in
        let pointSize = fontSize ?? 13
        let color: NSUIColor
        var font = NSUIFont.systemFont(ofSize: pointSize)
        switch role {
        case .primary, .hitLine:
            color = .labelColor
        case .secondary, .unresolved:
            color = .secondaryLabelColor
        case .tertiary:
            color = .tertiaryLabelColor
        case .emphasized:
            color = .labelColor
            font = NSUIFont.systemFont(ofSize: pointSize, weight: .semibold)
        }
        return [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: rowParagraphStyle,
        ]
    }

    /// Left-aligned, cut at its end, as a row's title always was.
    private static let rowParagraphStyle: NSParagraphStyle = {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .left
        paragraphStyle.lineBreakMode = .byTruncatingTail
        return paragraphStyle
    }()

    /// The Find navigator's and the Inspector's References tab's rows at `metrics`' sizes: a name in the
    /// title font, a subtitle in the subtitle font, a hit's line in Xcode's hit-line colour with the hit in
    /// bold. The text's own size is not used: the metrics decide it.
    public static func findResult(_ metrics: FindResultCellStyle.Metrics) -> RowTextStyle {
        RowTextStyle { role, _ in
            switch role {
            case .primary:
                [.font: metrics.titleFont, .foregroundColor: FindResultCellStyle.titleColor, .paragraphStyle: FindResultCellStyle.titleParagraphStyle]
            case .secondary:
                [.font: metrics.subtitleFont, .foregroundColor: FindResultCellStyle.subtitleColor, .paragraphStyle: FindResultCellStyle.titleParagraphStyle]
            case .tertiary:
                [.font: metrics.subtitleFont, .foregroundColor: NSUIColor.tertiaryLabelColor, .paragraphStyle: FindResultCellStyle.titleParagraphStyle]
            case .unresolved:
                [.font: metrics.titleFont, .foregroundColor: FindResultCellStyle.unresolvedTitleColor, .paragraphStyle: FindResultCellStyle.titleParagraphStyle]
            case .hitLine:
                [.font: FindResultCellStyle.hitLineFont, .foregroundColor: FindResultCellStyle.hitLineColor]
            case .emphasized:
                [.font: FindResultCellStyle.emphasisFont, .foregroundColor: FindResultCellStyle.emphasisColor]
            }
        }
    }
}

#if os(macOS)
extension RowTextStyle {
    /// A result of Open Quickly — the start page's field and File › Open Quickly…'s bar — as Xcode
    /// 27.2's Open Quickly list draws a result's name (`IDEOpenQuicklyPrimaryTableCellView` and
    /// `IDEOpenQuicklyFilterMatchFormatter` in IDEKit, the filter result colours of DVTUserInterfaceKit's
    /// `DVTTheme`; `/Volumes/RE/Xcode/27.2-27B52/README.md`, "Open Quickly results row" §3 and §5): the
    /// system font with monospaced digits at 17 points, −0.2 points of tracking, cut in the middle.
    /// What the query matched is medium, in the text colour, and the rest regular, in the secondary
    /// label colour; a name nothing matched is regular in the label colour. On a selected row — Xcode
    /// gives its cells the emphasized background style there — the match is in the selected control
    /// text colour and the rest in that colour at 75 %. The row's own font size is not used.
    public static func openQuicklyResult(isSelected: Bool) -> RowTextStyle {
        RowTextStyle { role, _ in
            let font: NSFont
            let color: NSColor
            switch role {
            case .emphasized:
                font = OpenQuicklyResultText.matchFont
                color = isSelected ? .alternateSelectedControlTextColor : .textColor
            case .secondary, .tertiary, .unresolved:
                font = OpenQuicklyResultText.font
                color = isSelected ? OpenQuicklyResultText.selectedUnmatchedColor : .secondaryLabelColor
            case .primary, .hitLine:
                font = OpenQuicklyResultText.font
                color = isSelected ? .alternateSelectedControlTextColor : .labelColor
            }
            return [
                .font: font,
                .foregroundColor: color,
                .tracking: OpenQuicklyResultText.tracking,
                .paragraphStyle: OpenQuicklyResultText.paragraphStyle,
            ]
        }
    }
}

/// The text of an Open Quickly result's name (`RowTextStyle.openQuicklyResult(isSelected:)`).
private enum OpenQuicklyResultText {
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .regular)
    static let matchFont = NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .medium)
    static let selectedUnmatchedColor = NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.75)
    static let tracking: CGFloat = -0.2
    static let paragraphStyle: NSParagraphStyle = {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byTruncatingMiddle
        return paragraphStyle
    }()
}
#endif

extension RowText {
    /// The text in `style`'s fonts and colours, run by run.
    public func attributedString(in style: RowTextStyle) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for run in runs {
            result.append(NSAttributedString(string: run.string, attributes: style.attributes(run.role, fontSize)))
        }
        return result
    }
}
