# 0136 - 侧边栏拖滚动条不再掉帧：让每个新行更便宜

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-18
- **最后更新**: 2026-12-19
- **所属愿景**: 无
- **关联提案**: [0123 侧边栏刷新与过滤提速](0123-sidebar-outline-refresh-performance.md)（它把滚动卡顿留作后续项，本提案接着做）；[0005 Appearance 单流化](0005-cellvm-appearance-single-observed.md)（本提案改掉它为对象行定下的 Rx 绑定）
- **实现分支 / PR**: `feature/sidebar-scroll-performance`
- **配套文档**: 无单独文档 —— 对象行 cell 的约定与测帧工具的用法写在 `RuntimeViewerUsingAppKit/AGENTS.md`（Tables & Outlines、Cell ViewModels、「Measuring a List's Scrolling」）
- **网页版**: 同目录同名的 `.html`

## 摘要

侧边栏对象列表上万行时，拖滚动条的滑块会掉帧，几十行的列表不会。原因是长列表每帧都要换上一整屏新行，而每个新行的布局、绑定都偏贵。本提案做三件事让新行变便宜：对象行的 cell 改为手算 frame、不再用嵌套 stack view 和约束；主窗口改为按需重算 Tab 键的焦点顺序；cell 不再经 Rx 订阅自己的外观。另外留下一个 Debug 菜单里的测帧工具，作为验收和日后防退化的度量。用户看到的界面不变，只是拖滑块时更顺。

## 动机

用户报告：侧边栏一万多行时滚动掉帧，一百多行时流畅。提案 0123 的离屏基准在 2 万行上测滚动每帧只有 0.25–5 ms，复现不出来，把它留作后续项（`Documentations/Evolutions/README.md` 的后续项表）。

这次查清了场景和原因：

- **场景是拖滚动条的滑块。** 用户在自己的 Ultra 上用 Instruments 录了 Time Profiler（Debug 版、挂着 Xcode 调试器），5.7 秒的主线程里 4.1 秒在 `-[NSScroller trackKnob:]`。列表上万行时，滑块每挪一个像素就跨过约 300 pt，一帧换掉整屏约 37 行；几十行的列表整个才两三屏，滑块拖一下只挪几行，几乎不换新行。所以只有长列表掉帧。
- **新行贵在哪**（录制里拖滑块那 4.1 秒的拆分）：
  - 准备新行 2.2 秒：cell 的 Auto Layout 约 0.8 秒（在 AppKit 为新行重排键盘焦点顺序时被强制提前执行）；焦点顺序本身的递归与排序约 0.2 秒；绑定约 0.75 秒，其中 Rx 订阅与释放约 0.27 秒、设置标题富文本 0.18 秒、图标 0.09 秒；行视图本身约 0.4 秒。
  - 提交渲染 1.8 秒：绘制文字和图标 0.84 秒；全窗口重算鼠标跟踪区域 0.25 秒；窗口布局 0.2 秒；图层树与 vibrancy 0.22 秒。
- **复现与基线**：在 MacBook Pro（M2 Pro、macOS 27.2.1、60 Hz 屏幕共享显示器、Debug 版）上用本分支的测帧工具模拟拖滑块（每帧跳一屏半），UIKitCore（8,551 行）每 4 秒有 37–42 帧主线程超出 16.7 ms、丢 13–18 帧，卡顿率（每秒超出预算的毫秒数）52–71 ms/s，忙碌时间中位 12–13 ms、p95 23–25 ms；libdispatch（78 行）同样的操作中位 12.5 ms、p95 15 ms、丢 0 帧。长列表的长尾来自每帧滚进来的都是第一次显示的行。

## 前期调研

### 现状代码怎么走的

- 对象列表的 cell 是 `RuntimeObjectCellView`（`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Base/RuntimeObjectCellView.swift`）：一个横向 `HStackView`（三个图标、一个纵向 `VStackView` 装标题和副标题、一个装标签的 `HStackView`），用 SnapKit 钉在 cell 四边。它还被 Inspector 的 Class、Protocol、Swift Specialization、Relationships 四页和特化类型选择器使用；其中 Protocol 页、类型选择器和导航列表用自动行高（`usesAutomaticRowHeights = true`），侧边栏是固定行高（UIFoundation 的 `scrollableSingleColumnOutlineView()` 不设行高，取样式默认值 24 pt）。Inspector Class 页的行视图用 `primaryIconFrame` 画层级线。
- `bind(to:)` 先 `rx.disposeBag = DisposeBag()`，再订阅 `viewModel.appearanceDriver`（`$appearance.asDriver()`，`RuntimeObjectCellDisplayable` 要求的唯一成员）。侧边栏的 cell 提供者另外订阅一次 `tagClicked`（`SidebarRuntimeObjectViewController.swift:227-237`）。
- 实现 `RuntimeObjectCellDisplayable` 的五个 cell ViewModel 都用 `@RxObserved appearance`：侧边栏对象行（`SidebarRuntimeObjectCellViewModel`，外观会随过滤高亮、插入特化子项而变）、类型选择器、Inspector 的 Relationships、Swift Specialization、Hierarchy（这四个的外观建好后不再变）。`@RxObserved` 在第一次访问 `$appearance` 时才建 `BehaviorRelay` 和一把 `NSRecursiveLock`（提案 0005 与其后的惰性创建），所以每个第一次显示的行都要建一次。
- iOS 端的侧边栏直接读 `viewModel.appearance`（`RuntimeViewerUsingUIKit/.../Sidebar/SidebarRuntimeObjectViewController.swift:128`），不订阅；`appearanceDriver` 只有 macOS 的 `RuntimeObjectCellView` 用。
- 主窗口 `MainWindow`（`Main/MainWindowController.swift:12`）没有设 `autorecalculatesKeyViewLoop`；全仓库没有手动设置 `nextKeyView` / `previousKeyView` 的代码。

