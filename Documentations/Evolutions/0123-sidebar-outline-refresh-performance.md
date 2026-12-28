# 0123 - 侧边栏刷新与过滤提速：刷新时复用 cell、批量展开、去掉多余的刷新

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-07
- **最后更新**: 2026-12-08
- **所属愿景**: 无
- **关联提案**: 无
- **实现分支 / PR**: `feature/sidebar-outline-performance`
- **配套文档**: 无 —— 契约写在 `RuntimeViewerUsingAppKit/AGENTS.md` 的 *Tables and Outlines*，来龙去脉写在 `StatefulOutlineView` 的文档注释与本提案（见决策日志 2026-12-08）
- **网页版**: 同目录同名的 `.html`

## 摘要

侧边栏对象列表在行数多时，过滤框每按一键要 48–195 ms，清空过滤要 93–149 ms，远超一帧（120 Hz 下 8.3 ms）。实测查明三处原因，这份提案逐一修掉，全部在 RuntimeViewer 自己的代码里，不改 RxAppKit：

1. `StatefulOutlineView` 每次 `reloadData()` 都把屏幕上约 37 个 cell 丢掉重建，每个新 cell 还要布局 4–5 次。改为刷新前把可见 cell 收起来，刷新后优先发回给新行。
2. 过滤时展开全部行、过滤结束恢复展开、启动时恢复自动保存的展开，都是逐个 `expandItem`，每次都重建一遍行表。改为在一次 `beginUpdates`/`endUpdates` 里批量展开。
3. 分组的对象列表在过滤后会被 VC 再整表刷新一次，而分组适配器已经刷过了。改为只在不分组的列表上做这次刷新。

另外把本分支上的侧边栏基准测试（`SidebarOutlinePerformanceTests`，默认关闭）留在仓库里，作为验收和日后防退化的度量。

## 动机

用户报告：侧边栏行数多时，滚动、在过滤框里打字、展开折叠都会掉帧，希望优化 RxAppKit 的 table / outline。

为了找原因，在 `RuntimeViewerAppUITests` 里建了一个离屏基准测试，照侧边栏对象列表的结构搭建（`StatefulOutlineView`、RxAppKit 的分组适配器、真实的 `SidebarRuntimeObjectCellViewModel`、照搬 `RuntimeObjectCellView` 的 cell、AppKitPlus `NSIcon` 画的图标），在 2 千行和 2 万行上分别计时。每一步都以一轮布局加绘制收尾，所以测到的就是一帧里要消化的工作量。在 MacBook Pro（M2 Pro）上以 release 编译运行（`swift test -c release -Xswiftc -enable-testing`），单位 ms：

| 场景 | 2 千行 | 2 万行 |
|---|---|---|
| 慢速滚动（每帧 40 pt） | 0.25 | 0.25 |
| 快速滑动（每帧一屏）/ 拖滚动条跳转 | 5.3 / 4.3 | 3.7 / 4.9 |
| 展开 / 折叠一个嵌套类型 | 0.9 / 0.7 | 1.0 / 0.7 |
| 整表刷新（`reloadData` 加展开各组） | 48 | 64 |
| 过滤框每按一键（中位 / 最慢） | 48 / 90 | 74 / 195 |
| 清空过滤 | 93 | 149 |

结论：

- **超帧的是刷新和过滤**。滚动和展开在这套测试里都在预算内，用户感到的滚动、展开卡顿测试里复现不出来，不在本提案范围（见*非目标*）。
- **过滤一键的时间花在三处**（2 万行）：适配器的刷新加展开中位 19 ms、最坏 132 ms，随行数增长；VC 多做的那次刷新中位 8 ms、最坏 20 ms；刷新之后的布局和绘制固定约 39 ms，与行数无关。
- **那 39 ms 是 cell 重建造成的**：一次 `reloadData` 后屏幕上的 37 个 cell 全是新建的，共布局 148 次；滚动一屏时 40 个 cell 只新建 3 个，布局 49 次。
- **最坏的那 132 ms 是展开造成的**：过滤时第一次出现在结果里的父行（有嵌套类型的行）要逐个展开，每次展开都重建一遍行表。

什么时候会触发整表刷新：过滤框每次输入、清空过滤、改过滤范围、对象列表真的变了。索引批次在列表没变时不会触发（ViewModel 已经挡掉，见*前期调研*）。

## 前期调研

### 现状代码怎么走的

