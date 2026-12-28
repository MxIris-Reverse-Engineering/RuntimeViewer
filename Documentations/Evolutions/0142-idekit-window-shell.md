# 0142 - 换用 IDEKit 的窗口外壳，删掉本仓库的重复实现

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-23
- **最后更新**: 2026-12-23
- **所属愿景**: 无
- **关联提案**: [`0141`](0141-uifoundation-shared-widgets.md)（上一批共享控件，它升上去的两个依赖版本是这次的前提）、[`0076`](0076-editor-panes.md)、[`0092`](0092-editor-jump-bar.md)、[`0096`](0096-view-models-to-app-core.md)；IDEKit 的 `0001`（这些代码抽出去的那一侧）
- **实现分支 / PR**: `feature/idekit-window-shell`（已合入 `next`）；IDEKit `feature/platform-declarations`（随 `0.1.1`、`0.1.2` 发布）
- **配套文档**: 无（用法见 IDEKit 自己的两份指南；自审记录见 [`KnownIssues`](../KnownIssues/2026-12-23-idekit-window-shell-review-findings.md)）
- **网页版**: 同目录同名的 `.html`

## 摘要

标签栏、分栏、工具栏标题与活动进度、导航器标签容器，以及它们背后的状态模型，已经从本仓库抽成共享库 IDEKit，现在两边各有一份。
这次改用库里的版本，删掉本仓库约 7600 行重复代码；macOS 换视图与模型，iOS 与 visionOS 只换模型。
界面布局不变，用户能感到的只有几处细微修正。IDEKit 要先补上 iOS 平台声明、清理文档并转为公开仓库。

## 动机

- **同一处修复要改两遍。** 抽出去之后，库里已经修掉一批问题：骨架遮罩在淡出中途再次显示会丢掉文本的原始颜色，胶囊里的选择器会压到活动文字 6 点。本仓库的副本还是旧行为。
- **同一份状态有两个类型。** `RuntimeViewerAppCore` 的 `ToolbarActivity` 与 `RuntimeViewerUI` 的 `ToolbarActivityState` 字段逐个相同，只因 AppCore 不能依赖视图库才写成两份，中间还有一层逐字段拷贝。库的模型层不依赖任何界面库，两边可以用同一个类型。
- **后续功能从库里来。** 分栏选择浮层、代码片段画廊都做在 IDEKit 的编辑区模型上；本仓库继续用自己的模型就接不进来。

## 前期调研

### 现状

- 对应的代码分在四处：`RuntimeViewerUI/AppKit/` 与 `RuntimeViewerUI/Activity/`（18 个文件，4624 行）、`RuntimeViewerAppCore` 的 `EditorArea/`、`Activity/`、`Filtering/`、`Presentation/`（19 个文件，2000 行）、`RuntimeViewerAppUI`（6 个文件，743 行），以及 macOS App 的 `Base/TabViewController.swift`（406 行，其中约 290 行通用）。
- IDEKit `0.1.0` 有两个产物：`IDEKitCore`（模型，只依赖 Foundation）与 `IDEKit`（AppKit 视图与适配器，依赖 UIFoundation 与 AppKitPlus，并再导出 `IDEKitCore`）。它要求 UIFoundation `0.56.0`、AppKitPlus `0.28.0` 以上，本仓库已是 `0.56.2` 与 `0.30.0`。
- IDEKit 目前是私有仓库，本仓库是公开的，外壳又不能像交叉引用那样在开源构建里关掉，所以它必须先公开。
- 模型层 iOS 与 visionOS 也在用：iOS App 有 10 个文件直接用到编辑区或过滤的类型。
- IDEKit 本机的 `main` 比远端多 24 个提交（分栏选择浮层与代码片段画廊），还没推送。

### 新旧两份的差别

去掉注释后逐个对比。没列出的只有改名、泛型化、换行、用 `NSLayoutConstraint` 代替 SnapKit，以及对 NaN 与越界参数的防护。

| 部分 | 库里的不同之处 | 对本仓库的影响 |
|---|---|---|
| `NavigationStackChange` | 要求重建顶页、而目标是当前栈的一段前缀时，换掉顶页；本仓库只是退回那一页 | 只影响 iOS 内容栏：停在更深的页时又从侧栏选中底下那个对象，那一页会重建。见「风险」 |
| `TitleActivityIndicatorView` | 旋转与倒转各有代数校验，快速切换有无进度时转速不叠加（本应用的活动总带进度，遇不到）；一份工作完成、下一份从头开始时，倒转那一圈推迟 0.15 秒，等对勾收回后再转 | macOS 27 标题进度环的修正 |
| `ToolbarActivityView` | 给选择器留的宽度减掉它的左边距 | macOS 26 的胶囊里，文字很长时选择器窄 6 点，不再压到文字 |
| `AreaSegmentedControl` | 按钮下移 1 点，与上边线不重叠；离开的标签恢复成普通图标，旧实现会一直留着选中的填充图标 | 只在 macOS 26 以前出现 |
| `NSView+Skeleton` | 淡出途中再次显示时，保留文本视图最初的可编辑、可选中与颜色 | 修正，平时看不出 |
| `NavigatorTextFilterFieldAdapter` | 最近过滤的存取改走注入的 `FilterFieldStateStoring`；菜单动作只在过滤框内容没变时保存；读不出来的记录不再写日志 | 存储位置由本仓库的实现决定，不变 |
| `EditorTabBarAdapter`、`EditorJumpBarAdapter`、`FindModePathControlAdapter`、`FindQueryFieldMenuAdapter` | 事件从 `Signal` 改成闭包，数据类型改成泛型 | 调用点要改写 |
| `NavigationPopoverAdapter`（原 `RuntimeSourcePopoverAdapter`） | 内容是通用的「分组、条目、页脚、子菜单」；勾选标记的旁白文字从 Current 变成 Selected | 旁白用词变化 |
| `NavigatorTabViewController`（原 `TabViewController`） | 活动红点从 `Driver<Bool>` 改成 `setActivity(_:forTabAt:)`，图标从 `SFSymbols` 改成 `NSImage`；载入时只在没有选中项时才选第一个，旧实现总是选第一个 | 本仓库留一个薄子类；没有标签在载入前选好，结果相同 |
| `CanvasControlsView` | 底板从 `FloatingPlatterView` 换成 `NSEffectView`，材质与圆角相同 | 无 |
| `OpenQuicklyRanking`、`FilterMatchVerdict` | 结果类型与本仓库的不同，多一个次级权重 | 不换，见「非目标」 |