### AppKit 为什么给每个新行重排焦点顺序（逆向，macOS 27.2.1 26B131）

用 `swift-disassembler` 读本机 dyld shared cache 里 AppKit 的两个 direct 方法：

- `-[NSTableRowData _initializeRowView:atRow:]`（0x18a48640c）在把 cell 加进行视图之后读 `[[tableView window] autorecalculatesKeyViewLoop]`：为 YES 时只把行视图标脏（`_setKeyViewLoopIsDirty:`）、让窗口记一笔待重算（`_setKeyViewLoopNeedsRecalc:`），然后跳过；为 NO 时立刻调 `-[NSTableRowData _updateKeyViewLoopForRowView:]`（偏移 +0x160 到 +0x1a0）。
- `_updateKeyViewLoopForRowView:`（0x18aeb8608）在表格不走焦点引擎时调 `[rowView _setDefaultKeyViewLoop]`，再把行视图接进表格的焦点链。录制显示 `_setDefaultKeyViewLoop` 先 `layoutSubtreeIfNeeded`（整行的 Auto Layout），再递归排序子视图。
- 窗口记下的待重算只在 `-[NSWindow _recalculateKeyViewLoopIfNeeded]` 里兑现，调用它的只有 `selectKeyViewFollowingView:`、`selectKeyViewPrecedingView:`（Tab 与 Shift-Tab）和 `-[NSTextView _giveUpFirstResponder:]`（`swift-disassembler refs --selector _recalculateKeyViewLoopIfNeeded`）。也就是说，打开 `autorecalculatesKeyViewLoop` 后，滚动时不再为新行排焦点顺序，按 Tab 时才整窗口重算一次。

### 验证过什么

- **0123 的离屏结论哪些在这里不适用**：0123 在 release 编译的离屏基准里测得「cell 里的 Rx 绑定、富文本、图标几乎不花时间」，但那是每帧只换几行的滚动；拖滑块每帧换整屏，单行成本被放大三十多倍。0123 另测得「去掉嵌套栈视图、在 `layout()` 里按 frame 摆放，2 千行的刷新从 48 ms 降到 25 ms」，与本次结论一致。
- **合成的触控板手势推不动列表**：带 scroll phase 与 momentum phase 的连续滚动事件，无论 `CGEvent.postToPid`、`NSApp.postEvent` 还是直接交给 `scrollWheel(with:)`，列表都滚动 0 pt；按行的滚轮事件直接交给 `scrollWheel(with:)` 有效。所以测帧工具只量匀速滚动、拖滑块和滚轮，触控板手势只能由用户亲手滑、用「Record Sidebar Frames」记录。
- **小实验：四项候选各省多少** —— 做法：在临时分支上把四项改动做成启动参数开关（主窗口 `autorecalculatesKeyViewLoop`、cell 手算布局、cell 不经 Rx 绑定、cell 不设提示文字），只编一次，在 MacBook 上对 UIKitCore 逐个开关测拖滑块，每种两轮；结论：手算布局单项最有效，焦点顺序与去 Rx 各约 1 ms，去提示测不出收益，三项合起来把丢帧减少约七成；证据：`open -n RuntimeViewer-Debug.app --args -SidebarScrollBenchmarkImage UIKitCore -SidebarScrollBenchmarkQuitsWhenDone YES <开关>` → 拖滑块两段（从顶部、从中间）每段 4 秒：

  | 组合 | 主线程忙碌中位 | p95 | 超预算帧 | 丢帧 | 卡顿率 |
  |---|---|---|---|---|---|
  | 基线 | 12.0–13.1 ms | 22.7–24.1 ms | 37–41 | 13–16 | 55–68 ms/s |
  | 只开焦点顺序 | 11.5–13.5 | 21.4–25.3 | 29–42 | 14–19 | 58–77 |
  | 只开手算布局 | 10.8–11.2 | 19.7–21.3 | 25–27 | 7–12 | 29–50 |
  | 只去 Rx | 11.5–11.8 | 21.8–23.6 | 32–38 | 14–17 | 58–71 |
  | 只去提示 | 12.4–12.8 | 22.2–24.4 | 39–42 | 13–15 | 52–60 |
  | 四项全开 | 8.6–8.7 | 17.4–18.2 | 16–18 | 2–6 | 8–25 |

  分支 `spike/sidebar-scroll-performance-costs`（本地；为在 MacBook 编译临时推成 `agent/verify-sidebar-scroll-spike`，实验结束即删）。
- **小实验：四项全开后还剩什么** —— 做法：四项全开，在拖滑块那 8 秒对 App 跑 `sample`；结论：主线程忙碌部分里提交渲染约占六成（其中绘制文字和图标约四成），准备新行约占三成，cell 自己的布局只剩个位数样本；证据：`sample <pid> 7.5 1` → 忙碌样本中 `CA::Transaction::commit()` 273、`-[NSViewBackingLayer display]` 115、`-[NSTableView prepareContentInRect:]` 92、`RuntimeObjectCellView.bind(to:)` 38、`RuntimeObjectCellView.layout()` 7。分支同上。
- **测量环境的局限**：MacBook 测量时图形会话处于锁屏（显示链接照常按 60 Hz 回调，主线程上的工作照常发生，窗口服务器的合成不在度量里）；都是 Debug 版，RV 自己的模块 `-Onone`、第三方 `-O`。

