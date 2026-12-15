# RuntimeViewerCore 包：模块地图总览

- **核对基准**: `be8e9fd5`（`next`，提交于 2026-12-08）——下面每个 `file:line` 与数字都对照过这个 commit，之后的改动从这里对账
- **范围**: `RuntimeViewerCore/`，一个 Swift 包：7 个库 target、4 个测试 target
- **规则**: [`RuntimeViewerCore/Sources/AGENTS.md`](../../../RuntimeViewerCore/Sources/AGENTS.md)（文件放哪、每个引擎命令怎么声明路由）、[`RuntimeViewerCore/Tests/AGENTS.md`](../../../RuntimeViewerCore/Tests/AGENTS.md)（测试不碰真实的派生数据与类型索引）、根目录 [`AGENTS.md`](../../../AGENTS.md)
- **术语**: 命令扩展、内置命令、归属 engine、借用、派生数据等见 [术语表](../../Glossary.md)

## 这是什么

RuntimeViewer 的引擎。它读 Mach-O 镜像——进程内存里的、dyld shared cache 里的、磁盘上的文件——列出其中的 Objective-C、Swift 与 C++ 对象，打印每个对象的接口，给镜像建索引、建搜索语料、导出；再经 XPC、本地 socket、TCP、Bonjour 把这些能力提供给别的进程，所以 App 能看本机、Mac Catalyst、注入了的模拟器或真机进程、另一台 Mac。界面不在这里：ViewModel 与视图在 `RuntimeViewerPackages`，见那边的 `AGENTS.md`。

## 七个 target

| Target | 规模（源文件 / 行） | 做什么 | 地图 |
|--------|------------------|--------|------|
| `RuntimeViewerCore` | 238 / 28,827 | `RuntimeEngine` 与它的命令表；从镜像到对象、接口、关系；后台索引、Find 语料、派生数据、导出；本地 / 文件 / 框架 service 的服务端 | [RuntimeViewerCore.md](RuntimeViewerCore.md) |
| `RuntimeViewerCommunication` | 68 / 7,726 | 进程之间的连接与消息通道；`RuntimeSource` 是「连到哪」的身份；helper daemon 的请求类型 | [RuntimeViewerCommunication.md](RuntimeViewerCommunication.md) |
| `RuntimeViewerCrossReferences` | 41 / 3,851 | 交叉引用（谁调了谁、类型引用、函数清单、反汇编），装进引擎的命令扩展 | [RuntimeViewerCrossReferences.md](RuntimeViewerCrossReferences.md) |
| `RuntimeViewerInjection` | 9 / 941 | 进程注入的五个命令，装进引擎的命令扩展 | [RuntimeViewerInjection.md](RuntimeViewerInjection.md) |
| `RuntimeViewerUtilities` | 2 / 117 | 设备标识、沙盒探测之类的小工具 | [RuntimeViewerUtilities.md](RuntimeViewerUtilities.md) |
| `RuntimeViewerObjC` | 2 / 59 | Swift 发不出、只能用 C 写的几个调用 | [RuntimeViewerObjC.md](RuntimeViewerObjC.md) |
| `RuntimeViewerService` | 1 / 39 | 特权 helper daemon 的入口 | [RuntimeViewerService.md](RuntimeViewerService.md) |

测试 target 不单独成文，并进对应地图的「测试」一节：`RuntimeViewerCoreTests`（120 个文件 / 23,829 行）、`RuntimeViewerCommunicationTests`（22 / 5,404）、`RuntimeViewerCrossReferencesTests`（11 / 2,076）、`RuntimeViewerInjectionTests`（3 / 679）。

## 依赖方向

箭头指向被依赖的一方（`RuntimeViewerCore/Package.swift:281` 起的 `targets`）：

```
RuntimeViewerInjection ──────┬──▶ RuntimeViewerCore ──┬──▶ RuntimeViewerCommunication ──▶ RuntimeViewerUtilities ──▶ RuntimeViewerObjC
                             └────────────────────────┼──▶ RuntimeViewerCommunication
RuntimeViewerCrossReferences ───▶ RuntimeViewerCore   └──▶ RuntimeViewerObjC
RuntimeViewerService ───────────▶ RuntimeViewerCommunication
```

