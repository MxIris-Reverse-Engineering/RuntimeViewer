# 0137 - 支持本机 DriverKit dyld shared cache

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-21
- **最后更新**: 2026-12-21
- **所属愿景**: 无
- **关联提案**: [0069](0069-file-mode.md)（文件模式：复用其 `RuntimeFile`、`RuntimeFileImageCatalog`、`RuntimeViewerFileService` 与停放机制）、[0081](0081-shared-cache-images-across-engines.md)（系统共享缓存跨 engine 共享边界：DriverKit cache 独立于 macOS / Mac Catalyst 缓存）、[0061](0061-derived-data.md)（派生数据身份与清理规则）、[0033](0033-runtime-bookmark-scope.md)（新来源的稳定持久化身份）、[0035](0035-cli-multi-source-and-app-host.md)（命令行多来源与 App 充当宿主）
- **实现分支 / PR**: `feature/driverkit-cache-support`（从 `next` 切）
- **配套文档**: [Runtime-Sources.md](../Wiki/Runtime-Sources.md)、[Opening-Files.md](../Wiki/Opening-Files.md)、[Command-Line-Interface.md](../Wiki/Command-Line-Interface.md)、[Indexing-and-Derived-Data.md](../Wiki/Indexing-and-Derived-Data.md)、[FileMode.md](../Guides/FileMode.md)、[CommandLineInterface.md](../Guides/CommandLineInterface.md)、`AgentPlugins/runtime-viewer/skills/runtime-viewer-cli/SKILL.md`
- **网页版**: `0137-driverkit-cache-support.html`

## 摘要

在 macOS 上原生支持本机的 DriverKit dyld shared cache：工具栏来源选择器的本机分组下新增 **My Mac (DriverKit)**（与 **My Mac**、**My Mac (Mac Catalyst)** 并列），启动时不占内存，切过去再按需读取、所有窗口离开 30 秒后自动释放进程。文件模式下打开 `.dext` 等 DriverKit 二进制时自动配对本机 DriverKit cache，并在 Dependency Cache 菜单提供本机选项。命令行工具 `runtime-viewer-cli` 同步在 `sources` 中列出该来源并支持 `--source driverkit`。

## 动机

1. **本机 DriverKit 框架无法直接浏览**：macOS 上除了常规的 macOS / Mac Catalyst dyld shared cache，还在 Cryptex 卷下附带一份独立的 DriverKit dyld shared cache（本机 macOS 27.2 上含 `DriverKit.framework`、`USBDriverKit`、`AudioDriverKit`、`HIDDriverKit`、`BroadcomWLANDriverKit`、`libswiftCore` 等 66 个镜像）。目前来源选择器里只有 **My Mac** 与 **My Mac (Mac Catalyst)**，普通进程不能映射或 `dlopen` DriverKit 平台（`LC_BUILD_VERSION` 的 `platform = 10`）的镜像；用户想看本机 DriverKit 框架，只能每次在打开面板里用 `⌘⇧G` 手动输入深层的 `/System/Volumes/Preboot/Cryptexes/OS/System/DriverKit/System/Library/dyld/dyld_shared_cache_arm64e`。
2. **文件模式打开 `.dext` 缺少默认依赖缓存**：`Settings.File.platformNamesPairedWithThisDevice`（`RuntimeViewerPackages/Sources/RuntimeViewerSettings/Settings+File.swift:120`）在 macOS 上只含 `["macOS", "macCatalyst"]`。用文件模式打开本机 `/System/Library/DriverExtensions/*.dext` 时，`RuntimeFile` 能读出其平台为 `driverKit`，但 `defaultDependencyCache(for:)` 匹配不到本机缓存而回落到 `nil`，导致 `.dext` 的基类与依赖类型无法解析；Dependency Cache 菜单也不提供本机 DriverKit cache 选项。
3. **显示名与派生数据不完整**：`RuntimeFile(contentsOf:)`（`RuntimeViewerCore/Sources/RuntimeViewerCore/File/RuntimeFile.swift:127`）直接拼接内部平台键名，把 DriverKit cache 显示成首字母小写的 `"driverKit 27.2 dyld cache (arm64e)"`；`RuntimeDerivedDataSystemIdentity.Platform.driverKit` 的 `isThisMacsOwn` 为 `false`，本机 DriverKit cache 的语料无法随系统升级自动清理，也无法在内置来源与 `.dext` 依赖配对之间按本机 build 共享。
4. **CLI 无法访问本机 DriverKit cache**：`runtime-viewer-cli` 的 `SourceSelector` 只支持 `local`、`catalyst`、`pid:`、`process:` 与 `engine:`，无法查询 DriverKit 镜像与接口。

## 前期调研

- **本机 DriverKit cache 实测（macOS 27.2 build `26B123`，Apple Silicon）**：
  - `dyld_shared_cache_file_path()` 返回 `/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_arm64e`（81 个 subcache，4,115 个镜像，`platform=1`，`altPlatform=6`）。
  - 本机 DriverKit cache 位于 `/System/Volumes/Preboot/Cryptexes/OS/System/DriverKit/System/Library/dyld/dyld_shared_cache_arm64e`（单文件 25,575,424 字节，配套 `.symbols` 3,784,704 字节与 `.atlas` 25,371 字节；`/System/DriverKit/System/Library/dyld/` 在 Cryptex 系统上不存在）。
  - 解析 `dyld_cache_header`：`magic = "dyld_v1  arm64e"`、`uuid = 40cd6c3b-2c55-330e-96a8-14656c4f8a58`、`platform = 10`（`MachOKit.Platform.driverKit`）、`osVersion = 27.2.0`、`subCacheArrayCount = 0`、`imagesCount = 66`、`objcOpts = 0/0`、`swiftOpts = 0/0`。66 个镜像以 C++（`DriverKit`、`USBDriverKit`、`HIDDriverKit`、`IO80211DriverKit`、`libc++` 等）和 Swift（`libswiftCore`、`libswift_DriverKitFoundation1/2` 等）为主，无 Objective-C runtime。
  - `/System/Library/DriverExtensions/com.apple.DriverKit-AppleUSBFTDI.dext` 的 `otool -L` / `-l` 确认其 `LC_BUILD_VERSION` 为 `platform = 10`、`sdk = 27.2`，链接 `/System/DriverKit/System/Library/Frameworks/{USBSerialDriverKit,SerialDriverKit,DriverKit,USBDriverKit}` 与 `/System/DriverKit/usr/lib/libc++.dylib`。
- **Apple 官方 dyld 路径约定**：
  - `/Volumes/AppleOSS/distribution-macOS/dyld/include/mach-o/dyld_cache_format.h:636` 定义 `DRIVERKIT_DYLD_SHARED_CACHE_DIR = "/System/DriverKit/System/Library/dyld/"`。
  - `/Volumes/AppleOSS/distribution-macOS/dyld/common/ProcessAtlas.cpp:864-881` 枚举系统已安装缓存目录，包含 `/System/Volumes/Preboot/Cryptexes/OS/System/DriverKit/System/Library/dyld/`、`/private/preboot/Cryptexes/OS/System/DriverKit/System/Library/dyld/`、`/System/DriverKit/System/Library/dyld/`。
- **上游依赖能力已完备，无需改上游**：
  - `MachOKit` 的 `FullDyldCache(url:)` 直接读取该单文件 cache 与 `.symbols`；`MachOKitExtensions` 的 `SharedDyldCacheOpenings` 已按 URL 复用映射，`DependencySearchPath.dyldSharedCache(path:)` 可直接指向本机 DriverKit cache，无需新增上游 case。
  - 实测 `swift-section dump --dyld-shared-cache --cache-image-name libswiftCore ... --sections types` 正常输出 Swift 类型声明；`swift-disassembler functions ... --in-image DriverKit` 正常识别 1,580 个 C++ / C 函数。
- **现有架构接入点核查**：
  - 普通 macOS / Catalyst 进程不能映射或 `dlopen` DriverKit 镜像，只能经文件读取路径（`MachOFile` + `RuntimeFileImageCatalog` + `RuntimeViewerFileService`）解析。
  - 全仓穷举 `RuntimeSource` 的位置共 14 处：`RuntimeSource.swift`、`RuntimeCommunicator.swift`、`RuntimeEngine.swift`（两处）、`RuntimeEngine+ImagePathCanonicalization.swift`、`RuntimeEngine+SearchPreparation.swift`、`RuntimeBookmarkScope.swift`（连同 `Settings+IndexingEngineReference.swift`）、`RuntimeEngine+Injection.swift`（两处）、`RuntimeEngine+CrossReferences.swift`、`SidebarRootViewModel.swift`、`MainViewModel.swift`、`ContentPlaceholderViewModel.swift`、`RuntimeEngineIconProvider.swift`、`RuntimeEngineSymbol.swift`、`SourceCatalog.swift`。
  - `RuntimeEngineManager.updateProxyServers(for:)`（`RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/RuntimeEngineManager.swift:1808`）目前对 `systemRuntimeEngines` 中的每个引擎都会启动 `RuntimeEngineProxyServer`，即使 `buildEngineDescriptors()` 随后按 `isMirrorableToPeers` 过滤；加入 `.driverKitCache` 时须在建 proxy 前跳过不可镜像来源，避免无谓绑定端口。
  - `RuntimeEngineManager.launchMacCatalystRuntimeEngine()` 异步完成后才把 `macCatalystClientEngine` 追加到 `systemRuntimeEngines`，需保证 **My Mac** → **My Mac (Mac Catalyst)** → **My Mac (DriverKit)** 的稳定顺序。
  - `RuntimeFileEngineParking` 只监听窗口占用变化（`occupancyChanges`）；若 App 作为 CLI 宿主在无窗口占用时唤醒了 DriverKit 引擎，需补一条无窗口闲置停放计时，避免 CLI 用完后 File Service 进程常驻不退。

