# 代码库体检 2026-12-04（第二轮）

- **分支与提交**: `next` @ `d4c3b67f`（工作树有 1 个未提交文件 `RuntimeViewer-Local.xcworkspace/contents.xcworkspacedata`，是本机 Local 工作区的路径改动，不含源码）
- **范围**:
  - 改动集：自上一轮 `b843a603` 起 6 个提交，都是上一轮三条严重 bug 的修复（本地 socket、`FrameworkLoader`、设置文件留底）；
  - 轮转深审，约 2.4 万行：
    - 注入与 helper 一族 13 个模块：`RuntimeViewerDeviceInjection`、`RuntimeViewerSimulatorInstaller`、`RuntimeViewerRunningBoardSupport`、`RuntimeViewerServiceHelper`、`RuntimeViewerProcessEnumerationSupport`、`RuntimeViewerUtilities`、`RuntimeViewerObjC`、`RuntimeViewerHelperClient`、`RuntimeViewerInjection`、`RuntimeViewerArchitectures`、`RuntimeViewerCatalystExtensions`、`RuntimeViewerService`、`RuntimeViewerServer`；
    - `RuntimeViewerUI` 全部；
    - 上一轮没读到的高风险文件：Core 的 `LocalSocket/`、`SharedCache/`、`Export/`、`RuntimeImageLoadDiagnostician`，AppCore 的 `NamingWordCloud/`、`ContentTextViewModel`、`ReportViewModel`、`Exporting/`、`BatchExporting/` 等；
  - 全仓机械扫描
- **降级**:
  - 本机没有 `jscpd` / `pmd`，重复全靠人工判断；有 `swiftlint` 但仓库没有配置，没跑；
  - 子 agent 预算（8 个）用在 6 个查找和 2 个复核上，补漏由主线程做，没有独立复核；
  - `RuntimeInterfaceExportMetadata.swift` 只粗扫了强制解包等模式，没有逐行深审
- **对照已裁决清单**:
  - 跳过 CA.31–CA.34 与 rc4、PR119、PR106 各份裁决里涉及本轮范围的条目；
  - 上一轮体检未修的 CA.9、CA.10、CA.13、CA.15、CA.20–CA.27、CA.30 不重报；
  - rc4 审查的 M4.6 只是登记、未裁决，本轮因后果被低估而重新定级为 CA.39

编号接着上一轮，从 `CA.39` 起。

## 总评

机械可查的规则与上一轮完全持平，6 个修复提交的新增行没有命中任何检查式。上一轮修复本身没有引出新的严重 bug：复核时它们的两处疑点（唤醒连接在非回环地址上无效、停止与接受新连接之间的窄竞态）机制属实，但后果只是端口泄漏，记在「下一轮」。

这次轮转进了从没深审过的注入与 helper 一族，找到本轮最重的一条：

- **CA.39**：以 root 运行的 helper daemon 不校验调用方，本机任何进程都能借它以 root 身份读写删除任意文件、把任意 dylib 注入任意进程。这是本地提权。2026-04 的预发布审查（M4.6）和 2026-05 外部提交的 GitHub issue #53 都记过，至今未修。

其余五条严重 bug 里三条集中在导出：

- 同名镜像、同名对象互相覆盖；
- 写盘失败照样报成功。

结果都是用户以为导出完整，实际少了内容。

结构上，模拟器安装器整套用 SwiftUI 加 `@Observable`，与「SwiftUI 只用在设置页」「ViewModel 全放 AppCore」两条规则不符，`AppTargetBoundaryTests` 只扫 App target，所以没拦住。`RuntimeViewerUI` 里有一个 367 行、开关写死关闭的骨架屏文件。

**用户的裁决**：CA.39 是有意的设计，不修，登记进已裁决清单，以后不再报；CA.40–CA.44 要修，修复与验证见「严重 bug」一节末尾的「修复与验证」；建议不修的欢迎窗口一条（CA.46）用户确认不修。

## 严重 bug

### CA.39 helper daemon 接受本机任何进程的请求，可本地提权到 root

