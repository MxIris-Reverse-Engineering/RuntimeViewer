# RuntimeViewerService 模块地图

- **核对基准**: `4d227675`（`next`，提交于 2026-12-08）——下面每个 `file:line` 都对照过这个 commit，之后的改动从这里对账
- **所属**: [RuntimeViewerCore 包总览](README.md)
- **术语**: helper daemon 见 [术语表](../../Glossary.md)

## 这是什么

特权 helper daemon 的入口（1 个文件、39 行，整个文件只在 macOS 上编）。daemon 经 `SMAppService` 安装，替 App 做需要特权的事：列进程、注入、读文件，以及记录注入进程登记的端点。`RuntimeViewerService.run()` 起一个 `HelperServer`，挂上四个服务，然后一直运行（`RuntimeViewerCore/Sources/RuntimeViewerService/RuntimeViewerService.swift:24`）：

| 服务 | 来自 |
|------|------|
| `ApplicationsService`、`InjectionService`、`FilesService` | swift-helper-service |
| `InjectedEndpointRegistryService` | swift-injection-peer |

服务的实现都在这两个上游库里，这个 target 只负责把它们装在一起。它放在 Core 包里而不是 `RuntimeViewerPackages`，是因为这两个库的版本下限只在 Core 的清单里声明，daemon 也不链接 `RuntimeViewerPackages` 的任何东西（`RuntimeViewerCore/Package.swift:96` 的注释）。

## 边界

- **依赖**：`RuntimeViewerCommunication`（Mach 服务名 `RuntimeViewerMachServiceName` 与协议版本 `RuntimeViewerServiceVersion`），以及上面两个库的服务端产品（`RuntimeViewerCore/Package.swift:379`）。
- **谁用它**：只有两个 daemon target 的 `main.swift`——`RuntimeViewerUsingAppKit/RuntimeViewerService/main.swift` 与旧的 `RuntimeViewerUsingAppKit/com.JH.RuntimeViewerService/main.swift`。

## 常见改动怎么下手

- **给 daemon 加一个服务**：服务写在 swift-helper-service 或 swift-injection-peer → 在 `RuntimeViewerService.swift:28` 的服务列表里加上 → 在 `Package.swift` 加对应的服务端产品 → 请求类型在 Communication 补遵循，见 [RuntimeViewerCommunication.md](RuntimeViewerCommunication.md) 的「加一个 helper daemon 请求」。
- **改了 daemon 的行为，要让已装的旧 daemon 被换掉**：抬 `RuntimeViewerServiceVersion`（`RuntimeViewerCore/Sources/RuntimeViewerCommunication/HelperService/RuntimeViewerMachService.swift:72`）。App 拿它与已装 daemon 报告的版本比较，不相等就重装（`RuntimeViewerPackages/Sources/RuntimeViewerHelperClient/HelperServiceManager.swift:360`）。要不要抬，按 `Documentations/SparkleRelease.md` 的发版前检查判断。

## 测试

没有自己的测试 target；四个服务各在自己的上游库里测。

## 坑

- **daemon 不服务引擎**，所以不调 `RuntimeInjection.install()` 与 `RuntimeCrossReferences.install()`。
- **Debug 下 Mach 服务名随 arm64e 变体而变**，必须在第一次读服务名之前选定；arm64e 构建的 `main.swift` 因此先设变体标志再 `run()`。见 `ResolvedIssues/2026-09-18-arm64e-variant-selected-after-window-restoration.md`。
- 两个 daemon target 的名字不以 RuntimeViewer 开头，xcconfig 里有些按名字匹配的设置要单独列它们，见 `Configurations/AGENTS.md`。

## 相关文档

- [0019-helper-daemon-reinstall-button](../../Evolutions/0019-helper-daemon-reinstall-button.md)：设置页的 helper 重装按钮。
- `Documentations/Plans/2026-05-23-helper-service-extraction-design.md`：helper 拆成 swift-helper-service 的背景。
