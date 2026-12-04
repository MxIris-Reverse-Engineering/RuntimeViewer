# 代码库体检 2026-12-04

- **分支与提交**: `next` @ `b843a603`（工作树干净）
- **范围**: 改动集——自上次体检 `0a0003b8` 起 428 个提交、约 520 个源码文件、约 2.8 万新增行，分四块各由一个查找 agent 审严重 bug（Core 一侧；AppCore；两个 App 与 SourceEditor bridge；AppUI、设置与 RuntimeViewerUI），另各一个审结构与冗余；全仓机械扫描。改动集已覆盖大部分模块，本轮不轮转
- **降级**:
  - 改动集太大，查找 agent 各读了所负责部分的约四到六成（按风险排序先读），没读到的文件列在「下一轮」；
  - 本机没有 `jscpd` / `pmd`，重复全靠人工判断；有 `swiftlint` 但仓库没有配置，没跑；
  - 子 agent 预算（8 个）用在 6 个查找和 2 个复核上，补漏由主线程做；补漏与复核中冒出的 CA.38 只经主线程核对，没有独立复核
- **对照已裁决清单**: 跳过 CA.11、CA.28、CA.29、CA.31–CA.34 涉及的区域；上次体检未修的 CA.9、CA.10、CA.13、CA.15、CA.20–CA.27、CA.30 不重报。CA.35 的重新判断条件已触发，见「建议不修」

编号接着上次体检，从 `CA.36` 起。

## 总评

机械可查的规则仍然守得住：`[unowned self]`、旧式 Rx 订阅、`strongSelf`、`layOut` / `setUp` 全仓为 0，其余计数与上轮持平。两个严重 bug 都是上次体检以来新引入的：

- **一个由上次体检的修复引入**：CA.17 的修复让本地 socket 服务端停止时不再立即关闭监听描述符。但在 Darwin 上，`shutdown()` 唤不醒阻塞在监听 socket 上的 `accept()`，结果端口泄漏，断开后再次 attach 同一进程失败；
- **一个是同类问题没跟上**：`FrameworkLoader` 用 `unowned` 持有文档，关窗后后台加载任务一恢复就让进程中止。`FindSession` 一个多月前因同一原因改成了 `weak`。

结构上变差的有三处：

- 根 `AGENTS.md` 涨到 77 KB，超过 64 KiB 的部分正好是整个「Code Style」一节，Codex 读不到；
- 单个与批量两个导出配置页、两个内容面板的右键菜单、CLI 与 MCP 的交叉引用胶水，又各多写了一份；
- `RuntimeEngineManager` 涨到 2,500 行。

最该先处理的是 CA.37（回归了上次体检修过的行为）和 CA.36（用户路径上的崩溃）。经用户选定，三条严重 bug（含待确认的 CA.38）都已修复，见「修复与验证」。

## 严重 bug

### CA.36 Load Frameworks 进行中关窗，进程中止

- **位置**: `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/FrameworkLoading/FrameworkLoader.swift:81`（`private unowned let documentState: DocumentState`）；起任务的地方：`MainViewModel.swift:193-194`、`FrameworkLoadViewModel.swift:98-118`、`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/App/FrameworkInstanceController.swift:54-56`
- **判定**: CONFIRMED
- **失败场景**: 在 My Mac 上 Load Frameworks，新窗口开在新的框架实例上，`load(frameworksAt:)` 在 `Task` 里等实例就绪（`waitUntilReady`）或等 `loadImage` 返回。这时用户关掉窗口：`DocumentState` 被释放，实例随即结束，等待中的请求以 `.instanceStopped` 返回。Task 恢复后进入 `setState`，读 `documentState.runtimeEngine`（`:295`）→ 读已释放的 unowned 引用，`swift_abortRetainUnowned`，整个 App 退出
- **能复现吗**: 复核从代码确认了每一环：
  - 三处调用方的 `Task` 只捕获 loader，关窗时没有任何地方取消它们；
  - 文档关窗后确实会释放（`FindSessionLifecycleTests.swift:22-33` 正是验证这一点的测试）；
  - `FrameworkInstanceController.closeIfTheInstanceNeverAnswers` 会强持有文档，但只持有到实例就绪，盖不住随后的加载阶段。

  没有实际运行
