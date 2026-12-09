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
