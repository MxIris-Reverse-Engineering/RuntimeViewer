# 2026-12-18 侧边栏拖滚动条不再掉帧的自审

来由：提案 [`sidebar-scrolling-new-row-cost`](../Evolutions/draft-sidebar-scrolling-new-row-cost.md)
实现完成后，对 `feature/sidebar-scroll-performance` 相对 `next`（`2d2e80f0`，分支切出处）的全部改动做多轮独立审查：
每轮新开一个审查者，只给 diff 范围、提案、agent 指令文件与已裁决清单。每条发现按四问核实：能否复现、`next` 上有没有、
值不值得修、以前修过没有。涉及的代码与文档都是这条分支新写或新改的，所以「`next` 上有没有」一律是没有；此前没有针对这些问题的修复。

**约定**
- ID 为 `SS.<N>`。
- 修掉一条时在这里注明处理，条目不删。

## 第一轮

结论 issues：没有严重级，5 条一般级，3 条建议。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| SS.1 | 新提案没登记进 `Documentations/README.md` 提案一节的草案列表（改动地图第 19 行写了要登记） | Minor | 能：读 `Documentations/README.md` 第 69 行 | 已修：草案列表加上本提案 | — |
| SS.2 | 检查点 C1 与步骤 5 的证据、「实测结果」还没填 | Minor | 能：读提案落地步骤 | 已修：C1 改为在同一时段交替测改前改后两个构建后填写，步骤 5 与实测结果一并补上 | — |
| SS.3 | 步骤 2 的行为 `main window recalculates its key view loop on demand` 没有测试，删掉那一行不会有测试变红 | Minor | 能：删掉 `MainWindow.init()` 里的调用，全套测试照样通过 | 已修：`MainWindowKeyViewLoopTests` 读 App 源码（同 `AppTargetBoundaryTests` 的做法）核对 `init()` 调用了它、它打开了 `autorecalculatesKeyViewLoop`。变异检查：删掉调用后这条测试红，加回后绿 | — |
| SS.4 | 步骤 4 的行为 `a tag click reaches the list's view model with its row` 没有测试，标签按钮 → `tagClickHandler` → 列表 relay 这段链路没有覆盖 | Minor | 能：读测试，没有覆盖这段的用例 | 不修：`RuntimeObjectCellView` 与侧边栏的 cell 提供者都在 App target，按 `RuntimeViewerUsingAppKit/AGENTS.md`「views bound to RuntimeViewerAppCore's types」留在那里，App 没有测试目标，包测试链接不到它们；这一段由步骤 4 的「要你看：点行上的 Private 标签仍弹出它的 popover」验收。ViewModel 收到 `TagClick` 之后的处理有 `SidebarRuntimeObjectViewModelTests` | App 有了测试目标，或 cell 视图移进包里时 |
| SS.5 | `RuntimeObjectCellAppearanceObserverTests` 的替身在 `[weak self]` 之后用 `self?.`，不合根 `AGENTS.md`「Always use `guard let self else { return }` after `[weak self]`」 | Minor | 能：读该文件 | 已修：改为 `guard let self` | — |
| SS.6 | 性能基准里照搬的两个 cell 重绑时不先停止观察旧行，旧行的高亮一变就套到正显示新行的 cell 上 | Suggestion | 推测：只在 `RUNTIME_VIEWER_MEASURE_SIDEBAR_OUTLINE` 打开的基准里出现 | 已修：两个 cell 都记住当前行，重绑前 `stopObserving(by:)`，与 App 的 cell 一致 | — |
| SS.7 | 观察者闭包用 `MainActor.assumeIsolated`，若以后有路径在后台发布外观会直接 trap；原先的 `Driver` 会切回主线程 | Suggestion | 构造不出：现有发布点（过滤管线的 apply、`reloadData` 的主线程段、`applySpecializationAdded`）都在主线程 | 已修（文档）：`RuntimeObjectCellDisplayable` 与 `notify(_:)` 的文档注释写明必须在主线程发布，后台发布会在 cell 那里立即暴露 | 出现后台发布外观的路径时 |
| SS.8 | 测帧控制器的 `isRunning` 要到 `measure` 才置位，菜单检查与任务开始之间、无人值守测量等待列表的几十秒里，菜单还能再启动一次 | Suggestion | 能：无人值守测量等待期间点菜单 | 已修：两个入口在启动任务之前置位，结束时清除 | — |
