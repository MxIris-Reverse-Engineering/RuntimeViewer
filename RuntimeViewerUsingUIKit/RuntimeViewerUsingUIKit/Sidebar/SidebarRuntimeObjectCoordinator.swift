#if canImport(UIKit)

import UIKit
import RuntimeViewerCore
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication

/// The sidebar's second level, an image's objects with their navigators, the counterpart of the Mac's
/// coordinator of the same name (proposal `ios-sidebar-navigators`): the objects, the image's
/// bookmarks, Find and the Report, routed by `SidebarRuntimeObjectRoute`. The routes only the Mac's
/// sidebar shows anything for — the Filter Scope popover, a Private tag's popover, revealing the
/// object on screen — do nothing here.
final class SidebarRuntimeObjectCoordinator: BaseCoordinator<SidebarRuntimeObjectRoute, SidebarNavigatorTransition> {
    let documentState: DocumentState

    let imageNode: RuntimeImageNode

    init(documentState: DocumentState, imageNode: RuntimeImageNode) {
        self.documentState = documentState
        self.imageNode = imageNode
        super.init(rootViewController: SidebarNavigatorViewController(), initialRoute: .initial)
        rootViewController.navigationItem.title = imageNode.name
        rootViewController.navigatorSelectionHandler = { [weak self] index in
            guard let self else { return }
            let routes: [SidebarRuntimeObjectRoute] = [.objects, .bookmarks, .findResults, .reports]
            guard routes.indices.contains(index) else { return }
            trigger(routes[index])
        }
        rootViewController.showActivity(documentState.reportActivity, onNavigatorAt: SidebarNavigatorItems.reportsIndex)
    }

    override func prepareTransition(for route: SidebarRuntimeObjectRoute) -> SidebarNavigatorTransition {
        switch route {
        case .initial:
            let listViewController = SidebarRuntimeObjectListViewController()
            listViewController.setupBindings(for: SidebarRuntimeObjectListViewModel(imageNode: imageNode, documentState: documentState, router: self))

            let bookmarkViewController = SidebarRuntimeObjectBookmarkViewController()
            bookmarkViewController.setupBindings(for: SidebarRuntimeObjectBookmarkViewModel(imageNode: imageNode, documentState: documentState, router: self))

            let findViewController = FindViewController<SidebarRuntimeObjectRoute>()
            findViewController.setupBindings(for: FindViewModel<SidebarRuntimeObjectRoute>(documentState: documentState, router: self))

            let reportViewController = ReportViewController<SidebarRuntimeObjectRoute>()
            reportViewController.setupBindings(for: ReportViewModel<SidebarRuntimeObjectRoute>(documentState: documentState, router: self))

            return .setNavigatorPages([
                .init(item: SidebarNavigatorItems.list(accessibilityLabel: "Objects"), viewController: listViewController),
                .init(item: SidebarNavigatorItems.bookmarks, viewController: bookmarkViewController),
                .init(item: SidebarNavigatorItems.find, viewController: findViewController),
                .init(item: SidebarNavigatorItems.reports, viewController: reportViewController),
            ])
        case .objects:
            return .selectNavigator(at: SidebarNavigatorItems.listIndex)
        case .bookmarks:
            return .selectNavigator(at: SidebarNavigatorItems.bookmarksIndex)
        case .find:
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
        case .revealSelectedRuntimeObject, .scope, .dismissScope, .privateDeclaration:
            return .none()
        }
    }
}

#endif
