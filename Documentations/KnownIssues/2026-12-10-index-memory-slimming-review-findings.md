# 2026-12-10 索引瘦身的自审

来由：提案 [`draft-index-memory-slimming`](../Evolutions/draft-index-memory-slimming.md)（索引瘦身：ObjC 成员打印时才解析，
Swift 符号索引紧凑存放）实现完成后，对五个仓库的功能分支 `feature/index-memory-slimming` 相对各自基线的全部改动做多轮独立
审查：RuntimeViewer `0cb622c7`、MachOObjCSection `5d261f3`、MachOSwiftSection `365da753`、MachOKitExtensions `1f99888`、
swift-demangling `0d5ce10`。每轮新开审查者，按仓库分三份并行（MachOObjCSection；MachOSwiftSection、MachOKitExtensions 与
swift-demangling；RuntimeViewer），只给 diff 范围、提案、各仓库的 agent 指令文件与已裁决清单。每条发现按四问核实：能否复现、
基线上有没有、值不值得修、以前修过没有。

上游仓库判为「不修」的条目另记在各自的已裁决清单里（MachOObjCSection 的 `Documentations/Internal/CodeReviewAdjudications.md`
等），这里只列编号与去处，不重抄理由。

**约定**
- ID 为 `IM.<N>`，括号里是审查者交回时的编号。
- 修掉一条时在这里注明处理，条目不删。

## 第一轮

| ID | 仓库 | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|---|
| IM.1（R1-V1） | RuntimeViewer | 0124 的第三条内存测试 `searchBatchReadingCorporaBackMemory` 也改成了固定参照（364.1 MB × 20%），提案只为第二条记了用户决定 | Minor | 是提案与代码的记录不一致；按同目录索引批次算，第三条比值 0.317 > 0.20，不改就必红 | 已修：第 10 步行为清单与决策日志补上（用户不在，主会话按用户对第二条的决定推及）；补跑第三条（Release）→ 退出码 0，结束 72.0 MB ≤ 72.8 MB | — |
| IM.2（R1-V2） | RuntimeViewer | `memberAddresses` 的注释说只读对象自身成员，实际每次都解析整条父类链再取第一个 | Minor | 是注释与行为不一致，结果正确 | 已修：注释写明为什么解析整条链（上游没有只解析类自身的入口） | — |
| IM.3（R1-V3） | RuntimeViewer | 提案索引行与提案摘要仍写「输出逐字节不变」，与已定的「image 模式下读打印时的运行时状态」不符 | Minor | 是文字问题 | 已修：两处都改成「除 image 模式下被 Swift 运行时改写过的类的 ivar 外不变」，并补上闲置会话 | — |
| IM.4（R1-O1） | MachOObjCSection | 按需解析的几条测试在 image 模式下做跨时刻比较；同一进程里并行的别的套件可能恰好初始化运行时定布局的 Swift 类，比较会偶发失败 | Minor | 能：新测试 `RuntimeLaidOutClassTests.sessionKeepsTheSuperclassAsItFirstReadIt` 先经会话解析、再初始化、再比较，写成相等断言时退出码 1 | 已修：这条测试改为钉住「会话里是初始化前那份、现解析的是新的」保留；`ObjCOnDemandResolutionTests`、`ResolutionSessionRenderingTests`、`ObjCMarkedInterfaceTests`、`SuppliedClassIndexingTests` 里的跨时刻比较在 image 模式下只比链上没有 Swift 类的类（`classesReadingAlikeAreMostClasses` 钉住这个过滤器），其余在磁盘 dyld cache 的 Foundation（file 模式）上比 | 改写类的不再只是 Swift 运行时，或过滤器漏掉了会被改写的类 |
| IM.5（R1-O2） | MachOObjCSection | `superclassNames(ofClassNamed:)` 的文档说与 `classInfoChain` 同名同序，读不出 info 的父类上两者不同 | Minor | 读代码核实；没造出损坏的输入 | 已修：只改文档注释，写清两者分开的情形 | — |
| IM.6（R1-O3） | MachOObjCSection | `ObjCEvolutionInterfaceBuilder.addVersion` 两次各自建 module，image 模式下渲染与判定可能不一致，解析结果翻转时 zip 会错位 | Minor | 推测，没找到触发的输入 | 不修，后续项：见 MachOObjCSection 已裁决清单 2026-12-10 第一行 | 同清单 |
| IM.7（R1-O4） | MachOObjCSection | `printExportedDeclarationsOnly` 下没导出的类与 category 先解析整条链再返回空串 | Minor | 读代码核实，只费时 | 不修，后续项：同清单第二行 | 同清单 |
| IM.8（R1-O5） | MachOObjCSection | supplied class 在会话里的键用索引器地址，会话比索引器活得长时地址复用会错命中 | Minor | 推测，没复现 | 不修：同清单第三行 | 同清单 |
| IM.9（R1-S1） | MachOKitExtensions | `SymbolRowOffsetTable` 的 `precondition(rowCount <= Int(UInt32.max))` 与 `SymbolTable` 的 `Int(byteOffsetMask)` 在 `Int` 为 32 位的平台上被折成无条件陷阱（watchOS arm64_32） | Major | 能：新测试 `WordSizeIndependentBoundTests.librarySourcesConvertNoWideUnsignedConstantToInt` 扫描库源码，修前退出码 1、正好列出这两处；另在 Ultra 上为 arm64_32 用 `-O` 编译同样写法，修前函数体只剩 `brk #0x1` | 已修：改成 `rowCount <= UInt32.max` 与 `Int(clamping: byteOffsetMask)`；扫描测试永久保留 | — |
| IM.10（R1-S2） | swift-demangling | 已知问题 N5「不修」的前提「`NodeIndex(rawValue:)` 非 public」被本分支的 `@_spi(Storage)` 公开推翻 | Minor | 是文字问题 | 已修：N5 追记前提更新，结论不变，理由改为 SPI 契约加确定性陷阱 | — |

