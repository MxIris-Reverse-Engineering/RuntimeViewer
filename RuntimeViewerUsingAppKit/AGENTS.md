# AGENTS.md — the macOS app's UI layer

Rules for the app's UI code — ViewModels, ViewControllers, cells and cell ViewModels, coordinators and
routes, AppKit views — and for `AppDelegate` and the lifecycle controllers. The UI code is the app
target's folder below this directory, `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/`, plus the
ViewModels, cell ViewModels and routes in `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/`, the UI glue in
`RuntimeViewerPackages/Sources/RuntimeViewerAppUI/` and the views in `RuntimeViewerPackages/Sources/RuntimeViewerUI/` (`RuntimeViewerPackages/Sources/AGENTS.md`
points here). The other targets in this directory — the Catalyst shells and plugin, the XPC services, the
command-line tool target — follow these rules only where they have UI code, and the SourceEditor bridge
framework (`RuntimeViewerSourceEditorBridge/`) and the `Content/SourceEditor…` files are governed by
`RuntimeViewerPrecompiledLibraries/SourceEditor/AGENTS.md`, which must be read before touching them. The repository-wide rules — naming, access control, singletons, RxSwift subscription
style, closure capture — are in the root `AGENTS.md`.

This file sits here rather than in the target folder because every target folder below this directory
is an Xcode synchronized folder: a file put in one becomes a resource of its target.

## MVVM-C

**Every ViewController has a ViewModel.** Business logic — service calls, state management, pasteboard
operations — never goes in the ViewController, which only lays out its views, turns control events into
the ViewModel's `Input`, and binds the `Output` to its views in `setupBindings(for:)`. The coordinator
creates both (see *Coordinators and Routes*).

**The app target holds no ViewModel.** Every ViewModel and cell ViewModel, with its routes and page
states, is in `RuntimeViewerAppCore`, where a test builds and drives it; `AppTargetBoundaryTests` fails on
a view model in the app target. The app target keeps the ViewControllers and window controllers, the
coordinators, `AppDelegate` with the lifecycle controllers in `App/`, and the views, cell views, menus and
list interactions bound to RuntimeViewerAppCore's types. A view that names no type of RuntimeViewerAppCore,
RuntimeViewerAppUI or the app goes in `RuntimeViewerUI` — except one only its ViewController uses, which
stays a private nested type of that controller (*ViewControllers*). Background:
`Documentations/Evolutions/0096-view-models-to-app-core.md`.

## ViewModels

- **Base class**: every ViewModel inherits `ViewModel<Route>`, which provides `documentState`, `router`,
  `appDefaults`, `errorRelay` and `_commonLoading`. Other dependencies come through `@Dependency(\.xxx)`.
- **State is `@RxObserved private(set) var`, never `BehaviorRelay`**, exposed as `$property.asDriver()` /
  `$property.asSignal()` and mutated by plain assignment (`currentPage = .progress`). **Read the property
  for its current value; touch `$property` only to subscribe or bind.** `@RxObserved` creates its
  `BehaviorRelay` on the first `$property` access (proposal *`@RxObserved` 惰性创建 relay*), so a
  `$property.value` in a bulk path — a filter pass, type-select, an export loop — materializes one relay
  plus an `NSRecursiveLock` per row and silently undoes the saving. `SidebarFilterRelayMaterializationTests`
  guards the sidebar paths; keep new bulk paths on `wrappedValue`.
- **`transform(_ input: Input) -> Output`**: `Input` is a `@MemberwiseInit(.public) struct` of `Signal`s;
  `Output` carries state as `Driver`s and one-shot events as `Signal`s fed by a
  `private let …Relay = PublishRelay<…>()`. `ContentTextViewModel` is the reference.
- **Errors**: `errorRelay.accept(error)` — from an async context, `await MainActor.run { self.errorRelay.accept(error) }`.
  The ViewController base class presents the alert.

**Async content — one state enum, never `isLoading` + `content` side by side.** When a pane's content
comes from an `async` engine call, model loading and content as a *single* `@RxObserved` value:

```swift
public enum HierarchyState { case loading, loaded(String) }

$runtimeObject
    .flatMapLatest { runtimeObject in
        Observable<HierarchyState>.async { .loaded(try await ...) }
            .withLoadingPlaceholder(
                .loading,
                appearsAfter: LoadingPlaceholderTiming.appearsAfter,
                staysAtLeast: LoadingPlaceholderTiming.staysAtLeast
            )
    }
    .observeOnMainScheduler()
    .bind(to: $hierarchyState)
```

Two independent drivers let the view observe "not loading" together with the *previous* object's
content — a visible flash; one enum makes that state unrepresentable. `flatMapLatest` also drops the
in-flight call when the selection moves on; a bare `Task { }` does not, so a slow result can land on top
of a newer one.

- **Never emit the loading state with a bare `startWith`.** Use `withLoadingPlaceholder(_:appearsAfter:staysAtLeast:)`
  (RuntimeViewerArchitectures) with the shared `LoadingPlaceholderTiming` values, so the placeholder does
  not become the flicker it was meant to hide: work faster than `appearsAfter` shows no placeholder at
  all, and a placeholder that does appear stays up for `staysAtLeast` instead of blinking for a frame.
  Engine calls that hit a warm cache return in single-digit milliseconds, so this is the common case.
- Build the pipeline in `init` and return `$state.asDriver()` from `transform`, the way
  `ContentTextViewModel` does. Cell ViewModels are made **after** `observeOnMainScheduler()`; only plain
  model data crosses back from the background. A ViewModel never makes an image, a colour or an attributed
  string: it describes one (`IconDescriptor`, `ColorDescriptor`, `RowText`, `ContentInterface`) and the view
  draws it (RuntimeViewerPackages/Sources/AGENTS.md).

**Reusable panes: keep the ViewModel, swap the object.** A pane that shows a series of objects (Inspector
tabs, Content text) must not build a fresh ViewModel and call `setupBindings(for:)` per object:
`setupBindings` resets `rx.disposeBag`, which tears down `tableView.rx.items` and installs a *new*
RxAppKit adapter starting from an empty item list — the table blanks on the spot. Give the ViewModel an
`update(for:)` that returns early when `self.runtimeObject == runtimeObject` and otherwise assigns the new
object to the `@RxObserved` property the pipeline is already keyed on, and have the coordinator hold the
ViewModel. The identity guard matters: re-entering the same object (a `.back` route from a tab close or a
history cursor move) must not refetch, or the loading placeholder flashes over content that is already
correct.

**`==` on `RuntimeObject` is identity only** — `(imagePath, name, kind)`, the same triple as
`RuntimeObjectKey`; `displayName`, `children` and `properties` do not take part (Evolution 0021). That is
the right guard for a pane that *fetches* by the object, and the wrong one for a pane that *renders the
object's own fields*: the Inspector's Specialization tab lists `runtimeObject.children`, so it guards with
`hasSameContent(as:)`, or a type that has grown a specialization never shows it. Ask which one a new pane
is before copying the guard above. The same applies to anything that stores the form of a type it was
last given — the navigation timeline and the active tab replace an entry whose content differs even when
`==` holds. A navigation entry is an object **and** the language it is shown in (`NavigationEntry`): an
Objective-C object's Generated Interface is a step of its own, so the content pane's guard compares the
entry, never the object alone, or Back from the Swift form would keep showing it. And never decide *which* type an object is from its `displayName`: one type prints under more
than one name (a nested protocol is listed by its short name in the sidebar and by its qualified name
after a jump).

## ViewControllers

**Base classes**:

- **`BaseViewController<VM>`** — the default. Built on UIFoundation's `LayerBackedViewController<LayerBackedView>`
  (AppKitPlus's `NSLayerBackedViewController` underneath, because the `AppKitPlus` trait is on), it carries
  the ViewModel plumbing plus `containerView`, the loading indicator (IDEKit's `CommonLoadingView`) and skeleton
  support. Two views, two jobs: the superclass's `contentView` is the root view itself, a UIFoundation
  `LayerBackedView`; `containerView` is the plain view inside it that applies `contentInsets` (and the
  safe area when `containerViewUsingSafeArea` is on) and stays under the loading indicator, so **pane
  content goes in `containerView`** — content added straight to `contentView` / `view` gets neither.
  `CommonLoadingView` is the system spinner (`NSProgressIndicator`) over frosted glass before macOS 26
  and over nothing from macOS 26 on; it covers the whole view and centres the spinner in the safe area. A
  pane that should be covered while it loads sets `commonLoadingView.backgroundColor`, which replaces the
  glass — the two content panes set the editor's background, an opaque plate over the minimap, the gutter
  and the strip under the toolbar. `delayedLoading` drives `isRunning` directly and is the only thing that
  changes it, so a pane rebound to a new ViewModel keeps its spinner until that ViewModel reports; do not
  seed it with a default. AppKitPlus's navigation stack takes plain `NSViewController`s, so nothing has
  to inherit a navigation-specific base. Background: `Documentations/Evolutions/0023-content-loading-overlay.md`,
  `Documentations/Evolutions/0024-layer-backed-view-controller-adoption.md`.
- **`BaseEffectViewController<VM>`** — when a visual effect background is needed (inherits
  `BaseViewController`). Before macOS 26 that background is an `NSVisualEffectView`; from macOS 26 it is
  a plain `NSView`, because the split view wraps the item in an `NSGlassEffectView` that no colour or
  material matches, so the page stays transparent and sits on that glass directly. **Do not give pages a
  resident background of their own, nor slip one under them during a push / pop**: AppKitPlus clips
  the page underneath to the part the sliding page does not cover (`NSNavigationController.coveredPageClipping`,
  `.automatic`, on wherever the navigation controller lies inside an `NSGlassEffectView` or an
  `NSVisualEffectView`), so the sliding page shows the glass itself. The sidebar's navigation controller
  has no delegate for this any more. See
  `Documentations/ResolvedIssues/2026-09-18-sidebar-transition-backdrop-glass-replica.md`.

**UI events — prefer RxAppKit / RxCocoa `rx.*` accessors** over hand-rolled `PublishRelay` + `@objc`
action plumbing, wired straight into `Input`: `cancelButton.rx.click.asSignal()`,
`searchField.rx.stringValue.asSignal(onErrorJustReturn: "")`. The ones to know:

- `NSButton`: `rx.click`, `rx.state`, `rx.title`, `rx.isEnabled`
- `NSSearchField` / `NSTextField`: `rx.stringValue`, `rx.text`
- `NSTableView`: `rx.itemClicked()`, `rx.itemSelected()`, `rx.modelSelected()`, `rx.items`, `rx.setDelegate(_:)`
- `NSOutlineView`: `rx.modelDoubleClicked()`, `rx.modelSelected()`, `rx.nodes`, `rx.reorderableNodes`
- `NSView`: `rx.isHidden` and friends

**Avoid** `private let xxxRelay = PublishRelay<Void>()` + `@objc func xxxClicked()` +
`xxxButton.target = self; xxxButton.action = #selector(...)` for a single, statically known control —
use `xxxButton.rx.click.asSignal()`. `PublishRelay<T>` is reserved for events that **cannot** be expressed
as a control accessor: clicks aggregated from dynamically rebuilt child views (per-row buttons in a form —
`SpecializationViewController.requestTypePickerClickedRelay`), and one-shot events the ViewModel emits
through `Output`.

**`setupBindings(for:)`** calls `super.setupBindings(for: viewModel)`, builds the `Input`, calls
`viewModel.transform(input)`, and drives each `Output` into the views — `.drive(…)` / `.bind(to:)` for
plain bindings, `.driveOnNext { [weak self] … }` for logic — disposing into `rx.disposeBag`.

**Structure**: organize a ViewController with `// MARK: -` groups — Relays, its UI sections
(Configuration Page, …), Lifecycle, Actions, Page Management, Bindings. A custom view that one
ViewController needs is a private nested type with a namespace:
`extension MyViewController { private class HeaderView: NSView { ... } }`.

## Views

**Always check for project wrapper types first** (RuntimeViewerUI / UIFoundation / AppKitPlus), NOT raw
AppKit classes. When a wrapper cannot satisfy a specific need (e.g. `PushButton` has a fixed `.push`
bezelStyle), fall back to the raw AppKit class (`NSButton()` for `.accessoryBarAction`).

| Use | Instead of |
|-----|-----------|
| `Label()` / `Label("text")` | `NSTextField(labelWithString:)` |
| `PushButton()` | `NSButton()` |
| `ImageView()` | `NSImageView()` |
| `VStackView(alignment:spacing:) { ... }` | `NSStackView(orientation: .vertical)` |
| `HStackView(spacing:) { ... }` | `NSStackView(orientation: .horizontal)` |
| `ScrollView()` | `NSScrollView()` |
| `NSPopUpPathControl()` (AppKitPlus) | `NSPathControl()` for an Xcode-style path of menus (`Find ▸ Text ▸ Containing`) |
| `NSFilterTokenField()` (AppKitPlus) set up by IDEKit's `NavigatorTextFilterFieldAdapter` | a search field in a sidebar page's filter bar — Xcode's navigator text tokens |
| `NSFilterSearchField()` (AppKitPlus) | `NSSearchField()` above a list a picker filters — the Find scope chooser, the specialization type picker, the batch export image list |
| `NSFindPatternSearchField()` (AppKitPlus) | `NSSearchField()` for a query that takes find patterns (Digits, Any Word Characters…) among its text — the Find page's query field. Read `findPatternComponents`, never `stringValue`, which holds U+FFFC for each token |
| `ScrollPocketFilterControlBar()` (UIFoundation, an AppKitPlus `NSFilterControlBar`) | an `HStackView` of buttons and a search field at the bottom of a sidebar page |
| `Divider()` (UIFoundation) | an `NSBox` with `boxType = .separator` for a horizontal line |
| `final class XxxView: LayerBackedView` | `final class XxxView: NSView` (when it needs `cornerRadius` / border / `backgroundColor` / shadow) |

**Never lay a plain separator box across a pane.** An `NSBox` separator decides for itself whether it is
horizontal or vertical, and one first asked for its size while its pane has no width takes itself for a
vertical line: the layout engine keeps `width == 1` at a hugging priority of 750 for it, and nothing ever
invalidates that. Pinned to both edges of the sidebar's first page, which launch lays out before the split
view has given the sidebar any width, it held the sidebar at its minimum width against every divider drag.
UIFoundation's `Divider` reports no intrinsic size along its line at all. Background:
`Documentations/ResolvedIssues/2026-10-20-sidebar-divider-locked-by-a-separator.md`.

**Building views**: `.then {}` returns the configured object, for assignment
(`let titleLabel = Label("Export").then { $0.font = .systemFont(ofSize: 18, weight: .semibold) }`);
`.do {}` mutates an already-declared one in place. Subviews go in with the `hierarchy {}` result builder,
NOT `addSubview`; stacks use the result-builder initializers. **All layout uses SnapKit**, with the
constraints grouped together after `hierarchy {}`.

<important if="you are using or changing a filter field, a filter bar, a pop-up path control, or the Find page's query field">

### Filter fields, filter bars and pop-up paths come from AppKitPlus

`NSFilterSearchField`, `NSFilterTokenField`, `NSFilterControlBar` and `NSPopUpPathControl` are ports of
Xcode's own `DVTSearchField`, `DVTFilterTokenField`, `DVTFilterControlBar` and `DVTPathControl`; RuntimeViewer
keeps no copies of its own any more (UIFoundation's `FilterSearchField` went with its `FilterUI` trait; the
old `PopUpPathControl` and `ItemPopUpButton` were deleted). Background:
`Documentations/Evolutions/0032-appkitplus-filter-and-path-controls.md`.

- A sidebar page's filter field — both image list pages, both object list pages, the Find results, the
  Report — is an `NSFilterTokenField` set up by IDEKit's `NavigatorTextFilterFieldAdapter`,
  with Xcode's navigator text tokens: `loo`, `!loo`, `loo*`, `*loo`, wildcard patterns. Its tokens and the
  text still being typed all have to hold; the adapter reports them as a `NavigatorTextFilter`, and the
  page's view model tests each row's own name against it (`NavigatorTextFilter.Matcher`). Give the adapter
  the page's `NavigatorRecentFiltersGroup`, which picks the list of recent filters it keeps in
  `AppDefaults.navigatorFilterFieldStates` (`AppDefaultsFilterFieldStateStore`, RuntimeViewerAppUI). A field that filters code rather than names — the Find results —
  also passes `endsTokensAtCommas: false`, so that a comma stays in the text. A view model that clears its
  filter has the view controller call the adapter's `clear()`, and the field reports the empty filter itself.
  A picker's filter field stays an `NSFilterSearchField`. Background:
  `Documentations/Evolutions/0060-sidebar-filter-text-tokens.md`.
- Match names in a filter without the user's language: `NavigatorTextFilter.Matcher`, or `range(of:options:)`
  with no locale — never `localizedStandardContains`, `localizedCaseInsensitiveContains` or `locale: .current`.
  Turkish case rules pair I with ı, so `uiview` would miss `UIView` (known issue PR127.5).

- The bar at the bottom of a sidebar page is a `ScrollPocketFilterControlBar` (UIFoundation): AppKitPlus's
  `NSFilterControlBar`, taken for a bar by the list's scroll pocket — a plain `NSFilterControlBar` there
  loses that without a sign; see *Navigator Pages Run Under Their Bars*. Give it the page's field as
  `filterField`, put the buttons beside the field in it as `NSFilterControlBarItem`s, and pin it to the
  edges: its intrinsic height carries the margins around the field. Set `controlSize` on the bar, never on
  its field: the bar sets the field's size whenever it takes the field or changes size.
- An item with a menu pops the menu up as a pull-down `NSPopUpButton` does: below the item, or above it
  when the window is at the bottom of the screen. **Item 0 of the menu is the pull-down's face and is
  never listed**, so a menu starts with an empty item, or its first entry goes missing; the item shows its
  own `image`, not item 0's. `ChoiceFilterControlBarItem` (UIFoundation) is the one for a choice of one
  case or none, such as the filter mode, and puts the face in itself. An item without a menu sends its
  action from its button on the bar, and that button is the view to show a popover from. An item has no
  tint: to show it as active, swap in a symbol coloured with the accent colour, which the bar keeps from
  AppKitPlus 0.10.1 on.
- Add a filter toggle with `addFilterButton(with:alternateImage:toolTip:accessibilityLabel:)` and leave its
  frame alone: the field lays its buttons out itself, and a constraint on one breaks that.
- Setting a field's `controlSize` also sets its `font`, to that size's system font, as Xcode does — in a
  bar, setting the bar's does. A field that needs another font sets it afterwards.
- Work in progress shows as the field's own `progress`, never as a spinner laid over the field.
- `NSPopUpPathControl` selects the chosen item before it tells its delegate. The Find page's mode path is
  the view model's to decide, so IDEKit's `FindModePathControlAdapter` puts the view model's path back
  before it reports the choice. A path that an owner decides needs the same, or the control shows the bare
  chosen item for a moment — the editor panes' jump bars (IDEKit's `EditorJumpBarAdapter`, which
  RuntimeViewerAppUI's `RuntimeObjectJumpBarAdapter` drives) do it too.
- **The jump bars' items are `EditorJumpBarItem`s from one `EditorJumpBarItemStore` per document**, which
  the editor area's coordinator hands every pane: the control compares items by pointer, so an item is
  never made twice for one node while the tree stands, and the store makes the tree again — and says so —
  when the engine or its image list changes. Images are document roots: their rows have no submenu, and
  choosing one opens the image page. **The jump bar indexes nothing itself**: it reads an image's objects
  only once the engine reports the image indexed, and indexing is the image page's or the content pane's
  to start, with their progress where the user is looking.
- The Find page's query field is an `NSFindPatternSearchField`, whose content is a `FindQueryTerm`:
  RuntimeViewerAppCore's own model of AppKitPlus's `NSFindPatternComponents`, which the page reads with
  `FindQueryTerm(findPatternComponents:)` and writes back with `term.findPatternComponents`
  (RuntimeViewerAppUI). The regular expression a term makes follows AppKitPlus's rules, which
  RuntimeViewerAppCore rewrites and `FindPatternParityTests` holds equal to AppKitPlus's. A term
  with find patterns goes to the engine as a regular expression bounded by the engine's own identifier
  boundaries (`RuntimeTextPattern.regularExpression(_:boundedAs:)`), never ICU's `\b`, so a match style
  means the same with patterns and without; patterns can be inserted in Text mode alone
  (`allowsPatternInsertion`). Its magnifying glass's menu — Insert Pattern and the recent queries, kept
  per source in `AppDefaults.findRecentQueriesByScope` — is built by IDEKit's `FindQueryFieldMenuAdapter`
  from `FindRecentQueryItem`s. Background: `Documentations/Evolutions/0050-find-patterns-and-recent-queries.md`.

</important>

### Layer-backed views

Any custom AppKit view that needs layer-level visuals (rounded corners, border, background colour,
shadow) MUST inherit `UIFoundationAppKit.LayerBackedView`, never raw `NSView` with hand-rolled
`wantsLayer = true` + `layer?.cornerRadius / layer?.borderColor / layer?.backgroundColor = ....cgColor`.
The base class already sets `wantsLayer` + `layerContentsRedrawPolicy = .onSetNeedsDisplay` and
centralizes everything in `updateLayer()`, so:

- Assign the exposed `NSColor?` properties directly — `backgroundColor = NSColor(light:dark:)`,
  `borderColor = ...` — **without** `.cgColor`. Dynamic colours re-resolve on appearance change
  automatically; do NOT override `viewDidChangeEffectiveAppearance` for them.
- One-time setup goes in `override func setup()` (called by `commonInit`); first-layout work goes in
  `override func firstLayout()`. Don't repeat `wantsLayer = true` in `init`.
- Available properties: `cornerRadius`, `borderWidth`, `borderColor`, `borderPositions`, `borderLocation`,
  `borderInsets`, `backgroundColor`, `shadowColor`, `shadowOpacity`, `shadowOffset`, `shadowRadius`,
  `shadowPath`.
- **Gotcha — `borderPositions` defaults to `[]`, so the border won't render** even with a non-zero
  `borderWidth` and a non-nil `borderColor`: a full rounded border needs `borderPositions = .all`.
- **Gotcha — a plain `NSView` has no `backgroundColor` of ours.** AppKitPlus gives every `NSView` a
  `backgroundColor` through an Objective-C category whose header is internal, so the app reaches it by
  key-value coding as `view._backgroundColor` (RuntimeViewerUI's `AppKit/NSView+BackgroundColor.swift`). Keep that
  bridge under a different name: while it was an `NSView` extension called `backgroundColor`, an
  unqualified `backgroundColor` inside a `LayerBackedView` subclass resolved to it instead of to the layer
  renderer's own property, and the background never showed. Use `_backgroundColor` only on plain views
  such as `BaseViewController.containerView`; a `LayerBackedView` — `BaseViewController`'s root
  `contentView` included — takes plain `backgroundColor`, and its renderer rewrites the layer's background
  on every `updateLayer`, so a colour set on it by key-value coding does not stay.

### Loading placeholders

Use `SkeletonPlaceholderView` (IDEKit) — `SkeletonPlaceholderView.listPlaceholder()` for a
list of `RuntimeObjectCellView` rows — driven by the state enum from *ViewModels*: on `.loading` set
`isPresentingPlaceholder = true` and hide the real content; on `.loaded` set it back to `false` and show
the content (hidden when it is empty).

- It **replaces** content, it does not overlay it: while it is presented the call site MUST hide the real
  subviews, otherwise the previous object's data shows through the gaps between bars. Hiding alone is not
  always enough — a hidden `NSView` still contributes its size to Auto Layout, so also clear stale text
  (or put the two in an `NSStackView`, which detaches hidden arranged subviews).
- `isPresentingPlaceholder` owns both `isHidden` and the pulse animation; never set `isHidden` directly.
- Add a preset (like `listPlaceholder`, in IDEKit) rather than composing `Row`/`Bar` at the call site. Use
  `Bar.Width.points` when the host container hugs its content (there is no width to take a fraction of),
  `.fraction` when the container's width is externally fixed.
- Do **not** use `NSView.showSkeleton(using:)` for this. That one is a translucent shimmer *overlay* —
  stale content remains visible underneath and its 0.35s fade-in itself reads as a flash.

## Tables and Outlines

When a table or outline displays Rx-driven data, **always** use the `rx.items` / `rx.nodes` adapter. Never
hand-roll an `NSTableViewDataSource` / `NSOutlineViewDataSource` (or pair `target` / `action` with manual
cell-reuse code) for data already produced by an Rx pipeline.

1. **Creation** — the `scrollableTableView()` factory from UIFoundation:
   `private let (scrollView, tableView): (ScrollView, SingleColumnTableView) = SingleColumnTableView.scrollableTableView()`.
   For multi-column tables, use `NSTableView.scrollableTableView()` and add the columns yourself;
   `SingleColumnTableView` already installs the default column.
2. **Navigation lists** — when a list's only interaction is "click a row to go somewhere" (the Inspector's
   Relationships and Specializations panes), build it with `SelfSizingTableView.scrollableNavigationListTableView()`
   (UIFoundation) instead. It applies two settings that fix **different** flickers, and both are
   load-bearing:
   - `refusesFirstResponder = true` leaves keyboard focus where it was. `NSTableRowView.isEmphasized` is
     false whenever the owning table view is not first responder, so a click that takes focus — only for
     the app to hand it straight back — repaints the selection of the view the user is actually watching
     (the sidebar) in the inactive grey.
   - `selectionHighlightStyle = .none` removes *this* list's own highlight. Refusing first responder blocks
     focus, not selection: AppKit still selects the clicked row and paints it in the unemphasized grey for
     the frame before the navigation replaces the list.

   Assign `selectionHighlightStyle` **after** `style` — setting `NSTableView.style` resets it, so the
   reverse order silently does nothing. Reach for the factory only where nothing reads the selection:
   `itemClicked()` reports `clickedRow` and is unaffected, but `itemSelected()` / `modelSelected()` /
   `selectedRow` are, so a picker whose highlight marks the current candidate
   (`SpecializationTypePickerViewController`), or a list whose selection *is* the state
   (`SidebarRootViewController`), keeps its own highlight.
3. **Binding** — drive `tableView.rx.items` (or `outlineView.rx.nodes`) with the model driver and a
   cell-builder closure:
   `output.nodes.drive(outlineView.rx.nodes) { (outlineView: NSOutlineView, _: NSTableColumn?, node: NodeViewModel) -> NSView? in … }`;
   the table form's closure also gets the row index. A sectioned outline (`rx.sections`) reloads on
   every list its adapter gets: never reload it again on the same change from the view controller —
   the object list did, on `didChangeFiltering`, and paid a second full reload on every filter keystroke
   (proposal `sidebar-outline-refresh-performance`). A flat outline's adapter (`rx.nodes(options: [])`)
   skips a list whose top level did not change, so a change below the top level does need that reload.
4. **Cell reuse** — `tableView.box.makeView(ofClass:)` / `outlineView.box.makeView(ofClass:)`
   (UIFoundationToolbox) handles identifier registration, recycling and fresh instantiation. **Never**
   write `tableView.makeView(withIdentifier:owner:) as? NSTableCellView` casts with a hand-built fallback.
   Pass a custom builder when the cell needs non-default initialization:
   `tableView.box.makeView(ofClass: FindResultCellView.self) { FindResultCellView(metrics: .inspector) }`.
5. **Cell views** — a `fileprivate final class` nested inside a controller extension, inheriting
   `TableCellView` (UIFoundationAppKit) so `setup()` and the auto-set identifier come for free. Lay out in
   `setup()`; bind in `bind(to:)`, which starts with `rx.disposeBag = DisposeBag()` to drop the previous
   row's bindings. Reserve `configure(with:)` for purely static cells whose cell ViewModel has no
   `@RxObserved` properties. A `StatefulOutlineView` hands the cells on screen to the rows of a
   `reloadData()` as well as to the rows a scroll brings in, so a cell is rebound far more often than it
   is made: `bind(to:)` sets everything the previous row set, and state no binding covers is reset in
   `prepareForReuse()`. **`RuntimeObjectCellView` is the exception** — the row of the sidebar's object
   lists, four Inspector pages and the specialization type picker: it lays its subviews out by frame
   (IDEKit's `IconTitleTagRowLayout`, no stack views, no constraints) and binds without Rx (*Cell ViewModels*),
   because dragging a long list's scroller knob brings a whole screen of new rows on every frame
   (`Documentations/Evolutions/0136-sidebar-scrolling-new-row-cost.md`). Keep it that way.
6. **Click / selection events** — derive from `tableView.rx.itemClicked()` / `tableView.rx.modelSelected()` /
   `outlineView.rx.modelDoubleClicked()` instead of `target` + `@objc` plumbing. A click maps to its model
   with `try? tableView.rx.model(at: index.row)` once `index.row` is checked against
   `0..<tableView.numberOfRows`, then `.asSignal(onErrorSignalWith: .empty())`.
7. **Optional `NSTableViewDelegate` / `NSOutlineViewDelegate` methods** (`shouldSelectRow`, persistence
   helpers, …) — forward them with
   `tableView.rx.setDelegate(self)` / `outlineView.rx.setDelegate(delegate)` and implement them in an
   extension. The adapter owns the data source and the required-method delegate proxy, and forwards
   optional methods to the delegate you set — **except the row view**: the proxy answers
   `tableView(_:rowViewForRow:)` / `outlineView(_:rowViewForItem:)` from the adapter alone, so a delegate's
   implementation is never called and the rows silently get plain `NSTableRowView`s. Hand a custom row
   view to the binding as its row view provider instead — `rx.items(source)(cellProvider, rowProvider)`,
   `rx.nodes(source:)(cellProvider, rowProvider)` — as the start page and the sidebar do. The row view
   provider of `rx.sections` is asked for the objects only, never for the section headers; a header's row
   view comes from the outline itself (`SectionedOutlineView`, which keeps room between the line AppKit
   draws under a pinned header and the first object).
8. **Context menus** — `tableView.installContextMenu(items:)` with `ContextMenuItem` entries. Commands on
   a runtime object come from `RuntimeObjectAction` and run in `ViewModel.perform(_:on:)`, titled only by
   RuntimeViewerAppUI's `RuntimeObjectAction+Menu` (the iOS family's menus too), so every list offers them alike (`Documentations/Evolutions/0086-context-menus.md`).

### Cell ViewModels

- **Wrap each row's domain model in a per-cell `XxxCellViewModel`** (à la `SidebarRuntimeObjectCellViewModel`,
  `SidebarRootCellViewModel`, `InspectorSwiftSpecializationCellViewModel`), declared
  `public final class … : NSObject, @unchecked Sendable` under the relevant `RuntimeViewerAppCore`
  subfolder, holding the model as a stored `let`. The parent ViewModel's `Input` / `Output` traffic in
  cell ViewModels, not in raw models.
- **Everything a row shows goes into one `Appearance` struct behind a single `@RxObserved` — never one
  `@RxObserved` per icon, label or status.** A cell ViewModel exists once per row, and these lists run to
  thousands of rows. An `@RxObserved` costs only its value until its `$property` is touched, but
  `bind(to:)` touches every one it binds: each becomes a `BehaviorRelay` with an `NSRecursiveLock` of its
  own for as long as the cell ViewModel lives, and each `asDriver()` adds a share-replay operator with
  another lock while the row is on screen. Folding the sidebar's five into one took the process from about
  125,000 locks to 42,000 after scrolling through every object in SwiftUI
  (`Documentations/Evolutions/0005-cellvm-appearance-single-observed.md`). `SidebarRootCellViewModel` and
  `ReportCellViewModel` are the references.
  - **Rows drawn by `RuntimeObjectCellView` have no relay at all.** Its view models
    (`RuntimeObjectCellDisplayable`: the sidebar's object rows, the type picker's, and the rows of four
    Inspector pages, which three view models serve) keep `appearance` a plain property and a `RuntimeObjectCellAppearanceObserver`, one slot the
    bound cell fills; a view model whose appearance changes calls `appearanceObserver.notify(_:)` after
    publishing, one whose appearance is fixed at `init` makes it a `let`. A relay with its lock for every
    row first shown, and a subscription for every bind, cost about a millisecond of each frame while a
    list of eight thousand rows had its knob dragged; do not bring them back.
  - **Publish once per change.** Build the new struct and assign it once, and only when it differs
    (`Appearance` is `Equatable`). The macro generates a plain getter and setter, so `appearance.title = …`
    field by field sends one event per statement.
  - **Icons, their colours and the row's text are values** (`IconDescriptor`, `ColorDescriptor`,
    `RowText`), compared as values; the cell view draws them when it applies the appearance
    (`.image`, `.color`, `attributedString(in: .list)`).
  - **The cell binds `$appearance` once** (`RuntimeObjectCellView`: applies `appearance` and observes)
    and applies it in one place. When the appearance changes many
    times a second (a row showing progress), set each part only when it differs, as `ReportCellView` does.
  - **State nothing displays stays a plain property.** A flag only the filter reads
    (`ReportCellViewModel.isInProgress`) has no observer to serve.
  - **A cell ViewModel subscribes to nothing in `init`.** A row that observes shared state itself — a
    selection set, a progress stream — builds its relay and its subscription for every row, on screen or
    not. The parent ViewModel keeps its rows and pushes the change into them through an `update(…)`, the
    way the batch export picker does: `BatchExportingImageSelectionViewModel` hands every new selection to
    `BatchExportingImageTree.updateSelection(_:)`, which recomputes the checkbox of each row shown and
    assigns a row's one `@RxObserved`, `selection`, only when it changed.
