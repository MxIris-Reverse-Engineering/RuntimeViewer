# Draft - 官方构建接入 Apple Exclaves（ExclaveKit 与 ExclaveCore）浏览支持

- **状态**: In Progress
- **作者**: JH
- **创建日期**: 2026-12-21
- **最后更新**: 2026-12-22
- **所属愿景**: 无
- **关联提案**: [0138](0138-kernelcache-support.md)（前置：泛化的按需系统缓存停放状态机、`RuntimeImageNode.explicitPath` 与 `IM4P` 识别分流）、[0137](0137-driverkit-cache-support.md)（本机按需系统缓存范式）、[0134](0134-cross-references-official-builds-only.md)（私有依赖经默认关闭 SwiftPM trait 隔离在官方构建）、`MachOExclaveKit` 提案 `0001-exclave-container-and-cache-support`、`MachOKitExtensions` 提案 `0010-section-chained-fixups-and-cross-segment-relative-offsets`
- **实现分支 / PR**: `feature/exclave-support`
- **配套文档**: [Runtime-Sources.md](../Wiki/Runtime-Sources.md)、[Opening-Files.md](../Wiki/Opening-Files.md)、[Command-Line-Interface.md](../Wiki/Command-Line-Interface.md)、[Settings-Reference.md](../Wiki/Settings-Reference.md)、[Indexing-and-Derived-Data.md](../Wiki/Indexing-and-Derived-Data.md)、[FileMode.md](../Guides/FileMode.md)、[CommandLineInterface.md](../Guides/CommandLineInterface.md)、[LocalDependencies.md](../Guides/LocalDependencies.md)、[TuistDevelopment.md](../Guides/TuistDevelopment.md)、[runtime-viewer-cli SKILL](../../AgentPlugins/runtime-viewer/skills/runtime-viewer-cli/SKILL.md)
- **网页版**: `draft-exclave-support.html`

## 摘要

在 RuntimeViewer 官方构建中通过独立默认关闭的 `MachOExclaveKit` trait 接入私有库 `MachOExclaveKit`：文件模式原生支持直开未加密 ExclaveCore 固件包（`exclavecore_bundle.*.im4p` / `BUND`）并以 `SYSTEM` / `APP` 两层展示隔室，完善离线 ExclaveKit 共享缓存的派生数据落盘与独立框架依赖配对，同时在 M4 及更新芯片 Mac 上新增按需拉起、闲置 30 秒自动停放的本机来源 **My Mac (ExclaveKit)** 及 CLI `--source exclavekit`。开源构建完全不解析私有依赖且隐藏全部 Exclave 入口。

## 动机

1. **官方逆向工作流尚无法直接浏览 Exclaves 二进制**：上游通用修复（`MachOKit` 节内 `__chain_fixups` + `MachOKitExtensions` 跨 BSS 相对偏移）与私有库 `MachOExclaveKit` 补齐底层解析后，RuntimeViewer 仍缺少对 `exclavecore_bundle.*.im4p` / `BUND` 的文件识别与隔室目录适配；直接拖入还会被 `0138-kernelcache-support` 的 `KernelCacheContainer.inspect` 误判为损坏的 kernelcache。
2. **离线打开 ExclaveKit 共享缓存存在平台与持久化缺口**：
   - `RuntimeDerivedDataSystemIdentity.Platform`（`RuntimeViewerCore/Sources/RuntimeViewerCore/DerivedDataStorage/RuntimeDerivedDataSystemIdentity.swift:10-22`）未收录 `*ExclaveKit` 平台，导致 `fileCache(_:)` 返回 `nil`，打开解密后的 ExclaveKit 共享缓存时 Find 语料派生数据无法落盘，每次打开必须重算。
   - `RuntimeFile.Platform.name(of:)` 与 `displayName(for:)`（`RuntimeViewerCore/Sources/RuntimeViewerCore/File/RuntimeFile.swift:72-86, 246-261`）无 Exclave 平台友好展示名；打开磁盘上独立 ExclaveKit 框架（如 `DeviceProximityDetection.framework`）无法自动配对同卷或本机 ExclaveKit 共享缓存。
3. **M4 及更新芯片 Mac 本机已挂载明文 ExclaveKit，但缺少免提取入口**：支持 Exclaves 的 Mac 将 ExclaveKit 共享缓存直接挂载在 `/System/Volumes/Preboot/Cryptexes/ExclaveOS/System/ExclaveKit/System/Library/dyld/dyld_shared_cache_arm64e`，与 DriverKit 共享缓存同属本机可读的次级系统缓存；借 `0138-kernelcache-support` 泛化好的按需系统缓存状态机即可零启动成本接入。
4. **严格官方/开源边界**：全部 Exclave 容器与入口暂不开源，必须独立于 `SwiftDisassembler` 与 `MachOKernelCache` 两个开关，保证开源工作区 `RuntimeViewer.xcworkspace` 零依赖、零界面暴露。

## 前期调研

- **实测 ExclaveKit 与 ExclaveCore 兼容性**：
  - 从本机既有 IPSW（`iPhone18,4_26.5.2_23F84_Restore.ipsw` 与 `UniversalMac_27.0_26A428_Restore.ipsw`）解密出的 `Ap,ExclaveOS` 卷中，`/System/ExclaveKit/System/Library/dyld/dyld_shared_cache_arm64e`（154 镜像 + 22 MB `.symbols`）及独立 framework 可被 `MachOKit` / `MachOSwiftSection` / `MachOObjCSection` 直接解析（包括 Swift 类型、ObjC 接口与 IMP 地址）。
  - 解包后的 ExclaveCore 隔室（Type 3：4 隔室；Type 4：5 隔室含 `APP/hib_server`）在补齐 `MachOKit` 节内 `__chain_fixups` 与 `MachOKitExtensions` 跨 BSS 相对偏移后，`APP/roottask`（1,232 Swift 类型）与 `APP/sharedcache`（5,657 Swift 类型）可零报错导出 Swift 接口。
- **与 `0138-kernelcache-support.md` 的协同点核查**：
  - `0138-kernelcache-support.md` 已规划：① `RuntimeImageNode.explicitPath`（支持无前导 `/` 的镜像标识）；② `RuntimeEngineManager` 泛化按需系统缓存状态机（`isOnDemandSystemCache`、`OnDemandCacheActivity`、30 秒 `RuntimeFileEngineParking`）；③ `IM4P` 头检测落点在 `RuntimeFile(contentsOf:)`；④ CLI 协议升级到 v7（本提案在其基础上顺延至 v8）。
  - 注意 `KernelCacheContainer.inspect(data:)`（`MachOKernelCache/.../KernelCacheContainer.swift:63-90`）遇到 `0x30` ASN.1 SEQUENCE 时不校验 `payloadType == "krnl"`，因此 `RuntimeFile(contentsOf:)` 必须**先**检测 `ExclaveBundleContainer.inspect`（严格校验 `payloadType == "excl"` 或裸 `BUND` 魔数），再路由至 `KernelCacheContainer.inspect`，彻底杜绝误判。
