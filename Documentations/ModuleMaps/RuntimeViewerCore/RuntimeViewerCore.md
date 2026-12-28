# RuntimeViewerCore（target）模块地图

- **核对基准**: `be8e9fd5`（`next`，提交于 2026-12-08）——下面每个 `file:line` 与数字都对照过这个 commit，之后的改动从这里对账
- **所属**: [RuntimeViewerCore 包总览](README.md)
- **规则**: `RuntimeViewerCore/Sources/AGENTS.md`（一个顶层类型一个文件、目录按功能分、每个命令声明路由）、`RuntimeViewerCore/Tests/AGENTS.md`、根目录 `AGENTS.md` 的 *Derived data* 一节与 Development Guidelines 第 7、8、9 条
- **术语**: 命令扩展、内置命令、归属 engine、借用、Find 语料、派生数据、系统身份、生产者身份、读取标记、类型索引、C++ 对象见 [术语表](../../Glossary.md)

## 这是什么

包里最大的 target（238 个文件、28,827 行）。核心是 actor `RuntimeEngine`：App 里每个来源——My Mac、Mac Catalyst、一个文件、一个注入的进程——对应一个引擎。引擎有两种角色：**转发方**只把请求发给另一个进程；**服务方**在自己的进程里 dlopen 镜像、建索引、打印接口。两边是同一份代码，靠一张命令表连起来。

下文按读代码的顺序分三部分：

1. **引擎骨架**：命令怎么声明、派发、转发；本地、文件、框架三种 service 的服务端；借用 shared cache 镜像。
2. **从镜像到接口**：一张镜像变成 ObjC、Swift、C++ 三个 section，再变成侧栏的 `RuntimeObject` 树和每个对象的接口文本；Inspector 的关系、泛型特化、书签作用域、加载诊断。
3. **搜索、后台工作与存盘**：后台索引、Find 语料与搜索、派生数据、导出。

## 上游库分工

| 上游（产品） | 它提供什么 | RuntimeViewer 自己做什么 |
|------|------|------|
| MachOKit | 读 Mach-O 与 dyld shared cache | 镜像目录、路径规范化、dlopen（`Images/`） |
| MachOObjCSection（`ObjCIndexing`、`ObjCDeclarationRendering`、`ObjCInterface`、`ObjCOutputTransformer`…） | 解析 ObjC 元数据，连同一个镜像的关系表（`ObjCRelationshipTable`）；整段 `@interface` 的拼装与渲染（`ObjCInterfaceBuilder`）；`ObjCGenerationOptions` | 翻译成 `RuntimeObject`；每个进程对每份 shared cache 在后台串行收集一次结构体字段名，同一份 cache 上的引擎共用（`ObjCFieldNameIndex` 在上游） |
| MachOSwiftSection（`SwiftIndexing`、`SwiftPrinting`、`SwiftSpecialization`、`SwiftObjCInterop`、`SwiftPrivateDiscriminators`、`TypeRelationships`…） | Swift 元数据索引、声明打印、泛型特化、ObjC 与 Swift 两面配对、私有鉴别器；类型关系的表与图（`RelationshipGraph`）：继承链、子类、遵循者，跨镜像、跨两种语言 | 选项映射、对象树、按对象缓存接口、长类型拆行 |
| MachOKitExtensions（`CPlusPlusSymbols`、`MachODependencies`） | 按作用域归类的 C++ 符号、从 RTTI 与 vtable 恢复的类；依赖与 rpath | C++ 对象树与打印器（`Sections/CPlusPlus/`，全在 RuntimeViewer） |
| swift-semantic-string（`OutputTransformer`、`Semantic`） | 带语义标注的文本、Transformer 模块 | `Transformer.Configuration` 把三个 Transformer 模块的设置合成一份 |
| swift-demangling | demangle | Catalyst 进程里的运行时开关 |
| swift-type-indexing（只在 macOS） | SDK 类型索引：`__C.X` 的模块与 Swift 名，ObjC 头文件的 `NS_SWIFT_NAME` | 何时请求、要不要等（`TypeNames/`） |

`ObjCDeclarationRendering`、`ObjCIndexing` 与三个 Transformer 模块由 Core re-export（`RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/RuntimeObjCSection.swift:18`、`RuntimeViewerCore/Sources/RuntimeViewerCore/Transformer/Transformer.swift:13`），App 不必另外 import。

## 代码在哪

```
RuntimeViewerCore/Sources/RuntimeViewerCore/
│ 一、引擎骨架
├── Engine/                 RuntimeEngine（1,790 行）；Core 大部分命令的 struct（RuntimeEngine+Commands.swift）；host 信息、数据变化事件、路径规范化
│   ├── Commands/           命令机制：协议、命令名、registrar、内置命令表、命令扩展、进度信封、跨连接取消
│   └── Serving/            把引擎提供给别的进程：连接服务端、经 TCP 共享的 proxy server、远端引擎描述
├── SharedCache/            借用 shared cache 镜像：owner、把单镜像请求交给 owner、合并跨镜像命令的答案
├── LocalService/           本地 service 的 Info.plist 键与凭证；各 service 共用的服务端宿主
├── File/                   文件模式：RuntimeFile；文件 service 的键、凭证、启动载荷与宿主
├── FrameworkInstance/      Load Frameworks 的框架 service 实例
├── TypeNames/              SDK 类型索引的进程开关与引擎侧接口
│ 二、从镜像到接口
├── Images/                 镜像目录（进程内 / 磁盘文件）、读取方式、RuntimeImageIndex、dlopen
├── Objects/                RuntimeObject、RuntimeObjectKey、种类、属性标志、成员地址、加载进度
├── Interfaces/             RuntimeObjectInterface、生成选项、回包的线上格式、注释结构
├── Sections/               三种 section 的协议、RuntimeSectionBuild
│   ├── ObjC/  Swift/  CPlusPlus/    每张镜像一个 section actor，加 factory 与索引器 / 打印器；ObjC 另有结构体字段名的收集
├── Relationships/          Inspector 的子类与遵循者、父类链、协议树、Find 的关系树
├── Specialization/         泛型特化
├── Bookmarks/              书签与书签作用域
├── Transformer/            Transformer.Configuration，并 re-export 三个 Transformer 模块
├── ImageLoadDiagnosis/     dyld 拒绝加载时，在失败的进程里重走查找、给出该先加载什么
├── Extensions/             8 个标准库小扩展
│ 三、搜索、后台工作与存盘
├── BackgroundIndexing/     RuntimeBackgroundIndexingManager：批次、全局并发槽位、给前台让路
├── Search/                 查询与结果模型；RuntimeEngine+Search.swift（API 与命令）
│   ├── Corpus/             RuntimeInterfaceCorpusStore：建语料、读派生数据、常驻预算、扫描
│   └── Matching/           匹配方式、正则时间预算、在文本里定位成员声明
├── DerivedDataStorage/     派生数据：进程开关、读写 store、容器格式、身份、清理
└── Export/                 导出到目录或单文件，附 README 元数据
```

