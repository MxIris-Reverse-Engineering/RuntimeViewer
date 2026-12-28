# RuntimeViewerInjection 模块地图

- **核对基准**: `be8e9fd5`（`next`，提交于 2026-12-08）——下面每个 `file:line` 与数字都对照过这个 commit，之后的改动从这里对账
- **所属**: [RuntimeViewerCore 包总览](README.md)
- **规则**: 根目录 `AGENTS.md` 的 *Injection commands* 一节与 Development Guideline 第 8 条、`RuntimeViewerCore/Sources/AGENTS.md`（每个命令声明路由）
- **提案**: [0047-open-command-registry-and-injection-module](../../Evolutions/0047-open-command-registry-and-injection-module.md)（命令表对外开放、注入搬出 Core）；越狱真机注入 0043、载荷反向连接 0044、阻止进程被挂起 0045

## 这是什么

进程注入的五条引擎命令：能力查询、进程列表、App 图标、注入、停止保活（9 个文件、941 行，平铺没有子目录）。模块里还有线上类型与服务协议 `RuntimeInjectionService`，但**不带实现**：真正注入的代码由各平台的 App 层提供并交进来。

它是第一个**命令扩展**，后来的交叉引用照它的样子写。要写新的命令扩展模块，从这里读起。

为什么不放进 Core（`RuntimeViewerCore/Package.swift:78`、`RuntimeViewerCore/Sources/RuntimeViewerInjection/RuntimeInjection.swift:5`）：注入在 iOS 上靠 MachInjector、在 macOS 上靠特权 helper daemon，而 Core 还要编给 watchOS、tvOS、visionOS；注入的载荷部署到 iOS 15 / macOS 10.15，低于应用层包的下限，所以留在这个包里。

## 边界

- **依赖**：`RuntimeViewerCore`（命令机制）、`RuntimeViewerCommunication`（生成反向连接地址时要连接的地址信息）、FrameworkToolbox（`#log`）。
- **谁用它**：AppCore 的 Attach to Process 与工具栏的 Attach 按钮；`RuntimeViewerDeviceInjection`（越狱 iOS 上 `RuntimeInjectionService` 的实现，在 `RuntimeViewerPackages`）；`RuntimeViewerEngineManagement`；每个服务引擎的进程在入口调 `install()`。

## 代码在哪

```
RuntimeViewerCore/Sources/RuntimeViewerInjection/
├── RuntimeInjection.swift                 install(service:)，进程级的 service
├── RuntimeInjection+CommandNames.swift    5 个线上短名
├── RuntimeInjection+Commands.swift        5 个命令 struct（嵌套在 RuntimeInjection 下）
├── RuntimeEngine+Injection.swift          injectionTargetsRunOnThisMachine 与 5 个调用方 API
├── RuntimeInjectionService.swift          服务协议，部分方法带空的默认实现
├── RuntimeInjectionAvailability.swift     能力查询的答案；没有服务时按平台回答
├── RuntimeProcess.swift                   远端进程列表的一行，带能否注入
├── RuntimeProcessInjectionResult.swift    注入结果：区分失败原因，不抛错
└── RuntimePayloadRendezvous.swift         反向连接的地址与认领令牌，写成 rendezvous.json 放在载荷旁边
```

## 关键流程

### 1. 安装与登记