- **本机硬件差异**：公司 M1 Max 与家里 M3 Ultra 均不含 Exclaves 硬件，`/System/Volumes/Preboot/Cryptexes/ExclaveOS` 为空目录；因此 **My Mac (ExclaveKit)** 的验收通过纯函数路径注入 + 从 IPSW 解密出的真实 ExclaveKit 卷目录完成，并验证旧芯片上入口自动隐藏。

## 提议方案

### 1. 私有依赖与独立 `MachOExclaveKit` Trait 隔离

- 在 `RuntimeViewerCore/Package.swift` 新增默认关闭的独立 trait `MachOExclaveKit`（与 `SwiftDisassembler`、`MachOKernelCache` 并列），仅在开启时依赖私有包 `MachOExclaveKit`（`USING_LOCAL_DEPENDENCIES=1` 支持本地路径回退），同时提升 `MachOKit` 与 `MachOKitExtensions` 下限至包含节内 `__chain_fixups` 与跨 BSS 相对偏移的版本。
- `RuntimeViewerPackages`、`RuntimeViewerMCP`、`RuntimeViewerCommandLine` 同步声明并向 `RuntimeViewerCore` 转发 `MachOExclaveKit` trait；四个包级 `Package.resolved` 均不得锁定 `machoexclavekit`。
- `RuntimeViewerOfficialBuild/Package.swift` 与 `Tuist/Package.swift` 同时打开 `MachOExclaveKit`；`RuntimeViewer-Local.xcworkspace` 新增 `../MachOExclaveKit`；`Tuist.swift`（`sourceDependencyTargetNames`）与 `TuistScript.sh`（`SOURCE_DEPENDENCIES`）纳入 `MachOExclaveKit`；开源工作区 `RuntimeViewer.xcworkspace` 完全不触及该 trait。
- 同步更新 `RunScript.sh`、`UpdatePackagesScript.sh`、`ArchiveScript.sh`（归档校验 `RuntimeViewerServicePlugin` 包含 `MachOExclaveKit` 能力）、`.github/workflows/release.yml`（支持 `MACHOEXCLAVEKIT_READ_TOKEN`，缺省复用组织读权限 token）与 `OfficialBuildWorkspaceTests`。
- 暴露 `RuntimeExclaveKit.isAvailable: Bool`：开源构建恒为 `false`，隐藏 **My Mac (ExclaveKit)**、依赖缓存菜单项、CLI `--source exclavekit`，并在文件模式打开 `IM4P(excl)` / `BUND` 时返回明确错误。

### 2. Exclave 平台标识、派生数据与 `RuntimeExclaveKit` 入口

- 在 `RuntimeViewerCore/Images/` 新增 `RuntimeExclaveKit`：
  - `isAvailable: Bool`（`#if MachOExclaveKit`）。
  - `hostCacheLocation()` 与纯函数可测试重载 `hostCacheLocation(rootURL:fileManager:)`：委托 `ExclaveKitSharedCache.locateHostCache`，进程级缓存，旧芯片空目录返回 `nil`。
  - `unpackedBundleCacheDirectoryURL()`：`~/Library/Caches/<enclosing app bundle id>/ExclaveBundles/`（非 App 包回退临时目录），供 `ExclaveBundle` 存放按 SHA-256 索引的重建隔室 Mach-O。
  - `hostRuntimeFile(at:)`：构造指向本机 ExclaveKit `dyld_shared_cache_arm64e` 的 `RuntimeFile`（`content = .dyldSharedCache`）。
- 扩展平台支持：
  - `RuntimeDerivedDataSystemIdentity.Platform` 新增 `macOSExclaveKit`、`iOSExclaveKit`、`tvOSExclaveKit`、`watchOSExclaveKit`、`visionOSExclaveKit`（`isThisMacsOwn` 纳入 `.macOSExclaveKit`），使本机与离线 ExclaveKit 共享缓存均可持久化 Find 语料并在系统升级时自动清理。
  - `RuntimeFile.Platform.name(of:)` 与 `displayName(for:)` 补全 10 个 Exclave 平台（`macOSExclaveCore` / `macOSExclaveKit` / `iOSExclaveCore` / `iOSExclaveKit` 等）；`RuntimeTypeNames.platformName(of:)` 对 Exclave 平台返回 `nil`，避免误触发 SDK 类型索引。

### 3. 文件模式：`ExclaveCoreBundle`、两层隔室树与 ExclaveKit 框架配对

- 扩展 `RuntimeFile`：
  - `Content` 新增 `case exclaveCoreBundle`；`DependencyCache` 新增 `case systemExclaveKitDyldSharedCache`；新增 `@Default(false) public let isExclaveKitBinary: Bool`（由 Mach-O 平台是否为 `*ExclaveKit` 决定）。
  - `RuntimeFile(contentsOf:)` 嗅探顺序（全为 O(1) 头字节检查，不解压不落盘）：
    1. 若命中 `AEA1` magic（`0x41 0x45 0x41 0x31`）→ 抛 `RuntimeFileError.encryptedExclaveArchive(fileURL)`（提示用 `ipsw fw aea` 解密后再打开）；
    2. 若为裸 `BUND` 或 `0x30` ASN.1 `IMG4`/`IM4P` 且 `payloadType == "excl"` → 若 `!RuntimeExclaveKit.isAvailable` 抛 `RuntimeFileError.exclaveSupportUnavailableInThisBuild(fileURL)`，否则返回 `.exclaveCoreBundle`（在 `KernelCacheContainer.inspect` 之前判定，杜绝误判）；
    3. 其余走既有 `kernelCache` / `dyldSharedCache` / `machO` / `bundle` / `folder` 判定。
- **`RuntimeFileImageCatalog` 接入 `ExclaveBundle` 与两层隔室树**：
  - 当 `file.content == .exclaveCoreBundle`：通过 `ExclaveBundle(url:cacheDirectory:)` 原子重建或复用磁盘缓存隔室；在侧栏根节点下按隔室种类分两层构建 `RuntimeImageNode` 树（**`SYSTEM`** 组在前含 `kernel`；**`APP`** 组在后按字母序排列 `hib_server`、`pmm_exclave`、`roottask`、`sharedcache` 等），叶子节点通过 `RuntimeImageNode.explicitPath` 绑定隔室逻辑路径（`"SYSTEM/kernel"`、`"APP/sharedcache"`），`machO(forImagePath:)` 按需懒加载对应 `MachOFile`。
  - 当打开 ExclaveKit 独立框架或包含它们的文件夹时：
    - `Settings.File.defaultDependencyCache(for:)` 对 `file.isExclaveKitBinary == true` 优先沿所在卷向上调用 `ExclaveKitSharedCache.locateCache(inRoot:)` 自动匹配同卷 `.dyldSharedCache(url)`；若为 `macOSExclaveKit` 且本机 M4+ 存在可读 ExclaveKit 共享缓存，回退 `.systemExclaveKitDyldSharedCache`。
    - `RuntimeFileDependencyCaches.choices(for:)` 在 `RuntimeExclaveKit.isAvailable` 且本机存在 ExclaveKit 缓存时提供 `"This Mac's ExclaveKit Cache"`；对 `.exclaveCoreBundle` 返回 `[]`（ExclaveCore 隔室自包含，不链接 dyld 共享缓存）。

