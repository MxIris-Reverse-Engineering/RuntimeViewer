# 0132 - iOS 侧栏的书签、Find 与 Report 导航器

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-14
- **最后更新**: 2026-12-15
- **所属愿景**: [iOS 版功能对齐](../Visions/IOSFeatureParity.md)（第五步「5b 侧栏」：书签、Find（含交叉引用）、Report（含 iOS 的引擎图标）；Filter Scope 与 Find 语料的派生数据不在这一篇）
- **关联提案**: [0131-ios-editor-tab-strip](0131-ios-editor-tab-strip.md)（同批的另一篇，先实现）、[0128-ios-tabs-history-and-content-jumps](0128-ios-tabs-history-and-content-jumps.md)（iOS 的历史与对象命令；`actionsInSinglePaneWindow` 去掉 Find Type References 的理由在那里）、[0029-find-navigator](0029-find-navigator.md)、[0050-find-patterns-and-recent-queries](0050-find-patterns-and-recent-queries.md) 与 [0056-cross-references](0056-cross-references.md)（Mac 的 Find、pattern 与交叉引用）、[0030-report-navigator](0030-report-navigator.md)（Mac 的 Report）、[0033-runtime-bookmark-scope](0033-runtime-bookmark-scope.md)（书签按 engine 存放）、[0055-engine-scoped-background-work](0055-engine-scoped-background-work.md)（Report 显示的后台工作按 engine 共享）、[0101-settings-screen-on-ios](0101-settings-screen-on-ios.md)（iOS 设置页「功能在 iOS 上可用才加页」的规则）
- **实现分支 / PR**: `feature/ios-sidebar-navigators`，从 `next` 切出，worktree `.worktrees/RuntimeViewer-IOSSidebarNavigators`
- **配套文档**: 无单独文档；规则写进 `RuntimeViewerUsingUIKit/AGENTS.md`（新增 Sidebar navigators 一节）
- **网页版**: 同目录同名的 `.html`

## 摘要

iOS、越狱版与 visionOS 的侧栏顶部多一个导航器分段控件，和 Mac 一样分四页：镜像（或对象）列表、书签、Find、Report。书签可以从镜像行与对象行的长按菜单加入，在书签页用长按菜单上移、下移与移除。Find 与 Mac 全套一致：文本、正则与成员查找，交叉引用（Callers、Callees、Type References），范围选择，最近查询，结果过滤；对象菜单里的 Find Type References 在 iOS 上也有了。Report 列出 engine 的后台索引、语料构建与交叉引用准备，可取消、推出、清空历史。设置里多出 Indexing 与 Search 两页。Mac 版不变。

## 动机

完整动机见愿景《[iOS 版功能对齐](../Visions/IOSFeatureParity.md)》。这一步特有的：

- **iOS 上查不了东西。** iOS 的侧栏只有镜像列表与对象列表（`RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Sidebar/SidebarCoordinator.swift:37-63`），没有 Find：想找一个方法名、看谁调用了某个函数，只能一个镜像一个镜像地翻。对象菜单特意去掉了 Find Type References（`RuntimeObjectAction.actionsInSinglePaneWindow(for:)`，`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/ContextMenus/RuntimeObjectAction.swift:50-54`，注释写着「no Find yet」）。
- **后台在干什么看不到。** iOS 上 engine 一样在后台索引、建语料（每个 engine 一份 `RuntimeEngineBackgroundWork`，与平台无关），却没有任何地方显示进度、也取消不了。
- **常看的镜像与对象没法收藏。** 书签在 Mac 上按 engine 存在 `AppDefaults` 里（跨平台），iOS 没有入口。
- **ViewModel 都已就绪，缺的是界面。** `FindViewModel`、`FindSession`、`FindScopeChooserViewModel`、`ReportViewModel`、两个书签 ViewModel 都没有平台限定（`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Find/`、`Reports/`、`Sidebar/`）；交叉引用命令 iOS 启动时就装好了（`RuntimeCrossReferences.install()`，`RuntimeViewerUsingUIKit/AGENTS.md` 启动顺序第 2 步）。挡在前面的只有：两个侧栏层级的路由在 iOS 上是 `SidebarRoute` 的别名（`Sidebar/SidebarRoutes.swift:31-89` 的 `#else` 分支），Find 与 Report 的 ViewModel 要的 `FindNavigatorRoutable` 因此拿不到；以及 AppUI 里画 Find 结果、引擎图标的那几处只有 AppKit 版。

## 前期调研

- **Mac 的侧栏结构**：两层，每层一个 `TabViewController`（分段控件压在列表上，`pageLayout = .underSegmentedControl`），各四页（`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Sidebar/Root/SidebarRootCoordinator.swift:17-69`）：根层是 Directory、Bookmarks、Find、Report，对象层是 Objects、Bookmarks、Find、Report；Report 的图标在有工作进行时带标记（`documentState.reportActivity: Driver<Bool>`，`Document/DocumentState.swift:486`）。两层的 Find 绑同一个 `FindSession`，换层不丢搜索。`SidebarRoute.showFind` / `.showFindResults` / `.showReports` 发给当前那一层（`Sidebar/SidebarCoordinator.swift:48-68`）。
- **Find 的 ViewModel 接口**：`FindViewModel.Input` 有模式路径的选择、成员种类、大小写、范围菜单、提交查询、最近查询、清空最近、过滤、点击 / 新标签 / 下一栏打开、展开收起、选中、交叉引用命令、Show Runtime Calls、拷贝；`Output` 有查询、模式路径、范围标题与菜单、占位文字、能否插 pattern、最近查询、结果节点与 `FindResultsPresentation`、摘要、是否在搜、聚焦请求、过滤与范围是否可用、Show Runtime Calls（`Find/FindViewModel.swift` 的 `Input` / `Output`）。点结果走 `navigate(to:destination:)`，发 `.open(…, highlighting:)`（同文件 :187-195）。Mac 的结果行菜单：先列这一行能做的交叉引用（`Find <模式>`），能开标签的行再加 Open in New Tab、Open in Next Editor Pane，最后 Copy（`Find/FindViewController.swift:414-431`）。
- **Find 在 AppUI 里只有 AppKit 版的部分**：`FindModePathControlAdapter`、`FindQueryFieldMenuAdapter`、`FindQueryTerm+FindPatternComponents`、`FindRecentQueries+AttributedTitle`、`FindResultsPresentation+OutlineView`、`FindResultActivation`、`FindResultCellStyle`、`NSColor+Xcode`，以及 `RowTextStyle.findResult(_:)`（`RuntimeViewerPackages/Sources/RuntimeViewerAppUI/Find/`、`Presentation/RowText+AttributedString.swift:48-70`）。
- **UIKitPlus 已有的控件**：弹出式路径控件 `NSPopUpPathControl : UIControl`（与 macOS 同名、同一份头文件），过滤框 `NSFilterTokenField` / `NSFilterSearchField : UISearchTextField` 与过滤栏 `NSFilterControlBar : UIView`（`AppKitPlus/Documentations/FeatureMap.md` 两节「UIKit（UIKitPlus）」）。**没有** `NSFindPatternSearchField`：find pattern 框只有 macOS。`UISearchTextField` 的 token 只能排在文字前面（同一份 FeatureMap：「文字只能跟在 token 后面」），所以 pattern 夹在文字中间的查询在 iOS 上没有现成控件。RuntimeViewerAppUI 在 iOS 与 visionOS 上链接 UIKitPlus（`RuntimeViewerPackages/Package.swift:555-557`）。
- **Report**：`ReportViewModel.Input` 是页面是否可见、取消、全部取消、清空历史、打开设置、双击行（「Turned off in Settings」的行打开设置）、过滤、只看进行中、推出（`Reports/ReportViewModel.swift` 的 `Input`）；能被关掉的是后台索引与可搜索接口两类（`Reports/ReportTreeBuilder.swift:41, 92`）。引擎分组行的图标在 macOS 以外是 `nil`（`Reports/ReportGroupWork.swift:47-53`），AppUI 画引擎图标的 `RuntimeEngineIconProvider` 只有 macOS 版（`RuntimeViewerAppUI/Engine/RuntimeEngineIconProvider.swift`），UIKit 分支画的是空图（`Presentation/IconDescriptor+Image.swift:40-46`）。
- **书签**：`SidebarRootDirectoryViewModel.Input.addBookmark`、`SidebarRuntimeObjectListViewModel.Input.addBookmark`；两个书签 ViewModel 的 `Input` 是 `moveBookmark: Signal<ListMove>` 与 `removeBookmark`（`Sidebar/Root/SidebarRootBookmarkViewModel.swift`、`Sidebar/RuntimeObject/SidebarRuntimeObjectBookmarkViewModel.swift`）。Mac 的入口是行右键菜单的「Add Item to Bookmark」（`Sidebar/Root/SidebarRootDirectoryViewController.swift:34-37`）。
- **iOS 侧栏现状**：根页只绑点击与过滤（过滤框被注释掉了，`Sidebar/SidebarRootViewController.swift:30-46`），镜像行没有长按菜单；`SidebarRootViewModel` 执行镜像命令的 `perform(_:on:)` 与输入 `imageActionRequested` 都在 `#if os(macOS)` 里（`Sidebar/Root/SidebarRootViewModel.swift:231-254, 308-314`），而镜像命令表在 iOS 上会给出 Show in Finder（`isOnThisMac(.local)` 为真，:225-227）。对象页顶部是 `UISearchBar`，行有长按菜单（`Sidebar/SidebarRuntimeObjectViewController.swift:93-102, 159-200`）。
- **iOS 的设置页只有五页**（`RuntimeViewerSettingsUI/SettingsViewController.swift:21-36`）；`SearchSettingsView`（60 行）与 `IndexingSettingsView`（321 行，其中派生数据一节用 macOS 的 `DerivedDataClient`）都在 `#if os(macOS)` 里。
- **折叠时点 Find 结果**：0128 定了 iPhone 上点侧栏对象换掉整个历史（`.selectAtRoot`），返回直接回列表；`.selectAtRoot` 现在不带高亮参数（`EditorArea/SelectionRoute.swift:53`），而 Find 结果要滚到命中处并闪一下。

