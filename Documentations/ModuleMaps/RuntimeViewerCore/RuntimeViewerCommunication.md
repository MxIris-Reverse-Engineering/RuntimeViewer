# RuntimeViewerCommunication 模块地图

- **核对基准**: `4d227675`（`next`，提交于 2026-12-08）——下面每个 `file:line` 与数字都对照过这个 commit，之后的改动从这里对账
- **所属**: [RuntimeViewerCore 包总览](README.md)
- **规则**: 根目录 `AGENTS.md` 的 `RuntimeViewerLocalService` 一节（XPC 代码只放在几个点名的地方）、`RuntimeViewerCore/Sources/AGENTS.md`（这个模块的目录）
- **详细架构**: [`CommunicationAndEngineArchitecture.md`](../../CommunicationAndEngineArchitecture.md) 第一部分讲每种传输的实现；本页只讲读代码前该知道的事，与它不一致处见文末

## 这是什么

RuntimeViewer 的传输层（68 个文件、7,726 行）：把一个 `RuntimeSource`（连到哪，即连接的身份）加一个可选的 `RuntimeConnectionCredential`（这次会话才确定的凭证），变成一条 `any RuntimeConnection`——双向发消息、有状态流、请求与回复按 nonce（每次往返的随机编号）配对。

- **谁用它**：`RuntimeEngine` 建连与收发；proxy server 用它的 DirectTCP 服务端；`RuntimeViewerEngineManagement` 只构造来源与凭证，不碰传输；`RuntimeViewerHelperClient` 只用 helper daemon 的请求类型、服务名与协议版本；CLI 只借几个类型，它自己的 host 协议走 Unix domain socket，不经过这里。
- **跑在哪**：凡是链接 Core 的进程都有它，另加特权 helper daemon（只用服务名与版本）。

## 上游库分工

`RuntimeViewerCore/Package.swift:331` 起。标「macOS」的只在 macOS 上链接。

| 依赖 | 这里用它做什么 |
|------|------|
| swift-helper-service（`HelperCommunication`、`HelperClient`、三个 `*ServiceInterface`，macOS） | daemon 请求的基础类型；daemon 的请求在 `HelperService/RuntimeRequests.swift` 补上 `RuntimeRequest` 遵循 |
| swift-injection-peer（`HelperPeer`、`InjectedEndpointRegistryServiceInterface`，macOS） | 经 daemon 撮合的 Mach service 连接：握手、重连、状态流；注入端点登记 |
| SwiftyXPC（MxIris 的 fork，macOS） | 内嵌 XPC service 一族：`XPCConnection`、`XPCListener`，以及每条连接一个专属实例 |
| Semaphore | 把消息通道的写入串行化（`RuntimeViewerCore/Sources/RuntimeViewerCommunication/Messaging/RuntimeMessageChannel.swift:89`） |
| FrameworkToolbox（`FoundationToolbox`） | `@Loggable` / `#log`、`Mutex`、`LogCategory` |
| `RuntimeViewerUtilities`（包内） | Bonjour 本机身份要用的设备标识（`RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/Network/RuntimeNetworkBonjour+LocalIdentity.swift:3`） |
| MemberwiseInit、Version、MetaCodable | 清单里声明了，源码里没有一处 `import` |

## 代码在哪

