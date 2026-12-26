#if os(macOS)

import AppKit
import Dependencies
import AppKitCoordinator
import RuntimeViewerSettingsUI
import RuntimeViewerAppCore
import RuntimeViewerSettings

private final class AppCoordinator: Coordinator<AppRoute, AppTransition> {
    static let shared = AppCoordinator(initialRoute: nil)

    @Dependency(\.settingsWindowController)
    var settingsWindowController

    override func prepareTransition(for route: AppRoute) -> AppTransition {
        switch route {
        case .settings:
            settingsWindowController.showWindow(nil)
            return .none()
        case .settingsPage(let page):
            settingsWindowController.show(page)
            return .none()
        }
    }
}

/// The live value of RuntimeViewerAppCore's `appRouter`, which declares only the interface and the
/// value tests get.
extension AppRouterKey: DependencyKey {
    package static var liveValue: any Router<AppRoute> {
        MainActor.assumeIsolated { AppCoordinator.shared }
    }
}

#endif
