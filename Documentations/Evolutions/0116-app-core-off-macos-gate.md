# 0116 - AppCore 放开 macOS 限定，iOS 改走 SelectionRoute

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-11-29
- **最后更新**: 2026-11-30
- **所属愿景**: [iOS 版功能对齐](../Visions/IOSFeatureParity.md)（第四步「AppCore 放开平台限定、补齐 AppUI 的 UIKit 一侧」；AppUI 里只为某个 iOS 界面服务的几项挪进第五步对应的篇目，见「非目标」）
- **关联提案**: [0094-app-core-without-ui-models](0094-app-core-without-ui-models.md)、[0096-view-models-to-app-core](0096-view-models-to-app-core.md)、[0099-engine-management-on-ios](0099-engine-management-on-ios.md)、[0102-window-model-on-ios](0102-window-model-on-ios.md)（`MainViewModel` / `MainRoute` 的合并从它挪来）、[0115-source-editor-on-ios](0115-source-editor-on-ios.md)（「iOS 的 Transformer 设置不作用于内容区」一条后续项在这里收掉）、[0076-editor-panes](0076-editor-panes.md)（`SelectionRoute` 与内容路由的映射）
- **实现分支 / PR**: `feature/app-core-off-macos-gate`，从 `next` 切出，worktree `.worktrees/RuntimeViewer-AppCoreOffMacOSGate`
- **配套文档**: 无单独文档；规则在 `RuntimeViewerUsingUIKit/AGENTS.md` 的「Navigation」「Settings screen and appearance」与 `RuntimeViewerPackages/Sources/AGENTS.md` 的 AppCore 一条
- **网页版**: 同目录同名的 `.html`

## 摘要

愿景第四步，打地基、Mac 行为不变。`RuntimeViewerAppCore` 里 51 个整文件只在 macOS 上编的文件，放开其中没有硬阻塞的
40 个（导出与批量导出、泛型特化、按镜像的生成选项、命名词云、Open Quickly、书签、Filter Scope、来源选择器的内容、
`AppRoute`、`MainViewModel` / `MainRoute` 等），连同散在其它文件里只因「只有 Mac 用」而加的局部 `#if`；卡住它们的三个
RxAppKit 类型换成跨平台的写法：`Differentiable` 改从直接依赖的 DifferenceKit 取，书签列表的 `OutlineMove` 换成 AppCore
自己的 `ListMove`，历史菜单的 `RxMenuItemRepresentable` 遵循挪进 AppUI。iOS 删掉自己的 `MainViewModel` 与 `MainRoute`，
改用 AppCore 的同名类型；侧栏与内容区照 Mac 经 `DocumentState.selectionRouter` 导航，由 iOS 的 `MainCoordinator` 像 Mac
那样分发路由，`SelectionRoute` 到内容路由的映射收进 AppCore 两端共用。`appRouter` 在 iOS 上有真实实现（打开设置），iOS
的内容区开始跟随 Settings › Transformer。留在 macOS 的只有 11 个文件：MCP 四个、附加进程的 ViewModel 与 SIP 检查、欢迎
窗口与新功能介绍的五个。

## 动机

完整动机见愿景《[iOS 版功能对齐](../Visions/IOSFeatureParity.md)》。这一步特有的：

- **第五步的每一篇都要用到这批 ViewModel，而它们今天在 iOS 上根本不编。** 导出、特化、书签、Filter Scope、Open Quickly、
  命名词云的 ViewModel 第一行都是 `#if os(macOS)`（例如
  `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Specialization/SpecializationViewModel.swift:1`、
  `Sidebar/RuntimeObject/SidebarRuntimeObjectScopeViewModel.swift:1`）。这些文件里没有一处 AppKit 类型——0094 早就把 UI 类型
  请出了 AppCore——条件只是因为当时只有 Mac 用。不先放开，第五步每一篇都得顺手放开一批，同一批文件会被几篇反复改。
- **新功能照惯例继续写在 `#if os(macOS)` 里，差距在拉大。** 愿景写成之后新加的命名词云（0097）、Load Frameworks 的独立实例
  （0098）、按镜像的生成选项（0111）的 ViewModel 全是整文件限定 macOS；愿景写成时（2026-11-18）是 168 个文件里 41 个，今天是
  215 个里 51 个。
- **iOS 的导航与 Mac 是两套。** iOS 的侧栏点对象走 iOS 自己的 `MainRoute.select`
  （`RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Main/MainCoordinator.swift:61-62`，由
  `SidebarRuntimeObjectViewModel.swift:400-402` 的 `#else` 分支触发），点镜像走 `SidebarRoute.clickedNode`
  （`SidebarRootViewModel.swift:285-287`），只有内容区的 Jump to Definition 走 `SelectionRoute`
  （`Content/ContentCoordinator.swift:31-45`，0115）。于是 `DocumentState` 的编辑区历史在 iOS 上只记了一半：侧栏打开的对象
  不进历史，返回手势也不让历史后退。第五步的标签页、历史、Inspector 都读这份状态，先得让它在 iOS 上是对的。
- **iOS target 违反「ViewModel 都在 AppCore」。** iOS 自己声明了一个空的 `MainViewModel`
  （`RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Main/MainViewModel.swift:7`），边界测试为它留着例外
  （`RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/AppTargetBoundaryTests.swift:35-40` 的
  `viewModelsAwaitingTheirMove: ["MainViewModel"]`），注释写明第四步收掉。
- **iOS 的转换选项设置不起作用。** iOS 有 Settings › Transformer 页（0101），但 `ContentTextViewModel` 在 iOS 上走 `#else`，
  转换配置固定为 `.init()`（`Content/ContentTextViewModel.swift:216-217`），请求选项的合并也一样
  （`GenerationOptions/SettingsAccess+GenerationOptions.swift:27-28`）。0115 把它列为后续项。

## 前期调研

**AppCore 的平台限定（2026-11-29，`next` 的 `909814ba`）**：215 个 Swift 文件，51 个整文件包在 `#if os(macOS)` 里，按阻塞原因：

| 原因 | 文件 | 结论 |
|------|------|------|
| 没有任何平台阻塞 | 导出 6 个（`Exporting/*`）、批量导出 7 个（`BatchExporting/*`）、特化 5 个（`Specialization/*`）、命名词云 5 个（`NamingWordCloud/*`）、`OpenQuickly/OpenQuicklyViewModel`、`GenerationOptions/ImageGenerationOptionsViewModel`、`FrameworkLoading/FrameworkLoadViewModel`、`RuntimeSourcePicker/RuntimeSourcePickerContent`、`App/AppRoute`、`Sidebar/Root/SidebarRootBookmarkViewModel`、`Sidebar/RuntimeObject/SidebarRuntimeObjectBookmarkViewModel`、`Sidebar/RuntimeObject/SidebarRuntimeObjectScopeViewModel`、`Main/MainRoute`、`Main/MainViewModel`、`Main/NavigationHistorySnapshot` | 放开（其中几个先换掉 RxAppKit 类型，见下） |
| 要引擎管理器 | `Engine/RuntimeEngineManager+Reactive`、`RuntimeFileDependencyCaches`、`RuntimeFrameworkInstanceRetirement` | 放开：0099 之后 `RuntimeViewerEngineManagement` 在 iOS 上也编，只有 `RuntimeProcessAttacher.swift:1` 仍限定 macOS |
| 用户通知 | `Engine/UserNotificationCenterClient`、`RuntimeConnectionNotificationService` | 放开：`UNUserNotificationCenter` 在 iOS 上也有；iOS 这一篇不启动它（第 5d 篇） |
| 注入可用性 | `AttachToProcess/AttachAvailability` | 放开：只差 manifest 条件——`RuntimeViewerInjection` 在 Core 里没有平台条件（`RuntimeViewerCore/Package.swift:347-357`），iOS app 早已链接它（`InjectionServiceRegistrar.swift:4`） |
| 特权 helper 与 `csrutil` | `AttachToProcess/AttachToProcessViewModel`（`import RuntimeViewerHelperClient`）、`AttachToProcess/SIPChecker`（`Process()` 跑 `/usr/bin/csrutil`） | 留在 macOS |
| MCP | `MCP/*` 四个 | 留在 macOS（愿景：iOS 上没有 MCP） |
| Mac 独有的窗口 | `App/FeatureRelease`、`OnboardingCatalog`、`OnboardingPage`、`OnboardingPolicy`、`WelcomeWindowPolicy` | 留在 macOS：欢迎窗口与新功能介绍是 Mac 的产品界面，OnBoardingKit 只有 AppKit（`RuntimeViewerPackages/Package.swift:517`），目录里还列着 MCP、命令行工具这些 iOS 没有的功能 |

