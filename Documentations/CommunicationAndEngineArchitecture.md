# RuntimeViewerCommunication 连接实现 & RuntimeEngineManager / ProxyServer 架构

本文档分两大部分：

1. **`RuntimeViewerCommunication` 里的各种连接实现** —— 统一抽象、六种传输、消息通道与线路协议。
2. **`RuntimeEngineManager` / `RuntimeEngineProxyServer` 架构** —— 引擎的发现、连接、共享（Sharing）与镜像（Mirroring）拓扑。

代码位置：
- 通信层：`RuntimeViewerCore/Sources/RuntimeViewerCommunication/`
- 引擎与代理：`RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/RuntimeEngine.swift`、`Engine/Serving/RuntimeEngineProxyServer.swift`
- 引擎管理器：`RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/RuntimeEngineManager.swift`、`RuntimeEngineMirrorRegistry.swift`

---

# 第一部分：RuntimeViewerCommunication 连接实现

## 1. 总览：一个协议，六种传输

整个通信层围绕单一协议 `RuntimeConnection` 建立。上层（`RuntimeEngine`）永远只面对这个协议，不关心底下究竟是 XPC、TCP 还是 stdin/stdout。选择哪种传输由工厂 `RuntimeCommunicator` 根据 `RuntimeSource` 决定。内嵌 XPC service（§3.6）也走这一个 `switch`：它不对应新的 `RuntimeSource` case，而是 `.local` 加上 `.xpcService(target)` 凭证——身份仍是这台 Mac，要连哪个 service 是会话级信息，和 Bonjour 的端点一样放在 `credential:` 里。App 的 Mac Catalyst 引擎同理：身份仍是 `.remote` client（`.macCatalystClient`），带上同一个凭证就改连 App 内嵌的 Mac Catalyst service，不再经 daemon。

```
                        ┌─────────────────────────────────┐
                        │          RuntimeEngine          │   上层业务
                        │   (只依赖 RuntimeConnection 协议) │
                        └───────────────┬─────────────────┘
                                        │ connect(to: RuntimeSource)
                                        ▼
                        ┌─────────────────────────────────┐
                        │        RuntimeCommunicator       │   工厂 / 分发
                        │   switch source → 具体 Connection │
                        └───────────────┬─────────────────┘
                                        │ 返回 any RuntimeConnection
     ┌──────────────┬──────────────┬────────┴─────┬──────────────┬──────────────┐
     ▼              ▼              ▼              ▼              ▼              ▼
┌──────────┐  ┌───────────┐  ┌──────────┐  ┌─────────────┐ ┌───────────┐  ┌──────────┐
│ XPC Mach │  │ XPC       │  │ Network  │  │ LocalSocket │ │ DirectTCP │  │  Stdio   │
│ Service  │  │ service   │  │          │  │             │ │           │  │（仅测试） │
└────┬─────┘  └─────┬─────┘  └────┬─────┘  └──────┬──────┘ └─────┬─────┘  └────┬─────┘
     │              │             │                │              │             │
 HelperPeer     SwiftyXPC    NWConnection      BSD socket    NWConnection   FileHandle
 (经 daemon)   (内嵌 .xpc)    + Bonjour       (127.0.0.1 /   (host:port)     (pipe)
                                              宿主指定地址)
```

### 传输选型对照

| Source | 传输 | 典型场景 | 沙盒兼容 | 需要配置 |
|--------|------|----------|:---:|----------|
| `.remote` | XPC Mach Service | 同机跨进程（需特权 helper）、代码注入非沙盒 App、独立 CLI host 的 Mac Catalyst helper App | ❌ | helper 安装 |
| `.remote` client + `.xpcService` 凭证 | 内嵌 XPC service（同下） | App 的「My Mac (Mac Catalyst)」引擎 | ✅ | service 随 App 打包 |
| `.bonjour` | Bonjour + NWConnection | iOS/visionOS 设备 ↔ Mac（局域网自动发现） | ❌ | `NSBonjourServices` |
| `.localSocket` | TCP `127.0.0.1` | 注入到**沙盒** App | ✅ | 无 |
| `.injectedTCP` | TCP，宿主在指定地址上监听、载荷反向拨入 | 越狱真机注入（§3.3） | ✅ | 宿主签发地址与认领令牌 |
| `.directTCP` | 直连 TCP `host:port` | 已知地址直连 / 引擎镜像代理 | ✅ | 无 |
| `.local` + `.xpcService` 凭证 | 内嵌 XPC service（SwiftyXPC 直连，无 daemon） | App 的「My Mac」引擎：dlopen 与索引搬出 App 进程 | ✅ | service 随 App 打包 |
| `.file` / `.frameworkInstance` + `.xpcService(.dedicatedInstance)` 凭证 | 内嵌 XPC service 的专属实例 | 读磁盘上的文件；Load Frameworks（§3.6） | ✅ | service 随 App 打包 |
| （没有 source） | stdin/stdout 管道（Stdio） | 没有任何 `RuntimeSource` case 走它，工厂也不建；只有测试在用（§3.5） | ✅ | 无 |

> `.local` 描述的是身份（这台 Mac），不是传输。不带凭证时 `RuntimeCommunicator.connect(to: .local)` 仍抛 `localConnectionNotSupported`——进程内执行的本地引擎不走连接层，直接在 `RuntimeEngine` 内联；App 进程里的 `RuntimeEngine.local` 以 `credential: .xpcService(target)` 建连（凭证来自 `RuntimeLocalService.embeddedServiceCredential`，由进程自己的 `Info.plist` 决定），见 §2.4、§3.6 与提案 [0037-local-runtime-xpc-service](Evolutions/0037-local-runtime-xpc-service.md)。

---

## 2. 核心抽象

### 2.1 `RuntimeConnection` 协议（`RuntimeConnection.swift`）

所有传输实现都满足这一协议，提供三类能力：

**① 状态观测**
```swift
associatedtype StatePublisher: Publisher<RuntimeConnectionState, Never>
var statePublisher: StatePublisher { get }
var state: RuntimeConnectionState { get }
func stop()
```
状态机只有三态（`RuntimeConnectionState.swift`）：`.connecting → .connected → .disconnected(error:)`。

**连接丢了与对端回了失败要分开**。连接在请求途中丢失时，各传输交给在途请求的错误各不相同，其中几种还是本模块 internal 的类型：XPC service 的 `RuntimeXPCServiceConnectionError.serviceExited` / `connectionInvalid`，消息通道的 `RuntimeMessageChannelError.notConnected`，本地 socket 与 stdio 的断开，`NWError`，Mach service 上 SwiftyXPC 的 `connectionInterrupted` 与 HelperPeer 的断开。要区分「连接丢了」和「对端回了一个失败」的调用方问 `RuntimeConnectionError.isLostConnection(_:)`（`RuntimeConnectionError+LostConnection.swift`）；请求超时、对端的失败回复与取消都不算。第一个用它的是语料协调器：连接中断时被打断的构建不记为失败，等引擎回来后重新开始（`KnownIssues/2026-10-07-pr121-review-findings.md` PR121.30），测试是 `RuntimeConnectionLostConnectionTests`。

`statePublisher` 通过关联类型声明，各实现以 `some Publisher<RuntimeConnectionState, Never>` 返回私有的 `CurrentValueSubject`（SwiftUI `View.body` 式的 opaque witness）——订阅方拿不到 `send` 能力，subject 的可变性被完全封在实现内部。在 `any RuntimeConnection` 上访问时被擦除为 `any Publisher<RuntimeConnectionState, Never>`，直接 `.sink` 即可。

**② 发送消息（多种重载）**
- 即发即忘：`sendMessage(name:)` / `sendMessage(name:request:)`
- 请求-响应（按名字）：`sendMessage<Response>(name:)`、带 `timeout:` 版本
- 请求-响应（类型化）：`sendMessage<Request: RuntimeRequest>(request:)`，返回 `Request.Response`

**③ 注册处理器**
- `setMessageHandler(name:)`（按名字）
- `setMessageHandler(requestType:)`（类型化 `RuntimeRequest`）

`timeout` 的语义值得注意：基于 `RuntimeMessageChannel` 的传输（Network / LocalSocket / DirectTCP / Stdio）会**真正实现**每请求超时；XPC 没有原生的每请求截止时间，协议默认扩展会**忽略** `timeout` 直接转发无超时版本。

### 2.2 `RuntimeConnectionInfo`
把传输相关的本地端点信息（`host` / `port`）透出，避免上层向下强转。只有 `RuntimeDirectTCPServerConnection` 返回非 nil —— 这正是 ProxyServer 拿到自己监听端口的入口（第二部分会用到）。

### 2.3 `RuntimeSource`（`RuntimeSource.swift`）—— 连接的"身份"

`RuntimeSource` 是一个 `Codable` / `Hashable` 的枚举，描述**连接目标的身份**（稳定、可持久化、可做等值/哈希），共八个 case。`.remote`、`.bonjour`、`.localSocket`、`.directTCP`、`.injectedTCP` 五个对应传输，都带 `role: .client / .server`；`.local`、`.file`、`.frameworkInstance` 是身份而不是传输，没有 role，要不要连、连到哪个进程由凭证（§2.4）决定。

关键设计——**Business Role（业务角色）≠ Socket Role（套接字角色）**：

| Role | 业务角色 | 套接字角色 | 使用者 |
|------|---------|-----------|--------|
| `.client` | 客户端（发查询） | **Server**（bind/listen） | 主 App |
| `.server` | 服务端（处理查询） | **Client**（connect） | 被注入代码 |

这个反转是 `localSocket` 的核心（详见 §3.3），`injectedTCP` 也一样。

> **连接身份 ≠ 落盘身份。** `RuntimeSource` 回答「往哪里连、以什么角色连」，不适合当持久化键：
> `.bonjour` 客户端的 `Identifier` 是 `{deviceID}-{processIdentifier}`，对端每次重启就换一个；
> `description` 是对端的**进程显示名**，两台设备各注入一个同名进程就会写到同一个键。
>
> 落盘键由 `RuntimeViewerCore` 的 `RuntimeBookmarkScope` 负责（和书签模型、`RuntimeRemoteEngineDescriptor`
> 放在一起——它由 source
> 派生，但本质是应用层的持久化键，连接层不该知道「书签」这回事）。每种 source 各取自己已有的稳定
> 标识，落盘表示是可读、可反向解析、带版本号的字符串，例如
> `v1:bonjour:client:{deviceID}:SpringBoard`。取不到稳定身份时退到 legacy，且**书签与 sidebar
> autosave 两个消费点分别取值**——sidebar 绝不能用 `identifier`，那正是带 pid 的那个。
>
> 完整取舍见提案 [`0033-runtime-bookmark-scope`](Evolutions/0033-runtime-bookmark-scope.md)。

### 2.4 `RuntimeConnectionCredential`（`RuntimeConnectionCredential.swift`）—— 会话级凭证

`RuntimeSource` 是稳定身份，但有些连接还需要一个**每会话临时解析**的凭证（由服务发现或前一次握手产生），它不应参与身份的等值/哈希，因此拆成独立的可选参数：

| Source | Credential | 是否必需 |
|--------|-----------|---------|
| `.bonjour` + `.client` | `.bonjour(NWEndpoint)` | 必需（端点由 `NWBrowser` 运行时产出） |
| `.remote` + `.client`（重连） | `.xpcServer(HelperPeerEndpoint)` | 可选（直连重连已注入进程） |
| `.remote` + `.client` 在 XPC service 里执行 | `.xpcService(RuntimeXPCServiceTarget)` | 可选——带上它就连内嵌 service、不经 daemon（App 的 Mac Catalyst 引擎，凭证来自 `MacCatalystRuntimeService.embeddedServiceCredential`） |
| `.local` 在 XPC service 里执行 | `.xpcService(RuntimeXPCServiceTarget)` | 必需——没有它 `.local` 根本没有连接（bundle ID 指向 App 内嵌的 service，匿名端点供测试） |
| `.file` / `.frameworkInstance` | `.xpcService(.dedicatedInstance(bundleIdentifier:launchPayload:))` | 必需——每个文件、每次 Load Frameworks 各拉起一个专属的 service 实例，载荷告诉实例它是谁（§3.6） |
| 其它 | `nil` | — |

