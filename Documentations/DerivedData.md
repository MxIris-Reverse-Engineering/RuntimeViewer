# 派生数据为什么是这个形状

改 `RuntimeViewerCore/Sources/RuntimeViewerCore/DerivedDataStorage/`、`RuntimeInterfaceCorpusSnapshot`，
或 `RuntimeInterfaceCorpusStore` 里的读取阶段之前先看这篇；新增一种派生数据之前必须看。下面每一条都是代码里
看不出来、而「显然做法」会出错的地方。

对应提案：[派生数据](Evolutions/0061-derived-data.md)。术语见[术语表](Glossary.md)的「派生数据」「系统身份」
「生产者身份」「读取标记」。

---

## 一、只有两个服务进程读写，App 进程从不打开这些文件

派生数据默认关闭。只有「My Mac」与「My Mac (Mac Catalyst)」两个 Engine 实际执行所在的服务进程，在入口处调
`RuntimeDerivedData.enableInThisProcess()`：服务插件 `RuntimeViewerServicePlugin` 的
`ServicePluginEntry.runLocalService()` 与 `runCatalystService()`。语料住在拥有镜像的进程里，存盘与读回也就只能在那里做。

其余进程一律不开：

- **App 自己**：App 的 `.local` 与 Catalyst 引擎把工作都转发给这两个服务，App 进程里只剩 Bonjour server engine
  这类在本进程应答命令的引擎，提案把它们列为非目标。App 只统计占用、整体删除（`RuntimeDerivedDataMaintenance`，
  经 `RuntimeDerivedDataController`）。
- **CLI host 与它拉起的 Catalyst helper App**：命令行与 MCP 都不建语料，第一期不管。
- **注入的载荷、模拟器、远程设备**：读的是别的进程、别的机器上的镜像，非目标。
- **框架 service（Load Frameworks 的独立实例）**：系统镜像向 My Mac 借，语料由本地 service 存；加载进来的框架不是 shared cache 的镜像，派生数据本来也不存。打开反而会让它跑本机目录的清理，与本地 service 抢。
- **测试**：绝不调它，而是用 `RuntimeEngine.useDerivedDataStore(_:)` 给引擎一个临时目录里的存储
  （`RuntimeViewerCore/Tests/AGENTS.md`、`RuntimeViewerPackages/Tests/AGENTS.md`）。

**文件 service 是第三个**，开关另有一个：`RuntimeDerivedData.enableForFileEngineInThisProcess()`。它的引擎读的是
磁盘上的 cache，这台 Mac 的身份与本进程映射的 cache 都说明不了那些镜像，所以它不用进程级的存储，而是由
`RuntimeFileServiceHost` 在收到文件后经 `RuntimeDerivedData.fileStore(for:isSharedCacheImage:)` 建一个交给引擎：
身份取它读 cache 镜像的那份 cache——打开的就是 cache 时是它自己，配对本机 cache 时是本机的身份，配对登记的 cache
时是那份——「哪些镜像是共享缓存里的」由引擎的镜像目录回答；单独读的文件没有 cache 镜像，也就没有派生数据。
用错开关（调 `enableInThisProcess()`）会让 iOS cache 的镜像按本机身份存进本机目录，因为本机 dyld 也认得那些路径。

**漏调不会出错**，那个进程只是没有派生数据。所以它不像命令扩展的 `install()` 那样是「链接了就必须调」的义务，
新进程不需要跟着加。

位置是 `~/Library/Caches/<App 的 bundle id>/DerivedData`。服务进程从自己的 bundle 往上找到外面那个 `.app`，再读
它的 bundle id（`RuntimeDerivedDataLocation.enclosingApplication(of:)`）。所以 App 与它内嵌的两个服务落在同一处；
Debug、Debug-arm64e、Release 的 bundle id 不同，各有一处。

## 二、生产者身份读的是内存里的映像，带名字不带路径

一份数据由哪份代码产出，靠的是**生产者身份**：含 RuntimeViewerCore 的那个映像（`#dsohandle` 所在的映像：两个服务进程里都是它们加载的
服务插件，别处是静态链着 Core 的可执行文件），加上它直接或间接依赖、且不在共享缓存里的映像，各取 `LC_UUID`，
连同名字一起算 SHA-256。几条看起来更简单的路为什么走不通：

- **为什么不用版本号**：Debug 构建不改版本号，而打印方式的任何改动都必须作废旧数据。`LC_UUID` 随链接内容变，
  代码一变就是另一个生产者，旧代码的产物根本不会被读到。**所以改了编码格式不必另升版本号**。
