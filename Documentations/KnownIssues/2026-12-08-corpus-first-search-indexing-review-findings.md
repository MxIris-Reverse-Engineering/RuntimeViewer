# 2026-12-08 依赖镜像语料优先的自审

来由：提案 [`corpus-first-search-indexing`](../Evolutions/draft-corpus-first-search-indexing.md) 实现完成后，对
`feature/corpus-first-search-indexing` 相对 `next`（`835ff4d8`）的全部改动做多轮独立审查：每轮新开一个审查者，只给
diff 范围、提案、agent 指令文件与本清单。每条发现按四问核实：能否复现、`next` 上有没有、值不值得修、以前修过没有。
涉及的代码都是这条分支新写的，所以「`next` 上有没有」一律是没有，「以前修过没有」一律是没修过。

**约定**
- ID 为 `CF.<N>`（审查报告里的编号写在括号里）。
- 修掉一条时在这里注明处理，条目不删。

## 第一轮

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| CF.1（R1-1） | 勾了 Recursive 的 Always Index 行，根镜像在已有语料时被直接读回、不建索引：准备命令读回成功就回 `.restored`、不看 `keepsIndex`；`.search` 展开时可搜的根不进 items。违反提案「Always Index 的行照旧保留索引」 | Major | 能：语料开关开着、shared cache 里的镜像作 Recursive 行，第二次启动（派生数据里已有语料）时根没有索引。`keepingTheIndexIndexesAnImageWhoseCorpusIsStored`、`searchBatchPreparesARootSearchableButNotIndexed` 在修复前都失败 | 已修：`keepsIndex: true` 时读回也建索引（`.restored(_, isIndexed: true)`）；保留索引的根要已索引且可搜才跳过 | — |
| CF.2（R1-2） | 同一镜像同时被 `.index` 批次（要保留索引）与 `.search` 批次处理时，准备命令会放掉它的索引：「保留」只认前台请求，后台 `.index` 加载不记 | Major | 能：`preparationKeepsAnImageIndexedForBackgroundIndexingMeanwhile` 让准备卡在语料组装阶段、期间做一次后台加载，修复前结果是 `.built(isIndexed: false)` | 已修：凡是要保留索引的加载都记进 `indexKeepingImagePaths`（原 `userIndexedImagePaths`），放掉之后再查一次、有要保留的加载进来就建回来 | 新加一条会建 section 又要保留索引的加载路径时，要让它记进这个集合 |
| CF.3（R1-3） | Report 里同一镜像可能既列在「读回」组、又进「构建」历史：协调器对它有构建请求开着时，又收到一次准备命令的 `.restored` | Minor | 推测：要协调器的构建请求与准备命令的读回在极窄的时间里先后到达同一镜像；构建请求正在打印时准备命令会加入那次构建、回 `.built` 而不是 `.restored` | **不修**：只影响 Report 的显示，触发窗口极窄 | 用户报 Report 里同一镜像出现两次时 |
| CF.4（横向排查） | 跨镜像解析接口时（`RuntimeEngine.swift` 约 1039、1046、1087 行）按需建的别的镜像的 section 不进 `indexKeepingImagePaths`，之后可能被准备命令放掉 | Minor | 能，但结果正确：放掉后再用到时会按需重建 | **不修**：重建的代价只在罕见的交叉时机出现，结果不变 | 这些路径的重建代价变得显著时 |

## 第二轮

复核：CF.1、CF.2 确认修好；CF.3、CF.4 的拒绝成立。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| CF.5（R2-1） | 借用方交给所有者、要保留索引的镜像，被所有者按在途批次去重吞掉，留给不保留索引的搜索批次，建完语料就被放掉索引 | Major | 能：`handedOverImageKeepsItsIndexInAnOwnerBatchNotAtItYet`、`handedOverImageIsPreparedAgainWhenTheOwnerBatchIsAtIt` 修复前镜像最后都没有索引 | 已修：`isUnderWay(_:keepingIndex:)` 只把会让镜像保持已索引的在途批次算作接手，必要时加进保留集合或另起保留索引的批次 | — |
| CF.6（R2-2） | 服务进程不是同一版本的借用方改 Transformer 后重新派发落空，交给所有者的镜像不在新设置下重新准备 | Major | 能：`transformerChangeCancelsBatchesDispatchedForSearchWhateverTheirMode` 修复前三处断言失败 | 已修：为搜索派发的批次不论跑成什么 mode 都先取消 | — |
| CF.7（R2-3） | 前台请求等 section 与对象列表取完才记进保留集合，中间的空档里镜像可能被放掉 | Minor | 竞态本身复现不了（section 在工厂 actor 里建，没有卡点）；「请求进行中时集合里已有镜像」的两条测试修复前失败 | 已修：请求一开始就记入 | 引擎里新加取 section 的前台入口时，要在取之前记入 |
| CF.8（R2-4） | 提案行为清单里的测试名与代码对不上 | Minor | 是文字问题 | 已修 | — |
| CF.9（R2-5） | 根 `AGENTS.md` 本已超过 64 KiB 上限，本分支又加了内容 | Minor | 基线上就约 79 KB | 已修：本分支加的内容压成一句指针；超出上限是既有问题，提案索引里已有后续项 | — |

## 第三轮

复核：CF.5–CF.9 确认修好。本轮是最后一轮，下面修掉的几条没有经过下一轮复审。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| CF.10（R3-1） | `.search` 展开一路走到底，依赖里有解析不了或打不开的镜像时，每次派发都起一个只装失败项的批次，Report 多一行、批次结束多一次重载 | Minor | 能：`searchBatchOfFailedItemsOnlyStartsNoBatch` 修复前起了批次 | 已修：`.search` 下至少有一个待处理项才起批次 | — |
| CF.11（R3-2） | 经准备而保留索引的镜像不在语料协调器的重建清单里：后台索引关着时改 Transformer，主程序与 Always Index 的根从搜索里消失 | Major | 能：`transformerRebuildRequestsImagesPreparedWithTheirIndex` 修复前不发构建请求 | 已修：`isIndexed` 为 true 的准备结果记进 `requestedImagePaths`；放掉索引的依赖在这种情况下掉出搜索是设计代价，手册写明 | — |
| CF.12（R3-3） | 两个不经同一 Manager 去重的准备同时处理同一镜像时，报告的索引状态可能与实际不符 | Minor | 推测：现实里只有 Manager 调准备，内部按在途批次去重 | **不修** | 出现第二个直接调用准备命令的地方时 |
| CF.13（R3-4） | 验收测试的派生数据不用 `DerivedDataTestDirectory`，字面上偏离 `RuntimeViewerCore/Tests/AGENTS.md` | Minor | 只在手动设了环境变量时跑，`cleansUpOnFirstUse: false`，碰不到真实位置 | **不改做法**：三个 exit test 进程要共用同一目录；加注释说明 | — |