## 提议方案

### 侧栏的导航器切换

- 两层侧栏页（镜像列表那层、进到镜像后的对象那层）都换成一个导航器容器：导航栏下方一个四段的分段控件（`UISegmentedControl`），左右各缩进 16 点，与列表行对齐；当前那一页从控件下方 8 点开始，与 Mac 的页面从分段控件下方 8 点开始一致。图标与 Mac 相同：`folder`（对象层是对象列表的图标）、`bookmark`、`magnifyingglass`、Report 的符号，15 点；选中段整块填 tint 色、图标换填充版并变白，与 Mac 选中段填强调色一致。Report 那一段在 engine 有工作进行时带一个小活动标记（跟随 `documentState.reportActivity`），VoiceOver 读作「Report, In Progress」。
- 每层的四页各有一个协调器管：iOS 新增 `SidebarRootCoordinator` 与 `SidebarRuntimeObjectCoordinator`，路由就是 Mac 的 `SidebarRootRoute` 与 `SidebarRuntimeObjectRoute`（AppCore 去掉 iOS 上的别名，两端一份），`.find` / `.findResults` / `.reports` 等选中对应的页。只在 Mac 上有界面的路由（Filter Scope 的 `.scope`、Private 标签的 `.privateDeclaration`、`.revealSelectedRuntimeObject`）在 iOS 上不做任何事。
- 原来的侧栏协调器照旧管两层之间的推入与退出，推入的是对象层协调器的容器；镜像根页的齿轮、打开按钮与文件窗口的关闭按钮仍在根层的导航栏上。`SidebarRoute.showFind`、`.showFindResults`、`.showReports` 交给栈顶那一层，和 Mac 一样。
- 两层的 Find 与 Report 绑同一个 `FindSession` 与同一份 engine 后台工作，推入、退出不丢搜索与报告。
- 镜像列表与对象列表都横跨整页、一直滚到屏幕底边，行的左右缩进交给列表自己的侧栏样式，最后一行由安全区让开 home 指示条；对象列表顶部的过滤框换成与 Find、Report 相同的 `NavigatorFilterField`（见 Find 一节），左右缩进 16 点。

### 书签

- 根层书签页列出这个 engine 的镜像书签，对象层书签页列出当前镜像的对象书签，复用现有的列表页（`SidebarRootViewController`、`SidebarRuntimeObjectViewController`）各绑书签 ViewModel，点行的行为与列表页相同。
- **加入**：镜像行（根层列表页）与对象行（对象层列表页）的长按菜单加「Add to Bookmarks」。镜像行今天没有长按菜单，这次一并加上，内容是 Mac 镜像菜单里 iOS 能做的：Open、Find in Image、Copy Name、Copy Path、Copy Full Path（不含 Show in Finder 与 Show Naming Word Cloud，前者 iOS 没有 Finder，后者词云还没到 iOS），再加 Add to Bookmarks。
- **删除与排序**：书签行的长按菜单里有 Move Up、Move Down（列表没在过滤时）与 Remove from Bookmarks；书签下列出的子行（如泛型特化）没有这些命令。对象层书签页照 Mac 是一张按存储顺序的平铺列表，不按种类分节，上移下移才与屏幕一致。不做拖动与左滑：这两张列表经 RxCocoa 的适配器绑定，数据源归适配器管。两层书签页空时都显示「No Bookmarks」。

### Find

页面从上到下：

1. **查询参数区**：模式路径（每段一个带下拉菜单的按钮，`Find › Text › Containing`，菜单由 `FindMenus` 建）；一行放范围按钮（菜单来自 `scopeMenuItems`，标题在范围非默认时着强调色，Custom Scope… 弹出范围选择）、大小写开关（`Aa`）与成员种类菜单（只在 Members 模式）。
2. **查询框**：一个搜索框，回车提交（`searchCommitted`），右侧显示搜索中的进度。框左侧的放大镜是菜单：最近查询（每个来源最近 10 条，与 Mac 共用存储）与 Clear Recents。查询框换模式时换占位文字。
3. **摘要**：有结果时一行摘要（`summary`），没有时不占地方。
4. **结果**：集合视图的大纲列表（可展开的节），行照 Mac 的样子画：图标徽标加 `RowText` 的 Find 样式（命中的那一行与强调的成员名）。展开、收起回报给 ViewModel（交叉引用的行按需加载子行）；ViewModel 给的 `FindResultsPresentation`（展开哪些、选中哪行）照做。
5. **结果过滤**：结果上方一个过滤框，`isFilterEnabled` 为假时灰掉；Callees 模式时它旁边多一个 Show Runtime Calls 开关。

查询框、摘要与过滤框叠成一列，左右与列表行一样缩进 16 点；摘要隐藏时不占位置。三个导航器（对象列表、Find、Report）的过滤框是同一个 `NavigatorFilterField`（RuntimeViewerUI）：一个紧凑的 `UISearchTextField`，与查询框同一种外观、同样高，左边是过滤符号（`line.3.horizontal.decrease.circle`）而不是放大镜，免得和查询框混淆；回车只收起键盘，过滤随输入生效。

