# 0127 - 索引瘦身：ObjC 成员打印时才解析，Swift 符号索引紧凑存放

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-09
- **最后更新**: 2026-12-11
- **所属愿景**: 无
- **关联提案**: [0124 依赖镜像为搜索建完语料就放掉索引](0124-corpus-first-search-indexing.md)、[0065 降低引擎进程的常驻内存](0065-engine-resident-memory.md)、[0083 语料用一次性的 Swift section 打印](0083-throwaway-corpus-swift-section.md)；MachOSwiftSection 的 [0001](https://github.com/MxIris-Reverse-Engineering/MachOSwiftSection/blob/next/Documentations/Evolutions/0001-symbol-name-offsetization.md)、[0002](https://github.com/MxIris-Reverse-Engineering/MachOSwiftSection/blob/next/Documentations/Evolutions/0002-declaration-model-descriptor-slimming.md)、[0003](https://github.com/MxIris-Reverse-Engineering/MachOSwiftSection/blob/next/Documentations/Evolutions/0003-symbol-row-bucket-flattening.md)（符号名、声明模型、行号桶三次瘦身）；swift-demangling 的 [0001](https://github.com/MxIris-Reverse-Engineering/swift-demangling/blob/next/Evolutions/0001-node-store-arena.md)（节点 arena）、[0010](https://github.com/MxIris-Reverse-Engineering/swift-demangling/blob/next/Evolutions/0010-appendable-shared-node-store.md)（可追加的共享节点存储）
- **实现分支 / PR**: 每个仓库各一条 `feature/index-memory-slimming`（swift-demangling、MachOKitExtensions、MachOSwiftSection、MachOObjCSection、RuntimeViewer），从各自的 `origin/next` 切出，worktree 在各仓库的 `.worktrees/<仓库名>-IndexMemorySlimming`
- **配套文档**: 实现说明在各上游——MachOObjCSection 的 [ObjC 渲染与索引的实现](https://github.com/MxIris-Reverse-Engineering/MachOObjCSection/blob/next/Documentations/Internal/ObjCRenderingAndIndexingImplementation.md)（「索引只留记录，成员打印时才解析」一节）与[命令行指南](https://github.com/MxIris-Reverse-Engineering/MachOObjCSection/blob/next/Documentations/Guides/ObjCSectionCommandLine.md)（旧接口到新接口的对照）、MachOSwiftSection 的 [SwiftSymbolIndexStore](https://github.com/MxIris-Reverse-Engineering/MachOSwiftSection/blob/next/Documentations/Internal/Modules/SwiftSymbols/SwiftSymbolIndexStore.md) 与[符号索引内存优化](https://github.com/MxIris-Reverse-Engineering/MachOSwiftSection/blob/next/Documentations/Internal/SymbolIndexStoreMemoryOptimization.md)、MachOKitExtensions 的 [SymbolIndex](https://github.com/MxIris-Reverse-Engineering/MachOKitExtensions/blob/main/Documentations/Internal/SymbolIndex.md)、swift-demangling 的 [NodeStoreArena](https://github.com/MxIris-Reverse-Engineering/swift-demangling/blob/next/Documentations/NodeStoreArena.md)；用户手册 [Indexing and Derived Data](../Wiki/Indexing-and-Derived-Data.md) 的内存数字；自审记录 [2026-12-10-index-memory-slimming-review-findings](../KnownIssues/2026-12-10-index-memory-slimming-review-findings.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

语料优先（[0124](0124-corpus-first-search-indexing.md)）之后，为搜索准备的依赖镜像打印完语料就放掉索引，可仍然留着索引的镜像——根、Always Index 的、用户打开的、shared cache 之外的，以及打开「Keep Indexes of Dependencies」后的全部依赖——每个镜像的索引还是很大，为搜索准备时的峰值也由它决定。本提案瘦身上游库里的索引结构，对外输出只有一处变化：image 模式下 ObjC 打印读的是打印那一刻的运行时状态（见「用户可见变化」）。两部分：**ObjC 一侧**，`ObjCInterfaceIndexer` 不再为每个类常驻完整的 `ObjCClassInfo`（全部方法、属性、ivar、递归展开的协议，连同父类链），只留轻量记录（名字、类记录、父类名、协议名、是否 Swift 类、导出状态）；完整信息在打印、取成员地址时按原来的解析路径现解析，建语料这类批量打印期间用一个一次性的父类缓存，用完即放；单个对象的打印（内容区、导出）共用一个闲置约 2 秒即释放的会话，不设常驻缓存。**Swift 一侧**五项不改行为的存储收紧：符号偏移字典换成排序后平铺的数组、反解根节点下标换成 `[UInt32]`、单行符号表改成一次分配、声明模型里少用的成员数组装进按需分配的盒子、按种类的行表收紧容量。改动跨 swift-demangling、MachOKitExtensions、MachOSwiftSection、MachOObjCSection 与 RuntimeViewer；验收线是 5 层依赖全部保留索引时引擎进程的常驻量降到原来的 70% 以下，Swift 接口、成员地址、关系逐字节不变，ObjC 头文件与 Find 语料只在被 Swift 运行时改写过的类的 ivar 上不同。

## 动机

**语料优先之后，索引大小还决定着三件事**（0124 的检查点 C1，Ultra 上测试进程里 457 个镜像）：

| 场景 | 现在 |
|---|---|
| 全部保留索引（`.index` 批次，等同打开「Keep Indexes of Dependencies」） | 结束时 malloc 在用 364.1 MB |
| 第一次为搜索准备（建索引 → 打印语料 → 放掉索引） | 结束 100.1 MB，批次中峰值 225.1 MB |
| 根与用户打开的镜像 | 每个镜像的索引留到引擎停止：SwiftUI 约 63 MB、SwiftUICore 51、Foundation 约 40、AppKit 26 |

内存小的 Mac 上，用户打开十来个大框架就是几百 MB；为搜索准备时几个镜像并发建索引，峰值也跟着每个镜像索引的大小走。

**索引里是什么**（2026-12-08 实测：公司那台 Mac Studio，RuntimeViewer 3.0.0 的 CLI host 加载 TextEdit 往下 5 层依赖的 556 个镜像、全部保留索引，malloc 在用 574 MB；`heap` 按类型汇总在 `/Volumes/RE/.AgentScratch/claude/RVMemory-20261208/heap-depth5.txt`，内存图同目录 `cli-host-depth5.memgraph`）：

| 持有者 | 大小 | 说明 |
|---|---|---|
| `Swift.StringStorage` | 123.3 MB（157 万个） | 62% 挂在 ObjC 的 info 结构下：方法名与类型编码 36%、属性 12%、ivar 6%、其他 8%；Swift 声明与索引 14%；RuntimeViewer 自己 9% |
| `[ObjCMethodInfo]` | 74.9 MB | 每个类的全部方法，容量平均是元素数的 1.4 倍 |
| `StoreBuffer<CompactNode>` | 43.3 MB | 全部 Swift 符号的反解树（本提案不动，见非目标） |
| `[Int: SymbolRowBucket]` | 37.2 MB（163 个） | 符号偏移字典，每项实占约 40 B，有效数据 12 B |
| `[UInt32]` | 36.9 MB | 按名字排序的行号、按种类的行表等 |
| `ExtensionDefinition` | 26.8 MB（8.4 万个 × 320 B） | ≥ 94% 的扩展成员数组全空 |
| `[SymbolRow]` | 19.6 MB | 符号表的行 |
| `TypeDefinition` | 15.1 MB（3.4 万个 × 448 B） | 同上，成员数组多数为空 |
| `[ObjCPropertyInfo]` / `[ObjCClassInfo]` / `[ObjCIvarInfo]` / `[ObjCProtocolInfo]` | 14.6 / 11.1 / 8.5 / 4.7 MB | 每个类的完整成员 |
| `[NodeStore.NodeIndex?]` | 7.7 MB | 每行一个根节点下标，Optional 让 4 B 变成 8 B |

ObjC 一侧的完整信息（数组 114 MB 加约 73 MB 字符串）占了总量的三分之一，可建完索引之后只有打印接口、建语料、取成员地址三处要读全部成员，而且一次只读一个对象（见「前期调研」）。其余读者——对象列表、继承链、关系、导出状态——只要名字。

## 前期调研

**ObjC 索引现在怎么存**（MachOObjCSection，`next` 的 `34d2380`，即 RuntimeViewer 钉的版本）

- `ObjCInterfaceIndexer` 常驻 `classes`、`suppliedClassGroups`、`protocols`、`categories`、`structs`、`unions`、导出状态与 `storedExportIndex`（`Sources/ObjCIndexing/ObjCInterfaceIndexer.swift:138-159`）。
- `ObjCClassGroup = (objcClass: any ObjCClassProtocol, info: [ObjCClassInfo])`（`:68`）：`info` 是父类链，`info[0]` 是类自己、后面一路到根类（`:351, 635-676`）。父类缓存 `classInfoCache` 只在一次 `prepare()` 内有效（`:255`），所以别的镜像里的父类（`NSObject`、`NSView`）每个镜像各存一份；同一镜像内靠 copy-on-write 共享。
- 解析用默认的 `.recursive` 选项（`Sources/ObjCMetadataSource/ObjCMetadataSource.swift:181-184`；`ObjCInterfaceIndexer.swift:496, 643, 666`）：类与 category 采纳的每个协议连同它继承的协议链都带全部成员展开，嵌在类与 category 下的约 35.7 MB、`protocols` 表里嵌套的约 14.7 MB（含字符串，`leaks --referenceTree` 统计）。
- 数组由 `compactMap` / `flatMap` 逐个 `append` 建成，不预留容量（`Sources/MachOObjCSection/Support/ObjCDump.swift:182-207, 431-465, 553-581`；标准库 `SequenceAlgorithms.swift` 的 `_compactMap` 与 `flatMap`），平均容量是元素数的 1.39–1.44 倍。
- 「prepare 后只读」的并发假设写在 `ObjCInterfaceIndexer.swift:58-60`（`@unchecked Sendable` 的理由）、`:170`、`:219`，以及 RuntimeViewer 的 `RuntimeObjCInterfaceIndexer.swift:100-114`、`RuntimeObjCSection+Corpus.swift:13-18`。

**谁读完整信息**

- 只要轻量字段：对象列表 `allObjects()` 读 `objcClass.isSwiftStable` 与名字（RuntimeViewer `Sections/ObjC/RuntimeObjCSection.swift:110, 394, 431`）；继承链 `classHierarchy` 读 `info.map(\.name)`（`:449-453`）；关系面板读 `info.first.protocols` 的名字与 `superClassName`（`Relationships/RuntimeTypeRelationshipsResolver.swift:329-331, 371, 545-548, 582-584, 695`）；协议精化表读协议名（`RuntimeObjCInterfaceIndexer.swift:225-232, 297-299`）；`ObjCDeclaredTypeNames` 读名字（MachOObjCSection `Sources/ObjCTypeIndexing/ObjCDeclaredTypeNames.swift:38-45`）。
- 要全部成员：打印 ObjC 头文件（`Sources/ObjCInterface/ObjCInterfaceBuilder.swift:178-242`；剥离 override 读父类成员名 `:290-330`；剥离协议遵循读递归协议的成员 `:308, 426, 559-572`；category `:504-528`）；建语料（RuntimeViewer `RuntimeObjCSection+Corpus.swift:23, 41-66`，`nonisolated`，同一镜像并发打印 `printingWidth` 个 family，`Search/Corpus/RuntimeInterfaceCorpusStore.swift:577`；同一对象先打印 `markedInterface` 再取 `memberDeclarations`，info 取了两次）；成员地址 `memberAddresses`（`RuntimeObjCSection.swift:351-380`，交叉引用、MCP、CLI 都经它）；批量的 `ObjCAPISnapshotBuilder`（`Sources/ObjCInterface/ObjCAPISnapshotBuilder.swift:26-39`）与 swift-section objc CLI（MachOSwiftSection `Sources/Commands/SwiftSectionKit/ObjC/ObjCAPIRequests.swift:254, 400`）。
- MachOSwiftSection 的 `ObjCInterfaceIndexerClassHierarchyProvider`（`Sources/Declaration/SwiftIndexing/ObjCInterfaceIndexerClassHierarchyProvider.swift`）要整条 info 链，但 RuntimeViewer 与 MachOSwiftSection 都不调用 `registerObjCClassHierarchyProvider`（`SwiftDeclarationIndexer.swift:228`）；Swift 侧的 `@objc` / override 识别实际用的是 `Sources/Analysis/SwiftObjCInterop/ObjCClassMethodIndex.swift`（按类偏移懒读、按定义镜像记住 selector 集合）。Generated Interface 走 MachOSwiftSection 自己的 `objcImportedClassDefinition`，不读 ObjC 索引。

**prepare 从完整信息派生、必须照旧算出的**

- 关系事件：类名、父类名、采纳的协议名、`isSwiftStable`（`ObjCInterfaceIndexer.swift:372-392`），category 的目标类名与协议名（`:597-606`）。
- struct / union：从 ivar、属性、方法的类型编码里收集（`:261-314, 394-401, 504-505, 565-566`）；类只收自身成员，协议只收 required 成员、不收 optional。
- 导出状态与 export index（`:354, 609-616`）；supplied class（`Sources/ObjCIndexing/ObjCSuppliedClass.swift:39-64, 86-100`，按名字拼父类链 `:462-481`；RuntimeViewer 不传）。

**事后能不能重新解析**

- `objcClassInfo(of:options:)` 只要 `machO` 加类记录值；`ObjCClass64` 只有 layout 与 offset，不引用 `machO`（`Sources/MachOObjCSection/Model/Class/ObjCClass64.swift:13-31`）。父类经 `objcSuperClass(of:)` 逐跳，返回 `(ResolvedSource, Class)`，可能落到别的镜像（`ObjCMetadataSource.swift:79`）。
- 进程内 `MachOImage`：镜像一直映射着，随时可重解析。文件模式：`RuntimeFileImageCatalog` 打开的镜像一直保留（RuntimeViewer `Images/RuntimeFileImageCatalog.swift:44-47`），section 也持有 `machO`；独立文件的父类链本来就断，同一个 dyld cache 里能跨镜像。
- 库内的共享状态有锁（`Util/DyldCacheImageLookup.swift`、`OwnerAttachedValues.swift`）；现有的并发打印语料本来就在打印时读 `machO`（`ObjCInterfaceBuilder.swift:277-283`）。

**Swift 一侧各项**

- 符号偏移字典：`SweptSymbolTable.rowsByOffset: [Int: SymbolRowBucket]`（MachOKitExtensions `Sources/Symbols/MachOSymbols/SymbolSweep.swift:166, 234, 340-365`，`@_spi(Internals) public`），交给 MachOSwiftSection 的 `Storage.symbolRowsByOffset`（`Sources/Symbols/SwiftSymbols/SwiftSymbolIndexStore.swift:166`）。读者：`SymbolIndexStore.swift:171, 196`、`CPlusPlusSymbols/CPlusPlusSymbolIndexStore.swift:75, 169`（`:75` 按 `canonicalOffset == offset` 滤掉旧行）、`SwiftSymbolIndexStore.swift:532, 597, 1160, 1523`。同一偏移下的行按插入顺序；同名符号「最后一次为准」只改行的偏移（`SymbolTable.swift:269-272`），旧偏移的桶里这一行还在；文件模式下原始值与换算偏移不同时登记两份（`SymbolSweep.swift:349-354`）。`SymbolRowBucket.swift` 的注释承诺输出逐字节相同。
- 单行 `SymbolTable`：MachOSwiftSection 的 `731659ce`（2026-08-02）引入，声明模型持有的符号「拆」成单行表，为的是不钉住整张表、卸载索引时能回收每个镜像约 20 MB；`Tests/SwiftInterfaceTests/SymbolTableRetentionTests.swift` 钉着。调用点 `DemangledSymbol.swift:94`、`MemberDefinitionBuilder.swift:51, 126, 181, 234`、`TypeDefinition+MemberIndexing.swift:58-59`、`StandInMemberSymbolBuilder.swift:140, 187`。5 层依赖里约 3 万个，每个 4 次分配（表本身、单行 `rows`、单元素 `rowsSortedByName`、名字缓冲）共约 8.5 MB。0124 让放掉依赖的索引成为常态，回收这一条比当初更重要。
- `rootNodeIndexByTableRow: [NodeStore.NodeIndex?]`（`SwiftSymbolIndexStore.swift:286, 329, 400`；读者 `:536, 577, 764, 780, 846, 1071`）：Release 下 `NodeIndex` 是一个 `UInt32`（Debug 多一个 `UInt16` 来源标签），`Optional` 后跨距 8。`NodeIndex.init(rawValue:)` 是 swift-demangling 的 internal（`Sources/Demangling/Store/NodeStore.swift:50-57`）。
- `symbolRowsByKind: OrderedDictionary<Node.Kind, [UInt32]>`（`SwiftSymbolIndexStore.swift:306, 391, 426`）几乎列了全部行；`moduleNamesInAllSymbols`（`:1069`，决定 import 顺序）、公开的 `allSymbols`、`symbolsByKind`（`:1047, 1088`）要全部种类，只能收紧容量（约 1.5 MB）。
- `ExtensionDefinition`（`Sources/Declaration/SwiftDeclaration/Model/Definitions/ExtensionDefinition.swift:19-118`）：14 个数组、3 个 `NodeReference` 系、`ProtocolConformanceDescriptor?`、`generatingMacro`、`objcImplementation` 与 4 个 `Bool`；`index(in:)` 才填的 10 个成员数组在 ≥ 94% 的实例上为空（全图只有 4,472 个 `[OrderedMember]`，定义约 12 万个）。`types`、`protocols` 在构建时就写（`SwiftDeclarationIndexer.swift:604-615, 695`）。`TypeDefinition`（`TypeDefinition.swift`）同理有 9 个数组与 2 个 `DemangledSymbol?`。成员是 `public package(set)`，写入方只有它们自己的 `index` / `merge` 与 `SwiftDeclarationIndexer`；`Tests/SwiftIndexingTests/DeclarationModelInstanceSizeTests.swift` 卡着 320 / 448 的上限。

**前人做过的**

- MachOSwiftSection 0001（符号名改存字符串表偏移）、0002（声明模型瘦身）、0003（行号桶）与 `Documentations/Internal/SymbolIndexStoreMemoryOptimization.md`、`DeclarationModelMemoryFootprint.md`。0003 否决过「把所有桶平铺成一条大数组」，理由是改动面大三倍，写明「profiling 证明后再升级」——上表的 37 MB 就是这份证明。
- swift-demangling 0001（节点 arena）、0010（可追加的共享节点存储）；`NodeStoreBuilder.freeze()` 有意不收缩容量（`NodeStoreBuilder.swift:235, 281`），预留系数比校准语料多留约 4%。
- MachOSwiftSection 的 `ObjCClassMethodIndex` 是「按类偏移懒读、按定义镜像记住结果」的现成先例。

**验证过什么**

- **字符串归属**：对 depth5 内存图跑 `leaks --referenceTree --groupByType`，按每个 `StringStorage` 的直接父节点类型汇总（全量，不是抽样），得上表的比例；内存图里没有字符串内容，分不出方法名与类型编码各占多少；挂在符号偏移字典下的 4.9 MB 是保守扫描撞上的陈旧指针，属疑似误归属。
- **小实验：ObjC 按需解析慢多少** —— 做法：在 MachOObjCSection 的测试里，对 Foundation、AppKit、CoreData（进程内 `MachOImage`）量今天的 `prepare()`、带常驻 info 打印每个类，以及按需解析的三种情形；Release，Ultra。结论：打开单个类不缓存也够快（AppKit 最慢的 1% 为 3.2 ms）；建语料时要一个这一轮共用的父类缓存，有它只比今天多 7–13%，没有则多 29–46%。证据：`OBJC_ON_DEMAND_SPIKE=1 queued-build swift test -c release --skip-build -Xswiftc -enable-testing --filter ObjCOnDemandParsingSpikeTests` → 退出码 0，

  | | Foundation | AppKit | CoreData |
  |---|---|---|---|
  | 类 | 891 | 2773 | 481 |
  | 今天的 `prepare()` | 229.0 ms | 699.7 ms | 72.8 ms |
  | 带常驻 info 打印每个类 | 754.2 ms | 4854.5 ms | 345.4 ms |
  | 只解析类本身（递归协议 / 只要协议名） | 50.6 / 40.4 ms | 204.4 / 147.4 ms | 24.9 / 20.3 ms |
  | 连父类链解析每个类，不缓存 / 一轮共用缓存 | 290.8 / 102.2 ms | 2550.8 / 379.2 ms | 147.4 / 52.6 ms |
  | 打开一个类（连父类链、不缓存）p50 / p90 / p99 / max | 286 / 574 / 708 / 783 µs | 346 / 2420 / 3201 / 4263 µs | 277 / 441 / 687 / 770 µs |
  | 建语料多花（一轮共用缓存 ÷ 今天的 prepare + 打印） | +10% | +7% | +13% |

  分支 `spike/upstream-index-slimming-objc-on-demand`（Ultra 本地的 MachOObjCSection，未推送）。
- **小实验：同一镜像并发解析是否安全** —— 做法：同上三个镜像，每个类各开一个任务并发调 `objcClassInfo(of:options:)`，与逐个解析的 `ObjCClassInfo`（`Equatable`）比对，连跑三轮；另用 `--sanitize=thread` 编 Debug 再跑一遍。结论：结果一致，没有数据竞争。证据：Release 与 TSan 两次运行都打印 `891 / 2773 / 481 classes parsed from many tasks three times, 0 differing from the serial parse`，TSan 的 `WARNING: ThreadSanitizer` 计数为 0，退出码 0。分支同上。
- **被否的几条**：
  - 「协议只存名字（`.headerDump`）」不能单做：剥离协议遵循读的正是那份展开的协议成员；改成按名字去 `protocols` 表查，又可能查到别的镜像里内容不同的同名协议，输出会变。
  - `NodeStoreBuilder.freeze()` 收容量：有意不收缩，冻结后的 `NodeStore` 没有用量统计，量不出能省多少。
  - `symbolRowsByKind` 只留查询的种类：会改公开查询（`symbols(of:)`、`allSymbols`）的结果与 import 顺序。
  - 「不再拆单行符号表」：会让卸载索引后回收不了整张表，正是 `731659ce` 修掉的问题。

## 提议方案

### ObjC：索引只留轻量记录，完整信息打印时才解析（MachOObjCSection）

- **常驻的只有记录**：类记 `ObjCClassRecord`（名字、类记录值、父类名、采纳的协议名、`isSwiftStable`），协议记 `ObjCProtocolRecord`（名字、协议记录值、采纳的协议名），category 记 `ObjCCategoryRecord`（唯一名、记录值、目标类名、协议名），supplied class 记 `ObjCSuppliedClassRecord`；struct / union 表、导出状态与 export index 照旧。`ObjCClassGroup` 等四个带 `info` 的元组 typealias 与返回它们的查询删掉。
- **prepare 照旧逐个完整解析一次**，用今天的 `.recursive` 选项与同一段代码：从解析结果里按原来的顺序、读原来的字段算出关系事件、struct / union、导出状态，然后只留记录、丢掉 info。prepare 不再需要父类的完整信息（struct 收集只读类自身成员，关系只要父类名），所以也不再解析父类链；它的峰值从「整个镜像的全部 info」降到「一个类」。
- **按需解析**：`classInfoChain(forName:in:)`、`suppliedClassInfoChain(forName:in:)`、`protocolInfo(forName:in:)`、`categoryInfo(forName:in:)` 用同一套 `.recursive` 解析加 `objcSuperClass` 逐跳，结果与今天 `prepare()` 存下的逐字节相同。轻量的 `superclassNames(ofClassNamed:)` 只沿父类指针读名字、不解析成员，供继承链与关系用。
- **一次性的解析会话 `ObjCResolutionSession`**：批量打印时由调用方建一个、传给每次解析，会话里按「定义镜像 + 记录偏移」缓存父类与协议的完整信息，会话释放即全部释放；线程安全（同一镜像并发打印的几个 family 共用一个）。不建会话时每次都现解析。**没有常驻的解析缓存**（用户决定）。
- **`ObjCInterfaceBuilder` 与 `ObjCAPISnapshotBuilder` 改走按需解析**：打印接口时取类的 info 链、category 与协议的 info，可选地带一个会话；`ObjCAPISnapshotBuilder.module()` 整轮共用一个会话。
- **数组按元素数分配**：`ObjCDump.swift` 里建方法、属性、ivar、协议数组的几处先数后建或 `reserveCapacity`，按需解析出来的临时值与会话里的缓存都更小。

### ObjC：调用方跟上（MachOSwiftSection、RuntimeViewer）

- MachOSwiftSection：删掉没人注册的 `ObjCInterfaceIndexerClassHierarchyProvider` 与 `registerObjCClassHierarchyProvider`（用户决定）；swift-section objc 的 `ObjCAPIRequests`、`ObjCInterfaceSession` 与 `ObjCSuppliedClass+SwiftClassesWithoutClassObjects` 改读记录、批量请求建会话。
- RuntimeViewer：`RuntimeObjCSection` 的对象列表、`classHierarchy`、`RuntimeTypeRelationshipsResolver` 改读记录与 `superclassNames`；`memberAddresses` 现解析、不建会话；`interface` 现解析，经所在镜像闲置约 2 秒即释放的会话（第 10 步）；建语料时由 `RuntimeEngine.InterfaceCorpusPrinting`（每次语料构建一个，`Search/RuntimeEngine+Search.swift:345`）持有一个会话，传给 `RuntimeObjCSection.corpusPrint`，构建结束随它释放；`corpusPrint` 经会话让父类与协议每次构建只解析一次（类与 category 自身仍解析两次，见决策日志）。

### Swift：五项不改行为的存储收紧

1. **符号偏移表平铺**（MachOKitExtensions、MachOSwiftSection）：`[Int: SymbolRowBucket]` 冻结时换成 `SymbolRowOffsetTable`——按偏移排好序的偏移数组、每个偏移在行号数组里的结束位置（第一个偏移从 0 起）、连续的行号数组，查找用二分。每个偏移下的行序列原样保留（插入顺序，含「最后一次为准」后留在旧偏移下的行），文件模式下的两份键照旧登记。读者改走 `rows(atOffset:)`，不再碰字典。
2. **根节点下标改 `[UInt32]`**（swift-demangling、MachOSwiftSection）：swift-demangling 以 `@_spi(Storage)` 公开 `NodeIndex(rawValue:)` 与 `rawValue`；MachOSwiftSection 存 `[UInt32]`、`UInt32.max` 表示没有，读的地方换回 `NodeIndex?`。
3. **单行符号表一次分配**（MachOKitExtensions、MachOSwiftSection）：`SymbolTable` 加一种单行的存储形态，行与名字字节放在同一块分配里；拆表的语义与 `SymbolTableRetentionTests` 不变。
4. **按种类的行表收紧容量**（MachOSwiftSection）：冻结时把 `symbolRowsByKind` 的每个数组按元素数重建。
5. **声明模型的成员盒子**（MachOSwiftSection）：`ExtensionDefinition` 把 10 个成员数组（8 个成员数组加 `missingSymbolWitnesses`、`orderedMembers`）与 `generatingMacro`、`objcImplementation` 装进一个按需分配的 `final class`，`TypeDefinition` 把 9 个成员数组（8 个加 `orderedMembers`）与 2 个 `DemangledSymbol?` 装进同样的盒子；第一次写入非空值时才分配（扩展的成员有的在 `prepare()` 里就写入，不只 `index(in:)`），没有盒子时 getter 返回空值，`public package(set)` 的写法保留成计算属性，源码兼容；`DeclarationModelInstanceSizeTests` 的上限跟着收紧。

### 次序与发版

swift-demangling → MachOKitExtensions → MachOSwiftSection（Swift 五项）→ MachOObjCSection → MachOSwiftSection（跟上 ObjC）→ RuntimeViewer。Swift 一侧排在前面先落，与 ObjC 大改互不依赖。MachOObjCSection 照它的 fork 规则打 tag（`Documentations/README.md:64-75`），MachOKitExtensions 发下一个次版本；RuntimeViewer 对 MachOSwiftSection、MachOObjCSection、swift-demangling 钉 `next`，对 MachOKitExtensions 抬 `from:` 下限，根 `AGENTS.md` 的依赖下限段跟着改。开发期间 RuntimeViewer 经 `RuntimeViewer-Local.xcworkspace` 或包级 `USING_LOCAL_DEPENDENCIES=1` 编进本地检出。

### 非目标

- **Find 语料自身在内存里的存法**：另起一篇轻量档提案（2026-12-09 实测 AppKit 语料 47 MB：标记 16.8、正文 11.4、成员表 14.1 MB）。
- **常驻的 ObjC 解析缓存**：用户决定只在批量打印时用一次性会话；交互打开一个类实测 p99 3.2 ms，不需要。第 10 步给单个对象的打印加的会话闲置约 2 秒就释放，不是常驻缓存（见决策日志）。
- **改 swift-objc-dump 的模型**（字符串改成引用镜像里的原始数据）：破坏性最大，文件模式下映射的寿命难管；按需解析之后完整信息不再常驻，收益也小了。
- **反解节点存储 `StoreBuffer<CompactNode>`（43 MB）**：`freeze()` 有意不收缩，量不出余量，另行分析。
- **裁掉 `symbolRowsByKind` 的种类**：会改公开查询的结果。
- **不再拆单行符号表**：会让卸载索引后回收不了整张表。
- **关系搜索与交叉引用覆盖放掉了索引的镜像**：0124 的后续项，不在本篇。
- **文件模式下独立文件的父类链**：今天就断，本篇不改。
- **C++ section**：本来就按需建、不进索引。
- **导出走一次性会话**：`exportInterfaces` 在调用方进程里逐个对象经命令请求接口，会话跨不了进程；导出的 ObjC 部分按小实验推算会慢一些（AppKit 不缓存的解析约 2.6 s，对比打印约 4.9 s），在检查点 C2 实测并记下，不在本篇另加机制。**这一条后来撤销**：C2 实测导出的 ObjC 部分慢约 75%，用户决定在本篇解决，由第 10 步每个镜像闲置即放的会话处理（改后多 6–13%），见决策日志。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| RuntimeViewer `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/IndexOutputSnapshotTests.swift` · `IndexOutputSnapshot` | 新增 | 只在设了 `RUNTIMEVIEWER_INDEX_OUTPUT_SNAPSHOT_DIRECTORY` 时运行：对固定镜像集（Foundation、AppKit、CoreData、SwiftUI、libswiftCore）把 ObjC 头文件（默认选项与带标记）、Swift 接口、语料成员与正文、ObjC 成员地址、`classHierarchy`、关系表、struct / union 名写进目录 | 每一步对基线逐字节比对 | 1 |
| swift-demangling `Sources/Demangling/Store/NodeStore.swift` · `NodeIndex` | 修改 | `@_spi(Storage) public init(rawValue:)` 与 `rawValue` | MachOSwiftSection 要把下标存成 `UInt32` | 2 |
| swift-demangling `Tests/…/NodeIndexRawValueTests.swift` | 新增 | rawValue 往返 | 2 的行为 | 2 |
| MachOKitExtensions `Sources/Symbols/MachOSymbols/SymbolRowOffsetTable.swift` · `SymbolRowOffsetTable` | 新增 | 排序偏移 + 结束位置 + 行号的平铺表，`rows(atOffset:)` 二分 | 取代偏移字典 | 3 |
| MachOKitExtensions `Sources/Symbols/MachOSymbols/SymbolSweep.swift` · `SweptSymbolTable`、`TableAccumulator` | 修改 | 累积时仍用字典，冻结时转成 `SymbolRowOffsetTable`；`rowsByOffset` 换成 `rowOffsetTable`（`@_spi(Internals)`） | 同上 | 3 |
| MachOKitExtensions `Sources/Symbols/MachOSymbols/SymbolRowBucket.swift` | 删除或改为内部 | 只剩累积阶段用 | 同上 | 3 |
| MachOKitExtensions `Sources/Symbols/MachOSymbols/SymbolIndexStore.swift`、`Sources/Symbols/CPlusPlusSymbols/CPlusPlusSymbolIndexStore.swift` | 修改 | 读者改走 `rows(atOffset:)`；`:75` 的旧行过滤照旧 | 同上 | 3 |
| MachOKitExtensions `Sources/Symbols/MachOSymbols/SymbolTable.swift` · `SymbolTable` | 修改 | 加单行存储形态（行与名字一次分配），`detached…` 产出它 | 单行表 4 次分配 → 1 次 | 3 |
| MachOKitExtensions `Tests/MachOSymbolsTests/SymbolRowOffsetTableTests.swift` | 新增 | 同一偏移多行的顺序、旧偏移残留行、文件模式两份键、空表与边界 | 3 的行为 | 3 |
| MachOSwiftSection `Sources/Symbols/SwiftSymbols/SwiftSymbolIndexStore.swift` · `Storage`、`DemangledIndex` | 修改 | `symbolRowsByOffset` 换成 `SymbolRowOffsetTable`；`rootNodeIndexByTableRow` 改 `[UInt32]`；`symbolRowsByKind` 冻结时按元素数重建 | Swift 第 1、2、4 项 | 4 |
| MachOSwiftSection `Sources/Symbols/SwiftSymbols/DemangledSymbol.swift`、`Sources/Declaration/SwiftDeclaration/Indexing/Building/MemberDefinitionBuilder.swift`、`…/TypeDefinition/TypeDefinition+MemberIndexing.swift`、`…/Building/StandInMemberSymbolBuilder.swift` | 修改 | 拆表改用单行存储形态 | Swift 第 3 项 | 4 |
| MachOSwiftSection `Sources/Declaration/SwiftDeclaration/Model/Definitions/ExtensionDefinition.swift`、`TypeDefinition.swift` | 修改 | 成员数组装进按需分配的盒子，计算属性保留 `public package(set)` | Swift 第 5 项 | 4 |
| MachOSwiftSection `Tests/SwiftIndexingTests/DeclarationModelInstanceSizeTests.swift`、`Tests/SwiftSymbolsTests/SymbolIndexStoreFixtureTests.swift` 等读 `rootNodeIndexByTableRow` 的测试 | 修改 | 收紧实例上限；跟上新类型 | 4 的行为 | 4 |
| MachOSwiftSection `Package.swift` | 修改 | 抬 MachOKitExtensions、swift-demangling 下限 | 用新 API | 4 |
| MachOObjCSection `Sources/ObjCIndexing/ObjCClassRecord.swift`、`ObjCProtocolRecord.swift`、`ObjCCategoryRecord.swift`、`ObjCSuppliedClassRecord.swift` | 新增 | 四种轻量记录 | 常驻只留它们 | 5 |
| MachOObjCSection `Sources/ObjCIndexing/ObjCResolutionSession.swift` · `ObjCResolutionSession` | 新增 | 线程安全的一次性缓存，键是定义镜像 + 记录偏移 | 批量打印共用父类与协议 | 5 |
| MachOObjCSection `Sources/ObjCIndexing/ObjCInterfaceIndexer.swift` · `ObjCInterfaceIndexer` | 修改 | 第 5 步：加记录、`classInfoChain` 等按需解析与 `superclassNames`（旧字段暂留）；第 6 步：prepare 只留记录，删掉 `ObjCClassGroup` 等元组与 `classGroup(forName:)` 等查询 | ObjC 主体 | 5、6 |
| MachOObjCSection `Sources/MachOObjCSection/Support/ObjCDump.swift` | 修改 | 方法、属性、ivar、协议数组先数后建 | 容量多 40% | 5 |
| MachOObjCSection `Sources/ObjCInterface/ObjCInterfaceBuilder.swift` · `ObjCInterfaceBuilder` | 修改 | 打印时经索引器按需解析，可带会话；剥离 override 与协议遵循读按需解析的结果 | info 不再常驻 | 6 |
| MachOObjCSection `Sources/ObjCInterface/ObjCAPISnapshotBuilder.swift`、`Sources/ObjCTypeIndexing/ObjCDeclaredTypeNames.swift` | 修改 | 快照整轮一个会话；类型名读记录 | 同上 | 6 |
| MachOObjCSection `Tests/ObjCIndexingTests/ObjCOnDemandResolutionTests.swift` | 新增 | 按需解析的 info 链与旧 `prepare()` 存下的相等；会话里外结果相同；并发解析一致 | 5 的行为 | 5 |
| MachOObjCSection 其余读 `classGroup(forName:)` 等的测试 | 修改 | 改读记录与按需解析 | 6 删接口 | 6 |
| MachOSwiftSection `Sources/Declaration/SwiftIndexing/ObjCInterfaceIndexerClassHierarchyProvider.swift`、`SwiftDeclarationIndexer.swift` 的 `registerObjCClassHierarchyProvider` | 删除 | 没人注册 | 用户决定 | 7 |
| MachOSwiftSection `Sources/Commands/SwiftSectionKit/ObjC/ObjCAPIRequests.swift`、`ObjCInterfaceSession.swift`、`Sources/Declaration/SwiftIndexing/ObjCSuppliedClass+SwiftClassesWithoutClassObjects.swift` | 修改 | 读记录，批量请求建会话 | 跟上 ObjC 接口 | 7 |
| RuntimeViewer `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/RuntimeObjCSection.swift` | 修改 | 对象列表与 `classHierarchy` 读记录；`interface`、`memberAddresses` 按需解析 | 跟上 ObjC 接口 | 8 |
| RuntimeViewer `…/Sections/ObjC/RuntimeObjCSection+Corpus.swift`、`…/Sections/RuntimeObjCSectioning.swift` | 修改 | `corpusPrint` 收一个会话；父类与协议每次构建只解析一次 | 建语料用一次性缓存 | 8 |
| RuntimeViewer `…/Search/RuntimeEngine+Search.swift` · `InterfaceCorpusPrinting` | 修改 | 每次语料构建持有一个 `ObjCResolutionSession` | 同上 | 8 |
| RuntimeViewer `…/Sections/ObjC/RuntimeObjCInterfaceIndexer.swift`、`…/Relationships/RuntimeTypeRelationshipsResolver.swift` | 修改 | 协议精化与关系读记录、`superclassNames` | 跟上 ObjC 接口 | 8 |
| RuntimeViewer `RuntimeViewerCore/Package.swift`、六个 `Package.resolved`、`Tuist.swift`（若上游 target 有变） | 修改 | 抬 MachOKitExtensions 下限、更新各钉住的 revision | 用新版上游 | 8 |
| RuntimeViewer 根 `AGENTS.md`（依赖下限段）、`Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | MachOKitExtensions 新下限的理由；提案索引 | 文档同批 | 9 |
| RuntimeViewer `…/Sections/ObjC/RuntimeObjCIdleResolutionSession.swift`（新） | 新增 | 闲置即放的会话持有者：取用计数、最后一个用完后按闲置时长释放，时长可注入供测试 | 导出逐个打印时共用父类与协议 | 10 |
| RuntimeViewer `…/Sections/ObjC/RuntimeObjCSection.swift` | 修改 | 单个对象的 ObjC 打印经持有者取会话 | 同上 | 10 |
| RuntimeViewer `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/BackgroundIndexing/SearchBatchMemoryAcceptanceTests.swift` | 修改 | 语料批次的 35% 改对照 0124 记下的 364.1 MB | 用户决定保留 0124 的线 | 10 |
| RuntimeViewer `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/ObjCCorpusResolutionSessionTests.swift`（新） | 新增 | 会话随构建释放、带不带会话打印相同、继承链读记录 | 第 8 步的行为测试 | 8 |
| RuntimeViewer `…/RuntimeViewerCoreTests/RuntimeInterfaceCorpusVisibilityTests.swift` | 修改 | 不一致的 Swift 类现打一份语料条目、重新取显示再比 | 打印时状态下语料与显示不在同一时刻解析 | 8 |
| RuntimeViewer `…/RuntimeViewerCoreTests/ObjCPrintTimingAcceptanceTests.swift`（新） | 新增 | env-gated 的计时测试：AppKit 语料构建与逐个打印 ObjC 声明 | C2 与第 10 步的速度验收 | C2 |
| RuntimeViewer `…/RuntimeViewerCoreTests/ObjCIdleResolutionSessionTests.swift`（新） | 新增 | 闲置会话的共用、释放、延后、并发与不碰语料构建 | 第 10 步的行为测试 | 10 |
| RuntimeViewer `Documentations/ModuleMaps/RuntimeViewerCore/RuntimeViewerCore.md` | 修改 | 「打印一个对象的接口」第 4 条写上闲置会话 | 模块地图同批 | 10 |
| RuntimeViewer `Documentations/KnownIssues/2026-12-10-index-memory-slimming-review-findings.md`（新）、`Documentations/KnownIssues/README.md` | 新增 / 修改 | 整体自审各轮的发现与处理 | 审查留档 | 自审 |
| 四个上游的提案索引（MachOKitExtensions、MachOSwiftSection、MachOObjCSection 的 `Documentations/Evolutions/README.md`，swift-demangling 的 `Evolutions/README.md`） | 修改 | 各加一行跨仓库条目指向本提案 | 由 RuntimeViewer 维护唯一提案 | 9 |
| MachOObjCSection、MachOSwiftSection 的模块文档（`Documentations/` 下讲索引器与符号索引的页） | 修改 | 记录与按需解析、平铺偏移表 | 文档同批 | 9 |

## 架构图

**ObjC 索引里常驻什么**

```text
ObjCInterfaceIndexer (per image)
  - classes:    [String: (objcClass, info: [ObjCClassInfo])]      // own info + every superclass's, recursive protocols
  - protocols:  [String: (objcProtocol, info: ObjCProtocolInfo)]  // nested protocols expanded with members
  - categories: [String: (objcCategory, info: ObjCCategoryInfo)]
  - suppliedClassGroups: [String: (suppliedClass, info: [ObjCClassInfo])]
  + classes:    [String: ObjCClassRecord]          // name, objcClass, superclassName, adoptedProtocolNames, isSwiftStable
  + protocols:  [String: ObjCProtocolRecord]       // name, objcProtocol, adoptedProtocolNames
  + categories: [String: ObjCCategoryRecord]       // uniqueName, objcCategory, className, adoptedProtocolNames
  + suppliedClasses: [String: ObjCSuppliedClassRecord]
    structs, unions, classExportStatuses, storedExportIndex      // unchanged
  + classInfoChain(forName:in:) / protocolInfo(forName:in:) / categoryInfo(forName:in:)   // parse on demand, .recursive
  + superclassNames(ofClassNamed:)                                // names only, no member parsing

+ ObjCResolutionSession                             // one batch: cache keyed by (defining image, record offset)
```

**打印与建语料的调用链**

```text
interactive / export: RuntimeObjCSection.interface(for:)   // one InterfaceCommand per object
  + -> idle session (step 10): taken per request, released ~2 s after the image's last ObjC print
  -> ObjCInterfaceBuilder.classInterface(named:, session:)
     + -> indexer.classInfoChain(forName:, in: session)      // parse class + superclass chain now; superclasses shared while busy
     + -> indexer.protocolInfo(forName:, in: session)        // for stripping conformances

corpus build: RuntimeInterfaceCorpusStore.printFamilies
  -> RuntimeEngine.InterfaceCorpusPrinting                    + owns one ObjCResolutionSession per build
     -> RuntimeObjCSection.corpusPrint(for:, session:)       // printingWidth families in parallel share it
        + -> indexer.classInfoChain(forName:, in: session)   // superclasses parsed once per build
        -> markedInterface + memberDeclarations             // the object itself parsed twice, superclasses once
  <- build ends: InterfaceCorpusPrinting released, session and its cache freed
```

**Swift 符号索引**

```text
SweptSymbolTable / SwiftSymbolIndexStore.Storage
  - rowsByOffset: [Int: SymbolRowBucket]          // ~40 B per entry
  + rowOffsetTable: SymbolRowOffsetTable          // sortedOffsets [Int] + firstRow [UInt32] + rows [UInt32], binary search
DemangledIndex
  - rootNodeIndexByTableRow: [NodeStore.NodeIndex?]   // stride 8
  + rootNodeIndexByTableRow: [UInt32]                 // UInt32.max = none, via @_spi(Storage) NodeIndex(rawValue:)
  ~ symbolRowsByKind: arrays rebuilt to their count at freeze
SymbolTable
  + one-row storage: row and name bytes in one allocation   // detached tables: 4 allocations -> 1
ExtensionDefinition / TypeDefinition
  - 10 / 9 member arrays stored inline
  + members: MemberStorage?                        // allocated on first write; getters return [] without it
```

## 详细设计

### MachOObjCSection：记录与按需解析

```swift
/// What the index keeps of a class: enough to list it, relate it and parse it again.
public struct ObjCClassRecord: @unchecked Sendable {
    public let name: String
    public let objcClass: any ObjCClassProtocol
    public let superclassName: String?
    public let adoptedProtocolNames: [String]
    public let isSwiftStable: Bool
}

public struct ObjCProtocolRecord: @unchecked Sendable {
    public let name: String
    public let objcProtocol: any ObjCProtocolProtocol
    public let adoptedProtocolNames: [String]
}

public struct ObjCCategoryRecord: @unchecked Sendable {
    public let uniqueName: String
    public let objcCategory: any ObjCCategoryProtocol
    public let className: String?
    public let adoptedProtocolNames: [String]
}

/// A class the host supplied (`ObjCSuppliedClass`), which has no class object.
public struct ObjCSuppliedClassRecord: Sendable {
    public let suppliedClass: ObjCSuppliedClass
    public let superclassName: String?
    public let adoptedProtocolNames: [String]
}

/// One batch of printing: what it parsed of superclasses and protocols,
/// kept until the session is released. Safe to share between tasks.
public final class ObjCResolutionSession: @unchecked Sendable {
    public init()
}

extension ObjCInterfaceIndexer {
    public func classRecord(forName name: String) -> ObjCClassRecord?
    public func protocolRecord(forName name: String) -> ObjCProtocolRecord?
    public func categoryRecord(forName uniqueName: String) -> ObjCCategoryRecord?
    public func suppliedClassRecord(forName name: String) -> ObjCSuppliedClassRecord?

    /// The class's own info followed by every superclass's, parsed now with
    /// `.recursive`, exactly what `prepare()` used to keep.
    public func classInfoChain(forName name: String, in session: ObjCResolutionSession? = nil) -> [ObjCClassInfo]?
    public func suppliedClassInfoChain(forName name: String, in session: ObjCResolutionSession? = nil) -> [ObjCClassInfo]?
    public func protocolInfo(forName name: String, in session: ObjCResolutionSession? = nil) -> ObjCProtocolInfo?
    public func categoryInfo(forName uniqueName: String, in session: ObjCResolutionSession? = nil) -> ObjCCategoryInfo?

    /// The superclass chain's names, read from the class records without parsing any members.
    public func superclassNames(ofClassNamed name: String) -> [String]
}
```

- 会话的键是 `(定义镜像的标识, 记录偏移)`：父类落在别的镜像时，`objcSuperClass(of:)` 返回的 `ResolvedSource` 给出那个镜像。会话内部用库里现有的锁（`OwnerAttachedValues` 用的那种），解析在锁外做、写回时如已有值就用已有的，重复解析无害（同一记录解析结果相等，小实验已验证）。
- 会话缓存父类的完整信息，以及经 `protocolInfo(forName:in:)` 单独取的协议；不缓存每个类自己的（一轮里每个类只打印一次）。一个类采纳的协议随它的 `.recursive` 解析就地展开，不经会话（与最初设计的偏离，见决策日志）。
- `prepare()` 每个类解析一次、算完派生数据就丢；prepare 内部不再需要 `classInfoCache` 与父类链。关系事件的顺序与字段、struct / union 的收集顺序与规则（类只收自身、协议只收 required）照旧。
- `ObjCInterfaceBuilder` 的公开打印方法加 `session: ObjCResolutionSession? = nil` 参数（默认值保持源码兼容）；内部取类的 info 链、category 与协议的 info 都走索引器的按需解析。
- 「prepare 后只读」的注释（`ObjCInterfaceIndexer.swift:58-60, 170, 219`）改写：索引器的存储 prepare 后只读，按需解析只读 `machO` 与记录，不写索引器。

### MachOKitExtensions：平铺的符号偏移表

```swift
/// The rows at each offset, flattened: offsets in ascending order, where each
/// offset's rows begin, and the rows one after another in the order the sweep
/// added them — a row a later symbol of the same name moved away included.
@_spi(Internals)
public struct SymbolRowOffsetTable: Sendable {
    public func rows(atOffset offset: Int) -> ArraySlice<UInt32>
    public var offsetCount: Int { get }
}
```

- 累积阶段照旧用字典（扫描时要随机插入），冻结时一次转成三个数组；偏移存 `Int`（文件模式的原始值可能超过 32 位），结束位置与行号存 `UInt32`。
- 每个偏移下的行按插入顺序存放，不排序，满足 `SymbolRowBucket.swift` 的「输出逐字节相同」。

### swift-demangling：`NodeIndex` 的原始值

```swift
extension NodeStore.NodeIndex {
    @_spi(Storage) public init(rawValue: UInt32)
    @_spi(Storage) public var rawValue: UInt32 { get }
}
```

Debug 下 `NodeIndex` 带的来源标签在 `[UInt32]` 里存不下；从原始值还原时标签取当前 store 的，来源检查在这条路径上失效，只在 Debug 有影响。

### MachOSwiftSection：声明模型的成员盒子

```swift
public final class ExtensionDefinition {
    private final class MemberStorage {
        var allocators: [FunctionDefinition] = []
        // … the other member arrays, generatingMacro, objcImplementation
    }
    private var memberStorage: MemberStorage?

    public package(set) var allocators: [FunctionDefinition] {
        get { memberStorage?.allocators ?? [] }
        set { self[memberStorage: \.allocators] = newValue }   // an empty value allocates nothing
        _modify { yield &self[memberStorage: \.allocators] }   // append in place, no copy
    }
}
```

`TypeDefinition` 同样处理。`merge` 与 `SwiftDeclarationIndexer` 的写入照旧经这些属性。写入空值不分配盒子；修改经 `_modify` 加 key path 下标落到盒子自己的数组上，`append` 不复制整个数组。扩展的成员不只在 `index(in:)` 里写：indexer 在 `prepare()` 阶段就把一部分成员写进扩展，所以盒子的判据是「有没有写入过成员」，不是「有没有 `index(in:)` 过」。`types`、`protocols`（构建时就写）与 `TypeDefinition` 的 `wrappedProperties`、`objcProtocolNames`、`fields` 留在定义本身。

### RuntimeViewer

- `RuntimeObjCSectioning.corpusPrint(for:transformer:swiftImportNotes:)` 加 `resolutionSession: ObjCResolutionSession?`；`RuntimeEngine.InterfaceCorpusPrinting` 在 `init` 里建一个会话，`prints(of:transformer:)` 的 ObjC 分支传给它；会话随 `InterfaceCorpusPrinting` 释放（构建结束、取消或引擎停止都一样）。
- `corpusPrint` 打印 `markedInterface` 与取 `memberDeclarations` 都带构建的会话：父类与协议每次构建只解析一次；协议先经会话取成员、打印时命中会话。类与 category 自身各解析两次（打印一次、取成员一次）：上游的打印方法只收名字，会话也有意不为对象自身留副本（留了构建期间就要装着整个镜像的 info）。多出的耗时由 C2 的语料构建耗时判据把关。
- `RuntimeObjCSection.classHierarchy` 改用 `superclassNames(ofClassNamed:)`；`RuntimeTypeRelationshipsResolver` 读记录的 `adoptedProtocolNames`、`superclassName`。
- `memberAddresses` 每次现解析、不建会话：它一次只问一个对象。
- （第 10 步）单个对象的 ObjC 打印（`interface(for:…)`，内容区、导出、MCP、CLI 都走它）取所在镜像的「闲置即放」会话：服务进程里每个 ObjC section 留一个持有者，请求进来时取现有会话、没有就建一个，同一镜像最后一个 ObjC 打印结束约 2 秒后无新请求就释放。导出在客户端逐个对象发 `InterfaceCommand`，服务进程里没有一个跨请求的地方能挂整轮会话，只能这样让接连到来的打印共用父类与协议；不改线上协议。建语料照旧用自己的一次性会话。

## 替代方案考量

- **把 Swift 一侧与 ObjC 大改拆成两篇**（独立方案对比给出的另一版）：各自先落、互不牵连。否：用户定了一篇管上游索引瘦身；本篇里 Swift 一侧排在前面，本来就能先落。
- **进程级、有上限的解析缓存**（按「镜像 + 偏移」记、LRU，默认约 32 MB；另一版的推荐）：跨镜像父类只存一份，打开一个类省约 0.3 ms。否：小实验里打开一个类最慢的 1% 也只要 3.2 ms，常驻缓存换来的只是这零点几毫秒；用户选了只在批量打印时用一次性会话。
- **保留 `ObjCClassGroup.info`，改成按需解析的废弃属性**：源码兼容。否：每次读都重新解析父类链（最多几毫秒），写在循环里会悄悄变慢；调用方只有 MachOSwiftSection 与 RuntimeViewer，都在本篇里一起改（用户决定）。
- **只缩小 info，不改成按需解析**（`.headerDump` 只存协议名，父类改存成员名集合）：公开接口变化小。否：协议成员是剥离协议遵循要读的；省下的只是协议那一块，父类重复与方法字符串都还在。
- **剥离协议遵循改为按名字去 `protocols` 表查协议成员**：否：可能查到别的镜像里内容不同的同名协议，输出会变；按需解析沿类自己引用的协议记录展开，与今天完全一致。
- **成员字符串改为引用镜像里的原始数据**（改 swift-objc-dump 的模型）：否，见非目标。
- **保留没人注册的 provider 并改用新接口**：给以后让 Swift 侧复用 ObjC 索引留路（约省 3 MB）。否：用户决定删掉；Swift 侧实际用的是自己的 `ObjCClassMethodIndex`。
- **不再拆单行符号表**（约省 8.5 MB）：否，见非目标。
- **偏移表存成「偏移 + 插入序号 + 行号」三元组排序**：也能保住顺序。否：平铺的三个数组更紧凑，每个偏移的行序列原样连在一起，不必排序也就没有稳定性问题。

## 影响

### 用户可见变化

没有界面、菜单或设置的变化；Swift 接口、Generated Interface、关系与成员地址逐字节不变，ObjC 头文件与 Find 语料只在 image 模式下被 Swift 运行时改写过的类的 ivar 上不同（见下一段）。用户感觉到的是引擎进程占的内存少了（5 层依赖全部保留索引时约 364 MB 降到约 227 MB），第一次为搜索准备依赖时的峰值低了。速度上 C2 与第 10 步实测：建语料与今天相当（AppKit 多约 5%），导出的 ObjC 部分多 6–13%，打开一个 ObjC 类的中位数多约 0.1 ms。

一处时机上的变化（第 6 步发现，用户接受）：进程里已加载的镜像（image 模式）中，布局要到运行时才定的 Swift 类在第一次被用到时，Swift 运行时会就地改写它的 ivar 列表与偏移。以前 ObjC 头文件反映的是建索引那一刻的样子，现在反映的是打印那一刻的样子——偏移更接近真实，但同一进程里前后两次打印这类类可能不同，内容面板与 Find 语料若在中间那段时间各自打印，ivar 也可能对不上。读磁盘文件（file 模式）不受影响；同一时刻在两个进程里打印，改前改后仍逐字节相同。

### 可发现性

无新功能。用户手册的 Indexing 页里写到内存的段落，在检查点 C2 量出数字后更新。

### 数据与配置兼容

派生数据里的语料格式不变（Transformer digest 不变，已存的语料继续可读）；新打印的语料只在 image 模式下被运行时改写过的类的 ivar 上可能与旧语料不同。设置不变。

### 平台与最低版本

不变。MachOObjCSection 的会话用库里现有的锁，不引入 `Synchronization.Mutex`（它要 macOS 15，库的部署目标更低）。

### 发布

无新权限或 entitlement。上游按「次序与发版」发版后 RuntimeViewer 抬依赖；release 前照常编 `RuntimeViewer-Distribution.xcworkspace`。

## 落地步骤

1. [x] **输出快照工具与基线** —— 改动地图第 1 行
   - 依赖：无
   - 行为：设了 `RUNTIMEVIEWER_INDEX_OUTPUT_SNAPSHOT_DIRECTORY` 时把固定镜像集的 ObjC 头文件、Swift 接口、语料、成员地址、继承链、关系、struct / union 写进目录；没设时跳过
   - 验收：在 Ultra 上以当前 `next` 跑两次，写到两个目录 → `diff -r` 退出码 0（输出确定），基线目录留作后续每步的比对对象
   - 证据：Ultra，RuntimeViewerCore 的 scratch 里四个上游都 `swift package edit` 到各自功能 worktree（`workspace-state.json` 里 4 个 `edited`）。`RUNTIMEVIEWER_INDEX_OUTPUT_SNAPSHOT_DIRECTORY=<目录> QUEUED_BUILD_NO_SLOT=1 queued-build swift test --skip-build --scratch-path /Volumes/DerivedData/Agents.noindex/claude/SwiftPM/RuntimeViewer-IndexMemorySlimming --filter IndexOutputSnapshotTests` 跑三次 → 退出码都是 0，每次约 282 s；`baseline` 与另两次 `diff -r` → 退出码 0。基线在 Ultra 的 `/Volumes/RE/.AgentScratch/claude/IndexMemorySlimming-20261209/baseline`：56 个文件、约 176 MB，五个镜像的语料都是 `skipped 0`。不设变量时 → `Suite "Index output snapshot" skipped`，退出码 0。

2. [x] **swift-demangling：`NodeIndex` 原始值的 SPI** —— 第 2、3 行
   - 依赖：无
   - 行为：`NodeIndex(rawValue:)` 与 `rawValue` 往返相等
   - 验收：swift-demangling 全量测试 → 退出码 0；新测试在列
   - 证据：Ultra，`QUEUED_BUILD_NO_SLOT=1 queued-build swift test --skip-build --scratch-path …/swift-demangling-IndexMemorySlimming`（Debug 全量，env-gated 的重型套件未开）→ 退出码 0，`Test run with 661 tests in 47 suites passed … with 8 known issues`（8 个是 `UpstreamManglingsTests` 原有的 `withKnownIssue`）；新套件 `NodeIndexRawValueTests` 与扩充的 `NodeIndexProvenanceTests` 主会话重跑 → `13 tests in 2 suites passed`，退出码 0；只带测试、不带实现时 `swift build --build-tests` → 退出码 1（`'rawValue' is inaccessible`）。Release 布局用 `swift test -c release -Xswiftc -Onone` 跑相关四个套件 → `76 tests in 3 suites passed`，退出码 0；完全优化的 `-c release` 测试编译在 `StorePrintParitySweep` 的 CoroSplit 上崩溃，改动前的 `origin/next` 同样崩溃（主会话核实），与本步无关。提交 `a8b88f5`。

3. [x] **MachOKitExtensions：平铺偏移表与单行符号表** —— 第 4–9 行
   - 依赖：无
   - 行为：同一偏移的多行保持插入顺序；「最后一次为准」后旧偏移下的行仍在；文件模式两份键都能查到；单行表一次分配、拆表语义不变
   - 验收：MachOKitExtensions 全量测试 → 退出码 0；`SymbolSweepTests`、`SymbolIndexStoreTests`、`CPlusPlusSymbolIndexCensusTests` 与新测试都过
   - 证据：Ultra，`QUEUED_BUILD_NO_SLOT=1 queued-build swift test --skip-build --scratch-path …/MachOKitExtensions-IndexMemorySlimming`（主会话重跑）→ 退出码 1，唯一的失败是 `ImagePointerSlotsTests.cacheSlotsMatchTheProcessForEveryDataPointerOfJavaScriptCore`（`4 of 35667 differ`），改动前的 `1f99888` 上同一测试同样失败、内容相同；其余 11 个测试包全部通过，含新的 `SymbolRowOffsetTableTests`、`StandaloneSymbolTableTests` 与 `SymbolSweepTests`、`SymbolIndexStoreTests`、`CPlusPlusSymbolIndexCensusTests`、`PackedNameReferenceBudgetTests`。「新旧存法逐偏移给出相同行序列」在 Foundation（共享缓存、有多行偏移）、测试 bundle（带调试条目）、curl（文件模式两份键）上对照通过。只带测试、不带实现时 `swift build --build-tests` → 退出码 1（`cannot find type 'SymbolRowOffsetTable'`）。单行表一次分配由结构证明：header 里三个数组容量为 0，名字字节落在 storage 自己的 `malloc_size` 块里；拆出的表不持有原表（弱引用变 nil）。提交 `3c063ef`。

4. [x] **MachOSwiftSection：Swift 一侧五项** —— 第 10–14 行
   - 依赖：步骤 2、3
   - 行为：符号查询结果与改前相同；根节点下标往返；`symbolRowsByKind` 容量等于元素数；`ExtensionDefinition` / `TypeDefinition` 实例变小且成员读写如前；`SymbolTableRetentionTests` 仍过
   - 验收：MachOSwiftSection 全量测试（本地依赖模式）→ 退出码 0；`DeclarationModelInstanceSizeTests` 的新上限通过
   - 证据：Ultra，scratch `…/MachOSwiftSection-IndexMemorySlimming` 里 swift-demangling 与 machokitextensions 都 `swift package edit` 到各自功能 worktree（`workspace-state.json` 里 2 个 `edited`）。实现者跑 `QUEUED_BUILD_NO_SLOT=1 queued-build swift test --skip-build --skip IntegrationTests …`（项目规定的全量）→ 退出码 0，21 个测试包全过；主会话对同一棵树重跑 → 退出码 1，唯一失败是 `Arm64eSignedVWTPointerTests` 起真 arm64e 探针子进程的那条（满载时子进程没打出 `slotCarriesTagBits=1`、也没被信号终止），单独重跑三次 → 退出码都是 0，与本步改的符号存储无关，记为满载偶发。新测试 `SymbolIndexCompactStorageTests`（偏移表即扫描冻结的那张、`offset(ofSymbolNamed:)` 与逐项遍历一致、根节点下标经原始值往返、每行 4 字节、`symbolRowsByKind` 与独立重建相同且容量等于新分配数组）、`DefinitionMemberStorageTests`（两种定义的成员读写如存储属性、有成员才分配盒子）都过；`DeclarationModelInstanceSizeTests` 实测 `TypeDefinition` 312 B、`ExtensionDefinition` 152 B，上限收紧到 336 / 176 B；`SymbolTableRetentionTests` 在全量里通过。变异检查：去掉 `compactedToCount()` → `rowsByKindKeepNoSlack` 失败、退出码 1。输出对比：release CLI 渲染系统 cache 里的 SwiftUI 与 SwiftUICore，改前（`365da753`、钉住的依赖）与改后的 interface、dump 逐个 `cmp` → 4 对退出码都是 0。粗量 SwiftUI（Debug 探针）：偏移表 3.12 MB（同内容字典 6.76 MB）、根节点表 0.88 MB（原 1.77 MB）、`symbolRowsByKind` 0.99 MB（原 1.30 MB），全部索引时定义约省 1 MB，合计约少 5–6 MB。MachOSwiftSection 的 `Package.swift` 下限按决策留到收尾。提交 `7ac6949f`。

C1. [x] **检查点：Swift 一侧在 RuntimeViewer 里输出不变、内存下降** —— 依赖：步骤 1、4
   - 验收：RuntimeViewer 以本地依赖编进步骤 2–4 的上游，跑步骤 1 的快照 → 与基线 `diff -r` 退出码 0；跑 `SearchBatchMemoryAcceptanceTests` 的 `.index` 一项 → 结束读数比 0124 C1 的 364.1 MB 低（记下数字，预计低 30 MB 以上）
   - 证据：Ultra，RuntimeViewerCore 的 scratch 里四个上游都 edit 到各自功能 worktree（swift-demangling `a8b88f5`、MachOKitExtensions `3c063ef`、MachOSwiftSection `7ac6949f`、MachOObjCSection 未改）。输出：Debug `swift build --build-tests` → 退出码 0；`RUNTIMEVIEWER_INDEX_OUTPUT_SNAPSHOT_DIRECTORY=…/c1-candidate … swift test --skip-build --filter IndexOutputSnapshotTests` → 退出码 0（270 s）；`diff -r baseline c1-candidate` → 退出码 0，五个镜像 176 MB 逐字节相同。内存：照 0124 C1 的跑法，Release 加 `-enable-testing`，`RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_DIRECTORY=<新目录> … swift test --skip-build -c release --filter SearchBatchMemoryAcceptanceTests/indexBatchMemory`，每种各跑两次、退出码都是 0、批次都是 457 个镜像 0 失败。改后结束 malloc **336.2 / 336.5 MB**（13.8 / 13.0 秒）；同一 scratch 把三个上游切回改前的提交（`0d5ce10`、`1f99888`、`365da753`）重编，改前 **364.8 / 363.3 MB**（12.6 / 12.0 秒），与 0124 的 364.1 MB 一致。少约 28 MB（7.6%），过线；比预计的 30 MB 略少，原因见决策日志「盒子的判据改为『写入过成员』」那行。耗时差在 Ultra 负载起伏之内（改后那两次在前、负载 15–22，改前在后、负载约 11），速度留给 C2 按 AppKit 语料构建计时。量完三个上游已移回功能分支最新提交。

5. [x] **MachOObjCSection：记录、按需解析与会话（旧字段暂留）** —— 第 15–18、21 行
   - 依赖：无
   - 行为：每个类的 `classInfoChain(forName:)` 与旧 `prepare()` 存下的 info 链相等；协议、category、supplied class 同理；带会话与不带会话结果相同；并发解析与逐个解析一致；`superclassNames` 与旧 `info.map(\.name)` 相等；ObjCDump 建出的数组容量等于元素数
   - 验收：MachOObjCSection 全量测试 → 退出码 0；新测试对 Foundation、AppKit、CoreData 逐类比对通过；并发比对另在 `--sanitize=thread` 下跑一次，TSan 警告数 0
   - 证据：Ultra，按钉住的依赖构建（这一步不用别的仓库的改动），scratch `…/MachOObjCSection-IndexMemorySlimming`。新测试 `ObjCOnDemandResolutionTests`：`classInfoChainsMatchPrepare`（Foundation、AppKit、CoreData 逐类，image 模式）、`dyldCacheFileMatchesPrepare`（磁盘上的 dyld cache 里的 Foundation，file 模式）、`protocolAndCategoryInfosMatchPrepare`、`suppliedClassInfoChainsMatchPrepare`（超类在本镜像、supplied 套 supplied、互为超类的环、超类不认识）、`recordsMatchPrepare`、`sessionMatchesNoSession`、`sessionKeepsOnlySuperclasses`、`sessionIsReleased`、`concurrentResolutionMatchesPrepare`、`superclassNamesMatchChains`、`parsedArraysHoldNoSlack`，`SuppliedClassIndexingTests` 的 stub、strip、模板与泛型祖先几条补了按需解析的断言 → `Suite "ObjC on-demand resolution" passed`。先红后绿：只带测试时构建 → 退出码 1（`cannot find type 'ObjCResolutionSession'`）；不带 ObjCDump 改动时只有容量测试失败（如 `NSObject.classMethods: 47 elements, capacity 74, fresh 52`，AppKit 363128 个数组里 50543 个有余量）。全量 `swift test --skip-build`：实现者一次、主会话三次，退出码都是 1，失败只有两处基线即有的（`MachOObjCSectionTests` 读维护者本机目录崩溃、`ObjectiveCSymbolLanguageTests.cAndCPlusPlusStoreLeavesObjectiveCNamesOut`，`5d261f3` 上相同，见决策日志）；主会话第一次全量里 `ObjCMetadataSourceTests` 进程还段错误过一次，单独连跑时也偶发（12 次崩 4 次），回溯落在测试夹具 `SuppliedClassFixture.makeWorkingDirectory(named:)` 往 `nonisolated(unsafe)` 全局数组 `append` 的数据竞争；`5d261f3` 上用单独 scratch 编好连跑，12 次崩 1 次、另一轮第 3 次崩，回溯同一位置，记为后续项。TSan：`swift build --build-tests --sanitize=thread`（另一个 scratch）→ 退出码 0；`swift test --skip-build --sanitize=thread --filter "ObjCOnDemandResolutionTests/concurrentResolutionMatchesPrepare|ObjCOnDemandResolutionTests/sessionMatchesNoSession"`（实现者与主会话各一次）→ 退出码 0，`WARNING: ThreadSanitizer` 0 条。提交 `af45682`。

6. [x] **MachOObjCSection：prepare 只留记录，打印改走按需解析，删掉旧接口** —— 第 17、19、20、22 行
   - 依赖：步骤 5
   - 行为：`ObjCClassGroup` 等元组与 `classGroup(forName:)` 等查询不再存在；ObjC 头文件、API 快照、类型名与改前逐字节相同；关系事件与 struct / union 不变
   - 验收：MachOObjCSection 全量测试 → 退出码 0；步骤 5 的逐类比对改为「新打印 vs 改前打印」，在三个镜像上全部相同
   - 证据：Ultra，按钉住的依赖构建。删掉的公开声明：`ObjCInterfaceIndexer.ObjCClassGroup` / `ObjCProtocolGroup` / `ObjCCategoryGroup`、`ObjCSuppliedClassGroup`、`classGroup(forName:)` / `suppliedClassGroup(forName:)` / `protocolGroup(forName:)` / `categoryGroup(forName:)`；`ObjCInterfaceBuilder` 的六个打印方法加了最后一个参数 `session: ObjCResolutionSession? = nil`。「新打印 vs 改前打印」：新的 env-gated `PrintOutputSnapshotTests`、`DeclaredTypeNamesOutputSnapshotTests`（`MACHOOBJCSECTION_PRINT_OUTPUT_SNAPSHOT_DIRECTORY`）把 Foundation、AppKit、CoreData（进程里的镜像）与磁盘 dyld cache 里的 Foundation 的头文件（默认、全开关、带标记）、API 快照、类型名、关系事件、struct / union 写进目录；改前用第 5 步的 `af45682` 加这两个测试文件写 `before`，再写一次 `before-repeat`，`diff -rq` → 退出码 0（输出确定）；主会话对最终的树写 `after-main`，`diff -r before after-main` → 退出码 0（31 个文件、79 MB）。全量 `swift test --skip-build`（主会话重跑）→ 退出码 1，失败只有基线即有的两处（`MachOObjCSectionTests` 崩溃、`ObjectiveCSymbolLanguageTests.cAndCPlusPlusStoreLeavesObjectiveCNamesOut`），其余 9 个测试包全过（`ObjCInterfaceTests` 104 个、`ObjCIndexingTests` 24 个、`ObjCMetadataSourceTests` 108 个等）。先红：只带测试时编 `ObjCInterfaceTests` → 退出码 1（`extra argument 'session'`）。三条确定性测试改读文件后单独连跑 5 次、`RuntimeLaidOutClassTests` 连跑 10 次 → 退出码都是 0。提交 `bc25d4b`。

7. [x] **MachOSwiftSection：跟上 ObjC 接口，删掉 provider** —— 第 23、24 行
   - 依赖：步骤 4、6
   - 行为：swift-section objc 的 `interface`、API 快照与改前相同；`registerObjCClassHierarchyProvider` 不再存在
   - 验收：MachOSwiftSection 全量测试 → 退出码 0；对 AppKit 跑 swift-section objc 的接口导出，改前改后 `diff` 退出码 0
   - 证据：Ultra，scratch 里 swift-demangling、machokitextensions、machoobjcsection 三个都 `edited`（MachOObjCSection 在第 6 步的 `bc25d4b`）。全量 `QUEUED_BUILD_NO_SLOT=1 queued-build swift test --skip-build --skip IntegrationTests …`：实现者与主会话各一次 → 退出码 0，21 个测试包全过（这两次 `Arm64eSignedVWTPointerTests` 都没偶发）。新测试 `ObjCDumpResolutionSessionTests`（`objc dump` 共用会话的输出与逐个单独渲染相同；类、协议、category 带不带会话都一样，PencilKit 按文件读）、`ObjCMemberRecoveryTests.registeredProviderIsConsultedAndAgreesWithTheReader`（provider 接缝改用测试内走按需解析的实现）都过；先红：只带测试时 `swift build --build-tests` → 退出码 1（`extra argument 'resolutionSession' in call`）。导出：改前 CLI 用 `7ac6949f` 只 edit 两个上游（即钉住的旧 MachOObjCSection）编出，改后 CLI 用本步的树加三个 edit 编出；对系统 cache 里的 AppKit 按文件做 `objc dump` 三种（默认、全部 strip 开关、全部 emit 开关）与一次 `objc snapshot`，改前自身两次 `cmp` 为 0（输出确定）；主会话用改后 CLI 重导，三份头文件与改前 `cmp` → 0（2876 个 `@interface`），快照去掉 provenance 后相等（只有 `createdAt` 不同）。提交 `a0002a99`。

8. [x] **RuntimeViewer：跟上 ObjC 接口，建语料用一次性会话** —— 第 25–29 行
   - 依赖：步骤 6、7
   - 行为：对象列表、继承链、关系读记录；`interface` 与 `memberAddresses` 按需解析；每次语料构建一个会话、构建结束释放；`corpusPrint` 经会话让父类与协议每次构建只解析一次，带不带会话打印相同
   - 验收：Core 与 Packages 测试（本地依赖模式）→ 退出码 0，失败只限项目记录的既有红灯；新测试：语料构建结束后会话已释放（弱引用为 nil）
   - 证据：Ultra，Core 与 Packages 各自的 scratch 里四个上游都 edit 到各自功能 worktree（swift-demangling `a8b88f5`、MachOKitExtensions `3c063ef`、MachOSwiftSection `a0002a99`、MachOObjCSection `bc25d4b`），`Package.swift` 与 `Package.resolved` 未动。新测试 `ObjCCorpusResolutionSessionTests`：`sessionGoesWithTheBuild`（真实的 `RuntimeInterfaceCorpusStore` 建完 CoreData 的语料后，会话的弱引用为 nil）、`printsMatchWithAndWithoutSession`（CoreData 全部 ObjC 与 C 对象带不带会话，打印、区间、成员都相同）、`classHierarchyMatchesTheParsedChain`；主会话单独重跑 → 退出码 0，3 个测试通过。变异检查（实现者）：让 `InterfaceCorpusPrinting` 把会话存进一个静态数组 → `sessionGoesWithTheBuild` 失败、退出码 1，已还原。Core 全量 `QUEUED_BUILD_NO_SLOT=1 queued-build swift test --skip-build …`（主会话）→ 退出码 1，四个测试包的汇总行都在（36 / 90 / 1002 / 251 个测试），红的只有 `CrossReferencePreparationTests` 两条与 `RuntimeBackgroundIndexingManagerTests.cancelBatchStopsPendingItemsAndEmitsCancelledEvent`，都是记录过的满载红灯，单独重跑 → 退出码 0（18 / 27 个）；`RuntimeInterfaceCorpusVisibilityTests` 单独 → 退出码 0。Packages 全量（主会话）→ 退出码 1，八个测试包的汇总行都在，红的是 `InjectedDeviceEngine` 两条、`TitleActivityIndicator`、`ReportSharedByEngine`、`SidebarImageListLoadWait`、`FindCrossReference`、`BackgroundWorkProcessActivity`，都在既有红灯清单里；其中与语料有关的三组单独重跑 → 退出码都是 0（`ReportSharedByEngineTests` 7 个、`BackgroundWorkProcessActivityTests` 7 个、`SidebarImageListLoadWaitTests` 2 个）。输出快照（实现者写到 `step8-candidate`，主会话核对）：ObjC 以外的文件、CoreData 与 libswiftCore 的全部文件与基线逐字节相同；AppKit、Foundation、SwiftUI 的 ObjC 头文件与语料只差被 Swift 运行时改写过的类的 ivar——按条目比对、去掉区间与成员位置后，变了的 39 / 4 / 113 个条目里没有 ivar 以外的行。这是第 6 步已接受的「打印时状态」，C2 的快照判据跟着改（见决策日志）。

C2. [x] **检查点：5 层依赖的常驻量、输出不变、速度** —— 依赖：步骤 1、8
   - 验收：
     - 步骤 1 的快照与基线比：ObjC 以外的文件逐字节相同；ObjC 的头文件与语料只在被 Swift 运行时改写过的类的 ivar 上不同（偏移变成真实值、读不出类型的 ivar 消失，以及随之移动的区间与成员位置）；同一棵树连写两次快照 `diff -r` → 退出码 0
     - `SearchBatchMemoryAcceptanceTests` 的 `.index` 一项 → 结束读数 ≤ 364.1 MB 的 70%（≤ 254.9 MB）；`.searchBuildingCorpora` 一项 → 记下结束读数与批次中峰值，对比 0124 的 100.1 / 225.1 MB
     - AppKit 的语料构建耗时比改前多不超过 15%；打开 AppKit 每个类（连父类链）p99 ≤ 5 ms；单个镜像导出的 ObjC 部分耗时前后对比记下
   - 证据：Ultra。改后：第 8 步的树加新的计时测试，四个上游在各自功能 worktree；改前：`30b579f3`（第 8 步之前）加同一个计时测试，四个上游切回 `0d5ce10`、`1f99888`、`365da753`、`5d261f3`，放在另一个 scratch（`…/RuntimeViewer-IndexMemorySlimming-Before`）里，两份都是 Release 加 `-Xswiftc -enable-testing`（`swift build --build-tests -c release …` → 退出码 0），之后用 `--skip-build` 前后交替跑，量完上游与 RuntimeViewer 的 worktree 都移回功能分支。
     - 快照：第 8 步写的 `step8-candidate` 与基线的比对见第 8 步证据（ObjC 以外与 CoreData、libswiftCore 逐字节相同，其余只差被运行时改写的类的 ivar）；同一棵树（Debug）再写一遍到 `step8-candidate-repeat`，`diff -rq step8-candidate step8-candidate-repeat` → 退出码 0。
     - 内存：`RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_DIRECTORY=<每轮一个目录> … swift test --skip-build -c release --filter SearchBatchMemoryAcceptanceTests/indexBatchMemory`，再在同一目录跑 `…/searchBatchBuildingCorporaMemory`。`.index`：改后 **226.5 / 228.5 MB**（退出码 0，457 个镜像 0 失败），同条件改前 364.0 MB，过线（≤ 254.9 MB），少约 37%。`.searchBuildingCorpora`：改后结束 101.8 / 101.6 MB、峰值 237.7 / 215.0 MB、91.1 / 89.6 秒；同条件改前结束 100.0 MB、峰值 250.3 MB、87.6 秒（0124 记的是 100.1 / 225.1 MB），持平。这条测试自带的「结束读数 ≤ 同目录索引批次的 35%」改后两次都失败（比值 0.450 / 0.444，退出码 1；改前 0.275），原因是分母（索引批次）变小了，见决策日志。
     - 速度：新的 env-gated `ObjCPrintTimingAcceptanceTests`（exit test；`RUNTIMEVIEWER_OBJC_PRINT_TIMING_DIRECTORY`、`…_LABEL`），AppKit 语料连建三次（中间逐出），再经 `engine.interface(for:options:)` 逐个打印 AppKit 的 3426 个 ObjC 声明两遍。四次运行退出码都是 0。第一轮负载 26–33，构建耗时 13.5–185.7 秒，噪声远大于判据，不计；第二轮负载约 21：改前 7.24 / 7.40 / 7.69 秒，改后 7.72 / 7.78 / 7.97 秒，中位数多 **5.2%**，过线（≤ 15%）。打开一个类（经引擎，连父类链、不建会话）p50 / p90 / p99：改前 0.43–0.46 / 1.8–2.3 / 13.3–15.4 ms，改后 1.07–1.10 / 3.87–3.95 / 14.4–16.4 ms；p99 字面上超过 5 ms，但改前就是 13–15 ms，按需解析多出约 1 ms，见决策日志。导出的 ObjC 部分（逐个打印全部 ObjC 声明的总和）：改前 3.59–4.38 秒，改后 6.42–6.62 秒，多约 75%。

9. [x] **文档与发版收尾** —— 第 30–32 行
   - 依赖：C2
   - 行为：根 `AGENTS.md` 的 MachOKitExtensions 下限写明理由；四个上游的提案索引各有一行跨仓库条目；MachOObjCSection、MachOSwiftSection 的模块文档写明记录与按需解析、平铺偏移表；用户手册 Indexing 页的内存数字更新
   - 验收：RuntimeViewer `Documentations/Wiki` 的链接检查脚本 → 退出码 0；`./TuistScript.sh check`（若上游 target 有变）→ 退出码 0
   - 证据：只改文档，没有构建。Wiki 链接检查（照 `.github/workflows/wiki.yml` 的「Check links between pages」在 `Documentations/Wiki` 里原样执行，主会话重跑）→ 退出码 0，19 页、没有 `No page named`。`./TuistScript.sh check` 没跑：逐个比对四个上游功能分支与各自基线的 `Package.swift`，没有新增或改名的 target（MachOSwiftSection 只改了依赖：一个 target 去掉 `ObjCMetadataSource`，一个测试 target 加了 `ObjCIndexing` 与 `ObjCDeclarationRendering`）。改了的：四个上游的提案索引各加一行跨仓库条目（链到 RuntimeViewer `next` 上的本提案，编号落地后要跟着改）；MachOObjCSection 的 README、术语表（新增 index record、resolution session）、命令行指南（旧接口到新接口的对照与契约）、实现说明（新增「索引只留记录，成员打印时才解析」一节）、`ObjCMetadataSourceGenericization.md`（`ObjCDump` 的两个容量辅助）、`ObjCAPIDiffDesignAndLimitations.md`、`DamagedBinaryReading.md` 不再提已删接口；MachOSwiftSection 的 `SwiftSymbolIndexStore.md`（新增「紧凑存放」）、`TypeDefinition.md` 与 `ExtensionDefinition.md`（成员盒子）、内存优化专题、provider 相关四页、`AGENTS.md` 的 MachOSymbols 一行、演进日志新增一节；MachOKitExtensions 的 `SymbolIndex.md` 补来源；RuntimeViewer 的提案索引状态改为 In Progress，Wiki「Indexing and Derived Data」里「全部保留索引」的读数从约 365 MB 改为约 227 MB。没改的：根 `AGENTS.md` 的 MachOKitExtensions 下限段，随抬下限留到正式收尾（新版本号还不存在）。

10. [x] **RuntimeViewer：单个对象的 ObjC 打印共用闲置即放的会话；0124 的语料批次内存测试改用固定参照** —— 改动地图「步骤」为 10 的三行
   - 依赖：步骤 8、C2
   - 行为：
     - 同一镜像接连到来的 ObjC 打印共用一个会话：第二次打印不再解析第一次已解析过的父类与单独打印过的协议
     - 带不带闲置会话打印的文本相同（类、协议、category）
     - 同一镜像最后一个 ObjC 打印结束、过了闲置时长没有新请求，会话被释放（弱引用为 nil）；闲置期间来了新请求就延后释放
     - 并发打印同一镜像时共用一个会话，计数归零前不释放
     - 建语料照旧用构建自己的一次性会话，不碰闲置会话
     - `searchBatchBuildingCorporaMemory` 的判据改为结束读数 ≤ 0124 记下的 364.1 MB 的 35%（127.4 MB）
     - `searchBatchReadingCorporaBackMemory` 的判据同样改为 364.1 MB 的 20%（72.8 MB）；smoke 模式照旧与同目录索引批次比
   - 验收：新测试与 `ObjCCorpusResolutionSessionTests` → 退出码 0；`ObjCPrintTimingAcceptanceTests` 在改后树与 C2 的改前树上交替各跑两次（Release），ObjC 导出部分（逐个打印全部 ObjC 声明的总和）比改前多不超过 15%、语料构建耗时不比 C2 变差；`searchBatchBuildingCorporaMemory`（先跑同目录的 `.index`）→ 退出码 0
   - 证据：Ultra，改后用 C2 的 scratch（四个上游 edit 到功能 worktree），改前用 C2 的改前 Release scratch（`--skip-build`）。新套件 `ObjCIdleResolutionSessionTests`（7 个测试：`consecutivePrintsShareTheSession`、`printsMatchWithAndWithoutTheIdleSession`（类、协议、category，CoreData，带不带注释结构标记两种）、`sectionReleasesTheSessionOnceIdle`、`sessionIsReleasedAfterTheIdleDuration`、`printDuringIdleTimePutsTheReleaseOff`、`overlappingPrintsKeepTheSessionUntilTheLastEnds`、`corpusBuildLeavesTheIdleSessionAlone`）；先红（实现者）：持有者改成每次新建会话、不保存 → 6 个失败、退出码 1。与 `ObjCCorpusResolutionSessionTests`、`RuntimeInterfaceCorpusVisibilityTests` 一起跑（Debug）→ 退出码 0，11 个测试。计时（Release，`c10-timing`，前后交替，负载 16–21）：ObjC 导出部分改前 3.579 / 3.605、3.588 / 3.600 秒，改后 4.031 / 3.962、3.923 / 3.816 秒，多 **6–13%**（C2 时多约 75%），过线；语料构建改前 7.09–7.88 秒、改后 6.80–7.55 秒，不比 C2 差；打开一个类 p50 / p90 / p99 改后 0.55–0.58 / 1.93–2.01 / 13.1–13.7 ms，改前 0.42–0.43 / 1.80–1.85 / 13.5–13.7 ms。内存（Release，`c10-memory`）：`indexBatchMemory` → 退出码 0，结束 226.9 MB；`searchBatchBuildingCorporaMemory` → 退出码 0，结束 100.6 MB、峰值 214.5 MB，对 364.1 MB 的比值 0.276（≤ 127.4 MB），对同目录索引批次 0.443 照记。`searchBatchReadingCorporaBackMemory` 原来也拿同目录索引批次作分母，一并改成 364.1 MB × 20%，事后补跑过（Release，`c10-memory`）→ 退出码 0，结束 72.0 MB ≤ 72.8 MB，见决策日志。主会话核对本机改动与 Ultra 验证树一致后重跑全量：Core（Debug）→ 退出码 1，四个测试包汇总行都在（36 / 90 / 1010 / 251），红的是 `CrossReferencePreparationTests` 一条与 `RuntimeBackgroundIndexingManagerTests.cancelBatch…`；Packages → 退出码 1，八个测试包汇总行都在，红的是 `InjectedDeviceEngine` 两条、`TitleActivityIndicator`、`ContentTextPipelineTests` 一条、`ReportSharedByEngine`、`SidebarImageListLoadWait`、`FindCrossReference` 两条、`BackgroundWorkProcessActivity`，都在既有红灯清单里；与改动有关的五组（`CrossReferencePreparationTests`、`RuntimeBackgroundIndexingManagerTests`、`ContentTextPipelineTests`、`ReportSharedByEngineTests`、`BackgroundWorkProcessActivityTests`）单独重跑 → 退出码都是 0。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-09 | Created as Draft | 语料优先（0124）落地后，用户要接着瘦身每个镜像的索引，并要求把 ObjC「打印时才解析」一起做进这一篇。按改公开接口归完整档，先问完再写。 |
| 2026-12-09 | 可选工序：用了带验收、独立方案对比、做小实验 | 三道都选了「用」。语料在内存里的压缩另起一篇轻量档，排在本篇之后。 |
| 2026-12-09 | 独立方案对比：差异 8 处，问用户 3 处、查证吸收 5 处、转小实验 0 处 | 吸收：剥离协议遵循保留沿协议记录的递归展开（按名字查表可能撞到别的镜像里的同名协议）；struct 收集里协议只收 required 成员；`corpusPrint` 对同一对象取了两次 info；第一步先落输出快照；偏移表用平铺的三个数组而不是排序三元组。问用户：解析缓存、旧接口、provider。另一版主张 Swift 与 ObjC 拆两篇、不动单行符号表，按用户已定的范围与「放掉索引后要能回收」不采纳，记入替代方案。 |
| 2026-12-09 | 小实验结论 | 按需解析：打开一个类 p99 ≤ 3.2 ms，建语料有一轮共用缓存时多 7–13%；同一镜像并发解析结果一致、TSan 零警告。分支只留在 Ultra 本地。 |
| 2026-12-09 | 不设常驻解析缓存，只在批量打印时用一次性会话 | 用户决定：交互打开一个类已经够快，常驻缓存只换来零点几毫秒。 |
| 2026-12-09 | 删掉 `ObjCClassGroup.info` 这类常驻字段 | 用户决定：保留成按需解析的废弃属性会在循环里悄悄变慢，调用方都在本篇里一起改。 |
| 2026-12-09 | 删掉没人注册的 `ObjCInterfaceIndexerClassHierarchyProvider` | 用户决定。 |
| 2026-12-09 | 单行符号表改成一次分配，不取消拆表 | 0124 之后放掉依赖的索引是常态，拆表保证的回收不能丢；一次分配不改行为、约省 4 MB。 |
| 2026-12-09 | 提案放在 RuntimeViewer，上游各加跨仓库条目 | 动机与验收都在 RuntimeViewer，改动跨四个上游。 |
| 2026-12-09 | 验收线定为 5 层依赖全部保留时常驻量 ≤ 原来的 70% | 按各项估算可到约 65%；用 0124 的 `SearchBatchMemoryAcceptanceTests` `.index` 一项量，基线 364.1 MB。 |
| 2026-12-09 | 导出不加一次性会话 | 导出在调用方进程里逐个请求，会话跨不了进程；在 C2 实测并记下影响。 |
| 2026-12-09 | 状态改为 Accepted | 用户批准；开工走 accept-proposal。 |
| 2026-12-09 | 用户批准，开始实现 | 经 accept-proposal 开工。 |
| 2026-12-09 | 可选工序（实现）：每步交给 subagent、照提案跑验收 | 用户选择；跨 5 个仓库，一个会话装不下。 |
| 2026-12-09 | 功能分支从 `origin/next` 切出 | MachOSwiftSection 的本地 `next` 有别的会话没推的提交，MachOObjCSection 的本地 `next` 落后 17 个提交；都从远端 `next` 切，不动各仓库的常驻检出。 |
| 2026-12-09 | MachOKitExtensions 的功能分支改从 `origin/main` 切，MachOSwiftSection 的快进到最新 `origin/next` | 第 1 步发现 MachOKitExtensions 的 `next` 比 `main` 落后 37 个提交、缺 MachOSwiftSection 要用的 `MachODisassembly`；依赖方按版本号解析它（MachOSwiftSection 要求 3.7.0 起、RuntimeViewer 3.6.0 起），版本 tag 都在 `main` 上。swift-demangling 仍从 `next` 切：RuntimeViewer 直接钉它的 `next`。落地时 MachOKitExtensions 照它的版本线合进 `main`。 |
| 2026-12-09 | 基线与之后的每次比对，都把四个上游以 `swift package edit` 切到各自的功能 worktree | RuntimeViewer 钉的上游（如 MachOObjCSection `34d2380`）比功能分支的底旧，直接比会混进别人的改动；这样差异只来自本提案。 |
| 2026-12-09 | 发版、抬上游下限与 RuntimeViewer 的 pin 留到收尾 | 实现阶段（accept-proposal）不授权发版；第 4 步 MachOSwiftSection 的下限、第 8 步 RuntimeViewer 的 `Package.swift` 与 `Package.resolved` 先不动，开发与验收靠 edit 模式编进上游功能分支，正式收尾时按「次序与发版」发版并抬 pin。 |
| 2026-12-09 | 快照里顶层对象与语料条目按「kind、name、displayName」排序 | ObjC section 列类、协议、category 用字典顺序，每个进程不同；侧栏本来就排序，列出的顺序不是对外输出。成员地址写成相对未滑动基址的偏移，关系结果按镜像路径排序。 |
| 2026-12-09 | `NodeIndex` 的存储属性改名 `rawIndex`，SPI 的 `rawValue` 是读它的计算属性 | `@inlinable` 的 `==` 与 `hash(into:)` 不能引用 SPI 声明（探针确认）。 |
| 2026-12-09 | Debug 下由原始值还原的下标带保留的「未归属」标签 0，任何 store 与 builder 都接受，builder 铸标签时跳过 0 | `init(rawValue:)` 拿不到 store，无法照详细设计「取当前 store 的标签」；效果相同：这条路径上只查越界，与 Release 一致。 |
| 2026-12-09 | 后续项：swift-demangling 的 `swift test -c release` 在当前工具链上让编译器崩溃 | 崩在 `StorePrintParitySweep` 的 CoroSplit，改动前就有；它的 benchmark 与 parity sweep 要求 release 下跑，现在跑不起来。不在本提案范围。 |
| 2026-12-09 | `SymbolTable` 由 class 改为包着 `ManagedBuffer` 存储的 struct | 单行表要把名字放进存储的尾部才能一次分配；`ManagedBuffer` 的 `Sendable` 被标成 unavailable、子类继承，`SymbolTable` 不能直接做它的子类。它是 `@_spi(Internals)` 接口，四个仓库里没有依赖引用身份（`===`、`weak`、`ObjectIdentifier`）的用法；复制共享同一存储，语义不变。 |
| 2026-12-09 | `SweptSymbolTable.rowsByOffset` 直接删除、由 `rowOffsetTable` 取代；`SymbolRowOffsetTable` 另有 `offsets`、`containsRow(_:atOffset:)`、`retainedByteCount` 并遵循 `RandomAccessCollection` | 暂留旧字典就得常驻两份；MachOSwiftSection 第 4 步跟着改（遍历与统计要用这几个成员）。`SymbolRowBucket` 保留：累积阶段与 MachOSwiftSection 的成员索引仍在用。`TableAccumulator` 放宽为 internal 供测试驱动，单行表测试单独放 `StandaloneSymbolTableTests.swift`。 |
| 2026-12-09 | 后续项：MachOKitExtensions 的 `ImagePointerSlotsTests` 在 Ultra 上基线即失败 | JavaScriptCore 35667 个数据指针里有 4 个，共享缓存读出的 `externalAddress` 与进程内不一致；改动前的 `origin/main` 就失败，与本提案无关。 |
| 2026-12-09 | 根节点表做成 `RootNodeIndexTable`：内部 `[UInt32]`、`UInt32.max` 表示没有树，遵循元素为 `NodeIndex?` 的 `RandomAccessCollection` | 读的地方与测试照旧按 `NodeIndex?` 取，不用逐处改；写入时先查原始值不会撞上哨兵。 |
| 2026-12-09 | `compactedToCount()` 是 SwiftSymbols 内部的 `Array` 扩展，只用在 `symbolRowsByKind` 上 | 别的行表或按成员种类分桶、或已是单行形态，按提案只收这一张。 |
| 2026-12-09 | 成员盒子：写入空值不分配，修改走 `_modify` 加 key path 下标；测试用 `package var hasAllocatedMemberStorageForTesting` 查有没有盒子 | `append` 不复制整个数组；`_modify` 带下划线，因为 `CoroutineAccessors` 在 Swift 6.4 里还是实验特性。实例尺寸上限 336 / 176 B，比实测 312 / 152 B 留三个字段的余量。 |
| 2026-12-09 | 盒子的判据改为「写入过成员」，详细设计跟着改准 | 第 4 步发现扩展在 `prepare()` 阶段就会被 indexer 写进成员，不只 `index(in:)`。全部索引的 SwiftUI 上约 32% 的扩展没有盒子（「≥ 94% 为空」是 5 层依赖里大多没被索引时量的），所以 C1 的节省主要来自没被索引的依赖。 |
| 2026-12-09 | 单行符号表一项在 MachOSwiftSection 不改代码 | 拆表的调用点都经 `DemangledSymbol(symbol:)` → `SymbolTable(standaloneSymbol:)`，第 3 步之后已是一次分配；只改了 `DemangledSymbol.swift` 的注释。 |
| 2026-12-09 | `ObjCSuppliedClassRecord` 多一个 `ivarNamesWithUnknownOffset`，`ObjCCategoryRecord` 多一个 internal 的 `isAttributedToSuppliedClass` | 第 6 步打印 supplied class 要用前者，按需解析只返回 `[ObjCClassInfo]`、带不出它；重新解析 category 时要知道它是不是挂在 supplied class 的 stub 下、用不用那个名字。 |
| 2026-12-09 | `superclassNames(ofClassNamed:)` 的结果把类自己排在第一个，supplied class 也支持（按名字走） | 照行为清单「与旧 `info.map(\.name)` 相等」。 |
| 2026-12-09 | 会话的键：镜像身份（加载的镜像用 header 地址，文件用路径加两个 header 偏移）加记录（类对象偏移、协议记录偏移、supplied class 用「索引器加名字」）；不认识的镜像类型不缓存 | 几个 supplied class 可以共用一个 `class_ro_t`，按偏移分不开。锁用 `NSLock`（与 `OwnerAttachedValues` 同），会话也缓存经 `protocolInfo(forName:in:)` 取的协议；`categoryInfo` 收会话参数但不缓存，一轮里每个 category 只打印一次。 |
| 2026-12-09 | ObjCDump 的容量收紧用两个 fileprivate 辅助（`compactMapToExactCapacity`、`flatMapToExactCapacity`），改了 48 处 `compactMap` 与 2 个建 ivar 的 `for` 循环（共 50 个调用点；自审第 3 轮更正，原记 46 处）与 4 处类一级的协议 `flatMap` | 这动了文件上半部分从上游搬来的代码；`Documentations/Internal/ObjCMetadataSourceGenericization.md` 记着「核心 target 改上游文件」的例外，这一处留给第 9 步补进去。 |
| 2026-12-09 | 后续项：MachOObjCSection 的 `MachOObjCSectionTests` 在 Ultra 上基线即失败，`ObjectiveCSymbolLanguageTests.cAndCPlusPlusStoreLeavesObjectiveCNamesOut` 基线即失败 | 前者的 `setUp` 读维护者本机的 `/Users/JH/Downloads/iOS18.5-SwiftUI`，Ultra 上没有，在 `MachOObjCSectionTests.swift:343` 解包 nil 崩溃（CI 也跳过这个目标）；后者在 `5d261f3` 上同样失败。都与本提案无关。 |
| 2026-12-09 | 后续项：MachOObjCSection 的 `ObjCMetadataSourceTests` 偶发段错误 | 测试夹具 `SuppliedClassFixture`（`MalformedFixture` 同样写法）用 `nonisolated(unsafe) static var directories: [URL]` 记临时目录，几个夹具的 `compilation` 在并行测试里同时初始化、同时 `append`，把堆写坏；`5d261f3` 上同样崩在这里。只在测试代码里，与本提案无关，不在这条分支上修。另记：在 `--sanitize=thread` 下跑整个 `ObjCMetadataSourceTests` 会先撞上 MachOKit `NSFileHandle.read(offset:)` 的「load from misaligned raw pointer」，所以 TSan 只能对本步的两条并发测试跑。 |
| 2026-12-09 | image 模式下 ObjC 打印反映打印那一刻的运行时状态，不在索引时冻结 ivar | 第 6 步发现 Swift 运行时会就地改写布局可变的 Swift 类（如 Foundation 的 `__JSONDecoder`：用过一次前三个偏移为 0 的 ivar，用过后两个带真实偏移的 ivar），按需解析读到的是打印时的样子，三条「同一镜像打印两遍相同」的既有测试因此变红。用户决定接受：按需解析本来就读当下状态，以前冻结的时刻也只是索引恰好跑的那一刻，真实偏移对运行时查看器更有用；若要冻结就得在索引时另存这些类的 ivar，吃回一部分省下的内存。三条测试改为不受运行时改写影响的写法，「用户可见变化」写明这一点。 |
| 2026-12-09 | 三条确定性测试（API 快照两次相同、同一镜像两次合并无演进标注、搬到别的镜像带 move 标注）与同 suite 的 `imageGroupRendersTheComparedCopies` 改读磁盘 dyld cache 里的 Foundation（新 `ObjCInterfaceTests.FileFixture`）；新增 `RuntimeLaidOutClassTests` 钉住新语义 | 文件的字节不会被运行时改写，测试原本要钉的东西照旧；image 模式的打印由其余测试与输出快照覆盖。新语义测试用测试包里自建、带一个 `Date` 属性的 `@objc` 类，保证测试前没被别的代码初始化。 |
| 2026-12-09 | `prepare()` 只解析类自身（私有 `ownInfo(of:)`），supplied class 的记录在第一遍读取时就建；`ObjCAPISnapshotBuilder.module()` 整轮一个会话，每个类取 `classInfoChain(…)?.first` | 旧版按类名缓存 info，同一镜像里有重名类时会取错，新版不再有这个问题；三个镜像输出相同说明其中没有重名类。进度事件计数改用记录字典的 count，数值不变。 |
| 2026-12-09 | `ObjCResolutionSession` 的说明改掉「同一记录解析两次必然相同」 | image 模式下被运行时改写的类前后两次解析可以不同；会话里先写入的那份胜出，一轮打印内部仍一致。 |
| 2026-12-09 | 后续项：MachOObjCSection 的 `ObjCIvarProtocol.info(in: MachOImage)`（`ObjCDump.swift:127`）在类型或偏移读不出时整条丢掉 ivar | 被运行时改写过的 Swift 类因此少 ivar（`__JSONDecoder` 3 条变 2 条）。旧实现里类若在 `prepare()` 之前已被初始化也一样，不是本提案引入的。 |
| 2026-12-09 | 第 9 步要改的文档（仍引用已删接口）：MachOObjCSection `README.md:722, 787`、`Documentations/Glossary.md:159-160`、`Documentations/Internal/ObjCRenderingAndIndexingImplementation.md:146`、`ObjCAPIDiffDesignAndLimitations.md:220`、`DamagedBinaryReading.md:16`、`Documentations/Guides/ObjCSectionCommandLine.md:314-319` | 第 6 步只改了源码里的 DocC。 |
| 2026-12-09 | `ObjCClassHierarchy.init(classInfoChain:categoryInfos:isAncestorChainComplete:)` 留下，移进 `ObjCClassHierarchy+ClassInfoChain.swift`；`SwiftIndexing` 去掉对 `ObjCMetadataSource` 的依赖；只有 `objc dump` 建会话 | 提案只要求删 provider，这个 init 是有测试覆盖的公开接口；`ObjCMetadataSource` 只有被删的 provider 用。`objc interface` 只渲染一个声明，不必建会话；`ObjCAPIRequests.swift` 与 `ObjCSuppliedClass+SwiftClassesWithoutClassObjects.swift` 没用到被删的接口、快照在 `ObjCAPISnapshotBuilder.module()` 里已整轮共用会话，所以没改（改动地图那行比实际多列了这两个文件）。 |
| 2026-12-09 | 第 9 步要改的 MachOSwiftSection 文档（仍讲被删的 provider）：`Documentations/Internal/ObjCMemberRecovery.md`、`ClassesWithoutClassObjects.md`、`Modules/SwiftIndexing.md`、`Modules/SwiftObjCInterop/ObjCClassHierarchy.md` | 历史提案、演进日志与审计报告不改；`CodebaseAudit20261116.md` 记过的「provider 在父类名为空时把祖先链判成完整」随 provider 一起没了。 |
| 2026-12-09 | 后续项：MachOObjCSection 的 `ObjCEvolutionInterfaceBuilder.render` 每个版本又调一遍 `ObjCAPISnapshotBuilder(indexer:).module()`，一个版本建两次 module | 改前就这样，按需解析后每次多解析一遍；不在本提案范围。 |
| 2026-12-09 | 类与 category 打印语料时自身解析两次，不改上游打印方法；`corpusPrint` 的行为与详细设计跟着改 | 上游打印方法只收名字，要真正只解析一次，得给它加收解析结果的入口，或让会话也留对象自身的副本；后者会让构建期间装着整个镜像的 info，正是本提案压下去的峰值。父类与协议经会话每次构建只解析一次，协议先经会话取成员、打印时命中。多出的耗时交给 C2 的「AppKit 语料构建耗时多不超过 15%」把关，超了再给上游加入口。 |
| 2026-12-09 | `RuntimeInterfaceCorpusVisibilityTests` 遇到不一致的 Swift 类时现打一份语料条目、重新取显示再比一次 | image 模式下语料构建与内容区显示不在同一时刻解析，Swift 运行时在两者之间初始化了类（`_TtC10Foundation15ProgressManager` 的 `_$observationRegistrar` 语料里有、显示里没有）。照第 6 步改确定性测试的先例：投影仍须与同一时刻的显示相同。 |
| 2026-12-09 | `InterfaceCorpusPrinting` 从 private 放宽到 internal 并公开 `objcResolutionSession`；`memberDeclarations` 收会话参数；`memberAddresses` 取 `classInfoChain(…)?.first` | 前者让测试能看会话随构建释放；`memberAddresses` 只读类自身成员，但上游没有只解析类自身的公开入口，一次一个对象，多解析的父类链可以接受。 |
| 2026-12-09 | 包装层的 `superclassNamesAcrossImages(ofClassNamed:)` 只对列出的类回答，不对 supplied class 回答 | 与原来 `classGroupAcrossImages` 的语义一致。 |
| 2026-12-09 | C2 的快照判据改为「ObjC 以外逐字节相同，ObjC 只在被运行时改写的 Swift 类的 ivar 上不同；同一棵树连写两次相同」 | 第 8 步写出的快照与基线在 AppKit、Foundation、SwiftUI 的 ObjC 头文件与语料上不同：被改写的类的 ivar 偏移从 0 或占位值变成真实值，读不出类型的 ivar 消失（已记的 `ObjCIvarProtocol.info` 后续项）。这是已接受的「打印时状态」的直接结果，原判据「与基线 `diff -r` 为 0」必不能过。 |
| 2026-12-09 | C2 的速度用新写的 `ObjCPrintTimingAcceptanceTests` 量，随 C2 提交 | 项目里没有现成的计时测试。写成 exit test，每次在新进程里量，前面的测试不会替它预热；经 `engine.interface(for:options:)` 打印，量的是内容区与导出实际走的路。前后两份 Release 放在两个 scratch 里交替跑，负载起伏才能抵消。 |
| 2026-12-09 | 「打开一个类 p99 ≤ 5 ms」按按需解析多出的耗时判，字面上不过 | 5 ms 来自小实验，那里只量 MachOObjCSection 的解析加打印（p99 3.2 ms）；经引擎打开一个类还有别的开销，改前的 p99 就是 13–15 ms。改后多约 1 ms（p90 多约 2 ms），与小实验相符。报告里请用户确认这样判。 |
| 2026-12-09 | 0124 的 `searchBatchBuildingCorporaMemory` 自带的 35% 断言本分支上变红，测试暂不改 | 它拿同目录里索引批次的结束读数作分母；本提案把索引批次从 364 MB 压到约 227 MB，语料批次的结束读数（约 101 MB）没变，比值就从 0.275 升到 0.45。改测试（换成 0124 记下的 364.1 MB、或放宽比例）会改 0124 验收的含义，留给用户定。 |
| 2026-12-09 | 后续项：导出的 ObjC 部分慢了约 75%（AppKit 3.6–4.4 秒到 6.4–6.6 秒） | 导出逐个经 `engine.interface(for:options:)` 打印、不建会话，每个类都重新解析整条父类链。按提案，单个对象的打印不建会话；导出若也像语料构建一样整轮共用一个会话，可以省掉大部分重复解析，但超出本提案范围，报告里问用户。 |
| 2026-12-09 | 用户确认「打开一个类 p99 ≤ 5 ms」按按需解析多出的耗时判，C2 算过 | 改后只多约 1 ms，与小实验相符；改前经引擎就是 13–15 ms。 |
| 2026-12-09 | 用户定：0124 的 `searchBatchBuildingCorporaMemory` 改成固定参照 0124 记下的索引批次读数 364.1 MB（结束读数 ≤ 127.4 MB） | 保留 0124 当初那道线，不随本提案把索引压小而变严；放进新加的第 10 步。 |
| 2026-12-09 | 用户定：导出变慢在本提案里解决，做法是服务进程里每个镜像一个闲置即放的会话（新加第 10 步） | 导出在客户端逐个对象发 `InterfaceCommand`，服务进程里没有跨请求的地方能挂整轮会话；在请求里加批量字段要改线上协议，工作量大。闲置约 2 秒即释放，不是常驻缓存；它让单个对象的打印也共用会话，偏离了「只在批量打印时显式建一次性会话」的原决定，用户知情后选了它。 |
| 2026-12-10 | 第 10 步的细节：释放用 `DispatchQueue.global(qos: .utility).asyncAfter` 加代号判断，不用任务睡眠；释放调度器可注入；只有类、协议、category 经持有者；`corpusPrint` / `markedInterface` 收到 `nil` 时不用闲置会话；`builderInputs(for:)` 放宽到 internal 供测试做不带会话的对照；`searchBatchReadingCorporaBackMemory` 一并改成固定参照 | 不新用并发 API，避开 Debug 下 macOS 15 地板的异步向后部署 thunk 检查；测试的延后与并发两项因此不依赖机器快慢；建语料始终用自己的会话；两条语料批次测试原来用同一个分母，只改一条会让另一条仍随本提案变严。smoke 模式跑的是另一个小批次，照旧与同目录索引批次比。 |
| 2026-12-10 | 用户对第二条语料批次测试「改成固定参照」的决定推及第三条 `searchBatchReadingCorporaBackMemory`（364.1 MB × 20% = 72.8 MB），补进第 10 步行为清单；用户不在，主会话替定 | 自审第 1 轮指出用户只点名了第二条。补跑第三条（Release，`c10-memory`）→ 退出码 0，457 个镜像、0 失败、没加载任何镜像，结束 72.0 MB（≤ 72.8 MB）、峰值 173.2 MB；按同目录索引批次算比值是 0.317，超过 0.20，若不改会和第二条一样因本提案压小了分母而必红。0124 当时读回约 70 MB，本提案没让它变差。 |
| 2026-12-10 | 后续项（自审第 1 轮）：MachOObjCSection 的 `ObjCEvolutionInterfaceBuilder.addVersion` 两次建 module 之外还有一致性的一半——两次各自现解析，image 模式下运行时改写或解析结果翻转会让渲染与判定不一致；`printExportedDeclarationsOnly` 下没导出的类与 category 先解析整条链再返回空串 | 都记进 MachOObjCSection 的已裁决清单（暂不修，附推翻条件）。前者与已记的「一个版本建两次 module」一起改：从同一个 module 求出快照；后者只费时、结果正确。 |
| 2026-12-10 | 后续项（自审第 1 轮横向排查）：RuntimeViewer `RuntimeViewerCore/Sources/RuntimeViewerCore/Search/Corpus/RuntimeInterfaceCorpusSnapshot.swift` 的 `Int(UInt32.max)` 在 32 位 `Int` 的平台上同样被折成无条件陷阱 | 基线（`next`）就有，不在本分支改过的文件里；RuntimeViewerCore 声明支持 watchOS 6，另行修。同类写法在 MachOKitExtensions 本分支改过的两处已修（自审记录 IM.9）。 |
| 2026-12-10 | 自审第 1 轮修 MachOObjCSection 的测试时（提交 `b9ca0c0`），第 5、6 步证据里的几条测试改了名、也收窄了 | `concurrentResolutionMatchesPrepare` 改名 `concurrentResolutionMatchesSequential`，`classInfoChainsMatchPrepare`、`dyldCacheFileMatchesPrepare`、`protocolAndCategoryInfosMatchPrepare`、`suppliedClassInfoChainsMatchPrepare`、`recordsMatchPrepare` 合并改写；比对对象从「`prepare()` 存下的」改为直接读元数据源，image 模式只比链上没有 Swift 类的类，Swift 类在磁盘 dyld cache 的 Foundation（file 模式）上比。第 5、6 步的证据记的是当时的提交，照原样保留。被测的库代码没变，所以第 5 步对两条并发测试做的 TSan 没有重跑。 |
| 2026-12-10 | 偏离设计（自审第 3 轮发现）：会话不缓存一个类采纳的协议，只缓存父类与经 `protocolInfo(forName:in:)` 单独取的协议 | 详细设计原写「会话只缓存父类与被采纳协议」。实现里类采纳的协议随类的 `.recursive` 解析就地展开、不经会话，要缓存得改上游的解析路径。速度验收已满足（C2 语料构建多约 5%，第 10 步导出多 6–13%），所以不再改代码；详细设计、第 10 步行为清单与 MachOObjCSection 的术语表改成实际做法。 |
| 2026-12-10 | 自审第 3 轮发现第 4 步缺了 MachOSwiftSection `AGENTS.md` 规定的系统框架渲染 A/B（三条读取路径逐字节相同），只做过 cache 一条路径、两个框架 | 按该仓库的流程文档与 `Scripts/run-rendering-ab-verification.py` 补跑，结果记在第 4 步证据之后的这一行下面一行。 |
| 2026-12-10 | 第 4 步补跑的系统框架渲染 A/B：三条读取路径 84 对输出全部逐字节相同 | Ultra，A = MachOSwiftSection `365da753` 加改前上游（`0d5ce10`、`1f99888`、`5d261f3`，临时 worktree），B = 各功能分支最新提交（`b917696`、`343dd7f`、`a8ffc87`），各自新 scratch、33 个其余 pin 相同。cache（macOS 26.6、15.5 归档）24 对、模拟器 runtime（iOS 15.5、16.4、17.5、26.5；首选的 18.5 没装，按流程文档回退）36 对、进程内 `MachOImage`（`RenderingVerificationTests`，macOS 27.2.1）24 对，`Scripts/run-rendering-ab-verification.py` 只做比较的最后一遍 → 退出码 0，「all 84 pairs byte-identical」。MachOImage 那条手动跑：脚本的 `swift test --skip-build` 不带 `--disable-keychain --disable-experimental-prebuilts`，会卡在下载预编译包。 |
| 2026-12-10 | 实现完成，待用户看过后收尾 | 最终验证在 Ultra 上对各仓库功能分支的最新提交跑：MachOObjCSection 构建退出码 0、全量测试退出码 1，红的只有基线即有的两处（`MachOObjCSectionTests` 读维护者本机目录崩溃、`cAndCPlusPlusStoreLeavesObjectiveCNamesOut`）；MachOSwiftSection（`--skip IntegrationTests`）构建与测试退出码都是 0，21 个测试包全过；RuntimeViewerCore 构建退出码 0、测试退出码 1，四个测试包的汇总行都在（36 / 90 / 1013 / 251），红的是 `CrossReferencePreparationTests` 一条与 `RuntimeBackgroundIndexingManagerTests.cancelBatchStopsPendingItemsAndEmitsCancelledEvent`；RuntimeViewerPackages 构建退出码 0、测试退出码 1，八个测试包的汇总行都在，红的 10 条都在既有红灯清单里（`InjectedDeviceEngine` 两条、`TitleActivityIndicator`、`OwnerReportingTask` 两条、`ContentTextPipeline`、`ContentImageViewModel`、`SidebarImageListLoadWait`、`FindCrossReference`、`BackgroundWorkProcessActivity`）。只在满载时红、又与改动沾边的七组单独重跑 → 退出码都是 0（Core 18 与 27 个、Packages 五组 28 个）。自审三轮，第 3 轮的修复没有再审。文档已随各步同批更新；根 `AGENTS.md` 的依赖下限、各工作区的 `Package.resolved`、编号与发版留给正式收尾。各仓库在本地合进常驻检出，不推送。 |
| 2026-12-11 | 状态改为 Implemented，取号 0127 | 用户批准收尾，并批准三个上游发版。五个仓库的功能分支都已进集成分支：RuntimeViewer 与 MachOSwiftSection 的 `next` 在 2026-12-10 推送时以变基方式带进了本提案的提交；swift-demangling、MachOObjCSection 以 merge commit 合进 `next`，MachOKitExtensions 合进 `main`（它的版本 tag 都打在 `main` 上）。这三个仓库在公司那台的本地合并基于旧的集成分支，收尾时改在 Ultra 上对最新的远端重新合并：swift-demangling 的 `AGENTS.md` 有一处冲突，是两边各改了相邻的一句，两边都保留；另外两个没有冲突。发版：swift-demangling 0.7.5、MachOKitExtensions 3.8.0、MachOObjCSection 0.10.105。MachOSwiftSection 的下限随之抬到这三个版本；RuntimeViewer 对 MachOKitExtensions 的下限抬到 3.8.0（`RuntimeViewerCore/Package.swift` 与根 `AGENTS.md` 的依赖下限段），六份 `Package.resolved` 改钉新版本与各仓库 `next` 的新提交。四个上游文档里指向草稿的链接改成 0127（代码注释只写 slug）。 |
| 2026-12-11 | 配套文档与术语表 | 不另写 RuntimeViewer 的实现说明：改动的实质在四个上游，各自的实现说明已在第 9 步写好，链接登记在头部「配套文档」；用户手册 Indexing and Derived Data 页的内存数字已在第 9 步更新，没有新的用法要写使用指南。新术语（index record、resolution session、member storage box）已进 MachOObjCSection 与 MachOSwiftSection 的术语表；RuntimeViewer 这边没有新术语，它的术语表不改。 |
| 2026-12-11 | 收尾验证 | Ultra。重新合并后 tree 变了的两个库跑全量测试：swift-demangling 退出码 0（673 个测试）；MachOKitExtensions 退出码 1，唯一的失败 `ImagePointerSlotsTests.cacheSlotsMatchTheProcessForEveryDataPointerOfJavaScriptCore` 在 `origin/main`（3.7.2）上单独重跑同样失败，即已记的后续项。MachOObjCSection 的合并结果与功能分支末端的 tree 相同，沿用实现完成时的验证；`main` 的 CI（GitHub 托管的 macOS 26、Xcode 26.6）第一次没分到 runner 被取消，重跑后 Build 通过、Test 退出码 1，见下一行。按新版本解析：MachOSwiftSection 在干净检出里不用本地依赖 `swift build` → 退出码 0，解析到 swift-demangling 0.7.5、MachOKitExtensions 3.8.0、MachOObjCSection 0.10.105；RuntimeViewerCore 按改后的锁文件 `swift build --build-tests` → 退出码 0，检出的四个上游正是锁文件钉的提交，锁文件没被改写；`ObjCIdleResolutionSessionTests`、`ObjCCorpusResolutionSessionTests`、`RuntimeInterfaceCorpusVisibilityTests` → 退出码 0，14 个测试通过。没有编两个 workspace 与 App。 |
| 2026-12-11 | 后续项：MachOObjCSection 的 `ObjCMetadataSourceTests.wholeBinaryRenderingParity` 在 CI 上随测试顺序变红；用户决定这次不修，照常发 0.10.105 | 这条测试逐类比较整个测试二进制在 image 与 file 两种模式下的渲染，只跳过纯 Swift 类（`_Tt` 开头）。本提案新加的两个夹具类 `ObjCIndexingRuntimeLaidOutFixture`、`ObjCIndexingRuntimeLaidOutSessionSuperclassFixture` 有显式 ObjC 名字、布局由 Swift 运行时决定：`RuntimeLaidOutClassTests` 先跑、让运行时初始化了它们时，image 模式按打印时的布局读、少了 `timestamp`，file 模式仍读出未改写的记录，两边不同；本地单独跑这条测试 → 退出码 0。库代码没问题，是新夹具进了逐类对照。修法：测试开头先经 `NSClassFromString` 初始化这两个类，让失败稳定出现，再把它们移出逐类对照，与已跳过的纯 Swift 类同理。修之前 MachOObjCSection `main` 的 CI 一直是红的。 |
