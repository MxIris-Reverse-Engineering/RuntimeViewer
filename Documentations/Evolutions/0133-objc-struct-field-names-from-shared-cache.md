# 0133 - ObjC 结构体从整个 shared cache 借字段名

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-15
- **最后更新**: 2026-12-15
- **所属愿景**: 无
- **关联提案**: [0127 索引瘦身](0127-index-memory-slimming.md)（ObjC 索引的现状：`prepare()` 之后只留记录）；MachOObjCSection 一侧的改动也由本提案维护，落地时在它的提案索引加一行 cross-repository
- **实现分支 / PR**: RuntimeViewer 与 MachOObjCSection 各一条 `feature/objc-struct-field-names-from-shared-cache`，都从 `next` 切出；worktree 分别在 `.worktrees/RuntimeViewer-ObjCStructFieldNames` 与 `.worktrees/MachOObjCSection-ObjCStructFieldNames`
- **配套文档**: 无单独文档。用户手册 [Reading Interfaces](../Wiki/Reading-Interfaces.md)；[RuntimeViewerCore 模块地图](../ModuleMaps/RuntimeViewerCore/RuntimeViewerCore.md)；借名规则在 MachOObjCSection 的使用指南 `Documentations/Guides/ObjCSectionCommandLine.md`（「库调用方：从别的镜像借结构体的字段名」）与实现说明 `Documentations/Internal/ObjCRenderingAndIndexingImplementation.md`（「结构体定义的字段名从哪来」）；自审记录 [`KnownIssues/2026-12-15-objc-struct-field-names-review-findings.md`](../KnownIssues/2026-12-15-objc-struct-field-names-review-findings.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

侧栏列出的 C 结构体与联合体，打开后字段常常是 `x0`、`x1`：这个镜像只在方法签名里用到它，而方法的类型编码不带字段名。同一个 dyld shared cache 里别的镜像往往拿它声明过实例变量，实例变量的编码带着字段名。改为每个引擎在后台把整个 shared cache 的实例变量编码读一遍（引擎第一次建镜像索引时开始），名字、内存布局都一致且只有一套字段名时借过来。内容区、导出、Find、MCP 与命令行看到的结构体声明随之带上真名，例如 Foundation 的 `CGPoint` 从 `double x0; double x1;` 变成 `double x; double y;`。匿名结构体（`audit_token_t` 这类）与 typedef 名不在本提案内。

## 动机

- **同一个类型，换个镜像看字段名就没了。** macOS 27.2 上用与 RuntimeViewer 同一套渲染的 `swift-section objc dump` 导出：AppKit 的结构体列表里是 `struct CGPoint { double x; double y; }`、`struct CGRect { struct CGPoint origin; struct CGSize size; }`，Foundation 的却是 `double x0; double x1;` 与 `struct CGPoint x0; struct CGSize x1;`。区别只在 AppKit 有 `NSView._frame` 这样的实例变量，Foundation 没有。
- **缺名的定义不少。** 抽样 12 个框架，列出的结构体与联合体里有 124 个至少一个字段没名字：Foundation 17 个里 6 个，QuartzCore 28 个里 16 个，UIKitCore 85 个里 30 个，WebKit 430 个里 43 个。读者看到 `CATransform3D` 的 16 个 `double x0` … `x15` 只能自己去查头文件。
- **信息就在系统二进制里，是我们没去拿。** 索引只在一个镜像内合并，而且只看顶层类型：`CGRect` 实例变量里嵌着的 `CGPoint` 连本镜像都不记（见前期调研）。

## 前期调研

- **现状代码怎么走的**
  - MachOObjCSection 的 `ObjCInterfaceIndexer.prepare()` 用 `setObjCType` 记录本镜像实例变量、方法与属性的类型里出现的结构体和联合体（`Sources/ObjCIndexing/ObjCInterfaceIndexer.swift:288`）。同一个 tag 保留有名字字段最多的那份；不递归进字段、数组元素与指针指向的类型。全是位域的定义不记。
  - 没名字的字段按位置打印成 `x<序号>`（同文件 `CStructOrUnion.semanticString`，:103 起）。
  - RuntimeViewer 把每个记录下的 tag 列成 `.c(.struct)` / `.c(.union)` 对象（`RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/RuntimeObjCSection.swift:116`）。
  - 打印走 `interface(for:)` 里的 `ObjCInterfaceBuilder.structInterface` / `unionInterface`（同文件 :219–232）；Find 语料走 `markedInterface(for:…)`（:264–280），由 `corpusPrint` 调用（`RuntimeObjCSection+Corpus.swift:32`）。语料包括结构体与联合体（`Search/RuntimeEngine+Search.swift:392`、:424）。
  - ObjC 一侧没有引擎端的接口缓存，每次打印新建 builder；App 的 `RuntimeInterfaceCache` 只在收到数据变化事件时清空（`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Content/RuntimeInterfaceCache.swift:20`）。所以一个结构体第一次打印出来的样子必须就是最终的样子，否则旧文本会留在缓存和派生数据的语料里。
  - 每个引擎一个 `RuntimeObjCSectionFactory`（`Images/RuntimeImageIndex.swift:27`），只在提供引擎的那个进程里建 section。借用 shared cache 镜像的引擎把关于这些镜像的请求交给镜像的主人，打印发生在主人的进程里（`Documentations/CommunicationAndEngineArchitecture.md` §7.4）。
  - 镜像目录有三种：本进程的 `RuntimeProcessImageCatalog`（读 `MachOImage`）、文件模式的 `RuntimeFileImageCatalog`（`cacheImages` 是它打开或配对的那份 cache 的 `MachOFile`，`Images/RuntimeFileImageCatalog.swift:51`）、Load Frameworks 的 `RuntimeFrameworkInstanceImageCatalog`（`FrameworkInstance/RuntimeFrameworkInstanceImageCatalog.swift:17`）。
- **上游已有的能力**
  - MachOKit 的 `FullDyldCache.host`（`Sources/MachOKit/FullDyldCache+host.swift:12`）按本机 cache 的文件打开整份 cache，`machOFiles()` 列出包括子 cache 在内的全部镜像。`DyldCache.host.machOFiles()` 在 macOS 27.2 的 cache 上一个镜像也列不出（小实验里踩到）。
  - swift-objc-dump 的 `ObjCType` 是 `Hashable`，有 `encoded()` 还原编码文本；`ObjCField` 带 `name` 与 `bitWidth`。
- **验证过什么**
  - **实例变量的编码带字段名，方法的不带。** 本机探针程序读 `ivar_getTypeEncoding`：`NSView._frame` 是 `{CGRect="origin"{CGPoint="x"d"y"d}"size"{CGSize="width"d"height"d}}`，`NSView._atomicFlagsLock` 是 `{os_unfair_lock_s="_os_unfair_lock_opaque"I}`；同一类型出现在方法签名里只有 `{CGRect={CGPoint=dd}{CGSize=dd}}`。
  - **匿名结构体借不了。** clang 给 `@encode(audit_token_t)` 的是 `{?=[8I]}`，做实例变量时是 `{?="val"[8I]}`：没有 tag，无从按名字对应，所以列为非目标。
  - **小实验：扫整个 shared cache 要多久、能补回多少** —— 做法：写一个只读程序，release 构建，读 `FullDyldCache.host` 每个镜像每个类的实例变量编码，递归收集「有 tag、每个字段都有名字」的定义，再用现有索引器渲染 12 个框架，按 tag 加顶层字段数估计缺名定义能补回多少。
    - 结论：在 Ultra（M3 Ultra，macOS 27.2.1）上单线程 1.58 秒读完 4,115 个镜像、221,928 个类、968,815 个实例变量（其中 58,210 个是复合类型），得到 8,754 个带名定义。整个进程连同第二遍索引 12 个框架，峰值内存 48 MB。
    - 同名不同布局的 105 个，多是 C++ 模板实例；同一布局有几套字段名的 5 个：`__flags`、`_mutationFlags`、`__SPFlags` 这类位域标志，以及 `Sample`、`unfair_lock`（`m_lock` / `_lock`）。
    - 124 个缺名定义里能补回 35 个，有歧义的 0 个，89 个整个 cache 都没有实例变量用过（UIKitCore 的 30 个全在此列）。
    - 证据：`/tmp/spikes/objc-struct-harvest/run.sh` → 构建与运行退出码都是 0，第一遍输出 `took 1.583141708 seconds`；每个框架的数字见下表。程序是一次性的，放在 `/tmp/spikes/objc-struct-harvest/`，不进仓库，没有建分支。

    | 镜像 | 缺名定义 | 能补回 | 补回的例子 |
    |---|---|---|---|
    | Foundation | 6 | 5 | `CGPoint`、`CGRect`、`CGSize`、`NSEdgeInsets`、`fsid` |
    | CoreFoundation | 2 | 1 | `_NSRange` |
    | AppKit | 12 | 4 | `CACornerRadii`、`_mach_right_send`、`Point`、`CPSProcessSerNum` |
    | QuartzCore | 16 | 8 | `CATransform3D`、`CGAffineTransform`、`CAPoint3D`、`MTLResourceID` |
    | WebKit | 43 | 12 | `ObjectIdentifierGeneric<…>`、`span<const unsigned char, …>`、`_NSRange` |
    | AVFCore | 5 | 1 | `CATransform3D` |
    | UIKitCore | 30 | 0 | — |
    | CoreImage | 9 | 3 | `CGAffineTransform`、`MTLResourceID`、`_NSRange` |
    | Network | 1 | 1 | `_NSRange` |
    | Security、CoreData、IOKit | 0 | 0 | — |
  - **并发收集帮不上忙**（实现 C1 时量的，Ultra，release，同一进程内）：从 cache 文件读，串行 1.59–1.71 秒，分 16 / 64 / 256 个镜像一批并发都在 2.0–2.6 秒；读内存里映射的 cache（`MachOImage`）串行 2.71 秒、并发 2.2 秒。`sample` 采到线程大多停在 `MachOFile.cacheAndFileOffset(for:)` → `MachOCached.subCacheTable`（经 `objc_getAssociatedObject`，全进程一把锁）与 `DyldCacheSubCacheTable.subCache(at:)`（`os_unfair_lock`）上，外加多线程争抢同一批共享对象的引用计数。锁在上游 MachOKitExtensions，不在本提案的两个仓库里。

## 提议方案

**收集什么。** 从实例变量的类型编码收集带名定义：有 tag、每个字段都有名字的结构体或联合体。递归进字段、数组元素、指针指向的类型和带修饰的类型，嵌在里面的定义也收。按「是结构体还是联合体、tag、布局」分组，每组记下见过的每套字段名、每种完整写法及其次数。布局指去掉全部字段名、对象的类名与 block 签名，并把指针指向的结构体只留 tag 之后的类型：同一个结构体在两处编码里写法不同，只要内存布局一样就算同一个。

**怎么借。** 一个列出的定义只要有一个字段没名字，就用它的种类、tag 和布局去查：先查本镜像实例变量里嵌套的定义，再查宿主交来的、从整个 shared cache 收集的结果。该组只有一套字段名时，整份字段换成那一份，嵌套匿名结构体的字段名和对象的类名也一起带过来；有两套以上就不借，照旧打印 `x0`。一套字段名下有几种完整写法（比如对象类名不同）时取出现次数最多的，次数相同取编码文本最小的，所以结果与收集顺序无关。全是位域的定义不借，所有字段都已有名字的定义不动。

**影响范围。** 只改结构体与联合体自己的声明：侧栏里的 C 对象、单个与批量导出、Find 语料、MCP 与命令行的接口输出。类、协议里内联展开的结构体不变。列出哪些定义也不变，嵌套收集不会让侧栏多出对象。

**从哪里收。** 每个引擎读它自己那份 shared cache 的文件：本进程的引擎（local service、Catalyst service、framework service、命令行的独立 host、注入的载荷）读本机 cache，文件引擎读它打开或配对的那份。cache 之外的镜像（已加载的 App、Load Frameworks 载入的框架）不收：结果只由 cache 决定，同一份 cache 上每次打印都一样，派生数据里的语料不会因为先开了哪个镜像而不同。

**什么时候收。** 每个引擎第一次建 ObjC section（也就是第一次索引某个镜像）时，在后台开始串行收集，之后一直复用。同一个进程里读同一份 cache 的引擎共用一次收集，按 cache 的 UUID 区分：结果只由 cache 决定，共用不改变任何输出。打印结构体或联合体要等它收完，所以引擎刚起来就去打开结构体时才会等，通常收集早已结束；打印类、协议、类别从不等它。读不到 cache 文件时（例如沙盒里的注入进程）得到空结果，输出退回现在的样子。不并发：读 cache 文件时每次地址换算都要过 MachOKitExtensions 里全进程共用的锁，并发反而更慢（见前期调研）。

**因此不需要的东西。** 输出从第一次打印起就是最终的，所以不加数据变化事件、wire 命令或语料 variant。代码变了，派生数据记录的 producer 就变，旧语料自然不再读取、按新代码重建。

### 非目标

- **匿名结构体**（`audit_token_t`、`NSFastEnumerationState`、`NSDecimal`）：编码里连 tag 都没有，只能靠头文件，另起提案做 SDK 与 AppleOSS 头文件的类型库。
- **typedef 名**（`CFStringRef`、`os_unfair_lock`）：编码只有 tag，同样要靠头文件。
- **整个 cache 都没有实例变量用过的定义**（UIKitCore 抽样的 30 个全是）：二进制里没有这份信息。
- **内联展开的结构体与方法签名里的匿名结构体**：只改列出的定义，改动面小，先看效果。
- **从 cache 之外的镜像借**：同一份打印会取决于用户先打开了什么。
- **存进派生数据**：实测串行 1.6 秒，不值得新增一种按系统存放的产物。
- **swift-section 用上它**：那是 MachOSwiftSection 仓库的命令行，列为后续项。
- **API 快照、diff 与演进合并头文件**：它们比较的是编码本身，借来的名字会制造与二进制无关的差异。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| MachOObjCSection `Sources/ObjCIndexing/ObjCFieldNameIndex.swift` · `ObjCFieldNameIndex` | 新增 | 收集、合并、按 tag 与布局查字段名 | 借名字的唯一数据结构，库与 App 共用 | 1 |
| MachOObjCSection `Tests/ObjCIndexingTests/ObjCFieldNameIndexTests.swift` | 新增 | 收集规则、布局判等、歧义、合并、读本机 cache | 步骤 1 的行为 | 1 |
| MachOObjCSection `Sources/ObjCIndexing/ObjCInterfaceIndexer.swift` · `ObjCInterfaceIndexer` | 修改 | `prepare()` 顺带把本镜像实例变量收进自己的 `ObjCFieldNameIndex`；`structSemanticString` / `unionSemanticString` 加 `fieldNameIndex` 参数，打印缺名定义时先查自己的、再查传入的 | 借名字发生在打印时，列出的定义不变 | 2 |
| MachOObjCSection `Sources/ObjCInterface/ObjCInterfaceBuilder.swift` · `ObjCInterfaceBuilder` | 修改 | `init` 加 `fieldNameIndex` 参数并存下，`structInterface` / `unionInterface` 传给索引器 | 宿主交来收集结果的入口 | 2 |
| MachOObjCSection `Tests/ObjCInterfaceTests/FieldNameIndexRenderingTests.swift` | 新增 | 自己的嵌套定义、传入的结果、两者先后、已全名不动、列出的名字不变 | 步骤 2 的行为 | 2 |
| MachOObjCSection `Documentations/Guides/ObjCSectionCommandLine.md` | 修改 | 「库调用方」部分加一节：从别的镜像借字段名 | 调用方怎么用新参数 | 2 |
| MachOObjCSection `Documentations/Internal/ObjCRenderingAndIndexingImplementation.md` | 修改 | 加一节：结构体定义的字段名从哪来、何时借、何时不借 | 维护者要知道借用规则 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeImageCatalog.swift` · `RuntimeImageCatalog` | 修改 | 新要求 `sharedCacheImageFiles() -> RuntimeSharedCacheImageFiles?`，不给默认实现 | 收集的来源由目录决定；没有默认实现，新目录漏写会编译不过 | 3 |
| `Images/RuntimeSharedCacheImageFiles.swift` · `RuntimeSharedCacheImageFiles` | 新增 | 一份 cache 的镜像文件（按 install name 去重）与主 cache 文件的 UUID | UUID 是进程内共享收集的键，和文件一起交出，两者不会对不上 | 3 |
| `Images/RuntimeProcessImageCatalog.swift` · `RuntimeProcessImageCatalog` | 修改 | 返回 `FullDyldCache.cachedHost` 的镜像文件与 UUID | 本进程引擎读本机 cache，用进程共用的那一份打开结果 | 3 |
| `FrameworkInstance/RuntimeFrameworkInstanceImageCatalog.swift` · `RuntimeFrameworkInstanceImageCatalog` | 修改 | 同上 | framework service 进程映射的也是本机 cache | 3 |
| `Images/RuntimeFileImageCatalog.swift` · `RuntimeFileImageCatalog` | 修改 | 返回 `cacheImages` 的文件与那份 cache 的 UUID（init 时记下） | 文件引擎读它打开或配对的 cache | 3 |
| `Sections/ObjC/ObjCFieldNameIndex+SharedCacheHarvest.swift` | 新增 | 串行收集 cache 的镜像，`#signpostInterval` 与一条 `.info` 日志记耗时 | 收集的计时与日志只写一处 | 3 |
| `Sections/ObjC/RuntimeSharedCacheFieldNameHarvests.swift` · `RuntimeSharedCacheFieldNameHarvests` | 新增 | 进程级的表：按 cache UUID 各起一个后台收集任务，之后都等它，结果常驻进程 | 同一进程里同一份 cache 只收一次 | 3 |
| `Sections/ObjC/RuntimeObjCSectionFactory.swift` · `RuntimeObjCSectionFactory` | 修改 | 第一次建 section 时起一个后台收集任务；新增 `fieldNameIndex()`，等这同一个任务（还没起就先起）；`init` 加可替换的收集闭包供测试计数 | 每个引擎只收一次，且多半在用户打开结构体之前收完 | 3 |
| `Sections/ObjC/RuntimeObjCSection.swift` · `RuntimeObjCSection` | 修改 | `interface(for:)` 遇到 `.c(.struct)` / `.c(.union)` 先等 `fieldNameIndex()` 再建 builder；`markedInterface(for:…)` 加必填的 `fieldNameIndex` 参数 | 结构体第一次打印就带上借来的名字；必填防止新调用点漏传 | 3 |
| `Sections/ObjC/RuntimeObjCSection+Corpus.swift` · `RuntimeObjCSection.corpusPrint` | 修改 | C 对象先等 `fieldNameIndex()`，其余传空结果 | 语料与内容区读起来一致 | 3 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/ObjCFieldNameHarvestTests.swift` | 新增 | 目录来源、建第一个 section 就开始收、只收一次、类不等待、语料与内容区一致 | 步骤 3 的行为 | 3 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/ObjCStructFieldNameAcceptanceTests.swift` | 新增 | 进程内 `.local` 引擎打印真实框架的结构体，量收集耗时与收完后的打印 | 检查点 C1 的验收 | C1 |
| `RuntimeViewerCore/Package.resolved` 及三个 workspace 的 `Package.resolved` | 修改 | MachOObjCSection 钉到含步骤 1、2 的 `next` | RV 按 `branch: "next"` 依赖它 | 收尾 |
| `Documentations/Wiki/Reading-Interfaces.md` | 修改 | 讲 C 结构体的那句后补一句：字段名可能取自 cache 里别的镜像，哪里都没有就打印 `x0`、`x1` | 手册描述用户看到的输出 | 4 |
| `Documentations/ModuleMaps/RuntimeViewerCore/RuntimeViewerCore.md` | 修改 | ObjC section 流程（第 124–125 行附近）补一步：结构体打印先等引擎的字段名收集 | 模块地图写关键流程 | 4 |
| MachOObjCSection `Documentations/Evolutions/README.md` | 修改 | 加 cross-repository 一行指向本提案 | 跨仓库改动的惯例 | 4 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 本提案的索引行（现在加 draft，落地时改编号） | 文档索引 | 现在 / 落地 |

## 架构图

改了什么：

```text
MachOObjCSection
  ObjCIndexing
+   ObjCFieldNameIndex             harvest(instance variable encodings) / merge / namedFields(for:)
~   ObjCInterfaceIndexer           prepare(): + own ObjCFieldNameIndex from this image's ivars
                                   struct/unionSemanticString(..., fieldNameIndex:)
  ObjCInterface
~   ObjCInterfaceBuilder           init(..., fieldNameIndex:) -> passes it to the indexer

RuntimeViewerCore
  Images/
~   RuntimeImageCatalog            + sharedCacheImageFiles() -> RuntimeSharedCacheImageFiles?
~     RuntimeProcessImageCatalog            FullDyldCache.cachedHost
~     RuntimeFrameworkInstanceImageCatalog  FullDyldCache.cachedHost
~     RuntimeFileImageCatalog               cacheImages + the cache's UUID
+   RuntimeSharedCacheImageFiles   cacheUUID + imageFiles
  Sections/ObjC/
+   ObjCFieldNameIndex+SharedCacheHarvest   serial harvest, timed and logged
+   RuntimeSharedCacheFieldNameHarvests     one harvest task per cache UUID and process
~   RuntimeObjCSectionFactory      first section build starts the harvest; + fieldNameIndex()
~   RuntimeObjCSection             struct/union print awaits fieldNameIndex()
~   RuntimeObjCSection+Corpus      corpus print of C objects awaits fieldNameIndex()
```

引擎第一次建 section，之后打印 Foundation 的 `CGPoint`：

```text
RuntimeObjCSectionFactory.section(for: "Foundation")      first section build of the engine
  startFieldNameHarvestIfNeeded()
    Task.detached(priority: .utility) {
      RuntimeSharedCacheFieldNameHarvests.fieldNameIndex(of: catalog.sharedCacheImageFiles())
        harvests[cacheUUID] ?? Task.detached(priority: .utility) {
          ObjCFieldNameIndex.harvestingInstanceVariables(ofSharedCacheImages:) }   one per cache and process
    }

RuntimeObjCSection.interface(for: .c(.struct) "CGPoint")
  await factory.fieldNameIndex()                          the same task's value; waits only if it is still running
  ObjCInterfaceBuilder(indexer:, machO:, fieldNameIndex:)
    .structInterface(named: "CGPoint")
      ObjCInterfaceIndexer.structSemanticString(forName:context:fieldNameIndex:)
        own definition      {CGPoint=dd}               fields unnamed
        own index           namedFields(for:) -> nil   (Foundation has no CGPoint ivar)
        supplied index      namedFields(for:) -> [x: double, y: double]
        print               struct CGPoint { double x; double y; }
```

## 界面原型图

无：不改任何界面，只改结构体与联合体声明里的字段名文字。

## 详细设计

### MachOObjCSection

```swift
// Sources/ObjCIndexing/ObjCFieldNameIndex.swift

/// Field names of C structs and unions, read from the type encodings of
/// Objective-C instance variables — the only encodings that name fields —
/// for a definition whose own encodings name none.
public struct ObjCFieldNameIndex: Sendable {
    /// An index that names nothing.
    public init()

    /// Reads the instance variables of every class of `images`.
    public init<MachO: ObjCMetadataSource>(harvestingInstanceVariablesOf images: some Sequence<MachO>)

    /// Adds what the instance variables of `image`'s classes name.
    public mutating func harvestInstanceVariables<MachO: ObjCMetadataSource>(of image: MachO)

    /// Adds what `other` read, as if this index had read its images too.
    public mutating func merge(_ other: ObjCFieldNameIndex)

    /// The fields of `type`, a struct or union with a tag, as the one set of
    /// names its tag and layout are seen with names them; `nil` when `type`
    /// has no tag or only bit fields, no definition matches, or more than one
    /// set of names does.
    public func namedFields(for type: ObjCType) -> [ObjCField]?

    /// Whether the index names nothing.
    public var isEmpty: Bool { get }
}
```

- **存储**：`[RecordKey: [[String]: [[ObjCField]: Int]]]`。`RecordKey` 是「是否联合体、tag、布局」；第二层按顶层字段名分组；第三层是完整字段（带嵌套名字与对象类名）及出现次数。`merge` 逐层把次数相加。
- **布局**（内部函数 `layout(of:)`）：递归去掉字段名；`.object(name:)` 一律变成 `.object(name: nil)`；`.block` 去掉签名；指针指向的结构体或联合体只留 tag、去掉字段；数组、修饰符、位宽原样保留。
- **收集**：对每个类（`classes64` / `classes32` 与 `nonLazyClasses64` / `nonLazyClasses32`，按偏移去重，与索引器相同），只读实例变量列表里每一项的类型编码，解码后递归：遇到有 tag、字段非空且每个字段都有名字的结构体或联合体就记一次，再继续进它的字段。内存里已 realize 的类经 `class_rw_t` 找到只读数据，与 `ObjCMetadataSource` 读类信息的路径相同；不读方法与属性。
- **查询**：`type` 没有 tag、字段为空或全是位域时返回 `nil`；按 `RecordKey` 找到的组里顶层字段名不止一套时返回 `nil`；否则返回次数最多的完整字段，次数相同取 `ObjCType.struct(name:fields:).encoded()` 文本最小的。

```swift
// ObjCInterfaceIndexer：prepare() 之外新增的存储与两处签名变化
private var ownFieldNameIndex: ObjCFieldNameIndex   // @Mutex 存储，prepare() 结束时整体写入

public func structSemanticString(
    forName name: String,
    context: ObjCRenderingContext<MachO>,
    fieldNameIndex: ObjCFieldNameIndex = ObjCFieldNameIndex()
) -> SemanticString?

public func unionSemanticString(
    forName name: String,
    context: ObjCRenderingContext<MachO>,
    fieldNameIndex: ObjCFieldNameIndex = ObjCFieldNameIndex()
) -> SemanticString?

// ObjCInterfaceBuilder
public let fieldNameIndex: ObjCFieldNameIndex

public init(
    indexer: ObjCInterfaceIndexer<MachO>,
    machO: MachO,
    fieldNameIndex: ObjCFieldNameIndex = ObjCFieldNameIndex(),
    marksCommentStructure: Bool = false
)
```

打印缺名定义时：`ownFieldNameIndex.namedFields(for:)` 有结果就用，否则用 `fieldNameIndex.namedFields(for:)`，都没有就按原样打印。`structs` / `unions` 里存的定义不改，`structNames`、API 快照与 diff 看到的仍是编码原样。

### RuntimeViewerCore

```swift
// Images/RuntimeImageCatalog.swift
/// The images of the dyld shared cache this catalog's images come from, read
/// from the cache's files, with the cache's UUID: where struct and union field
/// names are harvested from. `nil` when there is no such cache or its files
/// cannot be read.
func sharedCacheImageFiles() -> RuntimeSharedCacheImageFiles?

// Images/RuntimeSharedCacheImageFiles.swift
struct RuntimeSharedCacheImageFiles: @unchecked Sendable {
    let cacheUUID: UUID          // the UUID in the header of the cache's main file
    let imageFiles: [MachOFile]  // one per install name, in the cache's order
    init(of cache: FullDyldCache)
}

// Sections/ObjC/RuntimeSharedCacheFieldNameHarvests.swift
enum RuntimeSharedCacheFieldNameHarvests {
    /// Waits for the process's harvest of `imageFiles`' cache, starting it unless it has started; empty without a cache.
    static func fieldNameIndex(of imageFiles: RuntimeSharedCacheImageFiles?) async -> ObjCFieldNameIndex
    /// The harvest of the cache `cacheUUID` names, started detached at utility priority on the first call; a test's way in.
    static func harvest(ofCacheIdentifiedBy cacheUUID: UUID, harvesting harvest: @escaping @Sendable () -> ObjCFieldNameIndex) -> Task<ObjCFieldNameIndex, Never>
}

// Sections/ObjC/ObjCFieldNameIndex+SharedCacheHarvest.swift
extension ObjCFieldNameIndex {
    /// Harvests the instance variables of `images` one after another, inside
    /// a signpost interval, and logs how many images it read and how long it took.
    static func harvestingInstanceVariables(ofSharedCacheImages images: [MachOFile]) -> ObjCFieldNameIndex
}

// Sections/ObjC/RuntimeObjCSectionFactory.swift
init(
    catalog: any RuntimeImageCatalog<Reading>,
    placeholderImage: MachO,
    harvestFieldNameIndex: (@Sendable () async -> ObjCFieldNameIndex)? = nil   // nil: the process's harvest of catalog.sharedCacheImageFiles()
)
private var fieldNameIndexTask: Task<ObjCFieldNameIndex, Never>?
/// Starts the engine's one harvest unless it has started; called first thing in every section build.
private func startFieldNameHarvestIfNeeded()
/// The engine's field name index: the value of that harvest, started now if no section build started it.
func fieldNameIndex() async -> ObjCFieldNameIndex

// Sections/ObjC/RuntimeObjCSection.swift
nonisolated func markedInterface(
    for object: RuntimeObject,
    transformer: Transformer.ObjCConfiguration,
    swiftImportNotes: ObjCSwiftImportNotes = ObjCSwiftImportNotes(),
    resolutionSession: ObjCResolutionSession? = nil,
    fieldNameIndex: ObjCFieldNameIndex
) -> SemanticString?
```

- `interface(for:)`：只有 `.c(.struct)`、`.c(.union)` 两个分支 `await factory.fieldNameIndex()`，再用 `ObjCInterfaceBuilder(indexer:machO:fieldNameIndex:marksCommentStructure:)`；其余分支照旧，不等收集。
- `corpusPrint`：对象是 C 种类时先等 `fieldNameIndex()`，否则传 `ObjCFieldNameIndex()`。
- 收集包在 `#signpostInterval` 里，结束时 `#log(.info, …)` 记镜像数、耗时与是否收到带名定义，日志类别照 *Logging* 一节用 `LogCategory("FieldNameHarvest", prefixesMessages: true)`。

打印前后（Foundation 的 `CGPoint`）：

```objc
// before
struct CGPoint {
    double x0;
    double x1;
}

// after
struct CGPoint {
    double x;
    double y;
}
```

## 影响

### 用户可见变化

- 结构体与联合体的声明带上字段名：内容区、单个与批量导出、Find、MCP 的接口工具、命令行的 `interface`。抽样里约三成缺名定义补全，常用的 `CGPoint`、`CGRect`、`_NSRange`、`CATransform3D`、`CGAffineTransform` 都在其中。
- 每个引擎在第一次索引镜像后于后台收集一次，Ultra 上串行约 1.6 秒（release）。引擎刚起来就去打开结构体（或为含结构体的镜像建 Find 语料）时会等它剩下的部分，之后不再等；打开类、协议、类别不受影响。
- 每个提供引擎的进程（local service、Catalyst service、每个文件的 service 等）因此对每份 cache 多花一次约 1.6 秒的 CPU，收集结果约 22 MB（Ultra，debug 构建下量的进程常驻增量）常驻到进程结束，即使用户从不打开结构体。
- 界面不变；原来打印 `x0` 的地方可能变成真名，Find 里按 `x0` 搜到的结果会相应变少。

### 可发现性

没有开关，默认生效。名字取自系统二进制自己的实例变量，布局逐字段一致、只有一套名字才借，不会比 `x0` 更误导，不需要让用户选择。

### 数据与配置兼容

派生数据里的 Find 语料：代码变了，记录的 producer 就变，旧语料不再读取，按新代码重建，无需迁移。不新增任何持久数据。

### 平台与最低版本

最低系统版本不变。iOS、visionOS 的 App 与注入载荷读不到 cache 文件时，收集结果为空，输出与现在相同。

### MachOObjCSection 的源码兼容性

纯新增：一个新类型，`ObjCInterfaceBuilder.init` 与 `structSemanticString` / `unionSemanticString` 各多一个带默认值的参数，现有调用点不用改。swift-section 等不传收集结果的调用方，只多了本镜像内嵌套定义带来的名字。

## 落地步骤

1. **库：`ObjCFieldNameIndex`**（完成）—— 改动地图 MachOObjCSection 前两行
   - 依赖：无
   - 行为：
     - `harvestsNamedStructFromInstanceVariableEncoding`
     - `harvestsDefinitionsNestedInFieldsArraysAndPointees`
     - `skipsDefinitionsWithAnUnnamedFieldOrNoTag`
     - `namedFieldsIgnoresObjectClassNamesAndBlockSignatures`
     - `namedFieldsReturnsNilForADifferentLayout`
     - `namedFieldsReturnsNilWhenTwoNameSetsShareALayout`
     - `namedFieldsReturnsNilForBitFieldOnlyDefinitions`
     - `mergedHarvestEqualsOneHarvestOverBothSequences`
     - `hostCacheHarvestNamesCGPointAndLeavesUnfairLockAmbiguous`
     - `namedFieldsIgnoresTheFieldsOfAPointeeStruct`
     - `namedFieldsPrefersTheMostFrequentSpellingThenTheSmallestEncoding`
     - `mergedHarvestOfHostImagesEqualsOneHarvest`
     - `loadedImageHarvestEqualsFileHarvest`
   - 验收：Ultra 上在 MachOObjCSection 功能分支跑 `queued-build swift test --filter ObjCFieldNameIndexTests` → 退出码 0，其中读本机 cache 的那条通过。
   - 证据：Ultra，MachOObjCSection `bf2d98c`，`queued-build swift test --filter ObjCFieldNameIndexTests --scratch-path … --disable-keychain --disable-experimental-prebuilts` → 退出码 0，`Test run with 13 tests in 1 suite passed`。
     读本机 cache 那条打印 `serial harvest of the host dyld cache took 9.44 seconds, 8899 named definitions`（debug 构建）；release 构建同一条为 1.74 秒。

2. **库：索引器收本镜像的嵌套定义，构建器接收外来的收集结果**（完成）—— 改动地图 MachOObjCSection 第 3–7 行
   - 依赖：1
   - 行为：
     - `structDefinitionTakesNamesFromItsOwnNestedInstanceVariable`
     - `structDefinitionTakesNamesFromSuppliedIndex`
     - `ownNamesWinOverSuppliedNames`
     - `fullyNamedDefinitionIsLeftAlone`
     - `unionDefinitionTakesNamesFromSuppliedIndex`
     - `listedStructAndUnionNamesDoNotChange`
     - `structDefinitionIgnoresAmbiguousSuppliedNames`
     - `foundationStructTakesNamesFromHostCacheHarvest`
   - 验收：测试读本机 cache 的 Foundation：不传收集结果时 `struct CGPoint` 打印 `double x0;`，传入整个 cache 的收集结果后打印 `double x;`、`double y;`，`structNames` 前后相同 → `queued-build swift test --filter FieldNameIndexRenderingTests` 退出码 0。
   - 证据：Ultra，MachOObjCSection `cb96e1d`，`queued-build swift test --filter FieldNameIndexRenderingTests …` → 退出码 0，`Test run with 7 tests in 1 suite passed`（含 `Foundation's CGPoint prints its names once the whole host cache is harvested`）。
     加了 `structDefinitionIgnoresAmbiguousSuppliedNames` 之后（MachOObjCSection `07849e9`），Ultra 上同一条命令 → 退出码 0，`Test run with 8 tests in 1 suite passed`。
     库的全量测试有两处失败，`origin/next` 上同样复现：`MachOObjCSectionTests.swift:343` 强制解包 nil、`ObjectiveCSymbolLanguageTests.cAndCPlusPlusStoreLeavesObjectiveCNamesOut`。

3. **RV：每个引擎收集一次，结构体打印用上**（完成）—— 改动地图 RuntimeViewerCore 第 1–9 行
   - 依赖：2
   - 行为：
     - `processCatalogListsHostSharedCacheFiles`
     - `fileCatalogListsItsCacheImageFiles`
     - `factoryStartsHarvestWithItsFirstSectionBuild`
     - `processHarvestsEachCacheOnce`
     - `factoriesOnOneCacheShareTheProcessHarvest`
     - `factoryHarvestsOnceForManyStructPrints`
     - `classInterfaceDoesNotWaitForHarvest`
     - `structInterfaceUsesHarvestedNames`
     - `corpusPrintOfStructMatchesItsInterface`
   - 验收：Ultra 上以本地依赖模式接 MachOObjCSection 功能分支，跑 RuntimeViewerCore 的 `ObjCFieldNameHarvestTests` → 退出码 0。
   - 证据：Ultra，RV `a0f008ef`，RuntimeViewerCore 里 `swift package edit MachOObjCSection` 接功能分支（workspace-state 为 `edited`），`QUEUED_BUILD_NO_SLOT=1 queued-build swift test --skip-build --filter ObjCFieldNameHarvestTests …` → 退出码 0，`Test run with 9 tests in 1 suite passed`。
     回归 `--filter "ObjC|Export|Corpus|FileEngine|FileFolder|SectionFactory|IndexAggregate"`：256 条测试通过；去掉建 section 时的启动、或共享表不复用任务时，对应的测试变红。

4. **RV：同步文档，确认 App 编得过**（完成）—— 改动地图 RuntimeViewerCore 第 12–15 行；第 11 行（钉住新版本）在收尾时做
   - 依赖：3
   - 行为：
     - 用户手册、模块地图、两边的提案索引写到现在的样子
     - App 接上 MachOObjCSection 的功能分支能编过
   - 验收：Ultra 上照记忆「编进未推送上游的临时 workspace」建一个临时 workspace，MachOObjCSection 指向功能分支的检出，`queued-build xcodebuild build … -scheme 'RuntimeViewer macOS' … CODE_SIGNING_ALLOWED=NO` → 退出码 0；在 `Documentations/Wiki/` 下照跑 `.github/workflows/wiki.yml` 里「Check links between pages」那段检查 → 退出码 0。
   - 证据：Ultra，临时 workspace（RV `6d1e8895`，MachOObjCSection 指向 `cb96e1d` 的检出），`QUEUED_BUILD_NO_SLOT=1 queued-build xcodebuild build … -scheme 'RuntimeViewer macOS' -configuration Debug … -IDEEnableNewPackagePIFBuilder=NO EXCLUDED_ARCHS=x86_64 CODE_SIGNING_ALLOWED=NO` → 退出码 0，`** BUILD SUCCEEDED ** [192.623 sec]`。
     本机在 `Documentations/Wiki/` 下照跑链接检查 → 退出码 0。

C1. **检查点：真实框架打印出真名，收集耗时达标**（完成）—— 依赖：步骤 3、4
   - 验收：Ultra 上以 release 构建（`-c release -Xswiftc -enable-testing`）跑 `ObjCStructFieldNameAcceptanceTests`：进程内 `.local` 引擎打印 Foundation 的 `CGPoint`（`double x;`）、QuartzCore 的 `CATransform3D`（`double m11;`）、CoreFoundation 的 `_NSRange`（`unsigned long long location;`）；有歧义的不借名由库的 `structDefinitionIgnoresAmbiguousSuppliedNames` 在真实的 Foundation 上验证，RV 走的是同一个构建器；引擎收集完之后第一次打印结构体与第二次的耗时差 ≤ 0.25 秒；另在同一进程里单独量一次串行收集整份 cache，≤ 2.5 秒 → 退出码 0，测试输出记下实际耗时。提前开始收集由步骤 3 的 `factoryStartsHarvestWithItsFirstSectionBuild` 验证。Ultra 上开着用户的 RuntimeViewer，命令行会连到那个 App，所以不用命令行验收。
   - 证据：Ultra（开跑前 1 分钟负载 4.97），RV `a0f008ef`，release，`RUNTIMEVIEWER_STRUCT_FIELD_NAME_ACCEPTANCE=1 … swift test --skip-build -c release -Xswiftc -enable-testing --filter ObjCStructFieldNameAcceptanceTests` → 退出码 0，`Test run with 1 test in 1 suite passed`。
     载入三个镜像 4.313 秒后引擎的收集已结束（再等 0.000 秒），收完后第一次打印比第二次多 0.003 秒；单独串行收集 4,115 个镜像 1.581 秒；三个结构体的字段名都对。

## 实测结果

完整验证在 Ultra（macOS 27.2.1）上，RV `e3766d1b` 加 MachOObjCSection 功能分支（包级测试经 `swift package edit` 接入，App 经临时 workspace 接入）：

| 项目 | 结果 |
|---|---|
| RuntimeViewerCore 全量测试（debug，跑时 1 分钟负载 113–136） | 四个测试 target 都有汇总行；失败的 6 个套件逐个单独重跑：4 个通过，`IndexRemovalMemoryTests` 是本分支引起的（已修，见下），`RelationshipsEquivalenceSnapshotTests` 在 `next`（`963753fa`）上以同样的 4 行差异失败，是基线既有 |
| RuntimeViewerPackages 的 AppCore、AppUI 测试（debug） | 失败的套件都在既有红灯清单里；满载才红的 6 个逐个单独重跑全过，低负载也红的 3 个（`TitleActivityIndicatorTests`、`FindCrossReferenceTests`、`RuntimeBackgroundIndexingAlwaysIndexEngineTests`）是基线既有 |
| App（`RuntimeViewer macOS`，Debug，`CODE_SIGNING_ALLOWED=NO`） | `** BUILD SUCCEEDED **`，493 秒 |
| `IndexRemovalMemoryTests` 修复后（RV `8dff3603`） | 通过，删掉 AppKit 的索引还回 94%（基线 91%） |

| 实测 | 数字 |
|---|---|
| 串行收集整份本机 cache（4,115 个镜像，release） | 1.58–1.72 秒（Ultra） |
| 并发收集（16 / 64 / 256 个一批） | 2.0–2.6 秒，比串行慢（上游锁） |
| 收集结果的常驻内存 | 约 22 MB（同一测试步骤下，本分支 46 MB 对基线 24 MB，debug） |
| C1：载入三个镜像后再等收集 | 0.000 秒（已在载入期间收完） |
| C1：收完后第一次打印结构体比第二次多 | 0.003 秒 |
| 抽样 12 个框架的缺名定义 | 124 个里补回 35 个，0 个歧义 |

本机（公司那台，M1 Max）按规矩不编译这几个工程，没有量。

**合进 `next` 后的落地验证**（2026-12-15，Ultra，Xcode 27.2）：0131–0134 四篇与起始页最近对象的修复一起合进 `next`，MachOObjCSection 改钉推送后的 `next`。

- `RuntimeViewer-Debug.xcworkspace` 的 `RuntimeViewer macOS`（Debug-arm64e）与 `RuntimeViewer iOS`（generic iOS Simulator）、`RuntimeViewer-Local.xcworkspace` 的 `RuntimeViewer macOS`（Debug，编译参数带 `-DSwiftDisassembler`）都 `BUILD SUCCEEDED`。
- 开源工作区按 CI 的方式从空白解析（不带锁文件），编 `RuntimeViewer macOS`（Debug）`BUILD SUCCEEDED`，日志里没有出现 swift-disassembler。
- 官方配置（`--traits SwiftDisassembler`）的 AppCore 与 AppUI 全量：1,276 条与 386 条，与上面的 App 构建同时跑，13 个套件有失败。逐个单独重跑，只有 `TitleActivityIndicatorTests` 悬停时副标题那条仍红，它在基线上就红；其余 12 个套件全过。
- 合并时改过的 `RuntimeObjectActionTests`，连同 `IndexingSettingsFooterTests`、`CrossReferenceAvailabilityTests`，在开源与官方两种配置下单独跑都通过。

## 后续项

- **并发收集**：MachOKitExtensions 去掉地址换算上的全局锁之后，再把收集改回分批并发，Ultra 上 28 核应能压到零点几秒。

- **在 iOS 上实测收集**：iOS、visionOS 的进程内引擎若读得到 cache 文件，每次启动后第一次建 section 就会在设备上收集整份 cache（约 22 MB 常驻），耗时与内存还没在设备上量过（要模拟器或真机）。

- **现有测试的耗时**：每个测试进程第一次建 section 时会真的收集一次整份 cache（debug 下约 9 秒 CPU，进程内共用）；要压缩时给那些 factory 注入空的收集闭包。
- **按需开启的两份验收**：`ObjCPrintTimingAcceptanceTests` 第一次语料构建会包含等收集的时间，`SearchBatchMemoryAcceptanceTests` 的读数会多出收集结果的常驻内存；下次拿它们与本分支之前的结果比较时，先等引擎的收集结束再计时、计量。

- **匿名结构体与 typedef 名**：用 SDK 与 AppleOSS 的头文件生成类型库，按编码形状认出 `audit_token_t`、`NSDecimal`，把 `struct __CFString *` 写成 `CFStringRef`。要离线生成并随 App 发，另起提案。
- **swift-section 用上收集结果**：它的 `objc` 子命令在 `--dyld-shared-cache` 模式下也能整份 cache 收集一次，在 MachOSwiftSection 仓库做。
- **读不到 cache 文件的进程**：改从内存里映射的 cache 读（`MachOImage`），等 iOS 注入载荷真有需要时再做。
- **内联展开的具名结构体**（全是位域、不单独列出的那些）也借名字。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-15 | Created as Draft | 头文件里的结构体字段多是 `x0`、`x1`。先做不依赖外部数据的一步：从整个 shared cache 的实例变量编码借名字；靠头文件的匿名结构体与 typedef 名留给下一份提案。 |
| 2026-12-15 | 可选工序：用了带验收、做小实验，没用独立方案对比 | 用户选择。 |
| 2026-12-15 | 只收 shared cache 的镜像，结构体打印等收集完 | 输出只由 cache 决定、第一次打印就是最终结果，不必加数据变化事件与语料 variant。 |
| 2026-12-15 | 不存派生数据 | 小实验串行 1.6 秒、峰值内存 48 MB，不值得新增按系统存放的产物。 |
| 2026-12-15 | 同一 tag 与布局有两套以上字段名时不借 | 实测有 5 个；错的名字比 `x0` 更误导。 |
| 2026-12-15 | 本进程的引擎从文件读本机 cache | 小实验量的就是这条路，文件引擎也走同一条；从内存读留作后续项。 |
| 2026-12-15 | 否：从已经索引过的镜像动态借 | 结果取决于用户的打开顺序，同一个结构体前后打印不同，还会把旧文本留在缓存与派生数据的语料里。 |
| 2026-12-15 | 一份提案放在 RuntimeViewer，MachOObjCSection 的提案索引加 cross-repository 一行 | 沿用 0127 等跨仓库改动的做法。 |
| 2026-12-15 | 用户批准，开始实现 | 状态改 Accepted。 |
| 2026-12-15 | 实现方式：每步交给新开的 subagent，按提案跑验收并写证据 | 用户选择；会话上下文已长，跨两个仓库并远程构建。 |
| 2026-12-15 | `ObjCFieldNameIndex` 公开遵循 `Equatable` | 第 3 步要在 RuntimeViewer 里比较并发与串行收集的结果，跨包拿不到 `@testable`。 |
| 2026-12-15 | 全是位域的定义在收集时就不记；不含引号或不含 `{` / `(` 的编码不解码 | 查询本来就不借位域定义，收集时跳过省内存；这类编码里不可能有带名定义。 |
| 2026-12-15 | 收集按来源分派：`MachOFile` 直接读只读数据，`MachOImage` 依次经 `class_ro_t`、`class_rw_t`、`class_rw_ext_t`，其他来源退回 `objcClassInfo(.headerDump)` | 只读实例变量列表，与 `MachOImage` 读类信息的路径一致；测试核对进程内与文件里的 Foundation 结果相同。 |
| 2026-12-15 | C1 的首次等待改在 release 构建下量 | debug 构建串行收集整份 cache 要 9.4 秒、release 只要 1.74 秒；用户拿到的是 release，debug 的数字不代表产品。 |
| 2026-12-15 | 本镜像的收集只取 `prepare()` 已解码的实例变量类型（普通类与补充类），借名放在私有的 `CStructOrUnion.namingFields(isStruct:from:)` | 不再读一遍镜像；方法、属性、category 的编码不带字段名。 |
| 2026-12-15 | `ObjCEvolutionInterfaceBuilder` 不传外来结果 | 合并头文件只多出本镜像嵌套定义带来的名字，与提案「API 快照、diff 与演进合并头文件不借名」一致；库的两份文档写明。 |
| 2026-12-15 | 钉住 MachOObjCSection 的新版本挪到收尾 | RV 按 `branch: "next"` 依赖它，要先把库的功能分支合进并推送库的 `next`，开工授权不包括推送集成分支；第 4 步改用临时 workspace 验证 App 编得过。 |
| 2026-12-15 | 本进程的目录读 `FullDyldCache.cachedHost`，按 install name 去重 | 进程共用的那一份打开结果，不把 cache 的几十个文件再映射一遍；去重与文件目录一致。 |
| 2026-12-15 | 语料打印里所有 C 种类都先等收集；内容区只在 struct 与 union 两个分支等 | 语料与内容区读起来一致；C 种类目前只有这两种。 |
| 2026-12-15 | `RuntimeObjCSection.factory` 改为 `nonisolated let`（internal）；计时用 `DispatchTime` | 语料打印在另一个文件里也要拿收集结果；包最低支持 macOS 10.15，`ContinuousClock` 要 macOS 13。 |
| 2026-12-15 | 收集结束的日志只记镜像数、耗时和是否收到带名定义 | `ObjCFieldNameIndex` 只公开 `isEmpty`，为一条日志不值得加公开的计数。 |
| 2026-12-15 | 第 1 轮自审：1 条一般、5 条建议，修 3 条、不修 3 条 | 裁决见 [KnownIssues](../KnownIssues/2026-12-15-objc-struct-field-names-review-findings.md)；C1 的歧义一项改由库的渲染测试在真实的 Foundation 上验证，cache 里没有已知的、某个镜像列出且有歧义的定义。 |
| 2026-12-15 | 改为串行收集，引擎第一次建 section 时就在后台开始；C1 的目标从「首次多等 ≤ 1 秒」改为「收集 ≤ 2.5 秒、收完后打印不再多等」 | C1 实测首次多等 2.56 秒：并发被上游的全局锁拖得比串行还慢，读内存里的 cache 更慢。用户在三个做法里选了这个（另两个：照旧首次打印时串行收、接受约 2 秒等待；先去上游去掉锁）。代价是每个引擎进程即使不看结构体也多花约 1.6 秒 CPU。 |
| 2026-12-15 | 否：读内存里映射的 cache（`MachOImage`）代替读文件 | 实测串行 2.71 秒、并发 2.2 秒，都比读文件串行的 1.6 秒慢。 |
| 2026-12-15 | 同一进程里读同一份 cache 的引擎共用一次收集，按 cache 的 UUID 区分，结果常驻到进程结束 | 改成提前收集后，测试进程里几十个引擎各收一遍，全挤在上游那把锁上、回归跑不完；正式 App 里也有一个进程带几个引擎的情况。结果只由 cache 决定，共用不改变输出。 |
| 2026-12-15 | 目录交出 `RuntimeSharedCacheImageFiles?`（文件加主 cache UUID），不另加一个交 UUID 的要求 | 两个要求可能对不上；没有 cache 时为 `nil`。配对本机 cache 的文件引擎因此与本机引擎共用一次收集。 |
| 2026-12-15 | 进程级的表写成不带实例的 enum，状态放在 `private static` 的 `Mutex` 里，不走 `@Dependency` | 项目要求走 `@Dependency` 的是 `static let shared` 式的 singleton，RuntimeViewerCore 不依赖 swift-dependencies；`RuntimeDerivedData`、`RuntimeTypeNames` 的进程开关是同样写法；测试要换收集就给 factory 注入闭包，不经这张表。 |
| 2026-12-15 | 整体自审三轮：第 2 轮修好结果上报，第 3 轮只改文档；共 13 条，修 9 条、不修 4 条 | 裁决见 [KnownIssues](../KnownIssues/2026-12-15-objc-struct-field-names-review-findings.md)；最后一轮的两处文档修改没有再经审查。 |
| 2026-12-15 | 实现完成，待用户看过后收尾 | 文档已同步：用户手册 Reading Interfaces、RuntimeViewerCore 模块地图、MachOObjCSection 的使用指南与实现说明、两边的提案索引；没有新术语，不另写实现说明或使用指南（库的两份文档已覆盖借名规则）。收尾时还要把 MachOObjCSection 合进它的 `next`、钉住新版本。 |
| 2026-12-15 | Implemented | 用户看过后要求收尾。MachOObjCSection 的 `next` 推送后，RV 六个锁文件里的 MachOObjCSection 改钉它，Debug、Distribution 工作区与包级构建从此不再需要本地检出；合进 `next` 后的验证见「实测结果」。配套文档登记为用户手册、模块地图与库的两份文档，不另写；没有新术语 |
