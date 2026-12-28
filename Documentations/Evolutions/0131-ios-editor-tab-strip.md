# 0131 - iOS 的编辑区标签条

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-14
- **最后更新**: 2026-12-15
- **所属愿景**: [iOS 版功能对齐](../Visions/IOSFeatureParity.md)（第五步「5a 导航」里的标签部分：0128 用菜单先顶上，这一篇换成 Mac 那样的标签条；与 5e 的多栏编辑区无关，标签条属于栏，以后多栏时每栏一条）
- **关联提案**: [0128-ios-tabs-history-and-content-jumps](0128-ios-tabs-history-and-content-jumps.md)（iOS 的标签与历史，导航栏上的标签按钮由本篇取代）、[0118-appkitplus-tab-bar](0118-appkitplus-tab-bar.md)（Mac 编辑栏的标签栏，行为照它）、[0076-editor-panes](0076-editor-panes.md)（标签模型）、[0132-ios-sidebar-navigators](0132-ios-sidebar-navigators.md)（同批的另一篇：iOS 侧栏的书签、Find 与 Report）
- **实现分支 / PR**: `feature/ios-editor-tab-strip`，从 `next` 切出，worktree `.worktrees/RuntimeViewer-IOSEditorTabStrip`
- **配套文档**: 无单独文档；规则写进 `RuntimeViewerUsingUIKit/AGENTS.md` 的 Navigation 一节；自审记录 [`KnownIssues/2026-12-14-ios-editor-tab-strip-review-findings.md`](../KnownIssues/2026-12-14-ios-editor-tab-strip-review-findings.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

iOS、越狱版与 visionOS 的内容页导航栏下面多一条标签条，和 Mac 编辑栏的标签栏一样：窗口有两个以上标签时出现，点一下切换，当前标签上有关闭按钮，长按弹出与 Mac 相同的标签命令，按住拖动可以排序，条尾的「+」新建标签。导航栏上原来的标签菜单按钮去掉。iPad 外接键盘可以用 ⌘T、⌘W、⌘⇧[ 与 ⌘⇧]。iPhone 与 iPad 一样。Mac 版不变。

## 动机

完整动机见愿景《[iOS 版功能对齐](../Visions/IOSFeatureParity.md)》。这一步特有的：

- **标签藏在菜单里，看不见也不顺手。** 0128 把标签做成每页导航栏最右侧的一个按钮（`ContentNavigationController.makeTabsItem()`，`RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Content/ContentNavigationController.swift:94-107`）：有几个标签、当前是哪个，不点开菜单看不到；切换一次要点两下；关掉非当前的标签要先切过去（菜单里的 Close Tab 只作用于当前标签，`:132-143`）；排序做不到。Mac 上同样的操作都在标签栏上一步完成。
- **AppCore 早就给出了标签栏要的一切，iOS 只用了一半。** `EditorPaneViewModel` 输出 `tabBarSnapshot` 与 `isTabBarHidden`，接受 `tabSelected`、`tabClosed`、`tabCommandChosen`、`tabsReordered`、`newTabClicked`（`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/EditorArea/EditorPaneViewModel.swift:23-55, 114-134`）；iOS 没用 `tabsReordered`、`isTabBarHidden`，标签的长按命令只有 Close Tab 与 Close Other Tabs 两项。

## 前期调研

- **Mac 的标签栏怎么做的**：每栏一条 AppKitPlus 的 `NSTabBar`，由 `EditorTabBarAdapter` 把 `TabBarSnapshot` 放上去，回报选中、关闭与新顺序（`RuntimeViewerPackages/Sources/RuntimeViewerAppUI/EditorArea/EditorTabBarAdapter.swift:8-80`）；规则是「任何一栏有第二个标签，每栏都显示标签栏」（`EditorPaneViewModel.swift:226-229`）；标签的右键菜单来自 `commands(forTab:)`：Close Tab、Close Other Tabs、Close Tabs to the Right，再加标签上对象的命令（`:57-77`）；没有「+」按钮，新建标签走 File › New Tab（⌘T），上一个 / 下一个标签是 ⌘⇧[ / ⌘⇧]（`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/App/MainMenuController.swift:320-330`，实现在 `Main/MainWindowController.swift:463-480`，按当前栏的标签数取模）。标签命令的菜单标题现在是 Mac 窗格控制器里的 `fileprivate` 扩展（`EditorArea/EditorPaneViewController.swift:658-676`）。
- **UIKitPlus 没有标签栏**：AppKitPlus 的 `Tab Bar` 模块不编进 UIKitPlus（`AppKitPlus/Documentations/FeatureMap.md` 「Tab Bar」一节：「不编进 UIKitPlus」）。iOS 要自己做一条。
- **iOS 没有公开的「导航栏下方挂视图」接口**：iOS 27.2 SDK 的 `UINavigationItem.h` 里没有 palette 一类的公开属性（只有 `subtitleView`、`largeSubtitleView` 等标题区的）。所以标签条要自己摆在导航栏下面。
- **内容页现在钉在安全区里**：SourceEditor 页与文本页都把内容视图钉在 `view.safeAreaLayoutGuide` 上（`Content/ContentSourceEditorViewController.swift:93-97`），内容不会从导航栏下滚过。给页面加 `additionalSafeAreaInsets.top`，内容就从标签条下面开始。
- **XCoordinator 占着导航控制器的 delegate**：`ContentCoordinator` 是 `NavigationCoordinator`（`Content/ContentCoordinator.swift:23-38`），XCoordinator 会把根导航控制器的 `delegate` 设成自己的动画 delegate，所以内容导航控制器不能靠 `UINavigationControllerDelegate` 得知推入的页面。
- **小实验：标签条挂在导航控制器上，推入、退出页面时会不会动？折叠成一栏时呢？** —— 做法：一次性 UIKit App（`/tmp/spikes/ios-tab-strip/`，不是项目代码），双栏 `UISplitViewController`、侧栏代理照 RV 返回 `.primary`、经 `show(.secondary)` 把内容带到前面，标签条作为导航控制器 `view` 的子视图摆在可见导航栏下方；CADisplayLink 每帧记下标签条在窗口里的位置、命中测试，iOS 27.2 模拟器上 iPhone 17 Pro 与 iPad Pro 11 各跑一遍。结论：
  - iPad 展开时，内容页之间推入、退出，标签条始终在 `(0, 86, 834, 36)`，点击都落在标签条上。
  - **分栏一开始就折叠时（iPhone），UIKit 不是把内容页搬进侧栏的栈，而是把整个内容导航控制器嵌进侧栏的栈**（`primary=[ListPage, Nav(secondary)[ContentPage A]]`），内容导航控制器自己的导航栏被藏到屏幕外（`ownBar=(-116,-62)`）、显示的是外层那条。照自己那条栏定位的标签条因此跑到屏幕外；改为「自己的栏隐藏时取外层导航控制器的栏底边」后，标签条在 `(0, 116, 402, 36)`，内容页之间推入、退出纹丝不动且点得到；从列表推入内容、退回列表时，标签条跟着整块内容一起滑进滑出。
  - iPad 用 trait 覆盖从展开变折叠再展开：折叠时内容导航控制器离开屏幕、页面仍在它自己的栈里；展开后标签条回到原处。
  - 背景三种都截了图：没有背景、也不挂滚动边缘交互时，从下面滚过的正文和标签文字叠在一起；不透明背景是一条突兀的色带；挂上 iOS 26 的 `UIScrollEdgeElementContainerInteraction`（`edge = .top`、`scrollView` 设为页面的滚动视图）时，系统的滚动边缘模糊一直延伸到标签条底边，和系统栏一个样子。
  - 证据：`run.sh <udid> iphone interaction` → 日志 `/Volumes/DerivedData/Agents.noindex/claude/Spikes/ios-tab-strip/results/iphone-interaction/log.txt` 中 `STACKS … primary=Nav(primary)[ListPage(Objects…),Nav(secondary)[ContentPage(A…)]]`、`FRAME collapsed.contentToContent.push … strip=(0.0,116.0,402.0,36.0) … hitInStrip=yes`；截图在同目录。实验不在项目仓库里，没有分支。
  - iOS 26.5 的 iPhone 上同样跑了一遍：折叠时同样嵌套，标签条在 `(0, 116, 402, 36)`，推入、退出不动且点得到（`results/iphone265-interaction/log.txt`）。
  - 没验证到：手指侧滑返回到一半取消（模拟器里驱动不了）；iOS 18–25（本机没有这几个运行时）——这些系统上折叠时若改为把页面搬到侧栏的栈，标签条就不会出现，而导航栏的标签按钮已去掉。
- **现有注释与实测不符**：`ContentCoordinator` 与 `RuntimeViewerUsingUIKit/AGENTS.md` 都说折叠时「把页面搬到侧栏的栈上」（`Content/ContentCoordinator.swift:28-31, 54-59`）。实测是整个内容导航控制器被嵌进去；代码按「页面在哪个导航控制器上」去找，两种情况都对，只是文字要改。

## 提议方案

### 标签条长什么样、放在哪

- 每个内容栏（一个编辑栏）一条标签条，高 36 点，横贯内容栏，紧贴在**可见的那条导航栏**的底边：内容导航控制器自己的栏显示时取它，折叠嵌进侧栏的栈时取外层侧栏导航控制器的栏。它是内容导航控制器 `view` 的子视图、排在最上层，所以内容页之间推入、退出时不动；折叠时随整块内容一起进出。
- 显示规则照 Mac：编辑区里有任何一栏有两个以上标签就显示（`EditorPaneViewModel.Output.isTabBarHidden`），只有一个标签时整条隐藏、不占地方。
- 显示时，内容栏里每一页的 `additionalSafeAreaInsets.top` 等于标签条高度，内容从标签条下面开始；隐藏时归零。由内容导航控制器统一设：标签条显隐变化时设一遍栈上全部页面，新页面在它布局前设好（覆写 `pushViewController(_:animated:)` 与 `setViewControllers(_:animated:)`，不用 delegate，见调研）。
- 背景透明，压在页面自己的背景（主题色）上。iOS 26 起再挂 `UIScrollEdgeElementContainerInteraction`（`edge = .top`），`scrollView` 跟着栈顶页面的滚动视图走（页面经 `ContentNavigationStackPage.edgeEffectScrollView` 交出，占位页没有就是 `nil`）：今天页面钉在安全区、内容不会从标签条下滚过，这一步不影响外观；页面以后改成铺满时边缘效果自然盖住标签条，不必回头改。
- 标签等宽铺满可用宽度，单个标签最窄 120 点；放不下时整排横向滚动，当前标签总滚到可见处。每个标签是一个胶囊：图标（`TabBarItem.iconDescriptor`，与 Mac 标签栏、0128 的标签菜单同一来源）加标题，标题过长截尾。当前标签胶囊填充、文字用主色；其余不填充、文字用次要色。
- 当前标签的前端有关闭按钮（`xmark`）；其余标签在 iPad 指针悬停时也显示关闭按钮（Mac 是悬停才显示）。
- 条尾固定一个「+」按钮（不随标签滚动）：新建标签。Mac 没有这个按钮，因为它有菜单栏与 ⌘T；iOS 多数时候没有键盘，标签条隐藏时开新标签靠对象长按菜单里的 Open in New Tab。

### 交互

- **点标签**：切换到它（`tabSelected` → `.switchTab`）。点当前标签什么也不发。
- **关闭按钮**：`tabClosed` → `.closeTab`。标签条自己不删标签，只回报，删不删、选中哪个以下一份快照为准（`EditorArea.closeTab(_:)` 选后一个、最后一个则选前一个），所以不需要 Mac 适配器那套「路由拒绝就放回去」的逻辑。
- **长按**：弹出标签命令菜单，标题是被长按的标签名，内容来自 `commands(forTab:)`：Close Tab、（有别的标签时）Close Other Tabs、（不是最后一个时）Close Tabs to the Right，再一段是标签上对象的命令，单栏窗口里只给单栏能执行的（没有 Open in Next Editor Pane；Find Type References 跟随 `RuntimeObjectAction.actionsInSinglePaneWindow(for:)`，侧栏导航器那篇落地后会出现）。命令走 `tabCommandChosen`。
- **按住后拖动**：排序。系统的长按菜单与拖动共用一次按压：按住不动弹菜单，按住拖动就开始拖（UIKit 集合视图的拖放交互），松手时把新顺序交给 `tabsReordered`，`EditorPaneViewModel.movedTab(from:to:)` 算出移动的那一个，发 `.moveTab`。
- **「+」**：`newTabClicked` → `.newTab`。
- **外接键盘（iPad）**：⌘T 新建标签；⌘W 关闭当前标签，只在本栏有两个以上标签时生效（否则不接，让系统的 Close Window 处理）；⌘⇧[ 与 ⌘⇧] 切到上一个 / 下一个标签，首尾相接。命令挂在 `MainSplitViewController` 上，侧栏有焦点时也能用，转给内容导航控制器；上一个 / 下一个的算法搬进 `EditorPaneViewModel`（新输入 `adjacentTabRequested`），可测试。
- 无障碍：每个标签是一个按钮元素，标签名作标签，当前标签带 selected 特征；关闭按钮读作「Close Tab」；「+」读作「New Tab」。

### 导航栏与其余部分

- 去掉导航栏上的标签按钮与它的菜单，每页的窗格按钮只剩前进键（`makePaneBarButtonItems()` 返回一个）。
- `EditorPaneViewModel` 增加 `allowsMultipleEditorPanes`（默认 `true`，Mac 不变）；iOS 的编辑区协调器传 `false`，`commands(forTab:)` 的对象命令随之走单栏的那一份。
- 标签命令的标题与图标从 Mac 窗格控制器的 `fileprivate` 扩展搬进 AppUI（`EditorTabCommand+Menu.swift`），两端共用，Mac 的菜单不变。
- 标签条的数值（高度、标签最窄宽度、间距、「+」的宽度）与「等宽铺满、放不下就按最窄宽度滚动」的宽度计算放在 AppCore 的 `EditorTabStripMetrics`，和 Mac 的 `EditorPaneBarMetrics` 一样由测试钉住；视图只按它摆。
- 通用的标签条视图 `TabStripView` 不认识 `DocumentTab`，放 `RuntimeViewerUI` 新开的 `UIKit/` 目录；把快照放上去、把操作回报成 `DocumentTab.ID` 的 `EditorTabStripAdapter` 放 AppUI 的 `EditorArea/`，与 Mac 的 `EditorTabBarAdapter` 对称。

### 非目标

- **多栏编辑区**：5e 一篇做；标签条已属于栏，届时每栏一条，不用改结构。
- **iPadOS 菜单栏里的标签菜单项**：这次只加键盘命令（⌘ 按住时的快捷键浮层里看得到）；菜单栏要动 `AppDelegate` 的 `buildMenu(with:)`，与其他菜单项一起另做。
- **标签拖出成新窗口、拖进别的窗口**：Mac 的标签栏也不支持跨窗口。
- **标签的悬停预览、标签总览网格（Safari 那种）**：Mac 没有。
- **非当前栏的标签变暗**：iOS 只有一栏，永远是焦点栏。
- **iOS 18–25 上的外观专门调整**：标签条在那些系统上同样工作，只是没有滚动边缘效果，背景透明压在主题色上；本机没有运行时验证，不为它另做样式。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/EditorArea/EditorTabStripMetrics.swift` · `EditorTabStripMetrics` | 新增 | 标签条高度 36、标签最窄 120、间距、上下留白、「+」宽度；`itemWidth(forItemCount:rowWidth:)` | 数值与宽度规则可测，视图只照着摆 | 1 |
| `…/RuntimeViewerAppCore/EditorArea/EditorPaneViewModel.swift` · `EditorPaneViewModel` | 修改 | `init` 加 `allowsMultipleEditorPanes: Bool = true`；`commands(forTab:)` 在 `false` 时对象命令走 `actionsInSinglePaneWindow(for:)`；`Input` 加 `adjacentTabRequested: Signal<EditorTabDirection>`（默认 `.empty()`），首尾相接，一个标签时不发路由 | 单栏窗口的标签菜单；键盘切换标签的逻辑进可测的 ViewModel | 1 |
| `…/RuntimeViewerAppCore/EditorArea/EditorTabDirection.swift` · `EditorTabDirection` | 新增 | `enum EditorTabDirection { case previous, next }` | `adjacentTabRequested` 的值 | 1 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/EditorTabCommandTests.swift` | 修改 | 单栏时标签命令不含 Open in Next Editor Pane；上一个 / 下一个首尾相接；一个标签时不发路由 | 验收 | 1 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/EditorTabStripMetricsTests.swift` | 新增 | 等宽铺满、到最窄宽度为止、零个标签 | 验收 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/EditorArea/EditorTabCommand+Menu.swift` · `EditorTabCommand.menuTitle` / `menuImage` | 新增 | 从 Mac 窗格控制器搬来，改为 `public`，AppKit 与 UIKit 两份图像类型都用 `NSUIImage` | 两端菜单标题一致 | 2 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/EditorArea/EditorPaneViewController.swift` · `EditorTabCommand` 扩展 | 删除 | 删掉 `fileprivate` 的 `menuTitle` / `menuImage`，改用 AppUI 的 | 只留一处 | 2 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/EditorTabCommandMenuTests.swift` | 新增 | 关闭类命令的 Xcode 标题、没有图标；对象命令沿用自己的 | 验收 | 2 |
| `RuntimeViewerPackages/Sources/RuntimeViewerUI/UIKit/TabStripView.swift` · `TabStripView` | 新增 | UIKit 标签条：横向集合视图（diffable data source，按标识符比对）、标签胶囊单元格、当前标签的关闭按钮与指针悬停、「+」、长按菜单提供者、拖动排序回报、当前标签滚到可见；全部回调用闭包，不依赖 RxSwift | 通用视图进 RuntimeViewerUI | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerUI/UIKit/TabStripView+Cell.swift` · `TabStripView.Cell` | 新增 | 标签单元格：图标、标题、关闭按钮、选中态、无障碍 | 同上 | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/EditorArea/EditorTabStripAdapter.swift` · `EditorTabStripAdapter` | 新增 | 把 `TabBarSnapshot` 放上 `TabStripView`，回报 `tabSelected` / `tabClosed` / `tabsReordered` / `newTabClicked`（`Signal<DocumentTab.ID>` 等）；`menuProvider` 交给控制器建菜单 | 与 Mac 的 `EditorTabBarAdapter` 对称，UI 胶水进 AppUI | 4 |
| `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Content/ContentNavigationController.swift` · `ContentNavigationController` | 修改 | 持有 `TabStripView` 与适配器并绑定 `tabBarSnapshot`、`isTabBarHidden`、`tabsReordered`、`tabCommandChosen`（标签长按菜单）；`viewDidLayoutSubviews` 把标签条摆在可见导航栏底边；给页面设 `additionalSafeAreaInsets.top`（覆写推入与整栈替换）；iOS 26 起挂滚动边缘交互；删掉标签按钮与标签菜单，`makePaneBarButtonItems()` 只返回前进键；暴露新建 / 关闭 / 上一个 / 下一个四个命令给分栏控制器 | 标签条的宿主 | 5 |
| `…/Content/ContentNavigationStackPage.swift` · `ContentNavigationStackPage` | 修改 | 加 `edgeEffectScrollView: UIScrollView? { get }`（默认 `nil`）；注释改为「窗格的按钮只有前进键」 | 滚动边缘交互要页面的滚动视图 | 5 |
| `…/Content/ContentSourceEditorViewController.swift`、`…/Content/ContentTextViewController.swift` | 修改 | 实现 `edgeEffectScrollView`（SourceEditor 的编辑视图、`UITextView`） | 同上 | 5 |
| `…/EditorArea/EditorAreaCoordinator.swift` · `EditorAreaCoordinator` | 修改 | 建 `EditorPaneViewModel` 时传 `allowsMultipleEditorPanes: false` | 单栏窗口的标签菜单 | 5 |
| `…/Content/ContentCoordinator.swift` | 修改 | 注释：折叠时是整个内容导航控制器嵌进侧栏的栈，页面仍在它自己的栈上 | 与实测一致 | 5 |
| `…/Main/MainSplitViewController.swift` · `MainSplitViewController` | 修改 | `keyCommands`：⌘T、⌘W、⌘⇧[、⌘⇧]，转给内容导航控制器；`canPerformAction` 在只有一个标签时不接 ⌘W 与上 / 下一个；doc comment 更新 | 侧栏有焦点时也能用 | 6 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Presentation/SystemSymbol.swift` · `squareOnSquare`、`xmark` | 删除 | 只给旧的标签按钮与 Close Tab 菜单项用，已无引用；`SystemSymbolTests` 的名单同步 | 不留死代码 | 5 |
| `…/RuntimeViewerAppCore/EditorArea/TabBarSnapshot.swift`、`EditorPaneViewModel.swift` | 修改 | 注释从「标签按钮」改为标签条 | 与代码一致 | 5 |
| `RuntimeViewerUsingUIKit/AGENTS.md` | 修改 | Navigation 一节：「Forward and Tabs belong to the pane」改写为前进键加标签条；新增标签条一条（摆放、可见导航栏、页面的安全区、嵌套的实测、键盘）；折叠时的描述改为嵌套 | 规则文档与代码同批 | 7 |
| `AGENTS.md`（根） | 修改 | Package Structure 里 `RuntimeViewerUI` 一行补「UIKit 视图在 `UIKit/`」 | 新目录 | 7 |
| `Documentations/Visions/IOSFeatureParity.md` | 修改 | 相关提案表加一行；5a 的描述补「标签条取代标签菜单」 | 愿景跟进 | 7 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记提案 | 索引 | 7 |

## 架构图

改了什么（模块与类型）：

```text
RuntimeViewerAppCore/EditorArea
  ~ EditorPaneViewModel            + allowsMultipleEditorPanes, + Input.adjacentTabRequested
  + EditorTabDirection
  + EditorTabStripMetrics          (heights, widths, scrolling rule)

RuntimeViewerAppUI/EditorArea
  + EditorTabCommand+Menu          (moved from the Mac pane controller)
  + EditorTabStripAdapter          (UIKit)  TabBarSnapshot -> TabStripView, actions -> DocumentTab.ID
    EditorTabBarAdapter            (AppKit, unchanged)

RuntimeViewerUI
    AppKit/...
  + UIKit/TabStripView, TabStripView.Cell

RuntimeViewerUsingUIKit (iOS / jailbroken / visionOS)
  ~ ContentNavigationController    hosts TabStripView; - Tabs bar item and menu
  ~ ContentNavigationStackPage     + edgeEffectScrollView
  ~ EditorAreaCoordinator          EditorPaneViewModel(allowsMultipleEditorPanes: false)
  ~ MainSplitViewController        + key commands
```

数据流（点一个标签到屏幕换页）：

```text
TabStripView (tap)
  -> EditorTabStripAdapter.tabSelected : Signal<DocumentTab.ID>
  -> EditorPaneViewModel.Input.tabSelected
  -> documentState.selectionRouter.trigger(.switchTab(id))
  -> DocumentState.editorArea changes
       -> EditorPaneViewModel.Output.tabBarSnapshot -> adapter.apply(snapshot) -> TabStripView
       -> MainCoordinator.followSelectionRoutes -> EditorAreaCoordinator.apply(route)
          -> ContentCoordinator.synchronize(after:) -> stack replaced (no animation across tabs)
```

摆放（折叠与展开两种情况下标签条挂在哪）：

```text
expanded (iPad)                          collapsed (iPhone, narrow iPad window)
UISplitViewController                    UISplitViewController
  primary: SidebarNavigationController     primary: SidebarNavigationController
  secondary: ContentNavigationController     [ SidebarRootPage, ..., ContentNavigationController ]  <- nested
    navigationBar (visible)                     navigationBar of the sidebar (visible)
    + TabStripView  y = own bar.maxY            ContentNavigationController
    pages (safe area + 36)                        navigationBar (hidden, off screen)
                                                  + TabStripView  y = outer bar.maxY
                                                  pages (safe area + 36)
```

## 界面原型图

线框图（iPhone，有三个标签，第二个是当前标签）：

```text
┌─ ContentNavigationController : UINavigationController (nested in the sidebar's stack) ─┐
│ UINavigationBar (the sidebar's)   [<]   UIView           [>]                            │
├─ + TabStripView : UIView (36 pt) ─────────────────────────────────────────────────────┤
│ ┌ UICollectionView (horizontal, scrolls when tabs < 120 pt) ─────────────┐  ┌──────┐  │
│ │ [ C NSObject ] [(x) C UIView ] [ C UIViewController ]                   │  │  +   │  │
│ └─────────────────────────────────────────────────────────────────────────┘  └──────┘  │
├─ ContentSourceEditorViewController (safe area top + 36) ───────────────────────────────┤
│ @interface UIView : UIResponder ...                                                     │
│ ...                                                                                     │
└─────────────────────────────────────────────────────────────────────────────────────────┘
```

只有一个标签时：标签条整条隐藏，页面的安全区不加，导航栏下直接是内容（与今天相同，只是导航栏右侧少了标签按钮）。

层级树：

```text
  ContentNavigationController : UINavigationController     bound to EditorPaneViewModel
    UINavigationBar
      UINavigationItem (per page)
~       rightBarButtonItems: [Forward]                      - Tabs item removed
+   TabStripView : UIView                                   adapter: EditorTabStripAdapter
+     UICollectionView (horizontal)                         dataSource: UICollectionViewDiffableDataSource<Int, AnyHashable> (TabStripView)
+                                                           delegate, dragDelegate, dropDelegate: TabStripView
+       TabStripView.Cell : UICollectionViewCell            tap -> selectionHandler -> adapter.tabSelected
+         closeButton : UIButton                            -> closeHandler -> adapter.tabClosed
+         iconView : UIImageView                            TabBarItem.iconDescriptor
+         titleLabel : UILabel                              TabBarItem.title
+       (long press)  UIContextMenuConfiguration            menuProvider -> commands(forTab:) -> tabCommandChosen
+       (drag)        reorder                               reorderHandler -> adapter.tabsReordered
+     addButton : UIButton  (plus)                          -> addHandler -> adapter.newTabClicked
+     UIScrollEdgeElementContainerInteraction (iOS 26+)     scrollView: top page's edgeEffectScrollView
    pages: ContentSourceEditorViewController / ContentTextViewController / ContentPlaceholderViewController
~     additionalSafeAreaInsets.top = 36 while the strip shows
```

## 详细设计

AppCore：

```swift
public enum EditorTabDirection: Sendable {
    case previous
    case next
}

public enum EditorTabStripMetrics {
    public static let height: CGFloat = 36
    public static let minimumItemWidth: CGFloat = 120
    public static let itemSpacing: CGFloat = 6
    public static let horizontalInset: CGFloat = 8
    public static let verticalInset: CGFloat = 3
    public static let addButtonWidth: CGFloat = 36

    /// Every tab as wide as the others, filling the row the strip measures from its own layout
    /// (inside the safe area); never narrower than `minimumItemWidth`, beyond which the row scrolls.
    public static func itemWidth(forItemCount itemCount: Int, rowWidth: CGFloat) -> CGFloat
}

extension EditorPaneViewModel {
    public init(paneID: EditorPane.ID, documentState: DocumentState, router: any Router<EditorAreaRoute>, allowsMultipleEditorPanes: Bool = true)

    public struct Input {
        // existing fields unchanged
        /// ⌘⇧[ / ⌘⇧] in the iOS family: the tab before or after the active one, wrapping around.
        @Init(default: Signal<EditorTabDirection>.empty())
        public let adjacentTabRequested: Signal<EditorTabDirection>
    }
}
```

`adjacentTabRequested`：取本栏的标签数，少于两个不发；否则 `(activeTabIndex ± 1 + count) % count`，发 `.switchTab(tabs[index].id)`，与 Mac 的 `MainWindowController.selectTab(offsetFromActiveTab:)` 同一规则（Mac 这次不改去用它）。

RuntimeViewerUI（不依赖 RxSwift，只用闭包，与 `RuntimeViewerUI` 里其他视图一致）：

```swift
#if canImport(UIKit) && !os(watchOS)
public final class TabStripView: UIView {
    public struct Item: Hashable {
        public let identifier: AnyHashable
        public let title: String
        public let image: UIImage?
        // The data source keys cells by `identifier`, so a retitled tab keeps its cell; an item
        // compared whole tells `apply` which cells to reconfigure.
    }

    public var selectionHandler: ((AnyHashable) -> Void)?
    public var closeHandler: ((AnyHashable) -> Void)?
    public var reorderHandler: (([AnyHashable]) -> Void)?
    public var addHandler: (() -> Void)?
    public var menuProvider: ((AnyHashable) -> UIMenu?)?

    /// The tabs in order and the selected one; animates insertions, removals and moves, and scrolls
    /// the selected tab into view.
    public func apply(items: [Item], selectedIdentifier: AnyHashable?, animated: Bool)
}
#endif
```

AppUI：

```swift
#if canImport(UIKit) && !os(watchOS)
@MainActor
public final class EditorTabStripAdapter: NSObject {
    public init()                          // makes the strip, measured by EditorTabStripMetrics
    public let tabStripView: TabStripView
    public func apply(_ snapshot: TabBarSnapshot)
    public var tabSelected: Signal<DocumentTab.ID> { get }
    public var tabClosed: Signal<DocumentTab.ID> { get }
    public var tabsReordered: Signal<[DocumentTab.ID]> { get }
    public var newTabClicked: Signal<Void> { get }
    /// Asked as a tab is long-pressed; the content navigation controller builds the menu from
    /// `EditorPaneViewModel.commands(forTab:)`.
    public var menuProvider: ((DocumentTab.ID) -> UIMenu?)?
}
#endif

extension EditorTabCommand {
    public var menuTitle: String     // Close Tab, Close Other Tabs, Close Tabs to the Right, or the action's title
    public var menuImage: NSUIImage? // nil for the closing commands, the action's image otherwise
}
```

摆放的规则（`ContentNavigationController.viewDidLayoutSubviews`）：

```swift
let visibleNavigationBar = (isNavigationBarHidden || navigationBar.isHidden)
    ? (navigationController?.navigationBar ?? navigationBar)
    : navigationBar
let stripTop = visibleNavigationBar.convert(visibleNavigationBar.bounds, to: view).maxY
tabStripView.frame = CGRect(x: 0, y: stripTop, width: view.bounds.width, height: EditorTabStripMetrics.height)
view.bringSubviewToFront(tabStripView)
```

## 影响

### 用户可见变化

- iOS、越狱版、visionOS：窗口有两个以上标签时，内容页导航栏下出现标签条，可以直接点选、关闭、长按出命令、拖动排序、「+」新建。
- 导航栏右侧的标签按钮（两个方块的图标）去掉。原来在它菜单里的操作都有去处：切换与关闭在标签条上；New Tab 在标签条的「+」、对象长按菜单的 Open in New Tab 与 ⌘T；Close Other Tabs 在标签的长按菜单里。只有一个标签时没有「新建空标签」的按钮，这与 Mac 一致（Mac 靠菜单与 ⌘T），开新标签通常就是把某个对象开到新标签。
- 标签的长按菜单比原来多了 Close Tabs to the Right 与标签上对象的命令。
- iPad 外接键盘：⌘T、⌘W、⌘⇧[、⌘⇧]。
- Mac：无变化（标签命令的标题搬了家，文字不变）。

### 可发现性

标签条一出现就看得见，不用设置。第一个标签之外的标签总是从「Open in New Tab」来的（侧栏行与内容区链接的长按菜单），开出第二个标签时标签条随之出现，用户自然看到。键盘命令在按住 ⌘ 的快捷键浮层里列出。

### 平台与最低版本

最低系统不变（iOS 18、visionOS 2）。滚动边缘交互只在 iOS 26 / visionOS 26 起挂上，更早的系统标签条照样工作、没有边缘模糊。tvOS 不编这部分（App 没有 tvOS 版）。

## 落地步骤

1. **AppCore：标签条的数值与 ViewModel 的两处补充**（完成） —— 改动地图第 1–5 行
   - 行为：`itemWidthFillsTheRowEqually`；`itemWidthStopsAtTheMinimum`；`emptyRow`；`singlePaneWindowTabCommands`；`loneTabCommands`（多栏不变）；`nextTabWrapsAround`；`previousTabWrapsAround`；`adjacentTabWithOneTabDoesNothing`；`adjacentTabIdentifierWrapsAround`
2. **AppUI：标签命令的标题搬进来**（完成） —— 第 6–8 行
   - 行为：`closingCommandsMatchXcode`；`imagesFollowTheCommand`；Mac 标签右键菜单的标题与图标不变；Mac App 照常编过
3. **RuntimeViewerUI：`TabStripView`**（完成） —— 第 9–10 行
   - 行为：放上一组标签、选中的高亮且滚到可见；标题变化不换单元格；删一个标签带动画；点标签回报标识符、点当前标签不回报；关闭按钮只在当前标签（与指针悬停的标签）上；长按弹出 `menuProvider` 给的菜单；拖动松手时标签就挪到落点、再回报新顺序，同样的列表再来不重排；行与「+」留在安全区内；iOS、越狱版与 visionOS 编过（UIKit 代码在 macOS 的单元测试里跑不了，交互要在模拟器或真机上看）
4. **AppUI：`EditorTabStripAdapter`**（完成） —— 第 11 行
   - 行为：快照按 `DocumentTab.ID` 对上标签；四种操作回报成对应的信号；没有用户操作时不发任何信号
5. **iOS：内容导航控制器挂上标签条，去掉标签按钮**（完成） —— 第 12–16、18–19 行
   - 行为：两个以上标签时标签条出现在可见导航栏下、页面内容从它下面开始；一个标签时隐藏且页面不留空；推入、退出内容页时标签条不动；iPhone 折叠时标签条在侧栏导航栏下；导航栏右侧只剩前进键；单栏窗口的标签菜单里没有 Open in Next Editor Pane
6. **iOS：键盘命令**（完成） —— 第 17 行
   - 行为：⌘T 新建；⌘W 在两个以上标签时关当前标签、一个标签时不接；⌘⇧[ / ⌘⇧] 首尾相接地切换；侧栏有焦点时同样有效
7. **文档**（完成） —— 第 20–23 行
   - 行为：AGENTS.md、愿景、索引与代码一致；Wiki 没有 iOS 页面，不改

每步之后：`RuntimeViewerPackages` 的包测试（经 `queued-build`，agent 专属 scratch 路径），iOS、越狱版与 visionOS 三个 scheme 各编一遍，Mac App 编一遍。界面在模拟器上的实测要另外取得授权，届时用 iPhone 与 iPad 两台各看一遍上面第 5、6 步的行为。

## 实测结果

最终验证（功能分支最后一次提交，Mac Studio Ultra，Xcode 27.2）：

| 验证 | 结果 |
|---|---|
| `RuntimeViewer iOS`（generic iOS Simulator）、`RuntimeViewer iOS Jailbroken`（generic iOS）、`RuntimeViewer visionOS`（generic visionOS Simulator） | 三个都 `BUILD SUCCEEDED` |
| Tuist workspace `RuntimeViewer macOS`（Debug） | `BUILD SUCCEEDED` |
| AppCore + AppUI 全量 `swift test` | 1239 例，退出码 1；失败的 7 例都是这台机器的既有红灯（标题悬停副标题、Call Hierarchy 超时、`ReportSharedByEngineTests` 与 `BackgroundWorkProcessActivityTests` 的语料构建、Always Index 那条 120 秒贴线），满载才红的 `OwnerReportingTaskTests`、`FindSessionCorpusTests` 单独重跑全过 |
| 新加与改过的测试 | `EditorTabCommandTests`、`EditorTabStripMetricsTests`、`EditorPaneViewModelTests`、`EditorTabCommandMenuTests`、`SystemSymbolTests` 全过；`adjacentTabWithOneTabDoesNothing` 在去掉单标签守卫时变红 |
| 模拟器（iPad Pro 11，iOS 27.2，只启动与截图） | App 启动正常；只有一个标签时导航栏右侧只剩前进键、没有标签条 |
| 修圆角后的模拟器（iPad Pro 11 横屏，iOS 27.2，深色；这次获准点击） | 长按对象选 Open in New Tab 开到三个标签，标签条出现在导航栏下；当前标签是两头圆的胶囊、前端有关闭按钮，其余不填充，条尾「+」；iOS、越狱版、visionOS 三个都 `BUILD SUCCEEDED` |

**摆放的小实验**：iOS 26.5 与 27.2 的 iPhone、27.2 的 iPad 上，标签条在推入、退出时不动、点得到（见前期调研）。

**没做的验证**：点选、长按标签的菜单、拖动排序、关闭按钮、「+」与 iPad 键盘命令；iOS 18–25 上折叠时的嵌套（本机没有这几个运行时）；手指侧滑返回到一半取消。

**合进 `next` 后的落地验证**（2026-12-15，Ultra，Xcode 27.2）：0131–0134 四篇与起始页最近对象的修复一起合进 `next`，MachOObjCSection 改钉推送后的 `next`。

- `RuntimeViewer-Debug.xcworkspace` 的 `RuntimeViewer macOS`（Debug-arm64e）与 `RuntimeViewer iOS`（generic iOS Simulator）、`RuntimeViewer-Local.xcworkspace` 的 `RuntimeViewer macOS`（Debug，编译参数带 `-DSwiftDisassembler`）都 `BUILD SUCCEEDED`。
- 开源工作区按 CI 的方式从空白解析（不带锁文件），编 `RuntimeViewer macOS`（Debug）`BUILD SUCCEEDED`，日志里没有出现 swift-disassembler。
- 官方配置（`--traits SwiftDisassembler`）的 AppCore 与 AppUI 全量：1,276 条与 386 条，与上面的 App 构建同时跑，13 个套件有失败。逐个单独重跑，只有 `TitleActivityIndicatorTests` 悬停时副标题那条仍红，它在基线上就红；其余 12 个套件全过。
- 合并时改过的 `RuntimeObjectActionTests`，连同 `IndexingSettingsFooterTests`、`CrossReferenceAvailabilityTests`，在开源与官方两种配置下单独跑都通过。

## 后续项

- iPadOS 菜单栏里的 Tab 菜单（New Tab、Close Tab、Show Previous / Next Tab），与其他菜单项一起做。
- 内容页改成铺满、从导航栏与标签条下滚过：这一篇已为它挂好滚动边缘交互，届时只改页面的约束。
- 5e 多栏编辑区：每栏一条标签条，非焦点栏的标签条变淡（Mac 的 `unfocusedTabAlpha`）。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-14 | Created as Draft | iOS 的标签只是导航栏上的一个菜单按钮，看不见、切换要点两下、不能排序；改成 Mac 那样的标签条 |
| 2026-12-14 | 可选工序 | 用了做小实验；没用带验收、独立方案对比 |
| 2026-12-14 | 小实验定下摆放方式 | 标签条作为内容导航控制器的子视图、贴在可见导航栏下：iPad 展开与 iPhone 折叠时推入、退出都不动；折叠时 UIKit 嵌套整个内容导航控制器，所以要取外层导航栏 |
| 2026-12-14 | iPhone 与 iPad 都用标签条 | 用户选定；实验证明 iPhone 折叠时同样可行，一套做法 |
| 2026-12-14 | 显示规则照 Mac，导航栏的标签按钮去掉，条尾加「+」 | 用户选定照 Mac 两个以上标签才出现；iOS 常没有键盘，所以在条尾补一个 Mac 没有的「+」 |
| 2026-12-14 | 背景透明、iOS 26 起挂滚动边缘交互 | 实验里不透明背景是突兀的色带；交互让系统的边缘模糊盖住标签条 |
| 2026-12-14 | 标签条不自己删标签，等快照 | iOS 没有 Mac 那种「指针下保持宽度」的需要，以快照为准更简单，也不用处理路由拒绝 |
| 2026-12-14 | Accepted | 用户批准，开始实现；实现在当前会话里做、不带验收，可以启动 agent 自己的模拟器截图（不点击） |
| 2026-12-14 | `EditorTabStripMetrics` 改成 enum、按行宽算 | 只放静态值的类型用 enum；先由 `rowWidth(inStripWidth:)` 扣掉留白与「+」，再按行宽分标签，`TabStripView` 拿到的就是集合视图自己的宽度 |
| 2026-12-14 | 删掉 `SystemSymbol.squareOnSquare` 与 `xmark` | 只有被去掉的标签按钮与它菜单里的 Close Tab 用；标签条的关闭与「+」按钮在 RuntimeViewerUI 里直接用系统符号名（那里不依赖 AppCore） |
| 2026-12-14 | ⌘W 与上 / 下一个由 `canPerformAction` 判断 | 只有一个标签时返回 false，UIKit 把 ⌘W 交给后面的响应者（系统的关闭窗口） |
| 2026-12-14 | 第 1 轮自审后：拖动排序由 `performDrop` 自己挪动 | diffable 的 `reorderingHandlers` 是否经拖放提交没有把握，回报又会在提交途中重入 `apply`；改为落点时自己挪、再回报，`apply` 遇到同样的列表直接返回 |
| 2026-12-14 | 第 1 轮自审后：标签条的行与「+」贴安全区 | 横屏 iPhone 左右各有几十点安全区，贴边会压进传感器区 |
| 2026-12-14 | 第 1 轮自审后：删掉 `rowWidth(inStripWidth:)` 与 `scrollsHorizontally` | 产品代码里没人用，前者还与视图的实际留白对不上；视图从自己的布局量出行宽交给 `itemWidth` |
| 2026-12-14 | 第 1 轮自审后：键盘命令拼上分栏控制器自己的、加 `{` `}` 的隐藏变体，弹出设置时不接 | 不吞掉系统给分栏的快捷键；Shift 之后的字符因键盘布局而异；设置页的响应链经过分栏控制器，⌘W 不该关掉背后的标签 |
| 2026-12-14 | 第 2 轮自审后：在 iOS 26.5 上补测嵌套，文档对齐拖动的实际做法，布局时给栈上全部页面补设安全区 | 嵌套在 26.5 上同样成立，18–25 无运行时可测，记为未验证；侧滑取消后回来的页面可能错过一次显隐切换 |
| 2026-12-14 | 第 3 轮自审后：单标签测试改为直接断言没有相邻标签，两个属性改 private，镜像类标签用种类的颜色，标签条封顶动态字体 | 文档对已在前面的标签本就不发路由，原测试抓不住缺失的守卫；其余见 KnownIssues 的 TS.19–TS.22 |
| 2026-12-14 | 实现完成，待用户看过后收尾 | 三轮自审共 22 条，全部已修或已裁决；最后一轮的修复没有复审 |
| 2026-12-15 | 当前标签画成了直角矩形，改为胶囊自己在排版时按高度取圆角 | 用户看过界面后指出布局不好看，截图里选中的标签是直角。原写法在单元格的 `layoutSubviews` 里读胶囊的高度，那时 Auto Layout 还没给胶囊定框，高度是 0。包测试只在 macOS 上跑，UIKit 视图没有落点，靠模拟器截图核对；全仓没有同类写法 |
| 2026-12-15 | Implemented | 用户看过界面后要求收尾，与 0132、0133、0134 一起推进 `next`；合并后的落地验证见「实测结果」。不另写使用指南或实现说明：规则已写进 `RuntimeViewerUsingUIKit/AGENTS.md`；没有新术语 |