### 4. 本机按需来源 **My Mac (ExclaveKit)** 与 CLI `--source exclavekit`

- `RuntimeSource` 新增 `case exclaveKitCache`（显示名 `"My Mac (ExclaveKit)"`，`identifier = "exclaveKitCache"`，`remoteRole = nil`，`isMirrorableToPeers = false`）；`RuntimeBookmarkScope` 新增 `case exclaveKitCache`（`v1:exclaveKitCache::`）。
- 能力边界：不参与 `RuntimeSharedCacheOwners` 借用，不可注入，禁用 Load Frameworks，不支持交叉引用，支持 ObjC/Swift/C++ 浏览、Find 文本与关系搜索（含 DerivedData 持久化）、书签、导出与 Always Index。
- **`RuntimeEngineManager` 复用泛化按需系统缓存状态机**：
  - 新增 `ExclaveKitCacheLaunching` 测试接缝，将 `.exclaveKitCache` 纳入 `isOnDemandSystemCache`（与 `.driverKitCache`、`.kernelCache` 共用同一套唤醒、租约、去重、断连自愈与 30 秒 `RuntimeFileEngineParking` 停放通道）。
  - 本机分组固定顺序：**My Mac** → **My Mac (Mac Catalyst)** → **My Mac (DriverKit)** → **My Mac (Kernel)** → **My Mac (ExclaveKit)**（无本机 ExclaveOS 卷时最后一项不注册、完全不显示）。
  - `MainViewModel` 切换至未唤醒的 **My Mac (ExclaveKit)** 时走 `beginResumingFileEngine(engine)`；`ContentPlaceholderViewModel` 显示 `Reading "My Mac (ExclaveKit)"…`；`RuntimeEngineIconProvider` 复用 `.machine` 本机设备图标。
- **`RuntimeViewerCommandLine` 协议 v8**：
  - `CommandLineProtocol.version` 从 `7` 升至 `8`；`SourceKind` 与 `SourceSelector` 新增 `exclavekit`（别名 `exclave`），`sources` 在官方构建且本机可读时列出 `exclavekit`，`detach` 拒绝分离；App 宿主与独立 CLI 均走统一按需租约（`beginOnDemandCacheDemand` / `endOnDemandCacheDemand`）。
  - 同步更新 `AgentPlugins/runtime-viewer`（`SKILL.md` 及两份 `plugin.json` 顺延升版本）。

### 非目标