## 一、引擎骨架

### 1. App 的「My Mac」请求转发进本地 service

1. `RuntimeEngine.local` 一建好就去连本地 service — `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/RuntimeEngine.swift:55`
2. 凭证只有 App 拿得到：读 `Bundle.main` 的 `RuntimeViewerLocalServiceBundleIdentifier`，service、CLI host、测试进程的 Info.plist 都没有这个键 — `RuntimeViewerCore/Sources/RuntimeViewerCore/LocalService/RuntimeLocalService.swift:30`
3. 带凭证的 `.local` 置 `forwardsToServiceProcess`，以客户端身份连上 — `RuntimeEngine.swift:440`
4. service 进程：插件入口做完一次性调用，建一个进程内的 `.local` 引擎（它没有那个键，所以不转发）— `RuntimeViewerUsingAppKit/RuntimeViewerServicePlugin/ServicePluginEntry.swift:129`
5. 宿主先装好命令表与推送转发，才接受连接 — `RuntimeViewerCore/Sources/RuntimeViewerCore/LocalService/RuntimeLocalServiceHost.swift:52`
6. App 调公开 API（如 `objects(in:)`），最后都到 `dispatch`；没有 owner、也不是跨镜像命令，就进 `dispatchToServingProcess`，由转发方发出去 — `RuntimeEngine.swift:1165`、`:1178`
7. service 一侧，registrar 装的 handler 解码命令，调**服务方引擎**的 `dispatch`，最后落到命令的 `perform(on:)` — `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/Commands/RuntimeEngineCommandRegistrar.swift:71`
8. 镜像列表、数据变化、镜像加载等推送经连接服务端转回 App — `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/Serving/RuntimeEngineConnectionServer.swift:63`

### 2. 一条命令怎么声明、注册、派发

1. 遵循 `RuntimeEngineCommand`：给 `commandName` 与 `perform(on:)`，按需给 `subjectImagePath`、`isForegroundLoad`、`indexesSubjectImage`；要回传进度的遵循 `RuntimeEngineProgressCommand` — `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/Commands/RuntimeEngineCommand.swift:16`
2. 命令名是 `RuntimeEngine.CommandName` 上的 `static let`，线上名是固定前缀加短名 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/Commands/RuntimeEngineCommandName.swift:40`
3. Core 自己的命令登记在内置命令表 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/Commands/RuntimeEngine+BuiltInHandlers.swift:12`
4. 别的模块经 `addCommandExtension(named:install:)` 追加，同名只留第一个；在已有连接装过 handler 之后才调，只记一条 `.error` — `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/Commands/RuntimeEngine+CommandExtensions.swift:38`
5. 每建一条连接，`registerSharedHandlers` 先装内置命令、再按添加顺序装扩展 — `RuntimeEngine+CommandExtensions.swift:77`
6. 重名先到先得，后来的丢弃并记 `.fault`，所以扩展抢不走 Core 的名字 — `RuntimeEngineCommandRegistrar.swift:153`
7. handler 一律走 `engine.dispatch` 而不是直接 `perform`：proxy 背后的引擎自己可能也是转发方，要接着往上游转 — `RuntimeEngineCommandRegistrar.swift:58`

### 3. 借用 shared cache 镜像的引擎把请求交给 owner

1. App 侧给 system、attached、框架实例三类引擎设 owner — `RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/RuntimeEngineManager.swift:2020`
2. 引擎记下 owner，共用它的镜像树 — `RuntimeViewerCore/Sources/RuntimeViewerCore/SharedCache/RuntimeEngine+SharedCache.swift:28`
3. `dispatch` 按 `subjectImagePath` 找 owner：按 partition 判断镜像归 macOS 还是 Mac Catalyst 引擎，owner 是自己时不算 — `RuntimeEngine+SharedCache.swift:65`、`RuntimeViewerCore/Sources/RuntimeViewerCore/SharedCache/RuntimeSharedCacheOwners.swift:34`
4. 找到就交给 owner：owner 只发往自己的服务进程，不再转给它的 owner；前台加载会压住 owner 的后台索引 — `RuntimeEngine+SharedCache.swift:106`
5. 没有 subject、但命令遵循 `RuntimeEngineSpanningCommand`：问自己和每个 owner，再合并答案 — `RuntimeEngine+SharedCache.swift:166`；Core 的 6 条跨镜像命令在 `RuntimeViewerCore/Sources/RuntimeViewerCore/SharedCache/RuntimeEngine+SpanningCommands.swift:12` 起
6. 两样都不是：本引擎的服务进程自己答

