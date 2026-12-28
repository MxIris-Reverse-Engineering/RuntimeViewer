import UIKit
import RuntimeViewerUI
import RuntimeViewerApplication

class UIKitViewController<ViewModel: ViewModelProtocol>: UIViewController {
    var viewModel: ViewModel?

    /// Called once the page has left its navigation stack for good: popped with Back or the
    /// swipe, or dropped when the stack was replaced. Not called while a collapsing or expanding
    /// split view moves the page from one column's navigation controller to the other's, which takes
    /// it out of one parent and into another: the page is checked again on the main queue's next
    /// turn, and only one without a parent then has left.
    var leftNavigationStackHandler: (() -> Void)?

    /// Makes the view model the first time the page comes on screen, set by `bindWhenFirstShown(_:)`.
    private var makeViewModelWhenFirstShown: (() -> ViewModel?)?

    func setupBindings(for viewModel: ViewModel) {
        self.viewModel = viewModel
    }

    /// Makes the view model and binds it the first time the page comes on screen (`viewIsAppearing`),
    /// not before, and only once: a page deep in a stack that was built all at once — a tab's
    /// history shown a page per step — does no work, such as generating an interface, until it is
    /// shown. `makeViewModel` returns `nil` when what it would make the view model from is gone — a
    /// coordinator it holds weakly — and the page then stays unbound.
    func bindWhenFirstShown(_ makeViewModel: @escaping () -> ViewModel?) {
        makeViewModelWhenFirstShown = makeViewModel
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        guard let makeViewModel = makeViewModelWhenFirstShown else { return }
        makeViewModelWhenFirstShown = nil
        guard let viewModel = makeViewModel() else { return }
        setupBindings(for: viewModel)
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        guard parent == nil, let leftNavigationStackHandler else { return }
        // A popped page is often gone by then, which is as good as having no parent.
        DispatchQueue.main.async { [weak self] in
            if let self, self.parent != nil { return }
            leftNavigationStackHandler()
        }
    }
}