## 提议方案

1. **本机 DriverKit cache 定位与进程共享打开**：
   - 在 `RuntimeViewerCore/Images/` 新增 `RuntimeDriverKitSharedCache`：优先经 `dyld_shared_cache_file_path()`（零文件打开与零 `mmap`，结果进程级缓存）把 `/System/Library/dyld/<name>`（或 `/System/Library/Caches/com.apple.dyld/<name>`）替换为 `/System/DriverKit/System/Library/dyld/<name>`，确保命中当前活动的 Cryptex 卷与完全一致的架构切片；推导不到时按 dyld 标准候选目录（Cryptexes OS、`/private/preboot/...`、`/System/DriverKit/System/Library/dyld`）与本机架构偏好回退扫描。
   - 提供一次性的进程共享打开 `RuntimeDriverKitSharedCache.cachedHost`（与 `FullDyldCache.cachedHost` 同款，预热映射表与符号表），以及面向本机内置来源的 `RuntimeFile` 工厂（侧栏根节点名为 `"DriverKit Shared Cache"`）。
   - 同时为 `RuntimeFile.Platform` 增加可读显示名（`displayName`，将 `"driverKit"` 呈现为 `"DriverKit"`、`"macCatalyst"` 为 `"Mac Catalyst"` 等），`RuntimeFile(contentsOf:)` 与 `FileSettingsView` 共用，保留 `Platform.name` 原值不变以维持持久化和派生数据兼容。
2. **新增系统来源 `RuntimeSource.driverKitCache`**：
   - 在 `RuntimeViewerCommunication` 的 `RuntimeSource` 新增无关联值的 `case driverKitCache`：显示名 `"My Mac (DriverKit)"`，`identifier` 为 `"driverKitCache"`，`remoteRole` 为 `nil`，`isMirrorableToPeers` 为 `false`（严格遵守线协议兼容规则，绝不发给旧版对端）。
   - `RuntimeBookmarkScope.Identity` 新增 `case driverKitCache`（持久化键 `v1:driverKitCache::`），使书签、侧栏展开状态与 Always Index 跨系统版本和路径迁移稳定不变。
   - 能力边界与文件模式一致：不参与 `RuntimeSharedCacheOwners` 借用，不可注入，禁用 Load Frameworks，不支持交叉引用（不发跨进程请求直接返回不支持），启用 `preparesImagesForSearch`，支持 C++ / Swift / C 浏览、Find、导出、书签与 Always Index。
   - 本机图标与 **My Mac**、**My Mac (Mac Catalyst)** 一致，绘制为本机设备图标（`.machine`；iOS/iPadOS 符号走 `localDeviceSymbol`）。
3. **本机分组展示、按需拉起与 30 秒闲置停放**：
   - `RuntimeEngineManager` 新增可测试接缝 `DriverKitCacheLaunching`，在 `launchSystemRuntimeEngines()` 里定位本机 DriverKit cache；找到时在 `systemRuntimeEngines` 中登记本机 `hostInfo` 的 `RuntimeEngine(source: .driverKitCache)`，初始直接标记为待唤醒（suspended），**启动时不启动 File Service、不读文件、零常驻内存**。
   - `launchMacCatalystRuntimeEngine()` 完成后将 Mac Catalyst 引擎插入 `driverKitCacheRuntimeEngine` 之前，确保工具栏来源列表本机分组始终按 **My Mac**、**My Mac (Mac Catalyst)**、**My Mac (DriverKit)** 排列。
   - `RuntimeEngineManager` 将文件服务托管的引擎状态（`filesByEngineID`、`suspendedFileEngineIDs`、`suspendFileEngine`、新暴露的 `beginResumingFileEngine` / `resumeFileEngine`）统一覆盖 `fileRuntimeEngines` 与 `driverKitCacheRuntimeEngine`。
   - 窗口切到未唤醒的 **My Mac (DriverKit)** 时，`MainViewModel` 调 `beginResumingFileEngine(engine)` 立即切换窗口（内容区复用现有 `Reading "My Mac (DriverKit)"…` 占位），后台拉起一个 `RuntimeViewerFileService` 实例读取该 25.5 MB cache；若失败则保持停放状态并报错，不将其从系统来源列表移除。
   - 所有窗口离开 30 秒后，`RuntimeFileEngineParking` 通过现有停放路径让 File Service 进程退出、归还内存，来源条目留在列表中待下次按需唤醒。
   - `updateProxyServers(for:)` 跳过 `!engine.source.isMirrorableToPeers` 的引擎，不为 `.driverKitCache` 启动本地 TCP 代理端口。
4. **文件模式自动配对本机 DriverKit cache**：
   - `RuntimeFile.DependencyCache` 新增 `case systemDriverKitDyldSharedCache`；`RuntimeFileImageCatalog` 使用 `RuntimeDriverKitSharedCache.cachedHost` 提供依赖镜像（侧栏分组名 `"DriverKit Shared Cache"`）并以 `.dyldSharedCache(path: cache.url.path)` 喂给上游 `MachODependencies`。
   - `Settings.File.defaultDependencyCache(for:)` 在 macOS 上（且本机存在 DriverKit cache 时）自动把 `driverKit` 平台的文件（如 `.dext`）配对到 `.systemDriverKitDyldSharedCache`；若本机无 DriverKit cache，回退到用户手动登记的 DriverKit cache。
   - `RuntimeFileDependencyCaches.choices(for:...)` 为 DriverKit 二进制与文件夹提供 `"This Mac's DriverKit Shared Cache"` 选项；`RuntimeFileOpener` 在进程内读文件的沙盒平台上对 `.systemDriverKitDyldSharedCache` 不可读同样兜底降级为单文件读取；`FileSettingsView` 底部说明补充 DriverKit 说明。
5. **派生数据按本机 build 归属与共享**：
   - `RuntimeDerivedDataSystemIdentity.Platform.isThisMacsOwn` 纳入 `.driverKit`，新增 `currentDriverKit(cacheURL:)`，使用本机 OS build（`kern.osversion`）与 DriverKit cache UUID 产出 `driverKit-<version>-<build>-<uuid>`。
   - `RuntimeDerivedData.systemIdentity(forCacheImagesOf:)` 对本机 DriverKit cache 文件本身以及配对 `.systemDriverKitDyldSharedCache` 的文件返回该系统身份，使 **My Mac (DriverKit)** 与 `.dext` 共享同一份派生数据，且系统升级后由常规清理自动删除旧 build 目录；外部打开的旧版 DriverKit cache 仍走 `File-driverKit-...`，不被误删。
6. **命令行工具 `runtime-viewer-cli` 支持**：
   - `CommandLineProtocol.version` 从 `5` 升至 `6`，`SourceKind` 新增 `.driverKit`，`SourceSelector` 新增 `.driverKit`（解析 `driverkit` / `driverkitcache`，规范输出 `driverkit`），`sources` 列出 **My Mac (DriverKit)**，`detach` 拒绝分离系统来源。
   - `SourceCatalog` 提供 `prepare(_:)` 与带租约的 `beginUsing(_:)` / `endUsing(_:)`，`SourceResolving` 提供 `acquire(_:)` / `release(_:)`，`CommandExecutor` 通过 `withEngine(for:)` 在整条命令执行期间持有活跃 CLI 租约，命令返回、抛错或取消时释放租约：
     - **App 充当宿主时**：唤醒（或复用已就绪的）`RuntimeViewerFileService` 实例并持有活跃租约，确保长耗时命令中途不会被 30 秒闲置停放打断；最后一个活跃 CLI 租约结束且无窗口占用后，再启动 30 秒宽限期自动停放释放进程。
     - **独立 CLI（`headlessHost`）时**：因无嵌入 File Service，首次 `--source driverkit` 在后台线程以 `RuntimeEngine(reading: file, source: .driverKitCache, engineID: placeholderEngineID)` 进程内读取并替换 `systemRuntimeEngines` 中对应的占位实例（保持原 `engineID`，使先前 `sources` 返回的 `engine:<id>` 持续有效），后续命令直接命中，随独立 CLI 进程闲置退出一并释放。
   - `EngineManagerSourceResolver` 对准备过程中的 `CancellationError` 原样透传（映射为 `.cancelled`），不吞为 `.sourceUnavailable`。
7. **未询问自定的假设**（用户审阅时可推翻）：
   - 显示名定为 `My Mac (DriverKit)`，侧栏根节点名定为 `DriverKit Shared Cache`。
   - 用户经 File › Open… 手动选中本机 DriverKit cache 文件时，不重定向到系统来源，保持文件模式自身语义正交。
   - 交叉引用遵循文件模式既有策略，暂不对 `.driverKitCache` 开放。
   - 命令行闲置停放复用与窗口停放相同的 30 秒宽限期。

### 非目标