### 4. 打开一个文件

1. App 侧先建引擎、列进窗口，再去连 — `RuntimeEngineManager.swift:2190`
2. `.file` 与 `.frameworkInstance` 引擎从建立起就转发；还没连上时请求直接失败，不会拿 App 自己的镜像来答 — `RuntimeEngine.swift:356`
3. 凭证是专属实例 `.xpcService(.dedicatedInstance(…))`，启动载荷是 JSON 编码的 `RuntimeFile`：一个文件一个 service 实例 — `RuntimeViewerCore/Sources/RuntimeViewerCore/File/RuntimeFileService.swift:34`
4. service 入口装好两个扩展，打开类型索引和文件专用的派生数据 — `ServicePluginEntry.swift:152`
5. 第一个 `hello` 带着载荷到达：宿主提高文件描述符上限，用 `RuntimeEngine(reading:)` 读文件，配上这份 cache 的派生数据 store，装好命令表后才回答；读不出来就让 `hello` 失败 — `RuntimeViewerCore/Sources/RuntimeViewerCore/File/RuntimeFileServiceHost.swift:56`
6. 客户端断开，实例退出（`setClientDepartureHandler`，`ServicePluginEntry.swift:188`）

### 地标

- `RuntimeEngine`（`RuntimeEngine.swift:48`）：引擎的全部状态与公开 API。
- `dispatch(_:)` / `dispatchToServingProcess(_:)`（`RuntimeEngine.swift:1165`、`:1178`）：一切请求的路由点。
- `credentialMovesWorkOutOfProcess(for:)`（`RuntimeEngine.swift:310`）：哪些来源带上凭证就意味着在别的进程里干活。
- `RuntimeEngineCommandRegistrar`（`RuntimeEngineCommandRegistrar.swift:17`）：往一条连接上装命令的唯一入口，也管重名。
- `RuntimeEngineConnectionServer`（`RuntimeEngineConnectionServer.swift:17`）：各 service 宿主与 proxy server 共用的「提供一个引擎」。
- `RuntimeLocalServiceHost`（`RuntimeLocalServiceHost.swift:29`）：本地、Catalyst、文件、框架四种 service 最终都靠它对外。
- `RuntimeSharedCacheOwners`（`RuntimeSharedCacheOwners.swift:14`）：每个系统镜像该由哪个引擎回答。

## 二、从镜像到接口

### 5. 加载镜像、列出对象

1. `objects(in:includesCPlusPlusObjects:)` 发 `ObjectsInImageCommand`：单镜像命令，标了前台加载与索引；C++ 的两个字段只在为 true 时才编码 — `RuntimeEngine.swift:1457`、`RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/RuntimeEngine+Commands.swift:161`
2. 服务方：前台加载包在 `performingForegroundLoad` 里，后台索引暂停发新任务 — `RuntimeEngine.swift:1507`
3. 先规范化路径（模拟器的 `DYLD_ROOT_PATH`）— `RuntimeEngine.swift:1565`
4. ObjC section：factory 有缓存就返回，没有就由 `RuntimeSectionBuild` 建一次，后到的请求也收到进度；每次建 section 先确保引擎的字段名收集已在后台开始（见第 6 节） — `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/RuntimeObjCSectionFactory.swift:128`、`:173`、`RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/RuntimeSectionBuild.swift:30`
5. ObjC 对象按 C struct、union、class、protocol、category 的顺序产出 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/RuntimeObjCSection.swift:97`
6. Swift section 同理，拼出根类型、协议、`@objc` 协议、extension 与 conformance — `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/Swift/RuntimeSwiftSection.swift:218`
7. 没要 C++ 就到此为止；要了才建 C++ section — `RuntimeEngine.swift:1581`、`RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/CPlusPlus/RuntimeCPlusPlusSectionFactory.swift:40`
8. **认领类型编码里的 C++ 记录**（提案 `cplusplus-records-from-objc-encodings`）：`objectsListingCPlusPlusObjects` 先调 `adoptEncodedRecordsIfPossible(forImageAt:)`，再用 `removingClaimedRecords(from:inImageAt:)` 把认领过的结构体与联合体从 C 列表里去掉，最后接上 C++ section 的对象 — `RuntimeEngine.swift` 的 `objectsListingCPlusPlusObjects`、`RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/CPlusPlus/RuntimeEngine+EncodedRecords.swift`
   - `adoptEncodedRecordsIfPossible` 只在两个 section 都已存在、C++ section 还没认领过时动手：`RuntimeObjCSection.encodedRecords()` 交出每条记录（名字、结构体或联合体，以及上游 `ObjCInterfaceIndexer.isCPlusPlusStruct(named:)` / `isCPlusPlusUnion(named:)` 从编码判定的「是不是 C++」，即 `RuntimeObjCEncodedRecord`），交给 `RuntimeCPlusPlusSection.adoptEncodedRecords(_:)`。**两个 section 都不为此新建**：替基类查找建的 C++ section 没有 ObjC section 可认领，等它自己的镜像被列出时再认领
   - 规则全在纯值类型 `CPlusPlusEncodedRecordClaim` 里：名字去掉空白与 `__1::` 后比较；与恰好一个 C++ 类的最后一段同名就并进那个类；否则编码判为 C++ 的在顶层单独列成类，特化经 `CPlusPlusObjectTreeBuilder.addingTopLevelClasses(_:to:imagePath:)` 归到模板节点下；其余留在 C 列表。只有单独列出的记录存在时才换掉 section 的对象树 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/CPlusPlus/CPlusPlusEncodedRecordClaim.swift`、`RuntimeCPlusPlusSection.swift` 的 `adoptEncodedRecords`
   - 不要 C++ 的请求（Find 语料、Open Quickly、MCP、CLI、后台索引、不勾 C++ 的导出）走不到这里，C 列表里照旧有全部记录
