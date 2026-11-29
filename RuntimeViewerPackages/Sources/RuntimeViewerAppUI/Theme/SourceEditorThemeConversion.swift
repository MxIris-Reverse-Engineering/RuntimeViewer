#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#endif

#if canImport(UIKit)
import UIKit
#endif

import Foundation
import Semantic

/// Renders a RuntimeViewer `ThemeProfile` into the `.xccolortheme` dictionary that
/// `SourceEditorTheme` consumes, so the SourceEditor content view uses the colors configured
/// in Settings rather than the theme the framework ships. The macOS and the iOS content panes both
/// use it; the two builds of the framework read the dictionary differently, and the strings are
/// written for the build of this platform (`themeString(for:)`).
///
/// **It overwrites a copy of the framework's own theme instead of building one from nothing.**
/// The format has around fifty keys — console colors, markup fonts, scrollbar markers — and
/// most of them have no counterpart in `ThemeProfile`. Starting from a complete, valid
/// dictionary means the unmapped keys keep working, and a future release adding a key does not
/// produce a theme with a hole in it.
public enum SourceEditorThemeConversion {
    /// The app's theme resolves every `SemanticType` to one of eight text styles, so eight
    /// colors are all there are to distribute. The editor's theme has twenty-eight syntax keys.
    ///
    /// **Every one of the twenty-eight is written.** A key left unset keeps its color from
    /// Xcode's own theme, and the result reads as two themes at once — that is what made
    /// SDK classes purple while classes from the inspected image followed the configured theme.
    /// Each key is listed here against the `SemanticType` that stands for its style; several
    /// keys share a style, which is correct, because the app's theme genuinely cannot tell
    /// those cases apart.
    private static let styleRepresentativeByThemeKey: [String: SemanticType] = [
        // Plain text and things the app's theme has no opinion about.
        "xcode.syntax.plain": .standard,
        "xcode.syntax.string": .standard,
        "xcode.syntax.url": .standard,

        "xcode.syntax.keyword": .keyword,
        "xcode.syntax.attribute": .keyword,

        // Xcode gives preprocessor statements and both kinds of macro one colour; the app's
        // macros are an SDK header's (`NS_SWIFT_NAME`, `NS_REFINED_FOR_SWIFT`), which Xcode's
        // index types as system macros.
        "xcode.syntax.preprocessor": .macro,
        "xcode.syntax.identifier.macro.system": .macro,

        "xcode.syntax.comment": .comment,
        "xcode.syntax.comment.doc": .comment,
        "xcode.syntax.comment.doc.keyword": .comment,
        "xcode.syntax.mark": .comment,
        "xcode.syntax.markup.aside.kind": .comment,
        "xcode.syntax.markup.code": .comment,

        "xcode.syntax.number": .numeric,
        "xcode.syntax.character": .numeric,

        // Names of things, as used rather than declared.
        "xcode.syntax.identifier.class": .type(.class, .name),
        "xcode.syntax.identifier.class.system": .type(.class, .name),
        "xcode.syntax.identifier.type": .type(.class, .name),
        "xcode.syntax.identifier.type.system": .type(.class, .name),

        // Declarations, which is also where the app's theme files plain variables.
        "xcode.syntax.declaration.type": .variable,
        "xcode.syntax.declaration.other": .variable,
        "xcode.syntax.identifier.variable": .variable,
        "xcode.syntax.identifier.variable.system": .variable,
        "xcode.syntax.identifier.constant": .variable,
        "xcode.syntax.identifier.constant.system": .variable,
        "xcode.syntax.identifier.function": .variable,
        "xcode.syntax.identifier.function.system": .variable,

        // The app's macros all come from an SDK, so the project macro key is free to carry the
        // error color — which otherwise has no key of its own.
        "xcode.syntax.identifier.macro": .error,
    ]

    /// The key a range of a given semantic type should be *assigned*.
    ///
    /// One key per style, deliberately: assigning two types that share a style to two different
    /// keys would be indistinguishable on screen while making the node types disagree with what
    /// the theme says. The name is also the framework's node type name, so this same table
    /// tells `SemanticNodeTypeAdjuster` what to retype a node to — that is the point of it being
    /// a table rather than a `switch`.
    public static func syntaxColorKey(for semanticType: SemanticType) -> String {
        switch semanticType {
        case .comment:
            "xcode.syntax.comment"
        case .keyword:
            "xcode.syntax.keyword"
        case .macro:
            "xcode.syntax.identifier.macro.system"
        case .numeric:
            "xcode.syntax.number"
        case .error:
            "xcode.syntax.identifier.macro"
        case .variable, .function(.declaration), .member(.declaration), .type(_, .declaration):
            "xcode.syntax.declaration.other"
        case .type(_, .name), .function(.name), .member(.name):
            "xcode.syntax.identifier.class"
        case .standard, .argument, .other:
            "xcode.syntax.plain"
        }
    }