**局部限定**：另有 20 来个文件在整文件之外加了局部 `#if`，分三类——

- `Differentiable` / `OutlineNodeType` 遵循外包 `#if canImport(AppKit) && !targetEnvironment(macCatalyst)`：
  `SidebarRootCellViewModel.swift:107-111`、`SidebarRuntimeObjectCellViewModel.swift:363-376`、`SidebarRuntimeObjectSection.swift:53-66`、
  `InspectorHierarchyCellViewModel.swift:92-122`、`InspectorRelationshipsCellViewModel.swift:22-36`、
  `InspectorSwiftSpecializationCellViewModel.swift:38-52`、`InspectorReferencesViewModel.swift:390-398`、`FindResultNode.swift:306-331`、
  `FindScopeImageCellViewModel.swift:36-46`、`ReportNode.swift:159-177`、`ContentStartPageItemCellViewModel.swift:115-125`、
  `BatchExportingImageTreeNode.swift:145-147`、两个批量导出行 ViewModel、`SpecializationTypePickerCellViewModel.swift:59`；
  这些文件的第 1–3 行也都是只包着 `import RxAppKit` 的 `#if`。`Architectures/DifferentiableBox.swift:2,62` 同样。
- 右键动作 `ViewModel.perform(_:on:)`（`ContextMenus/ViewModel+RuntimeObjectAction.swift:5-30`）与它的五个调用点
  （`ContentTextViewModel.swift:731-737`、`InspectorHierarchyViewModel.swift:131-137`、`InspectorRelationshipsViewModel.swift:135`、
  `InspectorSwiftSpecializationViewModel.swift:41`、`EditorPaneViewModel.swift:86-89`、`SidebarRuntimeObjectViewModel.swift:424-430`）：
  `perform` 只用到 `selectionRouter`、`findSession`、`pasteboardClient`，都不限平台。
- 只有 Mac 用的分支：侧栏的 `#else`（上节动机）、`ContentTextViewModel.swift:190-221,375-380`（转换选项、注释结构、开发者延时）、
  `SettingsAccess+GenerationOptions.swift:22-29`、`Base/ViewModel.swift:62-90`（三个 SourceEditor 能力开关）、
  `DocumentSession.swift:44-48`（最近打开的镜像只在 Mac 上记）、`ReportViewModel.swift:240-246`（`appRouter.trigger(.settings)`）、
  `ReportGroupWork.swift:49-53`（引擎图标）、`SidebarRootViewModel.swift:231-315`（镜像右键动作）、
  `SidebarRoutes.swift:32-95`（侧栏两级的路由枚举，iOS 上是 `SidebarRoute` 的别名）。

**三个 RxAppKit 类型**（`RuntimeViewerArchitectures` 在 macOS 上 `@_exported import RxAppKit`，iOS 上导出 RxUIKit，
`RuntimeViewerArchitectures.swift:15-25`）：

- `OutlineNodeType`：**不是阻塞**。RxUIKit 也声明了同名协议（`RxUIKit/Sources/RxUIKit/UICollectionView+Rx.swift:7`），
  `ReportNode.swift:3-4` 的注释正是靠这一点跨平台的。
- `Differentiable`：来自 DifferenceKit，RxAppKit 依赖它并 `@_exported import DifferenceKit`（`RxAppKit/Sources/RxAppKit/Common/RxAppKit.swift:2`）；
  RxUIKit 不依赖它。DifferenceKit 本身支持 iOS 9+、macOS 10.10+、tvOS、watchOS（`DifferenceKit/Package.swift:7-9`），
  三个 workspace 的锁文件里已有它的 pin（`RuntimeViewer-Debug.xcworkspace/xcshareddata/swiftpm/Package.resolved:51`），
  RxAppKit 要求 `upToNextMajor(from: "1.3.0")`。
- `OutlineMove`：RxAppKit 独有（`RxAppKit/Sources/RxAppKit/Protocols/OutlineNodeType.swift:15`）。AppCore 只在两个书签 ViewModel 的
  `Input.moveBookmark` 里用它，而且只调 `applyToRoots(_:)`（`SidebarRootBookmarkViewModel.swift:38-46`、
  `SidebarRuntimeObjectBookmarkViewModel.swift:86`）：书签是平铺列表，嵌套的移动本来就被忽略。Mac 端由
  `outlineView.rx.nodeMoved()` 产出（`SidebarRootBookmarkViewController.swift:39`、`SidebarRuntimeObjectBookmarkViewController.swift:48`）。
- `RxMenuItemRepresentable`：RxAppKit 独有（`RxAppKit/Sources/RxAppKit/Components/NSMenu+Rx.swift:5`），只有
  `NavigationHistoryItem` 遵循（`Main/NavigationHistorySnapshot.swift:11`），要的 `title` 它本来就有。

**`MainViewModel` 与 `MainRoute`**：

- AppCore 的 `MainViewModel`（628 行）是 Mac 文档窗口工具栏的 ViewModel。真正只属于 macOS 的只有一处：附加可用性里
  `SIPChecker.isDisabled()`（`Main/MainViewModel.swift:421-422`，只在 `injectionTargetsRunOnThisMachine` 时走到）。其余——前进后退与
  历史、字号、保存与分享（`NSItemProvider`、`UTType` 在 iOS 上都有）、标题、来源选择器的内容、文件引擎的依赖缓存、Load
  Frameworks、活动进度——都只用 AppCore、Core 与引擎管理器。
- AppCore 的 `MainRoute`（`Main/MainRoute.swift`）只带 Foundation 与 Core 的类型。`@AssociatedValue` 宏只读枚举体的直接成员
  （FrameworkToolbox `Sources/SwiftStdlibToolboxMacros/AssociatedValueMacro.swift:26-27`），包在 `#if` 里的 case 不会生成访问器。
- iOS 的 `MainRoute`（`initial`、`select`、`inspect`、`settings`）与空的 `MainViewModel` 只为分栏与设置存在
  （`RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Main/MainCoordinator.swift:11-17,57-75`）。

**两端的路由分发**：