9. 请求方不认识 C++ 类模板时，模板节点摊平成各个特化 — `RuntimeEngine.swift:859`

### 6. 打印一个对象的接口

1. `interface(for:options:)` 发 `InterfaceCommand` — `RuntimeEngine.swift:1443`、`RuntimeEngine+Commands.swift:212`
2. `_interface` 按种类分派 — `RuntimeEngine.swift:866`
3. Swift：先等打印闸门（一次只打印一种配置），再映射选项（配置变了清缓存），打印并按对象缓存 — `RuntimeSwiftSection.swift:456`、`:1568`
4. ObjC：`interfaceLanguage == .swift` 时由 Swift section 打印 Generated Interface；否则交给上游的 `ObjCInterfaceBuilder`。类、协议、category 经本镜像「闲置即放」的解析会话打印：接连到来的打印（导出逐个对象发请求）共用父类与协议的解析结果，最后一次打印约 2 秒后无新请求就释放；建语料用自己的会话、不碰它 — `RuntimeObjCSection.swift:173`、`RuntimeObjCIdleResolutionSession.swift`
5. ObjC 的结构体与联合体打印前先等引擎的字段名收集（`RuntimeObjCSectionFactory.fieldNameIndex()`），再把结果交给 `ObjCInterfaceBuilder`：本镜像没给名字的字段，向整个 shared cache 里拿它声明过实例变量的镜像借。每个引擎第一次建 section 时以 utility 优先级在后台要这份收集，所以通常在打开结构体之前就已收完；之后的打印都等同一个任务，没有 section 建过时由第一次打印开始；类、协议、category 不等 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/RuntimeObjCSection.swift:189`、`RuntimeObjCSectionFactory.swift:88`、`:99`
   - 收集按 cache 在进程里共用：`RuntimeSharedCacheFieldNameHarvests` 以 cache 主文件的 UUID 为键，同一个键只起一个后台任务，后来的引擎等它；结果常驻进程，不随引擎释放。没有 cache 时得到空结果。测试注入的收集闭包只属于那个 factory，不经这张表 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/RuntimeSharedCacheFieldNameHarvests.swift:33`、`:48`
   - 收哪些镜像由镜像目录决定（`sharedCacheImageFiles()`，没有默认实现，交出 cache 的镜像与 UUID，即 `RuntimeSharedCacheImageFiles`；没有 cache 时为 `nil`）：本进程与框架实例读本机 cache 的文件，文件引擎读它打开或配对的那份；cache 之外的镜像不收，所以同一份 cache 上每次打印都一样 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeImageCatalog.swift:86`、`RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeProcessImageCatalog.swift:83`、`RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeFileImageCatalog.swift:325`、`RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeSharedCacheImageFiles.swift:13`
   - 一个镜像接一个串行读，包在 signpost 区间里，收完记一条 `.info` 日志（镜像数、耗时、有没有收到带名定义）。不并发：读 cache 文件时每次地址换算都要过 MachOKitExtensions 里全进程共用的锁，并发反而更慢 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/ObjCFieldNameIndex+SharedCacheHarvest.swift:17`
6. 本镜像里没有定义时去别的镜像找：Swift 按 mangled 名、ObjC 按类名或协议名、C++ 按 typeinfo — `RuntimeEngine.swift:885`、`:899`、`:925`
7. C++：RuntimeViewer 自己的 `CPlusPlusInterfacePrinter` — `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/CPlusPlus/RuntimeCPlusPlusSection.swift:167`
   - 打印前经 `cPlusPlusInterface(of:in:options:)` 先认领一次（同上第 5 节第 8 步），类认领了记录就由 ObjC section 的 `dataMembers(of:using:transformer:)`（上游 `ObjCInterfaceBuilder.structMembers(named:…)` / `unionMembers(named:…)`，与 C 结构体页面花括号里的行一致）打出数据成员，交给 `interface(for:options:dataMembers:)` 排在页面最前 — `RuntimeEngine+EncodedRecords.swift`
   - C++ section 认不出的名字（本镜像与定义基类的镜像都没有）经 `objectiveCCounterpart(ofUnresolved:)` 按 ObjC 页面的意思再找：`.class` 找 ObjC 类，`.namespace` 找 C 联合体。数据成员是 ObjC 渲染的，`SemanticType` 分不出 ObjC 类与 C++ 类
   - `.c` 的请求带 `answersClaimedRecordsWithCPlusPlusClasses`（`InterfaceCommand` 的可选字段，App 只在内容区解析链接时带，按 C 对象打开的、导出、MCP、CLI 都不带）时，`cPlusPlusObject(answering:)` 先找认领它的 C++ 类，ObjC section 没有这条记录时再找唯一同名类（编码里只有指针的结构体），找到就答 C++ 页面；ObjC section 在而 C++ section 还没建时先建它，所以列没列过 C++ 对象答案都一样
8. 回包按请求方读得懂的格式编码 — `RuntimeEngine+Commands.swift:235`

### 7. Inspector 的关系