```
RuntimeViewerCore/Sources/RuntimeViewerCommunication/
├── RuntimeSource.swift             8 个 case；身份、相等与哈希、identifier、能否镜像给别的 Mac
├── RuntimeDeviceMetadata.swift     机型与系统版本
├── RuntimeCommunicator.swift       工厂：按来源与凭证选出连接类
├── Connections/                    连接协议与各传输共用的部件
│   ├── RuntimeConnection.swift             公开协议：状态流、发消息、装 handler
│   ├── RuntimeConnectionCredential.swift   会话级凭证：.bonjour / .xpcServer / .xpcService
│   ├── RuntimeForwardingConnection.swift、RuntimeUnderlyingConnection.swift、
│   │   RuntimeMessageHandlerReplay.swift   socket 一族的骨架：底层连接可替换，handler 随之重装
│   ├── RuntimeConnectionError+LostConnection.swift   统一判断「连接丢了」与「对端答了失败」
│   ├── DirectTCP/          NWConnection，已知 host:port；引擎镜像的 proxy 用它
│   ├── LocalSocket/        BSD socket；.localSocket 与 .injectedTCP 都走这里
│   ├── Network/            Bonjour：广播、发现、TXT 记录里的身份
│   ├── Stdio/              管道；没有来源用它，只有测试在用
│   ├── XPCMachService/     经 helper daemon 撮合的 Mach service（HelperPeer 的适配）
│   └── XPCService/         内嵌 XPC service：hello、自动重连、专属实例、listener
├── Messaging/              消息通道（\nOK 结尾分帧、nonce、超时、分发）与线上信封 RuntimeRequestData
└── HelperService/          RuntimeRequest / RuntimeResponse、daemon 请求的遵循、Mach 服务名与协议版本
```

## 每种来源走哪种传输

工厂在 `RuntimeViewerCore/Sources/RuntimeViewerCommunication/RuntimeCommunicator.swift:45`；case 定义在 `RuntimeViewerCore/Sources/RuntimeViewerCommunication/RuntimeSource.swift`。

| 来源 | 连接 | 谁监听、谁连 | 用在哪 |
|------|------|------|------|
| `.local`（`RuntimeSource.swift:73`） | 带 `.xpcService` 凭证时是内嵌 XPC service 客户端；不带凭证不建连接，引擎留在进程内 | service 监听，App 连 | My Mac；CLI host 与测试里留在进程内 |
| `.file`、`.frameworkInstance`（`:162`、`:173`） | 同上，凭证是专属实例：一条连接一个 service 实例 | 同上 | 读磁盘文件；Load Frameworks |
| `.remote`（`:81`） | 经 daemon 的 Mach service；客户端带 `.xpcServer` 凭证时直连重连，带 `.xpcService` 时连内嵌 service | daemon 撮合，服务端反向直连客户端 | Mac Catalyst；注入了非沙盒 Mac 进程的载荷 |
| `.bonjour`（`:89`） | `Network/` 的 NWListener / NWConnection；客户端必须带 `.bonjour` 凭证（发现到的端点） | 服务端广播 `_runtimeviewer._tcp` | 模拟器与 iOS 上的载荷；Mac 之间共享引擎 |
| `.localSocket`（`:102`） | `LocalSocket/`：**socket 的角色与业务角色相反**，App 在 127.0.0.1 上监听，载荷去连 | 端口由 identifier 哈希得出 | 注入沙盒 Mac App |
| `.injectedTCP`（`:148`） | 同 `LocalSocket/` 的两个类，地址与端口由宿主指定 | 宿主监听，真机载荷反向拨入 | 越狱真机注入 |
| `.directTCP`（`:114`） | `DirectTCP/` | 普通方向：服务端监听 | 引擎镜像的 proxy server |

## 关键流程

### 1. 建连与第一个 `hello`（内嵌 XPC service）

1. 引擎带凭证连接，工厂按来源与凭证选出 `RuntimeXPCServiceClientConnection` — `RuntimeCommunicator.swift:58`
2. 顺序固定：先跑调用方的 modifier 装好 handler，再 `activate()`，最后发 `hello`；`hello` 失败就停掉连接并抛错 — `RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/XPCService/RuntimeXPCServiceClientConnection.swift:136`
3. service 一侧，`hello` handler 在 listener 初始化时就装好；第一个带载荷的 `hello` 先跑完启动 handler（只跑一次）再回答 — `RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/XPCService/RuntimeXPCServiceListenerConnection.swift:87`
4. 回到客户端：`hello` 往返成功才报 `.connected`，被对端拒绝的不算 — `RuntimeXPCServiceClientConnection.swift:254`

