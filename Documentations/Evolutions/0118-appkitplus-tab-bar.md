# 0118 - 编辑栏的标签栏改用 AppKitPlus 的 NSTabBar

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-11-29
- **最后更新**: 2026-11-30
- **所属愿景**: 无
- **关联提案**: [0076 编辑器分栏](0076-editor-panes.md)（每栏一条标签栏，`EditorPaneTabBarView` 的来历）、[0089 编辑区内容从工具栏与标签栏下滚过并透出模糊](0089-editor-content-under-toolbar-scroll-pocket.md)（标签栏背后的 scroll pocket）、[0114 非焦点编辑栏变暗](0114-dim-unfocused-editor-panes.md)（标签栏保留自己的非焦点外观）、[0032 接入 AppKitPlus 的过滤框、过滤栏与弹出式路径控件](0032-appkitplus-filter-and-path-controls.md)（同样把 UIFoundation 的控件换成 AppKitPlus 的移植版）
- **实现分支 / PR**: `feature/appkitplus-tab-bar`
- **配套文档**: 无专题文章 —— 调用约定写在 `RuntimeViewerUsingAppKit/AGENTS.md` 与 `EditorTabBarAdapter`、`EditorPaneTabBarView` 的文档注释
- **网页版**: 同目录同名的 `.html`

## 摘要

每个编辑栏顶部的标签栏现在是 UIFoundation 的 `TabBar`（`SystemStyle`，自己仿画的系统窗口标签栏）。AppKitPlus 0.25.0
发布了 `NSTabBar` 与 `NSTabBarItem`：macOS 27.2 私有 `NSTabBar`（窗口标签栏）的移植版，在每个系统上的外观与行为都照系统自己的。
本提案把 `EditorPaneTabBarView` 里的 `TabBar` 换成 `NSTabBar`，把「快照 → 标签项、标签栏委托 → 路由输入」这层胶水抽成
RuntimeViewerAppUI 里可测试的 `EditorTabBarAdapter`（与路径栏的 `EditorJumpBarAdapter` 同一形状），AppKitPlus-Release 的下限
抬到 `0.25.0`，并关掉 UIFoundation 的 `TabBar` trait。`EditorPaneViewModel` 与路由不变，用户看到的是系统原生的标签栏行为：
关掉一个标签后其余标签保持宽度直到指针离开、标签可用键盘与 VoiceOver 操作、macOS 27 上松开鼠标才选中等。

## 动机

- **UIFoundation 的 `TabBar` 是近似仿制，`NSTabBar` 是逐个方法照 AppKit 移植的。** UIFoundation 的 `TabBar+SystemStyle.swift` 自述
  「Replicates the macOS 26 system window-tab appearance. Reverse-engineered from AppKit 26.5」，靠 `ControlDecoration` 在每个标签后面
  浮一块 `NSGlassEffectView` 画出来；AppKitPlus 的 `NSTabBar`（`AppKitPlus/Tab Bar/NSTabBar.h`）是 macOS 27.2 `NSTabBar`
  的移植，带地址注释（如 `-[NSTabBar closeTabButton:]` 0x18A99D484），布局、动画、鼠标跟踪、拖动、键盘与无障碍都照各系统的原版，
  macOS 14/15 与 `UIDesignRequiresCompatibility` 下画旧设计。
- **现在的胶水有两个只为绕开 `TabBar` 的合成事件而存在的防护。** `EditorPaneTabBarView`
  （`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/EditorArea/EditorPaneViewController.swift:359-367`）的 `isApplyingSnapshot`
  挡住 `selectItemAtIndex(_:)` 自己发出的选中回调，`isHandlingClose` 挡住关闭后 `TabBar` 自己选中邻居时发出的回调。`NSTabBar`
  的委托只报告用户的操作——代码改 `items` / `selectedItem` 从不回调（`NSTabBar.h` 委托协议的说明）——前一个防护整个不需要。
- **标签项是 `Any`，每次快照都整栏 `reloadTabs`。** `TabBar` 的数据源按下标要 `representedObject`，再从里面读标题、图标、菜单；
  右键菜单在每次 reload 时为每个标签重建（`EditorPaneViewController.swift:484-497`）。`NSTabBar` 的 `setItems(_:animated:)`
  按对象身份匹配，同一个标签沿用同一个 `NSTabBarItem`，改标题即时生效；菜单在右键时才问委托（`tabBar:menuForItem:event:`）。
