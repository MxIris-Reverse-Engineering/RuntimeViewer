#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import AppKitPlus
import AppKitCoordinator

/// Drives AppKitPlus's `NSNavigationController` from an AppKitCoordinator route.
///
/// Replaces the equivalent extension `UXKitCoordinator` provided for `UXNavigationController`.
/// Same five operations, same call sites; the stack now takes plain `NSViewController`s, so the
/// old `as? UXViewController` downcast — and the `logger.fault` for when it failed — has no
/// counterpart here.
///
/// **Completion runs synchronously, before any animation finishes.** `NSNavigationController`'s
/// stack API takes no completion handler, matching `UINavigationController`; the only "it settled"
/// signal is `NSNavigationControllerDelegate.navigationController(_:didShow:)`, and routing every
/// transition through that would mean queueing completions on the controller and contending with
/// the delegate a subclass may want for itself (`SidebarNavigationController` does). The
/// `UXKitCoordinator` layer this replaces called completion synchronously too, so the behaviour is
/// unchanged. The presentation callback goes out just as early: `notifyPresented(from:)` reaches a
/// page that adopts `PresentationObserving`, and nothing in this app does — so nobody can observe the
/// difference today. A page that starts adopting it and depends on the animation having ended has to
/// revisit this.
extension Transition where ViewController: NSNavigationController {
    public static func push(_ presentable: ViewPresentable, animated: Bool) -> Self {
        Self(presentables: [presentable]) { context, completion in
            let navigationController = context.viewController
            navigationController?.pushViewController(presentable.viewController, animated: animated)
            presentable.notifyPresented(from: navigationController)
            completion()
        }
    }

    /// Pushes `presentable` as the one page above the stack's root: over the root alone this is a
    /// push, and over a page above the root the new page takes that page's place, with the same push
    /// transition, so Back still leads to the root. The sidebar goes into an image this way: Open
    /// Quickly and the start page can take it into an image while it shows another's.
    public static func pushAboveRoot(_ presentable: ViewPresentable, animated: Bool) -> Self {
        Self(presentables: [presentable]) { context, completion in
            let navigationController = context.viewController
            if let navigationController, navigationController.viewControllers.count > 1, let rootViewController = navigationController.viewControllers.first {
                navigationController.setViewControllers([rootViewController, presentable.viewController], animated: animated)
            } else {
                navigationController?.pushViewController(presentable.viewController, animated: animated)
            }
            presentable.notifyPresented(from: navigationController)
            completion()
        }
    }

    public static func pop(animated: Bool) -> Self {
        Self(presentables: []) { context, completion in
            context.viewController?.popViewController(animated: animated)
            completion()
        }
    }

    public static func pop(to presentable: ViewPresentable, animated: Bool) -> Self {
        Self(presentables: [presentable]) { context, completion in
            context.viewController?.popToViewController(presentable.viewController, animated: animated)
            completion()
        }
    }

    public static func popToRoot(animated: Bool) -> Self {
        Self(presentables: []) { context, completion in
            context.viewController?.popToRootViewController(animated: animated)
            completion()
        }
    }

    public static func set(_ presentables: [ViewPresentable], animated: Bool) -> Self {
        Self(presentables: presentables) { context, completion in
            let navigationController = context.viewController
            navigationController?.setViewControllers(presentables.map(\.viewController), animated: animated)
            presentables.forEach { $0.notifyPresented(from: navigationController) }
            completion()
        }
    }
}

#endif