### 2. 一次请求与回复（socket 一族）

1. 请求包进 `RuntimeRequestData` 信封，交给底层连接 — `RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/RuntimeForwardingConnection.swift:74`
2. 补上 nonce，编成 JSON 加 `\nOK` 结尾 — `RuntimeMessageChannel.swift:313`
3. 先按 nonce 登记等待，再按需起超时；超时的 nonce 记进「已放弃」名单 — `RuntimeMessageChannel.swift:323`
4. 对端增量切帧、分发：能对上等待中的 nonce 就是回复 — `RuntimeMessageChannel.swift:476`
5. 错误信封与已放弃 nonce 的回复直接丢掉；找不到 handler 又带 nonce 的，回一个以 `No handler registered for ` 开头的错误 — `RuntimeMessageChannel.swift:501`、`:506`
6. 不要回复的 handler 排在一条串行尾链上按到达顺序跑，要回复的并发跑 — `RuntimeMessageChannel.swift:517`
7. 发起方先等回复之前到达的推送处理完（回复屏障），再解码回复或抛出错误 — `RuntimeMessageChannel.swift:375`

跨连接撤回请求不在这一层，在引擎的 `Engine/Commands/`；这一层只给超时与「已放弃 nonce」。两个 XPC 族忽略 `timeout:` 参数（`RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/RuntimeConnection.swift:184`）。

### 3. XPC service 断开后自动重连

1. SwiftyXPC 报错进 `handleTransportError`；已被换掉的旧连接发来的事件不理 — `RuntimeXPCServiceClientConnection.swift:311`
2. 中断：报 `.disconnected`，排重连；专属实例标记「要换新连接」。失效：专属实例照样重连，普通内嵌 service 才算终态
3. 重连一次只有一个任务，按 1、2、4 秒各重发一次 `hello` — `RuntimeXPCServiceClientConnection.swift:349`、`:33`
4. 每次重试先换新连接，把装过的 handler 全部重装 — `RuntimeXPCServiceClientConnection.swift:289`
5. 三次都失败就停在断开；下一条业务消息发出前会再补一次 `hello`
6. service 一侧：最后一条被接管的连接失效或中断，算客户端离开，调 `setClientDepartureHandler` 设下的回调——文件与框架 service 靠它退出 — `RuntimeXPCServiceListenerConnection.swift:83`

引擎只看到 `.disconnected` 之后又 `.connected`，这些细节它不知道。

## 地标

- `RuntimeCommunicator.connect(to:credential:waitForConnection:modifier:)`（`RuntimeCommunicator.swift:45`）：唯一的工厂。
- `RuntimeSource.isMirrorableToPeers`（`RuntimeSource.swift:299`）：能不能把这个来源的引擎镜像给别的 Mac；新 case 默认不能。
- `RuntimeConnectionCredential`（`RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/RuntimeConnectionCredential.swift:26`）：不参与身份的相等与哈希。
- `RuntimeMessageChannel.sendRequest` / `dispatchReceived`（`RuntimeMessageChannel.swift:305`、`:476`）：socket 一族收发的核心。
- `RuntimeRequestData`（`RuntimeViewerCore/Sources/RuntimeViewerCommunication/Messaging/RuntimeRequestData.swift:8`）：线上信封，`nonce` 与 `isError` 都是可选字段，为了兼容旧对端。
- `RuntimeNetworkRequestError.unknownCommandMessagePrefix`（`RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/Network/RuntimeNetworkRequestError.swift:19`）：认出「对端比这条命令旧」的唯一办法。
- `RuntimeXPCServiceListenerConnection.setLaunchHandler` / `setClientDepartureHandler`（`RuntimeXPCServiceListenerConnection.swift:72`、`:83`）：文件与框架 service 的生命周期挂在这两个回调上。
- `RuntimeConnectionError.isLostConnection`（`RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/RuntimeConnectionError+LostConnection.swift:22`）。

## 常见改动怎么下手

