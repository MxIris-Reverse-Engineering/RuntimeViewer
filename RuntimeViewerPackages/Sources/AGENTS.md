# AGENTS.md — RuntimeViewerPackages sources

## The application layer: RuntimeViewerAppCore, RuntimeViewerAppUI and the facade

The apps' application layer is two targets and a facade
(`Documentations/Evolutions/0091-app-core-ui-split.md`):

- **`RuntimeViewerAppCore/`** holds the ViewModels, cell ViewModels, routes, `DocumentState` and the
  application logic — **every ViewModel of the apps; the macOS app target holds none**
  (`Documentations/Evolutions/0096-view-models-to-app-core.md`), and `AppTargetBoundaryTests` reads the
  app's sources and fails on a type there named as a view model or inheriting `ViewModel<…>`,
  `CellViewModel` or `ViewModelProtocol`; the iOS family's target is read the same way. **AppCore builds for
  every platform the apps run on, and a file is wrapped in `#if os(macOS)` only for a platform blocker**, never
  because only the Mac uses it yet — that gate was what let the iOS front end fall behind
  (`Documentations/Evolutions/0116-app-core-off-macos-gate.md`). The blockers today: the MCP files (the
  iOS family has no MCP), the attach sheet's view model (the privileged helper) with `SIPChecker`
  (`/usr/bin/csrutil`), and the welcome window and What's New (`FeatureRelease`, `Onboarding*`,
  `WelcomeWindowPolicy`: Mac windows, OnBoardingKit is AppKit only); inside a file, what reaches a
  macOS-only module (`RuntimeViewerHelperClient`, `RuntimeViewerCatalystExtensions` and their
  `RuntimeSource.macCatalystClient`) or a route case only the Mac's coordinators have. A new view model
  goes in without a gate; `CrossPlatformSourceGuardTests` reads every file as an iOS-family build does and
  reports an import of a macOS-only module, and the iOS builds catch the rest. Two traps the iOS build has
  found: XCoordinator's `Router` (the iOS family's) has an `async` `trigger`, which overload resolution picks
  inside an `async` function — trigger from a synchronous helper; and RxAppKit's `OutlineMove` and
  `RxMenuItemRepresentable` exist on macOS only — take `ListMove`, and conform in RuntimeViewerAppUI.
  **Everything in it can be built and driven in a unit test, and no UI component
  appears in it**: no subclass or construction of a view, control, cell, menu, popover, window or view
  controller, no delegate, data source or adapter of a control, no coordinator. `Driver` / `Signal`,
  `@RxObserved` and `Router` are fine. **No AppKit or UIKit model either**
  (`Documentations/Evolutions/0094-app-core-without-ui-models.md`): AppCore does not import AppKit,
  UIKit or Cocoa and names no AppKit or UIKit type — not `NSImage`, `NSColor`, `NSFont`,
  `NSAttributedString`, `NSEvent`, `NSPasteboard` — but describes images, colours, row text and the
  content pane's text as values that RuntimeViewerAppUI resolves, so every view model's state is a value.
  The one exception is the `UIViewController` that XCoordinator's protocols name, for the routers that own
  no view (`DocumentState`'s selection router, `AppRoute`'s `UnimplementedRouter`), allowed line by line in
  `AppCoreBoundaryTests`.
- **`RuntimeViewerAppUI/`** holds the UI glue: the adapters that set up AppKit and AppKitPlus controls
  — what they show and where they keep it, over IDEKit's adapters, which drive the controls: the filter
  fields' recent filters (`AppDefaultsFilterFieldStateStore`), the Find page's path and recent queries, the
  runtime source picker's list — the jump bar and its path items, `FindResultsPresentation.apply(to:)`,
  the coordinator that opens the app's own windows (on the iOS family a router that presents the settings over
  the window in front, `App/AppRouter+UIKit.swift`), the transitions that drive AppKitPlus's navigation
  controller (`Base/Transition+Navigation.swift`), the Find query field's content as a `FindQueryTerm` and
  back, and the live implementations of the services RuntimeViewerAppCore declares (below).
  Code whose job is to drive a UI component goes here even when it can be tested; it depends on
  RuntimeViewerAppCore, never the other way round.
- **`RuntimeViewerApplication/`** is a facade that only re-exports the two; the apps link this one
  product and import this one module. Put no code in it. Package code and tests import the target they
  use, not the facade.