- **位置**: `RuntimeViewerCore/Sources/RuntimeViewerService/RuntimeViewerService.swift:25`
- **判定**: CONFIRMED
- **失败场景**: daemon 建 `HelperServer` 时没传 `codeSigningRequirement`。上游 swift-helper-service 的 `HelperServer` 默认值就是 `nil`，它的注释原文写着：`nil` 时「accepts any process on the machine」，而一个能往任意进程注入代码、又接受任何人请求的 daemon 是「a complete local privilege escalation primitive」。本机任意非特权进程按 Mach service 名连上来之后：
  - 发 `FileOperationRequest`（write / copy / move / remove），`FilesService` 直接执行 `fileManager.removeItem(at:)`、`data.write(to:)`，不检查路径和调用方，于是能以 root 写入、覆盖或删除任意文件（例如写 `/etc/sudoers.d/`）；
  - 发 `InjectApplicationRequest`，能以 root 把任意 dylib 注入任意进程；
  - 注入端点登记表同样对任何调用方开放，可以伪造或驱逐注入进程的端点（rc4 的 M4.6 原本只写了这一种后果）。
- **能复现吗**: 读代码确认，没有写攻击性的复现。触发条件只有「装了 helper」，用户用过一次 Attach to Process 就满足。
- **新的还是旧的**:
  - 自 2024 年 daemon 出现起监听器就没有签名要求（最早见 `8850d560`，2024-06-27）；
  - 文件操作请求最早见 `bb178c8d`（2025-03-26）；
  - 现在的写法来自 `d939d401`、`181217dd`（2026-05-23 / 24，拆成四个 `HelperService` actor）；
  - 所有发布版本与默认分支上都有。
- **用户裁决**: 不修。用户确认这是有意的设计，已登记进已裁决清单（CA.39），以后的审查与体检不再报；下面的分析保留，供需要时查阅。
- **值不值得修**: 体检时的建议是修。凡装了 helper 的用户都暴露在本机任何恶意进程面前，后果是 root 权限。修法两层：
  1. 监听器传入带 Team ID 的签名要求，只接受 RuntimeViewer 自己签名的 App、CLI 与服务；
  2. `FilesService` 只允许 App 真正用到的路径（目前只有 `/Library/Frameworks` 下两个载荷 bundle 与旧 helper 的 plist），按 PID 操作的处理函数再用 audit token 核对调用方。
  
  注意签名要求要覆盖所有合法调用方：App、内嵌的 `runtime-viewer-cli`、Catalyst helper，以及 Debug 构建（Debug 签名不同）。
- **以前修过吗**: 没修过，三次被记下：
  - 2026-04-10 的 v2.0.0-RC.4 审查登记为 M4.6（Major、未修，「作为一次整体加固处理」），只写了端点伪造；
  - 2026-05-03 外部贡献者提交 GitHub issue #53「Harden privileged XPC helper client validation」，写明了文件操作与注入两种后果，至今 open；
  - 本轮第三次。
- **同类实例**:
  - 内嵌 XPC service 的 `.service` 监听器与匿名监听器也传 `nil`（`RuntimeXPCServiceListenerConnection.swift:102`、`:108`），但 launchd 只让 App 自己 bundle 里的进程查到内嵌 service，匿名监听器要先拿到端点，不是同类（未复核）；
  - 注入载荷经 daemon 的端点登记表公布自己的监听端点（`RuntimeXPCMachServiceServerConnection.swift:28`），登记表开放，等于任何本机进程都能取到端点、连进被注入的进程，随 CA.39 一并修（未复核）。

### CA.40 模拟器安装器读子进程输出的写法会卡死

- **位置**: `RuntimeViewerPackages/Sources/RuntimeViewerSimulatorInstaller/SimulatorRuntimeViewerInstallerService.swift:195-205`
- **判定**: CONFIRMED
- **失败场景**: `runProcess` 先 `process.waitUntilExit()`，再 `readDataToEndOfFile()` 读 stdout 与 stderr。子进程输出超过管道缓冲（约 64 KB）就阻塞在写上、不退出，父进程卡在 `waitUntilExit()`，两边永远互等。最可能触发的是 `xcrun simctl list devices available -j`：每台设备约 400 字节，可用设备过 150 台左右（装了几个 runtime 的开发机）就超过。结果是 Simulator App Installer 窗口的模拟器列表永远刷不出来，这个 detached task 不能取消，`simctl` 子进程一直挂着。
- **能复现吗**: 机制确定；本机 `simctl` 的输出只有约 2.6 KB，没有触发。用一个输出 100 KB 的脚本代替 `xcrun` 就能写出变红的测试。
- **新的还是旧的**: 引入于 `5b754fb9`（2026-05-04，feat: add simulator app installer，PR #54），自 v2.1.0 起的发布版本与默认分支上都有。
- **值不值得修**: 修。改动很小：先读完两个管道（stderr 要另起一个读，或合并到同一个管道），再等退出。
- **以前修过吗**: 没有。
- **同类实例**: 全仓另外两处起子进程的写法都对：`UpdatePackagesCommand.swift:78-81` 先按行读完再等，`SIPChecker.swift` 只读到 EOF、不等退出。