## 提议方案

四件事，前三件让新行变便宜，第四件是度量：

1. **主窗口按需重算焦点顺序。** `MainWindow` 在初始化时打开 `autorecalculatesKeyViewLoop`。AppKit 由此不再给每个新行立刻排焦点顺序，按 Tab 时才整窗口重算。Tab 的顺序因此改由窗口按几何位置自动排，与 AppKit 给每个视图排的默认顺序是同一套规则；RV 没有手动设置过焦点链，不会被覆盖。
2. **对象行的 cell 手算布局。** `RuntimeObjectCellView` 去掉两个 stack view 和全部约束，子视图直接挂在 cell 上，在 `layout()` 里按 frame 摆放：图标从左到右、间距 6；标签按钮靠右、彼此间距 4；标题（有副标题时连同副标题，行距 2）占中间剩下的宽度，过长时截断；图标与文字块整体竖直居中，与现在的 stack view 一致。几何计算放进 `RuntimeObjectCellLayout`（RuntimeViewerUI 里的一个命名空间 `enum`），只吃尺寸、吐 frame，能在包测试里验证。标题占满留给它的整个宽度，而不是只占文字本身的宽度：画出来一样，又省掉了量文字；代价是标题的提示文字在标题右侧的空白处也会出现。cell 通过 `intrinsicContentSize` 报出高度（宽度不报），让用自动行高的 Inspector 页与类型选择器照常得到行高；`minimumHeight` 与 `contentInsets` 的含义不变（最小高度管的是内边距以内的内容，与原先钉在 stack view 上的约束一样）；`primaryIconFrame` 照旧可用。文字行高用一个模板 `Label` 按字体量一次并缓存（没有哪个由字体度量算的公式在所有字号上都与 `Label` 一致，10 pt 的系统字体 `Label` 给 13 pt，公式给 12），测试核对它与 `Label` 一致。
3. **cell 不再经 Rx 订阅外观。** `RuntimeObjectCellDisplayable` 改为要求 `appearance`（当前值）和一个 `appearanceObserver`（`RuntimeObjectCellAppearanceObserver`，值类型，只容纳一个观察者：持有它的 cell 弱引用和一个闭包）。五个 cell ViewModel 的 `appearance` 改为普通属性，变化时（侧边栏对象行在 `publishAppearance` 里，其余四个从不变化）通知观察者；`appearanceDriver` 删除。cell 绑定时先让上一个 ViewModel 停止通知自己（只在观察者仍是自己时才清空，不误清别的 cell 刚接手的观察），再应用当前外观、登记成新观察者；不再有 relay、锁、Driver 和每次重绑的 dispose bag。标签点击改为 cell 上的一个闭包 `tagClickHandler`，侧边栏的 cell 提供者每次绑定时设置它，取代每次绑定新建的 Rx 订阅；标签按钮自己的点击仍经 cell 内部的 relay 转给这个闭包，那份订阅只在标签变化时重建，与绑定无关。
4. **测帧工具（已在本分支完成）。** Debug 版的 Debug 菜单有「Measure Sidebar Scrolling」（匀速、快速、拖滑块、滚轮几种滚法，每种报出每帧主线程忙碌时间、超预算帧、丢帧与卡顿率）和「Record Sidebar Frames for 10 Seconds」（只记录、由用户亲手滑）；启动参数 `-SidebarScrollBenchmarkImage <镜像名> [-SidebarScrollBenchmarkQuitsWhenDone YES]` 能在没人看着的 Mac 上自动打开镜像、测完写日志后退出。

### 非目标