- 对象列表的 VC 在 `supportsSections` 为真时用 `rx.sections(source:)` 绑定分组数据（`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Sidebar/RuntimeObject/SidebarRuntimeObjectViewController.swift:243-252`）；对象列表页 `SidebarRuntimeObjectListViewController` 开着它，书签页不开（不分组）。
- RxAppKit 0.6.0 的分组适配器每收到一组 sections 就 `setSections` + `outlineView.reloadData()` + 逐组 `expandItem`，不做任何比较（`RxAppKit/Sources/RxAppKit/DataSources & Adapters/OutlineView/RxNSOutlineViewSectionedAdapter.swift:130-140`）。
- 同一个 VC 还订阅了 `output.didChangeFiltering`，收到就 `reloadData()`（`SidebarRuntimeObjectViewController.swift:273-277`）。它和分组适配器跟随同一个 `$filteredNodes`（`SidebarRuntimeObjectViewModel.swift`，`Output` 的 `runtimeObjectSections` 与 `didChangeFiltering`），所以分组列表过滤时每次都是两次 `reloadData()`。这次刷新在 2025-11 加入（`bd880222`），比分组功能（2026-06，`77e6f955`）早：不分组的 `rx.nodes(options: [])` 适配器在顶层没变时会跳过刷新，而过滤可能只改了某行的子项，所以需要 VC 补一次；分组以后这个前提就不成立了。图片列表 `SidebarRootViewController.swift:154` 的同名刷新服务于不分组的 `rx.nodes`，照旧需要。
- `StatefulOutlineView.reloadData()`（`RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/StatefulOutlineView.swift:326`）在过滤状态下调用 `expandItem(nil, expandChildren: true)`（:345）；过滤结束时 `restoreExpansionState()`（:139）先全部折叠，再逐行查找、逐个展开保存过的项；`restoreExpansionFromAutosave()`（:485）按保存的顺序逐个展开。
- ViewModel 在索引批次触发的重载里，列表没变就直接返回、不发新列表（`SidebarRuntimeObjectViewModel.swift:645`，`if keepsListOnScreen, reload.isListUnchanged { return }`）。
- UIFoundation 的 `box.makeView(ofClass:)` 先调表格自己的 `makeView(withIdentifier:owner:)` 取复用的 cell，取不到才新建（`UIFoundation/Sources/UIFoundationToolbox/AppKit/NSTableView+.swift:8`）。所以 `StatefulOutlineView` 重写这一个方法，就能把自己留着的 cell 交给所有经 `box.makeView(ofClass:)` 取 cell 的列表。
- 用 `StatefulOutlineView` 的列表：侧边栏图片列表和对象列表（含书签）、Find 结果、Report、批量导出的图片选择。Find 范围选择与起始页的表继承 `SingleColumnTableView`，不受影响。

### 验证过什么

基准测试在本分支的 `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/SidebarOutlinePerformanceTests.swift`，设 `RUNTIME_VIEWER_MEASURE_SIDEBAR_OUTLINE=1` 才运行。以下数字都来自 MacBook Pro（M2 Pro、macOS 27.2、Xcode 27.2），release 编译，测量时机器上没有别的构建。

- **RxAppKit 不是瓶颈**：同样的列表改用手写的数据源和 delegate（不经 RxAppKit 的适配器和代理），滚动、展开几乎不变，刷新与过滤只快 5–13%。
- **浮动组头和行高估算都不是原因**：关掉 `floatsGroupRows`、打开行高估算，各项数字不变。
- **cell 里的 toolTip、Rx 绑定、富文本标题、图标几乎不花时间**：逐项去掉，刷新和滚动的时间都不变。只有布局方式有影响：同样的内容改成在 `layout()` 里按 frame 摆放（去掉嵌套栈视图），2 千行的刷新从 48 ms 降到 25 ms。这一项本提案不做（见*非目标*）。
- **被证伪的早期结论**：前两轮测量得出「cell 每行约 0.4 ms、快速滑动每帧 16 ms 超帧」，后来查明是测量手法的问题——测试进程里没用 `withDependencies` 覆盖的 `@Dependency(\.runtimeObjectIconRendering)` 每解析一次约 0.2 ms，而且它的测试值是空白图片。基准测试现在为每个用例显式装上 App 用的 `NSIconRuntimeObjectIconRenderer`。
- **刷新会重建全部可见 cell**：计数显示一次 `reloadData`（不论经适配器还是直接调用）新建 37 个 cell、布局 148 次；过滤结束恢复展开时新建 74 个、布局 222 次。
- **小实验：换一种刷新方式能不能保住现有 cell** —— 做法：手写数据源上分别用四种方式应用同一串过滤结果（保留 60%、20%、5%、1%，再放宽回 100%），数新建的 cell 并计时；结论：只有「刷新前收起可见 cell、刷新时先发回」有效；证据：`swift test -c release -Xswiftc -enable-testing --filter "SidebarOutlinePerformanceTests/spikeKeepingCells"` →
  - `reloadData`：每次新建 37 个，2 千行中位 46 ms、2 万行中位 48 ms；
  - `reloadItem(nil, reloadChildren: true)`：与 `reloadData` 相同，每次新建 37 个；
  - 按差异增删行（DifferenceKit `StagedChangeset`，在各组下 `removeItems` / `insertItems`）：缩小结果时不新建 cell、2 千行约 10 ms，但放宽结果要插入成千上万行，2 万行用了 59–323 ms，比整表刷新还慢；
  - 刷新前用 `enumerateAvailableRowViews` 收起可见 cell、刷新时先发回：新建 0 个，每个 cell 的布局从 4 次降到 2 次，2 千行中位 46 → 24 ms，2 万行中位 48 → 25 ms。
  分支 `spike/sidebar-outline-performance-cell-reuse`（本地，未推送）。
- **小实验：展开怎样才快** —— 做法：2 万行里有 540 个带嵌套类型的行，比较几种展开方式；结论：逐个展开每次都重建行表，包进一次 `beginUpdates`/`endUpdates` 后快 9 倍，`reloadData` 本身会记住已展开的行；证据：`--filter "SidebarOutlinePerformanceTests/spikeExpandingEveryRow"` →
  - 逐个展开 540 行 85 ms（2 千行 54 行 7.1 ms）；`expandItem(nil, expandChildren: true)` 90 ms；
  - 同样 540 行包进一次 `beginUpdates`/`endUpdates`：9.8 ms（2 千行 0.83 ms）；
  - 全部已展开时再 `expandItem(nil, expandChildren: true)`：0.12 ms；
  - 带着 540 个已展开行 `reloadData`：16.75 ms，之后 540 行仍是展开的（不带时 15.2 ms）。
  分支同上。