    /// - Parameters:
    ///   - baseTheme: one of the framework's own `.xccolortheme` dictionaries.
    ///   - baseThemeDimming: the scheme of `baseTheme` to dim its own colours in — those the
    ///     profile does not overwrite, such as the invisibles and markup — for an editor pane
    ///     without the focus (`UnfocusedEditorPaneDimming.dimmedColorTheme(_:colorScheme:)`,
    ///     proposal `dim-unfocused-editor-panes`); `nil` keeps them. The profile's own colours
    ///     arrive dimmed already and overwrite theirs as usual, so nothing is dimmed twice. Ignored
    ///     on iOS, which has a single editor pane and so never one without the focus.
    /// - Returns: `nil` if `baseTheme` is not shaped like a theme, in which case the caller
    ///   should keep using it unmodified rather than hand the editor something malformed.
    public static func themeDictionary(from themeProfile: ThemeProfile, basedOn baseTheme: NSDictionary, baseThemeDimming: UnfocusedEditorPaneDimming.ColorScheme?) -> NSDictionary? {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        let baseTheme = baseThemeDimming.map { UnfocusedEditorPaneDimming.dimmedColorTheme(baseTheme, colorScheme: $0) } ?? baseTheme
        #endif
        guard let converted = baseTheme.mutableCopy() as? NSMutableDictionary,
              let baseSyntaxColors = baseTheme["DVTSourceTextSyntaxColors"] as? NSDictionary,
              let syntaxColors = baseSyntaxColors.mutableCopy() as? NSMutableDictionary,
              let baseSyntaxFonts = baseTheme["DVTSourceTextSyntaxFonts"] as? NSDictionary,
              let syntaxFonts = baseSyntaxFonts.mutableCopy() as? NSMutableDictionary
        else { return nil }

        for (key, semanticType) in styleRepresentativeByThemeKey {
            syntaxColors[key] = themeString(for: themeProfile.color(for: semanticType))
            syntaxFonts[key] = themeString(for: themeProfile.font(for: semanticType))
        }

        converted["DVTSourceTextSyntaxColors"] = syntaxColors
        converted["DVTSourceTextSyntaxFonts"] = syntaxFonts
        converted["DVTSourceTextBackground"] = themeString(for: themeProfile.backgroundColor)
        converted["DVTSourceTextSelectionColor"] = themeString(for: themeProfile.selectionBackgroundColor)
        converted["DVTSourceTextInsertionPointColor"] = themeString(for: themeProfile.color(for: .standard))
        converted["DVTSourceTextCurrentLineHighlightColor"] = themeString(for: themeProfile.currentLineHighlightColor)

        return converted
    }

    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
    /// `"red green blue alpha"`, components in 0…1.
    ///
    /// **Components must be in generic (calibrated) RGB, not sRGB.** The framework builds its
    /// color with the equivalent of `NSColor(calibratedRed:green:blue:alpha:)`, so writing
    /// sRGB components here would land on a different color than the one configured —
    /// measurably, not theoretically: sRGB 0.1/0.9/0.4 renders as 0.420/0.886/0.459 while the
    /// same triple read as calibrated renders as 0.404/0.886/0.518.
    ///
    /// Converting the color space is also required rather than defensive: a color from a named
    /// asset or a system color lives in a catalog color space, and reading `redComponent` off
    /// one of those traps.
    private static func themeString(for color: NSColor) -> String {
        guard let genericRGBColor = color.usingColorSpace(.genericRGB) else { return "0 0 0 1" }
        return "\(genericRGBColor.redComponent) \(genericRGBColor.greenComponent) \(genericRGBColor.blueComponent) \(genericRGBColor.alphaComponent)"
    }

    /// `"PostScriptName - Size"`.
    private static func themeString(for font: NSFont) -> String {
        "\(font.fontName) - \(font.pointSize)"
    }
    #else
    /// `"red green blue alpha"`, components in 0…1, **in sRGB**: the UIKit build of the framework
    /// reads the string with `UIColor(red:green:blue:alpha:)`, where the AppKit build takes
    /// calibrated RGB (`SourceEditorTheme.colorFromString`, reconstruction 26.6.10). A dynamic
    /// colour resolves against `UITraitCollection.current`, so the caller converts inside the trait
    /// collection of the view it themes (`performAsCurrent`).
    private static func themeString(for color: UIColor) -> String {
        guard let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let sRGBColor = color.cgColor.converted(to: sRGBColorSpace, intent: .defaultIntent, options: nil),
              let components = sRGBColor.components, components.count == 4
        else { return "0 0 0 1" }
        return "\(components[0]) \(components[1]) \(components[2]) \(components[3])"
    }

    /// `"PostScriptName - Size"`, which the UIKit build looks up with `UIFont(name:size:)`
    /// (`SourceEditorTheme.fontFromString`, reconstruction 26.6.10). The system font's name starts
    /// with a dot and is not one `UIFont(name:size:)` finds — Core Text hands back Times instead —
    /// so the theme's monospaced system font is written as the Menlo face of the same weight and
    /// slant, at the theme's size (``systemFontStandInName(isBold:isItalic:)``). The Menlo face only
    /// carries the size, weight and slant: the iOS bridge draws every font in SF Mono, the system's
    /// monospaced font, through a font theme of its own (`SystemMonospacedFontTheme`).
    private static func themeString(for font: UIFont) -> String {
        guard font.fontName.hasPrefix(".") else { return "\(font.fontName) - \(font.pointSize)" }
        let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        let weight = (traits?[.weight] as? CGFloat) ?? UIFont.Weight.regular.rawValue
        let isBold = weight >= UIFont.Weight.semibold.rawValue || font.fontDescriptor.symbolicTraits.contains(.traitBold)
        let isItalic = font.fontDescriptor.symbolicTraits.contains(.traitItalic)
        return "\(systemFontStandInName(isBold: isBold, isItalic: isItalic)) - \(font.pointSize)"
    }
    #endif

    /// The PostScript name of the Menlo face that stands in for the monospaced system font in a theme
    /// for the UIKit build of the framework, which cannot look the system font up by name. The four
    /// faces are the ones iOS ships. Compiled on every platform so that it is tested on the Mac.
    static func systemFontStandInName(isBold: Bool, isItalic: Bool) -> String {
        switch (isBold, isItalic) {
        case (false, false): "Menlo-Regular"
        case (true, false): "Menlo-Bold"
        case (false, true): "Menlo-Italic"
        case (true, true): "Menlo-BoldItalic"
        }
    }
}