### CA.41 批量导出时同名镜像写进同一目录，互相覆盖

- **位置**: `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/BatchExporting/BatchExportingProgressViewModel.swift:223-224`（名字来自 `BatchExportingCoordinator.swift:27` 的 `imageNode.name`）
- **判定**: CONFIRMED
- **失败场景**: 每个镜像的子目录只按 `image.name`（路径最后一段）命名，不去重，`createDirectory(withIntermediateDirectories: true)` 遇到已存在的目录也不报错。在列出 iOSSupport 镜像的引擎上（如 Catalyst）同时勾选两个 `WebKit`，或在文件夹模式里选两个同名 dylib，两者都写 `<目标>/WebKit/`，并发最多 8 个、很可能同时在跑：
  - 单文件格式下 `WebKit.h`、`WebKit.swiftinterface`、`README.md` 后写的覆盖先写的；
  - 目录格式下同名类型的文件也互相覆盖。
  
  完成页两行都标成功，用户静默丢掉一个镜像的导出。
- **能复现吗**: 读代码确认；`exportOne` 能在测试里直接调，可以写成变红的测试。
- **新的还是旧的**: 引入于 `0e0cd5e0`（2026-05-27，批量导出首版），v2.1.0 起的发布版本与默认分支上都有。
- **值不值得修**: 修。同名镜像在 Catalyst 引擎与文件夹模式里很常见。修法：遇到重名时用路径里能区分的上一级（或 `-2` 后缀）命名子目录。
- **以前修过吗**: 没有。
- **同类实例**: 见 CA.42（同一类机制在对象一级）。

### CA.42 目录格式导出时同名对象写成同一个文件

- **位置**:
  - `RuntimeViewerCore/Sources/RuntimeViewerCore/Export/RuntimeObject+Export.swift:30-73`（`exportFileName`）
  - `RuntimeInterfaceExportWriter.swift:31-33`
- **判定**: CONFIRMED
- **失败场景**: 目录格式的文件名取对象的 `displayName`，而 private 类型的 `displayName` 不带私有鉴别器（`RuntimeSwiftSection.swift:2231` 注释原文：「Display names are printed without discriminators」），写盘也不去重。同一镜像里两个源文件各有一个 `private struct Layout`，导出后只剩一个 `Module.Layout.swiftinterface`。两次写都成功，`succeeded` 与 README 里算两个。APFS 默认不分大小写，只差大小写的类名同样互相覆盖。
- **能复现吗**: 读代码确认；Core 的导出测试能直接构造两个同 `displayName` 的对象。
- **新的还是旧的**: 导出功能首版 `eab6cfdc`（2026-02-16）起就是这样，2026-11-05 的拆文件重构只是搬家。自 v2.0.0 起的发布版本与默认分支上都有。命令行 `export` 用同一个写盘函数，同样受影响。
- **值不值得修**: 修。Swift 镜像里同名 private 类型并不少见，丢的是导出内容本身，且没有任何提示。修法：同一组内文件名冲突时（按不分大小写比较）追加区分后缀，可借用已有的 `stableHash` 加上私有鉴别器或地址。
- **以前修过吗**: 文件名过长的冲突修过（`clampFileName` 在截断时加哈希），重名冲突没处理过。
- **同类实例**: CA.41。

### CA.43 导出写盘失败，App 仍报告全部成功

- **位置**: `RuntimeViewerCore/Sources/RuntimeViewerCore/Export/RuntimeEngine+Export.swift:121-134`；App 一侧：
  - `BatchExportingProgressViewModel.swift` 的事件循环（`phaseFailed` 落进 `default: break`）
  - `ExportingProgressViewModel.swift:109`
- **判定**: CONFIRMED
- **失败场景**: 写盘阶段抛错（单文件格式下目标目录无写权限、磁盘满）时，Core 只发一个 `phaseFailed(.writing, error)`，接着照常发 `.completed(result)`，`succeeded` 仍是没写出去的那些对象。
  - **批量导出**：不看 `phaseFailed`，收到 `.completed` 就把这一行标成成功；
  - **单镜像导出**：先把错误写进进度文字，紧接着被 `.completed` 覆盖成「N succeeded」并跳到完成页。
  
  用户看到「全部成功」，磁盘上一个文件也没有。