- **新的还是旧的**: 引入于 `628ee031`（2026-11-19，feat: load a window's frameworks through a loader that diagnoses refusals…），上次体检以来新出现；`main` 上没有
- **值不值得修**: 修。加载慢的框架、或诊断出错后走补救链时，用户关窗是很自然的操作，后果是整个 App 崩溃。修法与 `FindSession` 相同：改成 `weak var documentState` 并在每个 `await` 之后 `guard`；最好再在文档关闭时取消 loader 的任务
- **以前修过吗**: loader 本身没有修过。同类问题修过：`5746c2e0`（2026-10-08，fix(find): stop a session that outlives its document from reading it）把 `FindSession` 的文档引用改成了 `weak`。根 `AGENTS.md`「Closures & Self Capture」也写明 async 闭包里的 unowned 会在 `swift_abortRetainUnowned` 中止；这个新类型没有照做
- **同类实例**（未复核）: 其余 `unowned` 存储属性。
  - `RuntimeViewerAppCore/Base/ViewModel.swift:11`（`router`）
  - `Exporting/ExportingViewController.swift:26`（`router`）
  - `Main/MainToolbarController.swift:196`（`delegate`）
  - `RuntimeViewerSourceEditorBridge/InlineExpansionView.swift:32`
  - `DocumentState.swift:507`（`DocumentState` 自己持有的私有路由器，生命周期不会更长）
  - `RuntimeBackgroundIndexingManager.swift:29`（注释说明了批次期间如何保活）
  - `RuntimeEngine.swift:684`、`:694` 的 `[unowned object]` 在死代码里

  前五个都值得按「有没有 Task 或回调能活得比持有者久」逐个看一遍

### CA.37 本地 socket 服务端停止时唤不醒 `accept()`，端口泄漏，再次 attach 同一进程失败

- **位置**: `RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/LocalSocket/RuntimeSocketDescriptor.swift:60-73`；`RuntimeLocalSocketServerConnection.swift:304`（`stop()` 只调 `invalidate()`）
- **判定**: CONFIRMED
- **失败场景**: 沙盒 App 注入走本地 socket，App 一侧的服务端阻塞在 `accept()` 上等载荷连回来：一开始在等，载荷断开后也会回到这里。这时引擎被终止，例如 detach、被注入的 App 退出、注入超时。
  - `stop()` 只对监听描述符做 `shutdown()`，真正的 `close()` 要等进行中的调用，也就是这个 `accept()`，返回后才做；
  - Darwin 的 `soshutdown` 对没有连接的 socket 直接返回 `ENOTCONN`，什么也不做（`/Volumes/AppleOSS/distribution-macOS/xnu/bsd/kern/uipc_socket.c` 的 `soshutdown`），`accept()` 永远不返回；
  - 结果是监听描述符、一个 GCD 线程和服务端对象一直留着，端口一直被占。端口由目标进程算出，所以再次 attach 同一进程时 `bind` 报 `EADDRINUSE`。`RuntimeEngineManager.swift:989-995` 的注释描述的正是这个后果，当初的修法就是靠 `stop()` 立即关闭
- **能复现吗**: 复核读 xnu 源码与描述符的作废逻辑确认：`withDescriptor` 在 `accept` 期间一直把 `callsInFlight` 计为 1，`close` 等不到（`RuntimeSocketDescriptor.swift:67-71`）。守这条的测试 `RuntimeLocalSocketAcceptRetryTests.stoppingServerEndsAcceptLoop`（`:44-46`）用替换的系统调用，只比较停止前后的 `acceptCalls`，`accept` 永久阻塞时同样通过，所以看不出来。没有实际运行
- **新的还是旧的**: 引入于 `8ce48247`（2026-11-17，fix: four more findings from the 2026-11-16 audit），即上次体检 CA.17 的修复。修复之前 `stop()` 是 `shutdown` 后紧接着 `close`，Darwin 上 `close` 会唤醒阻塞的 `accept`。上次体检以来新出现；`main` 上没有
- **值不值得修**: 修。attach → detach → 再 attach 同一个 App 是正常操作，第二次会失败，直到重启 RuntimeViewer；每终止一个这样的引擎就漏一个线程和描述符。修法：
  - 监听描述符不走延迟关闭。CA.17 防的「关闭后号码被复用」只对数据连接的读写有意义，监听描述符在 `accept` 返回后只会被重新检查一次；
  - 或者改用 `poll` 加自管道（self-pipe）唤醒 `accept`；
  - 再补一条用真实 socket 的测试：停止后同一端口能立即重新 `bind`
