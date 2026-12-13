# 2026-12-13 Filter Scope 筛出 C 导入类型的自审

来由：提案 [`c-imported-type-filter`](../Evolutions/draft-c-imported-type-filter.md)
实现完成后，对 `feature/c-imported-type-filter` 相对 `next`（`10a4c363`，提交提案的那个提交）的全部改动做多轮独立审查：
每轮新开一个审查者，只给 diff 范围、提案、agent 指令文件与已裁决清单。每条发现按四问核实：能否复现、`next` 上有没有、
值不值得修、以前修过没有。涉及的代码与文档都是这条分支新写或新改的，所以「`next` 上有没有」一律是没有；
C 导入类型的扩展并入类型节点来自「index C-imported Swift types under one fixed configuration」那次修复（2026-10-01），
此前没有针对这些问题的修复。

**约定**
- ID 为 `CT.<N>`。
- 修掉一条时在这里注明处理，条目不删。

## 第一轮

结论 issues：没有严重级，3 条一般级（都是文档没跟上代码），3 条建议。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| CT.1 | `SwiftObjectTreeWalkthrough.md` 与 `Glossary.md` 还写着 C 导入类型的扩展「并入」类型节点、`UnsafePointer` 挂在 `__C.AudioChannelLayout` 下 | Minor | 能：读两份文档原文，与拆分后的列表对不上 | 已修：走读文档第 3–7 节写明 C 导入类型的例外与例子的新样子，术语表改「并入」并加「C 导入类型」 | — |
| CT.2 | 提案步骤 2 的行为清单写了不存在的测试 `typesNestedInAnOwnExtensionAreListedUnderTheExtensionEntry` | Minor | 能：`rg` 只在提案里命中 | 已修：改成实际守这条行为的 `SwiftIndexConfigurationTests.typesNestedInAnExtensionOfACImportedTypeAreListed` | — |
| CT.3 | 提案网页版停在批准时的稿子：状态、旧函数名 `typeEntryConformanceDefinitions`、没有按描述符取种类、没有证据 | Minor | 能：读网页版 | 已修：按当前提案重新生成网页版 | — |
| CT.4 | C 导入类型若既有本镜像写的 Swift 遵循、又有 Objective-C 类别采纳的协议，`objcCategoryConformances(filedUnder:)` 会在类型节点与新的遵循节点里各印一次 | Minor | 构造不出，**疑似误报**：Objective-C 类别只能挂在类上，C 结构体与枚举没有；CF 类型在 Objective-C runtime 里没有同名的类（`CFStringRef` 的对象是 `__NSCFString`，按那个名字归档） | 不修 | 出现以 `__C.` CF 类型名为键的 Objective-C 类别遵循时 |
| CT.5 | `makeRuntimeObject(for:isChild:unspecializedTypeName:)` 对同一个类型调两次 `isCImported(_:)`，每次都沿父级链读一遍描述符 | Suggestion | 能，结果正确，只多读一遍 | 已修：在函数里算一次 | — |
| CT.6 | 没有 CF 类型的用例：它的遵循节点种类按描述符取（名字是 `CFStringRef` 这个 typedef 的） | Suggestion | 能：测试里没有 `.class` 的种类断言 | 已修：测试包让 `CFString` 遵循夹具协议，加 `coreFoundationTypeAndItsConformanceEntry` | — |

## 第二轮