- **能复现吗**: 读代码确认；把目标目录设成只读即可在测试里触发。
- **新的还是旧的**: `phaseFailed` 引入于 `b5da29ef`（2026-03-27，fix: handle export write errors for C++ template filenames），自 v2.0.0 起的发布版本与默认分支上都有。
- **值不值得修**: 修。修法二选一：Core 在写盘失败时把对象记进 `failed` 再发 `.completed`；或 App 两侧把 `phaseFailed` 当成失败处理，照命令行的做法。
- **以前修过吗**: 命令行一侧处理对了：`CommandExecutor.swift:501` 收到 `phaseFailed` 就报 `exportFailed`。App 两侧从没处理过。
- **同类实例**: 只有这一个发 `phaseFailed` 的地方，三个消费方中两个漏了。

### CA.44 命名词云在语料构建被取消后永远转圈

- **位置**: `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/NamingWordCloud/NamingWordCloudViewModel.swift:357-358`
- **判定**: CONFIRMED
- **失败场景**: 词云等语料构建时，把 `.pending` 和 `nil` 一律 `continue`。窗口在 Building Corpus 时，用户在 Report 里点 Cancel（`FindCorpusCoordinator.swift:543` 把该项置为 `nil`），或点 Cancel All、Eject（`:704`、`:725` 清空整张表），或存储一侧取消构建（`:786`），之后这个镜像再不会有 `.built` 或 `.failed`，`for try await` 一直挂着。`buildingCorpus` 状态不显示 Retry（`NamingWordCloudViewController.swift:754`），窗口一直转圈，只有关窗或切换度量才能恢复。
- **能复现吗**: 读代码确认；ViewModel 在 AppCore，能用测试驱动 coordinator 置 `nil` 后断言状态。
- **新的还是旧的**: 引入于 `4cf4415d`（2026-11-18，词云 ViewModel 首版），随 v3.0.0-beta.10 发布，默认分支上没有。
- **值不值得修**: 修。触发靠用户在 Report 里点取消，路径正常可达；修法是把 `nil`（构建被撤）当成失败，显示 Retry。
- **以前修过吗**: 没有。
- **同类实例**: 全仓只有这一处 `case .pending, nil`。

### CA.45（待确认）命名词云导出的 JSON，文件头与内容可能对不上

- **位置**: `NamingWordCloudViewModel.swift:400`、`:514-532`
- **判定**: PLAUSIBLE
- **失败场景**: 偏好一变，`preferences` 立刻更新，`orderedWordCounts` 要等后台重算完才换，期间状态仍是 `.ready`，`exportedData` 不看状态，直接拿新偏好配旧计数。保存面板挡住本窗口的控件，所以现实路径是：
  - **跨窗口改偏好**：窗口 A 的保存面板开着时，在窗口 B 改偏好（偏好是各窗口共享的）；A 在重算完之前按 OK，JSON 头写 `ignoresCommonWords: false`，`words` 却仍剔掉了常用词。
  - **切换度量**：切到需要语料的度量时窗口更大：状态变成 `.buildingCorpus`，旧的类型计数却留着。
- **能复现吗**: 缺运行证据。要证实：测试里让重算挂起，期间调 `exportedData(as: .json)`。
- **新的还是旧的**: 同 CA.44，`4cf4415d` 起。
- **值不值得修**: 待确认。后果是导出文件自相矛盾，触发要两个窗口配合；可随 CA.44 一起顺手修（导出前等重算完成，或重算期间禁止导出）。
- **以前修过吗**: 没有。

### 修复与验证

CA.40–CA.44 由用户选定修复，在分支 `fix/codebase-audit-2026-12-04-2` 上，每条都先写复现测试、亲眼看它变红，再修。测试都在 Ultra 上跑（macOS 27.2，Xcode 27.2）。

