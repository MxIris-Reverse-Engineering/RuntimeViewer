# 0138 - 接入 Apple KernelCache 与非 RTTI 内核 C++ 浏览支持

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-21
- **最后更新**: 2026-12-22
- **所属愿景**: 无
- **关联提案**: [0137](0137-driverkit-cache-support.md)（本机 DriverKit dyld shared cache：复用按需拉起、闲置 30 秒停放与 CLI 租约范式）、[0134](0134-cross-references-official-builds-only.md)（私有依赖经默认关闭 SwiftPM trait 隔离在官方构建）、[0069](0069-file-mode.md)（文件模式与 `RuntimeViewerFileService`）、[0103](0103-cplusplus-objects.md)（C++ 对象浏览）、[0107](0107-cplusplus-export.md)（C++ 头文件导出）、[0033](0033-runtime-bookmark-scope.md)（稳定持久化作用域）
- **实现分支 / PR**: `feature/kernelcache-support`
- **配套文档**: [Runtime-Sources.md](../Wiki/Runtime-Sources.md)、[Opening-Files.md](../Wiki/Opening-Files.md)、[Command-Line-Interface.md](../Wiki/Command-Line-Interface.md)、[Browsing-Images-and-Objects.md](../Wiki/Browsing-Images-and-Objects.md)、[Exporting-Interfaces.md](../Wiki/Exporting-Interfaces.md)、[Reading-Interfaces.md](../Wiki/Reading-Interfaces.md)、[Settings-Reference.md](../Wiki/Settings-Reference.md)、[FileMode.md](../Guides/FileMode.md)、[CommandLineInterface.md](../Guides/CommandLineInterface.md)、[LocalDependencies.md](../Guides/LocalDependencies.md)、[TuistDevelopment.md](../Guides/TuistDevelopment.md)、[runtime-viewer-cli SKILL](../../AgentPlugins/runtime-viewer/skills/runtime-viewer-cli/SKILL.md)
- **网页版**: `0138-kernelcache-support.html`

## 摘要

在官方构建中接入私有库 `MachOKernelCache`，让 RuntimeViewer 原生支持浏览 macOS / iOS Apple kernelcache（`IMG4` / `IM4P` / `LZFSE` / `complzss` 与 raw `MH_FILESET`）、独立内核及独立 `.kext`。工具栏来源选择器本机分组新增按需拉起、闲置 30 秒自动停放的 **My Mac (Kernel)**；文件模式支持直接打开任意 kernelcache 与 `.kext`（`.kext` 自动配对本机 Kernel Cache），支持跨 kext 跳转父类、完整继承链与 IOKit 元类/实例大小展示；`runtime-viewer-cli` 同步支持 `--source kernel` 与 C++ 类型查询和导出。开源构建通过默认关闭的独立 `MachOKernelCache` trait 完全隔离私有依赖。

## 动机

1. **上游解析能力已就绪，但 RuntimeViewer 尚无入口**：`MachOKit`、`MachOKitExtensions` 与新建私有库 `MachOKernelCache` 已完成现代 Apple kernelcache 解包、多镜像 `MH_FILESET` 映射与 `-fno-rtti` 内核 C++（IOKit `OSMetaClass` + 虚表 + 非 `OSObject` `__ZTV*`）恢复，在真实 macOS 27 Preboot kernelcache（355 个镜像）上可恢复 3,826 / 3,836 个 IOKit 类（99.74%）与 843 个非 `OSObject` 虚表。目前 RuntimeViewer 既没有本机内核来源入口，文件模式打开压缩 `kernelcache` 或 `MH_FILESET` 也会被 `RuntimeFile(contentsOf:)` 拒绝或按单镜像读取。
2. **现有路径与 C++ 展示逻辑不兼容 kernelcache**：
   - `MH_FILESET` 子镜像以 bundle ID（如 `com.apple.kernel`、`com.apple.iokit.IOSurface`）而非 `/` 开头路径标识；现有 `RuntimeImageNode.path`（`RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeImageNode.swift:33`）会给它们强行补上前导 `/`，导致与目录键失配；`RuntimeObject.imageName`（`Objects/RuntimeObject.swift:168`）、`RuntimeCPlusPlusSection.imageName`（`Sections/CPlusPlus/RuntimeCPlusPlusSection.swift:249`）与 CLI `ImageResolver.baseName(of:)`（`Execution/ImageResolver.swift:99`）调用 `deletingPathExtension`，会把 `com.apple.iokit.IOSurface` 裁成 `com.apple.iokit`、`com.apple.kernel` 裁成 `com.apple`。
   - 无 RTTI 内核不存在 `__ZTI*` 导出符号，现有 `RuntimeEngine.cPlusPlusInterfaceInDefiningImage` 与 `cPlusPlusPrimaryBaseChain`（`Engine/RuntimeEngine.swift:1020-1054`）仅通过 `exportTrie` 查 `__ZTI`，导致点击跨 kext 父类链接与 Inspector Class Hierarchy 断在镜像边界。
   - `CPlusPlusInterfacePrinter`（`Sections/CPlusPlus/CPlusPlusInterfacePrinter.swift:186-205`）把所有类的主偏移一律印成 `typeinfo 0x...` 并对无 `__ZTI` 符号的类附注 "Recovered from run-time type information only"，与 IOKit `OSMetaClass`（元类地址 + `instanceSize`）及纯 vtable 符号类的真实语义不符。
3. **CLI 无法查询内核或 C++ 类型**：`CommandExecutor.objects(in:engine:)`（`RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/Execution/CommandExecutor.swift:612`）固定调用 `engine.objects(in: path)`（`includesCPlusPlusObjects = false`），`TypeKindFilter` 没有 C++ 种类，`ExportCommand` 也不导出 C++。内核镜像几乎全是 C++，不补齐 CLI 对 C++ 的支持则 `--source kernel` 无法实用。
4. **私有库隔离要求**：`MachOKernelCache` 暂时保持私有，不得进入开源工作区 `RuntimeViewer.xcworkspace` 或任何包级 `Package.resolved`，同时应与现有 `SwiftDisassembler` 开关解耦以便未来公开时单独移除。

## 前期调研

- **本机 Preboot KernelCache 位置与只读权限（macOS 27.2 build `26B123`，Apple Silicon）**：
  - `ioreg -p IODeviceTree -n chosen -r -d 1` 直接给出 `apfs-preboot-uuid = "3481D2F3-D083-4AE0-A424-D6699A801E11"`（与 `boot-uuid`、`diskutil info -plist /` 的 `APFSVolumeGroupID` 一致）与 48 字节 `boot-manifest-hash`。
  - 拼接路径 `/System/Volumes/Preboot/3481D2F3-D083-4AE0-A424-D6699A801E11/boot/427E3F614732942AAC3E040EBE346F384FF76EC01BB9CBAAE559C56ABDB44032CA033268AD31971BD6C0DEBB673C4067/System/Library/Caches/com.apple.kernelcaches/kernelcache` 实测权限 `-rw-r--r--`（33,190,532 字节），普通非 root 进程及非沙盒 `RuntimeViewerFileService` 均可直接读取；`/System/Library/Kernels/kernel.release.*` 同样为 `-rwxr-xr-x` 可直接读取。
- **上游依赖现状与前提**：
  - `MachOKit`（分支 `feature/kernelcache-and-non-rtti-cplusplus-classes` `5d5a71c`）：已实现高半区 kernel 地址、PAC 剥离、`MH_FILESET` 子镜像、`pointers(inFileRange:in:)`、按段 `fileoff` 解析 chained fixups 及 O(1) `resolveBind(at:)`。**需先合入 `next` 供 RuntimeViewer 引用**。
  - `MachOKitExtensions`（本地 `main` `7d0de6b`）：已实现高半区与零填充 BSS 符号偏移（排除 `__PAGEZERO`）、`.filesetImage` 缓存键、`FilesetImageLocator`、3.x 增量扩展的 `CPlusPlusClassProviderRegistry` 与 `CPlusPlusClass`（`metadataKind: MetadataKind`、`.ioKitMetaClass` / `.virtualTableSymbol`、`instanceSize: Int?`）。**需推送并发布 `3.9.0` 供 `RuntimeViewerCore` 提升下限**。
  - `MachOKernelCache`（私有仓库 `MxIris-Reverse-Engineering/MachOKernelCache` `main` `3991351`）：提供 `KernelCache`、`KernelCacheContainer`（含原子写盘缓存 `prepareMappedFileURL(for:cacheDirectory:)`）、`IOKitClassIndexStore` 及自动注册桥 `IOKitClassIndexStore.registerWithCPlusPlusClassIndexStore(.shared)`。实测真实 macOS 27 Preboot kernelcache 峰值 RSS 276 MB。
  - 跨镜像基类位置：在 `MachOKernelCache/Sources/MachOKernelCache/Integration/CPlusPlusClassStoreBridge.swift` 与 `MachOKitExtensions` 中，跨 kext 基类（含 `Foo::MetaClass` -> `OSMetaClass`）的 `CPlusPlusClass.Base.location` 已解析为 `.otherImage(installName: "com.apple.kernel")`（或目标 kext bundle ID），无需扫描导出表即可直接定位定义镜像。
- **RuntimeViewer 现有接入点核查**：
  - **DriverKit 范式（[0137](0137-driverkit-cache-support.md)）**：`RuntimeEngineManager` 已有 `driverKitCacheLaunching`、`filesByEngineID`、`suspendedFileEngineIDs`、`inFlightFileReadGenerationsByEngineID`、活跃 CLI 租约与 `RuntimeFileEngineParking`（30 秒闲置停放）；`RuntimeSource` 全仓穷举点共 15 处（含 `SourceCatalog`、`EngineManagerSourceResolver` 等）。
  - **官方/开源 trait 范式（[0134](0134-cross-references-official-builds-only.md)）**：`RuntimeViewerCore` 声明默认关闭 trait，`RuntimeViewerPackages` / `RuntimeViewerMCP` / `RuntimeViewerCommandLine` 转发，`RuntimeViewerOfficialBuild` 与 `Tuist/Package.swift` 打开；`OfficialBuildWorkspaceTests`（`RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/OfficialBuildWorkspaceTests.swift`）校验四个工作区、清单与锁文件；`RunScript.sh`、`UpdatePackagesScript.sh`、`ArchiveScript.sh` 与 `.github/workflows/release.yml` 负责读权限检查、归档校验与 CI token 注入。
  - **Tuist 静态框架与 C 构造器风险**：`Tuist/ProjectDescriptionHelpers/SymbolLanguageRegistration.swift` 记录了 Tuist 将包编译为静态 framework 时会裁掉无符号引用的 `__attribute__((constructor))` 目标。因此除保留 `MachOKernelCacheAutoRegistration` 外，在 `RuntimeViewerCore` 侧打开 kernelcache / kext 时显式调用一次幂等的 `IOKitClassIndexStore.registerWithCPlusPlusClassIndexStore(.shared)`，可彻底免疫静态链接裁剪。
  - **`.kext` 与普通 macOS 二进制的区分**：独立 `.kext` 的 `LC_BUILD_VERSION` 平台同样是 `macOS`，仅靠 `RuntimeFile.Platform.name` 无法区分于普通 macOS 应用/动态库，必须记录其是否为内核扩展（Mach-O `fileType == .kextBundle` 或 `.kext` bundle）。
  - **C++ 在应用层的现状**：Sidebar、Image Page、Jump Bar 与 App 导出均已传 `includesCPlusPlusObjects: true`；`RuntimeEngine._hierarchy(for:)` 与 `_relationships(for:)` 已处理 `.cPlusPlus`；`_memberAddresses(for:)` 目前对 `.cPlusPlus` 返回空数组；CLI 的 `CommandExecutor` 固定使用 `includesCPlusPlusObjects: false`；`RuntimeImageKind` 已有 Xcode 风格的 `.kernelExtension` 图标（`CustomSymbol.kernelExtension`）。

