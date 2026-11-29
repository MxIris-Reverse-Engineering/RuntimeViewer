#if os(iOS) || os(visionOS)

import UIKit
import Dependencies
import RuntimeViewerSettingsUI
import RuntimeViewerAppCore
import RuntimeViewerArchitectures

/// The app's own windows on iOS, visionOS and the jailbroken app, which a view model asks for through
/// `appRouter`: the settings, as a form sheet over the window in front — a centred card on an iPad, a
/// sheet from the bottom on an iPhone. There is no settings window to bring forward, as on the Mac.
///
/// A router of its own rather than a coordinator: it owns no view controller, and asks the system
/// for the window to present over each time, since the one in front changes as the user moves between
/// an iPad's windows.
@MainActor
private final class AppRouter: Router {
    typealias RouteType = AppRoute

    static let shared = AppRouter()

    // XCoordinator's `Router` is a `Presentable`; this router presents over whichever window is in
    // front and has no view controller of its own.
    var viewController: UIViewController! { nil }

    func router<RequestedRoute: XCoordinator.Route>(for route: RequestedRoute) -> (any Router<RequestedRoute>)? { nil }

    func contextTrigger(_ route: AppRoute, with options: TransitionOptions, completion: ContextPresentationHandler?) {
        switch route {
        // UIFoundation's iOS settings controller cannot open on a page: a page asked for opens the
        // settings at their list.
        case .settings, .settingsPage:
            presentSettings(animated: options.animated)
        }
        completion?(Transition<UIViewController>.none())
    }

    private func presentSettings(animated: Bool) {
        guard let presentingViewController = Self.frontmostViewController() else { return }
        // Already on screen in that window: a second sheet would stack on the first.
        guard !(presentingViewController is SettingsViewController) else { return }
        let settingsViewController = SettingsViewController()
        settingsViewController.modalPresentationStyle = .formSheet
        presentingViewController.present(settingsViewController, animated: animated)
    }

    /// The view controller on top of the key window of the scene in front: the active scene when
    /// there is one, else the first in the foreground.
    private static func frontmostViewController() -> UIViewController? {
        let windowScenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windowScene = windowScenes.first { $0.activationState == .foregroundActive }
            ?? windowScenes.first { $0.activationState == .foregroundInactive }
        guard let window = windowScene?.keyWindow ?? windowScene?.windows.first,
              var viewController = window.rootViewController
        else { return nil }
        while let presentedViewController = viewController.presentedViewController, !presentedViewController.isBeingDismissed {
            viewController = presentedViewController
        }
        return viewController
    }
}

/// The live value of RuntimeViewerAppCore's `appRouter` on iOS and visionOS; the Mac's is the app
/// coordinator (`AppCoordinator.swift`).
extension AppRouterKey: DependencyKey {
    package static var liveValue: any Router<AppRoute> & Sendable {
        MainActor.assumeIsolated { AppRouter.shared }
    }
}

#endif