- Mac：`MainCoordinator.fanOut`（`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Main/MainCoordinator.swift:261-296`）把
  `.switchImage` 交给侧栏（`.clickedNode` / `.back`），其余交给 `EditorAreaCoordinator`，由它的私有
  `contentRoute(for:)`（`EditorArea/EditorAreaCoordinator.swift:91-108`）把 `SelectionRoute` 换成焦点栏的 `ContentRoute`：`.open` 到新标签为
  `.root`、其余 `.open` 为 `.next`，`.openImage` 为 `.image`，`.selectAtRoot` 为 `.root`，带高亮的用 `…Highlighting`。
- iOS：内容协调器自己订阅 `routeSignal`，只认 `.open`，压在占位页上时变 `.root`（`Content/ContentCoordinator.swift:31-45`）；
  侧栏的系统返回按钮直接 pop，`DocumentState.currentImageNode` 不清空；内容区的返回手势直接 pop，历史不后退。
- `SelectionRoute.selectAtRoot` 的含义正是「焦点标签的历史变成这一个对象」（`EditorArea/SelectionRoute.swift:34-35`），与 iOS 今天
  侧栏点对象替换内容页的样子相同。

**`appRouter`**：接口在 `App/AppRoute.swift`（整文件 macOS），真实实现是 AppUI 的 `AppCoordinator.shared`
（`RuntimeViewerAppUI/App/AppCoordinator.swift:33-38`，整文件 macOS）。AppCore 里用它的：`ReportViewModel.swift:244`
（`.settings`）、`ImageGenerationOptionsViewModel.swift:104`（`.settingsPage(.generationOptions)`）。iOS 的设置页是
`RuntimeViewerSettingsUI.SettingsViewController`（`RuntimeViewerSettingsUI/SettingsViewController.swift:1,18`，iOS 与 visionOS），
今天由 iOS 的 `MainRoute.settings` 以 form sheet 弹出。UIFoundation 的 iOS 设置控制器没有「打开到某一页」的接口
（`UIFoundationSettingsUI/SettingsViewController.swift:29-51` 只有 `init(title:pages:)`）。XCoordinator 的 `Router` 继承 `Presentable`
（`XCoordinator/Sources/XCoordinator/Coordinators/Router.swift:23`），不拥有视图的路由器要补两个空实现，`DocumentState` 的
`SelectionRouter` 已经这样做了（`Document/DocumentState.swift:515-521`）。

**AppUI 的 UIKit 一侧（愿景列的几项，今天的状态）**：主题跟随设置已在 0101 修好（`Theme/ResolvedThemeStream.swift` 无平台条件）；
`pasteboardClient` 在 iOS 上有真实实现；`finderClient` 在 iOS 上是空操作（`ContextMenus/FinderClient+Live.swift:11-13`，iOS 没有
Finder）；内容区的链接属性只在 AppKit 上加（`Content/ContentInterface+Theme.swift:31-37`）；引擎图标在 iOS 上是空图
（`Presentation/IconDescriptor+Image.swift:41-46`，提供者 `Engine/RuntimeEngineIconProvider.swift` 依赖 `NSWorkspace`、
`NSRunningApplication` 与 RuntimeViewerUI 的 AppKit 来源选择器）；跳转栏、Find、过滤框、来源选择器的适配都只有 AppKit。

**测试与构建**：AppCore 的测试只在 macOS 宿主上跑（`swift test`）；iOS 侧靠三个 scheme 的构建
（`RuntimeViewer iOS`、`RuntimeViewer iOS Jailbroken`、`RuntimeViewer visionOS`，`RuntimeViewerUsingUIKit.xcodeproj/xcshareddata/xcschemes/`）
与模拟器自查（用户已授权）。给 `RuntimeViewerPackages/Package.swift` 加一个依赖会改它的 sha256，锁文件
`Package.resolved` 的 `originHash` 要跟着换、pin 不动（`UpdatePackagesScript.sh` 会顺手抬别的 pin，不用它）。实现时更正：要换的只有
包自己的 `RuntimeViewerPackages/Package.resolved`，三个 workspace 锁文件的 `originHash` 不随包级清单变。

## 提议方案

1. **DifferenceKit 成为 `RuntimeViewerArchitectures` 在所有平台上的直接依赖**，`RuntimeViewerArchitectures.swift` 无条件
   `@_exported import DifferenceKit`；`DifferentiableBox` 与所有 `Differentiable` 遵循去掉 `#if canImport(AppKit)`，只包
   `import RxAppKit` 的那三行一并删掉（`RuntimeViewerArchitectures` 已经导出它）。
2. **`OutlineMove` 换成 AppCore 的 `ListMove`**：平铺列表的一次移动，语义照 SwiftUI 的 `onMove(perform:)` 与
   `move(fromOffsets:toOffset:)`；`Array.move(_:)` 在 AppCore 里实现。书签 ViewModel 的 `Input.moveBookmark` 改收
   `Signal<ListMove>`；AppUI 补 `ListMove(_ outlineMove:)`（嵌套的移动给 `nil`，与今天 `applyToRoots` 忽略它一致），Mac 的两个
   书签页用它转换。
3. **`NavigationHistoryItem` 的 `RxMenuItemRepresentable` 遵循挪进 AppUI**（AppKit 分支），AppCore 里的类型去掉 RxAppKit。
4. **放开 40 个整文件**（前期调研的表）与局部限定：右键动作 `perform` 及其调用点、转换选项与开发者延时、最近打开的镜像、
   Report 的「打开设置」。`RuntimeViewerInjection` 在 AppCore 的依赖里去掉平台条件。`MainViewModel` 里 `SIPChecker` 那一支
   留 `#if os(macOS)`，iOS 上本机引擎的附加可用性为 `.unsupported`（第 5d 篇再做设备自己的附加）。三个 SourceEditor 能力开关
   （注释标签、宏展开、C 导入名标签）在 iOS 上保持 `false`：UIKit 版的桥今天不画它们（0115 后续项），开了只会白问引擎。
5. **`MainViewModel` / `MainRoute` 合并**：iOS 删掉自己的两个类型，`MainCoordinator` 改为
   `BaseCoordinator<RuntimeViewerAppCore.MainRoute, …>`，用 `.main(engine)` 起步、绑定 `MainViewModel` 里能用的输出（窗口标题），
   其余输入给空信号；iOS 暂不处理的 case 返回 `.none()`。`MainRoute` 不加 case；`AppTargetBoundaryTests` 的例外删掉。
6. **iOS 照 Mac 经 `SelectionRoute` 导航**：
   - 侧栏点镜像触发 `.switchImage(node)`，点对象触发 `.selectAtRoot(object)`（iOS 保持今天「侧栏点对象替换内容页」的样子；
     Mac 照旧 `.open(…, in: .focusedTab)`），去掉两个 `#else` 分支里的 iOS 专用路由。
   - iOS `MainCoordinator` 订阅 `routeSignal` 并分发：`.switchImage` 给侧栏（`.clickedNode` / `.back`），其余经共用的映射给内容区；
     进入内容的路由在折叠的 iPhone 上顺带显示内容栏。内容协调器不再自己订阅。
   - **把 Mac 的 `contentRoute(for:)` 收进 AppCore**，成为 `ContentRoute(_ selectionRoute:)`（可失败的初始化器），Mac 的
     `EditorAreaCoordinator` 与 iOS 的分发共用；iOS 另把「压在占位页上的 `.next`」换成 `.root`，与今天一致。
   - 返回不绕开状态：对象列表离开导航栈（返回按钮、手势）时触发 `.switchImage(nil)`；内容页离开导航栈时触发 `.backward`。
     分发回来的路由发现画面已经退过了：侧栏只在栈里还有对象列表时 pop，窗口不处理 `.backward`，一次返回只退一层。
   - 回到侧栏根页不再清空内容区，与 Mac 相同（Mac 的决定见 0076；iOS 今天会换成占位页）。