### 2.5 `RuntimeCommunicator`（`RuntimeCommunicator.swift`）—— 工厂

一个纯 `switch source` 分发器。它的职责是：解析 role、注入 credential、处理 localSocket 的角色反转、按平台裁剪（`#if os(macOS)` / `#if canImport(Network)`），最终产出一个 `any RuntimeConnection`。上层调用永远是同一句：

```swift
let connection = try await communicator.connect(to: source, credential: ..., modifier: ...)
```

`modifier` 闭包在连接激活**之前**运行，用来预先安装业务处理器——顺序至关重要（见 §3.1 XPC 两阶段）。

---

## 3. 六种连接实现详解

### 3.0 三条实现路线

实现分成三族（前两族没有基类继承，全部是协议组合；第三族用了一个共享基类）：

```
RuntimeConnection (protocol, associatedtype StatePublisher)
├── RuntimeForwardingConnection (protocol, associatedtype Connection)   ← 转发协议
│     · 协议扩展把所有 sendMessage/setMessageHandler 重载
│       转发给 underlyingConnection（协议只要求 { get }）
│     · underlyingConnection 负责真正的收发 + RuntimeMessageChannel 组帧
│     · 各实现类自持 private stateSubject，以 some Publisher 作 witness
│     · underlyingConnection 同样只以 (some RuntimeUnderlyingConnection)? 作 witness，
│       具体传输类型仅存在于各实现类的 private _underlyingConnection
│     │
│     ├── RuntimeNetworkClient/ServerConnection      → RuntimeNetworkConnection
│     ├── RuntimeLocalSocketClient/ServerConnection  → RuntimeLocalSocketConnection
│     ├── RuntimeDirectTCPClient/ServerConnection    → RuntimeDirectTCPConnection
│     └── RuntimeStdioClient/ServerConnection        → RuntimeStdioConnection
│
├── RuntimeXPCMachServiceConnection (直接实现 RuntimeConnection)                   ← 经 daemon 的 XPC
│     ├── RuntimeXPCMachServiceClientConnection
│     └── RuntimeXPCMachServiceServerConnection
│
└── RuntimeXPCServiceConnection (基类，直接实现 RuntimeConnection)        ← 内嵌 XPC service
      ├── RuntimeXPCServiceClientConnection   (App 侧，一条 XPCConnection)
      └── RuntimeXPCServiceListenerConnection (service 侧，一个 XPCListener)
```

- **走 `RuntimeForwardingConnection` 的四族**：共享 `RuntimeUnderlyingConnection` 协议 + `RuntimeMessageChannel`（JSON + `\nOK` 组帧）。它们的差异只在"字节怎么进出"（socket / NWConnection / FileHandle）。
- **状态发布分两种模式**：纯转发型（NetworkClient、DirectTCPClient、Stdio 两个）在 init 里订阅 underlying 的 `statePublisher` 原样桥接进自己的 subject；编排型（NetworkServer、DirectTCPServer、LocalSocket 两个）过滤/重译 underlying 状态（预就绪握手不外发、监听器重启补 `.connecting`），跨重连维持稳定的状态序列。
- **XPC 独立成族**：因为它委托给 `HelperPeer` 库（`HelperPeerClient` / `HelperPeerServer`），后者自己管握手、重连、状态流，所以 XPC 适配器不需要 `RuntimeMessageChannel`。
- **XPC service 再独立一族**：直接建在 SwiftyXPC 上，不经 daemon，也不用 `RuntimeMessageChannel`——XPC 消息本身就是一帧，两端只在帧里放 JSON 负载。

---

### 3.1 XPC Mach service 连接（`Connections/XPCMachService/`，仅 macOS）

**用途**：独立 CLI host ↔ Mac Catalyst helper App（App 自己的 Catalyst 引擎改连内嵌 service，见 §3.6）；特权操作；注入非沙盒 App 后的重连。

`RuntimeXPCMachServiceConnection` 是 `HelperPeer.PeerConnection` 的薄适配器：把 peer 的 `AsyncStream<PeerConnectionState>` 桥接成 Combine 的 `CurrentValueSubject<RuntimeConnectionState>`，所有 `sendMessage` 直接转发给 `peer`。

**两个子类 = 两种 peer 角色**：

- `RuntimeXPCMachServiceClientConnection`（主 App 侧，`HelperPeerClient`）
  - **初次握手** `init(identifier:modifier:)`：连特权 helper → 注册自己的 listener 端点 → 等 server 的 `ServerLaunched`。
  - **直连重连** `init(identifier:serverEndpoint:modifier:)`：App 重启后已知 server 端点（来自注入端点注册表），跳过 broker 握手直连并发 `ClientReconnected`。
- `RuntimeXPCMachServiceServerConnection`（服务提供方，`HelperPeerServer`）
  - 从 broker 取 client 端点 → 反向直连 → 发 `ServerLaunched` → 把自己的 listener 端点注册进 Mach Service 的"注入端点注册表"（`announceListenerEndpoint`），供 App 下次重启直连重连。

**两阶段初始化（load-bearing）**：顺序必须是
```
init lib peer → super.init → modifier(装业务处理器) → peer.activate()
```
`peer.activate()` 才会激活 listener / 发 `ServerLaunched`。若把握手塞进 lib peer 的 init，对端会在本侧处理器就位**之前**就开始发业务请求——这正是 Catalyst 连接与代码注入回归 bug 的根因，靠两阶段拆分修复。

XPC 独特点：连接对象断开后**自己不会重连**，只能销毁、重建一条——上面的「直连重连」也是新建一条连接，只是跳过 broker 握手；`sendMessage(timeout:)` 忽略超时。

---

### 3.2 Network / Bonjour 连接（`Connections/Network/`）

**用途**：iOS/visionOS 设备 ↔ Mac，通过 Bonjour 局域网自动发现。

```
┌─────────────────┐                       ┌─────────────────┐
│   iOS 设备       │   ① Bonjour Browse    │      Mac        │
│                 │ ────────────────────> │                 │
│  NetworkClient  │                       │  NWListener     │
│  (NWConnection) │ <── ② TCP Connect ─── │  (广播服务)      │
│                 │ ═══ ③ Messages ══════ │  NetworkServer  │
└─────────────────┘                       └─────────────────┘
```

底层 `RuntimeNetworkConnection` 包一个 `NWConnection`：
- TCP keepalive（idle 2s / interval 2s / count 3）+ `noDelay`，`includePeerToPeer = true`（启用 AWDL 点对点），`serviceClass = .responsiveData`。
- **`.waiting` 容忍窗口**：本地网络权限弹窗 / DNS 解析 / 网络切换期间会短暂进入 `.waiting`，代码给 10 秒容忍再判失败，避免误杀。
- 服务发现与广播在 `Network/`：`RuntimeNetworkBrowser`（`NWBrowser`）+ Bonjour TXT 记录（携带 `localInstanceID`、hostName、机型、系统版本、是否模拟器，以及设备 ID `rv-device-id`、广播进程的显示名 `rv-proc-name` 与 pid `rv-proc-pid`：同一台设备上的引擎靠设备 ID 归到一组，设备 ID 加 pid 是去重的键）。
- 服务类型 `_runtimeviewer._tcp`。`localInstanceID` 持久化在 UserDefaults，用于**过滤自己**和镜像时的环路检测。

两个子类：`RuntimeNetworkClientConnection`（用发现到的 `NWEndpoint` 主动连）、`RuntimeNetworkServerConnection`（起 `NWListener` 广播 + accept）。

---

### 3.3 LocalSocket 连接（`Connections/LocalSocket/`）—— 沙盒注入专用

**用途**：把 dylib 注入到**沙盒** App（Numbers、Pages……）后与之通信。这是最巧妙的一族。

**为什么用 TCP localhost 而不是 XPC / Unix Socket？**

| 方式 | 沙盒兼容 | 免配置 |
|------|:---:|:---:|
| XPC Mach Service | ❌ | ✅ |
| Bonjour/Network | ❌（需 `NSBonjourServices`） | ❌ |
| Unix Domain Socket | ❌（路径受限） | ✅ |
| **TCP Localhost** | **✅** | **✅** |

**套接字角色反转（核心）**：沙盒 App 不能 `bind()`（EPERM），但能 `connect()`。而被注入代码正是跑在沙盒里，所以：

```
┌─────────────────────────┐                    ┌─────────────────────────┐
│  RuntimeViewer 主 App    │                    │   目标进程（沙盒）        │
│  业务角色: Client(发查询) │   ① 起 socket server │                        │
│  套接字:   SERVER        │   ② 注入 dylib       │                         │
│  (bind/listen OK)       │ ─────────────────> │  业务角色: Server(处理)   │
│                         │                    │  套接字:   CLIENT         │
│                         │ <──── ③ connect ───│  (沙盒里 connect OK)      │
│  sendMessage(request)   │ ──── request ────> │  handleMessage(request)  │
│  receive(response)      │ <─── response ─────│  return response         │
└─────────────────────────┘                    └─────────────────────────┘
```

因此 `RuntimeCommunicator` 在 `.localSocket` 分支做了反转：
- `.client`（业务） → `RuntimeLocalSocketServerConnection`（套接字 server）
- `.server`（业务） → `RuntimeLocalSocketClientConnection`（套接字 client）

**`.injectedTCP` 也走这两个类**，用于越狱真机注入：载荷继承目标的沙盒，多数目标不许监听端口，所以同样是宿主监听、载荷拨入，只是地址由宿主指定——宿主用 `RuntimeLocalSocketServerConnection.init(bindAddress:port:)` 在指定地址上监听，载荷按载荷旁边 rendezvous 文件里的地址、端口与认领令牌，用 `RuntimeLocalSocketClientConnection.init(host:port:identifier:)` 拨入，前 10 秒内反复尝试。端口由宿主发给载荷，不靠下面的哈希。为什么这样设计见 [`DevicePayloadReverseConnection.md`](DevicePayloadReverseConnection.md)。

**端口发现——确定性哈希，零文件 IO**（`.localSocket`）：沙盒隔离无法共享 `/tmp`，于是两端各自用 djb2 哈希从 identifier 算出**同一个**端口：
```
port = djb2(identifier) % 16383 + 49152   // 动态端口区 49152–65535
```
见 `RuntimeLocalSocketPortDiscovery.computePort`。

