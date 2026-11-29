# 2026-11-29 同一台 Mac 上的几个 RuntimeViewer 互相识别、轮流重建对方的镜像

**调查日期：** 2026-11-29
**修复落地：** 本日，分支 `fix/same-mac-instance-mirroring`
**Severity：** Medium —— 不崩、不丢数据，但几个实例之间不停地全量互推镜像列表，列表里还多出一组同名的 Mac
**触发场景：** 同一台 Mac 上同时开着正式版与 Debug 版 RuntimeViewer（再加一个实例时必然出现循环，见下文）

---

## 一览

| 字段 | 内容 |
|---|---|
| **现象** | 正式版与 Debug 版并排运行时互相识别：各自的引擎列表里多出一组与本机同名的 Mac，里面是对方的 My Mac 与 Mac Catalyst。有时几个实例陷入循环，两边都在不停地获取 |
| **影响范围** | 同一台 Mac 上任意两个以上的 RuntimeViewer for Mac（正式版、Debug、Debug-arm64e、别的 worktree 编出的 Debug）；以及另一台 Mac 上观察这台 Mac 的 RuntimeViewer |
| **根因** | 两处叠加。一是 RuntimeViewer 只凭安装 ID 认出自己，而安装 ID 按 bundle 各存一份，同机的另一个版本被当成外人镜像。二是镜像注册表按「直接上游的 `hostInfo.hostID`」给转发来的镜像记账、去重，而 Bonjour 管理通道的 host ID 是设备级的，同一台 Mac 上的所有 RuntimeViewer 共用它：一个观察者同时连着两个同机实例时，两份引擎清单写进同一格，谁推一次就删光另一方的镜像再重建 |
| **Status** | **Fixed** —— 注册表改按管理通道自己的 `source.identifier`（一个进程一个）记账；浏览时跳过同一台 Mac 上的另一个 RuntimeViewer for Mac |

---

## 现象与复现

用户报告：先开正式版、再开 Debug 版，两者会互相识别，有时出现死循环，两边都在获取。

应用自己的日志是 `info` / `debug` 级，不落盘；两台 Mac 近两周的系统日志里都没有两版同时运行的现场，所以没有抓到运行中的循环。下面的结论来自读代码，循环由单元测试复现（`SameMacForwarderMirroringTests`）：一个观察者先后收到同机两个实例推来的清单，第二份把第一份的镜像全部删掉；两边各自原样再推一次（相当于 30 秒一次的心跳），所有镜像都被重建。修复前四条断言全部失败。

## 根因

### 为什么互相识别

- 每个 RuntimeViewer for Mac 都既广播 Bonjour 服务、又搜索别人（`RuntimeEngineManagerConfiguration.application`），浏览回调只用 TXT 里的 `rv-instance-id` 过滤自己。
- `localInstanceID` 存在 `UserDefaults.standard`。正式版（`com.JH.RuntimeViewer`）与 Debug 版（`dev.JH.RuntimeViewer`）的偏好域不同，ID 各一份，于是彼此都不是「自己」，互相连上管理通道、互相镜像对方的引擎。
- 对方的引擎以对方的安装 ID 作 host ID（`RuntimeEngine.init` 的默认值），在列表里自成一组；组名是机器名，与本机那组一模一样。两个版本的显示名又都是 `RuntimeViewer`，广播的服务名也相同。

### 为什么会循环

- `connectToBonjourEndpoint` 给管理通道的 `hostInfo.hostID` 取 TXT 里的 `rv-device-id`。这是 MobileGestalt 的硬件 UDID，同一台 Mac 上的每个进程都一样（2026-11-29 用 `dns-sd -L` 读过本机广播的 TXT 核对）。
- `handleEngineListChanged` 把这个 host ID 当作上游的键交给 `RuntimeEngineMirrorRegistry.reconcile`，注册表用它做两件事：记每个镜像归谁（`ownership`），记每个上游上次报了哪些 ID（`lastDescriptorIDsBySource`）。
- 一个观察者 A 同时连着同机的 B 与 C 时，两份清单写进同一格：B 推来清单，C 的镜像被当成「这个上游不再报了」而删除、停掉，B 的镜像建起来；C 的下一次推送或心跳反过来删掉 B 的。
- 每次重建，新镜像连上对端的代理，代理就把整份镜像列表、镜像树和一次全量刷新推过来（常超过 1 MB）。新镜像又起新的代理，起好后向对端推清单；B、C 那边同样连着两个同机上游，也一样来回翻转。于是几个实例轮流全量拉取，心跳每 30 秒续一次，停不下来。
- **只有两个实例时**，每个观察者只有一个同机上游，这一格不会被争抢，读代码找不到必然的循环。用户表示出问题时可能还开着第三个实例（例如 agent 启动的 Debug、`RunScript.sh` 编的 Debug-arm64e）。