- **`Differentiable` conformance** (DifferenceKit) — every model `rx.items` / `rx.nodes` displays conforms.
  Conform the **cell ViewModel**, not the raw domain type — never write
  `extension RuntimeObject: @retroactive Differentiable {}` on a core type, since retroactive conformances
  on shared models risk collisions across modules. Pick a `differenceIdentifier` that stays stable across
  rebuilds (typically the underlying domain object or its id) and gate the conformance behind
  `#if canImport(AppKit) && !targetEnvironment(macCatalyst)`, as the sidebar does. A cell ViewModel that
  owns no state beyond its `Hashable` domain object may use an empty `extension XxxCellViewModel: Differentiable {}` —
  DifferenceKit synthesizes `differenceIdentifier = self` / `isContentEqual = ==` from `Hashable + Equatable`.
- **Value-type outline trees** (a `struct` node that carries its `children`, such as `ReportNode`) follow
  RxAppKit's contract since 0.6.0: `==` and `hash(into:)` use the identifier alone, and
  `isContentEqual(to:)` compares the whole subtree recursively. The reload adapter (`rx.nodes(options: [])`)
  asks `isContentEqual` of the first level only and reloads nothing when every root answers yes, so a
  shallow answer swallows every change below it; and `NSOutlineView` keeps a row expanded across
  `reloadData()` only when the new item is `==` to the old one, so a synthesized whole-subtree `==`
  collapses every row whose subtree changed. When the rows' cells are bound to cell ViewModels kept across
  rebuilds, compare those by identity in `isContentEqual` too, so a row that got a new cell ViewModel is
  reloaded and its cell rebinds. `ReportOutlineBindingTests` pins all three on a real outline.

