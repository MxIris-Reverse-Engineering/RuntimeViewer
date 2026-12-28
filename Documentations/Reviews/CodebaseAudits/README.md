# 代码库体检账本

由 `audit-codebase` 维护。每轮体检先读它决定范围，跑完再更新。

## 模块表

行数按 Swift / Objective-C 源码计（不含测试），取自最近一次体检的提交。「（改动集）」表示那一轮只审了该模块的改动部分，不算整块深审。2026-12-04 补进了首轮漏掉的四个小模块（`RuntimeViewerObjC` 等）。「2026-12-04（二）」是同日第二轮体检；它后面括号里写了文件名的，只深审了那些文件。

| 模块 | 路径 | 源码行数 | 最近深审 | 深审时的提交 | 未结的严重问题 |
|------|------|---------|---------|-------------|---------------|
| RuntimeViewerCore | `RuntimeViewerCore/Sources/RuntimeViewerCore/` | 32,935 | 2026-12-26（`Sections/Swift/`、`Search/Corpus/`、`File/`、`LocalService/`、`FrameworkInstance/`、导出元数据；其余只审改动集） | `e42b915c` | 3（CA.54、CA.55、CA.62）；CA.48、CA.49、CA.51、CA.53 已修复 |
| RuntimeViewerCommunication | `RuntimeViewerCore/Sources/RuntimeViewerCommunication/` | 7,779 | 2026-12-04（二，`Connections/LocalSocket/`） | `d4c3b67f` | 0 |
| RuntimeViewerCrossReferences | `RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/` | 4,142 | 2026-12-26（`Analysis/` 与改动集） | `e42b915c` | 0 |
| RuntimeViewerInjection | `RuntimeViewerCore/Sources/RuntimeViewerInjection/` | 951 | 2026-12-04（二） | `d4c3b67f` | 0 |
| RuntimeViewerUtilities | `RuntimeViewerCore/Sources/RuntimeViewerUtilities/` | 117 | 2026-12-04（二） | `d4c3b67f` | 0 |
| RuntimeViewerService | `RuntimeViewerCore/Sources/RuntimeViewerService/` | 39 | 2026-12-04（二） | `d4c3b67f` | 0（CA.39 裁决不修） |
| RuntimeViewerAppCore | `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/` | 32,485 | 2026-12-26（`EditorArea/`、`Find/`、`BackgroundWork/`、`Sidebar/RuntimeObject/`、`Storage/`、`Document/`、`Engine/`；其余只审改动集） | `e42b915c` | 2（CA.59、CA.63）；CA.56 已修复；CA.45 待确认 |
| RuntimeViewerAppUI | `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/` | 4,808 | 2026-12-26（改动集） | `e42b915c` | 0 |
| RuntimeViewerUI | `RuntimeViewerPackages/Sources/RuntimeViewerUI/` | 1,944 | 2026-12-26（改动集；移去 UIFoundation 的控件没有逐行比对） | `e42b915c` | 0 |
| RuntimeViewerEngineManagement | `RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/` | 3,964 | 2026-12-26 | `e42b915c` | 2（CA.60、CA.61）；CA.52 已修复 |
| RuntimeViewerSettings | `RuntimeViewerPackages/Sources/RuntimeViewerSettings/` | 3,484 | 2026-12-26 | `e42b915c` | 0 |
| RuntimeViewerSettingsUI | `RuntimeViewerPackages/Sources/RuntimeViewerSettingsUI/` | 3,692 | 2026-12-26（改动集，加 `TransformerSettingsView`、`FileSettingsView`） | `e42b915c` | 1（CA.58） |
| RuntimeViewerHelperClient | `RuntimeViewerPackages/Sources/RuntimeViewerHelperClient/` | 1,306 | 2026-12-04（二） | `d4c3b67f` | 0 |
| RuntimeViewerDeviceInjection | `RuntimeViewerPackages/Sources/RuntimeViewerDeviceInjection/` | 1,287 | 2026-12-04（二） | `d4c3b67f` | 0 |
| RuntimeViewerSimulatorInstaller | `RuntimeViewerPackages/Sources/RuntimeViewerSimulatorInstaller/` | 827 | 2026-12-04（二） | `d4c3b67f` | 0（CA.40 已修复） |
| RuntimeViewerArchitectures | `RuntimeViewerPackages/Sources/RuntimeViewerArchitectures/` | 307 | 2026-12-04（二） | `d4c3b67f` | 0 |
| RuntimeViewerCatalystExtensions | `RuntimeViewerPackages/Sources/RuntimeViewerCatalystExtensions/` | 57 | 2026-12-04（二） | `d4c3b67f` | 0 |
| RuntimeViewerUsingAppKit（App） | `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/` | 19,910 | 2026-12-26（改动集） | `e42b915c` | 0 |
| RuntimeViewerSourceEditorBridge | `RuntimeViewerUsingAppKit/RuntimeViewerSourceEditorBridge/` | 4,386 | 2026-12-26（改动集） | `e42b915c` | 0 |
| RuntimeViewerServicePlugin 与各服务外壳 | `RuntimeViewerUsingAppKit/RuntimeViewerServicePlugin/` 等 | 599 | 2026-12-26（改动集） | `e42b915c` | 0 |
| RuntimeViewerCommandLine | `RuntimeViewerCommandLine/Sources/` | 6,751 | 2026-12-26（`Execution/`、`Host/`、`Protocol/` 与改动集） | `e42b915c` | 1（CA.57，与 MCP 共有） |
| RuntimeViewerMCP | `RuntimeViewerMCP/Sources/` | 2,024 | 2026-12-26 | `e42b915c` | 1（CA.57）；CA.47、CA.50 已修复 |
| RuntimeViewerUsingUIKit（iOS App） | `RuntimeViewerUsingUIKit/` | 4,608 | 2026-12-26 | `e42b915c` | 0 |
| RuntimeViewerServer（注入载荷） | `RuntimeViewerServer/` | 207 | 2026-12-04（二） | `d4c3b67f` | 0 |
| RuntimeViewerObjC | `RuntimeViewerCore/Sources/RuntimeViewerObjC/` | 59 | 2026-12-04（二） | `d4c3b67f` | 0 |
| RuntimeViewerProcessEnumerationSupport | `RuntimeViewerPackages/Sources/RuntimeViewerProcessEnumerationSupport/` | 88 | 2026-12-04（二） | `d4c3b67f` | 0 |
| RuntimeViewerRunningBoardSupport | `RuntimeViewerPackages/Sources/RuntimeViewerRunningBoardSupport/` | 498 | 2026-12-04（二） | `d4c3b67f` | 0 |
| RuntimeViewerServiceHelper | `RuntimeViewerPackages/Sources/RuntimeViewerServiceHelper/` | 187 | 2026-12-04（二） | `d4c3b67f` | 0 |