| 编号 | 复现测试 | 修复前 | 修复后 | 修法 |
|------|---------|--------|--------|------|
| CA.40 | `SimulatorInstallerProcessTests` 两条（新测试目标 `RuntimeViewerSimulatorInstallerTests`）：子进程往标准输出或标准错误写 256 KB | 两条都卡到 20 秒期限，`runProcess` 不返回 | 0.09 秒通过 | 先读完两个管道再等退出；标准错误在另一个队列上读，两个管道互不等待 |
| CA.41 | `BatchExportingDirectoryNameTests` 三条 | 同名、只差大小写的镜像得到同一个目录名 | 通过 | `perImageDirectoryNames(for:)`：名字已被前面的镜像占用（不分大小写）时依次加 `-2`、`-3`……，且不占用别的镜像本来的名字 |
| CA.42 | `RuntimeInterfaceExportWriterFileNameTests` | 5 个对象写盘后只剩 3 份内容 | 通过 | 写盘函数 `uniqueFileNames(for:)`：同一组里重名的文件在扩展名前加 `-2`、`-3`……，超过 255 字节时截短名字主干 |
| CA.43 | Core 的 `RuntimeInterfaceExportWriteFailureTests`；AppCore 的 `ExportWriteFailureTests` 两条 | 目标目录只读时，Core 报「全部成功、0 失败」；批量导出那一行标成功，单个导出跳到完成页 | 通过 | Core 的成功数改为写到磁盘的接口数，某一组写失败时整组计为失败、其余组照写，写盘阶段仍报一次失败；App 两侧收到「阶段失败」即判这次导出失败（批量导出那一行标失败，单个导出弹出错误、不跳完成页），与命令行的处理一致 |
| CA.44 | `NamingWordCloudViewModelTests`「a corpus build withdrawn while the cloud waits on it…」 | 撤掉构建后 30 秒内一直停在 Building Corpus | 通过 | 等待中构建状态变成 `nil` 就抛错，窗口转为失败状态、出现 Retry |

- **为测试抽出的接口**：
  - `runProcess` 从私有实例方法改为 internal 静态方法，`SimulatorRuntimeViewerInstallerError` 从文件私有放宽为 internal；
  - 批量导出的目录命名抽成 `perImageDirectoryNames(for:)`，先保持原行为、确认测试变红再修；
  - 新测试目标同步进 `Tuist/ProjectDescriptionHelpers/LocalPackages.swift`，`./TuistScript.sh check` 通过。
- **回归范围**：
  - Core：`RuntimeViewerCoreTests` 整目标 942 条只红 1 条 `cancelBatchStopsPendingItemsAndEmitsCancelledEvent`；单独连跑三次 `RuntimeBackgroundIndexingManagerTests` 全过，属于满载才红的后台索引测试，与本次改动无关。
  - AppCore：整目标 1157 条红 13 条。其中 9 条是已知的既有红灯；另外 4 个套件（`ContentTextPipelineTests`、`MainViewModelLoadFrameworksTests`、`FindGenerationOptionsTests`、`FindSessionCorpusTests`）单独重跑，32 条全过。整目标跑时 Ultra 负载 43–62。
  - 命令行：导出相关的 29 条全过。
  - 没跑：AppUI、引擎管理等其余测试目标，改动不涉及它们。
- **CA.44 测试的时序**：要在 libobjc 的语料建完之前撤掉构建。测试先用 `#require` 确认构建仍在进行，否则带着明确的消息失败，不会因为构建先完成而误报通过。
- **行为变化**：
  - 导出结果的成功数与 README 的计数，改为写到磁盘的接口数；
  - 命令行在写盘阶段失败时照旧报 `exportFailed`；
  - 命令行技能文档（`AgentPlugins/runtime-viewer/skills/runtime-viewer-cli/SKILL.md`）补上重名后缀与 `Failed:` 的含义，插件版本 1.4.1 → 1.4.2。
- **锁文件**：改了 `RuntimeViewerPackages/Package.swift`，`swift build` 重写了 `RuntimeViewerPackages/Package.resolved` 的 `originHash`，并顺手把 Yams 从 6.2.2 抬到 6.3.0；Yams 已改回，只留 hash 的变化。

## 规则

### 新增违规（上次体检以来）

机械检查式在 6 个修复提交的新增行上没有命中；`Settings.swift` 新加的 `fileprivate static let shared` 合乎规则。判断类规则也没有新增违规；新增代码的结构问题见「重复代码」第一条。

### 存量计数

机械检查式（全仓）：

| 规则 | 本轮 | 上轮 | 变化 |
|------|------|------|------|
| `[unowned self]` / 旧式 Rx 订阅 / `strongSelf` / `layOut`、`setUp` | 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 | 0 |
| `print(` | 1（测试文件） | 1 | 0 |
| 手写 `Logger` / `OSSignposter`（排除 `///` 行） | 5（其中 Catalyst helper 一处已裁决 CA.34） | 5 | 0 |
| `#log` 手写 `[Tag]` | 15（都在 RuntimeViewerCore） | 15 | 0 |
| `static let shared` 不带 `fileprivate` | 4（都在 private 类型里，违规 0） | 4 | 0 |
| 单字母泛型参数 | 13 | 13 | 0 |
| 根 `AGENTS.md` 字节数（要求远低于 64 KiB） | 77,150 | 77,150 | 0，仍超出 |