1. 每个服务引擎的进程在入口调一次 `RuntimeInjection.install(service:)`；传 `nil` 不会清掉已记下的服务，所以两次调用的先后无所谓 — `RuntimeInjection.swift:51`
2. 它经 `addCommandExtension(named:install:)` 登记 5 条命令 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/Commands/RuntimeEngine+CommandExtensions.swift:38`
3. 之后每建一条连接，这 5 条命令跟在 Core 的内置命令后面装上
4. 服务进程里，命令只是转给 `RuntimeInjection.service`；没有服务就如实回答：能力是 `withoutInjectionService`，列表与图标为空，注入 `.failed` — `RuntimeViewerCore/Sources/RuntimeViewerInjection/RuntimeInjection+Commands.swift:37`
5. `withoutInjectionService` 按平台：macOS 与 Catalyst 答不支持（Mac 本来就不走这条路），iOS 答「需要越狱版」 — `RuntimeViewerCore/Sources/RuntimeViewerInjection/RuntimeInjectionAvailability.swift:70`
6. 5 条命令都不声明 `subjectImagePath`：问的是进程本身，由服务进程自己答

### 2. 注入：本机与远端走两条路

1. 目标在不在本机，看引擎的来源就知道，不发请求；这个 switch 故意不写 `default` — `RuntimeViewerCore/Sources/RuntimeViewerInjection/RuntimeEngine+Injection.swift:72`
2. Attach 按钮能不能点：本机只看 SIP，远端才发能力查询 — `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Main/MainViewModel.swift:429`
3. 选好进程后分叉 — `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/AttachToProcess/AttachToProcessViewModel.swift:127`
4. **本机（macOS）不经过这个模块的命令**：`RuntimeProcessAttacher` 先探测目标是否在沙盒里、选连接方式，再由 helper client 请特权 daemon 注入 — `RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/RuntimeProcessAttacher.swift:112`、`RuntimeViewerPackages/Sources/RuntimeViewerHelperClient/RuntimeInjectClient.swift:144`
5. **远端（越狱 iOS）**：先生成连回本机的地址与认领令牌，先起监听，再发注入命令 — `AttachToProcessViewModel.swift:177`、`:189`、`:199`；`RuntimeEngine+Injection.swift:159`
6. 设备上的越狱版在入口交进自己的实现，由它确认进程还活着再注入 — `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/App/InjectionServiceRegistrar.swift:58`、`RuntimeViewerPackages/Sources/RuntimeViewerDeviceInjection/RuntimeDeviceInjectionService.swift:112`
7. 载荷启动后读旁边的 rendezvous 文件，向外连回宿主；读不到就退回 Bonjour 广播 — `RuntimeViewerServer/RuntimeViewerServer/RuntimeViewerServer.swift:119`
8. 宿主等注入的进程连上来，失败就拆掉监听；断开时发 `stopKeepingProcessAwake`，让设备放掉防挂起的 RunningBoard assertion — `AttachToProcessViewModel.swift:209`

## 地标

- `RuntimeInjection.service`（`RuntimeInjection.swift:25`）：每个进程一份，`nil` 是有意义的状态——Mac 上永远是 `nil`。
- `injectionTargetsRunOnThisMachine`（`RuntimeEngine+Injection.swift:72`）：`nonisolated`，界面不用等引擎就能选分支。
- `injectionAvailability()`（`RuntimeEngine+Injection.swift:103`）：不抛错，`.file` 引擎直接答不支持。`processList()`（`:120`）会抛错；`applicationIcons(forBundlesAtPaths:)`（`:136`）不抛错、空请求不发；`stopKeepingProcessAwake(withIdentifier:)`（`:179`）。
- `RuntimeInjectionService`（`RuntimeViewerCore/Sources/RuntimeViewerInjection/RuntimeInjectionService.swift:16`）：新平台要实现的协议。
- `RuntimePayloadRendezvous`（`RuntimeViewerCore/Sources/RuntimeViewerInjection/RuntimePayloadRendezvous.swift:33`）：`makeClaimToken()`（`:69`）、`reachingThisProcess(from:)`（`:97`）、`stagedBesideImage(_:)`（`:153`）。

## 常见改动怎么下手

- **加一条注入相关的命令**：`+CommandNames.swift` 加短名（保留 Core 的前缀）→ `+Commands.swift` 加 struct → `install()` 里登记 → `RuntimeEngine+Injection.swift` 加调用方 API。对端可能是旧版本，调用方要把发送失败当成「不支持」，照 `injectionAvailability()` 与 `applicationIcons` 不抛错的写法。要服务提供新能力，就给 `RuntimeInjectionService` 加方法并在扩展里给默认实现（`RuntimeInjectionService.swift:91`），免得不注入的平台被迫实现。测试：`InjectionCommandWireFormatTests`；`RuntimeInjectionInstallationTests` 的命令清单要手动加。
- **写一个新的命令扩展模块**：照这个模块的五个文件分工——`<Module>.swift`（`install()`）、`+CommandNames.swift`、`+Commands.swift`、`RuntimeEngine+<Module>.swift`、线上类型——再加路由测试与安装测试，照交叉引用模块的写法，让它们与 `install()` 实际装上的命令集合比对，漏登记就失败（这个模块的 `RuntimeInjectionInstallationTests` 还是手写清单）；然后在根 `AGENTS.md` 的 *Injection commands* 表里列出的每个入口加 `install()`，并更新那张表。
- **让新平台能注入**：在那个平台的 App 层实现 `RuntimeInjectionService`（参照 `RuntimeDeviceInjectionService`），在入口用 `install(service:)` 交进来（参照 `InjectionServiceRegistrar`）；再检查 `withoutInjectionService` 的平台分支与 `injectionTargetsRunOnThisMachine`。测试：`InjectionTargetLocationTests`。
- **新增一个服务引擎的进程**：入口先调 `RuntimeInjection.install()`，紧接着调 `RuntimeCrossReferences.install()`，并在根 `AGENTS.md` 的表里补一行。

## 测试

`RuntimeViewerCore/Tests/RuntimeViewerInjectionTests/`，3 个文件、679 行：

- `InjectionCommandWireFormatTests`：命令名、各类型的编码往返、可选字段缺省时的兼容、rendezvous 的键名与令牌每次都新、`withoutInjectionService` 按平台的值。
- `InjectionTargetLocationTests`：每种来源下 `injectionTargetsRunOnThisMachine` 的值。
- `RuntimeInjectionInstallationTests`：5 条命令都装上、`install()` 不清掉已有的服务。

## 坑与复杂度热点

- **漏调 `install()` 只在运行时露馅**：设备被报告成「无法应答」，注入入口悄悄变灰；唯一的线索是 `addCommandExtension` 的 `.error` 与 registrar 的 `.fault` 两条日志。
- **Mac 上 `RuntimeInjection.service` 永远是 `nil`**：Mac 的注入走 `RuntimeProcessAttacher` 与 helper daemon，不走这里的命令；能力查询在 Mac 上答「不支持」是对的。
- **`.file` 引擎答能力查询不发命令**（`RuntimeEngine+Injection.swift:103`）：XPC 上没人答的命令会让调用方一直等。
- **`.injectedTCP` 与 `.localSocket` 走同一种传输，答案相反**：前者的进程在设备上，后者在本机。switch 不写 `default` 正是为此，新增 `RuntimeSource` 的 case 时编译器会逼你判断。
- **`applicationIcons` 的路径来自网络**：实现只能读 bundle 的 `Info.plist` 声明的图标文件，否则就成了任意文件读取（`RuntimeInjectionService.swift:45`）。
- **线上兼容**：`rendezvous` 字段是可选的，两个方向都能退回 Bonjour；命令名必须保留 Core 的前缀，已部署的载荷靠它匹配。
- **真机上载荷没法监听端口**（目标进程的沙盒拒绝 `network-bind`），设备身份也取决于目标的 entitlements，所以改成反向连接加认领令牌。见 [`DevicePayloadReverseConnection.md`](../../DevicePayloadReverseConnection.md)、提案 0044。

## 相关文档

- [0047-open-command-registry-and-injection-module](../../Evolutions/0047-open-command-registry-and-injection-module.md)：为什么、怎么把注入搬出 Core。
- 提案 0014 模拟器注入、0043 越狱 iOS 注入、0044 真机载荷反向连接、0045 阻止进程被挂起。
- [`Guides/JailbrokenDeviceInjection.md`](../../Guides/JailbrokenDeviceInjection.md)、[`DevicePayloadReverseConnection.md`](../../DevicePayloadReverseConnection.md)。
- 注入相关的排障记录：`ResolvedIssues/2026-07-14-seatbelt-daemon-injection-socket-fallback.md`、`2026-08-23-simulator-injection-host-address-fallacy.md` 等。