- **为什么读内存而不读磁盘上的文件**：在原地重新构建 App 时，正在跑的服务仍在执行旧代码。读磁盘会拿到新代码的
  身份，旧代码就会以新代码的名义写盘，新代码下次启动读到的却是旧代码的输出。
- **为什么带名字不带完整路径**：系统可能每次都把被隔离的 App 搬到一个新的随机位置去运行（App Translocation）。
  带路径的话，每次启动都是新的生产者。名字取 install name，没有就取文件名。
- 经「Load Frameworks…」后来加载的映像不是依赖，不算进去。

后果：每次重新构建都换一个生产者目录。几个 worktree 用同一个 bundle id 构建时共用一处，按生产者各占一个目录。

## 三、清理按「最近使用」，而不是「不是我的就删」

同一配置的几份构建（几个 worktree，加上日常用的那一份）共用一处。如果「删掉别的生产者」，两份构建会轮流把对方
的数据清空，谁也用不上。所以由服务进程在第一次用到派生数据时，按下面的规则清理一次：

- **系统目录**：build 不同的整个删掉，系统更新以后它们永远用不上了。build 相同、共享缓存 UUID 或平台不同的保留：
  另一种架构的缓存，以及 Catalyst 服务那一份（它的平台在运行时按 `isMacCatalystApp` 判定，与 macOS 那份目录名
  不同）。名字解析不出来的目录也删。当前系统目录无论如何都不删。
- **生产者目录**：除了自己，`LastUsed` 超过 14 天没更新的删掉。`LastUsed` 在第一次使用、每次写盘、运行中每隔
  24 小时都会刷新；读取时离上次刷新超过一天，也刷新一次。所以连续运行的实例永远不会被当成没人用。
- **残留**：`DerivedData.deleting-*` 删掉；临时文件，以及进程已经不在的读取标记（连同它旁边的容器），超过一天
  的删掉。

- **文件 cache 的目录**（`File-<平台>-<版本>-<UUID>`，读到了 cache 另外存着的本地符号名时再加 `-Symbols`）：整个跳过。同一份 iOS cache 有没有 `.symbols` 文件，打印出来的接口不同，而这个文件可以后来才补上，所以两种情况分开存。cache 头里没有 build，系统更新也不会让它失效；
  只有「删除派生数据」删它们（按最近使用时间清理留作后续）。文件 service 自己的存储从不清理：它的目录要么是本机
  的（由本机两个 service 照上面的规则清理，文件 service 的生产者与别的生产者一样按 14 天算），要么是它读的那份 cache 的。
  解析系统目录名时只认这台 Mac 自己跑的平台（macOS、Mac Catalyst），`iOS-…` 这种名字照旧当作认不出、删掉。

规则只看名字与时间，且从不删自己的目录，所以几个进程同时清理也不会冲突。不设大小上限，占用大小显示在设置页里。

## 四、坏文件最多让服务崩一次

服务进程每次启动、每次重连都会读派生数据。一个能让读取代码崩溃的文件，会让「My Mac」反复崩溃，所以有三道关：

1. **容器校验**（`RuntimeDerivedDataContainer`）：头部校验和；每段一个 8 字节 SHA-256 校验和；记录的解压长度
   不超过 1 GiB（`maximumDecodedSectionByteCount`，AppKit 全部分段解压后才 31 MiB），LZFSE 解压时缓冲区限定在
   这个长度内——长度来自文件，分配之前必须先查，`Int.max` 曾让缓冲区大小溢出而崩溃；头部里的种类、变体、镜像
   路径、系统目录名与生产者摘要必须和期望的一致，所以放错地方的文件也会被拒。文件**整个读进内存，不做 mmap**：
   映射着的文件一旦被另一个进程截短，碰到下一页就是 SIGBUS。校验失败的文件当场删掉。
2. **快照校验**（`RuntimeInterfaceCorpusSnapshot.corpus(from:transformer:)`）：凡是读者会 trap 的条件，都在构造
   那个值之前先查：`FrozenSemanticString` 解码器的规则、区域与文本和 span 边界的关系、条件下标、选项名
   （`VisibilityCondition.Requirement.init` 带前置条件）、嵌套区间。