- **RuntimeViewer 内离线交叉引用与反汇编**：与 `0138-kernelcache-support` 一致，留待独立提案统一为整个文件模式（`.file` / `.driverKitCache` / `.kernelCache` / `.exclaveKitCache`）解锁；现阶段反汇编通过 `swift-disassembler` 命令行进行。
- **内置解密 `.dmg.aea`（AEA1）**：仅检测魔数并给出 `ipsw fw aea` 解密指引，不引入网络密钥拉取与 APFS 挂载。
- **Tightbeam / `brkr_artifact` 专有详情视图**：首版专注 Swift/ObjC/C++ 类型浏览与隔室导航，IPC 端点与 broker 视图留作后续提案。
- **跨 Mac 镜像分享 `.exclaveKitCache`**：受线协议向后兼容约束，`isMirrorableToPeers` 保持 `false`。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerCore/Package.swift`、`RuntimeViewer{Packages,MCP,CommandLine}/Package.swift`、`RuntimeViewerOfficialBuild/Package.swift`、`RuntimeViewer-Local.xcworkspace`、`Tuist/{Package.swift}`、`Tuist.swift`、`TuistScript.sh` | 修改 | 抬升 `MachOKit`/`MachOKitExtensions` 下限；新增并转发独立默认关闭 trait `MachOExclaveKit`；接入官方/本地/Tuist 工作区 | 官方构建启用 `MachOExclaveKit`，开源工作区完全隔离 | 1 |
| `RunScript.sh`、`UpdatePackagesScript.sh`、`ArchiveScript.sh`、`.github/workflows/release.yml`、`OfficialBuildWorkspaceTests.swift` | 修改 | 补齐 `MachOExclaveKit` 私有读权限检查、官方归档校验、CI token 与工作区守卫单测 | 防止开源工作区被污染或发版归档漏能力 | 1 |
| `RuntimeViewerCommunication/{RuntimeSource,RuntimeCommunicator}.swift`、`RuntimeViewerCore/Bookmarks/RuntimeBookmarkScope.swift` | 修改 | 新增 `.exclaveKitCache`（`"My Mac (ExclaveKit)"`、`v1:exclaveKitCache::`、`isMirrorableToPeers = false`） | 建立稳定、不可镜像的本机 ExclaveKit 来源身份 | 2 |
| `RuntimeViewerCore/Engine/{RuntimeEngine,RuntimeEngine+ImagePathCanonicalization}.swift`、`ImageLoadDiagnosis/`、`Search/`、`RuntimeViewerInjection/`、`RuntimeViewerCrossReferences/` | 修改 | 补全 `.exclaveKitCache` 穷举分支（不可注入、暂不支持交叉引用、开启搜索与派生数据） | 保持来源能力边界一致与编译穷举 | 2 |
| `RuntimeViewerCore/DerivedDataStorage/RuntimeDerivedDataSystemIdentity.swift`、`TypeNames/RuntimeTypeNames.swift`、`File/RuntimeFile.swift` | 修改 | 补全 Exclave 平台枚举、可读显示名、DerivedData 身份支持与 `RuntimeTypeNames` 返回 `nil` | 让离线与本机 ExclaveKit 共享缓存的 Find 语料可持久化且不误触 SDK 索引 | 2 |
| `RuntimeViewerCore/Images/RuntimeExclaveKit.swift` | 新增 | `isAvailable`、`hostCacheLocation()`（含纯测试重载）、`unpackedBundleCacheDirectoryURL()`、`hostRuntimeFile()` | 收口本机 ExclaveKit 定位与 ExclaveCore 隔室缓存目录 | 3 |
| `RuntimeViewerCore/File/{RuntimeFile,RuntimeFileError}.swift` | 修改 | 新增 `.exclaveCoreBundle`、`.systemExclaveKitDyldSharedCache`、`isExclaveKitBinary`；`init(contentsOf:)` 优先分流 `AEA1` 与 `IM4P(excl)`/`BUND`；新增明确错误文案 | 避免 `IM4P(excl)` 被 kernelcache 误判并清晰提示未解密 `.dmg.aea` | 3 |
| `RuntimeViewerCore/Images/RuntimeFileImageCatalog.swift` | 修改 | 接入 `ExclaveBundle` 并构建 `SYSTEM` / `APP` 两层 `RuntimeImageNode` 树（叶子带 `explicitPath`）；支持 `.systemExclaveKitDyldSharedCache` 依赖加载 | 实现 ExclaveCore 两层隔室懒加载与 ExclaveKit 框架依赖解析 | 4 |
| `RuntimeViewerSettings/{Settings+File,Settings+IndexingEngineReference}.swift`、`RuntimeViewerSettingsUI/Components/FileSettingsView.swift` | 修改 | `defaultDependencyCache(for:)` 自动匹配同卷或本机 ExclaveKit 共享缓存；Always Index 补 `.exclaveKitCache`；更新设置页说明 | ExclaveKit 独立框架零配置配对正确缓存 | 5 |
| `RuntimeViewerEngineManagement/{RuntimeEngineManager,RuntimeEngineManager+PlatformServices}.swift` | 修改 | 新增 `ExclaveKitCacheLaunching` 测试接缝，把 `.exclaveKitCache` 纳入泛化 `isOnDemandSystemCache`，固定本机顺序 | 复用按需拉起与 30 秒自动停放机制，旧芯片自动隐藏 | 6 |
| `RuntimeViewerAppCore/{Main/MainViewModel,Content/ContentPlaceholderViewModel,Engine/RuntimeFileDependencyCaches,Engine/RuntimeFileEngineParking,RuntimeImage/RuntimeImageKind}.swift`、`RuntimeViewerAppUI/Engine/{RuntimeEngineIconProvider,RuntimeEngineSymbol}.swift`、`DocumentController.swift` | 修改 | 切源唤醒、占位文案、依赖缓存菜单增加 `"This Mac's ExclaveKit Cache"`、本机设备图标、打开面板提示语加入 ExclaveCore bundle | 完成 AppCore / AppUI 交互闭环 | 6 |
| `RuntimeViewerCommandLineInterface/{Protocol/WireMessage,Model/CommandResult,Model/SourceSelector,Execution/SourceCatalog,Execution/EngineManagerSourceResolver,Execution/CommandExecutor}.swift` | 修改 | 协议升至 v8；新增 `--source exclavekit`（别名 `exclave`）、`sources` 列表与 `detach` 拒绝 | CLI 完整支持本机 ExclaveKit 共享缓存查询与导出 | 7 |
| `Documentations/Wiki/{Runtime-Sources,Opening-Files,Command-Line-Interface}.md`、`Documentations/Guides/{FileMode,CommandLineInterface}.md`、`AgentPlugins/runtime-viewer/` | 修改 | 同步手册、使用指南与 agent 插件（含版本号递升） | 文档与代码同批落地 | 8 |
| 单元测试与集成测试（`OfficialBuildWorkspaceTests`、`RuntimeExclaveKitTests`、`ExclaveFileModeTests`、`ExclaveKitEngineManagementTests`、`SourceCatalogTests` 等） | 新增 / 修改 | 覆盖 trait 隔离、`IM4P(excl)` vs `krnl` 分流、`AEA1` 报错、两层隔室树、真实解密 ExclaveKit 卷与按需停放、CLI `--source exclavekit` | 锁定全路径行为并确保在 M1/M3 上也可完整验收 | 1–7 |

## 架构图

### 1. 官方/开源隔离与模块分层

```text
Open-Source Workspace (RuntimeViewer.xcworkspace)
  RuntimeViewerCore [traits: default]
    └─ MachOExclaveKit trait = OFF ──▶ MachOExclaveKit NOT resolved
       └─ RuntimeExclaveKit.isAvailable == false (all UI/CLI/file entries hidden)

Official Workspaces (-Debug / -Distribution / -Local / -Tuist)
  RuntimeViewerOfficialBuild / Tuist/Package.swift
    └─ traits: ["SwiftDisassembler", "MachOKernelCache", +"MachOExclaveKit"]
         │
         ▼
  RuntimeViewerCore
    ├─ [+] MachOExclaveKit (private, conditional on trait)
    │    ├─ ExclaveBundle / ExclaveBundleContainer (IM4P(excl) / BUND Type 3 & 4)
    │    └─ ExclaveKitSharedCache (host M4+ / offline root locator + AEA1 check)
    ├─ [+] RuntimeExclaveKit (host locator + unpacked ExclaveBundles cache dir)
    ├─ [~] RuntimeFile (+ .exclaveCoreBundle, + .systemExclaveKitDyldSharedCache, AEA1/excl dispatch)
    ├─ [~] RuntimeDerivedDataSystemIdentity (+ *ExclaveKit platforms)
    └─ [~] RuntimeFileImageCatalog (SYSTEM/APP 2-level compartment tree + ExclaveKit pairing)
         │
         ▼
  RuntimeViewerPackages & CommandLine (Protocol v8)
    ├─ [~] RuntimeEngineManager (shared on-demand cache machine: DriverKit + Kernel + ExclaveKit)
    ├─ [~] AppCore / AppUI ("My Mac (ExclaveKit)", 30s parking, Dependency Cache choice)
    └─ [~] CLI (--source exclavekit)
```

### 2. 文件模式嗅探分流与两层隔室树

```text
RuntimeFile(contentsOf: url)  [header-only, zero decompression / zero disk write]
  ├─ magic == "AEA1"              ──▶ throw encryptedExclaveArchive (hint: ipsw fw aea)
  ├─ IM4P(excl) or raw "BUND"     ──▶ .exclaveCoreBundle (checked BEFORE KernelCacheContainer!)
  │    └─ RuntimeFileImageCatalog ──▶ ExclaveBundle(url:, cacheDirectory: .../ExclaveBundles)
  │         └─ Sidebar Tree:
  │              <bundle name>
  │                ├─ SYSTEM
  │                │    └─ kernel         [explicitPath: "SYSTEM/kernel"]
  │                └─ APP
  │                     ├─ hib_server     [explicitPath: "APP/hib_server"] (Type 4)
  │                     ├─ pmm_exclave    [explicitPath: "APP/pmm_exclave"]
  │                     ├─ roottask       [explicitPath: "APP/roottask"]
  │                     └─ sharedcache    [explicitPath: "APP/sharedcache"]
  ├─ IM4P(krnl) / LZFSE / FILESET ──▶ .kernelCache (unchanged)
  └─ ExclaveKit DSC / framework   ──▶ .dyldSharedCache / .machO (isExclaveKitBinary = true)
                                       └─ auto-pair sibling or host ExclaveKit DSC