**其它工程细节**：
- 底层 `RuntimeLocalSocketConnection` 用裸 BSD socket + 独立 `readQueue`/`writeQueue`，`TCP_NODELAY` 关 Nagle。
- 收包循环对 `EINTR`/`EAGAIN`/`EWOULDBLOCK` 重试（注入进程里信号频繁），对端关闭 → `.peerClosed`。
- `stop()` 用 `shutdown(SHUT_RDWR)` 唤醒阻塞在另一线程的 `recv()` / `accept()`，但不当场 `close()`：**描述符由 `RuntimeSocketDescriptor` 持有**，收包循环、一条消息的整段发送、每次 `accept` 都在它的 `withDescriptor` 里用描述符，`close()` 推迟到最后一个进行中的调用返回之后，只做一次；作废之后不再有调用开始。在这之前 `stop()` 当场关闭，另一线程可能还拿着旧号码去 `recv` / `send`，而号码已被系统分给进程里下一个打开的文件（2026-11-16 体检 CA.17）。连接的生命周期（未启动、已启动、已停止）同样加锁，`stop()` 与收包循环转来的 `stop(with:)` 只有一个生效。
- 服务端的 accept 循环在 `accept` 失败时不退出：只要监听描述符没被 `stop()` 作废就继续接受，`EINTR` 立即重试，其余错误（客户端在被接受前放弃的 `ECONNABORTED`、描述符耗尽的 `EMFILE` / `ENFILE`）停顿后重试，停顿从 50 毫秒倍增到 1 秒。`stop()` 让阻塞中的 `accept` 也以 `ECONNABORTED` 失败，所以分辨两者靠描述符是否作废，不靠错误码。在这之前失败一次就再也不接受连接，断线的注入进程连不回来（CA.18）。
- 这几处系统调用经 `RuntimeSocketSystemCalls` 发出，测试用 `ScriptedSocketSystemCalls` 替换它来制造失败和时序。
- 客户端 `RuntimeLocalSocketClientConnection` 内置**重连循环**（500ms 间隔），断线后自动重连，用自持的 private `stateSubject` 跨重连桥接状态。
- **处理器跨底层连接保留**：底层连接会被换掉的四个类——本地 socket 的服务端与客户端、Bonjour 服务端、DirectTCP 服务端——都遵循 `RuntimeHandlerReplayingConnection`。处理器记在 `RuntimeMessageHandlerReplay` 里，每个消息名一份、同名替换（服务端引擎每次重连都会重新注册）；每个新的底层连接在开始收数据前先全部装上。Bonjour 服务端接受的连接因此改为装好处理器后才 `start()`。在这之前，Bonjour 与 DirectTCP 服务端只把处理器设在当时那个底层连接上，换了客户端后、引擎重新注册前到达的请求会得到「No handler registered」，被调用方当成旧版对端（2026-11-16 体检 CA.5）。

---

### 3.4 DirectTCP 连接（`Connections/DirectTCP/`）

**用途**：已知 `host:port` 直连，无需 Bonjour。**引擎镜像的 ProxyServer 就用它**（第二部分核心）。

```
┌─────────────────────┐                    ┌─────────────────────┐
│  Client App         │   TCP Connect      │  Server App         │
│  输入/扫码 host:port │ ─────────────────> │  显示 IP:Port / 二维码│
│  NWConnection       │ ═══ Messages ═════  │  NWListener         │
└─────────────────────┘                    └─────────────────────┘
```

与 Bonjour 版同为 `NWConnection`，但**不需要** `NSBonjourServices` / `NSLocalNetworkUsageDescription`：

| 方式 | iOS 需要的权限 |
|------|--------------|
| Bonjour Browse | `NSBonjourServices` + `NSLocalNetworkUsageDescription` |
| **Direct TCP** | **无**（只要 host:port） |

- `RuntimeDirectTCPServerConnection`：`NWListener`，端口传 `0` 则系统自动分配。**关键：`connectionInfo` 返回 `(host, port)`**——ProxyServer 靠它把实际监听端口透出去写进引擎描述符。
- `waitForConnection` 参数：`true` 阻塞到首个 client 连上；`false`（ProxyServer 用）listener `.ready`（拿到端口）即返回，异步 accept。
- `host` 由 `getLocalIPAddress()` 解析局域网 IP。

---

### 3.5 Stdio 连接（`Connections/Stdio/`）

**用途**：CLI 工具、Language Server（LSP）等通过管道通信的场景。

```
┌─────────────────┐                    ┌─────────────────┐
│  Parent Process │                    │  Child Process  │
│  outputHandle ──┼──── stdin ───────> │  inputHandle    │
│  inputHandle  <─┼──── stdout ─────── │  outputHandle   │
└─────────────────┘                    └─────────────────┘
```

底层 `RuntimeStdioConnection` 持两个 `FileHandle`（in/out），独立 `readQueue` 读取，同样用 `RuntimeMessageChannel` 组帧。子类 `RuntimeStdioClientConnection`（父进程，读子进程 stdout / 写子进程 stdin）与 `RuntimeStdioServerConnection`（子进程，用标准 `.standardInput`/`.standardOutput`）。

---

### 3.6 XPC service 连接（`Connections/XPCService/`，仅 macOS）

**用途**：主 App ↔ 随 App 打包的四个 service。前两个不对应新的 `RuntimeSource` case，引擎身份不变，凭证决定传输；后两个分别服务 `.file` 与 `.frameworkInstance` 来源：

- `RuntimeViewerLocalService.xpc`——「My Mac」引擎的执行进程。引擎的 `source` 仍是 `.local`；`RuntimeEngine.local` 用 `RuntimeLocalService.embeddedServiceCredential` 连接——进程自己的 `Info.plist` 里有 `RuntimeViewerLocalServiceBundleIdentifier` 就是 `.xpcService(.bundleIdentifier(id))`，走 client 路径，否则为 `nil`、留在进程内——工厂的 `.local` 分支只在带这个凭证时才交出连接。设计与取舍见提案 [0037-local-runtime-xpc-service](Evolutions/0037-local-runtime-xpc-service.md)。
- `RuntimeViewerCatalystService.xpc`——「My Mac (Mac Catalyst)」引擎的执行进程，一个 Mac Catalyst 平台的 XPC service。引擎的 `source` 仍是 `.macCatalystClient`（`.remote` client）；管理器用 `MacCatalystRuntimeService.embeddedServiceCredential`（`RuntimeViewerCatalystExtensions`，键 `RuntimeViewerCatalystServiceBundleIdentifier`）连接，工厂的 `.remote` client 分支见到 `.xpcService` 凭证就建本节的连接、不经 daemon。没有这个键的进程（CLI 独立 host）凭证为 `nil`，照旧经 daemon 拉起 helper App（§3.1）。设计与取舍见提案 [0051-catalyst-xpc-service](Evolutions/0051-catalyst-xpc-service.md)。
- `RuntimeViewerFileService.xpc`——文件的执行进程，**每个文件一个进程**：`Info.plist` 声明 `_MultipleInstances`，引擎用 `RuntimeFileService.credential(for:)` 连接，凭证是 `.xpcService(.dedicatedInstance(bundleIdentifier:launchPayload:))`，每条连接拉起一个只属于它的实例，载荷是编码后的 `RuntimeFile`。设计与取舍见提案 [0069-file-mode](Evolutions/0069-file-mode.md)。
- `RuntimeViewerFrameworkService.xpc`——Load Frameworks 在 My Mac 上加载并运行框架的进程，**每次 Load Frameworks 一个实例**：同样声明 `_MultipleInstances`，引擎用 `RuntimeFrameworkService.credential(for:)` 连接，凭证同为 `.xpcService(.dedicatedInstance(…))`。载荷只说是哪个实例、**不写框架名**：专属实例死后会用同一份载荷重启，写了就会把导致崩溃的框架再加载一遍。设计与取舍见提案 [0098-isolated-framework-loading](Evolutions/0098-isolated-framework-loading.md)。

**与 §3.1 的区别**：不经特权 daemon。App 侧一条 `XPCConnection(type: .remoteService(bundleID:))`，launchd 在**调用进程自己的 bundle** 里找到 service 并按需拉起；service 侧一个 `XPCListener(type: .service)`。所以只有 App 能用它——测试进程与 CLI 独立 host 都拿不到 App 包里的 `.xpc`：它们的本地引擎留在进程内，Catalyst 引擎继续经 daemon 拉 helper App。

**服务端都在服务插件里**：四个 service 和 Catalyst helper App 的可执行文件都只是外壳，`main.swift` 从 App 的 `Contents/PlugIns` 加载同一份 `RuntimeViewerServicePlugin`（macOS bundle），调用各自的入口：local service 是 `runLocalService()`，file service 是 `runFileService()`，framework service 是 `runFrameworkService()`，Catalyst service 是 `runCatalystService()`，helper App 是 `launchCatalystHelper()`。这样这五个进程共用插件里的一份 RuntimeViewerCore（App 与内嵌 CLI 仍各自静态链一份）；外壳不链接任何包。

**Catalyst service 的服务端**：`runCatalystService()` 先 `dlopen` 一次 UIKit——service 里没有 UIKit 应用，不补的话镜像列表比 helper App 少一大截——再把一台进程内 `.local` 引擎交给 `RuntimeLocalServiceHost`，挂在 `embeddedService()` 的 listener 上，与本地引擎 service 是同一套服务端。管理器这一侧（§7.1）：不拉 helper、不做握手轮询（连上时 `hello` 已经往返过）、不观察引擎状态，所以 service 退出后与 `.local` 一样由连接自己重连，引擎留在列表里。

**线路**：每条消息一个 `Data` 负载进、一个 `RuntimeXPCServiceReplyFrame`（`payload` + `failure`）出，负载是 JSON——与其它传输同一套编码，`RuntimeImageNode` 这类已经跨过 socket 的值原样跨 XPC。对端 handler 抛的错误以描述字符串随帧返回，client 侧抛 `RuntimeXPCServiceConnectionError.remoteFailure`，不依赖 SwiftyXPC 只回传已注册错误类型的 error registry。

**两个子类**：

- `RuntimeXPCServiceClientConnection`（App 侧）。`init` 顺序是 **先 `modifier` 装 handler、后 `activate()`、最后发 `hello`**——service 在认领 peer 后立刻会推送，handler 必须已经就位；`hello` 的往返完成是「service 活着」的唯一证据（`activate()` 并不确认 service 存在，对内嵌 service 这次往返就是拉起本身），所以 `init` 返回时连接已是 `.connected`，连不上则 `init` 直接抛错。连接**在 service 退出后仍然可用**：SwiftyXPC 把 `XPC_ERROR_CONNECTION_INTERRUPTED` 报成 `XPCError.connectionInterrupted`，此时下一条消息会让 launchd 重新拉起 service；这个类把中断报成 `.disconnected(error:)`，然后**自己重连**：按 1s / 2s / 4s 重发 `hello` 三次，成功即 `.connected`；三次用尽后停在 `.disconnected`，下一条业务消息先补一次 `hello` 再发（也保证 service 的初始数据推送先于那条消息的应答）。终态只有两个：`stop()` 与内嵌 service 上的 `XPCError.connectionInvalid`（`isUsable == false`），终态后不再重连。**专属实例（`.dedicatedInstance`）不一样**：每条底层连接用一个新 UUID 经 SwiftyXPC 的 `remoteServiceInstance` 拉起自己的进程，每个 `hello` 都带着启动载荷；实例退出后 launchd 不会重拉，连接先报 `INTERRUPTED`、紧接着报 `INVALID`，所以这时 `INVALID` 不是终态——重连时换一条新连接（新实例），把 owner 装过的 handler 全部重装上去再 `activate()`，然后照常发 `hello`；旧连接取消，它迟到的事件按连接身份过滤掉。实例拒绝了载荷（`hello` 回 `remoteFailure`）时，这次 `hello` 不算连上，下一次重连同样换新实例，好让文件恢复后能重新读。测试用 `simulateInterruptionForTesting()` / `simulateInstanceExitForTesting()` / `setHelloFailureForTesting(_:)` / `setReattachDelays(inNanoseconds:)` 几个 `@testable` 缝驱动整条状态机；匿名端点的 `carryingLaunchPayload(_:)` 让 client 像连专属实例那样带载荷、换连接重连。
- `RuntimeXPCServiceListenerConnection`（service 侧）。SwiftyXPC 0.5.106 起，已接受的连接**在消息到达时**才去 listener 上查 handler（之前是接受连接时复制一份），所以 `activate()` 之后登记的 handler 对已接入的 client 也生效；但任何 handler 仍须赶在第一条用到它的消息之前就位。本地引擎 service 与 Catalyst service 在 `activate()` 之前装好全部 handler；文件 service 要等第一个 `hello` 带来的载荷才知道读哪个文件，所以用 `setLaunchHandler(_:)`：载荷非空的第一个 `hello` 在应答之前交给 launch handler 跑一次（之后的 `hello` 都等同一个结果，一个实例只服务一个文件），它在里面建引擎、装命令表，抛错则这个 `hello` 失败、client 的 `init` 带着原因抛出。`setClientDepartureHandler(_:)` 在最后认领的那条 client 连接真正关闭时回调（XPC 报 `connectionInvalid` / `connectionInterrupted`）；没有 handler 的消息也会让 listener 清空 peer 槽位、报 `.disconnected`，但那不算离开——client 还在，它下一条认识的消息会被重新认领。文件 service 只在前者时退出：别人永远连不到这个实例。对内嵌 service，`activate()` 就是 `xpc_main`，不返回，也不能 `cancel()`。它只保留一个 peer 槽位：client 的 `hello`（listener 自己装的 handler）把该连接收为 peer 并报 `.connected`——每个新认领的 peer 都报，顶掉旧 peer 的也报——推送发给它；`RuntimeLocalServiceHost` 在这个状态变化上推 imageList / imageNodes / `.fullReload`。测试用 `anonymous()` 得到匿名监听器与端点，两端跑在同一进程里。

