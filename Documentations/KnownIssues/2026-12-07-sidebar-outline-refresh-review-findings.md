# 2026-12-07 侧边栏刷新与过滤提速的自审

来由：提案 [`draft-sidebar-outline-refresh-performance`](../Evolutions/draft-sidebar-outline-refresh-performance.md)
实现完成后，对 `feature/sidebar-outline-performance` 相对 `next`（`a2ab4d8ac0`）的全部改动做多轮独立审查：每轮新开一个
审查者，只给 diff 范围、提案、agent 指令文件与本清单。每条发现按四问核实：能否复现、`next` 上有没有、值不值得修、
以前修过没有。所有涉及的代码与文档都是这条分支新写的，所以「`next` 上有没有」一律是没有，「以前修过没有」一律是没修过
（`git log` 查过：`StatefulOutlineView` 的 cell 复用与批量展开、对象列表 VC 只在不分组时刷新，都是这条分支加的）。

**约定**
- ID 为 `SO.<N>`。
- 修掉一条时在这里注明处理，条目不删。

## 第一轮

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| SO.1 | 提案的网页版停在批准前的设计：方法名仍是 `performExpansionsInOneUpdate`，恢复展开仍写成「全部折叠再按层展开」（C1 测出 62.57 ms 后被否掉的算法），没有各步骤的证据与 C1 结果 | Minor | 能。网页版里 `performInOneRowUpdate` 出现 0 次，旧名 6 次 | 已修：按最终的提案重新生成网页版 | — |
| SO.2 | 三处说明与代码不符：`viewWillDraw()` 的注释与提案说没发出去的 cell「留到下一次刷新再换掉」，代码是追加；提案示例里的 `dropCellViewsKeptAcrossReload()` 在代码里不存在；`restoreExpansionState()` 的注释说 `saveExpansionState()`「只读屏幕上的行」，它读的是整张行表 | Minor | 是说明与代码不一致，不影响行为。追加才是对的：同一轮里连着两次刷新时第二次收不到 cell，替换会丢掉第一次收的那批 | 已修：注释与提案改成与代码一致；新加 `twoReloadsBeforeTheNextLayoutStillHandTheCellsBack` 钉住「追加不替换」 | — |
| SO.3 | 「分组列表每个过滤结果只整表刷新一次、书签列表照旧由 VC 刷新」没有自动化测试；VC 依赖分组适配器每收到一个列表都刷新，哪天适配器改成先比较再刷新，只改了行内子项的过滤结果会不再显示，而没有测试变红 | Minor | VC 在 App target 里，包级测试够不到；适配器的这条前提能在包里测 | 已修：新加 `SectionedOutlineReloadContractTests`，钉住分组适配器对「只有行内子项变了」的列表也会刷新（变异检查：去掉测试里的第二次发送，它就失败）；VC 本身仍靠目视验收（列在提案第 3 步） | RxAppKit 的分组适配器换了刷新方式时，这条测试变红，VC 要重新订阅 `didChangeFiltering` |
| SO.4 | `restoringFromAutosaveExpandsNestedItems` 只按「父在前」写入持久化数据，改动前的逐个展开也能通过，按层展开的能力没有覆盖 | Minor | 能：测试在改动前后都绿 | 已修：测试加上「子在前」的参数 | — |

审查者另外提到已裁决的 PR88.9（展开状态合并持久化在窗口期被打断时静默丢弃，备注「随下一轮 outline 工作拾起」）。它在 `next` 上就有，这条分支没有碰持久化的合并与窗口期，不在本提案范围，留待以后的 outline 工作。