- **Core 不认识两个命令扩展**：注入与交叉引用依赖 Core，反过来不行。它们在运行时经 `RuntimeEngine.addCommandExtension(named:install:)` 把命令装进命令表。这样 Core 仍能编给 watchOS、tvOS 这些没有注入能力的平台，注入的载荷也能链接这两个模块（`RuntimeViewerCore/Package.swift:78` 的注释）。
- **上游库**：Core 读镜像靠 MachOKit、MachOObjCSection、MachOSwiftSection、MachOKitExtensions、swift-demangling、swift-semantic-string，以及只在 macOS 用的 swift-type-indexing；Communication 靠 SwiftyXPC、swift-helper-service、swift-injection-peer（三个都只在 macOS）。各自分担什么，见两份大地图的「上游库分工」。这七个读镜像的库里，MachOKit、MachOObjCSection、MachOSwiftSection、swift-semantic-string、swift-demangling 钉 `branch: "next"`，MachOKitExtensions 与 swift-type-indexing 按版本（`RuntimeViewerCore/Package.swift:108` 起）。交叉引用的分析另取私有包 swift-disassembler（钉 `branch: "main"`），只在 `SwiftDisassembler` trait 打开的官方构建里解析与链接，见 [RuntimeViewerCrossReferences.md](RuntimeViewerCrossReferences.md)。

## 谁在用、跑在哪些进程

App 进程自己从不 dlopen、不索引镜像：「My Mac」的工作在本地 XPC service 里做（根目录 `AGENTS.md` 的 `RuntimeViewerLocalService` 一节）。所以同一份 Core 跑在很多进程里，每个进程的入口要做几次一次性调用：

| 进程 | 入口 | 注入 + 交叉引用 `install()` | 类型索引 | 派生数据 |
|------|------|:--:|:--:|:--:|
| macOS App | `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/App/AppDelegate.swift:71` | ✓ | — | — |
| 本地 service（My Mac） | `RuntimeViewerUsingAppKit/RuntimeViewerServicePlugin/ServicePluginEntry.swift:129` | ✓ | ✓ | ✓ |
| Catalyst service | `RuntimeViewerUsingAppKit/RuntimeViewerServicePlugin/ServicePluginEntry.swift:101` | ✓ | ✓ | ✓ |
| 文件 service | `RuntimeViewerUsingAppKit/RuntimeViewerServicePlugin/ServicePluginEntry.swift:152` | ✓ | ✓ | 文件专用开关 |
| 框架 service（Load Frameworks） | `RuntimeViewerUsingAppKit/RuntimeViewerServicePlugin/ServicePluginEntry.swift:197` | ✓ | ✓ | — |
| Catalyst helper | `RuntimeViewerUsingAppKit/RuntimeViewerServicePlugin/ServicePluginEntry.swift:67` | ✓ | ✓ | — |
| `runtime-viewer-cli` | `RuntimeViewerCommandLine/Sources/runtime-viewer-cli/RuntimeViewerCommandLineMain.swift:19`；App 包里那份在 `RuntimeViewerUsingAppKit/runtime-viewer-cli/RuntimeViewerCommandLineMain.swift:25` | ✓ | 只在独立 host | — |
| 注入的载荷（三个 Server target 共用源码） | `RuntimeViewerServer/RuntimeViewerServer/RuntimeViewerServer.swift:57` | ✓ | — | — |
| iOS / visionOS / 越狱版 | `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/App/InjectionServiceRegistrar.swift:36`、`RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/App/AppDelegate.swift:48` | ✓ | — | — |
| 特权 helper daemon | `RuntimeViewerUsingAppKit/RuntimeViewerService/main.swift` 与旧的 `com.JH.RuntimeViewerService/main.swift` | 不服务引擎 | — | — |

- 三个开关是 `RuntimeInjection.install()` / `RuntimeCrossReferences.install()`、`RuntimeTypeNames.enableInThisProcess()`（`RuntimeViewerCore/Sources/RuntimeViewerCore/TypeNames/RuntimeTypeNames.swift:22`）、`RuntimeDerivedData.enableInThisProcess()`（`RuntimeViewerCore/Sources/RuntimeViewerCore/DerivedDataStorage/RuntimeDerivedData.swift:27`，文件 service 用同文件 `:43` 的 `enableForFileEngineInThisProcess()`）。CLI 的类型索引只在独立 host 打开（`RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/Host/CommandLineHostServer.swift:111`）：App 充当 host 时转发给自己的 service。
- **漏调不会编译失败**：漏了 `install()`，对端分不清「没装」和「旧版本」；漏了派生数据，那个进程只是悄悄不存盘。新加一个服务引擎的进程，照上表补齐。
- 应用层的包（`RuntimeViewerAppCore`、`RuntimeViewerEngineManagement` 等）、`RuntimeViewerMCP`、`RuntimeViewerCommandLine` 都链接 Core。包外 `import RuntimeViewerCore` 的文件有 434 个，其中 273 个在 `RuntimeViewerAppCore` 与它的测试里。