1. `relationships(for:)` 是跨镜像命令，各方结果合并去重 — `RuntimeEngine.swift:1663`
2. C++ 只问本镜像的派生类；ObjC 与 Swift 的类和协议走 `RuntimeRelationshipsResolver`：从 `RuntimeRelationshipGraphStore` 取一份关系图，问图，再把答案换成 `RuntimeObject` — `RuntimeViewerCore/Sources/RuntimeViewerCore/Relationships/RuntimeRelationshipsResolver.swift:35`
3. 父类链、协议继承树与 Find 的关系树 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Relationships/RuntimeTypeRelationshipsResolver.swift:27`。它自己只做两件事：按侧边栏的名字找候选类型，把图给的类型换成对象（`RuntimeViewerCore/Sources/RuntimeViewerCore/Relationships/RuntimeRelatedTypeObjects.swift`）
   - `hierarchy(for:)`（CLI 的 `hierarchy`，以及 Inspector 面对旧版对端时的回退）给的是同一条父类链的名字，前面多一个类自身的短名
   - 图是值：查询开始时取一份副本走到底，不持锁，期间载入或移除镜像不影响答案。走查规则（拷贝选哪份、哪一面代表、走到哪为止、怎么裁剪）都在 MachOSwiftSection 的 `Documentations/Internal/Modules/TypeRelationships.md`，这里不另写一份
   - 一个引擎一份 store，两个 factory 各自登记、移除自己那种语言的表 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Relationships/RuntimeRelationshipGraphStore.swift`
4. 同一类型的 ObjC 面与 Swift 面 — `counterpart(for:)`，`RuntimeEngine.swift:1892`
   - 谁是谁的另一面由 MachOSwiftSection 的 `SwiftRelationshipTable` 配对，每个镜像一张，读进程里的镜像和读文件答案相同；`isObjCClass`、`isObjCProtocol` 两个标志、跳转与关系图查的是同一张 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/Swift/RuntimeSwiftInterfaceIndexer.swift:68`

### 地标

- `RuntimeObject`（`RuntimeViewerCore/Sources/RuntimeViewerCore/Objects/RuntimeObject.swift:7`）：`==` 与 `hash` 只看身份（`:195`）；要比完整内容用 `hasSameContent(as:)`（`:213`）。
- `RuntimeObjectKey`（`RuntimeViewerCore/Sources/RuntimeViewerCore/Objects/RuntimeObjectKey.swift:15`）：身份是镜像路径、名字、种类。当字典键用它：拿对象当键会把整棵 `children` 一直留在内存里。
- `RuntimeObject.Properties.Flag`（`RuntimeObject.swift:21`）：11 个标志，位置即线上格式。
- `RuntimeImageIndex`（`RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeImageIndex.swift:11`）：factory 与 resolver 只在这里组装，保证用同一个镜像目录。
- `RuntimeObjCSection`、`RuntimeSwiftSection`、`RuntimeCPlusPlusSection`：每张镜像一个 actor。`RuntimeSwiftSection.swift` 有 2,270 行，是这个 target 最大的文件。
- `RuntimeObjectInterface` 与 `GenerationOptions`（`RuntimeViewerCore/Sources/RuntimeViewerCore/Interfaces/RuntimeObjectInterface.swift:4`、`RuntimeViewerCore/Sources/RuntimeViewerCore/Interfaces/RuntimeObjectInterface+GenerationOptions.swift:7`）。

## 三、搜索、后台工作与存盘

### 8. 一个后台索引批次

1. App 的索引协调器调 `startBatch`；同一个根已有批次就返回它 — `RuntimeViewerCore/Sources/RuntimeViewerCore/BackgroundIndexing/RuntimeBackgroundIndexingManager.swift:190`
2. 沿依赖广度优先展开，已索引的跳过 — `RuntimeBackgroundIndexingManager.swift:411`
3. 借来的 shared cache 镜像交给 owner 的 manager — `RuntimeBackgroundIndexingManager.swift:284`
4. 每个任务先拿全局槽位（所有批次共用一个上限）；前台加载计数大于 0 时不发新任务 — `RuntimeBackgroundIndexingManager.swift:576`、`:567`
5. 加载只建 ObjC 与 Swift section，只发 `imageDidIndex`，不刷新列表 — `RuntimeViewerCore/Sources/RuntimeViewerCore/BackgroundIndexing/RuntimeEngine+BackgroundIndexing.swift:38`
6. 进度是事件流，每次读 `events` 得到一个新订阅 — `RuntimeBackgroundIndexingManager.swift:78`
7. 整个批次结束只刷新一次数据 — `RuntimeBackgroundIndexingManager.swift:359`

### 9. Find 文本搜索

1. App 请求建语料；镜像没索引就答 `.imageNotIndexed`，这里从不触发索引 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Search/RuntimeEngine+Search.swift:169`
2. 内存里或盘上已有同一 Transformer 的语料就直接用 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Search/Corpus/RuntimeInterfaceCorpusStore.swift:350`
3. 有派生数据就先读：摘要装得进剩余预算才读整份，装不下只记为「已存」 — `RuntimeInterfaceCorpusStore.swift:699`
4. 都没有才打印：一次一个构建，每个构建最多并行打印 `defaultPrintingWidth` 个类型族，用一次性的 Swift section；ObjC 的结构体与联合体同样先等字段名收集，与内容区打印的一致 — `RuntimeInterfaceCorpusStore.swift:473`、`:93`；`RuntimeEngine+Search.swift:293`；`RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/RuntimeObjCSection+Corpus.swift:42`
5. 打印完放进内存并存盘（只存 shared cache 镜像、且不含本进程地址的）— `RuntimeInterfaceCorpusStore.swift:815`
6. 搜索：编译一次 `Pattern`，把镜像分成在内存的与只在盘上的 — `RuntimeInterfaceCorpusStore.swift:1048`、`RuntimeViewerCore/Sources/RuntimeViewerCore/Search/Matching/RuntimeInterfaceTextMatcher.swift:52`
7. 在 actor 之外逐条扫描，盘上的扫到时才读回；正则共用 10 秒预算 — `RuntimeInterfaceCorpusStore.swift:1266`、`:1210`；`RuntimeInterfaceTextMatcher.swift:126`
8. 常驻预算默认 64 MB（Settings › Search 可改）：读回的语料只挤掉这次搜索之前搜过、盘上有存档的；构建与恢复只填空位 — `RuntimeInterfaceCorpusStore.swift:76`、`:986`、`:971`

### 10. 导出一个镜像

1. 取对象（C++ 默认不要）、逐个打印：直连引擎，不经 App 的接口缓存 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Export/RuntimeEngine+Export.swift:14`、`RuntimeViewerCore/Sources/RuntimeViewerCore/Export/RuntimeInterfaceExportConfiguration.swift:21`
2. 按 ObjC / Swift / C++ 分组写成单文件或目录，文件名不分大小写去重；写成功才算成功 — `RuntimeViewerCore/Sources/RuntimeViewerCore/Export/RuntimeInterfaceExportWriter.swift:13`

