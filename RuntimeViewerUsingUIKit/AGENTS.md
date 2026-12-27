# AGENTS.md — the iOS-family apps

`RuntimeViewerUsingUIKit.xcodeproj` builds three apps from one source folder: `RuntimeViewerUsingUIKit`
(iOS), `RuntimeViewerUsingUIKit-JB` (the jailbroken iOS variant) and `RuntimeViewerUsingVision`
(visionOS). `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/` is a synchronized folder shared by all three,
so a file added there joins every target and no rule file may go in it — they go here.

## Launch order

`AppDelegate.application(_:didFinishLaunchingWithOptions:)` sets things up in an order that matters, and
says why at each step:

1. `settingsLifecycleController.loadOnLaunch()` — the settings, before anything reads one; then
   `appearanceController.start()`, which needs them.
2. `InjectionServiceRegistrar.registerIfAvailable()` and `RuntimeCrossReferences.install()` — the
   command extensions, before any engine exists (root `AGENTS.md`, *Injection commands*).
3. `SuspensionPreventionRegistrar.registerIfAvailable()`.
4. `.local`, then the engine manager, which advertises this device to a Mac.
5. `runtimeEngineManagerSettingsFollower.startFollowing()` — the settings the manager takes, as on the
   Mac. Not in the settings lifecycle controller, which runs first: reading the manager there would bring
   the engines up before the command extensions are registered.
6. `fileController.start()` — lets a file read from disk go thirty seconds after its last window left.

A new step goes where its comment can say what it has to come before.

## Windows and their documents

Every window — a `UIScene` — has a `DocumentSession` (RuntimeViewerAppCore), the type the macOS app's
`Document` holds too: it owns the window's `DocumentState` and opens before anything binds, joining the
engine's background work, and closes when the window goes. **Never make a `DocumentState` in the app, and
never call `startBackgroundWork()` or `documentWillClose()` yourself.**

- **`DocumentSessionRegistry` hands each scene its session**, by `UISceneSession.persistentIdentifier`:
  `SceneDelegate` asks for it as the scene connects. A window keeps its session while the process lives —
  the system disconnects background scenes to save memory, and one connecting again finds its document as
  it left it — and the session closes only when the user closes the window
  (`application(_:didDiscardSceneSessions:)` → `discardSessions(forWindows:)`).
- **A window opened for a file** is requested with the file's engine reserved in the registry under a
  request identifier, which travels in the scene's `NSUserActivity` (`FileWindowActivity`, of the type
  `<bundle identifier>.fileWindow` each `Info.plist` lists under `NSUserActivityTypes`). A window whose
  request is unknown — one the system restores after a relaunch, or the New Window an iPad offers — starts
  on this device: nothing of a window is restored, as on the Mac.
- iOS and the jailbroken app support multiple scenes (`UIApplicationSupportsMultipleScenes`), as visionOS
  always did; an iPhone still shows one.

## Navigation

The window navigates as the Mac's does: its `MainCoordinator` binds RuntimeViewerAppCore's `MainViewModel`
and `MainRoute` — there are no others; `AppTargetBoundaryTests` reads this target too — and the sidebar and
the content pages change what is open only through the document's `SelectionRoute`
(`documentState.selectionRouter`). **Never push, pop or replace a content page or an image's object list
yourself**: change the history with a route, and the screen follows it.

- **`MainCoordinator` follows `documentState.routeSignal`** and hands each route, once it has changed the
  document, to the column it changes, as the Mac's `fanOut`: `.switchImage` to the sidebar (`.clickedNode` /
  `.back`), everything else but `.switchEngine` to the `EditorAreaCoordinator` as `.apply(route)`; a route
  whose `SelectionRoute.bringsContentForward` holds — one that opens something or changes the tab on screen,
  `.switchTab` included, which an opening of an object another tab shows becomes — also brings the content
  column forward on a collapsed split view. Never list those cases again in a coordinator. When the split
  view expands, the window lines the content column up with the active tab (`EditorAreaRoute.sync`): Back to
  the lists in one column pops the nested content navigation controller off the sidebar's stack, its pages
  still on it, and leaves the history; lining up again costs nothing when the pages are there. As on the
  Mac, the editor area coordinator binds the pane's `EditorPaneViewModel` — to `ContentNavigationController`,
  the content column's navigation controller — and has its `ContentCoordinator` line the pages up. The window
  has one pane, whose ID it takes as it is made; nothing replaces the editor area until the window sends
  `.switchEngine`, which it does not yet.