交互：

- **点结果**：与侧栏对象行一样看分栏是否折叠。展开（iPad）时记进当前标签的历史（`resultClicked`，`.open(…, highlighting:)`）；折叠（iPhone）时换掉当前标签的历史，再把内容带到前面（新输入 `resultClickedInCollapsedColumn`，发 `.selectAtRoot(…, highlighting:)`），返回直接回到 Find 结果。两种都滚到命中处并闪一下。
- **长按结果**：与 Mac 相同的菜单去掉 Open in Next Editor Pane：先是这一行能做的交叉引用（「Find Callers」等），能开标签的行有 Open in New Tab，最后 Copy。
- **Find Type References 回到对象菜单**：`RuntimeObjectAction.actionsInSinglePaneWindow(for:)` 只去掉 Open in Next Editor Pane。从侧栏、内容区或标签条的菜单选它时，`FindSession` 发出「显示结果」请求，窗口把侧栏带到前面（折叠时就是退回侧栏，历史不动）并切到当前层的 Find 页，焦点不动。
- **镜像行的 Find in Image**：把范围设成这个镜像并切到 Find 页，与 Mac 相同。
- **范围选择**（Custom Scope…）：一个表单弹出页，列出可选的镜像，带勾选与过滤框，Cancel / Done，绑 `FindScopeChooserViewModel`。
- **find pattern 不做**：iOS 没有 pattern 框（见调研），查询框不提供 Insert Pattern。最近查询里含 pattern 的那几条照样列出，选中时原样再跑一遍（`recentQuerySelected`），框里把 pattern 显示成它的名字；之后若在框里改动再提交，按框里的文字搜。

### Report

- 列表用集合视图的大纲：engine 分组、各类工作（Background Indexing、Searchable Interfaces、Cross References、Manual Loading）、批次与镜像，ViewModel 第一次给出的 `nodesToExpand` 自动展开。每行左边图标与标题（`RowText` 的列表样式），右边按状态有进度（进行中）、取消按钮、推出按钮（Searchable Interfaces 与 Cross References 两行，显示占用）。
- 点「Turned off in Settings」的行打开设置（`doubleClickedNode` 在 iOS 上由单击发）。
- 顶部过滤框（`NavigatorFilterField`，左右缩进 16 点）右边一个「…」菜单：Only Show Work in Progress（开关）、Cancel All（没有可取消的工作时灰掉）、Clear History（没有历史时灰掉）。什么都没有时显示「No Reports」。
- 页面只在屏幕上时建树（`isVisible` 跟随页面出现与消失），与 Mac 一样。
- **引擎分组行有图标了**：`ReportGroupWork` 在所有平台都给 `.runtimeEngine(engineID:)`；AppUI 在 UIKit 上按来源画一个系统符号——本机是这台设备的符号（`iphone` / `ipad` / `visionpro`），局域网里的设备按它的类型，附加的进程与读取的文件各有通用符号。Mac 上附加进程的 App 图标与镜像来的图标这次不搬（见后续项）。

### 设置

- iOS 的设置列表加 **Indexing** 与 **Search** 两页，就是 Mac 的那两页：Report 里能「Turned off in Settings」的正是这两页管的后台索引与可搜索接口，Search 页还管语料与交叉引用的内存上限。Indexing 页的派生数据一节只在 macOS 上（iOS 不开派生数据，见非目标）。

### 非目标