**优先级跟着挂着的请求走**：launchd 把 service 当作 adaptive job 拉起（`launchctl print` 里是 `spawn type = adaptive`），runningboard 不管它的角色。App 发来的请求在回复之前一直挂在 service 上——SwiftyXPC 到回复时才用原请求 `xpc_dictionary_create_reply`——这段时间里只要 App 还在给出 importance，service 就按各线程自己的 QoS 全速跑；否则落到 Darwin 后台档：优先级 4，Apple Silicon 上只用效率核。App 进了 App Nap 就不再给出 importance（XNU 默认的 `TASK_POLICY_SUPPRESSION_NONDONOR`），用户切走约 30 秒后，App 正在等的活就慢四到十倍。所以 App 等着 service 干的长活要让 App 别进 App Nap：索引批次、语料构建与交叉引用预建由每个 Engine 的后台工作各持有的一个 `BackgroundWorkProcessActivity` 负责——这份工作有活在跑（`RuntimeEngineBackgroundWork.isWorkInProgress` 为真）时持有一个 user-initiated activity，最后一个文档离开、工作关闭时放掉。经过与证据见 [ResolvedIssues/2026-10-13-background-work-throttled-by-app-nap](ResolvedIssues/2026-10-13-background-work-throttled-by-app-nap.md)。

**引擎侧的配合**：没有。引擎不知道 `hello`、不知道重连——`RuntimeEngine.connect(credential:)` 对 `.local` 带凭证时走与远端 client **同一段** client 路径（装 client handler、观察连接状态），Catalyst 引擎本来就是远端 client；`forwardsRequests`（client 角色 **或** `.local` / `.file` 带凭证）取代了原来散在 `dispatch` 里的 `remoteRole.isClient` 判断；此后连接报什么它就跟什么：`.disconnected` → `.disconnected`，`.connected` → `.connected`。引擎的状态重新就绪之后的事归上层：文档有内容打开时，`DocumentState` 请窗口把它退回镜像列表（`startOverRequested`），窗口走 `MainRoute.main`，与在工具栏里重选这个来源相同——先停止收听文档的路由，再发 `.switchEngine`、换上新的窗格；`DocumentState` 不自己发这条路由，因为它落到即将被换掉的窗格上正是 `MainCoordinator.fanOut` 断言的违约。退回之后发出 `runtimeEngineDidReset`；文档什么都没打开、无处可退时直接发。Find 的会话与语料协调器据此丢掉从旧进程得来的一切、重新开始。XPC service 相关代码只在这几处：本文件与工厂里接受 `.xpcService` 凭证的三个分支（`.local`、`.remote` client、`.file`）；`RuntimeViewerCore/LocalService/`（`RuntimeLocalService`：本地引擎 service 的 `Info.plist` 键与凭证；`RuntimeLocalServiceHost`：三个 service 共用的服务端）；`RuntimeViewerCore/File/RuntimeFileService.swift`（文件 service 的键、凭证与载荷）与 `RuntimeFileServiceHost.swift`（收到载荷后建引擎、再交给上面那个服务端）；`RuntimeViewerCatalystExtensions/MacCatalystRuntimeService.swift`（Catalyst service 的键与凭证）；各 service 的入口（服务插件 `ServicePluginEntry` 的 `runLocalService()`、`runCatalystService()` 与 `runFileService()`）。

---

> **`Connections/Network/` 里 Bonjour 发现的分文件**（原先全塞在一个 `RuntimeNetwork.swift` 里）：
>
> | 文件 | 内容 |
> |---|---|
> | `RuntimeNetworkBonjour.swift` | 服务类型、TXT 记录键，以及写入 / 读回这两个方向 |
> | `RuntimeNetworkBonjour+LocalIdentity.swift` | 这些值从哪来——注入负载的身份、设备 ID、进程名、服务名、两种主机名 |
> | `RuntimeNetworkEndpoint.swift` | 发现到的对端及其 `uniqueKey` / `metadataChange` 判定 |
> | `RuntimeNetworkBrowser.swift` | `NWBrowser` 封装与 added / removed / changed 的分派 |
> | `RuntimeNetworkError.swift` | 传输层错误 |
> | `RuntimeNetworkRequestError.swift` | 对端回来的请求失败，以及「对端不认识这条命令」的识别（§4.4） |
>
> 本机身份单独成文件，是因为那里几乎每个值都带一个坑：注入负载不得往宿主进程写任何东西、
> 设备 ID 必须跨进程稳定、主机名有两种形态（好读的那种会做阻塞式反向 DNS，曾触发启动看门狗）。

## 4. 消息通道与线路协议（`Messaging/RuntimeMessageChannel.swift` + `Messaging/RuntimeRequestData.swift` + `Connections/Network/`）

除 XPC 外的四族共享 `RuntimeMessageChannel`，负责**组帧、编解码、请求路由、超时**。

### 4.1 线路格式

每条消息是一个 JSON 编码的 `RuntimeRequestData`，以 `\nOK` 结尾定界：
```
{"identifier":"com.example.Request","data":"<base64>","nonce":"..."}\nOK
```

`RuntimeRequestData`（在 `RuntimeRequestData.swift`，与它唯一的使用者 `RuntimeMessageChannel` 并列）字段：
- `identifier`：命令名。
- `data`：内层 payload 的 JSON。
- `nonce`：**每次往返的路由键**。让多个同名并发请求不在 pending 表里撞车——因此 `sendSemaphore` 不必端到端串行化往返。对端处理器必须原样回显 nonce；缺省则回退用 `identifier`（旧版单飞行行为）。
- `isError`：标记响应体装的是 `RuntimeNetworkRequestError` 而非期望的 `Response`，让 `sendRequest` 能把远端失败还原成真正的 error，而不是一个 `DecodingError` 或全 optional 的"假成功"。`RuntimeNetworkRequestError` 遵循 `LocalizedError`，`localizedDescription` 就是对端写下的描述，弹窗和日志里读到的是这段文字，而不是「…RuntimeNetworkRequestError error 1.」。

### 4.2 关键机制

- **`ReceiveBuffer` + `scannedPrefix`**：跨多次 append 记住已扫描偏移，把分块到达的大消息从 O(n²) 降到 O(n)。
- **`pendingRequests`（Mutex）**：按路由键存 `PendingRequest`（continuation + 超时 Task）。成功/写失败路径会**取消定时器**，避免已完成请求的孤儿定时器误伤后来同名请求。
- **分发（`beginDispatch`）**：帧按到达顺序逐个处理。命中某个 pending 的是回复，当场交给等待的请求；没命中的帧里，错误信封和已放弃请求的回复直接丢弃（见下）；其余按命令名查 handler：不回复的处理器（推送）排在串行尾链 `orderedHandlerTail` 上按发送顺序执行，要回复的处理器并发执行，慢处理器不挡后面的请求。
- **回复屏障**：对端为一个请求推送的东西（进度、Find 的命中批次）和排在它前面的状态同步，都写在回复之前；推送却在尾链上排队，回复当场交付。所以回复交付时连带记下当时的尾链，`sendRequest` 等这条链跑完再返回：回复之前推来的东西，在调用方继续之前都已处理完，与 XPC 一样（XPC 上每条推送都是一次往返）。没有屏障时，请求一返回，引擎就在 `dispatch` 的 `defer` 里删掉进度路由，还排在尾链上的推送随之丢掉，Find 会缺最后几批结果（`KnownIssues/2026-10-07-pr121-review-findings.md` PR121.12）。屏障只在接收端，不改线格式，对旧对端同样有效。从尾链上的处理器发出的请求不等屏障——屏障等的正是它自己；标记是 `@TaskLocal isRunningOnOrderedHandlerTail`，处理器派生的 `Task` 会继承。唯一会死锁的写法：处理器等待一段在自己任务树之外（`Task.detached`、dispatch queue、回调）向同一连接发请求的工作。
- **迟到的回复不回应**：请求超时后从 `pendingRequests` 删掉，nonce 记进最多 256 条的「已放弃」列表，之后到达的同 nonce 帧直接丢弃；错误信封只可能是回复，没人等就丢，绝不交给处理器。以前迟到的回复会被当成一条新请求：发起方没有这条命令的处理器，回一个同 nonce 的错误信封；对端有这条命令的处理器，把错误信封当请求再执行一遍、再回复……两端往返不止，直到断开（同上，PR121.31）。旧对端仍会对我们的迟到回复回一次错误信封，新端不再回应，循环在第一圈断开。以后任何「不等回复就提前返回」的路径都要调用 `rememberAbandonedRequest(nonce:)`。
- 处理器注册表 `messageHandlers` 与 dispatch 流的 continuation 均用 `Mutex` 保护，`AsyncSemaphore` 序列化发送。
- **channel 不留消息**：收到的帧只交给 dispatch 流（`beginDispatch` 之后才有）和 `onMessageReceived`，交出去就不再持有。以前另有一条无界缓冲、套在 `shared()` 里的接收流，读者改走 `beginDispatch` 之后没人读它，连接收到的每条消息都留到 channel 释放（`ResolvedIssues/2026-10-28-message-channel-kept-every-received-message.md`）。再加给外部读的流，要保证一定有读者，或者给缓冲设上限。

### 4.3 `RuntimeRequest` / `RuntimeResponse`（`HelperService/RuntimeRequest.swift`、`RuntimeResponse.swift`）

- 非 macOS：`RuntimeRequest: Codable & Sendable`，带 `associatedtype Response: RuntimeResponse` 与 `static var identifier`。
- macOS：`RuntimeRequest` **refine** `HelperCommunication.Request`，于是任何 daemon-bound 业务请求能直接挂到 `HelperService` / `HelperPeer` 上。
- 跨进程共享的 Mach 服务名与协议版本不在这里，在 `HelperService/RuntimeViewerMachService.swift`：Mach 服务名 `RuntimeViewerMachServiceName`（Debug 下按 arm64e 变体切换）与协议版本 `RuntimeViewerServiceVersion`。

### 4.4 改已有命令的载荷形状

引擎之间的连接不交换协议版本（`RuntimeViewerServiceVersion` 只管 helper daemon），新旧版本的对端互连是常态（§8「双向兼容，不要求同版本」）：Mac 连着旧版的 iPhone、经旧版 Mac 中转的镜像、升级前就注入且还在运行的 payload。所以**已经发布的命令，请求与回复的形状只能这样改**：

- **接收方容错**：新的解码同时接受旧形状；两种都解不出来时，抛新形状那次的错误，它描述的是当前格式。
- **发送方保守**：只有请求方声明读得懂时才发新形状——请求里加一个可选字段，旧对端解码时跳过它，旧请求解出 `nil`——其余一律发旧形状。中转节点（服务一个本身是客户端的引擎的 proxy）按收到的形状原样写出：它转发的就是自己请求方那条请求，声明一并带上，所以这个形状请求方一定读得了；经过旧节点时退回旧形状，代价只是体积。
- **配冻结读端测试**：旧回复用手写的 JSON 夹具，旧请求与旧读端照发布时的声明在测试里另写一份、冻结不动，不复用当前类型——当前类型自编自解，只能证明它和自己一致。新旧组合与经新版中转都要在真实连接上跑一遍；Mach service 走的是 SwiftyXPC 的 `XPCEncoder`，不是 JSON，这条路也要覆盖。

