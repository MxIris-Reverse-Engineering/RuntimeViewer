#if os(macOS)

import RuntimeViewerSettings
import Testing
@testable import RuntimeViewerSettingsUI

/// The settings window's sidebar draws its glyphs in the primary label colour. From UIFoundation 0.55.0 on a glyph
/// without a colour of its own takes the sidebar's, the accent colour, so a page added without one stands out. And a
/// page something outside the window opens has to be there under the identifier it is opened by.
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

    @Test("every page the window can be opened on is one of its pages")
    func everyPageIdentifierHasItsPage() {
        let pageIdentifiers = Set(RuntimeViewerSettingsUI.SettingsWindowController.pages().map(\.id))
        let missingIdentifiers = RuntimeViewerSettings.Settings.PageIdentifier.allCases.filter { !pageIdentifiers.contains($0.rawValue) }
        #expect(missingIdentifiers.isEmpty)
    }
}

#endif