## 提议方案

### 1. 私有依赖与独立 `MachOKernelCache` Trait 隔离

- 在 `RuntimeViewerCore/Package.swift` 新增默认关闭的 trait `MachOKernelCache`，仅在该 trait 启用时令 `RuntimeViewerCore` 链接私有包 `MachOKernelCache`（遵循 `branch: "main"` 直至首个 tag，支持 `USING_LOCAL_DEPENDENCIES=1` 本地路径回退）。
- `RuntimeViewerPackages`、`RuntimeViewerMCP`、`RuntimeViewerCommandLine` 同步声明并向 `RuntimeViewerCore` 转发 `MachOKernelCache` trait；四个包级 `Package.resolved` 均不得锁定 `machokernelcache`。
- `RuntimeViewerOfficialBuild/Package.swift` 与 `Tuist/Package.swift` 在打开 `SwiftDisassembler` 的同时打开 `MachOKernelCache`；开源工作区 `RuntimeViewer.xcworkspace` 不包含 `RuntimeViewerOfficialBuild` 也不触及该 trait。
- `RuntimeViewer-Local.xcworkspace` 新增 `../MachOKernelCache`；`Tuist.swift` 的 `sourceDependencyTargetNames` 与 `TuistScript.sh` 的 `SOURCE_DEPENDENCIES` 纳入 `MachOKernelCache`（及其自动注册目标）。
- 同步更新 `RunScript.sh`、`UpdatePackagesScript.sh`（检查私有包读权限并在无权限时回退/报错）、`ArchiveScript.sh`（校验官方归档的 `RuntimeViewerServicePlugin` 携带 `MachOKernelCache` 代码）、`.github/workflows/release.yml`（注入 `MachOKernelCache` git `insteadOf` token，优先读 `MACHOKERNELCACHE_READ_TOKEN`，缺省复用组织读权限 token）与 `OfficialBuildWorkspaceTests`（对 `MachOKernelCache` 施加与 `SwiftDisassembler` 同等的守卫测试）。
- 暴露 `RuntimeKernelCache.isAvailable: Bool`（类似 `RuntimeCrossReferences.isAvailable`）：开源构建为 `false`，彻底隐藏本机 **My Mac (Kernel)** 入口、Dependency Cache 菜单项、设置与打开面板中的 Kernel Cache 说明、CLI `--source` 帮助说明及文件模式对 kernelcache 的识别（压缩容器返回 `unsupportedContent`，裸 `MH_FILESET` 按既有单 Mach-O 路径处理且永不识别为 `.kernelCache`）。

### 2. 本机 KernelCache 定位、解压缓存与 `RuntimeFile` 扩展

- 在私有库 `MachOKernelCache` 中收口本机定位与轻量探测（不在公开 `RuntimeViewer` 源码中暴露 Preboot / `IORegistry` / `IMG4` / `LZFSE` / `complzss` 解析细节）：
  - `KernelCache.hostMainFileURL()` 在 macOS 下优先经 `IORegistry`（`IODeviceTree:/chosen` 的 `apfs-preboot-uuid` / `boot-uuid` + `boot-manifest-hash`）推导活动 Preboot `kernelcache` 并进程级缓存，缺失时以受限两级目录扫描回退，提供纯函数可测试重载；
  - `KernelCacheContainer.isKernelCacheFile(at:)` 仅查头字节与 ASN.1 元数据识别 `MH_FILESET` 及压缩 kernelcache 容器（不解压载荷，且不对普通 Mach-O 或 `.kext` 误报）。
- 在 `RuntimeViewerCore/Images/` 新增薄包装 `RuntimeKernelCache`（全量经 `#if MachOKernelCache` 转发至私有库）：
  - `mainFileURL()` 在 `#if MachOKernelCache` 下转发至 `KernelCache.hostMainFileURL()`，开源构建直接返回 `nil`；
  - `unpackedCacheDirectoryURL()` 将解压后的 raw Mach-O 缓存放到 App 的 `~/Library/Caches/<bundle id>/KernelCache/`（找不到 App 包时回退临时目录 `MachOKernelCache`），由 `KernelCacheContainer.prepareMappedFileURL(for:cacheDirectory:)` 复用与原子替换；
  - `cachedHost()` 按需懒打开并共享本机 `KernelCache` 实例（绝不在 App 启动时访问）；
  - `registerClassProviderIfAvailable()` 在 `#if MachOKernelCache` 下调用 `IOKitClassIndexStore.registerWithCPlusPlusClassIndexStore(.shared)`，确保静态链接下 provider 必定生效。
- 扩展 `RuntimeFile`：
  - `RuntimeFile.Content` 新增 `case kernelCache`；`RuntimeFile.DependencyCache` 新增 `case systemKernelCache`；`RuntimeFile` 新增 `@Default(false) public let isKernelExtension: Bool`（对 `MH_KEXT_BUNDLE` 单文件、`.kext` bundle 或主程序为 `MH_KEXT_BUNDLE` 的 bundle 为 `true`）。
  - `RuntimeFile(contentsOf:)` 仅在 `#if MachOKernelCache` 下调用 `KernelCacheContainer.isKernelCacheFile(at:)` 轻量识别 kernelcache 并返回 `.kernelCache`（**不在 `init(contentsOf:)` 解压整个文件**；加密或损坏载荷在打开时转为 `RuntimeFileError.unreadableContent` 保留清晰错误信息）；开源构建不执行该探测，对压缩容器返回 `unsupportedContent`，对裸 `MH_FILESET` 按既有单 Mach-O 路径读取且绝不归为 `.kernelCache`。
  - 文件打开面板提示语（`DocumentController`）与 `FileSettingsView` 底部说明按 `RuntimeKernelCache.isAvailable` 条件拼接 Kernel Cache 文案，开源构建保持原状。

### 3. Bundle ID 路径规范、镜像目录与 `.kext` 自动配对

- **修复非文件系统 `imagePath` 的三处假设**：
  - `RuntimeImageNode` 新增可选编码字段 `explicitPath`（JSON 键 `imagePath`，仅对非 `/` 路径写出，现有文件系统节点编码 100% 不变），`node.path` 优先返回 `explicitPath`，使 `com.apple.kernel`、`com.apple.iokit.IOSurface` 的 `node.path`、`node.name`、`node.displayedPath` 与 `KernelCache` 的 `bundleIdentifier` 完全一致，不再多出前导 `/`。
  - 新增 `String.runtimeImageDisplayName`（含 `/` 路径照旧 `lastPathComponent.deletingPathExtension`；无 `/` 路径仅裁已知二进制后缀 `.dylib`/`.so`/`.a`/`.o`，保留完整 bundle ID），统一替换 `RuntimeObject.imageName`、`RuntimeCPlusPlusSection.imageName` 与 CLI `ImageResolver.baseName(of:)`。
  - `RuntimeImageKind` 对无 `/` 的 kernel bundle ID（如含多个 `.` 的反向 DNS 名称，排除 `com.apple.kernel`）返回 `.kernelExtension`，让侧栏 kext 行呈现 Xcode kext 图标；`com.apple.kernel` 当时保持 `.image` 图标，2026-12-22 起是单独的 `.kernel`，画系统的 `atom`（见 `0090-image-kind-icons` 的决策日志）。
- **`RuntimeFileImageCatalog` 接入 `KernelCache`**：
  - 当 `file.content == .kernelCache`：确保注册 IOKit C++ provider；打开 `KernelCache`（本机 host 文件复用 `RuntimeKernelCache.cachedHost()`）；以 `com.apple.kernel` 置顶、其余 bundle ID 按字母序构建单层镜像列表与 `RuntimeImageNode` 树；`machO(forImagePath:)` 经 `KernelCache.image(forBundleIdentifier:)` 懒加载。
  - 当 `file.content != .kernelCache` 且 `file.dependencyCache == .systemKernelCache`（如独立 `.kext` 自动配对或文件夹手动选择）：同样打开本机 `KernelCache`，在侧栏追加 `"Kernel Cache"` 分组供跨镜像跳转与基类查阅；同时在加载普通 `.machO` / `.bundle` / `.folder` 时若存在 `MachOKernelCache` 也确保注册 provider，让独立内核 `/System/Library/Kernels/kernel.release.*` 与独立 `.kext` 自动恢复 IOKit 类与虚表。
- **`Settings.File` 与 `RuntimeFileDependencyCaches`**：
  - macOS 且 `RuntimeKernelCache.isAvailable` 且本机存在可读 kernelcache 时，`Settings.File.defaultDependencyCache(for:)` 对 `file.isKernelExtension == true` 自动返回 `.systemKernelCache`（优先于普通 macOS `.systemDyldSharedCache`）；
  - `Settings.File.canPairWithThisDevicesKernelCache(_:)` 对独立 `.kext` 与 `.folder` 返回 `true`，`RuntimeFileDependencyCaches.choices(for:)` 在菜单中提供 `"This Mac's Kernel Cache"`；对 `.kernelCache` 本身返回 `[]`；
  - `FileSettingsView` 底部说明同步更新。

### 4. 无 RTTI 跨 kext C++ 跳转、继承链、子类聚合与 IOKit 伪头文件打印