- **推测**（实现时由验收确认）：把单个 `expandItem(nil, expandChildren: true)` 调用包进 `beginUpdates`/`endUpdates` 也会同样变快。小实验只测了逐个展开时的包裹效果；不成立就改为先收集待展开的项再逐个展开（见*详细设计*）。

## 提议方案

三处修改，都在 RuntimeViewer 里。

1. **刷新时复用屏幕上的 cell**（`StatefulOutlineView`）。`reloadData()` 调用 `super` 之前，用 `enumerateAvailableRowViews` 把各行的 cell 按 `identifier` 收进一个池，同时从原来的行上取下；重写 `makeView(withIdentifier:owner:)`，池里有同 `identifier` 的 cell 就先发回（发回前调用 `prepareForReuse()`），没有再交给 `super`；下一次绘制结束时（`viewWillDraw()` 调用 `super` 之后）把没发出去的 cell 清掉。所有经 `box.makeView(ofClass:)` 取 cell 的列表都自动受益，cell 本身不用改——它们滚动时本来就在被复用，`bind(to:)` 会重置上一行的绑定。
2. **展开合并进一次批量更新**（`StatefulOutlineView`）。新增一个私有方法，在一次 `beginUpdates`/`endUpdates` 里执行一组展开；过滤时的展开全部、过滤结束的恢复、自动保存的恢复都改用它。恢复展开的两处改为按层进行：每一轮在一次批量更新里展开当前已有行的待展开项，展开出新行后再进下一轮，轮数等于树的深度。过滤结束时不再先全部折叠：只折叠过滤展开、用户原本没展开的行，原本展开的行（侧边栏里的各个分组）保持不动。
3. **分组列表不再多刷一次**（`SidebarRuntimeObjectViewController`）。只在 `supportsSections` 为假时订阅 `didChangeFiltering`；分组列表由分组适配器负责刷新。

基准测试 `SidebarOutlinePerformanceTests` 留在仓库，默认关闭；它的「过滤一键」用例改为照修改后的 VC 只刷新一次，另留一个两次刷新的对照。

预期（按小实验估算，以验收为准）：2 万行时过滤每按一键中位从 74 ms 降到 35 ms 左右、最坏从 195 ms 降到 60 ms 以内，清空过滤从 149 ms 降到 60 ms 以内。仍会超出一帧；还不够时，下一步是重写 cell 布局（另开提案）。

### 非目标

- **不重写 `RuntimeObjectCellView` 的布局**。实测去掉嵌套栈视图能把刷新再减一半，但它被侧边栏、Inspector 的四个页面和特化类型选择器共用，又在 App target 里、包级测试碰不到；用户决定等本提案落地、再测一次之后另议。
- **不改 RxAppKit**。它的适配器和代理只占 5–13%；分组适配器每次刷新后逐组 `expandItem` 的那几次调用，因为各组在刷新后本来就保持展开，几乎不花时间。
- **不改成按差异增删行**。小实验显示放宽过滤结果时比整表刷新更慢。
- **不处理用户感到的滚动、展开卡顿**。这套测试里滚动每帧 0.25–5 ms、展开约 1 ms，没能复现；要先在真 App 里采样找原因，另行处理。
- **不改图片列表**（`SidebarRootViewController`）的过滤刷新：它用不分组的 `rx.nodes`，VC 那次刷新是必需的。它照样从第 1、2 项受益。
- **不把 cell 复用搬进 UIFoundation**。用户决定先只放在 RV 的 `StatefulOutlineView`；以后要让别的 App 受益，再往上游搬。
- **不改过滤管线本身**（ViewModel 在主线程外算匹配、回到主线程应用结果的那部分）。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/StatefulOutlineViewCellReuseTests.swift` · `StatefulOutlineViewCellReuseTests` | 新增 | 刷新复用可见 cell 的行为测试：不新建 cell、内容是新行的、每行只有一个 cell、没发出去的被清掉、别的 identifier 不会被发错、滚动复用照旧 | 修复先有能变红的测试 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/StatefulOutlineView.swift` · `StatefulOutlineView` | 修改 | `reloadData()` 先收起可见 cell；重写 `makeView(withIdentifier:owner:)` 先发回收起的 cell；重写 `viewWillDraw()` 清掉没发出去的；文档注释说明为什么不能删 | 刷新不再重建全部可见 cell | 1 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/StatefulOutlineViewFilteringTests.swift` · `StatefulOutlineViewFilteringTests` | 新增 | 过滤时刷新展开每一行；过滤结束恢复展开（含嵌套项）与选中；自动保存的恢复展开嵌套项 | 批量展开改的是这三条路径，现有测试没覆盖 | 2 |
| `StatefulOutlineView.swift` · `StatefulOutlineView` | 修改 | 新增私有方法在一次 `beginUpdates`/`endUpdates` 里展开；`reloadData()` 的过滤分支、`restoreExpansionState()`、`restoreExpansionFromAutosave()` 改用它，后两处按层进行 | 逐个展开每次重建行表，2 万行最坏 132 ms | 2 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Sidebar/RuntimeObject/SidebarRuntimeObjectViewController.swift` · `setupBindings(for:)` | 修改 | 只在 `!supportsSections` 时订阅 `didChangeFiltering` 并 `reloadData()`；注释说明分组适配器每次都会刷新 | 分组列表过滤时少一次整表刷新 | 3 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/SectionedOutlineReloadContractTests.swift` · `SectionedOutlineReloadContractTests` | 新增 | 钉住 RxAppKit 分组适配器对「只有行内子项变了」的列表也会刷新 | 第 3 步让分组列表只靠适配器刷新，靠的就是这一点；VC 本身包级测试够不到（自审 SO.3） | 3 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/SidebarOutlinePerformanceTests.swift` · `SidebarOutlinePerformanceTests` | 修改 | 「过滤一键」照修改后的 VC 只刷新一次，留一个两次刷新的对照；文档注释写明怎么运行、为什么要覆盖图标依赖 | 留作验收与防退化的度量 | 3 |
| `RuntimeViewerPackages/Sources/AGENTS.md` | 修改 | 「Several types in `RuntimeViewerUI/` carry behaviour that looks removable」一句加上 `StatefulOutlineView` 的 cell 复用重写 | 防止以后被当成多余代码删掉 | 4 |
| `RuntimeViewerUsingAppKit/AGENTS.md` | 修改 | *Tables and Outlines*：`StatefulOutlineView` 刷新时复用可见 cell，cell 的 `bind(to:)` 必须重置上一行的全部状态；分组列表不要在适配器之外再刷新 | 新写的列表和 cell 要守这条契约 | 4 |
| `RuntimeViewerPackages/Tests/AGENTS.md` | 修改 | 侧边栏基准测试的开关与运行方式；在测试里计时要用 `withDependencies` 覆盖热路径上的依赖 | 下一个测性能的人不再踩同一个坑 | 4 |
| `Documentations/Evolutions/0123-sidebar-outline-refresh-performance.md` / `.html` | 新增 | 本提案与网页版 | 提案制 | — |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记本提案 | 索引 | — |
| `Documentations/KnownIssues/2026-12-07-sidebar-outline-refresh-review-findings.md`、`Documentations/KnownIssues/README.md` | 新增 / 修改 | 自审的发现与裁决 | 已裁决清单 | — |