```

## 界面原型图

无：本次不新增窗口、面板或改变现有视图布局与层级；仅在既有来源选择器本机分组追加 **My Mac (ExclaveKit)**、在既有 Dependency Cache 菜单追加 **This Mac's ExclaveKit Cache**、在既有侧栏大纲视图中按 `SYSTEM` / `APP` 两层呈现 ExclaveCore 隔室节点，以及补充打开面板与设置页文案。

## 详细设计

### 1. 独立 `MachOExclaveKit` Trait 声明

```swift
// RuntimeViewerCore/Package.swift
traits: [
    .trait(
        name: "SwiftDisassembler",
        description: "Builds cross references and disassembly on the private swift-disassembler package. Only official builds enable it."
    ),
    .trait(
        name: "MachOKernelCache",
        description: "Builds kernelcache container unpacking and IOKit C++ class analysis on the private MachOKernelCache package. Only official builds enable it."
    ),
    .trait(
        name: "MachOExclaveKit",
        description: "Builds ExclaveCore bundle unpacking and ExclaveKit shared cache support on the private MachOExclaveKit package. Only official builds enable it."
    ),
]
```

### 2. `RuntimeExclaveKit` 与 `RuntimeFile` 扩展

```swift
// RuntimeViewerCore/Images/RuntimeExclaveKit.swift
public enum RuntimeExclaveKit {
    public static var isAvailable: Bool {
        #if MachOExclaveKit
        true
        #else
        false
        #endif
    }

    public static let imageRootNodeName = "ExclaveKit Cache"

    public static func hostCacheURL() -> URL?

    static func hostCacheURL(
        rootURL: URL,
        fileManager: FileManager
    ) -> URL?

    public static func unpackedBundleCacheDirectoryURL() -> URL

    public static func hostRuntimeFile(at url: URL? = hostCacheURL()) throws -> RuntimeFile?
}

// RuntimeViewerCore/File/RuntimeFile.swift
extension RuntimeFile {
    public enum Content: Sendable, Hashable, Codable {
        case machO(slice: Slice?)
        case bundle
        case folder
        case dyldSharedCache
        case kernelCache
        case exclaveCoreBundle
    }

    public enum DependencyCache: Sendable, Hashable, Codable {
        case systemDyldSharedCache
        case systemDriverKitDyldSharedCache
        case systemKernelCache
        case systemExclaveKitDyldSharedCache
        case dyldSharedCache(URL)
    }
}
```

### 3. `RuntimeDerivedDataSystemIdentity.Platform` 扩展

```swift
// RuntimeViewerCore/DerivedDataStorage/RuntimeDerivedDataSystemIdentity.swift
public enum Platform: String, Hashable, Sendable, CaseIterable {
    case macOS
    case macCatalyst
    case iOS
    case iOSSimulator
    case tvOS
    case tvOSSimulator
    case watchOS
    case watchOSSimulator
    case visionOS
    case visionOSSimulator
    case driverKit
    case macOSExclaveKit
    case iOSExclaveKit
    case tvOSExclaveKit
    case watchOSExclaveKit
    case visionOSExclaveKit