### 地标

- `RuntimeBackgroundIndexingManager`（`RuntimeBackgroundIndexingManager.swift:5`）：每个引擎一个。
- `RuntimeInterfaceCorpusStore`（`RuntimeInterfaceCorpusStore.swift:71`）：Find 语料的唯一归宿；文件开头的长注释是它的契约。
- `RuntimeInterfaceCorpusSnapshot`（`RuntimeViewerCore/Sources/RuntimeViewerCore/Search/Corpus/RuntimeInterfaceCorpusSnapshot.swift:23`）：语料与派生数据容器互转；读回时先查完所有会 trap 的条件。
- `RuntimeDerivedData`（`RuntimeViewerCore/Sources/RuntimeViewerCore/DerivedDataStorage/RuntimeDerivedData.swift:21`）：进程开关与 store；读写在 `RuntimeViewerCore/Sources/RuntimeViewerCore/DerivedDataStorage/RuntimeDerivedDataStore.swift:179`、`:299`。
- `useDerivedDataStore(_:)`（`RuntimeEngine+Search.swift:199`）：测试给引擎换上临时 store 的入口。

## 常见改动怎么下手

- **加一条 Core 命令**：在功能目录的 `RuntimeEngine+<Feature>.swift` 里加 struct → `RuntimeEngineCommandName.swift` 加名字 → 内置命令表加一行 → 声明路由：单镜像给 `subjectImagePath`；关于全部镜像，在 `RuntimeEngine+SpanningCommands.swift` 加遵循；两样都不是，在 doc comment 里写原因 → 登记进 `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/SharedCache/SharedCacheRoutingDeclarationTests.swift`，漏了它会失败。改已有命令的载荷只加可选字段（[`CommunicationAndEngineArchitecture.md`](../../CommunicationAndEngineArchitecture.md) §4.4）。
- **加一个命令扩展模块**：照 [RuntimeViewerInjection.md](RuntimeViewerInjection.md) 的「常见改动」。
- **加一个生成选项**：Swift 选项加在 `RuntimeViewerCore/Sources/RuntimeViewerCore/Interfaces/SwiftGenerationOptions.swift`，带 `@Default`（旧对端缺这个键也能解），在 `applySwitches` 里映射（`RuntimeViewerCore/Sources/RuntimeViewerCore/Interfaces/SwiftDeclarationPrintConfiguration+GenerationOptions.swift:27`）；打印器要新开关就是上游 MachOSwiftSection 的改动。只改显示、Find 语料不跟的选项（拼写、`not exported` 与源文件注释）不进 `applySwitches`，在 `RuntimeSwiftSection.buildPrintConfiguration` 里设，并在 `GenerationOptions.mcp` 里保持默认值——语料用那套选项印。C++ 选项加在同目录的 `CPlusPlusGenerationOptions.swift`，由 `RuntimeCPlusPlusSection` 交给打印器。ObjC 选项定义在上游 MachOObjCSection：先改上游、发版、抬版本。测试：`GenerationOptionsTests`、`SwiftSectionPrinterConfigurationTests`，碰到线上格式加 `RuntimeObjectInterfaceWireCompatibilityTests`。App 侧照根 `AGENTS.md` 第 7 条。
- **加一个 `RuntimeObject.Properties` 标志**：`Flag` 加下一个位置（现在是 11），永不复用；静态成员用 `Self(.xxx)` 构造 → 在对应 section 里打上标志 → 在 `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/RuntimeObjectTests.swift:268` 的位值表里手写新位 → App 侧补 Filter Scope 的一行，不补编译不过（根 `AGENTS.md` 第 9 条）。
- **加一种对象种类**：`RuntimeObjectKind` 按 case 名编码，旧对端解不了新 case。照 C++ 类模板的做法：请求里加一个可选字段声明「我认识它」，没声明就降级（`RuntimeEngine+Commands.swift:182`、`RuntimeEngine.swift:859`）；不要为此开新命令。`RuntimeObjectTests.swift:438` 断言共 24 种。
- **改接口的打印**：先判断改哪里。ObjC 头文件的内容在上游 `ObjCInterfaceBuilder`；Swift 声明在上游打印器，RuntimeViewer 只做选项映射、拼接、拆行；C++ 全在 RuntimeViewer。改 RuntimeViewer 一侧时记得 Find 语料用的是同一套选项映射。
- **加一种派生数据**：先读 [`DerivedData.md`](../../DerivedData.md) 第七节。`RuntimeDerivedDataKind` 加常量（只许 ASCII 字母与数字）→ 变体字符串写进系统与生产者之外一切影响内容的东西 → 用容器的 Builder 编码，`decode` 里做完全部检查 → 只为 shared cache 镜像存。测试照 `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/DerivedDataStorage/` 写，store 用 `DerivedDataTestIdentities.store(in:)`。
- **改语料的内容**：打印方式变了不用管，生产者身份跟着代码变；改成员排序或文件结构要改 `memberOrderName` 或变体（`RuntimeInterfaceCorpusSnapshot.swift:27`、`:32`）；Transformer 加了字典型字段，要排序后再进摘要（`RuntimeViewerCore/Sources/RuntimeViewerCore/DerivedDataStorage/Transformer+DerivedDataDigest.swift:22`）。
- **加 Find 匹配方式或导出格式**：匹配方式的 raw value 是线上格式；导出改动了 CLI 的输出，就同批更新 `AgentPlugins/runtime-viewer/` 的 skill 并抬插件版本，再更新 Wiki。
- **加一种在别的进程里干活的来源**：`RuntimeSource` 加 case（在 [Communication](RuntimeViewerCommunication.md)）→ 更新 `credentialMovesWorkOutOfProcess` 与 `RuntimeEngine.swift:356` 的预设转发 → 新目录建 `XxxService`（键、凭证、载荷）与 `XxxServiceHost` → 插件加 `runXxxService()`，做总览表里的一次性调用 → App 的 Info.plist 键与 xcconfig（`Configurations/AGENTS.md`），同批更新 Tuist 描述 → 决定它借不借 shared cache。测试照 `RuntimeFileServiceHostTests` 用匿名 listener 写。

