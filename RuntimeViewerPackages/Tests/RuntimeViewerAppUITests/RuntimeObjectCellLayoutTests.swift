import AppKit
import Foundation
import Testing
import RuntimeViewerArchitectures
import RuntimeViewerUI

/// Where a runtime object's row puts its parts (`RuntimeObjectCellLayout`), which
/// `RuntimeObjectCellView` places its subviews with: the frames its stack views used to give.
@Suite("Runtime object cell layout")
@MainActor
struct RuntimeObjectCellLayoutTests {
    private static let rowBounds = NSRect(x: 0, y: 0, width: 300, height: 24)

    private static let iconSize = NSSize(width: 16, height: 16)

    @Test("icons sit leading and vertically centred, the title right after them")
    func iconsLeading() {
        let frames = RuntimeObjectCellLayout.frames(
            in: Self.rowBounds,
            for: .init(iconSizes: [Self.iconSize, Self.iconSize], titleLineHeight: 16)
        )
        #expect(frames.iconFrames == [NSRect(x: 0, y: 4, width: 16, height: 16), NSRect(x: 22, y: 4, width: 16, height: 16)])
        #expect(frames.titleFrame == NSRect(x: 44, y: 4, width: 256, height: 16))
        #expect(frames.subtitleFrame == nil)
        #expect(frames.tagFrames.isEmpty)
    }

    @Test("tags sit trailing and the title takes the width between")
    func tagsTrailing() {
        let frames = RuntimeObjectCellLayout.frames(
            in: Self.rowBounds,
            for: .init(iconSizes: [Self.iconSize], tagSizes: [NSSize(width: 30, height: 16), NSSize(width: 40, height: 14)], titleLineHeight: 16)
        )
        #expect(frames.tagFrames == [NSRect(x: 226, y: 4, width: 30, height: 16), NSRect(x: 260, y: 5, width: 40, height: 14)])
        #expect(frames.titleFrame == NSRect(x: 22, y: 4, width: 198, height: 16))
    }

    @Test("parts of fractional widths still start on whole points")
    func fractionalWidthsStartOnWholePoints() {
        let frames = RuntimeObjectCellLayout.frames(
            in: Self.rowBounds,
            for: .init(iconSizes: [NSSize(width: 16.5, height: 16)], tagSizes: [NSSize(width: 30.4, height: 16), NSSize(width: 20.3, height: 16)], titleLineHeight: 16)
        )
        let origins = frames.iconFrames.map(\.minX) + frames.tagFrames.map(\.minX) + [frames.titleFrame.minX]
        #expect(origins.allSatisfy { $0 == $0.rounded() }, "\(origins)")
        #expect(frames.titleFrame.width == frames.titleFrame.width.rounded(), "\(frames.titleFrame.width)")
        #expect(frames.titleFrame.maxX + RuntimeObjectCellLayout.itemSpacing <= frames.tagFrames[0].minX)
    }

    @Test("a row too narrow for its title leaves the title no width rather than a negative one")
    func narrowRow() {
        let frames = RuntimeObjectCellLayout.frames(
            in: NSRect(x: 0, y: 0, width: 60, height: 24),
            for: .init(iconSizes: [Self.iconSize], tagSizes: [NSSize(width: 40, height: 16)], titleLineHeight: 16)
        )
        #expect(frames.titleFrame.width == 0)
        #expect(frames.tagFrames == [NSRect(x: 20, y: 4, width: 40, height: 16)])
    }

    @Test("a subtitle stacks under the title two points apart, the pair centred")
    func subtitle() {
        let frames = RuntimeObjectCellLayout.frames(
            in: NSRect(x: 0, y: 0, width: 300, height: 40),
            for: .init(iconSizes: [Self.iconSize], titleLineHeight: 16, subtitleLineHeight: 14)
        )
        #expect(frames.titleFrame == NSRect(x: 22, y: 20, width: 278, height: 16))
        #expect(frames.subtitleFrame == NSRect(x: 22, y: 4, width: 278, height: 14))
        #expect(frames.iconFrames == [NSRect(x: 0, y: 12, width: 16, height: 16)])
    }

    @Test("the insets move every part in from the edges")
    func insets() {
        let frames = RuntimeObjectCellLayout.frames(
            in: Self.rowBounds,
            for: .init(
                contentInsets: NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4),
                iconSizes: [Self.iconSize],
                tagSizes: [NSSize(width: 30, height: 16)],
                titleLineHeight: 16
            )
        )
        #expect(frames.iconFrames == [NSRect(x: 4, y: 4, width: 16, height: 16)])
        #expect(frames.tagFrames == [NSRect(x: 266, y: 4, width: 30, height: 16)])
        #expect(frames.titleFrame == NSRect(x: 26, y: 4, width: 234, height: 16))
    }

    @Test("the height is the tallest part, or the minimum height when that is more, between the insets")
    func height() {
        let insets = NSEdgeInsets(top: 2, left: 0, bottom: 3, right: 0)
        #expect(RuntimeObjectCellLayout.height(for: .init(contentInsets: insets, iconSizes: [Self.iconSize], titleLineHeight: 16)) == 21)
        #expect(RuntimeObjectCellLayout.height(for: .init(contentInsets: insets, minimumHeight: 24, iconSizes: [Self.iconSize], titleLineHeight: 16)) == 29)
        #expect(RuntimeObjectCellLayout.height(for: .init(minimumHeight: 24, iconSizes: [Self.iconSize], titleLineHeight: 16)) == 24)
        #expect(RuntimeObjectCellLayout.height(for: .init(contentInsets: insets, iconSizes: [Self.iconSize], titleLineHeight: 16, subtitleLineHeight: 14)) == 37)
        #expect(RuntimeObjectCellLayout.height(for: .init(iconSizes: [NSSize(width: 20, height: 20)], titleLineHeight: 16)) == 20)
    }

    @Test("a line's height does not depend on the font's weight", arguments: [10.0, 11.0, 12.0, 13.0, 14.0])
    func lineHeightIgnoresWeight(pointSize: Double) {
        let regularLineHeight = RuntimeObjectCellLayout.lineHeight(of: .systemFont(ofSize: pointSize, weight: .regular))
        for weight in [NSFont.Weight.medium, .semibold, .bold] {
            #expect(
                RuntimeObjectCellLayout.lineHeight(of: .systemFont(ofSize: pointSize, weight: weight)) == regularLineHeight,
                "\(pointSize) pt \(weight.rawValue)"
            )
        }
    }

    @Test("the line height is what a single-line label gives the same font", arguments: [10.0, 11.0, 12.0, 13.0, 14.0])
    func lineHeightMatchesLabel(pointSize: Double) {
        for weight in [NSFont.Weight.regular, .medium, .semibold, .bold] {
            let font = NSFont.systemFont(ofSize: pointSize, weight: weight)
            let label = Label()
            label.maximumNumberOfLines = 1
            label.attributedStringValue = NSAttributedString(string: "UIViewController", attributes: [.font: font])
            #expect(
                label.intrinsicContentSize.height == RuntimeObjectCellLayout.lineHeight(of: font),
                "\(pointSize) pt \(weight.rawValue)"
            )
        }
    }
}