- **不做「提示文字按需给」**：小实验里去掉全部提示文字测不出收益（中位 12.4–12.8 ms 对基线 12.0–13.1 ms）。
- **不碰绘制**：剩下的主线程时间以绘制文字和图标为主，要动就得改 cell 的绘制方式（异步绘制、自绘文字），风险和改动面都大，留作后续项。
- **不量触控板手势**：合成的手势事件推不动列表（见前期调研）；触控板只能用 Record Sidebar Frames 由用户亲手记录。
- **不改 `SidebarRootCellViewModel`、`ReportCellViewModel` 等别的 cell**：它们不用 `RuntimeObjectCellView`，行数也不到需要的量级，照旧 `@RxObserved` 加 `$appearance` 绑定。
- **不改 RxAppKit 与 `StatefulOutlineView`**：录制里它们的份额很小。
- **不承诺 Release 版的数字**：度量与验收都在 Debug 版上做，那是用户日常感受到的版本；Release 版只会更快。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/FrameTimingSummary.swift` · `FrameTimingSummary` | 新增（已完成） | 由帧间隔与每帧工作时间算出中位、p95、超预算帧、丢帧与卡顿率 | 度量的纯计算部分，能单测 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/ScrollViewScrollingBenchmark.swift` · `ScrollViewScrollingBenchmark` | 新增（已完成） | 按显示链接逐帧滚动一个滚动视图（匀速往返、滚轮），用 run loop 观察者统计每帧主线程忙碌时间 | 在真 App 里复现拖滑块，作为回路与验收 | 1 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/FrameTimingSummaryTests.swift` | 新增（已完成） | 丢帧、卡顿率、百分位与往返位置的单测 | 度量本身要可信 | 1 |
| `RuntimeViewerUsingAppKit/.../App/SidebarScrollingBenchmarkController.swift` · `SidebarScrollingBenchmarkController` | 新增（已完成） | Debug 菜单两项的实现、启动参数的无人值守测量、结果写日志与弹窗 | 用户和 agent 都能在真 App 里测 | 1 |
| `RuntimeViewerUsingAppKit/.../App/DebugMenuController.swift` | 修改（已完成） | Debug 版加两项菜单，启动时转交无人值守测量 | 入口 | 1 |
| `RuntimeViewerUsingAppKit/.../Main/MainWindowController.swift` · `MainWindow` | 修改 | 初始化时 `autorecalculatesKeyViewLoop = true`，注释写明逆向依据 | 新行不再立刻排焦点顺序 | 2 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/MainWindowKeyViewLoopTests.swift` | 新增 | 读 App 源码，核对 `MainWindow.init()` 打开了按需重算 | App 没有测试目标；删掉那一行要有测试变红 | 2 |
| `RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/RuntimeObjectCellLayout.swift` · `RuntimeObjectCellLayout` | 新增 | 由内边距、图标尺寸、标签尺寸、文字行高算出各子视图 frame 与 cell 高度；按字体算行高 | 手算布局的几何能单测 | 3 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/RuntimeObjectCellLayoutTests.swift` | 新增 | 各种组合的 frame、截断、居中、最小高度，行高与 `Label` 一致 | 防视觉回归 | 3 |
| `RuntimeViewerUsingAppKit/.../Base/RuntimeObjectCellView.swift` · `RuntimeObjectCellView` | 修改 | 去掉 `contentStackView`、`textStackView`、`tagStackView` 与 SnapKit 约束，`layout()` 用 `RuntimeObjectCellLayout`，`intrinsicContentSize` 报高度；`bind(to:)` 改为观察者；`tagClicked` 换成 `tagClickHandler` | 方案 2、3 | 3、4 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/RuntimeObject/RuntimeObjectCellAppearanceObserver.swift` · `RuntimeObjectCellAppearanceObserver` | 新增 | 单观察者槽：`observe(by:_:)`、`stopObserving(by:)`、`notify(_:)` | 取代每行一个 relay 加锁 | 4 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/RuntimeObject/RuntimeObjectCellDisplayable.swift` · `RuntimeObjectCellDisplayable` | 修改 | 要求 `appearance` 与 `appearanceObserver`，删掉 `appearanceDriver` 与 Rx 的 import | 方案 3 | 4 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Sidebar/RuntimeObject/SidebarRuntimeObjectCellViewModel.swift` | 修改 | `appearance` 改普通属性，`publishAppearance` 通知观察者；删掉 `appearanceDriver`、`hasMaterializedAppearanceRelay` | 方案 3 | 4 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Specialization/SpecializationTypePickerCellViewModel.swift`、`Inspector/InspectorRelationshipsCellViewModel.swift`、`Inspector/InspectorSwiftSpecializationCellViewModel.swift`、`Inspector/InspectorHierarchyCellViewModel.swift` | 修改 | `appearance` 改为 `let`（建好后不变），加 `appearanceObserver`，删掉 `appearanceDriver` | 协议变了 | 4 |
| `RuntimeViewerUsingAppKit/.../Sidebar/RuntimeObject/SidebarRuntimeObjectViewController.swift` | 修改 | cell 提供者设 `tagClickHandler`，不再订阅 `tagClicked` | 每次绑定不再建 Rx 订阅 | 4 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/RuntimeObjectCellAppearanceObserverTests.swift` | 新增 | 通知、只通知变化、旧 cell 停止观察不清掉新 cell、被观察者释放后不通知 | 方案 3 的契约 | 4 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/SidebarFilterRelayMaterializationTests.swift` | 修改 | 对象行已没有 relay：对象树的两个用例改为三个——过滤与类型选择不给任何行登记观察者、绑定只登记被绑定的行、过滤改变的行把最终外观告诉观察它的 cell 而没变的行什么也不说；镜像列表的用例不变 | 守护目标从 relay 变成观察者 | 4 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/SidebarOutlinePerformanceTests.swift` | 修改 | 照搬的 cell 改用观察者 API 与 `tagClickHandler`，注明它是改动前的旧 cell | 协议变了 | 4 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/SidebarCellAppearanceTests.swift`、`SidebarFilterPerformanceBaselineTests.swift` | 修改 | 计数外观变化的两个计数器改经 `appearanceObserver` 计数 | 原先订阅的 `$appearance` 没有了 | 4 |
| `RuntimeViewerUsingAppKit/AGENTS.md` | 修改 | *Cell ViewModels*：`RuntimeObjectCellView` 的行不用 `@RxObserved`、改用观察者，写明依据；*Tables and Outlines* 第 5 条的例外；主窗口的 `autorecalculatesKeyViewLoop` 不能关；新增「量列表滚动」一段，介绍 Debug 菜单与启动参数 | 规则跟着改 | 5 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记本提案；后续项表里「侧边栏滚动卡顿」「`RuntimeObjectCellView` 布局重写」两行指向本提案 | 索引 | 5 |
| `Documentations/Evolutions/0136-sidebar-scrolling-new-row-cost.md` 与同名 `.html` | 新增 | 本提案 | — | 5 |

## 架构图

改了什么：

```text
RuntimeViewerUsingAppKit (app target)
  MainWindow : NSWindow
