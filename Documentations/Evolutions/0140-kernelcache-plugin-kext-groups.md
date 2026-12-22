# 0140 - kernelcache 的插件扩展收进上级扩展

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-22
- **最后更新**: 2026-12-22
- **所属愿景**: 无
- **关联提案**: [0138](0138-kernelcache-support.md)（接入 kernelcache，定下单层列表）、[0090](0090-image-kind-icons.md)（镜像种类图标）
- **实现分支 / PR**: `feature/kernelcache-plugin-kext-groups`；MachOKernelCache 仓库的 `feature/entry-bundle-path`
- **配套文档**: 用户手册 [Opening Files](../Wiki/Opening-Files.md)、[Runtime Sources](../Wiki/Runtime-Sources.md)、[Exporting Interfaces](../Wiki/Exporting-Interfaces.md)；[文件模式指南](../Guides/FileMode.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

浏览 kernelcache（内核与内核扩展的合并文件）时，插件扩展收进它所属的上级扩展：`IOUSBHostFamily.kext` 展开后是它自己和它的 20 个插件，不再与三百多行混排。没有插件的扩展照旧以 bundle ID 平铺，不多一层。内核固定在最上面。读不到路径的 kernelcache 照旧平铺。

## 动机

- **列表太长且没有结构**：本机的 kernelcache 有 345 个镜像，全在 `Kernel Cache` 下排成一层（[0138](0138-kernelcache-support.md)「未询问自定的假设」）。`IOUSBHostFamily` 的 20 个插件大多叫 `com.apple.driver.usb.…`，它自己叫 `com.apple.iokit.IOUSBHostFamily`，按字母排相隔很远，看不出是一家。
- **归属信息其实在文件里**：每个扩展打包前的路径都记着，插件的路径就在上级的 `Contents/PlugIns/` 下面，只是没有读。
- **内核没有如文档所说排在最前**：用户手册 `Documentations/Wiki/Opening-Files.md` 写着先列 `com.apple.kernel`，镜像目录给出的顺序也是这样；但侧栏取 `RuntimeImageNode.displayOrderedChildren`，根节点没有要求保留顺序，于是按名字重排，内核落在 `com.apple.kec.pthread` 与 `com.apple.kext.AppleMatch` 之间。

## 前期调研

- **路径在哪** —— kernelcache 外层 Mach-O 的 `__PRELINK_INFO,__info` 是一份 XML plist，`_PrelinkInfoDictionary` 数组里每个扩展一项，`CFBundleIdentifier` 旁边有 `_PrelinkBundlePath`。`LC_FILESET_ENTRY` 表本身只有 bundle ID、地址和文件偏移，没有路径。
- **是标准 plist** —— 本机 macOS 27.2（26B123，M1 Max）的这一段 3,758,315 字节，没有 `ID` / `IDREF` 属性，`plutil` 直接能转，全程 0.05 秒；Python 的 `plistlib` 解析 0.13 秒。
- **覆盖情况**（同一份文件）：

  | 项 | 数量 |
  |---|---|
  | 镜像（`LC_FILESET_ENTRY`） | 345 |
  | 带路径的镜像 | 344，只有 `com.apple.kernel` 没有 |
  | 有路径、没有镜像的项 | 22（只有 `Info.plist` 的扩展，以及 `System.kext` 下的 7 个 KPI） |
  | 路径在另一个 `.kext` 里的镜像 | 74 |
  | 这些镜像的上级扩展 | 22：15 个自己也是镜像，2 个没有代码，5 个不在这份 kernelcache 里 |
  | 最深嵌套 | 2 层，都是 `PlugIns/` |

- **镜像必须是叶子** —— 侧栏、路径栏、批量导出、Open Quickly、命令行都用 `RuntimeImageNode.isLeaf` 判断一行是不是镜像（十余处，例如 `SidebarRootViewModel.swift:214`、`EditorJumpBarItemStore.swift:233`、`BatchExportingImageTreeNode.swift:59`）。所以上级扩展不能「既是镜像又有下级」，要另设一个组。
- **镜像的身份不看层级** —— 叶子的 `path` 取 `explicitPath`（bundle ID）：打开、加载、常驻索引、Find 范围都用它。书签存的是脱离树的单个节点，解码后 `path` 仍是 bundle ID，旧书签照常能开。命令行的 `ImageResolver.match` 先排序再匹配，树的顺序不影响结果。
- **已有的先例** —— ExclaveCore 包的两层列表（`SYSTEM` / `APP`）就是用 `preservesChildOrder` 与 `explicitPath` 建的（`RuntimeFileImageCatalog.rootNodes()`）。
- **图标不用改** —— 名字以 `.kext` 结尾的非叶子节点，`RuntimeImageKind(node:)` 已经判成 `.kernelExtension`。
- **推测，未验证**：iOS 的 kernelcache 也有同样的字段。手头没有样本；读不到时走平铺，不会出错。

## 提议方案

1. **MachOKernelCache 读出路径**：打开 kernelcache 时解析 `__PRELINK_INFO,__info`，给每个条目填上原来的包路径。没有这一段、解析失败、或某个扩展没有路径字段时，对应条目的路径为空，打开照常成功。
2. **按路径分组**，规则只有四条：
   - 一个镜像的路径里，除了它自己还有别的 `.kext`，它就是插件，归最外层那个 `.kext`。
   - 组以上级扩展的文件名命名（`IOUSBHostFamily.kext`）。上级自己也是镜像时，排在组内第一行，插件跟在后面。
   - 上级没有代码、或不在这份文件里，照样成组，组里只有插件。
   - 其余镜像不成组，留在顶层，仍以 bundle ID 显示。
3. **顺序**：`com.apple.kernel`，然后是各组，再是平铺的镜像；组与组之间、平铺部分、组内插件各自按名字排（与现在相同的本地化比较）。根节点与组都要求保留这个顺序，内核由此真正排在最前。
4. **两处用同一棵树**：直接打开 kernelcache（含 **My Mac (Kernel)**），以及独立 `.kext` 或文件夹配对本机 kernelcache 时附加的 `Kernel Cache` 分组。
5. **镜像清单不变**：引擎的 `imageList` 仍是原来那张平铺的 bundle ID 列表，只有树变了。

没问就定的：

- 组放在平铺镜像之前。组名是文件名、平铺行是 bundle ID，混在一起按字母排会让几个组散在两头。
- 组默认收起，展开状态与其他目录一样由侧栏记住。
- 组的完整路径写真实位置（`/System/Library/Extensions/IOUSBHostFamily.kext`），Copy Full Path 拷出来就能用。
- 两个上级同名、路径不同时，只有路径靠前的那个成组，另一个的插件留在顶层；上级的文件名与某个镜像的 bundle ID 相同时不成组。本机没有这两种情况。

### 非目标

- **完整的真实路径树**（`X.kext > Contents > MacOS > X`）：344 个扩展都要多展开几层才到镜像，也看不到 bundle ID。
- **按 bundle ID 前缀分组**：那是名字，不是文件里的目录；`com.apple.driver` 一组仍有 238 行。
- **列出没有代码的扩展**：它们没有镜像可看。
- **独立打开的 `.kext` 包**：它走文件模式，本来就按磁盘目录显示。

## 改动地图

`MachOKernelCache` 在它自己的仓库 `MxIris-Reverse-Engineering/MachOKernelCache`，其余在本仓库。

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| MachOKernelCache `Model/KernelCacheEntry.swift` · `KernelCacheEntry` | 修改 | 新增 `bundlePath: String?`，构造器加同名参数、默认 `nil` | 把路径交给调用方 | 1 |
| MachOKernelCache `Model/KernelCachePrelinkInformation.swift` · `KernelCachePrelinkInformation` | 新增 | 从外层 Mach-O 读 `__PRELINK_INFO,__info`，给出 bundle ID 到路径的表 | 解析只在一处，失败返回空表 | 1 |
| MachOKernelCache `Model/KernelCache.swift` · `KernelCache` | 修改 | 建 `entries` 时填 `bundlePath`（仅 `MH_FILESET`） | 同上 | 1 |
| MachOKernelCache `Tests/TestingSupport/SyntheticKernelCacheBuilder.swift` | 修改 | 合成 kernelcache 可带一段 `__PRELINK_INFO,__info` | 不依赖本机文件就能测 | 1 |
| MachOKernelCache `Tests/MachOKernelCacheTests/PrelinkInformationTests.swift` | 新增 | 路径读取与各种缺失的测试 | — | 1 |
| MachOKernelCache `README.md` | 修改 | 说明条目带原路径 | 文档同步 | 1 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeKernelCacheImageTree.swift` · `RuntimeKernelCacheImageTree` | 新增 | 由 bundle ID 与路径建出分组后的树；不依赖私有库 | 规则集中一处，开源配置也能测 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeImageNode.swift` · `RuntimeImageNode.child(named:explicitPath:)` | 修改 | 加参数 `preservesChildOrder`，默认 `false` | 组也要保留顺序，现在只有根能设 | 2 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/RuntimeKernelCacheImageTreeTests.swift` | 新增 | 分组、顺序、回退的测试 | — | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeFileImageCatalog.swift` · `RuntimeFileImageCatalog` | 修改 | 打开时存下 `RuntimeKernelCacheImageTree`；`rootNodes()` 的两处改用它 | 接上显示 | 3 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/RuntimeKernelCacheTests.swift` | 修改 | 本机 kernelcache 的测试核对树与镜像清单一致、内核在最前、USB 一组的形状 | 真实输入 | 3 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/KernelCacheAppCoreTests.swift` | 修改 | 组行的图标种类、右键命令、过滤结果 | 侧栏没有代码改动，用测试锁住 | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/BatchExporting/BatchExportingImageTree.swift`、`BatchExportingImageQuery.swift`（只改注释） | 修改 | 按 Full Path 搜索时，以标识符命名的镜像除了标识符，也按它在列表里的位置匹配 | 搜上级扩展的名字要能找到整组 | 3 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/BatchExportingImageTreeTests.swift` | 修改 | 上一行的测试 | — | 3 |
| `RuntimeViewer-Debug.xcworkspace`、`RuntimeViewer-Distribution.xcworkspace` 的 `Package.resolved` | 修改 | MachOKernelCache 的修订号 | 取到第 1 步的改动 | 3 |
| `Documentations/Wiki/Opening-Files.md`、`Documentations/Wiki/Runtime-Sources.md`、`Documentations/Wiki/Exporting-Interfaces.md`、`Documentations/Guides/FileMode.md` | 修改 | 说明插件收在上级扩展下，以及批量导出怎么按 Full Path 搜 | 用户手册与代码同批 | 3 |
| `Documentations/Evolutions/README.md` | 修改 | 索引行 | — | 3 |

## 架构图

What changes, by module:

```text
MachOKernelCache (private package)
  KernelCache
    entries : [KernelCacheEntry]
~   KernelCacheEntry
+     bundlePath : String?
+   KernelCachePrelinkInformation        reads __PRELINK_INFO,__info
        |
        v   #if MachOKernelCache
RuntimeViewerCore
~ RuntimeFileImageCatalog
    imagePaths()                         unchanged, flat bundle identifiers
~   rootNodes()
+     RuntimeKernelCacheImageTree        pure, compiled in every build
~     RuntimeImageNode.child(named:explicitPath:preservesChildOrder:)
        |
        v   imageNodes (same wire format)
RuntimeViewerPackages
~ BatchExportingImageTree                full path search also matches the place in the tree
  app / CLI                              no code change
```

How a tree is built:

```text
RuntimeFileImageCatalog.init(file)
  KernelCache(url:)
    entries  <- LC_FILESET_ENTRY
+   bundlePath  <- KernelCachePrelinkInformation(machOFile)
+ RuntimeKernelCacheImageTree(images: entries.map { (bundleIdentifier, bundlePath) })
rootNodes()
- RuntimeImageNode.rootNode(for: kernelCacheImagePaths, name:)
+ RuntimeKernelCacheImageTree.rootNode(named:)
```

## 界面原型图

只变侧栏镜像树的层级，没有新视图。路径栏、批量导出的镜像列表读同一棵树，跟着变。

```text
┌─ SidebarRootDirectoryViewController : SidebarRootViewController ─┐
│ StatefulOutlineView : NSOutlineView                              │
│ ┌──────────────────────────────────────────────────────────────┐ │
│ │ v Kernel Cache                                               │ │
│ │ ~   com.apple.kernel                      (pinned on top)    │ │
│ │ + > AppleHIDMouse.kext                                       │ │
│ │ + v IOUSBHostFamily.kext                                     │ │
│ │ ~     com.apple.iokit.IOUSBHostFamily     (host image first) │ │
│ │ ~     com.apple.driver.usb.AppleUSBRecoveryHost              │ │
│ │ ~     ... 19 more plug-ins                                   │ │
│ │     com.apple.driver.AppleAVD                                │ │
│ │     com.apple.driver.AppleSMC                                │ │
│ └──────────────────────────────────────────────────────────────┘ │
│ NavigatorFilterControlBar  [ NSFilterTokenField ]                │
└──────────────────────────────────────────────────────────────────┘
```

```text
  SidebarRootDirectoryViewController : SidebarRootViewController
    StatefulOutlineView : NSOutlineView      nodes: SidebarRootDirectoryViewModel
~     SidebarRootTableCellView               com.apple.kernel, now first
+     SidebarRootTableCellView               X.kext, icon: RuntimeImageKind.kernelExtension
~       SidebarRootTableCellView             host image, then plug-ins by name
      SidebarRootTableCellView               other images, by bundle identifier
```

## 详细设计

MachOKernelCache：

```swift
public struct KernelCacheEntry: Hashable, Sendable, CustomStringConvertible {
    /// The path the kernel extension's bundle had when the kernelcache was
    /// built, or `nil` when the kernelcache records none, as for the kernel.
    public let bundlePath: String?

    public init(
        bundleIdentifier: String,
        virtualMemoryAddress: UInt64,
        fileOffset: UInt64,
        bundlePath: String? = nil
    )
}

/// What a kernelcache records about the kernel extensions it was built from
/// (`__PRELINK_INFO,__info`).
struct KernelCachePrelinkInformation {
    /// Bundle paths by bundle identifier. Empty when the section is missing
    /// or is not a property list.
    let bundlePathsByBundleIdentifier: [String: String]

    init(of machOFile: MachOFile)
}
```

名字取自 `Bundle.bundlePath`，也与字段 `_PrelinkBundlePath` 对应。`nil` 只有一个意思：文件里没记。解析在打开时做一次，不做成惰性：条目是值类型，而且打开本来就只在读文件的服务进程里、按需发生。

RuntimeViewerCore：

```swift
/// The image tree of a kernelcache: the kernel, then the kernel extensions
/// that contain others, each with its plug-ins, then every other image.
struct RuntimeKernelCacheImageTree: Sendable {
    struct Image: Hashable, Sendable {
        let bundleIdentifier: String
        /// `nil` when the kernelcache records no path; the image is then listed at the top level.
        let bundlePath: String?
    }

    init(images: [Image])

    func rootNode(named name: String) -> RuntimeImageNode

    /// The outermost `.kext` that contains the bundle at `bundlePath`, or `nil` when none does.
    static func hostBundlePath(ofBundleAt bundlePath: String) -> String?
}
```

- `hostBundlePath(ofBundleAt:)` 找路径里第一个扩展名为 `kext`（不分大小写）的部分；它就是最后一个部分时返回 `nil`。`Contents/PlugIns/` 与 `System.kext/PlugIns/` 两种写法都不用特判。
- 组节点：`name` 是上级的文件名，`explicitPath` 是上级的完整路径，`preservesChildOrder` 为 `true`。镜像节点：`name` 与 `explicitPath` 都是 bundle ID，与现在相同。
- 名字的比较 `isOrderedBefore(_:_:)`（原来是 `RuntimeFileImageCatalog` 的 `isKernelBundleIdentifierOrderedBefore(_:_:)`）放在这个类型里，`imageList` 与树共用。
- 压缩文件里只有一个内核时，它唯一的镜像以解压后文件的路径为标识符；行名只取文件名，完整路径不变。
- `RuntimeImageNode` 的编码不变：`preservesChildOrder` 与 `imagePath` 两个键已经存在。

## 影响

### 用户可见变化

- 侧栏、路径栏、批量导出里，插件扩展要先展开上级才看得到。用过滤框找不受影响：过滤会自动展开。
- 过滤按路径上每一级的名字匹配，这是现有规则。因此输入 `IOUSBHostFamily` 会列出整组，**Does Not Contain** 命中组名会隐藏整组。
- 批量导出按 Full Path 搜索时，kernelcache 的镜像除了 bundle ID，也按它在列表里的位置匹配（`IOUSBHostFamily.kext/com.apple.…`），搜上级扩展的名字能找到整组。
- 组内镜像的 Copy Path 带上组名（`IOUSBHostFamily.kext/com.apple.…`）；Copy Name 与 Copy Full Path 仍是 bundle ID。
- 命令行输出不变。

### 可发现性

打开 **My Mac (Kernel)** 或任意 kernelcache 就能看到，没有开关。

### 数据与配置兼容

旧书签照常能开，见「前期调研」。镜像树的展开状态按节点路径记，组是新节点，默认收起；没有要迁移的数据。

## 落地步骤

1. **MachOKernelCache 的条目带上原路径**（已完成）—— 改动地图里标 1 的行
   - 依赖：无
   - 行为：
     - 带 `__PRELINK_INFO,__info` 的 kernelcache，每个扩展的条目给出打包前的路径。
     - 内核条目的路径为空。
     - 没有这一段、内容不是 plist、某项缺路径或缺 bundle ID 时，打开成功，对应路径为空。
     - 独立内核与独立 `.kext` 的条目路径为空。
   - 验收：`swift test` 中对本机 Preboot kernelcache 的测试 → 除 `com.apple.kernel` 外每个条目都有以 `.kext` 结尾的路径；另记录解析耗时，不超过 0.3 秒。
   - 证据：`swift test`（MachOKernelCache，M1 Max 本机）退出码 0，28 条通过，含「this Mac's kernelcache records a .kext path for everything but the kernel」。345 个条目，解析 0.026 秒（Debug，由一条没有提交的临时测试连测三次）。
2. **按路径建树**（已完成）—— 改动地图里标 2 的行
   - 依赖：无
   - 行为：
     - 插件归最外层的上级扩展。
     - 上级自己是镜像时排在组内第一行。
     - 上级不是镜像时，组里只有插件。
     - 没有插件的扩展留在顶层，以 bundle ID 显示。
     - 顺序是内核、各组、其余镜像，各段按名字排。
     - 全部没有路径时，结果是内核在最前的单层列表。
     - 以文件路径为标识符的单个内核，行名是文件名。
     - 同名不同路径的两个上级只有一个成组，与镜像同名的上级不成组，没有镜像丢失或重复。
     - 树编码再解码后，顺序与每个镜像的 bundle ID 不变。
   - 验收：开源配置下 `swift test --filter RuntimeKernelCacheImageTreeTests` → 退出码 0（只有单元测试，真实输入在步骤 3）。
   - 证据：开源配置下 `swift test`（RuntimeViewerCore）中 `RuntimeKernelCacheImageTreeTests` 12 条全部通过；官方配置同样通过。只有单元测试，真实输入见步骤 3。
3. **接进镜像目录，更新锁文件与文档**（已完成）—— 改动地图里标 3 的行
   - 依赖：步骤 1（已推到 MachOKernelCache 的 `main`，锁文件才取得到）、步骤 2
   - 行为：
     - 打开 kernelcache 时侧栏显示分组后的树。
     - 独立 `.kext` 配对本机 kernelcache 时，附加的 `Kernel Cache` 分组用同样的结构。
     - 引擎的镜像清单与原来逐项相同。
     - 组行显示内核扩展图标，右键菜单与别的目录行一样：Copy Path、Copy Full Path，以及侧栏给每一行都加的 Add Item to Bookmark。
     - 过滤一个插件的 bundle ID 时，显示它和它的上级。
     - 批量导出按 Full Path 搜上级扩展的名字，列出整组；按 bundle ID 开头搜仍能找到组里的镜像。
   - 验收：官方配置（`--traits SwiftDisassembler,MachOKernelCache,MachOExclaveKit`）下跑 `RuntimeKernelCacheTests` 与 `KernelCacheAppCoreTests` → 退出码 0，其中本机 kernelcache 的测试确认：树的叶子集合等于镜像清单、每个镜像只出现一次、第一行是内核、`IOUSBHostFamily.kext` 组的第一行是 `com.apple.iokit.IOUSBHostFamily`。
   - 证据：Ultra 上官方配置 `swift test --traits SwiftDisassembler,MachOKernelCache,MachOExclaveKit` 退出码 0：RuntimeViewerCore 56 条，含「host Preboot kernelcache opens lazily, orders com.apple.kernel first…」，其中的断言就是上面四项；RuntimeViewerPackages 52 条，含 `KernelCacheAppCoreTests` 与 `BatchExportingImageTreeTests`。

C1. **检查点：在 App 里浏览分组后的本机内核** —— 依赖：步骤 3
   - 验收：要你看：切到 **My Mac (Kernel)**，内核在最前；展开 `IOUSBHostFamily.kext` 打开一个插件，路径栏显示 `Kernel Cache > IOUSBHostFamily.kext > 插件`；以前加的书签仍能打开。
   - 证据：用户在常驻检出里拿到成品后确认收尾；agent 没有在 App 里看过。书签用的 bundle ID 与树的编码由步骤 2 的测试锁住。

## 实测结果

- **最终验证**：MachOKernelCache `swift test` 28 条全过；RuntimeViewer 与本改动有关的套件，开源与官方两种配置都通过。
- **开源配置的全量测试**：RuntimeViewerCore 与 RuntimeViewerPackages 的应用层两个 target 全量跑过一次。失败的套件单独重跑后，剩下的都与本改动无关：`TitleActivityIndicatorTests` 的一条在 `next` 上同样失败；`RuntimeCrossReferencesAvailabilityTests` 的一条是构建目录里留着官方构建的旧模块所致。

| 项 | 数值 |
|---|---|
| 本机 kernelcache（M1 Max，macOS 27.2） | 345 个镜像，344 个有路径 |
| 顶层行数 | 345 → 278，其中 22 行是可展开的上级扩展 |
| 解析路径 | 0.026 秒（Debug） |

- **没做的验证**：没有在 App 里看过界面；没有编译完整的 App（改动只在包里，公开接口只加了带默认值的参数）；iOS 的 kernelcache 没有样本。

## 后续项

- iOS 的 kernelcache：拿到样本后，核实 `_PrelinkBundlePath` 是否也在、分组是否正确。这次没有样本；读不到路径时照旧平铺。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-22 | Created as Draft | 用户问 kernelcache 有没有目录；查明每个扩展都记有原路径，决定据此做出层级 |
| 2026-12-22 | 只把插件收进上级，其余平铺 | 用户选定。归属是真实的，没有插件的扩展不多点一层 |
| 2026-12-22 | 否决按完整路径展开 | 每个扩展都要多展开几层，且看不到 bundle ID |
| 2026-12-22 | 否决按 bundle ID 前缀分组 | 顶层最短（约 22 行），但不是文件里的目录，最大的一组仍有 238 行 |
| 2026-12-22 | 内核来源不并进 My Mac | 用户决定保持 **My Mac (Kernel)** 单独一项，本提案只改它的列表 |
| 2026-12-22 | 可选工序：用了带验收，没用独立方案对比、做小实验 | 用户选定 |
| 2026-12-22 | Accepted | 用户批准，开始实现；各步骤在当前会话里做，不交给 subagent |
| 2026-12-22 | 与镜像同名的上级扩展不成组；单个内核的行名取文件名 | 审查后补的两种边角输入，否则会丢一行，或把整条缓存路径当行名 |
| 2026-12-22 | 批量导出的 Full Path 搜索也按列表里的位置匹配 | 搜上级扩展的名字应能找到整组；bundle ID 照旧能匹配，锚定的正则不受影响 |
| 2026-12-22 | 读路径用 MachOKit 的 `SectionProtocol.data(in:)`，不自己算边界 | 损坏的段大小会让自己写的读法崩溃，上游的读法按无符号数查边界 |
| 2026-12-22 | 实现完成，待用户看过后收尾 | 用户手册三页与文件模式指南已同批更新；不另写实现说明，规则都在 `RuntimeKernelCacheImageTree` 的注释里；没有新术语 |
| 2026-12-22 | Implemented | 用户确认收尾，落地为 0140。不另写使用指南或实现说明：规则都在 `RuntimeKernelCacheImageTree` 的注释里，用法写进了用户手册；没有新术语 |