- **这一层没有测试。** `EditorPaneTabBarView` 是 App target 里的私有类型，快照怎么变成标签、点击怎么变成路由输入，现在只能靠手点。
  抽成 AppUI 的适配器后可在 `RuntimeViewerAppUITests` 里对真实的 `NSTabBar` 测，与 `EditorJumpBarTests` 测路径栏的方式相同。

## 前期调研

- **现状代码**：
  - UIFoundation 的 `TabBar` 只有一处使用：`EditorPaneTabBarView`（`EditorPaneViewController.swift:298-545`），`style = TabBar.SystemStyle()`，
    数据源与委托都是它自己；`closePosition` 为 `.left`，关闭图标是 9 点的 `xmark`。全仓 `grep TabBar` 的其余命中都是 RV 自己的
    `TabBarSnapshot` / `TabBarItem`（`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/EditorArea/TabBarSnapshot.swift`）与
    `isTabBarHidden` 一类名字。
  - trait 在 `RuntimeViewerPackages/Package.swift:99` 的 `uiFoundationTraits` 里打开（`"TabBar"`）；没有别的清单重复这一组 trait。
  - `EditorPaneViewModel.Input`（`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/EditorArea/EditorPaneViewModel.swift`）收
    `tabSelected`、`tabClosed`、`tabsReordered: Signal<[DocumentTab.ID]>`（用 `movedTab(from:to:)` 从新顺序反推哪一个标签移到哪）、
    `tabCommandChosen`、`backgroundClicked`；本提案不改它。
  - 关闭规则：`EditorArea.closeTab(_:)`（`EditorArea.swift:224`）关掉当前标签后选右边那个，它是最后一个时选左边那个；一栏的最后一个
    标签关掉整栏（还有别的栏时）；唯一一栏的唯一标签不关、返回 `false`——那时标签栏是隐藏的，按钮点不到。
  - 点击已选中的标签：UIFoundation 的 `TabBar.selectButton(_:)`（UIFoundation `Sources/UIFoundationAppKit/TabBar/TabBar.swift:1303`）
    每次都回调 `tabBarDidChangeSelection`，所以今天点未聚焦栏里的当前标签会经 `.switchTab` 让这一栏取得焦点（`EditorArea.selectTab(_:)`
    在标签已激活、栏未聚焦时仍然改焦点）。
  - 菜单标题：`EditorTabCommand` 的 `menuTitle` / `menuImage` 在 App target 的 `EditorPaneViewController.swift:721-739`，对象命令的标题
    来自 App target 的 `Base/RuntimeObjectAction+Menu.swift`，AppUI 看不到。