- **以前修过吗**: 这个后果在 `2214167c`（2026-09-06）之前就修过，靠 `stop()` 立即关闭，`8ce48247` 把它冲掉了。上次体检报告里 CA.18 的修法说明写着「`stop()` 让阻塞的 `accept` 同样以 `ECONNABORTED` 失败」，这只在替换系统调用的测试里成立，在 Darwin 上不成立
- **同类实例**: 全仓只有这一处在监听 socket 上 `accept()`（`RuntimeDarwinSocketSystemCalls.swift:7`）。DirectTCP 与 Bonjour 用 `NWListener`，不受影响

### CA.38（待确认）设置文件读不出时，退出会用默认值整份覆盖它

- **位置**: `RuntimeViewerPackages/Sources/RuntimeViewerSettings/Settings.swift:165`（`.failed` 只记日志、沿用默认值）、`:218`（`flushSynchronously()` 无条件 `store.save()`）
- **判定**: PLAUSIBLE（主线程核对，未独立复核）
- **失败场景**: `settings.json` 整份解不开（文件损坏、截断，或暂时读不了）→ 本次会话用默认值。退出时（iOS 是进入后台时）`flushSynchronously()` 调 UIFoundation `SettingsStore.save()`，它不看有没有改动，直接编码当前值写盘 → 坏文件被默认值覆盖，没有留底。UIFoundation 对 `.failed` 的约定是「the stored data is left untouched」（`SettingsStore.swift:41-43`，0.53.1），RuntimeViewer 的退出 flush 打破了它。本期新加的旧 Generation Options 迁移会在 `.failed` 时也写值，把覆盖从退出时提前到启动约 1 秒后
- **能复现吗**: 机制从代码确认。触发条件窄：`MetaCodable` 的 `@Default` 在单个字段解不开时回退默认值，所以版本之间字段增减不会走到 `.failed`，基本只有非 JSON 或截断的文件才会
- **新的还是旧的**: 旧的。`.failed` 沿用默认值始于 `6f921828`（2026-08-14，采用 UIFoundation 设置），同步 flush 始于 `efc81c66`（2026-09-01）
- **值不值得修**: 待确认，倾向低优先修。文件已经坏了时损失有限；但如果「读不了」是暂时的，就会把好好的设置抹掉。改动很小：`.failed` 时先把原文件改名留底，比如 `settings.json.unreadable`，或者这次会话不写盘
- **以前修过吗**: 没有。设置迁移审查的 US.3 处理的是「还没加载就被首次编辑写回默认值」，不是读失败的情形

### 修复与验证

三条都由用户选定修复，在分支 `fix/codebase-audit-2026-12-04` 上：先红的测试在 `8f8255a7`，修复在 `697c99b0`、`3196f424`、`2c33d71e`。测试都在 Ultra 上跑（macOS 27.2，Xcode 27.2）。

| 编号 | 复现测试 | 修复前 | 修复后 | 修法 |
|------|---------|--------|--------|------|
| CA.36 | `FrameworkLoaderTests.loadOutlivingItsDocumentLeavesItAlone`（exit test，子进程里跑） | 子进程以 `SIGABRT` 中止 | 通过 | `documentState` 改为 `weak`，每次挂起之后重新读、不跨挂起持有；文档没了就不再做事（新增 `LoadOutcome.documentClosed`） |
| CA.37 | `RuntimeLocalSocketAcceptRetryTests.stoppingServerFreesItsPort`（真实 socket） | 同一 identifier 的第二个服务端 2 秒内一直 `EADDRINUSE` | 0.1 秒内通过 | 描述符记住自己是监听 socket，作废时在 `shutdown` 之后调新的 `wakeAccept(onListeningSocket:)`：连一下自己，接受循环取到这条连接后丢掉并结束，描述符随即关闭 |
| CA.38 | `SettingsUnreadableFileTests.unreadableSettingsFileIsKept` | 坏文件被默认值覆盖，没有留底 | 通过 | 读失败时先把文件改名为 `settings.corrupted-<时间>.json`，命名与「不覆盖已有留底」的规则照 `ResilientFileStorage` 对 `AppDefaults` 文件的做法 |

