#if canImport(UIKit)

import UIKit
import RuntimeViewerCore
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication

/// The sidebar's first level, the image list with its navigators, the counterpart of the Mac's
/// coordinator of the same name (proposal `ios-sidebar-navigators`): the images, the bookmarks, Find
/// and the Report, each a page of a `SidebarNavigatorViewController`, routed by `SidebarRootRoute`.
final class SidebarRootCoordinator: BaseCoordinator<SidebarRootRoute, SidebarNavigatorTransition> {
    let documentState: DocumentState

    init(documentState: DocumentState) {
        self.documentState = documentState
        super.init(rootViewController: SidebarNavigatorViewController(), initialRoute: .initial)
        rootViewController.navigatorSelectionHandler = { [weak self] index in
            guard let self else { return }
            let routes: [SidebarRootRoute] = [.directory, .bookmarks, .findResults, .reports]
            guard routes.indices.contains(index) else { return }
            trigger(routes[index])
        }
        rootViewController.showActivity(documentState.reportActivity, onNavigatorAt: SidebarNavigatorItems.reportsIndex)
    }

    override func prepareTransition(for route: SidebarRootRoute) -> SidebarNavigatorTransition {
        switch route {
        case .initial:
            let directoryViewController = SidebarRootDirectoryViewController()
            directoryViewController.setupBindings(for: SidebarRootDirectoryViewModel(documentState: documentState, router: self))

            let bookmarkViewController = SidebarRootBookmarkViewController()
            bookmarkViewController.setupBindings(for: SidebarRootBookmarkViewModel(documentState: documentState, router: self))

            let findViewController = FindViewController<SidebarRootRoute>()
            findViewController.setupBindings(for: FindViewModel<SidebarRootRoute>(documentState: documentState, router: self))

            let reportViewController = ReportViewController<SidebarRootRoute>()
            reportViewController.setupBindings(for: ReportViewModel<SidebarRootRoute>(documentState: documentState, router: self))

            return .setNavigatorPages([
                .init(item: SidebarNavigatorItems.list(accessibilityLabel: "Images"), viewController: directoryViewController),
                .init(item: SidebarNavigatorItems.bookmarks, viewController: bookmarkViewController),
                .init(item: SidebarNavigatorItems.find, viewController: findViewController),
                .init(item: SidebarNavigatorItems.reports, viewController: reportViewController),
            ])
        case .directory:
            return .selectNavigator(at: SidebarNavigatorItems.listIndex)
        case .bookmarks:
            return .selectNavigator(at: SidebarNavigatorItems.bookmarksIndex)
        case .find:
            // The focus request is sent once the Find page is on screen.
            return .multiple([
                .selectNavigator(at: SidebarNavigatorItems.findIndex),
                .perform { [documentState] in documentState.findSession.focusSearchFieldRelay.accept(()) },
            ])
        case .findResults:
            return .selectNavigator(at: SidebarNavigatorItems.findIndex)
        case .findScopeChooser:
            return .present(SidebarFindScopeChooser.make(documentState: documentState, router: self))
        case .dismissFindScopeChooser:
            return .dismiss()
        case .reports:
            return .selectNavigator(at: SidebarNavigatorItems.reportsIndex)
        }
    }
}

/// The Find navigator's Custom Scope… sheet, in a navigation controller for its Cancel and Done, as a
/// form sheet — both levels present it the same way.
enum SidebarFindScopeChooser {
    @MainActor
    static func make<Route: FindNavigatorRoutable>(documentState: DocumentState, router: any Router<Route>) -> UIViewController {
        let viewController = FindScopeChooserViewController<Route>()
        viewController.setupBindings(for: FindScopeChooserViewModel<Route>(documentState: documentState, router: router))
        let navigationController = UINavigationController(rootViewController: viewController)
        navigationController.modalPresentationStyle = .formSheet
        return navigationController
    }
}

#endif