- **上游能力（AppKitPlus 0.25.0，已发布）**：
  - `AppKitPlus-Release` 的 `0.25.0` tag 为 `d1c163d37a96bb53414a46d21f5753b74d0ecefe`；源码仓库 `0.25.0` 包含 `NSTabBar` 的全部提交
    （最后一个是 `280d85cb feat(tab-bar): add NSTabBarController…`），也包含给 UIKitPlus iOS 设备切片补 arm64e 的 `51666c33`，越狱版的链接
    不受影响。
  - 接口（Swift 下名字不变，Objective-C 运行时注册为 `NSPLTabBar` / `NSPLTabBarItem`，避开 AppKit 私有的同名类）：
    `NSTabBar.items`、`setItems(_:animated:)`（按身份匹配）、`insertItem(_:at:animated:)`、`removeItem(_:animated:)`、`selectedItem`
    （代码设置不回调）、`allowsReordering`（默认 `true`）、`showsNewTabButton`（默认 `false`）、`isEnabled`；`intrinsicContentSize` 高 28 点、
    无固有宽度。`NSTabBarItem` 有 `title`、`attributedTitle`、`image`（16 × 16、不着色）、`showsImage`、`isPinned`、`toolTip`、`accessoryViews`、
    `representedObject`。委托 `NSTabBarDelegate` 全部可选：`shouldSelectItem`、`didSelectItem`、`canCloseItem`、`shouldCloseItem`、
    `itemToSelectAfterClosingItem`、`didCloseItem`、`canPin`、`didMoveItem(_:fromIndex:toIndex:)`、`tabBarDidRequestNewTab`、
    `menuForItem(_:event:)`、拖放两个方法。
  - 用户关闭标签的顺序（`NSTabBar.m` 的 `_tabBarCloseItemInteractively:event:holdsWidths:`，0.25.0）：问 `canCloseItem` → 问 `shouldCloseItem`
    （返回 `false` 就什么都不做，**也不保持宽度**）→ 冻结其余标签的宽度 → 关的是当前标签时选出下一个（默认右邻、最后一个则左邻，与
    `EditorArea.closeTab` 相同）→ `removeItem` → `didCloseItem` → 对新选中的标签发 `didSelectItem`。整个过程在一次调用里同步完成。
  - 点击已选中的标签什么都不做、不回调；macOS 27 上用 `NSClickGestureRecognizer` 与 `NSPressGestureRecognizer` 跟踪，两者都
    `delaysPrimaryMouseButtonEvents = YES`（`NSTabBar.m:1571-1587`），鼠标事件不会再传到窗格的 `mouseDown(with:)`。
  - 0.25.0 的破坏性变更（`Documentations/Releases/0.25.0.md`）：`NSViewController` 新增 `tab` 与 `tabBarController`，
    `NSLayerBackedView` 等三类新增 `clipsHitTestingToShape`。RV 的 view controller 子类与 layer-backed 视图没有同名成员（全仓 grep 查过）。
  - UIFoundation 自己对 AppKitPlus-Release 的要求是 `from: "0.24.0"`（UIFoundation `Package.swift:142`），容得下 0.25.0。
- **几何不变**：UIFoundation 的 `ControlDecoration.barTrackInset` 默认 8 点（`TabBar+Style.swift:91`），`NSTabBar` 的 Liquid Glass 轨道
  同样离栏两端 8 点（`NSTabBar.h`「Appearance」）；两者都 28 点高。所以 `NSTabBar` 放在 `TabBar` 原来的位置，轨道与标签的位置不变。
- **未验证（推测）**：在 `EditorPaneTabBarView` 上加一个允许同时识别、不延迟鼠标事件的手势识别器，能在不干扰 `NSTabBar` 自己的点击与拖动
  的前提下报告「栏被按下」。依据是 AppKit 沿命中视图的 superview 链收集 gesture recognizer（`appkit-mouse-event-routing` skill），
  要在 macOS 27 上实测。

## 提议方案

1. **依赖**：`RuntimeViewerPackages/Package.swift` 里 AppKitPlus-Release 的下限从 `0.24.1` 抬到 `0.25.0`，`uiFoundationTraits` 去掉
   `"TabBar"`；各锁文件只改 AppKitPlus-Release 这一条（`version` + `revision`），包级锁文件的 `originHash` 换成新清单的 sha256。
2. **`EditorTabBarAdapter`（RuntimeViewerAppUI，新增）**：持有一个 `NSTabBar`，做它的委托。
   - `apply(_ snapshot: TabBarSnapshot)`：每个 `DocumentTab.ID` 对应一个一直沿用的 `NSTabBarItem`（标题、图标只在变了时才设），按快照
     顺序 `setItems(_:animated: true)`，再设 `selectedItem`；不在快照里的标签项丢掉。
   - 用户的操作经三个 `Signal` 报出：`tabSelected`、`tabClosed`、`tabsReordered`（拖动结束后整栏的新顺序，沿用 ViewModel 现有输入）。
   - 关闭交给 `NSTabBar` 自己做（保持宽度、选邻居、动画都照系统），`didCloseItem` 报 `tabClosed`；紧接着那次 `didSelectItem`（栏自己选的
     邻居）不报，免得把焦点挪到这一栏——与今天 `isHandlingClose` 的效果相同。路由没有接受这次关闭时（快照里还有这个标签），下一轮
     run loop 把当前快照重新套上，标签回来。
   - 右键菜单：`menuProvider: ((DocumentTab.ID) -> NSMenu?)?`，由 App 一侧提供，因为菜单标题在 App target 里。
