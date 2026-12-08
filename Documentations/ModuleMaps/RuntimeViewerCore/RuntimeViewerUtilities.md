# RuntimeViewerUtilities 模块地图

- **核对基准**: `4d227675`（`next`，提交于 2026-12-08）——下面每个 `file:line` 都对照过这个 commit，之后的改动从这里对账
- **所属**: [RuntimeViewerCore 包总览](README.md)

## 这是什么

放在通信层之下、与具体服务无关的小工具（4 个文件、148 行）。单独做成一个产品，`RuntimeViewerCommunication`、引擎管理和注入的载荷都能用。

- **依赖**：`RuntimeViewerObjC`（`sandbox_check` 的包装）、swift-mobile-gestalt（取设备 UDID）、LaunchServicesPrivate（`LSBundleProxy`）。见 `RuntimeViewerCore/Package.swift:396`。
- **谁用它**：
  - `RuntimeViewerCore/Sources/RuntimeViewerCommunication/Connections/Network/RuntimeNetworkBonjour+LocalIdentity.swift:3`：Bonjour 广播里的本机设备标识。
  - `RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/RuntimeProcessAttacher.swift:96`：注入 Mac 进程前，判断目标的沙盒是否挡住 helper 的 Mach service。
  - `RuntimeViewerServer/RuntimeViewerServer/RuntimeViewerServer.swift:72`：注入的载荷对自己做同样的判断，与宿主得出同一个结论。

## 代码在哪

```
RuntimeViewerCore/Sources/RuntimeViewerUtilities/
├── DeviceIdentifier.swift                        设备 UDID：先问 MobileGestalt，问不到就用钥匙串里存的一个 UUID
├── SandboxProbe.swift                            （macOS、Catalyst）某个 pid 的沙盒会不会拒绝查找某个 Mach service
├── LSBundleProxy+Sandbox.swift                   （macOS、Catalyst）isSandbox
└── NSRunningApplication+ApplicationProxy.swift   （macOS）applicationProxy、isSandbox
```

## 地标

- `SandboxProbe.isMachLookupBlocked(pid:globalName:)`（`RuntimeViewerCore/Sources/RuntimeViewerUtilities/SandboxProbe.swift:38`）：决定注入后走 XPC Mach service 还是退回 localhost socket。直接问 `sandbox_check`，所以 App Sandbox 的 App 与带 seatbelt 配置的系统 daemon 两种都认得出；后者没有 App Sandbox 的 entitlement，看 entitlement 会漏掉。
- `DeviceIdentifier.uniqueDeviceID`（`RuntimeViewerCore/Sources/RuntimeViewerUtilities/DeviceIdentifier.swift:7`）。

## 常见改动怎么下手

- **加一个通用探测**：这里只放「问一个 pid 或一个名字」这类与具体服务无关的问题，服务名由调用方传进来（`SandboxProbe.swift:26` 的注释）。
- **不要在这里判断「目标会不会拒绝 dlopen」**：那决定 dlopen 与 `mach_vm_remap` 两种注入方式，归执行注入的 daemon 管（swift-helper-service 的 `InjectionStrategy`）；两边各存一份规则迟早会不一致（`SandboxProbe.swift:50` 的注释）。

## 测试

没有自己的测试 target。`SandboxProbe` 的调用分支由 `RuntimeViewerPackages` 的 `RuntimeProcessAttacherTests` 覆盖一部分，设备标识经 Core 的 `RuntimeBookmarkScopeTests` 间接测到。

## 坑

- **钥匙串副作用**：MobileGestalt 没有答案时，`DeviceIdentifier.uniqueDeviceID` 会往钥匙串写一项。在注入的进程里，这一项会写进**目标进程**的钥匙串。现在有两道互不相干的门挡着这条路（模拟器上先返回 `SIMULATOR_UDID`；MobileGestalt 先于钥匙串答出），拆掉任何一道，载荷的「在注入进程里」标志就得把它也管起来（`RuntimeNetworkBonjour+LocalIdentity.swift:30` 的注释）。
- **探测失败按「没被挡」处理**：`sandbox_check` 出错返回 `-1`，只有正数才算拒绝，保持默认走 XPC。
- **`NSRunningApplication.applicationProxy` 与两个 `isSandbox` 在仓库里没有调用方**，LaunchServicesPrivate 依赖也只被这两个文件用到。删之前先确认 Xcode 工程与 Tuist 描述里没有引用。

## 相关文档

- `Documentations/ResolvedIssues/2026-07-14-seatbelt-daemon-injection-socket-fallback.md`：`SandboxProbe` 的由来——系统 daemon 被注入后连不上 helper。
- [0033-runtime-bookmark-scope](../../Evolutions/0033-runtime-bookmark-scope.md)：设备标识进了书签作用域。
