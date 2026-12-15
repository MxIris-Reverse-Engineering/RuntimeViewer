# 2026-12-15 交叉引用只进官方构建的自审

来由：提案 [`cross-references-official-builds-only`](../Evolutions/draft-cross-references-official-builds-only.md)
实现完成后，对 `feature/cross-references-official-builds-only` 相对 `next`（`8fae3c49`，提交提案的那个提交）的全部改动做多轮独立审查：
每轮新开一个审查者，只给 diff 范围、提案、agent 指令文件与已裁决清单。每条发现按四问核实：能否复现、`next` 上有没有、
值不值得修、以前修过没有。涉及的代码与文档都是这条分支新写或新改的，或者因这条分支前移依赖而过时，所以「`next` 上有没有」一律是没有；
此前没有针对这些问题的修复。

**约定**
- ID 为 `XO.<N>`。
- 修掉一条时在这里注明处理，条目不删。

## 第一轮

结论 issues：没有严重级，1 条一般级，3 条建议。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| XO.1 | Wiki 页与 CLI 插件 skill（含 `version` 1.7.0 → 1.8.0）的更新在单独的文档提交里，没有跟它们描述的行为变化（六个子命令隐藏、MCP 工具挪进扩展、设置组隐藏）同一个提交，不合根 `AGENTS.md`「updates that page in the same commit」「updates that skill in the same commit」 | Minor | 能：检出行为提交与文档提交之间的任一提交，开源构建的 CLI 已隐藏子命令，skill 仍是 1.7.0 | 不修：改写已推送的功能分支要强推，不在这次实现的授权内；功能分支以合并提交合进 `next`，两者在 `next` 的主线上同时到达。收尾时若改用 squash 合并，就完全符合 | 收尾方式定为逐个提交快进进 `next` 时 |
| XO.2 | CLI 的 `functions` / `disassemble` 帮助与 MCP 的 Functions、Disassemble 工具描述（含输出 schema）仍说输出与 `swift-section functions` / `swift-section disassemble [--compact]` 相同，而 `swift-section` 已没有这两个子命令 | Suggestion | 能：`runtime-viewer-cli disassemble --help`，或读 MCP `tools/list` | 已修：只描述输出本身；同类的文档注释与一个测试名一并改。回归测试 `HelpTextTests`（遍历全部子命令帮助，改前两种配置各红 2 处）、`MCPToolListTests.mcpToolListNamesNoSwiftSectionCommand`（改前官方配置红） | — |
| XO.3 | 开源构建里 Settings › Indexing 的说明仍提到 cross references | Suggestion | 能：开源构建打开 Settings › Indexing | 已修：说明文字按 `RuntimeCrossReferences.isAvailable` 给两种。回归测试 `IndexingSettingsFooterTests`（改前开源配置红 2 处） | — |
| XO.4 | 提案改动地图把 `RuntimeObjectAction`、`+SpanningCommands`、`DocumentState` 列为修改，实际都没改（它们读的 AppCore 值已经按可用性给空） | Suggestion | 能：`git diff` 里没有这几个文件 | 已修：改动地图改成实际做法 | — |

横向排查（XO.2、XO.3）：在 App、AppCore、AppUI、SettingsUI、CLI、MCP 与 iOS App 的源码里搜仍提到 `swift-section` 交叉引用子命令、或在开源构建里仍可见却提到交叉引用的文字。另找到 4 处文档注释与 1 个测试名，一并改了。`BackgroundWorkProcessActivity` 的 activity reason 提到 cross references，只出现在 `pmset -g assertions` 这类诊断输出里，不改。