3. **`EditorPaneTabBarView`（App target，修改）**：`TabBar` 换成 `NSTabBar`，交给一个 `EditorTabBarAdapter`；删掉数据源、委托、两个防护和
   关闭图标；关栏按钮、scroll pocket、`topPadding`、非焦点时 0.55 的不透明度、行布局都不动。菜单仍在这里用 `EditorTabCommand` 建，经
   `menuProvider` 交给适配器。另加一个手势识别器，栏上任何一次按下都报 `pressed`，接到 ViewModel 现有的 `backgroundClicked`
   （`.focusEditorPane`），补上「点未聚焦栏的当前标签让它取得焦点」。
4. **文档**：根 `AGENTS.md` 的 *Dependency floors* 写明 0.25.0 是第一个有 `NSTabBar` 的版本；`RuntimeViewerUsingAppKit/AGENTS.md`
   的编辑栏一条写明标签栏是 AppKitPlus 的 `NSTabBar`、由 `EditorTabBarAdapter` 接到 ViewModel。

### 非目标

- **不改 `EditorPaneViewModel` 的输入**：`NSTabBar` 直接报出移动的标签与目标下标，`tabsReordered` 加 `movedTab(from:to:)` 的反推变得多余，
  但换成 `tabMoved(tabID, toIndex)` 要动 AppCore 与它的测试，留给以后。
- **不用 `NSTabBarController`、`NSTab`、`NSTabGroup`**：RV 的标签模型是 `EditorArea` / `DocumentTab`，带路由与历史，不交给 AppKitPlus 的模型。
- **不开新功能**：不显示「+」（0076 定了标签栏不带「+」）、不允许固定标签（`canPin` 不实现）、不接收拖放（不注册拖动类型）、不加
  accessory view。跨栏拖动标签仍是 0076 的暂缓项。
- **不动 iOS 版**：iOS 没有编辑栏的标签栏。
- **不改 UIFoundation**：只关掉 trait，UIFoundation 的 `TabBar` 留在那里给别的项目用。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Package.swift` | 修改 | AppKitPlus-Release `from: "0.24.1"` → `"0.25.0"`（步骤 1）；`uiFoundationTraits` 去掉 `"TabBar"`（步骤 3，App 不再用它之后） | 0.25.0 才有 `NSTabBar`；UIFoundation 的 `TabBar` 不再有人用 | 1、3 |
| `RuntimeViewerPackages/Package.resolved` | 修改 | AppKitPlus-Release 0.24.1 → 0.25.0（`version` + `revision`），`originHash` 每次改清单后换成新清单的 sha256 | 清单改了，hash 对不上会让下次解析抬高别的 pin | 1、3 |
| `RuntimeViewer-Debug.xcworkspace/…/Package.resolved`、`RuntimeViewer-Distribution.xcworkspace/…/Package.resolved`、`RuntimeViewer.xcworkspace/…/Package.resolved`、`RuntimeViewerCommandLine/Package.resolved` | 修改 | 同一条 pin 抬到 0.25.0，别的不动 | 发版与 Debug 构建解析的是 workspace 自己的锁文件 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/EditorArea/EditorTabBarAdapter.swift` · `EditorTabBarAdapter` | 新增 | 快照 → `NSTabBarItem`；`NSTabBarDelegate` → 三个 `Signal`；关闭被拒时套回快照；`menuProvider` | 把控件胶水放进可测试的 AppUI，与 `EditorJumpBarAdapter` 同形 | 2 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/EditorTabBarAdapterTests.swift` | 新增 | 对真实 `NSTabBar` 测快照、选中、关闭、拖动、菜单、图标 | 这一层今天没有测试 | 2 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/EditorArea/EditorPaneViewController.swift` · `EditorPaneTabBarView` | 修改 | `TabBar` → `NSTabBar` + `EditorTabBarAdapter`；删数据源、委托、`isApplyingSnapshot`、`isHandlingClose`、`closeIcon`、`items`；三个 relay 改为转发适配器的 `Signal`；加报告按下的手势识别器 | 换控件；补上点当前标签取得焦点 | 3 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/EditorArea/EditorPaneViewController.swift` · `EditorPaneViewController.setupBindings(for:)` | 修改 | `backgroundClicked` 合并标签栏的 `pressed` | 同上 | 3 |
| `AGENTS.md` | 修改 | *Dependency floors* 加一句：AppKitPlus-Release `from: "0.25.0"`，第一个有 `NSTabBar` 的版本；0.24.1 的理由保留为历史 | 版本下限每一级都写明原因 | 4 |
| `RuntimeViewerUsingAppKit/AGENTS.md` | 修改 | *Navigator Pages Run Under Their Bars* 的编辑栏条目加一句：标签栏是 AppKitPlus 的 `NSTabBar`，经 `EditorTabBarAdapter` 接到 ViewModel，关闭由栏自己做 | 下一个改标签栏的 agent 要知道这条约定 | 4 |
| `Documentations/Evolutions/README.md` | 修改 | 登记本提案 | 索引 | 4 |

## 架构图

改了什么：

```text
RuntimeViewerUsingAppKit (app target)
  EditorPaneViewController
    EditorPaneTabBarView
