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

## 第二轮

复核：SO.1、SO.3、SO.4 确认修好；SO.2 的三处里还差提案正文一句，单列为 SO.6 后修掉。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| SO.5 | 新的 `restoreExpansionState()` 只沿行表找要折叠的行：过滤中用户手动折叠一行 A，A 下面被过滤展开的 B 若在内部仍记着展开，恢复后 A 再展开时 B 会意外地展开着出现（旧算法先全部折叠，会把它清掉） | False positive | 构造不出：两种情形（A 过滤前展开、过滤后重新展开；A 过滤前折叠、之后由用户展开）都写成测试 `endingFilteringCollapsesTheRowsUnderARowCollapsedWhileFilteringThatComesBackExpanded` 与 `…ThatStaysCollapsed`，在当前代码上通过：恢复之前的那次 `reloadData()` 里，AppKit 不保留被折叠的行下面那些行的展开状态 | **误报**。两条测试留作护栏 | 恢复展开不再紧跟在 `reloadData()` 之后，或 AppKit 改为在刷新时保留折叠行下面的展开状态时，这两条测试会变红 |
| SO.6 | 提案正文仍写 `saveExpansionState()`「只读屏幕上的行」 | Minor | 是文字问题 | 已修：改为「读的是行表，一项只有在它上面的行都展开时才有行」 | — |
| SO.7 | 契约测试只断言行数，没钉住分组适配器调用的是 `reloadData()`：过滤时的全部展开只在 `StatefulOutlineView.reloadData()` 里发生，分组列表又没有 VC 的二次刷新兜底 | Minor | 适配器现在无条件 `reloadData()`，缺的是对以后变化的防护 | 已修：新加 `sectionsAdapterReloadsThroughReloadData`，过滤中发一个新列表，断言其中有子行的行展开着 | — |
| SO.8 | 网页版的 C1 结果写着「2 千行每按一键 22.30 ms」，提案 .md 没有这个数字 | Minor | 是两份文档不一致 | 已修：.md 的 C1 证据补上这个数字 | — |

## 第三轮

结论 clean；复核：SO.5 的拒绝成立，SO.6–SO.8 确认修好。两条建议在这一轮处理，没有第四轮复审。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| SO.9 | 提案「用 `StatefulOutlineView` 的列表」多列了 Find 范围选择与起始页，它们的表继承 `SingleColumnTableView` | Minor | 是文字问题（`FindScopeChooserViewController.swift:205`、`ContentPlaceholderViewController.swift:501`、`:855`） | 已修：名单改正，并写明那两处不受影响 | — |
| SO.10 | 「每行只有一个 cell」只在 AppKit 默认行视图上测过；App 的行视图带 identifier、会进 AppKit 的复用池，被复用的旧行视图若还引用着搬走的 cell，装新 cell 时可能把它摘掉，留下空行 | False positive | 构造不出：新测试 `reloadsThatReuseRowViewsLeaveEveryRowItsOwnCell` 用默认行视图与带 identifier 的自定义行视图各连刷 5 次（200、120、200、7、200 行），每一行都恰好一个、内容正确的 cell，列表里的 cell 数等于屏幕上的行数 | **疑似误报**，测试留作护栏 | 测试变红，或 App 里出现刷新后的空行时 |

审查者另外提到已裁决的 PR88.9（展开状态合并持久化在窗口期被打断时静默丢弃，备注「随下一轮 outline 工作拾起」）。它在 `next` 上就有，这条分支没有碰持久化的合并与窗口期，不在本提案范围，留待以后的 outline 工作。
