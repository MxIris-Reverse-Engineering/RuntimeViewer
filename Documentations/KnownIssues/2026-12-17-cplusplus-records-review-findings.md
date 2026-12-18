# 2026-12-17 ObjC 类型编码里的 C++ 类型并入 C++ 分组的自审

来由：提案 [`cplusplus-records-from-objc-encodings`](../Evolutions/draft-cplusplus-records-from-objc-encodings.md)
实现完成后，对两条分支相对各自 `next` 的全部改动做多轮独立审查：RuntimeViewer 与 MachOObjCSection 的
`feature/cplusplus-records-from-objc-encodings`。每轮新开一个审查者，只给 diff 范围、提案、agent 指令文件与已裁决清单。
每条发现按四问核实：能否复现、`next` 上有没有、值不值得修、以前修过没有。涉及的代码与文档都是这两条分支新写或新改的，
所以「`next` 上有没有」一律是没有；这是新功能，此前没有针对这些问题的修复。

**约定**
- ID 为 `CR.<N>`。
- 修掉一条时在这里注明处理，条目不删。

## 第一轮

结论 issues：没有严重级，2 条一般级，1 条建议。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| CR.1 | 同一个请求的答案随引擎状态变：带 `answersClaimedRecordsWithCPlusPlusClasses` 的 C 记录请求在镜像还没有 C++ 分区时答 C 页面；C++ 类页面在镜像还没有 ObjC 分区时没有数据成员。App 的接口缓存只在数据变化时清空，之后列出镜像、认领了，缓存里仍是旧页面 | 一般 | 能：读 `RuntimeEngine+EncodedRecords.swift` 与 `RuntimeInterfaceCache.swift`，列表与认领都不发数据变化 | 已修：带标志的 C 记录请求先建 C++ 分区再认领；打印 C++ 页面先建 ObjC 分区再认领；回归测试 `aCStructLinkBeforeTheImageIsListedOpensTheCPlusPlusClass`、`aCPlusPlusPageOpenedBeforeItsImageIsIndexedHasItsDataMembers` | — |
| CR.2 | 提案第 6 步行为清单里的 `aNameNoImageExportsTheTypeinfoOfStillDoesNotResolve` 不存在，照它 `--filter` 会空跑 | 一般 | 能：`rg` 找不到这个名字；原有测试是 `CPlusPlusSectionTests.unknownBaseDoesNotResolve` | 已修：提案改用真名 | — |
| CR.3 | MachOObjCSection 的 `appSupportUIHasSevenCPlusPlusStructsByEncoding` 与 `RecordMembersRenderingTests` 把 macOS 27.2 的 cache 内容写成精确的名单与原文，CI 的 runner 是 `macos-26` | 建议 | 推测：缺 macOS 26 上 AppSupportUI 编码里结构体名单的实测 | 不修：0133 已有的真实 cache 测试（`FieldNameIndexRenderingTests`）同样写死内容、同样只以 `FullDyldCache.host != nil` 为条件；AppSupportUI 里这些 NUI 类型多年未变，没有 macOS 26 上的反例 | MachOObjCSection 的 CI 在 macOS 26 上报这两个套件失败 |

## 第二轮

审的是修掉 CR.1、CR.2 之后的代码。第一部分结论：没有严重级与一般级，3 条建议；复核：CR.1、CR.2 已修好，CR.3 的拒绝成立。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| CR.4 | 两条记录规范化后同名、都对上同一个类时，谁并进去取决于 `structNames` 的字典顺序，每次启动可能不同 | 建议 | 构造不出：clang 在一个镜像里对同一个类型的拼写是固定的，`__1::` 在编码里本来就不打印，两个不同的类型又不可能只差空白；同一个 tag 在 ObjC 索引里只有一条记录 | 误报，不修 | 找到一个镜像，它的编码里有两个规范化后同名的 tag |
| CR.5 | 编码看不出是 C++ 的 C 联合体，因同名并进带基类或虚表的 C++ 类时，页面写成 `union X : public Base { … }` | 建议 | 推测：没有找到同名的 C 联合体与多态 C++ 类并存的镜像 | 不修：只影响页面的写法，字段与函数都照实印出；为此给认领加「联合体只按编码并入」的规则，换来的是更少的合并 | 找到真实实例 |
| CR.6 | `RuntimeInterfaceCacheTests.liveFetchOpensAClaimedCStructAsTheCPlusPlusClass` 写死 AppSupportUI 的 `_NUIGridArrangement`，违反 `RuntimeViewerPackages/Tests/AGENTS.md`「Anchor assertions on stable symbols」 | 建议 | 能：读测试 | 已修：改为取带 C++ 的列表比不带时少掉的第一条 C 结构体，不假设任何记录的名字；只断言缓存答 C++ 类、直接问引擎答 C 结构体 | — |

## 第三轮

最后一轮。第一部分结论 issues：1 条一般级、3 条建议；复核：CR.4、CR.5 的拒绝成立，CR.6 已修好。这一轮修的没有再经审查。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| CR.7 | 只有点链接会改用引擎返回的对象打开。Open Quickly、书签、Find、词云按 `.c(.struct)` 打开被认领的记录时，缓存答回 C++ 页面，标签页、历史与路径栏仍写 C 结构体，链接按 C / ObjC 解释，C++ 基类、命名空间点成「?」 | 一般 | 能：读 `DocumentState+OpenQuicklyItem.swift:16`、`ContentTextViewModel.swift` 的显示取数与 `ContentInterface.prepared` | 已修（未复审）：只有内容区解析链接时请求改答 C++，缓存按这个标志分开存放；按 C 对象打开的照旧显示 C 页面。回归测试 `claimedCStructShowsItsCPageAndItsLinkOpensTheCPlusPlusClass`、`liveFetchAnswersAClaimedCStructWithTheCPlusPlusClassOnlyWhenAsked`（修前两条都在「按 C 打开答成 C++」处失败），以及 `onlyLinkResolutionAnswersClaimedRecordsWithCPlusPlusClasses`、`flaggedAndUnflaggedRequestsForACRecordAreCachedApart`、`flaggedRequestForAnObjectTheFlagCannotChangeSharesTheEntry` | — |
| CR.8 | `prepare()` 里「每份定义都判定」的注释与提案决策日志说「不带字段的写法会先占位」，与代码不符：空字段的拼写在位域检查处就被挡掉 | 建议 | 能：读 `ObjCInterfaceIndexer.swift` 的 `setObjCType` | 已修（未复审）：理由改为「留下的那份按有名字的字段选，另一种拼写可能展开了它没展开的模板成员」，提案决策日志补一行 | — |
| CR.9 | 根 `AGENTS.md` 已超 64 KiB，本分支又往里加了一段只管 RuntimeViewerCore 的规则 | 建议 | 能：`wc -c AGENTS.md` | 已修（未复审）：根文件恢复原样，规则挪进 `RuntimeViewerCore/Sources/AGENTS.md` | — |
| CR.10 | 借用 shared cache 的进程打印基类页面时，`cPlusPlusInterface(of:in:options:)` 会为借来的镜像建 ObjC 分区，重复了 owner 的索引 | 建议 | 推测：缺 owner 那一步确实答不出、以及服务进程的 ObjC 工厂对借来的镜像没有防护的实测 | 不修，记入提案后续项：替借来的镜像建 C++ 分区是 0103 起的旧行为，这里多建的 ObjC 分区在常见的基类所在的 libc++ 里很小 | 在借用镜像的引擎里看到明显的内存或等待 |
