# RuntimeViewerCrossReferences 模块地图

- **核对基准**: `be8e9fd5`（`next`，提交于 2026-12-08）——下面每个 `file:line` 与数字都对照过这个 commit，之后的改动从这里对账
- **所属**: [RuntimeViewerCore 包总览](README.md)
- **规则**: 根目录 `AGENTS.md` 的 *Injection commands* 一节（交叉引用命令同样适用）与 Development Guideline 第 8 条（命令扩展）、`RuntimeViewerCore/Sources/AGENTS.md`（每个命令声明路由）
- **提案**: [0056-cross-references](../../Evolutions/0056-cross-references.md)；常驻内存与按需预建见 0065、0066；分两层、只进官方构建见 [交叉引用只进官方构建](../../Evolutions/draft-cross-references-official-builds-only.md)（核对基准之后的改动，下文涉及它的地方只写文件与符号，不写行号）

## 这是什么

交叉引用：从 arm64 机器码里读出一个函数调了谁、谁调了它、哪些方法用到某个类型，另有预建引用表、地址符号化、按名找符号、函数清单、反汇编，共 10 条命令（41 个文件、3,851 行）。分析本身在私有包 swift-disassembler 的 `CrossReferenceAnalysis` 里（反汇编在它旁边的 `AnnotatedDisassembly`；两者原在 MachOSwiftSection，已移出），这个模块把它做成引擎的**命令扩展**。

**只有官方构建带分析。** 模块分两层：线上类型、命令名与命令 struct、引擎侧 API、`install()` 两种构建都编译；`Analysis/` 与各命令 `perform(on:)` 里调分析的部分只在 RuntimeViewerCore 的 `SwiftDisassembler` trait 打开时编译。官方工作区（Debug、Distribution、Local、Tuist）打开它，开源工作区 `RuntimeViewer.xcworkspace` 不打开、也从不解析 swift-disassembler。`RuntimeCrossReferences.isAvailable` 是编译期常量，App、CLI、MCP 的每个入口都读它（见下文流程 5）。

为什么不放进 Core（`RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/RuntimeCrossReferences.swift:8`）：Core 不该认识这组命令的线上类型和名字；注入的载荷也要链接它，查询要在拥有镜像的那个进程里扫。

## 边界

- **依赖**：`RuntimeViewerCore`（命令机制、`dispatch`、shared cache 路由）；swift-disassembler 的 `CrossReferenceAnalysis`（扫描 arm64 代码、建引用索引）与 `AnnotatedDisassembly`（单个函数的 Capstone 反汇编与注解文本，只有 `CrossReferenceQuery` 的反汇编用它），两者都只在 `SwiftDisassembler` trait 下链接、只有 `Analysis/` 能 import；swift-demangling（把 Swift 名字还原成可读形式）；FrameworkToolbox（`#log`、`Mutex`）。
- **谁用它**：AppCore 的 Find 导航页（Call Hierarchy、Callees、Type References）、Inspector 的 References 标签与后台的预建协调器；CLI 与 MCP 的函数清单、反汇编与符号化；每个服务引擎的进程在入口调 `install()`（见[总览](README.md)的进程表）。

## 代码在哪

```
RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/
├── RuntimeCrossReferences.swift                  isAvailable；install()：登记 10 条命令（只在 trait 下）
├── RuntimeCrossReferences+CommandNames.swift     10 个线上短名（沿用 Core 的前缀）
├── RuntimeCrossReferences+Commands.swift         10 个命令 struct，各自声明 subjectImagePath
├── RuntimeCrossReferences+SpanningCommands.swift Callers 与 TypeReferences 跨 owner 合并
├── RuntimeEngine+CrossReferences.swift           引擎侧公开 API；.file 引擎就地拒绝
├── RuntimeCrossReferenceTargetResolution.swift   CLI 与 MCP 共用的「目标写法」解析
├── MemberAddressMatching.swift、ObjectiveCMethodName.swift   不依赖私有库的匹配与命名规则，两种构建都编译
├── Models/（26 个文件）                          线上类型：查询对象、范围、选项、结果、进度、行、预建、符号化、函数
└── Analysis/（2,311 行，每个文件整个包在 #if SwiftDisassembler 里）
    ├── CrossReferenceQuery.swift      服务进程里回答所有命令：预筛、扫描、合并
    ├── CrossReferenceSession.swift    每个进程一份：analyzer、扫描缓存、预建表、并发上限
    ├── FunctionReferenceBuilder.swift、ObjectiveCSendMatching.swift、CrossReferenceNaming.swift   匹配与命名规则
    ├── RuntimeFunctionRow+CodeFunction.swift、ObjectiveCMethodName+CodeFunction.swift    根目录与 Models/ 里类型的、以 CodeFunction 为参数的扩展
    └── CrossReferencePreparedImage.swift、CrossReferenceScanKey.swift                       预建结果与扫描缓存的键
```