- **跨镜像基类直达**：
  - `RuntimeCPlusPlusBaseReference` 增加 `installName: String?`，`RuntimeCPlusPlusSection` 从 `CPlusPlusClass.Base.location`（`.otherImage(let installName)`) 提取并缓存 `baseInstallNamesByName`。
  - `RuntimeEngine.cPlusPlusInterfaceInDefiningImage(of:options:)` 与 `cPlusPlusPrimaryBaseChain(of:)` 优先按 `installName` 直接定位 `cPlusPlusSectionFactory.section(for: installName)`；当 `installName == nil`（如独立 `.kext` 的未解析外部父类名）时，先走既有 `__ZTI` 导出表查找，再走 `catalog.image(definingCPlusPlusClassNamed:)` 兜底（在挂接的 kernelcache 中优先查 `com.apple.kernel`，再按需在匹配镜像的 IOKit 索引中查找），从而实现跨 kext 点父类跳转与完整的 Inspector / CLI 继承链。
- **跨已加载镜像的 C++ 直接子类聚合**：
  - `RuntimeEngine._relationships(for:)` 对 `.cPlusPlus(.class)` 除查询当前镜像的 `derivedClasses(of:)` 外，同时扫描 `cPlusPlusSectionFactory` 中所有已建缓存的其它镜像 section，汇集以 `object.name` 为直接基类的子类（零额外镜像扫描开销）。
- **伪头文件打印适配 `metadataKind` 与 `instanceSize`**：
  - `CPlusPlusInterfacePrinter.ClassDeclaration` 新增 `metadataKind`（Itanium RTTI / IOKit MetaClass / VTable Symbol）与 `instanceSize: Int?`：
    - `.itaniumRTTI`：完全保持既有输出；
    - `.ioKitMetaClass`：头部注释显示 `metaclass 0x...`、`size 0x...`（非 `nil` 时）、`vtable 0x...`；省略 Itanium RTTI 的 `typeinfo` 提示，注明为 IOKit `OSMetaClass` 恢复；
    - `.virtualTableSymbol`：头部注释仅显示 `vtable 0x...`，注明从虚表符号恢复。
- **C++ 成员地址查询**：
  - `RuntimeCPlusPlusSection` 实现 `memberAddresses(for:memberName:)`（汇总本镜像虚表槽位实现地址与符号表成员地址），`RuntimeEngine._memberAddresses(for:memberName:)` 接入 `.cPlusPlus` 分支，供 CLI `members` 命令使用。

### 5. 内置来源 `RuntimeSource.kernelCache`、按需停放与 UI 接入

- `RuntimeSource` 新增 `case kernelCache`：显示名 `"My Mac (Kernel)"`，`identifier` 为 `"kernelCache"`，`remoteRole` 为 `nil`，`isMirrorableToPeers` 为 `false`。
- `RuntimeBookmarkScope.Identity` 与 `Kind` 新增 `case kernelCache`（持久化键 `v1:kernelCache::`）。
- 能力边界：不参与 `RuntimeSharedCacheOwners` 借用，不可注入，禁用 Load Frameworks，不支持交叉引用，`preparesImagesForSearch` 设为 `false`（本次不构建空 Find 语料），支持 C++ 浏览、跨 kext 跳转、Inspector 继承链/子类、书签、导出与 Always Index。
- **`RuntimeEngineManager` 泛化按需系统文件引擎**：
  - 将 0137 为 `.driverKitCache` 建立的按需唤醒、活跃租约、并发去重、断连自愈、进程内懒加载与 `RuntimeFileEngineParking` 停放通道泛化为按 `RuntimeSource`（`isOnDemandSystemCache` 覆盖 `.driverKitCache` 与 `.kernelCache`）管理，消除两套并行状态机重复。
  - 新增 `KernelCacheLaunching` 测试接缝，在 `launchSystemRuntimeEngines()` 中仅当 `RuntimeKernelCache.isAvailable` 且定位到本机 kernelcache 时以 suspended 状态登记进 `systemRuntimeEngines`，启动零进程、零内存。
  - 本机分组顺序固定：**My Mac** → **My Mac (Mac Catalyst)** → **My Mac (DriverKit)** → **My Mac (Kernel)**。
- **AppCore / AppUI**：
  - `MainViewModel` 切换至未唤醒的 **My Mac (Kernel)** 时走 `beginResumingFileEngine(engine)` 并禁用 Load Frameworks；`ContentPlaceholderViewModel` 展示 `Reading "My Mac (Kernel)"…`；
  - `RuntimeEngineIconProvider` 为 `.kernelCache` 提供 `.machine` 本机设备图标，`RuntimeEngineSymbol` 提供 `localDeviceSymbol`；
  - `RuntimeFileEngineParking` 在所有窗口与 CLI 活跃租约离开 30 秒后退出 File Service 进程、归还约 276 MB 内存。

### 6. 命令行工具 `runtime-viewer-cli` 支持 `--source kernel` 与 C++ 类型

- `CommandLineProtocol.version` 从 `6` 升至 `7`。
- `SourceKind` 新增 `.kernel`，`SourceSelector` 新增 `.kernel`（解析 `"kernel"` / `"kernelcache"`，规范输出 `"kernel"`）；`sources` 在官方构建且本机可读时列出 `kernel`；`detach` 拒绝分离 `.kernel`；App 宿主与独立 CLI 均走统一按需租约（`beginUsing`/`endUsing`）。
- **C++ 类型支持（惠及 `kernel`、DriverKit 与常规来源）**：
  - `TypeKindFilter` 新增 `cpp-class`、`cpp-class-template`、`cpp-namespace`。
  - `types`、`search`、`load` 增加 `--include-cpp` 开关（线协议字段默认 `false` 保持兼容）：当 `--source kernel`、或传了 `--include-cpp`、或 `--kind` 含任一 `cpp-*` 时向引擎传 `includesCPlusPlusObjects: true`。
  - `interface`、`hierarchy`、`relationships`、`members` 在指定镜像或已加载镜像中若常规 ObjC/Swift 未命中该类名，自动以 `includesCPlusPlusObjects: true` 查找（`--source kernel` 直接带 `includesCPlusPlusObjects: true`）。
  - `export` 新增 `--cpp <single|directory>`（`--source kernel` 默认启用导出 C++，`ExportResult` 新增 `cPlusPlusCount: Int`），输出 `.hpp` 头文件。
  - `ImageResolver.match` 优先精确匹配完整 `imagePath`（解决 `com.apple.kernel` / `com.apple.iokit.IOSurface` 精确指定），再回退 `baseName` 与子串匹配。
  - 同步更新 `AgentPlugins/runtime-viewer`（`SKILL.md` 及两份 `plugin.json` 版本升至 `1.10.0`）。

### 7. 未询问自定的假设

- 本机系统来源显示名定为 **My Mac (Kernel)**，侧栏根节点名定为 `Kernel Cache`，CLI 选择器定为 `--source kernel`（别名 `kernelcache`）。
- 侧栏 `Kernel Cache` 节点下按单层列出所有 bundle ID，将 `com.apple.kernel` 置顶、其余按字母序排列（不按 `.` 拆多层目录，避免 `com` → `apple` → `driver` 冗余展开）。
- 独立 `.kext` 经 File › Open… 手动打开时配对本机 Kernel Cache；手动打开本机 Preboot `kernelcache` 文件时不拦截重定向到系统来源，维持文件模式语义正交（与 0137 一致）。
- `.kernelCache` 的 `preparesImagesForSearch` 设为 `false`，且暂不为 kernelcache 写 Find 派生数据，待后续独立提案把 C++ 纳入 Find 语料后再一并开启。

### 非目标