「部分」的模块里没读到的文件列在每轮报告的「下一轮」一节，下一轮从那里接着深审。

**不审**：`RuntimeViewerPrecompiledLibraries/`（预编译的 swift-syntax 与下载的 SourceEditor 框架）、`Stubs/`、`Experiments/`、`Products/`、`docs/`（Sparkle 发布源）、`Resources/`（图标与资源）、`Tuist/`、`Tuist.swift`、`Workspace.swift`（工程描述）、`RuntimeViewerPackages/Derived/`（生成代码），以及各包的 `Tests/`。

## 规则检查式

在仓库根目录对 `RuntimeViewerCore/Sources`、`RuntimeViewerPackages/Sources`、`RuntimeViewerUsingAppKit`、`RuntimeViewerCommandLine/Sources`、`RuntimeViewerMCP/Sources`、`RuntimeViewerUsingUIKit`、`RuntimeViewerServer` 下的 `*.swift` 运行（`git grep -nE '<式子>' <提交> -- <路径>`）。

| 规则 | 来源 | 检查式 | 2026-11-16 | 2026-12-04 | 2026-12-04（二） | 2026-12-26 |
|------|------|--------|-----------|-----------|-----------|-----------|
| 任何闭包都不用 `[unowned self]` | 根 `AGENTS.md`「Closures & Self Capture」 | `\[unowned self\]` | 0 | 0 | 0 | 0 |
| Rx 订阅一律用尾随闭包写法 | 根 `AGENTS.md`「RxSwift Subscription Style」 | `\.(emit\|drive\|subscribe)\(onNext:` | 0 | 0 | 0 | 0 |
| `[weak self]` 之后用 `guard let self` | 根 `AGENTS.md`「Closures & Self Capture」 | `strongSelf` | 0 | 0 | 0 | 0 |
| 不用 `print` 打日志 | 全局指令「编码风格」 | `^[^/]*[^.a-zA-Z/]print\(` | 0 | 1（测试文件里） | 1（测试文件里） | 1（测试文件里） |
| 日志与埋点只用 `#log` / `#signpostInterval` | 全局指令「编码风格」 | `(os\.Logger\|Logger\(subsystem\|OSSignposter\(\|NSLog\()`，排除 `///` 行 | 4 | 5 | 5 | 5 |
| `#log` 消息不以手写的 `[Tag]` 开头 | 根 `AGENTS.md`「Logging」 | `#log\([^"]*"\[` | 15 | 15 | 15 | 15 |
| `static let shared` 一律 `fileprivate` | 根 `AGENTS.md`「Singletons & Dependency Injection」 | `static (let\|var) shared`，排除 `fileprivate static` 行（外层类型本身 `private` 的不算违规） | 3 | 4（都在 private 类型里，违规 0） | 4（违规 0） | 4（违规 0） |
| `layout` / `setup` 写成一个词 | 根 `AGENTS.md`「Naming Conventions」 | `\b(layOut\|setUp)[A-Z(]`（必须用 `git grep -nP`，见表后），排除 `override func setUp()` | 0 | 0 | 0 | 0 |
| 泛型参数不用单字母 | 全局指令「编码风格」 | `<[A-Z](: [A-Za-z.]+)?(, ?[A-Z](: [A-Za-z.]+)?)*>` | 13 | 13 | 13 | 13 |
| 根 `AGENTS.md` 不超过 64 KiB（65,536 字节） | 根 `AGENTS.md`「Where the Rules Live」 | `git cat-file -s <提交>:AGENTS.md` | 67,618 | 77,150 | 77,150 | 90,199 |
| `RuntimeViewerUsingAppKit/AGENTS.md` 同样受 64 KiB 上限影响 | 根 `AGENTS.md`「Where the Rules Live」 | `git cat-file -s <提交>:RuntimeViewerUsingAppKit/AGENTS.md` | — | — | — | 88,492 |

