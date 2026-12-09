# 2026-12-09 侧栏镜像列表智能展开的自审

来由：提案 [`sidebar-smart-folder-expansion`](../Evolutions/draft-sidebar-smart-folder-expansion.md)
实现完成后，对 `feature/sidebar-smart-folder-expansion` 相对 `next`（`2e224106`，提交提案的那个提交）的全部改动做多轮独立审查：
每轮新开一个审查者，只给 diff 范围、提案、agent 指令文件与已裁决清单。每条发现按四问核实：能否复现、`next` 上有没有、
值不值得修、以前修过没有。涉及的代码与文档都是这条分支新写或新改的，所以「`next` 上有没有」一律是没有；
`git log` 查过，双击按深度展开来自 `80edfeac`（2026-05-23，没有提案），此前没有针对这些问题的修复。

**约定**
- ID 为 `SE.<N>`。
- 修掉一条时在这里注明处理，条目不删。

## 第一轮

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| SE.1 | 提案的网页版停在批准前的稿子：`expandItems(_:)` 仍是 `some Sequence<AnyHashable>`，第 3 步仍列不存在的测试 `generalSettingsPersistWithoutTheExpansionDepth`，没有完成标记、补的测试与新的决策日志 | Minor | 能：网页版里搜不到 `nestedBundleExpandsDownToItsOwnBinary`，却有代码里不存在的测试名。与 `SO.1` 同类 | 已修：按当前提案重新生成网页版 | — |
| SE.2 | `SidebarRootCellViewModel.smartExpansionItems` 写成 `public`，可 AppCore 之外没有调用方，App 层只经 `Output.toggleExpansion` 拿结果；根 `AGENTS.md` › Access Control 要求默认最小访问级别 | Minor | 能：`rg smartExpansionItems` 在 AppCore 与测试（`@testable import`）之外没有结果 | 已修：改成 internal | App 层或别的模块要直接调用它时 |
| SE.3 | 用户手册说双击文件夹后子项「each still collapsed」、bundle 里的嵌套 bundle「stay collapsed」；可之前展开过的行，AppKit 在收起父行时会记住它们的展开状态，再展开父行时它们仍是展开的 | Minor | 能按 AppKit 的行为构造：先展开 `LaunchServices.framework`，收起 `CoreServices.framework`，再双击它。代码只调 `collapseItem(_:)`，不递归收起 | 已修：手册改成双击「不会顺带展开」它们，不再保证它们收着 | — |
| SE.4 | 第 4 步标了完成，但「要不要配套专题文章」「有没有新术语」两项判断没写进决策日志，「配套文档」一栏还是「待定」 | Minor | 能：读提案原文 | 已修：决策日志补上两项判断，「配套文档」登记用户手册那一页 | — |
| SE.5 | 删掉排障条目「Double-Clicking a Folder Pauses the App」后，⌥-点击展开三角（AppKit 递归展开全部子孙，shared cache 根下一万多行）卡顿的情形就没有说明了，而手册正文现在教用户用 ⌥-点击 | Minor | 推测程度的卡顿：起因与原条目一样，是递归展开整棵树；⌥-点击会递归展开见 `StatefulOutlineViewAutosaveTests` 的说明。这个行为 `next` 上本来就有，不是本分支引入的 | 已修：条目改写成「Expanding a Folder Pauses the App」，起因写 ⌥-点击，解法写双击 | — |

## 第二轮

第一部分结论 clean，3 条建议。复核：SE.1、SE.2、SE.4、SE.5 确认修好；SE.3 的横向排查漏了两处，单列为 SE.6 后修掉。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| SE.6 | SE.3 的横向排查漏了两处，仍写嵌套 bundle「收着」：提案「详细设计」代码块里 `smartExpansionItems` 的注释（"which show collapsed"），与提案索引里本提案的摘要 | Minor | 能：读这两处原文 | 已修：两处改成「不顺带展开」，注释与源码一致 | — |
| SE.7 | `toggleExpansion` 不论这一行最后是收起还是展开，都先算一遍 `smartExpansionItems`；行已展开时这次计算白做，还可能为嵌套 bundle 建下一层 cell ViewModel | Minor | 能，结果正确，只多花时间 | **不修**：行已展开时，它下面的行在上次展开时就已建好 cell ViewModel，这次只是遍历一遍已有对象；嵌套 bundle 的下一层，大纲问它能不能展开时本来也要建。ViewModel 不知道视图里的展开状态，为省这一遍要把判断挪进视图层或多加一个输入，不值得 | 收起大 bundle 时出现可感知的停顿 |
| SE.8 | 测试名写着 "InOnePass"、注释承诺「每层一次行更新」，可测试只断言最终的展开状态；有人把 `expandItems(_:)` 改成逐行 `expandItem(_:)` 时测试照样全过 | Minor | 能：测试只看 `isItemExpanded` 与可见行 | 已修：测试用一个数 `beginUpdates()` 的 `StatefulOutlineView` 子类断言行更新次数（4 层 4 次、同层 1 次），测试改名为 `expandItemsExpandsNestedItemsInOneRowUpdatePerLevel`，另加 `expandItemsExpandsSiblingsInOneRowUpdate`；变异检查见提案决策日志 | AppKit 的 `expandItem(_:)` 自己开始调用 `beginUpdates()` 时，次数会变 |
| SE.9 | 提案「详细设计」里 `expandItems(_:)` 的注释仍写 "parents first"，实现与测试都改成了任何顺序都行；决策日志只记了签名变化 | Minor | 能：读提案原文 | 已修：注释与源码一致，决策日志写明顺序放宽 | — |
