# 0141 - 换用 UIFoundation 0.56.0 里的共享控件，删掉本仓库的重复实现

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-22
- **最后更新**: 2026-12-23
- **所属愿景**: 无
- **关联提案**: [`0024`](0024-layer-backed-view-controller-adoption.md)；UIFoundation [`0054`](https://github.com/Mx-Iris/UIFoundation/blob/main/Documentations/Evolutions/0054-reusable-appkit-widgets-and-scroll-pocket-layout.md)（这些控件上移的那一侧）
- **实现分支 / PR**: `feature/uifoundation-shared-widgets`（已合入 `next`）
- **配套文档**: 无 —— 契约写在三份 `AGENTS.md` 里；读不出来的设置文件怎么处理见 [`Troubleshooting`](../Wiki/Troubleshooting.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

本仓库有 24 个文件、约 2600 行通用 AppKit 控件与工具，已经整理进公开库 UIFoundation 并随 `0.56.0` 发布，两边现在各有一份。
这次把依赖升到 `0.56.2`，调用点改用库里的版本，删掉本仓库的副本和库里已有的测试。
界面布局不变；用户能感到的是侧栏过滤的两处修正，以及设置文件被外部改动或改坏时的处理。iOS 与 visionOS 只跟着依赖改名，不换控件。

## 动机

- **同一处修复要改两遍。** 上移之后库里的版本已经往前走：过滤状态恢复、滚动位置收进合法范围、加载按钮恢复原先的可用状态都只改在库里。本仓库的副本还是旧行为，而且没有任何机制提醒两边不一致。
- **全新检出的 iOS 版很可能已经编不过**（按头文件推断）。开源工作区的锁文件不受版本管理，每次取最新版本；AppKitPlus `0.29.0` 把 UIKitPlus 的类型从 `NS` 前缀改成了 `UI` 前缀，而 `NSIconRuntimeObjectIconRenderer.swift` 仍写 `NSIcon`。清单只写了下限 `0.26.0`，挡不住。
- **下一批迁移以它为前提。** 窗口外壳库 IDEKit 要求 UIFoundation `0.56.0` 与 AppKitPlus `0.28.0` 以上，依赖不升就接不进来。

## 前期调研

### 现状

- 重复文件在 `RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/`（22 个）与 `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/App/`（2 个），逐个见改动地图。
- `RuntimeViewerUI.swift` 已经 `@_exported import UIFoundation` 与 `UIFoundationToolbox`，所以调用点换名字就行，不用加 `import`。
- 官方工作区锁在 UIFoundation `0.53.1`、AppKitPlus `0.26.0`、FrameworkToolbox `0.21.0`。UIFoundation `0.56.0` 自己要求 AppKitPlus `0.24.0` 以上，本仓库的锁定版本都满足，不会连带抬别的依赖。
- 本仓库开着 UIFoundation 的 `AppleInternal` 与 `AppKitPlus` 两个 trait，要换的类型都在这两个 trait 之内。

### 新旧两份的差别

去掉注释后逐个对比。没列出的只有平台守卫、换行和尾逗号的差别，以及展开状态自动保存的两处边角：同一轮主队列里树重建之后又展开的，新版会存下来；待写期间换了自动保存名的，新版放弃这次写入。应用里没有会走到这两处的路径。

| 类型 | 库里的不同之处 | 对本仓库的影响 |
|---|---|---|
| `StatefulOutlineView` | 过滤前什么都没展开时，结束过滤也会收起；恢复还没跑完又开始过滤时，照常展开新的过滤结果，并保留最初的展开状态；关闭行高估算改成运行时查找私有方法，且只在 `AppleInternal` 下编译 | 前两条是用户可见的修正；第三条见「风险」 |
| `NavigatorScrollViewLayout` | 新增 `invalidate()` 与析构时解除注册；滚动补偿后把位置收进合法范围；把滚动视图的 `automaticallyAdjustsContentInsets` 显式设为 `true` | 内容不满一屏时不会停在越界位置 |
| `LineNumberRulerView`（原 `ContentLineNumberRulerView`） | 认 CR、CRLF 与段落分隔符；换滚动视图时重新监听；跳过可见区以上的行 | 接口文本只用 LF，行号不变 |
| `LoadingButton` | 去掉 SnapKit；加载结束恢复加载前的 `isEnabled`，不再一律设成可用 | 唯一的使用处（特化面板的 Choose Type…）从不单独设 `isEnabled`，行为不变 |
| `ToolbarScrollPocketContainerView` | 去掉 SnapKit，约束等价 | 无 |
| `ScrollPocketBarView`、`ScrollPocketFilterControlBar`（原 `NavigatorFilterControlBar`） | 改成 `open` | 无 |
| `EventMonitor` | 新增 `invalidate()` | 无 |
| `ChoiceFilterControlBarItem` | 菜单项下标越界时忽略 | 无 |
| `NSToolbarItemViewerOverflowFix` | 重复安装时跳过 | 无 |
| `Divider`（替代 `HorizontalSeparatorView`） | 多一个默认为横向的 `orientation`；同样不报固有宽度 | 无 |
| `scrollableNavigationListTableView` | 多一个默认 80 的 `minimumHeight` 参数 | 无 |

### 验证过什么

- **展开状态不会丢。** 两边都用 `NSOutlineView Items <name>` 这个 `UserDefaults` 键，值都是 `[String]`。
- **新旧同名类型能共存。** 用开源工作区编译过一次：解析到 UIFoundation `0.56.0` 与 AppKitPlus `0.30.0`，本仓库的副本原样保留，macOS 版编译通过、没有歧义报错。只有同时直接 `import` 两个模块、又用到重名类型的文件会报歧义，全仓库只有一个测试文件是这样，去掉多余的 `import UIFoundation` 即可。所以升级依赖可以单独成一步，不必与替换绑在同一个提交里。
- **AppKitPlus `0.27.0`–`0.30.0` 的破坏性变更**：删掉两个版本号常量、`imageDynamicRange` 的取值规则，本仓库都没用到；`NS` → `UI` 改名只影响 UIKitPlus，即上面那一个文件。改名后的 `UIIcon`、`UIIconColor`、`UIGeneratedIconSpecification` 在 `0.30.0` 的 iOS 头文件里核对过。
- **库里已有对应测试。** 本仓库这批类型的测试，在库里都有对应的套件；例外是一个测骨架占位视图的用例，它只是碰巧写在 `StackedHeightSharingTests.swift` 里，测的不是要删的类型。

## 提议方案

分五步，每一步都能单独编译、单独验收：

1. **先只升依赖。** UIFoundation 下限改为 `0.56.2`、AppKitPlus 改为 `0.30.0`，锁文件跟上，iOS 的图标代码改用新名字。本仓库的副本此时还在，出了问题就能确定是依赖带来的。
2. **换掉工具与小控件。**
3. **换掉大纲视图与滚动布局。** 侧栏、Find、Report 与编辑区都压在这一步上，所以单独做。
4. **清理测试。** 第 2、3 步先让本仓库现有的测试原样跑在库的实现上，证明替换没有改变行为；全部通过之后，这一步才删掉与库重复的套件。
5. **Tuist 与收尾。**

规则：

- **改名跟着库走**，不在本仓库留 `typealias`。留了别名，两套名字会一直并存。
- **扩展方法改经 `.box`**：`event.isReturnKeyPress` 写成 `event.box.isReturnKeyPress`，外观的三个属性同理。
- **只属于本仓库的那一点留下**：`makeForStackedNavigatorLayout()`（macOS 26 以前才画的那条线）改成 `Divider` 的扩展，五个使用处写法不变，只换类型名。
- **注释里的契约不能跟着文件一起丢。** 删文件之前，确认 `AGENTS.md` 引用的每条「看着能删其实不能删」的说明，在库里的文档注释或 `StatefulOutlineView.md`、`ScrollPockets.md` 里仍有；缺的补到库里，不留在本仓库。
- **行高估算的测试留在本仓库。** 库里那段代码只在 `AppleInternal` trait 打开时编译，trait 在哪份清单里漏掉都不会报错，只会让侧栏的行重新叠在一起。`StatefulOutlineViewRowGeometryTests` 能抓住这种漏配，库自己的测试抓不住。

### 风险

- **trait 在某种构建里丢失。** 官方工作区、开源工作区、Tuist 各有自己的清单。前两种由保留的行高测试看住；Tuist 由第 5 步的编译加检查确认编译参数里有 `-DAppleInternal`。
- **控件从源码变成第三方依赖。** 调试时这些类按优化编译，断点与变量查看不如以前；需要时用 `./RunScript.sh --unoptimized-dependencies`。

### 没问就定的假设

- AppKitPlus 直接升到当前最新的 `0.30.0`，不停在刚好够用的 `0.29.0`：开源构建已经在用它，两种工作区保持同一版本更好查问题。

### 非目标

- **`HUDView`**：`UIFoundation.SystemHUD` 与它外观不同，换了用户会看出来；要换应单独定外观。
- **`FloatingPlatterView`、`CenteringClipView`**：`NSEffectView`、`NSCanvasClipView` 能做到类似效果，但不是同一份实现，画布的缩放与居中要重新调。
- **`NSView+BackgroundColor`、`BaseNavigationController`、`Then`**：前两个是本仓库自己的几行配置；`Then` 在库里不对外公开。
- **标题栏、活动胶囊、标签栏、跳转栏等窗口外壳**：属于 IDEKit，另写提案。
- **源码编辑器桥接**：SourceEditorExtensions 目前只支持 Apple 芯片的 Mac，等它支持 iOS 后另写提案。
- **`WordCloudLayout` / `WordCloudView`、`TabStripView`**：库里没有收。

## 改动地图

`UI/` 指 `RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/`，`App/` 指 `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/`，`Tests/` 指 `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/`。

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Package.swift` | 修改 | UIFoundation `from: "0.56.2"`，AppKitPlus-Release `from: "0.30.0"` | 共享控件从 `0.56.0` 起才有，iOS 从 `0.56.1` 起才编得过，滚到底的列表切标签后停在原处从 `0.56.2` 起；UIKitPlus 改名从 `0.29.0` 起 | 1 |
| Debug、Distribution 工作区与 `RuntimeViewerPackages`、`RuntimeViewerCommandLine` 的 `Package.resolved` | 修改 | 只改这两个依赖的版本，后两份同时更新 `originHash` | 发版按锁文件解析；不顺带抬别的依赖 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/RuntimeObject/NSIconRuntimeObjectIconRenderer.swift` | 修改 | 非 macOS 分支加三个 `private typealias`，指向 `UI` 前缀的类型 | UIKitPlus 改名；绘制代码两边共用，不拆两份 | 1 |
| `AGENTS.md`「Dependency floors」「Settings Integration」 | 修改 | 两个下限及理由；设置存储暂停保存的契约 | 下限的原因写在那里 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettings/Settings.swift` · `keepUnreadableSettingsFile()`、`flushSynchronously()` | 修改 | 移走坏文件后恢复保存；退出时遇到坏文件先移走再存 | 新版设置存储遇到读不懂的文件就暂停保存 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettingsUI/SettingsWindowController.swift` | 修改 | 页面列表抽成 `pages()`，每页指定图标颜色 | 新版库的默认颜色变了 | 1 |
| `RuntimeViewerPackages/Tests/` 的 `SettingsUnreadableFileTests.swift`、`SettingsWindowPagesTests.swift` | 修改、新增 | 看住上面两行 | 审查发现 | 1 |
| `UI/EventMonitor.swift` | 删除 | 由 `EventMonitor` 替代，`App/Content/ContentTextViewController.swift` 不用改 | 同名同用法 | 2 |
| `UI/DeviceGlyph.swift` | 删除 | `RuntimeEngineIconProvider.swift` 不用改 | 同名同用法 | 2 |
| `UI/StackedHeightSharing.swift` | 删除 | `App/Inspector/InspectorReferencesViewController.swift` 不用改 | 同名同用法 | 2 |
| `UI/SelfSizingScrollView.swift` · `SelfSizingScrollView`、`SelfSizingTableView` | 删除 | 使用处不用改 | 库里一直有同名类型，这份是旧副本 | 2 |
| `UI/NavigationListTableView.swift` · `scrollableNavigationListTableView()` | 删除 | 5 个 `App/Inspector/Inspector*ViewController.swift` 不用改 | 参数有默认值 | 2 |
| `UI/TagButton.swift`、`UI/LoadingButton.swift`、`UI/ChoiceFilterControlBarItem.swift` | 删除 | `RuntimeObjectCellView`、`SpecializationViewController`、`SidebarRuntimeObjectViewController` 不用改 | 同名同用法 | 2 |
| `UI/CheckboxButton+Title.swift` | 删除 | `ImageGenerationOptionsViewController`、`BatchExportingImageSelectionViewController` 不用改 | 库里 `CheckboxButton` 就是 `SwitchButton`，构造器同签名 | 2 |
| `UI/FrameTimingSummary.swift`、`UI/ScrollViewScrollingBenchmark.swift` | 删除 | `App/App/SidebarScrollingBenchmarkController.swift` 不用改 | 同名同用法 | 2 |
| `UI/ContentLineNumberRulerView.swift` → `LineNumberRulerView` | 删除 | `App/Content/ContentTextViewController.swift` 换名字 | 库里去掉了业务前缀 | 2 |
| `UI/ApplicationIconMask.swift` → `NSImage.box.applyingApplicationIconMask()` | 删除 | `App/Attach Process/RemoteProcessItemSource.swift` 换写法 | 库里是扩展方法 | 2 |
| `UI/NSEvent+ListKeys.swift` → `NSEvent.box` | 删除 | `SidebarRootViewController`、`SidebarRootBookmarkViewController`、`SidebarRuntimeObjectBookmarkViewController` 加 `.box` | 库里的扩展都在 `.box` 下 | 2 |
| `UI/NSAppearance+Vibrancy.swift` → `NSAppearance.box` | 删除 | `ActivityProgressRing`、`TitleActivityIndicatorView`、`TitleToolbarItem`、`ToolbarActivityView` 加 `.box` | 同上 | 2 |
| `App/App/NSToolbarItemViewerOverflowFix.swift`、`App/App/SystemAutoFillMenuSuppression.swift` | 删除 | `AppDelegate.swift` 只在 `SystemAutoFillMenuSuppression.install()` 前补上为什么要早于主菜单的说明 | 同名同用法；原来的说明随文件删了 | 2 |
| `UI/StatefulOutlineView.swift` | 删除 | `SidebarRootViewController`、`SidebarRuntimeObjectViewController`、`FindViewController`、`ReportViewController`、`BatchExportingImageSelectionViewController`、`SidebarScrollingBenchmarkController` 不用改 | 同名同用法 | 3 |
| `UI/NavigatorScrollViewLayout.swift`、`UI/ScrollPocketBarView.swift`、`UI/FloatingBarSafeAreaLayout.swift`、`UI/ToolbarScrollPocketContainerView.swift` | 删除 | `TabViewController`、`FindViewController`、`ReportViewController`、两个侧栏控制器、`EditorAreaViewController` 不用改 | 同名同用法 | 3 |
| `UI/NavigatorFilterControlBar.swift` → `ScrollPocketFilterControlBar` | 删除 | `FindViewController`、`ReportViewController`、`SidebarRootViewController`、`SidebarRuntimeObjectViewController` 换名字 | 库里改了名 | 3 |
| `UI/HorizontalSeparatorView.swift` → `Divider` | 删除 | `FindViewController`、`ReportViewController`、`SidebarRootViewController`、`SidebarRuntimeObjectViewController`、`SidebarRuntimeObjectScopeViewController` 换名字 | 库里的 `Divider` 带上了同一处修复 | 3 |
| `UI/Divider+StackedNavigatorLayout.swift` · `Divider.makeForStackedNavigatorLayout()` | 新增 | 原来那个工厂方法，注释一并搬过来 | 只有本仓库的页面用，库里没收 | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Reports/ReportTreeBuilder.swift` | 修改 | 一句注释 | 提到的计数器搬到库里了 | 3 |
| `Tests/TabSwitcherBarSafeAreaTests.swift` | 修改 | 加「列表滚到底、切走标签再切回」 | 库的滚动布局会把位置收进合法范围，确认切标签不受影响 | 3 |
| `Documentations/Wiki/Troubleshooting.md` | 修改 | 加一条：运行中设置文件被改坏会怎样 | 手册要跟上设置文件的新行为 | 1 |
| `UI/StatefulOutlineView+FirstShownItems.swift` · `expandFirstShownItems(_:)` | 新增 | `ReportViewController` 展开第一次出现的行时用它；`Tests/ReportOutlineBindingTests.swift` 加一条用例 | 库的过滤恢复会把刚展开的新行收起 | 3 |
| `RuntimeViewerUsingAppKit/AGENTS.md`、`RuntimeViewerPackages/Sources/AGENTS.md`、根 `AGENTS.md`、`Documentations/Glossary.md` | 修改 | 换类型名与所在库；「看着能删其实不能删」一段改为指向库里的文档 | 规则引用了这些类型 | 2、3 |
| `Tests/` 下 14 个套件：`StatefulOutlineView` 的 `ExpandItems`、`Reveal`、`Filtering`、`Autosave`、`CellReuse`，以及 `NavigatorScrollViewLayout`、`ToolbarScrollPocketContainerView`、`TagButtonHitTesting`、`ChoiceFilterControlBarItem`、`ListKeyPress`、`ApplicationIconMask`、`DeviceGlyph`、`StackedHeightSharing`、`FrameTimingSummary` | 删除 | 先在库的实现上跑通，再删 | 库里已有对应测试 | 4 |
| `Tests/SkeletonPlaceholderHeightTests.swift` | 新增 | 从 `StackedHeightSharingTests.swift` 里搬出来，内容不变 | 它测的是本仓库的骨架占位视图 | 4 |
| `Tests/HorizontalSeparatorViewTests.swift` → `Tests/StackedNavigatorDividerTests.swift` | 修改 | 改用 `Divider`，补一条「macOS 26 起不画这条线」 | 看住侧栏被分隔线锁死的老问题 | 3 |
| `Tests/StatefulOutlineViewRowGeometryTests.swift`、`TabSwitcherBarSafeAreaTests.swift` 与其余用到这些类型的套件 | 不变 | 只在编译需要时换名字 | 测的是本仓库的配置与装配 | 2、3 |
| `Tuist/Package.swift`、`Tuist.swift` | 视检查结果 | 只在 `./TuistScript.sh check` 报差异时改 | 两边描述要一致 | 5 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记本提案 | 索引 | 5 |

## 架构图

### 类型从哪里来

```text
RuntimeViewerUsingAppKit (app)
└── RuntimeViewerApplication ──▶ RuntimeViewerUI ──@_exported──▶ UIFoundation 0.53.1 -> 0.56.2

RuntimeViewerUI/AppKit/                          UIFoundation 0.56.2
- StatefulOutlineView                       ──▶  UIFoundationAppKit        StatefulOutlineView
- ContentLineNumberRulerView                ──▶    "                       LineNumberRulerView
- HorizontalSeparatorView                   ──▶    "                       Divider
- FloatingBarSafeAreaLayout, LoadingButton,
  TagButton, ChoiceFilterControlBarItem,
  EventMonitor, DeviceGlyph, SelfSizing*,
  FrameTimingSummary,
  ScrollViewScrollingBenchmark              ──▶    "                       (same names)
- StackedHeightSharing                      ──▶  UIFoundationUtilities     StackedHeightSharing
- NSEvent+ListKeys, NSAppearance+Vibrancy,
  ApplicationIconMask                       ──▶  UIFoundationToolbox       .box extensions
- NavigatorScrollViewLayout,
  ScrollPocketBarView,
  ToolbarScrollPocketContainerView          ──▶  UIFoundationAppleInternal (same names)
- NavigatorFilterControlBar                 ──▶    "                       ScrollPocketFilterControlBar
+ Divider+StackedNavigatorLayout                 (stays here: pages before macOS 26 only)
  HUDView, FloatingPlatterView, CenteringClipView, WordCloud*, title and toolbar views: unchanged

App/App/
- NSToolbarItemViewerOverflowFix,
  SystemAutoFillMenuSuppression             ──▶  UIFoundationAppleInternal (same names)
```

### 第 2、3 步怎样证明行为没变

```text
step 1   existing suites ──▶ RuntimeViewerUI copies      (baseline on the new dependencies)
step 2-3 existing suites ──▶ UIFoundation types          (same assertions, new implementation)
step 4   existing suites ──▶ deleted where UIFoundation has its own
         kept: RowGeometry (trait guard), StackedNavigatorDivider, TabSwitcherBarSafeArea, outline bindings
```

## 界面原型图

无。控件的位置、尺寸与层级都不变，只换实现的来源。

## 详细设计

### 留在本仓库的工厂方法

```swift
// RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/Divider+StackedNavigatorLayout.swift
#if os(macOS)

import AppKit
import UIFoundation

extension Divider {
    /// A line between a navigator page's list and the bars above or below it, which the page draws in its
    /// stacked layout, before macOS 26 only. `nil` from macOS 26, where the list runs under the bars.
    public static func makeForStackedNavigatorLayout() -> Divider? {
        if #available(macOS 26.0, *) {
            nil
        } else {
            Divider()
        }
    }
}

#endif
```

### iOS 图标代码的改名

```swift
// NSIconRuntimeObjectIconRenderer.swift
#if os(macOS)
import AppKit
import AppKitPlus
#else
import UIKit
import UIKitPlus

private typealias NSIcon = UIIcon
private typealias NSIconColor = UIIconColor
private typealias NSGeneratedIconSpecification = UIGeneratedIconSpecification
#endif
```

绘制代码两个平台共用，用文件内的别名比把每处调用拆成两个分支更不容易写岔。别名是 `private`，但它指向的类型是公开的，所以 `extension NSIconColor` 与其中的构造器不用改访问级别（用最小例子编译核对过）。

### 换写法的调用点

```swift
// before                                             // after
event.isReturnKeyPress                                event.box.isReturnKeyPress
appearance.nonVibrantVariant                          appearance.box.nonVibrantVariant
appearance.vibrancyCompositingFilter                  appearance.box.vibrancyCompositingFilter
ApplicationIconMask.applied(to: icon)                 icon.box.applyingApplicationIconMask()
ContentLineNumberRulerView(...)                       LineNumberRulerView(...)
NavigatorFilterControlBar()                           ScrollPocketFilterControlBar()
HorizontalSeparatorView()                             Divider()
HorizontalSeparatorView.makeForStackedNavigatorLayout()   Divider.makeForStackedNavigatorLayout()
```

## 影响

### 用户可见变化

- 侧栏过滤前没有展开任何行时，清空过滤词后列表恢复成全部收起，不再停在全部展开。
- 刚清空过滤词又马上输入时，新的过滤结果照常全部展开；再清空后恢复最初的展开状态。
- 设置文件读不出来时，坏文件照旧改名留底；改名失败的先不保存，退出时再试一次，以免盖掉唯一的一份。
- 应用运行时设置文件被改成读不懂的内容，会停止自动保存；退出时坏文件改名留底，再存下内存里的设置。以前是直接盖掉。
- 应用运行时设置文件被别处改了，会读回来生效。两个实例共用一份设置文件时（只有 Debug 与 Debug-arm64e 会这样），本实例一秒内还没写下的修改让位给对方存下的内容。
- 其余界面、快捷键与菜单不变。设置窗口的搜索框要页面声明了可搜索内容才出现，本仓库没有声明；侧栏图标在新版库里默认改用强调色，这里给每页指定原来的颜色，外观不变。

设置文件的三条来自 UIFoundation `0.53.1` 到 `0.56.2` 之间对设置存储的改动。前两条由新旧代码对比得出，第 3 步的测试在旧实现上复现过。

### 可发现性

没有新功能，不需要引导。

### 数据与配置兼容

侧栏展开状态的存储键与格式不变，已有记录照常读取。

### 平台与最低版本

最低系统版本不变。macOS 换控件；iOS 与 visionOS 只改图标类型的名字，画出来的图标不变。

## 落地步骤

前提：开源构建对 CocoaCoordinator `0.6.0` 的适配先合进 `next`，否则第 1 步的开源工作区编不过。

1. （已完成）**升级 UIFoundation 与 AppKitPlus，iOS 跟上改名** —— 改动地图里步骤 1 的四行
   - 依赖：无
   - 行为：macOS 版在两个新版本上编译通过；iOS 版用新名字画出与原来相同的图标；锁文件里只有这两个依赖变了版本
   - 验收：远端编译 Debug 工作区的 `RuntimeViewer macOS` 与 `RuntimeViewer iOS`、开源工作区的 `RuntimeViewer macOS`，再跑 `RuntimeViewerAppUITests`、`RuntimeViewerSettingsTests` 与 `RuntimeViewerPackages` 其余四个快的测试目标（`Architectures`、`HelperClient`、`DeviceInjection`、`SimulatorInstaller`）→ 三次编译与测试的退出码都是 0；`git diff` 里锁文件只动两个 pin
   - 证据：开源工作区 macOS（`7219210f`）、官方 Debug 工作区 iOS 模拟器（`5739ac85`，UIFoundation `0.56.1`）编译退出码都是 0；官方 macOS 与第 2、3 步一起编，见 C1。锁文件只有这两个依赖变了版本。界面测试与第 2、3 步同一次跑，见步骤 3。`RuntimeViewerSettingsTests` 在 `ac6197c2` 上 115 个里失败 1 个（读不出来的设置文件），修复后（`13a90a38`）全部通过；其余四个目标 118 个全部通过。
2. （已完成）**换掉工具与小控件** —— 步骤 2 的各行
   - 依赖：步骤 1
   - 行为：列表里按回车与删除照常触发；标签按钮不可点时点击落到所在的行；按钮加载结束后恢复原来的可用状态；设备图标、应用图标遮罩、行号与原来一致
   - 验收：远端跑 `RuntimeViewerAppUITests`，其中 `TagButtonHitTesting`、`ChoiceFilterControlBarItem`、`ListKeyPress`、`ApplicationIconMask`、`DeviceGlyph`、`StackedHeightSharing`、`FrameTimingSummary` 除换名字外不改断言 → 退出码 0；`grep` 本仓库源码找不到被删类型的声明
   - 证据：列出的 7 个套件全部通过，断言未改，只去掉一条依赖库内部函数的用例；`git grep` 找不到被删类型的声明。同一次运行见步骤 3。
3. （已完成）**换掉大纲视图与滚动布局** —— 步骤 3 的各行
   - 依赖：步骤 1
   - 行为：过滤前全部收起时，结束过滤后仍全部收起；刚清空又过滤时新结果照常展开，再清空后恢复最初的展开状态；定位到的行不会停在浮动标题或过滤栏底下；滚到底的列表切走标签再切回来，停在原处；窄侧栏里的分隔线不会锁死分栏；行高不一致时行不重叠
   - 验收：新增「过滤前全部收起」与「恢复未完成又过滤」两条测试，先在旧实现上跑出失败，再在库的实现上通过；新增「滚到底再切标签」一条；其余 `StatefulOutlineView*`、`NavigatorScrollViewLayout`、`ToolbarScrollPocketContainerView`、`TabSwitcherBarSafeArea` 不改断言 → 退出码 0
   - 证据：旧实现（`5d80170b`）上两条新测试失败（`expandedNodes.isEmpty`、`nodesCollapsedInTheSecondFilter.isEmpty`），换成库的实现（`67220480`）后通过。`RuntimeViewerAppUITests` 414 个全部跑到、413 个通过；失败的是 `TitleActivityIndicatorTests` 悬停副标题那条，`next` 上同样失败，与本提案无关。「滚到底再切标签」在 UIFoundation `0.56.1` 上失败（`4264` 变成 `4184`），换到 `0.56.2` 后通过。

C1. （已完成）**检查点：侧栏、Find、Report 与编辑区照常显示和滚动** —— 依赖：步骤 2、3
   - 验收：远端编译官方工作区的 Debug 配置 → 退出码 0；要你看：侧栏过滤后清空、拖动侧栏宽度、滚动时顶部与底部的渐隐、标签与行号、列表滚到底后切走标签再切回来
   - 证据：官方 Debug 工作区的 `RuntimeViewer macOS`（`794b36a9`）编译退出码 0。用户在常驻检出里拿到成品后确认收尾；agent 没有在 App 里看过。

4. （已完成）**清理与库重复的测试** —— 步骤 4 的两行
   - 依赖：检查点 C1
   - 行为：骨架占位视图的高度用例仍在本仓库运行；行高估算与分隔线的用例仍在本仓库运行
   - 验收：删除前逐个套件列出库里对应的用例，没有对应的先补进库或留下；删除后远端跑 `RuntimeViewerAppCoreTests` 与 `RuntimeViewerAppUITests` → 退出码 0
   - 证据：14 个套件逐条对过，库里都有对应用例，有三处不在同名文件里：`TagButton` 的命中测试在 `BasicAppKitWidgetsTests`，分隔线停在滚动条前的行为在 `ScrollPocketTests`，大纲视图先把按键交给处理函数的用例在 `StatefulOutlineViewFilteringTests`。删除后（`ac6197c2`）`RuntimeViewerAppUITests` 332 个全部跑到、331 个通过，失败的仍是步骤 3 那一条；`RuntimeViewerAppCoreTests` 1335 个里 8 个等待超时，所在的 7 个套件单独重跑全部通过。
5. （已完成）**Tuist 与收尾** —— 步骤 5 的两行
   - 依赖：步骤 4
   - 行为：Tuist 工作区与原生工作区描述一致；Tuist 编出的控件同样关闭了行高估算
   - 验收：`./TuistScript.sh check` 与 `./TuistScript.sh build --configuration Debug` → 退出码 0，编译参数里有 `-DAppleInternal`；远端编译 Distribution 工作区的 Release 配置 → 退出码 0
   - 证据：在 `13a90a38` 上 `TuistScript.sh` 的 `warm`、`check`、`build --configuration Debug` 退出码都是 0，`check` 报告目标、trait 与锁文件和原生工程一致，不用改 Tuist 描述。Distribution 工作区的 Release（x86_64 与 arm64）编译退出码 0。两份产物里都有 `StatefulOutlineView` 关闭行高估算的函数，它只在 `AppleInternal` 下编译。

## 实测结果

最终验证在功能分支 `c8fd8888`（UIFoundation `0.56.2`、AppKitPlus `0.30.0`）上做，macOS 27.2、Xcode 27.2，都用源码副本编译，不改动仓库里的锁文件。

| 验证 | 结果 |
|---|---|
| 官方 Debug 工作区 `RuntimeViewer macOS`（arm64） | 退出码 0 |
| 官方 Debug 工作区 `RuntimeViewer iOS`（模拟器） | 退出码 0 |
| `RuntimeViewerAppUITests` | 335 个全部跑到，334 个通过；失败的是 `TitleActivityIndicatorTests` 悬停副标题那条，`next` 上同样失败 |
| `RuntimeViewerSettingsTests` | 117 个全部通过 |
| `Architectures`、`HelperClient`、`DeviceInjection`、`SimulatorInstaller` 四个测试目标 | 118 个全部通过 |

下面几项在更早的提交上做过，之后只改了 Report 页新行的展开、设置页图标颜色、坏设置文件的处理、测试、文档与 UIFoundation 的补丁版本，没有重跑：

- `RuntimeViewerAppCoreTests`（`ac6197c2`）：1335 个里 8 个等待超时，所在的 7 个套件单独重跑全部通过。
- Distribution 工作区的 Release，x86_64 与 arm64（`13a90a38`）：退出码 0。
- Tuist 的 `warm`、`check` 与 Debug 编译（`13a90a38`）：退出码都是 0。

没有做的：agent 没有打开界面看过。iOS 只编译，没有在模拟器上运行。

产品代码减少 2712 行、增加 189 行；测试减少 2530 行、增加 183 行，删掉的测试在 UIFoundation 里都有对应用例。

## 后续项

- **设置侧栏图标是否改用强调色**：新版库的默认，和 Xcode 的设置窗口一致；要换只需去掉各页指定的颜色。
- **按分支合并设置文件的外部改动**：给 `Settings` 声明库要的属性表，两个实例同时改不同设置时就不会互相覆盖。
- **接入 IDEKit**：窗口外壳的替换，另写提案；它依赖这次升上去的两个版本。
- **`HUDView` 是否换成系统样式的提示**：要先定外观，不和等价替换混在一起。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-22 | Created as Draft | 通用控件已随 UIFoundation `0.56.0` 发布，本仓库改用库里的版本并删除副本 |
| 2026-12-22 | 可选工序：用了带验收，没用独立方案对比与做小实验 | 改动会碰到侧栏与滚动等看得见的界面，逐步验收；做法以一对一替换为主，最大的技术疑问（同名类型能否共存）已由开源构建回答 |
| 2026-12-22 | 三个共享库分开接入 | 先做 UIFoundation；IDEKit 另写提案；SourceEditorExtensions 等支持 iOS 后再说 |
| 2026-12-22 | 否决「升级与删除放在同一个提交」 | 原以为新旧同名类型会报歧义，实际编译证明可以共存；分开做更容易定位问题 |
| 2026-12-22 | 否决为改名的类型留 `typealias` | 会让两套名字长期并存 |
| 2026-12-22 | 用户批准，开始实现 | 按五步实施；开源构建对 CocoaCoordinator `0.6.0` 的适配合进 `next` 之后再动代码 |
| 2026-12-22 | `HUDView`、`FloatingPlatterView`、`CenteringClipView` 保留不动 | 用户确认这次只做等价替换，外观不同的以后单独定 |
| 2026-12-22 | 可选工序：每步在当前会话里做，不交给 subagent | 以一对一替换为主，比对结论都已写在提案里 |
| 2026-12-22 | 改准「清空后马上再过滤」的现象 | 写测试时发现旧实现在这种情况下连第二次过滤的结果都不展开，不只是最后恢复得不对 |
| 2026-12-22 | 三个展开状态自动保存用例去掉「遍历了几次」的断言 | 计数器在库里只对包内开放；库自己的三个对应用例仍断言次数，这里保留对存下内容的断言 |
| 2026-12-22 | 下限从 `0.56.0` 改为 `0.56.1` | 第 1 步编译 iOS 时发现 `0.56.0` 的设置搜索代码漏标可用性，编不过；用户批准在 UIFoundation 修好并发布 `0.56.1` |
| 2026-12-23 | 下限从 `0.56.1` 改为 `0.56.2` | 第三轮审查发现：库的滚动布局把位置限制在文档范围内，页面被标签视图摘下时安全区变 0，滚到底的列表回来后上移 80 点；用户批准在 UIFoundation 修好并发布 `0.56.2` |
| 2026-12-23 | 实现完成，待用户看过后收尾 | 不另写使用指南与实现说明：契约写在 `AGENTS.md` 与 UIFoundation 的文档里；术语表只改了一处已有条目，没有新术语 |
| 2026-12-23 | 设置窗口各页显式指定图标颜色 | 第二轮审查发现：新版库默认改用强调色，与「界面不变」不符 |
| 2026-12-23 | 退出时把运行中被改坏的设置文件移走再存 | 第二轮审查发现：新版存储读不懂外部改动就停止保存，不处理会丢掉整次会话的修改 |
| 2026-12-23 | 移走读不出来的设置文件后立即恢复保存 | 审查发现：新版的存储在加载失败后暂停保存，要显式恢复；不恢复的话，紧接着退出会丢掉改动。`RuntimeViewerSettingsTests` 里已有用例，修复前失败 |
| 2026-12-23 | Report 页第一次出现的行，在过滤恢复之后再展开一次 | 审查发现：过滤前什么都没展开时，新版会把刚展开的新行收起；旧版不会 |
| 2026-12-23 | 验收补上设置与其余四个测试目标 | 升级影响到控件以外的设置存储，原定的验收没有覆盖 |
| 2026-12-23 | 滚动基准「到两端折返」的用例先于第 4 步删除 | 它调用的函数在库里只对包内开放；库自己有同一条用例，数据多一组 |
| 2026-12-22 | 命令行包锁文件的 `originHash` 一并改对 | 加内核缓存与 Exclave 的 trait 时清单变了、哈希没跟上；不改的话下次解析会整体重算，顺带抬别的依赖 |
| 2026-12-23 | Implemented | 用户确认收尾，落地为 0141；接入 IDEKit 另写提案，其余三条后续项登记进提案索引的「暂缓的后续项」 |
