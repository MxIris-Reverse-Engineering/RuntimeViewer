// Compiled only where the reconstructed SourceEditor frameworks are on the framework search path:
// official builds after FetchSourceEditorScript.sh, on Apple silicon. Anywhere else the app shows
// interfaces in the built-in text view and links none of them. iOS only: it drives the UIKit build
// of the frameworks, which the iOS pin (PinnedRelease-iOS.txt, the 26.6 line) carries.
#if os(iOS) && arch(arm64) && canImport(SourceEditor)

import UIKit
internal import SourceEditor
internal import SourceModelSupport

/// The iOS bridge: what `SourceEditorBridge` is on macOS, for the UIKit build of the frameworks.
///
/// That build has no folding, no gaps and no event consumers that receive a touch, so this one
/// shows a text with its semantic runs, the theme, line numbers, the minimap, mark separators, the
/// highlight of a tapped identifier's other occurrences and the system find navigator, and keeps the
/// reader's place — and nothing of the comment tags, inline expansions, line-end tags or ⌘-click the
/// macOS bridge adds (`SourceEditorBridging`).
@objc(RuntimeViewerUIKitSourceEditorBridge)
final class UIKitSourceEditorBridge: NSObject, SourceEditorBridging {
    private let sourceEditorView = ReadOnlySourceEditorView(frame: .zero)

    private let semanticNodeTypeAdjuster = SemanticNodeTypeAdjuster()

    /// A gutter has to exist before there are any line numbers to show — the view ships without
    /// one — and it also draws the active-line emphasis, so it stays installed whether or not the
    /// numbers are wanted.
    private let gutter = SourceEditorGutter()

    /// Answers the editor's question of where else the identifier under the insertion point
    /// appears. Every new language service gets it as its host, which holds it weakly.
    private let symbolOccurrenceProvider = SymbolOccurrenceProvider()

    /// Where the reader was in each interface any iOS bridge has shown: the line a tenth of the view's
    /// height below its top.
    ///
    /// **Shared by every bridge**, unlike the macOS bridge's own cache: each iOS content page is a
    /// controller of its own with a bridge of its own, made when the object is opened and released
    /// when the page is popped, so a cache per bridge would never see the same text twice. Recorded
    /// after every layout (`sourceEditorViewDidFinishLayingOutLines`), which scrolling causes, since a
    /// page is popped without a call that could save it. Only touched on the main thread, where the
    /// editor lays out and the content page sets its source.
    ///
    /// A line rather than a content offset: replacing the data source puts `contentOffset.y` back to
    /// zero and `contentSize` to zero (`willReplaceDataSource()` and `didReplaceDataSource()`,
    /// reconstruction 26.6.10), and the height is known again only once the lines are laid out, so an
    /// offset could not be put back before that, while `scrollToLine` grows the content to reach its
    /// line. That line is the one a tenth of the way down because `scrollToLine` puts its line there:
    /// recording the first visible line instead would bring the text back higher every time.
    nonisolated(unsafe) private static var readingStates = ReadingStateCache<Int>()

    /// Identifies the text currently in the view, so its reading position is filed under the right
    /// key. Nil until the first `setSource`.
    private var displayedSourceKey: ReadingStateCache<Int>.Key?

    /// The line `setSource` will scroll back to once the new text is laid out, nil for none.
    private var pendingReadingLine: Int?

    /// How long the insertion point rests on an identifier before its other occurrences are
    /// highlighted; the macOS bridge's value.
    private static let symbolOccurrenceHighlightDelay: Double = 0.25

    /// What `applyDisplayOptions` last put into effect, so a settings change that moves one toggle
    /// does not re-run the others: `installMinimap()` installs a second minimap when one is shown.
    /// The initial value describes the view as `init` leaves it.
    private var appliedDisplayOptions = DisplayOptions(
        showsLineNumbers: true,
        showsMinimap: false,
        showsMarkSeparators: false,
        showsInsertionPoint: false
    )

    /// The options of `applyDisplayOptions` this build can carry out.
    private struct DisplayOptions: Equatable {
        var showsLineNumbers: Bool
        var showsMinimap: Bool
        var showsMarkSeparators: Bool
        var showsInsertionPoint: Bool
    }

    weak var minimapLandmarkIconProvider: SourceEditorBridgingMinimapLandmarkIconProvider?

    weak var navigationDelegate: SourceEditorBridgingNavigationDelegate?

    var editorView: UIView { sourceEditorView }

    /// One of the `.xccolortheme` files the framework ships in its own resources, such as
    /// `Default (Dark)`; the UIKit build carries both defaults too.
    static func builtInThemeDictionary(named themeName: String) -> NSDictionary? {
        guard let themeURL = Bundle(for: SourceEditorView.self).url(forResource: themeName, withExtension: "xccolortheme") else {
            return nil
        }
        return NSDictionary(contentsOf: themeURL)
    }

