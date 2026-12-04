# 代码库体检账本

由 `audit-codebase` 维护。每轮体检先读它决定范围，跑完再更新。

## 模块表

行数按 Swift / Objective-C 源码计（不含测试），取自最近一次体检的提交。「（改动集）」表示那一轮只审了该模块的改动部分，不算整块深审。2026-12-04 补进了首轮漏掉的四个小模块（`RuntimeViewerObjC` 等）。

| 模块 | 路径 | 源码行数 | 最近深审 | 深审时的提交 | 未结的严重问题 |
|------|------|---------|---------|-------------|---------------|
| RuntimeViewerCore | `RuntimeViewerCore/Sources/RuntimeViewerCore/` | 28,753 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerCommunication | `RuntimeViewerCore/Sources/RuntimeViewerCommunication/` | 7,652 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerCrossReferences | `RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/` | 3,441 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerInjection | `RuntimeViewerCore/Sources/RuntimeViewerInjection/` | 940 | 2026-11-16（部分） | `0a0003b8` | 0 |
| RuntimeViewerUtilities | `RuntimeViewerCore/Sources/RuntimeViewerUtilities/` | 148 | 从未 | — | — |
| RuntimeViewerService | `RuntimeViewerCore/Sources/RuntimeViewerService/` | 39 | 2026-11-16 | `0a0003b8` | 0 |
| RuntimeViewerAppCore | `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/` | 32,952 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerAppUI | `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/` | 4,999 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerUI | `RuntimeViewerPackages/Sources/RuntimeViewerUI/` | 7,496 | 2026-12-04（改动集与约 1,400 行） | `b843a603` | 0 |
| RuntimeViewerEngineManagement | `RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/` | 3,369 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerSettings | `RuntimeViewerPackages/Sources/RuntimeViewerSettings/` | 2,329 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerSettingsUI | `RuntimeViewerPackages/Sources/RuntimeViewerSettingsUI/` | 3,459 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerHelperClient | `RuntimeViewerPackages/Sources/RuntimeViewerHelperClient/` | 1,306 | 2026-11-16（部分） | `0a0003b8` | 0 |
| RuntimeViewerDeviceInjection | `RuntimeViewerPackages/Sources/RuntimeViewerDeviceInjection/` | 1,287 | 从未 | — | — |
| RuntimeViewerSimulatorInstaller | `RuntimeViewerPackages/Sources/RuntimeViewerSimulatorInstaller/` | 816 | 从未 | — | — |
| RuntimeViewerArchitectures | `RuntimeViewerPackages/Sources/RuntimeViewerArchitectures/` | 309 | 2026-11-16 | `0a0003b8` | 0 |
| RuntimeViewerCatalystExtensions | `RuntimeViewerPackages/Sources/RuntimeViewerCatalystExtensions/` | 57 | 2026-11-16 | `0a0003b8` | 0 |
| RuntimeViewerUsingAppKit（App） | `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/` | 19,523 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerSourceEditorBridge | `RuntimeViewerUsingAppKit/RuntimeViewerSourceEditorBridge/` | 4,362 | 2026-12-04（改动集，部分） | `b843a603` | 0 |
| RuntimeViewerServicePlugin 与各服务外壳 | `RuntimeViewerUsingAppKit/RuntimeViewerServicePlugin/` 等 | 385 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerCommandLine | `RuntimeViewerCommandLine/Sources/` | 5,991 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerMCP | `RuntimeViewerMCP/Sources/` | 1,760 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerUsingUIKit（iOS App） | `RuntimeViewerUsingUIKit/` | 2,142 | 2026-12-04（改动集） | `b843a603` | 0 |
| RuntimeViewerServer（注入载荷） | `RuntimeViewerServer/` | 207 | 2026-11-16 | `0a0003b8` | 0 |
| RuntimeViewerObjC | `RuntimeViewerCore/Sources/RuntimeViewerObjC/` | 59 | 从未 | — | — |
| RuntimeViewerProcessEnumerationSupport | `RuntimeViewerPackages/Sources/RuntimeViewerProcessEnumerationSupport/` | 88 | 从未 | — | — |
| RuntimeViewerRunningBoardSupport | `RuntimeViewerPackages/Sources/RuntimeViewerRunningBoardSupport/` | 498 | 从未 | — | — |
| RuntimeViewerServiceHelper | `RuntimeViewerPackages/Sources/RuntimeViewerServiceHelper/` | 187 | 从未 | — | — |

