# 2026-12-25 Filter Scope 全局设定的自审

来由：提案 [`draft-filter-scope-global`](../Evolutions/draft-filter-scope-global.md) 实现完成后，对 `feature/filter-scope-global` 相对 `next`（`0ac46068`）的全部改动做独立审查：每轮新开一个只读审查者，第 2 轮起先盲审全量 diff、交回后再复核上一轮。每条都按四问核实。除另外注明的以外，涉及的代码都由本分支引入，`next` 基线上没有，此前也没有针对它们的修复。

**约定**：ID 为 `FSG.<N>`，括号内是审查报告的编号 `R<轮>-<序号>`。修掉一条时在这里注明修复与回归测试名，条目不删。

## 第一轮

结论 `issues`：0 条严重、1 条一般、5 条建议。第 2 轮复核：6 条全部「已修好」。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| FSG.1 (`R1-1`) | 迁移测试把混着字符串与字典的字面量直接传给 `Any?` 参数，编译器要求标注类型，整个测试 target 编不过 | 一般 | 推测，没有单独编过修前的写法 | 已修：参数改为 `[String: Any]?`，内层字面量标注类型 |
| FSG.2 (`R1-2`) | 镜像没有的语言分组被覆盖时，弹窗里没有它的行，只能用 Revert All 还原。全局只列 Swift、在只有 Swift 的镜像里去掉 Swift 组就会造出这种覆盖 | 建议 | 能：按那个步骤操作 | 已修：显示哪些行由 ViewModel 决定，这种分组显示被覆盖的种类。回归测试 `SidebarRuntimeObjectScopeViewModelTests.overriddenGroupKeepsItsRow` |
| FSG.3 (`R1-3`) | `RuntimeViewerUsingAppKit/AGENTS.md` 说关弹窗要用 `.closePopover()`，而侧栏弹窗用 `.presentOnRoot(…, mode: .asPopover(…))` 弹出，要用 `.dismiss()` 关 | 建议 | 能：读规则与协调器 | 已修：规则按弹出方式区分。规则原文基线上就有，本分支第一次用到另一种关法 |
| FSG.4 (`R1-4`) | 迁移标记存在 user defaults 里，而 Debug 与 Debug-arm64e 共用一份设置、各有各的 user defaults：后跑的那个再迁移一次，把用户删掉的覆盖带回来 | 建议 | 能 | 已修：标记改存 `FilterScopeSettings.hasMigratedLegacyScopes`。回归测试 `LegacyFilterScopesMigrationTests.secondBuildOnTheSameSettingsDoesNotMigrateAgain` |
| FSG.5 (`R1-5`) | `isFiltering` 与 `RecentRuntimeImages` 的注释过时 | 建议 | 能：读代码 | 已修 |
| FSG.6 (`R1-6`) | 提案网页版的改动地图比原文少一行 | 建议 | 能：对照两份 | 已修 |

## 第二轮

第一部分（盲审）结论 `issues`：0 条严重、1 条一般、4 条建议。第 3 轮复核：5 条全部「已修好」。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| FSG.7 (`R2-1`) | `RuntimeObject.Properties.Flag` 的注释仍指向 `RuntimeObjectScope` 搬走前的模块 | 一般 | 能：读代码 | 已修 |
| FSG.8 (`R2-2`) | 弹窗里语言分组的复选框按镜像有的种类显示状态，点击却按整组判断：看得见的都没列出、看不见的还有列出的，第一次点它不起作用 | 建议 | 能。`next` 上也有，要先在同一镜像里逐个去掉种类；有了全局 Scope 后弹窗一打开就可能是这样 | 已修：`toggleGroup(_:showing:)` 按看得见的种类判断方向。回归测试 `SidebarRuntimeObjectScopeViewModelTests.tickingAGroupListsItsShownKinds` |
| FSG.9 (`R2-3`) | 用户手册对弹窗显示哪些种类的说法比实现宽 | 建议 | 能：读该页 | 已修 |
| FSG.10 (`R2-4`) | 弹窗里一处注释写着旧方法名 | 建议 | 能：读代码 | 已修 |
| FSG.11 (`R2-5`) | 迁移日志把没有产生覆盖的条目也计入 | 建议 | 能：旧文件里放一条空 Scope | 已修：按覆盖条数的差值计 |

## 第三轮

第一部分（盲审）结论 `issues`：0 条严重、1 条一般、1 条建议。按规则不再开第 4 轮，这两条的修复没有再经审查。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| FSG.12 (`R3-1`) | 弹窗里单个种类那一行没设横向 hugging，宽度不确定，还原按钮可能被推到行尾，不在标题旁边 | 一般 | 推测：没有在屏幕上看过；`ImageGenerationOptionsViewController` 的同形行为此专门设过 | 已修：同样设为 `.defaultHigh`。App 目标没有测试，靠看界面确认 |
| FSG.13 (`R3-2`) | 提案的改动地图漏了 `RuntimeViewerUsingAppKit/AGENTS.md` | 建议 | 能：对照 diff | 已修 |

## 用户看界面时发现

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| FSG.14 | 弹窗最后一行（Revert All、Global Scope…）上下空出一大截：弹窗的高度按全部属性行算，这个镜像没有的两行藏起来后没有变矮。展开再折叠种类分组、按下 Resume 也一样收不回来 | 一般 | 能：用同结构的视图控制器单独复现。设过 `preferredContentSize` 之后，AppKit 在控制器的视图上留着同样大小的约束（优先级 501），再量 `view.fittingSize` 只会变大、不会变小。`next` 上也有，那时没有按钮行，多出的高度不显眼 | 已修：改量内容本身，`NSView.box.fittingSize(insetBy:)`（RuntimeViewerUI）。回归测试 `FittingSizeTests`。同类两处一并改：MCP 状态弹窗（服务停下后收不回来）、私有声明弹窗。这次修复提交时没有编译，也没有跑过测试，由用户自己验证 |