    override init() {
        super.init()

        SourceModelDeclarationShortCircuitOverride.install()

        sourceEditorView.isEditingEnabled = false
        // As on macOS: a blinking caret in a text that cannot be typed into only suggests that it
        // can. Settings › Editor › Insertion Point turns it back on (`applyDisplayOptions`).
        sourceEditorView.hideCursorWhenEditingDisabled = true

        gutter.enableLineNumbers()
        gutter.emphasizeActiveLines = true
        sourceEditorView.gutter = gutter

        // Told when the lines are laid out, which is when a reading position can be put back, and
        // asked what to add to the edit menu.
        sourceEditorView.editorDelegate = self

        // The edit menu's items from `additionalMenuItems(_:for:)` reach UIKit as `PlaygroundMenuItem`s,
        // whose action is a selector made up per item; `UIMenuController` shows an item only when the
        // first responder answers `canPerformAction(_:withSender:)` for its action, and only this call
        // makes the view answer for those selectors. The framework never makes it itself: it is the
        // host's (`PlaygroundMenuController.m`, reconstruction 26.6.10; Swift Playgrounds makes it on its
        // editor). It swizzles four methods on `ReadOnlySourceEditorView`, the class of this view and of
        // no other, once.
        PlaygroundMenuItem.installMenuHandler(on: sourceEditorView)

        // Registered unconditionally, as on macOS: the minimap draws no hover label at all while it
        // has nobody to ask for the icon. Held weakly by the view.
        sourceEditorView.setMinimapLandmarkIconProvider(self)

        symbolOccurrenceProvider.sourceEditorView = sourceEditorView
        sourceEditorView.selectedSymbolHighlightDelay = Self.symbolOccurrenceHighlightDelay
    }

    func setSource(
        _ source: String,
        languageIdentifier: String,
        semanticRanges: [NSValue],
        semanticNodeTypeNames: [String],
        commentDecorations: SourceEditorBridgingCommentDecorations?,
        restoresScrollPosition: Bool
    ) {
        let language = SourceEditorBridgeLookup.language(forIdentifier: languageIdentifier)

        semanticNodeTypeAdjuster.load(
            semanticRanges: semanticRanges.map(\.rangeValue),
            nodeTypeNames: semanticNodeTypeNames
        )

        let dataSource = SourceEditorDataSource(
            usingMutableString: NSMutableString(string: source),
            language: language,
            formattingOptions: SourceEditorFormattingOptions()
        )
        // As on macOS: reading `languageService` creates it, and the adjuster goes in before the
        // host, whose setter re-installs the adjuster.
        if let languageService = dataSource.languageService as? SourceModelLanguageService {
            languageService.nodeTypeAdjuster = semanticNodeTypeAdjuster
            languageService.hostExtension = symbolOccurrenceProvider
        }
        symbolOccurrenceProvider.load(source: source)

        // Cleared first: the assignment lays nothing out yet, but nothing may file the old text's
        // position under the new text's key.
        displayedSourceKey = nil
        sourceEditorView.dataSource = dataSource

        let sourceKey = ReadingStateCache<Int>.Key(source: source, isDecorated: false)
        let savedReadingLine = Self.readingStates.state(for: sourceKey)
        displayedSourceKey = sourceKey
        // Any other text starts at the top, where replacing the data source has already put the
        // view. A reveal is never asked for on iOS, but the contract is the macOS one: no restore
        // when the caller says so.
        pendingReadingLine = restoresScrollPosition ? savedReadingLine.flatMap { $0 > 0 ? $0 : nil } : nil
    }

    func applyTheme(name: String, dictionary: NSDictionary, fontSizeModifier: Int, lineNumberFont: UIFont) {
        guard let themeDictionary = dictionary as? [String: AnyHashable] else { return }
        let theme = SourceEditorTheme(name: name, dictionary: themeDictionary, fontSizeModifier: fontSizeModifier)

        // Separates the text from the line numbers, the macOS bridge's `round(pointSize / 2)`.
        // Written before the theme, whose assignment lays the lines out again.
        let leadingMargin = (lineNumberFont.pointSize * 0.5).rounded()
        if sourceEditorView.contentViewContentMargins.left != leadingMargin {
            sourceEditorView.contentViewContentMargins.left = leadingMargin
        }

        // The colours are the theme's; the fonts are drawn in SF Mono, which the theme cannot name
        // on iOS (`SystemMonospacedFontTheme`).
        sourceEditorView.colorTheme = theme
        sourceEditorView.fontTheme = SystemMonospacedFontTheme(base: theme)

        // The theme dictionary has no key for the gutter's font. The setter drops the cached digit
        // sizes without a redisplay, and enabling the numbers again is what redraws them (the
        // UIKit example App does the same after every theme change).
        gutter.lineNumberFont = lineNumberFont
        if appliedDisplayOptions.showsLineNumbers {
            gutter.enableLineNumbers()
        }
    }

    func applyBackgroundColor(_ backgroundColor: UIColor) {
        // Alongside the theme's own background key: the theme paints behind the text, this the
        // view itself, past the end of the document.
        sourceEditorView.backgroundColor = backgroundColor
    }