~   init(): autorecalculatesKeyViewLoop = true
  RuntimeObjectCellView<ViewModel> : TableCellView
-   contentStackView : HStackView  (SnapKit edges)
-     textStackView : VStackView
-     tagStackView : HStackView
-   bind(to:) -> viewModel.appearanceDriver.driveOnNext { apply }   // relay + lock + share replay per bind
+   subviews placed directly, layout() -> RuntimeObjectCellLayout.frames(...)
+   intrinsicContentSize -> RuntimeObjectCellLayout.height(...)
+   bind(to:) -> apply(viewModel.appearance); viewModel.appearanceObserver.observe(by: self)
~   tagClicked: Signal  ->  tagClickHandler: (Identifier) -> Void
+ App/SidebarScrollingBenchmarkController (Debug only)

RuntimeViewerUI
+ RuntimeObjectCellLayout        (pure geometry)
+ ScrollViewScrollingBenchmark   (display-link driven scrolling + timing)
+ FrameTimingSummary

RuntimeViewerAppCore
~ protocol RuntimeObjectCellDisplayable
-   var appearanceDriver: Driver<RuntimeObjectCellAppearance>
+   var appearance: RuntimeObjectCellAppearance { get }
+   var appearanceObserver: RuntimeObjectCellAppearanceObserver { get set }
+ struct RuntimeObjectCellAppearanceObserver
~ SidebarRuntimeObjectCellViewModel      @RxObserved appearance -> plain var, notifies observer
~ SpecializationTypePickerCellViewModel  @RxObserved appearance -> let
~ InspectorRelationships / InspectorSwiftSpecialization / InspectorHierarchy CellViewModel  (same)
```

拖滑块时一个新行的路径（改后）：

```text
-[NSScroller trackKnob:] -> -[NSClipView _immediateScrollToPoint:] -> -[NSTableView prepareContentInRect:]
  -[NSTableRowData _initializeRowView:atRow:]
    _addViewToRowView -> RxNSOutlineViewSectionedAdapter.viewFor -> cell provider
      StatefulOutlineView.makeView (kept cell) -> RuntimeObjectCellView.bind(to:)
+       apply(viewModel.appearance)          // no subscription
+       appearanceObserver.observe(by: cell)  // one stored closure
    window.autorecalculatesKeyViewLoop == YES
+     -> _setKeyViewLoopIsDirty / window _setKeyViewLoopNeedsRecalc   // deferred to Tab
-     -> _updateKeyViewLoopForRowView -> _setDefaultKeyViewLoop -> layoutSubtreeIfNeeded + sort
CA::Transaction::commit()
  NSWindow layoutIfNeeded -> RuntimeObjectCellView.layout()   // frames, no constraint solving
  NSViewBackingLayer display -> text and icons drawn          // unchanged
```

## 界面原型图

无：行的外观、尺寸与排布都不变，只是同一个布局改由代码按 frame 算出；视觉一致由 `RuntimeObjectCellLayoutTests` 与落地步骤里的截图对比保证。

## 详细设计

```swift
// RuntimeViewerUI
public enum RuntimeObjectCellLayout {
    public struct Input: Equatable {
        public var contentInsets: NSEdgeInsets
        public var minimumHeight: CGFloat?
        /// The icons shown, leading to trailing.
        public var iconSizes: [NSSize]
        /// The tag buttons shown, leading to trailing.
        public var tagSizes: [NSSize]
        public var titleLineHeight: CGFloat
        /// `nil` while the subtitle is hidden.
        public var subtitleLineHeight: CGFloat?
    }

    public struct Frames: Equatable {
        public var iconFrames: [NSRect]
        public var titleFrame: NSRect
        public var subtitleFrame: NSRect?
        public var tagFrames: [NSRect]
    }

    public static let itemSpacing: CGFloat = 6
    public static let tagSpacing: CGFloat = 4
    public static let lineSpacing: CGFloat = 2

    public static func frames(in bounds: NSRect, for input: Input) -> Frames
    public static func height(for input: Input) -> CGFloat
    /// What a single-line `Label` gives a line of `font`, measured once per font.
    @MainActor public static func lineHeight(of font: NSFont) -> CGFloat
}
```

- `frames(in:for:)` 在不翻转的坐标里算：内容区是 bounds 去掉 `contentInsets`；图标依次从左边排，竖直居中；标签从右边往左排，竖直居中；文字块（标题，或标题加 2 pt 加副标题）竖直居中，宽度是两者之间剩下的部分，不足时为 0；所有起点与标题宽度取整到点（宽度带小数的标签与图标也一样）。
- `height(for:)` = `contentInsets.top + max(minimumHeight ?? 0, max(文字块高度, 图标与标签最高者)) + contentInsets.bottom`。
- cell 在 `apply(_:)` 里记下标题与副标题的行高（字体取刚生成的富文本第一个字符的字体，`RowText` 整行一个字号；没有文字时取 `Label` 的字体），末尾算出新高度，变了才 `invalidateIntrinsicContentSize()`，并 `needsLayout = true`；`layout()` 读各子视图当前的隐藏状态与图像尺寸、标签按钮的 `intrinsicContentSize`，交给 `frames(in:for:)`。主图标即使没有图像也占位（宽 0 加间距），与 stack view 一致；另两个图标与标签按钮隐藏时不占位。
- 子视图 `translatesAutoresizingMaskIntoConstraints = true`，cell 自己不加任何约束；表格给 cell 的宽高由行视图决定。

```swift
// RuntimeViewerAppCore
public struct RuntimeObjectCellAppearanceObserver {
    public init()
    /// Makes `owner` the one observer, replacing any other.
    public mutating func observe(by owner: AnyObject, _ handler: @escaping (RuntimeObjectCellAppearance) -> Void)
    /// Removes the observer only while it is still `owner`'s.
    public mutating func stopObserving(by owner: AnyObject)
    /// Calls the handler while its owner is alive.
    public func notify(_ appearance: RuntimeObjectCellAppearance)
    /// Whether a cell observes the row; for tests.
    package var isObserved: Bool { get }
}