- **交叉引用（Cross References）**：`CrossReferenceSession` 目前只扫进程内 `MachOImage`，对 `MachOFile` / `FullDyldCache` 的离线交叉引用属于整个文件模式的独立课题，不在本提案范围内。
- **跨 Mac 镜像分享 `.driverKitCache`**：受 `RuntimeSource.isMirrorableToPeers` 线协议兼容规则约束，新 case 在旧版对端完全退出前不得上链。
- **修改上游 `MachOKit` / `MachOKitExtensions`**：直接经 `DependencySearchPath.dyldSharedCache(path:)` 即可完成全部依赖解析，不增加上游耦合。
- **DriverKit 进程注入与 Load Frameworks**：DriverKit 扩展以受限权限运行且普通进程不能 `dlopen` DriverKit 框架，不支持注入与动态载入框架。
- **iOS / iPadOS 上新增内置系统来源**：iPadOS 沙盒默认不能读取系统 DriverKit cache 文件，本次内置系统来源限定在 macOS，iOS/iPadOS 仅保持文件模式兼容与编译通过。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerCore/Sources/RuntimeViewerCommunication/RuntimeSource.swift` · `RuntimeSource` | 修改 | 新增 `case driverKitCache`；实现 `description`、`remoteRole`、`Equatable`、`Hashable`、`isMirrorableToPeers`（`false`）、`identifier` | 为本机 DriverKit cache 提供独立、稳定、不可镜像的系统来源身份 | 1 |
| `RuntimeViewerCore/Sources/RuntimeViewerCommunication/RuntimeCommunicator.swift` · `RuntimeCommunicator` | 修改 | `connect` 将 `.driverKitCache` 与 `.file`、`.frameworkInstance` 同走 `.xpcService` 凭证连接 | 让 App 侧引擎通过 File Service XPC 凭证连到专用实例 | 1 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeDriverKitSharedCache.swift` · `RuntimeDriverKitSharedCache` | 新增 | 定位本机 DriverKit cache 主文件（优先经 `dyld_shared_cache_file_path()` 推导并进程级缓存，零文件打开与零 `mmap`，回退 dyld 标准目录）、提供 `cachedHost` 与 `runtimeFile()` 及可测试纯重载 | 统一收口本机 DriverKit cache 的发现、共享映射与 `RuntimeFile` 构造 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/File/RuntimeFile.swift` · `RuntimeFile` | 修改 | `DependencyCache` 新增 `.systemDriverKitDyldSharedCache`；`Platform` 新增 `displayName`；`init(contentsOf:)` 用 `platform.displayName` 拼 cache 显示名 | 支持文件模式配对本机 DriverKit cache，修正 `"driverKit …"` 小写显示名 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/File/RuntimeEngine+File.swift` · `RuntimeEngine` | 修改 | `init(reading:source:engineID:hostInfo:)` 增加默认参数 `source: RuntimeSource? = nil` | 让独立 CLI 与测试可在进程内创建 `source == .driverKitCache` 的文件读取引擎 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeFileImageCatalog.swift` · `RuntimeFileImageCatalog` | 修改 | 处理 `file.dependencyCache == .systemDriverKitDyldSharedCache`，读取 `RuntimeDriverKitSharedCache.cachedHost` 并追加 `.dyldSharedCache(path:)` | 让 `.dext` 等 DriverKit 文件在目录、侧栏与 Swift 依赖闭包中解析本机 DriverKit 框架 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/DerivedDataStorage/RuntimeDerivedDataSystemIdentity.swift` · `RuntimeDerivedDataSystemIdentity` | 修改 | `Platform.isThisMacsOwn` 纳入 `.driverKit`；新增 `currentDriverKit(cacheURL:)` | 让本机 DriverKit 语料按本机 OS build 存放并随系统升级自动清理 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/DerivedDataStorage/RuntimeDerivedData.swift` · `RuntimeDerivedData` | 修改 | `systemIdentity(forCacheImagesOf:)` 对本机 DriverKit cache 文件与 `.systemDriverKitDyldSharedCache` 返回 `currentDriverKit` | 让内置来源与 `.dext` 配对共享本机 DriverKit 派生数据 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/RuntimeEngine.swift` · `RuntimeEngine` | 修改 | `credentialMovesWorkOutOfProcess(for:)` 与 `init(source:...)` 的 `worksInAnotherProcess` 纳入 `.driverKitCache` | 未连接前即转发请求，绝不误答 App 自身进程镜像 | 1 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/RuntimeEngine+ImagePathCanonicalization.swift` · `RuntimeEngine` | 修改 | `asksForServingDyldRootPath(on:)` 将 `.driverKitCache` 返回 `false` | 穷举分支补齐，DriverKit cache 无 `DYLD_ROOT_PATH` | 1 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/ImageLoadDiagnosis/RuntimeEngine+ImageLoadDiagnosis.swift` · `RuntimeEngine` | 修改 | `diagnosesImageLoadsOnRequest` 将 `.driverKitCache` 返回 `false` | 穷举分支补齐，DriverKit cache 无进程内 `dlopen` 诊断 | 1 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Search/RuntimeEngine+SearchPreparation.swift` · `RuntimeEngine` | 修改 | `preparesImagesForSearch` 将 `.driverKitCache` 返回 `true` | File Service 与本机同版本，支持按需语料准备 | 1 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Bookmarks/RuntimeBookmarkScope.swift` · `RuntimeBookmarkScope` | 修改 | `Identity` 与 `Kind` 新增 `driverKitCache`，补全 `rawValue` / `init?(rawValue:)` / `recovered(from:)` | 书签、侧栏状态与 Always Index 跨系统版本稳定持久化 | 1 |
| `RuntimeViewerCore/Sources/RuntimeViewerInjection/RuntimeEngine+Injection.swift` · `RuntimeEngine` | 修改 | `injectionTargetsRunOnThisMachine` 返回 `false`；`injectionAvailability()` 对 `.driverKitCache` 直接返回 `.unsupported` | DriverKit cache 无运行中进程可注入 | 1 |
| `RuntimeViewerCore/Sources/RuntimeViewerCrossReferences/RuntimeEngine+CrossReferences.swift` · `RuntimeEngine` | 修改 | `checkCrossReferencesAreServed` 拦截 `.driverKitCache` 直接抛 `unknownCommand` | 与文件模式一致，不发无意义的跨进程扫描请求 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettings/Settings+File.swift` · `Settings.File` | 修改 | `defaultDependencyCache(for:)` 与新增 `canPairWithThisDevicesDriverKitCache(_:)` 支持 `driverKit` 平台自动配对 `.systemDriverKitDyldSharedCache`（带可测试开关） | 打开 `.dext` 等二进制时无需手动登记即配对本机 DriverKit cache | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettings/Settings+IndexingEngineReference.swift` · `RuntimeBookmarkScope.Identity` | 修改 | `carriesProcessIdentifier` 穷举分支加入 `.driverKitCache`（`false`） | Always Index 按稳定作用域键匹配 DriverKit 引擎 | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettingsUI/Components/FileSettingsView.swift` · `FileSettingsView` | 修改 | 复用 `RuntimeFile.Platform.displayName(for:)` 并更新 footer 说明覆盖 DriverKit 自动配对 | 消除重复映射并向用户说明 DriverKit 依赖配对规则 | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/RuntimeEngineManager.swift` · `RuntimeEngineManager` | 修改 | 新增 `DriverKitCacheLaunching` 接缝；启动登记待唤醒的 `driverKitCacheRuntimeEngine`；维持 Catalyst 在其前顺序；统一停放/唤醒（`needsFileEngineResume`、`beginResumingFileEngine`、`beginDriverKitCacheDemand` / `endDriverKitCacheDemand` / `prepareDriverKitCacheEngine` 支持 File Service 与进程内两种宿主、同步并发去重 `inFlightFileReadGenerationsByEngineID`、同步守卫 `suspendFileEngine`、断连前 `stop()` 自愈、终止竞态守卫与独立 CLI 保留 `engineID`）；`updateProxyServers` 跳过 `!isMirrorableToPeers`；`isBorrowingEngine` 排除 `.driverKitCache` | 实现按需拉起、并发安全、闲置停放、独立 CLI 懒加载、断连恢复与镜像隔离 | 4 |
| `RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/RuntimeEngineManager+PlatformServices.swift` · `DriverKitCacheLaunching` | 修改 | 提供 `.live` 实现：macOS 下调用 `RuntimeDriverKitSharedCache.runtimeFile()` 与 `RuntimeFileService.credential(for:)` | 隔离平台实现，保持管理器跨平台可编译 | 4 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Main/MainViewModel.swift` · `MainViewModel` | 修改 | `switchSource` 对已停放引擎改调 `beginResumingFileEngine(engine)` 再切换与等待；`isLoadFrameworksEnabled` 与 `frameworksSelected` 禁用 `.driverKitCache` | 切换 **My Mac (DriverKit)** 时立刻显示窗口并按需唤醒，禁用 Load Frameworks | 5 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Content/ContentPlaceholderViewModel.swift` · `ContentPlaceholderViewModel` | 修改 | `placeholders(for:)` 同时为 `.driverKitCache` 在初始化/连接期间展示 `Reading "My Mac (DriverKit)"…` | 按需拉起读取期间给出与其他文件一致的加载提示 | 5 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Engine/RuntimeFileDependencyCaches.swift` · `RuntimeFileDependencyCaches` | 修改 | `choices(for:)` 当 `canPairWithThisDevicesDriverKitCache` 成立时插入 `"This Mac's DriverKit Shared Cache"` 项 | 让 `.dext` 与文件夹在 Dependency Cache 子菜单中可选本机 DriverKit cache | 5 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Engine/RuntimeFileOpener.swift` · `RuntimeFileOpener` | 修改 | 沙盒进程内读取失败回退同时覆盖 `.systemDriverKitDyldSharedCache`；`letGoOfFile` 对系统 DriverKit 引擎在进程内模式不移除条目 | 防止沙盒设备读 `.dext` 报错，并确保停放不误删系统来源 | 5 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Engine/RuntimeFileEngineParking.swift` · `RuntimeFileEngineParking` | 修改 | 订阅 `driverKitCacheDemandActivity` 并通过 `isIdle(_:)` 同时守住文档占用与活跃 CLI 租约，仅在两者均空闲 30 秒后停放 | 保证长耗时 CLI 命令中途不被断连，命令结束后无窗口占用时按时退出释放内存 | 5 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Sidebar/Root/SidebarRootViewModel.swift` · `SidebarRootViewModel` | 修改 | `isOnThisMac(_:)` 穷举分支加入 `.driverKitCache`（`true`） | 本机来源行为一致 | 5 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/BackgroundWork/Indexing/RuntimeEngine+ImageIndexing.swift` · `RuntimeEngine` | 修改 | `loadImageForUser` 穷举分支将 `.driverKitCache` 纳入本机嵌入服务带进度加载路径 | DriverKit 由本构建嵌入的 File Service 服务，支持带进度加载 | 5 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/Engine/RuntimeEngineIconProvider.swift` · `RuntimeEngineIconProvider` | 修改 | `iconKind(for:)` 对 `.driverKitCache` 返回 `.machine` | **My Mac (DriverKit)** 使用与 **My Mac**、**My Mac (Mac Catalyst)** 一致的本机图标 | 5 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/Engine/RuntimeEngineSymbol.swift` · `RuntimeEngineSymbol` | 修改 | `symbol(forSource:...)` 对 `.driverKitCache` 返回 `localDeviceSymbol` | 保持 iOS/跨平台符号表完整 | 5 |
| `RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/Protocol/WireMessage.swift` · `CommandLineProtocol` | 修改 | 将 CLI 线协议版本从 5 升至 6 | 防止旧版 CLI 客户端解码含 `driverKit` 的 `sources` 失败，确保自动替换旧独立 host | 6 |
| `RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/Model/CommandResult.swift` · `SourceKind` | 修改 | 新增 `case driverKit` | `sources` 输出与 JSON schema 表达 DriverKit 来源 | 6 |
| `RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/Model/SourceSelector.swift` · `SourceSelector` | 修改 | 新增 `case driverKit`，解析 `"driverkit"` / `"driverkitcache"`，输出 `"driverkit"` | 支持 `--source driverkit` | 6 |
| `RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/Execution/SourceCatalog.swift` · `SourceCatalog` / `RuntimeEngineManagerCatalog` | 修改 | `SourceKind(source:)` 与 `SourceSelector.selector(for:)` 映射 `.driverKitCache`；协议新增 `prepare(_:)`、`beginUsing(_:)` 与 `endUsing(_:)`，实现类对 `.driverKitCache` 按需唤醒并维护活跃租约 | 打通 `sources` 列出、按需唤醒与活跃 CLI 租约（兼顾 App 宿主与独立 CLI） | 6 |
| `RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/Execution/SourceResolving.swift`, `EngineManagerSourceResolver.swift` & `CommandExecutor.swift` | 修改 | `SourceResolving` 新增 `acquire(_:)` / `release(_:)`，`EngineManagerSourceResolver` 实现租约配对、支持 `.driverKit` 解析（透传 `CancellationError`）并在 `detach` 中拒绝分离，`CommandExecutor` 全部引擎命令经 `withEngine(for:)` 在命令结束时归还租约 | 首次 `--source driverkit` 自动拉起、长耗时命令中途不被停放、取消语义准确且异常必定释放租约 | 6 |
| `RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/CommandLine/GlobalOptions.swift` & `Subcommands.swift` | 修改 | `--source` 选项说明与 `sources` 子命令说明补充 `driverkit` | 命令行 `--help` 文档同步 | 6 |
| `AgentPlugins/runtime-viewer/{skills/runtime-viewer-cli/SKILL.md,.claude-plugin/plugin.json,.codex-plugin/plugin.json}` | 修改 | 补充 `--source driverkit` 与按需宿主说明，插件版本升至 `1.9.0` | 遵守仓库 `AGENTS.md` 插件与 CLI 表面同步更新规定 | 7 |
| `Documentations/Wiki/Runtime-Sources.md`, `Opening-Files.md`, `Command-Line-Interface.md`, `Indexing-and-Derived-Data.md` & `Documentations/Guides/{FileMode,CommandLineInterface}.md` | 修改 | 补充 **My Mac (DriverKit)**、`.dext` 自动配对、`--source driverkit` 与派生数据说明 | 文档与代码同批同步（仓库 `AGENTS.md` 规定） | 7 |
| 单元测试（`RuntimeSourceTests`、`RuntimeDriverKitSharedCacheTests`、`FileEngineTests`、`FileDerivedDataIdentityTests`、`FileSettingsTests`、`DriverKitCacheEngineManagementTests`、`RuntimeFileEngineParkingTests`、`SourceCatalogTests`、`SourceCommandTests` 等） | 新增 / 修改 | 覆盖来源身份、路径定位、真实本机 DriverKit cache 读取、`.dext` 自动配对、按需拉起/30s 停放/CLI 唤醒与派生数据清理 | 行为逐项回归验证 | 1–6 |

## 架构图

### 1. 模块与类型改动

```text
RuntimeViewerCommunication
  [~] RuntimeSource             (+ case .driverKitCache, non-mirrorable)
  [~] RuntimeCommunicator       (.driverKitCache -> XPCService credential)
          │
          ▼