    func applyDisplayOptions(
        showsLineNumbers: Bool,
        showsFoldingRibbon: Bool,
        showsStickyHeaders: Bool,
        showsMinimap: Bool,
        showsScopeGuides: Bool,
        showsInvisibles: Bool,
        showsMarkSeparators: Bool,
        showsInsertionPoint: Bool
    ) {
        let options = DisplayOptions(
            showsLineNumbers: showsLineNumbers,
            showsMinimap: showsMinimap,
            showsMarkSeparators: showsMarkSeparators,
            showsInsertionPoint: showsInsertionPoint
        )
        guard options != appliedDisplayOptions else { return }
        let previousOptions = appliedDisplayOptions
        appliedDisplayOptions = options

        if options.showsLineNumbers != previousOptions.showsLineNumbers {
            if options.showsLineNumbers {
                gutter.enableLineNumbers()
            } else {
                gutter.disableLineNumbers()
            }
        }

        if options.showsMinimap != sourceEditorView.isMinimapShown {
            if options.showsMinimap {
                sourceEditorView.installMinimap()
            } else {
                sourceEditorView.uninstallMinimap()
            }
        }

        if options.showsInsertionPoint != previousOptions.showsInsertionPoint {
            sourceEditorView.hideCursorWhenEditingDisabled = !options.showsInsertionPoint
        }

        if options.showsMarkSeparators {
            sourceEditorView.showMarkSeparators()
        } else {
            sourceEditorView.hideMarkSeparators()
        }
    }

    func showFindInterface(query: String, pattern: SourceEditorBridgingFindPattern, isCaseSensitive: Bool) {
        // The find interaction answers only for the first responder, as the system's ⌘F does. When
        // the view cannot become it the navigator is still presented; it just finds nothing.
        _ = sourceEditorView.becomeFirstResponder()
        let findInteraction = sourceEditorView.findInteraction
        if !query.isEmpty {
            findInteraction.searchText = query
        }
        findInteraction.presentFindNavigator(showingReplace: false)
    }
}

// MARK: - Reading Position

extension UIKitSourceEditorBridge: SourceEditorViewDelegate {
    /// The first layout after `setSource` is when the new text has lines to scroll back to; every
    /// later one, scrolling included, records where the reader is.
    func sourceEditorViewDidFinishLayingOutLines(_ editor: SourceEditorView) {
        if let readingLine = pendingReadingLine {
            pendingReadingLine = nil
            _ = sourceEditorView.scrollToLine(readingLine, column: 0, animated: false, forceFullView: true)
            return
        }
        guard let displayedSourceKey else { return }
        Self.readingStates.store(currentReadingLine(), for: displayedSourceKey)
    }

    /// What the app adds to the menu a tap brings up, beside Copy and Select All — the definition to
    /// jump to, where the token names one (`EditingTextMenu.showEditingTextMenu()`, which asks this
    /// for the selection's context, reconstruction 26.6.10). The menu also comes up over a bare
    /// insertion point — a second tap where the first left it — and then the token is the one the
    /// insertion point is in.
    func additionalMenuItems(_ editor: SourceEditorView, for context: SelectionContext) -> [MenuItem] {
        let dataSource = sourceEditorView.dataSource
        var tokenRange = context.range
        if tokenRange.isEmpty, let (_, rangeAtInsertionPoint) = dataSource.tokenRangeAtPosition(tokenRange.lowerBound) {
            tokenRange = rangeAtInsertionPoint
        }
        guard let navigationDelegate,
              let characterRange = SourceEditorBridgeLookup.characterRange(of: tokenRange, in: dataSource)
        else { return [] }
        return navigationDelegate.sourceEditorBridge(self, menuActionsForTokenIn: characterRange).map { action in
            MenuItem(name: action.title) { _ in action.handler() }
        }
    }

    /// The line a tenth of the view's height below the top of its content area — where
    /// `scrollToLine` puts the line it scrolls to (`clampedContentOffsetY(targetOffsetY -
    /// bounds.height / 10)`, reconstruction 26.6.10) — or the first visible line where no line is
    /// under that point. A point in the view's own space: its bounds start at the content offset.
    private func currentReadingLine() -> Int {
        let bounds = sourceEditorView.bounds
        let readingPoint = CGPoint(
            x: bounds.midX,
            y: bounds.minY + sourceEditorView.adjustedContentInset.top + bounds.height / 10 + 1
        )
        return sourceEditorView.positionAtPoint(readingPoint, absolute: false)?.line
            ?? sourceEditorView.visibleLineRange.lowerBound
    }
}

// MARK: - Minimap Landmark Icons

extension UIKitSourceEditorBridge: MinimapLandmarkIconProvider {
    private static let iconPointSize: CGFloat = 14

    func icon(for landmarkType: LandmarkType) -> CGImage? {
        guard let minimapLandmarkIconProvider,
              let image = minimapLandmarkIconProvider.sourceEditorBridge(
                  self,
                  minimapIconForLandmarkOfKind: SourceEditorBridgeLookup.landmarkKind(for: landmarkType),
                  pointSize: Self.iconPointSize
              )
        else { return nil }
        let size = CGSize(width: Self.iconPointSize, height: Self.iconPointSize)
        let format = UIGraphicsImageRendererFormat(for: sourceEditorView.traitCollection)
        let renderedImage = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return renderedImage.cgImage
    }
}

#endif
