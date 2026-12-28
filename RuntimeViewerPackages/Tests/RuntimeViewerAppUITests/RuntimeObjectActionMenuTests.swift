import AppKit
import Testing
@testable import RuntimeViewerAppCore
@testable import RuntimeViewerAppUI

/// The title and symbol of each runtime object command, which every context menu offering it shows on
/// both platforms. They moved from the macOS app into RuntimeViewerAppUI unchanged, so the Mac's menus
/// look as they did: these are the titles and symbol names the app's own extension had.
@Suite("Runtime object command menu items")
struct RuntimeObjectActionMenuTests {
    private static let expectedTitlesAndSymbolNames: [(action: RuntimeObjectAction, title: String, symbolName: String)] = [
        (.openInNewTab, "Open in New Tab", "plus.square.on.square"),
        (.openInNextEditorPane, "Open in Next Editor Pane", "inset.filled.righthalf.rectangle"),
        (.openGeneratedInterface, "Open Generated Interface", "swift"),
        (.findTypeReferences, "Find Type References", "magnifyingglass"),
        (.copyName, "Copy Name", "doc.on.doc"),
    ]

    @Test("every command keeps the title the Mac's menus showed")
    func titlesAreUnchanged() {
        for expected in Self.expectedTitlesAndSymbolNames {
            #expect(expected.action.menuTitle == expected.title)
        }
    }

    @Test("every command keeps the symbol the Mac's menus showed, named through SystemSymbol")
    func symbolsAreUnchanged() {
        for expected in Self.expectedTitlesAndSymbolNames {
            #expect(expected.action.menuSymbol.rawValue == expected.symbolName)
        }
    }

    @MainActor
    @Test("every command's image is the system symbol it names")
    func imagesAreDrawn() throws {
        for expected in Self.expectedTitlesAndSymbolNames {
            let image = try #require(expected.action.menuImage)
            let systemImage = try #require(NSImage(systemSymbolName: expected.symbolName, accessibilityDescription: nil))
            #expect(image.size == systemImage.size)
        }
    }
}