## 架构图

改了什么（一次过滤按键的调用链，修改前 → 修改后）：

```text
SidebarRuntimeObjectViewModel.$filteredNodes
 ├─> RxNSOutlineViewSectionedAdapter.outlineView(_:observedEvent:)
 │     └─ StatefulOutlineView.reloadData()
 │          + keepCellViewsOnScreen()                 // identifier -> [NSView], taken off their rows
 │          ├─ NSOutlineView.reloadData()
 │          ├─ expandItem(nil, expandChildren: true)  // filtering
 │          + └─ inside performInOneRowUpdate { }   // beginUpdates / endUpdates
 ├─> SidebarRuntimeObjectViewController  didChangeFiltering
 -     └─ StatefulOutlineView.reloadData()            // sections: removed; flat bookmark list: kept
 └─ next layout and display
      ├─ outlineView(_:viewFor:item:) -> cell provider -> box.makeView(ofClass:)
      │     └─ StatefulOutlineView.makeView(withIdentifier:owner:)
      +           ├─ kept cell with this identifier? prepareForReuse(), hand it out
      │           └─ else super (AppKit's queue, then a new cell)
      + └─ StatefulOutlineView.viewWillDraw()  // after super: drop the kept cells not handed out
```

过滤结束时的恢复（修改前 → 修改后）：

```text
StatefulOutlineView.reloadData()  [pendingRestore]
 └─ restoreExpansionState()
 -    ├─ collapseItem(nil, collapseChildren: true)        // every row, the sections included
 -    ├─ walk rows; expandItem(saved) one at a time       // one row-table rebuild each
 +    ├─ performInOneRowUpdate {
 +    │    collapseItem(each topmost expanded row not saved, collapseChildren: true)
 +    │  }                                                 // saved rows stay expanded
 +    ├─ expandLevelByLevel(saved rows not expanded):  one performInOneRowUpdate per tree level
      └─ restoreSelectedItem()
```

## 详细设计

### 刷新时复用可见 cell

```swift
open class StatefulOutlineView: OutlineView {
    /// The cell views on screen when the last reload started, by identifier, taken off their rows
    /// and handed out again before AppKit makes new ones. Dropped once the next display is over.
    private var cellViewsKeptAcrossReload: [NSUserInterfaceItemIdentifier: [NSView]] = [:]

    open override func reloadData() {
        guard !isReloadingData else { return }
        isReloadingData = true
        defer { isReloadingData = false }

        let selectedItemBeforeReload = …  // unchanged
        keepCellViewsOnScreen()
        dataStructureVersion &+= 1
        super.reloadData()
        …  // filtering branches, see below
    }

    open override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        if let keptCellView = cellViewsKeptAcrossReload[identifier]?.popLast() {
            keptCellView.prepareForReuse()
            return keptCellView
        }
        return super.makeView(withIdentifier: identifier, owner: owner)
    }

    open override func viewWillDraw() {
        super.viewWillDraw()
        cellViewsKeptAcrossReload.removeAll()
    }

    private func keepCellViewsOnScreen() {
        enumerateAvailableRowViews { rowView, _ in
            for columnIndex in 0 ..< rowView.numberOfColumns {
                guard let cellView = rowView.view(atColumn: columnIndex) as? NSView,
                      let identifier = cellView.identifier
                else { continue }
                cellView.removeFromSuperview()
                cellViewsKeptAcrossReload[identifier, default: []].append(cellView)
            }
        }
    }
}
```