    var isThisMacsOwn: Bool {
        self == .macOS || self == .macCatalyst || self == .driverKit || self == .macOSExclaveKit
    }
}
```

### 4. `RuntimeFileImageCatalog` 两层隔室节点构建

```swift
// RuntimeViewerCore/Images/RuntimeFileImageCatalog.swift (excerpt)
// SYSTEM group first, then APP group, then any future compartment kinds alphabetically.
let orderedKinds: [ExclaveCompartmentKind] = [.system, .application]
let grouped = Dictionary(grouping: bundle.compartments, by: \.kind)
let rootNode = RuntimeImageNode(name: file.displayName)
for kind in sortedKinds(grouped.keys, preferring: orderedKinds) {
    let kindNode = RuntimeImageNode(name: kind.rawValue)
    for compartment in (grouped[kind] ?? []).sorted(by: { $0.name < $1.name }) {
        kindNode.children.append(
            RuntimeImageNode(name: compartment.name, explicitPath: compartment.logicalPath)
        )
    }
    rootNode.children.append(kindNode)
}
```

## 影响

### 用户可见变化

- **官方构建**：
  - 文件模式（File › Open… 或拖拽）可直接打开未加密的 `exclavecore_bundle.*.im4p` / `BUND` 文件，在侧栏按 `SYSTEM` / `APP` 两层浏览并导出各隔室的 Swift / C++ 接口；
  - 打开解密后的 ExclaveKit 共享缓存后，Find 语料缓存自动持久化至 DerivedData，打开独立 ExclaveKit 框架自动匹配同卷共享缓存；
  - 误拖未解密的 `.dmg.aea` 时弹出清晰报错，指引使用 `ipsw fw aea` 解密；
  - M4 及更新芯片 Mac 工具栏本机分组新增 **My Mac (ExclaveKit)**（按需唤醒、30 秒自动停放），CLI 新增 `--source exclavekit`。
- **开源构建**：所有 Exclave 界面项、CLI 选项与私有依赖均不可见，零变化。

### 可发现性

- M4+ Mac 本机入口默认出现在工具栏来源选择器本机分组末尾，启动零进程、零内存；旧芯片（M1/M2/M3）上因无本机 ExclaveOS 卷自动隐藏。
- 文件模式打开面板与 Settings › Files 说明文案同步补充 ExclaveCore bundle 与 ExclaveKit 说明。

### 数据与配置兼容

- `RuntimeFile` 新增 `@Default(false) isExclaveKitBinary` 保持既有文档与书签解码兼容；`RuntimeBookmarkScope` 新增 `v1:exclaveKitCache::` 键不影响既有书签。
- DerivedData 新增 `File-<platform>ExclaveKit-<version>-<UUID>` 目录，与现有目录隔离互不干扰。

### 发布

- 新增可选 CI secret `MACHOEXCLAVEKIT_READ_TOKEN`（缺省复用组织读权限 token）；`ArchiveScript.sh` 校验官方归档的 `RuntimeViewerServicePlugin` 携带 `MachOExclaveKit` 符号；不影响公证、沙盒权限或 Sparkle 更新流程。

## 落地步骤

1. **[已完成] 接入 `MachOExclaveKit` 独立 Trait、官方/开源隔离与构建脚本守卫** —— 改动地图第 1、2 行
   - 依赖：`0138-kernelcache-support` 合入 `next`、`MachOKit`/`MachOKitExtensions` 通用修复发版、`MachOExclaveKit` 首版就绪
   - 行为：开源构建（无 trait）不解析 `MachOExclaveKit` 且 `RuntimeExclaveKit.isAvailable == false`；官方构建（带 `--traits MachOExclaveKit`）正常编译且 `isAvailable == true`；`TuistScript.sh check` 通过
   - 验收：在 Ultra 上分别跑无 trait 与 `--traits MachOKernelCache,MachOExclaveKit` 的四包构建及 `OfficialBuildWorkspaceTests` → 退出码均为 0，四个包级 `Package.resolved` 无 `machoexclavekit` 残留
   - 证据：Ultra 无 trait 跑 `RuntimeViewerCore`（`RuntimeExclaveKitTests` 1/1）与 `RuntimeViewerPackages`（`OfficialBuildWorkspaceTests` 10/10）退出码均 0；带 `--traits MachOKernelCache,MachOExclaveKit` 跑四包（Core 1/1、Packages 10/10、CLI 3/3、MCP 3/3）退出码均 0；`TuistScript.sh check` 的工程/target/trait 对比段一致（锁文件待 C1 统一刷新），`bash -n` 退出码 0，包级 `Package.resolved` 零 `machoexclavekit` 残留。

2. **[已完成] 补齐 `.exclaveKitCache` 来源身份、能力边界与 Exclave 平台/DerivedData 支持** —— 改动地图第 3、4、5 行
   - 依赖：步骤 1
   - 行为：10 个 Exclave 平台在 `RuntimeFile.Platform` 有可读名称；`*ExclaveKit` 共享缓存在 `RuntimeDerivedDataSystemIdentity.fileCache(_:)` 返回有效身份；`RuntimeTypeNames.platformName(of:)` 对 Exclave 平台返回 `nil`；`.exclaveKitCache` 在全仓穷举点编译通过
   - 验收：`swift test --traits MachOExclaveKit --filter 'RuntimeDerivedDataSystemIdentityTests|RuntimeBookmarkScopeTests'` → 退出码 0，全通过
   - 证据：Ultra 在 `RuntimeViewerCore` 分别跑 `--traits MachOKernelCache,MachOExclaveKit` 与无 trait 两组测试（覆盖 `RuntimeDerivedDataSystemIdentityTests`、`RuntimeBookmarkScopeTests`、`RuntimeSourceTests`、`FileEngineTests`、`FileEngineCrossReferencesTests`、`InjectionTargetLocationTests`、`RuntimeExclaveKitTests`）→ 退出码均 0，四测试目标共 99 项（11 套件）全部通过。

3. **[已完成] 实现 `RuntimeExclaveKit` 与 `RuntimeFile` 嗅探分流（`AEA1` / `IM4P(excl)` / `BUND`）** —— 改动地图第 6、7 行
   - 依赖：步骤 2
   - 行为：`RuntimeFile(contentsOf:)` 在不解包前提下正确识别 `IM4P(excl)` 与裸 `BUND` 为 `.exclaveCoreBundle`、不误判为 `.kernelCache`；对 `AEA1` 抛 `encryptedExclaveArchive`；开源构建对 `IM4P(excl)` 抛 `exclaveSupportUnavailableInThisBuild`；正确标记 `isExclaveKitBinary`
   - 验收：`swift test --traits MachOExclaveKit --filter ExclaveFileDetectionTests`（及无 trait 跑一遍开源报错用例）→ 退出码 0
   - 证据：Ultra 在 `RuntimeViewerCore` 跑三组配置全过：`--traits MachOKernelCache,MachOExclaveKit`（`ExclaveFileDetectionTests|RuntimeExclaveKitTests|RuntimeKernelCacheTests` 29/29）、仅 `--traits MachOExclaveKit`（15/15）、无 trait 开源配置（19/19），退出码均为 0。

4. **[已完成] `RuntimeFileImageCatalog` 接入 `ExclaveBundle` 两层隔室树与 ExclaveKit 框架依赖配对** —— 改动地图第 8、9 行
   - 依赖：步骤 3
   - 行为：打开 `.exclaveCoreBundle` 产出 `SYSTEM` / `APP` 两层树，叶子 `explicitPath` 准确命中隔室并懒加载 `MachOFile`；打开独立 ExclaveKit 框架自动定位同卷或本机 ExclaveKit 共享缓存；`.exclaveCoreBundle` 依赖缓存菜单为空
   - 验收：`swift test --traits MachOExclaveKit --filter 'ExclaveFileModeTests|FileSettingsTests'`（含合成 `BUND` Type 3/4 夹具与真实解密 ExclaveKit 卷集成用例）→ 退出码 0
   - 证据：Ultra 在 `RuntimeViewerCore` 跑 `--traits MachOKernelCache,MachOExclaveKit`（25/25）与无 trait（16/16）全过；`RuntimeViewerPackages` 双配置跑 `FileSettingsTests|AlwaysIndexEngineTests`（26/26）全过，退出码均 0；同步六份 `Package.resolved` 至 `MachOKit` `0.55.105` / `MachOKitExtensions` `3.10.0` / `MachOExclaveKit` 后 `TuistScript.sh check` 退出码 0。

5. **[已完成] 接入 `RuntimeEngineManager` 按需 **My Mac (ExclaveKit)** 与 AppCore / AppUI** —— 改动地图第 10、11 行
   - 依赖：步骤 4
   - 行为：无本机 ExclaveKit 缓存时不在 `systemRuntimeEngines` 注册；经注入接缝提供可读缓存时登记为 suspended 引擎、位于 **My Mac (Kernel)** 之后，切换唤醒、30 秒闲置后自动停放
   - 验收：`swift test --traits MachOExclaveKit --filter 'ExclaveKitEngineManagementTests|RuntimeFileEngineParkingTests'` → 退出码 0
   - 证据：Ultra 在 `RuntimeViewerPackages` 跑 `--traits MachOKernelCache,MachOExclaveKit` 与无 trait 两组验收（`RuntimeViewerSettingsTests` 26/26、`RuntimeViewerEngineManagementTests` 38/38、`RuntimeViewerAppUITests` 10/10、`RuntimeViewerAppCoreTests` 64/64 含 `ExclaveKitAppCoreTests`、`RuntimeFileEngineParkingTests`、`AppCoreBoundaryTests`、`CrossPlatformSourceGuardTests`）→ 两组均 138/138 全绿、退出码 0。

6. **[已完成] CLI 协议升至 v8 并支持 `--source exclavekit`** —— 改动地图第 12 行
   - 依赖：步骤 5
   - 行为：`SourceSelector` 解析 `exclavekit` / `exclave`；`sources` 在官方构建且可读时列出 `exclavekit`；`detach` 拒绝分离；App 宿主与独立 CLI 均经按需租约查询镜像与接口并在命令结束释放租约
   - 验收：`swift test --traits MachOExclaveKit --filter 'SourceCatalogTests|SourceSelectorTests|CommandExecutorExclaveTests'` → 退出码 0
   - 证据：Ultra 在 `RuntimeViewerCommandLine` 分别跑 `--traits MachOKernelCache,MachOExclaveKit` 与无 trait 两组测试（覆盖 `ProtocolCodingTests`、`SourceCatalogTests`、`SourceCommandTests`、`CommandExecutorExclaveTests`、`SwiftDisassemblerTraitForwardingTests` 等 7 套件共 60 项）与 `RuntimeViewerMCP`（3/3）→ 全部通过、退出码均 0。

7. **[已完成] 同步 Wiki、使用指南与 `AgentPlugins/runtime-viewer`** —— 改动地图第 13 行
   - 依赖：步骤 6
   - 行为：Wiki、Guides、`AgentPlugins/runtime-viewer` 覆盖 **My Mac (ExclaveKit)**、ExclaveCore bundle、`.dmg.aea` 提示与 `--source exclavekit`；插件版本号递升且校验通过
   - 验收：`claude-isolated plugin validate AgentPlugins/runtime-viewer` → 退出码 0（仅允许无 LICENSE 预期警告）
   - 证据：`claude-isolated plugin validate AgentPlugins/runtime-viewer` → 退出码 0（`Validation passed`，版本号 `1.11.0` 一致）；249 条 Wiki 内部链接校验退出码 0（`md_suffix=0, missing=0`）；已同步 5 份 Wiki、4 份指南、`Documentations/README.md` 与 `AGENTS.md`。

C1. **[已完成] 检查点：真实固件端到端与官方/开源双构建验证** —— 依赖：步骤 1–7
   - 验收：在 Ultra 上跑通 ① 开源工作区构建（`RuntimeViewer.xcworkspace`）通过且不含 `MachOExclaveKit`；② 官方构建（`RuntimeViewer-Tuist.xcworkspace` + `TuistScript.sh check`）通过；③ 文件引擎集成测试直接打开真实 iOS 26.6.2 / macOS 27.2 `exclavecore_bundle.t8140.RELEASE.im4p`（`SYSTEM`/`APP` 两层树、`APP/roottask` 与 `APP/sharedcache` 正常列出并打印 Swift 类型）、拒绝真实 `.dmg.aea` 及打开解密后的 ExclaveKit 共享缓存（DerivedData 落盘命中）
   - 证据：① Ultra `xcodebuild -workspace RuntimeViewer.xcworkspace -scheme "RuntimeViewer macOS" -configuration Debug CODE_SIGNING_ALLOWED=NO build` 退出码 0，`RuntimeViewerServicePlugin` 含 `15MachOExclaveKit = 0`；② Ultra `TuistScript.sh check` 退出码 0，官方 `RuntimeViewer-Tuist.xcworkspace` 构建退出码 0，日志含 `-DMachOExclaveKit`，App 内插件含 `15MachOExclaveKit = 718` / `16MachOKernelCache = 257` / `CrossReferenceAnalysis = 338`；③ `ExclaveRealFirmwareIntegrationTests` 3/3 通过（18.59s），iOS 26.6.2 Type 3 与 macOS 27.2 Type 4 两层树及 Swift 接口打印、真实 `.dmg.aea` 拒绝、macOS 27.2 解密 ExclaveKit 共享缓存 DerivedData 持久化与复用命中均绿。

## 实测结果

- **双配置 SwiftPM 单测（`JH's Mac Studio Ultra`）**：
  - `RuntimeViewerCore`：`--traits MachOKernelCache,MachOExclaveKit`（`RuntimeExclaveKitTests`、`ExclaveFileDetectionTests`、`ExclaveFileModeTests`、`RuntimeDerivedDataSystemIdentityTests`、`RuntimeBookmarkScopeTests`、`RuntimeSourceTests`、`FileEngineTests`、`FileEngineCrossReferencesTests`、`InjectionTargetLocationTests`、`RuntimeKernelCacheTests`）及无 trait 开源配置全部通过，退出码 0；opt-in 真实固件集成测试 `ExclaveRealFirmwareIntegrationTests` 3/3 通过（18.59s）。
  - `RuntimeViewerPackages`：`--traits MachOKernelCache,MachOExclaveKit` 与无 trait 开源配置下四测试目标（`RuntimeViewerSettingsTests` 26/26、`RuntimeViewerEngineManagementTests` 38/38、`RuntimeViewerAppUITests` 10/10、`RuntimeViewerAppCoreTests` 64/64，含 `AppCoreBoundaryTests`、`CrossPlatformSourceGuardTests`、`OfficialBuildWorkspaceTests`）共 138/138 全通过，退出码 0。
  - `RuntimeViewerCommandLine` 与 `RuntimeViewerMCP`：`--traits MachOKernelCache,MachOExclaveKit` 与无 trait 开源配置下 CLI 核心/Exclave/协议套件 60/60、MCP 3/3 全通过，退出码 0。