- **加一种传输或来源**：`RuntimeSource` 加 case，同步相等、哈希、`description`、`remoteRole`、`identifier`，`isMirrorableToPeers` 返回 `false` → `Connections/<新目录>/` 写连接类（socket 类组合 `RuntimeForwardingConnection`、`RuntimeUnderlyingConnection` 与消息通道）→ 工厂加分支 → `isLostConnection` 认得新错误 → 模块外有穷举的 switch：`RuntimeEngine.credentialMovesWorkOutOfProcess`、`RuntimeBookmarkScope`、`RuntimeEngine+ImagePathCanonicalization.swift`、`injectionTargetsRunOnThisMachine`。测试：`RuntimeSourceTests`、`ConnectionTransportRegressionTests`、`RuntimeConnectionLostConnectionTests`。**`RuntimeEngine` 与 `RuntimeEngineManager` 里不许出现任何传输知识**，它们只往下递不透明的凭证。
- **改 XPC service 一族**：只动根 `AGENTS.md` 点名的那几处（`Connections/XPCService/`、工厂里的 `.xpcService` 分支、Core 的 `LocalService/`、`File/RuntimeFileService*`、`FrameworkInstance/RuntimeFrameworkService*`、`ServicePluginEntry`）。测试：`RuntimeXPCServiceConnectionTests`、`RuntimeXPCServiceDedicatedInstanceTests`，以及 Core 的三个 `*ServiceHostTests`。
- **加一个 helper daemon 请求**：请求类型与实现写在 swift-helper-service（注入端点登记类的写在 swift-injection-peer）→ `HelperService/RuntimeRequests.swift` 补 `RuntimeRequest` 遵循 → 新的服务加进 daemon 的服务列表（[RuntimeViewerService.md](RuntimeViewerService.md)）→ 调用方写在 `RuntimeViewerHelperClient` → 抬协议版本。
- **改消息的线上形状**：照 `CommunicationAndEngineArchitecture.md` §4.4——接收方新旧两种形状都能解；发送方只在对方声明读得懂（一个可选字段）时才发新形状；配冻结的旧形状测试，JSON 与 XPC 两种编码都要。信封只能加可选字段，缺省值等于旧行为。
- **抬 helper 协议版本**：只改 `RuntimeViewerCore/Sources/RuntimeViewerCommunication/HelperService/RuntimeViewerMachService.swift:72`。App 拿它与已装的 daemon 比较，不相等就重装（`RuntimeViewerPackages/Sources/RuntimeViewerHelperClient/HelperServiceManager.swift:360`）。要不要抬，按 `Documentations/SparkleRelease.md` 的发版前检查判断。

## 测试

`RuntimeViewerCore/Tests/RuntimeViewerCommunicationTests/`，22 个文件、251 个测试，swift-testing。

- 最大的几组：`RuntimeMessageChannelTests`（分帧、handler、路由）、`RuntimeSourceTests`、`RuntimeLocalSocketConnectionTests`（真实的 127.0.0.1 socket）、`ConnectionTransportRegressionTests`（分发循环死锁之类的回归）、`RuntimeStdioConnectionTests`（管道对接）。
- XPC：`RuntimeXPCServiceListenerConnection.anonymous()`（`RuntimeXPCServiceListenerConnection.swift:107`）在同一个测试进程里起两端；退出与中断用 `simulate…ForTesting` 模拟。`RuntimeXPCServiceUnknownMessageTests`（在 `RuntimeXPCServiceConnectionTests.swift` 里）钉住「没有 handler 的消息被丢掉」。
- `ScriptedSocketSystemCalls.swift` 是系统调用替身，测 accept 重试与描述符生命周期，不开真 socket。
- 经 daemon 的 Mach service 一族在这里没有端到端测试：进程内起不来 HelperPeer。
- 用 socket 的套件大多标了 `.serialized`。

## 坑与复杂度热点