- **The content column's navigation stack is the active tab's history**, a page per step from the first
  through the one on screen (`NavigationStackStep.steps(showing:)`). An empty tab is one placeholder page, and
  so, until the image page comes to iOS, is a step showing an image. After every route,
  `ContentCoordinator.synchronize(after:)` compares the pages with the steps and carries out IDEKitCore's
  `NavigationStackChange` — push one page, pop to one, or keep the common bottom and replace the rest
  (animated within a tab, not across tabs). An explicit opening (`SelectionRoute.rebuildsTopPage`: `.open`,
  `.selectAtRoot`) rebuilds the top page even when it shows that step already — without animation when the
  step is on top, animated when it lies below other pages, which go with the page it replaces — as the
  Mac's content coordinator binds anew, so opening it again retries a failed interface and reveals a Find
  hit; the highlight goes to the top page only. It acts
  on the navigation controller that actually holds the pages — its own, which a collapsed split view puts on
  the sidebar's stack whole (iOS 26 and 27 nest the content navigation controller, its own bar hidden off screen,
  rather than moving the pages; measured for proposal `ios-editor-tab-strip`) — leaving the sidebar's pages
  alone. **While a
  transition runs on that stack it is left alone**: the routes that arrive meanwhile — two in one go, such as
  Open Generated Interface in one column, or one during the push that brings the content forward — wait for
  the transition's end and are lined up once, `NavigationStackSynchronizationRequest` merging what they ask
  of the top page (the latest opening, and only while its step is still on top). A stack changed mid-transition
  nests one transition in another, and the stack stops matching the history. A page the user took off in that
  transition is followed first, as its own report would be; a page leaving while routes wait reports nothing.
  Decide how the stack changes in `NavigationStackChange`, where it is tested, not in the coordinator, which
  performs no `ContentRoute`: mapping routes to one page is the Mac's editor area's way.
- **Back, the swipe and the back button's long-press menu are the system's**, and the history follows them.
  A page that leaves its stack (`UIKitViewController.leftNavigationStackHandler`, checked on the main queue's
  next turn so a page a collapsing split view moves between columns is not taken for gone) looks at the last
  page still on the stack and sends what `EditorArea.historyRoute(afterStackShrankTo:)` gives: a `.jump` back
  to that page's step, once however many pages left and in whatever order they report, and nothing when the
  coordinator changed the stack itself, because the history is there already. Always report the page left
  on top, never the page that left. The object level that leaves — its navigator container,
  `SidebarNavigatorViewController` — sends `.switchImage(nil)`; the sidebar pops only an object level
  still on its stack.
- **A deep page binds late.** A stack built several pages at once — a tab switch, a jump forward — titles
  each page with its step (`NavigationEntry.historyTitle`, which marks a Generated Interface step) and makes
  its view model only when the page first comes on screen (`UIKitViewController.bindWhenFirstShown(_:)`), so
  only the interface on screen is generated. The view model is made with the step's language, so a
  Generated Interface step comes back as Swift. The title stays the step's, not the view model's object
  name: the back button's menu lists the pages by it.
- **Forward belongs to the pane.** `ContentNavigationController.makePaneBarButtonItems()` makes one for
  each page — a bar item belongs to one navigation item — which the page puts to the right of its own items
  (`ContentNavigationStackPage`), and updates every one still alive as the pane's `EditorPaneViewModel`
  changes. Forward goes one step on, its long-press menu lists the later steps, and it dims rather than hides
  at the end, so the items beside it stay put. There is no Back item of our own.