## 关键流程

### 1. 一次「谁调了它」查询

1. Find 导航页发起 — `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Find/FindSession.swift:1019`
2. 引擎侧 API 先确认不是 `.file` 引擎，再把 `CallersCommand` 交给带进度的 `dispatch` — `RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/RuntimeEngine+CrossReferences.swift:30`
3. `dispatch` 依次判断：有没有 owner、要不要跨 owner 合并、交给服务进程 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/RuntimeEngine.swift:1220`
4. 这条命令能跨连接撤回：调用方一取消，对端的扫描也停 — `RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/RuntimeCrossReferences+Commands.swift:45`、`RuntimeEngine.swift:1241`
5. 服务进程里用本进程唯一的那份 session 建查询 — `RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/Analysis/CrossReferenceSession.swift:750`
6. 取已索引镜像、当前的 analyzer，解析查询对象 — `RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/Analysis/CrossReferenceQuery.swift:134`
7. 预筛：按导入的名字、链接关系与 selector 引用，剔掉不可能引用它的镜像 — `CrossReferenceQuery.swift:179`
8. 逐个候选镜像，有预建表就读，没有就现扫并存进扫描缓存；每扫完一个报一次进度，到结果上限就停 — `CrossReferenceQuery.swift:461`、`:505`、`:515`
9. 把找到的代码引用转成结果行 — `CrossReferenceQuery.swift:695`

### 2. 预建引用表

1. App 的预建协调器按 Always Index 的顺序请求，直到装满上限 — `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/BackgroundWork/CrossReferencePreparation/CrossReferencePreparationCoordinator.swift:214`
2. 引擎侧 API；服务进程把「已取消」「未索引」包成值传回，到客户端再还原成错误 — `RuntimeEngine+CrossReferences.swift:69`
3. 服务进程建预建表，第一次时顺带建预筛表 — `CrossReferenceQuery.swift:392`
4. 上限与当前占用另有两条命令（`SetPreparedByteLimitCommand`、`PreparedByteCountCommand`），默认 64 MB — `CrossReferenceSession.swift:384`

### 3. 命令怎么声明路由

- **关于一个镜像**：Callees 取查询对象所在的镜像（selector 没有镜像）；Callers 与 TypeReferences 在范围是单个镜像时取那个镜像；Prepare、Functions、Disassemble 取各自的 `imagePath`；Symbolicate 带了镜像才算 — `RuntimeCrossReferences+Commands.swift:16`、`:49`、`:100`
- **关于全部镜像**：只有 Callers 与 TypeReferences 遵循 `RuntimeEngineSpanningProgressCommand`。每个参与方只留落在自己镜像里的引用，合并时去重并重新套结果上限 — `RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/RuntimeCrossReferences+SpanningCommands.swift:13`、`:59`、`:80`
- 问的是「别的 owner 管的系统镜像里的某个成员」时，先向 owner 要成员地址，再按函数地址查 — `RuntimeCrossReferences+SpanningCommands.swift:37`
- **两样都不是**：LocateSymbol（原因写在 doc comment 里，`RuntimeCrossReferences+Commands.swift:155`）、SetPreparedByteLimit、PreparedByteCount，由服务进程自己答

### 4. 反汇编的两种文本样式

这一节是核对基准之后加的（注解反汇编的紧凑写法，MachOSwiftSection 的同名提案），只写文件与符号，不写行号。

1. 公开入口 `RuntimeEngine.disassembly(of:inImageAt:style:)` 多一个 `RuntimeDisassemblyTextStyle` 参数，缺省 `.aligned` — `RuntimeEngine+CrossReferences.swift`
2. `RuntimeDisassemblyTextStyle`（`aligned` / `compact`，原始值就是线上写法）是引擎自己的类型，不暴露 swift-disassembler 的 `FunctionDisassembly.AnnotatedTextStyle`，因为它要过线 — `Models/RuntimeDisassemblyTextStyle.swift`
3. 引擎命令 `DisassembleCommand` 带 `style` 字段，手写的 `init(from:)` 用 `decodeIfPresent` 读、缺省 `.aligned`：旧版对端发来的命令没有这个键，合成的解码器会抛 `keyNotFound` — `RuntimeCrossReferences+Commands.swift`
4. 服务进程里 `CrossReferenceQuery.disassembly(of:inImageAt:style:)` 把引擎的样式映射成库的样式交给 `annotatedText(style:context:)` — `Analysis/CrossReferenceQuery.swift`

反过来，旧版对端收到带 `style` 的命令会照 `Codable` 的默认行为忽略它、回对齐文本：文本仍然正确，只是不紧凑（引擎命令之间本来没有版本号）。CLI 的线上协议不同：4 版的 host 同样会丢掉这个字段，CLI 把协议版本升到 5，让旧 host 被换掉或报错（`RuntimeViewerCommandLine` 的 `CommandLineProtocol.version`）。测试：`CrossReferenceFunctionCatalogTests.compactDisassemblyIsTheLibrarysCompactText`、`CrossReferenceWireFormatTests.aDisassembleCommandWithoutAStyleDecodesAsAligned`、`.theStyleRoundTrips`。

### 5. 不带分析的构建

这一节同样是核对基准之后加的，只写文件与符号。

1. `RuntimeCrossReferences.isAvailable` 在 `#if SwiftDisassembler` 下为 `true`，否则为 `false` — `RuntimeCrossReferences.swift`
2. `install()` 只在 trait 下登记命令；开源构建的进程照样在入口调它，只是什么都不装 — 同上
3. 引擎侧每个 API 开头的 `checkCrossReferencesAreServed` 先判 `isAvailable`，为假就抛 `RuntimeCrossReferenceError.unavailableInThisBuild`、不派发（XPC 上没人答的命令会让调用方一直等）；然后才是 `.file` 引擎的「未知命令」 — `RuntimeEngine+CrossReferences.swift`
4. 命令 struct 是请求的线上格式，两种构建都有；`perform(on:)` 里调分析的部分包在 `#if` 里，`#else` 抛 `unavailableInThisBuild`，实际走不到 — `RuntimeCrossReferences+Commands.swift`
5. 模块外读 `isAvailable` 的入口：AppCore 的 `FindMode.availableCases`、对象菜单、预建协调器、Report 树、Inspector 的 `InspectorReferencesViewModel.showsTab(for:)`、引导页，设置页的 Cross References 一组；CLI 的六个子命令（`shouldDisplay`，`CommandExecutor` 在解析目标之前报 `crossReferencesUnavailable`）；MCP 的六个工具在 `MCPBridgeServer+CrossReferences.swift` 的 `@MCPExtension` 里，只在可用时注册。