7. **`appRouter` 在 iOS 上有真实实现**：AppUI 新增 UIKit 版的 `AppRouter`，`.settings` 与 `.settingsPage(_:)` 都在前台窗口上以
   form sheet 弹出设置（iOS 的设置控制器不能直接打开到某一页，`.settingsPage` 先打开设置首页）；侧栏齿轮改走它，iOS
   `MainRoute.settings` 随之删除。`UnimplementedRouter` 补 XCoordinator 要的 `Presentable` 空实现。
8. **iOS 内容区跟随 Settings › Transformer**：随第 4 条放开，内容区与请求选项的合并都读设置里的转换配置。

### 非目标

- **任何新的 iOS 界面**：Inspector、标签页与历史菜单、Find、Report、书签页、Filter Scope、导出、特化、来源选择器、iPad 多栏，
  都在第五步各篇（导航 5a、侧栏 5b、工具 5c、来源 5d、iPad 5e）。这一篇放开它们的 ViewModel，但 iOS 上没有人建它们。
- **AppUI 里只为某个 iOS 界面服务的几项**，挪到用它的那一篇：UIKit 的链接属性与 `UITextView` 内容页的点击跳转（5a）、iOS 的引擎
  图标（第一个显示引擎的界面，Report 在 5b）、跳转栏 / Find / 过滤框 / 来源选择器的 UIKit 适配（各自的篇目）。
- **侧栏两级路由枚举 `SidebarRootRoute` / `SidebarRuntimeObjectRoute` 在 iOS 上的放开**：iOS 侧栏还没有标签（目录、书签、Find、
  Report），放开要另写一套 iOS 的标签协调器，随 5b 做；`SidebarRootViewModel` 的镜像右键动作依赖其中的 `.find`，一起留到 5b。
- **`finderClient` 在 iOS 上的实现**：iOS 没有 Finder，「Show in Finder」这类入口在 iOS 上不出现；要不要换成「在『文件』中显示」到
  有入口的篇目再定。
- **iOS 上启动连接断开通知、开启 Find 语料的派生数据、设备给自己的进程注入**：分别在 5d、5b、5d。
- **欢迎窗口、新功能介绍、MCP、特权 helper 的附加界面**：留在 macOS。
- **Mac 的任何行为变化。**

## 改动地图