第一例是接口命令（`InterfaceCommand`，命令类型改名 `…Command` 之前叫 `InterfaceRequest`）：`interfaceString` 改存 `FrozenSemanticString` 后，自动合成的编码从组件数组变成了带键的列式对象，与 3.0.0-beta.6 及更早的对端互相解不开，内容面板静默空白（`KnownIssues/2026-10-07-pr121-review-findings.md` PR121.03）。现在列式编码只发给带 `acceptsColumnarInterfaceString: true` 的请求方，回复类型 `RuntimeObjectInterfaceResponse` 两种形状都能解，测试是 `RuntimeObjectInterfaceWireCompatibilityTests`。

第二例是进度请求信封 `RuntimeEngineProgressEnvelope` 的 `requestIdentifier`（§4.5）：可选字段，为 `nil` 时不编码。只有新命令的信封带它，`objectsInImage`、`loadImageWithProgress` 这些旧命令的信封与旧版逐字节相同；旧对端即使收到也只会跳过这个键。`RemoteRequestIdentifierTests` 守住「旧命令不带」这一条。

第三例是接口命令的语言（Generated Interface）：请求的 `GenerationOptions` 加可选的 `interfaceLanguage`，旧对端解码时跳过它、照旧回对象自己语言的接口；回复的 `RuntimeObjectInterface` 加可选的 `interfaceLanguage`，本版对端总是填上，旧对端的回复里没有这个键。所以客户端要了 `.swift` 却拿到语言不是 `.swift` 的回复时，就知道对端早于这个功能，内容面板显示一段说明，而不是把头文件当成 Swift 显示。没有加新命令：旧版注入 payload 对不认识的命令会断开连接（PR121.73）。测试：`RuntimeObjectInterfaceWireCompatibilityTests` 里旧服务端的回复解出空语言，`GeneratedInterfaceTests`。

第四例是加载失败的诊断（提案 `isolated-framework-loading`）：`LoadImageCommand` 加可选的 `reportsFailureDiagnosis`，回复从 `RuntimeEngineEmpty` 换成全可选的 `RuntimeImageLoadResponse`。请求方声明了，本版服务端就把 dyld 的拒绝作为回复里的 `failure`（带诊断）答回，不再抛错——抛出的错误过线只剩文字，结构化的诊断带不过去；没声明（旧请求方），回复与以前一样，成功是空对象、失败照旧抛出。旧服务端跳过这个字段，只回 dyld 原文，App 据原文做简化诊断。重新诊断（换宿主 App 或搜索路径）是新命令 `diagnoseImageLoad`，只发给同一次构建内嵌的进程（`RuntimeEngine.diagnosesImageLoadsOnRequest`：`.local` 与框架实例），不给可能是旧版的对端发。测试：`LoadImageFailureDiagnosisWireTests`（冻结的旧请求与旧服务端、经中转、JSON 与 `XPCEncoder` 两种编码）。

第五例是 C++ 对象（提案 `cplusplus-objects`）：`ObjectsInImageCommand` 加可选的 `includesCPlusPlusObjects`，只有为真时才编码。请求方声明了，本版服务端在 ObjC 与 Swift 对象之后接上镜像的 C++ 类与命名空间，并在进度里多报两个阶段（`indexingCPlusPlusSymbols`、`indexingCPlusPlusClasses`）；没声明（旧请求方，以及本版里不要 C++ 的调用方），请求与回复都与以前逐字节相同，回复里不会出现旧版解不开的 `RuntimeObjectKind.cPlusPlus`。旧服务端跳过这个字段，照旧只回 ObjC 与 Swift，App 只是看不到 C++ 对象。没有为它加新命令，理由同第三例：侧栏每打开一个镜像都要发一次，旧版注入 payload 收到不认识的命令会断开连接（PR121.73）。C++ 对象的界面、层级与关系请求只会发给列出过 C++ 对象的对端，也就是本版对端。测试：`ObjectsInImageCPlusPlusWireTests`（冻结的旧请求、两种编码、两种传输、经中转）。

第六例是 C++ 类模板节点（提案 `cplusplus-class-template-groups`）：对象树把同一作用域里同一类模板的特化收进一个 `RuntimeObjectKind.CPlusPlus.classTemplate` 节点，而第五例之后、本例之前的请求方会要 C++ 对象，却解不开这个新 kind。所以 `ObjectsInImageCommand` 再加可选的 `includesCPlusPlusClassTemplates`，本版请求方要 C++ 对象时一并设上，只在为真时编码。请求方声明了，本版服务端照 section 的树回复；没声明，服务端把每个模板节点换成它的特化（`replacingCPlusPlusClassTemplatesWithSpecializations`，逐层重新排序），回复与本例之前逐字节相同；旧服务端跳过这个键，回平铺的树，本版 App 照常显示，只是没有模板节点。公开 API 不变，`objects(in:includesCPlusPlusObjects:)` 一律带上声明。模板节点的界面请求只会发给回复过模板节点的对端，也就是本版对端。测试：`ObjectsInImageCPlusPlusWireTests`（再冻结一份第五例时的请求、旧请求方拿到的树与平铺前逐层一致、两种传输、经中转、Mach service 编码）。

新增**命令**不在此列，但旧对端会对它回「No handler registered for …」（2.1.0 起），调用方要把这当成「对端不支持」，而不是一次普通失败。旧对端只回这一段文字，所以识别只能靠前缀：`RuntimeNetworkRequestError.isUnknownCommand`，前缀是 `unknownCommandMessagePrefix`，通道拼这条回复用的也是它。中转节点自己的转发请求以 `RuntimeNetworkRequestError` 失败时，错误回复照原文写下去（`RuntimeMessageChannel.replyMessage(for:)`），不再包一层类型描述，所以经过新版中转，旧对端照样认得出（`RemoteUnknownCommandTests`）。第一个用它的是语料协调器的 `isCorpusUnsupportedByEngine`（PR121.37）。经 Mach service 的旧版注入 payload 对未知命令不回这段文字，见 PR121.73。

### 4.5 跨连接取消（引擎层，`Engine/Commands/` 的 `RuntimeEngineRequestCancellation.swift`、`RuntimeEngineInboundRequests.swift`、`RuntimeEngineForwardedRequest.swift`）

传输层取消不了已经发出的请求：SwiftyXPC 的 `sendMessage` 是一个不响应取消的 continuation，socket 通道的 `sendRequest` 同样只等回复；服务端则在一个没人持有句柄的 Task 里跑每条请求。所以调用方取消后，既不会提前返回，也传不到服务端——语料构建会一直等到整个镜像打印完（实测 Foundation 8–11 秒，期间进度照收），服务进程照建不误（`KnownIssues/2026-10-07-pr121-review-findings.md` PR121.29）。取消做在**引擎层**，不改任何传输的帧格式：

- **请求带 id**：`RuntimeEngineProgressCommand.cancelsAcrossConnections` 为真的命令类型，转发时信封里带一个新铸的 `requestIdentifier`（字段规则见 §4.4）。其余请求照旧，不带 id。
- **新命令 `cancelRequest`**：载荷 `RuntimeEngineRequestCancellation(requestIdentifier:)`，不等回复——socket 上它是一条推送，排在接收端通道的尾链上（§4.2）；XPC 上每条消息都是往返，它的回复是空的。它是内置命令，`RuntimeEngine.registerBuiltInHandlers(into:)` 第一行 `registerRequestCancellation()` 经 `RuntimeEngineCommandRegistrar` 装上（与其它命令一样先到先得地占住命令名），在本进程作答、从不转发；引擎的 server 角色、`RuntimeEngineConnectionServer`（proxy、内嵌 XPC service）都自动有。
- **服务端**：每条连接一个 `RuntimeEngineInboundRequests` actor，由连接的主人持有——`RuntimeEngine` 的 server 角色与 `RuntimeEngineConnectionServer` 各存一个，重新安装处理器（重连、proxy 换客户端）时沿用，在途的请求仍取消得到。这张登记表由 `registerSharedHandlers(on:engine:inboundRequests:)` 交给那条连接的 `RuntimeEngineCommandRegistrar`；`registerProgress` 收到带 id 的信封，把 `engine.dispatch` 放进一个自己握有句柄的 Task，按 id 登记；`cancelRequest` 按 id 取消它。命令扩展装的进度命令走的是同一个 `registerProgress`，所以同样撤得回。服务端的 `engine.dispatch` 若本身是转发（proxy 后面是客户端引擎），那个 Task 被取消就是它自己的转发请求被取消，于是向上游再发一次 `cancelRequest`——镜像链路逐跳传下去，不需要额外代码。
- **取消可能先于请求被处理**：两者是独立的消息，socket 上取消在尾链、请求在独立的 Task，XPC 上两者各是一个 Task，先后没有保证。所以还没登记的 id 先记下，请求登记时立即取消。这份记录最多 256 条，先进先出：请求已经结束才到的取消会留下一条没人认领的记录，只会老化。
- **客户端**（`RuntimeEngine.forwardWithdrawably`）：发送前先 `Task.checkCancellation()`；发送放在 `RuntimeEngineForwardedRequest` 自己的 Task 里，调用方等的是「回复与取消，先到者」。调用方被取消时：立即以 `CancellationError` 返回；进度路由此后收到的推送一律丢弃，不管对端什么版本；再异步发出 `cancelRequest`。调用方已经取消时，对端回来的任何失败都按 `CancellationError` 上报——对端自己的 `CancellationError` 跨连接后只剩一段描述。
- **与 §4.1 / §4.2 的关系**：传输层的请求**不**提前放弃。发送它的那个 Task 仍在等回复，对端收到取消后会及时回复（被取消的工作以失败结束，语料构建则回 `.cancelled` 结果值，见下一条），所以不会出现「没人等的回复」，也不需要 `rememberAbandonedRequest`；回复屏障照常作用在那个 Task 上，只是调用方已经不在等它。对端不响应取消时（例如取消处理器没装上），那个 Task 等到对端做完为止，调用方照样立即返回。
- **对端自己放弃的语料构建是结果值，不是错误**：store 会替所有订阅者放弃一次构建（别的窗口改了 transformer、语料被驱逐、开关关掉），订阅者收到 `CancellationError`。抛出的错误跨连接只剩描述（XPC 上是 `remoteFailure("…Swift.CancellationError error 1.")`，socket 上是 `RuntimeNetworkRequestError("CancellationError()")`），调用方认不出它是取消，Report 就记一条假的 Failed（PR121.30）。所以 `BuildInterfaceCorpusCommand` 的回复是 `RuntimeInterfaceCorpusBuildOutcome`（`built` / `cancelled` / `imageNotIndexed`）：服务端在本地臂接住 `CancellationError` 回 `.cancelled`，这个值原样穿过任何传输与任意长的中转链，公开的 `buildInterfaceCorpus` 在调用方进程里再把它还原成 `CancellationError`。命令是新的，回复形状随便定；测试是 `RemoteCorpusBuildOutcomeTests`。
- **只对新命令开启**：语料构建、文本搜索、成员搜索、类型关系。类型关系原是普通命令，改成了不发推送（`Progress = RuntimeEngineEmpty`）的进度命令，好带上 id；这四条命令都与 `cancelRequest` 同时出现，服务它们的对端一定认识 `cancelRequest`。`objectsInImage`、`loadImageWithProgress` 不开启：`dlopen` 撤不回来，而且它们由旧对端服务，而旧对端不认识 `cancelRequest`——socket 上只记一行日志，经 Mach service 的旧版注入 payload 却会把未知消息当成客户端离开（PR121.73；`RuntimeXPCServiceUnknownMessageTests` 在同一套 SwiftyXPC 机制上核实：接收方不回复、报 peer 离开，发送方立刻收到 `connectionInterrupted`）。所以取消不会给旧 payload 多送一条它不认识的命令：会被取消的请求本身就是新命令，旧 payload 收到它时已经是未知消息，剩下的风险来自语料命令本身，见 PR121.73。
- **注入命令不开启**：`RuntimeViewerInjection` 这个命令扩展的五条命令——`injectionCapability`、`processList`、`applicationIcons`、`injectIntoProcess`、`stopKeepingProcessAwake`——同样是 3.0.0-beta.6 之后才有的，但按上一条的规则仍不能开启：服务它们的对端不一定认识 `cancelRequest`，合入 Find navigator 之前从 `next` 构建、已经装在越狱真机上验证过的设备载荷就不认识。开启还得把它们改成进度命令，线上从裸命令变成信封，而那些载荷只认裸命令（`InjectionCommandWireFormatTests` 钉住的正是这个格式）。它们也用不着：`injectionCapability`、`stopKeepingProcessAwake` 是一来一回的小查询与通知；`processList`、`applicationIcons` 是一次快照，调用方不要了丢掉结果即可；`injectIntoProcess` 是往目标进程里 `dlopen`，与 `loadImageWithProgress` 一样撤不回来，半途撤回只会留下一个已经注入、宿主却不再等它报到的进程。以后哪个扩展模块加了真正的长命令，照本节的规则判断：声明成进度命令、设 `cancelsAcrossConnections`，并保证服务它的对端都认识 `cancelRequest`；扩展的注册器会像对 Core 的命令一样登记与撤回它。
- **交叉引用的调用者与类型引用查询开启**：`RuntimeViewerCrossReferences` 的 `crossReferenceCallers` 与 `crossReferenceTypeReferences` 就是上一条说的那种长命令——跨全部镜像的扫描在 28 核上 1–3 秒，核少的机器更久——一开始就声明为进度命令并设 `cancelsAcrossConnections`。它们比 `cancelRequest` 晚出现，服务它们的对端一定认识 `cancelRequest`。进度推送带着已扫镜像的结果，调用方放弃时手里有这些。`crossReferenceCallees` 只解码一个函数，是普通命令。
- 测试：`RemoteRequestCancellationTests`（XPC service 与 TCP 两条真实连接：取消后 2 秒内返回、服务端放弃构建、之后不再收到进度；对端忽略取消时调用方也不被拖住；搜索被慢消费者拖住时照样立即返回；类型关系照常跨连接作答）、`RemoteRequestIdentifierTests`（线上哪些命令带 id）、`RemoteRequestCancellationPartTests`（先到的取消、记录上限、客户端状态机）。