横向排查（IM.4、IM.9）：MachOObjCSection 本分支改过的测试里另有三处同类，已一并改（见 IM.4）；五个仓库本分支改过的源码里，宽无符号常量转 `Int` 只有 IM.9 那两处。基线里另有一处，不在本分支改过的文件里，记为提案的后续项：RuntimeViewer `RuntimeViewerCore/Sources/RuntimeViewerCore/Search/Corpus/RuntimeInterfaceCorpusSnapshot.swift` 的 `Int(UInt32.max)`。

## 第二轮

复核：第一轮 IM.1–IM.10 全部确认，修了的七条确认修好，三条不修的理由成立。

| ID | 仓库 | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|---|
| IM.11（R2-O1） | MachOObjCSection | `classInfoChain`、`ObjCInterfaceBuilder` 的 DocC、README、命令行指南、实现说明仍承诺「带不带会话输出相同、一轮批量打印内部一致」，image 模式下都不成立 | Minor | 是文字问题；`RuntimeLaidOutClassTests.sessionKeepsTheSuperclassAsItFirstReadIt` 本身就断言两者不同 | 已修：五处改成「文件模式相同；image 模式下会话保留超类的首次读数，类自身每次现读，一轮内部不保证处处一致」 | — |
| IM.12（R2-O2） | MachOObjCSection、RuntimeViewer | 第 1 轮修测试时改名并收窄了几条测试，提案证据与实现说明没跟上 | Minor | 是记录问题 | 已修：提案决策日志记下改名、收窄与 TSan 未重跑的理由；实现说明那句改成现在的比对方式 | — |
| IM.13（R2-O3） | MachOObjCSection | `RuntimeLaidOutClassTests` 假定首次读取前没人枚举过全部 ObjC 类，在 Xcode 里与 XCTest 同进程跑时可能不成立 | Minor | 推测 | 不修：见 MachOObjCSection 已裁决清单 2026-12-10 第四行 | 同清单 |
| IM.14（R2-V1） | RuntimeViewer | `RuntimeObjCIdleResolutionSession` 的释放闭包 `[weak self]` 之后直接 `self?.`，违反根 `AGENTS.md`「Closures & Self Capture」 | Minor | 规则违反，行为无误 | 已修：改成 `guard let self else { return }`；本分支改过的 Swift 文件里没有别的同类写法 | — |
| IM.15（R2-V2） | RuntimeViewer | 提案正文五处（提议方案、两条非目标、用户可见变化、数据兼容）没跟上第 10 步与「打印时状态」 | Minor | 是文字问题 | 已修：五处逐一改准，「导出走一次性会话」这条非目标注明已撤销 | — |
| IM.16（R2-V3） | RuntimeViewer | 提案网页版没有随第 10 步更新 | Minor | 是文档问题 | 收尾时按最终提案重新生成 | — |
| IM.17（R2-V4） | RuntimeViewer、MachOObjCSection | 「共用会话」测试只断言拿到同一个会话，没钉住打印器真的用了它 | Minor | 读代码核实 | 已修：缺口在上游，MachOObjCSection 的 `ResolutionSessionRenderingTests` 新增 `classRenderingsUseTheSession`、`protocolRenderingsUseTheSession`（首次打印后会话里有父类或协议，再打印缓存数不变）与 `categoryRenderingsKeepNothing`（category 按设计不进会话）；变异让类与协议的打印方法传 `nil` → 退出码 1，只有被改的两条红；`ObjCInterfaceBuilder` 的类型文档补上 category 不进会话 | 有人开始缓存 category 时，`categoryRenderingsKeepNothing` 变红，按意图改测试 |
| IM.18（R2-V5） | RuntimeViewer | `printsMatchWithAndWithoutTheIdleSession` 与 `printsMatchWithAndWithoutSession` 在 image 模式下拿 CoreData 的同一对象前后两次打印比较，同类于 IM.4 | False positive | 推测，构造不出：CoreData 的快照在索引时冻结（基线）、打印时读取（第 8 步）与改后连写两次三份逐字节相同，测试进程里没有观察到 CoreData 的类被改写 | 不修 | 这两条以只差 ivar 的方式变红，或 CoreData 加入运行时定布局的 Swift 类时，照 IM.4 的过滤器改 |
| IM.19（R2-S1） | swift-demangling | `AGENTS.md` 与 `NodeStoreArena.md` 讲签发 tag 时没写经 SPI 还原的下标只查越界 | Minor | 是文字问题 | 已修：两处补上 | — |
| IM.20（R2-S2） | MachOKitExtensions | `SymbolTable.storedHeader` 让 `withUnsafeMutablePointerToHeader` 的指针逃出闭包 | Minor | 推测，目前无可观测错误，造不出会变红的测试 | 已修：`storedHeader` 换成只在闭包里给出指针的 `withStoredHeader(_:)`，调用方都只取值；仍不读 `storage.header`（每读一次要做动态独占检查）。MachOKitExtensions 里没有别处把这类指针带出闭包 | — |
| IM.21（R2-S3） | RuntimeViewer | 提案写平铺表存「起点」，实现存结束位置 | Minor | 是文字问题 | 已修：提案三处改成结束位置 | — |
| IM.22（R2-S4） | MachOKitExtensions | 冻结时累积字典与平铺表同时存在，扫描收尾的瞬时峰值多约 3 MB | Minor | 推测 | 不修：见 MachOKitExtensions 已裁决清单 A4 | 同清单 |
| IM.23（R2-S5） | MachOSwiftSection | `ObjCDumpResolutionSessionTests` 的注释写错了提案名 | Minor | 是文字问题 | 已修 | — |