## 改动之前要知道的五件事

1. **对端可能是旧版本**。命令名、请求与回答的载荷、`RuntimeObject.Properties` 的位都是线上格式：另一台 Mac 上的旧版 App、旧版本注入进去的载荷都会收到新版本发的请求。旧载荷遇到不认识的命令会断开连接，所以新命令在能工作之前不许让载荷回答（`RuntimeViewerCore/Sources/AGENTS.md`）。改载荷的做法见 [`CommunicationAndEngineArchitecture.md`](../../CommunicationAndEngineArchitecture.md) §4.4。
2. **部署下限很低**。包的平台是 macOS 10.15、iOS 13、watchOS 6、tvOS 13、visionOS 1（`RuntimeViewerCore/Package.swift:62`），因为注入的载荷要能进老系统上的进程；应用层的包是 macOS 15 / iOS 18。新 API 要加 `#available`；代码跑在 Mac Catalyst 进程里时 `#available(macOS …)` 不可信，要检测符号（[RuntimeViewerCore.md](RuntimeViewerCore.md) 的「坑」一节）。
3. **每个引擎命令都要声明路由**：只关于一个镜像、关于全部镜像，还是两者都不是。Core 的命令漏了，`SharedCacheRoutingDeclarationTests` 会失败（`RuntimeViewerCore/Sources/AGENTS.md`）。
4. **一个顶层类型一个文件，目录按功能分**。`InternalImportsByDefault`（SE-0409，`import` 默认只在模块内可见）在除 `RuntimeViewerObjC`、`RuntimeViewerUtilities` 之外的五个 target 上打开（`RuntimeViewerCore/Package.swift:320`），公开 API 用到上游类型时要写 `public import`。
5. **测试不碰用户的真实数据**：派生数据放临时目录，测试里不调两个 `enableInThisProcess()`（`RuntimeViewerCore/Tests/AGENTS.md`）。

## 阅读顺序

1. 本页，再看 [`CommunicationAndEngineArchitecture.md`](../../CommunicationAndEngineArchitecture.md) 第 1–2 节：一个连接协议、几种传输。
2. [RuntimeViewerCore.md](RuntimeViewerCore.md) 的「一、引擎骨架」：命令表、`.local` 怎么转发进 service。
3. [RuntimeViewerCommunication.md](RuntimeViewerCommunication.md)：引擎之间怎么连。
4. [RuntimeViewerCore.md](RuntimeViewerCore.md) 的二、三两部分：从镜像到接口，搜索与后台工作。
5. [RuntimeViewerInjection.md](RuntimeViewerInjection.md)：命令扩展的样板；再看 [RuntimeViewerCrossReferences.md](RuntimeViewerCrossReferences.md)。
6. 其余三个小 target 用到再看。

## 构建与测试

```bash
cd RuntimeViewerCore
swift build --build-tests
swift test --skip-build --filter RuntimeViewerCommunicationTests     # a test target, or a suite's type name
```

- 测试用 swift-testing。agent 照根目录 `AGENTS.md` 的 *Testing* 一节经 `queued-build` 跑，并带自己的 `--scratch-path`（那一节以 `RuntimeViewerPackages` 为例，换成 `RuntimeViewerCore` 即可）。
- 包级构建要用上游库的本地检出时，加 `USING_LOCAL_DEPENDENCIES=1`（`RuntimeViewerCore/Package.swift:21`）：它打开这份清单里所有依赖的本地候选（检出旁边的同名目录）。在 App 里试本地改动用 `RuntimeViewer-Local.xcworkspace`。两者的区别见 [`Guides/LocalDependencies.md`](../../Guides/LocalDependencies.md)。
- 整个包用 Swift 5 语言模式（`RuntimeViewerCore/Package.swift:427`）。

## 维护这组地图

- 每份地图头部都有「核对基准」。对账时从那个 commit 起，看地图引用的文件改了哪些：

  ```bash
  baseline=be8e9fd5
  comm -12 <(git diff --name-only "$baseline..HEAD" | sort -u) \
           <(grep -ohE '[A-Za-z0-9_./+-]+\.(swift|h|m):[0-9]+' Documentations/ModuleMaps/RuntimeViewerCore/*.md | cut -d: -f1 | sort -u)
  ```

- 地图里的 `file:line` 一律写相对仓库根的完整路径，上面的命令才找得到；同一行里重复引用同一个文件时写 `:行号`。
- 地图写的是读代码之前该知道的事：代码在哪、关键流程、怎么下手、坑。某个功能的完整讲解写进功能地图、走读或实现说明，这里只放链接。