其余 `EditorArea`、`EditorLayout`、`NavigationHistory`、`NavigatorTextFilter`、`RowText`、`ActivityRunTracker`、`ActivityReportSelector`、`EditorPaneBarMetrics`、`EditorTabStripMetrics` 的规则与数值逐条相同。

### 验证过什么

- **`IDEKitCore` 能给 iOS 用。** 对 `0.1.0` 的源码做类型检查：目标 iOS 17 通过；目标 iOS 12（清单不声明平台时 SwiftPM 的默认值）失败，因为用到了 iOS 16 起才有的 `OSAllocatedUnfairLock`。所以库的清单必须声明平台，源码不用改。
- **同名类型会报歧义。** 用四个小模块模拟：App 文件同时引入 `RuntimeViewerApplication` 与 `RuntimeViewerUI` 时，`IDEKitCore` 经两条路径可见，AppCore 里与它同名的声明（`typealias` 也一样）就报 `ambiguous for type lookup`；换成带前缀的别名没有问题。因此模型要先于视图替换，特化的别名不能与库里同名。
- **反汇编地址不是公开的障碍。** 本仓库的公开文档里已有 350 多处同类地址，IDEKit 的照留。
- **库自己的测试比本仓库少。** 本仓库针对这些类型有 34 个测试套件、约 300 个用例，IDEKit 只有 50 个用例，而且多半一个用例只看一条主线。

## 提议方案

先让 IDEKit 发出能给 iOS 用的小版本，再在本仓库由下往上换：模型分两步，各自能单独编译；纯视图、工具栏、适配器与标签容器（步骤 4–7）放在同一个提交里，按步验收。`RuntimeViewerUI` 一旦再导出 `IDEKit`，`RuntimeViewerAppUI` 里同名的适配器立刻有歧义，拆开就编不过。

规则：

- **模型先换，视图后换。** 模型换完之前，`RuntimeViewerUI` 不引入 `IDEKit`，否则两份同名模型会报歧义。
- **`RuntimeViewerAppCore` 只依赖 `IDEKitCore`，并再导出它**；`RuntimeViewerUI` 只在 macOS 依赖 `IDEKit`，并再导出它。调用方的 `import` 不用改。边界测试把 `IDEKit` 列进 AppCore 不许引入的界面库。
- **改名跟着库走**：`paneID` 写成 `paneIdentifier`，`EditorPane.ID` 写成 `EditorPaneIdentifier`，不留旧名的别名。
- **泛型特化起带前缀的别名**：`RuntimeEditorArea` 是 `EditorArea<NavigationEntry>`，其余同理。
- **本仓库专有的逻辑写成扩展或薄封装**：打开对象、取当前对象、标签图标、跳转栏的复制路径菜单、活动文案、来源选择器的内容，都留在原来的模块。
- **适配器的闭包接到已有的 relay**：视图控制器本来就用 relay 把输入交给 ViewModel，闭包里转发即可，不为每个适配器再包一层 Rx。
- **最近过滤仍存在原处**：实现一个读写 `AppDefaults.navigatorFilterFieldStates` 的 `FilterFieldStateStoring`，分组名不变，已有记录照常读取。
- **测试留在本仓库。** 库自己的用例太少，不足以替代。现有套件只改名字与调用方式，断言不改；要用到库内部成员的，经 `@testable import IDEKit` 访问，它对 `package` 级成员同样有效。
- **IDEKit 从已推送的 `main` 发 `0.1.1`**，只含平台声明与文档清理，不带那两个还没推送的功能。
- **公开放在最后。** 开发期间用现有权限取私有仓库；合进 `next` 之前才转为公开，转之前再扫一遍密钥与内部信息。

### 风险

- **`AppleInternal` 没传到 IDEKit。** 它是默认打开的 trait，漏掉不会报错，只会让标签切换条退化成普通底板、标题环失去混合效果。加一条测试看住切换条的底板类型；Tuist 的编译另查参数里有没有 `-DAppleInternal`。
- **iOS 内容栏的重建规则变了。** 库的规则更合理：重新打开一个对象，本来就该重试或定位到命中的行。但它会让退回变成换页，动画也可能是推入的方向而不是退回，需要在 iOS 上看一眼。
- **公开之后推送的内容立刻可见。** 那 24 个没推送的提交里也有本机路径与私有项目名，推送前要按同一标准清理。记进 IDEKit 的规则文件，做那两个功能的会话会读到。
- **控件从源码变成第三方依赖。** 调试时按优化编译，断点与变量查看不如以前；需要时用 `./RunScript.sh --unoptimized-dependencies`。

### 没问就定的假设

- iOS 平台下限声明为 iOS 17、Mac Catalyst 17、tvOS 17、visionOS 1，与它的 macOS 14 同代；本仓库的下限更高，不受影响。
- `RowTextStyle` 在 macOS 用库里的，UIKit 那份留在 `RuntimeViewerAppUI`：库里的只有 AppKit 版本，两份同名又不能并存。
- `RuntimeSourcePopoverAdapter` 保留类名，只把里面换成库的弹出列表。

### 非目标

- **`FilterEngine` 与 `OpenQuicklyRanking`**：依赖 `FuzzySearch` 与 `Ifrit` 的结果类型，换过去要逐条转换命中范围，没有收益。
- **`EditorJumpBarItemStore` 与 `EditorJumpBarItem`**：跳转栏的内容来自镜像树与对象，是本仓库的业务。
- **iOS 的 `TabStripView`、`EditorTabStripAdapter`、`NavigatorSwitcherView`**：库里没有 UIKit 视图。
- **`HUDView`、`FloatingPlatterView`、`CenteringClipView`、词云**：上一批已定为保留。
- **分栏选择浮层与代码片段画廊**：新功能，另写提案。
- **把本仓库的测试搬进 IDEKit**：见「后续项」。

