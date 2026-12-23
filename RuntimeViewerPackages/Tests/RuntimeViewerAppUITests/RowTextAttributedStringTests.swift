import AppKit
import Testing
import RuntimeViewerUI
@testable import RuntimeViewerAppCore
@testable import RuntimeViewerAppUI

/// `NSAttributedString(rowText:fontSize:color:)` replaced UIFoundation's attributed string builder in
/// the rows' cell view models (proposal `app-core-ui-split`): a row's title has to come out
/// attribute for attribute as the builder made it.
@Suite("Row text")
@MainActor
struct RowTextAttributedStringTests {
    @Test("A coloured row text has the attributes the builder gave it")
    func colouredRowTextMatchesTheBuilder() {
        let rowText = NSAttributedString(rowText: "NSObject", fontSize: 12, color: .secondaryLabelColor)

        let builtText = NSAttributedString {
            AText("NSObject")
                .foregroundColor(.secondaryLabelColor)
                .font(.systemFont(ofSize: 12))
                .alignment(.left)
                .lineBreakeMode(.byTruncatingTail)
        }

        #expect(rowText.isEqual(to: builtText))
    }

    @Test("A row text without a colour has the attributes the builder gave it, and no colour")
    func uncolouredRowTextMatchesTheBuilder() {
        let rowText = NSAttributedString(rowText: "Foundation", fontSize: 13)

        let builtText = NSAttributedString {
            AText("Foundation")
                .font(.systemFont(ofSize: 13))
                .alignment(.left)
                .lineBreakeMode(.byTruncatingTail)
        }

        #expect(rowText.isEqual(to: builtText))
        #expect(rowText.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
    }

    // MARK: - RowText in a list

    /// A row's `RowText` replaced the attributed strings its cell view model built (proposal
    /// `app-core-without-ui-models`): drawn in a list, each role comes out as the old title did.
    @Test("A list draws each role of a row's text as the old row titles were made", arguments: [
        (RowText.Role.primary, NSColor.labelColor),
        (.secondary, .secondaryLabelColor),
        (.tertiary, .tertiaryLabelColor),
    ])
    func listDrawsEachRoleAsTheOldRowTextInitializerDid(role: RowText.Role, color: NSColor) {
        let drawnText = RowText("NSObject", role: role, fontSize: 12).attributedString(in: .list)

        #expect(drawnText.isEqual(to: NSAttributedString(rowText: "NSObject", fontSize: 12, color: color)))
    }

    @Test("A list draws a filter's matches in the label colour, semibold, as the sidebar did")
    func listDrawsEmphasisAsTheSidebarDid() {
        let drawnText = RowText("NSViewController", role: .tertiary, fontSize: 13)
            .marking([NSRange(location: 2, length: 4)], as: .emphasized)
            .attributedString(in: .list)

        let expectedText = NSMutableAttributedString(attributedString: NSAttributedString(rowText: "NSViewController", fontSize: 13, color: .tertiaryLabelColor))
        expectedText.addAttributes([
            .foregroundColor: NSColor.labelColor,
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
        ], range: NSRange(location: 2, length: 4))

        #expect(drawnText.isEqual(to: expectedText))
    }

    @Test("A row's text that names no size is drawn at 13 points")
    func listDrawsTextWithoutASizeAtThirteenPoints() {
        let drawnText = RowText("Foundation").attributedString(in: .list)

        #expect((drawnText.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 13)
    }

    // MARK: - RowText in Open Quickly's results

    /// The attributes of the run that holds UTF-16 offset `location`.
    private func attributes(of text: NSAttributedString, at location: Int) -> (font: NSFont?, color: NSColor?, tracking: CGFloat?, lineBreakMode: NSLineBreakMode?) {
        let font = text.attribute(.font, at: location, effectiveRange: nil) as? NSFont
        let color = text.attribute(.foregroundColor, at: location, effectiveRange: nil) as? NSColor
        let tracking = (text.attribute(.tracking, at: location, effectiveRange: nil) as? NSNumber).map { CGFloat($0.doubleValue) }
        let paragraphStyle = text.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle
        return (font, color, tracking, paragraphStyle?.lineBreakMode)
    }

    /// Xcode 27.2's Open Quickly list (`IDEOpenQuicklyPrimaryTableCellView`,
    /// `IDEOpenQuicklyFilterMatchFormatter`; `/Volumes/RE/Xcode/27.2-27B52/README.md`, "Open Quickly
    /// results row"): 17 points with monospaced digits, the match medium in the text colour, the rest
    /// regular in the secondary label colour, −0.2 points of tracking, cut in the middle.
    @Test("Open Quickly draws a result's match medium in the text colour and the rest in the secondary label colour, as Xcode does")
    func openQuicklyDrawsTheMatchAsXcodeDoes() {
        let title = RowText("NSViewController", role: .secondary).marking([NSRange(location: 2, length: 4)], as: .emphasized)

        let drawnText = title.attributedString(in: .openQuicklyResult(isSelected: false))

        let unmatched = attributes(of: drawnText, at: 0)
        let matched = attributes(of: drawnText, at: 2)
        #expect(unmatched.font == NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .regular))
        #expect(unmatched.color == .secondaryLabelColor)
        #expect(matched.font == NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .medium))
        #expect(matched.color == .textColor)
        #expect(unmatched.tracking == -0.2 && matched.tracking == -0.2)
        #expect(unmatched.lineBreakMode == .byTruncatingMiddle && matched.lineBreakMode == .byTruncatingMiddle)
    }

    @Test("Open Quickly draws a selected result's match in the selected text colour and the rest in it at 75 %")
    func openQuicklyDrawsASelectedResultAsXcodeDoes() throws {
        let title = RowText("NSViewController", role: .secondary).marking([NSRange(location: 2, length: 4)], as: .emphasized)

        let drawnText = title.attributedString(in: .openQuicklyResult(isSelected: true))

        #expect(attributes(of: drawnText, at: 2).color == .alternateSelectedControlTextColor)
        let unmatchedColor = try #require(attributes(of: drawnText, at: 0).color.flatMap(darkSRGBComponents(of:)))
        let selectedTextColor = try #require(darkSRGBComponents(of: .alternateSelectedControlTextColor))
        #expect(unmatchedColor.red == selectedTextColor.red && unmatchedColor.green == selectedTextColor.green && unmatchedColor.blue == selectedTextColor.blue)
        #expect(abs(unmatchedColor.alpha - selectedTextColor.alpha * 0.75) < 0.001)
    }

    /// `color` in the dark appearance, in sRGB.
    private func darkSRGBComponents(of color: NSColor) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)? {
        var components: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)?
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            guard let resolvedColor = color.usingColorSpace(.sRGB) else { return }
            components = (resolvedColor.redComponent, resolvedColor.greenComponent, resolvedColor.blueComponent, resolvedColor.alphaComponent)
        }
        return components
    }

    @Test("Open Quickly draws a name with no match regular in the label colour")
    func openQuicklyDrawsAnUnmatchedNameInTheLabelColour() {
        let drawnText = RowText("NSObject").attributedString(in: .openQuicklyResult(isSelected: false))

        #expect(attributes(of: drawnText, at: 0).font == NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .regular))
        #expect(attributes(of: drawnText, at: 0).color == .labelColor)
    }
}
