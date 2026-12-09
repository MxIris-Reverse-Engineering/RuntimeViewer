# 0124 - 依赖镜像为搜索建完语料就放掉索引（语料优先）

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-08
- **最后更新**: 2026-12-09
- **所属愿景**: 无
- **关联提案**: [0002 后台索引](0002-background-indexing.md)、[0029 Find navigator](0029-find-navigator.md)、[0061 派生数据](0061-derived-data.md)、[0065 降低引擎进程的常驻内存](0065-engine-resident-memory.md)、[0066 语料与交叉引用表只常驻用得着的部分](0066-on-demand-corpora-and-cross-references.md)、[0081 系统镜像跨 engine 只存一份](0081-shared-cache-images-across-engines.md)、[0083 语料用一次性的 Swift section 打印](0083-throwaway-corpus-swift-section.md)
- **实现分支 / PR**: `feature/corpus-first-search-indexing`（从 `next` 切出，以合并提交合回 `next`）
- **配套文档**: 实现说明 —— [`DerivedData.md`](../DerivedData.md) 第六节「语料仓库里，读取在哪一步」；使用指南 —— 用户手册 [Indexing and Derived Data](../Wiki/Indexing-and-Derived-Data.md#dependencies-searchable-without-an-index) 与 [Find and Cross References](../Wiki/Find-and-Cross-References.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

后台索引沿依赖展开出来的镜像，主要是为了让 Find 能搜到它们，可现在每个镜像的完整索引（ObjC 与 Swift 两个 section）建出来就一直留到引擎退出。主程序往下 5 层依赖约 560 个镜像，光索引就在引擎进程里常驻约 570 MB，内存小的 Mac 吃不消。而文本搜索和成员搜索只扫语料（Find 用的接口文本），不读索引，语料又能存进派生数据、从磁盘逐个读回。本提案把「为搜索而做的后台索引」改成语料优先：派生数据里已有这个镜像的语料，就直接读回、不打开也不建索引；没有，就建索引、打印语料、存盘，然后放掉这个镜像的索引。搜索范围改按「有语料」算。批次的根镜像（主程序、Always Index 的行）、用户自己打开过的镜像、不在 dyld shared cache 里的镜像照旧保留索引。Settings › Indexing 加一个「保留依赖的索引」开关，默认关，关着就是语料优先。

## 动机

**用户的目标**：让主程序往下 5 层依赖的镜像都能在 Find 里搜到（Settings › Indexing 的 Heuristic Discovery，Depth 设为 5；或 Always Index 的行勾上 Recursive）。

**实测**（2026-12-08，公司那台 Mac Studio，RuntimeViewer 3.0.0 Release 版的 `runtime-viewer-cli`，独立 host 进程里逐个 `load`，`vmmap --summary` 读 malloc 在用量）：

| 加载的镜像 | 个数 | malloc 在用 | footprint |
|---|---|---|---|
| 空 host | 0 | 7 MB | 17 MB |
| 常用框架（Foundation、AppKit、SwiftUI、SwiftUICore、CoreData 等） | 12 | 214 MB | 247 MB |
| TextEdit 主程序往下 5 层依赖的全部镜像 | 556 | 574 MB | 628 MB |

- 5 层依赖的规模：TextEdit 556 个镜像，Xcode 主程序 534 个（`dyld_info -dependents` 逐层展开）。
- 单个镜像：SwiftUI +63 MB、SwiftUICore +51 MB、Foundation 约 +40 MB（含首个镜像的公共开销）、AppKit +26 MB、RealityFoundation（1,623 个类型）+24 MB。
- 建索引的瞬时峰值不明显（加载两个中型框架时 footprint 只多约 9 MB），问题在常驻量。
- 这还没算 App 里另外两项：Find 语料与预建的交叉引用表，各有 64 MB 常驻上限（[0066](0066-on-demand-corpora-and-cross-references.md)）。

**索引常驻是实现造成的，不是搜索的需要。** 文本与成员搜索扫的是语料仓库里的语料（`RuntimeInterfaceCorpusStore.sourcesToSearch(within:searchedAt:)`，`RuntimeViewerCore/Sources/RuntimeViewerCore/Search/Corpus/RuntimeInterfaceCorpusStore.swift:1191`），内存里没有的从派生数据逐个读回（同文件 `readBack(imagePath:transformer:searchedAt:)`，`:1210`），一行都不碰 section。索引在搜索里只起两个作用：圈出「哪些镜像在搜索范围里」，以及第一次打印语料。所以 5 层依赖每次启动都要把 560 个镜像的索引全部建一遍、一直留着，哪怕它们的语料早已存在磁盘上。

## 前期调研

**现状代码怎么走的**

- **后台索引在 App 进程里调度**：每个引擎一个 `RuntimeBackgroundIndexingManager`（`RuntimeViewerCore/Sources/RuntimeViewerCore/BackgroundIndexing/RuntimeBackgroundIndexingManager.swift`），App 的 `RuntimeBackgroundIndexingCoordinator` 经 `engine.backgroundIndexingManager.startBatch(...)` 发起批次（`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/BackgroundWork/Indexing/RuntimeBackgroundIndexingCoordinator.swift:438`、`:558`）。
- **依赖展开**：`expandDependencyGraph(roots:)`（Manager `:411`）做 BFS；**遇到已索引的镜像整个跳过、不再往下走**（`:441` 的 `isImageIndexed` 后直接 `continue`）。
- **逐个镜像**：`runSingleIndex(batchID:path:)`（Manager `:624`）调 `engine.loadImageForBackgroundIndexing(at:)`，一条命令发到服务进程：dlopen 加建两个 section（`RuntimeEngine+BackgroundIndexing.swift:38`），回来后发 `imageDidIndexSubject`。
- **语料**：App 的 `FindCorpusCoordinator` 订阅 `imageDidIndexPublisher`（`FindCorpusCoordinator.swift:910`、`:965`），对每个刚索引的镜像请求构建；引擎的 `_buildInterfaceCorpus` 先查派生数据、没有才打印，且**只接受已索引的镜像**（`RuntimeEngine+Search.swift`，`guard await _isImageIndexed(...) else { return .imageNotIndexed }`）。
- **已有的「只读回、不打印」**：`_restoreInterfaceCorpora(for:transformer:)`（`RuntimeEngine+Search.swift`）不要求镜像已索引，但只有 Always Index 的行在批次派发时用（`RuntimeEngineBackgroundWork.swift:126-133`），依赖镜像没有这条路。
- **释放索引的积木已经有了、没人调用**：`RuntimeSwiftSectionFactory.removeSection(for:)`（`:233`）、`RuntimeObjCSectionFactory.removeSection(for:)`（`:156`）只在注释里被提到；引擎只在停止时调 `removeAllSections()`（`RuntimeEngine.swift` 的 `releaseIndexedSections()`）。C++ 的工厂只有 `removeAllSections()`。
- **搜索范围**：Find 的范围选择器列的是 `engine.indexedImagePathList()`（`FindScopeChooserViewModel.swift:195`）；Open Quickly 的对象（`OpenQuicklyCatalog.swift:74`）、交叉引用（`CrossReferenceQuery.swift:29`）、Keep Cross References Ready（`CrossReferencePreparationCoordinator.swift`，订阅 `imageDidIndexPublisher`）都按已索引镜像算。
- **新命令发给旧对端的规矩**：注入进程里旧版本的载荷收到不认识的命令会断开连接（PR121.73），所以新命令按引擎来源只发给同一版本的服务进程，先例是 `RuntimeEngine.diagnosesImageLoadsOnRequest`（`ImageLoadDiagnosis/RuntimeEngine+ImageLoadDiagnosis.swift:11`）。
- **派生数据只在三个服务进程里**：本地 service、Mac Catalyst service（`RuntimeDerivedData.enableInThisProcess()`）与文件 service（只存它读的那份 cache）；只收 dyld shared cache 的镜像（`Documentations/DerivedData.md`）。

**每个镜像的索引里是什么**（12 个框架的内存图，`leaks --dominatorTree --groupByType`，共 218 MB）：ObjC 索引 34.5 MB（每个类的全部方法、属性、ivar、协议完整解析成 `ObjCClassInfo` 常驻）；Swift 符号索引 `SwiftSymbolIndexStore` 31 MB；全部 Swift 符号的反解树 `NodeStore` 27 MB；单行 `SymbolTable` 12.8 MB；Swift 声明索引约 19 MB；其余分散。逐项瘦身的余地另起一篇提案（见「替代方案」）。

**验证过什么**

- **小实验：放掉 section 之后内存能不能还回去，还是被上游的进程级缓存留住** —— 做法：exit test 子进程里，本地引擎建 20 个系统框架（Foundation、AppKit、SwiftUI、SwiftUICore、RealityFoundation 等）的索引，三个工厂 `removeAllSections()`，等 3 秒，量 `malloc_zone_statistics` 的在用字节与 footprint，重复两轮，第一轮前后各存一张内存图；结论：放掉后 malloc 在用从 288 MB 降到 26 MB（基线 3 MB），还回去 91%；第二轮 290 → 28 MB，每轮只多约 2 MB，不累积。剩下的约 23 MB 由进程级静态缓存留着（3 个基础镜像的符号偏移表约 3.5 MB、反解节点约 2.9 MB、镜像树约 1 MB 等），量级固定。footprint 只降到 102 MB，下一轮建索引复用了这部分（第二轮峰值 145 MB），不叠加；证据：Ultra 上 `RUNTIMEVIEWER_INDEX_RELEASE_PROBE=<目录> swift test --filter IndexReleaseMemoryProbe`（Debug）→ `cycle 1 indexed 20 images in 119 s … malloc in use 288 MB` / `cycle 1 released every section … malloc in use 26 MB` / `cycle 2 … 290 MB` / `cycle 2 released … 28 MB`；分支 `spike/corpus-first-search-indexing-index-release`（本地，未推送）。所以不需要先改上游的缓存。
- **TextEdit 5 层依赖的全量加载**（见「动机」）：556 个镜像 58 秒建完，2 个镜像本机不存在（`libobjc-env.dylib`、`RemoteProcessingBlock`），其余全部成功。
- **打印语料留下的进程级缓存不随镜像数累积（检查点 C1 验证，写提案时还是推测）。** 0083 实测给 5 个大镜像打印后多留约 25 MB（符号查找表约 11 MB、反解节点约 3 MB、ObjC 方法层级约 2.6 MB 等）；C1 里打印 433 个镜像的语料后，结束时比全部读回的那次只多约 27 MB，量级相同。所以没有插入「上游缓存按镜像移除」那一步。

## 提议方案

1. **引擎多一条命令：为搜索准备一个镜像**（`RuntimeEngine.prepareImageForSearch(at:transformer:keepsIndex:)`），在服务进程里一次做完：
   - 语料仓库里已有、或派生数据里存着这个 Transformer 设置下的语料 → 直接登记为可搜（读摘要，放得下就整份读进内存），**不 dlopen、不建索引**；
   - 否则 dlopen、建两个 section、打印语料（照旧用一次性 Swift section）、存进派生数据；之后若调用方要求放掉、且索引是这次调用建出来的，就放掉这个镜像的 section；
   - 回复说明结果是「读回」还是「建出」、索引有没有留下。
2. **后台索引的批次分两种**：照旧建索引的，和为搜索准备的。为搜索准备的批次里，根镜像保留索引，沿依赖展开出来的镜像放掉索引；Settings › Indexing 的「Keep Indexes of Dependencies」开着时全部保留。语料开关关着、或引擎的服务进程不是这一版时，批次照旧建索引。
3. **依赖展开在「为搜索准备」时穿过已索引的镜像**：已索引的根照样往下读它的依赖；跳过的判据从「已索引」换成「已可搜」（这个 Transformer 设置下语料在内存或在盘上）。
4. **搜索范围改按「有语料」算**：引擎多一条跨镜像的查询 `searchableImagePathList()`（内存里的与存盘的语料）；Find 的范围选择器列出它与已索引镜像的并集；Report 与 Find 的摘要照旧。Find 的范围菜单分成两项：默认的 **Searchable Images** 搜所有有语料的镜像（即原来的行为），**Indexed Images** 回到它字面的意思，文本与成员搜索只读此刻已索引的镜像——由引擎在搜索时按自己的已索引清单收窄（查询的 `isLimitedToIndexedImages`）；Edit › Find 的「Find in Indexed Images…」改名「Find in Searchable Images…」，快捷键不变（第 8 步，C2 之前补上）。
5. **App 一侧接上**：后台索引协调器给为搜索准备的批次带上当前 Transformer 设置与保留规则；语料协调器订阅新的 `imageDidBecomeSearchablePublisher`，把读回或建出的镜像记成「已建好」，不再为它们另发构建请求；改 Transformer 设置时，后台索引协调器重新派发为搜索准备的批次。
6. **不放掉索引的情形**：批次的根；用户打开过的镜像（服务进程记下经前台加载命令建出索引的镜像，准备途中被打开的也算）；不在 dyld shared cache 里、没有派生数据可退的镜像；调用前就已索引的镜像。被放掉的镜像以后被打开，照现有路径按需建索引，之后一直保留。

**没有询问就采用的假设**（用户看过简报，不反对即采用）

- 派生数据里已有语料的镜像完全不打开、不建索引；第一次没有派生数据的启动照旧要建索引、打印。
- 不在 dyld shared cache 里的镜像（例如 App 自带的框架）保留索引。
- 点开搜索结果时照现有路径按需给那个镜像建索引（Manual Loading），之后一直保留。
- 改 Transformer 设置后，盘上没有新设置对应语料的镜像，重新建索引、打印、再放掉。
- 「读回或建、印、存、放」在服务进程里一次做完，每个镜像只往返一次，同时在建的索引不超过 Max Concurrent Tasks。
- 开关只在下一次派发批次时生效：开着时已放掉的不回填，关掉时已留下的不补放。

### 非目标

- **不瘦身每个镜像的索引本身**：ObjC 改成打印时才解析、符号表与反解树改紧凑存法等，改的是 MachOObjCSection、MachOKitExtensions、MachOSwiftSection 三个上游，另起一篇提案，排在本篇之后。
- **不让被放掉索引的镜像进 Open Quickly 的对象搜索**：要把对象名单存进派生数据，列为后续项。Find 的文本搜索照样能按类型名找到它们。
- **不让关系搜索（子类、遵循）与交叉引用覆盖被放掉索引的镜像**：它们要读 section；要覆盖得另存一份紧凑的关系表或改为按需建，列为后续项。
- **不改用户打开镜像、Always Index 行的行为**：它们照旧建索引并保留。
- **不改语料与交叉引用表的 64 MB 常驻上限**，也不改派生数据的文件格式。
- **不碰 CLI host 与 MCP**：它们不跑后台索引。
- **不给已开着的旧版对端发新命令**：注入的进程、Bonjour 对端、直连 TCP 照旧走现在的路径。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerCore/.../Sections/CPlusPlus/RuntimeCPlusPlusSectionFactory.swift` · `RuntimeCPlusPlusSectionFactory` | 修改 | 加 `removeSection(for:)`（连同 `CPlusPlusSymbolIndexStore.shared` 里这个镜像的条目） | 放掉一个镜像时三个工厂对称；用户看过 C++ 对象的镜像本就保留，这里只为完整 | 1 |
| `RuntimeViewerCore/.../Sections/RuntimeCPlusPlusSectionProviding.swift`、`RuntimeObjCSectionProviding.swift`、`RuntimeSwiftSectionProviding.swift` | 修改 | 协议加 `removeSection(for:)` 要求 | 引擎经协议持有工厂 | 1 |
| `RuntimeViewerCore/.../Engine/RuntimeEngine.swift` · `RuntimeEngine` | 修改 | 加 `indexKeepingImagePaths`（索引要保留的镜像）：前台加载命令（`_loadImage(at:progressContinuation:)`、`_objects(in:…)`）一开始、取 section 之前就记入，后台加载命令与保留索引的准备在加载前记入；加内部的 `removeIndex(ofImageAt:)`：从三个工厂移除、从 `loadedImagePaths` 之外的索引记录里去掉 | 判断「能不能放」与真正放掉 | 1、2 |
| `RuntimeViewerCore/.../Search/RuntimeSearchPreparationResult.swift` | 新增 | `RuntimeSearchPreparationResult`（`restored(_, isIndexed:)` / `built(summary, isIndexed:)`，计算属性 `isIndexed`） | 一次准备的结果，过线 | 2 |
| `RuntimeViewerCore/.../Search/RuntimeEngine+SearchPreparation.swift` | 新增 | `prepareImageForSearch(at:transformer:keepsIndex:)`、本地实现 `_prepareImageForSearch`、`preparesImagesForSearch`（来源闸门）、`imageDidBecomeSearchablePublisher` | 方案第 1、5 条 | 2 |
| `RuntimeViewerCore/.../Search/Corpus/RuntimeInterfaceCorpusStore.swift` · `RuntimeInterfaceCorpusStore` | 修改 | 加 `searchableCorpus(forImageAt:transformer:)`：内存里或存盘的同设置语料直接给摘要；`restore` 复用于单个镜像 | 准备时先查可搜，查到就不建索引 | 2 |
| `RuntimeViewerCore/.../Engine/Commands/RuntimeEngineCommandName.swift`、`RuntimeEngine+Commands.swift`、`RuntimeEngine+BuiltInHandlers.swift` | 修改 | 新命令名 `prepareImageForSearch`、`searchableImagePathList`，命令结构与本地处理 | 走现有命令机制 | 2、3 |
| `RuntimeViewerCore/.../SharedCache/RuntimeEngine+SpanningCommands.swift` | 修改 | `searchableImagePathList` 作为跨镜像命令，参与者的答案取并集 | 借用 shared cache 镜像的引擎要合起所有者的答案 | 3 |
| `RuntimeViewerCore/.../Search/RuntimeEngine+Search.swift` | 修改 | 加 `searchableImagePathList()` 与本地实现（语料仓库的内存与存盘两部分） | 方案第 4 条 | 3 |
| `RuntimeViewerCore/.../BackgroundIndexing/RuntimeIndexingBatch.swift`、`RuntimeIndexingBatchMode.swift`（新增） | 修改 / 新增 | 批次带 `mode`：`.index` 或 `.search(transformer:keepsDependencyIndexes:)`，以及根镜像集合 | 两种批次分开 | 4 |
| `RuntimeViewerCore/.../BackgroundIndexing/RuntimeBackgroundIndexingManager.swift` | 修改 | `startBatch` 收 `mode`；`expandDependencyGraph` 在 `.search` 下穿过已索引的镜像、按「已准备好」跳过（`isPrepared(_:transformer:keepsIndex:)`：可搜，保留索引的根还要已索引）；`runSingleIndex` 在 `.search` 下调 `prepareImageForSearch`，根传 `keepsIndex: true`、依赖按设置 | 方案第 2、3 条 | 4 |
| `RuntimeViewerCore/.../BackgroundIndexing/RuntimeEngine+BackgroundIndexing.swift` | 修改 | 加 `isImageSearchable(path:transformer:)`（BFS 的跳过判据之一）；本地的 `_loadImageForBackgroundIndexing(at:keepsIndex:)` 由调用方说明是否记进 `indexKeepingImagePaths`（后台加载命令传 true） | 方案第 3 条；后台加载的镜像不被准备命令放掉 | 2、4 |
| `RuntimeViewerPackages/.../RuntimeViewerSettings/Settings+Types.swift` · `Settings.Indexing` | 修改 | 加 `keepsDependencyIndexes: Bool`，`@Default(false)` | 设置开关 | 5 |
| `RuntimeViewerPackages/.../RuntimeViewerSettingsUI/Components/IndexingSettingsView.swift` | 修改 | Background Indexing 一节加「Keep Indexes of Dependencies」开关与说明 | 设置开关 | 5 |
| `RuntimeViewerPackages/.../RuntimeViewerAppCore/BackgroundWork/Indexing/RuntimeBackgroundIndexingCoordinator.swift` | 修改 | 派发批次时按语料开关、引擎闸门与设置选 `mode`；Transformer 设置变化时重新派发为搜索准备的批次 | 方案第 5 条 | 5 |
| `RuntimeViewerPackages/.../RuntimeViewerAppCore/BackgroundWork/FindCorpus/FindCorpusCoordinator.swift` | 修改 | 订阅 `imageDidBecomeSearchablePublisher`：记成已建好或已读回、进 Report 的历史、发 `corpusBuilt`，不另发构建请求；Transformer 重建时不再为被放掉的镜像发构建请求 | 方案第 5 条 | 6 |
| `RuntimeViewerPackages/.../RuntimeViewerAppCore/Find/Scope/FindScopeChooserViewModel.swift` | 修改 | 列出 `indexedImagePathList()` 与 `searchableImagePathList()` 的并集 | 方案第 4 条 | 6 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/...` | 新增 | 释放、准备、BFS、跨镜像命令的测试；内存验收的 exit test | 每步的行为 | 1–4、C1 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/SharedCache/SharedCacheRoutingDeclarationTests.swift` | 修改 | 登记两条新命令的路由种类 | 每条命令要声明路由（`RuntimeViewerCore/Sources/AGENTS.md`） | 2、3 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/...` | 新增 / 修改 | 两个协调器与范围选择器的测试 | 每步的行为 | 5、6 |
| `Documentations/Wiki/Indexing-and-Derived-Data.md`、`Settings-Reference.md`、`Find-and-Cross-References.md` | 修改 | 新开关、依赖镜像不常驻索引、哪些功能只覆盖有索引的镜像 | 用户手册与代码同批 | 7 |
| `Documentations/DerivedData.md`、根 `AGENTS.md`（*Engine work is shared…* 一段）、`Documentations/Glossary.md`、`Documentations/Evolutions/README.md` | 修改 | 「有语料不等于已索引」一节补准备路径；后台工作一段补「依赖镜像建完语料即放」；术语「为搜索准备」；两条后续项 | 文档同批 | 7 |
| `RuntimeViewerCore/.../Search/RuntimeInterfaceSearchQuery.swift`、`RuntimeMemberSearchQuery.swift` | 修改 | 加可选的 `isLimitedToIndexedImages`，不限时为 `nil`、不编码这个键 | Indexed Images 范围要让引擎只读已索引的镜像；旧对端忽略这个键，而它本来就没有只有语料的镜像 | 8 |
| `RuntimeViewerCore/.../Search/RuntimeEngine+Search.swift` · `_searchInterfaces`、`_searchMembers` | 修改 | 限定时把 `imagePaths` 收窄到此刻已索引的镜像（`searchedImagePaths(of:isLimitedToIndexedImages:indexedImagePaths:)`），摘要的「未建」也按收窄后的范围算 | 与搜索同一时刻取已索引清单，扩大范围的补搜照样只读已索引的 | 8 |
| `RuntimeViewerPackages/.../RuntimeViewerAppCore/Find/Query/FindMode.swift` · `FindScope`、`FindQuery` | 修改 | 加 `allSearchableImages`（默认、不加强调色）；`allIndexedImages` 改指只读已索引的镜像，编码不变 | 范围的名字与它搜的镜像对得上 | 8 |
| `RuntimeViewerPackages/.../RuntimeViewerAppCore/Find/Scope/FindScopeMenu.swift`、`Find/FindViewModel.swift`、`Find/Scope/FindScopeChooserViewModel.swift`、`Find/FindSession.swift` | 修改 | 菜单多一项 Searchable Images；文本与成员请求在 Indexed Images 下带 `isLimitedToIndexedImages: true` | 方案第 4 条 | 8 |
| `RuntimeViewerUsingAppKit/.../App/MainMenuController.swift`、`Find/FindViewController.swift` | 修改 | 菜单项改名 Find in Searchable Images…；范围按钮的初始标题 | 菜单名与默认范围一致 | 8 |
| `RuntimeViewerCore/Tests/.../SearchPreparation/SearchableImagePathListTests.swift`、`RuntimeViewerPackages/Tests/...`（`FindViewModelTests`、`FindRecentQueriesTests`、`FindCrossReferenceTests`、`FindScopeChooserViewModelTests`、AppUI 的两个标题测试） | 新增 / 修改 | 限定搜索与线格式的测试；默认范围与标题改为 Searchable Images | 第 8 步的行为 | 8 |
| `Documentations/Wiki/Find-and-Cross-References.md`、`Indexing-and-Derived-Data.md`、`Troubleshooting.md`、`Keyboard-Shortcuts.md`、`Browsing-Images-and-Objects.md`、`README.md`、`Documentations/Glossary.md` | 修改 | 两个范围、菜单项新名字 | 用户手册与代码同批 | 8 |

## 架构图

改了什么（App 与服务进程之间，一个依赖镜像的处理）：

```text
App process                                     Service process (local / Catalyst)
-----------                                     ----------------------------------
RuntimeBackgroundIndexingManager
  runSingleIndex(path)
-   engine.loadImageForBackgroundIndexing ───►  dlopen + build ObjC/Swift sections   (kept forever)
-   imageDidIndexSubject.send(path)
-   FindCorpusCoordinator.requestBuild ──────►  corpus store: read derived data, else print + store
+   engine.prepareImageForSearch(path,
+       transformer, keepsIndex: false) ──►  corpus store has it (memory or disk)?
+                                                 yes → mark searchable            (no dlopen, no index;
+                                                       keepsIndex: true → index it too)
+                                                 no  → dlopen + build sections
+                                                       print corpus (throwaway Swift section)
+                                                       store in derived data
+                                                       remove sections unless in indexKeepingImagePaths
+   imageDidBecomeSearchableSubject.send ◄────  result: .restored(isIndexed:) / .built(isIndexed:)
+   FindCorpusCoordinator records it (no build request)
```

搜索范围与依赖展开：

```text
Find scope chooser
-   indexedImagePathList()
+   indexedImagePathList() ∪ searchableImagePathList()      (corpora in memory + stored)

expandDependencyGraph(roots), mode == .search
-   isImageIndexed(path) → skip image and its dependencies
+   isPrepared(path, transformer, keepsIndex) → skip image only
+       searchable, and indexed too for a root that keeps its index
+   indexed images are still walked for their dependencies

Which images keep their index
    batch roots (main executable, Always Index rows)        keep
    images a keeping load reached (indexKeepingImagePaths)    keep
        (user requests, .index batches, preparations keeping the index)
    images outside the dyld shared cache                      keep
+   dependencies, Keep Indexes of Dependencies off            remove index after storing
```

## 详细设计

### 引擎接口（RuntimeViewerCore）

```swift
/// What preparing an image for search did.
public enum RuntimeSearchPreparationResult: Codable, Sendable, Hashable {
    /// The corpus was in memory or in derived data under the transformer and
    /// was taken as it is: nothing was printed. `isIndexed` says whether the
    /// image is indexed afterwards — always when the caller kept the index,
    /// which indexes the image; otherwise only when it was indexed already.
    case restored(RuntimeInterfaceCorpusRestoredImage, isIndexed: Bool)
    /// The image was indexed, its corpus printed and stored. `isIndexed` says
    /// whether the image is still indexed afterwards.
    case built(RuntimeInterfaceCorpusBuildSummary, isIndexed: Bool)

    /// Whether the image is indexed once the preparation is done.
    public var isIndexed: Bool { get }
}

extension RuntimeEngine {
    /// Whether `prepareImageForSearch(at:transformer:keepsIndex:)` may be
    /// asked: the process serving this engine is of this build. Mirrors
    /// `diagnosesImageLoadsOnRequest`; an injected payload of an earlier release
    /// drops its connection on a command it does not know (PR121.73).
    public nonisolated var preparesImagesForSearch: Bool { get }

    /// Makes the image at `path` searchable under `transformer`, indexing it
    /// only when no corpus of it is at hand, in the process that serves this
    /// engine — or, for a shared cache image this engine borrows, in its owner's.
    ///
    /// When `keepsIndex` is true the image is indexed afterwards either way —
    /// one whose corpus is read back is loaded and indexed too. When it is
    /// false, the index the request builds is removed once the corpus is in
    /// derived data — unless the image was indexed before the request, a load
    /// that keeps its index reached it meanwhile, or it has no derived data to
    /// read its corpus back from. No default: whether the image stays indexed
    /// is the caller's decision.
    public func prepareImageForSearch(
        at path: String,
        transformer: Transformer.Configuration,
        keepsIndex: Bool
    ) async throws -> RuntimeSearchPreparationResult

    /// Every image a text or member search reads: the corpora in memory and
    /// the ones stored in derived data, under any transformer.
    public func searchableImagePathList() async throws -> [String]

    /// Each image `prepareImageForSearch` made searchable, with what it did.
    public nonisolated var imageDidBecomeSearchablePublisher: some Publisher<(imagePath: String, result: RuntimeSearchPreparationResult), Never> { get }
}
```

三个调用点：

```swift
// Background indexing, a dependency of a search batch (the common case)
let result = try await engine.prepareImageForSearch(at: path, transformer: transformer, keepsIndex: false)

// Background indexing, a batch root, or Keep Indexes of Dependencies on
let result = try await engine.prepareImageForSearch(at: path, transformer: transformer, keepsIndex: true)

// Find's scope chooser
let imagePaths = try await Set(engine.indexedImagePathList()).union(engine.searchableImagePathList())
```

- **命令与路由**：`PrepareImageForSearchCommand` 关于一个镜像（`subjectImagePath` = 路径；`indexesSubjectImage` 不标——它承诺「请求返回时两个 section 都在」，而准备可能只读回、也可能建完又放掉，所以由 `prepareImageForSearch` 按结果发通知、记借用方的已索引镜像），借用的 shared cache 镜像交给所有者回答；它是不报进度、只为能撤回的进度命令（`cancelsAcrossConnections`，照 `RestoreInterfaceCorporaCommand`），批次取消时服务进程里的语料构建一并撤回；`SearchableImagePathListCommand` 是跨镜像命令，参与者的答案取并集。两条都登记进 `SharedCacheRoutingDeclarationTests`。
- **闸门**：`preparesImagesForSearch` 对本地、文件、框架实例与 Mac Catalyst 引擎（服务进程是 App 内嵌的同一版本）为 true，其余为 false。Mac Catalyst 引擎在 `RuntimeSource` 上不是单独的 case，按 `RuntimeSource.macCatalystClient` 的标识认，实现时核对。闸门为 false 的引擎，Manager 照旧调 `loadImageForBackgroundIndexing(at:)`。
- **本地实现 `_prepareImageForSearch`**：
  1. 规范化路径；`interfaceCorpusStore.searchableCorpus(forImageAt:transformer:)` 有答案就不打印（读摘要、放得下整份读进内存，与 `restore(imagePaths:transformer:)` 同一套）：`keepsIndex` 为 false 时回 `.restored(_, isIndexed:)`，`isIndexed` 报镜像此刻是否已索引；为 true 时再走 `_loadImageForBackgroundIndexing(at:keepsIndex: true)` 建索引，回 `.restored(_, isIndexed: true)`。批次的根因此在第二次启动、语料从派生数据读回时照样有索引。
  2. 记下调用前是否已索引；`_loadImageForBackgroundIndexing(at:keepsIndex:)` dlopen 并建 section（与后台加载命令的本地实现同一段，不发 `imageDidLoad`）。`keepsIndex` 照本次请求传：为 true 时加载前就把镜像记进 `indexKeepingImagePaths`，为 false 时什么也不记。
  3. `interfaceCorpusStore.build(...)` 打印并存盘；构建在仓库里排队、一次一个，本命令一直等到它结束，所以同时被建着的索引不超过 Manager 的并发槽位数。
  4. `keepsIndex` 为 false，且调用前未索引、镜像不在 `indexKeepingImagePaths`（这一步放在最后一次等待之后读）、语料确实存进了派生数据（`hasStoredCorpus(for:transformer:)`）时，调 `removeIndex(ofImageAt:)`。放完再查一次集合：放的途中有要保留索引的加载进来（它可能拿到了还没放掉的 section 就返回了），就重新建索引。回 `.built(summary, isIndexed:)`。
  5. App 一侧的 `RuntimeEngine` 收到回复后发 `imageDidBecomeSearchableSubject`；结果的 `isIndexed` 为 true（`.restored` 或 `.built` 都算）时也发 `imageDidIndexSubject`（Keep Cross References Ready 与 Open Quickly 照旧认它），借用方还把镜像记进自己的已索引借用镜像。
- **`indexKeepingImagePaths`**：服务进程里索引要保留的镜像，凡是要保留索引的加载都记入：前台加载命令（`isForegroundLoad` 的命令：`LoadImageCommand`、`LoadImageWithProgressCommand`、`ObjectsInImageCommand` 等）一开始、取 section 之前就记入（与后台加载对齐：等 section 期间恰好有准备打印完、读集合、放掉索引的窗口），不论 section 是这次建的还是早已建好；后台加载命令（`LoadImageForBackgroundIndexingCommand`，`.index` 批次、展开时为读依赖先加载的根、泛型特化候选都走它）与 `keepsIndex` 为 true 的准备在加载前记入。`keepsIndex` 为 false 的准备不记，否则它会把自己记成「要保留」。准备途中有这些加载到达同一镜像，它在第 4 步前进入集合，于是不放——例如第一次启动时，没勾 Recursive 的 Always Index 行同时落在主程序批次的依赖里，两个批次并发处理它。
- **`removeIndex(ofImageAt:)`**：依次 `swiftSectionFactory.removeSection(for:)`、`objcSectionFactory.removeSection(for:)`、`cPlusPlusSectionFactory.removeSection(for:)`；不 dlclose（系统框架卸载不了，也不该卸载）；`loadedImagePaths` 保留（镜像仍在进程里）。之后 `isImageIndexed` 为 false，打开它走现有的按需建索引。

### 后台索引（Manager，App 进程）

```swift
/// How a background indexing batch treats its images.
public enum RuntimeIndexingBatchMode: Sendable, Hashable {
    /// Index every image and keep it indexed — today's batches.
    case index
    /// Make every image searchable; the roots keep their index, the dependencies
    /// keep theirs only when `keepsDependencyIndexes` is true. An image that
    /// keeps its index is indexed even when its corpus was read back.
    case search(transformer: Transformer.Configuration, keepsDependencyIndexes: Bool)
}
```

- `startBatch(rootImagePath:depth:maxConcurrency:reason:)` 与多根的那个重载各加 `mode:` 参数，默认 `.index`（现有调用不变）；`RuntimeIndexingBatch` 记下实际跑的 `mode`。保留索引的根集合只存在 Manager 内部的批次状态里（`indexKeepingImagePaths`），不进公开的批次结构：交给所有者的镜像在所有者的批次里都是根，只有借用方原来的根才保留索引，所以交接走一个模块内的 `startBatch(roots:…:indexKeepingImagePaths:)`（测试也用它把替身根当作依赖）；公开的多根重载把每个根都当作保留索引的根。多根批次照旧把别的批次正在做的根与镜像留给那个批次（`isUnderWay(_:keepingIndex:)`），但要保留索引的镜像只留给会让它保持已索引的批次：在途的 `.search` 批次里它还是没开始的依赖，就把它加进那个批次的保留集合；那个批次已经在不保留索引地准备它、或已做完，就另起保留索引的批次再准备一次——新准备在加载前记进 `indexKeepingImagePaths`，旧的于是不放，或已放掉的由新的重建。借用方把所有者的某个 `.search` 批次正当作依赖处理的镜像当作根交过来时，就是这种情形。
- **闸门在 Manager 一侧**：引擎的 `preparesImagesForSearch` 为 false 时，`.search` 批次整批按 `.index` 跑（展开也照 `.index` 的规则），`batch.mode` 记为 `.index`；交给所有者的借用镜像仍按 `.search` 交过去，由所有者的进程准备。
- `expandDependencyGraph(roots:mode:indexKeepingImagePaths:)`：`.search` 下，已索引的镜像照样读依赖往下走；`isPrepared(_:transformer:keepsIndex:)` 为 true 的镜像不进 items（它的依赖仍往下走）：`engine.isImageSearchable(path:transformer:)` 为 true，且对 `indexKeepingImagePaths` 里的镜像（保留索引的根）还要 `isImageIndexed` 为 true。否则勾了 Recursive 的 Always Index 行在语料已存盘时，根会一直没有索引。问的时候抛错一律当作没准备好；借用镜像不问，一律交给所有者，由所有者的展开决定。依赖不论 `keepsDependencyIndexes` 都只看「可搜」：开关打开后不回填已放掉的索引。`.index` 下行为不变。
- **没有待处理的镜像就不起批次**：`.search` 展开穿过已准备好的镜像一路走到底，每次派发都会把解析不了、打不开的依赖重新列成 `.failed` 项；所以 `.search` 下 items 里没有非失败项时不起批次、返回 `nil`（与 `.index` 停在已索引的根上一样），有待处理项时失败项照旧列出。
- `isImageSearchable(path:transformer:)` 是一条新命令（关于一个镜像，借用镜像问所有者；只问同一版本的进程，闸门关着就当不可搜）：同一 Transformer 设置的语料在内存里、或在语料仓库已登记的存盘语料里（`hasCorpus(for:transformer:)`），不读盘。进程启动后还没读过的派生数据因此不算可搜，这些镜像照样进批次，由准备命令便宜地读回。
- `runSingleIndex`：`.search` 时调 `prepareImageForSearch`，根传 `keepsIndex: true`，依赖传 `keepsDependencyIndexes`；否则照旧。任务状态照旧 `.completed` / `.failed` / `.cancelled`。
- 借用 shared cache 镜像的引擎（本机附加的进程）把这些镜像交给所有者的 Manager（`handingOverBorrowedImages`），`mode` 跟着交过去；泛型特化候选镜像的交接行为不变。
- **去重不看 `mode`**（现有的 `findActiveBatchID`）：根上已有批次在跑时，再请求 `.search` 只拿回旧批次的标识。所以第 5 步改 Transformer 设置后重新派发前，先取消旧的为搜索准备的批次。

### App 一侧

- **设置**：`Settings.Indexing.keepsDependencyIndexes`，默认 `false`。它在顶层的 `indexing` 之内，`accessPersistedValues()` 已读到 `indexing`，不需要改；`SettingsPersistenceTests` 的顶层键清单不变。
- **后台索引协调器**：派发 Heuristic Discovery 与勾了 Recursive 的 Always Index 批次时，语料开关开着就用 `.search(transformer: currentTransformer, keepsDependencyIndexes: settings.indexing.keepsDependencyIndexes)`，否则 `.index`；没勾 Recursive 的 Always Index 行（深度 0，只有根）照旧 `.index`。Transformer 设置变化后，挂在语料协调器的 `corporaRebuilt` 上重新派发（接线在 `RuntimeEngineBackgroundWork`）：语料协调器的重建会清掉已登记的存盘语料，各自计时的话这次清理可能把新批次刚准备好的镜像也清掉。重新派发前先取消在途的批次，因为 Manager 按根去重不看 `mode`（判据是 `isCancelledOnTransformerChange(_:transformer:recursiveRowIdentifiers:isOnThisEngine:)`）：本引擎上凡是为搜索派发的批次（Heuristic Discovery 与勾了 Recursive 的行）都取消，除非已在新设置下准备——不论实际跑成哪种 `mode`，服务进程不是同一版本的引擎把它们跑成 `.index`，拿回旧批次就不会再按新设置把借用镜像交给所有者；shared cache 所有者那边只取消 Transformer 不同的 `.search` 批次，借用方用新设置交过去的批次与所有者自己的 `.index` 批次不受影响；主程序批次的 reason 用 `.appLaunch`（与引擎重连时重派相同），勾了 Recursive 的行先移出「已派发」集合再走 `startAlwaysIndexBatches()`。开关的改变只影响之后派发的批次。设置页上开关放在 Heuristic Discovery 一节、紧跟 Depth，只在总开关关着时变灰（它同样作用于勾了 Recursive 的 Always Index 行）。
- **语料协调器**：订阅 `imageDidBecomeSearchablePublisher`：`.restored` 记入 `restoredImagesByImagePath`，`.built` 记 `buildStatesByImagePath[path] = .built(summary)` 并进 `finishedBuilds`，两者都发 `corpusBuilt`（Find 的搜索在跑时随之扩大范围）、刷新覆盖情况；不为这些镜像另发构建请求。结果的 `isIndexed` 为 true 的镜像记进 Transformer 重建要请求的镜像（`requestedImagePaths`）：它们有索引，重建时构建请求直接重印，后台索引关着也不掉出搜索；`isIndexed` 为 false 的不记，由后台索引协调器重新派发——后台索引关着时它们要等下次派发批次或被打开才重新可搜，这是放掉索引的代价。
- **Find 的范围选择器**：列出两份清单的并集；`searchableImagePathList` 失败（旧对端）时只列已索引的。
- **Find 的两个整体范围**（第 8 步）：`FindScope.allSearchableImages` 是默认，`FindSession` 发出的文本与成员查询 `imagePaths` 为 `nil`；`allIndexedImages` 同样发 `nil`，但带 `isLimitedToIndexedImages: true`，由服务进程在搜索的那一刻按自己的已索引清单收窄——不在 App 一侧先取清单，免得清单与搜索之间有空档，搜索途中新建好语料的镜像经扩大范围补搜时也照样只读已索引的。关系搜索与交叉引用本来只读索引，两个范围下相同。保存过的最近搜索里的 `allIndexedImages` 照旧解码成 Indexed Images：本提案之前两者是同一批镜像，结果不变。

```text
FindScope            text / members request                          service process
-----------          ----------------------                          ---------------
+ allSearchableImages  imagePaths: nil                               every image with a corpus
~ allIndexedImages     imagePaths: nil, isLimitedToIndexedImages ─►  ∩ indexedImagePaths()
  currentImage         imagePaths: [sidebar image]                   as before
  images(set)          imagePaths: set                               as before
```

### 边界情况

- **第一次没有派生数据**：560 个镜像照旧逐个建索引、打印，与现在相同的 CPU 时间；常驻量变成「同时在准备的几个镜像」加语料的 64 MB 上限。
- **派生数据被删（Settings 里的 Delete Derived Data）**：存盘的语料读不回，镜像不再可搜，Report 记一条失败（现有行为）；下一次派发批次会重新准备。
- **语料开关关掉**：协调器撤回语料、批次之后按 `.index` 派发；已放掉索引的镜像不回填，到下次派发才重建。
- **引擎重启（服务进程退出）**：内存里的一切都没了，协调器照现有路径重新派发，派生数据里有的直接读回。
- **文件引擎**：派生数据只存它配对的那份 cache 的镜像；文件里自己的镜像不在 cache 里，保留索引。

## 替代方案考量

- **只瘦身每个镜像的索引**（ObjC 改成打印时才解析、符号表与反解树紧凑存放、数组按元素数分配）：两路只读调研估算，不改行为的几项合计约省 15%，ObjC 懒解析能再省一截；5 层依赖的 570 MB 只降到 400 多 MB，仍与层数成正比。用户选择两条都做、先做本篇；瘦身另起一篇。
- **给全部镜像一个索引内存预算、按最近使用淘汰**（像语料的 64 MB）：能覆盖用户打开过的镜像，但被淘汰的打开过的镜像再看要重建（SwiftUI 在 Release 下约 4 秒），开关与上限都要进设置；用户选只放依赖镜像。
- **Always Index 的行也放**：内存最省，但 Always Index 本来就是用户点名要常驻的；用户选保留。
- **在 App 一侧编排**（照旧建索引，语料协调器建完语料后再发一条「放掉索引」）：每个镜像多两次往返，建索引与打印之间索引会堆积（建得比印得快），读回派生数据仍要先建索引才能入范围；否。
- **在 `_buildInterfaceCorpus` 里对没索引的镜像顺手建索引**：绕过前台与后台两个调度器（现有注释写明了不这样做的理由）；否。
- **默认关、要用户自己打开**：现有行为不变，但低内存的 Mac 要先知道有这个开关；用户选默认开（即「Keep Indexes of Dependencies」默认关）。

## 影响

### 用户可见变化

- Settings › Indexing 的 Background Indexing 一节多一个「Keep Indexes of Dependencies」开关，默认关。说明文字写明：关着时，沿依赖展开的镜像建完可搜的接口文本就放掉索引，省内存；它们仍能被 Find 的文本与成员搜索找到，但不出现在 Open Quickly 的对象搜索、关系搜索与交叉引用里，直到被打开。
- 用户原来依赖「后台索引过的依赖镜像出现在 Open Quickly 对象搜索、关系搜索、交叉引用里」的，替代路径：打开这个开关，或把这些镜像加进 Always Index。
- 打开一个被放掉索引的镜像要重新建索引：小镜像不到 1 秒，SwiftUI 这类大框架 Release 下约 4 秒，进度照旧显示。
- Find 的范围选择器多列出只有语料、没有索引的镜像。
- Find 的范围菜单多一项 **Searchable Images** 并成为默认；**Indexed Images** 只搜此刻已索引的镜像，不加强调色的是 Searchable Images。Edit › Find 的菜单项改名 **Find in Searchable Images…**（⇧⌘F 不变）。
- 有派生数据时，后台索引的批次快得多（读回不打开），Report 里这些镜像照旧显示完成。

### 可发现性

- 新开关在 Settings › Indexing，紧挨 Depth；用户手册的 Indexing and Derived Data 与 Settings Reference 两页写明。
- 默认就是省内存的语料优先，因为目标用户（低内存的 Mac）往往不会去找开关；需要依赖镜像完整功能的用户少，开关给他们。

### 数据与配置兼容

- 设置文件多一个带默认值的字段，旧文件读成 `false`；降级到旧版时旧版忽略这个键。
- 派生数据的文件格式、变体都不变。
- 新命令只发给同一版本的服务进程，注入的进程与网络对端照旧。
- 搜索查询多一个可选键 `isLimitedToIndexedImages`，只在 Indexed Images 范围下出现；旧对端忽略它、搜全部有语料的镜像，与限定的结果相同，因为旧版本不会让镜像只有语料没有索引。最近搜索里存的 `allIndexedImages` 照旧读成 Indexed Images；降级到旧版时，存了 `allSearchableImages` 的那几条读不出、被丢掉，其余照旧。

### 平台与最低版本

- 不变。只有 macOS 上的本地、Mac Catalyst、文件服务有派生数据；iOS 与 visionOS 的引擎闸门为 false 或没有派生数据，行为不变。

### 发布

- 不需要新的权限、entitlement 或隐私清单条目；不影响公证与 Sparkle。

## 落地步骤

1. [x] **放掉一个镜像的索引，并记下用户用过的镜像** —— 改动地图第 1–3 行
   - 依赖：无
   - 行为：`removingTheIndexRemovesBothSectionsOfTheImage`；`imageIsNoLongerIndexedOnceItsIndexIsRemoved`；`removingOneIndexLeavesOtherImagesIndexed`；`loadsRecordTheImageAsKeepingItsIndex`；`objectsOfAnImageRecordItAsKeepingItsIndex`；`foregroundLoadIndexesAnImageWhoseIndexWasRemoved`；另加 `searchPreparationRecordsTheImageOnlyWhenItKeepsItsIndex`、`loadingAnImageRecordsItBeforeItsSectionsAreBuilt`、`listingObjectsRecordsTheImageBeforeItsSectionsAreBuilt`
   - 验收：`queued-build swift test --filter 'IndexRemoval'`（Ultra）→ 全部通过；另跑一个 exit test：建 Foundation 与 AppKit 的索引后只放 AppKit，malloc 在用量降幅不少于建 AppKit 时增幅的 80%
   - 证据：Ultra，Debug，`RuntimeViewerCore` 下 `QUEUED_BUILD_NO_SLOT=1 queued-build swift test --skip-build --scratch-path …/RuntimeViewer-CorpusFirstSearchIndexing-Core --filter IndexRemoval` → 退出码 0，`Test run with 7 tests in 2 suites passed`；内存 exit test（`IndexRemovalMemoryTests`）输出 `after indexing AppKit: 66 MB in use (+35 MB)` / `after removing its index: 32 MB in use (-34 MB, 97% given back)`。实现前先推只含测试的代码编译，报 `no member 'removeIndex'` / `'userIndexedImagePaths'`，确认测试先红。相关既有套件（IndexAggregateLifecycle、SectionFactoryConcurrentRequest、RuntimeEngineIndexState、RuntimeEngineImageDidIndex、CPlusPlusSection、ForegroundLoadDuringBackgroundIndexing）56 个测试通过。

2. [x] **为搜索准备一个镜像** —— 改动地图第 3–7、12 行（新命令 `prepareImageForSearch`）
   - 依赖：步骤 1
   - 行为：`preparingAnImageWithAStoredCorpusDoesNotIndexIt`；`preparingAnImageWithoutACorpusIndexesPrintsAndStoresIt`；`preparationWithoutKeepingTheIndexRemovesTheIndexItBuilt`；`preparationKeepsAnImageIndexedBeforeTheRequest`；`preparationKeepsAnImageOpenedMeanwhile`；`preparationKeepsAnImageOutsideTheSharedCache`；`keepingTheIndexLeavesTheImageIndexed`；`preparationIsRoutedToTheOwnerOfABorrowedImage`；`onlyEnginesOfThisBuildPrepareImagesForSearch`；另加 `preparationKeepsAnImageIndexedForBackgroundIndexingMeanwhile`、`keepingTheIndexIndexesAnImageWhoseCorpusIsStored`
   - 验收：Core 测试里用临时派生数据目录（`DerivedDataTestDirectory`）跑上述测试 → 全过；`SharedCacheRoutingDeclarationTests` 通过
   - 证据：Ultra，Debug，`swift test --skip-build … --filter "ImageSearchPreparationTests|SharedCacheRoutingDeclarationTests|IndexRemoval"` → 退出码 0，`Test run with 18 tests in 4 suites passed`（其中路由声明 42 个用例）。先红：只推测试时 `swift build --build-tests` 退出码 1，报 `no member 'PrepareImageForSearchCommand'`。回归：语料仓库、派生数据、语料快照、远端语料构建、搜索、后台索引 Manager、shared cache 交接与路由、命令注册表、未知命令、交叉引用的所有者路由等 16 个套件 153 个测试通过。

3. [x] **按「有语料」列出可搜的镜像** —— 改动地图第 7–9 行
   - 依赖：步骤 2
   - 行为：`searchableImagePathsListResidentAndStoredCorpora`；`searchableImagePathsCombineTheOwnersAnswers`；`searchFindsAnImageWhoseIndexWasRemoved`；另加 `searchableImagePathsAreAskedOnlyOfEnginesOfThisBuild`、`searchableImagePathsSkipAParticipantOfAnotherBuild`
   - 验收：Core 测试通过；其中最后一条在放掉索引后对该镜像的类型名做文本搜索，命中数与放掉前相同
   - 证据：Ultra，Debug，`swift test --skip-build … --filter "SearchableImagePathListTests|SharedCacheSpanningTests|SharedCacheRoutingDeclarationTests|ImageSearchPreparationTests|IndexRemoval"` → 退出码 0，`Test run with 29 tests in 6 suites passed`。`searchFindsAnImageWhoseIndexWasRemoved`：一个引擎放掉 libobjc 的索引、另一个保留，各搜 `NSObject`，命中总数与命中集合相同且大于 0；把前者的内存语料清掉、从派生数据读回重搜，结果仍相同，镜像始终没有重新建索引。先红：只推测试时编译报 `no member 'searchableImagePathList'`。回归：语料仓库、搜索、派生数据、语料快照、成员、远端语料构建、未知命令、命令注册表、shared cache 路由、交叉引用的所有者路由、请求撤回等 15 个套件 118 个测试通过。

4. [x] **后台索引的「为搜索准备」批次** —— 改动地图第 10–12 行
   - 依赖：步骤 2
   - 行为：`searchBatchPreparesEveryItemInsteadOfLoadingIt`；`searchBatchKeepsTheRootIndexed`；`searchBatchRemovesDependencyIndexesByDefault`；`searchBatchKeepsDependenciesWhenAsked`；`searchExpansionWalksThroughIndexedImages`；`searchExpansionSkipsImagesAlreadySearchable`；`indexBatchBehavesAsBefore`；`searchBatchFallsBackToLoadingOnAnEngineOfAnotherBuild`；另加 `searchBatchOfSeveralRootsKeepsEveryRootIndexed`、`searchBatchOfSearchableImagesStartsNoBatch`、`searchBatchHandsBorrowedImagesOverForSearch`、`searchBatchOnALocalEngineRemovesOnlyTheDependencyIndexes`（真实本地引擎），以及 `isImageSearchable` 的四条（判据、已索引但无语料、闸门、借用镜像问所有者）；评审后加 `searchBatchPreparesARootSearchableButNotIndexed`、`searchExpansionLeavesOutARootSearchableAndIndexed`、`searchExpansionLeavesOutADependencySearchableButNotIndexed`，以及交接的 `handedOverImageKeepsItsIndexInAnOwnerBatchNotAtItYet`、`handedOverImageIsPreparedAgainWhenTheOwnerBatchIsAtIt`，以及 `searchBatchOfFailedItemsOnlyStartsNoBatch`、`searchBatchListsFailedItemsBesideWork`
   - 验收：Core 测试通过
   - 证据：Ultra，Debug，`swift test --skip-build … --filter "SearchBatchTests|ImageSearchabilityTests|SharedCacheRoutingDeclarationTests|RuntimeBackgroundIndexingManagerTests|SharedCacheHandOverTests|ImageSearchPreparationTests|SearchableImagePathListTests|IndexRemovalTests"` → 退出码 0，`Test run with 69 tests in 8 suites passed`。先红：只推测试时编译报 `no member 'isImageSearchable'`、`extra argument 'mode' in call`。回归：后台索引、前台让路、shared cache 交接与特化、索引状态、语料仓库、派生数据、命令注册表等 22 个套件 175 个测试通过。

C1. [x] **检查点：5 层依赖在引擎进程里的常驻量** —— 依赖：步骤 1–4
   - 验收：Ultra 上三个 exit test（环境变量打开、默认不跑），本地引擎配临时派生数据目录，以 TextEdit 为根、深度 5：(a) `.index` 批次，记批次结束时的 malloc 在用量作对照；(b) 同一目录的 `.search` 批次（没有派生数据，要建、要印）；(c) 再跑一次 `.search`（全部读回）。成功信号：(b) 结束时不超过 (a) 的 35%；(c) 不 dlopen 任何新镜像、结束时不超过 (a) 的 20%（原写「全程」，见决策日志）；(b)、(c) 之后对 `NSWindow` 的文本搜索都有命中。三组数字记进决策日志；(b) 超标就按「前期调研」里那条推测插入上游缓存的一步。根：TextEdit 主程序在测试进程里 dlopen 不了，改用它直接链接的 24 个库作多根批次的根、深度 4（闭包相同）；它们在真实场景里是依赖，所以 (b)、(c) 经 Manager 模块内的 `startBatch(roots:…:indexKeepingImagePaths: [])` 把它们当作依赖处理、不保留索引，模拟以 TextEdit 主程序为根、深度 5，比较的就是批次结束时的读数
   - 证据：Ultra（负载约 6），Release 加 `-enable-testing`，`SearchBatchMemoryAcceptanceTests` 的三个测试各自 `swift test --skip-build -c release … --filter SearchBatchMemoryAcceptanceTests/<测试名>`，`RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_DIRECTORY` 指向新目录，三个原始退出码都是 0；24 个替身作为依赖处理（`indexKeepingImagePaths: []`）。批次都是 457 个镜像、0 失败。(a) `.index`：12.2 秒，结束 malloc 364.1 MB。(b) `.search` 建与印：84.5 秒，457 个建完都放掉索引、结束时 24 个替身都没有索引；结束 100.1 MB，比值 0.275，过线；批次中峰值 225.1 MB。(c) `.search` 全部读回：0.5 秒，457 个读回、0 个打印、批次里的镜像新 dlopen 0 个、结束时已索引 0 个；结束 71.9 MB，比值 0.198，过线（余量很小）；批次中峰值 160.5 MB，是读回最大一份语料（AppKit）时的瞬时开销，见决策日志。(b)、(c) 之后搜 `NSWindow` 都是 717 条命中、扫过 457 个镜像。第一次（修复审查发现 R1-1、R1-2 之前）的读数是 (a) 364.6、(b) 97.0（0.266）、(c) 71.6 MB（0.196）。

5. [x] **设置开关与后台索引协调器** —— 改动地图第 13–15 行
   - 依赖：步骤 4
   - 行为：`keepsDependencyIndexesDefaultsToOff`；`settingsWithoutTheKeyDecodeAsOff`；`heuristicBatchIsDispatchedForSearchWhenCorporaAreOn`；`batchIsDispatchedForIndexingWhenCorporaAreOff`；`nonRecursiveAlwaysIndexRowIsDispatchedForIndexing`；`transformerChangeRedispatchesSearchBatches`；`toggleTakesEffectOnTheNextDispatch`；另加 `recursiveAlwaysIndexRowIsDispatchedForSearchWhenCorporaAreOn`、`transformerChangeCancelsTheSearchBatchUnderWay`、`transformerChangeCancelsBatchesDispatchedForSearchWhateverTheirMode` 与设置读写来回一条（`keepsDependencyIndexesRoundTripsThroughTheSettingsFile`）
   - 验收：AppCore 测试通过（`RuntimeViewerAppCoreTests`，Ultra）；设置页的开关只有单元测试，界面要你看：Settings › Indexing 里开关的位置与说明
   - 证据：Ultra，Debug，`RuntimeViewerPackages` 下 `swift test --skip-build … --filter "RuntimeBackgroundIndexingSearchModeTests|KeepIndexesOfDependenciesSettingTests|SettingsPersistenceTests|AppCoreBoundaryTests"` → 退出码 0（两轮汇总 `15 tests in 2 suites passed`、`14 tests in 2 suites passed`）。先红：只推测试时编译报 `no member 'keepsDependencyIndexes'`。变异检查：去掉「重新派发前先取消旧批次」后 `transformerChangeCancelsTheSearchBatchUnderWay` 超时失败（退出码 1）。回归：设置持久化、AppCore 与 App target 边界守卫、跨平台源码守卫、后台索引协调器与 Always Index、派生数据读回、全部 `FindCorpusCoordinator*`、借用 shared cache 等 13 个套件 88 个测试通过。界面：要你看 Settings › Indexing 里「Keep Indexes of Dependencies」紧跟 Depth 的位置与说明文字（本机编不了 App，留给 C2 一起看）。

6. [x] **语料协调器与 Find 的范围选择器** —— 改动地图第 16–17 行
   - 依赖：步骤 3、5
   - 行为：`preparedImageIsRecordedAsBuiltWithoutABuildRequest`（`keepsIndex` 取 false 与 true 各一遍）；`restoredImageIsListedAsRestored`；`preparedImageWidensTheRunningSearch`；`transformerRebuildDoesNotRequestImagesWithoutIndex`；`transformerRebuildRequestsImagesPreparedWithTheirIndex`；`scopeChooserListsSearchableImagesBesideIndexedOnes`；另加 `scopeChooserListsIndexedImagesOfAnEngineOfAnotherBuild`
   - 验收：AppCore 测试通过
   - 证据：Ultra，Debug，`RuntimeViewerPackages` 下 `swift test --skip-build … --filter "FindCorpusCoordinatorSearchPreparationTests|FindScopeChooserViewModelTests|RuntimeBackgroundIndexingSearchModeTests|AppCoreBoundaryTests"` → 退出码 0，`Test run with 32 tests in 4 suites passed`（Ultra 当时 load 约 91，仍全过）。先红：只推测试时五条行为测试等待超时失败、旧对端那条通过。回归：全部 `FindCorpusCoordinator*`、`FindSession*`、`FindViewModelTests`、`FindResultsPresentationTests`、`FindGenerationOptionsTests`、全部 `Report*`、边界守卫、派生数据读回、借用 shared cache、Engine 数据推出等 42 个套件 268 个测试，只有 `FindCrossReferenceTests` 的 Call Hierarchy 一条在 load 约 17 时超时，单独重跑通过（已知的满载偶发，与本步无关）。

C2. [x] **检查点：App 里的 5 层依赖** —— 依赖：步骤 5、6、8
   - 验收：要你看。Find 的范围菜单：默认 Searchable Images 能搜到依赖镜像里的类型，切到 Indexed Images 就只剩已索引镜像里的。在本机编 Debug 版 App（在本机看效果的例外），Settings › Indexing 打开 Background Indexing、Depth 5，开 My Mac 窗口等批次跑完；记本地 service 的 `vmmap --summary` malloc 在用量（对照同一步骤下打开开关的数值）；Find 搜一个依赖镜像里的类型名能命中，点开结果能看到接口；Report 里批次与 Searchable Interfaces 两行正常
   - 证据：用户在 Ultra 上用合入步骤 1–7 的 Debug 版 App 走了一遍，看时指出 Find 的默认范围仍叫 Indexed Images，由此补了第 8 步；之后用户要求收尾，第 8 步的界面没有在 App 里再看过。收尾时 agent 在功能检出上编了整个 App（Tuist workspace，`RuntimeViewer macOS`，Debug，不签名）确认第 8 步在 App target 里的两处改动编得过，没有启动 App。

7. [x] **文档** —— 改动地图第 21–22 行
   - 依赖：步骤 6
   - 行为：用户手册三页、`DerivedData.md`、根 `AGENTS.md` 的后台工作一段、术语表与提案索引的后续项都与实现一致
   - 验收：`.github/workflows/wiki.yml` 的链接检查在本地跑一遍 → 无断链
   - 证据：在 `Documentations/Wiki` 下用 `/bin/bash` 原样跑 workflow 里「Check links between pages」的脚本 → 退出码 0；那段脚本不查锚点，新用到的 `#dependencies-searchable-without-an-index`、`#what-cross-references-read`、`Settings-Reference#transformer` 已逐个对照标题核对。手册 Indexing 页新增「Dependencies Searchable Without an Index」一节（附 C1 的实测数字），Memory 与 Derived Data 两节补充；Settings Reference 加开关一行；Find 页的搜索范围与交叉引用两处改写；`DerivedData.md` 第六节补准备路径；根 `AGENTS.md` 的后台工作一段加三句并把「已索引的根不起批次」限定为建索引的批次；术语表登记「为搜索准备」；提案索引「暂缓的后续项」加四行。

8. [x] **Find 的两个整体范围** —— 改动地图第 23–29 行
   - 依赖：步骤 6
   - 行为：`searchLimitedToIndexedImagesSkipsImagesWithoutIndex`；`indexedImagesLimitKeepsTheWireFormat`；`indexedImagesScopeLeavesOutImagesWithoutIndex`；范围菜单、按钮标题、默认范围与最近搜索标题的既有测试改为 Searchable Images 在前、Indexed Images 加强调色
   - 验收：Core 与 AppCore 测试通过（Ultra）；界面并入 C2 要你看
   - 证据：Ultra，Debug。Core 下 `swift test --skip-build … --filter "SearchableImagePathListTests|RuntimeInterfaceSearchImageGenerationOptionsTests|ImageSearchPreparationTests|RuntimeInterfaceCorpusStoreTests|SearchBatchTests|ImageSearchabilityTests|SharedCacheRoutingDeclarationTests|…"` → 退出码 0，`Test run with 89 tests in 8 suites passed`。先红：只加字段、引擎不收窄时 `searchLimitedToIndexedImagesSkipsImagesWithoutIndex` 五处断言失败。`RuntimeViewerPackages` 下 `--filter "Find|AppCoreBoundaryTests|AppTargetBoundaryTests|CrossPlatformSourceGuardTests"` → 退出码 0，`214 tests in 33 suites passed` 与 `28 tests in 8 suites passed`。先红：菜单接好、请求不带限制时 `indexedImagesScopeLeavesOutImagesWithoutIndex` 的文本与成员两处断言失败；成员那处原先搜 `init`，红的时候也过、分不出两个范围，改为搜 `retain` 并先确认 Searchable Images 下搜得到 libobjc。App target 的两处（菜单项、范围按钮的初始标题）没有单独编整个 App，C2 编 App 时一并看。手册链接检查（`wiki.yml` 的脚本）退出码 0。

**收尾时判断**：要不要配套专题文章（「为搜索准备」的保留规则是调用方契约，倾向写进 `DerivedData.md` 的一节而非另写）；有没有新术语（「为搜索准备 / search preparation」，倾向登记）。结论写进决策日志。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-08 | Created as Draft | 用户反映单个镜像的内存太高、低内存的 Mac 加载十几个镜像就吃不消，用途主要是让 5 层依赖的镜像可搜。实测 5 层依赖约 560 个镜像、索引常驻约 570 MB，而文本与成员搜索不读索引。用户选择两条都做：先写本篇（语料优先），上游索引瘦身另起一篇。 |
| 2026-12-08 | 可选工序：用了「带验收」「做小实验」，没用「独立方案对比」 | 跨 Core 与 AppCore 多个模块、内存效果能直接量出来；轻量档，方向已由用户选定。 |
| 2026-12-08 | 小实验：放掉 section 后 malloc 在用还回去 91%，重复不累积；不需要先改上游缓存 | 见「前期调研 › 验证过什么」。 |
| 2026-12-08 | 只放沿依赖展开出来的镜像；根、Always Index 的行、用户打开过的保留 | 用户在三种范围里选了这一种：Always Index 本就是点名常驻；按内存预算淘汰会让打开过的镜像反复重建。 |
| 2026-12-08 | 默认语料优先，设置里的「Keep Indexes of Dependencies」可关（默认关） | 用户选择默认开：低内存的 Mac 开箱即省，需要依赖镜像完整功能的人打开开关。 |
| 2026-12-08 | Open Quickly 的对象搜索不覆盖被放掉索引的镜像，列为后续项 | 用户选择不在本篇里补：要把对象名单存进派生数据、改格式；Find 的文本搜索照样能按类型名找到。 |
| 2026-12-08 | 接口改用 Apple 常用的词：`RuntimeSearchPreparationOutcome` → `RuntimeSearchPreparationResult`，`indexRetention:`（`.keep` / `.releaseAfterStoring`）→ `keepsIndex: Bool`，`isIndexRetained` → `isIndexed`，`retainedImagePaths` → `userIndexedImagePaths`，`releaseIndex(ofImageAt:)` → `removeIndex(ofImageAt:)`，`RuntimeIndexingBatchPurpose` → `RuntimeIndexingBatchMode` | 用户指出 outcome、retention 这类词在 Apple API 里少见。先例：结果类型叫 `…Result`（`NSTextCheckingResult`）；布尔参数照 `allowsCellularAccess`、`wantsLayer` 的「动词 + s」命名，不给默认值；移除照 `removeSection(for:)`；种类叫 `…Mode`。retain、release 在 Apple 的语境里指引用计数，也避开。 |
| 2026-12-08 | 用户批准，开始实现；状态改为 Accepted | 实现分支 `feature/corpus-first-search-indexing`，从 `next` 切出。 |
| 2026-12-08 | 开工时的可选工序：每步交给 subagent，照提案跑验收并写证据 | 实现横跨 Core 与 AppCore，当前会话已很长，换上下文防漂移；验收在写提案时已定好。 |
| 2026-12-08 | 第 1 步完成；状态改为 In Progress | 实现者自己定的细节：前台请求只要成功就记入 `userIndexedImagePaths`，不论 section 是这次建的、早已建好还是加入了进行中的构建，于是「准备途中被用户打开」也记得下；`removeIndex(ofImageAt:)` 不改这个集合，能不能放由调用方（第 2 步）判断；C++ 工厂的 `removeSection(for:)` 连同 `CPlusPlusClassIndexStore` 一起清；内存验收的 exit test 默认就跑（约 50 秒）。 |
| 2026-12-08 | 第 2 步的约束：只在构建结束后放掉 | 三个工厂的 `removeSection(for:)` 只移除已登记的 section，镜像还在构建中时调用，构建完成后会被登记回去。准备命令在「建完 → 打印 → 存盘」之后才调 `removeIndex`，不会遇到；以后若有调用方要在构建途中放掉，要先处理这一点。 |
| 2026-12-08 | 第 2 步完成；偏离一处：准备命令不标 `indexesSubjectImage` | 这个标记承诺请求返回时两个 section 都在，准备却可能只读回、或建完又放掉；标上会让所有者误报已索引、借用方误记。改由 `prepareImageForSearch` 按结果在所有者与调用方各发一次 `imageDidBecomeSearchable`，结果是保留了索引的 `.built` 时再各发 `imageDidIndex`，借用方记进 `borrowedIndexedImagePaths`。 |
| 2026-12-08 | 第 2 步实现者自己定的细节 | Mac Catalyst 在 Core 里认得出（`.remote` 加 `RuntimeSource.Identifier.macCatalyst`），已进闸门；闸门看实际回答的引擎（借用镜像看所有者），关着就直接抛 `unknownCommand`、不发命令；放不放以语料确实写进派生数据为准（语料仓库加 `hasStoredCorpus(for:transformer:)`），「用户打开过」放在最后一次等待之后读；`searchableCorpus` 对内存里或已存盘的同设置语料回 `.restored`、否则对单个镜像调现有的 `restore`，正在打印时回 `nil` 让准备加入那次构建；为让「准备途中被打开」能确定性复现，引擎加了内部的 `useInterfaceCorpusStore(_:)` 供测试换仓库。 |
| 2026-12-08 | 接受一个小空档，不加防护 | 判定能放、开始移除 section 的那一刻恰好到达的前台请求，可能拿到正被移除的 section；结果只是那个镜像再被打开时重建索引（内容区取不到接口时会前台加载重取，`DerivedData.md`「有语料不等于已索引」），代价远小于给引擎加锁。 |
| 2026-12-08 | 第 3 步完成；可搜清单也只问同一版本的进程 | 与 `preparesImagesForSearch` 同一条闸门，其他版本的引擎直接抛 `unknownCommand`、不发命令（第 6 步范围选择器的回退靠这个错误）；跨镜像时跳过其他版本的参与者（例如借用 shared cache 的注入进程，它的语料都属于已索引镜像，用已索引清单补得上）。公开方法只取一次参与者名单、按名单决定发给谁，不走通用的 `dispatch`，名单中途被清掉也不会漏到旧版进程。 |
| 2026-12-08 | 第 4 步完成；「已可搜」做成一条新命令 `isImageSearchable` | 展开逐个镜像问一次，判据只看内存与仓库已登记的存盘语料、不读盘；照第 2、3 步只问同一版本的进程，借用镜像问所有者。闸门落在 Manager 一侧（关着时整批按 `.index` 跑）；保留索引的根集合只放在 Manager 内部；借用镜像在 `.search` 展开里一律交给所有者；三个新协议成员不给默认实现，免得签名不符时悄悄用上默认实现。设计一节已按实际改写。 |
| 2026-12-08 | 检查点 C1 通过；(c) 的验收从「全程」改成「结束时」 | 第一次跑 (c) 结束时 19.7% 过线，但批次中的 0.5 秒冲到 52%。在峰值处抓内存图查明：那是读回最大一份语料（AppKit）时解压出的容器分段约 41 MB 加正在解码的语料约 57 MB，属于派生数据原有的读回路径（0061、0066），搜索读回 AppKit 时一样会出现，读完即放；与本提案无关，且只要上限是 64 MB，「全程不超过 20%」就达不到。本提案要降的是常驻量，所以验收按结束时判定，峰值照记。 |
| 2026-12-08 | C1 的口径与范围 | 测试进程 dlopen 不了 TextEdit 主程序，改用它直接链接的 24 个库作根、深度 4；它们在真实场景里是依赖，(b) 按放掉这 24 个根的索引后比较。引擎实际展开出 457 个镜像（写提案时 `dyld_info` 数出 556 个：展开只走打得开的镜像、跳过弱依赖），对照组 (a) 因此是 364.6 MB 而不是约 570 MB。打印 433 份语料后比全部读回只多约 27 MB，与 0083 的约 25 MB 同量级，「前期调研」里那条推测由此排除。 |
| 2026-12-08 | 后续项：读回语料的两处既有开销 | 不在本提案范围，第 7 步写进提案索引的「暂缓的后续项」：派生数据容器打开时一次解压全部分段（`RuntimeDerivedDataContainer.swift`），改成按需解压、读完即放，每次读回大语料少约 41 MB；并发的几次读回各自看到同样的剩余空间、开读前不预留（`RuntimeInterfaceCorpusStore.continueRead`），可能短暂超出上限。 |
| 2026-12-08 | 第 5 步完成；Transformer 变化后的重新派发挂在 `corporaRebuilt` 上 | 原设想是索引协调器自己按两秒静止计时。语料协调器重建时调 `evictInterfaceCorpus(for: nil)` 清掉已登记的存盘语料，各自计时可能把新批次刚准备好的镜像也清掉，所以改为等语料协调器重建完再派发；派发前只取消 Transformer 不同的 `.search` 批次。已知的小重复：重新派发正好碰上一轮 Always Index 派发时同一行可能派两次，Manager 按根去重拿回同一批次，与既有的条目变化分支相同，不改。设计一节已按实际改写。 |
| 2026-12-08 | 第 6 步完成 | 实现者自己定的细节：引擎在同一次调用里先发「可搜」再发「已索引」，两路都按顺序转到主队列，所以保留索引的 `.built` 不会再触发构建请求、历史只记一条；协调器正好有同一镜像的请求开着时，取走它的进度标记，避免请求结束时再记一条；已记成 built 的镜像再收到 `.restored`（引擎对内存里已有的语料也回 `.restored`）不处理，免得打印出的语料被列进「读回」组；`.built(isIndexed: false)` 顺手从 Transformer 重建清单里去掉，免得重建时对没有索引的镜像发注定被拒的请求；范围选择器的私有属性改名 `engineImagePaths`，两份清单并行取、可搜清单失败按空集。接受一个小空档：改 Transformer 时旧批次里还在进行的准备可能在语料被清掉之后才回来，协调器会短暂把它记成 built，直到新批次重新准备完覆盖（准备结果不带 Transformer，分不出新旧）。 |
| 2026-12-08 | 第 7 步完成；改动地图第 7 步多出的几处 | 「删除派生数据」那句原写可搜的都不会失效，已改正为只存在盘上的依赖镜像会掉出搜索、直到下次批次重新准备或被打开；根 `AGENTS.md` 里「已索引的根不起批次」对搜索批次已不成立，改为只对建索引的批次成立。根 `AGENTS.md` 在 next 上本已约 79 KB、超过它自己写的 64 KiB 上限（提案索引已有「根 `AGENTS.md` 压回 64 KiB 以内」一条后续项），这次只加三句并指向 `DerivedData.md`。几处文档里指向本提案的链接写的是 `draft-…`，落地取号时一并改名。 |
| 2026-12-08 | 整体自审第 1 轮：修 R1-1、R1-2，R1-3 不修 | R1-1：勾了 Recursive 的 Always Index 行，根镜像在已有语料时被直接读回、不建索引（准备命令读回成功就回 `.restored` 不看 `keepsIndex`，展开时可搜的根不进 items），违反「Always Index 的行照旧保留索引」。改为 `keepsIndex: true` 时读回也建索引；保留索引的根要已索引且可搜才跳过（展开的判据改名 `isPrepared(_:transformer:keepsIndex:)`）。R1-2：同一镜像同时被建索引的批次与为搜索准备的批次处理时，后者会放掉前者要保留的索引。改为凡是要保留索引的加载（前台请求、`.index` 批次的后台加载、`keepsIndex: true` 的准备）都记进集合，集合因此改名 `indexKeepingImagePaths`；放掉之后再查一次，有要保留的加载进来就把索引建回来。`RuntimeSearchPreparationResult` 随之改形状：`.restored(_, isIndexed:)`，另有计算属性 `isIndexed`。回归测试：`keepingTheIndexIndexesAnImageWhoseCorpusIsStored`、`searchBatchPreparesARootSearchableButNotIndexed`、`preparationKeepsAnImageIndexedForBackgroundIndexingMeanwhile` 等，均修复前红、修复后绿。横向排查：跨镜像解析接口时按需建的别的镜像的 section 不进集合，之后可能被放掉，但用到时会重建、不影响结果，不修。R1-3（Report 里同一镜像可能同时列在读回与构建两组）要碰上极窄的时序，后果只是显示，不修。三条都记进 `Documentations/KnownIssues/2026-12-08-corpus-first-search-indexing-review-findings.md`。 |
| 2026-12-08 | C1 改用真实口径重跑 | 修 R1-1 后，作为根的 24 个替身会先建索引再被测试放掉，留下放不掉的进程级缓存，(c) 读数多约 6 MB（21.2%）。替身在真实场景里是 TextEdit 主程序的依赖、根本不建索引，所以测试改为经 Manager 的 `startBatch(roots:…:indexKeepingImagePaths:)`（去掉 `private`，模块内可见）传空集合，把它们完全当依赖处理；不改上限。 |
| 2026-12-08 | 新测试的等待上限放宽到 180 秒 | 修复前那份代码的 Core 与 Packages 全量里，`transformerChangeCancelsTheSearchBatchUnderWay` 在 Ultra 负载约 25 时等满 60 秒超时，单独连跑三次都过。这组测试要真的索引、打印 Foundation 一类镜像，与项目里同类测试一样给足时间。其余失败都在项目记录的既有红灯里（注入载荷、交叉引用预建、Call Hierarchy、标题栏副标题、图标渲染、Owner 任务等满载偶发）。 |
| 2026-12-08 | 整体自审第 2 轮：复核 R1-1、R1-2 已修好，R1-3、CF.4 的拒绝成立；新发现 R2-1 至 R2-5 都修 | R2-1：借用方交给所有者、要保留索引的镜像，被所有者按 `isUnderWay` 去重吞掉，留给不保留索引的搜索批次。改为 `isUnderWay(_:keepingIndex:)`：在途批次是 `.index` 或已把它列入保留集合才算接手；在 `.search` 批次里还是待处理的依赖，就加进那个批次的保留集合；已在不保留索引地准备或做完，就另起保留索引的批次。回归测试 `handedOverImageKeepsItsIndexInAnOwnerBatchNotAtItYet`、`handedOverImageIsPreparedAgainWhenTheOwnerBatchIsAtIt`。R2-2：服务进程不是同一版本的借用方改 Transformer 后重新派发落空（自己的批次跑成 `.index`、没被取消，按根去重拿回旧批次）。改为凡是为搜索派发的批次（Heuristic 的 `.appLaunch`、`.settingsEnabled` 与勾了 Recursive 的行）不论跑成什么 mode 都先取消（`isCancelledOnTransformerChange`），所有者那边仍只取消 Transformer 不同的 `.search` 批次；回归测试 `transformerChangeCancelsBatchesDispatchedForSearchWhateverTheirMode`。R2-3：前台请求要等 section 与对象列表都取完才记进集合，中间有空档可能被放掉；改为请求一开始就记（加载失败时镜像留在集合里，后果只是别的加载建出的索引不会被放掉）。回归测试 `loadingAnImageRecordsItBeforeItsSectionsAreBuilt`、`listingObjectsRecordsTheImageBeforeItsSectionsAreBuilt` 只能测「先记、后建」的顺序：section 在工厂 actor 里建，没有能卡住的点，修复前的红灯依赖 AppKit 建索引够慢。R2-4：提案各步行为清单里的测试名按代码核对改正。R2-5：根 `AGENTS.md` 里本提案加的内容压成一句指向 `DerivedData.md` 第六节（文件仍约 79 KB，超出上限是既有问题）。 |
| 2026-12-08 | 整体自审第 3 轮（最后一轮）：复核第 2 轮五条都修好；新发现 R3-1、R3-2 修，R3-4 只加注释，R3-3 不修 | R3-1：`.search` 展开一路走到底，依赖里有解析不了或打不开的镜像时，每次派发都起一个只装失败项的批次（以前修掉的「0 个镜像的批次」换了形态回来）。改为 `.search` 下至少有一个待处理项才起批次（`givesWork(_:toBatchIn:)`），`.index` 不变；回归测试 `searchBatchOfFailedItemsOnlyStartsNoBatch`（守卫 `searchBatchListsFailedItemsBesideWork`）。R3-2：经准备而保留索引的镜像不在语料协调器的重建清单里，后台索引关着时改 Transformer，主程序与 Always Index 的根会从搜索里消失。改为准备结果 `isIndexed` 为 true 的都记进 `requestedImagePaths`；回归测试 `transformerRebuildRequestsImagesPreparedWithTheirIndex`。被放掉索引的依赖在后台索引关着时改 Transformer 会掉出搜索、直到下次批次或被打开，这是没有索引的代价，不修，用户手册与 `DerivedData.md` 写明了前提。R3-4：验收测试的派生数据用环境变量指定的目录而不用 `DerivedDataTestDirectory`，是因为三个 exit test 进程要共用同一目录，只加注释说明。R3-3：两个不经同一 Manager 去重的准备同时处理同一镜像时报告的状态可能不准，现实里只有 Manager 调准备、内部有去重，不修。第 3 轮的修复没有经过下一轮复审。 |
| 2026-12-08 | 实现完成，待用户看过后收尾 | 收工前在 Ultra 上对最终代码跑全量（Debug）：Core 996 个、Packages 1177 个测试。失败的都在项目记录的既有红灯里，或是全量并行时的满载偶发，单独重跑都通过：交叉引用预建的 analyzer 重建、注入载荷两条、Call Hierarchy、标题栏副标题、语料构建保持活动、窗口共享 Report 的语料构建、Owner 任务两条、书签等对象列表；另三条清单外的（`ContentImageViewModelTests`、`RuntimeLocalSocketConnectionTests` 的「Multiple handlers by different names」、上一轮的 `RuntimeInterfaceCorpusStoreTests` 打印并发）单独重跑全过。本分支新加的测试在全量里全部通过。C1 的读数是第 1 轮修复后测的，第 2、3 轮只改了交接、重新派发与重建清单，没有重跑。文档：用户手册三页、`DerivedData.md` 第六节、根 `AGENTS.md`、术语表、提案索引的后续项都已同批更新；`DerivedData.md` 第六节承担实现说明，不另写专题文章；新术语「为搜索准备」已登记。检查点 C2（在 App 里看）留给用户。网页版已按最终原文整页重新生成；落地步骤对改动地图的行号引用改正。 |
| 2026-12-08 | Find 的范围拆成 Searchable Images 与 Indexed Images，补第 8 步 | 实现从公司那台转到 Ultra 继续。用户看 C2 时指出 Find 的默认范围仍叫 Indexed Images，而它早已同时搜没有索引、只有语料的依赖。用户定：保留 Indexed Images 并回到字面意思，只搜已索引的镜像；新增 Searchable Images 搜所有可搜的镜像并设为默认；Edit › Find 的菜单项一并改名 Find in Searchable Images…。实现者定的：由服务进程在搜索时按自己的已索引清单收窄（查询的可选键 `isLimitedToIndexedImages`），不在 App 一侧先取清单，清单与搜索同一时刻、扩大范围的补搜也照样受限；`allIndexedImages` 的编码不变，旧的最近搜索读成 Indexed Images；关系搜索与交叉引用两个范围相同，手册写明。 |
| 2026-12-09 | 落地：状态改为 Implemented，编号 0124 | 用户看过 C2 后要求收尾。收尾时在功能检出上用 Tuist workspace 编了整个 App（`RuntimeViewer macOS`，Debug，不签名）→ 退出码 0，第 8 步在 App target 里改的两个文件都在编译之列；第 8 步的界面用户没有在 App 里再看过。测试沿用第 8 步在最终代码上的那次结果（Core 89 个、Packages 的 Find 与边界守卫 242 个，全过），之后只改了文档。配套文档：`DerivedData.md` 第六节承担实现说明，用户手册 Indexing and Derived Data 与 Find and Cross References 两页是使用指南，已登记到头部；「为搜索准备」已登记进术语表，第 8 步没有新术语（Searchable Images 与 Indexed Images 是界面上的名字，手册已写）。网页版补齐第 8 步并改为 0124。没做的：Open Quickly 的对象搜索、关系搜索与交叉引用覆盖放掉了索引的镜像，以及读回语料的两处开销，都在提案索引的「暂缓的后续项」里。 |