- **双工作区 macOS App 构建（`JH's Mac Studio Ultra`）**：
  - 开源 `RuntimeViewer.xcworkspace`（临时剔除私有包的锁文件快照以避开上游未锁定的 `CocoaCoordinator 0.6.0`）：退出码 0，零私有包，`RuntimeViewerServicePlugin` 含 `15MachOExclaveKit = 0`。
  - 官方 `RuntimeViewer-Tuist.xcworkspace` + `TuistScript.sh check`：双双退出码 0，日志含 `-DMachOExclaveKit`，内嵌 `RuntimeViewerServicePlugin` 含 718 个 `MachOExclaveKit` 符号、257 个 `MachOKernelCache` 符号与 338 个 `CrossReferenceAnalysis` 符号。
- **文档与插件校验**：`claude-isolated plugin validate AgentPlugins/runtime-viewer` 退出码 0（`v1.11.0`）；249 条 Wiki 内部链接校验退出码 0。
- **未做项**：本机（M1 Max）与 Ultra（M3 Ultra）无硬件 Exclaves 卷，本机 **My Mac (ExclaveKit)** 经路径注入与真实解密 ExclaveKit 卷验收，M4+ 真机 Preboot Cryptex 权限留待后续项；未在模拟器或交互式界面中运行。

## 后续项

