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

    func setupBindings(for viewModel: ViewModel) {
        self.viewModel = viewModel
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