- **XPC 上对端没有 handler 的消息被丢掉、不回答**：listener 清空当前对端，发送方收到连接中断；socket 一族则会回 `No handler registered for …`。所以新命令不能发给可能不认识它的旧载荷。
- **加 `RuntimeSource` 的 case 会让旧版 Mac 掉光镜像引擎**：引擎列表用自动合成的 `Codable` 编码来源，旧对端遇到新 case 解码整个数组失败（`RuntimeSource.swift:284`）。这就是 `isMirrorableToPeers` 默认 `false` 的原因。
- **引擎之间没有版本协商**：只靠可选字段、nonce 的回退、未知命令前缀来兼容；`RuntimeViewerServiceVersion` 只管 helper daemon。
- **初始化顺序是承重的**：handler 必须在 `activate()` 之前装好，否则对端的请求会先到（`RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/XPCMachService/RuntimeXPCMachServiceClientConnection.swift:25`）。
- **Catalyst helper 不能登记进注入端点表**，否则会多出一个幽灵引擎、顶掉「My Mac (Mac Catalyst)」（`RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/XPCMachService/RuntimeXPCMachServiceServerConnection.swift:41`）。见 `ResolvedIssues/2026-08-29-catalyst-helper-injected-registry-hijack.md`。
- **arm64e 变体要在第一次读服务名之前选定**（`RuntimeViewerMachService.swift:13`）。见 `ResolvedIssues/2026-09-18-arm64e-variant-selected-after-window-restoration.md`。
- **回复屏障会死锁**：尾链上的 handler 在自己的任务树之外（`Task.detached`、队列、回调）向同一条连接发请求并等回复，就会卡死（`RuntimeMessageChannel.swift:39`）。
- **迟到的回复曾在两端来回弹到断开**：现在超时的 nonce 记进最多 256 条的名单（`RuntimeMessageChannel.swift:72`）。以后任何「不等回复就返回」的路径都要调 `rememberAbandonedRequest`。
- **消息通道不能留住收到的消息**，否则内存只涨不降。见 `ResolvedIssues/2026-10-28-message-channel-kept-every-received-message.md`。
- **真机载荷反着连**：载荷继承目标的沙盒，多数 daemon 被拒 `network-bind`，所以由宿主监听、载荷拨入，identifier 是宿主签发的一次性认领令牌；前 10 秒频繁重试（`RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/LocalSocket/RuntimeLocalSocketClientConnection.swift:180`）。见 [`DevicePayloadReverseConnection.md`](../../DevicePayloadReverseConnection.md)。
- **Bonjour 会发现自己**：靠 TXT 记录里的本机实例身份过滤。见 `ResolvedIssues/2026-08-29-bonjour-ghost-device-self-discovery.md`。

## 相关文档

- [`CommunicationAndEngineArchitecture.md`](../../CommunicationAndEngineArchitecture.md) 第一部分：各传输的实现与选型；§4 线路协议、兼容规则、跨连接取消。
- [`DevicePayloadReverseConnection.md`](../../DevicePayloadReverseConnection.md)、[`EngineMirroringWalkthrough.md`](../../EngineMirroringWalkthrough.md)。
- 提案：0000 Bonjour 可靠性、0014 模拟器注入、0037 本地 XPC service、0043 越狱 iOS 注入、0044 真机载荷反向连接、0051 Catalyst XPC service、0069 文件模式、0098 独立框架实例。
- `Documentations/KnownIssues/2026-10-07-pr121-review-findings.md`：通道死锁、迟到回复、未知命令断连等审查记录。

## 与现有文档不一致的地方

截至核对基准，`CommunicationAndEngineArchitecture.md` 有几处落后于代码，读它时以本页为准：选型表里有一个不存在的 `.stdio` 来源，缺 `.injectedTCP`、`.file`、`.frameworkInstance`；§2.3 说「五个 case」，实际 8 个；§3.6 没有框架 service；§4.3 说服务名与版本定义在 `RuntimeRequest.swift`，实际在 `HelperService/RuntimeViewerMachService.swift`。