判断类规则，本轮深审范围里的老代码只计数，不逐条列：

| 规则 | 模块 | 数量 | 说明 |
|------|------|------|------|
| SwiftUI 只用在设置页（根 `AGENTS.md`「Development Guidelines」1：「AppKit for all UI. SwiftUI only in the Settings pages」） | RuntimeViewerSimulatorInstaller | 1（5 个文件） | 主菜单 Simulator App Installer… 打开的独立窗口，`NSHostingController` 包 `SimulatorInstallerView`；引入于 `0a3ade46`（2026-06-28） |
| ViewModel 全放 AppCore、继承 `ViewModel<Route>`、用 RxSwift（`RuntimeViewerPackages/Sources/AGENTS.md`「every ViewModel of the apps」；根 `AGENTS.md`「RxSwift ViewModels」） | RuntimeViewerSimulatorInstaller | 1 | `SimulatorInstallerViewModel` 是 `@Observable final class`；`AppTargetBoundaryTests` 只扫 App target，没拦住 |
| 一文件一顶层类型（`RuntimeViewerCore/Sources/AGENTS.md`「Every top-level type gets a file named after it」） | RuntimeViewerCore | 2 | 上轮的 `RuntimeTypeIndexRequest`，加本轮的 `RuntimeEngineSpanningCommand.swift:25`（`RuntimeEngineSpanningProgressCommand` 与 `RuntimeEngineSpanningCommand` 同一个文件，`c425a08a`，2026-11-09，上一轮改动集漏看） |
| 标识符不缩写（全局指令「编码风格」） | RuntimeViewerCommunication | 6 | LocalSocket 里的 `addr`、`serverSocketFD`、`clientFD`、`socketFD` |
| | RuntimeViewerUI | 7 | `AreaSegmentedControl.swift` 的 `i`、`btn` 共 5 处；`RuntimeSourcePicker.swift:346`、`:355` 的 `y` |
| | App / AppCore | 2 | 上轮记的 `ext`、`dict`，未变 |

## 代码异味与层次

**导出全程不挡 App Nap**（效率）

- **位置**: `BatchExportingProgressViewModel.swift:282`、`ExportingProgressViewModel.swift:79`，以及 Core 的 `exportInterfaces`
- **问题**: `isWorkInProgress` 只由索引、语料、交叉引用、类型索引、手动加载五项合成（`RuntimeEngineBackgroundWork.swift:97-105`），导出不在其中。`indexImageForUser` 遇到已索引的镜像直接返回（`DocumentState+ManualLoading.swift:33`），于是导出已索引的镜像时，整个导出阶段没有任何 `BackgroundWorkProcessActivity`。`BatchExportingProgressViewModel.swift:206-207` 的注释说「keeps the app out of App Nap while the export runs」，与事实不符。
- **代价**: 根 `AGENTS.md` 要求 App 在等的长时间工作不让 App 进 App Nap。导出几十个框架时切走约 30 秒，服务进程降速 4–10 倍（项目文档的实测数字，本轮没重测）。
- **更简单的形状**: 导出期间持有一个 `ProcessInfo` 活动，或把导出计入 `RuntimeEngineBackgroundWork` 的进行中工作。
- **引入**: 上一次体检 CA.8 的修复（`bc112d20`，2026-11-17）让导出改走 `indexImageForUser`，只覆盖了索引那一段。建议修，改动小。

**`HelperServiceManager` 在 XPC 客户端模块里拼界面文案**（层次）

- **位置**: `RuntimeViewerPackages/Sources/RuntimeViewerHelperClient/HelperServiceManager.swift:141-146`、`:170-278`
- **问题**: 420 行的类同时管连接、安装状态机、版本检查、旧版卸载，还把「Legacy helper service detected. Click Uninstall to remove it.」这类给用户看的句子写进 `message` / `legacyMessage`。
- **代价**: 改一句措辞要动 XPC 客户端模块；状态与文案绑在一起，测试只能比对字符串。
- **更简单的形状**: manager 只暴露状态枚举，文案由设置页或 AppCore 的 ViewModel 拼。
- **引入**: 随 helper 客户端逐步长成，不是刻意保留；低优先，可随 CA.39 的修复一起整理。

## 重复代码