public protocol RuntimeObjectCellDisplayable: AnyObject {
    var appearance: RuntimeObjectCellAppearance { get }
    var appearanceObserver: RuntimeObjectCellAppearanceObserver { get set }
}
```

- 观察者槽只放一个：一行在同一时刻只显示在一个 cell 里；一个 cell 被重绑到别的行时，先 `stopObserving(by: self)` 再观察新行。旧 cell 若晚于新 cell 停止观察，`stopObserving` 因所有者不同而不清空。
- `SidebarRuntimeObjectCellViewModel.publishAppearance(_:)` 在值确实变化后赋值并 `appearanceObserver.notify(newAppearance)`；`appearance` 的 setter 保持 `private(set)`。其余四个的 `appearance` 改为 `public let`，从不通知。
- `RuntimeObjectCellView` 用 `weak var boundViewModel: ViewModel?` 记住当前行；观察者闭包在 `MainActor.assumeIsolated` 里应用外观（发布总在主线程）。
- RuntimeViewerUI 新增的三个文件与目录里其他 AppKit 文件一样包在 `#if canImport(AppKit) && !targetEnvironment(macCatalyst)` 里，iOS 一族的构建不编它们（`CrossPlatformSourceGuardTests`）。

## 影响

### 用户可见变化

拖侧边栏滚动条滑块浏览上万行的镜像时掉帧明显减少；界面外观不变。主窗口里 Tab / Shift-Tab 的焦点顺序改由窗口按位置自动重算，与原来每个视图的默认顺序规则相同，用户不应察觉差别。

### 可发现性

测帧工具只在 Debug 版的 Debug 菜单里，面向开发者；不进用户手册。

## 落地步骤

1. **测帧工具**（已完成）—— 改动地图第 1–5 行
   - 依赖：无
   - 行为（`FrameTimingSummaryTests`）：`frames on time miss nothing`；`an interval counts as a hitch only past one and a half frames, and misses the frames it ran past`；`work durations give nearest-rank percentiles and the frames over budget`；`no frames give an empty summary`；`the scroll turns back at either end of its range`；Debug 菜单的 Measure Sidebar Scrolling 在侧边栏有列表时可用；启动参数能无人值守地打开镜像、测量、写日志、退出
   - 验收：`swift test --filter FrameTimingSummaryTests` 全过；MacBook 上无人值守测 UIKitCore 与 libdispatch 各两次 → 日志里有各滚法的帧数据，UIKitCore 拖滑块丢帧、libdispatch 不丢
   - 证据：5 个测试全过；UIKitCore 拖滑块每 4 秒丢 13–18 帧、卡顿率 52–71 ms/s，libdispatch 丢 0 帧（见动机）

2. **主窗口按需重算焦点顺序** —— 改动地图第 6 行
   - 依赖：无
   - 行为：`MainWindow turns autorecalculatesKeyViewLoop on as it is made`（`MainWindowKeyViewLoopTests`）；按 Tab 仍在侧边栏、过滤框、内容区之间循环
   - 验收：`MainWindowKeyViewLoopTests` 通过；MacBook 测 UIKitCore 两次 → 拖滑块中位不高于基线（12.0–13.1 ms），其他滚法不变差；Tab 顺序的目视在 C1
   - 证据：MacBook 无人值守两轮：拖滑块中位 11.2–12.4 ms、p95 21.5–22.9 ms、每段丢 9–18 帧（基线 12.0–13.1 / 22.7–24.1 / 13–16）；匀速、快速与滚轮各段不丢帧。

3. **对象行 cell 手算布局** —— 改动地图第 7–9 行（cell 的布局部分）
   - 依赖：无
   - 行为（`RuntimeObjectCellLayoutTests`）：`icons sit leading and vertically centred, the title right after them`；`tags sit trailing and the title takes the width between`；`parts of fractional widths still start on whole points`；`a row too narrow for its title leaves the title no width rather than a negative one`；`a subtitle stacks under the title two points apart, the pair centred`；`the insets move every part in from the edges`；`the height is the tallest part, or the minimum height when that is more, between the insets`；`a line's height does not depend on the font's weight`；`the line height is what a single-line label gives the same font`
   - 验收：`swift test --filter RuntimeObjectCellLayoutTests` 全过；App 编译通过；帧数据与步骤 4 一起在 C1 量（两步同一提交，单项的收益见前期调研的小实验）；外观与行高的目视在 C1
   - 证据：`swift test --filter RuntimeObjectCellLayoutTests` 退出码 0，9 个测试全过（自审后补了字重、小数宽度取整两条，改了最小高度一条；后两条在改前的代码上红）；Tuist 工程编整个 App 退出码 0。