- **CA.37 的第一版修复无效**：它用 `getsockopt(SO_ACCEPTCONN)` 判断 socket 是否在监听，可 Darwin 的 `getsockopt` 不处理这个选项（返回 `ENOPROTOOPT`），唤醒从没执行，复现测试修复后仍是红的。改由描述符自己记住，第二版通过。
- **回归范围**：Core 的 `RuntimeViewerCommunicationTests` 全部 251 条通过；Packages 的 `RuntimeViewerSettingsTests`（102 条）、Load Frameworks 相关四组（32 条）与 `InjectedDeviceEngineTests`（12 条）全部通过。两个包的整套测试没有跑。
- **横向排查**：
  - CA.36：其余 `unowned` 存储属性逐个看过。`DocumentState` 自己的路由器、`InlineExpansionView` 的宿主视图、`MainToolbarController` 的 delegate 都由被引用方持有；`RuntimeBackgroundIndexingManager.engine` 有注释说明的保活；`ViewModel.router` 在 AppCore 里没找到「`await` 之后读 router」的写法。都没改。
  - CA.37：全仓只有这一个监听描述符。DirectTCP 与 Bonjour 用 `NWListener`。
  - CA.38：`AppDefaults` 的文件早由 `ResilientFileStorage` 隔离坏文件，`settings.json` 是唯一漏掉的。
- **文档**：根 `AGENTS.md` 没有加这三处行为（它已超过 64 KiB，见「规则」），写在代码注释里。上次体检报告里 CA.18 的修法说明「`stop()` 让阻塞的 `accept` 同样以 `ECONNABORTED` 失败」不成立，以本报告 CA.37 为准；旧报告不改写。

## 规则

### 新增违规（上次体检以来）

| 规则 | 位置 | 说明 |
|------|------|------|
| 根 `AGENTS.md` 要「well under 64 KiB」（根 `AGENTS.md`「Where the Rules Live」） | `AGENTS.md`，77,150 字节（上轮 67,618） | 超出 64 KiB 的部分是从「Code Style」到文件末尾：命名、访问控制、单例与依赖注入、Rx 写法、闭包捕获、日志、平台要求、文档、关键源码位置。用 Codex 时这些规则整节读不到。涨得最多的是「Build Settings」里的 Dependency floors 一段，约 8 KB，基本是历代版本下限的来历。把来历搬进 `Documentations/Guides/` 一篇、只留「当前下限 + 一句原因」，约省 6–7 KB；各 XPC service 的细节（「Application Targets」约 8 KB）搬去 `CommunicationAndEngineArchitecture.md`，两项做完即回到上限以内。另外 `RuntimeViewerUsingAppKit/AGENTS.md` 有 79,285 字节，Codex 是否截断子目录文件没有核实 |
| 一文件一顶层类型（`RuntimeViewerCore/Sources/AGENTS.md`「Every top-level type gets a file named after it」） | `RuntimeViewerCore/Sources/RuntimeViewerCore/TypeNames/RuntimeTypeIndex.swift:210` | internal 的 `struct RuntimeTypeIndexRequest` 被 `RuntimeEngine+TypeNames.swift:21`、`RuntimeSwiftSection.swift:2024` 使用，不属于例外；引入于 `635705a8`（2026-11-23） |
| 埋点只用 `@Signpostable` + `#signpostInterval`（全局指令「编码风格」） | `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/Content/ContentInterface+Theme.swift:16` | 主题化搬进 AppUI 时把手写的 `contentTextSignposter` 复制了一份，AppCore 那份（`ContentTextViewModel.swift:15`）还在 |

### 存量计数