- **Find 全文搜索、Open Quickly 与 MCP 的 C++ 支持**：涉及 Find 语料快照格式、成员定位器与大量后台索引策略改动，留给后续独立提案（参见 `Evolutions/README.md` 既有后续项）。
- **KernelCache 离线交叉引用与反汇编**：`CrossReferenceSession` 目前只扫进程内 `MachOImage`，待文件模式整体支持离线交叉引用后一并开放。
- **跨 Mac 镜像分享 `.kernelCache`**：受 `RuntimeSource.isMirrorableToPeers` 线协议兼容规则约束，新 case 不发送给旧版对端。
- **解密带 `KBAG` 加密载荷的旧 iOS kernelcache**：需要外部 GID/AES 密钥，遇到加密载荷时直接返回明确错误。
- **iOS / iPadOS / visionOS 内置系统内核来源**：设备沙盒无法读取系统 Preboot kernelcache，内置来源限定在 macOS，iOS 家族仅保持文件模式兼容与编译通过。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| 上游 `MachOKit` (`next`) & `MachOKitExtensions` (`3.9.0`) | 外部前提 | 合入 kernelcache / fileset / `CPlusPlusClassProviderRegistry` 改动并发版 | 为 RuntimeViewer 提供稳定上游基线 | 1 |
| `RuntimeViewerCore/Package.swift` | 修改 | 新增默认关闭 `MachOKernelCache` trait 与条件依赖 `MachOKernelCache`（待上游 `MachOKitExtensions 3.9.0` 发版后再同步升开源下限） | 开源构建不解析私有包且兼容已发布的 `3.8.0`，官方构建按 trait 接入 | 1 |
| `RuntimeViewerPackages/Package.swift`、`RuntimeViewerMCP/Package.swift`、`RuntimeViewerCommandLine/Package.swift` | 修改 | 声明并向 `RuntimeViewerCore` 转发 `MachOKernelCache` trait | 让各包 `swift test --traits MachOKernelCache` 与官方构建一致 | 1 |
| `RuntimeViewerOfficialBuild/Package.swift`、`RuntimeViewer-Local.xcworkspace/contents.xcworkspacedata` | 修改 | 官方开关包打开 `MachOKernelCache`；Local workspace 加入 `../MachOKernelCache` | 官方原生工作区与本地联调工作区自动启用 | 1 |
| `Tuist/Package.swift`、`Tuist.swift`、`TuistScript.sh` | 修改 | Tuist 开启 `MachOKernelCache` trait；将 `MachOKernelCache`、`MachOKernelCacheAutoRegistration` 与 `MachOKernelCacheTestingSupport` 纳入源码依赖表 | 保持 Tuist 开发工作区与原生官方构建一致且通过 `TuistScript.sh check` | 1 |
| `RunScript.sh`、`UpdatePackagesScript.sh`、`ArchiveScript.sh`、`.github/workflows/release.yml`、`RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/OfficialBuildWorkspaceTests.swift` | 修改 | 扩展私有包权限检查、官方归档符号校验、CI token 配置与官方/开源工作区单元测试守卫 | 确保无权限自动回退、发版归档不漏内核能力、开源工作区永不污染 | 1 |
| `RuntimeViewerCore/Sources/RuntimeViewerCommunication/RuntimeSource.swift`、`RuntimeCommunicator.swift` | 修改 | 新增 `RuntimeSource.kernelCache`（`"My Mac (Kernel)"`、`isMirrorableToPeers = false`）；`connect` 走 `.xpcService` 凭证 | 为本机内核缓存提供稳定、不可镜像的系统来源身份 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Bookmarks/RuntimeBookmarkScope.swift` | 修改 | `Identity` 与 `Kind` 新增 `kernelCache`（`v1:kernelCache::`） | 书签、侧栏展开与 Always Index 跨系统版本稳定 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/RuntimeEngine.swift`、`RuntimeEngine+ImagePathCanonicalization.swift`、`ImageLoadDiagnosis/RuntimeEngine+ImageLoadDiagnosis.swift`、`Search/RuntimeEngine+SearchPreparation.swift`、`RuntimeViewerInjection/RuntimeEngine+Injection.swift`、`RuntimeViewerCrossReferences/RuntimeEngine+CrossReferences.swift` | 修改 | 补全 `.kernelCache` 穷举分支（跨进程转发、不可注入、不支持交叉引用、关闭搜索准备与加载诊断） | 保持来源能力边界一致且编译穷举 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeImageNode.swift`、`Extensions/String+PathComponents.swift`、`Objects/RuntimeObject.swift` | 修改 | `RuntimeImageNode` 支持非 `/` `explicitPath`（可选 `imagePath` 编码键）；新增 `String.runtimeImageDisplayName` 并用于 `RuntimeObject.imageName` | 修复 bundle ID 补前导 `/` 与 `.IOSurface` 被当扩展名裁掉两类缺陷 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeKernelCache.swift` | 新增 | `#if MachOKernelCache` 薄转发层：`isAvailable`、`mainFileURL()`（转发 `KernelCache.hostMainFileURL()`）、`unpackedCacheDirectoryURL()`、`cachedHost()`、`runtimeFile()`、`registerClassProviderIfAvailable()` | 所有宿主定位与容器探测留在私有库，公开仓库零实现细节暴露 | 3 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/File/RuntimeFile.swift`、`RuntimeFileError.swift`、`DerivedDataStorage/RuntimeDerivedData.swift` | 修改 | `Content` 新增 `.kernelCache`、`DependencyCache` 新增 `.systemKernelCache`、新增 `isKernelExtension`、`init(contentsOf:)` 在 `#if MachOKernelCache` 下调用 `KernelCacheContainer.isKernelCacheFile(at:)` 轻识别；`RuntimeFileError` 新增 `unreadableContent`（转换加密/损坏内核容器错误）并中性化 `dependencyCacheUnavailable` 文案；DerivedData 对 kernelcache 返回 `nil` | 让官方文件模式原生识别 kernelcache 与 `.kext`、清晰呈现加密/损坏错误且开源构建零暴露 | 3 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeImageCatalog.swift`、`RuntimeFileImageCatalog.swift`、`Sections/ObjC/RuntimeObjCSection.swift` | 修改 | `RuntimeFileImageCatalog` 接入 `KernelCache`（含 `.kernelCache` 主文件与 `.systemKernelCache` 依赖分组）；协议新增带默认实现的 `image(definingCPlusPlusClassNamed:)` 兜底；`RuntimeObjCSection` 对无 `__objc_*` section 的镜像跳过 `objcIndexer.prepare()` | 懒加载 355 个 kext 镜像、支持独立 `.kext` 跨镜像查父类，并避免内核高位虚拟地址触发上游 `ObjCExportIndex` 溢出陷阱 | 3 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/CPlusPlus/RuntimeCPlusPlusBaseReference.swift`、`RuntimeCPlusPlusExternalDerivedClass.swift`、`RuntimeCPlusPlusSectioning.swift`、`RuntimeCPlusPlusSection.swift`、`RuntimeCPlusPlusSectionFactory.swift`、`RuntimeCPlusPlusSectionProviding.swift`、`CPlusPlusInterfacePrinter.swift`、`Engine/RuntimeEngine.swift` | 修改 / 新增 | 基类引用携带 `installName`；跨 kext 跳转与 `cPlusPlusPrimaryBaseChain` 优先按 `installName` 定位；`_relationships` 仅对 `.cPlusPlus(.class)` 跨已缓存 C++ section 按 `.otherImage` 聚合子类；打印机适配 `.ioKitMetaClass`（`metaclass` + `size`）与 `.virtualTableSymbol`；实现 C++ `memberAddresses` | 打通无 RTTI 内核跨 kext 跳转、完整继承链、精确子类查询、正确伪头文件与成员地址 | 4 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettings/Settings+File.swift`、`Settings+IndexingEngineReference.swift`、`RuntimeViewerSettingsUI/Components/FileSettingsView.swift` | 修改 | `defaultDependencyCache(for:)` 对 `isKernelExtension` 自动配对 `.systemKernelCache`；新增 `canPairWithThisDevicesKernelCache(_:)`；Always Index 补齐 `.kernelCache`；更新设置页说明 | 实现 `.kext` 零配置配对本机 Kernel Cache | 5 |
| `RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/RuntimeEngineManager.swift`、`RuntimeEngineManager+PlatformServices.swift` | 修改 | 泛化按需系统文件引擎状态机（共享 DriverKit 与 KernelCache 的唤醒、租约、并发去重、自愈、停放与进程内加载）；新增 `KernelCacheLaunching`；固定本机顺序（Mac → Catalyst → DriverKit → Kernel） | 复用经验证的按需停放与并发租约机制，启动零内存 | 6 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Main/MainViewModel.swift`、`Content/ContentPlaceholderViewModel.swift`、`Engine/RuntimeFileDependencyCaches.swift`、`Engine/RuntimeFileOpener.swift`、`Engine/RuntimeFileEngineParking.swift`、`Sidebar/Root/SidebarRootViewModel.swift`、`BackgroundWork/Indexing/RuntimeEngine+ImageIndexing.swift`、`RuntimeImage/RuntimeImageKind.swift` | 修改 | 切源唤醒、禁用 Load Frameworks、`Reading "My Mac (Kernel)"…` 占位、Dependency Cache 增加 `"This Mac's Kernel Cache"`、30 秒停放订阅统一按需活动流、kext bundle ID 显示 `.kernelExtension` 图标 | 完成 AppCore 交互与停放闭环 | 7 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/Engine/RuntimeEngineIconProvider.swift`、`Engine/RuntimeEngineSymbol.swift`、`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/App/DocumentController.swift` | 修改 | `.kernelCache` 复用本机设备图标；打开面板提示语加入 kernelcache | 保持工具栏来源图标与打开体验一致 | 7 |
| `RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/Protocol/WireMessage.swift`、`Model/{Command,CommandResult,SourceSelector}.swift`、`Execution/{SourceCatalog,EngineManagerSourceResolver,CommandExecutor,ImageResolver,TypeKindFilter+RuntimeObjectKind}.swift`、`CommandLine/{GlobalOptions,Subcommands}.swift`、`Rendering/TextRenderer.swift` | 修改 | 协议升至 v7；`SourceKind`/`SourceSelector` 新增 `kernel`；`TypeKindFilter` 新增 3 个 C++ 种类；`types`/`search`/`load` 支持 `--include-cpp`（`kernel` 自动开启）；`interface`/`hierarchy`/`relationships`/`members` 自动回退查 C++；`export` 支持 `--cpp` 与 `cPlusPlusCount`；`ImageResolver` 精确匹配 bundle ID 且扁平表对 C++ 使用限定名 | 让 CLI 在 `--source kernel` 与其他来源上完整查询并导出 C++ / IOKit 类型 | 8 |
| `Documentations/Wiki/{Runtime-Sources,Opening-Files,Command-Line-Interface}.md`、`Documentations/Guides/{FileMode,CommandLineInterface}.md`、`AgentPlugins/runtime-viewer/{skills/runtime-viewer-cli/SKILL.md,.claude-plugin/plugin.json,.codex-plugin/plugin.json}` | 修改 | 补充 **My Mac (Kernel)**、kernelcache / `.kext` 文件模式、`--source kernel`、CLI C++ 选项与协议 v7；插件版本升至 `1.10.0` | 文档、用户手册与 agent 插件同批同步 | 9 |
| 单元测试与集成测试（`OfficialBuildWorkspaceTests`、`RuntimeKernelCacheTests`、`RuntimeImageNodeTests`、`CPlusPlusInterfacePrinterTests`、`FileEngineTests`、`FileSettingsTests`、`KernelCacheEngineManagementTests`、`RuntimeFileEngineParkingTests`、`SourceCatalogTests`、`CommandExecutorCPlusPlusTests` 等） | 新增 / 修改 | 覆盖 trait 隔离、IORegistry 定位、真实 Preboot kernelcache / 独立 kernel / `.kext` 读取、跨 kext 跳转与继承链、按需停放与 CLI C++ 命令 | 逐项锁定行为与防回归 | 1–8 |

## 架构图

### 1. 模块依赖与官方/开源隔离

```text
Open-Source Workspace (RuntimeViewer.xcworkspace)
  RuntimeViewerCore  [traits: default]
    └─ MachOKernelCache trait = OFF  ──▶ MachOKernelCache NOT resolved
       └─ RuntimeKernelCache.isAvailable == false

Official Workspaces (-Debug / -Distribution / -Local / -Tuist)
  RuntimeViewerOfficialBuild / Tuist/Package.swift
    └─ enables traits: ["SwiftDisassembler", +"MachOKernelCache"]
         │
         ▼
  RuntimeViewerCore
    ├─ [+] MachOKernelCache (private, conditional on trait)
    │    ├─ KernelCache / KernelCacheContainer (IMG4/IM4P/LZFSE/LZSS)
    │    └─ IOKitClassIndexStore ──▶ CPlusPlusClassProviderRegistry
    ├─ [+] RuntimeKernelCache (IORegistry host locator + unpacked cache dir)
    ├─ [~] RuntimeFile (+ .kernelCache, + .systemKernelCache, + isKernelExtension)
    ├─ [~] RuntimeImageNode (+ optional explicitPath for bundle IDs)
    ├─ [~] RuntimeFileImageCatalog (+ KernelCache fileset & .kext pairing)
    └─ [~] RuntimeCPlusPlusSection / CPlusPlusInterfacePrinter
         ├─ cross-kext lookup via Base.location (.otherImage(installName))
         ├─ metadataKind (.ioKitMetaClass -> metaclass + size, .virtualTableSymbol)
         └─ memberAddresses(for:) for C++
         │
         ▼
  RuntimeViewerPackages
    ├─ [~] Settings.File (.kext -> .systemKernelCache)
    ├─ [~] RuntimeEngineManager (generalized on-demand cache lifecycle: DriverKit + Kernel)
    └─ [~] AppCore / AppUI (My Mac (Kernel), 30s parking, kext icon)
         │
         ▼
  RuntimeViewerCommandLine (Protocol v7)
    ├─ [~] SourceSelector / SourceKind (+ .kernel)
    ├─ [~] TypeKindFilter (+ cpp-class, cpp-class-template, cpp-namespace)
    └─ [~] CommandExecutor (+ --include-cpp, auto C++ on kernel, --cpp export)
```

