#if canImport(UIKit)

import UIKit
import RuntimeViewerCore
import RuntimeViewerUI
import RuntimeViewerApplication
import RuntimeViewerArchitectures

class ContentTextViewController: UIKitViewController<ContentTextViewModel>, ContentNavigationStackPage {
    let textView = UITextView()

    let navigationStackStep: RuntimeNavigationStackStep

    var paneBarButtonItems: [UIBarButtonItem] = []

    var edgeEffectScrollView: UIScrollView? {
        textView
    }

    init(navigationStackStep: RuntimeNavigationStackStep) {
        self.navigationStackStep = navigationStackStep
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The object a link's tap or its Jump to Definition goes to.
    private let jumpToDefinitionRelay = PublishRelay<RuntimeObject>()

    /// The object a link's Open in New Tab was chosen for, resolved as Jump to Definition is.
    private let openInNewTabRelay = PublishRelay<RuntimeObject>()

    /// A link's other object commands — Copy Name (`RuntimeObjectAction.actionsInSinglePaneWindow(forLinkTo:)`).
    private let runtimeObjectActionRequestedRelay = PublishRelay<RuntimeObjectActionRequest>()

    /// The Generated Interface toggle, always in this tab: the window has one pane.
    private let generatedInterfaceToggledRelay = PublishRelay<SelectionRoute.Destination>()

    /// Each interface once its text is in the text view.
    private let interfaceDisplayedRelay = PublishRelay<ContentInterface.ID>()

    /// The interface the text view shows, which a link's target is looked up in.
    private var displayedInterface: ContentInterface?

    override func viewDidLoad() {
        super.viewDidLoad()

        placeBarButtonItems()

        hierarchy {
            textView
        }

        textView.snp.makeConstraints { make in
            make.edges.equalTo(view.safeAreaLayoutGuide)
        }

        textView.do {
            $0.isSelectable = true
            #if !os(tvOS)
            $0.isEditable = false
            #endif
            $0.linkTextAttributes = [:]
            $0.delegate = self
            $0.textContainerInset = .init(top: 0, left: 15, bottom: 0, right: 15)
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

        // Themed here in the settings' theme, which the Theme settings page edits; reported displayed
        // once set, which ends the view model's loading for it.
        let renderer = ContentTextRenderer(interfaces: output.interface)
        renderer.renderedText.driveOnNext { [weak self] renderedText in
            guard let self else { return }
            displayedInterface = renderedText.interface
            textView.attributedText = renderedText.attributedString
            interfaceDisplayedRelay.accept(renderedText.interface.id)
        }
        .disposed(by: rx.disposeBag)
        // The theme's background too, as the macOS pane does: a dark preset on a light background
        // would be unreadable. The view's own as well as the text view's: the text view stays inside
        // the safe area, and what lies outside it — behind the navigation bar, beside the home
        // indicator — would otherwise show the split view's background.
        renderer.theme.driveOnNext { [weak self] theme in
            guard let self else { return }
            view.backgroundColor = theme.backgroundColor
            textView.backgroundColor = theme.backgroundColor
        }
        .disposed(by: rx.disposeBag)
    }
}

// MARK: - Links

// Each link of the themed text is a text item tagged `ContentInterface.linkTextItemTag`
// (`ContentInterface.attributedString(themedWith:)`); tvOS has no text items.
#if !os(tvOS)
extension ContentTextViewController: UITextViewDelegate {
    /// A tap on a link jumps to its definition; any other text item keeps what the text view does
    /// with it.
    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard let runtimeObject = linkedRuntimeObject(of: textItem) else { return defaultAction }
        return UIAction(title: "Jump to Definition") { [weak self] _ in
            guard let self else { return }
            jumpToDefinitionRelay.accept(runtimeObject)
        }
    }

    /// A long press on a link: the menu titled with the linked object's name, Jump to Definition in
    /// its first section and the commands a window with one pane offers on the object in the second.
    func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
        guard let runtimeObject = linkedRuntimeObject(of: textItem) else { return .init(menu: defaultMenu) }
        let jumpToDefinitionAction = UIAction(
            title: "Jump to Definition",
            image: IconDescriptor.systemSymbol(.arrowTurnDownRight).image
        ) { [weak self] _ in
            guard let self else { return }
            jumpToDefinitionRelay.accept(runtimeObject)
        }
        let objectActions = RuntimeObjectAction.actionsInSinglePaneWindow(forLinkTo: runtimeObject).map { action in
            UIAction(title: action.menuTitle, image: action.menuImage) { [weak self] _ in
                guard let self else { return }
                perform(action, onLinkTo: runtimeObject)
            }
        }
        return .init(menu: UIMenu(title: runtimeObject.displayName, children: [
            UIMenu(options: .displayInline, children: [jumpToDefinitionAction]),
            UIMenu(options: .displayInline, children: objectActions),
        ]))
    }

    /// The edit menu over selected text: the system's actions, then the switch to the object's other
    /// form where it has a Generated Interface — titled after the form it shows next, as the
    /// SourceEditor page's menu is.
    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let generatedInterfaceToggleTitle = viewModel?.generatedInterfaceToggleTitle else { return nil }
        let generatedInterfaceToggleAction = UIAction(title: generatedInterfaceToggleTitle) { [weak self] _ in
            guard let self else { return }
            generatedInterfaceToggledRelay.accept(.focusedTab)
        }
        return UIMenu(children: suggestedActions + [generatedInterfaceToggleAction])
    }

    /// The object a text item links to: a link's tag, looked up at the item's UTF-16 location in the
    /// interface on screen. `nil` for any other text item.
    private func linkedRuntimeObject(of textItem: UITextItem) -> RuntimeObject? {
        guard case .tag(let tag) = textItem.content, tag == ContentInterface.linkTextItemTag else { return nil }
        return displayedInterface?.linkedRuntimeObject(at: textItem.range.location)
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
#else
extension ContentTextViewController: UITextViewDelegate {}
#endif

#endif
