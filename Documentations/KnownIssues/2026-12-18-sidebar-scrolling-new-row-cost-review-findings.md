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

## 第二轮

第一部分结论 issues：没有严重级，3 条一般级、5 条建议。复核：SS.1、SS.3、SS.5–SS.8 确认修好；SS.4 的拒绝成立，但替代的目视验收要有人接住（见 SS.9）；SS.2 只修了一半（步骤 5 的证据仍空着，C1 的文字没改），在这一轮一并补上。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| SS.9 | 步骤 2、3、4 的「要你看」与截图对比写着「留给 C1」，C1 的验收却只有拖滑块的手感一项，这些目视从计划里丢了 | Minor | 能：读提案的落地步骤 | 已修：C1 的验收列出全部目视项（滑块手感、行的外观、Inspector 四页与类型选择器、过滤高亮与标签 popover、Tab 顺序），各步改为指向 C1 | — |
| SS.10 | 步骤 5 的证据仍是「实现时填」 | Minor | 能：读提案 | 已修：补上 | — |
| SS.11 | 步骤 3、4 的验收与证据对不上：步骤 4 要求 `SidebarOutlinePerformanceTests` 全过而证据没跑它；步骤 3 的帧数门槛没对本实现测；行为清单里的名字大多不是实际测试名 | Minor | 能：逐条核对 | 已修：行为清单改为实际测试名；`SidebarOutlinePerformanceTests` 默认不跑且开窗口，验收改为编译通过；两步同一提交，帧数据合在 C1 量 | — |
| SS.12 | `RuntimeObjectCellView.setup()` 逐个 `addSubview`，不合 `RuntimeViewerUsingAppKit/AGENTS.md`「Subviews go in with the `hierarchy {}` result builder, NOT `addSubview`」 | Suggestion | 能：读代码 | 已修：`setup()` 与运行时补加的标签按钮都改用 `hierarchy {}`（UIFoundation 的 `hierarchy` 只是逐个加子视图，不碰 `translatesAutoresizingMaskIntoConstraints`） | — |
| SS.13 | `minimumHeight` 的含义变了：原来是内边距以内的内容至少这么高，手算布局里成了整个 cell 至少这么高，与提案「含义不变」不符 | Suggestion | 能：上下内边距非零又给了最小高度时行矮 top+bottom；现有唯一的调用方（Inspector Class 页）上下内边距为 0，所以看不出 | 已修：`height(for:)` 把最小高度放回内边距以内。回归测试 `the height is the tallest part, or the minimum height when that is more, between the insets`（内边距 2 / 3、最小 24 → 29），旧公式下红 | — |
| SS.14 | cell 按标题第一个字符的字体量行高，而过滤命中的部分是 semibold；若同字号不同字重的行高不同，过滤时标题会跳 | Suggestion | 推测：缺字重之间的实测 | 已修（核实并钉住）：新测试 `a line's height does not depend on the font's weight` 在 10–14 pt 上核对 regular、medium、semibold、bold 的行高相同，通过；注释改为说明这一点 | 改了列表的字体样式时 |
| SS.15 | 测帧控制器文件里 `private extension LogCategory` 后面还跟着 `extension DependencyValues`，不合根 `AGENTS.md`「declare it in a `private extension LogCategory` at the end of the file」 | Suggestion | 能：读文件 | 已修：挪到文件末尾 | — |
| SS.16 | 生命周期控制器清单没提 Debug 菜单新加的两项，也没收 `SidebarScrollingBenchmarkController` | Suggestion | 能：读 `RuntimeViewerUsingAppKit/AGENTS.md` 那一节 | 已修：两处都补上 | — |

## 第三轮（最后一轮）

第一部分结论 issues：没有严重级，1 条一般级、2 条建议。复核：SS.2 的剩余部分与 SS.9–SS.16 全部确认修好。这一轮的三条修了，没有下一轮再看过。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| SS.17 | 落地步骤 1 的行为清单里两个名字不是实际测试名，第五个测试没列 | Minor | 能：对照 `FrameTimingSummaryTests.swift` | 已修（未复审）：改为五个实际测试名 | — |
| SS.18 | `RuntimeObjectCellLayout` 的注释与提案说起点取整到点，代码只取整了 y；宽度带小数的标签会落在半点上 | Suggestion | 能：标签宽 30.4 时标签与标题的 x 带小数 | 已修（未复审）：所有起点与标题宽度取整。回归测试 `parts of fractional widths still start on whole points`，改前红 | — |
| SS.19 | `RuntimeViewerUsingAppKit/AGENTS.md` 把用这种行的 Inspector 页说成三个，实际是四个页面、三个 view model | Suggestion | 能：读该段 | 已修（未复审）：写明四个页面、三个 view model | — |

