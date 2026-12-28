#if canImport(UIKit)

import UIKit
import RuntimeViewerApplication
import RuntimeViewerArchitectures

class MainSplitViewController: UISplitViewController {
    private(set) var viewModel: MainViewModel?

    private let disposeBag = DisposeBag()

    /// The latest title, kept for when the view joins its window: the first arrives while binding,
    /// before there is a window to name.
    private var windowTitle: String? {
        didSet { applyWindowTitle() }
    }

    /// Binds the window to RuntimeViewerAppCore's `MainViewModel`, the Mac window's view model. This
    /// window has none of the Mac toolbar's controls yet — the source picker, Save, Generation
    /// Options, Load Frameworks, Attach — so it sends none of their inputs and shows only the title,
    /// which names the window in the iPad's window switcher. Back, Forward and the tabs are not the
    /// window's here: Back is the content column's navigation stack, Forward the pane's own item in
    /// the navigation bar of every content page, and the tabs the pane's tab strip under that bar
    /// (`ContentNavigationController`, bound to the pane's `EditorPaneViewModel`). The window only
    /// takes the tabs' keyboard commands, so that they work wherever the focus is.
    func setupBindings(for viewModel: MainViewModel) {
        self.viewModel = viewModel
        let input = MainViewModel.Input(
            sidebarBackClick: .empty(),
            navigationPreviousClick: .empty(),
            navigationNextClick: .empty(),
            navigationHistorySelected: .empty(),
            saveClick: .empty(),
            switchSource: .empty(),
            generationOptionsClick: .empty(),
            increaseFontSize: .empty(),
            decreaseFontSize: .empty(),
            resetFontSize: .empty(),
            loadFrameworksClick: .empty(),
            attachToProcessClick: .empty(),
            mcpStatusClick: .empty(),
            activityClick: .empty(),
            frameworksSelected: .empty(),
            saveLocationSelected: .empty(),
            dependencyCacheSelected: .empty()
        )
        let output = viewModel.transform(input)
        output.windowTitle.driveOnNext { [weak self] windowTitle in
            guard let self else { return }
            self.windowTitle = windowTitle
        }
        .disposed(by: disposeBag)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        applyWindowTitle()
    }

    private func applyWindowTitle() {
        guard let windowTitle, let windowScene = view.window?.windowScene else { return }
        windowScene.title = windowTitle
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground
    }

    // MARK: - The tabs' keyboard commands

    /// The content column's navigation controller, the window's one editor pane.
    private var contentNavigationController: ContentNavigationController? {
        viewController(for: .secondary) as? ContentNavigationController
    }

    /// ⌘T, ⌘W, ⌘⇧[ and ⌘⇧], as the Mac's File and Window menus have them, after the split view's
    /// own. Declared here, at the top of every responder chain in the window, so the sidebar having
    /// the focus does not take them away; each goes to the pane. The bracket keys are registered a
    /// second time, hidden, by the characters Shift makes of them on a US layout (`{`, `}`), so that
    /// either way the system reports the key press it matches.
    override var keyCommands: [UIKeyCommand]? {
        let tabCommands = [
            UIKeyCommand(title: "New Tab", action: #selector(newTab(_:)), input: "t", modifierFlags: .command),
            UIKeyCommand(title: "Close Tab", action: #selector(closeTab(_:)), input: "w", modifierFlags: .command),
            UIKeyCommand(title: "Show Previous Tab", action: #selector(showPreviousTab(_:)), input: "[", modifierFlags: [.command, .shift]),
            UIKeyCommand(title: "Show Next Tab", action: #selector(showNextTab(_:)), input: "]", modifierFlags: [.command, .shift]),
            UIKeyCommand(title: "Show Previous Tab", action: #selector(showPreviousTab(_:)), input: "{", modifierFlags: [.command, .shift], attributes: .hidden),
            UIKeyCommand(title: "Show Next Tab", action: #selector(showNextTab(_:)), input: "}", modifierFlags: [.command, .shift], attributes: .hidden),
        ]
        return (super.keyCommands ?? []) + tabCommands
    }

    /// Close Tab only while the pane has another tab: ⌘W with a single tab is left to the system,
    /// which closes the window. The previous and next tab need a second tab too. None of them while
    /// something is presented over the window — the settings — whose responder chain runs through
    /// this controller: ⌘W there must not close a tab behind it.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let isTabCommand = [#selector(newTab(_:)), #selector(closeTab(_:)), #selector(showPreviousTab(_:)), #selector(showNextTab(_:))].contains(action)
        if isTabCommand, presentedViewController != nil {
            return false
        }
        switch action {
        case #selector(newTab(_:)):
            return contentNavigationController != nil
        case #selector(closeTab(_:)):
            return contentNavigationController?.canCloseActiveTab ?? false
        case #selector(showPreviousTab(_:)), #selector(showNextTab(_:)):
            return contentNavigationController?.canShowAdjacentTab ?? false
        default:
            return super.canPerformAction(action, withSender: sender)
        }
    }

    @objc private func newTab(_ sender: Any?) {
        contentNavigationController?.requestNewTab()
    }

    @objc private func closeTab(_ sender: Any?) {
        contentNavigationController?.requestClosingActiveTab()
    }

    @objc private func showPreviousTab(_ sender: Any?) {
        contentNavigationController?.requestAdjacentTab(.previous)
    }

    @objc private func showNextTab(_ sender: Any?) {
        contentNavigationController?.requestAdjacentTab(.next)
    }
}

#endif