**RuntimeViewerAppCore depends on no UI library**, and takes the window shell's models from one that is none:
`IDEKitCore` — the editor area, the activity reports, the navigators' text filter, `RowText` — which it
re-exports, so a file that imports RuntimeViewerAppCore or RuntimeViewerApplication sees them. It never takes
`IDEKit`, the same package's views, nor RuntimeViewerUI, RuntimeViewerSettingsUI, UIFoundation, SFSymbols or
AppKitPlus, and neither does RuntimeViewerArchitectures beneath it. What it took
from them it has of its own: `SystemSymbol` naming the system symbols it shows, and the Find query
field's content as data: `FindQueryTerm` and `FindPattern`, with AppKitPlus's rules for the regular
expression a term makes and for its property list rewritten in `FindQueryTerm.swift`. **A change to those
rules in AppKitPlus is carried over by hand**: `FindPatternParityTests` runs both on the same input and fails
when they part, and the recent queries every earlier version stored must still read back
(`FindRecentQueriesTests`).

**`AppCoreBoundaryTests` holds RuntimeViewerAppCore to this**, because the compiler does not: SwiftPM lets a
target import any module the same build compiles, declared or not. It reads RuntimeViewerAppCore's sources
— comments and strings left out, every `#if` evaluated for macOS and for the iOS family — and reports, file
and line:

1. an import of a UI library: `RuntimeViewerUI`, `RuntimeViewerSettingsUI`, `RuntimeViewerAppUI`,
   `RuntimeViewerApplication`, SwiftUI, SnapKit, AppKitPlus, IDEKit, SFSymbols, `AppKitNavigation`,
   `UIKitNavigation`, or a module of UIFoundation other than `UIFoundationSettings`;
2. a type that inherits from `NSResponder`, `UIResponder`, a CocoaCoordinator or XCoordinator coordinator
   class, or an `NS` / `UI` class whose name ends in `View`, `ViewController`, `Window`, `WindowController`,
   `Control`, `Cell`, `Menu`, `MenuItem`, `Popover`, `Field`, `Bar` or `Button`; or that conforms to an
   `NS` / `UI` protocol ending in `Delegate` or `DataSource`, AppKitPlus's included;
3. a call to the initializer of one of those classes;
4. an import of AppKit, UIKit or Cocoa (a submodule such as `UIKit.UIGeometry` included);
5. any name spelled as AppKit's and UIKit's are — `NS` or `UI`, then a capital — other than the Foundation
   names in `AppCoreBoundary.allowedSystemPrefixedNames` (`NSRange`, `NSString`, `NSLock`, `NSObject`, …).
   `NSAttributedString` is reported although Foundation declares it: it carries fonts and colours. A
   Foundation name AppCore starts to use goes on that list without a reason.

It also walks the manifest from RuntimeViewerAppCore down through the package's targets beneath it
and fails on a UI library among their dependencies. The check reads names: it cannot follow a superclass
chain or a type alias, and system service protocols outside AppKit and UIKit
(`UNUserNotificationCenterDelegate`) pass. A line it reports that belongs here all the same goes in the
test's `allowedLines`, with the reason, and a third test fails when an allowance matches no reported line
any more. The only allowances are the iOS route's: `DocumentState`'s private selection router and empty
transition name `UIViewController` because XCoordinator's `Presentable` and `TransitionProtocol` do.

**A service whose live implementation needs a UI library, AppKit or UIKit is declared in RuntimeViewerAppCore
and implemented in RuntimeViewerAppUI**: opening the app's own windows (`appRouter`, implemented by
`AppCoordinator`), the copy commands' pasteboard (`pasteboardClient`, `PasteboardClient.general`) and Show
in Finder (`finderClient`, `FinderClient.workspace`). The pasteboard and the Finder give tests an inert
client that does nothing; `ViewModelTestEnvironment` swaps in recorders. **A service implemented in a
package above this one is declared the same way**: the MCP status popover starts, stops and follows the app's
MCP server through `mcpServerClient` (`MCP/MCPServerClient.swift`), whose live value `RuntimeViewerMCPBridge`
supplies, because that package depends on RuntimeViewerAppCore and so this module cannot name its
`MCPService`; the key is `public`, since `package` does not reach another package, and the bridge's own
`MCPServerClientLiveTests` checks the live value. How such a key is written: root `AGENTS.md`,
*Singletons & Dependency Injection*.

