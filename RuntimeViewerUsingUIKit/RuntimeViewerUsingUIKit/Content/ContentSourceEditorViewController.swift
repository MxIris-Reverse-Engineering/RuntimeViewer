// See SourceEditorBridgeProvider.swift for when this compiles.
#if RUNTIME_VIEWER_SOURCE_EDITOR

import UIKit
import Observation
import Dependencies
import RuntimeViewerCore
import RuntimeViewerUI
import RuntimeViewerApplication
import RuntimeViewerArchitectures
import RuntimeViewerSettings
import RuntimeViewerSourceEditorBridge

/// A runtime object's interface in the reconstructed SourceEditor: the iOS counterpart of the
/// macOS app's controller of the same name, binding the same `ContentTextViewModel` as
/// `ContentTextViewController`, which `ContentCoordinator` uses instead where this build carries no
/// SourceEditor.
///
/// What the UIKit build of the frameworks can show: the text with its semantic runs, the settings'
/// theme in SF Mono, the Settings › Editor options it has, the system find navigator (the magnifying
/// glass in the navigation bar, and ⌘F with a keyboard), the reader's place when an object comes back,
/// and the menu a tap on a type's name brings up: Jump to Definition — the view model resolves it and
/// `ContentCoordinator` pushes the definition's page — the object commands of a window with one pane,
/// and the switch to the object's other form where it has a Generated Interface. Not the comment
/// tags or inline expansions of the macOS pane: the frameworks' UIKit build has no folding or gaps.
final class ContentSourceEditorViewController: UIKitViewController<ContentTextViewModel>, ContentNavigationStackPage {
    @Dependency(\.sourceEditorBridgeProvider) private var sourceEditorBridgeProvider

    @Dependency(\.settings) private var settings

    /// Nil only when the provider has no bridge to give, which `ContentCoordinator` has ruled out
    /// before making this controller; the pane then stays empty rather than failing.
    private lazy var bridge: SourceEditorBridging? = sourceEditorBridgeProvider.makeBridge()

    /// Each interface once its text is in the editor, which ends the view model's loading for it.
    private let interfaceDisplayedRelay = PublishRelay<ContentInterface.ID>()

    /// The object Jump to Definition was chosen for.
    private let jumpToDefinitionRelay = PublishRelay<RuntimeObject>()

    /// The object a link's Open in New Tab was chosen for, resolved as Jump to Definition is.
    private let openInNewTabRelay = PublishRelay<RuntimeObject>()

    /// A link's other object commands — Copy Name (`RuntimeObjectAction.actionsInSinglePaneWindow(forLinkTo:)`).
    private let runtimeObjectActionRequestedRelay = PublishRelay<RuntimeObjectActionRequest>()

    /// The Generated Interface toggle, always in this tab: the window has one pane.
    private let generatedInterfaceToggledRelay = PublishRelay<SelectionRoute.Destination>()

    /// The interface the editor shows, which a selected token is looked up in.
    private var displayedInterface: ContentInterface?

    /// The theme the renderer last delivered, applied again when the appearance changes.
    private var currentTheme: ResolvedTheme?