3. **读取标记**（`RuntimeDerivedDataReadingMarker`）：校验总有漏网的，读者的代码也会改。所以读之前在文件旁边
   写一个 `<文件名>.reading`，记下 PID 与进程启动时间，**等解码、逐 span 遍历、选项全开与全关两次投影都做完才删**。
   - 下次读时，标记里的进程已经不在：说明上次读到一半崩了，文件不读、直接删掉。
   - 进程还在：当作同一构建的另一个实例正在读，这次不读也不删。
   - 是本进程自己的旧标记：删掉标记，照常读。

   **为什么一定要等遍历完才删**：如果只在解码后删标记，坏区域要等到某次搜索做投影时才 trap，那时标记已经没了，
   每次启动都会崩。遍历与两次投影就是要让 trap 在标记还在的时候发生。记启动时间，是为了不把恰好拿到同一个 PID
   的新进程当成读者。

## 五、什么不存

- **只存共享缓存里的镜像**：系统身份只说明得了它们的内容。磁盘上的文件可以在系统不变的情况下换掉内容。
- **打印出本进程地址的语料不存**：demangler 认不出的不透明类型，会打印成它描述符的绝对地址
  （`opaque type symbolic reference 0x…`，见 `RuntimeInterfaceCorpusSnapshot.printsProcessAddresses`）。下次启动
  地址就变了。
- 改 Transformer 产生新的变体。新变体写盘时，同一镜像旧变体的文件被删掉，所以每个镜像只留一份语料。
- **类型名是否解析也进变体**：进程打开了 SDK 类型索引（`RuntimeTypeNames.enableInThisProcess()`）时，变体带
  `TypeNames-<macOS SDK 版本-build>`，否则带 `UnresolvedTypeNames`（`RuntimeTypeNamesCorpusVariant`）——印着 `__C.` 名字的语料
  与印着解析后名字的不能互相顶替，SDK 换了版本也重印。语料打印前先等这个镜像的类型索引就绪。
- **类型索引自己的缓存不在这里**：它按 SDK 版本、不按共享缓存分目录，放在 DerivedData 旁边的
  `~/Library/Caches/<bundle id>/TypeIndex`（`RuntimeTypeIndexLocation`），不经 `RuntimeDerivedDataStore`、不受这里的清理管；
  Delete Derived Data 一并量它、删它。

## 六、语料仓库里，读取在哪一步

- 一次构建先进入**读取阶段**（`Build.Phase.reading`），在仓库的 actor 之外读；读不到才进打印队列。取消、淘汰或
  换 Transformer 都会作废这次构建，读回来的东西随之丢弃（靠构建标识判断）。
- 读取**先只读摘要段**（`read(_:variant:forImageAt:sections:decode:)`，容器只校验、解压要的段），语料放得进内存
  上限剩下的空间才整份读；放不下的只记下摘要。派生数据里存着的语料**不在内存里也算建好**（仓库的
  `storedCorpora`），搜索读到它时当场整份读回、一次一个镜像，搜完放得下才留下（提案
  `on-demand-corpora-and-cross-references`）。所以读取不只发生在启动与构建时，每次搜索都可能读。
- 同一个文件同时只有一次读取：读同样的段的请求合用这次读取，读别的段的等它读完。读取标记表示「这个进程正在读
  这个文件」，两次读取并行的话，后一次会把前一次的标记当成上次残留删掉，那一次崩溃就不会让文件被删。
- 运行中派生数据被删掉（设置里的删除），不在内存里的语料下一次搜索读不回来：这个镜像不再算建好，并记一条失败，
  Report 里看得到，再次请求就重新打印。
- 打印完的语料**先放进仓库**（从这一刻起就能搜），**再写盘，最后才结束构建**。顺序不能反过来：App 在等这次构建
  的回复时，服务进程继承 App 请求的优先级；回复一发出，剩下的工作就落回服务进程自己的后台优先级，写盘会被拖慢
  （根 `AGENTS.md` 的 *The service runs at the priority of the requests waiting on it*，以及
  `ResolvedIssues/2026-10-13-background-work-throttled-by-app-nap.md`）。
- **打印用的 Swift section 是这次构建专用的**，不是内容区用的那个（提案
  [语料用一次性的 Swift section 打印](Evolutions/0083-throwaway-corpus-swift-section.md)）。打印一个定义会解析出它的
  全部成员与符号，定义会一直留着它们；在共用的 section 上打印，没有派生数据的那次启动会比读回派生数据的启动多留约
  70 MB（My Mac 的五个 Always Index 镜像，Debug）。现在这些随构建结束一起释放，两种启动剩下的差别是上游为打印建的
  进程级缓存（约 25 MB）与 malloc 碎片，代价是每打印一个镜像要多建一遍它的 Swift 索引，读回派生数据时没有这笔开销。