`AC` = `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/`，`AUI` = `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/`，
`ARC` = `RuntimeViewerPackages/Sources/RuntimeViewerArchitectures/`，`MAC` = `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/`，
`IOS` = `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/`，`T` = `RuntimeViewerPackages/Tests/`。

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Package.swift` | 修改 | 加 `.package(url: "https://github.com/ra1028/DifferenceKit", from: "1.3.0")`；`RuntimeViewerArchitectures` 无条件依赖 `DifferenceKit`；`RuntimeViewerAppCore` 的 `RuntimeViewerInjection` 去掉 `condition` | `Differentiable` 与注入可用性跨平台 | 1 |
| `RuntimeViewerPackages/Package.resolved` | 修改 | 只换 `originHash`（清单的 sha256），pin 不动；DifferenceKit 早已作为 RxAppKit 的依赖钉在 1.3.0 | 清单变了 | 1 |
| `ARC/RuntimeViewerArchitectures.swift` | 修改 | 无条件 `@_exported import DifferenceKit` | 两端都拿到 `Differentiable` | 1 |
| `ARC/DifferentiableBox.swift` | 修改 | 去掉两处 `#if canImport(AppKit)` | 跨平台 | 1 |
| AC 里 15 个带 `Differentiable` / `OutlineNodeType` 局部 `#if` 的文件（前期调研「局部限定」第一类） | 修改 | 去掉遵循外的 `#if` 与只包 `import RxAppKit` 的 `#if` | 跨平台 | 1 |
| `AC/RuntimeObject/RuntimeObjectCellDisplayable.swift` | 修改 | 去掉整文件的 `#if canImport(AppKit)` | 只用 RxCocoa 的 `Driver` | 1 |
| `AC/Sidebar/ListMove.swift` · `ListMove`、`Array.move(_:)` | 新增 | 平铺列表的一次移动与它的应用 | 取代 RxAppKit 的 `OutlineMove` | 2 |
| `AC/Sidebar/Root/SidebarRootBookmarkViewModel.swift`、`AC/Sidebar/RuntimeObject/SidebarRuntimeObjectBookmarkViewModel.swift` | 修改 | `Input.moveBookmark: Signal<ListMove>`，用 `move(_:)`；去掉整文件 `#if` | 跨平台 | 2 |
| `AUI/Sidebar/ListMove+OutlineMove.swift` · `ListMove.init?(_: OutlineMove)` | 新增（AppKit） | 根层的移动转成 `ListMove`，嵌套的给 `nil` | Mac 书签页的转换 | 2 |
| `MAC/Sidebar/Root/SidebarRootBookmarkViewController.swift`、`MAC/Sidebar/RuntimeObject/SidebarRuntimeObjectBookmarkViewController.swift` | 修改 | `outlineView.rx.nodeMoved().compactMap(ListMove.init)` | 新输入类型 | 2 |
| `AC/Main/NavigationHistorySnapshot.swift` · `NavigationHistoryItem` | 修改 | 去掉 `RxMenuItemRepresentable` 与 `import RxAppKit`、整文件 `#if` | 跨平台 | 2 |
| `AUI/Main/NavigationHistoryItem+RxMenuItemRepresentable.swift` | 新增（AppKit） | `extension NavigationHistoryItem: @retroactive RxMenuItemRepresentable {}` | Mac 历史菜单照旧 | 2 |
| `AC` 的导出 6 个、批量导出 7 个、特化 5 个、命名词云 5 个、`OpenQuicklyViewModel`、`ImageGenerationOptionsViewModel`、`FrameworkLoadViewModel`、`RuntimeSourcePickerContent`、`SidebarRuntimeObjectScopeViewModel`、`AttachAvailability`、`Engine/*` 五个 | 修改 | 去掉整文件 `#if os(macOS)` | 没有平台阻塞 | 3 |
| `AC/ContextMenus/ViewModel+RuntimeObjectAction.swift` 及五个调用点 | 修改 | 去掉 `#if os(macOS)` | 右键动作两端共用 | 3 |
| `AC/Content/ContentTextViewModel.swift` | 修改 | 转换配置与开发者延时两端都读设置；三个 SourceEditor 标记取自 `Settings.Editor` 的开关 | iOS 跟随 Transformer | 3 |
| `AC/Base/ViewModel.swift` · `Settings.Editor` 的三个开关 | 修改 | 两端都编；非 macOS 返回 `false` 并注明原因 | UIKit 版的桥不画它们 | 3 |
| `AC/GenerationOptions/SettingsAccess+GenerationOptions.swift` | 修改 | 转换配置两端都合并，三个标记走上面的开关 | 与内容区一致，缓存键对得上 | 3 |
| `AC/Document/DocumentSession.swift` | 修改 | 最近打开的镜像在所有平台上记 | 起始页（5c）要用；无平台阻塞 | 3 |
| `AC/Main/MainViewModel.swift`、`AC/Main/MainRoute.swift` | 修改 | 去掉整文件 `#if`；`SIPChecker` 那一支留 `#if os(macOS)`，其余平台本机附加为 `.unsupported` | 两端共用 | 4 |
| `IOS/Main/MainViewModel.swift` | 删除 | — | 并进 AppCore | 4 |
| `IOS/Main/MainCoordinator.swift` | 修改 | 删 iOS 的 `MainRoute`；`BaseCoordinator<MainRoute, …>`，`.main(engine)` 起步；订阅 `routeSignal` 分发（`fanOut`）；设置改走 `appRouter` | 照 Mac 的结构 | 4、5 |
| `IOS/Main/MainSplitViewController.swift` | 修改 | 绑定 AppCore `MainViewModel` 的窗口标题 | 合并后的 ViewModel | 4 |
| `IOS/App/SceneDelegate.swift` | 修改 | `MainCoordinator` 的起步路由改为 `.main(engine)` | 合并后的路由 | 4 |
| `T/RuntimeViewerAppCoreTests/AppTargetBoundaryTests.swift` | 修改 | 删 iOS target 的 `viewModelsAwaitingTheirMove` | 例外不再需要 | 4 |
| `AC/Content/ContentRoute.swift` · `ContentRoute.init?(_: SelectionRoute)` | 新增 | Mac `contentRoute(for:)` 的映射 | 两端共用 | 5 |
| `MAC/EditorArea/EditorAreaCoordinator.swift` | 修改 | 删私有 `contentRoute(for:)`，改用 `ContentRoute(_:)` | 同上 | 5 |
| `AC/Sidebar/Root/SidebarRootViewModel.swift` | 修改 | 点镜像两端都 `.switchImage(node)`，删 `#else` | iOS 走 `SelectionRoute` | 5 |
| `AC/Sidebar/RuntimeObject/SidebarRuntimeObjectViewModel.swift` | 修改 | 点对象：macOS `.open(…, in: .focusedTab)`、其余 `.selectAtRoot`；新标签 / 下一栏 / 右键动作两端都编 | 同上，iOS 侧栏行为不变 | 5 |
| `IOS/Content/ContentCoordinator.swift` | 修改 | 删 `followSelectionRoutes()`，新增 `show(_:)`（经 `ContentRoute(_:)` 映射，占位页上的 `.next` 换成 `.root`）；内容页离开导航栈时触发 `.backward` | 状态与画面一致 | 5 |
| `IOS/Sidebar/SidebarCoordinator.swift` | 修改 | 对象列表离开导航栈时触发 `.switchImage(nil)`；`.back` 只在栈里还有对象列表时 pop；删 `SidebarCoordinatorDelegate` 的 `completeTransition` | 同上 | 5 |
| `IOS/Base/ViewControllers.swift` · `UIKitViewController.leftNavigationStackHandler` | 修改 | 页面离开导航栈后（下一轮主线程再确认没有父控制器）调用 | 返回按钮、手势与被替换都走这一处；分栏折叠时在两列间搬家的页面不算离开 | 5 |
| `IOS/App/FileController.swift` | 修改 | iPhone 上叠加的文件窗口用 `.main(engine)` 起步 | 合并后的路由 | 4 |
| `AC/App/AppRoute.swift` · `UnimplementedRouter` | 修改 | 去掉整文件 `#if`；UIKit 上补 `Presentable` 的空实现 | iOS 有 `appRouter` | 6 |
| `AUI/App/AppRouter+UIKit.swift` · `AppRouter`、`AppRouterKey: DependencyKey` | 新增（iOS、visionOS） | 在前台窗口上弹出设置 | `appRouter` 的 iOS 真实值 | 6 |
| `AC/Reports/ReportViewModel.swift` | 修改 | 「打开设置」两端都编 | 有了 `appRouter` | 6 |
| `T/RuntimeViewerAppUITests/CrossLayerDependencyTests.swift` | 不动 | 只在 macOS 宿主上跑；iOS 的真实值靠 iOS 构建与模拟器自查 | — | 6 |
| `T/RuntimeViewerAppCoreTests/ListMoveTests.swift` | 新增 | `ListMove` 的语义 | 第 2 步 | 2 |
| `T/RuntimeViewerAppUITests/ListMoveOutlineMoveTests.swift` | 新增 | 根层转换、嵌套给 `nil` | 第 2 步 | 2 |
| `T/RuntimeViewerAppCoreTests/ContentRouteSelectionRouteTests.swift` | 新增 | 映射与 Mac 旧实现逐条一致 | 第 5 步 | 5 |
| `T/RuntimeViewerAppCoreTests/` 里现有的转换选项合并测试（实现时定位） | 修改 / 新增 | 合并结果取自设置 | 第 3 步 | 3 |
| `RuntimeViewerUsingUIKit/AGENTS.md` | 修改 | 新一节「Navigation」：iOS 照 Mac 经 `SelectionRoute`、`MainCoordinator` 分发、两处返回各触发什么；「Settings screen」改写成经 `appRouter` | 规则要在目录里 | 7 |
| `RuntimeViewerPackages/Sources/AGENTS.md` | 修改 | AppCore 不再用 `#if os(macOS)` 包「只有 Mac 用」的文件：只有平台阻塞才限定，并写明留在 macOS 的三类 | 防止差距再拉大 | 7 |
| `Documentations/Visions/IOSFeatureParity.md` | 修改 | 第四、五步按本篇与用户定的五篇改写，相关提案表加行 | 愿景是活文档 | 7 |

## 架构图

**改了什么（模块与依赖）**

```text
RuntimeViewerArchitectures
  ~ @_exported import DifferenceKit            (was: only via RxAppKit, macOS)
  ~ DifferentiableBox                          (was: #if canImport(AppKit))

RuntimeViewerAppCore
  ~ depends on RuntimeViewerInjection           (was: macOS only)
  + ListMove, Array.move(_:)
  + ContentRoute.init?(_ selectionRoute:)       (moved from the Mac's EditorAreaCoordinator)
  ~ 40 files no longer #if os(macOS)
      Exporting/*  BatchExporting/*  Specialization/*  NamingWordCloud/*
      OpenQuickly  ImageGenerationOptions  FrameworkLoad  RuntimeSourcePickerContent
      Bookmarks x2  Scope  AttachAvailability  Engine/* x5  AppRoute
      Main/MainViewModel  Main/MainRoute  Main/NavigationHistorySnapshot
  = still macOS only: MCP/* x4, AttachToProcessViewModel, SIPChecker,
                      FeatureRelease, Onboarding* x3, WelcomeWindowPolicy

RuntimeViewerAppUI
  + ListMove.init?(_ outlineMove:)                         [AppKit]
  + NavigationHistoryItem: RxMenuItemRepresentable         [AppKit]
  + AppRouter, AppRouterKey.liveValue                      [UIKit]

RuntimeViewerUsingUIKit (iOS app)
  - Main/MainViewModel.swift
  - enum MainRoute { initial, select, inspect, settings }
  ~ MainCoordinator: BaseCoordinator<AppCore.MainRoute>, fanOut(routeSignal)
  ~ ContentCoordinator: no own routeSignal subscription
```

**iOS 的导航数据流（改后）**