## 改动地图

`Core/`、`AppUI/`、`UI/` 指 `RuntimeViewerPackages/Sources/` 下的 `RuntimeViewerAppCore/`、`RuntimeViewerAppUI/`、`RuntimeViewerUI/`，`App/` 指 `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/`，`iOS/` 指 `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/`，`CoreTests/`、`UITests/` 指 `RuntimeViewerPackages/Tests/` 下的 `RuntimeViewerAppCoreTests/`、`RuntimeViewerAppUITests/`。

### IDEKit 仓库

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Package.swift` | 修改 | 声明 iOS、Mac Catalyst、tvOS、visionOS 平台 | 不声明时按 iOS 12 编，编不过 | 1 |
| `AGENTS.md`、`Documentations/Evolutions/` 三份提案与网页版、`Documentations/Guides/EditorAreaAndAdapters.md`、`Documentations/Internal/ReviewDecisions.md`、两个测试文件 | 修改 | 去掉本机路径、私有项目名与私有仓库名；反汇编地址保留 | 公开前的清理 | 1 |
| `AGENTS.md` | 修改 | 写明文档里不放本机路径与私有项目名 | 公开之后推送立刻可见 | 1 |
| `NavigatorTextFilterFieldAdapter` | 修改 | 不再在每次按键时读过滤框的整个值 | 读一次就让过滤框当场上报，丢掉 0.2 秒的键入停顿 | 6 |
| `FindQueryFieldMenuAdapter` | 修改 | 最近查询的菜单项携带查询本身，不再携带下标 | 菜单开着时列表可能变 | 6 |
| 仓库可见性、标签 `0.1.1` 与 `0.1.2` | 修改、新增 | 先发 `0.1.1` 供接入，再发 `0.1.2` 带上两处修正；合进 `next` 前转为公开 | 开源构建要能取到 | 1、6、8 |

### 依赖

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Package.swift` | 修改 | 加 IDEKit `from: "0.1.2"` 与本地候选；AppCore、AppUI 依赖 `IDEKitCore`，UI 与 AppUI 在 macOS 依赖 `IDEKit` | 接入 | 2、4 |
| Debug、Distribution 工作区与 `RuntimeViewerPackages`、`RuntimeViewerCommandLine` 的 `Package.resolved` | 修改 | 只加 IDEKit 一项；`RuntimeViewerPackages` 那份同时更新 `originHash`，因为它的清单改了 | 发版按锁文件解析 | 2 |
| `CoreTests/AppCoreBoundaryTests.swift` | 修改 | 界面库名单加 `IDEKit` | AppCore 只许用模型层 | 2 |
| `Tuist/Package.swift`、`Configurations/OptimizedDependencies.xcconfig` | 修改 | IDEKit 在 Debug 配置下保留可测性 | 第三方包默认关掉它，界面测试的 `@testable import IDEKit` 就编不过 | 8 |