- `restore(imagePaths:transformer:)` 只读不打印，给还没索引的镜像用：Always Index 的镜像在批次派发时就读回，
  启动后马上可搜。按给定的顺序一个一个读，放得下的整份读进内存，装满之后只读摘要。构建请求对没建索引的镜像走不到读盘那一步，引擎直接回「没建索引」，所以协调器记下请它读回过的
  镜像（`FindCorpusCoordinator` 的 `requestedRestoreImagePaths`）：语料开关重新打开时把它们再读一次；改
  Transformer 后的重建照旧发构建请求，被拒的改为读回。为搜索准备过、保留了索引的镜像（结果的 `isIndexed` 为
  true）也在重建清单里，构建请求能直接从索引重印；索引已放掉的不在清单里：语料协调器重建完（`corporaRebuilt`）
  之后，由后台索引协调器按新设置重新派发为搜索准备的批次。后台索引总开关、或到达它们的 Heuristic Discovery 与
  Always Index 关着时没有批次可派，这些镜像就从文本与成员搜索里消失，直到下次派发批次或被打开——这是放掉索引的代价。
- **为搜索准备**（`RuntimeEngine.prepareImageForSearch(at:transformer:keepsIndex:)`，提案
  [依赖镜像为搜索建完语料就放掉索引](Evolutions/0124-corpus-first-search-indexing.md)）是后台索引为搜索准备的批次
  （`RuntimeIndexingBatchMode.search`）对每个镜像发的一条命令，在服务进程里一次做完，**先查可搜、读回即止**：
  仓库的 `searchableCorpus(forImageAt:transformer:)` 对内存里或已登记存盘的同设置语料直接给摘要，否则对这一个
  镜像走 `restore` 读盘，读到就不打印：`keepsIndex` 为 false 时**不 dlopen、不建 section**，回
  `.restored(_, isIndexed:)`（`isIndexed` 报镜像此刻是否已索引）；为 true 时照样加载并建 section，回
  `.restored(_, isIndexed: true)`，所以批次的根在语料从派生数据读回时也有索引。正在打印时回 `nil`，准备加入那次
  构建。都没有才建 section、打印、存盘，回 `.built(summary, isIndexed:)`。两种结果都带计算属性 `isIndexed`，
  为 true 时引擎也发 `imageDidIndexPublisher`。打印照旧排在仓库的队列里、一次一个，命令一直
  等到它结束，所以同时被建着的索引不超过批次的并发数。
- **放不放索引，以语料确实存进了派生数据为准**（仓库的 `hasStoredCorpus(for:transformer:)`），不按「是共享缓存
  镜像」「进程开着派生数据」推断：第五节里不存的语料（打印出本进程地址的）放掉索引就再也读不回来。另外三种情形
  也不放：`keepsIndex` 为 true（批次的根，或设置 `keepsDependencyIndexes` 开着）；调用前已索引；镜像在
  `indexKeepingImagePaths` 里。凡是要保留索引的加载都记进这个集合：前台加载命令一开始、取 section 之前就记入；后台加载命令
  （`.index` 批次、展开时为读依赖先加载的根、泛型特化候选）和 `keepsIndex` 为 true 的准备，在加载前经
  `_loadImageForBackgroundIndexing(at:keepsIndex: true)` 记入；`keepsIndex` 为 false 的准备不记。这个判断放在最后
  一次等待之后读，准备途中被用户打开、或被并发的 `.index` 批次加载的也算；放完再查一次，放的途中进来的就重建索引。
  放掉的是三个工厂里这个镜像的 section（`removeIndex(ofImageAt:)`），不 dlclose，`loadedImagePaths` 不变。只能在
  构建结束后放：`removeSection(for:)` 只移除已登记的 section，构建途中移除的会在构建完成时被登记回去。
- 批次展开依赖时跳过的判据是 Manager 的 `isPrepared(_:transformer:keepsIndex:)`：`isImageSearchable(path:transformer:)`
  为 true，**只看内存与已登记的存盘语料、不读盘**；保留索引的根还要已索引，否则根会一直停在「可搜但没索引」。
  进程启动后还没读过的派生数据不算可搜，这些镜像照样进批次，由准备命令便宜地读回。已索引的镜像照样往下展开。
- 读回中的镜像在仓库里也是一个构建，覆盖情况把它报成 `.pending`；协调器并入覆盖情况时跳过正在读回的镜像，
  否则 Report 会把它们列进排队中。