| 重复 | 位置 | 该合并到哪里 | 四问 |
|------|------|-------------|------|
| 设置文件「坏文件改名留底」照抄了 `ResilientFileStorage` 的隔离函数：同样的 `corrupted-<时间>` 命名、`-<attempt>` 递增、同一个 `DateFormatter`，约 30 行 | `RuntimeViewerSettings/Settings.swift:181-211` 对 `RuntimeViewerAppCore/Storage/ResilientFileStorage.swift:166-216` | 把隔离函数下沉到 `RuntimeViewerSettings`（AppCore 已依赖它），`fileManager` 作参数，两处共用 | 新增：上一轮 CA.38 的修复 `2c33d71e` 引入，注释自己写着「照 ResilientFileStorage 的做法命名」，靠注释维持同步。合并后行为不变。建议修 |
| 单个与批量导出的配置 ViewModel 约 70 行逐字相同：四个格式 Input、四个 `@UserDefault`、init 回填、四段订阅、四个 Output；两个进度 ViewModel 又各写一遍事件到阶段文案的映射（文案已分叉：「Preparing…」与「Preparing...」） | `Exporting/ExportingConfigurationViewModel.swift` 对 `BatchExporting/BatchExportingConfigurationViewModel.swift`；`ExportingProgressViewModel.swift:91-127` 对 `BatchExportingProgressViewModel.swift:250-285` | 抽一个「导出格式偏好」类型（存取加绑定），两个 State 各持有一份；阶段文案抽成一个函数 | 上一轮只记了 App 一侧两个配置页 ViewController 的重复，ViewModel 这一层是本轮补上的；加一种格式要改四个文件。合并要先给两个 State 抽共同协议，阶段文案统一会改掉其中一边的显示。建议随下一次改导出时合并 |
| 列进程的 `proc_listallpids` / `proc_name` / `proc_pidpath` 写了两份，约 20 行 | `RuntimeViewerCommandLine/.../Execution/ProcessDirectory.swift:42-66` 对 `RuntimeViewerDeviceInjection/RuntimeDeviceProcessEnumerator.swift:81-155` | 后者文件头写明「Cross-platform on purpose」，可让 CLI 改调它 | 两份各自正确（CLI 版用 `prefix` 截取，不会越界）；合并后 CLI 遇到拒绝时会从返回空列表变成抛错，名字回退也不同。低优先 |

`BatchExportingProgressViewModel.swift:105-117` 与 `:125-136` 两处 `group.addTask { await Self.exportOne(…) }` 的 9 个实参完全相同，抽成一个局部闭包即可，随上面第二条一起改。

## 死代码

| 位置 | 判定依据 | 四问 |
|------|---------|------|
| `RuntimeViewerUI/AppKit/NSView+Skeleton.swift` 整个文件（367 行），连同 `RuntimeViewerUsingAppKit/.../Base/ViewControllers.swift:105-111` 被开关挡住的分支 | 唯一的调用套在 `if usesSkeletonReplaceCommonLoading` 里，而它是写死 `false` 的 `private` 计算属性（`:41`），子类改不了；`ContentTextViewController.swift:156-158` 的另一处调用已注释掉。搜过全仓 `*.swift`（含 iOS target 与测试），方法都不是 `@objc`。`RuntimeViewerUsingAppKit/AGENTS.md` 也写着不要用 `NSView.showSkeleton(using:)` | 骨架屏首版 `f58978d7`（2025-12-25），开关 2025-12-28 关掉后再没打开；可删，删时连同开关与那段分支 |
| `RuntimeViewerServiceHelper/RVLegacyHelperTool.m:18-58` 与 `include/RVLegacyHelperTool.h:27` 的 `+installWithServiceName:error:`（SMJobBless 安装） | 搜过 ObjC 名与 `NS_SWIFT_NAME` 下的 Swift 名，只有 `uninstall` 被 `HelperServiceManager.swift:304` 调用 | 旧式 helper 只剩卸载用途；可删 |
| `RuntimeViewerHelperClient/RuntimeInjectClient.swift:173-184` 的 `registerInjectedEndpoint(pid:appName:bundleIdentifier:endpoint:)` | 全仓与 Org 目录都只有定义；真正发这个请求的是 `RuntimeXPCMachServiceServerConnection.swift:74` | 同一请求两个入口；可删 |
| `RuntimeInjectClient.swift:114-116` 的 `isInstalledServerFramework(for:)`；`installServerFrameworkIfNeeded`（`:153`）因此只是一行转发 | 无引用；`IfNeeded` 名不副实，PR106 裁决的是「安装前不检查」这一行为，不是这两个函数的去留 | 可删前者，后者改名或并入 `installServerFramework` |
| `RuntimeViewerHelperClient/HelperServiceManager.swift:407-410` 的 `performFileOperation(_:)` | 全仓只有定义与一份旧 Plan 文档 | 可删；修 CA.39 收紧文件操作时一起处理 |
| `RuntimeViewerSimulatorInstaller/SimulatorInstallerModels.swift:18-20` 的 `locationDisplay` | internal，SwiftUI 视图里也没有引用 | 3 行，顺手删 |

