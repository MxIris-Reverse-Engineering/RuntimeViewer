import AppKit
import AppKitPlus
import Testing
import RuntimeViewerArchitectures
import RuntimeViewerAppUI

/// `Transition.pushAboveRoot(_:animated:)`, the transition the sidebar takes into an image's object
/// list. Open Quickly and the start page take the sidebar into the image they open while it may be
/// in another image already; pushed on top, the new list would leave the old one under it, so Back
/// would show the old image while the document is back at the image list.
@Suite("Pushing above the root of a navigation stack", .serialized)
@MainActor
struct TransitionPushAboveRootTests {
    private typealias NavigationTransition = Transition<Void, NSNavigationController>

    private static func makeViewController(titled title: String) -> NSViewController {
        let viewController = NSViewController()
        viewController.view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        viewController.title = title
        return viewController
    }

    /// A navigation controller on `rootViewController`, loaded and laid out so that a change to its
    /// stack runs at once instead of waiting in its queue.
    private static func makeNavigationController(rootViewController: NSViewController) -> NSNavigationController {
        let navigationController = NSNavigationController(rootViewController: rootViewController)
        navigationController.view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        navigationController.view.layoutSubtreeIfNeeded()
        settle()
        return navigationController
    }

    /// Runs the main run loop a few turns: the navigation controller seats queued requests
    /// asynchronously.
    private static func settle() {
        for _ in 0 ..< 5 {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
    }

    @Test("over the root alone the page is pushed")
    func pushesOverTheRootAlone() {
        let rootViewController = Self.makeViewController(titled: "Root")
        let pageViewController = Self.makeViewController(titled: "Page")
        let navigationController = Self.makeNavigationController(rootViewController: rootViewController)

        NavigationTransition.pushAboveRoot(pageViewController, animated: false)
            .perform(on: nil, in: navigationController, with: .default, completion: nil)
        Self.settle()

        #expect(navigationController.viewControllers == [rootViewController, pageViewController])
    }

    @Test("over a page above the root the new page takes that page's place")
    func replacesThePageAboveTheRoot() throws {
        let rootViewController = Self.makeViewController(titled: "Root")
        let firstPageViewController = Self.makeViewController(titled: "First")
        let secondPageViewController = Self.makeViewController(titled: "Second")
        let navigationController = Self.makeNavigationController(rootViewController: rootViewController)
        navigationController.pushViewController(firstPageViewController, animated: false)
        Self.settle()
        try #require(navigationController.viewControllers == [rootViewController, firstPageViewController])

        NavigationTransition.pushAboveRoot(secondPageViewController, animated: false)
            .perform(on: nil, in: navigationController, with: .default, completion: nil)
        Self.settle()

        #expect(navigationController.viewControllers == [rootViewController, secondPageViewController])
    }
}