**最容易踩的一条：有语料不等于镜像已加载，更不等于已索引。** 读回语料的服务进程不一定加载了那个镜像，更没有建
它的 section。为搜索准备让这成了常态：后台索引沿依赖展开出来的镜像默认建完语料就放掉索引
（`Settings.Indexing.keepsDependencyIndexes` 默认关），派生数据里已有语料的根本不建；Find 的范围选择器因此列出
`indexedImagePathList()` 与 `searchableImagePathList()` 的并集，而 Open Quickly 的对象、关系搜索、交叉引用只
覆盖已索引的镜像。所以凡是要用 section 的地方，都必须先走 `RuntimeEngine.indexImageIfNeeded(at:)`：镜像没加载就
`loadImage`，加载了就只建索引（经前台命令建的索引记进 `indexKeepingImagePaths`，之后一直保留）。只调
`objectsWithProgress` 不够。目前有这几处：

- 内容区（`ContentTextViewModel.interface(of:fetchingWith:runtimeEngine:)`）：接口取到 `nil` 时先前台加载，
  再取一次接口。不论镜像是否已经建好都再取：后台索引可能恰好在第一次取与检查之间建完，而内容区不会自己再取。
- Inspector 的 Hierarchy、Relationships、References 三个页签：跟随 `imageIndexedLater(_:)`，镜像建好后重取；
  页签本身不主动建索引。
- Call Hierarchy、Callees 与 Type References：查询之前先加载根所在的镜像（`LoadRequest.imagePath`），摘要栏
  显示「Loading <镜像名>」。交叉引用只扫已建索引的镜像，不先加载就漏掉根所在镜像里的调用者或引用。

新加一个用到 section 的消费者，要照这几处之一处理。把它们集中到一处的办法评估过，行不通：放进引擎会推翻交叉
引用只扫已建索引镜像的性能规矩，在打开搜索结果时统一建索引，各处仍要在建好后重取（`KnownIssues` 里的
[PR126.11](KnownIssues/2026-10-26-pr126-review-findings.md)）。

一次读取也算进行中的工作：Report 页签显示活动标记，`BackgroundWorkProcessActivity` 让 App 不进 App Nap。

## 七、新增一种派生数据

1. 给 `RuntimeDerivedDataKind` 加一个静态常量。它的 raw value 是文件名的一部分，定了就不能改，而且只能用 ASCII
   字母和数字（`init(rawValue:)` 里有前置条件）：文件名是 `<种类>-<变体>.rvdd`，写一种数据时按「种类名-」前缀
   删掉这个种类的其他变体，而变体自己带连字符，种类名里要是也有，它的文件就会被当成别的种类的变体删掉。
2. 定一个**变体**字符串，写进系统与生产者以外、影响内容的一切输入。语料的变体是 Transformer 摘要
   （`Transformer.Configuration.derivedDataDigest`，按 pattern 排好的 C 类型替换另外追加，因为字典编码出来的
   顺序因进程而异）加上成员的排序方式。
3. 用 `RuntimeDerivedDataContainer.Builder` 编码，经 `RuntimeDerivedDataStore.read(_:variant:forImageAt:sections:decode:)`
   读回。在 `decode` 里做完全部会 trap 的检查，并在返回之前把值完整用一遍，好让读取标记罩住它。只要其中一小部分
   （例如摘要）时传 `sections:`，其余的段不校验也不解压。
4. 只为共享缓存里的镜像存，内容里不得有本进程特有的值（地址、PID、时间）。
5. 某个库要放自己的缓存，从 `imageDirectory(forImageAt:)` 取目录。
6. 测试只用临时目录里的存储：Core 测试用 `DerivedDataTestIdentities.store(in:)`，Packages 测试用
   `DerivedDataFixture`。

## 量过的数字（2026-10-24，Release）

| 镜像 | 读回 | 文件 | 解压后 |
|---|---|---|---|
| Foundation | 0.155 秒 | 1.8 MiB | 15.2 MiB |
| SwiftUI | 0.319 秒 | 4.0 MiB | 31.4 MiB |
| AppKit | 0.284 秒 | 4.4 MiB | 31.1 MiB |

My Mac 的五个 Always Index 镜像（AppKit、SwiftUICore、libswiftCore、Foundation、SwiftUI）一起读回，共 0.411 秒，
最慢的单个镜像 0.411 秒（SwiftUICore），五个在盘上共 13 MiB。

成员段最初存成属性列表，光解码它就占了 AppKit 0.6 秒读取时间的一半，所以改成了定长列。量法是
`RuntimeInterfaceCorpusDerivedDataEngineTests` 里两个默认不跑的测试，要用 Release 配置并设环境变量打开：

```bash
cd RuntimeViewerCore
RUNTIMEVIEWER_DERIVED_DATA_TIMING=1 queued-build swift test -c release -Xswiftc -enable-testing \
    --scratch-path <自己的构建目录> --filter RuntimeInterfaceCorpusDerivedDataEngineTests
```