「部分」的模块里没读到的文件列在每轮报告的「下一轮」一节，下一轮从那里接着深审。

**不审**：`RuntimeViewerPrecompiledLibraries/`（预编译的 swift-syntax 与下载的 SourceEditor 框架）、`Stubs/`、`Experiments/`、`Products/`、`docs/`（Sparkle 发布源）、`Resources/`（图标与资源）、`Tuist/`、`Tuist.swift`、`Workspace.swift`（工程描述）、`RuntimeViewerPackages/Derived/`（生成代码），以及各包的 `Tests/`。

## 规则检查式

在仓库根目录对 `RuntimeViewerCore/Sources`、`RuntimeViewerPackages/Sources`、`RuntimeViewerUsingAppKit`、`RuntimeViewerCommandLine/Sources`、`RuntimeViewerMCP/Sources`、`RuntimeViewerUsingUIKit`、`RuntimeViewerServer` 下的 `*.swift` 运行（`git grep -nE '<式子>' <提交> -- <路径>`）。

| 规则 | 来源 | 检查式 | 2026-11-16 | 2026-12-04 |
|------|------|--------|-----------|-----------|
| 任何闭包都不用 `[unowned self]` | 根 `AGENTS.md`「Closures & Self Capture」 | `\[unowned self\]` | 0 | 0 |
| Rx 订阅一律用尾随闭包写法 | 根 `AGENTS.md`「RxSwift Subscription Style」 | `\.(emit\|drive\|subscribe)\(onNext:` | 0 | 0 |
| `[weak self]` 之后用 `guard let self` | 根 `AGENTS.md`「Closures & Self Capture」 | `strongSelf` | 0 | 0 |
| 不用 `print` 打日志 | 全局指令「编码风格」 | `^[^/]*[^.a-zA-Z/]print\(` | 0 | 1（测试文件里） |
| 日志与埋点只用 `#log` / `#signpostInterval` | 全局指令「编码风格」 | `(os\.Logger\|Logger\(subsystem\|OSSignposter\(\|NSLog\()`，排除 `///` 行 | 4 | 5 |
| `#log` 消息不以手写的 `[Tag]` 开头 | 根 `AGENTS.md`「Logging」 | `#log\([^"]*"\[` | 15 | 15 |
| `static let shared` 一律 `fileprivate` | 根 `AGENTS.md`「Singletons & Dependency Injection」 | `static (let\|var) shared`，排除 `fileprivate static` 行（外层类型本身 `private` 的不算违规） | 3 | 4（都在 private 类型里，违规 0） |
| `layout` / `setup` 写成一个词 | 根 `AGENTS.md`「Naming Conventions」 | `\b(layOut\|setUp)[A-Z(]`，排除 `override func setUp()` | 0 | 0 |
| 泛型参数不用单字母 | 全局指令「编码风格」 | `<[A-Z](: [A-Za-z.]+)?(, ?[A-Z](: [A-Za-z.]+)?)*>` | 13 | 13 |
| 根 `AGENTS.md` 不超过 64 KiB（65,536 字节） | 根 `AGENTS.md`「Where the Rules Live」 | `git cat-file -s <提交>:AGENTS.md` | 67,618 | 77,150 |

只保留最近 6 轮的计数列。规则改了就新增一行；旧行保留到计数归零或规则作废，作废时在「规则」栏注明。

## 运行记录

| 日期 | 分支 | 提交 | 范围 | 严重 bug | 结构类 | 报告 |
|------|------|------|------|---------|--------|------|
| 2026-11-16 | `next` | `0a0003b8` | 首次体检：全仓分六块深审（每块都有没读到的部分） | 6（已全部修复） | 40 余条 | [CodebaseAudit20261116.md](CodebaseAudit20261116.md) |
| 2026-12-04 | `next` | `b843a603` | 改动集（自 `0a0003b8` 起 428 个提交、约 520 个源码文件、约 2.8 万新增行），分四块审严重 bug、两块审结构与冗余；不轮转 | 2（另 1 待确认；三条已全部修复） | 15 | [CodebaseAudit20261204.md](CodebaseAudit20261204.md) |