**An icon or a colour RuntimeViewerAppCore shows is a value it describes, and RuntimeViewerAppUI draws it**
(`Presentation/IconDescriptor.swift`, `ColorDescriptor.swift`; drawn by `IconDescriptor.image` and
`ColorDescriptor.color` in AppUI's `Presentation/`): a system symbol (`SystemSymbol`, names only), a kind of
image, an object's glyph or a letter badge (`RuntimeObjectIcon.Glyph`, which AppCore picks and AppUI draws through
`runtimeObjectIconRendering` as Xcode draws a code symbol's icon — the letters on a squircle in the `NSIconColor`
the glyph's colour is named after (the glyph colours are `NSIconColor`'s cases, spelt again in AppCore), filling a frame of Xcode's icon sizes (16 points and smaller) and keeping half a
point of room on each side of a larger one, on whole pixels, which gives an 18-point frame the 12-point letters it has
always had — with AppKitPlus's `NSIcon`, UIKitPlus's `UIIcon` on iOS and visionOS:
`NSIconRuntimeObjectIconRenderer`, one file for every platform, which differs only in its imports, in the names it gives UIKitPlus's types and in how it
draws that room around an icon), one of the Find navigator's row symbols, or an
engine by its `engineID` (AppUI's `RuntimeEngineIconProvider.icon(forEngineID:)` and
`sourcePickerIcon(forEngineID:)` find it among the manager's engines, and for an engine the manager no longer
holds answer with the icon they last drew for it — what the runtime source picker shows for a window whose
engine went away). A view that draws engines' icons draws them again on the provider's
`recordedIconsChanged`: an injected device process's icon is recorded after its engine has been listed. A cell's `Appearance` carries the descriptors and the cell view draws them, on the main thread:
`IconDescriptor.image` is main-actor isolated, as the cache of symbol images behind it is, so tests that draw icons
run on the main actor (`NSIcon` itself draws on any thread).
AppUI also keeps the drawing under the names AppCore used to have — `RuntimeImageKind.icon`, `iconColor`,
`coloredIcon`, `RuntimeObjectIcon.icon(for:)` — for the views that draw an image directly. `CustomSymbol`
and its asset catalog, `Resources/Symbols.xcassets` of RuntimeViewerAppUI (the image kinds' symbols taken from
Xcode, kept as version 6 templates so that macOS 15 reads them), live there too; `SystemSymbolTests` and
`CustomSymbolTests` in RuntimeViewerAppUITests load every case.

**A row's text is `RowText` — runs of roles, not fonts and colours** (IDEKitCore's, re-exported here): the
name, a subtitle, what a filter did or did not match, a Find hit's line, an unresolved row; with the point
size the row is drawn at where it has one. The view draws it in its list's style,
`rowText.attributedString(in: .list)` or `.findResult(metrics)` (IDEKit's `RowTextStyle`; for the iOS family AppUI's `Presentation/RowText+AttributedString.swift`):
the list style is attribute for attribute what `NSAttributedString(rowText:fontSize:color:)` makes
(`RowTextAttributedStringTests`), and the Find style takes its fonts and colours from `FindResultCellStyle`,
which lives in AppUI with the Xcode colours of `Find/Results/NSColor+Xcode.swift`. A Find row's sizes — the
navigator's or the Inspector's References tab's — are its cell view's, not the row's: the view draws the
badges at `metrics.iconSize` (`IconDescriptor.image(size:)`).

**The content pane's text is a `ContentInterface`, and the theme is RuntimeViewerAppUI's.**
`ContentTextViewModel` fetches the interface and prepares it off the main thread — the semantic string,
the link and declared-member tables the panes look things up in by UTF-16 offset
(`linkedRuntimeObject(at:)`, `declaredMember(at:)`), the comment decorations and the macro expansions — and
knows no theme. The views theme it with AppUI's `ContentTextRenderer` (`ThemeProfile`, `ResolvedTheme` and
`resolvedThemeStream` live in AppUI's `Theme/`, `ContentInterface.attributedString(themedWith:)` beside the
renderer in its `Content/`), which re-themes on a theme change without a refetch. The renderer's `renderedText` is cold: the
SourceEditor pane colours the semantic runs itself and subscribes only `theme`, so it never builds an
attributed string. **A view that shows an interface reports it through `Input.interfaceDisplayed`** — the
`NSTextView` pane once the themed text is set, SourceEditor after `setSource`, iOS once the text is set —
and the view model's loading lasts until that report: a pane that never reported would leave its loading
plate up. A theme-only change, which the view model does not see, lights the plate through the renderer's
`delayedRendering`, which the `NSTextView` pane feeds into `BaseViewController.additionalCommonLoadingRelay`.
The `NSUIImage` / `NSUIColor` / `NSUIFont` aliases (`Extensions/PlatformTypes.swift`; UIFoundation's and SFSymbols'
name the same types, so a file that sees several still compiles) and `NSUIColor(light:dark:)` live in
AppUI too.

