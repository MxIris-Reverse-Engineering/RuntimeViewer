import Foundation
import FoundationToolbox
import RuntimeViewerCore
import RuntimeViewerSettings
import RuntimeViewerArchitectures

@AssociatedValue(.public)
@CaseCheckable(.public)
public enum SidebarRoute: Routable {
    case root
    case back
    case selectedNode(RuntimeImageNode)
    case clickedNode(RuntimeImageNode)
    case selectedObject(RuntimeObject)
    /// Select the document's object on screen in the image page's object
    /// list and bring it into view (Navigate ▸ Reveal in Sidebar Navigator).
    /// macOS only.
    case revealSelectedRuntimeObject
    /// Show the Find navigator tab of whichever sidebar level is on screen
    /// and put the keyboard focus in its search field (Edit ▸ Find ▸ Find in
    /// Indexed Images).
    case showFind
    /// Show the Find navigator tab of whichever sidebar level is on screen,
    /// the focus left where it is: a cross-reference command ran from outside
    /// the page, as Xcode's Find Call Hierarchy shows its results without
    /// focusing the query field.
    case showFindResults
    /// Show the Report navigator tab of whichever sidebar level is on
    /// screen (View ▸ Show Report Navigator).
    case showReports
}

/// The routes of the sidebar's first level, the image list with its navigators — on the Mac a tab view,
/// in the iOS family a row of navigator buttons (proposal `ios-sidebar-navigators`).
@AssociatedValue(.public)
@CaseCheckable(.public)
public enum SidebarRootRoute: Routable {
    case initial
    case directory
    case bookmarks
    /// The Find navigator tab, with the focus moved into its search field.
    case find
    /// The Find navigator tab, the focus left where it is.
    case findResults
    /// The Find navigator's scope chooser, as a sheet on the document window.
    case findScopeChooser
    /// Closes the Find navigator's scope chooser.
    case dismissFindScopeChooser
    /// The Report navigator tab.
    case reports
}
@AssociatedValue(.public)
@CaseCheckable(.public)
public enum SidebarRuntimeObjectRoute: Routable {
    case initial
    case objects
    case bookmarks
    /// The Find navigator tab, with the focus moved into its search field.
    case find
    /// The Find navigator tab, the focus left where it is.
    case findResults
    /// The Find navigator's scope chooser, as a sheet on the document window.
    case findScopeChooser
    /// Closes the Find navigator's scope chooser.
    case dismissFindScopeChooser
    /// The Report navigator tab.
    case reports
    /// Switch to the object list and have it reveal the document's object on
    /// screen — see `SidebarRuntimeObjectListViewModel.revealSelectedRuntimeObject()`.
    case revealSelectedRuntimeObject
    /// Open the scope popover, which edits what the image at `imagePath` — as
    /// the image tree spells it — overrides of the global Filter Scope. Edits
    /// go to the settings, which the list follows, so they land live without
    /// an explicit Apply. `isSuspended` is the list's own relay
    /// (`SidebarRuntimeObjectViewModel.isScopeSuspended`), which the popover
    /// shows and ends. `availableKinds` and `availableProperties` are a
    /// snapshot of what the current image actually contains — the popover uses
    /// them to skip drawing rows that would have no effect. Like every route,
    /// it carries no view: the coordinator asks the list for its scope button
    /// to anchor at.
    case scope(
        imagePath: String,
        isSuspended: BehaviorRelay<Bool>,
        availableKinds: Set<RuntimeObjectKind>,
        availableProperties: RuntimeObject.Properties
    )
    /// Close the scope popover, before it opens the settings window.
    case dismissScope
    /// The popover a row's `Private` tag opens (`PrivateDeclarationViewModel`).
    /// Only the Mac's sidebar has the tag's popover and the Filter Scope
    /// popover above; the iOS family's level answers both with nothing.
    /// Carries the row rather than the tag: the coordinator asks the list for
    /// the tag to anchor at, so neither this route nor a view model holds a
    /// view.
    case privateDeclaration(SidebarRuntimeObjectCellViewModel)
}

// Both levels have the Find navigator among their tabs; the enum cases are
// the requirement's witnesses.
extension SidebarRootRoute: FindNavigatorRoutable {}
extension SidebarRuntimeObjectRoute: FindNavigatorRoutable {}