    /// Turns while the view model loads: the interface, and the definition Jump to Definition goes
    /// to, which can take a while when its image is not indexed yet — the view model indexes it
    /// first. Shown in the navigation bar, beside the find button, so the page stays readable.
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)

    private lazy var loadingItem: UIBarButtonItem = {
        let item = UIBarButtonItem(customView: loadingIndicator)
        item.isHidden = true
        return item
    }()

    let navigationStackStep: RuntimeNavigationStackStep

    var paneBarButtonItems: [UIBarButtonItem] = []

    /// The editor view, a scroll view, once the page has made it.
    var edgeEffectScrollView: UIScrollView? {
        guard isViewLoaded else { return nil }
        return bridge?.editorView as? UIScrollView
    }

    init(navigationStackStep: RuntimeNavigationStackStep) {
        self.navigationStackStep = navigationStackStep
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        placeBarButtonItems()

        guard let bridge else { return }
        bridge.navigationDelegate = self

        hierarchy {
            bridge.editorView
        }

        // The safe area, as the text view's page does: the editor view is a scroll view that
        // adjusts its own content insets, and the page's background covers what lies outside it.
        bridge.editorView.snp.makeConstraints { make in
            make.edges.equalTo(view.safeAreaLayoutGuide)
        }

        let findItem = UIBarButtonItem(
            image: UIImage(systemName: "magnifyingglass"),
            primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                self.bridge?.showFindInterface(query: "", pattern: .contains, isCaseSensitive: false)
            }
        )
        placeBarButtonItems(after: [findItem, loadingItem])

        followDisplayOptions()

        // The framework's own colours — the invisibles, markup, what the settings' theme has no
        // key for — come from its light or dark default, picked by the appearance.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (viewController: Self, _: UITraitCollection) in
            viewController.applyCurrentTheme()
        }
    }

    override func setupBindings(for viewModel: ContentTextViewModel) {
        super.setupBindings(for: viewModel)

        let input = ContentTextViewModel.Input(
            runtimeObjectClicked: jumpToDefinitionRelay.asSignal(),
            runtimeObjectOpenedInNewTab: openInNewTabRelay.asSignal(),
            interfaceDisplayed: interfaceDisplayedRelay.asSignal(),
            generatedInterfaceToggled: generatedInterfaceToggledRelay.asSignal(),
            runtimeObjectActionRequested: runtimeObjectActionRequestedRelay.asSignal()
        )
        let output = viewModel.transform(input)

        let interfaceLanguage = viewModel.interfaceLanguage
        Driver.combineLatest(output.interface, viewModel.$runtimeObject.asDriver())
            .driveOnNext { [weak self] interface, runtimeObject in
                guard let self else { return }
                show(
                    interface,
                    languageIdentifier: SourceEditorSourceConversion.languageIdentifier(
                        for: runtimeObject.kind,
                        interfaceLanguage: interfaceLanguage
                    )
                )
            }
            .disposed(by: rx.disposeBag)

        // The editor colours the semantic runs itself and takes only the theme from the renderer,
        // whose themed text it never asks for.
        let renderer = ContentTextRenderer(interfaces: output.interface)
        renderer.theme.driveOnNext { [weak self] theme in
            guard let self else { return }
            currentTheme = theme
            applyCurrentTheme()
        }
        .disposed(by: rx.disposeBag)

        viewModel.delayedLoading.driveOnNext { [weak self] isLoading in
            guard let self else { return }
            loadingItem.isHidden = !isLoading
            if isLoading {
                loadingIndicator.startAnimating()
            } else {
                loadingIndicator.stopAnimating()
            }
        }
        .disposed(by: rx.disposeBag)
    }

    private func show(_ interface: ContentInterface, languageIdentifier: String) {
        defer { interfaceDisplayedRelay.accept(interface.id) }
        displayedInterface = interface
        guard let bridge else { return }
        let (semanticRanges, nodeTypeNames) = SourceEditorSourceConversion.semanticRuns(of: interface.semanticString)
        bridge.setSource(
            interface.string,
            languageIdentifier: languageIdentifier,
            semanticRanges: semanticRanges,
            semanticNodeTypeNames: nodeTypeNames,
            commentDecorations: nil,
            restoresScrollPosition: true
        )
    }

    private func applyCurrentTheme() {
        guard let bridge else { return }
        let isDark = traitCollection.userInterfaceStyle == .dark
        let baseThemeName = isDark ? "Default (Dark)" : "Default (Light)"
        guard let baseTheme = sourceEditorBridgeProvider.builtInThemeDictionary(named: baseThemeName) else { return }

        // In this page's trait collection: a dynamic colour of the theme resolves against the
        // current one when the conversion reads its components.
        var dictionary = baseTheme
        traitCollection.performAsCurrent {
            if let currentTheme,
               let convertedTheme = SourceEditorThemeConversion.themeDictionary(from: currentTheme, basedOn: baseTheme, baseThemeDimming: nil) {
                dictionary = convertedTheme
            }
        }

        // The gutter has no theme key of its own; the text's font keeps a number level with its row.
        let lineNumberFont = currentTheme?.font(for: .standard) ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
        bridge.applyTheme(name: baseThemeName, dictionary: dictionary, fontSizeModifier: 0, lineNumberFont: lineNumberFont)

        // The theme's background around the editor too, as the text view's page does: behind the
        // navigation bar and beside the home indicator, outside the safe area the editor fills.
        if let backgroundColor = currentTheme?.backgroundColor {
            bridge.applyBackgroundColor(backgroundColor)
            view.backgroundColor = backgroundColor
        }
    }

    /// The object a token links to, as the macOS pane resolves a ⌘-click: from the generator's own
    /// map of the text, not from the framework's guess at what the word is.
    private func runtimeObject(atCharacterIndex characterIndex: Int) -> RuntimeObject? {
        displayedInterface?.linkedRuntimeObject(at: characterIndex)
    }

    /// Applies Settings › Editor now and again whenever it changes, as the app's
    /// `AppearanceController` follows the appearance setting.
    private func followDisplayOptions() {
        guard let bridge else { return }
        withObservationTracking {
            bridge.applyDisplayOptions(from: settings.editor)
        } onChange: { [weak self] in
            // Observation calls this before the change commits; apply the new value once it has.
            Task { @MainActor [weak self] in
                guard let self else { return }
                followDisplayOptions()
            }
        }
    }
}

