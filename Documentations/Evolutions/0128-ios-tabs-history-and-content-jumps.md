# 0128 - iOS 的标签页、历史与内容区跳转

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-13
- **最后更新**: 2026-12-13
- **所属愿景**: [iOS 版功能对齐](../Visions/IOSFeatureParity.md)（第五步「5a 导航」拆成的三篇里的第一篇；Inspector 与跳转栏各是后面一篇）
- **关联提案**: [0076-editor-panes](0076-editor-panes.md)（标签与每个标签的历史）、[0084-objc-generated-interface](0084-objc-generated-interface.md)（Generated Interface 是历史里单独的一步）、[0086-context-menus](0086-context-menus.md)（各处共用的对象命令 `RuntimeObjectAction`）、[0102-window-model-on-ios](0102-window-model-on-ios.md)（iOS 每个窗口一份 `DocumentState`）、[0115-source-editor-on-ios](0115-source-editor-on-ios.md)（iOS 内容区的 SourceEditor 与点一下弹出的菜单）、[0116-app-core-off-macos-gate](0116-app-core-off-macos-gate.md)（iOS 照 Mac 经 `SelectionRoute` 导航、页面离开导航栈时报告）
- **实现分支 / PR**: `feature/ios-tabs-history-and-content-jumps`，从 `next` 切出，worktree `.worktrees/RuntimeViewer-IOSTabsHistory`
- **配套文档**: 无单独文档；规则在 `RuntimeViewerUsingUIKit/AGENTS.md` 的「Navigation」与 SourceEditor 内容区两节；自审记录 [`KnownIssues/2026-12-13-ios-tabs-history-review-findings.md`](../KnownIssues/2026-12-13-ios-tabs-history-review-findings.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

iOS 版的每个窗口有了标签页和完整的浏览历史。内容栏的导航栈就是当前标签的历史：返回和侧滑后退一步，长按返回键可以选更早的步；新加的前进按钮前进一步，长按可以选之后的步。导航栏上的标签按钮列出这个窗口的标签，可以切换、新建、关闭。内容页里点类型名（或长按）弹出的菜单能跳到定义、开到新标签、拷贝名字，也能把这一页切到 Generated Interface；越狱版和 visionOS 用的文本视图第一次有了可点的链接。侧栏的对象行长按有同样的命令。iPad 上点侧栏的对象记进历史；iPhone 上照旧换掉整个历史，返回直接回列表。Mac 版的行为不变。

## 动机

完整动机见愿景《[iOS 版功能对齐](../Visions/IOSFeatureParity.md)》。这一步特有的：

- **历史在 iOS 上只能退、不能进，也看不到。** 窗口没有把 `MainViewModel` 的前进后退接上（`RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Main/MainSplitViewController.swift:25-43`，前进、后退、历史菜单的输入全是 `.empty()`）。内容协调器只会压栈和替换（`Content/ContentCoordinator.swift:26-41`），`.backward` / `.forward` / `.jump` 映射不出内容路由，窗口直接丢掉（`ContentRoute.swift:31-48`）。退回去的那几步在 `DocumentState` 的历史里还在，屏幕上却到不了。
- **iOS 没有标签。** 每个窗口的编辑区本来就有标签模型（`EditorArea`、`DocumentTab`），Mac 的标签栏、侧栏 ⇧⌥ 点击、内容区菜单都会开新标签；iOS 上没有任何入口，内容协调器的注释直接写着「one pane and no tabs」（`Content/ContentCoordinator.swift:25`）。
- **内容区能跳的地方只有一处。** SourceEditor 页点一下类型名弹出的菜单只有 Jump to Definition（`Content/ContentSourceEditorViewController.swift:208-216`）。越狱版与 visionOS 不链接 SourceEditor，用的是 `UITextView` 页：主题化文本只在 AppKit 上加链接（`RuntimeViewerAppUI/Content/ContentInterface+Theme.swift:31-37`），这一页的链接代理整段注释掉了（`Content/ContentTextViewController.swift:56-95`），所以**全功能的越狱版在内容区里一处都跳不了**。
- **Generated Interface 在 iOS 上打不开，打开了也显示错。** 没有入口；而且 iOS 建内容页时不把条目的语言交给 `ContentTextViewModel`（`Content/ContentCoordinator.swift:66`），历史里就算有 Generated Interface 这一步，回到它时显示的仍是头文件。
- **侧栏点对象的规则悬而未决。** 0116 让 iOS 先保持「点一下换掉整个历史」，在 `SidebarRuntimeObjectViewModel.swift:396-404` 的 `#if` 里留了话：iPhone 上怎么呈现历史由导航这一步来定。

## 前期调研

- **历史与标签的模型都在 AppCore，iOS 现成可用。** 每个标签有自己的 `NavigationHistory`（`EditorArea/NavigationHistory.swift`）：`record` 先丢掉当前之后的步再追加，同一步（同一对象、同一语言）只挪位置；`goBackward` / `goForward` / `go(to:)` 只动位置。`DocumentState` 的选择路由把 `.open`、`.selectAtRoot`、`.backward`、`.forward`、`.jump`、`.newTab`、`.switchTab`、`.closeTab` 都作用到焦点栏的当前标签上（`Document/DocumentState.swift:553-595`）。`.open` 到新标签时，已有标签显示同一对象就把那个标签带到前面，改发 `.switchTab`（同文件 :555-566）。关掉唯一一栏的最后一个标签，留下一个空标签（`EditorArea.closeTab(_:)`）。
- **Mac 只用一页显示一个标签。** Mac 的内容协调器只放一页，换对象时重新绑定，`.back` 表示「重新进入当前标签的当前一步」（`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Content/ContentCoordinator.swift:144-155`）；历史只存在于模型里，靠工具栏按钮和菜单来走。iOS 选了另一种呈现（见决策日志）：导航栈里一步一页。
- **iOS 怎样知道用户退回去了。** 0116 的做法：页面离开导航栈后，在下一轮主线程再确认已经没有父控制器，才调用 `leftNavigationStackHandler`（`Base/ViewControllers.swift:12-30`）。这样能避开一个情况：iPhone 上分栏折叠或展开时，页面会在两列的导航控制器之间搬家，「iPhone 折叠时内容页可能压在同一个栈里」（0116 的详细设计与决策日志 2026-11-29）。今天内容页离开时一律报 `.backward`。
- **系统给返回键的长按菜单。** iOS 14 起长按导航栏的返回键会列出栈里更早的页、选中即一次退到那里，标题取各页的 `navigationItem` 标题；一次退好几页时，每一页各自走一遍上面的离开回调。
- **前进键的点按与长按。** `UIBarButtonItem` 同时设了 `primaryAction` 和 `menu` 时，点按执行动作，长按弹出菜单（iOS 14 起）。
- **`UITextView` 的文字项。** `NSAttributedString.Key.textItemTag` 和 `UITextViewDelegate` 的 `textView(_:primaryActionFor:defaultAction:)`、`textView(_:menuConfigurationFor:defaultMenu:)` 适用于 iOS 17.0、Mac Catalyst 17.0、visionOS 1.0，**tvOS 没有**（Apple 文档 JSON，2026-12-13 查）。给一段文字挂上 tag，点一下它会走主动作，长按弹出它的菜单，不必把 `.link` 设成 URL。iOS 三个 App 的最低系统是 iOS 18、visionOS 1.0，包是 iOS 18、visionOS 2、tvOS 18。查链接目标用现成的 `ContentInterface.linkedRuntimeObject(at:)`，按 UTF-16 位置取，和 SourceEditor 页一样。另有 `textView(_:editMenuForTextIn:suggestedActions:)`（iOS 16）往选中文字的编辑菜单里加项。
- **SourceEditor 菜单只能放纯标题。** bridge 的 `SourceEditorBridgingMenuAction` 只有标题和回调（`RuntimeViewerUsingAppKit/RuntimeViewerSourceEditorBridge/SourceEditorBridging.swift:365-379`）。它背后是重建版的 `MenuItem`，在钉住的 26.6.10 里也只有 `name` 与 `handler`（`git show 26.6.10:SourceEditor/iOS/TextInput/MenuItem.swift`），做成一排平铺的编辑菜单项，没有勾选状态，也没有图标。
- **窗格 ViewModel 已有标签栏需要的一切，前进与历史在窗口的 ViewModel 里。** `EditorPaneViewModel`（不限平台）输出 `tabBarSnapshot`，接受 `tabSelected`、`tabClosed`、`tabCommandChosen`（Close、Close Others…）；它只经 `documentState.selectionRouter` 发路由，用不到自己的 router（`EditorArea/EditorPaneViewModel.swift:120-196`）。前进、后退与历史菜单在 `MainViewModel` 里，按焦点栏的当前标签算（`Main/MainViewModel.swift:590-603`），每一行由 `historyItem(for:at:)` 生成（同文件 :126）。没有「新建标签」的输入，Mac 的 ⌘T 由窗口控制器直接发 `.newTab`（`App/TabMenuController.swift:39`）。
- **对象命令的标题与图标在 Mac 的 App target 里**（`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Base/RuntimeObjectAction+Menu.swift`），iOS 拿不到；AppUI 的 `SystemSymbol.image` 与 `IconDescriptor.image` 两个平台都能画。
- **没有单栏窗口的对象命令清单。** `RuntimeObjectAction.actions(for:)` 含 Open in Next Editor Pane 与 Find Type References（`ContextMenus/RuntimeObjectAction.swift:35-45`）。iOS 窗口只有一栏，前者会在模型里开出一栏屏幕上看不到的编辑栏；iOS 还没有 Find，后者跑出的结果没有地方显示。
- **用户手册不写 iOS 版**（`Documentations/Wiki/Installation-and-Updates.md:17-18`），这一篇不改 Wiki。

## 提议方案

### 历史：导航栈就是当前标签的历史

- 内容栏的导航栈从下到上是当前标签历史里第一步到当前那一步，每步一页。空标签只有一页占位页。镜像那一步（`.openImage` 记下的）暂时也显示占位页，标题是镜像名：镜像页随跳转栏那一篇来，现在 iOS 上也没有入口会记下这种步。
- **文档的路由一律经编辑区协调器对齐导航栈**，和 Mac 的 `fanOut` → `EditorAreaCoordinator` 一样：每条进内容区的路由作用到文档之后，比较屏幕上的页和当前标签应有的页，保留相同的前缀，再决定怎么改。多一页就压栈（带动画）；只是少了几页就退到那一页（带动画）；其余情况整栈替换，同一标签内带动画，换了标签不带。明确的打开（`.open`、`.selectAtRoot`，`SelectionRoute.rebuildsTopPage`）落在屏幕上已有的那一步时，不带动画地重建顶上那一页，与 Mac 对明确打开强制重新绑定一致：生成失败后再点一次能重试，同一对象的新形式能显示出来，查找结果能滚到位置并闪一下。
- **打开东西或换了屏幕上标签的路由把内容栏带到前面**（`SelectionRoute.bringsContentForward`：`.open`、`.selectAtRoot`、`.openImage`、`.newTab`、`.switchTab`），折叠的 iPhone 上从列表开到别的标签也看得见。**分栏从折叠变为展开时再对齐一次**（`.sync`）：折叠时退回列表会弹掉内容页而历史不动，展开后要把页放回内容栏。
- **转场进行中不改栈**：装着页面的导航控制器正在转场（刚压的页、iPhone 上内容栏正被带出来、用户正在侧滑）时，到来的路由等转场结束后一起对齐一次（`NavigationStackSynchronizationRequest` 合并它们对顶页的要求：最后一次明确打开说了算，且只在它那一步仍在顶上时重建与高亮）。同一轮连来两条路由（折叠时长按 Open Generated Interface 先 `.selectAtRoot` 再 `.open`）不会在一次转场中再起一次。等待期间用户自己退掉的页，在转场结束时先让历史跟上再对齐。转场结束得太早、排不上完成回调时，改在主线程下一轮对齐，等待不会卡住。
- **返回、侧滑、长按返回键都由系统完成，再回报给历史。** 页面离开导航栈时（判定沿用 0116 的下一轮主线程确认），看导航栈上还剩下的最上面一页：它属于当前标签，而历史的位置比它深，就跳到它那一步（`.jump(toIndex:)`）。一次退了好几页时，第一个回报就把历史跳到位，其余的回报什么都不做，不管它们以什么顺序到。协调器自己换栈（换标签、替换历史）时离开的页回报不出任何路由，因为剩下的页已经和历史对上了。
- **前进按钮**：放在每一页导航栏的右侧，点一下 `.forward`，长按弹出之后各步的菜单（最近的在上，图标与 Mac 的历史菜单一样），选中即 `.jump(toIndex:)`。没有下一步时灰掉，不隐藏，免得导航栏上的按钮左右跳。后退不另设按钮，用系统的返回键。
- **深的历史不一次建好**：换标签或一次前进好几步时要新建好几页。每页先只用这一步的标题占位（Generated Interface 那一步带「(Generated Interface)」），第一次出现在屏幕上时才建它的 `ContentTextViewModel` 并绑定，避免为看不到的页生成接口。新页按条目的语言建，Generated Interface 那一步显示的是 Swift 形式。

### 标签：导航栏上的一个标签按钮

- 每一页导航栏的最右侧是标签按钮（`square.on.square`），点一下弹出菜单。第一段列出窗口的全部标签，图标和标题与 Mac 的标签栏一样，当前标签打勾，选中即 `.switchTab`；第二段是 New Tab（`.newTab`）、Close Tab（`.closeTab`，作用于当前标签；只有一个标签时灰掉，窗口唯一一栏的最后一个标签不会被关掉），有两个以上标签时多一项 Close Other Tabs。只有一个标签时按钮照样在，好让人新建标签。iPhone 与 iPad 一样，iPad 的标签条随「5e iPad 多栏编辑区」那一篇来。
- 前进与标签两个按钮属于窗格：窗格的 `EditorPaneViewModel` 绑在内容栏的导航控制器上，导航控制器为每一页做一份按钮，并在窗格的状态变化时更新全部在世的按钮。页面把它们放在自己的按钮（查找、加载指示）右边。
- iOS 的窗口照 Mac 的结构多一层编辑区协调器：主协调器把路由交给它，它把窗格的 ViewModel 绑到导航控制器上，再让内容协调器对齐导航栈。窗口只有一栏，栏的 ID 在建窗口时取；编辑区只在 `.switchEngine` 时整个换掉，iOS 的窗口还不发这条路由（切换来源在 5d）。

### 侧栏点对象：按布局定

- 侧栏和内容并排（iPad，分栏展开）时，点对象照 Mac 记进当前标签的历史（`.open(…, in: .focusedTab)`），内容栏压一页，返回回到上一个对象。
- 两者折叠成一栏（iPhone，或窄的 iPad 窗口）时，点对象照今天换掉当前标签的历史（`.selectAtRoot`），返回直接回到对象列表。折叠时长按选 Open Generated Interface 同理：先把历史换成这个对象，再切到它的 Swift 形式（Generated Interface 仍是单独一步），返回先回头文件、再回列表。
- 侧栏的视图控制器在点击时看分栏折叠了没有，把点击交给 ViewModel 的两个输入之一；规则本身在 ViewModel 里，Mac 只用前一个。

### 内容区的跳转与菜单

- **iOS 窗口提供的对象命令**：Open in New Tab、Open Generated Interface（对象有的话）、Copy Name。也就是 `RuntimeObjectAction.actions(for:)` 去掉 Open in Next Editor Pane（窗口只有一栏）和 Find Type References（还没有 Find），由 AppCore 的一个函数给出，侧栏与内容区共用。标题与图标统一取自从 Mac App 挪到 AppUI 的 `RuntimeObjectAction+Menu`。
- **链接上的命令**比上面少 Open Generated Interface：链接的目标只是生成器为这个名字记下的，打开链接时才经引擎解析成它所指的对象，这一项会绕过解析、打开未解析的目标；Mac 的链接菜单也不提供它。Open in New Tab 与 Jump to Definition 一样走链接的打开路径（解析目标、保留 Generated Interface 的 Swift 形式）。
- **SourceEditor 页**：点一下（或选中）类型名弹出的菜单，从上到下是 Jump to Definition、链接上的对象命令（作用于这个类型）。这一页的对象有 Generated Interface 时，任何位置的菜单都多一项，在它的两种形式之间切换：显示头文件时是「Show Generated Interface」，显示 Swift 形式时是「Show Objective-C Interface」。这个菜单不能打勾，所以用两个标题；切换和 Mac 一样记作历史里的新一步。
- **`UITextView` 页（越狱版、visionOS、没有 SourceEditor 的构建）**：主题化文本在 UIKit 上给每个链接挂一个 text item tag。点一下链接就 Jump to Definition；长按弹出菜单，第一段 Jump to Definition，第二段链接上的对象命令，标题是类型名；选中普通文字时，编辑菜单里有上面那一项 Generated Interface 切换。链接不另加下划线或颜色，颜色仍是主题的，和 Mac 的文本视图一样。
- **侧栏对象行**长按弹出同样的对象命令，从这里开新标签。

### 非目标

- **Inspector**：愿景 5a 的第二篇。它是一整套表格界面，与历史互不依赖。
- **跳转栏与镜像页**：5a 的第三篇。iOS 上还没有入口会打开镜像页。
- **iPad 的标签条与多栏编辑区**：5e 一起做，标签条要跟着栏走。
- **Open in Next Editor Pane、Find Type References、Find Call Hierarchy 等交叉引用命令、Reveal in Sidebar**：前者等 5e 有多栏，其余等 5b 有 Find 与侧栏的书签和 Filter Scope。
- **宏展开与 C 导入类型标签的点击**：重建版 SourceEditor 的 UIKit 版没有折叠与内嵌区域（0115）。
- **Mac 的任何行为变化**：Mac 只换掉几处共用代码的来源（历史条目、对象命令的标题），看到的东西不变。
- **键盘快捷键**（⌘[、⌘]、⌘T、⌘W）：iPad 接键盘的命令另议，不影响这一篇的结构。
- **iOS 26 导航栏按钮上的标签数角标**：只是锦上添花，没有核实 API。

## 改动地图

`AC` = `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/`，`AUI` = `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/`，`MAC` = `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/`，`IOS` = `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/`，`T` = `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/`。

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `AC/EditorArea/NavigationEntry.swift` · `NavigationEntry.historyTitle` | 修改 | 新增：显示名，Generated Interface 那一步加「 (Generated Interface)」 | 历史菜单与 iOS 未绑定页的标题共用一处 | 1 |
| `AC/Main/NavigationHistorySnapshot.swift` · `NavigationHistoryItem`、`NavigationHistorySnapshot` | 修改 | 新增 `NavigationHistoryItem.init(entry:index:)`（取代 `MainViewModel.historyItem(for:at:)`）与 `NavigationHistorySnapshot.init(history:)` | Mac 的工具栏与 iOS 的窗格按同一规则造历史菜单 | 1 |
| `AC/Main/MainViewModel.swift` · `MainViewModel` | 修改 | 删 `historyItem(for:at:)`，`navigationHistory` 改用 `NavigationHistorySnapshot(history:)` | 同上 | 1 |
| `T/MainViewModelTests.swift` | 修改 | 两例改测 `NavigationHistoryItem(entry:index:)` | 被测函数搬家 | 1 |
| `T/NavigationHistoryTests.swift` | 修改 | 加 `snapshotListsEveryEntryWithTheCurrentIndex`、`emptyHistorySnapshotHasNoCurrentIndex` | 新初始化方法 | 1 |
| `AC/EditorArea/NavigationStackStep.swift` · `NavigationStackStep` | 新增 | 一页导航栈对应的一步（标签、步号、条目）；`steps(showing:)` | 一步一页的导航栈要比对的值 | 2 |
| `AC/EditorArea/NavigationStackChange.swift` · `NavigationStackChange` | 新增 | 从屏幕上的步到应有的步要怎么改：不动、压一页、退到第 n 页、保留前 n 页再替换；只为重建顶页的替换不带动画 | 对齐算法放在能测的地方 | 2、审查 |
| `AC/EditorArea/NavigationStackSynchronizationRequest.swift` · `NavigationStackSynchronizationRequest` | 新增 | 一次对齐对顶页的要求（明确打开的那一步与它的高亮），转场中到来的多条路由按「最后一次明确打开说了算」合并 | 第 2 轮自审：转场中不改栈 | 审查 |
| `T/NavigationStackSynchronizationRequestTests.swift` | 新增 | 合并规则与「只在那一步仍在顶上时重建、高亮」 | 回归测试 | 审查 |
| `AC/EditorArea/SelectionRoute.swift` · `bringsContentForward`、`rebuildsTopPage` | 修改 | 哪些路由在折叠时带出内容栏、哪些明确打开要重建顶页 | 第 1 轮自审：折叠时开到别的标签看不见、再次打开不重建 | 审查 |
| `T/SelectionRouteContentColumnTests.swift` | 新增 | 逐个路由核对两个属性；开到已在别的标签的对象也带出内容栏 | 回归测试 | 审查 |
| `AC/EditorArea/EditorArea.swift` · `EditorArea.historyRoute(afterStackShrankTo:)` | 修改 | 新增：导航栈被用户退短后要发的 `.jump`，或 `nil` | 返回、侧滑、长按返回键回报给历史 | 2 |
| `T/NavigationStackChangeTests.swift` | 新增 | 步的生成、各种改法、回报路由（见落地步骤 2） | 验收 | 2 |
| `AC/EditorArea/EditorPaneViewModel.swift` · `EditorPaneViewModel` | 修改 | Input 加 `forwardClicked`、`navigationHistorySelected`、`newTabClicked`（默认 `.empty()`）；Output 加 `canGoForward`、`navigationHistory`（本栏当前标签） | iOS 的前进与标签按钮属于窗格 | 3 |
| `AC/EditorArea/TabBarSnapshot.swift` · `TabBarItem.iconDescriptor` | 修改 | 新增：标签图标的描述值 | iOS 的标签菜单画图标，与 Mac 标签栏同一来源 | 3 |
| `T/EditorPaneViewModelTests.swift` | 修改 | 加前进、跳转、新建标签、输出跟随本栏的用例 | 验收 | 3 |
| `AC/ContextMenus/RuntimeObjectAction.swift` · `RuntimeObjectAction.actionsInSinglePaneWindow(for:)`、`actionsInSinglePaneWindow(forLinkTo:)` | 修改 | 新增：`actions(for:)` 去掉 Open in Next Editor Pane 与 Find Type References；链接上再去掉 Open Generated Interface | iOS 窗口能执行的命令 | 4、9 |
| `AC/Sidebar/RuntimeObject/SidebarRuntimeObjectViewModel.swift` · `Input` | 修改 | 去掉 `runtimeObjectClicked` 的 `#if`，一律 `.open(…, in: .focusedTab)`；加 `runtimeObjectClickedInCollapsedColumn`（默认 `.empty()`）→ `.selectAtRoot`；加 `runtimeObjectActionRequestedInCollapsedColumn`：Open Generated Interface 先 `.selectAtRoot` 再切形式 | 侧栏点击与长按按布局定 | 4、审查 |
| `T/RuntimeObjectActionTests.swift`、`T/SidebarRuntimeObjectViewModelTests.swift` | 修改 | 加单栏命令清单与两种点击的用例 | 验收 | 4 |
| `MAC/Base/RuntimeObjectAction+Menu.swift` | 删除 | 挪到 AppUI | iOS 也要同样的标题与图标 | 5 |
| `AUI/ContextMenus/RuntimeObjectAction+Menu.swift` | 新增 | `public` 的 `menuTitle`、`menuImage: NSUIImage?`，图标经 `SystemSymbol` 画 | 同上 | 5 |
| `AC/Presentation/SystemSymbol.swift` · `SystemSymbol` | 修改 | 补上对象命令、Jump to Definition、前进、标签按钮用到而还没有的符号 | 图标只用 `SystemSymbol` 命名 | 5 |
| `AUI/Content/ContentInterface+Theme.swift` · `ContentInterface.attributedString(themedWith:)`、`ContentInterface.linkTextItemTag` | 修改 | UIKit（tvOS 除外）给每个链接挂 `.textItemTag`；doc comment 改写 | `UITextView` 页的链接 | 5 |
| `AC/Content/ContentRoute.swift` · `ContentRoute.init?(_:)` | 修改 | doc comment：只有 Mac 的编辑区用它映射 | iOS 改为对齐导航栈 | 6 |
| `IOS/EditorArea/EditorAreaCoordinator.swift` · `EditorAreaCoordinator` | 新增 | `BaseCoordinator<EditorAreaRoute, …>`，根是内容导航控制器；建并绑定窗格的 `EditorPaneViewModel`，把 `.sync` / `.apply` 交给内容协调器 | 与 Mac 同构；`EditorPaneViewModel` 要一个 `Router<EditorAreaRoute>` | 6 |
| `IOS/Content/ContentNavigationController.swift` · `ContentNavigationController` | 修改 | `setupBindings(for: EditorPaneViewModel)`；`makePaneBarButtonItems()` 造前进与标签按钮，弱引用记下、随输出更新 | 窗格的按钮 | 6、7 |
| `IOS/Content/ContentNavigationStackPage.swift` · `ContentNavigationStackPage` | 新增 | 内容栏页面的协议：`navigationStackStep`、`paneBarButtonItems` | 协调器比对与放按钮 | 6 |
| `IOS/Content/ContentCoordinator.swift` · `ContentCoordinator` | 修改 | 不再按 `ContentRoute` 推页；`synchronize(after:)` 读出页面、算 `NavigationStackChange`、在实际装着页面的导航控制器上执行；按步建页、首次显示才绑定；页面离开时发 `historyRoute(afterStackShrankTo:)` | 导航栈即历史 | 6 |
| `IOS/Base/ViewControllers.swift` · `UIKitViewController.bindWhenFirstShown(_:)` | 修改 | 新增：第一次 `viewIsAppearing` 时建 ViewModel 并 `setupBindings` | 深历史不一次生成接口 | 6 |
| `IOS/Content/ContentSourceEditorViewController.swift`、`ContentTextViewController.swift`、`ContentPlaceholderViewController.swift` | 修改 | 采纳 `ContentNavigationStackPage`，把 `paneBarButtonItems` 放进右侧按钮 | 每页带窗格按钮 | 6 |
| `IOS/Main/MainCoordinator.swift` · `MainCoordinator` | 修改 | 持有 `EditorAreaCoordinator`；`fanOut` 把 `.switchImage` 以外的路由交给它（`.apply`），`bringsContentForward` 的路由在折叠时带出内容栏；`.main` 与分栏展开（`splitViewControllerDidExpand`）时 `.sync` | 照 Mac 分发 | 6、审查 |
| `IOS/Main/MainSplitViewController.swift` | 修改 | doc comment：前进与标签在窗格的导航栏里 | 说明现状 | 6 |
| `IOS/Sidebar/SidebarRuntimeObjectViewController.swift` | 修改 | 点击按 `splitViewController?.isCollapsed` 分到两个输入（取不到分栏按折叠算）；行的长按菜单（`actionsInSinglePaneWindow`，含 Open in New Tab）在选中那一刻看分栏：展开时经 `runtimeObjectActionRequested`，折叠时经 `runtimeObjectActionRequestedInCollapsedColumn` | 侧栏点击与开新标签 | 8、审查 |
| `AC/EditorArea/NavigationEntry.swift` · `generatedInterfaceToggleTitle`，`AC/Content/ContentTextViewModel.swift` · 同名属性 | 修改 | 切换项的标题：显示头文件时「Show Generated Interface」，显示 Swift 形式时「Show Objective-C Interface」，没有 Generated Interface 时 nil | 两种内容页共用、可测 | 9 |
| `T/NavigationHistoryTests.swift`、`T/RuntimeObjectActionTests.swift` | 修改 | 切换标题与链接命令清单的用例 | 验收 | 9 |
| `IOS/Content/ContentSourceEditorViewController.swift` | 修改 | 菜单加链接命令与 Generated Interface 切换；Open in New Tab 接 `runtimeObjectOpenedInNewTab`，其余接 `runtimeObjectActionRequested`，切换接 `generatedInterfaceToggled` | 内容区跳转 | 9 |
| `IOS/Content/ContentTextViewController.swift` | 修改 | 删掉注释掉的旧代理；实现文字项的主动作与菜单、编辑菜单的切换项；记下显示中的 `ContentInterface` | `UITextView` 页的链接 | 9 |
| `RuntimeViewerUsingUIKit/AGENTS.md` | 修改 | 「Navigation」一节改写：导航栈即历史、窗格按钮、侧栏点击按布局、对象命令 | 规则落文档 | 10 |
| `Documentations/Visions/IOSFeatureParity.md` | 修改 | 5a 拆成三篇；相关提案表加这一篇 | 愿景同步 | 10 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记 | 索引 | 10 |

## 架构图

改了什么（iOS 窗口的结构）：

```text
MainCoordinator (iOS)
├── SidebarCoordinator                         [unchanged routes]
│   └── SidebarRuntimeObjectViewController
│~      taps: collapsed → runtimeObjectClickedInCollapsedColumn (.selectAtRoot)
│~            expanded  → runtimeObjectClicked (.open in focused tab)
│+      long-press menu → runtimeObjectActionRequested (expanded)
│+                        / runtimeObjectActionRequestedInCollapsedColumn (collapsed)
+└── EditorAreaCoordinator : BaseCoordinator<EditorAreaRoute>
+    ├── EditorPaneViewModel  ──bound to──►  ContentNavigationController
+    │                                        + makePaneBarButtonItems() → [tabs, forward]
~    └── ContentCoordinator : NavigationCoordinator<ContentRoute>
~          synchronize(after:) → NavigationStackChange (AppCore) → push / pop / replace
~          pages: ContentSourceEditorViewController | ContentTextViewController
~                 | ContentPlaceholderViewController   (+ ContentNavigationStackPage)

RuntimeViewerAppCore
+ NavigationStackStep, NavigationStackChange
+ EditorArea.historyRoute(afterStackShrankTo:)
~ EditorPaneViewModel   + forwardClicked, navigationHistorySelected, newTabClicked
                        + canGoForward, navigationHistory
~ NavigationHistorySnapshot.init(history:)   (moved out of MainViewModel)
~ RuntimeObjectAction.actionsInSinglePaneWindow(for:)
~ SidebarRuntimeObjectViewModel  + runtimeObjectClickedInCollapsedColumn

RuntimeViewerAppUI
+ RuntimeObjectAction+Menu        (moved from the macOS app target)
~ ContentInterface.attributedString(themedWith:)  + .textItemTag on UIKit
```

一条路由怎么走（用户在内容页里点了一个类型）：

```text
ContentSourceEditorViewController ── jump to definition ──► ContentTextViewModel
  └─► documentState.selectionRouter.trigger(.open(object, in: .focusedTab))
        DocumentState: editorArea.open → history.record(entry)
        routeSignal ──► MainCoordinator.fanOut
                          └─► EditorAreaCoordinator.trigger(.apply(route))
                                └─► ContentCoordinator.synchronize(after: route)
                                      current = pages on the navigation controller holding them
                                      desired = NavigationStackStep.steps(showing: activeTab)
                                      NavigationStackChange(from: current, to: desired) == .push(step)
                                      └─► pushViewController(page(step), animated: true)
        EditorPaneViewModel.navigationHistory / canGoForward ──► ContentNavigationController
                                      └─► every live forward item: isEnabled, menu
```

用户返回（侧滑、返回键、长按返回键选一页）：

```text
UINavigationController pops page(s)
  └─► each popped page: leftNavigationStackHandler (next main-queue turn, no parent)
        └─► ContentCoordinator: topStep = last page still on the stack
              EditorArea.historyRoute(afterStackShrankTo: topStep)
                ├─ .jump(toIndex: topStep.index)   first report after a pop
                └─ nil                             the rest, and every page the coordinator replaced
```

## 界面原型图

线框图（iPhone，内容页；iPad 的内容栏相同，左边多出侧栏）：

```text
┌─ ContentNavigationController : UINavigationController ───────────────┐
│ ‹ NSView        NSWindow        [loading] [🔍] [ › ] [ ⧉ ]          │
│ back (system)   title           page items     + forward  + tabs     │
├──────────────────────────────────────────────────────────────────────┤
│ ~ ContentSourceEditorViewController / ContentTextViewController      │
│   @interface NSWindow : NSResponder                                  │
│   - (void)setContentView:(NSView *)view;   ← tap "NSView": menu      │
│                                                                      │
└──────────────────────────────────────────────────────────────────────┘

Tabs button menu (tap ⧉)          Forward button (tap: forward; hold:)   Link menu (SourceEditor: tap; text view: hold)
┌──────────────────────┐          ┌──────────────────────┐              ┌─────────────────────────────┐
│ ✓ C  NSWindow        │          │ C  NSView            │              │ Jump to Definition          │
│   C  NSView          │          │ P  NSCoding          │              │ Open in New Tab             │
│   P  NSCoding        │          └──────────────────────┘              │ Copy Name                   │
├──────────────────────┤                                                │ Show Generated Interface    │ ← page's own form
│ New Tab              │                                                └─────────────────────────────┘
│ Close Tab            │
│ Close Other Tabs     │  (2+ tabs)
└──────────────────────┘
```

空标签（新建的标签）：

```text
┌─ ContentNavigationController ────────────────────────────────────────┐
│ ‹ Objects                                              [ › ] [ ⧉ ]   │  forward disabled
├──────────────────────────────────────────────────────────────────────┤
│ ContentPlaceholderViewController      "Select a runtime object"     │
└──────────────────────────────────────────────────────────────────────┘
```

层级树：

```text
  MainSplitViewController : UISplitViewController            delegate: MainCoordinator
    .primary  SidebarNavigationController
~     SidebarRuntimeObjectViewController : UIKitViewController
~       UICollectionView (list)    dataSource: rx.sections adapter
~                                  delegate: SidebarRuntimeObjectViewController
~                                    contextMenuConfigurationForItemsAt → RuntimeObjectAction menu
~   .secondary  ContentNavigationController : UINavigationController
~                                  bound to EditorPaneViewModel (EditorAreaCoordinator)
~     ContentPlaceholderViewController / ContentSourceEditorViewController
~       / ContentTextViewController            : ContentNavigationStackPage (+)
          navigationItem.rightBarButtonItems
+           tabsItem : UIBarButtonItem          menu ← EditorPaneViewModel.tabBarSnapshot
+                                               actions → tabSelected / newTabClicked /
+                                                         tabClosed / tabCommandChosen(.closeOthers)
+           forwardItem : UIBarButtonItem       primaryAction → forwardClicked
+                                               menu ← navigationHistory.forwardItems
+                                                      → navigationHistorySelected
            findItem, loadingItem               (SourceEditor page only, unchanged)
~       ContentTextViewController
~         UITextView                    delegate: ContentTextViewController
+                                         primaryActionFor textItem → runtimeObjectClicked
+                                         menuConfigurationFor textItem → link menu
+                                         editMenuForTextIn → Generated Interface toggle
~       ContentSourceEditorViewController
~         bridge.editorView             navigationDelegate: ContentSourceEditorViewController
~                                         menuActionsForTokenIn → link menu (titles only)
```

## 详细设计

### AppCore：历史菜单的行

```swift
extension NavigationEntry {
    /// What a history menu and an unbound iOS page call the step: the display name, with
    /// " (Generated Interface)" when the step shows an Objective-C object as Swift imports it.
    public var historyTitle: String { get }
}

extension NavigationHistoryItem {
    /// The row of `entry`, the step at `index`: its history title and its icon — the object's glyph,
    /// or for an image the kind of what it is part of.
    public init(entry: NavigationEntry, index: Int)
}

extension NavigationHistorySnapshot {
    /// Every step of `history`, oldest first, and the step on screen (`-1` for a tab that has shown
    /// nothing).
    public init(history: NavigationHistory)
}
```

### AppCore：导航栈的步与改法

```swift
/// One page of a navigation stack that shows a tab's history a page per step, as the iOS family's
/// content column does: the tab, the step's index in its history and what the step shows.
public struct NavigationStackStep: Hashable, Sendable {
    public let tabID: DocumentTab.ID
    /// 0 for an empty tab's placeholder page.
    public let index: Int
    /// `nil` for an empty tab's placeholder page.
    public let entry: NavigationEntry?

    public init(tabID: DocumentTab.ID, index: Int, entry: NavigationEntry?)

    /// The pages that show `tab`: its history from the first step through the one on screen, or one
    /// placeholder page while it has shown nothing.
    public static func steps(showing tab: DocumentTab) -> [NavigationStackStep]
}

/// How a navigation stack showing `currentSteps` becomes one showing `desiredSteps`, keeping the
/// pages the two have in common from the bottom up.
public enum NavigationStackChange: Hashable, Sendable {
    /// The stack shows the desired steps already.
    case none
    /// One page more on top of the current ones.
    case push(NavigationStackStep)
    /// The first `keepingCount` pages, fewer than there are and at least one, are all that stay.
    case pop(keepingCount: Int)
    /// The first `keepingCount` pages stay and `appending` goes on top of them; animated while the
    /// stack stays on the same tab.
    case replace(keepingCount: Int, appending: [NavigationStackStep], isAnimated: Bool)

    /// - Parameter rebuildingTopPage: the top page is built again even when it shows the desired
    ///   step already — a Find hit to reveal in it.
    public init(from currentSteps: [NavigationStackStep], to desiredSteps: [NavigationStackStep], rebuildingTopPage: Bool = false)
}
```

算法：`keepingCount` 是两边从底部起相等（`==`，条目按对象身份与语言比）的最长前缀；`rebuildingTopPage` 为真且两边相同时，结果是不带动画地替换顶页（`.replace(keepingCount: 页数 - 1, appending: [顶页], isAnimated: false)`）。否则：

| 条件 | 结果 |
|---|---|
| 前缀 = 当前页数 = 应有页数 | `.none` |
| 前缀 = 当前页数，应有页数多一 | `.push(应有的最后一步)` |
| 前缀 = 应有页数 < 当前页数，前缀 ≥ 1 | `.pop(keepingCount: 前缀)` |
| 其余 | `.replace(keepingCount: 前缀, appending: 应有[前缀...], isAnimated: 当前第一页与应有第一页属于同一标签)` |

当前页数为 0（iPhone 上内容页都退回了列表）时按上表走：一步就是 `.push`，与今天一样。

```swift
extension EditorArea {
    /// The route that brings the focused pane's active tab back to `topStep`, the last page still on
    /// a navigation stack the user shortened — Back, the swipe, the back button's menu: `.jump` to its
    /// index while the active tab is that page's tab, its history stands past it and still holds the
    /// page's step at that index; `nil` otherwise, and for a stack left with no page of this tab.
    public func historyRoute(afterStackShrankTo topStep: NavigationStackStep?) -> SelectionRoute?
}
```

### AppCore：窗格与侧栏的新输入

```swift
// EditorPaneViewModel.Input — each focuses the pane first (.focusEditorPane(paneID)), as the
// jump bar's choice does.
@Init(default: Signal<Void>.empty()) public let forwardClicked: Signal<Void>          // → .forward
@Init(default: Signal<Int>.empty()) public let navigationHistorySelected: Signal<Int> // → .jump(toIndex:)
@Init(default: Signal<Void>.empty()) public let newTabClicked: Signal<Void>           // → .newTab

// EditorPaneViewModel.Output — this pane's active tab; the Mac's toolbar keeps taking the focused
// pane's from MainViewModel.
public let canGoForward: Driver<Bool>
public let navigationHistory: Driver<NavigationHistorySnapshot>

extension TabBarItem {
    /// The tab's icon as a value: the object's glyph at `NavigationHistorySnapshot.iconSize`, or the
    /// image kind; `nil` for an empty tab.
    public var iconDescriptor: IconDescriptor? { get }
}

extension RuntimeObjectAction {
    /// The commands `object` offers in a window with one editor pane and no Find navigator — the iOS
    /// family's: `actions(for:)` less Open in Next Editor Pane and Find Type References.
    public static func actionsInSinglePaneWindow(for object: RuntimeObject) -> [RuntimeObjectAction]
    /// On a link to `object`: the above less Open Generated Interface, which would skip resolving the
    /// link's target.
    public static func actionsInSinglePaneWindow(forLinkTo object: RuntimeObject) -> [RuntimeObjectAction]
}

extension NavigationEntry {
    /// "Show Generated Interface" / "Show Objective-C Interface"; nil without a Generated Interface.
    public var generatedInterfaceToggleTitle: String? { get }
}

extension SelectionRoute {
    /// Opens something or changes the tab on screen: a window that shows the content in the same column
    /// as the lists brings the content forward.
    public var bringsContentForward: Bool { get }   // .open, .selectAtRoot, .openImage, .newTab, .switchTab
    /// An explicit opening: a page-per-step stack rebuilds its top page even on the same step.
    public var rebuildsTopPage: Bool { get }        // .open, .selectAtRoot
}

// SidebarRuntimeObjectViewModel.Input
@Init(default: Signal<RuntimeObjectActionRequest>.empty())
public let runtimeObjectActionRequestedInCollapsedColumn: Signal<RuntimeObjectActionRequest>  // Open Generated Interface: .selectAtRoot first
/// A click on the list while it and the content share one column (a collapsed split view): the
/// object becomes the tab's only step, so Back from it leads back to this list.
@Init(default: Signal<SidebarRuntimeObjectCellViewModel>.empty())
public let runtimeObjectClickedInCollapsedColumn: Signal<SidebarRuntimeObjectCellViewModel>
```

`runtimeObjectClicked` 不再有 `#if`：两端都是 `.open(object, in: .focusedTab)`。

### AppUI

```swift
// ContextMenus/RuntimeObjectAction+Menu.swift — moved from the macOS app, unchanged titles.
extension RuntimeObjectAction {
    public var menuTitle: String { get }
    public var menuImage: NSUIImage? { get }
    package var menuSymbol: SystemSymbol { get }   // the symbol menuImage draws, for the tests
}

// Content/ContentInterface+Theme.swift
extension ContentInterface {
    /// The text item tag every link carries on UIKit (iOS 17, visionOS 1; not tvOS), which the text
    /// view hands back with the link's range; the target is looked up with `linkedRuntimeObject(at:)`.
    public static let linkTextItemTag: String
}
```

### iOS：协调器与页面

```swift
/// A page of the content column: the step it shows, and the pane's bar items it carries.
protocol ContentNavigationStackPage: UIViewController {
    var navigationStackStep: NavigationStackStep { get }
    /// Set before the view loads; put to the right of the page's own items.
    var paneBarButtonItems: [UIBarButtonItem] { get set }
}

final class EditorAreaCoordinator: BaseCoordinator<EditorAreaRoute, Transition<ContentNavigationController>> {
    init(documentState: DocumentState)
    let contentCoordinator: ContentCoordinator
    // .sync / .apply(route): contentCoordinator.synchronize(after:), then .none()
}

class ContentCoordinator: NavigationCoordinator<ContentRoute> {
    /// Brings the pages in line with the focused pane's active tab after `selectionRoute` changed
    /// the document (`nil` for the first time), on the navigation controller holding them — this
    /// coordinator's own while the split view is expanded, the sidebar's when a collapsed split view
    /// has moved them there (the pages below them are kept as they are).
    func synchronize(after selectionRoute: SelectionRoute?)
}

extension UIKitViewController {
    /// Makes the view model and binds it the first time the page comes on screen
    /// (`viewIsAppearing`), not before.
    /// `makeViewModel` returns nil when the coordinator it holds weakly is gone; the page stays unbound.
    func bindWhenFirstShown(_ makeViewModel: @escaping () -> ViewModel?)
}
```

- 新页：对象那一步是 SourceEditor 页（这个构建带 SourceEditor 时）或文本页，`navigationItem.title = entry.historyTitle`，`bindWhenFirstShown { ContentTextViewModel(runtimeObject:, interfaceLanguage: entry.interfaceLanguage, highlightRequest:, documentState:, router: self) }`，只有顶上那页拿到 highlight；空标签与镜像那一步是占位页。每页的 `leftNavigationStackHandler` 调协调器的 `pageDidLeaveNavigationStack()`：取实际装着页面的导航控制器上最后一个内容页的步，交给 `historyRoute(afterStackShrankTo:)`，有路由就发。
- 执行 `.pop(keepingCount:)` 用 `popToViewController(_:animated: true)`，`.replace` 用 `setViewControllers(下面的非内容页 + 保留的页 + 新页, animated:)`，`.push` 用 `pushViewController(_:animated: true)`。
- `ContentNavigationController.makePaneBarButtonItems()` 返回 `[tabsItem, forwardItem]`（`rightBarButtonItems` 里第一个在最右），各存进一张 `NSHashTable<UIBarButtonItem>.weakObjects()`；`setupBindings` 订阅 `canGoForward`、`navigationHistory`、`tabBarSnapshot`，每次变化给表里每个按钮重设 `isEnabled` 与 `menu`。菜单图标经 `IconDescriptor.image`。

## 影响

### 用户可见变化

- iOS、越狱版与 visionOS：内容页导航栏右侧多了前进按钮与标签按钮；长按返回键列出之前的页（系统行为，现在和历史一致）。
- iPad：点侧栏的对象不再清空历史，返回回到上一个对象；想回到「只有这一个对象」可以开新标签。iPhone 上点侧栏的行为不变。
- 内容页的菜单多了 Open in New Tab、Copy Name 与 Generated Interface 切换；越狱版与 visionOS 的内容页里类型名可以点了。
- 侧栏的对象行可以长按。
- Mac：没有变化。

### 可发现性

前进与标签按钮常驻导航栏，前进按钮没有下一步时灰掉；长按返回键、长按前进键是系统惯例。文本页的链接没有下划线，与 Mac 的文本视图一致，靠点一下发现。

## 落地步骤

1. **历史菜单的行搬进 AppCore 的值类型**（完成） —— 改动地图第 1–5 行
   - 依赖：无
   - 行为：`historyTitleAddsGeneratedInterfaceSuffix`；`snapshotListsEveryEntryWithTheCurrentIndex`；`emptyHistorySnapshotHasNoCurrentIndex`；`historyItemUsesObjectGlyphOrImageKind`（原 `MainViewModel` 的两例）；Mac 的历史菜单不变
   - 验收：`queued-build swift build --build-tests` 后 `swift test --skip-build --filter 'NavigationHistoryTests|MainViewModelTests'` → 退出码 0，新用例在列
   - 证据：`swift test --skip-build --filter 'NavigationHistoryTests|MainViewModelTests'` → 退出码 0，`Test run with 20 tests in 2 suites passed`；新加的四例都在列；`AppCoreBoundaryTests|AppTargetBoundaryTests` 退出码 0

2. **导航栈的步、改法与回报路由**（完成） —— 第 6–9 行
   - 依赖：无
   - 行为：`stepsOfEmptyTabAreOnePlaceholder`；`stepsRunThroughTheCurrentEntry`；`sameStepsChangeNothing`；`oneMoreStepPushes`；`shorterPrefixPops`；`otherTabReplacesWithoutAnimation`；`sameTabDivergingReplacesAnimated`；`rebuildingTopPageReplacesTheTop`；`emptyStackPushesTheFirstStep`；`shrunkStackJumpsBackToTheTopPage`；`secondReportAfterAPopIsNil`（任何顺序只跳一次）；`replacedStackReportsNothing`；`otherTabsPageReportsNothing`
   - 验收：`swift test --skip-build --filter NavigationStackChangeTests` → 退出码 0（只有单元测试）
   - 证据：实现前构建失败（`cannot find type 'NavigationStackStep'`）；`swift test --skip-build --filter NavigationStackChangeTests` → 退出码 0，`Test run with 13 tests in 1 suite passed`；守卫与相关套件 66 例通过

3. **窗格的前进、历史与新建标签**（完成） —— 第 10–12 行
   - 依赖：步骤 1
   - 行为：`forwardClickFocusesPaneThenGoesForward`；`historySelectionJumpsInThisPane`；`newTabClickAddsTabToThisPane`；`canGoForwardFollowsThisPanesActiveTab`；`navigationHistoryFollowsTabSwitch`；`tabIconDescriptorMatchesEntry`
   - 验收：`swift test --skip-build --filter EditorPaneViewModelTests` → 退出码 0（只有单元测试）
   - 证据：实现前构建失败（`Output has no member 'canGoForward'`）；`swift test --skip-build --filter EditorPaneViewModelTests` → 退出码 0，`Test run with 17 tests in 1 suite passed`（新 6 例）；边界守卫通过

4. **单栏窗口的对象命令与侧栏两种点击**（完成） —— 第 13–15 行
   - 依赖：无
   - 行为：`singlePaneWindowOmitsNextPaneAndTypeReferences`；`singlePaneWindowKeepsGeneratedInterfaceWhenOffered`；`clickOpensInFocusedTabOnEveryPlatform`；`collapsedColumnClickResetsTheTab`
   - 验收：`swift test --skip-build --filter 'RuntimeObjectActionTests|SidebarRuntimeObjectViewModelTests'` → 退出码 0；AppCore 与 AppUI 测试整体不新增失败（与 `next` 基线对照）
   - 证据：`--filter 'RuntimeObjectActionTests|SidebarRuntimeObjectViewModelTests'` → 退出码 0，19 例通过；AppCore + AppUI 全量 1217 例退出码 1，失败的都是既有红灯（Call Hierarchy 超时、标题悬停副标题、语料两条），另四例单独重跑通过

5. **对象命令的标题挪进 AppUI，UIKit 文本挂链接 tag**（完成） —— 第 16–19 行
   - 依赖：无
   - 行为：Mac 的各处对象菜单标题与图标不变；`SystemSymbolTests` 载入新加的每个符号
   - 验收：`swift test --skip-build --filter SystemSymbolTests` → 退出码 0；Tuist workspace 编 macOS App（`RuntimeViewer macOS`）→ 退出码 0；`xcodebuild` 编 `RuntimeViewer iOS`（generic iOS Simulator）→ 退出码 0
   - 证据：`--filter 'SystemSymbolTests|RuntimeObjectActionMenuTests|AppCoreBoundaryTests|CrossLayerDependencyTests|ContentTextRendererTests'` → 退出码 0（23 例，含新的 `RuntimeObjectActionMenuTests` 标题与符号逐项不变）；Tuist `RuntimeViewer macOS` Debug → `BUILD SUCCEEDED`；`RuntimeViewer iOS`（generic iOS Simulator）→ 退出码 0

6. **iOS 的编辑区协调器与「导航栈即历史」，带前进按钮**（完成） —— 第 20–28 行
   - 依赖：步骤 2、3
   - 行为：内容链接压一页；返回、侧滑、长按返回键选一页都让历史跟着退；前进按钮前进一步、长按选之后的步；没有下一步时前进灰掉；Generated Interface 那一步回来时仍是 Swift 形式；深的历史只为显示出来的页生成接口
   - 验收：`xcodebuild` 编 `RuntimeViewer iOS`、`RuntimeViewer iOS Jailbroken`、`RuntimeViewer visionOS` → 退出码 0；界面——要你看（或你授权后我用 sim-use 在 iPhone 与 iPad 模拟器上走）：iPad 上 A → 链接 B → 链接 C，返回到 B，前进到 C；长按返回键选 A，再长按前进键能选 B、C
   - 证据：`RuntimeViewer iOS`、`RuntimeViewer iOS Jailbroken`、`RuntimeViewer visionOS` 三个 scheme `xcodebuild build` → 均退出码 0、无 `error:`；守卫 `AppTargetBoundaryTests|CrossPlatformSourceGuardTests|AppCoreBoundaryTests` 14 例通过。界面要你看：iPad 上 A → B → C，返回到 B、前进到 C，长按返回键选 A、长按前进键能选 B、C，前进没有下一步时灰掉，Generated Interface 那一步回来仍是 Swift 形式

7. **标签按钮**（完成） —— 第 22 行（标签部分）
   - 依赖：步骤 6
   - 行为：标签菜单列出全部标签、当前的打勾；New Tab 换成空标签的占位页；切换标签换栈不带动画，各标签的历史互不影响；Close Tab 后显示相邻标签；Close Other Tabs 只在两个以上标签时出现
   - 验收：iOS 三个 scheme 编过 → 退出码 0；界面——要你看（或授权后模拟器）：开两个标签各走两步，来回切换，各自的返回与前进正确
   - 证据：三个 iOS scheme `xcodebuild build` → 均退出码 0、无 `error:`；守卫 14 例通过。界面要你看：两个标签各走两步、来回切换，各自的返回与前进正确；New Tab 换成占位页；Close Tab 后显示相邻标签；只有一个标签时 Close Tab 灰掉、Close Other Tabs 不出现

8. **侧栏：按布局点击，长按开新标签**（完成） —— 第 29 行
   - 依赖：步骤 4、7
   - 行为：iPad 展开时点侧栏对象记进历史；iPhone 折叠时点对象换掉历史、返回回列表；长按行的菜单只有单栏窗口的命令，Open in New Tab 开新标签并显示
   - 验收：iOS 三个 scheme 编过；界面——要你看（或授权后模拟器）：iPad 点 A 再点 B，返回回到 A；iPhone 点 A、退回列表、点 B，返回回到列表
   - 证据：三个 iOS scheme `xcodebuild build` → 均退出码 0、无 `error:`；守卫 14 例通过。界面要你看：iPad 点 A 再点 B，返回回到 A；iPhone 点 A、退回列表、点 B，返回回到列表；长按行只有 Open in New Tab、Open Generated Interface（对象有时）、Copy Name，Open in New Tab 开新标签并显示

9. **内容区菜单与文本页链接**（完成） —— 第 30–31 行
   - 依赖：步骤 5、6
   - 行为：`generatedInterfaceToggleTitle`；`linkInSinglePaneWindowOmitsGeneratedInterface`；SourceEditor 页链接菜单有 Jump to Definition 与链接命令；ObjC 对象页的菜单有 Show Generated Interface / Show Objective-C Interface，切换记作新一步；文本页点链接跳转、长按弹出同样的菜单，选中文字的编辑菜单有切换项；Copy Name 进剪贴板
   - 验收：iOS 三个 scheme 编过；界面——要你看（或授权后模拟器）：越狱版或 visionOS 的文本页点 `NSView` 跳过去；SourceEditor 页对 `NSWindow` 切 Generated Interface，返回回到头文件
   - 证据：两个新用例实现前编译失败；`--filter 'RuntimeObjectActionTests|NavigationHistoryTests|…守卫'` → 退出码 0，38 例通过；三个 iOS scheme 均退出码 0、无 `error:`（iOS 编进了 SourceEditor 页）。界面要你看：文本页点 `NSView` 跳转、长按出菜单；SourceEditor 页切 Generated Interface 后返回回到头文件；Copy Name 进剪贴板

C1. **检查点：iOS 上完整走一遍导航**（完成，三处没验到） —— 依赖：步骤 6–9
   - 验收：iPhone 与 iPad 模拟器各走一遍步骤 6–9 的界面场景，外加分栏在折叠与展开之间切换（iPad 窗口拉窄再拉宽）后历史与页面仍一致 → 全部符合；没有授权时由你按这份清单看
   - 证据：用户授权后在 iPhone 18 Pro 与 iPad Pro 11 英寸（M5）模拟器（iOS 27.2，sim-use）上走过：链接菜单与跳转、返回与前进、前进键长按菜单与一次前进两步、iPhone 列表点对象换掉历史、iPad 点对象记进历史、标签菜单的新建、切换与关闭、各标签历史独立、侧栏长按菜单、折叠时长按 Open Generated Interface（栈为头文件之上一页 Swift 形式，TH.2 与 TH.7）、内容页的 Generated Interface 切换；全部符合。没验到：系统返回键的长按菜单（sim-use 的长按在「设置」App 里同样只算点按）、分栏折叠与展开之间切换（TH.3）、越狱版与 visionOS 的 `UITextView` 页

10. **文档**（完成） —— 第 32–34 行
    - 依赖：C1
    - 行为：`RuntimeViewerUsingUIKit/AGENTS.md` 的 Navigation 一节写现行规则；愿景的 5a 写成三篇；索引登记
    - 验收：`git diff --stat` 只含这三处文档与提案；AGENTS 里提到的类型名都能在代码里找到
    - 证据：`git diff --stat` 只含 `RuntimeViewerUsingUIKit/AGENTS.md`、愿景与提案索引；文档提到的 29 个标识符逐个 `grep -rF` 都找得到

## 实测结果

最终验证（功能分支最后一次提交，Mac Studio Ultra，Xcode 27.2）：

| 验证 | 结果 |
|---|---|
| `RuntimeViewer iOS`（generic iOS Simulator，带 SourceEditor）、`RuntimeViewer iOS Jailbroken`（generic iOS，arm64e）、`RuntimeViewer visionOS`（generic visionOS Simulator） | 三个都 `BUILD SUCCEEDED`，无 `error:` |
| Tuist workspace `RuntimeViewer macOS`（Debug） | `BUILD SUCCEEDED` |
| AppCore + AppUI 全量 `swift test` | 1229 例，退出码 1；失败的都是这台机器上的既有红灯：必红的 4 条（Call Hierarchy 超时、标题悬停副标题、`BackgroundWorkProcessActivityTests` 与 `ReportSharedByEngineTests` 的语料构建），满载才红的 8 条单独重跑（6 个套件 48 例）全过 |
| 新加与改过的测试 | `NavigationStackChangeTests`、`NavigationStackSynchronizationRequestTests`、`SelectionRouteContentColumnTests`、`EditorPaneViewModelTests`、`SidebarRuntimeObjectViewModelTests`、`RuntimeObjectActionTests`、`RuntimeObjectActionMenuTests`、`NavigationHistoryTests`、`MainViewModelTests` 全过 |

**界面验收**：用户授权后在 iPhone 与 iPad 模拟器上走过检查点 C1 的场景，全部符合（详见 C1 的证据），自审的 TH.2、TH.7 在 iPhone 上实际确认。

**没做的验证**：系统返回键的长按菜单（模拟的长按只算点按，系统 App 里也一样，只能在真机上看）；分栏在折叠与展开之间切换（TH.3，模拟器里改不了窗口宽度）；`UITextView` 内容页（越狱版只能装到真机，visionOS 没有建模拟器）；TH.10 只是没有观察到内容栏卡住。

## 后续项

- **Inspector 上 iOS**（5a 第二篇）：右侧栏或弹出层、五个标签页的 UIKit 版。
- **跳转栏与镜像页上 iOS**（5a 第三篇）：届时镜像那一步不再显示占位页。
- **iPad 的标签条**：随 5e 的多栏编辑区。
- **iPad 接键盘时的历史与标签快捷键**（⌘[、⌘]、⌘T、⌘W）。
- **在真机上看**：系统返回键的长按菜单、越狱版的 `UITextView` 页链接；**在可改窗口宽度的环境里看**：分栏折叠与展开之间切换（TH.3）。
- **`ContentTextViewModel.Output.runtimeObjectName` 已没有视图使用**，可连同它的测试删掉；不在本提案范围。
- **窗口带出内容栏（`show(.secondary)`）与侧栏协调器的压栈不看转场**：侧滑进行中恰好收到路由才会叠转场，风险低，与内容栏的等待一并在模拟器上看过再定。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-13 | Created as Draft | 愿景 iOS 功能对齐的 5a 导航开始；4 项前序（引擎管理、设置、窗口模型、AppCore 放开）都已落地。 |
| 2026-12-13 | 5a 拆成三篇，这一篇做标签页、历史与内容区跳转 | 用户选定。Inspector 与跳转栏各是一整块界面、与历史互不依赖，合在一篇会超过二十步。 |
| 2026-12-13 | 可选工序：用了带验收，没用独立方案对比和小实验 | 用户选定。轻量档、方向已由愿景定；要用的 API 都有文档。 |
| 2026-12-13 | 历史的呈现：导航栈即历史，加前进按钮 | 用户选定。否了「照 Mac 一页重绑、导航栏放后退前进两个按钮」：导航栏上会有两种返回，侧滑回到列表而不是上一步。 |
| 2026-12-13 | 标签的呈现：两端都用导航栏上的标签菜单 | 用户选定。否了「iPad 这一篇就加标签条」（标签条要跟着栏走，随 5e）与「仿 Safari 的标签总览」（工作量最大）。 |
| 2026-12-13 | 侧栏点对象按布局定 | 用户选定：展开时照 Mac 记进历史，折叠时换掉历史、返回回列表。否了两端一律记进历史（iPhone 上返回会先回上一个对象）与一律换掉（iPad 上点侧栏攒不出历史）。 |
| 2026-12-13 | 前进与标签按钮属于窗格，iOS 照 Mac 加一层编辑区协调器 | 5e 有多栏时每栏各有一套，不必搬家；`EditorPaneViewModel` 要一个 `Router<EditorAreaRoute>`，由这个协调器担任。 |
| 2026-12-13 | 回报用「栈上剩下的最上面一页」而不是「离开的那一页」 | 一次退好几页时，各页的回报顺序不定；按剩下的页算，只有第一个回报发出 `.jump`，中间不会出现历史比栈深、协调器又把页压回去的状态。 |
| 2026-12-13 | SourceEditor 页的 Generated Interface 切换用两个标题 | 重建版 UIKit 菜单项只有标题与回调（26.6.10 的 `MenuItem`），不能打勾；文本页也用同样两个标题，两种内容页一致。 |
| 2026-12-13 | 用户批准，开始实现 | 状态改 Accepted。 |
| 2026-12-13 | 可选工序：每步交给 subagent | 用户选定。步骤多、跨两层，当前会话做到后面会被压缩不止一次；主会话只调度与核对。 |
| 2026-12-13 | 回报路由多核对一条：栈顶页的步仍是历史在那个位置上的步 | 实现时定。历史被整个换掉后留下的过期页不会触发跳转。 |
| 2026-12-13 | `menuImage` 不加 `@MainActor`，另有 `package` 的 `menuSymbol` | 实现时定。`SystemSymbol.image` 本身不是 main actor 隔离的；测试经 `menuSymbol` 逐项核对符号名。 |
| 2026-12-13 | 页面标题只取步的 `historyTitle`，不再绑 `ContentTextViewModel` 的对象名 | 实现时定。一页的对象不会变；绑对象名会让 Generated Interface 那页丢掉后缀，返回键菜单的标题前后不一。 |
| 2026-12-13 | 编辑区协调器与内容协调器共用内容导航控制器为根，内容协调器是它的子协调器 | 实现时定。与 Mac 上编辑区协调器持有内容协调器的结构一致；占位页建好即绑定（成本低），对象页首次显示才绑定。 |
| 2026-12-13 | 只有一个标签时 Close Tab 灰掉 | 实现时定。`EditorArea.closeTab(_:)` 不关唯一一栏的最后一个标签，点了也不会有反应。 |
| 2026-12-13 | 侧栏长按菜单的 Open in New Tab 也走 `runtimeObjectActionRequested` | 实现时定。`perform(.openInNewTab, on:)` 与 `runtimeObjectOpenedInNewTab` 都发 `.open(…, in: .newTab)`，一条路更简单；那两个输入的 doc comment 随之改写。 |
| 2026-12-13 | 链接菜单不提供 Open Generated Interface；Open in New Tab 走链接的打开路径 | 实现时发现：链接的目标要经引擎解析才是真正的对象，`perform(_:on:)` 会打开未解析的目标；Mac 的链接菜单同样不提供这一项。侧栏行的菜单保留它。 |
| 2026-12-13 | 切换项的标题放进 AppCore（`NavigationEntry.generatedInterfaceToggleTitle`） | 实现时定。两种内容页共用，能在包测试里验。 |
| 2026-12-13 | 第 1 轮自审修了四处 | 折叠时开到已在别的标签的对象看不见内容 → 带出内容栏的路由加上 `.newTab`、`.switchTab`；折叠时长按 Open Generated Interface 接在旧历史后 → 先换掉历史；明确的再次打开不重建页面 → 不带动画地重建顶页；分栏展开后内容栏可能为空 → 展开时 `.sync`（这一条没有复现测试，iOS 没有测试 target，待模拟器验证）。 |
| 2026-12-13 | 第 2 轮自审：转场进行中不改栈；一处发现不修 | 同一轮连来两条路由时第二次改栈会落在转场中 → 等转场结束一起对齐（没有复现测试，UIKit 转场时序需模拟器验证；合并规则有包测试）。页面离开的报告推迟到下一轮主线程、期间路由把退掉的页压回来 → 不修：窗口只有几毫秒，人的点按落不进去。 |
| 2026-12-13 | 第 3 轮自审：一处修、一处不修 | 完成回调里对齐时可能再去等那段已结束的转场、待办永远挂住 → 对齐时不再等它（没有复现测试，未复审）；侧滑中途另一只手点侧栏，打开的对象落进前进历史 → 不修：要双手同时操作，前进键仍能打开。 |
| 2026-12-13 | 实现完成，待用户看过后收尾 | 文档判断：不另写使用指南或实现说明，规则在 `RuntimeViewerUsingUIKit/AGENTS.md`；用户手册不写 iOS 版，不改 Wiki；没有新术语。 |
| 2026-12-13 | 模拟器上走过检查点 C1 | 用户授权后在 iPhone 与 iPad 模拟器上验收，全部符合；系统返回菜单、分栏切换与 `UITextView` 页没验到，列为后续项。 |
| 2026-12-13 | Implemented | 取号 0128，在本地合进 `next`。文档判断见上一行：不另写使用指南或实现说明，规则在 `RuntimeViewerUsingUIKit/AGENTS.md`，没有新术语。 |