4. **cell 不经 Rx 订阅外观** —— 改动地图第 9–17 行（cell 的绑定部分与 AppCore、测试）
   - 依赖：无
   - 行为（`RuntimeObjectCellAppearanceObserverTests`、`SidebarFilterRelayMaterializationTests`）：`the observer hears each appearance it is told of`；`a cell that stops observing after another took the row over leaves the newer cell observing`；`a cell that stops observing hears nothing more`；`an observer whose cell is gone is not called`；`an object row tells its cell of a change, and of nothing when its appearance stays the same`；`text and scope filtering over an object tree observe no row`；`binding a cell observes only the bound row`；`a filter's change to a row reaches the cell showing it, and an unchanged row tells nothing`。标签点击送到列表的 ViewModel 这一段在 App target，没有测试能链接到，在 C1 目视
   - 验收：`swift test --filter "RuntimeObjectCellAppearanceObserverTests|SidebarFilterRelayMaterializationTests"` 全过；`SidebarOutlinePerformanceTests` 编译通过（它默认不跑：要 `RUNTIME_VIEWER_MEASURE_SIDEBAR_OUTLINE`，且会开窗口）；App 编译通过；过滤高亮与标签 popover 的目视在 C1
   - 证据：RuntimeViewerAppCoreTests 全套 1,293 个测试里 7 处失败，其中 5 处是并发整套时的已知偶发（单独重跑全过），2 处是新写的用例本身（已改正）；改正后 `--filter "SidebarFilterRelayMaterializationTests|CrossPlatformSourceGuardTests|RuntimeObjectCellAppearanceObserverTests|SidebarCellAppearanceTests|SidebarFilterPerformanceBaselineTests|ContentImageViewModelTests|ReportSharedByEngineTests|SidebarImageListLoadWaitTests|BackgroundWorkProcessActivityTests"` 退出码 0，9 组 41 个测试全过；Tuist 工程编整个 App 退出码 0。

C1. **检查点：三项合起来的拖滑块** —— 依赖：步骤 2、3、4
   - 验收：MacBook 上把改前（只有测帧工具的 `a81074b5`）与改后两个构建复制到各自目录，在同一时段交替各测 UIKitCore 三轮、libdispatch 一轮 → 改后拖滑块中位不高于 9.5 ms、每段丢帧不多于 6、卡顿率不高于 25 ms/s，且每一对都比同时段的改前好；匀速、快速与滚轮各段不比改前差。要你看（在你那台 Debug 版里）：
     - 拖一个上万行列表（如 UIKitCore）的滑块，手感接近一百行的列表；可用 Debug ▸ Record Sidebar Frames for 10 Seconds 记一段
     - 侧边栏的行与改前看起来一样：图标、长标题的截断、Local / Private 标签靠右
     - Inspector 的 Class、Protocol、Relationships、Swift Specialization 四页与特化类型选择器，行高与对齐不变
     - 在侧边栏过滤，命中的字仍高亮；点行上的 Private 标签仍弹出它的 popover
     - 在主窗口按 Tab、Shift-Tab，焦点在侧边栏列表、过滤框、内容区之间按位置顺序移动
   - 证据：MacBook 上 `ab.sh a81074b5 e5ab45ee`（两个构建各复制一份，交替测）。改后两轮拖滑块中位 7.5–8.1 ms、p95 12.4–14.3 ms、每段丢 0–1 帧、卡顿率 0–4 ms/s，同时段的改前 11.5–13.2 / 22–25 / 11–31 / 46–129；匀速、快速与滚轮各段不比改前差；libdispatch 拖滑块中位 11.4 → 9.6 ms，都不丢帧。改后第 1 轮与改前第 2 轮撞上那台机器负载陡增（7–13，连匀速滚动都丢帧），不计。目视各项待你看。

5. **文档** —— 改动地图第 18–20 行
   - 依赖：步骤 2、3、4
   - 行为：`AGENTS.md` 写明对象行不用 `@RxObserved`、主窗口的 `autorecalculatesKeyViewLoop` 不能关、怎么量列表滚动；索引登记本提案、后续项表两行指向本提案
   - 验收：只有文档 → 审阅 diff
   - 证据：`RuntimeViewerUsingAppKit/AGENTS.md` 改了 *Tables and Outlines* 第 5 条、*Cell ViewModels*、行标签一节与生命周期控制器清单，加了 *Measuring a List's Scrolling*；`Documentations/README.md` 与 `Evolutions/README.md` 登记本提案，后者的后续项表两行指向本提案；两轮自审记在 `Documentations/KnownIssues/2026-12-18-sidebar-scrolling-new-row-cost-review-findings.md`。用户手册不涉及（Debug 菜单不进 Wiki）。

## 实测结果

- **最终验证**：`swift test` 跑 RuntimeViewerAppCoreTests 全套（1,293 个，整套并发时有 5 处已知偶发超时，单独重跑全过）与 AppUITests 里不开窗口的布局、帧统计两组，退出码 0；Tuist 工程编整个 App 通过；MacBook 上的原生 Debug 工作区编译通过。会开窗口的 AppUITests 没在用户正在用的 Ultra 上跑。
- **拖滑块的帧**（MacBook Pro M2 Pro、macOS 27.2.1、60 Hz 屏幕共享显示器、Debug 版；改前是只有测帧工具的构建，与改后交替在同一时段测；每段 4 秒）：

  | | 忙碌中位 | p95 | 超预算帧 | 丢帧 | 卡顿率 |
  |---|---|---|---|---|---|
  | UIKitCore 8,551 行，改前 | 11.5–13.2 ms | 22.0–25.2 ms | 28–47 | 11–31 | 46–129 ms/s |
  | UIKitCore 8,551 行，改后 | 7.5–8.1 ms | 12.4–14.3 ms | 1–4 | 0–1 | 0–4 ms/s |
  | libdispatch 78 行，改前 | 11.3–11.4 ms | 13.2–13.6 ms | 0–1 | 0 | 0 |
  | libdispatch 78 行，改后 | 9.6 ms | 10.8–11.1 ms | 0–1 | 0 | 0 |