只看本机构建：开源构建连上官方构建的对端也不显示交叉引用。线上格式与命令名不变，两种构建之间、与旧版对端之间照常互通。

## 地标

- `RuntimeCrossReferences.install()`（`RuntimeCrossReferences.swift:22`，基准时的行号）：登记 10 条命令，其中 3 条带进度；重复调用无害；不带分析的构建什么都不登记。
- `checkCrossReferencesAreServed`（`RuntimeEngine+CrossReferences.swift:158`，基准时的行号）：不带分析的构建抛 `unavailableInThisBuild`；`.file` 引擎直接抛「未知命令」。
- `CrossReferenceQuery`（`CrossReferenceQuery.swift:18`）：服务进程里的查询入口，每条命令一个方法。
- `CrossReferenceSession`（`CrossReferenceSession.swift:19`）：每个进程一份；扫描缓存 64 MB（`:32`）、同时最多扫 4 个镜像（`:43`）。它的 `shared` 没走 `@Dependency`，原因写在 `:20`。
- `RuntimeCrossReferenceTargetResolution`（`RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/RuntimeCrossReferenceTargetResolution.swift:13`）：CLI 与 MCP 怎么把一段文字解析成查询目标。
- `Models/` 里的 `RuntimeCrossReferenceRow`、`RuntimeFunctionRow`、`RuntimeAddressSymbolicationRow`：CLI `--json` 与 MCP 输出的字段名只在这里写一次。

## 常见改动怎么下手

- **加一条查询命令**：`+CommandNames.swift` 加短名（保留 Core 的前缀，这是线上契约）→ `+Commands.swift` 加 struct，按上面三类声明路由；带进度、可取消的加 `cancelsAcrossConnections = true` → 关于全部镜像的，在 `+SpanningCommands.swift` 写合并 → `perform(on:)` 里调分析的部分包进 `#if SwiftDisassembler`、`#else` 抛 `unavailableInThisBuild` → `install()` 里登记 → `RuntimeEngine+CrossReferences.swift` 加公开 API，开头先调 `checkCrossReferencesAreServed` → 在 `CrossReferenceSharedCacheRoutingTests` 的声明表里写明它的路由，在 `CrossReferenceWireFormatTests` 的 `documentedCommandNames` 里写下它的线上名。两张表都与 `install()` 实际装上的命令集合比对，漏了哪张，路由测试或安装测试就失败。新命令在能工作之前不要让注入的载荷回答。
- **加一种查询对象或目标**：线上类型在 `Models/`；`CrossReferenceQuery` 里对目标的几处 switch；文字写法在 `RuntimeCrossReferenceTargetResolution.swift`。测试：`CrossReferenceWireFormatTests` 里列举全部对象与目标的两条。
- **改常驻内存的行为**：`CrossReferenceSession` 与 App 侧的 `CrossReferencePreparationCoordinator`。测试：`CrossReferencePreparationTests`、`CrossReferencePreparedByteCountTests`。
- **在 CLI 或 MCP 暴露新能力**：同一次提交更新 `AgentPlugins/runtime-viewer/` 的 skill 并抬插件版本（根 `AGENTS.md`），再更新 Wiki 对应页面。