### 模型

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Core/EditorArea/` 的 `EditorArea`、`EditorPane`、`DocumentTab`、`EditorLayout`、`NavigationHistory`、`NavigationStackStep`、`NavigationStackChange`、`TabBarSnapshot`、`EditorPaneOrientation`、`EditorPanePlacement`、`EditorTabDirection`、`EditorPaneBarMetrics`、`EditorTabStripMetrics` | 删除 | 用 `IDEKitCore` 的同名类型 | 重复 | 2 |
| `Core/EditorArea/RuntimeEditorArea.swift` | 新增 | 特化的别名，加本仓库专有的扩展：打开对象、取显示中的对象、历史路由、标签的对象与标题 | 业务部分不进库 | 2 |
| `Core/EditorArea/RuntimeTabIcon.swift` · `RuntimeTabIcon` | 新增 | 原 `TabBarItem.Icon` 与它的 `iconDescriptor`，加快照的构造 | 图标是业务类型 | 2 |
| `Core/EditorArea/NavigationEntry.swift` | 修改 | 遵循 `EditorNavigationEntry` | 库靠它判断要不要原地刷新 | 2 |
| `Core/EditorArea/SelectionRoute.swift` · `Destination` | 修改 | 改成 `EditorOpenDestination` 的别名，路由里的标识符换类型 | 同一组取值 | 2 |
| `Core/` 的 `DocumentState`、`EditorPaneViewModel`、`EditorAreaViewModel`、`NavigationStackSynchronizationRequest`、`ContentTextViewModel`、`ContentPlaceholderViewModel`、`MainViewModel`、`NavigationHistorySnapshot` | 修改 | 换名字 | 调用点 | 2 |
| `App/EditorArea/` 三个文件、`App/Content/ContentCoordinator.swift`、`App/Main/MainWindowController.swift`，`iOS/Content/` 六个文件、`iOS/EditorArea/EditorAreaCoordinator.swift`，`AppUI/EditorArea/EditorTabStripAdapter.swift` | 修改 | 换名字 | 调用点 | 2 |
| `Core/Filtering/NavigatorTextFilter.swift`、`Core/Presentation/RowText.swift` | 删除 | 用 `IDEKitCore` 的 | 重复 | 3 |
| `Core/Activity/` 的 `ActivityReport`、`ActivityRunTracker`、`ActivityReportSelector`、`ToolbarActivity` | 删除 | 用 `IDEKitCore` 的；`ToolbarActivity` 由 `ToolbarActivityState` 取代 | 重复 | 3 |
| `Core/Activity/ReportCategory+ActivityText.swift` | 新增 | `ReportCategory` 遵循 `ActivityCategoryDescribing`，文案原样搬来；活动类型的特化别名 | 文案是业务 | 3 |
| `Core/Activity/RuntimeEngineActivityReporter.swift`、`ToolbarActivityPresenter.swift`、`Core/Main/MainViewModel.swift` | 修改 | 直接产出 `ToolbarActivityState` | 少一层拷贝 | 3 |
| `UI/Activity/ToolbarActivityState.swift`、`AppUI/Activity/ToolbarActivityState+ToolbarActivity.swift` | 删除 | 不再需要 | 两个类型合成一个 | 3 |

### 视图与适配器（macOS）

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `UI/RuntimeViewerUI.swift` | 修改 | macOS 上再导出 `IDEKit` | 调用方不用加 `import` | 4 |
| `UI/AppKit/` 的 `EditorSplitView`、`CommonLoadingView`、`NSView+Skeleton`、`SkeletonPlaceholderView`、`CanvasControlsView` | 删除 | 用 `IDEKit` 的；四个 `App/Inspector/` 页面把 `runtimeObjectList()` 换成 `listPlaceholder()` | 重复 | 4 |
| `UI/AppKit/RuntimeObjectCellLayout.swift` → `IconTitleTagRowLayout` | 删除 | `App/Base/RuntimeObjectCellView.swift` 换名字 | 重复 | 4 |
| `UI/AppKit/BaseNavigationController.swift` → `IDENavigationController` | 删除 | `App/` 的 `ContentNavigationController`、`InspectorNavigationController`、`SidebarNavigationController` 换父类 | 重复 | 4 |
| `UI/AppKit/` 的 `TitleToolbarItem`、`TitleActivityIndicatorView`、`TitleDocumentIcon`、`CollapsibleProgressLayer`、`ActivityProgressRing`、`ToolbarActivityView` | 删除 | 用 `IDEKit` 的 | 重复 | 5 |
| `UI/AppKit/` 的 `RuntimeSourcePicker`、`RuntimeSourcePickerToolbarView`、`RuntimeSourcePopoverCellView` → `ToolbarPopoverPicker`、`ToolbarPopoverPickerToolbarView`、`PopoverMenuItemCellView` | 删除 | `AppUI/` 的 `RuntimeEngineIconProvider`、`IconDescriptor+Image` 换名字；旁白标签 `Runtime Source` 由创建处传入 | 库里去掉了业务命名 | 5 |
| `AppUI/RuntimeSourcePicker/RuntimeSourcePopoverAdapter.swift` | 修改 | 内部换成 `NavigationPopoverAdapter`，只留「来源、打开文件、依赖缓存」到通用内容的映射 | 弹出列表的机制在库里 | 5 |
| `App/Main/MainToolbarController.swift` · `NavigationToolbarItem`，`App/Main/MainWindowController.swift` | 修改 | 前进后退项用 `NavigationHistoryToolbarItem`；活动视图与选择器换名字 | 重复 | 5 |
| `AppUI/EditorArea/EditorTabBarAdapter.swift`、`AppUI/EditorArea/JumpBar/EditorJumpBarPathControl.swift` | 删除 | 用 `IDEKit` 的 | 重复 | 6 |
| `AppUI/EditorArea/JumpBar/EditorJumpBarAdapter.swift` → `RuntimeObjectJumpBarAdapter.swift` | 修改 | 包住库的适配器，留下条目仓库、复制路径菜单与选中后的去向 | 与库里的类型同名，业务部分又要留 | 6 |
| `App/EditorArea/EditorPaneViewController.swift` | 修改 | 标签栏的闭包接到 relay，图标经 `iconImageProvider` 给出 | 事件形式变了 | 6 |
| `AppUI/Find/Query/FindModePathControlAdapter.swift` → `FindModePathNode+FindQuery.swift` | 修改 | 只留由 `FindQuery` 生成路径树的部分 | 其余在库里 | 6 |
| `AppUI/Find/Query/FindQueryFieldMenuAdapter.swift` → `FindRecentQueryItem+FindQuery.swift` | 修改 | 只留由 `FindQuery` 生成菜单条目的部分 | 其余在库里 | 6 |
| `AppUI/Filtering/NavigatorTextFilterFieldAdapter.swift` → `AppDefaultsFilterFieldStateStore.swift` | 修改 | 只留存取实现、分组枚举与一个便利构造器 | 其余在库里 | 6 |
| `AppUI/Presentation/RowText+AttributedString.swift` | 修改 | macOS 部分删除，UIKit 部分保留；补 `FindResultCellStyle.Metrics` 到库的样式的转换 | 同名类型不能并存 | 6 |
| `App/Find/FindViewController.swift`、`App/Reports/ReportViewController.swift`、两个侧栏控制器 | 修改 | 过滤框与 Find 菜单的闭包接到 relay | 事件形式变了 | 6 |
| `App/Base/TabViewController.swift` | 修改 | 改成 `NavigatorTabViewController` 的薄子类：`Driver` 活动红点、`SFSymbols` 图标、Coordinator 转场 | 只留业务与 Rx 部分 | 7 |
| `UI/AppKit/AreaSegmentedControl.swift` | 删除 | 随标签容器用 `IDEKit` 的 | 重复 | 7 |

### 测试与文档

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `CoreTests/`、`UITests/` 里针对上述类型的 34 个套件与其余用到它们的套件 | 修改 | 换名字与构造方式，断言不改 | 证明换实现没有改变行为 | 2–7 |
| `CoreTests/NavigationStackChangeTests.swift` | 修改 | 加「退回已有页并要求重建时换掉顶页」 | 唯一一条规则变化 | 2 |
| `UITests/TabSwitcherBarSafeAreaTests.swift` | 修改 | 夹具从手搭的仿制品换成库的 `NavigatorTabViewController`；加「切换条的底板是 `ScrollPocketBarView`」 | 直接测真正在用的类；看住 trait 漏配 | 7 |
| `UITests/NavigatorTextFilterFieldAdapterTests.swift` | 修改 | 加「旧版本存下的最近过滤照常读取」 | 存取换了实现 | 6 |
| `CoreTests/EditorAreaRoutingTests.swift` | 修改 | 重新打开同一对象、内容形态不同时原地刷新，仍有用例覆盖 | `hasSameContent` 换了位置 | 2 |
| 根 `AGENTS.md`、`RuntimeViewerPackages/Sources/AGENTS.md`、`RuntimeViewerPackages/Tests/AGENTS.md`、`RuntimeViewerUsingAppKit/AGENTS.md`、`RuntimeViewerUsingUIKit/AGENTS.md`、`Documentations/Glossary.md` | 修改 | 类型名与所在库；IDEKit 的版本下限与理由；「看着能删其实不能删」的说明改为指向 IDEKit 的回归契约 | 规则引用了这些类型 | 2–8 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记本提案 | 索引 | 8 |

## 架构图

### 模块依赖

```text
RuntimeViewerUsingAppKit (macOS)          RuntimeViewerUsingUIKit (iOS, visionOS)
└── RuntimeViewerApplication              └── RuntimeViewerApplication
    ├── RuntimeViewerAppUI                    ├── RuntimeViewerAppUI
    │   ├── + IDEKit        (macOS only)      │
    │   └── RuntimeViewerUI                   │   └── RuntimeViewerUI
    │       └── + IDEKit    (macOS only,      │
    │             re-exported)                │
    └── RuntimeViewerAppCore ─────────────────┴── the same target
        └── + IDEKitCore    (all platforms, re-exported)

