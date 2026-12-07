// Compiled only where the reconstructed SourceEditor frameworks are on the framework search path:
// official builds after FetchSourceEditorScript.sh, on Apple silicon. Anywhere else the app shows
// interfaces in the built-in text view and links none of them. iOS only: it serves the UIKit build.
#if os(iOS) && arch(arm64) && canImport(SourceEditor)

import UIKit
internal import SourceEditor

/// The fonts of a `SourceEditorTheme`, each drawn in the system's monospaced font — SF Mono — at the
/// same size, weight and slant.
///
/// RuntimeViewer's themes are all the monospaced system font, but the UIKit build of the framework
/// finds a theme's fonts by name, with `UIFont(name:size:)` (`SourceEditorTheme.fontFromString`,
/// reconstruction 26.6.10), and the system font's name starts with a dot and is not one that call
/// finds — Core Text hands back Times instead — while SF Mono itself is not installed on iOS under a
/// name. So the theme dictionary carries Menlo faces of the right size, weight and slant
/// (`SourceEditorThemeConversion`), and this font theme, set on the view in place of the theme's own,
/// draws them in SF Mono. The view takes a font theme of its own beside the colour theme
/// (`SourceEditorView.fontTheme`), and nothing in the framework casts it back to `SourceEditorTheme`.
final class SystemMonospacedFontTheme: SourceEditorFontTheme {
    private let base: SourceEditorTheme

    /// Made once each: the layout manager asks for a token's font every time it lays a line out.
    /// Behind a lock, since nothing promises that every layout happens on the main thread.
    private var fontsByStyle: [FontStyle: UIFont] = [:]
    private let fontsByStyleLock = NSLock()

    private struct FontStyle: Hashable {
        let pointSize: CGFloat
        let isBold: Bool
        let isItalic: Bool
    }

    init(base: SourceEditorTheme) {
        self.base = base
    }

    var plainTextFont: UIFont {
        systemMonospacedFont(matching: base.plainTextFont)
    }

    var lineNumberFont: UIFont {
        systemMonospacedFont(matching: base.plainTextFont)
    }

    func font(for token: SourceEditorTokenType) -> UIFont? {
        base.font(for: token).map(systemMonospacedFont(matching:))
    }

    func strikethroughAttributes(for token: SourceEditorTokenType) -> [NSAttributedString.Key: Any]? {
        base.strikethroughAttributes(for: token)
    }

    /// SF Mono at `font`'s size, semibold where `font` is bold — the weight RuntimeViewer's themes give
    /// a bold style — and italic where it is italic.
    private func systemMonospacedFont(matching font: UIFont) -> UIFont {
        let symbolicTraits = font.fontDescriptor.symbolicTraits
        let style = FontStyle(
            pointSize: font.pointSize,
            isBold: symbolicTraits.contains(.traitBold),
            isItalic: symbolicTraits.contains(.traitItalic)
        )
        fontsByStyleLock.lock()
        defer { fontsByStyleLock.unlock() }
        if let cachedFont = fontsByStyle[style] {
            return cachedFont
        }
        var systemFont = UIFont.monospacedSystemFont(ofSize: style.pointSize, weight: style.isBold ? .semibold : .regular)
        if style.isItalic, let italicDescriptor = systemFont.fontDescriptor.withSymbolicTraits(symbolicTraitsAddingItalic(to: systemFont)) {
            systemFont = UIFont(descriptor: italicDescriptor, size: style.pointSize)
        }
        fontsByStyle[style] = systemFont
        return systemFont
    }

    private func symbolicTraitsAddingItalic(to font: UIFont) -> UIFontDescriptor.SymbolicTraits {
        font.fontDescriptor.symbolicTraits.union(.traitItalic)
    }
}

#endif
