# 0134 - 交叉引用只进官方构建：改接私有的 swift-disassembler

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-15
- **最后更新**: 2026-12-15
- **所属愿景**: 无
- **关联提案**: [0056 交叉引用](0056-cross-references.md)、[0066 语料与交叉引用按需准备](0066-on-demand-corpora-and-cross-references.md)、[0081 系统镜像的数据跨 engine 只存一份](0081-shared-cache-images-across-engines.md)；swift-disassembler 的 0001「把反汇编与代码交叉引用从开源库迁进 swift-disassembler」（私有仓库 `MxIris-Reverse-Engineering/swift-disassembler`，`Documentations/Evolutions/0001-move-disassembly-from-open-source-packages.md`）
- **实现分支 / PR**: `feature/cross-references-official-builds-only`
- **配套文档**: 无单独文档。规则在根 `AGENTS.md` 的「Official and open-source builds」；使用指南 [本地依赖](../Guides/LocalDependencies.md)、[Tuist 开发 workspace](../Guides/TuistDevelopment.md)、[命令行工具](../Guides/CommandLineInterface.md)；[RuntimeViewerCrossReferences 模块地图](../ModuleMaps/RuntimeViewerCore/RuntimeViewerCrossReferences.md)；用户手册 [Find and Cross References](../Wiki/Find-and-Cross-References.md)、[Command Line Interface](../Wiki/Command-Line-Interface.md)、[MCP Integration](../Wiki/MCP-Integration.md)、[Settings Reference](../Wiki/Settings-Reference.md)、[Troubleshooting](../Wiki/Troubleshooting.md)；自审记录 [`KnownIssues/2026-12-15-cross-references-official-builds-only-review-findings.md`](../KnownIssues/2026-12-15-cross-references-official-builds-only-review-findings.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

交叉引用（调用者、被调用者、类型引用、符号化、函数列表、反汇编）依赖的两个库已经从开源的 MachOSwiftSection 移进私有仓库 swift-disassembler。RuntimeViewer 改从 swift-disassembler 取这两个库，并且只有官方构建依赖它、带这个功能。官方构建指发布版，以及维护者用 Debug、Distribution、Local、Tuist 工作区编出的版本。任何人用公开源码在 `RuntimeViewer.xcworkspace` 里编，依赖都能照常解析、编译通过。编出的版本在菜单、Find、Inspector、设置、Report、命令行和 MCP 里都看不到交叉引用。发布版的用户看不到任何变化。

## 动机

- **依赖已经从上游删掉**：`RuntimeViewerCrossReferences`（`RuntimeViewerCore/Package.swift:368–372`）从 MachOSwiftSection 取 `CrossReferenceAnalysis` 与 `AnnotatedDisassembly`。MachOSwiftSection 的 `next` 在 `51797310` 删掉了这两个 product，0.29.0 起生效。RV 对 MachOSwiftSection 写的是 `branch: "next"`；Debug、Distribution 两个工作区和三个包级锁文件把它钉在删除之前的 `f3d72924`，眼下靠这一点才编得过。
- **开源构建现在就编不过**：`RuntimeViewer.xcworkspace` 的锁文件不受版本控制（`.gitignore:26`）。新克隆打开它，会把 `branch: "next"` 解析到最新提交，也就是删过两个 product 的那一版，`RuntimeViewerCrossReferences` 编不过。`RuntimeViewer-Local.xcworkspace` 用本地的 MachOSwiftSection 检出，也编不过。
- **RV 被钉死在旧提交上**：任何一次 `UpdatePackagesScript.sh` 或 `RunScript.sh --update-packages` 都会把 pin 挪到删过的 `next`，导致编不过。所以 RV 拿不到 MachOSwiftSection 之后的任何修复，也拿不到交叉引用的新能力。swift-disassembler 0002 的异常范围、跳入来源与字符串结尾标注只在私有仓库里。
- **公开仓库不能无条件依赖私有仓库**：没有访问权的人解析依赖时直接失败，整个工程都打不开。

## 前期调研

- **模块内部分层干净**（`RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/`）：
  - `Models/` 约 30 个线上类型里，只有 `RuntimeFunctionRow.swift` import `CrossReferenceAnalysis`，用于两个以 `CodeFunction` 为参数的初始化方法（80、105 行）。
  - `Analysis/` 9 个文件约 2,300 行，全部 import 私有库，其中 `CrossReferenceQuery.swift` 1,167 行、`CrossReferenceSession.swift` 770 行。
  - `RuntimeCrossReferences+Commands.swift` 里，各命令的 `perform(on:)` 调用 `CrossReferenceQuery`；命令结构体本身就是请求的线上格式。
  - `RuntimeEngine+CrossReferences.swift` 是客户端方法，`RuntimeCrossReferences.install()` 注册 10 个命令。
- **模块不能整个去掉**：它的类型出现在两种构建都必须有的地方，包括 `DocumentState.cursorMember: RuntimeMemberReference?`（`DocumentState.swift:288`）、`ContentInterface`、`FindResultNode`、`FindMode`，以及 MCP 响应结构体（`MCPBridgeProtocol.swift`）和 CLI 的 `Command` / `CommandResult`。`install()` 有 9 个调用点：App、5 个服务入口、2 个 CLI 入口、注入载荷，测试支持另算。三个 Xcode 工程的 9 个 target 按 product 名链接它。
- **XPC 会丢弃没有 handler 的命令**：根 `AGENTS.md` 的 *Injection commands* 写明，XPC 上服务进程没有 handler 的命令会被丢弃、不回应。所以在不带分析的构建里，客户端方法不能把请求发给本机的 XPC 服务，否则请求永远等不到回答。
- **现有的「不支持」路径**：
  - 没有 handler 的 peer 回 `isUnknownCommand`。交叉引用预备协调器把它显示成 Report 行「Not supported by this source」（`CrossReferencePreparationCoordinator.swift:445–449`），`FindSession` 同样处理。
  - CLI 把它映射成 `crossReferencesUnavailable`（`CommandExecutor.swift:349`）。
  - 读文件的引擎在 `RuntimeEngine+CrossReferences.swift:155–167` 本地直接抛 `unknownCommand`。
- **上游已具备的能力**：swift-disassembler（`main` 在 `2a0e5616`）提供 `CrossReferenceAnalysis`、`AnnotatedDisassembly`、`SwiftDisassemblerKit` 三个 product，类型名不变。它的依赖如下：
  - MachOSwiftSection：`branch: "next"`。
  - MachOKitExtensions：`from: "3.8.0"`，RV 已钉 3.8.0。
  - MachOObjCSection：`from: "0.10.105"`。

  RV 按 `branch: "next"` 取 MachOObjCSection，与 MachOSwiftSection `next` 的版本要求并存，今天就能解析，所以根包的分支要求压得住依赖的版本要求。比删除更早的 MachOSwiftSection `next` 声明了与 swift-disassembler 同名的 target，SwiftPM 不允许同一个图里出现同名 target。所以 MachOSwiftSection 的 pin 必须与接入 swift-disassembler 同批前移。删除之后的 `next` 比 `f3d72924` 多 27 个提交，几乎全是删除本身和文档。
- **前人怎么做的**：SourceEditor 是本仓库里唯一一个「只有官方构建才有」的先例。
  - `FetchSourceEditorScript.sh` 用 `gh` 从私有 release 下载 xcframework，代码用 `#if arch(arm64) && canImport(SourceEditor)` 守卫，`ArchiveScript.sh` 拿不到就停。
  - `release.yml` 用 secret `SOURCE_EDITOR_RELEASES_TOKEN` 取包，因为 job 自己的 token 读不到私有仓库。
  - swift-disassembler 不能照搬二进制分发：它的公开 API 带 MachOKit 与 MachOSwiftSection 的类型，做成二进制要求这些依赖都开 library evolution。
- **访问权**：
  - 本机经钥匙串用 HTTPS 能读 swift-disassembler。
  - Ultra 的非交互 ssh 会话里，HTTPS 和 SSH 两种地址都能读：`git ls-remote` 都返回 `2a0e5616`。
  - 两个私有仓库的所有者不同（`Mx-Iris/SourceEditor`、`MxIris-Reverse-Engineering/swift-disassembler`），一个细粒度 token 只能属于一个所有者，CI 需要新 secret。
- **SwiftMCP 1.14.0**（RV 钉住的版本）：
  - `@MCPServer` 只收集类型体内直接声明的函数，`#if` 里的成员会被跳过（`SwiftMCPMacros/MCPExtensionMacro.swift` 用 `memberBlock.members` 取 `FunctionDeclSyntax`）。
  - `@MCPExtension("Name") extension Server { @MCPTool … }` 会生成 `register(in:)`，工具可以运行时再注册。
- **验证过什么**：
  - **小实验：关掉的 trait 背后的依赖会不会被拉取** —— 做法：`Core` 声明非默认 trait，URL 依赖指向不存在的仓库，target 依赖写 `.when(traits:)`。`App` 经 path 依赖 `Core`。分别用 `swift package resolve` 和 `xcodebuild -resolvePackageDependencies` 解析。结论：SwiftPM 6.4.2 与 Xcode 27.2 都不解析关掉的 trait 背后的依赖。证据：
    - 两个 resolve 退出码都是 0，Resolved 只列 `App`、`Core`；
    - 打开 trait 后报「Failed to clone repository … does not exist」，退出码 1；
    - 编出的程序打印 `without analysis`。

    实验目录 `/tmp/spikes/xref-official-build/trait-gate`，与项目代码无关，未建分支。
  - **小实验：工作区里加一个开关包能否打开另一个根包的 trait** —— 做法：两个工作区，都含 `Core`、`App`，`Official` 多一个只写 `.package(path: "../Core", traits: [.defaults, "PrivateAnalysis"])` 的 `Enabler`，私有依赖换成本地 git 仓库。结论：trait 跨根包合并，开源工作区完全不碰私有仓库，官方工作区把它解析进自己的锁文件。证据：
    - 两个 `xcodebuild build` 都 `BUILD SUCCEEDED`；
    - `OpenSource` 的 Resolved 只有 `Core` / `App`，运行打印 `without analysis`；
    - `Official` 多出 `private-repo … @ main (3864081)`，运行打印 `with analysis: PrivateAnalysis`。

    目录 `/tmp/spikes/xref-official-build/trait-enabler`。
  - **小实验：按检出目录是否存在决定依赖（被否的方向）** —— 做法：manifest 用 `FileManager` 判断包外目录，有才加 `.package(path:)` 与 `.define`。结论：默认 manifest 沙盒下 `swift build` 两种情形都对。但 Xcode 按 manifest 文本缓存求值结果（`~/Library/Caches/org.swift.swiftpm/manifests/manifest.db`），目录后出现时会悄悄沿用旧结果。证据：
    - 先无目录编、再放回目录重编：Resolved 里已列出 `Private`，但 0.8 秒零编译、运行仍打印 `without analysis`；
    - 单独 `-resolvePackageDependencies` 或 `touch Package.swift` 后依旧；
    - 只有改动 manifest 的文本才打印 `with analysis`。

    目录 `/tmp/spikes/xref-official-build/path-gate`。
- **待实现时验证**（推测，已排进验收）：
  - Xcode 工程（`project.xcproj`）里 target 链接的 package product 是否同样带上合并后的 trait。实验里链接的是 package 自己的 target。
  - Tuist 4.210.0 生成工程时是否把 trait 变成编译条件。
  - trait 开关来回切换时，SwiftPM 会不会改写提交的包级锁文件。
  - `xcodebuild -scmProvider system` 在 GitHub runner 上能否经 git 的 `insteadOf` 读到私有仓库。

## 提议方案

**一个 trait 决定带不带。** RuntimeViewerCore 声明 trait `SwiftDisassembler`，默认关闭：

- 它以 `branch: "main"` 依赖 swift-disassembler。本地模式（`USING_LOCAL_DEPENDENCIES=1`）用检出旁的 `../../swift-disassembler`，与其余本地依赖同一个帮助函数。
- 只有 `RuntimeViewerCrossReferences` 与它的测试 target 在 trait 打开时依赖 `CrossReferenceAnalysis` 和 `AnnotatedDisassembly`；不再从 MachOSwiftSection 取。
- trait 关着时 SwiftPM 和 Xcode 都不解析 swift-disassembler，没有访问权的人照常解析与编译。
- 代码里用 `#if SwiftDisassembler` 判断。trait 名就是编译条件，不另加 define。

**工作区决定是不是官方构建。** 新增本地包 `RuntimeViewerOfficialBuild`，它只做一件事：带着 `SwiftDisassembler` trait 依赖四个本地包——RuntimeViewerCore，以及转交这个 trait 的 Packages、MCP、CommandLine。

- Debug、Distribution、Local 三个工作区收录它，是官方工作区；`RuntimeViewer.xcworkspace` 不收录，是开源工作区。
- trait 在依赖图里合并，所以官方工作区里每个链接 RuntimeViewerCore 的 target 都打开了它，Xcode 工程不用改。另外三个包在工作区里是根包，自己的 trait 默认关着，要靠开关包打开，它们检查转交的测试才与 Core 一致。
- Local 工作区另收录 `../swift-disassembler`，用本地检出顶替远端，与另外七个库同一机制。
- Tuist 工作区也算官方：`Tuist/Package.swift` 带着 trait 依赖四个本地包。Tuist 4.210.0 会把打开的 trait 变成编译条件，并只链接对应 trait 已打开的 product。

**包级命令行。** RuntimeViewerPackages、RuntimeViewerMCP、RuntimeViewerCommandLine 各声明同名 trait，只用来转交给 RuntimeViewerCore。MCP 的测试 target 另在 trait 下依赖两个 product。

- 官方机器跑包测试时加 `--traits SwiftDisassembler`。
- 不加时按开源配置编，依赖真实分析的测试按 `RuntimeCrossReferences.isAvailable` 跳过。

**模块分两层，模块和 product 两种构建都在。**

- **始终编译**：线上类型、命令名、命令结构体、客户端方法和 `install()`，以及不依赖私有库、却被这些代码用到的两个辅助类型 `MemberAddressMatching`、`ObjectiveCMethodName`（从 `Analysis/` 挪到模块根）。
- **只在 trait 打开时编译**：
  - `Analysis/` 下的每个文件，整文件包在 `#if SwiftDisassembler` 里；
  - 其中包括从别处挪进来的、以 `CodeFunction` 为参数的扩展：`RuntimeFunctionRow` 的两个初始化方法与 `ObjectiveCMethodName.all(of:)`；
  - 各命令 `perform(on:)` 的实现。trait 关着时 `perform` 抛错，但实际走不到。

**可用性只有一个开关。** `RuntimeCrossReferences.isAvailable` 是编译期常量，表示这次构建带不带分析。不带时：

- `install()` 不注册任何命令；
- 客户端方法不发请求，直接抛 `RuntimeCrossReferenceError.unavailableInThisBuild`，因为 XPC 会把没有 handler 的命令丢掉，请求就永远挂着。

只看本机构建：开源版连上官方构建的远端也不显示交叉引用。官方构建的行为一点不变。

**不带分析时隐藏全部入口。** `isAvailable` 为假时：

- **界面**：以下各处都不出现——Edit ▸ Find 下的 Find Call Hierarchy / Find Callees / Find Type References，Find 导航器的三种交叉引用模式，编辑区、Find 结果行和对象菜单里的同名命令，Inspector 的 References 标签，Settings › Search 的 Cross References 一组，引导页里介绍交叉引用的页；Settings › Indexing 的 Heuristic Discovery 说明也不提交叉引用。
- **后台工作**：Keep Cross References Ready 视为关闭，预备协调器从不派发命令，Report 也就没有 Cross References 行。
- **CLI**：callers、callees、references、symbolicate、functions、disassemble 六个子命令从帮助里隐去；直接调用时以 `crossReferencesUnavailable` 失败，说明这个构建不带交叉引用、官方发布版才有。
- **MCP**：这六个工具挪进一个 `@MCPExtension` 扩展，`isAvailable` 为真时才注册，所以开源版的工具列表里没有它们。
- **帮助与工具描述**：CLI 的帮助与 MCP 的工具描述只描述输出本身，不再拿 `swift-section` 已经删掉的 `functions` / `disassemble` 对照。
- **设置**：设置键保留，不迁移。

**依赖版本。**

- 所有钉着 MachOSwiftSection 的锁文件同批前移到删除之后的 `next`：Debug、Distribution 工作区，三个包级锁文件，以及 RuntimeViewerServer 工程内的工作区。
- swift-disassembler 跟 `main`，记进 Debug、Distribution 工作区的锁文件。`RuntimeViewer.xcworkspace` 的锁文件本来就不受版本控制。
- 三个包级锁文件（Core、Packages、CommandLine）**不钉** swift-disassembler：锁文件钉着的包，SwiftPM 即使 trait 关着也会去取，没有访问权的人就解析失败。代价是官方配置下包级 `swift build` / `swift test` 会把这一条写回锁文件，跑完要 `git checkout --` 还原，与包级本地依赖模式改写锁文件时的做法相同。
- `UpdatePackagesScript.sh` 照旧一并更新；读不到私有仓库时提前停下，并说清是没有权限还是连不上 GitHub。
- MachOSwiftSection 0.29.0 发版、swift-disassembler 打 tag 之后改成版本号，见后续项。

**构建脚本。**

- **RunScript.sh**：先用 `git ls-remote` 检查能否读 swift-disassembler，按 git 的报错区分两种失败（两个脚本共用同一个 `check_swift_disassembler_access`）：认证或权限失败时改用 `RuntimeViewer.xcworkspace` 和 Debug 配置编，并提示可用 `--workspace RuntimeViewer-Debug.xcworkspace` 强制按官方编；连不上 GitHub 时照官方工作区编并提示。`--open-source` 强制按开源编。
- **ArchiveScript.sh**：解析与构建都用系统 git（`-scmProvider system`），与 CI 一致；归档后检查 `RuntimeViewerServicePlugin` 里带着分析层，没有就停，与它对 SourceEditor 的检查同一规矩。
- **BuildJailbrokenIPAScript.sh**：走 Debug 工作区，不用改。

**CI。**

- **release.yml**：在 Run ArchiveScript 之前加一步，用新 secret `SWIFT_DISASSEMBLER_READ_TOKEN` 设 git 的 `url.…insteadOf`，让系统 git 能读私有仓库。
- **新增 open-source-build.yml**：每次推送 `next` 时在 GitHub 托管的 `xcode-27` runner 上运行，不带任何 secret。它编 `RuntimeViewer.xcworkspace` 的 RuntimeViewer macOS（Debug，不签名），并对 RuntimeViewerCore、RuntimeViewerMCP 跑 `swift build --build-tests`。这两个包有编译期条件；公开仓库的标准 runner 不收费。

**文档**：用户手册、README、各级 AGENTS.md、使用指南、模块地图与 CLI 插件 skill 都写明「交叉引用只在官方构建里」，并写清怎样从源码构建。

### 非目标

- 不按远端 peer 的能力显示入口：功能只属于官方构建，也省掉一套随来源变化的界面逻辑。
- 不把 RV 的分析层（`Analysis/`）搬进私有仓库：它离开私有库什么也做不了，搬走要新建一个按路径依赖 RuntimeViewerCore 的私有包，构建链复杂得多。
- 不做二进制分发：swift-disassembler 的公开 API 带着上游库的类型。
- 不改线上格式和命令名：两种构建之间、与旧版 peer 之间照常互通。
- 不迁移也不删除设置键：开源版只是不显示，同一份 `settings.json` 在两种构建之间来回用不丢值。
- 这次不换成版本号依赖：MachOSwiftSection 0.29.0 和 swift-disassembler 的第一个 tag 都还没有。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerCore/Package.swift` | 修改 | 声明 trait `SwiftDisassembler`；加 swift-disassembler 依赖（`.package(local:remote:)`，远端 `branch: "main"`）；`RuntimeViewerCrossReferences` 与 `RuntimeViewerCrossReferencesTests` 改在 trait 下依赖 swift-disassembler 的两个 product，去掉 MachOSwiftSection 的；119–134 行关于 `MachODisassembly` 的注释改指 swift-disassembler | 私有依赖只在官方构建出现 | 1 |
| `RuntimeViewerCore/Package.resolved` | 修改 | MachOSwiftSection 前移到删除之后的 `next` | 同名 target 不能共存 | 1 |
| `RuntimeViewerCrossReferences/RuntimeCrossReferences.swift` · `RuntimeCrossReferences` | 修改 | 加 `isAvailable`；`install()` 只在 `#if SwiftDisassembler` 下注册命令 | 唯一的可用性开关 | 1 |
| `RuntimeViewerCrossReferences/RuntimeEngine+CrossReferences.swift` · `checkCrossReferencesAreServed` | 修改 | 先判 `isAvailable`，否则抛 `unavailableInThisBuild`、不派发；读文件的引擎照旧抛 `unknownCommand` | XPC 会丢弃没有 handler 的命令 | 1 |
| `RuntimeViewerCrossReferences/Models/RuntimeCrossReferenceError.swift` | 修改 | 新 case `unavailableInThisBuild` 及其说明文字 | CLI 与测试要能分辨「构建不带」和「来源不支持」 | 1 |
| `RuntimeViewerCrossReferences/Models/RuntimeFunctionRow.swift` | 修改 | 移走两个以 `CodeFunction` 为参数的初始化方法与 `Mention.init(_:)`，删掉 `import CrossReferenceAnalysis` | `Models/` 不再碰私有库 | 1 |
| `RuntimeViewerCrossReferences/Analysis/RuntimeFunctionRow+CodeFunction.swift` | 新增 | 接收上一行移走的初始化方法，整文件 `#if SwiftDisassembler` | 同上 | 1 |
| `RuntimeViewerCrossReferences/Analysis/*.swift`（原有的 7 个） | 修改 | 整文件包进 `#if SwiftDisassembler` | 分析层只在官方构建编译 | 1 |
| `RuntimeViewerCrossReferences/MemberAddressMatching.swift`、`ObjectiveCMethodName.swift` | 移动 | 从 `Analysis/` 挪到模块根，去掉多余的私有库 import | 不依赖私有库，却被始终编译的 `+SpanningCommands`、`RuntimeCrossReferenceTargetResolution` 用到 | 1 |
| `RuntimeViewerCrossReferences/Analysis/ObjectiveCMethodName+CodeFunction.swift` | 新增 | 接收 `ObjectiveCMethodName.all(of:)`，整文件 `#if SwiftDisassembler` | 它是那个类型里唯一用到 `CodeFunction` 的方法 | 1 |
| `RuntimeViewerCrossReferences/RuntimeCrossReferences+Commands.swift` | 修改 | 引用分析层的 `perform(on:)` 实现包进 `#if`，`#else` 抛 `unavailableInThisBuild`（`+SpanningCommands.swift` 不引用分析层，不用改） | 命令结构体是请求的线上格式，两种构建都要 | 1 |
| `RuntimeViewerCore/Tests/RuntimeViewerCrossReferencesTests/` 中 import 两个 product 或直接用分析层的 5 个文件（FunctionCatalog、Matching、Preparation、Query、PreparedByteCount） | 修改 | 整文件 `#if SwiftDisassembler` | 开源配置下没有这些类型 | 1 |
| 同目录里依赖真实 handler 或断言 `unknownCommand` 的测试（InstalledCrossReferenceCommands、RuntimeCrossReferencesInstallation、FileEngineCrossReferences、SharedCacheRouting） | 修改 | 加 `.enabled(if: RuntimeCrossReferences.isAvailable)` | 开源配置下行为不同 | 1 |
| `RuntimeViewerCore/Tests/RuntimeViewerCrossReferencesTests/RuntimeCrossReferencesAvailabilityTests.swift` | 新增 | 两种配置各自断言 `isAvailable`、`install()` 注册的命令，以及客户端方法在开源配置下抛 `unavailableInThisBuild` 且不派发 | 把开关的语义钉住 | 1 |
| `RuntimeViewerOfficialBuild/Package.swift`、`Sources/RuntimeViewerOfficialBuild/RuntimeViewerOfficialBuild.swift` · `RuntimeViewerOfficialBuild` | 新增 | 带 `SwiftDisassembler` trait 依赖四个本地包；一个空 target，按平台条件依赖各包的一个 product，最低系统版本与 Packages 一致 | 官方工作区的开关；另外三个包是根包，trait 要靠它打开 | 2、6 |
| `RuntimeViewer-Debug.xcworkspace/contents.xcworkspacedata`、`RuntimeViewer-Distribution.xcworkspace/contents.xcworkspacedata` | 修改 | 加 `group:RuntimeViewerOfficialBuild` | 这两个工作区算官方 | 2 |
| `RuntimeViewer-Local.xcworkspace/contents.xcworkspacedata` | 修改 | 加 `group:RuntimeViewerOfficialBuild` 与 `group:../swift-disassembler` | 本地检出顶替远端 | 2 |
| `RuntimeViewerPackages/Package.swift`、`RuntimeViewerCommandLine/Package.swift` | 修改 | 声明 trait `SwiftDisassembler`，按条件转交给 `../RuntimeViewerCore` | 包级 `swift test --traits` 能带上分析 | 2 |
| `RuntimeViewerMCP/Package.swift` | 修改 | 同上；另在 trait 下加 swift-disassembler 依赖，给 `RuntimeViewerMCPBridgeTests` 加两个 product | `MCPCrossReferenceToolTests` import 它们 | 2 |
| 锁文件：Debug、Distribution 工作区，`RuntimeViewerPackages`、`RuntimeViewerCommandLine` 包级，`RuntimeViewerServer.xcodeproj` 内的工作区 | 修改 | MachOSwiftSection 前移；Debug、Distribution 新增 swift-disassembler 与它带来的传递依赖；包级锁文件（含 Core 的）不钉 swift-disassembler | 同名 target 不能共存；官方构建记下私有包的版本；包级锁文件钉着它，开源配置也会去取 | 2、7 |
| 两台 Mac 的 `.worktrees/swift-disassembler` 链接（不进版本控制） | 新增 | 与另外七个本地依赖的链接同样建一次 | Local 工作区与 `USING_LOCAL_DEPENDENCIES` 要用 | 2 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/OfficialBuildWorkspaceTests.swift` | 新增 | 读工作区与 manifest：三个官方工作区收录开关包、Local 收录 `../swift-disassembler`、开源工作区不收录且成员只用三种形式提到 trait（锁文件的断言后来在第 7 步与自审里改过，见下面同名文件那一行） | 把工作区分工钉住 | 2 |
| `RuntimeViewerCommandLine/Tests/RuntimeViewerCommandLineTests/SwiftDisassemblerTraitForwardingTests.swift`、`RuntimeViewerMCP/Tests/RuntimeViewerMCPBridgeTests/SwiftDisassemblerTraitForwardingTests.swift` | 新增 | 包自己的 `#if SwiftDisassembler` 与 `RuntimeCrossReferences.isAvailable` 一致 | 证明转交 trait 生效 | 2 |
| `RuntimeViewerAppCore/Find/Query/FindMode.swift` · `FindMode` | 修改 | 加 `availableCases`：不可用时去掉三种交叉引用模式；列模式的地方改用它 | 开源版隐藏入口 | 3 |
| `RuntimeViewerAppCore/Find/Query/FindModePath.swift` | 修改 | 模式路径菜单只列 `availableCases` | 同上 | 3 |
| `RuntimeViewerAppCore/BackgroundWork/CrossReferencePreparation/CrossReferencePreparationCoordinator.swift` · 是否开启（177 行一带） | 修改 | 开启 = `isAvailable` 且设置打开 | 开源版从不派发准备命令 | 3 |
| `RuntimeViewerAppCore/Reports/ReportTreeBuilder.swift`、`ReportViewModel.swift` | 修改 | 不可用时不建 Cross References 行 | 同上 | 3 |
| `RuntimeViewerAppCore/App/OnboardingCatalog.swift` | 修改 | 介绍交叉引用的页只在可用时出现 | 同上 | 3 |
| `RuntimeViewerUsingAppKit/…/App/MainMenuController.swift` | 修改 | 三个 Find 菜单项只在可用时插入 | 同上 | 3 |
| `RuntimeViewerAppCore/Find/CrossReferences/FindCrossReferences.swift` · `FindCrossReferenceRequest.requests(for:)`；`FindViewModel.swift` · 结果行的交叉引用模式 | 修改 | 不可用时都给空 | 编辑区与 Find 结果行的右键菜单、对象菜单的 Find Type References（`RuntimeObjectAction`）、主窗口三个 action 的验证（经 `DocumentState.crossReferenceRequest`）都读这几个值，所以 `RuntimeObjectAction`、`DocumentState`、`ContentTextViewController`、`FindViewController`、`MainWindowController` 都不用改，快捷键也绕不过去 | 3 |
| `RuntimeViewerAppCore/Find/Query/FindRecentQueries.swift` · `offered` | 修改 | 不列隐藏模式的最近查询 | 最近查询经 defaults 与官方构建共用，条目留着、只是不显示 | 3 |
| `RuntimeViewerAppCore/Inspector/InspectorReferencesViewModel.swift` · `showsTab(for:)` | 新增 | 是否给对象显示 References 标签：可用且是可查引用的类型；`nonisolated` | 判定落在 AppCore 才能测 | 3 |
| `RuntimeViewerUsingAppKit/…/Inspector/InspectorRuntimeObjectCoordinator.swift` · `TabConfiguration` | 修改 | `needsReferences` 改读 `InspectorReferencesViewModel.showsTab(for:)` | References 标签不出现 | 3 |
| `RuntimeViewerSettingsUI/Components/SearchSettingsView.swift` · `SearchSettingsView` | 修改 | 不可用时不显示 Cross References 一组 | 开源版隐藏入口 | 3 |
| `RuntimeViewerSettingsUI/Components/IndexingSettingsView.swift` · `heuristicDiscoveryFooter` | 修改 | Heuristic Discovery 的说明按 `isAvailable` 给两种文字，开源版不提交叉引用 | 开源版不提用不了的功能（自审改出） | 3 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/IndexingSettingsFooterTests.swift` | 新增 | 两种配置下各断言一种说明文字 | 把上一行钉住 | 3 |
| `RuntimeViewerPackages/Package.swift` · `RuntimeViewerSettingsUI` | 修改 | 加 `RuntimeViewerCrossReferences` 依赖 | 读 `isAvailable` | 3 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/` 中涉及交叉引用的 12 个测试文件、`RuntimeViewerAppUITests/FindModePathControlAdapterTests.swift` | 修改 | 专测交叉引用的加 `.enabled(if: RuntimeCrossReferences.isAvailable)`；列表里顺带出现交叉引用命令的，期望值按 `isAvailable` 算；模式路径测试改用 `availableCases` | 两种配置都要通过 | 3 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/CrossReferenceAvailabilityTests.swift` | 新增 | 两种配置下 `FindMode.availableCases`、对象菜单、预备协调器与 Report 树的断言 | 把隐藏规则钉住 | 3 |
| `RuntimeViewerCommandLineInterface/CommandLine/Subcommands.swift` · Callers、Callees、References、Symbolicate、Functions、Disassemble | 修改 | `CommandConfiguration(shouldDisplay: RuntimeCrossReferences.isAvailable)`；`functions` / `disassemble` 的帮助不再拿 `swift-section` 对照 | 帮助里隐去；`swift-section` 已没有这两个子命令（后者自审改出） | 4 |
| `RuntimeViewerCommandLineInterface/Model/Command.swift`、`Model/CommandResult.swift`、`Rendering/TextRenderer.swift`；`RuntimeViewerMCPBridge/MCPBridgeProtocol.swift` | 修改 | 文档注释与 Disassemble 输出 schema 的说明不再提 `swift-section` 的子命令 | 同上（自审改出） | 4 |
| `RuntimeViewerCommandLine/Tests/RuntimeViewerCommandLineTests/HelpTextTests.swift` | 新增 | 遍历全部子命令（含隐藏的）的帮助，断言不出现 `swift-section` | 把帮助文字钉住 | 4 |
| `RuntimeViewerCommandLineInterface/Execution/CommandExecutor.swift` | 修改 | `unavailableInThisBuild` 与 `unsupportedArchitecture` 同一支，映射成 `crossReferencesUnavailable`，信息用错误自带的说明 | 调用时给出明确原因；穷尽的 `switch` 不处理新 case 就编不过 | 2 |
| `RuntimeViewerCommandLineInterface/Execution/CommandExecutor.swift` · 六个交叉引用命令的入口；`Model/CommandFailure.swift` | 修改 | 不带分析的构建在解析目标之前就报 `crossReferencesUnavailable`；`crossReferencesUnavailable` 的说明补上「这个构建不带交叉引用」 | 目标解析会先用到别的查询，不先查就会报 `typeNotFound` 之类，见不到「官方发布版才有」 | 4 |
| `RuntimeViewerCommandLine/Tests/RuntimeViewerCommandLineTests/CrossReferenceCommandTests.swift` | 修改 | 真实查询的 10 个测试按 `isAvailable` 启用 | 开源配置下没有结果 | 4 |
| `RuntimeViewerCommandLine/Tests/RuntimeViewerCommandLineTests/CrossReferenceAvailabilityCommandTests.swift` | 新增 | 两种配置下帮助列不列六个子命令；开源配置下每个子命令都报 `crossReferencesUnavailable` | 把命令行的行为钉住 | 4 |
| `RuntimeViewerMCPBridge/MCPBridgeServer.swift` | 修改 | 移走六个交叉引用工具和只为它们服务的辅助方法；仍被扩展用到的 `documentProvider`、`crossReferenceTimeLimit`、`resolveImagePaths`、`findObject` 从 `private` 放宽到 internal | `@MCPServer` 跳过 `#if` 里的成员；扩展在另一个文件里 | 4 |
| `RuntimeViewerMCPBridge/MCPBridgeServer+CrossReferences.swift` | 新增 | `@MCPExtension("CrossReferences") extension MCPBridgeServer`，收下这六个工具与 `defaultFunctionListLimit`；工具名显式写成 `Callers` 等，加 `registerCrossReferenceToolsIfAvailable()` | 能按条件注册；服务器的 `toolNaming: .pascalCase` 管不到扩展里的工具 | 4 |
| `RuntimeViewerMCPBridge/MCPService.swift` | 修改 | 启动 transport 之前调 `registerCrossReferenceToolsIfAvailable()` | 开源版的工具列表里没有它们 | 4 |
| `RuntimeViewerMCP/Tests/RuntimeViewerMCPBridgeTests/MCPCrossReferenceToolTests.swift` | 修改 | 整文件 `#if SwiftDisassembler`（第 2 步）；`Disassemble` 元数据那条先注册再读（第 4 步） | 开源配置下没有那两个模块；工具要注册后才在服务器上 | 2、4 |
| `RuntimeViewerMCP/Tests/RuntimeViewerMCPBridgeTests/MCPToolListTests.swift` | 新增 | 开源配置下工具列表没有这六个、调用时是未知工具；官方配置下每个只出现一次、名字照旧、能分派；按客户端收到的 JSON 编码断言工具描述不出现 `swift-section` | 把 MCP 的行为钉住 | 4 |
| `RunScript.sh` | 修改 | 没传 `--workspace` 时检查能否读 swift-disassembler，读不到就改编 `RuntimeViewer.xcworkspace` 的 Debug 配置并警告；新参数 `--open-source`；开源构建用单独的 DerivedData | 贡献者也能用脚本编；显式给的工作区照用 | 5 |
| `ArchiveScript.sh` | 修改 | 会解析包的四个 `xcodebuild`（解析、`-showBuildSettings`、archive、iOS 模拟器构建）加 `-scmProvider system`；归档后检查服务插件带着分析层；新参数 `--verify-cross-references <app>` 单独跑这项检查 | 发版不能漏掉功能；与 CI 的取包方式一致；检查能对现成产物单独验证 | 5 |
| `UpdatePackagesScript.sh` | 修改 | 选中 Debug 或 Distribution 时，先检查能否读 swift-disassembler（在拉镜像、删锁文件之前，`--dry-run` 也做），读不到就停下并说明；拉镜像时也带上开源构建的 DerivedData | 否则官方工作区解析失败、只留一句含糊的报错；只更新开源工作区时不需要访问权 | 5 |
| `Tuist/Package.swift` | 修改 | 四个本地包的 path 依赖都带 `SwiftDisassembler` trait（本地模式下 swift-disassembler 已随 Local 工作区的成员进来，不用另加） | Tuist 工作区算官方；只打开 Core 的话，三个包的转交测试会红 | 6 |
| `Tuist.swift` · `sourceDependencyTargetNames` | 修改 | 删掉 MachOSwiftSection 已没有的 `SwiftCodeReferences`、`CrossReferenceAnalysis`、`AnnotatedDisassembly`、`CrossReferenceTestingSupport`；列上 swift-disassembler 的 9 个 library target；「five packages」改成六个 | `./TuistScript.sh check` 按清单核对 | 6 |
| `TuistScript.sh` · `SOURCE_DEPENDENCIES` | 修改 | 加 `swift-disassembler` | 它常与 RV 一起改，按源码编 | 6 |
| `.github/workflows/release.yml` | 修改 | Run ArchiveScript 之前加一步：用 `SWIFT_DISASSEMBLER_READ_TOKEN` 设 git `insteadOf`，secret 缺失时报明确的错；Clean up secrets 按改写目标找到这条规则删掉 | job 自己的 token 读不到私有仓库 | 7 |
| `.github/workflows/open-source-build.yml` | 新增 | 每次推送 `next`，不带 secret、检出不留凭据：编开源工作区的 App，Core 与 MCP 的 `swift build --build-tests`，Packages 与 CommandLine 的 `swift package resolve` | 开源配置平时没人编，靠它守住；resolve 那一步挡住误提交回包级锁文件的私有包 pin | 7 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/OfficialBuildWorkspaceTests.swift` | 修改 | 两个官方工作区锁文件钉 swift-disassembler；Core 与 CommandLine 的包级锁文件不钉它（Packages 自己的不查：测试运行前 SwiftPM 已改写它）；开关包对四个包都打开 trait | 把锁文件与开关包的规则钉住；不要求工作区与包级锁文件的 MachOSwiftSection 相同，`UpdatePackagesScript.sh` 只更新工作区锁文件 | 7 |
| GitHub 仓库 secret `SWIFT_DISASSEMBLER_READ_TOKEN` | 新增（用户建） | 对 swift-disassembler 只读的细粒度 token | 两个私有仓库所有者不同 | 7 |
| 根 `AGENTS.md` | 修改 | Build Commands 写明哪些工作区是官方的；Testing 加 `--traits SwiftDisassembler`；Package Structure 里 `RuntimeViewerCrossReferences` 改为基于 swift-disassembler、只在官方构建带分析；*Injection commands* 补一句开源构建里 `install()` 不注册命令；Dependency floors 加 swift-disassembler 一条；Tuist 一节的源码依赖加 swift-disassembler | 规则跟着改 | 8 |
| `RuntimeViewerCore/Sources/AGENTS.md`、`RuntimeViewerCore/Tests/AGENTS.md`、`RuntimeViewerPackages/Tests/AGENTS.md`、`Configurations/AGENTS.md` | 修改 | 分析层只在 trait 下编译；依赖真实分析的测试用 `.enabled(if:)`、两种构建都要通过；列 MachO 库的那句补上 swift-disassembler | 写给以后改这块的人 | 8 |
| `Documentations/Guides/LocalDependencies.md`、`Documentations/Guides/TuistDevelopment.md`、`Documentations/Guides/CommandLineInterface.md` | 修改 | 第八个本地依赖链接；Tuist 的 trait；CLI 子命令只在官方构建里 | 同上 | 8 |
| `Documentations/ModuleMaps/RuntimeViewerCore/RuntimeViewerCrossReferences.md`、`Documentations/ModuleMaps/RuntimeViewerCore/README.md` | 修改 | 两层结构、trait、挪到模块根的两个类型 | 同上 | 8 |
| `Documentations/Wiki/Find-and-Cross-References.md`、`Command-Line-Interface.md`、`MCP-Integration.md`、`Settings-Reference.md`、`Troubleshooting.md` | 修改 | 注明只在官方发布版里；Troubleshooting 加「自己编的版本没有交叉引用」 | 用户手册 | 8 |
| `README.md` | 修改 | 新增 Building from Source 一节：打开 `RuntimeViewer.xcworkspace`；交叉引用与 SourceEditor 只在官方发布版里 | 对外说明 | 8 |
| `AgentPlugins/runtime-viewer/skills/runtime-viewer-cli/SKILL.md` 与两份插件 manifest | 修改 | 六个子命令只在官方构建里；`version` 加一 | 规则要求改 skill 必须升版本 | 8 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记本提案 | 索引 | 8 |
| `Documentations/KnownIssues/2026-12-15-cross-references-official-builds-only-review-findings.md`、`Documentations/KnownIssues/README.md` | 新增、修改 | 自审的已裁决清单与它的索引行 | 不修与误报的裁决留档 | 自审 |

## 架构图

依赖图与工作区：

```text
RuntimeViewerCore                                   traits: + SwiftDisassembler (off by default)
  RuntimeViewerCrossReferences
-   ──> MachOSwiftSection: CrossReferenceAnalysis, AnnotatedDisassembly        (pinned at f3d72924)
+   ──> swift-disassembler (branch main): CrossReferenceAnalysis,
+                                         AnnotatedDisassembly               [only when SwiftDisassembler]
+ RuntimeViewerOfficialBuild ──> RuntimeViewerCore (traits: SwiftDisassembler)
~ RuntimeViewerPackages / RuntimeViewerMCP / RuntimeViewerCommandLine
+   trait SwiftDisassembler ──> forwards to RuntimeViewerCore                 (SwiftPM command line only)

Workspaces
  RuntimeViewer.xcworkspace            open source   (no OfficialBuild: swift-disassembler never resolved)
~ RuntimeViewer-Debug.xcworkspace      official      + RuntimeViewerOfficialBuild
~ RuntimeViewer-Distribution...        official      + RuntimeViewerOfficialBuild
~ RuntimeViewer-Local.xcworkspace      official      + RuntimeViewerOfficialBuild, + ../swift-disassembler
~ RuntimeViewer-Tuist.xcworkspace      official      Tuist/Package.swift enables the trait
```

模块分层：

```text
RuntimeViewerCrossReferences
  Models/                                   always         (wire types)
~   RuntimeFunctionRow                      always         - CodeFunction initializers
  RuntimeCrossReferences+CommandNames       always
~ RuntimeCrossReferences+Commands           always         perform(on:) body: #if SwiftDisassembler
~ RuntimeEngine+CrossReferences (client)    always         + throws unavailableInThisBuild when !isAvailable
~ RuntimeCrossReferences.install()          always         registers commands only #if SwiftDisassembler
+ RuntimeCrossReferences.isAvailable        always
~ MemberAddressMatching, ObjectiveCMethodName  always      (moved out of Analysis/)
~ Analysis/ (7 files)                       #if SwiftDisassembler
+ Analysis/RuntimeFunctionRow+CodeFunction  #if SwiftDisassembler
+ Analysis/ObjectiveCMethodName+CodeFunction #if SwiftDisassembler
```

开源构建里一次调用怎么走：

```text
Find / Inspector / menus / CLI / MCP
  └─ entry hidden: RuntimeCrossReferences.isAvailable == false
any remaining caller ──> RuntimeEngine.callers(...)            (and the other nine client methods)
  └─ checkCrossReferencesAreServed
       ├─ !isAvailable    ──> throw RuntimeCrossReferenceError.unavailableInThisBuild   (no dispatch)
       ├─ source is .file ──> throw RuntimeNetworkRequestError.unknownCommand           (unchanged)
       └─ dispatch        ──> handler in the serving process                            (official builds)
```

## 界面原型图

开源构建里只是去掉入口，不新增也不改排布；官方构建不变。Inspector 是唯一少了一块可见区域的地方：

```text
┌─ InspectorRuntimeObjectTabViewController ───────────────────────────────┐
│ [Hierarchy] [Relationships] [Specialization] [- References]             │
├─────────────────────────────────────────────────────────────────────────┤
│ selected tab's view controller                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

层级树（`-` 表示开源构建里不出现，`~` 表示内容按 `isAvailable` 过滤）：

```text
  MainMenu
    Edit ▸ Find
      Find in Searchable Images
-     Find Call Hierarchy                  action: MainWindowController (cross-reference find)
-     Find Callees
-     Find Type References
  MainWindowController : NSWindowController
    Find navigator
      FindViewController : NSViewController
~       mode path : NSPopUpPathControl     items: FindMode.availableCases
~       result row menu                    - Find Call Hierarchy / Find Callees / Find Type References
    Report navigator
~     report outline                       - ReportNode.crossReferences   (ReportTreeBuilder)
    Editor area
      ContentTextViewController : NSViewController
~       context menu                       - cross-reference items
~   object menus (sidebar, Inspector, tabs) - Find Type References          (RuntimeObjectAction)
    Inspector
~     InspectorRuntimeObjectTabViewController
-       InspectorReferencesViewController  tab .references; needsReferences requires isAvailable
  Settings window › Search
~   SearchSettingsView : View
-     Section "Cross References"           Keep Cross References Ready, size limit, concurrent scans
  Onboarding
~   OnboardingCatalog                      - pages introducing cross references
```

## 详细设计

RuntimeViewerCore 的 manifest（只列改动的部分）：

```swift
let package = Package(
    name: "RuntimeViewerCore",
    // platforms, products as before
    traits: [
        .trait(
            name: "SwiftDisassembler",
            description: "Builds cross references and disassembly on the private swift-disassembler package. Only official builds enable it."
        ),
    ],
    dependencies: [
        // ... the others as before
        .package(
            local: .package(path: "../../swift-disassembler", isRelative: true),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/swift-disassembler",
                branch: "main"
            ),
        ),
    ],
    targets: [
        .target(
            name: "RuntimeViewerCrossReferences",
            dependencies: [
                "RuntimeViewerCore",
                .product(name: "CrossReferenceAnalysis", package: "swift-disassembler", condition: .when(traits: ["SwiftDisassembler"])),
                .product(name: "AnnotatedDisassembly", package: "swift-disassembler", condition: .when(traits: ["SwiftDisassembler"])),
                .product(name: "Demangling", package: "swift-demangling"),
                .product(name: "FoundationToolbox", package: "FrameworkToolbox"),
            ],
        ),
        // RuntimeViewerCrossReferencesTests: the same two conditional products
    ],
)
```

开关包，整个 manifest：

```swift
// swift-tools-version: 6.2
import PackageDescription

// The official workspaces (Debug, Distribution, Local) contain this package and
// RuntimeViewer.xcworkspace does not. Its one job is to turn the SwiftDisassembler
// trait on, in RuntimeViewerCore and in the three packages that forward it; traits
// merge across the graph, so every target in the workspace then builds with
// cross references.
let package = Package(
    name: "RuntimeViewerOfficialBuild",
    platforms: [.macOS(.v15), .iOS(.v18), .macCatalyst(.v18), .watchOS(.v6), .tvOS(.v18), .visionOS(.v2)],
    products: [.library(name: "RuntimeViewerOfficialBuild", targets: ["RuntimeViewerOfficialBuild"])],
    dependencies: [
        .package(path: "../RuntimeViewerCore", traits: [.defaults, "SwiftDisassembler"]),
        .package(path: "../RuntimeViewerPackages", traits: [.defaults, "SwiftDisassembler"]),
        .package(path: "../RuntimeViewerMCP", traits: [.defaults, "SwiftDisassembler"]),
        .package(path: "../RuntimeViewerCommandLine", traits: [.defaults, "SwiftDisassembler"]),
    ],
    targets: [
        .target(name: "RuntimeViewerOfficialBuild", dependencies: [
            .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
            .product(name: "RuntimeViewerArchitectures", package: "RuntimeViewerPackages", condition: .when(platforms: [.macOS, .iOS, .macCatalyst, .tvOS, .visionOS])),
            .product(name: "RuntimeViewerMCPBridge", package: "RuntimeViewerMCP", condition: .when(platforms: [.macOS])),
            .product(name: "RuntimeViewerCommandLineInterface", package: "RuntimeViewerCommandLine", condition: .when(platforms: [.macOS])),
        ]),
    ],
)
```

另外三个包转交 trait（以 RuntimeViewerPackages 为例）：

```swift
traits: [
    .trait(name: "SwiftDisassembler", description: "Forwards RuntimeViewerCore's SwiftDisassembler trait, for `swift test --traits SwiftDisassembler`."),
],
dependencies: [
    .package(
        path: "../RuntimeViewerCore",
        traits: [.defaults, .trait(name: "SwiftDisassembler", condition: .when(traits: ["SwiftDisassembler"]))]
    ),
    // ...
],
```

可用性与注册：

```swift
public enum RuntimeCrossReferences {
    /// Whether this build carries the cross-reference analysis.
    ///
    /// Official builds do; a build from the public sources does not, and then
    /// nothing installs the commands and every client method throws
    /// `RuntimeCrossReferenceError.unavailableInThisBuild` without asking the
    /// engine. An engine of an official build can still answer that it cannot
    /// serve cross references (a file, a peer built before them).
    #if SwiftDisassembler
    public static let isAvailable = true
    #else
    public static let isAvailable = false
    #endif

    public static func install() {
        #if SwiftDisassembler
        RuntimeEngine.addCommandExtension(named: commandExtensionName) { registrar in
            // the ten registrations, unchanged
        }
        #endif
    }
}
```

```swift
public enum RuntimeCrossReferenceError: Error {
    // ... the existing cases
    /// This build of RuntimeViewer does not include cross references;
    /// official releases do.
    case unavailableInThisBuild
}
```

```swift
extension RuntimeEngine {
    fileprivate func checkCrossReferencesAreServed(_ commandName: RuntimeEngine.CommandName) throws {
        // Never dispatch in a build without the analysis: over XPC a command the
        // serving process has no handler for is dropped, not answered.
        guard RuntimeCrossReferences.isAvailable else {
            throw RuntimeCrossReferenceError.unavailableInThisBuild
        }
        guard case .file = source else { return }
        throw RuntimeNetworkRequestError.unknownCommand(named: commandName.commandName)
    }
}
```

命令实现（每个命令同样写法）：

```swift
func perform(on engine: RuntimeEngine) async throws -> RuntimeCrossReferenceQueryResult {
    #if SwiftDisassembler
    try await CrossReferenceQuery(engine: engine).callees(of: subject, options: options)
    #else
    // Unreachable: install() registers no command in this build.
    throw RuntimeCrossReferenceError.unavailableInThisBuild
    #endif
}
```

`FindMode`：

```swift
extension FindMode {
    /// The modes this build offers: without cross references, Call Hierarchy,
    /// Callees and Type References are left out.
    public static var availableCases: [FindMode] {
        allCases.filter { $0.crossReferenceDirection == nil || RuntimeCrossReferences.isAvailable }
    }
}
```

CLI 子命令（六个同样写法）：

```swift
public static let configuration = CommandConfiguration(
    abstract: "…",  // unchanged
    shouldDisplay: RuntimeCrossReferences.isAvailable
)
```

`CommandExecutor` 现有的 `catch let error as RuntimeCrossReferenceError` 里有一个穷尽的 `switch`，新 case 加在那里：

```swift
case .unavailableInThisBuild:
    throw CommandFailure(
        code: .crossReferencesUnavailable,
        message: "This build of RuntimeViewer does not include cross references; official releases do."
    )
```

MCP：六个工具原样搬进扩展。服务器的 `toolNaming: .pascalCase` 管不到扩展里的工具，所以名字显式写出；服务器创建后、transport 启动前按条件注册：

```swift
@MCPExtension("CrossReferences")
extension MCPBridgeServer {
    @MCPTool(name: "Callers", hints: [.readOnly])
    func callers(windowIdentifier: String, target: String, isSelector: Bool = false, imagePath: String? = nil, imageName: String? = nil, scope: String? = nil, receiverClassName: String? = nil, limit: Int? = nil) async throws -> MCPCrossReferencesResponse
    // Callees, TypeReferences, Symbolicate, Functions, Disassemble

    /// Registers the six tools when this build carries cross references.
    func registerCrossReferenceToolsIfAvailable()
}

// MCPService.startTransport: record the transport before the first suspension,
// as before, then register, then start
let mcpServer = MCPBridgeServer(documentProvider: documentProvider)
let boundTransport = HTTPSSETransport(server: mcpServer, host: "127.0.0.1", port: Int(port))
transport = boundTransport
await mcpServer.registerCrossReferenceToolsIfAvailable()
try await boundTransport.start()
```

`release.yml` 新增的一步：

```yaml
- name: Allow reading swift-disassembler
  # Official builds resolve the private package swift-disassembler. The job's own token
  # cannot read it; this token is a fine-grained one with read access to that repository only.
  env:
    TOKEN: ${{ secrets.SWIFT_DISASSEMBLER_READ_TOKEN }}
  run: |
    git config --global \
      url."https://x-access-token:${TOKEN}@github.com/MxIris-Reverse-Engineering/swift-disassembler".insteadOf \
      "https://github.com/MxIris-Reverse-Engineering/swift-disassembler"
```

结尾的 Clean up secrets 一步同时删掉这条 git 配置。

`open-source-build.yml`：

```yaml
name: Open-source build
on:
  push:
    branches: [next]
  workflow_dispatch:
jobs:
  build:
    runs-on: xcode-27
    steps:
      - uses: actions/checkout@v4
      - uses: maxim-lobanov/setup-xcode@v1.7.0
        with:
          xcode-version: '27.2'
      - name: Build the app from RuntimeViewer.xcworkspace
        run: |
          xcodebuild build -workspace RuntimeViewer.xcworkspace -scheme "RuntimeViewer macOS" \
            -configuration Debug -destination 'generic/platform=macOS' \
            -IDEEnableNewPackagePIFBuilder=NO CODE_SIGNING_ALLOWED=NO
      - name: Build the tests of the packages with compile-time conditions
        run: |
          (cd RuntimeViewerCore && swift build --build-tests)
          (cd RuntimeViewerMCP && swift build --build-tests)
```

是否要额外安装 iOS / Mac Catalyst 平台，以 `release.yml` 的做法为准，实现时照抄。

`RunScript.sh` 的访问检查，只在没传 `--workspace` 时做；`--open-source` 遇到非开源的 `--workspace` 或显式的 `Debug-arm64e` 直接报错，开源构建默认用单独的 DerivedData（`/Volumes/DerivedData/RuntimeViewer/OpenSource`，没有这个卷时是 `<项目>/DerivedData/OpenSource`）：

访问检查按 git 的报错分成三种结果，`UpdatePackagesScript.sh` 用逐字相同的同一个函数：

```bash
# readable, denied (an authentication or permission failure) or unreachable
# (offline, a proxy, a timeout, a GitHub outage, which says nothing about access).
check_swift_disassembler_access() {
    local git_error_output
    if git_error_output="$(GIT_TERMINAL_PROMPT=0 git ls-remote --exit-code "$SWIFT_DISASSEMBLER_URL" HEAD 2>&1 >/dev/null)"; then
        SWIFT_DISASSEMBLER_ACCESS="readable"
        return
    fi
    if grep -qiE "could not read (Username|Password)|terminal prompts disabled|Authentication failed|Invalid username or password|Repository not found|Permission denied|returned error: (401|403)|HTTP (401|403)" <<<"$git_error_output"; then
        SWIFT_DISASSEMBLER_ACCESS="denied"        # RunScript.sh falls back to the open-source workspace
    else
        SWIFT_DISASSEMBLER_ACCESS="unreachable"   # RunScript.sh builds the official workspace and warns
    fi
}
```

`ArchiveScript.sh` 的检查：swift-disassembler 的 Swift 符号带着模块名，所以只看服务插件的二进制里有没有它的符号；剥离过符号的归档产物同样有效（已发布的 3.0.0 里还有 295 个）。归档流程在 SourceEditor 检查之后调用它（`--dry-run` 时不调），`--verify-cross-references <app>` 只跑这一项检查就退出。用 `grep -c` 而不用 `grep -q`：在 `pipefail` 下 `grep -q` 提前退出会让 `nm` 收到 SIGPIPE，整条管道判成失败：

```bash
plugin_binary="$app_path/Contents/PlugIns/RuntimeViewerServicePlugin.bundle/Contents/MacOS/RuntimeViewerServicePlugin"
symbol_count=$(nm -U "$plugin_binary" 2>/dev/null | grep -c "22CrossReferenceAnalysis" || true)
[[ "$symbol_count" -gt 0 ]] \
    || fail "official builds must carry cross references, and the service plugin has no CrossReferenceAnalysis code; build an official workspace (RuntimeViewer-Distribution or RuntimeViewer-Debug), which resolves swift-disassembler"
```

## 影响

### 用户可见变化

- 官方发布版：没有变化。交叉引用的所有入口照旧。
- 用公开源码在 `RuntimeViewer.xcworkspace` 里编的版本（或无访问权时的 `RunScript.sh`）：
  - **界面里不出现的入口**：Edit ▸ Find 下的三个交叉引用菜单项，Find 导航器的 Call Hierarchy、Callees、Type References 三种模式，各处右键菜单里的同名命令，Inspector 的 References 标签，Settings › Search 的 Cross References 一组，Report 的 Cross References 行，引导里介绍交叉引用的页。
  - **命令行**：`runtime-viewer-cli` 的 callers、callees、references、symbolicate、functions、disassemble 不出现在帮助里；直接调用时以 `crossReferencesUnavailable` 失败，并说明官方发布版才有。
  - **MCP**：Callers、Callees、TypeReferences、Symbolicate、Functions、Disassemble 六个工具不出现。
- 替代路径：要用交叉引用就装官方发布版。

### 可发现性

- README 新增 Building from Source 一节，写明交叉引用和 SourceEditor 只在官方发布版里。用户手册的 Find and Cross References、Command Line Interface、MCP Integration 三页开头各有一句说明，Troubleshooting 收一条「自己编的版本没有交叉引用」。
- 官方构建里功能默认开着，与现在一致；开源构建里没有可开的开关。

### 数据与配置兼容

- 设置里的三个交叉引用键（`isCrossReferencePreparationEnabled`、`crossReferenceResidentByteLimitMegabytes`、`maximumConcurrentCrossReferenceScans`）保留。开源构建只是不显示、不读它们，同一份 `settings.json` 在两种构建之间切换不丢值，不需要迁移。
- 派生数据不变：交叉引用本来就不存盘。

### 平台与最低版本

最低系统版本不变。iOS、越狱 iOS 与 visionOS 也走同一个开关：用 Debug 或 Distribution 工作区编的官方版照旧带交叉引用，用 `RuntimeViewer.xcworkspace` 编的同样隐藏入口。iOS 的入口都来自 AppCore（`FindMode`、`RuntimeObjectAction`），所以不需要单独改动。

### 发布

- 需要新的仓库 secret `SWIFT_DISASSEMBLER_READ_TOKEN`：一个只对 swift-disassembler 有只读权限的细粒度 token，所有者是 MxIris-Reverse-Engineering。用户建好之前，release workflow 解析依赖会失败。
- `ArchiveScript.sh` 解析与构建改走系统 git（`-scmProvider system`），归档后多一项检查。公证、entitlement、隐私清单与 Sparkle 都不变。
- 本地发版演练与 CI 一样，需要能读 swift-disassembler。两台 Mac 都已经能读。

## 落地步骤

1. **RuntimeViewerCore 改接 swift-disassembler 并分层**（已完成） —— 改动地图里步骤 1 的各行
   - 依赖：无
   - 行为：`crossReferencesAreAvailableOnlyWithTheSwiftDisassemblerTrait`、`installRegistersNoCommandWithoutTheTrait`、`clientMethodsThrowUnavailableInThisBuildWithoutDispatching`、`fileEnginesStillAnswerUnknownCommandInOfficialBuilds`、`modelsCompileWithoutCrossReferenceAnalysis`
   - 验收：在 `RuntimeViewerCore` 里：
     - 不带 trait 跑 `swift build --build-tests` → 退出码 0，`swift package show-dependencies` 里没有 swift-disassembler；
     - 不带 trait 跑 `swift test --filter RuntimeViewerCrossReferencesTests` → 退出码 0，可用性测试按开源配置通过；
     - `swift test --traits SwiftDisassembler --filter RuntimeViewerCrossReferencesTests` → 退出码 0，原有交叉引用测试全部运行并通过。
   - 证据：Ultra 上，开源配置 `swift build --build-tests` 退出码 0，`show-dependencies` 里 disassembler 0 次，`swift test --filter RuntimeViewerCrossReferencesTests` 退出码 0（21 tests passed）。
     官方配置 build 退出码 0；同一 filter 的 98 个测试里，`CrossReferencePreparationTests` 两条在一起跑时超时变红（已知的负载红灯，基线同样），单独跑该套件退出码 0（18 tests passed）。
     变异检查：去掉派发前的检查并照常注册，开源配置的三个行为测试变红。

2. **开关包、官方工作区与锁文件**（已完成） —— 改动地图里步骤 2 的各行
   - 依赖：步骤 1
   - 行为：`debugDistributionAndLocalWorkspacesResolveSwiftDisassembler`、`theOpenSourceWorkspaceNeverResolvesSwiftDisassembler`、`packageTestsTakeTheTraitThroughForwarding`
   - 验收：
     - 在 Ultra 上对 Debug 工作区 `xcodebuild -resolvePackageDependencies` → Resolved 列出 swift-disassembler；对 `RuntimeViewer.xcworkspace` → 不列。
     - 经 ssh 在 Ultra 上对 Debug 工作区跑原生 App 构建（`Debug-arm64e`、`CODE_SIGNING_ALLOWED=NO`：ssh 会话拿不到钥匙串，`RunScript.sh` 签不了名）→ 退出码 0，构建日志里 `RuntimeViewerCrossReferences` 的编译命令带 `-DSwiftDisassembler`。这一条同时验证非交互会话能经 Xcode 读私有仓库，以及 Xcode 工程 target 链接到的是打开了 trait 的模块。
     - 开源配置跑包级 `swift build` → `git status` 显示提交的包级锁文件不变（官方配置会写回 swift-disassembler 那一条，跑完还原，见提议方案「依赖版本」）。
   - 证据：Ultra 上 `-resolvePackageDependencies`：Debug 工作区退出码 0，列出 `swift-disassembler @ main (2a0e561)` 与 `RuntimeViewerOfficialBuild`；`RuntimeViewer.xcworkspace` 退出码 0，两者都不出现。
     Debug 工作区原生构建 `** BUILD SUCCEEDED **`，9 条 `RuntimeViewerCrossReferences` 编译命令带 `-DSwiftDisassembler`，服务插件里 `CrossReferenceAnalysis` 的符号 1,700 个。
     Packages、CommandLine、MCP 两种配置的测试退出码都是 0（9 / 1 / 1 与 9 / 1 / 11 个）。锁文件不钉 swift-disassembler 之后的证据见第 7 步。

C1. **检查点：官方构建的交叉引用照常可用**（已通过） —— 依赖：步骤 1、2
   - 验收：在 Ultra 上用带 trait 编出的 `runtime-viewer-cli`，以 `RUNTIME_VIEWER_CLI_HOST_DIRECTORY` 指向一个临时目录、起一个隔离的独立 host（不碰用户开着的 RV），对 My Mac 跑 `callers` 与 `disassemble`。两条都退出码 0，各有结果行，反汇编带 swift-disassembler 0002 的跳入来源注释。
   - 证据：`callers --image AppKit --scope image --limit 3 -- '-[NSView setNeedsDisplay:]'` → 退出码 0，3 行，其中 `-[NSView setWantsBestResolutionOpenGLSurface:]+0x68  messageSend  setNeedsDisplay: to NSView  exact`。
     `disassemble --image Foundation --name '-[NSOperation start]'` → 退出码 0，337 行，带 `; from 0x180bff38c` 这样的跳入来源注释。

3. **开源构建隐藏 App 与 AppCore 里的入口**（已完成） —— 改动地图里步骤 3 的各行
   - 依赖：步骤 1
   - 行为：`findModesLeaveOutCrossReferenceModesWhenUnavailable`、`objectMenusLeaveOutFindTypeReferencesWhenUnavailable`、`preparationNeverDispatchesWhenUnavailable`、`reportTreeHasNoCrossReferencesRowWhenUnavailable`、`inspectorHasNoReferencesTabWhenUnavailable`、`onboardingLeavesOutCrossReferencesWhenUnavailable`、`footerLeavesOutCrossReferencesWhenUnavailable` 与 `footerNamesCrossReferencesInOfficialBuilds`（`IndexingSettingsFooterTests`）、`officialBuildsKeepEveryEntry`
   - 验收：
     - 在 `RuntimeViewerPackages` 里，不带 trait 与带 `--traits SwiftDisassembler` 各跑一次 `swift test --filter 'RuntimeViewerAppCoreTests|RuntimeViewerAppUITests'` → 除已知红灯外全部通过。
     - 要你看：开源工作区编的 App 里，Edit ▸ Find、Find 导航器的模式路径、Inspector 的标签、Settings › Search 都没有交叉引用；官方版都在。
   - 证据：两种配置的全量（AppCore 1,246、AppUI 377 条）只红在已知红灯清单里的测试，逐个单独重跑都通过（实现者跑）；这一步改过的 14 个套件两种配置各重跑一次，退出码 0，151 条全过。
     开源工作区 App（`Debug`）`** BUILD SUCCEEDED **`，交叉引用模块的编译命令都不带 `-DSwiftDisassembler`；官方工作区 App（`Debug-arm64e`）同样成功（实现者跑）。
     界面：要你看（公司那台不编 RV，Ultra 经 ssh 签不了名、启动不了 App）。

4. **CLI 与 MCP**（已完成） —— 改动地图里步骤 4 的各行
   - 依赖：步骤 1
   - 行为：`crossReferenceSubcommandsAreHiddenFromHelpWhenUnavailable`、`crossReferenceSubcommandsAreListedInOfficialBuilds`、`aCrossReferenceSubcommandFailsWithCrossReferencesUnavailableWhenUnavailable`、`mcpToolListOmitsCrossReferenceToolsWhenUnavailable`、`mcpToolListIncludesThemInOfficialBuilds`、`helpNamesNoSwiftSectionCommand`（`HelpTextTests`）、`mcpToolListNamesNoSwiftSectionCommand`（`MCPToolListTests`）
   - 验收：
     - 在 `RuntimeViewerCommandLine` 里不带 trait `swift build` 出的 `runtime-viewer-cli`：`--help` 不列六个子命令；`callers -- '-[NSView setNeedsDisplay:]'` 以 `crossReferencesUnavailable` 失败，信息说明官方发布版才有。
     - 带 trait 编出的 `--help` 列出它们。
     - 两个包的测试在两种配置下退出码都是 0。
   - 证据：Ultra 上 CommandLine 两种配置各 146 个测试、MCP 开源 97 个与官方 107 个，退出码都是 0。
     开源版 `--help` 列出的交叉引用子命令 0 个、官方版 6 个；开源版 `callers -- '-[NSView setNeedsDisplay:]'` 退出码 1，`error: This build of RuntimeViewer does not include cross references; official releases do. [crossReferencesUnavailable]`。
     改前改后导出的六个 MCP 工具描述逐字节相同（50,016 字节，实现者比对）。

5. **构建脚本**（已完成） —— 改动地图里步骤 5 的各行
   - 依赖：步骤 2
   - 行为：`runScriptFallsBackToTheOpenSourceWorkspaceWithoutAccess`、`runScriptOpenSourceFlagForcesIt`、`archiveScriptStopsWhenThePluginLacksCrossReferences`、`updatePackagesStopsWithoutAccess`
   - 验收：
     - `./RunScript.sh --open-source --dry-run` → 打印的命令用 `RuntimeViewer.xcworkspace` 与 `-configuration Debug`。
     - 对官方工作区和开源工作区的产物各跑 `./ArchiveScript.sh --verify-cross-references <app>` → 前者通过，后者打出那条失败信息。
     - 以 `GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1` 去掉 git 凭据、模拟没有访问权，跑 `UpdatePackagesScript.sh --dry-run` → 停下并说明原因。
   - 证据：本机：`--open-source --dry-run` 用 `RuntimeViewer.xcworkspace`、`-configuration Debug`；去掉凭据后 `RunScript.sh --dry-run` 先警告再回退到同一组；有访问权时、或显式 `--workspace RuntimeViewer-Debug.xcworkspace` 时仍是 Debug 工作区与 `Debug-arm64e`；去掉凭据后 `UpdatePackagesScript.sh --dry-run` 退出码 1 并说明。
     Ultra 上两个工作区各编一次（都 `** BUILD SUCCEEDED **`）：官方产物的检查退出码 0（1,700 个符号），开源产物退出码 1 并打出失败信息（实现者跑）；本机对已发布的 3.0.0 跑检查退出码 0（295 个符号）。

6. **Tuist 工作区**（已完成） —— 改动地图里步骤 6 的各行
   - 依赖：步骤 2
   - 行为：`tuistWorkspaceBuildsCrossReferencesWithTheTrait`、`tuistCheckAcceptsTheNewTargetLists`
   - 验收：在 Ultra 上 `TUIST_SCRIPT_ROOT=… queued-build ./TuistScript.sh check` → 退出码 0；`./TuistScript.sh warm` 后直接对 `RuntimeViewer-Tuist.xcworkspace` 跑不签名的 `xcodebuild build`（`./TuistScript.sh build` 经 ssh 签不了名）→ 退出码 0，`RuntimeViewerCrossReferences` 的编译命令带 `-DSwiftDisassembler`。
   - 证据：Ultra 上 `./TuistScript.sh check` 改前退出码 1（缓存例外里的 `CrossReferenceAnalysis` 等已不是 MachOSwiftSection 的 target，swift-disassembler 不在 Tuist 里），改后退出码 0（本人复跑）。
     `warm`（Debug）后对 `RuntimeViewer-Tuist.xcworkspace` 不签名 `xcodebuild build` → `** BUILD SUCCEEDED **`，`RuntimeViewerCrossReferences` 的 6 条编译命令都带 `-DSwiftDisassembler`，swift-disassembler 的 7 个模块都编了，服务插件里 `CrossReferenceAnalysis` 符号 1,249 个（实现者跑）。
     开关包改成打开四个包后，原生 Debug 工作区的 App（`Debug-arm64e`）`** BUILD SUCCEEDED **`，Core、Architectures、AppCore、MCPBridge、CommandLineInterface 的编译命令都带 `-DSwiftDisassembler`（本人跑）。

7. **CI**（已完成，真正的工作流运行待合并后） —— 改动地图里步骤 7 的各行
   - 依赖：步骤 2、3、4、5；发版演练另需用户建好 secret `SWIFT_DISASSEMBLER_READ_TOKEN`
   - 行为：`openSourceWorkflowBuildsWithoutSecrets`、`releaseWorkflowResolvesSwiftDisassemblerWithTheToken`、`packageLockFileDoesNotPinSwiftDisassembler`
   - 验收（合并前做得到的替代检查；真正的工作流运行见检查点 C2 与「实测结果」）：
     - 两个工作流文件能解析，结构、action 版本与输入名与现有 release.yml 一致。
     - 在 Ultra 上用不带任何 git 凭据、包缓存为空的全新克隆，照 open-source-build.yml 的命令跑：App 构建、两个包的 `swift build --build-tests`、两个包的 `swift package resolve` 退出码都是 0，日志里不出现 swift-disassembler。
     - 在 Ultra 上用只含一条 `insteadOf`（把私有仓库的 HTTPS 地址改写成 SSH 地址）的空 git 配置，对 Debug 工作区 `xcodebuild -resolvePackageDependencies -scmProvider system` → 成功并列出 swift-disassembler；去掉这一条 → 因没有凭据失败。这证明 release.yml 那一步依赖的改写机制对 `xcodebuild` 生效。
   - 证据：两个文件经 `ruby -ryaml` 解析，6 步与 15 步，每步只有 `run` 或 `uses` 之一（本人跑）；开源工作流里没有 `secrets.` 引用。
     Ultra 全新克隆、无凭据、空缓存：App `** BUILD SUCCEEDED **`，Core `swift build --build-tests` 与 MCP 构建、Packages 与 CommandLine 的 `swift package resolve` 退出码都是 0，swift-disassembler 出现 0 次；改锁文件前同样的 Core 命令报 `Failed to clone repository … swift-disassembler`、退出码 1（实现者跑）。
     只含改写规则的配置下解析 Debug 工作区退出码 0、列出 `swift-disassembler @ main (2a0e561)`；去掉规则退出码 74（实现者跑）。

8. **文档**（已完成） —— 改动地图里步骤 8 的各行
   - 依赖：步骤 1–7
   - 行为：`everyDocumentDescribingCrossReferencesSaysOfficialBuildsOnly`、`wikiLinksResolve`、`pluginVersionBumped`
   - 验收：
     - 照 `wiki.yml` 的链接检查命令在本地跑 → 退出码 0。
     - `grep -rn "CrossReferenceAnalysis" AGENTS.md Documentations/Guides Documentations/ModuleMaps` 里不再有「来自 MachOSwiftSection」的说法。
     - 两份插件 manifest 的 `version` 一致且比改动前大。
   - 证据：在 `Documentations/Wiki` 下照抄 `wiki.yml` 的「Check links between pages」跑，退出码 0（本人复跑）。
     两份插件 manifest 都从 `1.7.0` 升到 `1.8.0`；AGENTS.md、Guides、Wiki、插件 skill、README 里不再有交叉引用来自 MachOSwiftSection 或与 `swift-section disassemble` 逐字相同的说法（本人 grep）。

C2. **检查点：两种构建端到端**（合并前部分已通过；开源工作流的运行待合入 `next`） —— 依赖：步骤 1–8
   - 验收：在 Ultra 上，开源工作区的 App（Debug）与官方 Debug 工作区的 App（`Debug-arm64e`）都不签名构建成功（ssh 会话签不了名，所以不用 `RunScript.sh`）。对两个产物跑 `ArchiveScript.sh --verify-cross-references` → 结果与构建种类相符；开源 workflow 在合入 `next` 后的第一次推送上通过。
   - 证据：功能分支末端 `9b5e9a9a`：开源 App `** BUILD SUCCEEDED **`（120 秒），官方 App `** BUILD SUCCEEDED **`（181 秒）。
     检查 `RuntimeViewer-Debug.app`（开源）退出码 1、报 `official builds must carry cross references…`；`RuntimeViewer-Debug-arm64e.app`（官方）退出码 0、`1700 CrossReferenceAnalysis symbols`（本人跑）。
     开源工作流的运行：待合入 `next`。

## 实测结果

收尾验证在 Ultra 上对功能分支末端 `0d0fde92` 跑，两种配置（不带 trait 与 `--traits SwiftDisassembler`）各一次。当时 Ultra 连不上 GitHub，代码经 git bundle 传过去，包测试加 `--skip-update` 用已有的包缓存：

| 范围 | 开源配置 | 官方配置 |
|---|---|---|
| RuntimeViewerCore `--filter RuntimeViewerCrossReferencesTests` | 21 条全过 | 98 条里 `CrossReferencePreparationTests` 两条在一起跑时超时（已知的负载红灯），单独重跑这一套全过 |
| RuntimeViewerCommandLine 全量 | 147 条全过 | 147 条全过 |
| RuntimeViewerMCP 全量（第三轮修复后） | 98 条全过 | 108 条全过 |
| RuntimeViewerPackages `RuntimeViewerAppCoreTests` 与 `RuntimeViewerAppUITests` | AppCore 1,247、AppUI 379 条；红的只有已知红灯：TitleActivityIndicator、ReportSharedByEngine 语料那条（基线必红），OwnerReportingTask 两条（满载才红，单独重跑见下） | 同样的条数；红的只有已知红灯：再加 FindCrossReference 的 Call Hierarchy、BackgroundWorkProcessActivity 的 120 秒超时（基线必红）与 SidebarImageListLoadWait 的书签那条（满载才红） |

- 满载才红的几组单独重跑：Core 官方配置 `CrossReferencePreparationTests` 18 条、Packages 开源配置 `OwnerReportingTaskTests` 4 条、官方配置 `OwnerReportingTaskTests` 与 `SidebarImageListLoadWaitTests` 6 条，退出码都是 0。
- 两种工作区的 App 构建在检查点 C2（`9b5e9a9a`）做过：开源 App 不带分析、检查失败，官方 App 带分析、检查通过（1,700 个符号）。之后的提交只改了包里的文字、测试、MCP 的启动顺序与脚本，包级构建与测试覆盖了它们；收尾时 Ultra 连不上 GitHub，App 没有重编。
- 没做的验证：开源工作流与发版演练在 GitHub 上的真实运行（工作流合入默认分支前触发不了；发版演练要等 secret）；界面上隐藏入口的目视检查（「要你看」）。

**合进 `next` 后的落地验证**（2026-12-15，Ultra，Xcode 27.2）：0131–0134 四篇与起始页最近对象的修复一起合进 `next`，MachOObjCSection 改钉推送后的 `next`。

- `RuntimeViewer-Debug.xcworkspace` 的 `RuntimeViewer macOS`（Debug-arm64e）与 `RuntimeViewer iOS`（generic iOS Simulator）、`RuntimeViewer-Local.xcworkspace` 的 `RuntimeViewer macOS`（Debug，编译参数带 `-DSwiftDisassembler`）都 `BUILD SUCCEEDED`。
- 开源工作区按 CI 的方式从空白解析（不带锁文件），编 `RuntimeViewer macOS`（Debug）`BUILD SUCCEEDED`，日志里没有出现 swift-disassembler。
- 官方配置（`--traits SwiftDisassembler`）的 AppCore 与 AppUI 全量：1,276 条与 386 条，与上面的 App 构建同时跑，13 个套件有失败。逐个单独重跑，只有 `TitleActivityIndicatorTests` 悬停时副标题那条仍红，它在基线上就红；其余 12 个套件全过。
- 合并时改过的 `RuntimeObjectActionTests`，连同 `IndexingSettingsFooterTests`、`CrossReferenceAvailabilityTests`，在开源与官方两种配置下单独跑都通过。

## 后续项

- MachOSwiftSection 0.29.0 发版、swift-disassembler 打出第一个 tag 后，RV 对两者改用版本号（`from:`）。到时 RuntimeViewerCore 对 MachOSwiftSection 的 `branch: "next"` 要一并改，否则根包的分支要求与 swift-disassembler 的版本要求要再核对一次能否解析。
- MachOKitExtensions 4.0.0、MachOObjCSection 下一个破坏性版本删掉各自冻结的交叉引用模块后，核对 RV 是否还引用它们。目前 RV 只经 swift-disassembler 间接用到。
- CLI 指南与插件 skill 里 `callers '-[NSWindow makeKeyAndOrderFront:]' …` 这类示例跑不通：以 `-` 开头的目标被当成选项，报 `Missing expected argument '<target>'`，要写成 `callers … -- '-[…]'`。原有问题，与本提案无关，另行修正示例或让解析接受它。
- 根 `AGENTS.md` 已达 83,499 字节，远超项目要求的「远低于 64 KiB」（改之前就是 79,965 字节）：Codex 只读前 64 KiB，后面的规则对它不可见。要把整段规则拆到子目录的 AGENTS.md，另做。
- 插件 skill 的失败码清单原本就漏了 `targetNotFound`，本提案只补了 `crossReferencesUnavailable`。
- `SourceCommandTests.attachByProcessIdentifier` 时有时无地失败（基线上 3 次挂 1 次）：`EngineManagerSourceResolver.swift:229` 把每个 attach 阶段经一个单独的 `Task` 转发，进度可能乱序到达，用户在 stderr 上看到的进度也会乱序。与本提案无关，另修。
- Tuist 工作区里 `RuntimeViewerCoreTests` 编不过：`ObjCIdleResolutionSessionTests.swift:8` 的 `@testable import ObjCIndexing` 报 `Unable to resolve Swift module dependency`。这个 import 来自 `next` 上已有的提交，推测是 Tuist 按 `-O`、关闭 testability 编第三方包所致，与本提案无关，测试 scheme 的 build-for-testing 因此没跑通。
- 发版前确认 GitHub secret `SWIFT_DISASSEMBLER_READ_TOKEN` 已建好（只读 swift-disassembler 的细粒度 token），并做一次发版演练；组织级 secret 列不出来，落地时不知道建了没有。没有它，发版工作流取不到 swift-disassembler。
- `RuntimeViewerServer.xcodeproj` 内工作区的锁文件在基线上就已过时（缺 capstone、swift-capstone、swift-type-indexing 等，swift-syntax 停在 601），本提案只前移了 MachOSwiftSection 一行。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-15 | Created as Draft | 交叉引用与反汇编的库从开源的 MachOSwiftSection 移进私有的 swift-disassembler，RV 要改接它，且只在官方构建里带这个功能 |
| 2026-12-15 | 档位：完整档 | 改的是构建与依赖结构、工作区分工与 CI |
| 2026-12-15 | 可选工序：用了带验收、独立方案对比、做小实验 | — |
| 2026-12-15 | 独立方案对比：差异 5 处，问用户 2 处，查证吸收 3 处，转小实验 1 处 | 两版的主体一致：模块保留、分析层按条件编译、隐藏入口、CI 取包。吸收的是：两个 `CodeFunction` 初始化方法要挪进分析层；用显式条件而不用 `canImport`；CLI 子命令隐藏但调用时明确报错。对方担心的 manifest 缓存转成了小实验 |
| 2026-12-15 | 开源构建隐藏全部入口 | 用户批准；保留入口、用时提示的做法被否：开源版会展示一个用不了的功能 |
| 2026-12-15 | RV 的分析层留在公开仓库 | 用户批准；搬进私有仓库要新建一个按路径依赖 RuntimeViewerCore 的私有包，构建链复杂得多 |
| 2026-12-15 | 现在就做，不等上游发版 | 用户批准；开源工作区现在就编不过，RV 也拿不到 MachOSwiftSection 之后的修复 |
| 2026-12-15 | CI 每次推送 `next` 按开源配置编一遍 | 用户批准；只给本地开关被否：开源配置平时没人编，会悄悄坏掉 |
| 2026-12-15 | 按工作区判定官方构建（trait 加开关包） | 用户批准。按检出目录判定被否：实验证实 Xcode 按 manifest 文本缓存，目录后出现会悄悄编出不带功能的版本；版本还要另记在 pin 文件里，每个 worktree 都要取一次 |
| 2026-12-15 | `RuntimeViewer.xcworkspace` 改作开源工作区 | 用户批准；贡献者打开名字最显眼的工作区就能编，维护者在 Xcode 里用 Debug 或 Local 工作区。另建一个开源工作区被否：要多维护一个工作区 |
| 2026-12-15 | 只按本机构建判断可用性 | 开源版连上官方 peer 也不显示；功能只属于官方构建，也省掉一套随来源变化的界面逻辑 |
| 2026-12-15 | CI 用新 secret `SWIFT_DISASSEMBLER_READ_TOKEN` | 两个私有仓库所有者不同，一个细粒度 token 跨不了所有者 |
| 2026-12-15 | swift-disassembler 先跟 `main` | 它还没有 tag；版本照常记在官方工作区的锁文件里 |
| 2026-12-15 | Accepted | 用户看过简报后批准，可以开始实现 |
| 2026-12-15 | 实现的可选工序：每步交给 subagent，照提案跑验收 | 步骤多、跨四个包与 App，当前会话装不下 |
| 2026-12-15 | `MemberAddressMatching`、`ObjectiveCMethodName` 挪到模块根，始终编译 | 它们不依赖私有库，却被始终编译的 `+SpanningCommands` 与 `RuntimeCrossReferenceTargetResolution` 用到；`ObjectiveCMethodName` 里唯一用 `CodeFunction` 的 `all(of:)` 拆进 `Analysis/` |
| 2026-12-15 | Core 的包级锁文件带上 swift-disassembler 的 pin | 这种形态在两种配置下 `swift build` 都不改写；不带时官方配置每次都会把它加回去（后来推翻，见下面「包级锁文件不钉 swift-disassembler」） |
| 2026-12-15 | 包级锁文件不钉 swift-disassembler | 第 7 步在没有凭据、没有缓存的全新克隆上发现：锁文件钉着的包，SwiftPM 在 trait 关着时也会去取，Core 的 `swift build` 因此失败；删掉这一行后同样的命令通过、也不再去取。开源能编过比维护者少还原一次锁文件更要紧 |
| 2026-12-15 | MachOSwiftSection 前移到 `next` 的末端 `ef87b106` | 删除交叉引用模块之后的第一个可用点就是末端，manifest 里的各项下限都没变 |
| 2026-12-15 | 两处改动提前到第 2 步：`MCPCrossReferenceToolTests` 整文件 `#if`，CLI 的 `CommandExecutor` 处理 `unavailableInThisBuild` | 前者在加了转交 trait 后不带 trait 就编不过，后者是第 1 步新加的 case 让穷尽的 `switch` 编不过；提前后每一步都能单独编过 |
| 2026-12-15 | 第 2 步与 C1 的验收改用不签名的原生构建和隔离的独立 CLI host | ssh 会话拿不到钥匙串，App 签不了名也就启动不了；独立 host 在自己进程里服务 My Mac，走的是同一套带 trait 的分析代码，也不碰用户在 Ultra 上开着的 RV |
| 2026-12-15 | 编辑区、Find 结果行的菜单与主窗口 action 的隐藏放在 AppCore，三个 App 视图控制器不改 | 它们已经只读 AppCore 的请求列表与 `crossReferenceRequest`，在那里判断一处就够，还能在两种配置下测到 |
| 2026-12-15 | 开源版的引导：欢迎页那一行改叫 Find Across Images，What's New 3.0 去掉 Cross References 一行 | 引导页同样不提用不了的功能 |
| 2026-12-15 | CLI 在解析目标之前先判断构建带不带分析 | 目标解析会先跑别的查询，开源版不先判断就报 `typeNotFound`，用户看不到「官方发布版才有」 |
| 2026-12-15 | MCP 的六个工具显式写名字，挪进扩展后排到工具列表末尾 | `toolNaming: .pascalCase` 只作用于服务器类型体内的工具；改前改后导出的工具描述逐字节相同，只有顺序变了，MCP 客户端不依赖顺序 |
| 2026-12-15 | 开关包与 Tuist 都打开四个本地包的 trait，不只 Core 的 | 另外三个包在工作区里是根包，自己的 trait 默认关着，它们检查转交的测试在 Xcode 与 Tuist 里会与 Core 不一致 |
| 2026-12-15 | Tuist 不需要补 define | Tuist 4.210.0 自己把打开的 trait 变成 `SWIFT_ACTIVE_COMPILATION_CONDITIONS`，并只链接 trait 已打开的 product（读了它的 `PackageInfoMapper`，也实测过） |
| 2026-12-15 | 第 7 步的验收改成合并前做得到的替代检查 | `workflow_dispatch` 要求工作流文件已在默认分支 `main` 上，新工作流合并前触发不了；发版演练要等 secret，而组织级 secret 列不出来、不知道建了没有。真正的运行留到合并后 |
| 2026-12-15 | 开源工作流加一步：无凭据 `swift package resolve` Packages 与 CommandLine | 官方配置的包级构建会把私有包的 pin 写回锁文件，Packages 自己的锁文件又没有测试能守，误提交时让 CI 报错 |
| 2026-12-15 | 文档里删掉「与 `swift-section disassemble` 逐字相同」的说法，改说出自 swift-disassembler | `swift-section` 已没有 `functions` / `disassemble`；与 swift-disassembler 命令行逐字相同没有实测，不写 |
| 2026-12-15 | 文档写明：CLI 帮助列不列交叉引用子命令看 CLI 自己的构建，调用能不能成看执行它的 host 的构建 | 可用性判断在执行命令的 host 进程里，App 开着时是 App，否则是 CLI 从自己的可执行文件拉起的独立 host |
| 2026-12-15 | 根 `AGENTS.md` 加了约 3.5 KB，没有压回 64 KiB 以下 | 改之前就已有 79,965 字节，超过 Codex 读取的 64 KiB；瘦身要把整段规则拆到子目录的 AGENTS.md，另做 |
| 2026-12-15 | 审查后：CLI 帮助与 MCP 工具描述不再拿 `swift-section` 对照，Settings › Indexing 的说明在开源版不提交叉引用 | `swift-section` 已没有 `functions` / `disassemble`；开源版不提用不了的功能，这一处原先漏了 |
| 2026-12-15 | 审查后：`OfficialBuildWorkspaceTests` 不再要求工作区与 Core 包级锁文件的 MachOSwiftSection 相同，改为检查开关包对四个包都打开 trait | `UpdatePackagesScript.sh` 只更新工作区锁文件，相等的要求会让下次更新依赖时测试变红；开关包少打开一个包的 trait 原先没有测试挡 |
| 2026-12-15 | 审查后：两个脚本区分没有权限与连不上 GitHub；README 写明怎样签名；手册改正自编 Debug 版设置不会带到发布版；MCPService 先记下 transport 再挂起 | 离线时原先会悄悄编出不带交叉引用的 App；贡献者原先会卡在签名；Debug 版设置在另一个目录；多出的挂起点加宽了已有的竞态窗口 |
| 2026-12-15 | 实现完成，待用户看过后收尾 | 自审三轮；收尾验证见「实测结果」；开源工作流与发版演练的真实运行待合并与 secret |
| 2026-12-15 | 锁文件手改，只动 MachOSwiftSection 与 swift-disassembler 两项 | 重新解析会顺带抬高别的 pin，或在有 LookInside monorepo 的 Mac 上掉掉 `lookinside-release` |
| 2026-12-15 | Implemented | 用户看过后要求收尾。合进 `next` 时与 0131、0132 有 5 处冲突，都两边保留着解：Indexing、Search 两个设置页保留 iOS 的文案并按构建隐藏交叉引用；`RuntimeObjectActionTests` 里 0132 新加的三条断言改成按构建计算 Find Type References。配套文档登记为根 `AGENTS.md`、三份使用指南、模块地图与用户手册，不另写；术语表新增「官方构建 / 开源构建」 |
| 2026-12-16 | 开源工作流改到 MacBook 上的自托管 runner | 落地后的第一次运行与重跑都没有 `xcode-27` 托管 runner 接单，排队 15 分钟后被取消，代码没开始编。用户选定改用自托管：MacBook 上登记了仓库级 runner，专用标签 `rv-open-source`；任务不读系统与用户级的 git 配置，保持「没有凭据」的前提，派生数据放进任务的临时目录。发版指南写明 runner 在哪 |