IDEKit (AppKit views, adapters)
├── IDEKitCore (models, Foundation only)
├── UIFoundation  AppKitPlus + AppleInternal traits
└── AppKitPlus
```

### 类型去向

```text
RuntimeViewerAppCore                                  IDEKitCore
- EditorArea, EditorPane, DocumentTab, EditorLayout   ──▶ EditorArea<Entry>, EditorPane<Entry>, ...
- NavigationHistory, NavigationStackStep / Change     ──▶ NavigationHistory<Entry>, ...
- TabBarSnapshot, TabBarItem                          ──▶ TabBarSnapshot<TabIdentifier, Icon>
- ActivityReport, ActivityRunTracker, ...Selector     ──▶ ActivityReport<Category>, ...
- ToolbarActivity                                     ──▶ ToolbarActivityState
- NavigatorTextFilter, RowText, pane bar metrics      ──▶ (same names)
+ RuntimeEditorArea      typealiases + RuntimeObject helpers
+ RuntimeTabIcon         object / image icon of a tab
+ ReportCategory         : ActivityCategoryDescribing

RuntimeViewerUI (macOS)                               IDEKit
- TitleToolbarItem, TitleActivityIndicatorView,
  ToolbarActivityView, ActivityProgressRing, ...      ──▶ (same names)
- RuntimeSourcePicker(ToolbarView), PopoverCellView   ──▶ ToolbarPopoverPicker(ToolbarView), PopoverMenuItemCellView
- EditorSplitView, CommonLoadingView, Skeleton*,
  CanvasControlsView, AreaSegmentedControl            ──▶ (same names)
- RuntimeObjectCellLayout, BaseNavigationController   ──▶ IconTitleTagRowLayout, IDENavigationController

RuntimeViewerAppUI (macOS)                            IDEKit
- EditorTabBarAdapter, EditorJumpBarPathControl       ──▶ (same names, closures)
~ RuntimeObjectJumpBarAdapter    wraps                ──▶ EditorJumpBarAdapter<EditorJumpBarItem>
~ RuntimeSourcePopoverAdapter    wraps                ──▶ NavigationPopoverAdapter<Item>
~ AppDefaultsFilterFieldStateStore  plugs into        ──▶ NavigatorTextFilterFieldAdapter

App target
~ TabViewController              subclass of          ──▶ NavigatorTabViewController
```

### 工具栏活动的数据流

```text
before  tracker ─▶ selector ─▶ ToolbarActivity ─▶ copy, field by field ─▶ ToolbarActivityState ─▶ views
        (AppCore)              (AppCore)          (AppUI)                 (RuntimeViewerUI)

after   tracker ─▶ selector ─▶ ToolbarActivityState ─▶ views
        (IDEKitCore, driven by AppCore)               (IDEKit)
```

## 界面原型图

无。控件的位置、尺寸与层级都不变，只换实现的来源。

## 详细设计

### IDEKit 的平台声明

```swift
platforms: [
    .macOS(.v14), .iOS(.v17), .macCatalyst(.v17), .tvOS(.v17), .visionOS(.v1),
],
```

`IDEKit` 产物仍只能在 macOS 上编；其他平台只依赖 `IDEKitCore`。

### 本仓库的清单

```swift
.package(
    local: .package(
        path: MxIrisStudioWorkspace.personalLibraryMacOSDirectory.libraryPath("IDEKit"),
        isRelative: true,
    ),
    remote: .package(
        url: "https://github.com/Mx-Iris/IDEKit",
        from: "0.1.2",
    ),
),

// RuntimeViewerAppCore
.product(name: "IDEKitCore", package: "IDEKit"),
// RuntimeViewerUI, RuntimeViewerAppUI
.product(name: "IDEKit", package: "IDEKit", condition: .when(platforms: appkitPlatforms)),
```

### 编辑区的特化与扩展

```swift
// RuntimeViewerAppCore/EditorArea/RuntimeEditorArea.swift
@_exported import IDEKitCore

public typealias RuntimeEditorArea = EditorArea<NavigationEntry>
public typealias RuntimeEditorPane = EditorPane<NavigationEntry>
public typealias RuntimeDocumentTab = DocumentTab<NavigationEntry>
public typealias RuntimeNavigationHistory = NavigationHistory<NavigationEntry>
public typealias RuntimeNavigationStackStep = NavigationStackStep<NavigationEntry>
public typealias RuntimeNavigationStackChange = NavigationStackChange<NavigationEntry>

extension DocumentTab where Entry == NavigationEntry {
    public var object: RuntimeObject? { get }
    public var interfaceLanguage: RuntimeInterfaceLanguage? { get }
    public var imagePath: String? { get }
    public var title: String { get }          // "New Tab" while it has shown nothing
}

extension EditorArea where Entry == NavigationEntry {
    @discardableResult
    mutating func open(_ object: RuntimeObject, in destination: EditorOpenDestination, interfaceLanguage: RuntimeInterfaceLanguage? = nil) -> EditorPaneIdentifier
    func shownForm(of object: RuntimeObject) -> RuntimeObject?                     // shownEntry(matching:)
    mutating func resetFocusedTab(to object: RuntimeObject)
    public func historyRoute(afterStackShrankTo topStep: RuntimeNavigationStackStep?) -> SelectionRoute?   // historyIndex(...)
}

