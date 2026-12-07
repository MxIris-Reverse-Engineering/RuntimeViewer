import AppKit
import RuntimeViewerUI
import RuntimeViewerCore
import RuntimeViewerArchitectures
import RuntimeViewerApplication

/// An image chosen in the pane's jump bar, before any of its objects (proposal `editor-jump-bar`):
/// the progress while the image is indexed, then the start page with the image's recent objects
/// (proposal `image-page-start-page`), from which — or from the jump bar's last component — its
/// objects are opened; or why the image could not be loaded, with Try Again.
///
/// Nothing shows for the first moments of the work, so an image indexed already appears without a
/// flash of progress (`ContentImageViewModel.State.starting`).
final class ContentImageViewController: BaseViewController<ContentImageViewModel> {
    private let progressView = ImageIndexingProgressView()

    /// The start page shown once the image is indexed. The coordinator makes it and binds it to a
    /// `ContentPlaceholderViewModel` listing this image's recent objects, a new one for each image.
    private let startPageViewController: ContentPlaceholderViewController

    private let failureLabel = Label()

    private let retryButton = PushButton()

    private lazy var failureStackView = VStackView(alignment: .center, spacing: 12) {
        failureLabel
        retryButton
    }

    /// The state on show, which decides where the pane's focus may go.
    private var state: ContentImageViewModel.State = .starting

    override var containerViewUsingSafeArea: Bool { true }

    init(startPageViewController: ContentPlaceholderViewController) {
        self.startPageViewController = startPageViewController
        super.init()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        addChild(startPageViewController)
        containerView.hierarchy {
            startPageViewController.view
            progressView
            failureStackView
        }

        startPageViewController.view.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        progressView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        failureStackView.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.width.lessThanOrEqualTo(360)
            make.leading.greaterThanOrEqualToSuperview().inset(20)
            make.trailing.lessThanOrEqualToSuperview().inset(20)
        }

        failureLabel.do {
            $0.alignment = .center
            $0.maximumNumberOfLines = 0
            $0.isSelectable = true
        }

        retryButton.title = "Try Again"

        apply(.starting)
    }

    override func setupBindings(for viewModel: ContentImageViewModel) {
        super.setupBindings(for: viewModel)

        let output = viewModel.transform(.init(retryClicked: retryButton.rx.click.asSignal()))

        output.state.driveOnNext { [weak self] state in
            guard let self else { return }
            apply(state)
        }
        .disposed(by: rx.disposeBag)

        output.indexingProgress.driveOnNext { [weak self] progress in
            guard let self else { return }
            progressView.show(fraction: progress.fraction, description: progress.description, itemCount: progress.itemCount)
        }
        .disposed(by: rx.disposeBag)
    }

    private func apply(_ state: ContentImageViewModel.State) {
        self.state = state
        progressView.isHidden = state != .indexing
        switch state {
        case .indexed:
            startPageViewController.view.isHidden = false
            failureStackView.isHidden = true
        case .failed(let message):
            resignFocus(within: startPageViewController.view)
            failureLabel.stringValue = message
            startPageViewController.view.isHidden = true
            failureStackView.isHidden = false
        case .starting, .indexing:
            resignFocus(within: startPageViewController.view)
            startPageViewController.view.isHidden = true
            failureStackView.isHidden = true
        }
    }

    /// Takes the keyboard focus away from `containerView` when a view inside it — the start page's
    /// field editor included — has it, so that keys typed after it is hidden go nowhere unseen.
    private func resignFocus(within containerView: NSView) {
        guard let window = view.window,
              let firstResponder = window.firstResponder as? NSView,
              firstResponder.isDescendant(of: containerView)
        else { return }
        window.makeFirstResponder(nil)
    }
}

extension ContentImageViewController: EditorPaneContent {
    /// The start page's Open Quickly field once the image is indexed; before that, and after a
    /// failure, nothing to type into: the pane keeps the focus on itself.
    var focusableView: NSView? {
        state == .indexed ? startPageViewController.focusableView : nil
    }
}