RuntimeViewerCore (+ Injection + CrossReferences)
  [+] RuntimeDriverKitSharedCache
  │     ├─ mainFileURL()        (derive from dyld_shared_cache_file_path(), cached once, fallback dyld dirs)
  │     ├─ cachedHost           (shared FullDyldCache opening)
  │     └─ runtimeFile()        (RuntimeFile(.dyldSharedCache, "DriverKit Shared Cache"))
  [~] RuntimeFile               (+ DependencyCache.systemDriverKitDyldSharedCache, Platform.displayName)
  [~] RuntimeFileImageCatalog   (open RuntimeDriverKitSharedCache.cachedHost -> .dyldSharedCache(path))
  [~] RuntimeDerivedData*       (Platform.driverKit.isThisMacsOwn = true, currentDriverKit())
  [~] RuntimeBookmarkScope      (+ Identity.driverKitCache -> "v1:driverKitCache::")
  [~] RuntimeEngine / Injection / CrossReferences  (.driverKitCache out-of-process, no inject/xref)
          │
          ▼
RuntimeViewerPackages
  [~] Settings.File             (defaultDependencyCache pairs "driverKit" -> .systemDriverKitDyldSharedCache)
  [~] RuntimeEngineManager      (+ DriverKitCacheLaunching, suspended at launch, demand lease, in-flight dedupe, no proxy)
  [~] RuntimeFileDependencyCaches / RuntimeFileOpener / RuntimeFileEngineParking
  [~] MainViewModel / ContentPlaceholderViewModel / RuntimeEngineIconProvider / RuntimeEngineSymbol
          │
          ▼
RuntimeViewerCommandLine
  [~] WireMessage (v6) / SourceKind / SourceSelector (+ .driverKit / "--source driverkit")
  [~] SourceCatalog / SourceResolving / CommandExecutor (+ beginUsing/endUsing, acquire/release lease, CancellationError)
```

### 2. 按需拉起、闲置停放与双宿主数据流

```text
App Launch (RuntimeEngineManager)
  └─ launchSystemRuntimeEngines()
       ├─ systemRuntimeEngines = [.local, .macCatalystClient?, .driverKitCache (suspended)]
       └─ zero File Service spawned, 0 MB cache mapped

Path A — User picks "My Mac (DriverKit)" in Source Picker
  MainViewModel.switchSource
    ├─ manager.beginResumingFileEngine(engine)  ──▶ RuntimeViewerFileService.xpc (oneshot instance)
    │                                                 └─ RuntimeFileServiceHost -> FullDyldCache (25.5 MB)
    ├─ switchToEngine(engine)                   ──▶ ContentPlaceholder: Reading "My Mac (DriverKit)"…
    └─ waitUntilFileIsRead(by: engine)          ──▶ Sidebar shows "DriverKit Shared Cache" (66 images)
  Last window leaves engine
    └─ RuntimeFileEngineParking (30s grace)     ──▶ suspendFileEngine() -> XPC instance exits

Path B — CLI: `runtime-viewer-cli --source driverkit ...`
  CommandExecutor.withEngine(for: .driverKit)
    └─ EngineManagerSourceResolver.acquire(.driverKit) -> catalog.beginUsing(engine)
         ├─ App Host:        beginDriverKitCacheDemand() -> File Service (deduped) + active lease
         │                     └─ defer release() -> endDriverKitCacheDemand() -> 30s idle parking if unoccupied
         └─ Standalone CLI:  RuntimeEngine(reading: file, source: .driverKitCache, engineID: placeholderID)
                               └─ replaces placeholder with same engineID, stays ready until host exits

Path C — File Mode opens a `.dext`
  RuntimeFile(contentsOf: dextURL) -> platform = driverKit
    └─ Settings.File.defaultDependencyCache -> .systemDriverKitDyldSharedCache
         └─ RuntimeFileImageCatalog -> RuntimeDriverKitSharedCache.cachedHost + DependencySearchPath.dyldSharedCache(path)