<important if="a list can hold thousands of rows, or you are touching DifferentiableBox">

**Lazy cell ViewModels for large data sets.** When eager per-row cell ViewModel construction dominates
main-thread time (N ≥ ~1k rows, popovers and pickers over global type or symbol indexes), drive
`rx.items` / `rx.nodes` with `DifferentiableBox<Model>` (RuntimeViewerArchitectures) — a value-type box
that adapts any `Hashable` domain model to DifferenceKit's `Differentiable`, so the driver array carries
cheap identity elements — and construct the cell ViewModel inside the cell builder closure. Take that
form iff **all three** hold; otherwise stay on the eager 1:1 pattern:

1. The cell ViewModel's state is *fully determined at init time* from the model alone — no `@RxObserved`
   properties that mutate after init, no Rx pipelines fed by external sources, no `Task { … }` async
   loading inside it.
2. The data set is large enough that eager construction is visible in Instruments (typically N ≥ 1k,
   confirmed by a signpost baseline).
3. There is no per-row UI state that cannot be derived from the model (expanded/collapsed flag,
   multi-select checkmark, drag-preview metadata). If you need such state, build a local `struct`
   conforming to `Differentiable` directly — do NOT add mutable fields onto `DifferentiableBox`.

The cell ViewModel is rebuilt inside the cell builder on *every* render, so nothing survives between
renders. That is why the three conditions are absolute: a cell ViewModel with post-init `@RxObserved`
mutation or an Rx subscription would silently lose it. The `SpecializationTypePicker` popover is the
canonical case (10k+ candidates when a generic parameter has no constraint);
`SpecializationTypePickerViewModel` and `SpecializationTypePickerViewController` show both halves.

A list that is large *and* fails the tree has a second way out: search a plain value index and build
cell ViewModels only for the rows a query surfaces. File › Open Quickly… and the start page do this —
`OpenQuicklyCatalog` holds names, and the bar and the page make a `ContentStartPageItemCellViewModel`
per match they list, never per object. `SidebarRuntimeObjectCellViewModel` owns filter-aware attributed
names, so it fails the tree and must never be built inside a cell builder. Inspector cell ViewModels
(`InspectorSwiftSpecializationCellViewModel`, `InspectorRelationshipsCellViewModel`) stay eager: their
row counts are low enough that neither way pays for itself. Reach for either only once eager
construction is measurably hurting. `DifferentiableBox<Model>.differenceIdentifier == model`, so DifferenceKit treats
two boxes as the same row iff their models are `==`: make `Model`'s equality a stable domain primary key,
not presentation-only data, or the diff spuriously triggers updates. `DifferentiableBox` itself is fully
`Hashable` even on UIKit / Catalyst; its `Differentiable` conformance is gated behind
`#if canImport(AppKit) && !targetEnvironment(macCatalyst)`.

</important>

<important if="you are changing a row's tags, RuntimeObjectCellView, or a popover anchored at a row">

### Row tags, and a popover anchored at one

`RuntimeObjectCellView` puts its icons first and any tags last: `RuntimeObjectCellAppearance.tags`
(`RuntimeObjectCellTag`) is published with the rest of the row, and each tag is a `TagButton`
(UIFoundation) at the row's trailing edge; the title truncates before a tag does. IDEKit's `IconTitleTagRowLayout`
places the tags from the trailing edge and gives the title the width left between them and the icons
(`IconTitleTagRowLayoutTests`). A tag that is not clickable (`Local`) takes no part in
hit-testing, so the click goes to the row. A clickable tag reports through the
cell's `tagClickHandler`, which the list's cell provider sets on every bind, pairing the click with the
row it bound, and hands that to the view
model as data, and the popover about the row is anchored as *Routes carry no views* describes for rows.
The tags are `Local`, then `Private`. `Private` shows for an object whose `privateDeclarations` is not
empty, and its popover shows each discriminator with the source file the engine recovers for it
(`RuntimeEngine.privateDeclarationSourceFiles(forDiscriminators:inImage:)`). `Local`, never clickable,
shows for a type declared in a function or closure body (`RuntimeObject.Properties.isLocalType`;
`isPositionNamedLocalType` when the binary names no function for it). **The logic behind both lives in
MachOSwiftSection; RuntimeViewer only shows what it gets.** Which private declarations a name reads
(`DemanglingNode.privateDeclarations`), the name a local type is listed under
(`DefinitionName.localTypeDisplayName`), whether a type is local (`localTypeNaming`), and the source-file
search with its generated list of known file names (`PrivateDiscriminatorSourceFileIndex`, in the
`SwiftPrivateDiscriminators` product) are all MachOSwiftSection's; the engine holds one index per image
and answers the command. Do not parse a printed name for any of it, and do not reimplement a rule here —
change it there. Background: `Documentations/Evolutions/0031-private-discriminator-tag.md` and
MachOSwiftSection's evolution 0063 (`0063-private-declarations.md`).

</important>

## Coordinators and Routes

- **Route enums** carry `@AssociatedValue(.public)` and `@CaseCheckable(.public)`:
  `public enum MyRoute: Routable { case root; case detail(RuntimeObject); case dismiss }`.
- **ViewControllers and their ViewModels are created in the coordinator's `prepareTransition`**, never in
  a ViewController: build both, call `viewController.setupBindings(for: viewModel)`, and return the
  transition (`.presentOnRoot(viewController, mode: .asSheet)`, …).
- **Child to parent**: a nested `protocol Delegate: AnyObject` in the child coordinator
  (`func sidebarCoordinator(_ coordinator: SidebarCoordinator, completeTransition route: SidebarRoute)`),
  held as `weak var delegate: Delegate?` and implemented by the parent
  (`extension MainCoordinator: SidebarCoordinator.Delegate`).