-     TabBar (UIFoundation, SystemStyle)  ── dataSource / delegate ──▶ EditorPaneTabBarView
-       isApplyingSnapshot / isHandlingClose guards, closeIcon, items: [TabBarItem]
+     NSTabBar (AppKitPlus 0.25.0)        ── delegate ──▶ EditorTabBarAdapter
+     pressRecognizer ──▶ pressed ──▶ EditorPaneViewModel.Input.backgroundClicked
      closeButton, ScrollPocketView, topPadding, unfocused alpha        (unchanged)

RuntimeViewerAppUI
+ EditorArea/EditorTabBarAdapter
+   apply(TabBarSnapshot) ──▶ NSTabBar.setItems(_:animated:) / selectedItem
+   tabSelected / tabClosed / tabsReordered : Signal<…>
+   menuProvider: (DocumentTab.ID) -> NSMenu?   (filled by the app target)

RuntimeViewerAppCore                                                     (unchanged)
  EditorPaneViewModel.Input { tabSelected, tabClosed, tabsReordered, backgroundClicked, … }
  TabBarSnapshot / TabBarItem

Package.swift
~ AppKitPlus-Release  from: "0.24.1" → "0.25.0"
- uiFoundationTraits: "TabBar"
```

关闭一个标签的流程：

```text
user clicks a tab's close button
└─ NSTabBar._tabBarCloseItemInteractively
   ├─ delegate.canCloseItem / shouldCloseItem        → not implemented: allowed
   ├─ hold the other tabs' widths, pick the neighbour (right, or left when last)
   ├─ removeItem(animated: true)
   ├─ delegate.didCloseItem(item)
   │  └─ EditorTabBarAdapter: isHandlingClose = true
   │     └─ tabClosed(id) ─▶ EditorPaneViewModel ─▶ selectionRouter.trigger(.closeTab(id))
   │        └─ editorArea changes ─▶ output.tabBarSnapshot (inline on the main thread)
   │           └─ adapter.apply(snapshot)            → same items, same selection: no change
   ├─ delegate.didSelectItem(neighbour)
   │  └─ EditorTabBarAdapter: isHandlingClose → ignored (the pane keeps its focus state)
   └─ next run-loop turn: isHandlingClose = false;
      the snapshot still holds `id` (close turned down) → apply(currentSnapshot), the tab comes back
```

## 详细设计

```swift
#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import AppKitPlus
import RuntimeViewerAppCore
import RuntimeViewerArchitectures

/// Puts an editor pane's tabs on AppKitPlus's `NSTabBar`, kept out of the view controller so it
/// can be tested (proposal `appkitplus-tab-bar`).
@MainActor
public final class EditorTabBarAdapter: NSObject {
    public init(tabBar: NSTabBar)

    /// A tab the user selected.
    public var tabSelected: Signal<DocumentTab.ID> { get }

    /// A tab the user closed. The bar has already removed it; a close the router turns down puts it back.
    public var tabClosed: Signal<DocumentTab.ID> { get }

    /// The tabs in the order a drag left them.
    public var tabsReordered: Signal<[DocumentTab.ID]> { get }

    /// The context menu of a tab, asked as the user right-clicks it.
    public var menuProvider: ((DocumentTab.ID) -> NSMenu?)?

    /// Shows `snapshot`: one `NSTabBarItem` per tab, kept for as long as the tab is in the snapshot.
    public func apply(_ snapshot: TabBarSnapshot)
}