## 测试

`RuntimeViewerCore/Tests/RuntimeViewerCoreTests/`，120 个文件，swift-testing。规则见 `RuntimeViewerCore/Tests/AGENTS.md`：派生数据只放临时目录，测试里不调两个 `enableInThisProcess()`。

- **怎么拿到引擎**：`RuntimeEngine(source: .local, …)` → `connect()` → `loadImage(at:)`。测试进程的 Info.plist 没有 service 的键，`.local` 就留在进程内。
- **读哪些镜像**：仓库不带测试二进制。多数读本机的 libobjc、Foundation、AppKit、libswiftCore、libc++abi；有些读测试 bundle 自己声明的类型；加载诊断的测试框架是测试时用 `clang` 现编的（`RuntimeViewerCore/Tests/RuntimeViewerCoreTests/ImageLoadDiagnosis/ImageLoadFixtures.swift`）。
- **共享夹具**：`RemoteEngineFixtures.swift` 在同一进程里用真实的 XPC（匿名 listener）或 socket 连起一对引擎；`DerivedDataStorage/DerivedDataTestSupport.swift` 给临时目录与假身份；`BackgroundIndexing/MockBackgroundIndexingEngine.swift`。
- **快照**：只有 `RelationshipsEquivalenceSnapshotTests`，基准在 `Snapshots/`。删掉基准再跑一次会写出新文件并失败这一次（`RuntimeViewerCore/Tests/RuntimeViewerCoreTests/RelationshipsEquivalenceSnapshotTests.swift:204`），审过再提交。
- **按部分**：
  - 引擎骨架：`RuntimeEngineCommandRegistryTests`、`SharedCache/`、`Remote*Tests`（撤回请求、旧对端不认识的命令）、`RuntimeLocalServiceHostTests`、`RuntimeFileServiceHostTests`、`FileEngineTests`、`FileFolderTests`、`FrameworkInstance/`、`TypeNames/`。
  - 从镜像到接口：`RuntimeObject*Tests`、`RuntimeObjectInterfaceWireCompatibilityTests`、`GenerationOptionsTests`、`GeneratedInterfaceTests`、`ObjC*Tests`、`Swift*Tests`、`CPlusPlus*Tests`、`Relationships*Tests`、`RuntimeSpecialization*Tests`、`RuntimeBookmark*Tests`、`SectionFactoryConcurrentRequestTests`、`ImageLoadDiagnosis/`。
  - 搜索与后台工作：`BackgroundIndexing/`、`DerivedDataStorage/`、`RuntimeInterfaceCorpus*Tests`、`RuntimeInterfaceSearch*Tests`、`RuntimeInterfaceTextMatcherTests`、`RuntimeTextPattern*Tests`、`ExportTests`、`CPlusPlusExportTests`。
- **默认不跑的**：性能测试要设 `RUNTIME_VIEWER_PERFORMANCE_TESTS`；派生数据计时测试要设 `RUNTIMEVIEWER_DERIVED_DATA_TIMING=1` 并用 release 构建，命令写在 `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/DerivedDataStorage/RuntimeInterfaceCorpusDerivedDataEngineTests.swift:124`。

## 坑与复杂度热点

**引擎骨架**

- **`.local` 看 Info.plist 决定在哪干活**（`RuntimeLocalService.swift:30`）：launchd 只在调用者自己的 bundle 里找内嵌 service，所以 bundle 本身就是配置。别为此加开关。提案 0037。
- **文件与框架实例引擎从建立起就转发**（`RuntimeEngine.swift:356`）：窗口在文件读完之前就开了，这时的请求必须失败，不能用 App 自己的镜像作答。提案 0069。
- **框架实例的启动载荷不写框架名**（`RuntimeViewerCore/Sources/RuntimeViewerCore/FrameworkInstance/RuntimeFrameworkInstance.swift:8`）：实例崩溃后会用同一份载荷重启，写了就会把导致崩溃的框架再加载一遍。提案 0098。
- **XPC 上没有 handler 的命令会被丢掉、不回答**：所以等不起的请求用带超时的 `dispatchToServingProcess(_:timeout:)`（`RuntimeEngine.swift:1191`）；文件引擎对注入与交叉引用命令就地作答、不发出去。
- **连接状态事件必须按到达顺序处理**（`RuntimeEngine.swift:108`）：以前每个事件起一个 Task，快速的断开加重连会乱序，引擎卡在 `.disconnected`。
- **推送转发重装前先清旧订阅**（`RuntimeEngineConnectionServer.swift:31`）：否则每次重连多叠一层，一次数据变化发 N 遍。
- **文件 service 要主动提高文件描述符上限**（`RuntimeFileServiceHost.swift:80`）：launchd 只给 256。见 `ResolvedIssues/2026-11-05-file-service-ran-out-of-file-descriptors.md`。