## 测试

`RuntimeViewerCore/Tests/RuntimeViewerCrossReferencesTests/`，11 个文件、2,076 行（基准时）。两种配置都要跑：不带 trait 是开源配置，`--traits SwiftDisassembler` 是官方配置。import swift-disassembler 或直接用分析层的测试文件整个包在 `#if SwiftDisassembler` 里，依赖已装命令的测试带 `.enabled(if: RuntimeCrossReferences.isAvailable)`；`RuntimeCrossReferencesAvailabilityTests` 两种配置下各自断言开关、`install()` 装上的命令、客户端在开源配置下不派发就抛错。

- `CrossReferenceQueryTests`：三种查询的结果、预筛只扫该扫的、未索引镜像被拒、结果上限、取消、扫描缓存的复用与预算、并发宽度。
- `CrossReferencePreparationTests`：预建表与现扫结果一致、字节上限与淘汰、analyzer 换代时预建表的去留、与旧对端的兼容。
- `CrossReferenceFunctionCatalogTests`：函数清单与反汇编。`CrossReferenceMatchingTests`：ObjC 发送匹配、成员行匹配、显示名。
- `CrossReferenceSharedCacheRoutingTests`、`CrossReferenceWireFormatTests`、`RuntimeCrossReferencesInstallationTests`：路由声明、线上格式、安装。路由的声明表与线上名的清单都与 `install()` 实际装上的命令比对，那个集合由 `InstalledCrossReferenceCommands.swift` 给出：在一条记录用的连接（`RecordingConnection.swift`）上装好全部命令，再减去 Core 的内置命令。
- `CrossReferencePreparedByteCountTests`：占用估算误差不超过 10%，用 `withKnownIssue` 标着上游估算偏低约 12% 的已知问题。
- `FileEngineCrossReferencesTests`：`.file` 引擎答「未知命令」。

## 坑与复杂度热点

- **每个服务引擎的进程都要调 `install()`**：漏了不会编译报错，对端看起来只是「旧版本」。现有调用点见[总览](README.md)的进程表。开源构建里它什么都不装，调用照样留着，不要按构建跳过。
- **分析层以外不许 import swift-disassembler**：开源构建没有这两个模块。不依赖私有库、却被始终编译的代码用到的辅助类型放模块根（`MemberAddressMatching`、`ObjectiveCMethodName`），它们以 `CodeFunction` 为参数的扩展放进 `Analysis/`。
- **`.file` 引擎就地拒绝、不发命令**（`RuntimeEngine+CrossReferences.swift:158`）：文件里的镜像不映射进任何进程，没法扫；而 XPC 上没人答的命令会让调用方一直等。文件 service 虽然也调了 `install()`，没有人会去问它。
- **session 按进程共享**：同一个服务进程里的所有引擎、所有窗口共用扫描缓存与预建表，所以内存上限是每个服务进程一份，不是每个引擎一份。
- **analyzer 换代**：加载新镜像时续用旧 analyzer，卸载镜像时才重来（`CrossReferenceSession.swift:101`、`:123`）。以前一加载镜像预建表就全丢，见 `ResolvedIssues/2026-10-19-prepared-cross-references-dropped-when-an-image-loads.md`。
- **扫描不在 Swift 并发的线程池上跑**，而在 utility 优先级的 `OperationQueue` 上，免得占满线程池。见 `ResolvedIssues/2026-10-17-cross-reference-queries-slow-and-cpu-bound.md`。
- **跨 owner 的结果只能拼接**：两个进程给镜像的编号不同，不能交错排序；结果上限在合并后重新套用（`RuntimeCrossReferences+SpanningCommands.swift:80`）。提案 0081。

## 相关文档

- [0056-cross-references](../../Evolutions/0056-cross-references.md)：功能主提案（CLI 与 MCP 的查询入口当时列为暂缓项）。
- 0065 / 0066：常驻内存、推出、预建到装满为止；0081：系统镜像跨引擎路由。
- [`CommunicationAndEngineArchitecture.md`](../../CommunicationAndEngineArchitecture.md) §4.4–4.5：兼容与跨连接撤回；§7.4：owner 与路由。
- `Documentations/KnownIssues/2026-10-17-cross-references-review-findings.md`：功能落地时的审查记录。
- [`Guides/CommandLineInterface.md`](../../Guides/CommandLineInterface.md)：CLI 的函数清单与反汇编。