- **Only `MainCoordinator`'s `.main` route issues `.switchEngine`**: it stops listening to the
  document's routes first and builds new panes after. A `.switchEngine` that reaches the fan-out lands
  on the panes about to be replaced, and `fanOut` fails an assertion — a crash in a Debug build. Anything
  else that has to start the document over asks the window to, the way an engine coming back does
  through `DocumentState.startOverRequested`.
- **Selection routes go to an editor pane**: `fanOut` hands every `SelectionRoute` but `.switchImage`
  to `EditorAreaCoordinator`, which drives the `ContentCoordinator` of the focused pane, or of the pane
  the route names by ID. A view inside a pane focuses its pane (`.focusEditorPane`) before it opens
  anything. The rules: *Editor panes* in the root `AGENTS.md`.

**Routes carry no views** — a route's associated values never include an AppKit or UIKit type: no
`NSView` / `NSButton` sender, no `NSWindow`, `NSEvent` or `NSMenu`. The same goes for a ViewModel's
`Input`, which is where such a value would come from: a button press is a `Signal<Void>`, never a
`Signal<NSView>`. A popover that needs an anchor gets it in the coordinator's `prepareTransition`,
which asks the view layer, and returns `.none()` when the anchor is not on screen. Three shapes exist:

- A fixed control the coordinator can reach — `MainCoordinator.popoverAnchorView(of:)` takes the
  toolbar item's button for the Generation Options and MCP status popovers. A popover shown with the
  `.popover(…)` transition, as these are, is no presented view controller, so a view model closes it
  with a route the coordinator answers with `.closePopover()` (`MainRoute.closePopover`), not with
  `.dismiss()`; one shown with `.presentOnRoot(…, mode: .asPopover(…))`, as the sidebar's are, is one,
  and `.dismiss()` closes it (`SidebarRuntimeObjectRoute.dismissScope`).
- A control the view controller holds — the controller exposes it, as
  `SidebarRuntimeObjectViewController.filterScopeAnchorView` does for the scope popover.
  `NSFilterControlBarItem` hands out its button only as the sender of its action, so that controller
  keeps the button from the last press.
- A row — the route carries the row, and the coordinator asks the view controller for the view in it
  (`anchorView(forTag:of:)`); see *Row tags, and a popover anchored at one*.

Background: `Documentations/Evolutions/0048-routes-carry-no-views.md`.

**A popover that sizes itself measures its content, never `view.fittingSize`**: set
`preferredContentSize = contentStack.box.fittingSize(insetBy: Self.contentInsets)` (RuntimeViewerUI). Once
`preferredContentSize` has been set, AppKit keeps constraints of that size on the controller's view, so the
view's own fitting size still grows but never shrinks, and the popover keeps the room of every row hidden
since (`FittingSizeTests`).

<important if="you are changing AppDelegate, or adding app-wide behaviour at launch or quit, a menu, an app-level observer or alert">

## AppDelegate and the Lifecycle Controllers

**AppDelegate is a dispatch shell, not a service container.** Treat it like a router that translates app
lifecycle into one-line calls on injected services.
`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/App/AppDelegate.swift` is the reference: keep it the
shape it has.

**Allowed in AppDelegate** (and nothing else):
- Lifecycle hooks (`applicationDidFinishLaunching`, `applicationWillTerminate`, `applicationSupportsSecureRestorableState`, `applicationShouldTerminateAfterLastWindowClosed`, `application(_:open:)`, …)
- `@Dependency(\.xxx)` declarations for the controllers/services it dispatches to
- `@objc` action methods that immediately delegate to a router or injected service (one line each). The app has no nib, so these are menu actions reached through the responder chain, not Interface Builder connections
- One-line `start()` / `install()` / `stop()` / `checkOnLaunch()` calls on injected services
- Compile-time flag toggles like `runtimeViewerIsARM64EVariant = true` and one-shot fixes like `NSToolbarItemViewerOverflowFix.install()`
- The `@main` `static func main()`: pre-main one-shot fixes, then set the delegate, assign `MainMenuController`'s menu, and `run()` — nothing else (see below)