**从镜像到接口**

- **相等只看身份**（`RuntimeObject.swift:195`）：`displayName`、`children`、`properties` 都不参与。按类型查找用 `name`，不要用 `displayName`。提案 0021。
- **标志位是线上格式**：不重排、不复用。提案 0049。
- **C++ section 只在要时才建**（`RuntimeEngine.swift:1581`）：Find、后台索引、MCP、CLI 都看不到 C++ 对象。提案 0103。
- **认领本身从不新建 section**（`RuntimeEngine+EncodedRecords.swift`）：列表、层级与关系查询为认领建 ObjC section，等于给用户没打开的镜像建索引。只有用户打开的页面建：打印 C++ 页面先建 ObjC section，带标志的 C 记录请求先建 C++ section——App 的接口缓存只在数据变化时清空，第一次答的必须是最终答案。C 记录改答 C++ 只对带 `answersClaimedRecordsWithCPlusPlusClasses` 的请求做，否则 C++ section 建好后，导出、MCP、CLI 也会拿到 C++ 页面。提案 `cplusplus-records-from-objc-encodings`。
- **Swift 打印器有状态**：一次只打印一种配置（`RuntimeSwiftSection.swift:80`）；配置相等时也不要重设，否则文件引擎的布局计算每次都重算（`RuntimeSwiftSection.swift:1593`）。
- **关系只算已建好 section 的镜像**：表随 section 登记进关系图、随它移除，只加载、还没索引的镜像什么也不贡献。两个 factory 必须共用一份 `RuntimeRelationshipGraphStore`（`RuntimeImageIndex.init` 里造）：各拿各的不报错，只是 Swift 子类从列表里消失、父类链断在语言边界。见 `ResolvedIssues/2026-09-24-relationships-dropped-every-bridged-subclass.md`。
- **Mac Catalyst 进程里 `#available(macOS …)` 会误判**：macOS 15 上的 Catalyst service 里，macOS 26 的检查结果为真。要检测符号（`RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/Swift/RuntimeSwiftDemanglingRuntime.swift:4`）。见 `ResolvedIssues/2026-12-06-catalyst-service-macos15-availability-misfire.md`。
- **dlopen 之后要清字段偏移的缓存**（`RuntimeViewerCore/Sources/RuntimeViewerCore/Images/DyldUtilities.swift:217` 的 `loadImage`）：否则新镜像里的类型一直显示解析不了。

**搜索、后台工作与存盘**

- **派生数据只有本地与 Catalyst 两个 service 打开，文件 service 用专用开关**：漏调不报错，只是没有派生数据；用错开关，iOS cache 的镜像会存进本机目录。提案 0061、[`DerivedData.md`](../../DerivedData.md) 第一节。
- **坏文件最多让 service 崩一次**：容器校验、快照校验、读取标记三道关。`decode` 必须在读取标记还在时把值用完。`DerivedData.md` 第四节。
- **派生数据种类名不能带连字符**：写入时按 `<kind>-` 前缀删同种类的其他变体（`RuntimeDerivedDataStore.swift:335`）。
- **Transformer 摘要要跨进程稳定**：字典编码的顺序每个进程不同，要排序（`Transformer+DerivedDataDigest.swift:22`）。
- **事件流每个订阅者一份**（`RuntimeBackgroundIndexingManager.swift:72`）：以前一条流被多个读者瓜分，语料一个都没建成。见 `ResolvedIssues/2026-09-29-find-corpus-never-built-indexing-events-split.md`。
- **并发槽位全局共享、批次只刷新一次**：以前按批次计，5 个 Always Index 就并发 5 个；多个窗口各自刷新会放大成 N×N。提案 0027、`ResolvedIssues/2026-10-16-second-document-disturbs-shared-indexing.md`。
- **App 进入 App Nap 后 service 跟着变慢**：长时间的后台工作要让 App 持有 activity。见 `ResolvedIssues/2026-10-13-background-work-throttled-by-app-nap.md`。

## 相关文档

- [`CommunicationAndEngineArchitecture.md`](../../CommunicationAndEngineArchitecture.md)：§2.3–2.5 来源、凭证与工厂；§4.4–4.6 载荷兼容、跨连接取消、镜像路径的两种写法；§7.4 共用系统镜像的路由；§9 proxy server。
- [`SwiftObjectTreeWalkthrough.md`](../../SwiftObjectTreeWalkthrough.md)：侧栏里一个镜像的 Swift 条目怎么来的（行号已对照核对基准更新，例子是 2026-10-01 实测的）。
- [`DerivedData.md`](../../DerivedData.md)：派生数据每个形状的理由，改那部分代码前必读。
- [`EngineMirroringWalkthrough.md`](../../EngineMirroringWalkthrough.md)：引擎跨机器共享的走读。
- 提案（`Documentations/Evolutions/`）：0002 后台索引、0003 泛型特化、0021 对象身份、0027 后台索引给前台让路、0029 Find 导航页、0037 本地 XPC service、0047 开放命令表、0061 派生数据、0065 / 0066 常驻内存与按需语料、0069 文件模式、0073 Core 源码分目录、0079 共享服务插件、0081 系统镜像跨引擎共享、0098 独立框架实例、0103 / 0107 C++ 对象与导出、`cplusplus-records-from-objc-encodings` ObjC 类型编码里的 C++ 记录。