| 规则 | 模块 | 本轮 | 上轮 | 变化 |
|------|------|------|------|------|
| 手写 `Logger` / `OSSignposter` | RuntimeViewerAppCore | 2 | 1 | +1（`SpecializationTypePickerViewModel` 随 ViewModel 搬家从 App 来） |
| | RuntimeViewerAppUI | 1 | 0 | +1（见上） |
| | App（RuntimeViewerUsingAppKit） | 0 | 1 | −1（搬走） |
| | RuntimeViewerServicePlugin | 1 | 1 | 0 |
| | RuntimeViewerCatalystHelper | 1 | 1 | 0（已裁决 CA.34，不算违规） |
| `#log` 手写 `[Tag]` | RuntimeViewerCore | 15 | 15 | 0 |
| `static let shared` 不带 `fileprivate` | RuntimeViewerAppCore / RuntimeViewerAppUI | 2 / 2 | 2 / 1 | 新增的 `AppRouter+UIKit.swift:20` 在 private 类型里，四处都属例外，违规为 0 |
| 单字母泛型参数 | 全仓 8 个模块 | 13 | 13 | 0 |
| `print(` | RuntimeViewerSourceEditorBridgeTests | 1 | 0 | +1，在测试文件 `ScopeGuideTests.swift:26` 里 |

判断类规则的存量（按模块计数，不逐条列）：缩写 2 处（`MainWindowController.swift:191` 的 `ext`，`SidebarRuntimeObjectBookmarkViewModel.swift:60` 的 `dict`）；AppCore 里只为「Mac 先用」而加的 `#if os(macOS)` 1 处（`SidebarRuntimeObjectViewModel.swift:401-405`，点击对象在 iOS 上走 `.selectAtRoot`）。

## 代码异味与层次

**`RuntimeEngineManager` 一个类管七件事**（`RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/RuntimeEngineManager.swift`，2,500 行，上轮约 2,240）

- **问题**：一个类同时管 Bonjour 发现与心跳、注入 socket 记录、镜像对账、代理服务器、文件引擎串行队列、Load Frameworks 实例、Catalyst daemon 可用性。本期新增约 470 行，后四项大多是新的。
- **代价**：每加一种源，就往同一个类里加状态字典和 seam，测试要构造整个 manager。
- **更简单的形状**：沿着已有的 `+PlatformServices` 继续拆，抽出 `RuntimeFileEngineRegistry`、`BonjourEngineDiscovery`、`InjectedEngineRecordStore`，manager 只做编排。属大型重构，要先写提案。
- **引入**：散在多次提交里，不是刻意保留。

**分享对象时，文件名与内容的语言对不上**（`MainWindowController.swift:190-203` 与 `MainViewModel.swift:396`、`:630-646`）

- **问题**：ViewModel 按界面语言登记数据类型（以 Swift 显示的 ObjC 类登记为 `.swiftinterface`），窗口控制器却按对象种类定标题和图标（ObjC 一律 `Name.h` 配 C 头文件图标）。分享预览因此显示一个装着 Swift 文本的 `.h`；最终落地的扩展名取决于分享服务看标题还是看类型，没有核实。
- **更简单的形状**：`SharingData` 直接带上算好的 `UTType`，窗口控制器用 `preferredFilenameExtension` 和 `NSWorkspace.shared.icon(for:)`，映射只留在 ViewModel 一处。
- **引入**：窗口控制器的分支是 `1ef1a6ce`（2025-11-21），本期加 C++ 时两边各补了一个 case。
- **建议**：修，改动小。

## 重复代码