// NavigationEntry.swift
extension NavigationEntry: EditorNavigationEntry {
    /// Two steps on an image always show the same thing.
    public func hasSameContent(as other: NavigationEntry) -> Bool {
        guard let object, let otherObject = other.object else { return true }
        return object.hasSameContent(as: otherObject)
    }
}
```

### 标签图标与活动文案

```swift
public enum RuntimeTabIcon: Hashable, Sendable {
    case object(RuntimeObjectKind)
    case image(RuntimeImageKind)

    public var iconDescriptor: IconDescriptor { get }
}
public typealias RuntimeTabBarItem = TabBarItem<DocumentTabIdentifier, RuntimeTabIcon>
public typealias RuntimeTabBarSnapshot = TabBarSnapshot<DocumentTabIdentifier, RuntimeTabIcon>

extension ReportCategory: ActivityCategoryDescribing {
    public var runningTitle: String { get }                       // "Building Searchable Interfaces"
    public var subject: String { get }                            // "Searchable Interfaces"
    public func itemNoun(forCount count: Int) -> String           // "image" / "images", "batch" / "batches"
    public func outcomeText(for outcome: ActivityOutcome) -> String   // "Built", "Prepared", ...
}
```

### 最近过滤的存取

```swift
/// The filter fields' recent filters, kept where every earlier version kept them.
@MainActor
final class AppDefaultsFilterFieldStateStore: FilterFieldStateStoring {
    func filterFieldState(forGroup groupIdentifier: String) -> Data?
    func setFilterFieldState(_ state: Data?, forGroup groupIdentifier: String)
    func observeExternalStateChanges(forGroup groupIdentifier: String, handler: @escaping @MainActor () -> Void) -> FilterFieldStateObservation
}

/// The raw values are the keys of `AppDefaults.navigatorFilterFieldStates`: never rename one.
public enum NavigatorRecentFiltersGroup: String, CaseIterable, Sendable {
    case imageList, runtimeObjectList, findResults, report
}

extension NavigatorTextFilterFieldAdapter {
    public convenience init(filterField: NSFilterTokenField, recentFiltersGroup: NavigatorRecentFiltersGroup, endsTokensAtCommas: Bool = true)
}
```

### 调用点的变化

```swift
// before
let input = Input(tabSelected: tabBarAdapter.tabSelected, …)