```text
Sidebar row tap (image)                  Sidebar row tap (object)          Content: Jump to Definition
  SidebarRootViewModel                     SidebarRuntimeObjectViewModel      ContentSourceEditorViewController
    selectionRouter.trigger(                 selectionRouter.trigger(           selectionRouter.trigger(
      .switchImage(node))                      .selectAtRoot(object))             .open(object, in: .focusedTab))
          \                                        |                                  /
           +---------------> DocumentState.selectionRouter <-------------------------+
                               applies to currentImageNode / editorArea (history)
                               emits routeSignal
                                        |
                              iOS MainCoordinator.fanOut
                     .switchImage(node?)  |  everything else
                         v                v
              SidebarCoordinator    ContentRoute(selectionRoute)   (shared with the Mac)
              .clickedNode / .back       | .next over the placeholder -> .root
                                         v
                                  ContentCoordinator (+ show secondary column when collapsed)

Back (button or swipe)
  sidebar reaches its root page  -> selectionRouter.trigger(.switchImage(nil))
  content pops one page          -> selectionRouter.trigger(.backward)
  fanned-out .back pops only when the screen is deeper than the state
```

## 详细设计

### `ListMove`

```swift
/// One move of rows in a flat list, as SwiftUI's `onMove(perform:)` reports it: the offsets of the
/// moved rows before the move, and the offset in front of which they land, counted before the move too.
public struct ListMove: Hashable, Sendable {
    public var sourceOffsets: IndexSet
    public var destinationOffset: Int

    public init(sourceOffsets: IndexSet, destinationOffset: Int)
}

extension Array {
    /// Moves the rows `listMove` names, as `move(fromOffsets:toOffset:)` does in SwiftUI: offsets out of
    /// range make it do nothing, and the destination is clamped to the array.
    public mutating func move(_ listMove: ListMove)
}
```

调用点：

```swift
// Mac bookmark page
moveBookmark: outlineView.rx.nodeMoved().compactMap(ListMove.init).asSignal()

// Bookmark view model
input.moveBookmark.emitOnNext { [weak self] listMove in
    ...
    scopedBookmarks.move(listMove)
}

// iOS (5b), from UITableView's moveRowAt:to:
ListMove(sourceOffsets: [source.row], destinationOffset: destination.row > source.row ? destination.row + 1 : destination.row)
```

先例：SwiftUI `DynamicViewContent.onMove(perform: (IndexSet, Int) -> Void)` 与
`MutableCollection.move(fromOffsets: IndexSet, toOffset: Int)`；名字取它的两个参数的角色。AppCore 不能 import SwiftUI，所以自己实现
`move(_:)`，语义与 RxAppKit 的 `OutlineMove.applyToRoots(_:)` 相同（先按升序取出被移动的行，再把目标位置减去它前面被移走的行数，
钳到范围内插入），测试逐条对照 `applyToRoots` 的旧结果。

```swift
// AppUI, AppKit only
extension ListMove {
    /// The move of `outlineMove` when it moves rows of the outline's first level; `nil` for a move into,
    /// out of or inside a group, which a flat list does not have.
    public init?(_ outlineMove: OutlineMove)
}
```

### `ContentRoute(_:)`

```swift
extension ContentRoute {
    /// The route that shows in the focused editor pane what `selectionRoute` opens there, or `nil`
    /// for a route that opens nothing in a pane.
    public init?(_ selectionRoute: SelectionRoute)
}
```

逐条照搬 `EditorAreaCoordinator.contentRoute(for:)`（`.open` 到新标签 → `.root` / `.rootHighlighting`，其余 `.open` → `.next` /
`.nextHighlighting`，`.openImage` → `.image`，`.selectAtRoot` → `.root`，其余 `nil`）。Mac 只换调用。iOS 的分发再做一次平台改写：
内容栈只有占位页时，`.next` / `.nextHighlighting` 换成 `.root` / `.rootHighlighting`，与今天 `followSelectionRoutes()` 一样；
`.image` 在 iOS 上仍是 `.none()`（跳转栏在 5a）。

### iOS `MainCoordinator`

```swift
class MainCoordinator: BaseCoordinator<MainRoute, MainTransition> {   // RuntimeViewerAppCore.MainRoute
    override func prepareTransition(for route: MainRoute) -> MainTransition {
        switch route {
        case .main(let runtimeEngine):
            // the window's engine is set by its DocumentSession; nothing to switch here yet
            let viewModel = MainViewModel(documentState: documentState, router: self)
            rootViewController.setupBindings(for: viewModel)
            followSelectionRoutes()
            return .multiple(.set(sidebarCoordinator, for: .primary), .set(contentCoordinator, for: .secondary))
        default:
            return .none()   // the Mac's sheets and windows, which come with step five
        }
    }
}
```

- `.main(engine)` 的 engine 就是窗口会话的当前引擎（`documentState.runtimeEngine`）；iOS 这一篇不切换引擎，不触发
  `.switchEngine`。Mac 的 `.main` 先重置订阅再 `.switchEngine`，iOS 到 5d 有来源选择器时再照做。
- `fanOut`：`.switchImage(node?)` → 侧栏 `.clickedNode(node)` 或 `.back`；`.switchEngine` 忽略；其余经 `ContentRoute(_:)` 与上面的改写
  交给内容协调器，路由是 `.open` / `.selectAtRoot` / `.openImage` 时，在折叠状态下 `show(column: .secondary)`。Inspector 不动（5a）。
- `MainSplitViewController.setupBindings(for:)` 用 AppCore `MainViewModel.Input` 构造：前进后退、字号、保存、来源、附加、MCP、活动、
  Load Frameworks 等输入全给 `.empty()`；输出只绑 `windowTitle` 到 `view.window?.windowScene?.title`。其余输出在 5a（前进后退）
  与 5d（来源）接上。

### 返回与状态

实现时定的做法（原设计是比较导航控制器的栈深，见决策日志）：

- **页面自己报告离开**：`UIKitViewController` 加 `leftNavigationStackHandler`，在 `didMove(toParent: nil)` 之后的下一轮主线程
  再看一次——仍没有父控制器（或已经释放）才调用。返回按钮、边缘手势、整栈被替换都走这一处；iPhone 折叠与展开时页面从一列的
  导航控制器搬到另一列，搬完已有新的父控制器，不算离开。
- **内容区**：`ContentCoordinator` 给每个内容页装上 `selectionRouter.trigger(.backward)`。整栈被 `.selectAtRoot` 替换时历史只剩一步，
  后退什么也不做。分发回来的 `.backward` 经 `ContentRoute(_:)` 映射为 `nil`，窗口不处理——屏幕已经退过了。
- **侧栏**：对象列表装上 `selectionRouter.trigger(.switchImage(nil))`。分发回来的 `.back` 只在栈里还有对象列表时 `popToRoot`
  （iPhone 折叠时内容页可能压在同一个栈里，所以按类型找，不看栈顶）。
- 这两条让「按钮或手势返回」与「状态驱动的返回」都只退一层，且 `DocumentState` 始终与画面一致。

### `appRouter` 的 iOS 实现

```swift
// RuntimeViewerAppUI, #if os(iOS) || os(visionOS)
@MainActor
final class AppRouter: Router {
    static let shared = AppRouter()   // fileprivate in the file, behind the dependency

    func contextTrigger(_ route: AppRoute, with options: TransitionOptions, completion: ContextPresentationHandler?)
    // .settings, .settingsPage: a fresh SettingsViewController as a form sheet over the
    // foreground-active scene's key window's top-most presented view controller; nothing when
    // settings are already on screen there.

    var viewController: UIViewController! { nil }
    func router<R: Route>(for route: R) -> (any Router<R>)? { nil }
}

extension AppRouterKey: DependencyKey {
    package static var liveValue: any Router<AppRoute> & Sendable {
        MainActor.assumeIsolated { AppRouter.shared }
    }
}
```