### 4.6 镜像路径的两种写法（iOS 模拟器，`RuntimeEngine+ImagePathCanonicalization.swift`）

模拟器里的进程按自己的 `DYLD_ROOT_PATH` 给镜像记键：`/usr/lib/libobjc.A.dylib` 在那里是 `<root>/usr/lib/libobjc.A.dylib`。约定是**服务端存规范路径、线上传原始路径**（a60155af）：本地臂收到路径先用 `DyldUtilities.patchImagePathForDyld` 规范化（幂等），侧栏节点、后台索引的依赖路径、搜索范围用的仍是原始写法；而 Find 的新命令把规范路径带回了客户端——coverage 的键、`indexedImagePathList`、搜索摘要的 `unbuiltIndexedImagePaths`、`RuntimeObject.imagePath`。客户端自己算不出规范路径，根路径属于服务进程，所以（PR121.33）：

- 新命令 `dyldRootPath`（`DyldRootPathCommand`），回答服务进程的 `DYLD_ROOT_PATH`。处理器只答自己知道的，从不转发——内置命令表用 `RuntimeEngineCommandRegistrar.registerAnsweredInThisProcess(_:)` 装它，直接调 `perform(on:)`，不经 `engine.dispatch`：本地臂答本进程的；经 socket 转发的客户端引擎（proxy 后面是模拟器进程）答它连接时问来的；经 XPC 转发的答本进程的 `nil`——XPC 的对端都是 Mac 进程，而且可能是旧版注入 payload，不能把它不认识的命令转过去（PR121.73）。
- 只有 socket 类的客户端引擎（bonjour、localSocket、directTCP）去问，在每次连上（含重连）后**后台**问，不挡 `.connected`：2.1.0 之前的对端不回复未知命令，挡着就要等满超时。在总时限 60 秒（`servingDyldRootPathDeadline`）内一直设法学到：**没回答的等，不重问**——一问就用掉剩下的全部时限：新版对端忙时回答会晚（回复要排在连接刚建立时那批推送后面写出），但不会不回，而 socket 是有序的流，第二问不可能先于第一问得到回答；**回错误的按退避重问**——间隔从 250 ms 起每次翻倍、封顶 4 秒：proxy 只在客户端连上之后才装命令表，装好之前回「No handler registered」，进程一忙就要十几秒，封顶是为了装好之后不必再等太久。早先超时一次、或回错误 4 次（约 0.75 秒）就永久放弃，满载时新版对端也被当成旧对端，客户端再也学不到根路径（PR121.33 落地后发现，`slowPeerIsWaitedFor` 与 `lateCommandTableIsAskedAgain` 复现）。对旧对端无害：2.1.0 之前的不回复，只多占一个后台 Task 和一个待处理项到时限为止，发出的仍只有一帧，没有迟到回复可言，时限到了 nonce 记为已放弃，之后真到的回复按 §4.2「迟到的回复不回应」丢弃；2.1.0 起、早于这条命令的，60 秒里被问约 19 次，每次只是它那边一行日志。问不到就保持 `nil`，路径原样。经 socket 转发的 proxy 答的是它此刻已经学到的根路径，自己那一问还没回来时会答 `nil`，下游就此不再问——已知、未修。XPC 类来源与 `.local` 从不问。`injectedTCP` 虽然也是 socket，同样不问：它只通向真机上的载荷（模拟器里的载荷照旧走 Bonjour），答案总是 `nil`；而且问题会留在对端的接收缓冲里——载荷进程若在读到它之前退出，内核发出的是 RST 而不是 FIN，而引擎管理器正是靠「对端关闭」与「socket 出错」来区分「目标退出了」与「链路断了」（`RuntimeEngineManager.injectedDeviceEngineIsFinished`），已经退出的目标就会被当成断线一直留着。合入 `next` 时曾让它也去问，`InjectedDeviceEngineTests` 的「A payload that closes cleanly finishes the engine」随即变红。
- `RuntimeEngine.canonicalImagePath(_:)`（`nonisolated`）用问来的根路径规范化，幂等。客户端要拿原始路径与引擎给的路径比较或当键时，先过它：`FindCorpusCoordinator` 在 `requestBuild` / `cancelBuild` / `reconcile` 入口统一规范化并提供 `buildState(forImagePath:)`，`DocumentState.isSelectedRuntimeObjectInCurrentImage` 比较前规范化节点路径，`FindSession` 的三处比较（置顶请求、补搜的「已建 − 已搜 ∩ 范围」、摘要栏按范围计数）两边都先规范化。发给引擎的范围仍是原始写法，服务端自己规范化。
- 测试：`RuntimeEngineImagePathCanonicalizationTests`（纯函数；TCP 客户端学到根路径；对端答得慢时客户端照样等到、且只问一次；对端连上之后好一会儿才装上处理器时客户端照样问到；XPC 客户端从不问；不认识这条命令的对端既不拖住连接也不改路径），`setDyldRootPathForTesting(_:)` 是模拟根路径的接缝。

---

# 第二部分：RuntimeEngineManager / ProxyServer 架构

## 5. 三层职责划分

引擎侧有三个协作角色，请先记住它们的分工：

| 角色 | 位置 | 职责 |
|------|------|------|
| **`RuntimeEngine`**（actor） | `RuntimeViewerCore` | 单个运行时的连接 + 数据（imageList / imageNodes / 查询 RPC）。既能当 server 也能当 client；`RuntimeEngine.local` 按进程 bundle 决定在本进程执行还是转发给内嵌 XPC service（§3.6）。 |
| **`RuntimeEngineConnectionServer`**（actor） | `RuntimeViewerCore` | 「在一条连接上服务一台 engine」的公共部分：共享命令表、四种推送转发、初始数据。下面两个都用它。 |
| **`RuntimeEngineProxyServer`**（actor） | `RuntimeViewerCore` | 给**一个** engine 套一层 DirectTCP server，把它转成可被远端直连、镜像的服务；自己只管 TCP 传输与图标应答。 |
| **`RuntimeLocalServiceHost`**（class） | `RuntimeViewerCore` | `RuntimeViewerLocalService.xpc` 的全部工作：一台进程内 `.local` 引擎放在 service 的 listener 上对外服务。`RuntimeViewerCatalystService.xpc` 在 Catalyst 进程里做同一件事，用的也是它。 |
| **`RuntimeEngineManager`**（@MainActor class） | `RuntimeViewerEngineManagement` | 进程级单例。发现/生命周期/分组，编排 Sharing（server 侧）与 Mirroring（client 侧）。 |

`RuntimeEngineManager` 通过 `@Dependency(\.runtimeEngineManager)` 注入（遵循项目单例规范，`shared` 为 `fileprivate`）。

`RuntimeViewerEngineManagement` 是 `RuntimeViewerPackages` 里一个**不依赖 AppKit / RxSwift / Settings** 的 target（提案
[0035-engine-management-module](Evolutions/0035-engine-management-module.md)），无窗口的进程可以只链它。三件事因此留在模块外或以缝的形式出现：

- **配置**：`RuntimeEngineManagerConfiguration` 决定 Bonjour 广播、引擎共享、系统引擎、已注入进程重连各自开不开。App 用 `.application`（全开），无头 host 用 `.headlessHost`（只浏览、只重连，不广播不共享）。「My Mac」在哪个进程执行不是配置：`RuntimeEngine.local` 自己按进程 bundle 决定（§3.6），无头 host 是裸可执行文件、没有那个键，自动留在进程内。
- **事件**：manager 不再直接调用通知服务，而是发 `RuntimeEngineManagerEvent`（`engineConnected` / `hostDisconnected` / `catalystHelperUnavailable`）；App 层的 `RuntimeConnectionNotificationService.start()` 订阅 `eventPublisher` 转成系统通知。事件不重放，订阅要在第一条连接建立前完成（App 在 `applicationDidFinishLaunching` 里做）。**manager 从不观察 `RuntimeEngine.local` 的状态**：别的引擎报 `.disconnected` 即出列表，它报 `.disconnected` 意味着 service 退出了，引擎留在原位、连接自己重连；「重启了」这条通知由 `RuntimeConnectionNotificationService` 直接观察 `RuntimeEngine.local.statePublisher` 的 `.disconnected → .connected` 边沿发出，首次 `.connected` 不发。**连内嵌 service 的 Mac Catalyst 引擎同样不被观察**，理由相同；它连上时 manager 补发一次 `engineConnected`（观察本来会在订阅时发出的那一次），service 重启后暂不发通知。走 helper App 的 Catalyst 引擎（CLI 独立 host）照旧被观察，断线即出列表。
- **App 层叠加**：`RuntimeEngineIconProvider`（`RuntimeViewerAppUI/Engine/`）负责图标——本机进程查 Launch Services，镜像引擎解码 manager 保留的 `remoteIconData(for:)`；每个引擎在界面上用什么图标（所在机器的设备图标、文件自己的图标或进程自己的图标）也由它定：`icon(for:)` 给列表用（运行时源选择器的列表、Report 导航器的引擎分组），`sourcePickerIcon(for:)` 给工具栏的选择器用。`RuntimeViewerAppCore` 里的代码不直接用它，而是经接口 `RuntimeEngineIconProviding`（依赖 `\.runtimeEngineIconProviding`）取列表图标。`RuntimeEngineManager+Reactive`（`RuntimeViewerAppCore/Engine/`）提供 `rx.runtimeEngines` / `rx.runtimeEngineSections` 两个 `Driver`。
- **attach 流程**：`RuntimeProcessAttacher`（同模块）承接原先散在 `AttachToProcessViewModel` 里的「选载荷 → 装载荷 → 选传输 → 注入 → 确认握手」，ViewModel 只剩调用。载荷与 Catalyst helper 的路径经 `RuntimeViewerHelperClient` 的 `RuntimeResourceLocating` 取得，默认实现读 `Bundle.main`。