// MARK: - Navigation

extension ContentSourceEditorViewController: SourceEditorBridgingNavigationDelegate {
    /// For a token that names a runtime object, Jump to Definition and the commands a window with one
    /// pane offers on a link to it (`RuntimeObjectAction.actionsInSinglePaneWindow(forLinkTo:)`); then, on any token
    /// of an object that has a Generated Interface, the switch to its other form. The bridge's items
    /// have a title only — no image and no check mark — so the switch is titled after the form it
    /// shows next.
    func sourceEditorBridge(_ bridge: SourceEditorBridging, menuActionsForTokenIn characterRange: NSRange) -> [SourceEditorBridgingMenuAction] {
        var menuActions: [SourceEditorBridgingMenuAction] = []
        if let runtimeObject = runtimeObject(atCharacterIndex: characterRange.location) {
            menuActions.append(SourceEditorBridgingMenuAction(title: "Jump to Definition") { [weak self] in
                guard let self else { return }
                jumpToDefinitionRelay.accept(runtimeObject)
            })
            menuActions += RuntimeObjectAction.actionsInSinglePaneWindow(forLinkTo: runtimeObject).map { action in
                SourceEditorBridgingMenuAction(title: action.menuTitle) { [weak self] in
                    guard let self else { return }
                    perform(action, onLinkTo: runtimeObject)
                }
            }
        }
        if let generatedInterfaceToggleTitle = viewModel?.generatedInterfaceToggleTitle {
            menuActions.append(SourceEditorBridgingMenuAction(title: generatedInterfaceToggleTitle) { [weak self] in
                guard let self else { return }
                generatedInterfaceToggledRelay.accept(.focusedTab)
            })
        }
        return menuActions
    }

    /// Open in New Tab goes the way of Jump to Definition, as the Mac's link menu sends it: the view
    /// model resolves the link through the engine and keeps a Generated Interface's Swift form, which
    /// `ViewModel.perform(_:on:)` does not. The other commands are the same on a link as anywhere.
    private func perform(_ action: RuntimeObjectAction, onLinkTo runtimeObject: RuntimeObject) {
        switch action {
        case .openInNewTab:
            openInNewTabRelay.accept(runtimeObject)
        default:
            runtimeObjectActionRequestedRelay.accept(RuntimeObjectActionRequest(action: action, runtimeObject: runtimeObject))
        }
    }
}

#endif