### 2. 按需拉起、跨 kext 解析与三路径数据流

```text
Path A — Toolbar "My Mac (Kernel)" (macOS Official Build)
  App Launch -> systemRuntimeEngines: [.local, .macCatalyst?, .driverKitCache, +.kernelCache (suspended)]
  User switches to "My Mac (Kernel)"
    └─ MainViewModel -> manager.beginResumingFileEngine(engine)
         └─ RuntimeViewerFileService.xpc (oneshot instance)
              ├─ KernelCache(url: Preboot kernelcache, cacheDirectory: ~/Library/Caches/.../KernelCache)
              ├─ IOKitClassIndexStore.registerWithCPlusPlusClassIndexStore(.shared)
              └─ RuntimeFileImageCatalog -> 355 bundle IDs ("com.apple.kernel" first)
  User opens IOSurfaceRoot -> clicks base "IOService"
    └─ RuntimeCPlusPlusSection.definingImagePath(ofBaseNamed: "IOService") == "com.apple.kernel"
         └─ cPlusPlusSectionFactory.section(for: "com.apple.kernel") -> prints IOService + full hierarchy
  All windows & CLI leases idle 30s -> RuntimeFileEngineParking -> XPC exits (frees ~276 MB)

Path B — File Mode opens external kernelcache / standalone kernel / .kext
  RuntimeFile(contentsOf: url) [header-only inspection, no decompression]
    ├─ IMG4 / IM4P / LZFSE / LZSS / MH_FILESET -> .kernelCache -> File Service unpacks & maps
    └─ MH_KEXT_BUNDLE / .kext -> isKernelExtension = true
         └─ Settings.File.defaultDependencyCache -> .systemKernelCache
              └─ RuntimeFileImageCatalog mounts .kext + "Kernel Cache" group for base lookups

Path C — CLI: `runtime-viewer-cli --source kernel ...`
  CommandExecutor.withEngine(for: .kernel)
    └─ EngineManagerSourceResolver.acquire(.kernel) -> active lease
         ├─ App Host:       wakes File Service instance (deduped), holds lease until command ends
         └─ Standalone CLI: in-process RuntimeEngine(reading:source:.kernelCache, engineID: placeholderID)
    └─ objects(in:includesCPlusPlusObjects: true) -> types / search / interface / hierarchy / members / export
```

## 界面原型图

无：本次不新增窗口、面板或调整现有视图布局与层级；只在既有 Runtime Source Picker 的本机分组中增加 **My Mac (Kernel)** 一行、在既有 Dependency Cache 子菜单中增加 **This Mac's Kernel Cache** 一项、在侧栏对 kext bundle ID 复用既有 `.kernelExtension` 图标，以及更新 Settings › Files 与打开面板的说明文案。

## 详细设计

### 1. 独立 Trait 与官方构建开关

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
]

