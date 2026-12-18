#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import UIFoundation

/// Where a runtime object's row puts its parts, worked out from their sizes alone: the icons from
/// the leading edge, the tags from the trailing edge, and the title — with the subtitle under it
/// while there is one — in the width between, every part centred vertically. `RuntimeObjectCellView`
/// places its subviews with it in `layout()` and reports `height(for:)` as its intrinsic height,
/// so that the tables that size their rows automatically still get the row's height.
///
/// It replaces the cell's nested stack views and the constraints behind them: dragging the
/// sidebar's scroller knob through a long list brings a whole screen of new rows on every frame,
/// and solving those constraints for each was the largest part of a row's cost (proposal
/// `sidebar-scrolling-new-row-cost`). The frames are the ones the stack views gave, with one
/// difference: the title takes the whole width left to it rather than its text's, which draws the
/// same and spares measuring the text.
///
/// Coordinates are a view's that is not flipped, as a table cell is not; every origin, and the
/// title's width, is rounded to a whole point, as Auto Layout put the stack views' on whole points.
public enum RuntimeObjectCellLayout {
    public struct Input: Equatable {
        public var contentInsets: NSEdgeInsets

        public var minimumHeight: CGFloat?

        /// The icons shown, leading to trailing.
        public var iconSizes: [NSSize]

        /// The tags shown, leading to trailing.
        public var tagSizes: [NSSize]

        public var titleLineHeight: CGFloat

        /// `nil` while the row shows no subtitle.
        public var subtitleLineHeight: CGFloat?

        public init(
            contentInsets: NSEdgeInsets = NSEdgeInsets(),
            minimumHeight: CGFloat? = nil,
            iconSizes: [NSSize],
            tagSizes: [NSSize] = [],
            titleLineHeight: CGFloat,
            subtitleLineHeight: CGFloat? = nil
        ) {
            self.contentInsets = contentInsets
            self.minimumHeight = minimumHeight
            self.iconSizes = iconSizes
            self.tagSizes = tagSizes
            self.titleLineHeight = titleLineHeight
            self.subtitleLineHeight = subtitleLineHeight
        }

        public static func == (left: Input, right: Input) -> Bool {
            NSEdgeInsetsEqual(left.contentInsets, right.contentInsets)
                && left.minimumHeight == right.minimumHeight
                && left.iconSizes == right.iconSizes
                && left.tagSizes == right.tagSizes
                && left.titleLineHeight == right.titleLineHeight
                && left.subtitleLineHeight == right.subtitleLineHeight
        }
    }

    public struct Frames: Equatable {
        public var iconFrames: [NSRect]

        public var titleFrame: NSRect

        /// `nil` while the row shows no subtitle.
        public var subtitleFrame: NSRect?

        public var tagFrames: [NSRect]
    }

    /// Between two icons, between the last icon and the text, and between the text and the tags.
    public static let itemSpacing: CGFloat = 6

    /// Between two tags.
    public static let tagSpacing: CGFloat = 4

    /// Between the title and the subtitle.
    public static let lineSpacing: CGFloat = 2

    public static func frames(in bounds: NSRect, for input: Input) -> Frames {
        let contentRect = NSRect(
            x: bounds.minX + input.contentInsets.left,
            y: bounds.minY + input.contentInsets.bottom,
            width: max(0, bounds.width - input.contentInsets.left - input.contentInsets.right),
            height: max(0, bounds.height - input.contentInsets.top - input.contentInsets.bottom)
        )

        var leadingX = contentRect.minX
        var iconFrames: [NSRect] = []
        for iconSize in input.iconSizes {
            iconFrames.append(centeredVertically(width: iconSize.width, height: iconSize.height, x: leadingX.rounded(), in: contentRect))
            leadingX += iconSize.width + itemSpacing
        }
        leadingX = leadingX.rounded()

        var tagFrames: [NSRect] = []
        var textTrailingX = contentRect.maxX
        if !input.tagSizes.isEmpty {
            let tagsWidth = input.tagSizes.reduce(0) { $0 + $1.width } + tagSpacing * CGFloat(input.tagSizes.count - 1)
            let tagsStartX = (contentRect.maxX - tagsWidth).rounded(.down)
            var tagX = tagsStartX
            for tagSize in input.tagSizes {
                tagFrames.append(centeredVertically(width: tagSize.width, height: tagSize.height, x: tagX.rounded(), in: contentRect))
                tagX += tagSize.width + tagSpacing
            }
            textTrailingX = tagsStartX - itemSpacing
        }

        let textWidth = max(0, (textTrailingX - leadingX).rounded(.down))
        let textTopY = (contentRect.midY + textBlockHeight(for: input) / 2).rounded()
        let titleFrame = NSRect(x: leadingX, y: textTopY - input.titleLineHeight, width: textWidth, height: input.titleLineHeight)
        let subtitleFrame = input.subtitleLineHeight.map { subtitleLineHeight in
            NSRect(x: leadingX, y: titleFrame.minY - lineSpacing - subtitleLineHeight, width: textWidth, height: subtitleLineHeight)
        }

        return Frames(iconFrames: iconFrames, titleFrame: titleFrame, subtitleFrame: subtitleFrame, tagFrames: tagFrames)
    }

    /// The row's height: its tallest part — or the minimum height, when that is more — between the
    /// insets. The minimum holds for the content inside the insets, as it did for the stack views the
    /// cell used to have.
    public static func height(for input: Input) -> CGFloat {
        let tallestPart = max(
            textBlockHeight(for: input),
            input.iconSizes.map(\.height).max() ?? 0,
            input.tagSizes.map(\.height).max() ?? 0
        )
        return input.contentInsets.top + max(input.minimumHeight ?? 0, tallestPart) + input.contentInsets.bottom
    }

    /// The height a single-line `Label` gives a line of `font`, measured once per font. No formula
    /// over the font's metrics matches it at every size (10 pt system text takes 13 points, where
    /// ascender, descender and leading make 12), so a label measures it.
    @MainActor
    public static func lineHeight(of font: NSFont) -> CGFloat {
        if let lineHeight = lineHeightsByFont[font] {
            return lineHeight
        }
        measuringLabel.attributedStringValue = NSAttributedString(string: "Xy", attributes: [.font: font])
        let lineHeight = measuringLabel.intrinsicContentSize.height
        lineHeightsByFont[font] = lineHeight
        return lineHeight
    }

    @MainActor
    private static var lineHeightsByFont: [NSFont: CGFloat] = [:]

    @MainActor
    private static let measuringLabel = Label().then {
        $0.maximumNumberOfLines = 1
    }

    private static func textBlockHeight(for input: Input) -> CGFloat {
        input.titleLineHeight + (input.subtitleLineHeight.map { lineSpacing + $0 } ?? 0)
    }

    private static func centeredVertically(width: CGFloat, height: CGFloat, x: CGFloat, in contentRect: NSRect) -> NSRect {
        NSRect(x: x, y: (contentRect.midY - height / 2).rounded(), width: width, height: height)
    }
}

#endif
