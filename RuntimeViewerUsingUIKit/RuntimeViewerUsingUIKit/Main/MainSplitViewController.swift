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
    /// window's here: Back is the content column's navigation stack, and Forward and Tabs are the
    /// pane's own items in the navigation bar of every content page (`ContentNavigationController`,
    /// bound to the pane's `EditorPaneViewModel`).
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
}

#endif