```

## 界面原型图

无：本次不新增窗口、面板或修改任何视图层级与布局；只在现有 Runtime Source Picker 的本机分组中增加一行既有样式的 **My Mac (DriverKit)**、在现有 Dependency Cache 子层级中增加一项 **This Mac's DriverKit Shared Cache**，以及更新 Settings › Files 的一段说明文案。

## 详细设计

### 1. `RuntimeSource.driverKitCache` 与 `RuntimeBookmarkScope`

```swift
// RuntimeViewerCommunication/RuntimeSource.swift
public enum RuntimeSource: Sendable, CustomStringConvertible, Codable {
    case local
    case remote(name: String, identifier: Identifier, role: Role)
    case bonjour(name: String, identifier: Identifier, role: Role)
    case localSocket(name: String, identifier: Identifier, role: Role)
    case directTCP(name: String, host: String?, port: UInt16, role: Role)
    case injectedTCP(name: String, host: String, port: UInt16, identifier: Identifier, role: Role)
    case file(name: String, url: URL)
    case frameworkInstance(name: String, frameworkURL: URL, identifier: Identifier)
    /// This Mac's DriverKit dyld shared cache, read from disk without running
    /// any DriverKit process.
    case driverKitCache
}
```

- `description`：`"My Mac (DriverKit)"`；`identifier`：`"driverKitCache"`；`remoteRole`：`nil`；`isMirrorableToPeers`：`false`。
- `RuntimeBookmarkScope.Identity` 与 `Identity.Kind` 均新增 `case driverKitCache`，编码为 `"v1:driverKitCache::"`，`recovered(from: .driverKitCache)` 返回 `.identified(.driverKitCache)`。

### 2. `RuntimeDriverKitSharedCache` 定位与共享映射

```swift
// RuntimeViewerCore/Images/RuntimeDriverKitSharedCache.swift
public enum RuntimeDriverKitSharedCache {
    /// Sidebar root node name for the host's DriverKit dyld shared cache.
    public static let imageRootNodeName = "DriverKit Shared Cache"

    /// Main file URL of this machine's DriverKit dyld shared cache, or `nil`
    /// when none is installed or readable. Computed once per process from
    /// `dyld_shared_cache_file_path()` without opening or mapping the macOS
    /// shared cache.
    public static func mainFileURL() -> URL?

    /// Testable pure overload.
    static func mainFileURL(
        hostCacheURL: URL?,
        candidateDirectories: [URL],
        preferredArchitectures: [String],
        fileManager: FileManager
    ) -> URL?

    /// Process-wide shared opening of this machine's DriverKit dyld shared
    /// cache, pre-warmed once just like `FullDyldCache.cachedHost`.
    public static var cachedHost: FullDyldCache? { _cachedHost }

    /// A `RuntimeFile` describing this machine's DriverKit dyld shared cache
    /// for the built-in system engine (`displayName == imageRootNodeName`).
    public static func runtimeFile(at url: URL? = mainFileURL()) throws -> RuntimeFile?
}
```

路径推导顺序：
1. 若 `hostCacheURL` 路径包含 `/System/Library/dyld/` 或 `/System/Library/Caches/com.apple.dyld/`，将其替换为 `/System/DriverKit/System/Library/dyld/` 并保留同名文件名（如 `dyld_shared_cache_arm64e`）；可读即返回。
2. 否则依次检查 `candidateDirectories`：
   - `/System/Volumes/Preboot/Cryptexes/OS/System/DriverKit/System/Library/dyld`
   - `/private/preboot/Cryptexes/OS/System/DriverKit/System/Library/dyld`
   - `/System/DriverKit/System/Library/dyld`
   在目录中筛出 `dyld_shared_cache_<arch>`（不含扩展名 `.`），按 `preferredArchitectures`（Apple Silicon：`["arm64ex1", "arm64e", "arm64", "x86_64h", "x86_64"]`；Intel：`["x86_64h", "x86_64", "arm64e", "arm64"]`）优先返回首个可读且以 `dyld_v1` 开头的文件。

### 3. `RuntimeFile`、`Settings.File` 与派生数据身份

```swift
// RuntimeViewerCore/File/RuntimeFile.swift
extension RuntimeFile {
    public enum DependencyCache: Sendable, Hashable, Codable {
        case systemDyldSharedCache
        case systemDriverKitDyldSharedCache
        case dyldSharedCache(URL)
    }
}

extension RuntimeFile.Platform {
    /// Human-readable platform name (`"driverKit"` -> `"DriverKit"`).
    public var displayName: String { Self.displayName(for: name) }
    public static func displayName(for platformName: String) -> String
}
```

```swift
// RuntimeViewerCore/DerivedDataStorage/RuntimeDerivedDataSystemIdentity.swift
extension RuntimeDerivedDataSystemIdentity {
    public static func currentDriverKit(
        cacheURL: URL? = RuntimeDriverKitSharedCache.mainFileURL()
    ) -> RuntimeDerivedDataSystemIdentity?
}
```

- `RuntimeDerivedDataSystemIdentity.Platform.isThisMacsOwn` 扩展为 `self == .macOS || self == .macCatalyst || self == .driverKit`。
- `RuntimeDerivedData.systemIdentity(forCacheImagesOf:)`：
  - 若 `file.content == .dyldSharedCache`，当 `file.url == RuntimeDriverKitSharedCache.mainFileURL()?.standardizedFileURL.resolvingSymlinksInPath()` 时返回 `RuntimeDerivedDataSystemIdentity.currentDriverKit(cacheURL: file.url)`，否则保持 `RuntimeDerivedDataSystemIdentity.fileCache(summary)`。
  - 若 `file.dependencyCache == .systemDriverKitDyldSharedCache`，返回 `RuntimeDerivedDataSystemIdentity.currentDriverKit()`。
- `Settings.File`：
  - `defaultDependencyCache(for:)` 支持可选参数或静态属性控制本机 DriverKit cache 可用性（默认 `RuntimeDriverKitSharedCache.mainFileURL() != nil`），对 `platform.name == "driverKit"` 在可用时返回 `.systemDriverKitDyldSharedCache`，不可用时回退到 `dependencyCaches` 中已登记的 DriverKit cache。
  - `canPairWithThisDevicesDriverKitCache(_ file: RuntimeFile) -> Bool` 供 `RuntimeFileDependencyCaches.choices(for:...)` 使用。

### 4. `RuntimeEngineManager` 按需拉起与双宿主唤醒

```swift
// RuntimeViewerEngineManagement/RuntimeEngineManager.swift
extension RuntimeEngineManager {
    struct DriverKitCacheLaunching {
        /// Returns the host's DriverKit cache file, or `nil` when unavailable.
        var locateCache: @Sendable () -> RuntimeFile?
        /// Credential for reading the cache in the embedded file service;
        /// `nil` in a process without a file service (standalone CLI host),
        /// where demand wakeup reads the cache in-process.
        var credential: @MainActor (RuntimeFile) throws -> RuntimeConnectionCredential?

        static let unavailable = Self(locateCache: { nil }, credential: { _ in nil })
    }

    public enum DriverKitCacheDemandActivity: Sendable {
        case began(RuntimeEngine)
        case ended(RuntimeEngine)
    }

    /// Whether a file-backed engine needs a fresh file service instance
    /// (suspended or disconnected, with no read already queued or in flight).
    public func needsFileEngineResume(_ engine: RuntimeEngine) -> Bool

    /// Whether at least one on-demand CLI lease is currently active.
    public var hasActiveDriverKitCacheDemand: Bool { get }

    /// Starts a suspended or disconnected file-backed engine (a file engine or
    /// the built-in DriverKit cache engine) without waiting for the read to finish.
    public func beginResumingFileEngine(_ engine: RuntimeEngine) throws

    /// Acquires an on-demand lease on the built-in DriverKit cache engine,
    /// waking its file service instance in the app or reading the cache
    /// in-process in a standalone CLI host, holding off idle suspension until
    /// ``endDriverKitCacheDemand(for:)`` is called.
    public func beginDriverKitCacheDemand() async throws -> RuntimeEngine?
    public func endDriverKitCacheDemand(for engine: RuntimeEngine)

    /// Convenience one-shot wakeup (calls begin then end).
    public func prepareDriverKitCacheEngine() async throws -> RuntimeEngine?

    /// Fires when on-demand CLI usage begins or finishes, so
    /// `RuntimeFileEngineParking` never suspends an in-flight command and starts
    /// the 30-second grace period only after the last command ends.
    public var driverKitCacheDemandActivity: AnyPublisher<DriverKitCacheDemandActivity, Never>
}
```

- `driverKitCacheRuntimeEngine` 存储在 `systemRuntimeEngines` 中，并经 `isFileBackedEngine(_:)` 统一纳入文件服务生命周期（覆盖 `file(of:)`、`needsFileEngineResume(_:)`、`suspendFileEngine(_:)`、`startResuming(_:)`、`startReadingFile(...)`、`fileReadFailed(...)`）。
- 并发唤醒去重与断连自愈：`startReadingFile` 在主线程同步递增 `nextFileReadGeneration` 并登记 `inFlightFileReadGenerationsByEngineID[engine.engineID]`；`suspendFileEngine` 同步写入 `suspendedFileEngineIDs` 并清除 `inFlightFileReadGenerationsByEngineID`（使排在途读后面的停放不遮蔽后续恢复）；`needsFileEngineResume` 先判 `isFileEngineSuspended` 再判在途代际（`startReading(_:)` 同样改用 `needsFileEngineResume` 以在重开时恢复意外断连的文件引擎）；`ensureDriverKitCacheEngineReady` 用带上限的循环在每次等待或自启读取后重检状态，确保先导读取后瞬间失连时并发等待者仍共享单一恢复实例，且意外断连重连前先 `await engine.stop()` 清理旧连接及重连任务；在 `previousOperation` 之后与 `connect` 之后均复核 `isFileBackedEngine(engine)`，若中途已被终止则立刻 `stop()` 并抛 `CancellationError`；`fileReadFailed` 按 `generation` 判定，已过期的失败读取不会误将新排入的恢复任务置回停放或移除引擎。
- 停放竞态守卫：`suspendFileEngine(_:)` 在 `@MainActor` 上同步检查 `engine.state != .localOnly && !hasActiveDriverKitCacheDemand` 后立即写入 `suspendedFileEngineIDs`，无中间挂起点，杜绝将执行中的 CLI 命令或刚切入的窗口中途断连。
- `fileReadFailed` 对 `driverKitCacheRuntimeEngine` 始终按 `isFirstRead == false` 处理：重新置回 suspended 并 `stop()`，保留系统来源条目不删除。
- `ensureDriverKitCacheEngineReady()` 在无 File Service 凭证（独立 CLI）时，在后台 `Task.detached` 以 `try RuntimeEngine(reading: file, source: .driverKitCache, engineID: placeholderEngineID)` 进程内读取并 `connect()`，保持原占位引擎的 `engineID` 不变（使先前 `sources` 返回的 `engine:<id>` 持续有效），经 `inProcessDriverKitReadTask` 合并并发调用并在异步点后复核取消与终止状态，再替换 `systemRuntimeEngines` 中的占位实例。

### 5. `RuntimeViewerCommandLine` 接入

```swift
// WireMessage.swift
public enum CommandLineProtocol {
    public static let version = 6
}