**Forbidden in AppDelegate**:
- `@objc` action handlers with bodies (extract to a controller's `@objc` method)
- `Task { … }` blocks doing work (push the work into a service method)
- `NSMenu` / `NSMenuItem` construction (the main menu is `MainMenuController`'s; anything added to it afterwards goes in a `XxxMenuController.install()`)
- `NSAlert` / `NSSavePanel` / `NSOpenPanel` flows (extract to the responsible controller)
- `observe { … }` / `withObservationTracking { … }` blocks (extract to a controller that owns the `ObserveToken`)
- Singleton bootstrapping logic, version checks, file I/O, log export — all belong to dedicated controllers

**The pattern** — every new lifecycle responsibility is a new `@MainActor` controller class in
`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/App/`, registered as a `@Dependency` singleton (root
`AGENTS.md`, *Singletons & Dependency Injection*). Current examples:
- `AppearanceController` — observes `settings.general.appearance` and updates `NSApp.appearance`
- `DebugMenuController` — installs the Debug menu and owns the Export Logs flow; the entries themselves come from RuntimeViewerAppCore's `ApplicationLogs`, shared with the iOS apps. In a Debug build the menu also has Responder Debugger, which shows and hides AppKitPlus's `NSResponderDebugPanel` — the responder chain, the key view loop and the view under the mouse, in a panel that never takes key status, so it is the tool for a first responder parked in the wrong place; and the sidebar's scrolling measurements below
- `SidebarScrollingBenchmarkController` (Debug builds only) — Debug ▸ Measure Sidebar Scrolling and Record Sidebar Frames for 10 Seconds, and the same measurement started from the command line for a Mac nobody is at (*Measuring a List's Scrolling*)
- `HelperServiceVersionChecker` — runs the helper version probe and presents reinstall alerts
- `UpdaterService` — owns the Sparkle updater lifecycle
- `MainMenuController` — assembles the main menu in code (the replacement for `MainMenu.xib`)
- `WindowLifecycleController` — answers `applicationShouldHandleReopen` / `applicationShouldTerminateAfterLastWindowClosed`;
  with no document window to bring back it hands the reopen to `WelcomeController`
- `WelcomeController` — the Welcome window (UIFoundation's `WelcomePanelController`, Xcode 26 style, `WelcomePanel`
  trait): answers `applicationShouldOpenUntitledFile`, so launch and a Dock click with no document window show it
  instead of a new window on My Mac while Settings › General › Show Welcome Window at Launch is on. The decisions
  are RuntimeViewerAppCore's `WelcomeWindowPolicy`. AppKit can ask before the settings are read, so a request that
  comes too early is held until `SettingsLifecycleController.waitUntilLoaded()` returns. **It closes the panel when
  a document window becomes main, never when a document is added**: the document's window is not on screen then,
  and with Quit After Closing Last Window on, closing the only window quits the app. **Every way the panel comes
  up goes through `showWindow()`, which asks `OnboardingController` first**: while an onboarding page is in a window
  of its own the panel waits until the page is continued. Background:
  `Documentations/Evolutions/0105-welcome-window.md`
- `OnboardingController` — the welcome page on a first launch and What's New on the first launch of a feature
  release (`major.minor`), drawn with the private OnBoardingKit through swift-onboardingkit, which links it weakly:
  check `OnboardingPage.isPresentable` before drawing one. RuntimeViewerAppCore's `OnboardingPolicy` decides, the
  pages are `OnboardingCatalog.runtimeViewer`, and Continue records the release in `AppDefaults`. A sheet on a
  document window, a window of its own otherwise — both made by RuntimeViewerAppUI (`OnboardingPage.makeWindow`,
  `presentAsSheet(on:)`) as tall as the page's content, so nothing on it scrolls. **The Welcome window waits for the
  page**: at launch the page takes the first document window to become main, or else comes up in its own window
  when the Welcome window asks (`holdsBackWelcomeWindow(until:)`), and the Welcome window follows after Continue.
  Continue calls back before the page leaves the screen, so the window that waited comes up first and the app is
  never without a window. To try this again and again, a Debug build's Settings › Developer › Show at Every Launch
  has every launch show the welcome page or What's New the same way, recording nothing on Continue
  (`Settings.Developer.effectiveOnboardingPageAtEveryLaunch`, `OnboardingPolicy.pageForEveryLaunch`).
  **A version bump to a new feature release adds its What's New in the same commit**:
  `OnboardingCatalogTests` fails until then. Background: `Documentations/Evolutions/0108-onboarding-pages.md`
- `CommandLineHostController` — makes the running app the CLI host: asks a standalone host to leave on launch, serves the socket, removes its files on quit
- `SettingsLifecycleController` — loads the settings at launch and flushes them at termination (root `AGENTS.md`, *Settings Integration*); once they are read it starts RuntimeViewerAppCore's `RuntimeEngineManagerSettingsFollower`, which the iOS apps start too. The read is asynchronous: a launch-time decision that hangs on a setting checks `isLoaded` and otherwise awaits `waitUntilLoaded()`
- `RuntimeDerivedDataController` — the app's side of derived data: gives the Indexing settings page its `DerivedDataClient` (location, size, Show in Finder, delete) and asks before the application menu's Delete Derived Data… deletes it (root `AGENTS.md`, *Derived data*)
- `FileController` — opens a Mach-O file, a bundle, a folder or a dyld shared cache from disk: takes the engine from RuntimeViewerAppCore's `RuntimeFileOpener.startReading(fileAt:)` — which inspects the file off the main thread, picks the dependency cache (`Settings.file`) and calls `RuntimeEngineManager.startReading(_:)`, the same way for the iOS apps — and opens a `Document(runtimeEngine:)` on it at once, while the file service is still reading the file (the content pane's placeholder says so); once `waitUntilFileIsRead(by:)` returns the file joins Open Recent, and when it throws the window shows why in a sheet and closes after the user's OK. It also lists the dependency caches the runtime source picker's Dependency Cache level offers and re-pairs from it; `start()` starts `RuntimeFileEngineParking`, which lets a file engine's process go thirty seconds after its last window left
- `DocumentController` — the app's `NSDocumentController` subclass: hands every file that is not a `.runtimedocument` to `FileController`, from File › Open…, Open Recent and the Dock alike. The first document controller made becomes the shared one, so `DocumentController.install()` is one of the calls in `AppDelegate.main()`, before window restoration inside `run()` would make a plain one. **A new window on My Mac opens through `newDocumentWithoutPointerAnimation(_:)`, never `newDocument(_:)`** — File › New, the Welcome window's New Window on My Mac and the launch and Dock fallbacks: `newDocument(_:)` shows the window inside AppKit's new-document bracket, where a mouse-up makes it fly out of the pointer; like Xcode, it makes the document with `display: false` and shows the windows itself. The tab bar's + stays on AppKit's path. Background: `Documentations/Evolutions/0105-welcome-window.md`

**One-shot fixes that must beat the main menu** go in `AppDelegate.main()` (`AppDelegate` carries `@main`
and supplies its own `static func main()`), before `NSApplication.mainMenu` is assigned — not in a
lifecycle callback, which runs too late. `SystemAutoFillMenuSuppression` is the standing example: the
default it registers is read, and then cached for the process, the first time AppKit customizes the main
menu. A fix that lands there must say in a comment why, or the next reader will move it and it will
silently stop working. `RuntimeInjection.install()` is called there too, before any engine connects
(root `AGENTS.md`, *Injection commands*).

If a lifecycle responsibility doesn't fit one of these one-liners, **make it a new controller before
touching AppDelegate**.

</important>

<important if="you are adding or changing a sidebar or inspector page, a tab switcher, a filter bar, the editor area, an editor pane's tab bar or content, or anything laid over a list's scroll view">

## Navigator Pages Run Under Their Bars (macOS 26 and later)

The sidebar is laid out the way Xcode lays out its navigator area: a page's list runs the whole height of
the sidebar — under the toolbar, under the tab switcher's segmented control and under the filter bar — and
those bars float over it. The list keeps its content clear of them through safe area, not through
constraints, and AppKit draws the scroll edge effect (the blur where content scrolls under a bar, which
AppKit calls a scroll pocket) over that same safe area. Before macOS 26 the pages stay stacked.
Background, with the reverse-engineered addresses: `Documentations/Evolutions/0052-xcode-navigator-overlay-bars.md`.

- **The tab switchers are IDEKit's `NavigatorTabViewController`**, of which `TabViewController` is the thin
  subclass that takes this app's symbols, a `Driver` for a tab's activity dot and the coordinators'
  transitions: a change to how a switcher lays out or hands over its bar is made there. Its
  `pageLayout` picks the layout per switcher: `.underSegmentedControl` for the sidebar's
  two (`SidebarRootTabViewController`, `SidebarRuntimeObjectTabViewController`), `.belowSegmentedControl` —
  the default — for the inspector's, which Xcode stacks too. Under `.underSegmentedControl` the tab view
  fills the view, the bar holding the segmented control is drawn over it, and a `FloatingBarSafeAreaLayout`
  (UIFoundation) writes the bar's height (28 at `.large`) into `tabView.additionalSafeAreaInsets.top`
  whenever the bar's frame changes. **Never from the switcher's `viewDidLayout`**: AppKit calls it before
  it lays out anything below the controller's view's direct subviews, so the bar still has the frame of
  the pass before, and a page pushed onto the sidebar may get no second pass — its list then starts under
  the bar. `TabSwitcherBarSafeAreaTests` covers it; background:
  `Documentations/ResolvedIssues/2026-10-15-sidebar-list-starts-under-the-tab-switcher-bar.md`.
- **Every page of every switcher starts its content 8 points below the segmented control**
  (`TabViewController.pageTopSpacing`, which is `NavigatorScrollViewLayout.topContentInsetBeyondSafeArea`,
  so every such gap follows that one value). A page stacked below the control — every page before macOS
  26, the inspector's on every system — gets the gap from the switcher and starts its own content at its
  top edge, with no top margin of its own. A page running under the bar gets it from its list's content
  inset, and the Find page's query area from a constraint on `pageTopSpacing`.
- A page shown in a sidebar switcher lets its list's scroll view reach all four edges of the page and
  hands the list to a `NavigatorScrollViewLayout` (UIFoundation), never a container inset or a
  constraint to a bar. The four page base classes (`SidebarRootViewController`,
  `SidebarRuntimeObjectViewController`, `FindViewController`, `ReportViewController`) keep
  `BaseViewController`'s `contentInsets`, which are zero, for this reason. A scroll view that stops below
  the titlebar is not registered with the window, so it gets no top pocket, and its rows are cut off at
  the bar instead of scrolling under it.
- `NavigatorScrollViewLayout` takes the views that float over the list's edges — the filter bar as
  `bottomOverlayViews`, the Find page's query area and summary row as `topOverlayViews` — turns the depth
  they cover into the scroll view's own `additionalSafeAreaInsets`, and sets the clip view's
  `contentInsets` to the safe area plus 8 points at the top, as Xcode does, following both by itself. It
  makes every scroll pocket call too — it registers the overlays as pocket containers
  (`-[NSScrollView registerPocketContainer:onEdge:]`, through UIFoundation's `NSScrollView.box`), keeps
  both edges always shown (`alwaysShownPocketEdges = 3`) and, on macOS 26 only, sets style 2 on both edges
  as Xcode does there — so nothing else touches a page's scroll view. Add the scroll view before those
  views, so that they draw and take clicks above it; leave the 1-point separators out from macOS 26 — the
  edge effect replaces them — by making them with `Divider.makeForStackedNavigatorLayout()`
  (RuntimeViewerUI), which returns `nil` there: never keep one hidden, since a hidden view still takes part in Auto Layout
  (*Never lay a plain separator box across a pane*, under *Views*). The line in the Find page's summary row
  is no such separator: it is part of the row in Xcode and stays on every system. Nor is the 1-point line
  along the bottom of the Find page's query area, which exists from macOS 26 on only: Xcode 27.2 ends its
  query parameters with it, and the scroll pocket's own hairline lies right below it. Centre empty-state text
  and placeholders in the safe area (`scrollView.safeAreaLayoutGuide`), not in the scroll view.
- Keep the scroll view's own `automaticallyAdjustsContentInsets` on, and leave the clip view's insets, its
  `automaticallyAdjustsContentInsets` and the scroll view's `additionalSafeAreaInsets` to the layout. AppKit
  sizes the bottom scroll pocket by the scroll view's own bottom content inset, not the clip view's
  (measured on macOS 27.2), so a scroll view whose automatic insets are off gets no bottom edge effect even
  though its rows still clear the bar.
- The floating views answer AppKit's `_scrollPocketElementStyle` with 2, the value Xcode's bars answer:
  the filter bar is a `ScrollPocketFilterControlBar`, and the Find page's query area and summary row and the
  tab switcher's bar are `ScrollPocketBarView`s (both UIFoundation). A plain `NSFilterControlBar` or
  `NSView` in their place still gets the edge effect, only not as a bar, and nothing shows that anything
  is missing.
- The tab switcher's bar belongs to the switcher, not to the page, and reaches the list through
  `NavigatorTabPage`: the switcher sets `tabSwitcherOverlayViews` to the bar on the page on screen and back
  to none on the page before, at the end of every path that changes the selection — its tab view has no
  delegate, so nothing reports a selection — and the page passes them to its layout as
  `inheritedTopOverlayViews`, which are registered but add no safe area: the bar's height already arrives
  through `tabView.additionalSafeAreaInsets`. One scroll view holds the bar at a time. A new page class
  shown in a sidebar switcher adopts `NavigatorTabPage` and keeps the value until it makes its layout,
  because `NSTabViewItem(viewController:)` loads a page's view only when it is first shown. The
  inspector's switcher does none of this.
- **Editor panes use stand-alone pockets instead, as Xcode 27.2's editor does.** From macOS 26 on an editor
  pane's content fills the pane — under the toolbar, and under the pane's bars while they show. The
  toolbar's strip is covered by one UIFoundation `ScrollPocketView` in front of every pane
  (`ToolbarScrollPocketContainerView`, UIFoundation, which `EditorAreaViewController` puts its root split
  view in), and the tab bar and the jump bar each have one behind them; each pocket's capture view lies
  behind the content it covers. **Do not register an editor's bar with the content's scroll pocket instead,
  and do not count on the content's own pocket under the toolbar:** AppKit draws every pocket that reaches
  the title bar from one backdrop capture per window, taken when the first is drawn, so the toolbar over
  every pane after the first shows the window's background, flat (measured on macOS 27.2). The content's
  own pockets still lie under all of them, each pane's in a backdrop group of its own
  (`NSView.box.titlebarBackdropGroupName` on the pane's content container). Before macOS 26 the bars are
  opaque and the content starts at the first one's top edge. The reconstructed SourceEditor draws its
  minimap over the scroll view's own pocket (`ScrollPocketUnderToolbarTests`); in the app the pockets in
  front cover it. Background: `Documentations/Evolutions/0089-editor-content-under-toolbar-scroll-pocket.md`.
- **A pane has a jump bar under its tab bar while its active tab shows an image or an object**
  (proposal `editor-jump-bar`), with a scroll pocket of its own behind it as the tab bar has; over an empty
  tab it is hidden and keeps no room (`EditorPaneViewModel.Output.isJumpBarHidden`). Its heights and
  control settings are Xcode 27.2's (`/Volumes/RE/Xcode/27.2-27B52/README.md`, "Editor jump bar"): a
  28-point row, a 1-point
  `vibrantDividerColor` border, 33 points, 37 in a lower pane without a tab bar; the path control small,
  menus not popovers, hugging its own width. Unlike Xcode's, the row sits midway between the bar's top and
  its border while the tab bar is hidden (under the tab bar it stays at the top, the tab bar's 4 points
  above it). Both bars' numbers are `EditorPaneBarMetrics` (IDEKitCore), which
  `EditorPaneBarMetricsTests` pin: change them there, not in the view controller. The tab bar follows Xcode's rule — shown in every pane
  once any pane has a second tab — and while it is hidden the pane's close button sits at the start of the
  jump bar, after which the path control starts at 40 points instead of 8; a pane whose bars are both
  hidden has no close button, only Close Editor Pane in the menu. **The only pane has a close button too**
  while it shows something or holds a second tab, which Xcode's does not: closing it leaves the pane with
  one empty tab (`EditorArea.closePane(_:)`), and both the button and Close Editor Pane follow
  `EditorArea.canClosePane(_:)`. The sidebar going back to the image list leaves the editor area as it
  is, so this is how the user clears it; ⌘W on the only tab of the only pane still closes the window. The
  content's safe area makes room for the bars on show.
- **A pane's tab bar is AppKitPlus's `NSTabBar`** (proposal `appkitplus-tab-bar`), the system's window tab
  bar ported, never UIFoundation's `TabBar`, whose trait is off. IDEKit's `EditorTabBarAdapter`
  puts the pane's `RuntimeTabBarSnapshot` on it — one `NSTabBarItem` per tab for as long as the tab lives, which
  the bar matches by identity — and reports the user's selection, close and new order; the bar tells its
  delegate only about what the user does, so applying a snapshot reports nothing. **The bar closes a tab
  itself**, which is what keeps the other tabs' widths under the pointer, and selects the neighbour by
  `EditorArea.closeTab(_:)`'s rule: the adapter does not report that selection, and puts back a close the
  router turns down. A click on the selected tab reports nothing, and on macOS 27 the bar's gesture
  recognizers hold the mouse events back, so the pane takes the focus from a press recognizer on
  `EditorPaneTabBarView`, never from `mouseDown(with:)`.
- **A pane without the focus draws its interface dimmed** (proposal `dim-unfocused-editor-panes`), as
  Xcode 27.2's "Dim unfocused editor panes" does: not an overlay or an alpha, but every theme colour
  recomputed in OKLCH (`UnfocusedEditorPaneDimming`, RuntimeViewerAppUI). Which pane is dimmed is
  `ContentTextViewModel.Output.isEditorPaneDimmed` — more than one pane, another one focused, Settings ›
  Theme's switch on — and both content views hand it to their `ContentTextRenderer(…, isDimmed:)`, whose
  theme is then `ResolvedTheme.dimmedForUnfocusedEditorPane()`. **New themed content in a pane takes its
  colours from that renderer's theme**, or it stays bright in a dimmed pane. The tab bar and the jump bar
  keep their own unfocused look and are not dimmed, as in Xcode.
- **An empty tab shows the start page** (proposal `editor-start-page`): Xcode 27.2's initial editor,
  `ContentPlaceholderViewController` over `ContentPlaceholderViewModel` — an Open Quickly field that searches
  the engine's images by name and the objects of the images it has indexed (`OpenQuicklyCatalog`, which
  indexes nothing), and a recent list that follows the sidebar: the engine's recent images while the
  sidebar is at its image list, the recent objects of the image it is in once it is in one.
  `RecentRuntimeImagesRecorder` files an image when the sidebar goes into it or the focused pane shows
  its image page or one of its objects, and an object under its image, into
  `AppDefaults.recentRuntimeImagesByEngine` under the engine's key: ten images, ten objects each without
  children. Every image path is filed and compared in the engine's canonical form
  (`canonicalImagePath(_:)`), since the sidebar's spelling and an object's `imagePath` can differ. An
  engine learns that form only after it connects, so a record folds into its image the entries filed
  under the image's other spelling before then (`foldingOtherSpellings(of:in:canonicalImagePath:)`)
  and never respells any other entry: engines sharing a key spell each other's paths differently.
  **An image opened from the page or from File › Open Quickly… takes the sidebar into it as well as
  showing its image page** (`DocumentState.open(_:in:)`, which both share), since the image's objects
  are chosen in the sidebar; the jump bar's images leave the sidebar alone. The sidebar's node is
  found by path in either spelling (`RuntimeEngine.listedImageNode(forImagePath:)`), an image the
  engine does not list opens its page alone, and the sidebar's page of another image is replaced, not
  stacked (`Transition.pushAboveRoot(_:animated:)`), so Back still leads to the image list.
  A pane keeps one page for all its empty tabs, so the page starts over
  whenever another tab comes forward in its pane or it comes back into the pane (`startOver()`): state a
  new page would not have — Show All, a selection, a search — is reset there. Its measurements are
  Xcode's (`/Volumes/RE/Xcode/27.2-27B52/README.md`, "Initial editor"); change them against that, not by
  eye. **Its search results are not its recent rows**: as Xcode's start page floats its Open Quickly
  window's own list under the field, the results — and File › Open Quickly…'s bar — are
  `OpenQuicklyResultCellView`s, Xcode's Open Quickly rows (same README, "Open Quickly results row"),
  with what the query matched highlighted; the recent lists keep `ContentStartPageItemCellView`.
  **An image page shows the start page too** once its image is indexed (proposal
  `image-page-start-page`): `ContentImageViewController` holds a `ContentPlaceholderViewController` of
  its own, which `ContentCoordinator` binds to a new `ContentPlaceholderViewModel` with
  `recentItemsSource: .objects(ofImageAt:)` for every image — that image's recent objects wherever the
  sidebar is, with no wait for the sidebar's object list, since the page has already waited for the
  indexing. The progress before it and the failure with Try Again stay the image page's own.

</important>

<important if="you are changing the main window's toolbar items, the toolbar's activity capsule, the title item's activity ring, the runtime source picker or its list, or adding a kind of engine background work">

## The Toolbar's Activity Display and Runtime Source Picker

**What each of these views must keep is written down in IDEKit, `Documentations/Internal/AppKitRegressionContracts.md`**:
read it before changing one there. The rules below are the ones this app's side has to know.

The engine's background work shows in the toolbar the way Xcode shows activity, in the style the user
picks under Settings › General (`Settings.General.toolbarActivityStyle`; Automatic is Xcode 27's from
macOS 27, Xcode 26's before it); the views are IDEKit's: Xcode 26's capsule in the middle of the toolbar (`ToolbarActivityView`,
its Activity View), or Xcode 27's ring in place of the title's icon (`TitleToolbarItem(showsActivity:)`
with `TitleActivityIndicatorView`), which puts the runtime source picker in the middle instead. The
picker is Xcode's scheme picker: in Xcode 26's style it sits at the capsule's leading edge, in Xcode 27's
it is the middle item. A third style, Classic, is the toolbar from before RuntimeViewer followed Xcode
(Automatic never picks it): no activity in the toolbar, nothing centered, and the runtime source as the
old `NSPopUpButton` before the trailing buttons, whose menu `RuntimeSourceMenuAdapter`
(RuntimeViewerAppUI) fills from the same `RuntimeSourcePickerContent` as the popover and reports
with the same signals. Specs with addresses: `/Volumes/RE/Xcode/26.6/README.md` and
`/Volumes/RE/Xcode/27.2-27B52/README.md`; background:
`Documentations/Evolutions/0071-xcode-activity-progress.md` and
`Documentations/Evolutions/0070-xcode-style-runtime-source-picker.md`.

- **The toolbar's items depend on the style**, so they come from `MainToolbarController`'s
  `defaultItemIdentifiers` alone, and `apply(activityStyle:)` changes over an open window by setting
  `NSToolbar.itemIdentifiers`. Each style has its own title item (`.Main.title`, which Classic shares
  with Xcode 26's style, and `.Main.activityTitle`); `MainWindowController` feeds both titles and both
  activity displays, the hidden ones without animation.
- **In Xcode 27's style the centered item keeps its place and the title gives way.** In a section with a
  centered item, NSToolbar shares the spare width among the items before it, the item and the items after
  it, each group up to its widest, and slides the item towards the buttons once the group before it has
  grown past it (`-[NSBarLayout _centerRectGivenItems:leadingItems:trailingItems:inRect:]`); a view that
  measures 10,000 points wide or more counts at its minimum there. So `TitleToolbarItem`'s view has no
  width limit: only the title's container inside it hugs the text, and the rest of the view lets clicks
  through. Never give the item's view a maximum width (`ToolbarCenteredItemTests` fails), and give any
  other item before the centered item a fixed width or the same unbounded view — one that can grow pushes
  the centered item aside again. The item is centred midway between the sidebar and inspector dividers,
  not on the window. Background:
  `Documentations/ResolvedIssues/2026-11-05-long-toolbar-title-pushed-the-centered-item-aside.md`.
- **In Xcode 26's style and the classic toolbar the title keeps its text whole and the others give way**
  (`TitleToolbarItem.prefersWholeText`, on for `.Main.title` only): its minimum width is its whole text's,
  so the capsule narrows and moves aside first, down to its 160-point narrowest, then the buttons after
  the title go into the overflow menu, and the text is cut short only when it is wider than what is left
  with all of them gone. That last step rests on an undocumented hook: the item answers
  `compressedMinSize`, which AppKit asks the item for and uses for an item whose minimum width does not
  fit, instead of moving it into the overflow menu with the items after it (macOS 27.2). Whatever must
  never go there gets `visibilityPriority = .high`, which the toolbar counts before the title: the capsule
  and the classic runtime source pop-up have it. A button in the overflow menu sends its action from its
  menu item, but has no frame on screen: **a popover about a toolbar button must not need the button in a
  window** — `MainCoordinator.popoverAnchor(of:)` points it from under the toolbar's trailing end
  instead. Background: `Documentations/ResolvedIssues/2026-12-08-toolbar-title-squeezed-to-an-ellipsis.md`.

- Each kind of work is one run at a time, worked out once per engine by
  `RuntimeEngineActivityReporter` (in `RuntimeEngineBackgroundWork`); each window picks what to show and
  when with `ActivityReportSelector` — Xcode's rules: the user's work at once, other work after 4
  seconds, 3 seconds on screen at least — and `ToolbarActivityPresenter` shows a new state at most once
  a second. **A new kind of background work does not show until the reporter follows it**: add a
  `ReportCategory` case, a `RuntimeActivityRunTracker` and its words in `ReportCategory+ActivityText.swift`. Manual Loading, the
  images the user loads, is a `ReportCategory` the reporter deliberately does not follow: it is not
  background work, and its progress already shows where the user started it.
- **The reports, their timing and the state the views take are IDEKitCore's** (`ActivityReport`,
  `ActivityRunTracker`, `ActivityReportSelector`, `ToolbarActivityState`), generic over the kind of work,
  here `ReportCategory`, whose words are in `ReportCategory+ActivityText.swift`. `ToolbarActivityPresenter`
  makes a `ToolbarActivityState` from the Reports, `MainViewModel` hands it on, and the window controller
  passes it to the views as it is. The views take no RxSwift; their clicks are `NSControl` actions that
  open the Report navigator.
- The capsule is 40 % of the toolbar wide through UIFoundation's
  `NSToolbar.box.preferredCenteredItemWidthRatio`, set before the toolbar goes into the window: it lays
  nothing out by itself. The ratio goes back to −1, no preference, while the picker is the centered item.
  **Nothing inside the capsule may hug it at 200 or above**: the toolbar measures an item's widest by
  pulling its view at 200, and the textured button behind the capsule before macOS 26, pinned to its edges
  with a button's default 250, held it at its 160-point minimum — the source picker read "My M" on macOS
  15. That button hugs at 1; `ToolbarCenteredItemTests` lays both designs out on any system
  (`ToolbarActivityView(showsLeadingPicker:pickerAccessibilityLabel:usesGlassDesign:)`).
- **Each style has its own runtime source picker**, IDEKit's `ToolbarPopoverPicker`, as each has its own title
  item: `ToolbarActivityView(showsLeadingPicker: true)` holds Xcode 26's, `ToolbarPopoverPickerToolbarView` (the
  middle item's view) Xcode 27's, and `MainToolbarController.runtimeSourcePickers` hands both to
  `MainWindowController`, which feeds them the same source. The picker is self-drawn — one path component,
  icon and name, at the metrics of the Xcode it copies — and sends its action on mouse-down, so that the
  popover follows the press; it takes no RxSwift. A machine's glyph reaches the pickers as the symbol it
  is (`ToolbarPopoverPicker.Icon.symbol`, made by `DeviceGlyph.symbolImage`), which Xcode 27's style draws
  at its own size as Xcode does; lists keep the squared `DeviceGlyph.image`. Handed the squared one, the
  picker shrinks a wide glyph such as a Mac Studio's to 18 × 10.
- **A colour a toolbar view draws itself follows the Xcode view it copies.** The toolbar gives its views a
  vibrant appearance, in which the system's fill and label colours are opaque greys meant to be blended
  with what is behind them; AppKit blends them for its own labels and controls, never for a layer a view
  draws. Copy an AppKit view of Xcode's by resolving in the appearance without vibrancy
  (`NSAppearance.nonVibrantVariant`: `ActivityProgressRing`'s track, the capsule's disc), and a SwiftUI
  style over a background material by drawing the vibrant colour with `vibrancyCompositingFilter`,
  plus-lighter or plus-darker (the title ring's track). **A blended layer hangs directly off a view's own
  layer**: AppKit lets a view's layer pass its sublayers' blending through to what is behind the view,
  while a plain `CALayer` with sublayers keeps their blending among them (`allowsGroupBlending`, private,
  on by default), so a blended layer inside one meets an empty backdrop and shows its own grey; nor may
  the view fade as a group (`allowsGroupOpacity = false`). `allowsVibrancy` is no way out: in macOS 27's
  toolbar AppKit sets no filter for it. Drawn plainly, the vibrant grey is near black in a dark window.
  A test of such a layer renders the real layer tree with `CARenderer` (`render(in:)` ignores compositing
  filters), as `TitleActivityIndicatorTests` does. Background:
  `Documentations/ResolvedIssues/2026-11-04-toolbar-progress-ring-track-drawn-dark.md`.
- **With the picker, the capsule lays the text and the picker out by hand**, by Xcode 26's rules, which
  `ToolbarActivityViewLeadingPickerTests` pins. The text is right-aligned and told it has the room left once
  the picker has been given `max(56, min(its wanted width, 20 % of the capsule))`; whatever the text does not
  use goes to the picker, up to its wanted width and 6 points short of the text. Within one activity the
  picker never widens again once the text has narrowed it; the activity, the capsule's width or the picker's
  title changing starts over. A pointer over a narrowed picker widens it to its wanted width in 0.2 s, half a
  second after the pointer leaves it narrows again, and while its popover shows it stays as it is. Without a
  picker the text stays left-aligned through constraints.
- **The list is `RuntimeSourcePopoverAdapter`** (RuntimeViewerAppUI), which says what the rows are, over
  IDEKit's `NavigationPopoverAdapter`: AppKitPlus's `NSNavigationPopoverController`, set up as Xcode's path
  cell sets up the scheme list, with `PopoverMenuItemCellView` rows. It is the view layer's, like the menu it replaced: no route and no
  view model of its own. `MainViewModel` works out what it lists (`runtimeSourcePickerContent`) and takes
  back what is chosen (`switchSource`, `dependencyCacheSelected`); Open File… and Manage in Settings… go
  to the document controller and the settings window directly. It filters with its own substring match,
  never the controller's `localizedCaseInsensitiveContains` (see *Filter fields*, the Turkish rule).

</important>

<important if="a list scrolls with dropped frames, or you are changing what a row costs to bring on screen">

## Measuring a List's Scrolling

Ask the user for a Time Profiler recording of the very gesture first: a long list drops frames when the
scroller's knob is dragged, which brings a whole screen of new rows on every frame, and no offscreen
benchmark showed it. Then measure in the app — a Debug build's Debug menu:

- **Measure Sidebar Scrolling** scrolls the sidebar's list itself — steadily, fast, by the jumps a dragged
  knob makes, and with a fast-turned wheel — and reports per pass the main thread's busy time a frame,
  the frames over budget, the frames missed and the hitch time ratio (`SidebarScrollingBenchmarkController`,
  `ScrollViewScrollingBenchmark`). Compare a long list with a short one in the same build.
- **Record Sidebar Frames for 10 Seconds** only records while the list is scrolled by hand: the one way to
  measure trackpad gestures, since scroll events carrying a gesture's phases, synthesized in the app,
  never moved the list.
- Unattended, on another Mac with a display:
  `open -n RuntimeViewer-Debug.app --args -SidebarScrollBenchmarkImage UIKitCore -SidebarScrollBenchmarkQuitsWhenDone YES`,
  then `log show --predicate 'process == "RuntimeViewer-Debug" AND eventMessage CONTAINS "[SidebarScrollBenchmark]"'`.

What a new row costs is kept low on purpose: `RuntimeObjectCellView` lays out by frame and binds without
Rx (*Tables and Outlines*), and the main window recalculates its key view loop only when Tab needs it
(`MainWindow.enableKeyViewLoopRecalculationOnDemand()`) — with it off, AppKit lays out and sorts every
new row view into the loop as the row appears. Background:
`Documentations/Evolutions/0136-sidebar-scrolling-new-row-cost.md`.

</important>

<important if="you are diagnosing flicker, a selection highlight that turns grey, keyboard focus in a list, or a context menu that will not open">

## Diagnosing UI Flicker

**Measure the frames before changing anything.** Flicker is a one-to-three-frame artifact; reading the
code and reasoning about what "should" happen has repeatedly produced confident, wrong answers here. Ask
for a screen recording, export **every** frame with `AVAssetReader` (time-point sampling is too coarse and
misses the artifact outright), then pixel-diff consecutive frames and report changed-pixel count plus the
y-range of the changed rows. Which pixels changed on which frame is the thing inference cannot give you.

Two causes account for every flicker found so far — check them first:

- **A highlight goes grey and then comes back.** `NSTableRowView.isEmphasized` is false whenever the
  owning table view is not the first responder, which draws the selection in the inactive grey. A click
  that moves focus into a click-to-navigate list greys out the selection in whatever view the user is
  actually watching, for focus the app hands straight back. Build such lists with
  `SelfSizingTableView.scrollableNavigationListTableView()` — see *Navigation lists* under *Tables and
  Outlines*. Mouse clicks, row selection and `itemClicked` all keep working.
- **A scroll result and a selection/content result land on different frames.** `NSOutlineView`
  materializes a row view only as the row scrolls into view, and applies the emphasized selection style
  after that. **Always scroll a row into view before selecting it** — never the reverse — and force the
  layout that the raw clip-view scroll would otherwise defer.
  `StatefulOutlineView.selectRowBringingIntoView(_:)` is the reference implementation, which also keeps the
  row clear of the bars and the pinned section header; route new call sites through it, not `scrollRowToVisible`.

Full write-up, including the frame table that pinned it down:
`Documentations/ResolvedIssues/2026-08-05-sidebar-selection-highlight-flicker.md`.

**A selection that stays grey in a key window, and a context menu that will not open, is not flicker.**
It means focus is parked on a plain container *above* the list. While an ancestor container is first
responder, a right-click on a cell's text does not open the table's menu, and on macOS 27 a left click no
longer moves focus into the table either: macOS 27 handles table clicks with gesture recognizers,
whatever SDK the app links against, and they take focus only for Sidecar touches. macOS 26 hides all of
it, because there `-[NSTableView mouseDown:]` takes focus on every click — so reproduce on macOS 27, and do
not read anything into re-stamping the binary's SDK. AppKitPlus's navigation controller hands the first
responder to the page's `preferredFirstResponder` at the end of every push, pop and `set`, so a page that
holds a list overrides it to return the list, only while it is in the window — `TabViewController`
forwards it to the tab on screen. Reproduce this with a real navigation, not by making the outline first
responder first: that skips the very state that triggers it. Write-up:
`Documentations/ResolvedIssues/2026-09-24-sidebar-focus-parked-on-a-navigation-container.md`.

**Two overrides of UIFoundation's `StatefulOutlineView` bear on focus and row geometry, look removable and
are not — its `Documentations/StatefulOutlineView.md` lists them with the view's other contracts, and a
change to any of them is made there.** Its `mouseDown(with:)` override, whose body is only `super`,
keeps AppKit from installing its table gesture recognizers, so the outline stays on macOS 26's tracking
loop: on macOS 27 those recognizers move a single-selection list's selection with a drag only when
`allowsMultipleSelection` is on, and the loop also takes focus on every click. AppKit logs "Gesture
recognizer support has been disabled because NSTableView subclass … overrides either mouseDown: or
mouseDragged:" for each such outline — expected. Keep the `preferredFirstResponder` handover anyway, for
keyboard focus straight after a navigation and for the right-click case. Its `delegate` setter turns
AppKit's row height estimation off, compiled under the `AppleInternal` trait only,
because `-[NSOutlineView setDelegate:]` turns it back on at every change of delegate — including the
nil-then-proxy resets RxCocoa's delegate proxy performs on its own; with estimation on, a reload (every
filter keystroke) or an expansion far down the list leaves rows at stale estimated positions and the next
scroll draws rows over them. The setter is the one safe place: switching discards the row geometry
without moving the row views already on screen, so never move it to `setupBindings` or anywhere after
rows are shown. `StatefulOutlineViewRowGeometryTests` fails if the estimation comes back, as it does without
a word when a manifest loses the trait. Write-ups:
`Documentations/ResolvedIssues/2026-09-25-single-selection-drag-stopped-following-the-pointer.md`,
`Documentations/ResolvedIssues/2026-09-27-sidebar-rows-drawn-over-each-other.md`.

</important>