- **文件模式离线交叉引用与反汇编**：待独立提案为 `RuntimeViewerCrossReferences` 引入 `FullDyldCache` / `AnalyzedMachOFile` 离线模式后，一并为 `.file`、`.driverKitCache`、`.kernelCache` 与 `.exclaveKitCache` 开放。
- **Tightbeam / `brkr_artifact` 详情视图**：待 `MachOExclaveKit` 后续提案解析 Tightbeam 与 broker 协议结构后，在镜像页或独立分组中展示 Exclave IPC 端点与权限拓扑。
- **M4+ 真机实测本机 **My Mac (ExclaveKit)****：本波在 M1 Max / M3 Ultra 上通过路径注入与 IPSW 解密卷完成验收，待在 M4 及更新芯片 Mac 上补充真机 Preboot Cryptex 权限与停放实测记录。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-21 | Created as Draft | 起草 RuntimeViewer 官方构建接入 `MachOExclaveKit` 提案；可选工序：用了带验收、独立方案对比、做小实验。 |
| 2026-12-21 | 范围与隔离决策 | 经用户确认：采用独立默认关闭 trait `MachOExclaveKit`（与 `MachOKernelCache`、`SwiftDisassembler` 解耦）；本波暂不纳入离线交叉引用（留独立提案统一为全文件模式解锁）；本波一并加入 **My Mac (ExclaveKit)** 与 CLI `--source exclavekit`；ExclaveCore 隔室在侧栏按 `SYSTEM` / `APP` 分两层展示。 |
| 2026-12-21 | Accepted | 用户批准提案，待按依赖顺序实现。 |
| 2026-12-21 | 提案入库待开工 | 用户批准提案；因前置 `feature/kernelcache-support` 仍在施工中，先将提案提交并推送至 `next`，待前置合入后再开工实现。 |
| 2026-12-22 | 开始实现 | 前置 `0138-kernelcache-support` 已合入 `next`；经用户批准先发布上游三库（`MachOKit` `0.55.105`、`MachOKitExtensions` `3.10.0`、`MachOExclaveKit` `main`），从 `next` 切出 `feature/exclave-support` 开工；可选工序：用了每步交给 subagent、带验收。 |
| 2026-12-22 | 步骤 1 细节 | `RuntimeExclaveKit.swift` 在步骤 1 先落最小 `isAvailable` 骨架供守卫测试校验；`OfficialBuildWorkspaceTests.unconditionalTraitUses` 放宽条件产品名为通配以覆盖 `MachOExclaveKitTestingSupport`；`ArchiveScript.sh` 新增 `--verify-exclave-kit`（校验 `15MachOExclaveKit` 符号）；因上游 `swift-disassembler` `main` 已先于 `RuntimeViewer` 新增枚举 case，包级 CLI 测试改以 `--traits MachOKernelCache,MachOExclaveKit` 验收（三 trait 联合验收留待工作区锁文件对齐后在 C1 验证）。 |
| 2026-12-22 | 步骤 2 细节 | `RuntimeDerivedDataSystemIdentity.Platform` 通过 `internal init?(_ machOPlatform: MachOKit.Platform)` 委托 `RuntimeFile.Platform.name(of:)` 单源映射全部 5 个 `*ExclaveKit` 平台；`RuntimeDyldSharedCacheSummary` 增加 `internal` 测试构造器接缝，避免单测依赖磁盘共享缓存；`RuntimeTypeNames` 拆出 `internal platformName(for:)` 对全部 10 个 Exclave 平台显式返回 `nil`。 |
| 2026-12-22 | 步骤 3 细节 | `RuntimeExclaveKit` 按真实 `MachOExclaveKit` 签名转发 `ExclaveKitCacheLocation.sharedCacheURL` 与 `ExclaveError.Code`（`.invalidContainer`/`.unexpectedPayloadType`/`.unreadableFile` 放行至后续探测，其余映射为 `RuntimeFileError.unreadableContent`）；`RuntimeFile.isExclaveKitBinary` 沿用同文件手写 `CodingKeys` + `decodeIfPresent ?? false`；开源分支以 64 字节极简头探针区分 `IM4P(excl)`/`BUND` 与 `IM4P(krnl)`，不暴露任何 BUND 解析或 Preboot 路径。 |
| 2026-12-22 | 步骤 4 细节 | `RuntimeImageNode.child(named:explicitPath:)` 增加可选 `explicitPath` 参数保持 `children` 封装一致；`RuntimeFileImageCatalog` 与 `RuntimeDerivedData` 通过惰性闭包接缝注入本机 ExclaveKit 缓存与临时解包目录，并补齐 `RuntimeDerivedDataSystemIdentity.currentExclaveKit(cacheURL:)`；同步更新六份 `Package.resolved` 至 `MachOKit` `0.55.105`、`MachOKitExtensions` `3.10.0` 与 `MachOExclaveKit`，使 `TuistScript.sh check` 全项通过。 |
| 2026-12-22 | 步骤 5 细节 | `RuntimeEngineManager` 对齐既有命名提供 `ExclaveKitCacheLaunching`、`currentExclaveKitCacheRuntimeEngine` 与 `beginExclaveKitCacheDemand()`/`prepareExclaveKitCacheEngine()`；`RuntimeFileDependencyCaches.choices` 增加惰性测试注入参数覆盖 M4+ 菜单与开源隐藏；`DocumentController.openPanelMessage(isKernelCacheAvailable:isExclaveKitAvailable:)` 按双 trait 四象限拼接保持开源文案不变；`RuntimeImageKind` 经测试锁定 ExclaveCore 组节点 `.folder` 与隔室路径 `.image`。 |
| 2026-12-22 | 步骤 6 细节 | `SourceKind` 与 `SourceSelector` 采用小驼峰 `.exclaveKit`（规范输出 `"exclavekit"`，同时解析 `"exclavekit"` / `"exclave"` / `"exclavekitcache"`）；新增 `RuntimeSource.isOnDemandSystemCacheSource` 穷举单一真源；帮助文案按 `(isKernelCacheAvailable, isExclaveKitAvailable)` 四象限拼接；`.exclaveKitCache` 沿用 `.driverKitCache` 语义不强制默认开启 C++。 |
| 2026-12-22 | 步骤 7 细节 | 同步更新 5 份 Wiki（另补齐 `Indexing-and-Derived-Data.md` 保持跨页一致）、4 份使用指南、`Documentations/README.md`、`AGENTS.md` 与 `AgentPlugins/runtime-viewer`（`SKILL.md` 及两份 `plugin.json` 升至 `1.11.0`）；249 条 Wiki 内部链接与 `claude-isolated plugin validate` 均通过。 |
| 2026-12-22 | 检查点 C1 验收 | 真实固件集成测试 `ExclaveRealFirmwareIntegrationTests` 改用 Ultra 现存 IPSW 提取的 iOS 26.6.2（Type 3 `t8140`）、macOS 27.2（Type 4 `t8140`）、真实 `.dmg.aea` 与解密后的 macOS 27.2 ExclaveKit 共享缓存（3/3 通过）；开源工作区因未提交 `Package.resolved` 会拉到上游破坏性 `CocoaCoordinator 0.6.0`，验收时临时写入剔除私有包的锁文件快照构建并通过（0 个私有符号）；官方 Tuist 工作区构建并通过三类符号校验。 |