## 第三轮（最后一轮）

复核：第二轮 IM.11–IM.23 中，十二条确认（修好或拒绝成立）；IM.17（R2-V4）在 RuntimeViewer 一侧被判「没修好」：上游测试钉住了打印器会用会话，但 RuntimeViewer 把会话交给打印器的三行接线没有测试——把它们改成传 `nil`，`ObjCIdleResolutionSessionTests` 照样全过。本轮补上（见 IM.36）。第三轮的修复没有第四轮复审。

| ID | 仓库 | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|---|
| IM.24（R3-O1） | MachOObjCSection | `eventHandler` 的 DocC、README 与实现说明仍说「不装事件处理器就不以任何形式保留继承与协议关系」，可本分支的记录带上了父类名、协议名，`superclassNames(ofClassNamed:)` 也公开 | Major | 是文档与代码不符，调用方会误以为不传 handler 就拿不到关系 | 已修：三处改成「事件只经 handler；记录里另留直接关系的名字」 | — |
| IM.25（R3-O2） | MachOObjCSection | `objc-section dump` 逐个打印整个镜像却不建会话，按需解析后变慢 | Major | 读代码核实，耗时未测 | 不修：objc-section 命令行按 0010 整体删除，替代它的 swift-section `objc dump` 已共用会话；见 MachOObjCSection 已裁决清单 | 同清单 |
| IM.26（R3-O3） | MachOObjCSection、RuntimeViewer | 提案写会话缓存「父类与被采纳协议」，实现里类采纳的协议随类就地展开、不经会话 | Major | 读代码核实 | 记为偏离、不改代码：速度验收已满足；提案详细设计、第 10 步行为清单与 MachOObjCSection 术语表改成实际做法 | 批量打印的耗时成为问题时，把采纳协议也接进会话 |
| IM.27（R3-O4） | MachOObjCSection、RuntimeViewer | 文档写「46 处 `compactMap`」，实际 48 处加 2 个 `for` 循环，共 50 个调用点 | Minor | `git diff` 计数核实 | 已修：实现说明与提案决策日志更正 | — |
| IM.28（R3-S1） | MachOSwiftSection | 第 4 步缺了该仓库 `AGENTS.md` 规定的三条读取路径渲染 A/B | Major | 是流程缺口 | 已补跑：84 对全部逐字节相同（结果见提案决策日志） | — |
| IM.29（R3-S2） | swift-demangling | N5 说契约写在 `NodeIndex.rawValue` 的文档里，实际在 `init(rawValue:)` 的 DocC | Minor | 是文字问题 | 已修 | — |
| IM.30（R3-S3） | MachOSwiftSection | 术语表没登记本批新引入的「成员盒子」 | Minor | 是文档缺口 | 已修：新增 member storage box（成员盒子，`MemberStorage`）一条 | — |
| IM.31（R3-V1） | RuntimeViewer | 第 10 步证据仍写第三条内存测试「这次没跑」，与决策日志的补跑记录矛盾 | Major | 是记录问题 | 已修 | — |
| IM.32（R3-V2） | RuntimeViewer | KnownIssues 索引只总结了第一轮 | Minor | 是文档问题 | 已修 | — |
| IM.33（R3-V3） | RuntimeViewer | 改动地图漏了几个测试文件、模块地图与审查记录 | Minor | 是文档问题 | 已修：补六行 | — |
| IM.34（R3-V4） | RuntimeViewer | `SearchBatchMemoryAcceptanceTests` 的套件注释与第一条测试名仍说按同目录第一轮比 | Minor | 是文字问题 | 已修：注释与测试显示名改准 | — |
| IM.35（R3-V5） | RuntimeViewer | 语料条目里一个类的正文与成员来自两次解析，image 模式下两次之间运行时改写了这个类时两者可能对不上，个别成员在 Find 里没有行区间 | Minor | 推测，构造不出；窗口在同一次 `corpusPrint` 调用之内 | 不修：缺行区间的成员有兜底，不会崩；与 IM.6 同类，随「类自身解析两次」的决定一起改 | 观察到语料成员定位不到、且对应类在打印期间被运行时初始化；或给上游打印方法加收解析结果的入口时 |
| IM.36（R2-V4 复核） | RuntimeViewer | 把会话交给打印器的接线没有测试 | Minor | 能：审查者把三处改成 `nil`，原有测试照过 | 已修：`ObjCIdleResolutionSessionTests` 新增 `classPrintsUseTheIdleSession`、`protocolPrintsUseTheIdleSession`、`categoryPrintsKeepNothingInTheIdleSession`（`@testable import ObjCIndexing` 读会话的缓存数）；变异把类与协议两处改成 `nil` → 退出码 1；顺手把两处从未改动的 `weak var` 改成 `weak let` | — |