---

## 6. 整体架构图

```
                          ┌──────────────────────────────────────────────────┐
                          │              RuntimeEngineManager (@MainActor)     │
                          │                    单例 · 全局编排                  │
                          │                                                    │
   Bonjour 发现            │  @Published systemRuntimeEngines   [local, catalyst]│
  ┌──────────────┐        │  @Published attachedRuntimeEngines [注入的 App]     │
  │ NWBrowser    │───────>│  @Published bonjourRuntimeEngines  [局域网对端]     │
  │(RuntimeNetwork│  端点   │  @Published mirroredEngines        [镜像来的引擎]   │
  │  Browser)    │        │  @Published runtimeEngineSections  [按 host 分组 UI]│
  └──────────────┘        │                                                    │
                          │  ┌────────────────┐    ┌─────────────────────────┐ │
                          │  │ proxyServers    │    │ RuntimeEngineMirror     │ │
                          │  │ [id: ProxyServer]│    │ Registry (纯状态/可测)  │ │
                          │  └───────┬────────┘    └────────────┬────────────┘ │
                          └──────────┼──────────────────────────┼──────────────┘
                                     │ 每个本地引擎一个           │ reconcile 镜像
         ┌───────────────────────────┘                          │
         ▼  Sharing（server 侧）                                  ▼ Mirroring（client 侧）
  ┌─────────────────────┐                              ┌──────────────────────────┐
  │ RuntimeEngineProxy  │   DirectTCP(host:port)       │ 收到 RuntimeRemoteEngine  │
  │ Server (actor)      │ <═══════════════════════════ │ Descriptor → 建 directTCP │
  │  · 包住一个 engine   │      远端 Mac 直连过来          │   client engine 直连回去   │
  │  · 起 DirectTCP srv  │ ═══════════════════════════> │  → 放进 mirroredEngines   │
  │  · 转发 RPC + 推送    │      转发运行时数据/推送         │                          │
  └──────────┬──────────┘                              └──────────────────────────┘
             │ 代理
             ▼
      ┌──────────────┐
      │ RuntimeEngine │  真正持有运行时数据的引擎
      │  (被代理者)   │
      └──────────────┘


        引擎清单在 Bonjour 通道上双向流动：
        ┌──────────────┐   engineList (请求/心跳)    ┌──────────────┐
        │ 本机 Manager  │ ──────────────────────────>│ 对端 Manager  │
        │ (Bonjour       │ <──── engineListChanged ── │ (Bonjour      │
        │  client)       │        (server 主动推送)    │  server)      │
        └──────────────┘                             └──────────────┘
```

---

## 7. `RuntimeEngineManager` 逐部分详解

### 7.1 六个引擎集合

Manager 把所有引擎按来源分成六组 `@Published`，`runtimeEngines` 计算属性是除 `runtimeEngineSections` 之外五组之和：

- **`systemRuntimeEngines`**：`RuntimeEngine.local`（App 里转发给内嵌 XPC service，无头 host 里在进程内，见 §3.6）+ Mac Catalyst client 引擎。`launchSystemRuntimeEngines()` 把前者加进列表（它自己连接）；Catalyst 一半尽力而为，起不来只记日志并发 `catalystHelperUnavailable` 事件，不再连带跳过后面的已注入进程重连。Catalyst 引擎怎么起来由 `MacCatalystLaunching` 决定（测试缝）：`live` 在 App 里（`MacCatalystRuntimeService.embeddedServiceCredential` 非 `nil`）连内嵌的 Catalyst service，`helperApplication` 为 `nil`——连上即算数，不拉 helper、不轮询、不观察，也不订阅 daemon 可用性；在 CLI 独立 host 里经 daemon 拉 helper App，用 `engineList` 探测轮询最多 15 秒等它连回来，断线即出列表，daemon 重装时重启 Catalyst 引擎。
- **`attachedRuntimeEngines`**：注入到别的 App 得到的引擎——非沙盒走 XPC（`.remote`），沙盒走 localSocket。支持从持久化记录**重连已注入进程**（`reconnectInjectedXPCEngines` 读 Mach Service 注册表；`reconnectInjectedSocketEngines` 读本地 JSON 并 `kill(pid,0)` 探活）。
- **`bonjourRuntimeEngines`**：Bonjour 发现的对端。默认作为**管理型连接**（只跑引擎清单交换）在 UI 里隐藏；若对端不支持引擎共享（返回 0 个描述符）则升级为 `directBonjourEngines` 直接展示。
- **`mirroredEngines`**：经由引擎共享协议**镜像**来的远端引擎（`OrderedDictionary<engineID, Engine>`），由 `RuntimeEngineMirrorRegistry` 管理。
- **`fileRuntimeEngines`**：读磁盘上文件的引擎，一个文件一个，`hostInfo` 都是 `RuntimeHostInfo.files`，所以在菜单里自成一组「Files」。`startReading(_:)` 用 `fileEngineCredential`（测试缝，默认 `RuntimeFileService.credential(for:)`）给每个文件起一个文件 service 的专属实例（§3.6）：引擎**先登记、立刻返回**，实例在后台读文件，`waitUntilFileIsRead(by:)` 等结果（`runtimeEngine(reading:)` 是两者连用）。这样窗口能在读完之前打开；`.file` 来源经普通构造器建出的引擎从创建起就转发，读完之前的请求一律失败，不会被 App 进程自己的镜像回答。第一次就读不了的引擎从列表撤下，重读失败的再次停放。同一个 URL 再要一次返回列表里那个，配对的 cache 变了就停掉旧实例、在新实例里重读。`suspendFileEngine(_:)` 让进程退出、引擎留在列表里（同一个对象），`resumeFileEngine(_:)` 或再要一次该文件就重新连上、重新解析；同一引擎上的读与停按先后排队，停放不会插进一次读的中途。文件引擎不进 `startSharingEngines` 的组合，所以不起代理服务器；`.file` 的 `isMirrorableToPeers` 为 `false`，也不会出现在给对端的描述符里；CLI 的来源快照把它们滤掉。没有内嵌文件 service 的进程（测试、CLI 独立 host）拿到 `nil` 凭证，`startReading(_:)` 抛 `RuntimeFileEngineError.serviceUnavailable`。
- **`runtimeEngineSections`**：面向 UI 的最终产物，按 `hostID` 把引擎聚成分组（`rebuildSections()`）。

### 7.2 Bonjour 发现与连接

`init` 里**先起 Bonjour server 再起 browser**（保证本机 TXT 记录里的 `localInstanceID` 在被发现前已注册），browser 回调中：
- 用 `instanceID == localInstanceID` **过滤自己**。
- **跳过同一台 Mac 上的另一个 RuntimeViewer for Mac**（`isAnotherApplicationOnThisMac`：TXT 的 device ID 等于本机，系统版本以 `macOS ` 开头）。`localInstanceID` 按 bundle 各存一份，正式版与 Debug 版并排时彼此不是「自己」；而它们看到的是同一台 Mac 的同一份运行时，互相镜像只会多出一组同名的 Mac。同机的 iOS App、模拟器（device ID 是模拟器 UDID）照常连接。来历见 `ResolvedIssues/2026-11-29-instances-on-one-mac-rebuild-each-others-mirrors.md`。
- `connectToBonjourEndpoint` 建 `.bonjour(role: .client)` 引擎并连接。
- **韧性设计**（`Documentations/Plans/2026-03-03-bonjour-reliability.md` 的落地）：
  - `knownBonjourEndpointNames` 去重 + `pendingReconnectEndpoints` 处理"旧引擎还在拆、同名端点又冒出来"（iOS 后台恢复重广播）。
  - 连接失败指数退避重试（2s/4s/8s，`maxRetryAttempts = 3`）。
  - 连上后 `requestEngineList` 前**预留 2s**让对端的初始 `imageList`（常 >1MB）在 AWDL 通道上排空，避免小 RPC 排在大传输后超时。

### 7.3 心跳（AWDL 假死检测）

AWDL 路由的对端（iOS/visionOS/tvOS）即使进程已死，TCP keepalive 探针仍被主机内核应答，`NWConnection` 永远不 `.disconnected`。为此 `startBonjourHeartbeat` 每 30s 重发 `engineList`，连续 2 次超时（每次 15s 容忍 AWDL 拥塞）就 `stop()` 引擎，走正常断开路径清掉僵尸条目。

### 7.4 共用系统镜像：归属、借用与路由

本机 dyld shared cache 里的镜像（系统镜像）只由一个 engine 处理一次，别的 engine 借用（提案
[0081-shared-cache-images-across-engines](Evolutions/0081-shared-cache-images-across-engines.md)）。

- **归属**：管理器启动时用 `RuntimeSharedCachePartition.current()` 把本进程映射的 cache 划分一次：
  `LC_BUILD_VERSION` 只写了 Mac Catalyst 的镜像归 Mac Catalyst engine，其余归 My Mac。App 在 Rosetta 下
  或不是 Apple Silicon 时没有划分，整套机制不启用。
- **谁借用**：每次 `rebuildSections()` 末尾 `updateSharedCacheOwners()` 重算，把 `RuntimeSharedCacheOwners`
  交给 My Mac、Catalyst engine 与符合条件的附加进程——`.remote` / `.localSocket` 来源、不在 Rosetta 下、
  环境变量里没有 `DYLD_SHARED_REGION` 与 `DYLD_SHARED_CACHE_DIR`（`RuntimeSharedCacheEligibility`）。
  条件全在 App 一侧判定，不向 payload 发新命令。附加 engine 拿到借用关系后才交还给调用方；
  `sharesSharedCacheImages`（Settings › Developer）关掉时全部清空。
- **路由**（`RuntimeEngine.dispatch`）：命令声明自己关于哪个镜像（`subjectImagePath`）。关于借用镜像的
  交给归属 engine 的 `dispatchBorrowedRequest`；跨镜像的（`RuntimeEngineSpanningCommand`）同时问本 engine
  与各归属 engine，各取自己负责的镜像再合并；其余经 `dispatchToServingProcess` 发给服务进程。新命令
  怎么声明见 `RuntimeViewerCore/Sources/AGENTS.md`。单镜像查询里的跨镜像兜底（interface、父类链、协议树）
  在公开方法里接力，所以经 proxy 来的请求只由服务进程回答。
- **加载**：借用镜像的 `loadImage(at:)` 加载进归属 engine，不碰目标进程，借用方记下它算已加载；
  Load Frameworks… 用 `loadImageInServingProcess(at:)` 照旧加载进目标。
- **后台工作**：索引遍历遇到借用镜像，交给归属 engine 的多根批次（reason `.borrowed`）；特化本 engine
  自己的类型前，`.specializationCandidates` 批次在服务进程里为它已加载、又借用过的系统镜像建 section。
  App 里文档以借用者身份持有归属 engine 的后台工作（`RuntimeEngineBackgroundWorkRegistry.borrow`），
  `RuntimeEngineSession` 记下借用关系并按镜像分流；借用关系变化或归属 engine 重启时，正在借用的文档
  回到起点。借用者只让那份工作存在，不启动归属 engine 自己的索引（主程序批次与 Always Index），
  engine 重载、设置变化也不会；那要等有文档开在归属 engine 上（索引协调器的 `hasStarted`，见
  `ResolvedIssues/2026-11-10-catalyst-indexed-its-own-rows-for-a-window-on-my-mac.md`）。
- **镜像树**：用同一份 cache 的 engine 的「Dyld Shared Cache」树换成 `partition.imageRootNode`，路径
  集合相同才换。