- **为什么从行上取下**：被丢弃的行视图可能进入 AppKit 自己的行视图复用池；cell 留在旧行上，旧行再被用时就可能出现一行两个 cell。取下后池里的 cell 是游离的，没发出去的直接释放。
- **为什么在 `viewWillDraw()` 之后清池**：`reloadData()` 本身不建 cell，cell 是在随后的布局或绘制里经 `outlineView(_:viewFor:item:)` 要的。清在 `viewWillDraw()` 调用 `super` 之后，不论 AppKit 在布局还是在绘制前建行，都已经用完了池。列表没有绘制（隐藏或不在窗口里）时，池留到它下一次绘制，最多是它屏幕上曾有的那些 cell。
- **只按 `identifier` 发**：没有 `identifier` 的 cell 不收；不同 `identifier` 的 cell 绝不混发。UIFoundation 的 `box.makeView(ofClass:)` 按类名设 `identifier`，与 AppKit 的复用规则一致。
- **重入与连续刷新**：`reloadData()` 已有 `isReloadingData` 防重入。下一次绘制之前又刷新时，新收的 cell 追加进池、不替换原有的：同一轮里连着两次刷新（书签列表在适配器之后还会因 `didChangeFiltering` 再刷一次）时第二次收不到 cell（旧行已不在），替换就会丢掉第一次收的那批。`twoReloadsBeforeTheNextLayoutStillHandTheCellsBack` 钉住这一点。
- **选中项保持**：`preservesSelectedItemAcrossReloads` 的逻辑不变，复用的是 cell，不是行。

### 批量展开

```swift
extension StatefulOutlineView {
    /// Runs `changes` — expansions and collapses — as one update of the row table. Outside an
    /// update every `expandItem` rebuilds the rows below the item: 540 expansions in a 20,000-row
    /// list took 85 ms one by one and 9.8 ms inside one update.
    private func performInOneRowUpdate(_ changes: () -> Void) {
        beginUpdates()
        changes()
        endUpdates()
    }

    /// Expands `items` parents first, one update per level of the tree: an item can only be
    /// expanded once it has a row, which a nested item gets when its parent expands.
    private func expandLevelByLevel(_ items: Set<AnyHashable>) {
        var itemsLeftToExpand = items
        while !itemsLeftToExpand.isEmpty {
            let itemsWithRows = (0 ..< numberOfRows).compactMap { item(atRow: $0) as? AnyHashable }
                .filter { itemsLeftToExpand.contains($0) }
            guard !itemsWithRows.isEmpty else { break }
            performInOneRowUpdate {
                for item in itemsWithRows {
                    expandItem(item)
                }
            }
            itemsLeftToExpand.subtract(itemsWithRows)
        }
    }
}
```

- `reloadData()` 的 `.filtering` 分支：`performInOneRowUpdate { expandItem(nil, expandChildren: true) }`。验收证实单个调用包进去同样变快（2 万行「适配器刷新加展开」最坏从 132 ms 降到 33 ms），所以没有改成先收集再按层展开。
- `restoreExpansionState()`：先沿行表找出「展开着、却不在保存集合里」的最上层的行（它下面的行跳过），在一次 `performInOneRowUpdate` 里各自 `collapseItem(_:collapseChildren: true)`；保存过、仍展开着的行不动；再把保存过、还没展开的行交给 `expandLevelByLevel`。保存集合对祖先是封闭的——`saveExpansionState()` 读的是行表，而一项只有在它上面的行都展开时才有行；`saveSelectedItemDuringFiltering()` 补上选中行的祖先——所以要折叠的行下面不会有要保持展开的行。最初实现成「全部折叠，再按层展开保存过的行」，清空过滤在 2 万行时仍要 63 ms（每个分组都被折叠又展开，行表建了两遍），检查点 C1 没过，改成现在这样后 52 ms。
- `restoreExpansionFromAutosave()`：把解析出的项（能转成 `AnyHashable` 的）交给 `expandLevelByLevel`；`isApplyingExpansionAutosave` 照旧包住整个过程。转不成 `AnyHashable` 的项照旧逐个展开。

### 分组列表不再多刷一次

```swift
// SidebarRuntimeObjectViewController.setupBindings(for:)
// The sections adapter reloads on every list it gets. The flat list's adapter skips a list
// whose top level did not change — filtering may have changed a row's children only — so only
// the flat list needs this reload.
if !supportsSections {
    output.didChangeFiltering.emitOnNext { [weak self] in
        guard let self else { return }
        imageLoadedView.outlineView.reloadData()
    }
    .disposed(by: rx.disposeBag)
}
```

## 替代方案考量

- **优化 RxAppKit 的适配器和代理**：用户最初的设想。实测去掉 RxAppKit 只快 5–13%，不是瓶颈。
- **关掉浮动组头、打开行高估算**：数字不变；行高估算还会让行叠在一起（`Documentations/ResolvedIssues/2026-09-27-sidebar-rows-drawn-over-each-other.md`）。
- **`reloadItem(nil, reloadChildren: true)` 代替 `reloadData()`**：同样重建全部可见 cell，时间也相同。
- **按差异增删行**（在 RxAppKit 的分组适配器里用 DifferenceKit 的 `StagedChangeset`）：缩小结果时能保住 cell，放宽时插入上万行，2 万行最慢 323 ms。还要处理行内子项被过滤的情况（cell ViewModel 的子项在原对象里变化，差分看不到）。否。
- **重写 `RuntimeObjectCellView` 的布局**：去掉嵌套栈视图，不复用时 2 千行刷新 48 → 25 ms。与复用的收益有重叠、改动面大、没有测试保护；用户决定本提案不做，落地后再测。
- **把 cell 复用放进 UIFoundation 的表格基类**：所有用 UIFoundation 的 App 受益，但要在 UIFoundation 另写提案、发新版再抬版本；用户决定先放在 RV。
- **图标预先画成位图**：与 `NSIcon` 现画的时间相同，图标不是瓶颈。