- **The pane's tabs are a tab strip under the navigation bar**, as the Mac's pane has its tab bar (proposal
  `ios-editor-tab-strip`): RuntimeViewerUI's `TabStripView`, set up by RuntimeViewerAppUI's
  `EditorTabStripAdapter` and measured by IDEKitCore's `EditorTabStripMetrics`. It shows by the Mac's rule —
  some pane has a second tab (`isTabBarHidden`) — and then every page's `additionalSafeAreaInsets.top` is
  its height, which `ContentNavigationController` sets as pages are pushed or replaced (UIKitCoordinator holds
  the navigation controller's delegate, so the controller overrides `pushViewController` and
  `setViewControllers` instead). **The strip is a subview of the content navigation controller's view,
  laid out under the navigation bar on screen**: its own, or the sidebar's while a collapsed split view
  has nested the whole controller there and hidden its own bar off screen — lay it out from that bar and
  it is off screen too. So it stays put while pages are pushed and popped, and slides in and out with the
  content in one column (measured on iOS 26.5 and 27.2; iOS 18–25 not, for want of a runtime). The strip
  decides next to nothing: a tap selects (`tabSelected`), the close button and ⌘W close (`tabClosed`), a long
  press brings up `commands(forTab:)`, which a window with one pane fills with what it can do
  (`allowsMultipleEditorPanes: false`), and the add button and ⌘T add a tab, each shown once the next
  snapshot has it; a drag moves the tab on drop and then reports the new order (`tabsReordered`). ⌘⇧[ and ⌘⇧] go through
  `adjacentTabRequested`. The keyboard commands are `MainSplitViewController`'s, so they work wherever the
  focus is; ⌘W with a single tab is left to the system, which closes the window. From iOS 26 the strip
  carries a `UIScrollEdgeElementContainerInteraction` on the top page's `edgeEffectScrollView`, so that a
  page whose content runs under it gets the edge effect beneath it.
- **A sidebar row**: an image switches the document's image (`.switchImage`). An object follows the layout,
  read at the click (`splitViewController?.isCollapsed`; a list outside a split view counts as collapsed):
  beside the content it opens as a step of the history (`runtimeObjectClicked` → `.open(…, in: .focusedTab)`,
  as on the Mac), so Back returns to the previous object; in one column it replaces the history
  (`runtimeObjectClickedInCollapsedColumn` → `.selectAtRoot`), so Back leads to the list. A command chosen
  in a row's long-press menu follows the layout read when it is chosen the same way: in one column it goes
  through `runtimeObjectActionRequestedInCollapsedColumn`, where Open Generated Interface starts the history
  over at the object's header and records the Generated Interface after it, so Back leads to the header and
  then to the list. The rule is in the view model; the view controller only picks the input.
- **Object menus offer only what a one-pane window can do**: `RuntimeObjectAction.actionsInSinglePaneWindow(for:)`
  on a sidebar row's long press, `actionsInSinglePaneWindow(forLinkTo:)` on a link in a content page. Neither
  has Open in Next Editor Pane (one pane), and a link's has no Open Generated Interface, which would open
  the link's target unresolved. Find Type References runs the search and the window brings the sidebar
  forward on its Find page (*Sidebar navigators* below). Open in New Tab on a link goes the way
  of Jump to Definition (`runtimeObjectOpenedInNewTab`), which resolves it. Titles and images come from
  RuntimeViewerAppUI's `RuntimeObjectAction+Menu`, as the Mac's do.
- **The `UITextView` page has links too** — the page of the jailbroken variant, visionOS and any build
  without SourceEditor. On UIKit the themed text tags every link as a text item
  (`ContentInterface.linkTextItemTag`), and the page finds the target by its location with
  `ContentInterface.linkedRuntimeObject(at:)`, as the SourceEditor page does. A tap jumps to the definition;
  a long press brings up the link's menu, titled with the object's name: Jump to Definition, then the link's
  object commands. The edit menu over selected text carries the Generated Interface switch, titled as in
  the SourceEditor page (below). Links keep the theme's colour and no underline, as in the Mac's text view.
- **The Generated Interface switch is a step**, as on the Mac: switching records a new step of the
  history, so Back returns to the other form.
- Back to the sidebar's root leaves the content pane as it is, as on the Mac.

Background: `Documentations/Evolutions/0116-app-core-off-macos-gate.md`,
`Documentations/Evolutions/0128-ios-tabs-history-and-content-jumps.md`, `Documentations/Evolutions/0131-ios-editor-tab-strip.md`.

## Sidebar navigators