| 重复 | 位置 | 该合并到哪里 | 四问 |
|------|------|-------------|------|
| 单个与批量导出的配置页，两份几乎逐行相同（234 行与 264 行，去缩进后只有 62 行不同） | `Exporting/ExportingConfigurationViewController.swift`、`BatchExporting/BatchExportingConfigurationViewController.swift` | `Exporting/` 下一个共用的格式选项视图，说明文字按单个或批量传入 | 上轮已记「两套向导」，本期因 C++ 分组两边各长 80 多行、滚动修复（`77bea528`）也改了两遍，变坏；建议随下一次改导出时合并 |
| AppKit 模板编辑器自写一份 `${…}` 正则、取名与光标回退 | `RuntimeViewerSettingsUI/Components/TransformerSettingsView.swift:413-421` 对 `TokenTemplatePlaceholder.swift:24-44` | 直接调 `TokenTemplatePlaceholder`，两者同一模块、无平台门 | 本期 iOS 版引入共享实现时没回头改 AppKit 那份，共享实现的注释自己写着「the two must agree」；只有共享那份有测试。建议修 |
| iOS 版 SourceEditor bridge 照抄 macOS 版的 `builtInThemeDictionary` 与 `setSource` 开头约 20 行（建 data source、先接 adjuster 再接 host、`symbolOccurrenceProvider.load`） | `RuntimeViewerSourceEditorBridge/UIKitSourceEditorBridge.swift:87-170` 对 `SourceEditorBridge.swift:112-215` | 共享的 `makeDataSource(source:languageIdentifier:)` 与主题加载函数 | 新增；macOS 版对接线顺序的修正（adjuster 先接）要人工同步。建议修 |
| 编辑栏的标签栏与跳转栏视图各有约 20 行相同的滚动边缘设置 | `EditorArea/EditorPaneViewController.swift:396-417` 与 `:566-587` | 一个共同的编辑栏基类 | 新增；低优先 |
| `symbolicate` 的地址解析两边分叉：输入 `4096`，CLI 当十进制，MCP 当十六进制 | `RuntimeViewerCommandLine/.../CommandLine/Subcommands.swift:303` 对 `RuntimeViewerMCP/.../MCPBridgeServer.swift:600-602` | `RuntimeViewerCrossReferences` 里一个共享的地址解析；交叉引用主体的 `description(of:)` 两边也近乎逐字相同，可一并移过去 | 各自都与自己的说明一致，不算违背文档；同一个地址在两个入口得到不同结果。上轮记的 CLI / MCP 分叉（PR112.17）因此又多了一块。建议修 |

**上轮「重复代码」各条的变化**：

- **两个内容面板的右键菜单**：变坏，两边又各加了交叉引用和 Generated Interface 两段，约 60 行近乎相同（`ContentTextViewController.swift:212`、`ContentSourceEditorViewController.swift:456`）。
- **设置重订阅循环**：又多 3 份手写的 `withObservationTracking` 递归：
  - iOS `ContentSourceEditorViewController.swift:191`
  - iOS `AppearanceController.swift:48`
  - `RuntimeEngineManagerSettingsFollower.swift:33`

  共享的 `Observable.tracking` 与 `SwiftNavigation.observe` 都在 AppCore 可用的范围内。换用后调度时机会变，所以只算 PLAUSIBLE，不单列。
- **DirectTCP / Bonjour 连接类、按需索引镜像**：没有变化。

## 死代码

| 位置 | 判定依据 | 四问 |
|------|---------|------|
| `RuntimeViewerMCP/Sources/RuntimeViewerMCPBridge/MCPBridgeProtocol.swift:52` 起：12 个 `MCP*Request` 类型与 `MCPGrepTypeInterfaceResponse`，约 150 行 | 每个类型名都在全仓 `rg -w` 过，只有定义；`MCPGrepMatch` 只被这个死掉的 Response 和测试引用。工具参数由 SwiftMCP 的宏生成，不经这些类型 | 自 `00db2d29`（MCP 换成 App 内的 HTTP 服务）起就没用，上次体检漏了；可删 |
| `RuntimeViewerAppUI/RuntimeObject/RuntimeObjectIcon+Image.swift:18,22,26,34`：`iconForGeneric`、`iconForSpecialized`、`iconForObjCImplementation`、`secondaryIcon(for:)` | 无调用方；Swift 静态方法、无 `@objc`；只剩两处过时的文档注释提到 `secondaryIcon(for:)`（`RuntimeObject.swift:55` 与一个测试） | 图标改由 AppCore 描述字形之后失去调用方；可删，顺带改那两处注释 |
| `RuntimeViewerAppCore/Main/MainViewModel.swift:97`、`:165`、`:617`：`Output.requestRestartConfirmation` 及其 relay | 唯一的 `accept` 在注释掉的代码里（`:215-226`），没人订阅 | 搬进 AppCore 时原样带来；与那段注释代码一起删 |
| `RuntimeViewerCore/.../TypeNames/RuntimeTypeIndex.swift:102`：`waitUntilSettled(_:)` | 生产代码与测试都无调用 | 新增即未用；可删 |
| `RuntimeViewerAppCore/FrameworkLoading/FrameworkLoadState.swift:19`：`isIdle` | 纯 Swift enum，无引用 | 新增即未用；可删 |