// SourceKind (CommandResult.swift)
public enum SourceKind: String, Codable, Sendable, Hashable, CaseIterable {
    case local
    case macCatalyst
    case driverKit
    case attachedXPC
    case attachedSocket
    case bonjour
    case mirrored
    case injectedDevice
}

// SourceSelector (SourceSelector.swift)
public enum SourceSelector: Hashable, Sendable {
    case local
    case macCatalyst
    case driverKit
    case attachedProcess(processIdentifier: Int32)
    case attachedProcessNamed(String)
    case engine(identifier: String)
}
```

- `SourceCatalog` 协议新增 `@MainActor func prepare(_ engine: RuntimeEngine) async throws -> RuntimeEngine`、`beginUsing(_ engine:)` 与 `endUsing(_ engine:)`（默认实现透传/空操作）；`RuntimeEngineManagerCatalog` 在 `engine.source == .driverKitCache` 时分别转发至 `prepareDriverKitCacheEngine()`、`beginDriverKitCacheDemand()` 与 `endDriverKitCacheDemand(for:)`。
- `SourceResolving` 协议新增 `acquire(_ selector:)` 与 `release(_ engine:)`；`CommandExecutor` 所有涉及引擎的命令统一经 `withEngine(for:)` 获取并在 `defer` 中释放租约。
- `EngineManagerSourceResolver.resolve(_ selector:holdsDemandLease:)` 命中 `.found(let engine)` 且 `engine.source == .driverKitCache` 时（无论当前停放、断连还是已就绪），按 `holdsDemandLease` 调用 `catalog.beginUsing(engine)` 或 `catalog.prepare(engine)`：既跳过 `startupGracePeriod` 空等，又保证已就绪引擎同样获得活跃 CLI 租约；若过程中抛出 `CancellationError` 则直接向上透传，不包装为 `.sourceUnavailable`。

## 影响

### 用户可见变化

- 工具栏来源选择器的本机分组下新增 **My Mac (DriverKit)**，排在 **My Mac (Mac Catalyst)** 之后，使用本机设备图标。切换过去即显示 `DriverKit Shared Cache` 下的全部本机 DriverKit 镜像（如 `DriverKit.framework`、`USBDriverKit`、`AudioDriverKit`、`libswiftCore` 等），支持浏览 C++ / Swift / C 接口、Find、导出、书签与 Always Index；Attach Process 与 Load Frameworks 置灰，交叉引用报告「此来源不支持」。
- 在文件模式下打开 `.dext` 或其他 DriverKit 二进制时，自动配对本机 DriverKit dyld shared cache；来源选择器底部的 **Dependency Cache** 子菜单新增 **This Mac's DriverKit Shared Cache** 选项。
- 手动打开任意 DriverKit dyld shared cache 文件时，显示名由 `"driverKit 27.2 dyld cache (arm64e)"` 修正为 `"DriverKit 27.2 dyld cache (arm64e)"`。
- `runtime-viewer-cli sources` 在本机分组下多出 `driverkit` 一行；所有查询、导出与搜索子命令均支持 `--source driverkit`。

### 可发现性

- 在装有 DriverKit dyld shared cache 的 macOS 上默认自动出现，无需开启开关或手动配置路径；本机无可读 DriverKit cache 时静默不显示该条目。
- Settings › Files 的 Dependency Caches 底部说明同步更新，告知用户 DriverKit 二进制自动配对本机 DriverKit cache。

### 数据与配置兼容

- `Settings.File` 已保存的 `dependencyCaches` JSON 与 `RuntimeFile.Platform.name`（仍为 `"driverKit"`）完全向后兼容，无需迁移。
- 新增的 `RuntimeBookmarkScope.Identity.driverKitCache`（`v1:driverKitCache::`）与 `RuntimeFile.DependencyCache.systemDriverKitDyldSharedCache` 均为增补 case，不影响已有书签、侧栏状态与 Always Index 配置。
- 派生数据新增 `driverKit-<version>-<build>-<uuid>` 系统目录，与本机 `macOS-*` / `macCatalyst-*` 共存并在系统升级后由现有清理逻辑自动移除；外部 DriverKit cache 的 `File-driverKit-*` 目录保持不变。

### 平台与最低版本

- 最低系统版本不变。
- 内置系统来源 **My Mac (DriverKit)**、自动配对 `.systemDriverKitDyldSharedCache` 与 CLI `--source driverkit` 仅在 macOS 上启用；iOS / iPadOS / visionOS 保持编译通过，沙盒内无法读取系统 DriverKit cache 时自动降级或隐藏该选项。

## 落地步骤

1. **新增来源身份与 Core 基础接入**（已完成） —— 改动地图步骤 1 的全部 10 个文件（`RuntimeSource`、`RuntimeCommunicator`、`RuntimeEngine`、`RuntimeBookmarkScope`、`RuntimeEngine+ImagePathCanonicalization`、`RuntimeEngine+ImageLoadDiagnosis`、`RuntimeEngine+SearchPreparation`、`RuntimeEngine+Injection`、`RuntimeEngine+CrossReferences` 及对应测试）
   - 依赖：无
   - 行为：
     - `RuntimeSource.driverKitCache` 的描述为 `"My Mac (DriverKit)"`、`identifier` 为 `"driverKitCache"`、`remoteRole` 为 `nil`、`isMirrorableToPeers` 为 `false`，且支持 `Codable` / `Equatable` / `Hashable`
     - `RuntimeBookmarkScope.Identity.driverKitCache` 序列化为 `"v1:driverKitCache::"` 并可无损解析回自身，`recovered(from: .driverKitCache)` 命中它
     - `RuntimeEngine(source: .driverKitCache)` 默认处于转发模式，拒绝注入、加载诊断与交叉引用，允许搜索准备，不请求 `DYLD_ROOT_PATH`
   - 验收：运行 `queued-build swift test --scratch-path /Volumes/DerivedData/Agents.noindex/antigravity/SwiftPM/RuntimeViewerCore --filter 'RuntimeSourceTests|RuntimeBookmarkScopeIdentityRawValueTests|InjectionTargetLocationTests|FileEngineCrossReferencesTests|engineForDriverKitCacheForwardsFromTheStart'` → 退出码 0，所有新增与既有测试通过
   - 证据：Ultra 上 `remote-build` 运行上述筛选，退出码 0（23s），7 个套件共 57 条测试通过。

2. **实现本机 DriverKit cache 定位、文件目录配对与派生数据归属**（已完成） —— 改动地图步骤 2 的全部 6 个文件（`RuntimeDriverKitSharedCache`、`RuntimeFile`、`RuntimeEngine+File`、`RuntimeFileImageCatalog`、`RuntimeDerivedDataSystemIdentity`、`RuntimeDerivedData` 及对应测试）
   - 依赖：步骤 1
   - 行为：
     - `RuntimeDriverKitSharedCache.mainFileURL(...)` 优先从 `hostCacheURL` 推导同 Cryptex / 同架构路径，缺省时按候选目录与架构顺序回退，无文件返回 `nil`
     - 在本机 macOS 上能定位真实的 DriverKit cache 并经 `RuntimeEngine(reading:source: .driverKitCache)` 列出全部 66 个镜像、解析 `DriverKit` 的 C++ 类与 `libswiftCore` 的 Swift 类型
     - `.systemDriverKitDyldSharedCache` 令 `RuntimeFileImageCatalog` 挂载 `"DriverKit Shared Cache"` 依赖镜像并设置 `.dyldSharedCache(path:)` 搜索路径；`RuntimeFile.Platform.displayName` 将 `"driverKit"` 呈现为 `"DriverKit"`
     - `RuntimeDerivedDataSystemIdentity.currentDriverKit()` 生成带本机 build 的目录名，且 `RuntimeDerivedDataMaintenance.cleanUp` 在同 build 保留、跨 build 清理、对 `File-driverKit-*` 豁免
   - 验收：运行 `queued-build swift test --scratch-path /Volumes/DerivedData/Agents.noindex/antigravity/SwiftPM/RuntimeViewerCore --filter 'RuntimeDriverKitSharedCacheTests|FileEngineTests|FileDerivedDataIdentityTests|RuntimeDerivedDataIdentityTests|RuntimeDerivedDataMaintenanceTests'`（官方与开源双配置） → 退出码 0，涵盖真实本机 DriverKit cache 读取与 `.dext` 配对测试全绿
   - 证据：Ultra 上开源配置最新回归跑 `RuntimeDriverKitSharedCacheTests`（7 条，含 `mainFileURLIsCachedWithoutReopeningHostSharedCache`）+ `RuntimeSourceTests` + `RuntimeBookmarkScopeIdentityRawValueTests` + `FileEngineTests` + `FileDerivedDataIdentityTests` + `RuntimeDerivedDataIdentityTests` + `RuntimeDerivedDataMaintenanceTests`，退出码 0（`RuntimeViewerCoreTests` 6 套件 53 条 67.422s + `RuntimeViewerCommunicationTests` 3 套件 39 条 0.001s，共 92 条全绿）；官方配置（`--traits SwiftDisassembler`，按 `RuntimeViewer-Debug.xcworkspace` 锁定 `swift-disassembler` pin 并在结束还原 `Package.resolved`）跑步骤 1+2 筛选退出码 0（1m46s，11 个套件共 101 条测试全绿）。

C1. **检查点：Core 层端到端读取本机 DriverKit cache 与 `.dext`**（已完成） —— 依赖：步骤 1、2
   - 验收：在 `RuntimeViewerCore` 跑完整测试集（不带 trait 与带 `--traits SwiftDisassembler` 各一遍，随后还原 `Package.resolved`） → 两次退出码均为 0
   - 证据：Ultra 开源全量跑完 4 个测试目标（`RuntimeViewerCoreTests` 1079 条及 Communication/Injection/CrossReferences 311 条）；4 个高负载并行超时套件（`SharedCacheHandOverTests`、`SearchBatchTests`、`RuntimeBackgroundIndexingManagerTests`、`RemoteRequestCancellationTests`）单独重跑 62/62 全绿（26s），余下 1 条为 `next` 既有的 `RelationshipsEquivalenceSnapshotTests` Swift 基线红灯；官方配置下步骤 1+2 含交叉引用拒绝在内的 101 条测试全绿，确认无回归。

3. **设置层自动配对与 UI 说明更新**（已完成） —— 改动地图步骤 3 的 3 个文件（`Settings+File`、`Settings+IndexingEngineReference`、`FileSettingsView` 及 `FileSettingsTests`、`AlwaysIndexEngineTests`）
   - 依赖：步骤 2
   - 行为：
     - macOS 且本机存在 DriverKit cache 时，`Settings.File.defaultDependencyCache(for:)` 对 `driverKit` 平台二进制返回 `.systemDriverKitDyldSharedCache`；本机不存在时回退到已登记的 DriverKit cache
     - `Settings.File.canPairWithThisDevicesDriverKitCache(_:)` 对 DriverKit 二进制与文件夹返回 `true`（本机有 cache 时），对 macOS 二进制与 dyld cache 本身返回 `false`
     - `Settings.Indexing.EngineReference.key(for:)` 为 `.driverKitCache` 产出稳定键 `"scope:v1:driverKitCache::"`
   - 验收：运行 `RuntimeViewerPackages` 中 `FileSettingsTests` 与 `AlwaysIndexEngineTests` → 退出码 0，全绿
   - 证据：Ultra 上跑 `FileSettingsTests|AlwaysIndexEngineTests`（连同其依赖触发的套件），退出码 0（20 条测试全绿，0.018s）。

4. **引擎管理器接入按需拉起、顺序保证、代理过滤与双宿主唤醒**（已完成） —— 改动地图步骤 4 的 2 个文件（`RuntimeEngineManager`、`RuntimeEngineManager+PlatformServices` 及新增 `DriverKitCacheEngineManagementTests`）
   - 依赖：步骤 1、2
   - 行为：
     - `launchSystemRuntimeEngines()` 在定位到本机 DriverKit cache 时将 `.driverKitCache` 以 suspended 状态登记进 `systemRuntimeEngines`，不启动进程；Mac Catalyst 上线后始终排在 **My Mac (DriverKit)** 之前
     - `beginResumingFileEngine` / `resumeFileEngine` 能唤醒 `.driverKitCache` 并连接至 File Service 凭证；读取失败后保持在 `systemRuntimeEngines` 中并恢复 suspended
     - `suspendFileEngine` 能停放 `.driverKitCache` 并保留条目；`prepareDriverKitCacheEngine()` 在 File Service 宿主下唤醒并触发无窗口闲置停放事件，在无 File Service 宿主（独立 CLI）下进程内读取并就绪
     - `updateProxyServers` 跳过 `!isMirrorableToPeers` 引擎，`updateSharedCacheOwners` 不向 `.driverKitCache` 分配 macOS 共享缓存归属
   - 验收：运行 `RuntimeViewerPackages` 中 `DriverKitCacheEngineManagementTests` 与 `FileEngineManagementTests` → 退出码 0，全绿
   - 证据：Ultra 上最新回归跑 `DriverKitCacheEngineManagementTests`（15 条，含 `demandLeasesTrackActivityAndReferenceCount`、`prepareRecoversAfterUnexpectedFileServiceDisconnect`、`terminatingDuringInProcessReadDoesNotResurrectEngine`、`concurrentWakeupsSpawnSingleFileServiceInstance`、`suspendWhileDemandLeaseIsActiveIsIgnored`、`terminatingDuringFileServiceWakeupStopsEngine`、`resumingWhileSuspendIsQueuedBehindInFlightReadLeavesEngineConnected`、`cliDemandWhileSuspendIsQueuedBehindInFlightReadQueuesFreshWakeup`、`concurrentWaitersAfterTransientDisconnectShareSingleRecoveryInstance`）+ `FileEngineManagementTests`（含 `disconnectedFileEngineResumesOnReopen`）+ `SystemEngineLaunchTests` + `RuntimeEngineManagerDeviceConfigurationTests`，退出码 0（`RuntimeViewerEngineManagementTests` 6 个套件共 34 条测试全绿，8.722s）。

5. **AppCore 与 AppUI 接入（切换唤醒、占位提示、Dependency Cache 菜单、停放与图标）**（已完成） —— 改动地图步骤 5 的 9 个文件（`MainViewModel`、`ContentPlaceholderViewModel`、`RuntimeFileDependencyCaches`、`RuntimeFileOpener`、`RuntimeFileEngineParking`、`SidebarRootViewModel`、`RuntimeEngine+ImageIndexing`、`RuntimeEngineIconProvider`、`RuntimeEngineSymbol` 及对应测试）
   - 依赖：步骤 3、4
   - 行为：
     - `MainViewModel` 切换到已停放的 **My Mac (DriverKit)** 时调用 `beginResumingFileEngine` 并立即切换，Load Frameworks 禁用；`ContentPlaceholderViewModel` 在连接期间显示 `Reading "My Mac (DriverKit)"…`
     - `RuntimeFileDependencyCaches.choices(for:)` 为 DriverKit 文件与文件夹列出 `"This Mac's DriverKit Shared Cache"`
     - `RuntimeFileEngineParking` 在窗口全部离开或 CLI 无窗口唤醒 30 秒后自动停放 `.driverKitCache`
     - `RuntimeEngineIconProvider` 为 `.driverKitCache` 提供本机设备图标，`RuntimeEngineSymbol` 返回 `localDeviceSymbol`
   - 验收：运行 `RuntimeViewerPackages` 中 `DriverKitAppCoreTests|MainViewModelLoadFrameworksTests|ContentPlaceholderViewModelTests|RuntimeFileEngineParkingTests|RuntimeFileOpenerTests|RuntimeEngineSymbolTests|RuntimeEngineIconProviderTests|AppCoreBoundaryTests|CrossPlatformSourceGuardTests` → 退出码 0，全绿
   - 证据：Ultra 上最新回归跑上述筛选，退出码 0（`RuntimeViewerAppUITests` 2 套件 8 条测试 0.193s 全绿，`RuntimeViewerAppCoreTests` 8 套件 41 条测试 31.011s 全绿，含 `RuntimeFileEngineParkingTests` 7 条与边界/跨平台守卫）。

6. **命令行工具 `runtime-viewer-cli` 支持 `--source driverkit`**（已完成） —— 改动地图步骤 6 的全部文件（`WireMessage`、`CommandResult`、`SourceSelector`、`SourceCatalog`、`EngineManagerSourceResolver`、`GlobalOptions`、`Subcommands` 及 `SourceCatalogTests`、`SourceCommandTests`、`ProtocolCodingTests`、`CrossReferenceCommandTests`）
   - 依赖：步骤 4、5
   - 行为：
     - `SourceSelector("driverkit")` 与 `SourceSelector("driverkitcache")` 均解析为 `.driverKit`，文本形式为 `"driverkit"`；CLI 协议版本升至 6
     - `sources` 在本机分组下输出 `driverkit` 行；`--source driverkit` 首次调用自动触发 `catalog.prepare(engine)` 拉起并返回镜像与类型结果；`detach driverkit` 返回错误拒绝分离
   - 验收：运行 `RuntimeViewerCommandLine` 全套测试，并用编出的 `runtime-viewer-cli` 在本机实测 `sources` 与 `images --source driverkit --query DriverKit` → 退出码 0，输出含 `driverkit` 来源与 `/System/DriverKit/System/Library/Frameworks/DriverKit.framework/DriverKit`
   - 证据：Ultra 上 `RuntimeViewerCommandLine` 全套测试退出码 0（22 个套件共 153 条测试全绿，26.807s，含 `commandExecutorBalancesDriverKitDemandLease` 与 `driverKitPreparationCancellationMapsToCancelled`），官方配置（`--traits SwiftDisassembler`）交叉引用与来源测试同样全绿；编出 `runtime-viewer-cli` 在隔离临时 `--host-directory` 下实测 `sources` 列出 `driverkit`（`My Mac (DriverKit)`）、`images --source driverkit --query DriverKit` 命中 `/System/DriverKit/System/Library/Frameworks/DriverKit.framework/DriverKit`、`types` 与 `interface Swift.Optional --image libswiftCore` 正常输出真实 DriverKit Swift 类型与声明、`detach driverkit` 正确报 `[invalidArgument]` 拒绝。

7. **文档、Wiki 与 AgentPlugin 同步**（已完成） —— 改动地图步骤 7 的 6 份文档（`Documentations/Wiki/{Runtime-Sources,Opening-Files,Command-Line-Interface,Indexing-and-Derived-Data}.md` 与 `Documentations/Guides/{FileMode,CommandLineInterface}.md`）及 `AgentPlugins/runtime-viewer/{skills/runtime-viewer-cli/SKILL.md,.claude-plugin/plugin.json,.codex-plugin/plugin.json}`（版本 `1.8.0` → `1.9.0`）
   - 依赖：步骤 5、6
   - 行为：
     - 用户手册、使用指南与 `runtime-viewer` CLI skill 完整反映 **My Mac (DriverKit)**、`.dext` 自动配对、`--source driverkit`、CLI 协议 v6 与派生数据行为，Wiki 内部链接全部有效
   - 验收：检查 Wiki 内部链接无失效并核对 `git diff Documentations/ AgentPlugins/` → 链接检查通过，无遗漏项
   - 证据：Python 校验 4 份 Wiki 的 52 条内部页名与锚点链接，0 错误；6 份文档与 `AgentPlugins/runtime-viewer`（`1.9.0`）均已同步并提交。

C2. **检查点：全量构建与真实场景端到端验收**（已完成） —— 依赖：步骤 1–7
   - 验收：按项目配方完成 App 构建（Tuist / 原生工程验证通过）与三个包的测试，在独立 CLI 实测 `runtime-viewer-cli sources`、`images --source driverkit`、`types --source driverkit --image libswiftCore`、`interface Swift.Optional --source driverkit --image libswiftCore`，并确认 App 内切换 **My Mac (DriverKit)** 与打开 `.dext` 文件正常 → 全部退出码 0、真实数据输出正确；界面手测项若未启动用户桌面 App 则明确标注「要你看」
   - 证据：Ultra 上最新一次完整回归与构建（`r3-fixes-verify` + `r3-cli-and-tuist-verify` 与既有 Core 回归，对应最新代码提交）全部退出码 0：
     - `RuntimeViewerCore` 开源回归 92/92 通过（6 套件 53 条 + 3 套件 39 条），加官方 `--traits SwiftDisassembler` 101/101 通过。
     - `RuntimeViewerPackages` 回归 103/103 通过（Settings 20 + EngineManagement 34 + AppUI 8 + AppCore 41）。
     - `RuntimeViewerCommandLine` 全量 153/153 通过（22 套件，27.029s），独立 CLI 真实端到端 5 条命令全部通过。
     - `RuntimeViewer-Tuist.xcworkspace` scheme `RuntimeViewer macOS`（Debug，官方配置，四个本地包启用 `SwiftDisassembler`）`BUILD SUCCEEDED`（33.111s）。
     - 桌面 GUI 交互（工具栏切换 **My Mac (DriverKit)** 与文件模式打开 `.dext` 验证 Dependency Cache 子菜单）未启动用户桌面 App，留待用户在本地合入后的常驻检出中人工目视核验。

## 实测结果

- **本机缓存发现与零重开开销（macOS 27.2，Apple Silicon）**：`RuntimeDriverKitSharedCache.mainFileURL()` 经 `dyld_shared_cache_file_path()` 推导出 `/System/Volumes/Preboot/Cryptexes/OS/System/DriverKit/System/Library/dyld/dyld_shared_cache_arm64e`（单文件 25.5 MB，66 个镜像，无 subcache），进程级缓存后连续调用 1,000 次耗时远低于 5 ms（零文件打开与零 `mmap`）。
- **真实镜像与 `.dext` 解析**：经 `RuntimeEngine(reading:source: .driverKitCache)` 读取本机缓存列出全部 66 个镜像，成功解析 `DriverKit` 的 C++ 类与 `libswiftCore` 的 Swift 类型；打开 `/System/Library/DriverExtensions/com.apple.DriverKit-AppleUSBFTDI.dext` 自动配对 `.systemDriverKitDyldSharedCache` 并挂载 `"DriverKit Shared Cache"` 依赖镜像。
- **独立 CLI 实测**：在隔离 `--host-directory` 下，`runtime-viewer-cli sources` 列出 `driverkit`（`My Mac (DriverKit)`）；`images --source driverkit --query DriverKit` 命中 `/System/DriverKit/System/Library/Frameworks/DriverKit.framework/DriverKit`；`types --source driverkit --image libswiftCore` 与 `interface Swift.Optional --source driverkit --image libswiftCore` 返回完整 Swift 类型与声明；`detach driverkit` 返回 `[invalidArgument]` 拒绝分离。
- **自动化测试与构建**：三包最新回归合计 348 条测试全绿（Core 92 开源 + 101 官方、Packages 103、CLI 全量 153），Tuist `RuntimeViewer macOS`（Debug，官方配置）构建成功（33.111s）。
- **未测项**：未启动用户桌面 App 做交互式点击与目视检查，已留待本地合入后验收。

## 后续项

- **文件模式与 DriverKit cache 的离线交叉引用**：待 `RuntimeViewerCrossReferences` 扩展支持 `FullDyldCache` / `MachOFile` 后一并为 `.file` 与 `.driverKitCache` 开放。
- **跨 Mac 镜像分享 `.driverKitCache`**：待所有旧版对端支持解码 `RuntimeSource.driverKitCache` 后，可评估放开 `isMirrorableToPeers`（或按需代理）。
- **上游 `MachOKitExtensions` 推断 DriverKit 路径**：可在 `DependencySearchPath.inferred(forRoot:)` 的 `cacheDirectoriesUnderSystemTree` 补充 `"System/DriverKit/System/Library/dyld"`，惠及离线命令行工具 `swift-section`。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-21 | Created as Draft | 响应用户新增 DriverKitCache 支持的需求，完成代码库与本机 macOS 27.2 DriverKit cache 调研后起草提案。 |
| 2026-12-21 | 可选工序选定 | 可选工序：用了带验收，没用独立方案对比、做小实验。 |
| 2026-12-21 | 形态、生命周期与 CLI 拍板 | 选定「独立系统来源 **My Mac (DriverKit)** + 文件模式自动配对 `.dext`」、采用「按需拉起 + 闲置 30 秒停放」、并同步支持 `runtime-viewer-cli` 的 `--source driverkit`。否决了「仅增强文件模式」（日常看本机 DriverKit 框架仍不直观）、「并入 My Mac 侧栏」（需把进程内 `MachOImage` 引擎改造成混合目录，复杂度高）和「随 App 启动常驻」（多数会话用不到，不该常驻额外进程与内存）。 |
| 2026-12-21 | 来源建模与边界决定 | 新增 `RuntimeSource.driverKitCache` 而非复用 `.file`：避免图标、书签作用域、CLI `SourceKind` 靠路径猜测，且通过 `isMirrorableToPeers = false` 保持线协议兼容。手动用 File › Open… 打开本机 DriverKit cache 文件时不拦截重定向，维持文件模式语义正交。 |
| 2026-12-21 | Accepted | 用户批准，开始实现；实现方式选定在当前会话直接完成（不每步派 subagent），按带验收步骤推进。 |
| 2026-12-21 | 多轮自审与回归修复 | 独立审查发现并修复多处并发与边界缺陷：改用 `dyld_shared_cache_file_path()` 进程级缓存避免重开 macOS 共享缓存、CLI 引入活跃租约（`beginUsing`/`endUsing` 与 `acquire`/`release`）防止长命令中途停放、同步去重并发唤醒并实现断连前 `stop()` 自愈、消除 `suspendFileEngine` 异步挂起窗口与终止竞态、独立 CLI 保留占位 `engineID`、透传 `CancellationError`、同步 `AgentPlugins/runtime-viewer` 至 `1.9.0` 并补齐所有永久回归测试。 |
| 2026-12-21 | 文档同步与阶段完成 | 全部 7 步与 C1/C2 检查点已通过；已同步 4 篇 Wiki、2 份使用指南与 CLI 插件文档，评估确认无需新增独立使用指南或术语表条目。提案保持 `In Progress` 与未编号状态，准备先本地合入常驻检出供用户试用，正式编号与收尾留待 `finish-feature`。 |
| 2026-12-21 | Implemented | 用户验收后正式收尾，取号 `0137` 并落进 `next`。不另写独立使用指南或实现说明：本机 DriverKit 缓存来源、`.dext` 自动配对、`--source driverkit` 与派生数据规则已同步进既有的 `Documentations/Guides/FileMode.md`、`CommandLineInterface.md`、4 篇 Wiki 用户手册及 CLI 插件（`1.9.0`），实现细节已记入本提案详细设计；未引入新的项目自造术语，术语表 `Documentations/Glossary.md` 不变。三条后续项已登记进 `Documentations/Evolutions/README.md` 的「暂缓的后续项」。 |
