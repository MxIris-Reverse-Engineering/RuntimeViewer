# 2026-12-06 macOS 15 上 Mac Catalyst 服务一索引 UIKitCore 就崩：macOS 代码在 Catalyst 进程里的 `#available` 判断不可靠

**调查日期：** 2026-12-06
**修复落地：** 直接提交到 `next`：`RuntimeSwiftDemanglingRuntime`（RuntimeViewerCore）加服务插件初始化时的调用
**Severity：** Major —— macOS 15 上 Mac Catalyst 来源一碰带 Swift 符号的大镜像就断开，My Mac 不受影响
**触发场景：** 发 3.0.0 前在 macOS 15.5 虚拟机里用内嵌 CLI 查 `interface UIView --source catalyst --image UIKitCore`；App 界面里打开 Catalyst 下的 UIKitCore 一样会触发

---

## 一览

| 字段 | 内容 |
|---|---|
| **现象** | CLI 报 `The runtime service exited while handling this request. [imageLoadFailed]`，之后 `catalyst` 来源一直 `disconnected`；`RuntimeViewerCatalystService` 留下崩溃报告：`EXC_BAD_ACCESS`，`KERN_INVALID_ADDRESS at 0x0`，崩溃线程是 `swift-demangling.large-stack-worker`，最顶一帧 pc 为 0 |
| **影响范围** | macOS 15 及更早系统上的 Mac Catalyst 服务与 Catalyst helper：凡是走到 swift-demangling 的 macOS 26 路径的解码都会崩。macOS 26 及以后、以及所有普通 macOS 进程不受影响。`v3.0.0-beta.12` 的依赖与此相同，应该也有 |
| **根因** | 服务插件按 macOS 编译，却跑在 Mac Catalyst 进程里。swift-demangling 用 `#available(macOS 26, …, macCatalyst 26, *)` 挡住 `String.utf8Span`；插件里这个判断编译成 `_stdlib_isOSVersionAtLeast(26, 0, 0)`，在 macOS 15 的 Catalyst 进程里返回了成立，于是调用 libswiftCore 的 `$sSS8utf8Spans04UTF8B0Vvg`——macOS 15 的 libswiftCore 没有它，弱导入绑定为 0，一调用就跳到地址 0 |
| **Status** | **Fixed**（绕开；swift-demangling 一侧未改） |

---

## 怎么查到的

1. 崩溃报告的崩溃线程只有插件里的帧，最顶一帧在地址 0。用同一次构建的 dSYM 符号化：`StackSafeExecutor.execute`（`StackSafeExecutor.swift:96`）← `demangleAsNodeTransient` ← `DemanglingWave.start(rows:of:)`。
2. 反汇编崩溃返回地址前的几条指令：先 `bl` 一个桩，参数为 `(26, 0, 0)`；结果为真才继续，接着 `bl` 另一个桩，返回地址就是崩溃线程的 lr。`dyld_info -fixups` 查两个桩读取的 GOT 槽：前者绑定 `libswiftCore/_$ss26_stdlib_isOSVersionAtLeastyBi1_Bw_BwBwtF`，后者绑定 `libswiftCore/_$sSS8utf8Spans04UTF8B0Vvg [weak-import]`。
3. 对照 swift-demangling 源码，那正是 `DemangleInterface.swift` 里 `demangleAsNodeFromMangledText` 的 macOS 26 分支。同一台虚拟机里本机服务（普通 macOS 进程）解码 Swift 符号一切正常，说明判断只在 Catalyst 进程里出错。

为什么 `_stdlib_isOSVersionAtLeast` 在 macOS 15 的 Catalyst 进程里对 26 返回真，没有再往下查：结论只需要「这个进程里的 macOS 版本判断不能信」。

## 修复

`RuntimeSwiftDemanglingRuntime.prepareThisProcess()` 直接问运行时有没有导出 `String.utf8Span` 的 getter（`dlsym`），没有就打开 swift-demangling 的旧路径开关 `DemanglingRuntimePath.forcesLegacyPath`。开关打开后解码入口直接选旧路径，期间建的节点存储也记住用旧路径，swift-demangling 里三处 macOS 26 判断都不会再走到。服务插件的 `ServicePluginEntry.init()` 在任何解码之前调用它，五个服务进程都覆盖到；在普通 macOS 进程里这一步与 `#available` 的选择相同。

`RuntimeSwiftDemanglingRuntimeTests` 在 macOS 26 及以后确认这个符号名能找到：名字写错时所有进程都会悄悄走旧路径（变慢但不崩），这条测试会失败。

## 以后要注意

- **服务插件里的 `#available(macOS …)` 不可信**：插件在 Mac Catalyst 服务与 helper 里同样运行。要用新系统才有的 API，按「符号在不在」判断，或者像这里一样在进程入口统一选好路径。
- 根治应在 swift-demangling：它的 macOS 26 路径应按运行时能力而不是 `#available` 选择。记为 `Documentations/KnownIssues/2026-12-06-release-3-0-0-vm-findings.md` 的后续项。
