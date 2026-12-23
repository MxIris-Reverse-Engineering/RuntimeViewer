# 2026-12-23 换用 IDEKit 窗口外壳的自审

来由：提案 [`draft-idekit-window-shell`](../Evolutions/draft-idekit-window-shell.md) 实现完成后，对 `feature/idekit-window-shell` 相对 `next`（`48fa85d7`）的全部改动做独立审查：每轮新开一个只读审查者，第 2 轮起先盲审全量 diff、交回后再复核上一轮。每条发现照四问判断。

**约定**：ID 为 `IWS.<N>`，括号内是审查报告的编号 `R<轮>-<序号>`。修掉一条时在这里注明修复与回归测试名，条目不删。

## 第一轮

结论 `issues`：0 条严重、1 条一般、6 条建议。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| IWS.1 (`R1-1`) | 提案写「一份工作刚完成、下一份从头开始时进度环不再倒转」，库里的实现仍会转这一圈，只是晚 0.15 秒 | 一般 | 能：对照 `TitleActivityIndicatorView` 的 `setFractionCompleted` 与 `playRetraction` | 已修：提案改成实际行为。代码不改，库的行为是有意的 |
| IWS.2 (`R1-2`) | 提案漏了 macOS 15 切换条的一处变化：离开的标签恢复成普通图标，旧实现一直留着填充图标 | 建议 | 能：对照 `AreaSegmentedControl` 新旧实现 | 已修：补进差别表与用户可见变化 |
| IWS.3 (`R1-3`) | 查找框的最近查询菜单按下标取查询；菜单开着时列表换了内容，点到的是新列表同一下标的那条 | 建议 | 只在代码里核实。要在菜单开着时窗口换了引擎才会遇到 | 推迟：是 IDEKit 的写法，列进提案后续项，等它下一个版本改 |
| IWS.4 (`R1-4`) | 来源列表开着时依赖缓存变了，再点 Dependency Cache 看到的是打开那一刻的列表 | 建议 | 能：对照 `RuntimeSourcePopoverAdapter.prepareContent()`；关掉重开就对 | 不修：选中一项的效果不变，只有勾选可能过时；库的子页内容在打开时给定 |
| IWS.5 (`R1-5`) | `FindModePathControlAdapterTests` 只比较菜单标题，不再核对每项代表的选择 | 建议 | 能：节点标题对而选择配错时测试仍过 | 已修：`menusListTheOfferedChoices` 逐项触发并核对上报的选择 |
| IWS.6 (`R1-6`) | `RuntimeViewerPackages/Sources/AGENTS.md` 列出的界面库名单没有加 `IDEKit` | 建议 | 能：读该段 | 已修 |
| IWS.7 (`R1-7`) | 提案网页版没有随 `.md` 更新 | 建议 | 能：打开网页版 | 已修：交付时按最终提案重新生成 |