- **Filter Scope**：愿景 5b 里的另一项，不在这次范围内；对象层的 `.scope` 路由在 iOS 上照旧不做事。
- **iOS 上 Find 语料的派生数据**：iOS 的本机 engine 在 App 进程里，开了就是 App 自己读写，要单独定存放位置与清理；这次每次启动重建语料，与今天的索引一样。
- **find pattern（Insert Pattern）**：UIKitPlus 没有 pattern 框、`UISearchTextField` 的 token 只能在文字前面，要做得对得先把 `NSFindPatternSearchField` 移植进 UIKitPlus，另起一篇。
- **把 iOS 的过滤框换成 UIKitPlus 的 token 框**：三个导航器都用 `NavigatorFilterField`（普通的 `UISearchTextField`）；全部换成 `NSFilterTokenField` 另做一次。
- **Mac 上附加进程的 App 图标、镜像来的引擎图标在 iOS 上显示**：要搬 `RuntimeEngineIconProvider` 的记录与缓存，这次只给按来源的符号。
- **iPadOS 菜单栏与 Find 的快捷键（⌘⇧F、⌘9 等）**：与标签条那篇的菜单栏项一起做。
- **Naming Word Cloud 与 Show in Finder 的镜像命令**：iOS 没有对应功能。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Sidebar/SidebarRoutes.swift` · `SidebarRootRoute`、`SidebarRuntimeObjectRoute` | 修改 | 去掉 `#if os(macOS)` 与 iOS 上的两个别名，两个路由与它们的 `FindNavigatorRoutable` 遵循对所有平台；`SidebarRoute` 三个 case 的「macOS only」注释改掉 | Find 与 Report 的 ViewModel 要这两个路由；与 iOS 的两层协调器同一步，否则 iOS 侧栏协调器当不了根层 ViewModel 的 router | 4 |
| `…/RuntimeViewerAppCore/Sidebar/Root/SidebarRootViewModel.swift` · `SidebarRootViewModel` | 修改 | `perform(_:on:)` 与 `imageActionRequested` 去掉平台限定；新增 `imageActionsInIOSFamilyWindow(for:)`（去掉 Show in Finder、Show Naming Word Cloud） | iOS 镜像行的长按菜单 | 1 |
| `…/RuntimeViewerAppCore/ContextMenus/RuntimeObjectAction.swift` · `actionsInSinglePaneWindow(for:)` | 修改 | 只去掉 Open in Next Editor Pane；注释更新 | iOS 有 Find 了；与窗口跟随「显示结果」同一步，免得中间状态出现没反应的命令 | 7 |
| `…/RuntimeViewerAppCore/EditorArea/SelectionRoute.swift` · `SelectionRoute.selectAtRoot` | 修改 | 加 `highlighting: ContentHighlightRequest? = nil`；`DocumentState` 应用它时把高亮交给内容（与 `.open` 同一路径） | 折叠时点 Find 结果也要滚到命中处 | 1 |
| `…/RuntimeViewerAppCore/Document/DocumentState.swift` | 修改 | `.selectAtRoot` 的处理带上高亮 | 同上 | 1 |
| `…/RuntimeViewerAppCore/Find/FindViewModel.swift` · `FindViewModel` | 修改 | `Input` 加 `resultClickedInCollapsedColumn: Signal<FindResultNode>`（默认 `.empty()`），发 `.selectAtRoot(…, highlighting:)` | 0128 的折叠规则用到 Find | 1 |
| `…/RuntimeViewerAppCore/Find/Results/FindResultPlacement.swift` · `FindResultPlacement` | 新增 | 结果打开到某个 `SelectionRoute.Destination`，或作为焦点标签唯一的一步；`FindCrossReferenceNavigation.open` 与 Inspector 的引用页改按它走 | Find 与 Inspector 共用的打开函数要多一种去处 | 1 |
| `…/RuntimeViewerAppCore/Reports/ReportGroupWork.swift` · `icon(for:)` | 修改 | 所有平台都返回 `.runtimeEngine(engineID:)` | iOS 的引擎分组行要图标 | 1 |
| `…/RuntimeViewerAppCore/Sidebar/RuntimeObject/SidebarRuntimeObjectViewModel.swift` 里用到 `.scope` / `.privateDeclaration` 的两处 | 修改 | 去掉 `#if os(macOS)`：路由放开后这两个 case 在所有平台都有，AppCore 不因只有 Mac 用就加平台限定；iOS 的协调器对它们返回 `.none()` | 与 `RuntimeViewerPackages/Sources/AGENTS.md` 一致 | 4 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/…` | 新增 / 修改 | 镜像命令在 iOS 窗口里的列表；单栏对象命令含 Find Type References；折叠时点 Find 结果发 `.selectAtRoot` 带高亮；`.selectAtRoot` 的高亮到达内容；引擎分组有图标 | 验收 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/Engine/RuntimeEngineSymbol.swift` · `RuntimeEngineSymbol` | 新增 | 按来源、主机、系统版本与型号选系统符号（纯函数，macOS 上也能测；只给 iOS 一族用）；`SystemSymbol` 加 `iphone`、`ipad`、`visionpro`、`desktopcomputer`、`appletv`、`applewatch`、`appDashed` | iOS 画引擎图标 | 2 |
| `…/RuntimeViewerAppUI/Presentation/IconDescriptor+Image.swift` | 修改 | UIKit 上 `.runtimeEngine` 按 `RuntimeEngineSymbol` 画系统符号，不再是空图 | 同上 | 2 |
| `…/RuntimeViewerAppUI/Find/Results/FindResultCellStyle.swift` | 修改 | 两端共用；UIKit 上的命中行与强调用系统的 label 色 | iOS 的结果行 | 2 |
| `…/RuntimeViewerAppUI/Presentation/RowText+AttributedString.swift` · `RowTextStyle.findResult(_:)` | 修改 | 去掉 AppKit 限定 | 同上 | 2 |
| `…/RuntimeViewerAppUI/Find/Results/FindResultsPresentation+CollectionView.swift` | 新增 | 把 `FindResultsPresentation` 应用到集合视图的大纲（节快照的展开状态与选中） | Mac 的那份只给 `NSOutlineView` | 2 |
| `…/RuntimeViewerAppUI/Find/Query/FindMenus+UIKit.swift` · `FindMenus` | 新增 | 模式路径每一段的下拉菜单、范围菜单、成员种类菜单、放大镜的最近查询菜单（pattern 写成 `‹名字›`） | iOS 的 Find 页；Mac 的路径适配器与菜单适配器是 AppKit 的 | 2 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/…` | 新增 | `RuntimeEngineSymbol` 的选择；Mac 的引擎图标不变 | 验收 | 2 |
| `RuntimeViewerPackages/Sources/RuntimeViewerUI/UIKit/NavigatorSwitcherView.swift` · `NavigatorSwitcherView` | 新增 | 包一个 `UISegmentedControl`：每段一个符号、选中段填 tint 色并换填充符号、某段的活动标记；回调用闭包 | 通用视图进 RuntimeViewerUI | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerUI/UIKit/NavigatorFilterField.swift` · `NavigatorFilterField` | 新增 | `UISearchTextField` 子类：Filter 占位、过滤符号、关掉自动大写与纠错、回车收键盘 | 三个导航器的过滤框长一个样 | 3 |
| `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Sidebar/SidebarNavigatorViewController.swift` · `SidebarNavigatorViewController` | 新增 | 容器：`NavigatorSwitcherView` 在导航栏下，当前页作为子控制器在它下面；`select(index:)` | 两层侧栏共用的容器（对应 Mac 的 `TabViewController`） | 4 |
| `…/Sidebar/SidebarRootCoordinator.swift` · `SidebarRootCoordinator` | 新增 | `SidebarRootRoute`：建四页（镜像、书签、Find、Report），`.find` 选中 Find 页并聚焦查询框，`.findResults` 只选中，`.findScopeChooser` 弹出范围选择，`.reports` 选中 Report | 根层的导航器 | 4 |
| `…/Sidebar/SidebarRuntimeObjectCoordinator.swift` · `SidebarRuntimeObjectCoordinator` | 新增 | `SidebarRuntimeObjectRoute`：对象、书签、Find、Report 四页，同上；只在 Mac 有界面的路由返回 `.none()` | 对象层的导航器 | 4 |
| `…/Sidebar/SidebarCoordinator.swift` · `SidebarCoordinator` | 修改 | `.root` 推入根层协调器的容器（齿轮、打开、关闭按钮放它的导航项上），`.clickedNode` 推入对象层的；`.showFind` / `.showFindResults` / `.showReports` 交给栈顶那一层 | 两层换成导航器容器 | 4 |
| `…/Sidebar/SidebarRootViewController.swift`、`…/Sidebar/SidebarRuntimeObjectViewController.swift` | 修改 | 镜像行长按出 `imageActionsInIOSFamilyWindow` 的命令；两个基类加子类补菜单项的钩子 `additionalMenuElements(for:)` 与空状态文字；两张列表滚到屏幕底；对象列表的 `UISearchBar` 换成 `NavigatorFilterField`，去掉列表四边 15 点的缩进 | 书签入口与书签页；与 Find、Report 的过滤框和边距一致 | 5 |
| `…/Sidebar/SidebarRootViewController.swift` · `SidebarRootDirectoryViewController`、`SidebarRootBookmarkViewController`；`…/Sidebar/SidebarRuntimeObjectViewController.swift` · `SidebarRuntimeObjectListViewController`、`SidebarRuntimeObjectBookmarkViewController` | 新增 | 列表页加 Add to Bookmarks，书签页绑 `moveBookmark` / `removeBookmark`（菜单里的上移、下移、移除）与空状态；与基类同文件 | 书签 | 5 |
| `…/Find/FindViewController.swift` · `FindViewController<Route>` | 新增 | iOS 的 Find 页（结构见界面原型图） | Find | 6、7 |
| `…/Find/FindScopeChooserViewController.swift` · `FindScopeChooserViewController<Route>` | 新增 | 范围选择表单页 | 同上 | 7 |
| `…/Main/MainCoordinator.swift` | 修改 | 跟随 `findSession.showResultsRequested`：`show(.primary)` 后让侧栏 `.showFindResults` | Find Type References 等命令显示结果 | 7 |
| `…/Reports/ReportViewController.swift` · `ReportViewController<Route>`、`ReportCell` | 新增 | iOS 的 Report 页与行（行跟随自己的 cell view model 更新） | Report | 8 |
| `…/RuntimeViewerAppUI/ContextMenus/RuntimeImageAction+Menu.swift` | 新增（移动） | 镜像命令的菜单标题与图标从 Mac 的 `SidebarRootViewController` 搬来，两端共用；`SystemSymbol` 加 `cloud` | iOS 镜像行的长按菜单 | 2 |
| `…/RuntimeViewerSettingsUI/Components/Binding+AsDouble.swift` | 新增（移动） | 整数设置转 `Double` 的绑定扩展从只在 macOS 编的 `GeneralSettingsView.swift` 搬出 | Search 与 Indexing 页在 iOS 上要用 | 9 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettingsUI/Components/SearchSettingsView.swift`、`IndexingSettingsView.swift` | 修改 | 去掉 `#if os(macOS)`；Indexing 的派生数据一节只在 macOS；有只在 macOS 的控件时照 0101 的做法加 UIKit 分支 | iOS 的设置页 | 9 |
| `…/RuntimeViewerSettingsUI/SettingsViewController.swift` | 修改 | 列表加 Indexing、Search 两页 | 同上 | 9 |
| `RuntimeViewerUsingUIKit/AGENTS.md` | 修改 | 新增 Sidebar navigators 一节（容器与两层协调器、书签、Find 的折叠规则与不做 pattern、Report、引擎符号）；Object menus 一条改为含 Find Type References；Settings 两节加两页、派生数据仍关 | 规则与代码同批 | 10 |
| `Documentations/Visions/IOSFeatureParity.md`、`Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 愿景相关提案表与 5b 的现状；索引 | 跟进 | 10 |

## 架构图

改了什么：

```text
RuntimeViewerAppCore
  ~ SidebarRoutes            SidebarRootRoute / SidebarRuntimeObjectRoute on every platform (- iOS typealiases)
  ~ SidebarRootViewModel     perform(_:on:) on every platform, + imageActionsInIOSFamilyWindow(for:)
  ~ RuntimeObjectAction      actionsInSinglePaneWindow keeps findTypeReferences
  ~ SelectionRoute           selectAtRoot(_, highlighting:)
  ~ FindViewModel            + Input.resultClickedInCollapsedColumn
  ~ ReportGroupWork          engine icon on every platform