- `.settingsPage(_:)` 在 iOS 上打开设置首页：UIFoundation 的 iOS 设置控制器没有选页接口；要不要上游加，到第一个在 iOS 上用它的
  入口（5c 的按镜像生成选项页）再定。
- 侧栏齿轮由 `SidebarCoordinatorDelegate.sidebarCoordinatorDidRequestSettings` → `appRouter.trigger(.settings)`；iOS 的
  `MainRoute.settings` 删除。
- 单例照项目规则：`static let shared` 用 `fileprivate`，经 `AppRouterKey` 取，不另起 `@DependencyEntry`（跨层依赖的写法，根
  `AGENTS.md`「Singletons & Dependency Injection」）。

### SourceEditor 能力开关

```swift
extension Settings.Editor {
    var drawsCommentTags: Bool {
        #if os(macOS)
        guard case .available = SourceEditorFrameworks.availability else { return false }
        return showsCommentTags
        #else
        // The UIKit build of the bridge draws no comment tags yet (proposal source-editor-on-ios).
        return false
        #endif
    }
    // showsMacroExpansionsInline, showsCImportedTypeNameTags: the same shape
}
```

`ContentTextViewModel` 与 `SettingsAccess.mergingRequestOptions(into:)` 都读这三个开关和 `settings.transformer`，两端同一份代码。

## 替代方案考量

- **不单做这一篇，拆进第五步各篇按需放开。** 用户选了先做这一篇：RxAppKit 类型替换、`MainViewModel` 合并、`SelectionRoute`
  这几件是后面每篇的前提，拆开就得挑一篇先做，其余几篇反复改同一批文件。
- **AppCore 自己声明一个 `OutlineNode` 协议，取代 `OutlineNodeType`。** 不必：RxUIKit 已经有同名协议，两端都能用。
- **`OutlineMove` 照搬一份进 AppCore。** 它是 outline 的移动（带父路径、`isDropOnItem`），书签是平铺列表，只用到根层；照搬就
  把用不上的形状带进了 AppCore。
- **iOS 侧栏点对象也走 `.open(…, in: .focusedTab)`，与 Mac 一字不差。** 这会让侧栏每点一次都叠一层内容页、进历史，iPhone 上回到
  侧栏要连按几次返回。iPhone 的历史怎么呈现是 5a 要拿原型给用户看的问题；这一篇先保持今天的样子，用 `.selectAtRoot`
  （它的含义正好是「历史变成这一个对象」），仍然经过 `SelectionRoute`。
- **给 `MainRoute` 的 Mac 专属 case 加 `#if os(macOS)`。** `@AssociatedValue` 只读枚举体的直接成员，`#if` 里的 case 拿不到访问器；
  这些 case 只带 Foundation 与 Core 的类型，iOS 不触发就行。
- **iOS 保留自己的 `MainRoute.settings`，不做 `appRouter`。** Report 的「打开设置」与按镜像生成选项页都经 `appRouter` 打开设置，
  不给 iOS 真实值，这两个 ViewModel 在 iOS 上就是一调用就记 issue 的测试值。
- **把 AppUI 的链接属性、引擎图标也放进这一篇（愿景原先的写法）。** 它们只服务某一个 iOS 界面，没有界面就验不了；挪到用它们的
  那一篇，那时能在模拟器上看到效果。

## 影响

### 用户可见变化

- **Mac**：无。
- **iOS（三个 App）**：
  - Settings › Transformer 的改动作用于内容区（今天不起作用）。
  - iPad 上回到侧栏根页时内容区保留原来的对象，不再换成占位页（与 Mac 相同）。
  - 其余一样：侧栏点对象替换内容页、Jump to Definition 叠一层、返回回到上一页、齿轮弹出设置。

### 可发现性

无新入口。

### 数据与配置兼容

- iOS 开始记录最近打开的镜像，写进 `AppDefaults` 已有的键（与 Mac 同一套存储，iOS 上第一次写）；起始页在 5c 才读它。
- 设置文件不变。

### 平台与最低版本

最低版本不变（RuntimeViewerPackages：iOS 18、visionOS 2、tvOS 18）。AppCore 在 tvOS 上随之多编 40 个文件（没有 tvOS app，只是
包能编）。

### 发布

无新权限、entitlement 或隐私清单条目；不影响公证、Sparkle。iOS 的三个 App 多链接 DifferenceKit（Mac 早已链接）。

## 落地步骤

1. ✅ **DifferenceKit 跨平台** —— 改动地图 Package.swift、锁文件、`RuntimeViewerArchitectures.swift`、`DifferentiableBox.swift`、15 个局部
   `#if` 的文件、`RuntimeObjectCellDisplayable.swift`
   - 行为：`macAppBuildsUnchanged`（Mac 构建与 AppCore、AppUI 两个测试 target 通过）
   - 行为：`differentiableConformancesCompileOnIOS`（iOS、越狱版、visionOS 三个 scheme 构建通过）
2. ✅ **`ListMove` 与历史菜单项** —— `ListMove`、两个书签 ViewModel、AppUI 的转换与遵循、Mac 两个书签页、两份新测试
   - 行为：`listMoveMovesRowsDownPastTheirOwnOffsets`、`listMoveMovesRowsUp`、`listMoveIgnoresOffsetsOutOfRange`、
     `listMoveMatchesOutlineMoveApplyToRoots`
   - 行为：`outlineMoveAtTheFirstLevelBecomesAListMove`、`outlineMoveInsideAGroupBecomesNil`
   - 行为：`macBookmarkReorderingUnchanged`（现有书签测试照过）
3. ✅ **放开没有阻塞的文件与局部分支** —— 改动地图第 3 步各行
   - 行为：`requestOptionsTakeTheTransformerFromSettings`（合并结果取自设置；macOS 宿主上跑，iOS 走同一份代码）
   - 行为：`appCoreBuildsOnIOSWithTheFortyFilesOpen`（iOS 三个 scheme 构建通过）
4. ✅ **`MainViewModel` / `MainRoute` 合并** —— 改动地图第 4 步各行
   - 行为：`iOSTargetDeclaresNoViewModel`（`AppTargetBoundaryTests` 去掉例外后通过）
   - 行为：`iOSWindowStartsWithTheMainRoute`（模拟器自查：iPhone、iPad 打开 App，侧栏与占位页如旧，窗口标题出现在 iPad 多窗口切换器里）
5. ✅ **iOS 经 `SelectionRoute` 导航** —— 改动地图第 5 步各行
   - 行为：`contentRouteMapsEverySelectionRouteAsTheMacDid`（逐条对照旧 `contentRoute(for:)`）
   - 行为：`sidebarImageTapSwitchesTheDocumentsImage`、`sidebarObjectTapMakesTheTabsHistoryThatObject`（AppCore 测试：VM 触发的路由）
   - 行为（模拟器自查，iPhone 与 iPad）：点镜像、点对象、Jump to Definition、返回按钮、返回手势各一次，每次核对
     `currentImageNode` 与焦点标签历史（用调试日志）与画面一致，且一次返回只退一层
6. ✅ **`appRouter` 的 iOS 实现** —— 改动地图第 6 步各行
   - 行为：`settingsGearPresentsSettingsThroughTheAppRouter`（模拟器自查：iPhone 与 iPad 上齿轮弹出设置，iPad 两个窗口各自弹在自己的窗口上）
   - 行为：`transformerSettingChangesTheContentPane`（模拟器自查：改 Transformer 的一项，内容区跟着变）
