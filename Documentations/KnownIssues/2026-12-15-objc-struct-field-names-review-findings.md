# 2026-12-15 ObjC 结构体从整个 shared cache 借字段名的自审

来由：提案 [`objc-struct-field-names-from-shared-cache`](../Evolutions/draft-objc-struct-field-names-from-shared-cache.md)
实现完成后，对两条分支相对各自 `next` 的全部改动做多轮独立审查：RuntimeViewer 与 MachOObjCSection 的
`feature/objc-struct-field-names-from-shared-cache`。每轮新开一个审查者，只给 diff 范围、提案、agent 指令文件与已裁决清单。
每条发现按四问核实：能否复现、`next` 上有没有、值不值得修、以前修过没有。涉及的代码与文档都是这两条分支新写或新改的，
所以「`next` 上有没有」一律是没有；借字段名是新功能，此前没有针对这些问题的修复。

**约定**
- ID 为 `SF.<N>`。
- 修掉一条时在这里注明处理，条目不删。

## 第一轮

结论 issues：没有严重级，1 条一般级（验收测试比提案少查），5 条建议。审查者专门核对过的几处没有问题：并发收集里每批镜像只由一个任务读，
`fieldNameIndex()` 在第一次等待之前就记下任务、重入的调用等同一个任务，借名只发生在打印时，内容区、导出、MCP、CLI 与 Find 语料用同一份收集结果，
新代码没有只限 macOS 的 API。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| SF.1 | C1 的验收测试没查提案写的「有歧义的保持 `x0`」，`_NSRange` 只查了字段名、没查类型 | Minor | 能：读 `ObjCStructFieldNameAcceptanceTests.measure()` | 已修：`_NSRange` 改查 `unsigned long long location;` / `length;`；歧义改在库里用真实的 Foundation 验证（`FieldNameIndexRenderingTests.structDefinitionIgnoresAmbiguousSuppliedNames`），RV 把同一份收集结果交给同一个构建器，路径相同；cache 里没有已知的、某个镜像列出且有歧义的定义，提案 C1 的验收照此改写 | 找到某个镜像列出、且整个 cache 里有歧义的定义时，把它加进 C1 |
| SF.2 | 收集结束的日志只记「是否收到带名定义」，提案写的是带名定义的个数 | Suggestion | 能：读 `ObjCFieldNameIndex+ConcurrentHarvest.swift` | 不修代码：`ObjCFieldNameIndex` 只公开 `isEmpty`，为一条日志不值得加公开的计数；提案「详细设计」改成实际的样子 | 排查时确实需要个数 |
| SF.3 | 提案索引里这一行的状态还是 Accepted，提案头已是 In Progress | Suggestion | 能：读 `Evolutions/README.md` | 已修 | — |
| SF.4 | 语料构建在引擎第一次打印结构体时被取消，要等收集跑完才停下 | Suggestion | 能读代码看出：`fieldNameIndex()` 等的是不可取消的 `Task.value`。release 下最多约 1.7 秒（串行耗时，并发更短），每个引擎一次，结果不受影响 | 不修：收集是这个引擎上所有打印共用的，第一个调用方被取消就停掉它，后面的调用方会拿到不完整的结果，要做就得另设引用计数；一次一两秒的延迟不值得 | 收集明显变慢，或有人报取消不及时 |
| SF.5 | iOS 与 visionOS 上进程内引擎若能读到 cache 文件，第一次打印结构体会在设备上收集整份 cache，耗时与内存没量过 | Suggestion | 推测：缺 iOS 上 `FullDyldCache.cachedHost` 是否非 nil、收集耗时的实测（要模拟器或真机，本次没有授权） | 不修，记入提案后续项：在 iOS 上实测；`RuntimeFileImageCatalog` 早已在所有平台上用 `cachedHost`，不是本分支引入的读法 | 在 iOS 上量到明显的等待 |
| SF.6 | 提案第 4 步没标完成、证据为空 | Suggestion | 能：读提案 | 已修：审查时第 4 步还在跑，跑完补上证据 | — |
