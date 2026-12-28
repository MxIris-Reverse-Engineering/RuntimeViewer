#if os(macOS)

import AppKit
import Dependencies
import AppKitCoordinator
import RuntimeViewerSettingsUI
import RuntimeViewerAppCore
import RuntimeViewerSettings

/// Opens the app's own windows. It performs no transitions, so it is a router and not a coordinator.
private final class LiveAppRouter: Router {
    static let shared = LiveAppRouter()

    @Dependency(\.settingsWindowController)
    var settingsWindowController

    func trigger(_ route: AppRoute, with options: TransitionOptions, completion: PresentationHandler?) {
        switch route {
        case .settings:
            settingsWindowController.showWindow(nil)
        case .settingsPage(let page):
            settingsWindowController.show(page)
        }
        completion?()
    }
}

/// The live value of RuntimeViewerAppCore's `appRouter`, which declares only the interface and the
/// value tests get.
extension AppRouterKey: DependencyKey {
    package static var liveValue: any Router<AppRoute> {
        MainActor.assumeIsolated { LiveAppRouter.shared }
    }
}

#endif