- **各步单独的效果**：第 2 步单独测时拖滑块中位 11.2–12.4 ms、丢 9–18 帧（基线 12.0–13.1 / 13–16）；第 3、4 步同一提交，单项收益见前期调研的小实验。
- **与预期不符**：三项合起来比小实验里「四项全开」还好（小实验丢 2–6 帧，这里 0–1）。正式实现与实验版的差别（标签不再放在 stack view 里、行高在应用外观时算好）可能是原因，没有单独量过。没做 Release 版的测量。
- **没做的验证**：界面的目视（行的外观、Inspector 四页与类型选择器、过滤高亮、标签 popover、Tab 顺序）——MacBook 锁屏截不了图，留给用户看；触控板手势只能用 Record Sidebar Frames 亲手记录。

## 后续项

- **绘制文字和图标仍是大头**：三项全开后，拖滑块时主线程忙碌部分约四成在 `-[NSViewBackingLayer display]`，丢帧没有归零（每段 2–6 帧）。下一步可以试图层的异步绘制或自绘文字，改动面大，单独立项。
- **触控板手势的度量**：合成事件推不动列表，目前只能由用户亲手记录；若以后要无人值守地量，需要找到能驱动 `NSScrollView` 手势路径的办法。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-18 | Created as Draft | 用户报侧边栏上万行滚动掉帧；用户的 Time Profiler 录制定位到拖滚动条滑块时每帧换整屏新行 |
| 2026-12-18 | 定下范围 | 用户选了 cell 手算布局、自动重算焦点顺序、绑定去 Rx 与按需提示四项，并要求先测出能变红的基线再写提案 |
| 2026-12-18 | 可选工序 | 用了带验收、做小实验；没用独立方案对比（轻量档） |
| 2026-12-18 | 不做按需提示 | 小实验里去掉全部提示文字测不出收益，从方案里拿掉，列入非目标 |
| 2026-12-18 | 不量触控板手势 | 合成的手势事件三种投递方式都推不动列表，测帧工具只保留匀速、拖滑块与滚轮 |
| 2026-12-18 | Accepted → In Progress | 用户批准，开始实现；可选工序：带验收照提案跑，在当前会话里实现（没用每步 subagent） |
| 2026-12-18 | 行高改为量出来 | 由字体度量算的公式在 10、11 pt 上比 `Label` 少 1 pt，改为用模板 `Label` 按字体量一次并缓存 |
| 2026-12-18 | 标题占满剩余宽度 | 为省掉量文字，标题的 frame 占满图标与标签之间的宽度；画出来一样，提示文字的感应区随之覆盖标题右侧空白 |
| 2026-12-18 | 步骤 3、4 同一提交 | 两步都改 `RuntimeObjectCellView.swift`，拆开提交要部分暂存；各自的收益已由小实验分别量过 |
| 2026-12-18 | 第 1 轮自审 | 8 条发现，修 7 条（含补 `MainWindowKeyViewLoopTests`），标签点击链路因 App 没有测试目标不修，记进 `Documentations/KnownIssues/2026-12-18-sidebar-scrolling-new-row-cost-review-findings.md` |
| 2026-12-18 | 第 2 轮自审 | 3 条一般、5 条建议全部处理：各步的「要你看」收进 C1、行为名对齐实际测试名、补证据；最小高度恢复为管内边距以内的内容；cell 改用 `hierarchy {}`；补字重与行高的测试；日志分类挪到文件末尾；生命周期清单补上测帧控制器 |
| 2026-12-18 | 第 3 轮自审 | 3 条全修：步骤 1 的行为名对齐实际测试名；起点与标题宽度取整到点（宽度带小数的标签原先会落在半点上）；AGENTS.md 里 Inspector 的页数 |
| 2026-12-18 | C1 改为交替对比 | 第一次测 C1 时那台机器中途变吵（连 libdispatch 的匀速滚动都翻倍），改为改前改后两个构建在同一时段交替测 |
| 2026-12-18 | 新文件按平台门控 | `CrossPlatformSourceGuardTests` 报 RuntimeViewerUI 的新文件在 iOS 一族构建里导入 AppKit，照同目录写法包上 `#if canImport(AppKit) && !targetEnvironment(macCatalyst)` |
| 2026-12-18 | 实现完成 | 待用户看过 C1 的目视项后收尾；文档已同批更新（`RuntimeViewerUsingAppKit/AGENTS.md`、两份索引、自审记录），用户手册不涉及；配套文档与术语表留到收尾时判断 |
| 2026-12-19 | Implemented | 用户看过后收尾，取号 0136 并合进 `next`。不另写使用指南或实现说明：对象行 cell 的约定与测帧工具的用法已写进 `RuntimeViewerUsingAppKit/AGENTS.md`，实现细节在本提案的详细设计里；没有新术语（测帧工具、卡顿率是描述性的说法，不是项目自造的名字），术语表不变。两条后续项登记进提案索引的「暂缓的后续项」，0123 拆出的 cell 布局重写一行删去、滚动与展开采样一行只留展开 |