Each sidebar level — the image list, and an image's objects — is a `SidebarNavigatorViewController`: a
segmented control of navigators under the navigation bar (RuntimeViewerUI's `NavigatorSwitcherView`, the
selected segment filled with the tint colour as the Mac's is with the accent colour) and the navigator on
screen 8 points below it, in the Mac's order: the level's list, the bookmarks, Find and the Report. Background:
`Documentations/Evolutions/0132-ios-sidebar-navigators.md`.

- **The navigators share one set of margins and one filter field.** The switcher, the fields and the rows
  sit 16 points from the sidebar's sides; a list spans the page and lets its sidebar appearance inset the
  rows, never insets of its own, and runs to the bottom edge, its safe area keeping the last row clear of
  the home indicator. Every navigator filters through RuntimeViewerUI's `NavigatorFilterField` — the
  compact search field with the filter symbol — never a `UISearchBar`, whose taller glass capsule does not
  match Find's query field.

- **Each level has a coordinator of its own, routed by the Mac's routes**: `SidebarRootCoordinator` by
  `SidebarRootRoute`, `SidebarRuntimeObjectCoordinator` by `SidebarRuntimeObjectRoute`, which RuntimeViewerAppCore
  now declares for every platform. `SidebarCoordinator` only pushes and pops the levels and hands `.showFind`,
  `.showFindResults` and `.showReports` to the level on top. The routes only the Mac shows anything for — the
  Filter Scope and Private tag popovers, revealing the object on screen — return `.none()`. Every page of a
  level is made at once and kept, so a navigator keeps its state while another is on screen; the container
  holds no view model, as the Mac's tab view controllers hold none.
- **Both levels' Find and Report bind the same `FindSession` and the same engine's work**, so a search and the
  Report survive a push or a pop. The Report's segment carries an activity mark while `reportActivity` holds,
  and VoiceOver reads it as "Report, In Progress".
- **Bookmarks**: image and object rows add themselves from their long-press menu (Add to Bookmarks, after the
  image commands `imageActionsInIOSFamilyWindow(for:)` or the object commands); the bookmark pages' rows
  offer Move Up, Move Down — while the list is not filtered — and Remove from Bookmarks; a row listed
  under a bookmark, such as a specialization, offers none. The object bookmarks are one flat list in the
  order they are stored, as on the Mac: grouped by kind, Move Up and Move Down would not follow the
  screen. Rows are not dragged: the lists are bound through RxCocoa's adapters, which own their data
  sources.
- **Find** is the Mac's page laid out for UIKit: a pull-down per component of the mode path (`FindMenus`), the
  scope, Match Case and member kind controls, a `UISearchTextField` whose magnifying glass lists the recent
  queries, the summary, a filter field with Show Runtime Calls beside it in Callees mode, and the results as
  an outline (`FindResultsPresentation.sectionSnapshot()`). **There is no pattern field on UIKit**: a recent
  query with patterns runs again as it was, and the field shows each pattern as `‹name›`. A tapped result
  follows the layout as a sidebar row does: beside the content `resultClicked`, in one column
  `resultClickedInCollapsedColumn`, which starts the tab's history over with the hit highlighted
  (`.selectAtRoot(_:highlighting:)`), so Back leads back to the results. Custom Scope… is a form sheet.
- **The Find and Report outlines are section snapshots, and are refreshed in place.** Each page keeps the latest
  node of every identifier and configures cells from it; after a snapshot is applied, the cells on screen
  whose row changed — appearance, cell view model, children come or gone — are configured again directly.
  Never reconfigure through `dataSource.snapshot()` and `apply(_:)`: that is a flat snapshot laid over the
  outline's section snapshot. A page whose bindings depend on what `viewDidLoad` sets up loads its view
  first (`loadViewIfNeeded()`): the coordinators bind pages before they come on screen.
- **A cross-reference command from outside the page** — Find Type References in any object menu — makes
  `FindSession.showResultsRequested` fire; `MainCoordinator` shows the primary column (in one column, Back
  to the lists) and sends `.showFindResults`.
- **The Report** is the Mac's outline with progress, Cancel and Eject as cell accessories, a filter field and a
  menu with Only Show Work in Progress, Cancel All and Clear History; a tap stands for the Mac's double-click
  (a "Turned off in Settings" row opens the settings). An engine group's icon is the system symbol for its
  kind of source (`RuntimeEngineSymbol`): the Mac's icon provider reads device model codes through CoreTypes,
  which iOS does not have.

## Opening files

The apps open Mach-O files, bundles, folders and dyld shared caches from disk through `FileController`
(`App/FileController.swift`), the counterpart of the macOS app's: the open button beside the gear on the
sidebar's root page (a document picker), Open Path… on the jailbroken app, and Open In from Files
(`CFBundleDocumentTypes` for `public.data` and `public.directory`, opened in place).

- **The shared part is RuntimeViewerAppCore's `RuntimeFileOpener`**, the one the Mac's File › Open… uses:
  it picks the dependency cache — this device's own for a file built for this platform, the file alone when
  that cache cannot be opened — and reads the file **in this process**, so an unreadable file throws before
  any window opens, and `FileController` says why over the window it was opened from. The opener holds a
  security-scoped URL's access while the engine reads the file, and `RuntimeFileEngineParking` takes the
  engine off the list thirty seconds after its last window left, ending the access.
- **Where a file opens**: in a window of its own where the device shows several
  (`UIApplication.supportsMultipleScenes`: iPad, visionOS), and on an iPhone over the window it was opened
  from, full screen, held by `FileController`. A file window's sidebar has a close button
  (`MainCoordinator(documentState:isFileWindow:)`); it destroys the scene, or on an iPhone dismisses the
  stacked window back to the one under it.
- **Open Path… exists where the app has no container** (`FileController.opensAbsolutePaths`, decided at
  run time from the home directory — the jailbroken variant): a document picker cannot reach the system's
  paths or another app's binaries. No compile-time flag decides it.

Background: `Documentations/Evolutions/0102-window-model-on-ios.md`.

## Settings

The apps' `SettingsLifecycleController` (`App/SettingsLifecycleController.swift`) is the counterpart of
the macOS app's:

- **It loads with `loadSynchronously()`, not `load()`.** The first scene connects as soon as
  `didFinishLaunching` returns and reads settings as it does, possibly before a task started there has
  run; the asynchronous load would leave it with the defaults, and an edit made before the load finished
  would write them back.
- **It flushes on the app-level `UIApplication.didEnterBackgroundNotification` and
  `willTerminateNotification`.** iOS has no `applicationShouldTerminate`, a suspended app can be killed
  without another callback, and a scene's `sceneDidEnterBackground(_:)` fires while other scenes can still
  be in front.
- The file is `Library/Application Support/RuntimeViewer[-Debug]/settings.json` in the app's container.
  The jailbroken variant has no container (`no-container`, `no-sandbox`), so its file is under
  `/var/mobile/Library/Application Support/RuntimeViewer[-Debug]/`. The derived data of the Find corpora
  is not enabled here: Find rebuilds its corpora each launch, and where an in-process store would live and
  how it would be cleaned up is still to be decided.

Background: `Documentations/Evolutions/0100-settings-storage-on-ios.md`.

## Settings screen and appearance

- **The gear on the sidebar's root page opens the settings.** `SidebarCoordinator` puts it there and
  tells `MainCoordinator` through `SidebarCoordinatorDelegate`, which asks `appRouter` for `.settings`, as
  every view model that opens the settings does (the Report's Open Settings). Its live value on the iOS family,
  RuntimeViewerAppUI's `AppRouter` (`App/AppRouter+UIKit.swift`), presents `RuntimeViewerSettingsUI`'s
  `SettingsViewController` as a form sheet over the window in front, a fresh one each time and none when
  one is up already. `.settingsPage` opens the settings at their list: UIFoundation's iOS controller cannot
  open on a page.
- **The pages are the macOS ones** — Appearance (the General page's appearance section,
  `AppearanceSettingsSection`), Theme, Generation Options (its global options only: an image's own
  are set from the Mac's Editor menu, which iOS has no counterpart of), Transformer, Indexing (without the
  Mac's derived data section) and Search, which the Report's "Turned off in Settings" rows point at, and
  Editor where the app carries SourceEditor (below; only the four options the UIKit build has) — hosted by
  UIFoundation's iOS
  `SettingsViewController`. A page joins the list when what it configures works on iOS; a page that
  reaches for AppKit gets a UIKit branch, as the Transformer page's template editor has
  (`TokenTemplateTextField+UIKit.swift`, with the placeholder rules shared with AppKit in
  `TokenTemplatePlaceholder` and pinned by `TokenTemplatePlaceholderTests`).
- **Where iOS has its own idiom, the page follows iOS.** The Appearance section draws iOS Settings ›
  Display & Brightness — the light and dark devices (`DeviceAppearancePicker`, the images exported
  from iOS 27 as `AppearanceLight-iOS` / `AppearanceDark-iOS`) and a Match System switch in place of
  the System choice — after the recipe reversed from `DBSDeviceAppearanceOptionView`, recorded in the
  proposal's decision log. The Theme page's font size shows its value in the stepper's label, since the
  iOS `Stepper` has no field.
- **A page has to fit an iPhone's width.** The Transformer editors lay their rows out through
  `EditorGrid` / `EditorRow` (a label column on macOS, each label above its control on iOS); chips and
  buttons that can outgrow a row go in `FlowLayout`. The UIKit template field sizes itself in
  `sizeThatFits` to the width it is offered: give it no fixed height, and never leave a non-scrolling
  `UITextView` to its intrinsic size, which is its text on one line.
- **`AppearanceController` applies the Appearance setting to every window** through
  `overrideUserInterfaceStyle`: all connected scenes when the setting changes, and `SceneDelegate`
  applies it to each window it creates.
- **The content pane follows the settings' theme** (`resolvedThemeStream`, as on macOS), background
  included.

Background: `Documentations/Evolutions/0101-settings-screen-on-ios.md`.

## The content pane in SourceEditor

- **The iOS app shows interfaces in the UIKit build of the reconstructed SourceEditor** where it carries
  it — a device, or the simulator on Apple silicon, once `PinnedRelease-iOS.txt`'s release is downloaded,
  which the bridge framework's first build phase does by itself (a build that cannot download it warns
  and goes on without it): `ContentCoordinator` makes a
  `ContentSourceEditorViewController` when `SourceEditorBridgeFactory.isAvailable`, the
  `ContentTextViewController` (`UITextView`) otherwise. Both bind `ContentTextViewModel`.
- **Only the iOS target links the bridge.** Its code is under `#if RUNTIME_VIEWER_SOURCE_EDITOR`, a
  compilation condition that target alone sets (for the `iphone*` SDKs); the jailbroken variant (arm64e,
  which the releases have no slice for) and the visionOS app compile the same files empty. Never test
  `canImport(RuntimeViewerSourceEditorBridge)` instead: the jailbroken variant shares the iOS products
  directory and would import the module, then fail to link it.
- **What the pane shows:** the text with its semantic runs, the settings' theme (the framework's light or
  dark default underneath, by appearance) in SF Mono, line numbers, the minimap, mark separators and the insertion
  point as Settings › Editor says, the highlight of a tapped identifier's other occurrences, the system
  find navigator (the magnifying glass in the navigation bar, ⌘F with a keyboard) and the reader's place
  when an object comes back. Tapping never brings up the keyboard (`ReadOnlySourceEditorView`).
- **The menu a tap on a token brings up** (or selecting it): on a type's name it starts with Jump to
  Definition, then the link's object commands (*Navigation* above); on any token of an object that has a
  Generated Interface it ends with the switch to the object's other form. The bridge's items have a title
  only — no image, no check mark — so the switch is titled after the form it shows next ("Show Generated
  Interface" / "Show Objective-C Interface", `NavigationEntry.generatedInterfaceToggleTitle`), and the
  `UITextView` page uses the same titles.
- **Jump to Definition** hands the linked object to the view model as `runtimeObjectClicked`; the view model
  resolves it — indexing its image first when needed, which can take a minute for UIKitCore — and triggers
  `SelectionRoute.open`, a new step of the tab's history, whose page the content column pushes (or puts in
  place of the placeholder). A spinner beside the find button shows the view model's `delayedLoading`
  meanwhile.
- **What it does not:** comment tags, folding and inline expansions. The UIKit build has no folding or
  gaps; the view model does not fetch the comment structure on iOS.
- The bridge, the pins and the guards: `RuntimeViewerPrecompiledLibraries/SourceEditor/AGENTS.md`.
  Background: `Documentations/Evolutions/0115-source-editor-on-ios.md`.

## LookInsideServer

The iOS app and the jailbroken variant link `LookInsideServer`, the in-app server the LookInside UI
inspector connects to, outside Release, as the macOS app does. Their Release settings in the project file
leave it out with `EXCLUDED_SOURCE_FILE_NAMES = LookInsideServer* Lookin*`, the patterns
`Configurations/RuntimeViewerUsingAppKit/Release.xcconfig` holds for the macOS app: change the three
together. The visionOS app does not link it, because the release has no visionOS build. Why the patterns
look like that, and where the package comes from: `Documentations/Guides/LocalDependencies.md`.