## 影响

### 用户可见变化

没有界面、交互或菜单的变化。侧边栏对象列表在过滤框输入、清空过滤、改过滤范围时更快；图片列表、Find、Report 等用 `StatefulOutlineView` 的列表在整表刷新时也更快。展开状态、选中项与现在一致。

### 可发现性

不需要：这是性能改进，没有新功能。

### 数据与配置兼容

不涉及。自动保存的展开状态（`NSOutlineView Items …` 键）格式不变，只是恢复时改为按层批量展开。

### 平台与最低版本

只涉及 macOS 的 AppKit 代码。`beginUpdates`/`endUpdates`、`enumerateAvailableRowViews`、`makeView(withIdentifier:owner:)`、`prepareForReuse()` 在 macOS 15（App 的最低版本）上都可用。iOS、visionOS 不用 `StatefulOutlineView`，不受影响。

### 发布

不需要新的权限、entitlement 或隐私清单条目；不影响公证与 Sparkle 更新。

## 落地步骤

1. **刷新时复用屏幕上的 cell**（已完成）—— 改动地图第 1、2 行
   - 依赖：无
   - 行为：
     - `reloadDataHandsTheCellsOnScreenToTheReloadedRows`
     - `aReusedCellShowsTheRowItWasHandedTo`
     - `aReusedCellIsPreparedForReuseFirst`
     - `aReloadLeavesOneCellPerRow`（刷新后 200 行与 5 行两种：每行恰好一个 cell，没发出去的不留在列表里）
     - `aCellIsNeverHandedOutUnderAnotherIdentifier`
     - `scrollingStillReusesCellsAsBefore`
     - `twoReloadsBeforeTheNextLayoutStillHandTheCellsBack`（自审 SO.2 后加：同一轮里连着两次刷新，cell 照样全部复用）
     - `reloadsThatReuseRowViewsLeaveEveryRowItsOwnCell`（自审 SO.10 后加：带 identifier、会被 AppKit 复用的行视图，连刷几次后每行仍是自己的 cell）
   - 验收：先跑新测试看它在改动前失败，再跑 `StatefulOutlineView` 的全部测试（`--filter StatefulOutlineView`）全绿；然后在 MacBook 上跑基准测试 `cells built per operation` 与 `loading the list and reloading it` → 「reload through the adapter」一行 `new cells 0`，`reload | sidebar | rows 20000` 中位不高于 45 ms（基线 64 ms）
   - 证据：MacBook Pro（M2 Pro），`swift test -c release -Xswiftc -enable-testing`。改动前 `--filter StatefulOutlineViewCellReuseTests` 退出码 1，只有 `a reload hands the cells on screen to the reloaded rows` 失败（`createdCellCount == 0` 与 `isSubset(of:)` 两处）。改动后 `--filter "StatefulOutlineView|ReportOutlineBindingTests|FindResultsOutlineTests|SidebarSelectionAcrossEngineReloadTests"` 退出码 0，7 个 suite、26 个测试全过。基准测试退出码 0：`cells built | reload through the adapter | rows 20000 | cells 37 | new cells 0 | cell layout passes 74`（改动前 `new cells 37`、`148`），`filter cleared` 也是 `new cells 0`；`reload | sidebar | rows 20000 | median 41.72 ms`（基线 64.49），`rows 2000` 23.54 ms（基线 47.55）。

2. **展开合并进一次批量更新**（已完成）—— 改动地图第 3、4 行
   - 依赖：无
   - 行为：
     - `aReloadWhileFilteringExpandsEveryRow`
     - `endingFilteringRestoresTheRowsExpandedBeforeIt`
     - `endingFilteringRestoresNestedExpandedRows`
     - `endingFilteringRestoresTheSelection`
     - `endingFilteringCollapsesTheRowsUnderARowCollapsedWhileFilteringThatComesBackExpanded`、`endingFilteringCollapsesTheRowsUnderARowCollapsedWhileFilteringThatStaysCollapsed`（自审 SO.5 后加：过滤中手动折叠的行，下面的行在过滤结束后照旧是折叠的）
     - `restoringFromAutosaveExpandsNestedItems`（自审 SO.4 后加上「子在前」的持久化顺序）
   - 验收：新测试先在改动前跑一遍（行为测试应当已经是绿的，用来保证改动不破坏现有行为），改动后仍全绿，`StatefulOutlineViewAutosaveTests` 照旧全绿；基准测试 `typing in the filter field` → `filter keystroke | sidebar | rows 20000` 最慢不高于 110 ms（基线 195 ms）。（原先还要求 `filter cleared | sidebar | rows 20000` 不高于 80 ms；这一步的基准测试里仍带着第 3 步才去掉的那次二次刷新，所以这一项移到 C1 判断，见决策日志。）
   - 证据：MacBook Pro（M2 Pro），release。改动前 `--filter "StatefulOutlineViewFiltering|StatefulOutlineViewAutosave"` 退出码 0，2 个 suite、10 个测试全过（新测试在改动前就是绿的）；改动后 `--filter "StatefulOutlineView|ReportOutlineBindingTests|FindResultsOutlineTests|SidebarSelectionAcrossEngineReloadTests"` 退出码 0，8 个 suite、31 个测试全过。基准测试退出码 0（此时仍带二次刷新）：`filter keystroke | sidebar | rows 20000 | median 43.25 ms | p90 71.19 ms`（基线 74.31 / 195.02），其中 `filter keystroke part: adapter reload and expansion | rows 20000` 最慢 33.25 ms（之前 132.34）；`filter cleared | sidebar | rows 20000` 94.18 ms（基线 149.26），2 千行 46.57 ms（基线 92.91）；展开、折叠一个嵌套类型照旧约 0.9 / 0.7 ms。