7. ✅ **文档** —— 两份 `AGENTS.md`、愿景
   - 行为：`rulesSayWhyAFileMayStayMacOnly`

**收尾时必须判断两件事**：

- **要不要配套专题文章**：倾向不需要；规则写进 `RuntimeViewerUsingUIKit/AGENTS.md` 与 `RuntimeViewerPackages/Sources/AGENTS.md`。落地时再判断一次。
- **有没有引入新术语**：`ListMove` 是类型名，不是术语；预计没有。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-11-29 | Created as Draft | 用户要求继续 iOS 适配、把 Mac 的功能都搬过去。按愿景先做第四步，调研了 AppCore 的平台限定（51 个整文件、其中 40 个无阻塞）、两端的路由分发与 AppUI 的 UIKit 缺口 |
| 2026-11-29 | 用户选定：先单独做第四步，再把第五步拆成五篇逐篇做 | 五篇是导航（标签页与历史、内容区跳转与长按菜单、Inspector、跳转栏）、侧栏（书签、Filter Scope、Find、Report）、工具（导出、特化、按镜像生成选项、Open Quickly、命名词云、起始页）、来源（来源选择器、越狱设备给自己的进程注入）、iPad 多栏编辑区；第五步先做导航 |
| 2026-11-29 | 用户选定：每篇写完草案、批准后再动手；每篇做完由 agent 先在 iPhone 与 iPad 模拟器上自查，再交用户验收 | 模拟器启动与交互的授权覆盖这一系列提案 |
| 2026-11-29 | 自定：AppUI 的链接属性、iOS 引擎图标与各 UIKit 适配挪到用它们的篇目 | 没有界面就验不了；愿景随之改写 |
| 2026-11-29 | 自定：iOS 侧栏点对象用 `.selectAtRoot`，保持今天的样子 | iPhone 上历史怎么呈现留给 5a 的原型 |
| 2026-11-29 | 自定：欢迎窗口与新功能介绍的五个文件留在 macOS | Mac 的产品界面，目录里有 iOS 没有的功能，OnBoardingKit 只有 AppKit |
| 2026-11-29 | 自定：iPad 回到侧栏根页时保留内容区 | 与 Mac 一致（0076 的决定） |
| 2026-11-29 | Accepted | 用户批准，开始实现 |
| 2026-11-29 | 第 1、2 步完成 | 验证走本地依赖（`USING_LOCAL_DEPENDENCIES=1`，MachOKitExtensions 还没发 3.3.0 之后的版本，按锁文件解析编不过）：macOS 包级构建与 `ListMove`、两个书签套件通过，iOS 模拟器的 `RuntimeViewerApplication` 编过；只换包级锁文件的 `originHash`，三个 workspace 锁文件不变（更正改动地图） |
| 2026-11-29 | 第 3 步完成，三处偏离 | `AppRoute`（连同 `UnimplementedRouter` 的 UIKit 空实现，边界测试登记两行例外）与 `MainRoute` 提前到这一步放开：`ImageGenerationOptionsViewModel` 是 `ViewModel<MainRoute>`、用 `appRouter`，`ReportViewModel` 也用 `appRouter`；iOS app 自己的 `MainRoute` 在第四步删之前优先于导入的同名类型。iOS 编译另查出两处只在 Mac 才有的写法：`RuntimeConnectionNotificationService` 匹配 Catalyst 专属模块里的 `RuntimeSource.macCatalystClient`，改按 `.remote(_, .macCatalyst, _)` 匹配；`SpecializationViewModel` 在 `async` 函数里调 `router.trigger`，XCoordinator 有 `async` 重载会被选中，挪进一个同步的 `completeSpecialization(with:)`。`AppCoreBoundaryTests` 与 `CrossPlatformSourceGuardTests` 的自检原先拿 `AppRoute` / `appRouter` 当只在 macOS 的样本，改用 `MCPServerClient` / `mcpServerClient` |
| 2026-11-29 | 第 4–7 步完成，三处偏离 | 返回的同步做法与提案不同：不比较栈深，而是由页面在离开导航栈后报告（`UIKitViewController.leftNavigationStackHandler`，下一轮主线程再确认已没有父控制器，避开 iPhone 折叠与展开时页面在两列间搬家），对象列表报 `.switchImage(nil)`、内容页报 `.backward`；窗口不处理分发回来的 `.backward`（屏幕已经退过了），侧栏只在栈里还有对象列表时 pop。iOS `MainCoordinator` 不再持有 `InspectorCoordinator`（`.inspect` 与侧栏的 `.selectedNode` 都没了，Inspector 随 5a 回来，文件保留），`SidebarCoordinatorDelegate` 去掉 `completeTransition`；iPhone 上叠加的文件窗口（`FileController`）同样用 `.main(engine)` 起步。`MainViewModel` 在 iOS 上本机引擎的附加可用性给 `isEnabled: false` 加说明，不探测 |
| 2026-11-29 | 模拟器自查 | iOS 27.2 的 iPhone 18 Pro 与新建的一台 iPad Pro 11 英寸（M5）模拟器：齿轮经 `appRouter` 弹出设置（iPhone 底部 sheet、iPad 居中卡片）；镜像 → 对象列表 → 对象；Jump to Definition 推入 NSString、返回按钮退回 NSObject，「最近打开」记录里 NSObject 排回 NSString 之前，说明历史确实后退；连按返回回到镜像列表后再点同一镜像能再次进入，说明 `.switchImage(nil)` 已清掉当前镜像；iPhone 上在设置文件里给 C Types 配 `unsigned long long` → `UInt64` 后重启，NSObject 的 `hash` 印成 `UInt64`；iPad 上开着 NSObject 时在设置里选 Foundation 预设，关掉设置内容区立即变成 `NSUInteger`；iPad 回到侧栏根页内容区保留。没验到的：边缘滑动返回（sim-use 合成的边缘滑动不触发系统返回手势，它与返回按钮走同一处代码） |
| 2026-11-29 | 实现完成，待用户看过后收尾 | 验证：macOS 包级构建，`RuntimeViewerAppCoreTests` / `RuntimeViewerArchitecturesTests` / `RuntimeViewerSettingsTests` 全量 1251 条里 6 条整包并发跑时失败、单独重跑全过，都在既有红灯清单上（Call Hierarchy、语料构建持有活动、Report 跨窗口、`OwnerReportingTask` 两条、书签等对象列表）；AppUI 测试只跑了改到的（开窗口的全量不在用户这台跑）；macOS App、iOS、越狱版、visionOS 四个 scheme 都经 `RuntimeViewer-Local.xcworkspace` 编过（MachOKitExtensions 还没发 3.3.0 之后的版本，按锁文件解析编不过）；Tuist 的 `check` 没跑（同一原因）。文档判断：不另写使用指南或实现说明，规则进了两份 `AGENTS.md`；没有新术语（`ListMove` 是类型名） |
| 2026-11-30 | Implemented，编号 0116 | 用户要求收尾。实现 11-30 已随 `next` 推送，这次取号、改状态，与同一批收尾的 0117–0119 一起推送。与方案的偏离都记在前面几行。配套文档：不另写使用指南或实现说明，规则在 `RuntimeViewerUsingUIKit/AGENTS.md` 的「Navigation」「Settings screen and appearance」与 `RuntimeViewerPackages/Sources/AGENTS.md` 的 AppCore 一条，愿景也已改写。新术语：没有（`ListMove` 是类型名）。第五步的五篇（5a 导航起）按愿景另起提案。 |