RuntimeViewerAppUI
  + Engine/RuntimeEngineSymbol           (iOS family; the Mac keeps RuntimeEngineIconProvider)
  ~ Presentation/IconDescriptor+Image    UIKit draws .runtimeEngine
  ~ Find/Results/FindResultCellStyle     fonts and colours on UIKit too
  + Find/Results/FindResultsPresentation+CollectionView
  + Find/Query/FindMenus+UIKit           mode path, scope, member kind and recent-query menus
  + ContextMenus/RuntimeImageAction+Menu (moved from the Mac's SidebarRootViewController)

RuntimeViewerUI
  + UIKit/NavigatorSwitcherView

RuntimeViewerSettingsUI
  ~ SearchSettingsView, IndexingSettingsView   on iOS and visionOS
  ~ SettingsViewController (iOS)               + Indexing, + Search

RuntimeViewerUsingUIKit
  ~ SidebarCoordinator ── pushes ──> + SidebarRootCoordinator ──> + SidebarNavigatorViewController
                                     + SidebarRuntimeObjectCoordinator ──> + SidebarNavigatorViewController
      root level:   SidebarRootViewController(Directory)  + SidebarRootBookmarkViewController
                    + FindViewController<SidebarRootRoute> + ReportViewController<SidebarRootRoute>
      object level: SidebarRuntimeObjectViewController(List)  + SidebarRuntimeObjectBookmarkViewController
                    + FindViewController<SidebarRuntimeObjectRoute> + ReportViewController<SidebarRuntimeObjectRoute>
  + FindScopeChooserViewController (FindScopeImageCell), ReportCell
  ~ MainCoordinator          follows findSession.showResultsRequested
```

数据流（内容区长按选 Find Type References）：

```text
ContentSourceEditorViewController (menu: Find Type References)
  -> ContentTextViewModel.perform(.findTypeReferences, on: object)
  -> documentState.findSession.runCrossReferenceCommand(request)
       -> FindSession updates query + results          -> FindViewModel.Output (both levels)
       -> FindSession.showResultsRequested
  -> MainCoordinator: rootViewController.show(.primary)        (collapsed: back to the sidebar, history kept)
                      sidebarCoordinator.trigger(.showFindResults)
  -> SidebarCoordinator -> top level coordinator .findResults
  -> SidebarNavigatorViewController.select(index: 2)
```

## 界面原型图

线框图（iPhone，进到镜像后的对象层，Find 页，Callers 模式有结果）：

```text
┌─ SidebarNavigatorViewController : UIViewController (pushed on SidebarNavigationController) ─┐
│ UINavigationBar   [<]  UIKitCore                                                             │
├─ + NavigatorSwitcherView : UIView ─────────────────────────────────────────────────────────┤
│  ╭─ UISegmentedControl (16 pt from each side) ────────────────────────────────────────╮    │
│  │   list   │   bookmark   │ ▓▓ magnifyingglass ▓▓ │   report •                       │    │
│  ╰────────────────────────────────────────────────────────────────────────────────────╯    │
│                                                       (selected segment: tint fill, white) │
├─ + FindViewController<SidebarRuntimeObjectRoute> : UIKitViewController  (8 pt below) ──────┤
│ ┌ query parameters ──────────────────────────────────────────────────────────────────────┐ │
│ │ [Find v] > [Call Hierarchy v] > [Callers v]   (UIButton menus)                           │ │
│ │ [In Searchable Images v]                        [Aa]                                     │ │
│ │ ┌ UISearchTextField ─────────────────────────────────────────────────────┐              │ │
│ │ │ (magnifier menu)  -[UIView layoutSubviews]                      (spin) │              │ │
│ │ └────────────────────────────────────────────────────────────────────────┘              │ │
│ └─────────────────────────────────────────────────────────────────────────────────────────┘ │
│ 12 callers in 3 images                                              (summary label)        │
│ [ NavigatorFilterField  (filter symbol) Filter ]                   [gearshape.2] (Callees) │
│ ┌ UICollectionView (list, outline) ─────────────────────────────────────────────────────┐ │
│ │ v UIKitCore                                                                             │ │
│ │   v C UIViewController                                                                  │ │
│ │       M -viewDidLayoutSubviews   [UIView layoutSubviews]                                │ │
│ └─────────────────────────────────────────────────────────────────────────────────────────┘ │
└──────────────────────────────────────────────────────────────────────────────────────────────┘
```

Report 页（同一容器里切到第四段）：

```text
├─ + ReportViewController<SidebarRuntimeObjectRoute> : UIKitViewController ─────────────────┤
│ [ NavigatorFilterField  (filter symbol) Filter ]                          [...] menu       │
│                                                     (Only Show Work in Progress, Cancel All, Clear History)
│ ┌ UICollectionView (list, outline) ─────────────────────────────────────────────────────┐ │
│ │ v [iphone] This iPhone                                                                  │ │
│ │   v Background Indexing                                                                 │ │
│ │       UIKitCore and 42 dependencies     74% · 31 of 42      (spinner)    (x)           │ │
│ │   v Searchable Interfaces         18.2 MB                                 (eject)       │ │
│ └─────────────────────────────────────────────────────────────────────────────────────────┘ │
```

空状态：书签页「No Bookmarks」、Report 页「No Reports」居中；Find 没查过时结果区为空、摘要隐藏。

层级树：

```text
  SidebarNavigationController : UINavigationController
~   SidebarCoordinator (NavigationCoordinator<SidebarRoute>)  pushes level containers
+   SidebarNavigatorViewController : UIViewController         owned by SidebarRootCoordinator / SidebarRuntimeObjectCoordinator
+     NavigatorSwitcherView : UIView
+       UISegmentedControl                                    valueChanged -> coordinator.trigger(.directory/.objects, .bookmarks, .findResults, .reports)
+       UIActivityIndicatorView (one per segment)             activity mark: documentState.reportActivity; hidden from VoiceOver
+     (child, one of four)
        SidebarRootViewController<SidebarRootDirectoryViewModel>          existing; ~ long-press menu + Add to Bookmarks
+       SidebarRootBookmarkViewController : SidebarRootViewController<SidebarRootBookmarkViewModel>
                                                              row menu: Move Up / Move Down -> moveBookmark, Remove -> removeBookmark
        SidebarRuntimeObjectViewController<SidebarRuntimeObjectListViewModel>   existing; ~ menu + Add to Bookmarks
~         filterField : NavigatorFilterField                  was UISearchBar; -> filter
+       SidebarRuntimeObjectBookmarkViewController : SidebarRuntimeObjectViewController<SidebarRuntimeObjectBookmarkViewModel>
+       FindViewController<Route> : UIKitViewController<FindViewModel<Route>>
+         modePathButtons : [UIButton] (menu each)            FindMenus.modePathMenu -> modePathChoiceSelected
+         scopeButton : UIButton (menu)                       FindMenus.scopeMenu -> scopeMenuChoiceSelected
+         caseSensitiveButton : UIButton (toggle)             -> caseSensitiveToggled
+         memberKindButton : UIButton (menu)                  -> memberKindFilterSelected (Members mode only)
+         queryField : UISearchTextField                      return -> searchCommitted; leftView menu -> recentQuerySelected / clearRecentQueriesSelected
+         summaryLabel : UILabel                              Output.summary
+         filterField : NavigatorFilterField                  -> filter; enabled by isFilterEnabled
+         runtimeCallsButton : UIButton (toggle)              -> runtimeHelperCallsToggled (Callees only)
+         resultsView : UICollectionView (list, outline)      dataSource: UICollectionViewDiffableDataSource<Int, FindResultNode>
                                                              delegate: FindViewController (tap, expand, context menu)
+           UICollectionViewListCell                          content configuration: RowText(.findResult) + icon
+       ReportViewController<Route> : UIKitViewController<ReportViewModel<Route>>
+         filterField : NavigatorFilterField                  -> filter
+         moreButton : UIButton (menu)                        -> showsOnlyInProgress, cancelAll, clearHistory
+         reportsView : UICollectionView (list, outline)      dataSource: diffable <Int, ReportNode>, delegate: ReportViewController
+           ReportCell : UICollectionViewListCell             ReportCellViewModel.appearance; accessories: spinner, cancel -> cancel, eject -> eject, disclosure
+   FindScopeChooserViewController<Route> (form sheet)        FindScopeChooserViewModel
```

## 详细设计

AppCore：

```swift
public enum SelectionRoute {
    // …
    case selectAtRoot(RuntimeObject, highlighting: ContentHighlightRequest? = nil)
}

extension SidebarRootViewModel {
    /// `imageActions(for:)` without what an iOS-family window cannot do: Show in Finder (no Finder)
    /// and Show Naming Word Cloud (no word cloud there yet).
    public func imageActionsInIOSFamilyWindow(for node: RuntimeImageNode) -> [RuntimeImageAction]
}

extension FindViewModel.Input {
    /// A row tapped in a split view collapsed to one column: the focused tab's history becomes the
    /// row's object, highlighted, so Back returns to the results (`.selectAtRoot`).
    @Init(default: Signal<FindResultNode>.empty())
    public let resultClickedInCollapsedColumn: Signal<FindResultNode>
}
```

AppUI：

```swift
/// Which system symbol stands for an engine in the iOS family, where no picture of a device or a
/// process is at hand: this device, a process attached on it, another device by its system and
/// model (an iPad by its model), a file, loaded frameworks. A pure function, tested on macOS; the
/// Mac itself keeps RuntimeEngineIconProvider.
public enum RuntimeEngineSymbol {
    public static func symbol(
        forSource source: RuntimeSource,
        hostIdentifier: String,
        operatingSystemVersion: String,
        modelIdentifier: String,
        localHostIdentifier: String,
        localDeviceSymbol: SystemSymbol
    ) -> SystemSymbol
}
```

RuntimeViewerUI：

```swift
#if os(iOS) || os(visionOS)
/// Wraps a UISegmentedControl, 16 points from either side; the selected segment is filled with the
/// tint colour and shows `selectedImage` in white.
public final class NavigatorSwitcherView: UIView {
    public struct Item {
        public let image: UIImage?
        public let selectedImage: UIImage?
        public let accessibilityLabel: String
    }
    public init(items: [Item])
    public var selectedIndex: Int
    public var selectionHandler: ((Int) -> Void)?
    /// Marks the item at `index` as having work in progress (the Report's); VoiceOver reads the
    /// segment as "<label>, In Progress".
    public func setShowsActivity(_ showsActivity: Bool, at index: Int)
}

/// The filter field every navigator uses: "Filter", the filter symbol in place of the magnifying
/// glass, no autocapitalization or autocorrection; Return puts the keyboard away.
public final class NavigatorFilterField: UISearchTextField {
    public override init(frame: CGRect)
}
#endif
```

iOS 协调器（XCoordinator）：

```swift
typealias SidebarNavigatorTransition = Transition<SidebarNavigatorViewController>

final class SidebarRootCoordinator: BaseCoordinator<SidebarRootRoute, SidebarNavigatorTransition> {
    // .initial builds the four pages; .directory / .bookmarks / .findResults / .reports select one;
    // .find selects Find, then asks documentState.findSession.focusSearchFieldRelay;
    // .findScopeChooser presents FindScopeChooserViewController as a form sheet; .dismissFindScopeChooser dismisses it.
}
```

折叠与否在 Find 页里的判断与侧栏对象行相同：点下去那一刻读 `splitViewController?.isCollapsed`（不在分栏里按折叠算），折叠时走 `resultClickedInCollapsedColumn`，否则 `resultClicked`。

## 影响

### 用户可见变化

- 侧栏顶部多一个四段的分段控件，镜像列表与对象列表都在第一段下，下移了一行。对象列表的过滤框换成与 Find、Report 相同的紧凑过滤框，列表的行与镜像列表一样宽，两张列表都滚到屏幕底边。
- 镜像行第一次有长按菜单（Open、Find in Image、三种 Copy、Add to Bookmarks）；对象行的长按菜单多 Add to Bookmarks 与 Find Type References。内容区与标签的对象菜单也多 Find Type References。
- 新的 Find、Report、书签三页；设置多 Indexing、Search 两页。
- iPhone 上点 Find 结果会换掉当前标签的历史，返回回到结果列表，与点对象列表的行一致。
- Mac：无变化。

### 可发现性

导航器图标一直在侧栏顶部，图标与 Mac 一致。Report 图标在后台有工作时带标记，提示用户去看。对象菜单里的 Find Type References 把人带进 Find 页。

### 数据与配置兼容

书签、最近查询、Find 范围与查询都存在 `AppDefaults` / 设置里，与 Mac 同一套键，iOS 第一次读到的是空的；设置文件多读写 Indexing 与 Search 两个分支，它们本来就在 `Settings` 里（iOS 上一直是默认值），不需要迁移。

### 平台与最低版本

最低系统不变。visionOS 编同一份代码，界面相同。UIKitPlus 没有 tvOS 切片，这些页面不为 tvOS 编（App 没有 tvOS 版）。

## 落地步骤

1. **AppCore：几处补充**（完成） —— 改动地图里步骤列为 1 的各行
   - 行为：`iosFamilyImageCommands`（iOS 窗口里的镜像命令没有 Show in Finder 与词云）；`singlePaneWindowOmitsNextPane`（单栏对象命令保留 Find Type References）；`clickingHitInCollapsedColumnStartsTheHistoryOver`、`clickingSameHitAgainInCollapsedColumnShowsItAgain`（单栏点结果换掉历史并带高亮，再点同一条照样带回内容）；`selectAtRootHighlighting`、`selectAtRootCarriesItsHighlight`（`.selectAtRoot` 的高亮到达内容）；引擎分组行的图标由既有的 `groupRowsShowTheirEnginesIcons` 钉住（包测试只在 macOS 上跑，平台限定测不出，由 iOS 构建与界面确认）；Mac 的所有既有测试不变
2. **AppUI：UIKit 上画引擎图标、Find 行与菜单**（完成） —— 第 11–17、30 行
   - 行为：`localEngineIsThisDevice`、`attachedProcessIsAnApp`、`otherDevicesByPlatform`、`filesAndFrameworks`（`RuntimeEngineSymbol` 的选择）；Mac 的引擎图标不变；`RowTextStyle.findResult` 在 UIKit 上给出字体与颜色；`FindMenus` 的模式路径、范围与最近查询菜单的项与 Mac 一一对应
3. **RuntimeViewerUI：`NavigatorSwitcherView` 与 `NavigatorFilterField`**（完成） —— 第 18–19 行
   - 行为：分段控件的选中段填 tint 色、换填充图标；点段回报下标；活动标记显隐，VoiceOver 读出「In Progress」且标记本身不另成元素；过滤框显示过滤符号与 Filter；iOS、越狱版、visionOS 编过
4. **iOS：导航器容器与两层协调器**（完成） —— 第 1、9、20–23 行
   - 行为：根层四页可切换，镜像列表照旧可点进镜像；对象层四页可切换，返回回到根层；`.showFindResults` 切到栈顶层的 Find 页
5. **iOS：书签**（完成） —— 第 24–25 行
   - 行为：镜像行长按出现 Open、Find in Image、Copy 三项、Add to Bookmarks；加入后出现在根层书签页；书签行长按 Move Up / Move Down 换位，重开 App 顺序保留；Remove from Bookmarks 删除；对象层同理；空时显示 No Bookmarks
6. **iOS：Find 页的查询与结果**（完成） —— 第 26 行
   - 行为：`patternTitlesStandInForTokens`、`committingTheShownTextKeepsItsPatterns`（带 pattern 的最近查询显示成 `‹名字›`，原样回车照原查询搜）；文本查询回车出结果与摘要；切模式路径换占位文字；大小写开关生效；结果可展开收起；点结果在 iPad 记进历史、在 iPhone 换掉历史且返回回到结果；长按结果出现交叉引用、Open in New Tab、Copy；过滤框过滤结果；两层的 Find 显示同一个搜索
7. **iOS：范围、交叉引用与显示结果**（完成） —— 第 3、26–28 行
   - 行为：范围菜单切换范围；Custom Scope… 弹出范围选择、Done 后生效；Callees 模式出现 Show Runtime Calls；内容区选 Find Type References 后侧栏切到 Find 页显示结果（iPhone 上退回侧栏）；镜像行 Find in Image 切到 Find 页且范围是这个镜像
8. **iOS：Report**（完成） —— 第 29 行
   - 行为：`cancellabilityIsCurrentWhenTheAppearanceArrives`、`cancellabilityAlonePublishes`（行的取消按钮随工作结束消失）；打开 App 后 Report 列出本机 engine 的后台索引并显示进度；取消一个批次；推出语料；Only Show Work in Progress；Cancel All、Clear History 的灰显；引擎分组行有设备符号；点「Turned off in Settings」打开设置；离开页面后不再建树
9. **设置：Indexing 与 Search 两页上 iOS**（完成） —— 第 31–33 行
   - 行为：iOS 设置列表出现两页；改动存盘（`SettingsPersistenceTests` 不变）；Indexing 页在 iOS 上没有派生数据一节
10. **文档**（完成） —— 第 34–35 行
    - 行为：AGENTS.md、愿景、索引与代码一致；Wiki 没有 iOS 页面，不改

每步之后：包测试（经 `queued-build`，agent 专属 scratch 路径），iOS、越狱版与 visionOS 三个 scheme 与 Mac App 各编一遍。第 4–9 步的界面行为要在模拟器上看，届时另取授权，iPhone 与 iPad 各看一遍。

## 实测结果

最终验证（Mac Studio Ultra，Xcode 27.2）：

| 验证 | 结果 |
|---|---|
| `RuntimeViewer iOS`（generic iOS Simulator）、`RuntimeViewer iOS Jailbroken`（generic iOS）、`RuntimeViewer visionOS`（generic visionOS Simulator） | 功能分支最后一次提交上三个都 `BUILD SUCCEEDED` |
| Tuist workspace `RuntimeViewer macOS`（Debug） | 第 2 轮修复后 `BUILD SUCCEEDED`；第 3 轮只改了 iOS 页面与只在 UIKit 上编的 `FindMenus`，Mac 不受影响 |
| AppCore + AppUI 全量 `swift test` | 1239 例，退出码 1，失败 8 例：Call Hierarchy、标题悬停副标题、`BackgroundWorkProcessActivityTests`、`ReportSharedByEngineTests` 的语料构建、`OwnerReportingTaskTests` 两例这 6 例是这台机器满载时的既有红灯；`SidebarImageListLoadWaitTests` 的书签等待与 `ContentImageViewModelTests` 的「已索引镜像直接显示」两例在 10 秒上下超时，同一时段在标签条分支上跑同样的全量，前者与另外几条 11 秒超时的也失败，两例单独跑都通过，本分支没有改它们走的代码 |
| 新加与改过的测试 | `clickingSameHitAgainInCollapsedColumnShowsItAgain`、`cancellabilityIsCurrentWhenTheAppearanceArrives`、`cancellabilityAlonePublishes` 修复前失败、修复后通过；`committingTheShownTextKeepsItsPatterns`、`iPadByItsModel` 在去掉对应判断时失败；其余步骤的测试全过 |
| 模拟器（iPad Pro 11，iOS 27.2，只启动与截图） | App 启动正常；侧栏顶部出现镜像、书签、Find、Report 四个导航器图标，镜像列表选中，下面是镜像列表 |
| 布局调整后的模拟器（iPad Pro 11 横屏、iPhone 17 Pro 竖屏，iOS 27.2，深色；这次获准点击） | 分段控件左右缩进 16 点，选中段填 tint 色、图标白色填充版；点四段切换四页；Find 的查询框与过滤框同高同样式、都缩进 16 点；Report 的过滤框与「…」按钮同行；对象列表的行与镜像列表一样宽、滚到屏幕底；Report 段在有工作时读作「Report, In Progress」，转圈标记不另成元素；iOS、越狱版、visionOS 三个都 `BUILD SUCCEEDED`（Mac 不编这些 UIKit 文件，没有重编） |

**没做的验证**：书签的加入与上移下移、Find 的查询与结果、范围选择、Report 的取消与推出、设置的两页——都要点击或输入才看得到，这次只授权了启动与截图，要你在模拟器或真机上看；iPhone 单栏下点结果返回结果页；iOS 18–25 上的背景色（本机没有这几个运行时）；大纲在结果更新时保持层级与展开（第 3 轮改了写法，没在界面上看过）。

**合进 `next` 后的落地验证**（2026-12-15，Ultra，Xcode 27.2）：0131–0134 四篇与起始页最近对象的修复一起合进 `next`，MachOObjCSection 改钉推送后的 `next`。

- `RuntimeViewer-Debug.xcworkspace` 的 `RuntimeViewer macOS`（Debug-arm64e）与 `RuntimeViewer iOS`（generic iOS Simulator）、`RuntimeViewer-Local.xcworkspace` 的 `RuntimeViewer macOS`（Debug，编译参数带 `-DSwiftDisassembler`）都 `BUILD SUCCEEDED`。
- 开源工作区按 CI 的方式从空白解析（不带锁文件），编 `RuntimeViewer macOS`（Debug）`BUILD SUCCEEDED`，日志里没有出现 swift-disassembler。
- 官方配置（`--traits SwiftDisassembler`）的 AppCore 与 AppUI 全量：1,276 条与 386 条，与上面的 App 构建同时跑，13 个套件有失败。逐个单独重跑，只有 `TitleActivityIndicatorTests` 悬停时副标题那条仍红，它在基线上就红；其余 12 个套件全过。
- 合并时改过的 `RuntimeObjectActionTests`，连同 `IndexingSettingsFooterTests`、`CrossReferenceAvailabilityTests`，在开源与官方两种配置下单独跑都通过。

## 后续项

- iOS 的 find pattern：先把 `NSFindPatternSearchField` 移植进 UIKitPlus（AppKitPlus 仓库），再给 Find 页换上。
- iOS 上 Find 语料的派生数据：定存放位置与清理，之后 Indexing 页的派生数据一节一并上 iOS。
- iOS 的过滤框统一换成 UIKitPlus 的 `NSFilterTokenField`（token、最近过滤），与 Mac 的导航器过滤一致。
- Filter Scope（愿景 5b 的剩余一项）。
- 引擎图标：附加进程的 App 图标与镜像来的图标在 iOS 上显示。
- iPadOS 菜单栏：Find 与 Report 的菜单项和快捷键。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-14 | Created as Draft | iOS 侧栏只有镜像与对象列表，查不了东西、看不到后台工作、不能收藏；Find、Report、书签的 ViewModel 已跨平台，补上 iOS 界面 |
| 2026-12-14 | 可选工序 | 用了做小实验（实验针对同批的标签条那篇，本篇没有要实验的未知）；没用带验收、独立方案对比 |
| 2026-12-14 | Find 做全套 | 用户选定与 Mac 一样全套（文本、正则、成员、交叉引用、范围、最近查询、过滤）；ViewModel 共用，交叉引用命令 iOS 已装好 |
| 2026-12-14 | 不做 find pattern | UIKitPlus 没有 pattern 框，`UISearchTextField` 的 token 只能在文字前面；正确做法是上游移植，另起一篇 |
| 2026-12-14 | 导航器放在侧栏顶部一排图标 | 与 Mac 相同的位置与图标；两层各一个容器，路由用 Mac 的两个枚举 |
| 2026-12-14 | iPhone 上点 Find 结果换掉历史 | 与 0128 定的侧栏对象行规则一致，返回能回到结果列表；为此 `.selectAtRoot` 带上高亮参数 |
| 2026-12-14 | Indexing 与 Search 设置页上 iOS | Report 的「Turned off in Settings」指向这两页；照 0101「功能在 iOS 上可用才加页」 |
| 2026-12-14 | 派生数据与 Filter Scope 不在本篇 | 派生数据要另定 App 进程内的存放与清理；Filter Scope 用户这次没要 |
| 2026-12-14 | Accepted | 用户批准，开始实现（排在标签条那篇之后）；实现在当前会话里做、不带验收，可以启动 agent 自己的模拟器截图（不点击） |
| 2026-12-14 | 路由放开挪到第 4 步，Find Type References 挪到第 7 步 | 路由放开后 iOS 的侧栏协调器当不了根层 ViewModel 的 router，要与两层协调器同时落地；对象菜单早一步出现 Find Type References 会是一个没反应的命令 |
| 2026-12-14 | iOS 的模式路径不用 UIKitPlus 的 `NSPopUpPathControl` | Mac 的路径适配器用了只在 macOS 有的 cell 类型，UIKitPlus 的委托接口也不同；改为每段一个带下拉菜单的按钮（`FindMenus`），不动 Mac 的适配器 |
| 2026-12-14 | `RuntimeEngineSymbol` 只给 iOS 用 | Mac 的引擎图标经 CoreTypes 按机型解析，比按来源选符号更准，改它会改变 Mac 的样子；iOS 另用按来源、主机与系统版本选的符号 |
| 2026-12-14 | 加 `FindResultPlacement` | Find 与 Inspector 共用的打开函数原来只收 `SelectionRoute.Destination`，折叠时还要「换掉历史」这一种去处 |
| 2026-12-14 | 第 1 步的提交单独编不过 iOS | 镜像命令放开后在 iOS 上调用了 `.find`，那时侧栏路由在 iOS 上仍是 `SidebarRoute` 的别名；第 4 步放开路由后恢复。提交已推送，不改写历史 |
| 2026-12-14 | 书签不做拖动与左滑，改为菜单里的上移、下移、移除 | 两张列表经 RxCocoa 的适配器绑定，数据源归适配器，接拖动重排与左滑要换掉绑定；菜单命令用现成的 `ListMove` 就够 |
| 2026-12-14 | 结果行不单独建单元格类型 | 用系统列表单元格加内容配置画 `RowText` 的 Find 样式就够，改动地图删掉 `FindResultCell` |
| 2026-12-14 | 第 1 轮自审后：单栏再点同一条 Find 结果照样带回内容；Report 行的可取消状态在外观发出前更新、单独变化也发出；范围选择行跟随状态；Report 行的展开箭头随子行增减；导航器的活动标记在换切换栏后保留；带 pattern 的查询原样回车照原查询搜；`hostID` 参数拼全 | 审查发现；能在包里测的三处各带先变红的测试，其余在 iOS 页面里，App target 没有测试 |
| 2026-12-14 | `RuntimeViewerPackages/Sources/AGENTS.md` 不改 | 它没有把侧栏路由列为平台阻塞，规则本身不变 |
| 2026-12-14 | 对象视图模型里 `.scope` / `.privateDeclaration` 两处去掉平台限定 | 路由在所有平台都有了，照 `Sources/AGENTS.md` 不因只有 Mac 用就加限定；改动地图原写「不动」 |
| 2026-12-14 | 第 2 轮自审后：对象书签页改为按存储顺序的平铺列表、空时 No Bookmarks；书签下的子行不给书签命令；Report 的自动展开只做一次、Cancel 按钮不随进度重建；Find 的展开箭头随子行增减；iOS 26 以前容器画背景；局域网 iPad 按型号认；设置页脚按平台分写 | 审查发现，见 KnownIssues 的 SN.11–SN.24；分节与重排互斥，Mac 的书签页本就平铺 |
| 2026-12-14 | 第 3 轮自审后：Report 与根层书签页的空状态在首次打开时显示；最近查询在放大镜菜单里直接展开；Find 与 Report 的大纲改为按最新节点就地重配屏幕上的单元格，不再用普通快照重配；Find 的强调色继承 tint；搜索指示只在搜索时占查询框右侧；提案的接口描述对齐实现 | 审查发现，见 KnownIssues 的 SN.25–SN.31；大纲上混用普通快照会不会拍平层级读代码定不了，换成不依赖它的写法 |
| 2026-12-14 | 实现完成，待用户看过后收尾 | 三轮自审共 31 条，全部已修或已裁决；最后一轮的修复没有复审 |
| 2026-12-15 | 用户看过界面后改布局：导航器切换从一排图标按钮改为分段控件，选中段填 tint 色；三个导航器的过滤框统一为紧凑的 `NavigatorFilterField`，与列表同用 16 点边距；对象列表去掉四边 15 点缩进，两张列表滚到屏幕底 | 用户觉得布局不好看。一排按钮选中时是实心蓝文件夹，与下面列表行的图标一样，看着像列表的一行；Mac 这里本是分段控件。Find 页的两个搜索框一高一矮、样式不同，三页过滤框边距各异。用户在分段控件与微调图标行之间选了分段控件，在紧凑输入框与系统搜索栏之间选了紧凑输入框。对象列表的缩进是早于本提案的旧代码，用户同意一并改 |
| 2026-12-15 | Implemented | 用户看过界面后要求收尾，与 0131、0133、0134 一起推进 `next`；合并后的落地验证见「实测结果」。0134 合进来后，开源构建里 Find 的交叉引用模式与对象菜单的 Find Type References 一并隐藏。不另写使用指南或实现说明：规则已写进 `RuntimeViewerUsingUIKit/AGENTS.md`；没有新术语 |