macOS 上的 `git grep -E` 不认 `\b`，带 `\b` 的式子永远零命中：`layout` / `setup` 那条在 2026-12-26 之前因此一直空跑，改用 `-P` 补算往轮三个提交，真实计数也都是 0。

只保留最近 6 轮的计数列。规则改了就新增一行；旧行保留到计数归零或规则作废，作废时在「规则」栏注明。

## 运行记录

| 日期 | 分支 | 提交 | 范围 | 严重 bug | 结构类 | 报告 |
|------|------|------|------|---------|--------|------|
| 2026-11-16 | `next` | `0a0003b8` | 首次体检：全仓分六块深审（每块都有没读到的部分） | 6（已全部修复） | 40 余条 | [CodebaseAudit20261116.md](CodebaseAudit20261116.md) |
| 2026-12-04 | `next` | `b843a603` | 改动集（自 `0a0003b8` 起 428 个提交、约 520 个源码文件、约 2.8 万新增行），分四块审严重 bug、两块审结构与冗余；不轮转 | 2（另 1 待确认；三条已全部修复） | 15 | [CodebaseAudit20261204.md](CodebaseAudit20261204.md) |
| 2026-12-04（二） | `next` | `d4c3b67f` | 改动集（自 `b843a603` 起 6 个提交，都是上一轮的修复）；轮转深审注入与 helper 一族 13 个模块、`RuntimeViewerUI`，以及 Core 与 AppCore 上一轮没读到的高风险文件（约 2.4 万行） | 6（另 1 待确认；CA.40–CA.44 已修复，CA.39 用户裁决不修） | 11 | [CodebaseAudit20261204-2.md](CodebaseAudit20261204-2.md) |
| 2026-12-26 | `next` | `e42b915c` | 改动集（自 `d4c3b67f` 起 533 个提交、397 个源码文件、约 1.7 万新增行）；整块深审 Swift 解析、语料库、交叉引用分析、引擎管理、设置、MCP、iOS App，以及 AppCore 与命令行的主要部分（约 2.8 万行） | 17（全部 CONFIRMED；第一批 7 条已修复，含这期新引入的 3 条；其余 10 条排下一批） | 23 | [CodebaseAudit20261226.md](CodebaseAudit20261226.md) |