### 以前修过吗

- Bonjour 管理通道的 host ID 从安装级改成设备级，是 `abc1a96c`（2026-08-23，「给每个广播进程各自的身份」）为模拟器注入做的：一台模拟器上几个被注入的进程要落进同一组。
- 当时的自查记录 [SIMID.4](../KnownIssues/2026-08-22-simulator-injection-identity-findings.md) 已经指出，`engineID` 前缀与设备级 host ID 一起会在「一台设备上有几个可独立下线的进程」时出事，判为暂无触发面、不修，并写明出现「同一台设备上多个支持引擎共享的 Bonjour 服务进程」时必须重审。正式版与 Debug 版并排正是这种拓扑。本次的键碰撞是同一根因的另一处后果：SIMID.4 说的是前缀清理清过了头，这里是归属与去重的键撞在一起。
- 那次改动的提交说明还写过「`RuntimeSource.identifier` 改按进程级键，因为它是镜像注册表的键」，但 Manager 交给注册表的一直是 `hostInfo.hostID`，没有用上这个进程级键。

## 修复

1. **注册表按管理通道记账。** `RuntimeEngineManager.mirrorUpstream(of:)` 返回上游引擎的 `source.identifier`——Bonjour 管理通道是 `bonjour.{deviceID}-{pid}`，一个进程一个。`handleEngineListChanged` 与断开清理都用它；注册表的参数随之改名：`reconcile(descriptors:fromUpstream:…)`、`clearAllOwnedBy(upstream:)`、`clearAllForDisconnectedPeer(upstream:hostID:originInstanceID:)`。按 `engineID` 前缀的叶子清理照旧按 host ID 与安装 ID 匹配。
2. **同一台 Mac 上的 RuntimeViewer 互不镜像。** 浏览回调在过滤自己之后，再跳过 `isAnotherApplicationOnThisMac` 认定的对端：TXT 的 device ID 等于本机，且系统版本以 `macOS ` 开头（`RuntimeDeviceMetadata` 的格式，Mac Catalyst 进程写 `macCatalyst `，iOS App 写 `iOS `）。同机的 iOS App 与模拟器（device ID 是模拟器 UDID）照常连接。镜像同一台机器的同一份运行时没有用处，而互相占着对方 Bonjour 服务唯一的连接位，还会挡住别的 Mac。

用户决定同机实例互不镜像（而不是只修记账、保留互相显示）。

## 测试

- `SameMacForwarderMirroringTests`：同机两个上游先后推清单、再各推一次，两边的镜像都在，且没有被重建。修复前失败，修复后通过。
- `SameMacBonjourPeerTests`：同机的 Mac 应用被跳过；别的 Mac、同机的 iOS App 与 Mac Catalyst、缺 device ID 或缺元数据的对端都照常连接。先用总是返回 `false` 的占位实现（等同旧行为）确认「同机的 Mac 应用被跳过」一条失败，再换成真实现。
- `RuntimeEngineMirrorRegistryTests` 只随参数改名调整，断言不变。

## 横向排查

搜了所有拿 `hostInfo.hostID` 当键的地方，看哪里把它当成了「一个对端进程」：

- 分组（`rebuildSections`、`deduplicateForwardedMirrors`）与「这台主机是否还看得见」（`handleStateChange` 的 `stillReachable`）本来就按主机，没问题。
- `stopKeepingDeviceTargetAwake(forInjectedSource:)` 按设备 host ID 找 Bonjour 引擎，去请越狱设备上的 RuntimeViewer 放开被注入的目标。同一台设备上若还有别的 Bonjour 进程，可能找错对象。现在走不到：设备上的 payload 由注入方给了会合信息就反向连接（`.injectedTCP`），不进 `bonjourRuntimeEngines`，只有没收到会合信息的旧注入方才会让它广播。不修，记在这里。
- `clearAllWithHostID` 的前缀清理即 SIMID.4，见下。

## 没有修的

- **还没升级的实例仍会连过来。** 修复只管本进程主动连谁。已安装的正式版没有这次修复，仍会连上新 Debug 的管理通道并镜像它；等正式版也带上修复，同机实例才完全互不打扰。
- **经第三台 Mac 绕回来的镜像。** 同一局域网里另一台 Mac 上的 RuntimeViewer 会把它镜像到的「本机另一个实例」转发回来，本机照样会镜像（转发来的描述符里只有安装 ID，看不出它和本机在同一台设备上）。这条路不会循环，只会多出那一组。
- **SIMID.4 的前缀清理。** 仍可能在一个同机实例下线时多清掉经别人转发、指向同一台设备上其他进程的镜像；要第三台 Mac 参与才走得到，重审结论记在该条目里。
