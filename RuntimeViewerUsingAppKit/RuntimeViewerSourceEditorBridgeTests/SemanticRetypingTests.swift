// Compiled only where the reconstructed SourceEditor frameworks are on the framework search path,
// as the bridge under test is.
#if arch(arm64) && canImport(SourceEditor)

import AppKit
import SourceEditor
import SourceModelSupport
@testable import RuntimeViewerSourceEditorBridge
import Testing

/// Pins the path that colours a type *reference* from what the interface generator recorded.
///
/// The parser alone types `Float` in `var linearRed: Swift.Float` as a plain identifier: nothing in
/// the text says it names a type. `SemanticNodeTypeAdjuster` retypes it from the semantic run the
/// app hands `setSource`, but only if the framework consults the adjuster, and that depends on the
/// didSet of `SourceModelLanguageService.nodeTypeAdjuster` passing it on to the syntax token
/// provider. SourceEditor 26.6.1 left that observer out (in Xcode 26.6 the setter, at 0x23908,
/// calls it at 0x23734), so the adjuster was never asked: every type reference in every interface
/// lost its colour, while keywords and declarations, which the grammar types by itself, kept theirs.
/// SourceEditor 26.6.2 restored the observer.
///
/// The tokens come from `enumerateSyntaxTokensOnLine`, which is what the editor colours a line
/// from. The test therefore covers the bridge installing the adjuster, the framework consulting it,
/// and the retyped node reaching the token the theme is looked up by.
@Suite("SemanticRetyping", .serialized)
@MainActor
struct SemanticRetypingTests {
    private static let source = """
    struct Color {
        var linearRed: Swift.Float
    }
    """

    /// What the app assigns to every type-name semantic; see
    /// `SourceEditorThemeConversion.syntaxColorKey(for:)` (RuntimeViewerAppUI).
    private static let typeReferenceNodeTypeName = "xcode.syntax.identifier.class"

    @Test
    func aTypeReferenceTakesItsTypeFromTheSemanticRun() throws {
        let harness = try SourceEditorTestHarness()
        let text = Self.source as NSString
        let typeNameRange = text.range(of: "Float")
        let keywordRange = text.range(of: "var")
        let lineRange = text.lineRange(for: typeNameRange)

        harness.setSource(
            Self.source,
            semanticRanges: [typeNameRange],
            semanticNodeTypeNames: [Self.typeReferenceNodeTypeName]
        )
        harness.layout()

        let tokens = harness.syntaxTokens(onLine: 1)

        // The grammar types the keyword by itself. Checking it first makes a failure below mean
        // that the type name was not retyped, not that the line was never tokenized.
        let keywordColumn = keywordRange.location - lineRange.location
        let keywordToken = try #require(tokens.first { $0.columns.contains(keywordColumn) })
        #expect(keywordToken.type == .keyword(nil))

        let typeNameColumn = typeNameRange.location - lineRange.location
        let typeNameToken = try #require(tokens.first { $0.columns.contains(typeNameColumn) })
        #expect(typeNameToken.type == .identifier(SourceModelIdentifierKind.class(.project)))
    }

    /// The other half of what the macOS framework (the reconstruction's 27 line) asks of the
    /// adjuster: a node no semantic run covers is left to the language's standard symbols.
    ///
    /// `Int` is one of Swift's (`standardSymbols` in `Xcode.SourceCodeLanguage.Swift.plist`), typed
    /// `xcode.syntax.identifier.type.system`, which the token provider reports as an external type
    /// (`SourceModelSyntaxTokenProvider`, 27.2.1). The provider asks its standard-symbol fallback
    /// only when the adjuster answers `false`; answering `true` here would leave `Int` a plain
    /// identifier. `Float` in the test above is a standard symbol too: there the adjuster has to
    /// answer `true`, or the fallback would replace the type its semantic run gave it.
    @Test
    func anIdentifierNoSemanticRunCoversTakesItsStandardType() throws {
        let source = """
        struct Counter {
            var count: Int
        }
        """
        let harness = try SourceEditorTestHarness()
        let text = source as NSString
        let typeNameRange = text.range(of: "Int")
        let lineRange = text.lineRange(for: typeNameRange)

        harness.setSource(source)
        harness.layout()

        let typeNameColumn = typeNameRange.location - lineRange.location
        let typeNameToken = try #require(harness.syntaxTokens(onLine: 1).first { $0.columns.contains(typeNameColumn) })
        #expect(typeNameToken.type == .identifier(SourceModelIdentifierKind.typeDef(.external)))
    }