3. **分组列表不再多刷一次，基准测试照新行为改**（已完成）—— 改动地图第 5、6、7 行
   - 依赖：无
   - 行为：
     - 分组的对象列表每收到一个过滤结果只整表刷新一次（VC 在 App target 里，包级测试够不到，由目视验收）
     - 书签列表（不分组）过滤后照旧由 VC 刷新
     - `sectionsAdapterReloadsAListChangedOnlyUnderARow`（自审 SO.3 后加：分组适配器对只改了行内子项的列表也刷新，这是分组列表不再由 VC 刷新的前提）
     - `sectionsAdapterReloadsThroughReloadData`（自审 SO.7 后加：分组适配器经 `reloadData()` 刷新，过滤时的全部展开只在那里发生）
     - 基准测试的「过滤一键」照修改后的行为只刷新一次，并留一个两次刷新的对照
   - 验收：在 Ultra 上编译 App（`RuntimeViewer macOS`）通过；基准测试全部用例通过。要你看：在一个大镜像（例如 SwiftUI）的对象列表里输入、删除过滤词，结果、展开和选中与改动前一致；在书签页过滤，子项被过滤掉的行照样刷新
   - 证据：Ultra 上 `./TuistScript.sh install` 与 `warm` 退出码 0，`QUEUED_BUILD_NO_SLOT=1 queued-build xcodebuild build -workspace RuntimeViewer-Tuist.xcworkspace -scheme "RuntimeViewer macOS" -configuration Debug … CODE_SIGNING_ALLOWED=NO` 退出码 0，`** BUILD SUCCEEDED ** [498.644 sec]`。MacBook 上完整的基准测试（`--filter SidebarOutlinePerformanceTests`，release）退出码 0，7 个测试全过：`filter keystroke | sidebar | rows 20000 | median 29.17 ms | p90 39.00 ms`，对照 `filter keystroke, with a second reload` 42.97 / 67.68 ms。两项目视交给了用户，用户随后要求正式收尾。

C1. **检查点：过滤一键的总耗时**（已通过，中间修了一次）—— 依赖：步骤 1、2、3
   - 验收：在 MacBook 上完整跑一遍基准测试 → `filter keystroke | sidebar | rows 20000` 中位不高于 40 ms、最慢不高于 60 ms（基线 74 / 195 ms）；`filter cleared | sidebar | rows 20000` 不高于 60 ms（基线 149 ms）；滚动与展开各项不比基线差
   - 证据：第一次（第 3 步之后）完整基准退出码 0，`filter keystroke | sidebar | rows 20000 | median 29.17 ms | p90 39.00 ms` 达标，`filter cleared | sidebar | rows 20000 | median 62.57 ms` 未达标。修复：`restoreExpansionState()` 改为只折叠过滤展开的行（见详细设计），行为测试 `--filter "StatefulOutlineView|ReportOutlineBindingTests|FindResultsOutlineTests|SidebarSelectionAcrossEngineReloadTests"` 退出码 0、8 个 suite 31 个测试全过。重跑完整基准退出码 0、7 个测试全过：`filter keystroke | sidebar | rows 20000 | median 28.91 ms | p90 38.34 ms`（基线 74.31 / 195.02）；`filter cleared | sidebar | rows 20000 | median 51.84 ms`（基线 149.26），2 千行 24.22 ms（基线 92.91）；2 千行每按一键 22.30 ms（基线 47.55），清空过滤建的 cell 从 74 个降到 37 个；`reload | sidebar | rows 20000` 40.40 ms（基线 64.49）；滚动 `scroll 40 pt, middle` 0.26 ms、`scroll a page, middle` 3.90 ms、`scroll jump` 4.94 ms（基线 0.25 / 3.74 / 4.91），`expand, first Swift section` 0.94 ms（基线 0.95），都与基线持平。

4. **文档**（已完成）—— 改动地图第 8、9、10 行
   - 依赖：步骤 1、2、3
   - 行为：三份 `AGENTS.md` 写明 `StatefulOutlineView` 复用 cell 的契约、分组列表不要在适配器之外刷新、在测试里计时要覆盖依赖
   - 验收：只有文档 → 审阅 diff
   - 证据：只有文档。`git diff --stat`：`RuntimeViewerPackages/Sources/AGENTS.md` +3 −1（looks-removable 清单加上 cell 复用与批量展开）、`RuntimeViewerPackages/Tests/AGENTS.md` +8（计时测试覆盖依赖、两套计时测试的开关与 release 编译）、`RuntimeViewerUsingAppKit/AGENTS.md` +12 −4（分组列表不在适配器之外再刷新；`StatefulOutlineView` 刷新时也复用 cell，`bind(to:)` 要设全上一行设过的状态；*Diagnosing UI Flicker* 里「两个 override」改为指向完整清单）。用户手册（Wiki）不涉及：没有用户可见的界面变化。