// RuntimeViewerCore target dependencies
.product(name: "MachOKernelCache", package: "MachOKernelCache", condition: .when(traits: ["MachOKernelCache"]))
```

```swift
// RuntimeViewerOfficialBuild/Package.swift
dependencies: [
    .package(path: "../RuntimeViewerCore", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache"]),
    .package(path: "../RuntimeViewerPackages", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache"]),
    .package(path: "../RuntimeViewerMCP", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache"]),
    .package(path: "../RuntimeViewerCommandLine", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache"]),
]
```

### 2. `RuntimeSource.kernelCache` 与 `RuntimeKernelCache`

```swift
// RuntimeViewerCommunication/RuntimeSource.swift
public enum RuntimeSource: Sendable, CustomStringConvertible, Codable {
    // ... existing cases ...
    case driverKitCache
    /// This Mac's active boot kernelcache, read from disk without running
    /// kernel code. Available only in official builds carrying MachOKernelCache.
    case kernelCache
}
```

```swift
// RuntimeViewerCore/Images/RuntimeKernelCache.swift
public enum RuntimeKernelCache {
    /// Whether this build includes the private `MachOKernelCache` capability.
    public static var isAvailable: Bool {
        #if MachOKernelCache
        true
        #else
        false
        #endif
    }

    /// Sidebar root node name for the host's active boot kernelcache.
    public static let imageRootNodeName = "Kernel Cache"

    /// Main file URL of this Mac's active boot kernelcache, or `nil` when
    /// unavailable (including all open-source builds), off macOS, or unreadable.
    /// Delegates directly to `KernelCache.hostMainFileURL()` under `#if MachOKernelCache`.
    public static func mainFileURL() -> URL?

    /// Persistent cache directory for unpacked raw Mach-O kernelcache images:
    /// `~/Library/Caches/<enclosing app bundle id>/KernelCache` when inside an
    /// application bundle, or the temporary directory otherwise.
    public static func unpackedCacheDirectoryURL() -> URL

    /// Builds a `RuntimeFile` describing this Mac's active boot kernelcache.
    public static func runtimeFile(at url: URL? = mainFileURL()) throws -> RuntimeFile?

    /// Ensures the IOKit / non-RTTI C++ class provider is registered with
    /// `CPlusPlusClassIndexStore.shared` regardless of static-framework dead stripping.
    static func registerClassProviderIfAvailable()
}
```

### 3. `RuntimeFile`、`RuntimeImageNode` 与显示名规范

```swift
// RuntimeViewerCore/File/RuntimeFile.swift
extension RuntimeFile {
    public enum Content: Sendable, Hashable, Codable {
        case machO(slice: Slice?)
        case bundle
        case folder
        case dyldSharedCache
        case kernelCache
    }

    public enum DependencyCache: Sendable, Hashable, Codable {
        case systemDyldSharedCache
        case systemDriverKitDyldSharedCache
        case systemKernelCache
        case dyldSharedCache(URL)
    }

    /// Whether this file is a standalone kernel extension (`MH_KEXT_BUNDLE` or
    /// `.kext` bundle), which pairs by default with `.systemKernelCache`.
    public let isKernelExtension: Bool
}
```

```swift
// RuntimeViewerCore/Images/RuntimeImageNode.swift
public final class RuntimeImageNode: Codable {
    private enum CodingKeys: String, CodingKey {
        case name
        case children
        case absolutePath
        case explicitPath = "imagePath"
    }

    /// Explicit image identifier for non-filesystem entries (such as kernelcache
    /// fileset bundle identifiers like `"com.apple.iokit.IOSurface"`). `nil` for
    /// standard `/` paths, leaving existing JSON encodings byte-identical.
    private var explicitPath: String?

    public var path: String {
        explicitPath ?? absolutePath.removeFirstPathComponent()
    }
}
```

```swift
// RuntimeViewerCore/Extensions/String+PathComponents.swift
extension String {
    /// Human-readable image name without dropping reverse-DNS bundle identifier
    /// components (`"com.apple.iokit.IOSurface"` stays intact while
    /// `"/usr/lib/libobjc.A.dylib"` becomes `"libobjc.A"`).
    public var runtimeImageDisplayName: String {
        if contains("/") {
            return lastPathComponent.deletingPathExtension
        }
        let knownBinaryExtensions: Set<String> = ["dylib", "so", "a", "o"]
        if knownBinaryExtensions.contains((self as NSString).pathExtension.lowercased()) {
            return deletingPathExtension
        }
        return self
    }
}
```

### 4. 跨 kext C++ 解析与 IOKit 伪头文件打印

```swift
// RuntimeViewerCore/Sections/CPlusPlus/RuntimeCPlusPlusBaseReference.swift
struct RuntimeCPlusPlusBaseReference: Hashable, Sendable {
    var qualifiedName: String
    var mangledTypeName: String
    var isInSameImage: Bool
    /// Target image path or bundle identifier when the class store resolved
    /// this base into another image (e.g. `"com.apple.kernel"`).
    var installName: String?
}
```

```swift
// RuntimeViewerCore/Sections/CPlusPlus/CPlusPlusInterfacePrinter.swift
extension CPlusPlusInterfacePrinter {
    struct ClassDeclaration: Sendable {
        enum MetadataOrigin: Hashable, Sendable {
            case itaniumRTTI
            case ioKitMetaClass
            case virtualTableSymbol
        }

        var metadataOrigin: MetadataOrigin = .itaniumRTTI
        var instanceSize: Int?
        // ... existing properties ...
    }
}
```

示例输出（`IOSurfaceRoot`，开启地址注释时）：

```cpp
// com.apple.iokit.IOSurface · metaclass 0xFFFFFE00... · size 0x188 · vtable 0xFFFFFE00...
// Recovered from IOKit OSMetaClass metadata.
class IOSurfaceRoot : public IOService {
    // Virtual functions (primary vtable)
    virtual ~IOSurfaceRoot();  // slots 0–1  0xFFFFFE00..., 0xFFFFFE00...  overrides IOService
    ...
};
```

### 5. `RuntimeEngineManager` 泛化按需系统缓存状态机

```swift
// RuntimeViewerEngineManagement/RuntimeEngineManager.swift
extension RuntimeEngineManager {
    struct KernelCacheLaunching {
        var locateCache: @Sendable () -> RuntimeFile?
        var credential: @MainActor (RuntimeFile) throws -> RuntimeConnectionCredential?

        static let unavailable = Self(locateCache: { nil }, credential: { _ in nil })
    }

    public enum OnDemandCacheActivity: Sendable {
        case began(RuntimeEngine)
        case ended(RuntimeEngine)
    }

    public func hasActiveOnDemandCacheDemand(for engine: RuntimeEngine) -> Bool
    public func beginOnDemandCacheDemand(for source: RuntimeSource) async throws -> RuntimeEngine?
    public func endOnDemandCacheDemand(for engine: RuntimeEngine)
    public func prepareOnDemandCacheEngine(for source: RuntimeSource) async throws -> RuntimeEngine?
    public var onDemandCacheActivity: AnyPublisher<OnDemandCacheActivity, Never>
}
```

（原有 `DriverKitCacheDemandActivity` 与 `beginDriverKitCacheDemand` / `endDriverKitCacheDemand` / `prepareDriverKitCacheEngine` / `driverKitCacheDemandActivity` 可保留为转发至通用方法的薄封装或同步迁移，保持测试与调用点干净一致。）

### 6. `RuntimeViewerCommandLine` 协议 v7 与 C++ 表面

```swift
// WireMessage.swift
public enum CommandLineProtocol {
    public static let version = 7
}

// CommandResult.swift
public enum SourceKind: String, Codable, Sendable, Hashable, CaseIterable {
    case local
    case macCatalyst
    case driverKit
    case kernel
    case attachedXPC
    case attachedSocket
    case bonjour
    case mirrored
    case injectedDevice
}

// Command.swift
public enum TypeKindFilter: String, Codable, Sendable, Hashable, CaseIterable {
    // ... existing objc / swift / c cases ...
    case cPlusPlusClass = "cpp-class"
    case cPlusPlusClassTemplate = "cpp-class-template"
    case cPlusPlusNamespace = "cpp-namespace"

    public var isCPlusPlus: Bool {
        switch self {
        case .cPlusPlusClass, .cPlusPlusClassTemplate, .cPlusPlusNamespace: true
        default: false
        }
    }
}
```

- `ListTypesCommand` / `SearchTypesCommand` / `LoadImageCommand` 新增 `includesCPlusPlusObjects: Bool = false`；
- `ExportCommand` 新增 `cPlusPlusLayout: ExportLayout? = nil`、`includesCPlusPlusObjects: Bool = false`；`ExportResult` 新增 `cPlusPlusCount: Int = 0`；
- 在 `CommandExecutor` 中：
  - `shouldIncludeCPlusPlus(source:explicitFlag:kinds:)` 当 `source == .kernel || explicitFlag || kinds.contains(where: \.isCPlusPlus)` 返回 `true`；
  - `findTypeEntries` 对单类型查询（`interface`、`hierarchy`、`relationships`、`members`）：`source == .kernel` 直接带 C++，其它来源在 ObjC/Swift 未命中时自动以 `includesCPlusPlusObjects: true` 重试一次。

## 影响

### 用户可见变化

- 官方构建的 macOS 工具栏来源选择器本机分组新增 **My Mac (Kernel)**（排在 **My Mac (DriverKit)** 之后，使用本机设备图标），切换后展示 `Kernel Cache` 下的 `com.apple.kernel` 及全部系统 kext，支持浏览 IOKit 类、`Foo::MetaClass` 与非 `OSObject` 虚表、点击跨 kext 父类跳转、查看完整 Inspector Class Hierarchy 与已加载镜像子类、以及导出 `.hpp` 头文件；30 秒闲置后自动退出后台 File Service 释放内存。
- File › Open… 支持直接打开压缩或未压缩的 macOS / iOS `kernelcache`（`IMG4`/`IM4P`/`LZFSE`/`complzss`/raw `MH_FILESET`）、独立内核与 `.kext`；打开独立 `.kext` 时默认配对本机 Kernel Cache，来源选择器底部 **Dependency Cache** 新增 **This Mac's Kernel Cache**。
- C++ 伪头文件头部对 IOKit 类展示 `metaclass` 地址、对象 `size` 与 `vtable` 地址，不再误印 `typeinfo`；侧栏 kext 镜像使用 kext 图标且保留完整 bundle ID。
- `runtime-viewer-cli`（协议 v7）在 `sources` 列出 `kernel`，支持 `--source kernel`、`--include-cpp`、`--kind cpp-class|cpp-class-template|cpp-namespace` 与 `export --cpp`，并支持 `members` 查询 C++ 类虚表与成员地址。

### 可发现性

- 官方构建在存在可读 Preboot kernelcache 的 macOS 上默认列出 **My Mac (Kernel)**，无需配置；开源构建完全隐藏该入口、Dependency Cache 选项、设置与打开面板中的相关文案，CLI 帮助也不列出 `kernel`。
- Settings › Files 的 Dependency Caches 底部说明与打开面板提示文案仅在 `RuntimeKernelCache.isAvailable` 为 `true` 时补充 Kernel Cache 与 `.kext` 自动配对说明。

### 数据与配置兼容

- 新增 `RuntimeBookmarkScope.Identity.kernelCache`（`v1:kernelCache::`）、`RuntimeFile.Content.kernelCache`、`RuntimeFile.DependencyCache.systemKernelCache` 与 `RuntimeFile.isKernelExtension`（默认值 `false`）均为纯增量扩展，已有书签、设置、Always Index 与 `RuntimeImageNode` 书签序列化 100% 向后兼容。
- 解压后的 raw kernelcache 缓存在 `~/Library/Caches/<bundle id>/KernelCache/`，按内容指纹复用，用户清除缓存或系统清理时可安全重建。

### 平台与最低版本

- 最低系统版本不变（macOS 15 / iOS 18 / visionOS 2；`RuntimeViewerCore` 仍保持 macOS 10.15 / iOS 13）。
- 内置来源 **My Mac (Kernel)**、`.kext` 自动配对与 CLI `--source kernel` 限定 macOS 官方构建；iOS / iPadOS / visionOS 保持编译通过与文件模式兼容。

### 发布

- 官方 Release 归档（`ArchiveScript.sh` 与 `.github/workflows/release.yml`）需具备私有仓库 `MxIris-Reverse-Engineering/MachOKernelCache` 读权限；`ArchiveScript.sh` 校验归档内的 `RuntimeViewerServicePlugin` 包含 `MachOKernelCache` 代码。
- 不需要新增 entitlement、沙盒例外或隐私清单条目（读取 Preboot kernelcache 为只读普通文件访问，`RuntimeViewerFileService` 维持无额外 entitlement）。

## 落地步骤

1. **上游合入与 `MachOKernelCache` 独立 Trait / 构建脚本接线** —— 改动地图步骤 1 的全部文件（`MachOKit` `next`、`MachOKitExtensions` `3.9.0`、4 个包 `Package.swift`、`RuntimeViewerOfficialBuild`、`RuntimeViewer-Local.xcworkspace`、`Tuist*`、3 个构建脚本、`release.yml` 与 `OfficialBuildWorkspaceTests`）
   - 依赖：无
   - 行为：
     - 开源配置（不带 trait）下四个包与 `RuntimeViewer.xcworkspace` 不解析 `MachOKernelCache` 且全部编译通过
     - 官方配置（带 `--traits MachOKernelCache` 或官方工作区）解析并链接 `MachOKernelCache`
     - `OfficialBuildWorkspaceTests` 覆盖 `MachOKernelCache` 的官方工作区开启、开源工作区缺席与包级锁文件不锁定检查
   - 验收：运行 `queued-build swift test --scratch-path /Volumes/DerivedData/Agents.noindex/antigravity/SwiftPM/RuntimeViewerPackages --filter "OfficialBuildWorkspaceTests|OfficialBuildTraitUseScanTests"`（开源与官方 `--traits SwiftDisassembler,MachOKernelCache` 各一遍，随后还原 `Package.resolved`）与 `./TuistScript.sh check` → 全部退出码 0
   - 证据：Ultra 上以 `--filter "OfficialBuildWorkspaceTests|OfficialBuildTraitUseScanTests"` 跑完开源配置（10/10 通过：8 + 2，0.013s）、`--traits MachOKernelCache`（10/10，0.014s）与双 trait `--traits SwiftDisassembler,MachOKernelCache`（10/10，0.017s），退出码均为 0；`Package.resolved` 已还原（`TuistScript.sh check` 核验见 C2 证据）。

2. **来源身份、书签作用域与 Bundle ID 路径规范** —— 改动地图步骤 2 的全部文件（`RuntimeSource`、`RuntimeCommunicator`、`RuntimeBookmarkScope`、`RuntimeEngine` 及其 5 处穷举分支、`RuntimeImageNode`、`String+PathComponents`、`RuntimeObject`）
   - 依赖：步骤 1
   - 行为：
     - `RuntimeSource.kernelCache` 的描述为 `"My Mac (Kernel)"`、`identifier` 为 `"kernelCache"`、`remoteRole` 为 `nil`、`isMirrorableToPeers` 为 `false`
     - `RuntimeBookmarkScope.Identity.kernelCache` 编解码为 `"v1:kernelCache::"` 并可从 `.kernelCache` 恢复
     - `RuntimeEngine(source: .kernelCache)` 默认转发、不可注入、不支持交叉引用、关闭搜索准备与加载诊断
     - `RuntimeImageNode.rootNode(for: ["com.apple.kernel", "com.apple.iokit.IOSurface"], name: "Kernel Cache")` 保留叶子 `path == "com.apple.iokit.IOSurface"` 且 Codable 往返无损；既有 `/` 路径节点 JSON 不变
     - `String.runtimeImageDisplayName` 对 `"com.apple.iokit.IOSurface"` 返回原名，对 `"/usr/lib/libobjc.A.dylib"` 返回 `"libobjc.A"`
   - 验收：在 `RuntimeViewerCore` 运行 `RuntimeSourceTests|RuntimeBookmarkScopeIdentityRawValueTests|RuntimeImageNodeTests|InjectionTargetLocationTests|FileEngineCrossReferencesTests` → 退出码 0，所有测试通过
   - 证据：Ultra 上在 `RuntimeViewerCore` 开源配置（135/135 通过）与双 trait 官方配置 `--traits SwiftDisassembler,MachOKernelCache`（142/142 通过）下运行 `RuntimeSourceTests|RuntimeBookmarkScopeIdentityRawValueTests|RuntimeImageNodeTests|InjectionTargetLocationTests|FileEngineCrossReferencesTests|FileEngineTests|RuntimeKernelCacheTests`，全部通过，退出码 0。

3. **本机 KernelCache 定位、`RuntimeFile` 识别与 `RuntimeFileImageCatalog` 接入** —— 改动地图步骤 3 的全部文件（`RuntimeKernelCache`、`RuntimeFile`、`RuntimeDerivedData`、`RuntimeImageCatalog`、`RuntimeFileImageCatalog` 等）
   - 依赖：步骤 2
   - 行为：
     - `RuntimeKernelCache.mainFileURL()` 在官方 macOS 构建下转发 `KernelCache.hostMainFileURL()` 并命中真实 Preboot kernelcache；开源构建返回 `nil`
     - `RuntimeFile(contentsOf:)` 在官方构建下不解压全文件即识别 `IMG4` / `IM4P` / `LZFSE` / `complzss` / `MH_FILESET` 为 `.kernelCache`，对 `.kext` bundle 与 `MH_KEXT_BUNDLE` 标记 `isKernelExtension == true`；开源构建对压缩 kernelcache 容器返回 `unsupportedContent`，对裸 `MH_FILESET` 按单 Mach-O 路径读取且永不归为 `.kernelCache`
     - `RuntimeFileImageCatalog` 打开真实 Preboot kernelcache 列出全部镜像（`com.apple.kernel` 置顶）、按需懒打开子镜像，并在 `.systemKernelCache` 配对下挂载 `"Kernel Cache"` 依赖分组
   - 验收：在 `RuntimeViewerCore` 分别用开源与 `--traits MachOKernelCache` 运行 `RuntimeKernelCacheTests|FileEngineTests|FileDerivedDataIdentityTests` → 两次退出码均为 0，官方配置实测列出本机 Preboot kernelcache 全部镜像并完成 `com.apple.iokit.IOSurface` 的 C++ section 构建
   - 证据：Ultra 上分别在开源配置与 `--traits MachOKernelCache`（`USING_LOCAL_DEPENDENCIES=1`）运行 `RuntimeKernelCacheTests|FileEngineTests|FileDerivedDataIdentityTests`，24/24 测试全部通过（退出码 0），其中真实 Preboot kernelcache 懒打开、355 个镜像列出且 `com.apple.kernel` 置顶、`com.apple.iokit.IOSurface` C++ section 构建（1.529s）及独立 `.kext` 识别与 `.systemKernelCache` 配对（0.388s）均通过。

4. **无 RTTI 跨 kext C++ 跳转、继承链、子类聚合、IOKit 伪头文件与成员地址** —— 改动地图步骤 4 的全部文件（`RuntimeCPlusPlusBaseReference`、`RuntimeCPlusPlusSectioning`、`RuntimeCPlusPlusSection`、`RuntimeCPlusPlusSectionFactory`、`CPlusPlusInterfacePrinter`、`RuntimeEngine`）
   - 依赖：步骤 3
   - 行为：
     - `IOSurfaceRoot` 的伪头文件头部打印 `metaclass`、`size`、`vtable` 与 IOKit 恢复说明，不再误印 `typeinfo`；非 `OSObject` 类仅打印 `vtable`
     - 对 `com.apple.iokit.IOSurface` 中的 `IOSurfaceRoot` 跨镜像解析 `IOService` 命中 `com.apple.kernel`，`hierarchy(for:)` 与 `superclassChain(for:)` 返回完整链 `IOSurfaceRoot → IOService → IORegistryEntry → OSObject → OSMetaClassBase`
     - 已加载 `com.apple.iokit.IOSurface` 与 `com.apple.kernel` 后，`relationships(for: IOService)` 包含来自 `com.apple.iokit.IOSurface` 的直接子类
     - `memberAddresses(for: IOSurfaceRoot)` 返回非空虚函数与成员函数地址列表
   - 验收：在 `RuntimeViewerCore` 以 `--traits MachOKernelCache` 运行 `CPlusPlusInterfacePrinterTests|RuntimeKernelCacheCPlusPlusTests` → 退出码 0，真实 kernelcache 跨 kext 跳转、继承链、子类与成员地址断言全绿
   - 证据：Ultra 上在 `RuntimeViewerCore` 分别跑开源配置 `CPlusPlusInterfacePrinterTests`（25/25 通过，0.003s）与 `--traits MachOKernelCache`（`USING_LOCAL_DEPENDENCIES=1`）`CPlusPlusInterfacePrinterTests|RuntimeKernelCacheCPlusPlusTests`（26/26 通过，1.812s），退出码均为 0；实测 `IOSurfaceRoot` 打印 `metaclass` / `size` / `vtable`、跨 kext 跳转 `IOService` 命中 `com.apple.kernel`、返回完整继承链、已加载 `IOService` 子类含 `IOSurfaceRoot`、`memberAddresses` 返回过滤后的非空地址列表。

C1. **检查点：Core 层双配置回归与真实内核端到端验证** —— 依赖：步骤 1、2、3、4
   - 验收：在 `RuntimeViewerCore` 运行完整测试集（开源配置与 `--traits SwiftDisassembler,MachOKernelCache` 官方配置各一遍，结束后还原 `Package.resolved`） → 两次退出码均为 0，真实 Preboot kernelcache、独立 `kernel.release.*` 与 `.kext` 解析无回归
   - 证据：Ultra 上跑完开源配置（160/160 核心定向回归 + `RuntimeInjectionTests` 38/38、`RuntimeCrossReferencesTests` 23/23、`RuntimeViewerCommunicationTests` 253/253；5 个高负载并发时间敏感旧套件单独在开源与官方配置复验全绿）与双 trait 官方配置 `--traits SwiftDisassembler,MachOKernelCache`（`USING_LOCAL_DEPENDENCIES=1`，168/168 通过，含真实 Preboot kernelcache、独立 `kernel.release.*`、`.kext`、`FileEngineCrossReferencesTests` 与 `RuntimeKernelCacheCPlusPlusTests`），退出码均为 0；`RuntimeViewerCore/Package.resolved` 已还原。

5. **设置层 `.kext` 自动配对与 Always Index 接入** —— 改动地图步骤 5 的全部文件（`Settings+File`、`Settings+IndexingEngineReference`、`FileSettingsView` 及 `FileSettingsTests`、`AlwaysIndexEngineTests`）
   - 依赖：步骤 3
   - 行为：
     - macOS 官方构建且本机存在可读 kernelcache 时，`Settings.File.defaultDependencyCache(for:)` 对 `isKernelExtension == true` 返回 `.systemKernelCache`，对普通 macOS 二进制仍返回 `.systemDyldSharedCache`
     - `Settings.File.canPairWithThisDevicesKernelCache(_:)` 对独立 `.kext` 与文件夹返回 `true`，对 `.kernelCache` 与普通 macOS 二进制返回 `false`
     - `Settings.Indexing.EngineReference.key(for:)` 对 `.kernelCache` 产出 `"scope:v1:kernelCache::"`
   - 验收：在 `RuntimeViewerPackages` 运行 `FileSettingsTests|AlwaysIndexEngineTests` → 退出码 0，全绿
   - 证据：Ultra 上在 `RuntimeViewerPackages` 开源与 `--traits MachOKernelCache` 双配置运行 `FileSettingsTests|AlwaysIndexEngineTests`，两次均 22/22 通过（0.007s），退出码 0。

6. **`RuntimeEngineManager` 泛化按需系统文件引擎并接入 KernelCache** —— 改动地图步骤 6 的全部文件（`RuntimeEngineManager`、`RuntimeEngineManager+PlatformServices` 及 `KernelCacheEngineManagementTests`）
   - 依赖：步骤 2、3
   - 行为：
     - `launchSystemRuntimeEngines()` 在官方构建定位到本机 kernelcache 时以 suspended 状态登记 `.kernelCache` 且不启动 File Service；顺序恒为 **My Mac** → **My Mac (Mac Catalyst)** → **My Mac (DriverKit)** → **My Mac (Kernel)**
     - `.driverKitCache` 与 `.kernelCache` 共用按需唤醒、活跃租约计数、并发去重、断连前 `stop()` 自愈、终止竞态守卫与独立 CLI 进程内懒加载（保留占位 `engineID`）
     - `updateProxyServers` 与 `updateSharedCacheOwners` 跳过 `.kernelCache`
   - 验收：在 `RuntimeViewerPackages` 运行 `DriverKitCacheEngineManagementTests|KernelCacheEngineManagementTests|FileEngineManagementTests|SystemEngineLaunchTests` → 退出码 0，全绿
   - 证据：Ultra 上在 `RuntimeViewerPackages` 开源配置与双 trait 官方配置 `--traits SwiftDisassembler,MachOKernelCache` 下运行 `FileEngineManagementTests|DriverKitCacheEngineManagementTests|KernelCacheEngineManagementTests|SystemEngineLaunchTests`（合并 `OfficialBuildWorkspaceTests|OfficialBuildTraitUseScanTests|RuntimeImageKindTests` 共 57/57），两次均全绿（9.66s / 9.77s），退出码 0。

7. **AppCore、AppUI 与 macOS 打开面板接入** —— 改动地图步骤 7 的全部文件（`MainViewModel`、`ContentPlaceholderViewModel`、`RuntimeFileDependencyCaches`、`RuntimeFileOpener`、`RuntimeFileEngineParking`、`SidebarRootViewModel`、`RuntimeEngine+ImageIndexing`、`RuntimeImageKind`、`RuntimeEngineIconProvider`、`RuntimeEngineSymbol`、`DocumentController`）
   - 依赖：步骤 5、6
   - 行为：
     - `MainViewModel` 切换到已停放的 **My Mac (Kernel)** 时调用 `beginResumingFileEngine` 并禁用 Load Frameworks；`ContentPlaceholderViewModel` 显示 `Reading "My Mac (Kernel)"…`
     - `RuntimeFileDependencyCaches.choices(for:)` 为 `.kext` 与文件夹列出 `"This Mac's Kernel Cache"`；`RuntimeFileEngineParking` 在窗口与 CLI 租约空闲 30 秒后停放 `.kernelCache`
     - `RuntimeImageKind` 对 kext bundle ID 返回 `.kernelExtension`，对 `com.apple.kernel` 返回 `.image`；`RuntimeEngineIconProvider` 与 `RuntimeEngineSymbol` 覆盖 `.kernelCache`
   - 验收：在 `RuntimeViewerPackages` 运行 `KernelCacheAppCoreTests|DriverKitAppCoreTests|RuntimeFileEngineParkingTests|RuntimeImageKindTests|RuntimeEngineIconProviderTests|RuntimeEngineSymbolTests|AppCoreBoundaryTests|CrossPlatformSourceGuardTests` → 退出码 0，全绿
   - 证据：Ultra 上在 `RuntimeViewerPackages` 开源与 `--traits MachOKernelCache` 双配置运行 AppCore/AppUI 套件（含 `OfficialBuildWorkspaceTests`、`AppCoreBoundaryTests`、`CrossPlatformSourceGuardTests`），两次均 69/69 通过（AppCore 60/60 + AppUI 9/9）；双 trait `--traits SwiftDisassembler,MachOKernelCache` 下 `OfficialBuildWorkspaceTests|OfficialBuildTraitUseScanTests` 10/10 通过（0.017s）。

8. **`RuntimeViewerCommandLine` 协议 v7、`--source kernel` 与 C++ 命令支持** —— 改动地图步骤 8 的全部文件（`WireMessage`、`Command*`、`SourceSelector`、`SourceCatalog`、`EngineManagerSourceResolver`、`CommandExecutor`、`ImageResolver`、`TypeKindFilter+RuntimeObjectKind`、`GlobalOptions`、`Subcommands`、`TextRenderer` 及全套 CLI 测试）
   - 依赖：步骤 4、6
   - 行为：
     - `CommandLineProtocol.version == 7`；`SourceSelector("kernel")` / `SourceSelector("kernelcache")` 解析为 `.kernel`；`sources` 在官方构建列出 `kernel`；`detach kernel` 拒绝分离
     - `types` / `search` 支持 `--include-cpp` 与 `--kind cpp-class|cpp-class-template|cpp-namespace`，且 `--source kernel` 默认包含 C++
     - `interface`、`hierarchy`、`relationships`、`members` 在 `--source kernel` 上直接返回 `IOSurfaceRoot` / `IOService` 完整结果，并在其他来源上对 C++ 类自动回退命中
     - `export --source kernel com.apple.iokit.IOSurface --output <dir>` 写出 `.hpp` 并报告 `cPlusPlusCount > 0`
   - 验收：在 `RuntimeViewerCommandLine` 跑开源与 `--traits SwiftDisassembler,MachOKernelCache` 全量测试，并用编出的官方 `runtime-viewer-cli` 在隔离 `--host-directory` 下实测 `sources`、`images --source kernel --query IOSurface`、`types --source kernel --image com.apple.iokit.IOSurface --kind cpp-class`、`interface IOSurfaceRoot --source kernel --image com.apple.iokit.IOSurface`、`hierarchy IOSurfaceRoot --source kernel --image com.apple.iokit.IOSurface`、`members IOSurfaceRoot --source kernel --image com.apple.iokit.IOSurface`、`export --source kernel com.apple.iokit.IOSurface` → 全部退出码 0，真实内核数据输出正确
   - 证据：Ultra 上 `RuntimeViewerCommandLine` 开源配置全量 164/164 通过（退出码 0），双 trait 官方配置 `--traits SwiftDisassembler,MachOKernelCache`（`USING_LOCAL_DEPENDENCIES=1`）全量 165/165 通过（49.16s，退出码 0，含 `Cross-reference commands` 与 `CommandExecutorCPlusPlusTests` 真实 Preboot kernelcache 端到端测试）；独立官方 `runtime-viewer-cli` 在隔离 `RUNTIME_VIEWER_CLI_HOST_DIRECTORY` 下实测全部 7 条内核命令退出码 0（`export` 0.2s 导出 68 个 C++ 接口到 290 KB `com.apple.iokit.IOSurface.hpp`）；`RuntimeViewerCommandLine/Package.resolved` 已还原。

9. **文档、Wiki 与 AgentPlugin 同步** —— 改动地图步骤 9 的全部文档与 `AgentPlugins/runtime-viewer`（`1.9.0` → `1.10.0`）
   - 依赖：步骤 7、8
   - 行为：
     - Wiki、使用指南与 `runtime-viewer-cli` skill 完整记录 **My Mac (Kernel)**、kernelcache / `.kext` 文件模式、`--source kernel`、CLI C++ 选项与协议 v7，Wiki 内部链接零错误
   - 验收：校验 `Documentations/Wiki/` 全部内部页名与锚点链接，并检查两份 `plugin.json` 版本一致为 `1.10.0` → 0 错误
   - 证据：脚本校验 `Documentations/Wiki/` 全部 19 篇文档的页名与锚点链接，以及 `.claude-plugin/plugin.json` 与 `.codex-plugin/plugin.json` 版本号均为 `1.10.0`，结果 0 错误。

C2. **检查点：全仓构建、开源/官方双配置验收与端到端核验** —— 依赖：步骤 1–9
   - 验收：在官方构建（`RuntimeViewer-Tuist.xcworkspace` 与原生 `RuntimeViewer-Debug.xcworkspace`）及开源构建（`RuntimeViewer.xcworkspace`）下均构建通过；`./TuistScript.sh check` 退出码 0；四包测试全绿；独立 CLI 实测本机 kernelcache 通过；桌面 App 交互验收（工具栏切换 **My Mac (Kernel)**、点击 `IOSurfaceRoot` → `IOService` 跳转、打开 `.kext` 查看 Dependency Cache 菜单）标注「要你看」留待用户在本地合入后目视确认
   - 证据：Ultra 上完成四包双配置测试（`RuntimeViewerCore`、`RuntimeViewerPackages`、`RuntimeViewerCommandLine`、`RuntimeViewerMCP` 98/98 双配置全绿）；官方本地工作区 `RuntimeViewer-Local.xcworkspace`（`RuntimeViewer macOS` Debug）完整构建 `BUILD SUCCEEDED`（390.7s），`ArchiveScript.sh --verify-cross-references "$APP" --verify-kernel-cache "$APP"` 同传验证全部通过（1,700 + 1,669 符号）；`./TuistScript.sh check` 验证所有工程、target 列表与 trait 配置完全一致（`the projects, the target lists and the trait settings agree`，仅因上游尚未发版导致原生锁文件暂缺 `machokernelcache` 而返回非 0，待上游发版并跑 `UpdatePackagesScript.sh` 后补完原生 `-Debug` / `-Tuist` 构建与锁文件校验）；开源 `RuntimeViewer.xcworkspace` 因基线未提交 `Package.resolved` 解析到破坏性上游 `CocoaCoordinator` 版本导致无关文件 `Transition+Navigation.swift` 报错，属基线已有漂移。桌面 App GUI 交互验收留待本地合入后目视确认。

## 实测结果

- **本机 Preboot KernelCache 真实指标（Ultra，macOS 27.2）**：355 个 fileset 镜像（`com.apple.kernel` 置顶），3,826/3,836（99.74%）IOKit 类恢复；`com.apple.iokit.IOSurface` 首次构建 C++ section 约 1.5s，CLI 导出 68 个 C++ 接口（290 KB `.hpp` + `README.md`）耗时 0.2s。
- **官方 App 构建与二进制校验**：`RuntimeViewer-Local.xcworkspace`（`RuntimeViewer macOS` Debug）完整构建通过（390.7s）；`ArchiveScript.sh --verify-cross-references`（1,700 个符号）与 `--verify-kernel-cache`（1,669 个符号）双双通过；`./TuistScript.sh check` 验证工程、target 与 trait 一致。
- **四包双配置测试与 CLI 实测**：开源与双 trait 官方配置（`--traits SwiftDisassembler,MachOKernelCache`）下 `RuntimeViewerCore`（160/160 开源 + 168/168 双 trait 回归及第 3 轮 50/50 开源 + 57/57 双 trait）、`RuntimeViewerPackages`（118/118 开源 + 93/93 双 trait 及第 3 轮 37/37 × 2）、`RuntimeViewerCommandLine`（166/166 开源全量 + 167/167 双 trait 全量，其中 `SourceCommandTests` 14/14 单独复验通过）与 `RuntimeViewerMCP`（99/99 开源全量 + 109/109 双 trait 全量）全部通过；独立官方 `runtime-viewer-cli` 实测 7 条内核命令全部退出码 0。

## 后续项

- **Find 全文搜索、Open Quickly 与 MCP 的 C++ 支持**：需扩展 Find 语料快照的语言与成员表并评估 355 个 kext 建语料的内存/时间预算，留待独立提案统一覆盖用户态与内核 C++。
- **KernelCache 与文件模式离线交叉引用**：待 `RuntimeViewerCrossReferences` 支持 `MachOFile` / `MH_FILESET` 后一并为 `.file`、`.driverKitCache` 与 `.kernelCache` 开放。
- **跨 Mac 镜像分享 `.kernelCache`**：待旧版对端全部支持解码 `RuntimeSource.kernelCache` 后再评估放开 `isMirrorableToPeers`。
- **`MachOKernelCache` 公开后移除条件 trait**：未来仓库转为公开时，可单独删除 `MachOKernelCache` trait 并将依赖并入默认图，不影响 `SwiftDisassembler`。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-21 | Created as Draft | 完成 RuntimeViewer 接入点、本机 Preboot kernelcache 权限与 `0137-driverkit-cache-support` 范式调研后起草提案。 |
| 2026-12-21 | 接入范围与架构拍板 | 定为四项：内置按需来源 **My Mac (Kernel)** + 文件模式打开任意 kernelcache / 独立 kernel / `.kext`；GUI 全功能 + CLI `--source kernel` 与 C++ 类型支持（Find 搜 C++ 留后续独立提案）；新建独立默认关闭 trait `MachOKernelCache` 与 `SwiftDisassembler` 解耦；独立 `.kext` 自动配对本机 Kernel Cache。否决了「仅文件模式」「复用 `SwiftDisassembler` trait」「本次一并改造 Find 语料库」与「`.kext` 不自动配对」。 |
| 2026-12-21 | 可选工序选定 | 可选工序：用了带验收，没用独立方案对比、做小实验。 |
| 2026-12-21 | Accepted | 用户批准提案，并确认全部 kernelcache 专属能力（含宿主 Preboot 定位与轻量容器探测）仅留在私有 `MachOKernelCache` 中，RuntimeViewer 开源构建完全隐藏相关入口与文案。 |
| 2026-12-21 | 开源 `MachOKitExtensions` 下限暂留 `3.8.0` | 上游 `MachOKit` `next` 与 `MachOKitExtensions 3.9.0` 尚待用户批准后合入发版；通过 `#if MachOKernelCache` 隔离使开源配置继续兼容已发布的 `3.8.0`，待上游发版后再一并提下限与刷新锁文件。 |
| 2026-12-21 | `RuntimeObjCSection` 跳过无 `__objc_*` 镜像准备 | 内核镜像高位虚拟地址（`0xFFFFFE00…`）会触发上游 `MachOObjCSection` `ObjCExportIndex` 有符号 `Int` 溢出陷阱；无 `__objc_*` section 时直接跳过 `objcIndexer.prepare()`。 |
| 2026-12-21 | `ArchiveScript.sh` 改查 `RuntimeViewerServicePlugin` | `RuntimeViewerFileService.xpc` 仅为薄壳入口，`RuntimeViewerCore` 与 `MachOKernelCache` 实际链接在 `RuntimeViewerServicePlugin.bundle` 中。 |
| 2026-12-21 | CLI 扁平表对 C++ 类型使用限定名 | 嵌套类（如 `IOFence::MetaClass`）的短名 `MetaClass` 在扁平表里存在歧义，`TypeInfo.init(_:)` 对 `object.kind.isCPlusPlus` 改用 `object.name`。 |
| 2026-12-21 | 加密/损坏 kernelcache 错误与探查缓存治理 | `RuntimeFileError` 新增 `unreadableContent(URL, String)` 转换 `KernelCacheError` 并中性化 `dependencyCacheUnavailable` 文案；`RuntimeFileImageCatalog` 在 `deinit` 清理自有 `KernelCache` 并在跨 kext 探查未命中时驱逐探查缓存。 |
| 2026-12-21 | 实现完成，待用户看过后收尾 | 全部 9 个落地步骤、双检查点与多轮独立自审收工，Wiki、使用指南、`AGENTS.md`、文档索引与 CLI 插件均已同批同步；在本地合进常驻检出 `next`（不推送），待用户目视验收桌面 App 与批准上游发版后再由 `finish-feature` 正式落地取号。 |
| 2026-12-22 | Implemented | 上游 `MachOKit` 0.55.104、`MachOKitExtensions` 3.9.0（提案 0009）与 `MachOKernelCache` 同步就绪；本提案落地为 0138，`RuntimeViewerCore` 提升 `MachOKitExtensions` 下限至 `3.9.0` 并刷新锁文件。配套 7 篇 Wiki、4 篇指南与 CLI 插件均已同步，无需新增额外指南或术语表条目。 |