    /// A C++ class's pseudo-header goes to `setSource` as `"cpp"`. Until the bridge named a
    /// language for that identifier, the data source had no language service, so no adjuster
    /// was installed and nothing on the page was coloured — not even its keywords.
    @Test
    func aCPlusPlusInterfaceIsParsedAndRetyped() throws {
        let source = """
        class Derived : public Base {
            virtual Base *make();
        };
        """
        let harness = try SourceEditorTestHarness()
        let text = source as NSString
        let memberLineRange = text.lineRange(for: text.range(of: "virtual"))
        let typeNameRange = text.range(of: "Base", range: memberLineRange)
        let keywordRange = text.range(of: "virtual")

        harness.setSource(
            source,
            languageIdentifier: "cpp",
            semanticRanges: [typeNameRange],
            semanticNodeTypeNames: [Self.typeReferenceNodeTypeName]
        )
        harness.layout()

        let tokens = harness.syntaxTokens(onLine: 1)

        let keywordColumn = keywordRange.location - memberLineRange.location
        let keywordToken = try #require(tokens.first { $0.columns.contains(keywordColumn) })
        #expect(keywordToken.type == .keyword(nil))

        let typeNameColumn = typeNameRange.location - memberLineRange.location
        let typeNameToken = try #require(tokens.first { $0.columns.contains(typeNameColumn) })
        #expect(typeNameToken.type == .identifier(SourceModelIdentifierKind.class(.project)))
    }

    /// An SDK macro above an Objective-C class — `NS_REFINED_FOR_SWIFT`, as an SDK header's API
    /// notes have RuntimeViewer print it — takes the system macro type from its semantic run, the
    /// key Xcode colours an SDK header's macros with. Objective-C's grammar knows the name only to
    /// skip it (Xcode's `KnownMacros.plist`, typed `xcode.syntax.plain`), so without the run it is
    /// plain text; and the run must not stop the `@interface` line below from being parsed.
    @Test
    func anObjectiveCSDKMacroTakesTheSystemMacroTypeFromItsSemanticRun() throws {
        let source = """
        NS_REFINED_FOR_SWIFT
        @interface UICellConfigurationState : UIViewConfigurationState
        @end
        """
        let harness = try SourceEditorTestHarness()
        let text = source as NSString
        let macroRange = text.range(of: "NS_REFINED_FOR_SWIFT")
        let interfaceLineRange = text.lineRange(for: text.range(of: "@interface"))
        let keywordColumn = text.range(of: "@interface").location - interfaceLineRange.location

        harness.setSource(
            source,
            languageIdentifier: "objc",
            semanticRanges: [macroRange],
            semanticNodeTypeNames: [Self.systemMacroNodeTypeName]
        )
        harness.layout()

        let macroToken = try #require(harness.syntaxTokens(onLine: 0).first { $0.columns.contains(0) })
        #expect(macroToken.type == .identifier(SourceModelIdentifierKind.macro(.external)))

        let keywordToken = try #require(harness.syntaxTokens(onLine: 1).first { $0.columns.contains(keywordColumn) })
        #expect(keywordToken.type == .keyword(nil))
    }

    /// What the app assigns to every macro semantic; see
    /// `SourceEditorThemeConversion.syntaxColorKey(for:)` (RuntimeViewerAppUI).
    private static let systemMacroNodeTypeName = "xcode.syntax.identifier.macro.system"
}

#endif