**上轮「死代码」各条的现状**：

| 状态 | 条目 |
|------|------|
| 已删 | `LoadFrameworksViewController` 与空 ViewModel；iOS 的 `compactSidebarCoordinator` 与 `completeTransition` |
| 仍在 | `setMessageHandlerBinding(forName:of:to:)` 两个重载；`RuntimeStdio*Connection`；`removeSection(for:)`；`InspectorRuntimeNodeViewModel`；`RuntimeMessageChannel.receivingBufferSize` |
| 仍在，多随搬家换了位置 | 大段注释代码：iOS `ContentTextViewController.swift:69`、`:96`，`InspectorPlaceholderViewModel.swift:5`，`MainViewModel.swift:215`，`MainToolbarController.swift:11`，macOS `ContentTextViewController.swift:153` |
| 上轮误报 | `FilterEngine.filter(context:items:)` 与 `FilterableItem`：`SidebarRuntimeObjectCellViewModel.swift:148` 一直在调用 |

## 建议不修（用户确认后登记进已裁决清单）

本轮没有建议不修的发现。另外，上轮的 CA.35（App target 里有 ViewModel）的重新判断条件已经成立：规则改为 ViewModel 全放 AppCore（提案 0096，`AppTargetBoundaryTests` 把关），App 与 iOS target 里一个不剩。经用户确认，已裁决清单里这一条改为「已解决」。

## 下一轮

- **从未深审的模块**（下轮优先轮转）：`RuntimeViewerUtilities`、`RuntimeViewerDeviceInjection`、`RuntimeViewerSimulatorInstaller`，以及本轮补进账本的四个小模块：`RuntimeViewerObjC`、`RuntimeViewerProcessEnumerationSupport`、`RuntimeViewerRunningBoardSupport`、`RuntimeViewerServiceHelper`。`RuntimeViewerUI` 只细读了约 1,400 / 7,500 行（`ToolbarActivityView`、`RuntimeSourcePicker`、`TitleToolbarItem`、`HUDView` 没读）。
- **改动集里没读到的高风险文件**：
  - Core：`RuntimeSwiftSection.swift`（Break Long Types、按调用传入选项）、`Sections/CPlusPlus/` 的打印与树构建、`RuntimeImageLoadDiagnostician.swift`、`CrossReferenceQuery.swift` 的新查询、`RuntimeLocalSocketConnection.swift` 数据连接一侧、`Export/*`、`SharedCache/RuntimeEngine+SharedCacheRelays.swift`；
  - AppCore：`NamingWordCloudViewModel`、`NamingWordCounter`、`ContentTextViewModel`（大改）、`ReportViewModel`、`ImageLoadDiagnosisPresentation`、`RuntimeFileDependencyCaches`、`Exporting/*` 与 `BatchExporting/*`、`WelcomeWindowPolicy` / `OnboardingPolicy`；
  - App：`FrameworkLoadViewController`、`NamingWordCloudViewController`、`NamingCompoundWordsViewController`；bridge 的 `SourceEditorBridging.swift`、`InlineExpansionView.swift`；iOS 的 `MainCoordinator`、`MainSplitViewController`、`SourceEditorBridgeProvider`；
  - AppUI 与设置：`TransformerSettingsView.swift`、`EditorArea/JumpBar/` 三个新文件、`OnboardingPage+TemplateContainer.swift`。
- **够不上本轮门槛、值得下轮带着证据再看的**（机制真实，危害或触发待证实）：
  - `RuntimeEngine+TypeNames.swift:55-63`：actor 重入可能给同一引擎注册两个类型索引监听，一批索引完成后广播两次，内容区重取两次；
  - `RuntimeSwiftSection.swift:2003-2007`：任一镜像的类型索引批次完成都会清空同平台所有 Swift section 的接口缓存，不管名字有没有变；后台索引期间可能反复重新打印，要数日志 `Type-name resolution changed, clearing interface cache` 才能定；
  - iOS 模板输入框 `TokenTemplateTextField+UIKit.swift:117-140` 不看 marked text，中文输入法拼写可能被打断；
  - `WelcomeController.swift:212`：按旧行号取最近文档，窗口开着时列表重排可能打开另一个文件。
