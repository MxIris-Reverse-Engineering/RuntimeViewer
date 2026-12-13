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