**Every list of images takes a row's icon from `RuntimeImageKind`**: a node of the image tree by
`node.kind` (its own name), a place that lists one image by `RuntimeImageKind(ofImageAt:)` (the bundle
nearest to it on its path). Its colour is the kind's too, Xcode's for that kind of file. A view model names
both as `IconDescriptor.imageKind(_:)` and `ColorDescriptor.imageKind(_:)`; a list that can tint a template
draws `icon` with `contentTintColor` set to `iconColor`, which a selected row turns white as Xcode's
navigator does, and a place that draws an image as it is — the jump bar and its menus, the editor's tabs, the
history menu — takes `coloredIcon` (all three in RuntimeViewerAppUI's `RuntimeImage/RuntimeImageKind+Icon.swift`).
Never pick a colour for an image's icon anywhere else.
Background: `Documentations/Evolutions/0090-image-kind-icons.md`.

## Where a file goes in RuntimeViewerAppCore and RuntimeViewerAppUI

(`Documentations/Evolutions/0095-app-layer-directory-layout.md`)

- **Nothing at a target's root.** Every file is in a directory named after a feature: the app's own folder
  name where the app has one (`App`, `Base`, `BatchExporting`, `Content`, `EditorArea`, `Exporting`, `Find`,
  `Inspector`, `Main`, `MCP`, `Reports`, `Sidebar/Root`, `Sidebar/RuntimeObject`, `Specialization`; without
  the space where the app's has one: `AttachToProcess` for `Attach Process`, `GenerationOptions` for
  `Generation Options`), otherwise what the directory holds (`Activity`, `BackgroundWork`, `ContextMenus`,
  `Document`, `Engine`, `Extensions`, `Filtering`, `Presentation`, `RuntimeImage`, `RuntimeObject`,
  `RuntimeSourcePicker`, `Storage`). `Find/` has `Query/`, `Scope/`, `Results/` and
  `CrossReferences/` below it; its root keeps only `FindViewModel`, `FindSession` and `FindNavigatorRoutable`.
- **An engine's background work is in `BackgroundWork/`**: `RuntimeEngineBackgroundWork` and what it holds —
  `Indexing/`, `FindCorpus/`, `CrossReferencePreparation/`, `ManualLoading/` — each with its state and
  results. A feature that reads them (Find, the Report, the toolbar's activity) does not hold their files.
- **RuntimeViewerAppUI mirrors RuntimeViewerAppCore.** A file that extends, draws or adapts an AppCore type
  goes in the directory of the same name as that type's: `RuntimeObject/RuntimeObjectIcon+Image.swift` beside
  AppCore's `RuntimeObject/RuntimeObjectIcon.swift`, `Content/ContentInterface+Theme.swift` beside
  `Content/ContentInterface.swift`. What only AppUI has gets a directory of its own (`Theme/`,
  `Resources/`) or goes with its one user (`NSColor+Xcode.swift`, the Find results'
  text colours, in `Find/Results/`).
- **A file is named after its main type.** Small helper types may stay beside it; a file whose name names no
  type in it, or that holds unrelated things, is split.

The test targets do not follow this yet: `RuntimeViewerAppCoreTests` and `RuntimeViewerAppUITests` are flat.

## The rest of the UI layer

`RuntimeViewerAppCore/` (ViewModels, cell ViewModels, routes, `DocumentState`), `RuntimeViewerAppUI/` and
`RuntimeViewerUI/` (AppKit views) are the shared half of the macOS app's UI layer, and follow its rules: **read
`RuntimeViewerUsingAppKit/AGENTS.md` before adding or changing a ViewModel, a cell ViewModel, a
`Differentiable` conformance, a route or a view here** — state as `@RxObserved`, one state enum for async
content, one `Appearance` per cell ViewModel, routes that carry no views, layer-backed views, the sidebar's
floating bars. The repository-wide rules, among them single-object interface fetches through
`documentState.interfaceCache` and the per-engine background work behind `DocumentState`, are in the
root `AGENTS.md`.

The outline view, the navigator pages' layout and the separator line are UIFoundation's, and carry behaviour
that looks removable and is not: `StatefulOutlineView` (the `mouseDown(with:)` override whose body is only
`super`, the row height estimation switch in the `delegate` setter, the cells kept across `reloadData()`,
the rows expanded in one `beginUpdates` / `endUpdates`), `FloatingBarSafeAreaLayout` and
`NavigatorScrollViewLayout` (when the safe area is written, and the scroll pocket calls), and `Divider` (the
`intrinsicContentSize` override, the whole fix for a separator box that holds a pane at its minimum width).
UIFoundation's `Documentations/StatefulOutlineView.md`, `Documentations/ScrollPockets.md` and the types' doc
comments say why; what undoing the kept cells and the one update costs, with the measurements, is in
`Documentations/Evolutions/0123-sidebar-outline-refresh-performance.md`. **Fix them there and raise the floor; never bring a copy back into `RuntimeViewerUI/`.**

**A row of a settings page that opens is a `RowDisclosureGroup`** (RuntimeViewerSettingsUI, macOS), never a bare
`DisclosureGroup`, which on macOS opens from its chevron alone and takes 0.7 seconds over it. A checkbox in its
label hides its own title and leaves the text to a `Text` beside it, or the title takes the click that opens the row.

This file sits here rather than in a target's folder because SwiftPM reports any file it has no rule for
inside a target as unhandled — keep `AGENTS.md` and `CLAUDE.md` out of `Sources/<Target>/` and
`Tests/<Target>/`.