// after
tabBarAdapter.onSelectTab = { [weak self] tabIdentifier in
    guard let self else { return }
    tabSelectedRelay.accept(tabIdentifier)
}
let input = Input(tabSelected: tabSelectedRelay.asSignal(), …)
```

## 影响

### 用户可见变化

- macOS 27：标题里的进度环，一份工作刚完成、下一份又从头开始时，等对勾收回后才倒转那一圈。
- macOS 26：胶囊里的活动文字很长时，来源选择器让出 6 点，不再压到文字。
- macOS 15：导航器切换条的按钮下移 1 点；切走之后，原来的标签恢复成普通图标，不再停在填充图标。
- iOS：停在更深的页时，从侧栏重新选中底下那个对象，那一页会重新载入，不再只是退回。
- 旁白读来源列表里的勾选标记时，从 Current 变成 Selected。
- 其余界面、快捷键与菜单不变。

### 可发现性

没有新功能，不需要引导。

### 数据与配置兼容

最近过滤、导航器所选标签的存储键与格式不变，已有记录照常读取。

### 平台与最低版本

最低系统版本不变。

### 发布流程

发版与 CI 都不需要新的密钥：IDEKit 在合进 `next` 之前转为公开。`RunScript.sh`、`UpdatePackagesScript.sh` 判断官方构建权限的办法不变。

## 落地步骤

1. （已完成）**IDEKit 发 `0.1.1`** —— 「IDEKit 仓库」一表里步骤 1 的各行，从它已推送的 `main` 切分支做
   - 依赖：无
   - 行为：`IDEKitCore` 能给 iOS、tvOS、visionOS 编译；macOS 的产物与 `0.1.0` 相同；当前文件里搜不到本机路径、私有项目名与私有仓库名
   - 验收：分别为 iOS 与 visionOS 模拟器编 `IDEKitCore`，再在 macOS 跑全部测试 → 退出码都是 0；`git grep` 三类字样 → 没有输出；标签 `0.1.1` 指向远端 `main`
   - 证据：在提交 `b3d77d2` 上，默认与关闭 `AppleInternal` 两种配置的 `swift test` 退出码都是 0，各 50 个用例通过；`IDEKitCore` 为 iOS、visionOS、tvOS 模拟器与 Mac Catalyst 编译，四次退出码都是 0。当前文件里搜本机路径、私有名称与密钥样式，没有结果。标签 `0.1.1` 与远端 `main` 都指向这个提交。
2. （已完成）**接入依赖，换编辑区模型** —— 「依赖」一表里步骤 2 的各行，「模型」一表里步骤 2 的各行
   - 依赖：步骤 1
   - 行为：打开、关闭、移动、切换标签与分栏的结果不变；重新打开同一对象、内容形态不同时原地刷新；iOS 退回已有页并要求重建时换掉顶页；AppCore 引入 `IDEKit` 会被边界测试拦下
   - 验收：先让 `NavigationStackChangeTests` 新用例在旧实现上失败；换完后 `EditorAreaRouting`、`EditorLayout`、`EditorPaneViewModel`、`NavigationHistory`、`NavigationStackChange`、`EditorPaneBarMetrics`、`EditorTabStripMetrics`、`AppCoreBoundary` 等套件除换名字外不改断言 → 退出码 0；编译官方 Debug 工作区的 macOS 与 iOS → 退出码 0；`git diff` 里锁文件只多 IDEKit 一项
   - 证据：旧实现上（`53e198c3`）`NavigationStackChangeTests` 14 个用例只有新加的 1 个失败，换完后全部通过。这些套件在全量 1329 个用例里一起跑过，退出码 0；除改名外断言没有改，删掉的一条见决策日志。四份锁文件的 `git diff` 只有 IDEKit 一项。
3. （已完成）**换过滤、行文本与活动模型** —— 「模型」一表里步骤 3 的各行
   - 依赖：步骤 2
   - 行为：过滤语法与匹配结果不变，土耳其语系统下也一样；活动文案、出现前 4 秒的等待与至少 3 秒的停留不变；工具栏显示的状态由 AppCore 直接产出
   - 验收：`NavigatorTextFilter`、`ActivityRunTracker`、`ActivityReportSelector`、`ToolbarActivityPresenter`、`ToolbarActivityState`、`RowTextAttributedString` 与侧栏、Report、Find 的过滤套件不改断言 → 退出码 0；`SidebarFilterPerformanceBaselineTests` 的耗时不超过换之前的 1.1 倍（同一台机器、前后各跑三次取中位数）
   - 证据：上述套件退出码 0；`ToolbarActivityStateTests` 删掉两条不再存在的用例，见决策日志。`SidebarFilterPerformanceBaselineTests` 在同一台机器上新旧交替各跑三次，11 项的中位数是旧实现的 0.98–1.03 倍。
4. （已完成）**换纯视图** —— 「视图与适配器」一表里步骤 4 的各行
   - 依赖：步骤 3
   - 行为：关闭分栏后不留分割线残影；加载遮罩与骨架占位的外观不变；行内图标、标题与标签的位置不变；三个导航控制器照旧隐藏自己的导航栏
   - 验收：`EditorSplitView`、`SkeletonPlaceholderHeight`、`CanvasControlsView`、`RuntimeObjectCellLayout`、`BaseNavigationController`、`SidebarOutlinePerformance` 套件不改断言 → 退出码 0
   - 证据：套件随类型改名为 `IconTitleTagRowLayoutTests`、`IDENavigationControllerTests` 等，除改名外断言没有改，全部通过。
5. （已完成）**换工具栏** —— 「视图与适配器」一表里步骤 5 的各行
   - 依赖：步骤 4
   - 行为：长标题不把别的项挤进溢出菜单，也不推偏居中项；来源选择器的内容、勾选、过滤与依赖缓存子页不变；长按前进后退出历史菜单，没有历史时不出
   - 验收：`TitleToolbarItemOverflow`、`ToolbarCenteredItem`、`TitleActivityIndicator`、`ToolbarActivityView`、`ToolbarActivityViewSourcePicker`、`RuntimeSourcePicker`、`RuntimeSourcePopoverAdapter`、`RuntimeSourcePopoverCellView` 套件 → 除 `next` 上本来就红的那条外全部通过；断言只在选择器少 6 点那一处允许改，改动写进证据
   - 证据：只有悬停副标题那条失败，`next` 上本来就红。断言改了一处：`ToolbarActivityViewLeadingPickerTests` 里选择器与文字之间多出 6 点；旁白名称改由构造参数传入，App 两处都传了 Runtime Source。
6. （已完成）**换标签栏、跳转栏、过滤框与 Find 的适配器** —— 「视图与适配器」一表里步骤 6 的各行
   - 依赖：步骤 4
   - 行为：关掉别的分栏里的标签不抢焦点；跳转栏点选后先复原再上报；最近过滤在各页间同步，旧版本存下的照常读取；Find 的最近查询与模式路径不变
   - 验收：`EditorTabBarAdapter`、`EditorJumpBar`、`NavigatorTextFilterFieldAdapter`、`ReportFilterField`、`FindModePathControlAdapter`、`FindQueryFieldMenuAdapter`、`FindResultCellStyle` 套件 → 退出码 0；新增一条：用旧适配器存下的数据，新的存取实现读得出来
   - 证据：全部通过。新增「旧版本存下的最近过滤读得出来」；另加「键入停顿之后才上报一次」，它在 IDEKit `0.1.1` 上失败、在 `0.1.2` 上通过。Find 模式路径的用例改成逐项点选并核对上报的选择。
7. （已完成）**换导航器标签容器** —— 「视图与适配器」一表里步骤 7 的各行
   - 依赖：步骤 5、6
   - 行为：侧栏与检查器的标签切换、上次所选标签、活动红点不变；列表照旧从切换条底下滚过；切换条的底板是 `ScrollPocketBarView`
   - 验收：`TabSwitcherBarSafeArea` 与新加的底板用例 → 退出码 0
   - 证据：`TabSwitcherBarSafeAreaTests` 全部通过，含新加的底板类型用例。

C1. **检查点：整个窗口外壳** —— 依赖：步骤 2–7
   - 验收：官方 Debug 工作区编译 macOS 与 iOS → 退出码 0；`RuntimeViewerAppCoreTests` 与 `RuntimeViewerAppUITests` 全跑 → 只有 `next` 上本来就有的失败；`git grep` 找不到被删类型的声明。要你看：
     - macOS：开关与拖动标签、分栏、跳转栏、工具栏标题与进度、来源选择器、侧栏与检查器的切换条、Find 的模式路径与最近查询
     - iOS：标签条、前进后退，以及从侧栏重新选中底下那个对象
   - 证据：官方 Debug 工作区编译 macOS 与 iOS，退出码都是 0。`RuntimeViewerAppUITests` 336 个用例全跑，只有 `TitleActivityIndicatorTests` 悬停副标题一条失败，`next` 上也红；`RuntimeViewerAppCoreTests` 1329 个用例全跑两轮，第一轮全部通过，第二轮只有 `ViewModelBaseTests` 一条计时用例失败，单独重跑三次都通过。被删的 43 个源文件里 48 个顶层类型，全仓查不到残留声明。用户在常驻检出里拿到成品后确认收尾；agent 没有在 App 里看过。

8. （已完成）**公开 IDEKit，Tuist 与收尾** —— 「IDEKit 仓库」与「依赖」两表里步骤 8 的各行，以及剩下的文档
   - 依赖：检查点 C1
   - 行为：没有任何凭据也能取到 IDEKit；开源工作区照常编译；Tuist 描述与原生工程一致
   - 验收：转公开前扫描全部历史里的密钥，再搜当前文件里的内部信息 → 都没有结果；不带凭据的 `git ls-remote` → 退出码 0；开源工作区编译 macOS → 退出码 0；`./TuistScript.sh check` 与 Debug 编译 → 退出码 0，IDEKit 的编译参数里有 `-DAppleInternal`；Distribution 工作区的 Release（x86_64 与 arm64）→ 退出码 0
   - 证据：转公开前扫描全部历史，没有密钥；`main` 当前文件里没有内部信息。转公开后不带凭据的 `git ls-remote` 与开源工作区编译，退出码都是 0。`./TuistScript.sh check` 与 Debug 编译退出码 0，Distribution 的 Release 双架构退出码 0；IDEKit 的 trait 在两边都已打开，见「实测结果」。

## 实测结果

| 项目 | 结果 |
|---|---|
| 代码量 | 产品代码 98 个文件，增 931 行、删 8451 行；43 个源文件删除 |
| `RuntimeViewerAppUITests` | 336 个用例，开源与官方两种配置各跑一遍，都只有悬停副标题那条失败，`next` 上也红 |
| `RuntimeViewerAppCoreTests` | 开源配置 1329 个、官方配置 1335 个，都全部通过；开源配置再跑一轮时有一条计时用例失败，单独重跑三次都通过 |
| 侧栏过滤耗时 | 11 项中位数是旧实现的 0.98–1.03 倍（同一台机器，新旧交替各三次） |
| 官方 Debug 工作区 | macOS、iOS 编译通过，锁文件没有被改动 |
| Distribution 工作区 Release | x86_64 与 arm64 编译通过，锁文件没有被改动，IDEKit 的编译参数里有 `-DAppleInternal` |
| Tuist | `check` 与 Debug 编译通过；缓存里的 IDEKit 引用了只有 `AppleInternal` 才用到的两个符号 |
| 开源工作区 | 不带任何凭据编译 macOS 通过，解析到 IDEKit `0.1.2`，没有解析到任何私有包；`RuntimeViewerPackages` 与 `RuntimeViewerCommandLine` 同样条件下能解析 |

没做的验证：agent 没有打开过界面；iOS 只编译、没运行；没有在 macOS 15 与 26 上跑过。

## 后续项

- **把本仓库的外壳测试搬进 IDEKit**：约 300 个用例现在只在本仓库跑，别的使用方改库时跑不到。搬过去要去掉业务类型，工作量不小。
- **接入分栏选择浮层、代码片段画廊与编辑器底栏**：三者 2026-12-23 已进 IDEKit 的 `main`，还没有发版。等它发下一个版本再另写提案；那一版要求 AppKitPlus `0.31.0` 以上，下限要一起抬。
- **读不出来的最近过滤没有日志**：库里直接忽略；需要时给它加一个失败回调。
- **Tuist 的 `RuntimeViewer Tests` 编不过**：`next` 上本来就这样，`RuntimeViewerCoreTests` 从 2026-12-10 起用 `@testable import ObjCIndexing`，而第三方包在 Debug 下没有可测性。照 IDEKit 加一条例外就能编过，但索引库开了可测性会少一些优化，要先量 Debug 下的索引耗时。
- **`HUDView`、`FloatingPlatterView`、`CenteringClipView`**：仍留在本仓库，要不要换另定。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-23 | Created as Draft | 窗口外壳已抽成 IDEKit 并发布 `0.1.0`，上一批控件落地后接着换它 |
| 2026-12-23 | 可选工序：用了带验收，没用独立方案对比与做小实验 | 看得见的地方多，逐步验收；库的接口已定，新旧代码逐个比过；iOS 能否使用已由类型检查回答 |
| 2026-12-23 | 模型层与视图层都换 | 只换视图会留下两份同名模型，同时用到两边的文件要加转换，模型的修复仍要改两遍 |
| 2026-12-23 | IDEKit 从已推送的 `main` 先发 `0.1.1` | 只含平台声明与文档清理，不必等那两个还没验收的功能 |
| 2026-12-23 | IDEKit 文档里的反汇编地址保留 | 公开的本仓库文档里已有大量同类地址，以后核对 Xcode 行为要用 |
| 2026-12-23 | 否决给库里的类型起同名别名 | App 文件经两条路径看到 `IDEKitCore`，同名别名会报歧义 |
| 2026-12-23 | 现有测试不随代码删除 | IDEKit 自己的用例少得多，删掉会失去覆盖 |
| 2026-12-23 | 用户批准，开始实现 | 包括修改 IDEKit 并发布 `0.1.1`，以及验收通过后、合进 `next` 之前把它转为公开仓库 |
| 2026-12-23 | 可选工序：每步在当前会话里做，不交给 subagent | 新旧代码的对比都已在会话与提案里，多数步骤是换名字与删文件 |
| 2026-12-23 | 步骤 4–7 合成一个提交 | 再导出 `IDEKit` 之后，`RuntimeViewerAppUI` 与 App 里同名的适配器、标签容器会报歧义，不能分批编译 |
| 2026-12-23 | 测试用 `@testable import IDEKit` | 库的可测入口多为 `package` 级；这样现有用例不必删减 |
| 2026-12-23 | 删掉「焦点栏不在分栏里就中止进程」一条用例 | 库的分栏字典只能由它自己改，外面造不出这个状态 |
| 2026-12-23 | 删掉 `ToolbarActivityStateTests` 里两条用例 | 它们测的是两个活动状态类型之间的逐字段拷贝与相等性，两个类型合成一个之后不存在了 |
| 2026-12-23 | IDEKit 再发 `0.1.2`，本仓库的下限跟到它 | 审查发现 `0.1.1` 的过滤框每按一个键就过滤一次；同一版带上最近查询菜单的修正。用户批准发布 |
| 2026-12-23 | 转公开之前先删 IDEKit 远端两条没验收的功能分支 | 它们会随仓库一起公开，文档也没清理。本机的分支与工作树保留 |
| 2026-12-23 | IDEKit 转为公开 | 验收全部通过。转之前从远端删掉三条还没验收的功能分支，它们当天由 IDEKit 自己的会话落地进 `main` |
| 2026-12-23 | 不另写使用指南与实现说明 | IDEKit 有自己的两份指南；本仓库的规则写进各级 `AGENTS.md`，新术语已登记进术语表 |
| 2026-12-23 | 实现完成，待用户看过后收尾 | 三轮独立审查做完，界面还没有打开看过 |
| 2026-12-23 | Implemented | 用户确认收尾，落地为 0142；后续项登记进提案索引的「暂缓的后续项」 |