第一部分结论 issues：没有严重级，3 条一般级、3 条建议。复核：CT.1、CT.2、CT.3、CT.5 确认修好；CT.4 的拒绝成立；CT.6 的 CF 部分修好，嵌套 C 类型那部分没加夹具（`.childType` 与 `.rootType` 走同一个函数），审查者认可；CT.1 的修复里有一句话证据不足，单列为 CT.13。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| CT.7 | `RuntimeObjectTests.flagKeepsItsShippedBit` 的位值表没有新标志；模块地图要求加标志时手写进这张表 | Minor | 能：表停在 `(.isNotExported, 512)` | 已修：加 `(.isCImported, 1024)` | — |
| CT.8 | 模块地图 `ModuleMaps/RuntimeViewerCore/RuntimeViewerCore.md` 还写「10 个标志」「下一个位置是 10」 | Minor | 能：按地图加标志的人会选位 10，与 `isCImported` 撞位 | 已修：改成 11；横向搜过模块地图，没有别处写死标志数或属性行数 | — |
| CT.9 | 提案步骤 2 的证据停在补 CF 用例之前（14 tests），修复后的运行没有记录 | Minor | 能：读提案 | 已修：证据与「实测结果」补上修复后的两次运行 | — |
| CT.10 | 提案说打印、成员地址、列表从同一对函数取数据，可类型条目的成员地址仍只从类型定义收集 | Suggestion | 能读出说法比实现宽；成员地址的行为与 `next` 上所有类型相同，不是本分支引入 | 已修（措辞）：写清一致性条目三处同源、类型条目的成员地址照旧 | 有人要类型条目列出合成一致性里的成员地址时 |
| CT.11 | 拼写测试的共享夹具要求一致性条目也在，缺了会让只看类型条目的用例一起失败；「同一份接口里声明与扩展拼写一致」不再被覆盖 | Suggestion | 能读代码看出 | 已修：夹具只取对象列表，每条用例自己 `#require` 条目；新增 `swiftSpellingIsUniformWithinOneInterface`、`cSpellingIsUniformWithinOneInterface`，在 `__C.AGAttribute` 的一份接口里核对声明与合成一致性 | — |
| CT.12 | 「用户可见变化」写扩展条目的种类与 `__C.X` 一致，可描述符不在本镜像的 C 枚举（AppKit 的 `__C.NSBezelStyle`），扩展照旧按名字列成 Struct Extension | Suggestion | 推测（按代码路径与走读文档；没逐个实测）。这是 `next` 上就有的行为 | 已修（措辞）：提案、网页版与走读文档写明这种情况；纠正它要跨镜像找描述符，记入后续项 | 跨镜像找描述符变得容易时 |
| CT.13 | 走读文档第 5 节新写「中间两项实际上不再有来源」，可别的模块的类型（libswiftObservation 的 `Swift.Optional`）登记在本镜像类型表里时，扩展仍并入 | Suggestion | 推测（缺一个这类类型带嵌套类型扩展的实例），但说法本身无据 | 已修：改成只说 C 导入类型的扩展单独列出，别的模块的类型照旧适用 | — |

## 第三轮

第一部分结论 issues：没有严重级，1 条一般级、2 条建议。复核：CT.7–CT.13 全部确认修好。这是最后一轮：CT.15 修了但没有再复审，CT.16 的不修理由也没有经审查者复核。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| CT.14 | CLI 的 `interface` / `members` 与 MCP 的同类工具按名字找对象、只取第一个匹配（`RuntimeObject.find(named:in:)`、`MCPBridgeServer.findObject(named:in:)`），拆出来的扩展与一致性条目和类型条目同名，排在它后面，于是镜像给 C 导入类型写的扩展按名字拿不到了；提案原先写的「CLI 不用改」不成立 | Major | 能：读代码可见，`allObjects()` 里类型条目排在扩展条目前；对 SwiftUI 的 `__C.NSControlSize` 取接口，拆分前有 `init?(_: ControlSize)`，拆分后没有。同名的 Extension 与 Conformance 条目只能拿到第一个，这在 `next` 上对别的模块的类型就有，本分支把它扩大到 C 导入类型 | 已修（用户选定做法，提案步骤 3）：CLI 的 `interface` / `members` 与 MCP 的 `typeInterface` / `memberAddresses` 在第一个匹配之外，补上同一 `name` 的 Swift 扩展与一致性条目；Objective-C 类与同名协议不拼。回归测试 `EndToEndTests.interfaceOfACImportedTypeIncludesTheImagesOwnExtension`、`membersOfACImportedTypeIncludeTheImagesOwnExtension`、`MCPSameNamedEntriesTests` 修前失败、修后通过，`interfaceOfNSObjectLeavesTheProtocolOut` 守住不拼的规则。修在最后一轮之后，**没有经审查者复审** | — |
| CT.15 | 提案索引行的摘要仍写「结构体与枚举」，没有 Core Foundation 类型 | Suggestion | 能：读索引 | 已修 | — |
| CT.16 | 模块地图 `ModuleMaps/RuntimeViewerCore/RuntimeViewerCore.md` 里 `RuntimeSwiftSection.swift` 的行数（2,578）与 `:475`、`:1916`、`:1960` 等行号已过期（文件现为 2,671 行） | Suggestion | 能：`wc -l` | **不修**：地图开头写明所有 `file:line` 与数字都对照「核对基准」`be8e9fd5`、之后批量对账；零星改几处会让基准说明失真。标志数（CT.8）是例外，过期会让人撞位 | 地图下次对账时 |
