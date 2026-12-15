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
| SF.2 | 收集结束的日志只记「是否收到带名定义」，提案写的是带名定义的个数 | Suggestion | 能：读 `ObjCFieldNameIndex+ConcurrentHarvest.swift` | 不修代码：`ObjCFieldNameIndex` 只公开 `isEmpty`，为一条日志不值得加公开的计数；提案「详细设计」改成实际的样子。（第 2 轮注：方案改成串行收集后，这条日志所在的文件改名为 `ObjCFieldNameIndex+SharedCacheHarvest.swift`，日志内容不变） | 排查时确实需要个数 |
| SF.3 | 提案索引里这一行的状态还是 Accepted，提案头已是 In Progress | Suggestion | 能：读 `Evolutions/README.md` | 已修 | — |
| SF.4 | 语料构建在引擎第一次打印结构体时被取消，要等收集跑完才停下 | Suggestion | 能读代码看出：`fieldNameIndex()` 等的是不可取消的 `Task.value`。release 下最多约 1.6 秒（串行耗时），每份 cache 每个进程一次，结果不受影响 | 不修：收集是共用的（第 2 轮时已改为同一进程里同一份 cache 共用一次），第一个调用方被取消就停掉它，后面的调用方会拿到不完整的结果，要做就得另设引用计数；一次一两秒的延迟不值得。方案改为第一次建 section 时就在后台开始收集后，触发窗口只剩「引擎刚建第一个 section 就取消含结构体的语料构建」 | 收集明显变慢，或有人报取消不及时 |
| SF.5 | iOS 与 visionOS 上进程内引擎若能读到 cache 文件，第一次打印结构体会在设备上收集整份 cache，耗时与内存没量过 | Suggestion | 推测：缺 iOS 上 `FullDyldCache.cachedHost` 是否非 nil、收集耗时的实测（要模拟器或真机，本次没有授权） | 不修，记入提案后续项：在 iOS 上实测；`RuntimeFileImageCatalog` 早已在所有平台上用 `cachedHost`，不是本分支引入的读法 | 在 iOS 上量到明显的等待 |
| SF.6 | 提案第 4 步没标完成、证据为空 | Suggestion | 能：读提案 | 已修：审查时第 4 步还在跑，跑完补上证据 | — |

## 第二轮

审的是改方案之后的代码：串行收集，第一次建 section 时在后台开始，同一进程里按 cache UUID 共用一次收集。第一部分结论 issues：没有严重级，1 条一般级、3 条建议。
复核：SF.1、SF.3、SF.6 确认修好；SF.2、SF.4、SF.5 的拒绝成立（SF.4 的触发窗口随方案缩小，SF.5 的说法只覆盖配对本机 cache 的文件引擎，留到有设备时实测）。
审查者专门核对过的几处没有问题：共享表在锁里查表、建任务、写表，同一个 UUID 只起一个任务；`startFieldNameHarvestIfNeeded()` 中间没有挂起点；
三种目录在同一处同时给出 UUID 与镜像列表，按 install name 去重的规则一致；测试只用随机 UUID 或本机 UUID 碰进程级的表。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| SF.7 | C1 验收测试的子进程失败时什么都交不出：`#expect(processExitsWith:)` 失败时返回 `nil`，打印 stderr 的分支走不到；结果文件只在最后写，中途崩溃就丢掉已测到的数据 | Minor | 能：读 swift-testing 的 `callExitTest`（退出条件不符时返回 `nil`）与 `SpawnProcess.swift`（不观察的输出接到 `/dev/null`） | 已修：子进程每记一行就立即追加写入结果文件，父进程去掉走不到的分支、只读结果文件；在临时分支上让子进程测到两项后崩溃，核对父进程印出这两项 | — |
| SF.8 | 每个 factory 开始收集前都先列一遍整份 cache 的约 4,000 个镜像，同一份 cache 已收完时这一遍白做 | Suggestion | 能，但代价小：Ultra 上 release 列一遍 0.006–0.011 秒（`separate-harvest.list-images.seconds`），每个 factory 一次 | 不修：省下的不到百分之一秒，改法要把 UUID 与镜像列表拆开交，两者对不上的风险更大 | 一个进程里引擎多到列表开销可见时 |
| SF.9 | 本记录的 SF.2、SF.4 还写着改方案前的文件名与「并发更短」 | Suggestion | 能：读本文件 | 已修：两条加注改方案后的情况，原裁决不变 | — |
| SF.10 | 提案索引的摘要还写着「第一次打印结构体时读一遍」 | Suggestion | 能：读 `Evolutions/README.md` | 已修：摘要改成第一次建 section 时后台串行收集、同一进程共用一次 | — |

## 第三轮

第一部分结论 issues：没有严重级，1 条一般级（提案证据没跟上），2 条建议，都只涉及文档与按需开启的验收测试。复核：SF.7、SF.9、SF.10 确认修好，SF.8 的拒绝成立；完整验证里改的 `IndexRemovalMemoryTests`（取第一次读数前先等引擎的字段名收集）确认口径成立。
这一轮的处理只改了文档，没有第四轮，SF.11、SF.12 的修改没有再经审查。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| SF.11 | 提案第 2 步的证据是加歧义测试之前跑的 7 条，C1 依赖的 `structDefinitionIgnoresAmbiguousSuppliedNames` 没有运行记录 | Minor | 能：读提案与 MachOObjCSection `07849e9` | 已修：补上 `07849e9` 上 `Test run with 8 tests in 1 suite passed` 的记录（主会话在 Ultra 上跑过，审查时没写进提案） | — |
| SF.12 | 提案两条后续项还是改方案前的说法：每个 factory 多约 9 秒、iOS 上第一次打印才收集 | Suggestion | 能：读提案 | 已修：改为每个测试进程一次、每次启动后第一次建 section 就收集，并写上约 22 MB 的常驻内存 | — |
| SF.13 | 按需开启的 `ObjCPrintTimingAcceptanceTests`、`SearchBatchMemoryAcceptanceTests` 会把收集的等待与常驻内存算进读数，与本分支之前的结果比较时会被当成回归 | Suggestion | 能读代码看出（计时一项）；内存一项现在有数：收集结果约 22 MB | 不修代码：两份验收只在比较某次改动前后时按需开启，这次没有要比的；记入提案后续项：下次比较时先等引擎的收集结束再计时、计量 | 下次有人开启这两份验收时 |
