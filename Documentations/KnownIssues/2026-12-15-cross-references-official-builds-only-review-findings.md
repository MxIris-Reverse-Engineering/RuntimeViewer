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

## 第二轮

第一部分结论 issues：没有严重级，3 条一般级、4 条建议。复核：XO.1 的拒绝成立；XO.2、XO.3、XO.4 确认修好（XO.4 只对那四处成立，地图别的漏项单列为 XO.6）。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| XO.5 | CLI 指南说 RV 的 `functions` / `disassemble` 与 swift-disassembler 自带命令行「同一种」、它的 `--compact` 不能与 `--json` 同用；Core 的几处注释把文本说成 `swift-disassembler disassemble` 印的，与提案「与 swift-disassembler 命令行逐字相同没有实测，不写」矛盾 | Minor | 能：读指南与注释 | 已修：只说文本与名字出自 swift-disassembler 的注解反汇编（`FunctionDisassembly.annotatedText` 等），另找到 `RuntimeFunctionDisassembly.swift` 一处同类。文字修改，没有测试；排查命令 `rg -n "swift-disassembler (functions\|disassemble)\|swift-disassembler's (functions\|disassemble)"` 改后为空 | — |
| XO.6 | 第一轮修出的行为（Indexing 页脚、帮助与工具描述不提 `swift-section`）与新增、改动的文件没写进提案 | Minor | 能：提案里搜不到 | 已修：提议方案、改动地图、行为清单与决策日志补上 | — |
| XO.7 | `officialLockFilePinsSwiftDisassembler` 要求官方工作区与 Core 包级锁文件的 MachOSwiftSection 相同，而 `UpdatePackagesScript.sh` 只更新工作区锁文件，下次更新依赖就会红 | Minor | 能：把 Core 锁文件里 MachOSwiftSection 的 revision 改成别的值，旧断言在 Debug、Distribution 两个参数上失败 | 已修：只要求两个官方工作区锁文件钉着 swift-disassembler；同样的改动下新断言通过 | — |
| XO.8 | Wiki 引用的报错把 RuntimeViewer 写成 Runtime Viewer | Suggestion | 能：与 `RuntimeCrossReferenceError.swift` 对照 | 已修：逐字一致；指南与插件 skill 里的引用本来就一致 | — |
| XO.9 | 开源构建只是不列交叉引用模式的最近查询，这些条目仍占名额；在开源构建里清空最近查询会把官方构建记下的也删掉 | Suggestion | 能：同一个 bundle 标识的官方与自编构建共用一份 defaults | 不修：只有在同一台机器上用同一个 bundle 标识来回切换官方与自编构建的人（实际上只有维护者）会遇到，后果是少几条最近查询；清空本来就清全部 | 自编构建与官方构建改用同一个 bundle 标识发给用户时 |
| XO.10 | `officialBuildPackageTurnsTheTraitOn` 只检查开关包对 Core 打开了 trait，另外三个包没有测试守 | Suggestion | 能：删掉开关包里 MCP 那一行，原测试照样通过 | 已修：按四个包参数化；删掉 MCP 那一行时 `RuntimeViewerMCP` 用例失败，还原后四个都通过 | — |
| XO.11 | Troubleshooting 新增一节说自编版本「其余与发布版相同」，漏了 SourceEditor | Suggestion | 能：与 README 的 Building from Source 对照 | 已修：补上「也没有 SourceEditor，内容区用内置的文本视图」 | — |

## 第三轮（最后一轮）

第一部分结论 issues：没有严重级，3 条一般级、2 条建议。复核：XO.5–XO.8、XO.10、XO.11 确认修好，XO.9 的拒绝成立。这一轮的修复没有下一轮复审。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| XO.12 | Wiki 的 Troubleshooting 与 Settings Reference 说自编版本换成发布版后设置会带过去；但自编路径编的是 Debug 版，设置写在 `RuntimeViewer-Debug/settings.json`，发布版读 `RuntimeViewer/settings.json` | Minor | 能：读 `Settings.swift` 的 `#if DEBUG` 目录名 | 已修：改成与代码相符的说法（修了但没复审） | — |
| XO.13 | README 的 Building from Source 没提签名：签名设置是维护者的团队，贡献者照着编会在签名阶段失败 | Minor | 能：读 `Configurations/CodeSigning.xcconfig` | 已修：写明照 `Configurations/custom.xcconfig.example` 建 `custom.xcconfig`（修了但没复审） | — |
| XO.14 | `RunScript.sh` 把 `git ls-remote` 的任何失败都当成没有读权限，离线或 GitHub 故障时悄悄改编开源工作区；`UpdatePackagesScript.sh` 同样把连不上说成没权限 | Minor | 能：`env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.proxy GIT_CONFIG_VALUE_0=http://127.0.0.1:9 ./RunScript.sh --dry-run --no-launch` 改前回退到开源工作区 | 已修：两个脚本用同一个 `check_swift_disassembler_access` 区分认证失败与连不上；连不上时 RunScript 照官方工作区编并提示，UpdatePackages 说清是连不上；同一条命令改后不回退（修了但没复审，脚本没有测试框架，以 dry-run 命令为证） | — |
| XO.15 | 提案第 3 步行为清单写的测试名不存在 | Suggestion | 能：`rg` 找不到 | 已修：换成 `footerLeavesOutCrossReferencesWhenUnavailable` 等真实测试名（修了但没复审） | — |
| XO.16 | `MCPService.startTransport` 在给 `transport` 赋值之前多了一次 `await`，让被取消的旧启动任务能覆盖新任务的 `transport`，加宽了基线上已有的竞态窗口 | Suggestion | 推测：没有能稳定复现的时序 | 已修：改回基线的先赋值、再挂起的顺序，注明原因；没有复现测试；MCP 全量测试两种配置照旧全过（修了但没复审） | — |