上一轮死代码各条本轮没有逐条复查，留给下一轮。

## 建议不修（用户确认后登记进已裁决清单）

用户已确认，登记为已裁决清单的 CA.46。

| 发现 | 理由 | 重新判断的条件 |
|------|------|---------------|
| CA.46 欢迎窗口按实时的最近文档列表取第 N 行，面板没刷新时双击可能打开另一个文件（`WelcomeController.swift:212`） | 复核确认机制成立，但只在一条低频路径上：打开一个读取很久的文件，读取期间从菜单再开欢迎窗口，文件恰在此时读完、插到列表最前。结果是打开错文件，不丢数据。修要么改 UIFoundation 的回调传 URL，要么在 `noteNewRecentDocumentURL` 之后刷新面板 | 欢迎窗口改为与文档窗口长时间并存，或最近文档列表的更新变得频繁 |

## 下一轮

- **够不上门槛、值得带证据再看的**（复核判 PLAUSIBLE，后果不是崩溃、丢数据或安全问题）：
  - `RuntimeDarwinSocketSystemCalls.swift:43-77`：上一轮 CA.37 的唤醒办法是连一下监听 socket 自己的地址。注入设备那条路（`.injectedTCP`，`RuntimeCommunicator.swift:181`）绑非回环地址，设备链路消失后自连发不到，`poll` 白等 1 秒，`accept` 不醒，监听描述符与端口不释放。证实办法：拔掉设备链路后调 `stop()`，看端口是否仍被占；
  - `RuntimeLocalSocketServerConnection.swift:206-250`：`acceptClient` 判过「没作废」之后到 `start()` 新连接之间不持锁，`stop()` 恰在这之间跑完时，已停止的服务端又发 `.connected`；
  - `RuntimeEngine+SharedCacheRelays.swift:47`、`:55`：跨 owner 的接口请求第 2 步用 `try`，owner（My Mac 的本地 service）重连期间整个请求报错，走不到后面的退路；同一函数 `:58`、`:88` 用的是 `try?`。
- **上一轮留下的两条已结案**：`RuntimeEngine+TypeNames.swift:55-63` 的重入与 `RuntimeSwiftSection.swift:2003-2007` 的整平台清缓存，机制都属实，但后果只是多做功（多广播一次、后台索引期间多重印几次），够不上门槛，不再跟踪。
- **`RuntimeViewerUI` 里只影响界面的 4 处（未复核，按门槛不报）**：
  - `TitleActivityIndicatorView.swift:386` 切换工具栏样式后，隐藏的进度环一直转；
  - `StatefulOutlineView.swift:130`、`:473` 收起父节点后子节点的展开状态丢失；
  - `AreaSegmentedControl.swift:266` 选中过的分段图标换不回来（只在 macOS 26 之前用）；
  - `NSView+Skeleton.swift:311` 淡出期间再显示被吞（文件本身是死代码）。
- **改动集只审过、从未整块深审的大模块**，下轮优先轮转：
  - Core：`RuntimeSwiftSection.swift`、`Sections/CPlusPlus/`、`Search/Corpus/RuntimeInterfaceCorpusStore.swift`、`File/`、`LocalService/`；
  - 交叉引用：`CrossReferenceQuery.swift`；
  - 引擎管理：注入设备与握手部分；
  - AppCore：`EditorArea/`、`FindSession`、`FindCorpusCoordinator`、Theme、Storage；
  - App：`FrameworkLoadViewController`、`NamingWordCloudViewController`、侧栏与 Inspector 各页、`EditorPaneViewController`、Attach Process；
  - SourceEditor bridge、iOS App；
  - CLI：`EngineManagerSourceResolver`、`SourceCatalog`、渲染器；
  - 设置：`TransformerSettingsView`；
  - AppUI：`EditorArea/JumpBar/`。
- `RuntimeInterfaceExportMetadata.swift` 只粗扫过；上一轮死代码清单的现状没有复查。
