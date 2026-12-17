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
