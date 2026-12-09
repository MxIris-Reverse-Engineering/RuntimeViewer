# 0126 - Debug 构建里我们的 target 以 Swift 6.0 运行时为最低系统

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-09
- **最后更新**: 2026-12-09
- **所属愿景**: 无
- **关联提案**: [0120 - Debug 配置下优化编译第三方包](0120-optimized-debug-dependencies.md)
- **实现分支 / PR**: `fix/background-indexing-task-dealloc-crash`
- **配套文档**: 复盘 [`ResolvedIssues/2026-12-09-debug-back-deployment-thunk-context-overflow.md`](../ResolvedIssues/2026-12-09-debug-back-deployment-thunk-context-overflow.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

Debug 构建一启动，后台索引的第一批跑完就崩溃，报错是 `freed pointer was not the last allocation`。原因出在链接上：第三方包（按 `-O` 编）和 RuntimeViewerCore（按 `-Onone` 编）都调用了 `withTaskGroup` 等 Swift 并发 API，部署目标又都低于这些 API 进入系统的版本，于是各自生成一份同名的「向后部署 thunk」（back deployment thunk）。链接器按名字分别合并这些可合并的符号时，thunk 的代码留了 `-Onone` 那份，记录上下文大小的「异步函数指针」（async function pointer，下称 AFP）留了 `-O` 那份。调用方按 AFP 分配的上下文比代码实际用到的小，thunk 越界写坏了任务的内存分配链。

本提案只改 Debug 配置：把我们自己的 target 的部署目标抬到 Swift 6.0 运行时所在的系统版本（macOS 15.0、iOS 18.0、tvOS 18.0、visionOS 2.0）。这样这些 target 直接调用系统里的实现，不再生成 thunk；镜像里的这类 thunk 只剩第三方定义的，其中按 `-O` 编的各份完全一样。唯一的例外是保持 `-Onone` 的 IssueReporting，见决策日志。Release 和 Distribution 不变。另在 `./TuistScript.sh check --build` 里加一道检查：Debug 构建完，我们的目标文件里不得定义任何向后部署 thunk。

## 动机

- **每次启动都崩**：开着 Always Index（默认带 libswiftCore 等五个镜像）启动 Debug 版，第一批索引结束时进程就会 abort，栈顶是 `RuntimeBackgroundIndexingManager.runBatch(id:)`，位于 `RuntimeBackgroundIndexingManager.swift:646`（`await withTaskGroup`）。用户的 Tuist Debug 构建启动 3 次崩 3 次；从 `0cb622c7` 全新编的 Tuist Debug 构建，不打补丁也是第一批就崩。
- **出现时间对得上**：提案 0120 于 2026-12-02 起让 Debug 下的第三方包按 `-O` 整模块编（`Configurations/OptimizedDependencies.xcconfig`、`Tuist/Package.swift`）。在此之前所有模块都是 `-Onone`，各份 thunk 完全一样，合并后不会对不上。
- **隐患不止这一处**：同一个二进制里，被多个目标文件各生成一份的向后部署 thunk 还有 `withThrowingTaskGroup`（7 份）、`ThrowingTaskGroup.next(isolation:)`（5 份）、`TaskLocal.withValue`/`withValueImpl`（各 2 份）、`TaskGroup.next(isolation:)`（2 份）。哪一处的代码和 AFP 来自不同优化级别，哪一处就可能悄悄写坏任务内存，崩在离原因很远的地方。
- 只影响 Debug：Release 里所有模块都按 `-O` 编，同名 thunk 完全一样。

## 前期调研

- **崩溃的完整机制**（在 Tuist Debug 构建上用 llmdb 断在 `runBatch` 任务组返回后、释放上下文的那条 `bl swift_task_dealloc` 上，逐字节核对）：
  1. `runBatch` 调用 thunk 前，按 thunk 的 AFP 分配上下文：AFP 是 `async function pointer to back deployment thunk for Swift.withTaskGroup…`，第二个字记的大小是 **0x20**（用户构建 `0x31773a0`，全新构建 `0x3198110`）。
  2. AFP 指向的 thunk 代码是 `-Onone` 那份（入口先把 x1–x7 全部存到栈上）。它把为系统实现分配的上下文地址存到「本上下文 +0x20」处（`str x22, [x10, #0x10]`，x10 = 上下文 +0x10），越过了 0x20 的末尾。
  3. 紧接着分配的那块，块头正好在这个位置。块头里「前一块」的指针被改成了下一块的内容地址（实测：块头 `0x…99e0` 处的「前一块」变成了 `0x…99f0`）。
  4. thunk 恢复执行后释放这一块，分配器把「最后一块」设成这个坏掉的指针（任务对象 +0x70 处的 `lastAllocation` 实测为 `0x…99f0`，见 `swift/Runtimes/Core/runtime/StackAllocator.h` 的字段顺序）。`runBatch` 随后释放自己分配的那块时，分配器发现它不是最后一块，就调用 `swift_Concurrency_fatalError`。
- **对照实验**：同一份全新构建，在批次开始前用调试器把 AFP 的大小从 0x20 改成 0x30（只改进程内存），连续 4 批都正常走到 `finalize`；不改，第一批结束就崩。
- **被证伪的假设**（留档，解释为什么不是别的）：
  - 「双击根节点触发」：崩溃时所有线程栈里都没有侧栏代码，崩溃发生在批次收尾，不经界面操作同样会崩。
  - 「驱动任务对象被提前释放、内存被子任务复用」：开 MallocStackLogging 跑 `malloc_history`，驱动任务的地址只分配过一次（`launchBatch` 里的 `Task.init`），从未释放。
  - 「取消路径」：断点显示崩溃前取消相关的分支一次都没走，崩溃发生在正常结束的路径上。
  - 「增量构建不一致」：全新构建同样崩。
  - Swift 的 [#84793](https://github.com/swiftlang/swift/issues/84793)（`withCheckedThrowingContinuation` 的栈嵌套问题，6.3.1 已修）与此无关：本机是 Swift 6.4.2，且这里是两份 thunk 的合并问题。
- **为什么测试测不出来**：后台索引的 53 个 SwiftPM 测试反复跑 30 轮、Tuist 测试 scheme 的 51 个测试反复跑 20 轮，都没崩。SwiftPM 里所有模块都按 `-Onone` 编，各份 thunk 一样；Tuist 的测试包链接的模块组合和 App 不同。
- **截止版本**：`withTaskGroup` 与 `withThrowingTaskGroup` 都是 `@backDeployed(before: SwiftStdlib 6.0)`（`swift/stdlib/public/Concurrency/TaskGroup.swift:49`、`:173`），`SwiftStdlib 6.0` 对应 macOS 15.0、iOS 18.0、tvOS 18.0、watchOS 11.0、visionOS 2.0（`swift/utils/availability-macros.def:46`）。部署目标达到这些版本的模块直接调用系统实现，不生成 thunk。
- **我们哪些 target 低于这些版本**：四个本地包里只有 RuntimeViewerCore 声明了更低的系统（macOS 10.15、iOS 13、visionOS 1，`RuntimeViewerCore/Package.swift:63`），RuntimeViewerPackages、RuntimeViewerMCP、RuntimeViewerCommandLine 已是 macOS 15 / iOS 18。原生 target 里低于的有 `RuntimeViewerServer`（macOS 12.0、iOS 13.0、visionOS 1.0）、`RuntimeViewerSimulatorServer`（iOS 15.0），以及没有自己部署目标、沿用工程默认 macOS 11.0 的 target。
- **第三方里调用 `withTaskGroup` 的**：swift-subprocess、SourceKitD、FrameworkToolbox（`FoundationToolbox` 的 NotificationCenter 向后兼容实现）、swift-certificates（X509 OCSP）、JSONFoundation、swift-type-indexing。

## 提议方案

只在 Debug 配置（`Debug`、`Debug-arm64e`）里，把我们自己的 target 的部署目标抬到 Swift 6.0 运行时所在的版本：

- **原生工作区**：`Configurations/OptimizedDependencies.xcconfig` 里，在「我们自己的 target 恢复调试设置」那一组旁边，给 `RuntimeViewer*` 加上 `MACOSX_DEPLOYMENT_TARGET = 15.0`、`IPHONEOS_DEPLOYMENT_TARGET = 18.0`、`TVOS_DEPLOYMENT_TARGET = 18.0`、`XROS_DEPLOYMENT_TARGET = 2.0`。`runtime-viewer-cli`、两个 helper daemon target 已经是 macOS 15，不用加。
- **Tuist 工作区**：`Tuist/Package.swift` 的 `debuggableSettings`（四个本地包的 target 及其测试在 Debug 下的设置）加上同样四项。Tuist 不读 `OptimizedDependencies.xcconfig`，原生 target 只读自己的 xcconfig，而一个 target 不能 import 为更新系统编的模块，所以 import RuntimeViewerCore、又在 Tuist 里的两个 payload（`RuntimeViewerServer`、`RuntimeViewerSimulatorServer`）在自己的 Debug xcconfig 里写上同样的下限。第三个 payload、越狱版的 `RuntimeViewerMobileServer`（设置写在 `RuntimeViewerServer.xcodeproj` 里，iOS 15.0）不在 Tuist 里，原生构建靠 `[target=RuntimeViewer*]` 那几行覆盖。
- **检查**：`./TuistScript.sh check --build` 两个工作区都编完后，按我们 target 各自的 `*.LinkFileList` 取上次链接的目标文件（只留我们 target 自己目标文件目录里的条目），发现定义了异步向后部署 thunk（`…TwBTu`）的就报错并列出文件和符号；步骤见详细设计。

这样我们的目标文件不再定义这类 thunk，镜像里的 thunk 只来自第三方目标文件；按 `-O` 编的各份一致，保持 `-Onone` 的 IssueReporting 是残留的例外（决策日志 2026-12-09「自审第 1 轮」）。

### 非目标

- 不改 Release 和 Distribution 的任何设置，也不改第三方包的优化级别（0120 的提速保留）。
- 不为绕开 thunk 去改写调用点；唯一的例外是 `runBatch` 里多余的 `group.waitForAll()`，见改动地图与决策日志。
- 不给 Swift 官方提 issue（用户决定），只在项目文档里记录。
- watchOS 不在范围内：没有哪个 target 编 watchOS 产物。（tvOS 起初也列在这里，自审发现 iOS App 的支持平台含 tvOS，已纳入。）
- 不处理 IssueReporting 的 thunk：它是唯一保持 `-Onone` 的三方 target（`-O` 下编译器会崩溃），抬它的部署目标会让所有 import 它的三方包编不过。
- 不改动已经落地的提案 0120；它保持原样，`Configurations/AGENTS.md` 的背景说明同时指向两份提案。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Configurations/OptimizedDependencies.xcconfig` | 修改 | `[config=Debug*][target=RuntimeViewer*]` 加四条部署目标 | 原生 Debug 构建里我们的 target 不再生成 thunk | 1 |
| `Configurations/AGENTS.md` · *Optimized third-party packages in the Debug configurations* | 修改 | 加一条：Debug 下我们的 target 以 Swift 6.0 运行时为最低系统，写明原因和代价 | 规则写在它管的目录里 | 1 |
| `Tuist/Package.swift` · `debuggableSettings` | 修改 | 加同样四项部署目标 | Tuist Debug 构建与原生一致 | 2 |
| `Configurations/RuntimeViewerServer/Debug.xcconfig`、`Debug-arm64e.xcconfig`、`Configurations/RuntimeViewerSimulatorServer/Shared.xcconfig` | 修改 | Debug 下部署版本写成 macOS 15.0、iOS 18.0、tvOS 18.0、visionOS 2.0 | 两个 payload import RuntimeViewerCore，Tuist 下只读自己的 xcconfig；不抬就报「compiling for iOS 15.0, but module 'RuntimeViewerCore' has a minimum deployment target of iOS 18.0」 | 2 |
| `Documentations/Guides/TuistDevelopment.md` · *已知的坑* | 修改 | 记一条：混合优化级别下向后部署 thunk 合并不一致 | 维护 Tuist 描述时知道为什么有这四项 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/BackgroundIndexing/RuntimeBackgroundIndexingManager.swift` · `runBatch(id:)` | 修改 | 去掉任务组末尾的 `await group.waitForAll()` | `waitForAll()` 被编进调用方、按 Swift 5.1 的可用性编译，抬高部署目标后仍经 thunk 调 `awaitAllRemainingTasks(isolation:)`；任务组本来就会在 `withTaskGroup` 返回前等完子任务 | 2 |
| `TuistScript.sh` · `check_builds` | 修改 | 两个工作区编完后扫描我们 target 的目标文件 | 防止新代码或新 target 让 thunk 回来 | 3 |
| `Documentations/ResolvedIssues/2026-12-09-debug-back-deployment-thunk-context-overflow.md` | 新增 | 复盘：现象、定位过程、根因、证据、修法 | 下次看到同类报错能直接对上 | 4 |
| `Documentations/README.md`、`Documentations/Evolutions/README.md` | 修改 | 登记提案与复盘 | 索引规则 | 4 |

## 架构图

链接时发生了什么（Debug，同一个镜像 `RuntimeViewer-Debug.debug.dylib`）：

```text
Before
  RuntimeViewerCore objects   (-Onone, macOS 10.15)
      + withTaskGroup back deployment thunk   code needs ctx >= 0x28, AFP says 0x30
  FoundationToolbox / X509 / … objects   (-O, macOS 10.15)
      + withTaskGroup back deployment thunk   code needs ctx 0x20,     AFP says 0x20
  ld coalesces each weak hidden symbol on its own:
      thunk code  <- RuntimeViewerCore (-Onone)
      thunk AFP   <- a third-party object (-O)        => caller allocates 0x20, code writes at +0x20

After
  RuntimeViewerCore objects   (-Onone, macOS 15.0 in Debug)
      ~ calls libswift_Concurrency's withTaskGroup directly, defines no thunk
  third-party objects   (-O, unchanged)
      + withTaskGroup back deployment thunk   code and AFP from the same kind of object
  TuistScript.sh check --build
      + fails when an object of ours defines a back deployment thunk
```

崩溃时的数据流：

```text
runBatch (driving task)
  swift_task_alloc(AFP.size = 0x20)            -> ctxA
  back deployment thunk(ctxA)
    swift_task_alloc(...)                       -> ctxB, header right after ctxA's 0x20 bytes
    store ctxB at ctxA + 0x20                   -> overwrites ctxB.header.previous     (overflow)
    -> libswift_Concurrency withTaskGroup ... body ... returns
    swift_task_dealloc(ctxB)                    -> allocator.lastAllocation = corrupted previous
  swift_task_dealloc(ctxA)                      -> "freed pointer was not the last allocation", abort
```

## 详细设计

`Configurations/OptimizedDependencies.xcconfig`，放在 `RuntimeViewer*` 那组调试设置之后：

```xcconfig
// Our own targets call the Swift 6.0 concurrency entry points directly in the Debug configurations:
// a target below the Swift 6.0 runtime emits a back deployment thunk for withTaskGroup and its kin,
// the third-party packages built -O emit their own, and the linker coalesces a thunk's code and its
// async function pointer separately, so the -Onone code can end up behind the -O context size and
// overrun it (proposal debug-concurrency-thunk-deployment-floor).
MACOSX_DEPLOYMENT_TARGET[config=Debug*][target=RuntimeViewer*] = 15.0
IPHONEOS_DEPLOYMENT_TARGET[config=Debug*][target=RuntimeViewer*] = 18.0
TVOS_DEPLOYMENT_TARGET[config=Debug*][target=RuntimeViewer*] = 18.0
XROS_DEPLOYMENT_TARGET[config=Debug*][target=RuntimeViewer*] = 2.0
```

`Tuist/Package.swift`：

```swift
let debuggableSettings: SettingsDictionary = [
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "ENABLE_TESTABILITY": "YES",
    // As in Configurations/OptimizedDependencies.xcconfig: no back deployment thunk of ours next to
    // the third-party packages' -O ones (proposal debug-concurrency-thunk-deployment-floor).
    "MACOSX_DEPLOYMENT_TARGET": "15.0",
    "IPHONEOS_DEPLOYMENT_TARGET": "18.0",
    "TVOS_DEPLOYMENT_TARGET": "18.0",
    "XROS_DEPLOYMENT_TARGET": "2.0",
]
```

`TuistScript.sh` 的检查（`check_back_deployment_thunks`）：在 `check_builds` 里两个工作区都编完之后，对每个 DerivedData 目录：

1. 只在 Debug 配置下检查；依赖不优化（`TUIST_UNOPTIMIZED_DEPENDENCIES=1`）时跳过，那时所有模块都是 `-Onone`。
2. 读我们 target（`RuntimeViewer*`、`runtime-viewer-cli`、两个 helper daemon target）各自 `Objects-normal/<arch>/` 下的 `*.LinkFileList`，取上次构建实际链接的目标文件，只留位于我们 target 自己目标文件目录里的条目（原生 target 的清单里还列着包编出的 `.o`）；删掉或改名的源文件留下的旧 `.o` 不在清单里，不算。一个都没找到就失败。
3. 用 `nm -A` 读这些目标文件；`nm` 失败就失败，并列出它的报错。
4. 按行尾的「地址 类型 符号」找定义的、以 `TwBTu` 结尾的符号（异步 thunk 的异步函数指针），路径含空格也保持完整；有命中就 `warn` 列出「文件: 符号」并失败。

## 替代方案考量

- **Debug 下第三方包改回 `-Onone`**：所有模块优化级别一致，thunk 自然一样。否：撤掉 0120 的提速，索引、搜索语料和交叉引用回到 Release 的 3.4 倍耗时。
- **只在 `runBatch` 用 `if #available(macOS 15, iOS 18, visionOS 2, *)` 直接调系统实现**：改动最小。否：只修这一处；`withThrowingTaskGroup` 等 7 处多份副本的 thunk 仍可能对不上，下一次崩在别处更难查。
- **把第三方包在 Debug 下的部署目标抬高**：同样能让镜像里只剩一种 thunk。否：要动几十个第三方 target 和 Tuist 的二进制缓存（会让缓存整体失效重编），而我们自己低于 15 的 target 只有 RuntimeViewerCore 一个包加几个原生 target；`IssueReporting` 这类按 `-Onone` 留着的第三方 target 还得单独处理。
- **向 swiftlang/swift 报告并等修复**：这是工具链的问题（可合并的 thunk 代码和它的 AFP 被分别合并）。用户决定不报；等修复也不可控。
- **加编译器或链接器参数阻止合并**：没找到只对这类符号生效、又不影响别的弱符号的开关，不再追。

## 影响

### 用户可见变化

发布版用户没有变化。开发时：Debug 版启动后不再在第一批索引结束时崩溃。

### 可发现性

这是构建设置，规则写在 `Configurations/AGENTS.md` 与 `Documentations/Guides/TuistDevelopment.md`，`./TuistScript.sh check --build` 会拦下回归。

### 数据与配置兼容

无：不涉及设置、文档、缓存或钥匙串。

### 平台与最低版本

- 发布版的最低系统不变（RuntimeViewerCore 仍声明 macOS 10.15、iOS 13、visionOS 1）。
- Debug 版里我们的 target 要求 macOS 15、iOS 18、tvOS 18、visionOS 2：App 本身已要求 macOS 15，所以 macOS 上没有实际限制；Debug 版的注入 payload 不能再注入 iOS 18 以下的设备或模拟器（Xcode 27 已装不上 iOS 18 以下的模拟器运行时）。
- Debug 构建不再报「用了 macOS 15 / iOS 18 / tvOS 18 / visionOS 2 以下没有的 API 却没加 `#available`」这类可用性错误；SwiftPM 构建（`swift build` / `swift test`）和 Release 仍按包声明的最低系统编译，照旧会报。
- Debug 构建里可能多出一些「某 API 在 macOS 15 以前已废弃」的警告。

### 发布

无：不涉及权限、entitlement、公证或 Sparkle。

## 落地步骤

1. **原生工作区：Debug 下抬高我们 target 的部署目标** —— 改动地图第 1、2 行（已完成）
   - 行为：nativeDebugBuildOfOurTargetsDefinesNoBackDeploymentThunk
   - 行为：releaseBuildKeepsTheDeclaredMinimums
2. **Tuist 工作区：同样的设置，并核对原生 target** —— 第 3、4、5、6 行（已完成）
   - 行为：tuistDebugBuildOfOurTargetsDefinesNoBackDeploymentThunk
   - 行为：backgroundIndexingBatchesFinishWithoutCrashingInTheTuistDebugBuild（启动 Debug 版，开一个 My Mac 窗口，连续 4 批走到 `finalize` 不崩）
3. **`check --build` 加扫描** —— 第 7 行（已完成）
   - 行为：checkBuildReportsAnObjectOfOursThatDefinesABackDeploymentThunk（临时去掉第 2 步的设置时报错，恢复后通过）
4. **复盘与索引** —— 第 8、9 行（已完成）
   - 行为：resolvedIssueWriteUpRecordsTheMechanismAndTheEvidence

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-09 | Created as Draft | Debug 版启动后后台索引第一批结束即崩溃，定位为混合优化级别下向后部署 thunk 的代码与 AFP 被分别合并、上下文越界。 |
| 2026-12-09 | 选定修法 | 用户在三种修法中选了「Debug 下我们的 target 以 Swift 6.0 运行时为最低系统」：一次覆盖所有同类 thunk，又不动第三方包和 Tuist 缓存。另两种（第三方改回 `-Onone`、只在 `runBatch` 绕开）见替代方案。 |
| 2026-12-09 | 不向上游报告 | 用户决定不给 swiftlang/swift 提 issue，只在项目文档里记录。 |
| 2026-12-09 | 另起新提案 | 原打算补进 0120；0120 已落地，按规矩保持原样，改为另起本提案并在 `Configurations/AGENTS.md` 里同时指向两份。 |
| 2026-12-09 | Accepted | 用户批准，开始实现；iOS 家族（iOS 18.0、visionOS 2.0）按提案一起抬高。 |
| 2026-12-09 | 检查只看异步 thunk | 同步的向后部署 thunk（如 `AsyncStream.makeStream`）没有单独记录的上下文大小，各份自洽，不会出这个问题；检查只找异步 thunk 的异步函数指针（`TwBTu`）。`find -path` 的 `*` 会跨目录，把 DerivedData 目录名里的 `RuntimeViewer` 也算进去，改用按 target 目录名精确匹配的正则；找不到任何目标文件时也失败，免得布局变了检查悄悄通过。 |
| 2026-12-09 | 两个 payload 写自己的下限 | Tuist 构建报 `RuntimeViewerSimulatorServer` 以 iOS 15.0 编译、却 import 了 iOS 18.0 的 RuntimeViewerCore。Tuist 不读 `OptimizedDependencies.xcconfig`，原生 target 只读自己的 xcconfig，所以 `RuntimeViewerServer` 的 `Debug*.xcconfig` 与 `RuntimeViewerSimulatorServer` 的 `Shared.xcconfig`（按配置条件）写上同样的下限；原生构建里它们本来就被 `[target=RuntimeViewer*]` 那几行覆盖。 |
| 2026-12-09 | 去掉 `runBatch` 里的 `waitForAll()` | 抬高部署目标后，扫描仍在 `RuntimeBackgroundIndexingManager.o` 里找到 `TaskGroup.next(isolation:)` 与 `awaitAllRemainingTasks(isolation:)` 的异步 thunk。它们的截止版本也是 Swift 6.0，来源是 `waitForAll()`：它是 `@_alwaysEmitIntoClient`，函数体按自己声明的 Swift 5.1 可用性编进调用方，于是不论部署目标多高都经 thunk 调用；三方 `-O` 代码里也有同样的 thunk，隐患是真的。`withTaskGroup` 返回前本来就会等完子任务，这一句多余，去掉后我们的目标文件里不再有任何异步 thunk。偏离了「不改 `runBatch`」的非目标，非目标已相应改写。 |
| 2026-12-09 | 验证 | 本机 Tuist Debug 构建：`check_back_deployment_thunks` 对修复前的构建（用户那份）报出 RuntimeViewerCore 的 4 个目标文件、退出码 1，对空目录也失败；对修复后的构建报「1329 个目标文件都没有」、退出码 0。修复后的构建经 llmdb 启动、开一个 My Mac 窗口，连续 4 批走到 `finalize`，没有崩溃。 |
| 2026-12-09 | 自审第 1 轮 | 6 条发现。已修：不优化依赖时（`TUIST_UNOPTIMIZED_DEPENDENCIES=1`）检查误报，改为跳过；`nm` 读不了目标文件时检查静默通过，改为失败；路径带空格时列表残缺，改用按行尾解析；iOS App 支持 tvOS，补上 tvOS 18.0。不修：IssueReporting（唯一保持 `-Onone` 的三方 target，静态框架）仍定义 `TaskLocal.withValue`/`withValueImpl` 的异步 thunk，与 `-O` 的同名 thunk 并存，当前链接里 AFP 记的大小（0xb0、0x80）够代码用，但取决于链接顺序；要消除就得抬所有 import 它的三方包，或让它按 `-O` 编（编译器会崩），超出本提案，登记进已裁决清单。原生与 Tuist 的设置分在两个提交里，提交已推送，不为此强推。 |
| 2026-12-09 | 验证（原生） | Ultra 上用原生 `RuntimeViewer-Debug.xcworkspace` 带 `OptimizedDependencies.xcconfig` 编 Debug 成功，检查报 2091 个目标文件都没有异步 thunk；后台索引的 SwiftPM 测试每个反复跑 10 轮，全部通过。 |
| 2026-12-09 | 自审第 2 轮 | 复核：第 1 轮 6 条的处理全部成立。新发现 4 条：文档没跟上 tvOS 和检查的新写法，已修；网页版过时，按最终提案重新生成；检查会被删掉或改名的源文件留下的旧 `.o` 误报，改为读各 target 的 `*.LinkFileList`，只留我们 target 自己目标文件目录里的条目（原生 App 的清单还列着三方包编出的 `.o`，Ultra 上的原生构建先因此误报，过滤后通过）；四行是直接赋值、不取较大值，在 xcconfig 与 `Configurations/AGENTS.md` 写明更高的 target 要在后面单写一行。 |
| 2026-12-09 | 验证（Release 不变） | 原生 Debug 产物：RuntimeViewerCore 的 macOS 目标文件 `minos 15.0`，模拟器的 `minos 18.0`，模拟器 payload `minos 18.0`。`RuntimeViewerServer` scheme 带 `OptimizedDependencies.xcconfig` 取设置：Debug 为 macOS 15.0 / iOS 18.0 / tvOS 18.0 / visionOS 2.0，Release 为声明的 12.0 / 13.0 / 13.0 / 1.0。 |
| 2026-12-09 | 自审第 3 轮（最后一轮） | 复核：第 2 轮的网页版、`LinkFileList`、赋值说明三条确认修好；文档那条还差提案「提议方案」里检查的旧描述和改动地图的「三项」，已改。新发现：删掉或改名的整个 target 留在 `Check-*` 目录里的清单仍会被扫到，很少见、报错会列出路径，不修，在指南的报错对照里写明删掉 `Check-*` 目录重跑；越狱版 `RuntimeViewerMobileServer` 也 import Core，文档补上；「Release 不变」补了上面的验证。本轮的修改没有下一轮复审。 |
| 2026-12-09 | 实现完成，待用户看过后收尾 | 配套文档：复盘已登记在头部；规则写进 `Configurations/AGENTS.md` 与 `TuistDevelopment.md`，不另写使用指南。术语：「向后部署 thunk」只在这份提案、复盘与配置说明里用到，不进术语表。 |
| 2026-12-09 | 落地 | 用户看过后收尾：合进 `next`，编号 0126。合并后的 `next`（同时含 0125 的智能展开）在 Ultra 上重新验证：经 Tuist workspace 编 `RuntimeViewer macOS`（Debug、关签名）`BUILD SUCCEEDED`；后台索引相关的 Core 测试（后台索引、前台加载、搜索批次、shared cache 交接、索引移除）71 个全过。后续项：已裁决清单里不修的 DT.2（IssueReporting 的异步 thunk）、DT.6、DT.12。 |