**收尾时必须判断两件事**（判断结果写进决策日志）：要不要配套专题文章；有没有引入新术语。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-07 | Created as Draft | 用户报告侧边栏在行数多时掉帧，希望优化 RxAppKit 的 table / outline。基准测试显示滚动和展开在预算内，超帧的是整表刷新与过滤；用户决定先修刷新与过滤。 |
| 2026-12-07 | 可选工序 | 用了带验收、做小实验，没用独立方案对比。 |
| 2026-12-07 | 小实验结论 | 「刷新前收起可见 cell、刷新时先发回」与「展开包进一次批量更新」成立；`reloadItem(nil, reloadChildren: true)` 与按差异增删行不采用。 |
| 2026-12-07 | 范围 | 用户决定 cell 布局重写不放进本提案，落地后再测；cell 复用只放在 RV 的 `StatefulOutlineView`，不搬进 UIFoundation。 |
| 2026-12-07 | Accepted | 用户批准，开始实现。功能分支先并入最新的 `next`（函数清单与注解反汇编那批提交）。 |
| 2026-12-07 | 实现方式 | 带验收；在当前会话里实现，没有每步交给 subagent。 |
| 2026-12-07 | 第 1 步行为清单 | 「没发出去的 cell 在下一次绘制后释放」改为观察列表里留下的 cell：刷新到 5 行后，列表里的 cell 数等于屏幕上的行数（`aReloadLeavesOneCellPerRow` 的第二种参数）；释放与否取决于 AppKit 是否还持有被丢弃的行视图，测不准。另加 `aReusedCellIsPreparedForReuseFirst`，与 AppKit 自己的复用队列一致。 |
| 2026-12-07 | 第 2 步验收 | 清空过滤在 2 万行时 94 ms，没到第 2 步写的 80 ms；这次测量仍带着 VC 的二次刷新（清空过滤时还会让刚恢复展开的行表再建一遍），它由第 3 步去掉，所以这一项改到检查点 C1 判断；C1 仍不达标就查清空过滤剩下的开销（全部折叠再按层展开，要把整张行表走三遍）。过滤一键最慢 71 ms，达标。 |
| 2026-12-07 | 第 3 步验收 | App 照项目的做法用 Tuist workspace 编 `Debug` 验证能编过（`Debug-arm64e` 只用于 `RunScript.sh` 运行，要另 warm 一套缓存），没编原生工程的 `Debug-arm64e`。 |
| 2026-12-07 | C1 未过，修复 | 清空过滤 62.57 ms，超过 60 ms。原因是恢复展开先把每一行（包括各个分组）折叠、再展开保存过的行，行表建了两遍。改为只折叠过滤展开、用户原本没展开的最上层的行，保存过的行不动；重跑 51.84 ms，C1 全部达标。私有方法定名 `performInOneRowUpdate(_:)`（提案原写 `performExpansionsInOneUpdate`），因为折叠也经它。 |
| 2026-12-07 | 实现完成，自审第 1 轮 | 四个落地步骤与 C1 完成。第 1 轮独立审查 4 条（1 一般、3 建议），全部修掉，记进 [已裁决清单](../KnownIssues/2026-12-07-sidebar-outline-refresh-review-findings.md)（SO.1–SO.4）。完整包级测试（`RuntimeViewerAppCoreTests` 与 `RuntimeViewerAppUITests`，debug）356 个里 2 个红：`TitleActivityIndicatorTests` 的悬停那条在基线上必红；`ContentImageViewModelTests:35` 是满载偶发，单独重跑全过。 |
| 2026-12-07 | 自审第 2 轮 | 4 条：SO.5（过滤中手动折叠的行，下面的行在恢复后会意外展开）写成两条测试，在当前代码上就通过，判为误报，测试留作护栏；SO.6、SO.8 是提案文字与网页版数字，已改；SO.7 加了契约测试，钉住分组适配器经 `reloadData()` 刷新。这一轮没有改产品代码。 |
| 2026-12-07 | 自审第 3 轮，结束 | 结论 clean，上一轮的处理全部确认。两条建议：SO.9 改正受影响列表的名单；SO.10（带 identifier 的行视图被复用时可能留下空行）写成测试 `reloadsThatReuseRowViewsLeaveEveryRowItsOwnCell`，两种行视图都通过，判为疑似误报。这两处没有第四轮复审。自审共三轮、10 条发现：7 条已修，3 条误报或疑似误报（测试留作护栏）。 |
| 2026-12-07 | 实现完成，待用户看过后收尾 | 文档：三份 `AGENTS.md` 已随实现更新；用户手册（Wiki）不涉及，没有界面变化；新术语没有。要不要另写实现说明（`StatefulOutlineView` 的 cell 复用与批量展开的来龙去脉，现在写在代码注释与本提案里）留到正式收尾判断。还差第 3 步的两项目视。 |
| 2026-12-08 | Implemented | 用户要求正式收尾，落地为 0123 并合进 `next`。合并后 `next` 只多了 README 截图与 Wiki 的文档提交，沿用 2026-12-07 的验证结果（完整包级测试在第 1 轮修复后跑过，之后只加了测试，加的测试都跑过并通过）。不配使用指南与实现说明：调用方要守的契约（cell 的 `bind(to:)` 要设全上一行设过的状态、分组列表不在适配器之外再刷新）已写进 `RuntimeViewerUsingAppKit/AGENTS.md`，「为什么不走更简单的路」在 `StatefulOutlineView` 的文档注释与本提案的替代方案里，另写一份只会复述。没有新术语。两项没做的事记进提案索引的「暂缓的后续项」：真 App 里的滚动、展开卡顿采样，`RuntimeObjectCellView` 的布局重写。 |