### 7.5 状态观测与断开清理

`observeRuntimeEngineState` 订阅每个引擎的 `statePublisher`：
- `.connected` → 发 `RuntimeEngineManagerEvent.engineConnected`（App 层据此弹「已连接」通知）。
- `.disconnected` → `cleanupMirroredEnginesOnDisconnect` + `terminateRuntimeEngine`，并且只有当该 host **彻底从 sidebar 消失**（`runtimeEngineSections` 里不再有它）时才发 `hostDisconnected` 事件——避免直连 Bonjour 掉线但同一对端仍有转发镜像可见时的自相矛盾提示。

---

## 8. Sharing（server 侧）：把本地引擎变成可镜像的服务

`startSharingEngines()` 装了三样东西：

1. **`RuntimeEngine.engineListProvider`** = `buildEngineDescriptors`：为每个本地引擎（除 Bonjour server 自身、且必须**已有 ProxyServer**）产出一个 `RuntimeRemoteEngineDescriptor`：
   ```
   engineID      = "{hostID}/{localID}"          全局唯一
   directTCPHost = proxy.host                     ← 来自 ProxyServer 的 connectionInfo
   directTCPPort = proxy.port
   originChain   = engine.originChain + [localInstanceID]   ← 追加自己，供环路检测
   iconData      = proxy.iconData()               App 图标 PNG
   stableIdentity = engine.bookmarkScope.identityRawValue ?? ""          ← 见 §2.3 的注
   ```
   `stableIdentity` 是一个不透明字符串（`RuntimeBookmarkScope` 的落盘形式，见 §2.3 的注）。
   **连接层只搬运、不解析它**——`RuntimeRemoteEngineDescriptor` 本身也不在连接层，它和「engine」这个
   概念一起住在 `RuntimeViewerCore`。它让镜像端把书签与 sidebar 状态记在**被镜像那个引擎**的 scope 下，而不是
   镜像自己那条 `directTCP` 链路上——后者的 host 与 port 属于每会话新建的 proxy，拿它当键等于每次
   重连换一套。字段用 MetaCodable 的 `@Default("")` 标注：旧对端不发这个键，接收方回退到
   `RuntimeBookmarkScope.recovered(from:)`；旧对端读新数据时多出的键被忽略。**双向兼容，不要求同版本。**
2. **`updateProxyServers(for:)`**：订阅四个引擎集合的 `CombineLatest4`（同步、在 `willSet` 时刻送达；App 层的 `rx.runtimeEngines` 是同一组合的 Rx 桥接），为每个新引擎起一个 `RuntimeEngineProxyServer`（存入 `proxyServers[id]`），引擎消失则 `stop()` 并移除。Proxy 在 detached task 里 `start()`（不阻塞主 actor），起好后重新 `buildEngineDescriptors` 并通过 Bonjour server 引擎 `pushEngineListChanged` 推给已连的对端。
3. **Bonjour server 引擎连上事件** → 立即推当前引擎清单。

即：**每个本地引擎 → 一个 ProxyServer（DirectTCP 服务） → 一个描述符 → 通过 Bonjour 清单广播出去**。

---

## 9. `RuntimeEngineProxyServer` 逐部分详解

`RuntimeEngineProxyServer` 是一个 actor，把**单个** engine 包装成远端可直连的服务。

### 9.1 启动
```swift
connection = try await communicator.connect(
    to: .directTCP(name: id, host: nil, port: 0, role: .server),
    waitForConnection: false)          // 拿到端口即返回，异步 accept
host = connection.connectionInfo.host  // ← 就是 §3.4 里 DirectTCP server 透出的地址
port = connection.connectionInfo.port
```

### 9.2 客户端连上后（`statePublisher == .connected`）做三件事

1. **`setupRequestHandlers`** —— 调 `RuntimeEngine.registerSharedHandlers(on:engine:)`。这是**与 `RuntimeEngine` 自己 server 臂完全相同的共享命令集**（imageList / loadImage / runtimeObjectsInImage / specialize……）。共享注册表消除了"每加一条命令就要在两处并行改"的隐患。此外 Proxy 独有一条 `iconRequestCommand`，把 App 图标 PNG 发给连上的 client。
2. **`setupPushRelay`** —— 订阅被代理 engine 的 `imageNodesPublisher` 和 `dataChangePublisher`，把变化实时转发给远端 client。**每次 `.connected` 都会先 `pushRelaySubscriptions.removeAll()`** 再重挂，避免重连叠加导致同一变化被发 N 次。
3. **`sendInitialData`** —— 连上瞬间先把当前 `imageList` / `imageNodes` / 一个 `.fullReload` 推过去做首屏。

一句话：**ProxyServer = DirectTCP server + 把远端 RPC 桥到本地 engine + 把本地 engine 的推送转发给远端**。

---

## 10. Mirroring（client 侧）：把远端引擎搬进本地列表

当本机作为 Bonjour client 从对端收到引擎清单（`requestEngineList` 应答，或对端主动 `engineListChanged` 推送），进入 `handleEngineListChanged` → `RuntimeEngineMirrorRegistry.reconcile`。

对每个描述符：**用它的 `directTCPHost:directTCPPort` 建一个 `.directTCP(role: .client)` 引擎，直连回对端的 ProxyServer**，连上后放进 `mirroredEngines`。于是对端的运行时在本机 UI 里就像本地引擎一样可浏览。

### 10.1 `RuntimeEngineMirrorRegistry`（纯状态，可单测）

把原先内联在 Manager 里的字典写操作抽出来，三块状态：
- `engines: [engineID: RuntimeEngine]` —— 镜像实例。
- `ownership: [engineID: 直接上游]` —— 记录"这条镜像是从哪个直连对端转发来的"。先到先得：两个对端报同一 engineID，第一个占有。上游按 `mirrorUpstream(of:)` 记，即那条通道的 `source.identifier`（一个进程一个），**不按 `hostInfo.hostID`**——Bonjour 通道的 host ID 是设备级的，同一台设备上的几个上游共用它。
- `lastDescriptorIDsBySource: [上游: Set<engineID>]` —— 每源去重缓存，键同上。

`reconcile` 四步：
1. **环路检测**：丢弃 `originChain` 已含 `localInstanceID` 的描述符（防止 A→B→A 兜圈）。
2. **每源去重**：该源本次 ID 集合与上次相同 → `skippedDuplicate` 整体跳过。
3. **每源 reconcile**：移除"此源先前拥有、本次不再出现"的引擎。
4. **新增**（先到先得，engineID 已存在则跳过）。

### 10.2 断开清理的两种拓扑（`cleanupMirroredEnginesOnDisconnect`）

镜像可以级联（A → B → C）。断开一个直连对端时要同时覆盖两种角色：
- **中间节点断开**（B 在转发别人的引擎给我）：`clearAllOwnedBy(upstream:)` —— 删 `ownership == 通往 B 的通道` 的全部。
- **叶子节点断开**（C 自己的引擎可能经别的转发者到我，`ownership ≠ C`）：`clearAllWithHostID(hostID:)` —— 删 `engineID` 前缀为 `C/` 的全部。

两者匹配键不相交，并集覆盖所有拓扑；registry 对重叠是幂等的。

### 10.3 分组去重（`deduplicateForwardedMirrors`）

同一台对端我既直连、又收到别人转发的镜像时会出现重名重复条目。`rebuildSections` 后做一步过滤：同一 section 内，若一个镜像的显示名与本机对该 host 的**直连路由**同名，则丢弃镜像（保留直连）。放在分组步骤而非 reconcile 里，是为了让 registry 保留备用路由——直连一断，下一次 `rebuildSections` 镜像立刻补位，无需等上游重推。

---

## 11. 端到端数据流：一次跨 Mac 镜像

以「Mac-A 直连了一台 iPhone，Mac-B 想通过 Mac-A 看到这台 iPhone」为例，串起全部组件：

```
 iPhone ──Bonjour──> Mac-A                         Mac-A ──Bonjour──> Mac-B
 ───────────────────────────                       ─────────────────────────────
 ① Mac-A 的 Manager 发现 iPhone，                    ⑤ Mac-B 的 Manager 发现 Mac-A，
   建 .bonjour client 引擎并连上                        建 .bonjour client 引擎并连上
 ② Manager 为该引擎起 ProxyServer                     ⑥ requestEngineList → 收到 Mac-A
   （DirectTCP server, 拿到 host:port）                  的描述符（含 iPhone 引擎，
 ③ buildEngineDescriptors 产出描述符                     directTCPHost = Mac-A 的 Proxy 地址）
   engineID = "iPhoneHostID/local"                   ⑦ reconcile：环路/去重通过 → 新增
   directTCP = Mac-A_Proxy:port                        ⑧ 用该 host:port 建 .directTCP client
 ④ 通过 Bonjour server 引擎                              引擎，直连回 Mac-A 的 ProxyServer
   pushEngineListChanged 给 Mac-B                     ⑨ ProxyServer 把 RPC 桥到它代理的
                                                         iPhone 引擎；推送实时转发
                                                      ⑩ Mac-B 的 mirroredEngines 里出现
                                                         iPhone，UI 分组展示
```

数据平面（浏览类/成员地址等 RPC、imageNodes/dataChange 推送）全程走 **DirectTCP**（Mac-B ↔ Mac-A 的 Proxy ↔ iPhone 引擎）；控制平面（引擎清单）走 **Bonjour**。descriptor 里的 `originChain` 一路追加各跳的 `localInstanceID`，任何一跳发现自己已在链里就丢弃，杜绝环路。

---

## 12. 速查表

| 我想…… | 看这里 |
|--------|--------|
| 新增一种传输 | 实现 `RuntimeConnection`（或走 `RuntimeForwardingConnection` + `RuntimeUnderlyingConnection`），在 `RuntimeSource` 加 case，在 `RuntimeCommunicator.connect` 加分支 |
| 本地引擎为什么在另一个进程、service 崩了怎么恢复 | §3.6 + §5 的事件一节 + 提案 [0037-local-runtime-xpc-service](Evolutions/0037-local-runtime-xpc-service.md) |
| Mac Catalyst 引擎在 App 里为什么连 XPC service、CLI 独立 host 为什么还拉 helper App | §3.6 + §7.1 + 提案 [0051-catalyst-xpc-service](Evolutions/0051-catalyst-xpc-service.md) |
| 改线路格式 / 组帧 | `RuntimeMessageChannel.swift` + `RuntimeRequestData.swift` |
| 加一条业务 RPC 命令（Core 自己的） | 在 `RuntimeEngineCommandName.swift` 加一个 `CommandName` 常量 + 在 `RuntimeEngine.registerBuiltInHandlers` 加一行（Proxy 自动继承） |
| 加一条**别的模块**的 RPC 命令 | `extension RuntimeEngine.CommandName` 声明短名（前缀不变），再在那个模块里 `RuntimeEngine.addCommandExtension(named:install:)`；Core 一行不改。该模块的每个进程入口要调一次它的 install，漏调没有编译错误 —— 参照 `RuntimeViewerInjection` |
| 让一条长命令的取消跨过连接 | §4.5：进度命令加 `cancelsAcrossConnections`；只对旧对端从没服务过的新命令开启（命令扩展的命令同一条规则） |
| 调 Bonjour 发现/心跳/重试参数 | `RuntimeEngineManager` 顶部的 static 常量 |
| 系统镜像为什么由 My Mac / Catalyst 回答、新命令怎么声明路由 | §7.4 + `RuntimeViewerCore/Sources/AGENTS.md` |
| 理解镜像/断开/去重规则 | `RuntimeEngineMirrorRegistry`（纯逻辑，有单测）+ `Documentations/EngineMirroringWalkthrough.md` |
| 沙盒注入端口/角色反转 | `RuntimeLocalSocketConnection.swift` 顶部文档 + `RuntimeLocalSocketPortDiscovery` |
```
