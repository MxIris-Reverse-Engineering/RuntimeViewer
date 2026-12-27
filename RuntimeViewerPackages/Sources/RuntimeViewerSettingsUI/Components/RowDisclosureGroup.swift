#if os(macOS)

import SwiftUI

/// A disclosure group in a settings form that a click anywhere in its row opens and closes, not one on
/// its chevron alone, which is all a macOS disclosure group takes. A control in the label keeps its
/// own clicks.
struct RowDisclosureGroup<Label: View, Content: View>: View {
    @ViewBuilder
    let content: Content

    @ViewBuilder
    let label: Label

    @State
    private var isExpanded = false

    /// Shorter than SwiftUI's default, which is slow for a row that opens at every click.
    private static var animation: Animation { .easeInOut(duration: 0.15) }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded.animation(Self.animation)) {
            content
        } label: {
            label
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(DisclosureRowShape(isExpanded: isExpanded))
                .onTapGesture {
                    withAnimation(Self.animation) {
                        isExpanded.toggle()
                    }
                }
        }
    }
}

/// The part of a disclosure group's row that opens and closes it: the label with the padding a grouped
/// form puts around it, but nothing below the label of an open group, whose content starts there.
private struct DisclosureRowShape: Shape {
    let isExpanded: Bool

    private static let rowPadding: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        Path(CGRect(
            x: rect.minX - Self.rowPadding,
            y: rect.minY - Self.rowPadding,
            width: rect.width + 2 * Self.rowPadding,
            height: rect.height + (isExpanded ? 1 : 2) * Self.rowPadding
        ))
    }
}

#endif