extension EditorTabBarAdapter: NSTabBarDelegate {
    public func tabBar(_ tabBar: NSTabBar, didSelectItem item: NSTabBarItem)
    public func tabBar(_ tabBar: NSTabBar, didCloseItem item: NSTabBarItem)
    public func tabBar(_ tabBar: NSTabBar, didMoveItem item: NSTabBarItem, fromIndex: Int, toIndex: Int)
    public func tabBar(_ tabBar: NSTabBar, menuForItem item: NSTabBarItem?, event: NSEvent) -> NSMenu?
}

#endif
```

- **标签项的身份**：`private var itemsByTabID: [DocumentTab.ID: NSTabBarItem]`，`representedObject` 放 `DocumentTab.ID`，委托回调时从它取回 ID；
  另存上一次显示的 `TabBarItem`（`displayedRowsByTabID`），标题或图标没变就不设，免得每次快照都重画。
- **图标**：`.object(kind)` → `RuntimeObjectIcon.icon(for: kind, size: 16)`，`.image(kind)` → `kind.coloredIcon`，`nil` → 无图标
  （`NSTabBarItem` 没有图标时标题居中、不留图标位）。与今天 `iconForItem` 相同。
- **选中**：`apply` 里 `tabBar.selectedItem = orderedItems[snapshot.activeIndex]`（下标越界时设 `nil`）；代码设置不回调，不需要防护。
- **关闭**：不实现 `canCloseItem` / `shouldCloseItem` / `itemToSelectAfterClosingItem`——栏的默认规则就是 `EditorArea.closeTab` 的规则。
  `didCloseItem` 置 `isHandlingClose`、报 `tabClosed`，再 `DispatchQueue.main.async` 清掉标志，并在 `currentSnapshot` 仍含这个 ID 时 `apply(currentSnapshot)`。
  `didSelectItem` 在 `isHandlingClose` 时忽略。
- **拖动**：`didMoveItem` 报 `tabBar.items.compactMap(tabID(of:))`；ViewModel 照旧算出移动。
- **菜单**：`menuForItem` 在 `item` 为 `nil`（空白处）时返回 `nil`，否则交给 `menuProvider`。App 一侧的 `menuProvider` 用现有的
  `commandsProvider` 与 `EditorTabCommand.menuTitle` / `menuImage` 建菜单，菜单项 action 不变。
- **按下即聚焦**：`EditorPaneTabBarView` 加一个 `NSPressGestureRecognizer`（`minimumPressDuration = 0`、`delaysPrimaryMouseButtonEvents = false`、
  委托对任何识别器都允许同时识别），开始时发 `pressed`。`EditorPaneViewController` 把它与 `backgroundClickedRelay` 合并后交给 `Input.backgroundClicked`。
  关栏按钮也在这个视图里：按它先聚焦再关栏，与今天点按钮的效果一样（关栏时焦点本来就会移走）。
- **不变的部分**：`contentStackView`（`.fill` 分布，关栏按钮 23 点宽、间距 4）、28 点行高、`topPadding`、macOS 26 起背后的 `ScrollPocketView`、
  macOS 26 之前的不透明背景、非焦点时整条栏 `alphaValue = 0.55`。

## 替代方案考量

- **`shouldCloseItem` 返回 `false`，由快照把标签移走**：模型是唯一的真相，不需要「关闭被拒时套回快照」那段。否：`NSTabBar` 在委托拒绝时
  不保持其余标签的宽度，连续点关闭按钮的体验（关一个，下一个的关闭按钮正好落到指针下）就没了，而这是换成系统移植版的主要收益之一。
- **直接在 `EditorPaneTabBarView` 里做委托，不抽适配器**：改动最少。否：这一层今天没有测试，App target 里的私有类型也测不了；AppUI 已有
  `EditorJumpBarAdapter` 这个先例。
- **同时把 ViewModel 的输入改成 `tabMoved(tabID, toIndex)`**：去掉 `movedTab(from:to:)` 的反推。否（本次）：要动 AppCore 与它的测试，和换控件无关，列为非目标。
- **改用 `NSTabBarController` / `NSTab`**：AppKitPlus 自带一套标签模型与内容切换。否：RV 的标签带路由、历史与跨栏规则，内容由每栏的
  `ContentCoordinator` 切换，交给另一套模型只会多一层同步。
- **给 `NSTabBar` 子类化、覆写 `mouseDown(with:)` 来报告按下**：否：头文件写明覆写鼠标方法的子类会退回旧的 tracking loop，macOS 27 上变成按下即选中。

## 影响

### 用户可见变化

- 标签栏外观基本不变（同为系统窗口标签栏的样子，轨道位置相同），细节改为系统原版：关闭按钮在指针移入时淡入淡出、新标签从零宽长出、
  其余标签弹簧滑动。
- 关掉一个标签后，其余标签保持宽度直到指针离开标签栏，可以原地连续关。
- macOS 27 上点击在松开鼠标时才选中标签、⌘-点击不选中；macOS 26 及更早在按下时选中——都照各系统的窗口标签栏。
- 标签进入键盘焦点循环（开了系统的键盘导航时 Tab 能走到标签，空格选中）；VoiceOver 把标签栏读成「tab bar, N tabs」，每个标签是可按的单选按钮。
- 中键点击标签可关闭它。
- 标签多到放不下时，两端折成一叠窄条、点一叠翻一页，当前标签始终完整可见（今天的 `TabBar` 也有堆叠，行为改为系统原版）。
- 没有被移除的操作：点击选中、关闭按钮、拖动排序、右键菜单（Close Tab / Close Other Tabs / Close Tabs to the Right 与对象命令）、关栏按钮都在。

### 可发现性

无新入口，行为跟系统窗口标签栏一致，用户已经熟悉。

### 数据与配置兼容

无持久化改动：标签与布局本来就不跨启动保存。

### 平台与最低版本

最低系统版本不变（macOS 15）。AppKitPlus 0.25.0 的最低版本是 macOS 14，低于 RV 的。macOS 15 上 `NSTabBar` 画旧设计（标签铺满整条栏、未选中的有底色），
与今天 macOS 15 上不透明的标签栏背景一致；macOS 26 起是 Liquid Glass 设计。iOS 与 visionOS 只随 AppKitPlus-Release 抬版本（UIKitPlus 同包发布），界面不变。

### 发布

无新权限或 entitlement。AppKitPlus-Release 是二进制包，0.25.0 的 xcframework 照常随 App 签名与公证；Distribution workspace 的锁文件同批更新，
发版前照 `AGENTS.md` 的规定用 Distribution workspace 编一次。

## 落地步骤

1. ✅ **抬 AppKitPlus** —— 改动地图第 1–3 行的版本部分
   - 行为：`packagesResolveAppKitPlusRelease0_25_0`（每份锁文件只有这一条 pin 变化）
   - 行为：包级 `swift build --build-tests` 与 App 编译都通过（0.25.0 的破坏性变更不碰 RV）
2. ✅ **`EditorTabBarAdapter` 与测试** —— 第 4–5 行
   - 行为：`applyingSnapshotShowsOneItemPerTabInOrder`
   - 行为：`applyingSnapshotSelectsTheActiveTab`
   - 行为：`reapplyingSnapshotKeepsEachTabsItem`（同一 ID 沿用同一个 `NSTabBarItem`，改标题原地生效）
   - 行为：`tabLeavingTheSnapshotLosesItsItem`
   - 行为：`applyingSnapshotReportsNoSelection`
   - 行为：`userSelectionReportsTheTab`
   - 行为：`userCloseReportsTheTabAndNotTheNeighbourSelection`
   - 行为：`closeTheRouterTurnsDownPutsTheTabBack`
   - 行为：`dragReportsTheNewOrder`
   - 行为：`rightClickAsksTheMenuProviderForThatTab`、`rightClickOffTheTabsShowsNoMenu`
   - 行为：`objectAndImageTabsShowTheirIcons`、`emptyTabShowsNoIcon`
   - 测试按 `EditorJumpBarTests` 的做法直接调委托方法模拟用户操作；关闭照 `NSTabBar` 的顺序先 `removeItem`、再 `didCloseItem`、再 `didSelectItem`。
3. ✅ **`EditorPaneTabBarView` 换上 `NSTabBar`，关掉 UIFoundation 的 `TabBar` trait** —— 第 6–7 行与第 1–2 行的 trait 部分
   - 行为：App 编译通过（`RuntimeViewer macOS`，Debug-arm64e），全仓不再引用 UIFoundation 的 `TabBar`
   - 行为（手工）：点标签切换、关闭按钮关标签并保持宽度、拖动排序、右键菜单四类命令、关栏按钮、非焦点栏变淡、macOS 26 起栏背后的模糊、
     点未聚焦栏的当前标签让它取得焦点、在未聚焦栏里关标签不夺焦点
4. ✅ **文档** —— 第 8–10 行
   - 行为：根 `AGENTS.md` 与 `RuntimeViewerUsingAppKit/AGENTS.md` 写明新的约定；提案落地时取号

验证：包级 `swift build --build-tests` 与 `swift test --filter EditorTabBarAdapterTests`、`EditorPaneViewModelTests`；App 走 Tuist workspace 或
`RunScript.sh --no-launch` 编译。界面上的手工核对要启动 App 点击，由用户来做（用户的 RuntimeViewer 开着时不另起一个）。

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章** —— 有「从 API 签名看不出来的调用方契约」就写使用指南；有「下次维护会踩、
  代码本身看不出来的决策」就写实现说明。写了就登记到头部的「配套文档」。判据见全局 agent 指令
  的「三类文档的分工」。
- **有没有引入新术语** —— 有就同批次登记进术语表（项目级 `Documentations/Glossary.md`，
  跨项目通用的登记到全局术语表）。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-11-29 | Created as Draft | 用户要求编辑栏的标签栏改用 AppKitPlus 新发布的 `NSTabBar`，不再用 UIFoundation 的 `TabBar`。按轻量档写提案 |
| 2026-11-29 | 关闭交给 `NSTabBar` 自己做，委托拒绝不走 | 只有栏自己关闭时才保持其余标签的宽度；关闭规则与 `EditorArea.closeTab` 相同，被路由拒绝的关闭在下一轮 run loop 套回快照 |
| 2026-11-29 | 胶水抽成 AppUI 的 `EditorTabBarAdapter`，ViewModel 输入不变 | 可以对真实控件写测试，与 `EditorJumpBarAdapter` 同形；改输入与换控件无关，列为非目标 |
| 2026-11-29 | 加按下即聚焦的手势识别器 | `NSTabBar` 点已选中的标签不回调、macOS 27 上还延迟鼠标事件，不补的话点未聚焦栏的当前标签不再让它取得焦点 |
| 2026-11-29 | Accepted | 用户批准，开始实现；功能分支 `feature/appkitplus-tab-bar` |
| 2026-11-29 | 功能分支从提案提交切出，不从 `next` 的最新头切 | 提交提案后，另一个会话在本地 `next` 上叠了一个未推送的提交；从提案提交切出，推送功能分支时不会把它一起推出去 |
| 2026-11-29 | 包级构建与测试用本地依赖模式，App 用 `RuntimeViewer-Local.xcworkspace` | `next` 钉的 MachOSwiftSection 需要比锁文件更新的 MachOKitExtensions，按锁文件编不过（与本提案无关）；包级本地模式改写的锁文件每次都还原 |
| 2026-11-29 | 适配器测试做了变异检查 | 去掉「忽略关闭后的邻居选中」与「被拒时套回快照」后，对应的两个测试变红，还原后全部通过 |
| 2026-11-29 | 文档判断 | 不写使用指南与实现说明：调用约定（关闭由栏自己做、按下即聚焦）写进了 `RuntimeViewerUsingAppKit/AGENTS.md` 与两个类型的文档注释；没有新术语；`Documentations/README.md` 的提案总数落地取号时再改 |
| 2026-11-29 | 实现完成，待用户看过后收尾 | 包级：适配器、编辑栏 ViewModel、路由与三项边界检查共 76 个测试通过；App（Debug，Local workspace）编译通过。第 3 步的手工核对（点击、关闭保持宽度、拖动、右键菜单、点当前标签聚焦）由用户在 App 里做 |
| 2026-11-30 | Implemented，编号 0118 | 用户要求收尾，与同一批收尾的 0116、0117、0119 一起推进 `next`。第 3 步的手工核对（点击、关闭保持宽度、拖动、右键菜单、点当前标签聚焦）交给用户在 App 里做。配套文档与术语的判断见「文档判断」一行：不写使用指南与实现说明，没有新术语；提案总数已在 `Documentations/README.md` 更新。 |
