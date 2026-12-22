#if os(macOS)

import Testing
import UIFoundationSettingsUI
@testable import RuntimeViewerSettingsUI

/// The settings window's sidebar draws its glyphs in the primary label colour. From UIFoundation 0.55.0 on a glyph
/// without a colour of its own takes the sidebar's, the accent colour, so a page added without one stands out.
@Suite("Settings window pages")
@MainActor
struct SettingsWindowPagesTests {
    @Test("every page of the settings window names its glyph's colour")
    func everyPageNamesItsGlyphColour() {
        let titlesWithoutColour = RuntimeViewerSettingsUI.SettingsWindowController.pages().compactMap { page -> String? in
            if case .plainSymbol(_, tint: .some) = page.icon { nil } else { page.title }
        }
        #expect(titlesWithoutColour.isEmpty)
    }
}

#endif
