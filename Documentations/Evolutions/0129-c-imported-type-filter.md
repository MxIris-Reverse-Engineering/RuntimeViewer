# 0129 - Filter Scope 筛出 C 导入类型

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-13
- **最后更新**: 2026-12-14
- **所属愿景**: 无
- **关联提案**: [0049 Filter Scope 补齐 RuntimeObject 的全部属性](0049-scope-filter-all-object-properties.md)、[0085 Filter Scope 按 Engine 与 Image 记住](0085-filter-scope-memory.md)
- **实现分支 / PR**: `feature/c-imported-type-filter`，从 `next` 切出，已合进 `next`；worktree 在 `.worktrees/RuntimeViewer-CImportedTypeFilter`，等检查点 C1 验收后再删
- **配套文档**: 用户手册 [Browsing Images and Objects](../Wiki/Browsing-Images-and-Objects.md)（Filter Scope 一节）；实现说明 [`SwiftObjectTreeWalkthrough.md`](../SwiftObjectTreeWalkthrough.md)（第 3 节「C 导入类型例外」）；术语表「C 导入类型」
- **网页版**: 同目录同名的 `.html`

## 摘要

Swift 列表里的 `__C.X` 条目，也就是从 C / Objective-C 头文件导入、镜像只是用到的结构体、枚举与 Core Foundation 类型，可以在 Filter Scope 里用新的一行 **Imported from C** 一键排除或只看。镜像给这些 C 类型写的扩展与一致性不再折叠进 `__C.X` 条目，而是像给别的模块的类型写的扩展一样，另列 Extension / Conformance 条目。所以排除 C 导入类型之后，镜像自己写的代码一行不少。

## 动机

- **列表被别人的类型淹没。** 在 SwiftUI 的 Swift 列表里，`__C.AGAttribute`、`__C.CGPoint`、`__C.NSAccessibilityRole` 这样的条目成片出现（用户截图里 Swift Struct 一组的后半段几乎全是它们），而它们没有一个是 SwiftUI 定义的。用户想只看镜像自己定义的东西，现在只能靠名字过滤 `!__C.` 绕开，而且绕不干净（见下一条）。
- **按「来源镜像」筛做不到。** 元数据里根本没有记录这些类型来自哪个镜像或哪个模块（见前期调研）。能可靠判定的只有「它是从 C 导入的」。
- **今天整条隐藏会连镜像自己的代码一起藏掉。** 镜像给 C 类型写的扩展与一致性折叠在 `__C.X` 条目里（`RuntimeSwiftSection.allObjects()` 只给「类型不在本镜像」的扩展列条目，`printedDefinitions(for:)` 把其余的打印进类型条目）。SwiftUI 的 `NSControlSize.init?(_: ControlSize)`、`NSUnderlineStyle.init(_: Text.LineStyle)`、`CGVector.init(_:in:by:)`、`CGPoint: PressableEventValue` 都在这种条目里。用 `swift-section interface` 离线读系统 dyld shared cache 里的 SwiftUI：`__C` 类型上共有 330 段扩展，其中 195 段是 `@retroactive Swift.*` 一致性（多为编译器合成的），53 段是只加成员的扩展，6 段是对 SwiftUI 自己协议的一致性。这些数字里也算进了 Objective-C 类上的扩展，那些扩展本来就单独成条目，只用来说明规模。

## 前期调研

- **元数据不记来源。** 某个模块只要用到一个 C 类型的元数据，编译器就把这个类型的描述符往该模块里放一份副本，运行时再按名字去重。描述符的父级是 Clang importer 的伪模块 `__C`（编译器为 `NS_ERROR_ENUM` 之类合成的类型在 `__C_Synthesized`）。附带的 `TypeImportInfo` 只有 ABI 名字、符号命名空间和关联实体名，没有 Clang 模块、头文件或镜像（MachOSwiftSection `SymbolicDemangler.swift:989` 读的就是这三项）。
- **判定「是 C 导入的」已有现成 API。** MachOSwiftSection 的 `ContextDescriptorProtocol.isCImportedContextDescriptor(in:)`（`Sources/ABI/MachOSwiftSection/Models/ContextDescriptor/ContextDescriptorProtocol.swift:52`）沿父级链走到模块，比较名字是不是 `__C` / `__C_Synthesized`。`SwiftDeclarationIndexer` 的 `showCImportedTypes` 也用它（`SwiftDeclarationIndexer.swift:500`）。
- **类型索引只能部分反查来源，被否。** swift-type-indexing 的 `TypeDatabase.moduleName(forTypeName:)`（`Sources/TypeIndexing/TypeDatabase.swift:249`）依次查 API notes、SDK 模块接口，再查依赖镜像的 Objective-C 元数据（类型编码里出现的结构体名，先登记的镜像算数）和 CF 的 `GetTypeID` 导出。公开 SDK 类型查得到（`CGPoint` → CoreGraphics），`AGAttribute`、`AXCoreTraits` 这类私有框架的类型只能靠「先登记者算数」去猜。它还只在开了类型索引的 macOS 进程里有，而且要等索引建完。
- **编译器合成的一致性有标记。** Swift 的 `NormalProtocolConformance::isSynthesizedNonUnique()`（`/Volumes/SwiftProjects/swift-project/swift/lib/AST/ProtocolConformance.cpp:415`）在一致性的声明上下文属于 ClangModule 文件单元时返回 true，也就是只在 ClangImporter 合成时为真，镜像自己写的一致性一定是 false。它写进描述符的 `ProtocolConformanceFlags.isSynthesizedNonUnique`（MachOSwiftSection `ProtocolConformanceFlags.swift:37`），能从 `ExtensionDefinition.protocolConformanceDescriptor`（`ExtensionDefinition.swift:33`）读到。
- **类型扩展里的成员是镜像自己的。** ClangImporter 合成的成员（逐成员初始化器、`rawValue` 等）在类型的上下文里 mangle，归到类型定义；另一个模块给类型写的扩展在扩展上下文（`E`）里 mangle，归到 `typeExtensionDefinitions`。步骤 2 的验收在 SwiftUI 上核对过：`__C.AGAttribute` 拆分后既没有扩展条目，也没有一致性条目。
- **导入的 `NS_ENUM` 按 struct 的后缀 mangle。** SwiftUI 的 `__C.NSControlSize` 描述符是枚举的，mangled 名却是 `So13NSControlSizeV`（`V` 是 struct 的后缀）。扩展条目的种类原本由扩展名算出（`runtimeObjectKindOfSwiftExtension`），于是它的扩展会被列成 Struct Extension，挨着它扩展的那个 Enum。以前这类扩展折叠在类型条目里，看不到这个问题；拆出来以后，种类改按描述符取。
- **CF 类型也在 `__C` 里。** SwiftUI 带标志的 96 个类型里有 12 个是类：`CFStringRef`、`CGColorRef`、`AGGraphRef` 这类 Core Foundation 类型，Clang importer 把它们导入成类，描述符同样在 `__C`。它们同样是 C 导入类型，标志照打。
- **现状代码。** `RuntimeSwiftSection.allObjects()`（`RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/Swift/RuntimeSwiftSection.swift:285`）列类型扩展与一致性扩展时都要求 `indexer.allTypeDefinitions[typeName] == nil`，所以在本镜像里有描述符的 C 类型，它的扩展都被折叠了。`makeRuntimeObject(for:isChild:unspecializedTypeName:)`（`:376`）把这些扩展里声明的嵌套类型与协议收作类型条目的子项。`printedDefinitions(for:)`（`:865`）的 `.rootType` / `.childType` 把类型扩展与全部一致性打印进类型条目。这种折叠是「index C-imported Swift types under one fixed configuration」那次修复引入的：在那之前 C 类型不进索引，扩展单独列条目。`SwiftIndexConfigurationTests.typesNestedInAnExtensionOfACImportedTypeAreListed` 守着「嵌套类型不能从侧栏消失」。
- **顺带的缺口。** 成员地址（Inspector）对 `.rootType` 只从类型定义收集（`:1188`），所以折叠进来的镜像自有扩展，它们的成员地址今天拿不到。
- **Filter Scope 的机制。** `RuntimeObject.Properties.Flag` 的位置是线上格式（`RuntimeObject.swift:21`），新标志要取下一个位置 10。`RuntimeObjectScope.Property.rows(filtering:)` 对 `Flag` 穷举，没有对应行就编译不过。弹窗只显示镜像里有对象带着的属性行（`SidebarRuntimeObjectScopeViewController.swift:217`）。记住的 scope 存 `Property` 的 raw value，按宽松方式解码，不认识的条目丢掉，不影响其余条目。
- **测试夹具。** `/usr/lib/swift/libswiftCoreAudio.dylib` 小而稳定：`__C.AudioChannelLayout` 有它自己的扩展，里面嵌套了 `UnsafePointer` / `UnsafeMutablePointer`（既有测试就用它）；`__C.AudioChannelFlags` 只有 `Equatable` / `RawRepresentable`，是选项集导入时合成的；`__C.AudioObjectPropertyAddress` 的 `Hashable` / `Equatable` 是 overlay 自己写的（步骤 2 实测，不带 `isSynthesizedNonUnique`）。系统里找不到被小 overlay 自己扩展过的导入枚举，枚举的种类用测试包自己做夹具：测试包给 Foundation 的 `ComparisonResult`（`NSComparisonResult`）加一个扩展和一个一致性，并让 `CFString` 遵循同一个协议，覆盖 CF 类型。
- **派生数据不用迁移。** Find 语料存的是 `RuntimeObject`，但存储按产出代码所在镜像的 `LC_UUID` 分目录（`Documentations/DerivedData.md`），新构建从不读旧语料。
- **iOS 一族没有 Filter Scope 界面。** `RuntimeObjectScope` 只在 AppCore 与 macOS 的弹窗里用到。

## 提议方案

**一个新标志。** `RuntimeObject.Properties` 加 `isCImported`（位 10），只打在描述符所在模块是 `__C` 或 `__C_Synthesized` 的 Swift 类型条目上：导入的结构体与枚举，以及 Clang importer 导入成类的 Core Foundation 类型；根类型、嵌套类型，以及跳转与关系结果按 mangled 名物化出来的同一类型都打。判定只看元数据，不碰类型索引，所以每个引擎、每个平台、每个进程的结果都一样。扩展条目和一致性条目一律不打。

**C 导入类型上镜像自己的东西另列条目。** 对本镜像里有描述符的 C 导入类型：

- `typeExtensionDefinitions` 里以它为键的扩展，照给别的模块的类型写扩展那样，列成 Extension 条目。扩展里声明的嵌套类型与协议成为这个扩展条目的子项，不再挂在类型条目下。
- `conformanceExtensionDefinitions` 里以它为键的一致性按 `isSynthesizedNonUnique` 分成两份。编译器合成的留在类型条目里打印；镜像自己写的列成 Conformance 条目，一份都没有就不列。
- 类型条目只打印导入的声明与合成的一致性。
- 一致性条目的列表、打印与成员地址都读 `listedConformanceDefinitions(for:)`，三处不会各算各的；类型条目的打印读 `typeEntryExtensionDefinitions(of:)`，它的成员地址照旧只从类型定义收集（与 `next` 上所有类型相同）。
- 这些扩展条目与一致性条目的种类按类型的描述符取，不按扩展名：导入的 `NS_ENUM` 按 struct 的后缀 mangle，按名字会把枚举的扩展列成 Struct Extension。描述符不在本镜像的 C 类型没有描述符可取，种类照旧按名字算。

本镜像定义的类型（非 C 导入），以及别的模块的类型，处理方式都不变。

**Filter Scope 加一行。** `RuntimeObjectScope.Property` 加 `cImported`，标题 **Imported from C**。tooltip 说明它选的是从 C 与 Objective-C 头文件导入的 Swift 类型（结构体、枚举与 Core Foundation 类型），镜像给它们写的扩展另列条目、不算在内。Any / Only / Exclude 的语义和其他行相同。镜像里没有 C 导入类型时这一行不出现。

**旧版对端。** 早于本提案的引擎从不设这个标志，列表照旧折叠，于是这一行不出现。旧版 App 读到新引擎的列表时，不认识的标志位不参与任何判断，多出来的扩展条目照常显示。

### 非目标

- **按来源镜像或来源模块筛**：元数据里没有；类型索引只覆盖公开 SDK、要等索引建完，私有框架只能猜。所以一个 C 框架自带 Swift 部分时（例如 AttributeGraph），它自己头文件里的 `__C.AG…` 类型同样算 C 导入类型，Exclude 也会把它们藏掉；它给这些类型写的 Swift 扩展与一致性照样留着。
- **Objective-C 列表里 C 组的 Struct / Union**：那些是从类型编码里收集的名字，同样只是引用。但那是另一份列表、另一种来源，这次的问题出在 Swift 列表。
- **iOS 与 visionOS 的 Filter Scope**：iOS 一族还没有 Filter Scope 界面。拆分出来的条目在那边照样显示。
- **CLI 与 MCP 按属性过滤**：两者现在都不暴露属性标志，这次不给它们加参数。
- **改 `__C.X` 的显示名**（例如显示 Swift 名或来源模块）：和筛选无关，另说。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Objects/RuntimeObject.swift` · `RuntimeObject.Properties` | 修改 | `Flag` 加 `isCImported = 10`，加静态 `isCImported` 与文档注释 | 新标志，位置是线上格式 | 1 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/Swift/RuntimeSwiftSection.swift` · `isCImported(_:)`（两个重载） | 新增 | 按 `TypeDefinition` 或 `TypeName` 判定是否 C 导入，读失败按否 | 标志、拆分、打印共用一处判定 | 1 |
| 同上 · `makeRuntimeObject(for:isChild:unspecializedTypeName:)`、`makeRuntimeObject(forMangledTypeName:)` | 修改 | C 导入类型的属性加 `.isCImported` | 侧栏条目与跳转目标带同样的标志 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Sidebar/RuntimeObject/RuntimeObjectScope.swift` · `Property` | 修改 | 加 `case cImported`；`rows(filtering:)` 加 `.isCImported: [.cImported]` | 穷举 switch 要求每个标志有行 | 1 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Sidebar/RuntimeObject/SidebarRuntimeObjectScopeViewController.swift` · `scopePopoverTitle` / `scopePopoverToolTip` | 修改 | 标题 `Imported from C` 与 tooltip | 弹窗的行文字 | 1 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/RuntimeObjectScopeTests.swift` | 修改 | 行与标志的映射表加一行；Only / Exclude 用例 | 守住映射 | 1 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/CImportedTypeEntryTests.swift` | 新增 | 引擎级测试，读 `libswiftCoreAudio`：标志与拆分；读测试包自己：导入枚举与 CF 类型的扩展、一致性条目的种类（夹具 `CImportedTypeConformanceFixture`，给 `ComparisonResult` 的扩展与一致性、给 `CFString` 的一致性） | 行为清单 | 1, 2 |
| `Documentations/Wiki/Browsing-Images-and-Objects.md` | 修改 | Filter Scope 表加一行；补一句 C 类型上镜像自己的扩展单独列出 | 用户手册与功能同批 | 1, 2 |
| `Documentations/SwiftObjectTreeWalkthrough.md`、`Documentations/Glossary.md` | 修改 | 走读文档第 3–7 节写明 C 导入类型的例外与例子的新样子；术语表改「并入」、加「C 导入类型」 | 两份文档原来写着 C 类型的扩展并入类型节点 | 2 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/Swift/RuntimeSwiftSection.swift` · `typeEntryExtensionDefinitions(of:)`、`listedConformanceDefinitions(for:)`、`isSynthesizedByClangImporter(_:)` | 新增 | 类型条目打印哪些扩展、一致性条目列哪些一致性：C 导入类型按 `isSynthesizedNonUnique` 分；非 C 类型照旧 | 打印、成员地址、列表共用 | 2 |
| 同上 · `extensionEntryKind(of:)`、`conformanceEntryKind(of:)`、`extendedTypeKind(of:)` | 新增 | 本镜像有描述符的类型，其扩展与一致性条目的种类取自描述符；其余照旧按扩展名 | 导入的 `NS_ENUM` 按 struct 的后缀 mangle | 2 |
| 同上 · `allObjects()` | 修改 | C 导入类型的类型扩展照常列条目；一致性条目只在有自有一致性时列，只带自有的；两种条目的种类用上一行 | 拆分 | 2 |
| 同上 · `makeRuntimeObject(for:isChild:unspecializedTypeName:)` | 修改 | C 导入类型不再把扩展里的嵌套类型与协议收作子项 | 子项跟着扩展条目走 | 2 |
| 同上 · `printedDefinitions(for:)` 的 `.rootType`、`.childType`、`.conformance` | 修改 | C 导入类型条目只打印类型与合成一致性；一致性条目只打印自有的 | 拆分 | 2 |
| 同上 · 成员地址的 `.conformance` 分支 | 修改 | 与打印取同一份一致性 | 两处一致 | 2 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/SwiftIndexConfigurationTests.swift` · `typesNestedInAnExtensionOfACImportedTypeAreListed` | 修改 | 嵌套类型改在 `AudioChannelLayout` 的扩展条目下找；文档注释改写 | 嵌套类型换了父项，仍不能从侧栏消失 | 2 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/CImportedTypeNameSpellingEngineTests.swift` · `swiftSpellingIsUniform`、`cSpellingIsUniform`，新增 `swiftSpellingIsUniformWithinOneInterface`、`cSpellingIsUniformWithinOneInterface` | 修改 | 声明与成员的拼写看 `__C.AGWeakAttribute` 的类型条目，扩展的拼写看 AttributeGraph 给它的一致性条目；共享夹具只取对象列表，每条用例自己找条目；新增两条在 `__C.AGAttribute` 一份接口里核对声明与合成一致性的拼写 | AttributeGraph 自己写的一致性不再印在类型条目里，「同一份接口里拼写一致」改由带合成一致性的类型条目守住 | 2 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/RuntimeObjectTests.swift` · `flagKeepsItsShippedBit` | 修改 | 位值表加 `(.isCImported, 1024)` | 位置是线上格式，模块地图要求新标志手写进这张表 | 1 |
| `Documentations/ModuleMaps/RuntimeViewerCore/RuntimeViewerCore.md` | 修改 | 标志数 10 → 11，下一个位置 10 → 11 | 按地图加下一个标志的人不会撞位 | 1 |
| `RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/Execution/ImageResolver.swift` · `RuntimeObject.entries(sharingNameWith:in:)` | 新增 | 第一个匹配，加上同一 `name` 的 Swift 扩展与一致性条目 | 拆分后同名条目不止一条 | 3 |
| `RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/Execution/CommandExecutor.swift` · `interface`、`memberAddresses`、`findTypeEntries` | 修改 | 两个命令对全部同名条目作答：接口按列表顺序拼接，成员合并；其余命令照旧取第一个 | 同上 | 3 |
| `RuntimeViewerMCP/Sources/RuntimeViewerMCPBridge/MCPBridgeServer.swift` · `typeInterface`、`memberAddresses`、`objectEntries(named:in:)` | 修改 / 新增 | 同 CLI；工具说明写明 | 同上 | 3 |
| `RuntimeViewerCommandLine/Tests/RuntimeViewerCommandLineTests/EndToEndTests.swift`、`RuntimeViewerMCP/Tests/RuntimeViewerMCPBridgeTests/MCPSameNamedEntriesTests.swift` | 修改 / 新增 | 步骤 3 的行为用例 | 复现 CT.14 并守住 | 3 |
| `AgentPlugins/runtime-viewer/skills/runtime-viewer-cli/SKILL.md`、两份 `plugin.json` | 修改 | 写明同名条目的规则；版本 1.6.0 → 1.7.0 | `interface` / `members` 的输出变了，插件只在版本变时更新 | 3 |
| `Documentations/Guides/CommandLineInterface.md`、`Documentations/Wiki/Command-Line-Interface.md` | 修改 | 同上 | 文档与功能同批 | 3 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记本提案 | 索引 | 0 |

## 架构图

列表与打印的变化，以 SwiftUI 里一个被它扩展过的 C 类型为例：

```text
Swift objects of SwiftUI for __C.NSControlSize

before
  Swift Enum                __C.NSControlSize
    prints: enum NSControlSize {}                                  imported
            extension NSControlSize: @retroactive Equatable / …    synthesized by ClangImporter
            extension NSControlSize { init?(_: ControlSize) }      SwiftUI's own

after
~ Swift Enum                __C.NSControlSize      properties: + isCImported
    prints: enum NSControlSize {}
            extension NSControlSize: @retroactive Equatable / …
+ Swift Enum Extension      __C.NSControlSize      (never isCImported; kind from the descriptor)
    prints: extension NSControlSize { init?(_: ControlSize) }
+ Swift Struct Conformance  __C.CGPoint            (own conformances only, e.g. PressableEventValue)
```

数据流：

```text
RuntimeViewerCore — RuntimeSwiftSection
  allObjects()
    indexer.rootTypeDefinitions ──> makeRuntimeObject(for: TypeDefinition)
                                      + isCImported(typeDefinition) ──> properties ∪ .isCImported
                                      ~ extension children only when !isCImported
    indexer.typeExtensionDefinitions
      ~ listed when type not in image  OR  type isCImported          ──> Extension entries
                                                                          kind: + extensionEntryKind(of:)
    indexer.conformanceExtensionDefinitions
      ~ listedConformanceDefinitions(for:)                            ──> Conformance entries
          type not in image        → all                                  kind: + conformanceEntryKind(of:)
          type isCImported         → !isSynthesizedNonUnique only (entry dropped when empty)
          type defined in image    → not listed (unchanged)
    + extendedTypeKind(of:): the descriptor's kind when the image lists the type, else the name's
  printedDefinitions(for:)
    ~ .rootType / .childType  → type + typeEntryExtensionDefinitions(of:)
    ~ .conformance            → listedConformanceDefinitions(for:)
  memberAddresses
    ~ .conformance            → listedConformanceDefinitions(for:)

RuntimeViewerAppCore
  RuntimeObject.Properties.Flag.isCImported ──> RuntimeObjectScope.Property.rows(filtering:) ──> + .cImported
RuntimeViewerUsingAppKit
  SidebarRuntimeObjectScopeViewController   ~ "Imported from C" title + tooltip
```

## 界面原型图

Filter Scope 弹窗的 Properties 一节多一行，其余不变：

```text
┌─ SidebarRuntimeObjectScopeViewController (popover) ─────────────────────┐
│ titleLabel "Filter Scope"                              [ resetButton ]  │
│ ─────────────────────────────────────────────────────────────────────── │
│ kindHeaderLabel "Kind"                                                  │
│ [✓] C   [✓] C++   [✓] Objective-C   [✓] Swift          (unchanged)     │
│ ───────────────────── propertySeparator ─────────────────────────────── │
│ propertyHeaderLabel "Properties"                                        │
│ PropertyRow   Generic               [ Any | Only | Exclude ]            │
│ …                                                                       │
│ PropertyRow   Not Exported          [ Any | Only | Exclude ]            │
│+PropertyRow   Imported from C       [ Any | Only | Exclude ]            │
└─────────────────────────────────────────────────────────────────────────┘
```

```text
  SidebarRuntimeObjectScopeViewController : BaseViewController<SidebarRuntimeObjectScopeViewModel<SidebarRuntimeObjectRoute>>
    contentStack : VStackView
      headerRow : HStackView
        titleLabel : Label                "Filter Scope"
        resetButton : NSButton            input: reset
      kindStack : VStackView
        kindHeaderLabel : Label           "Kind"
        KindGroupRow                      one per RuntimeObjectScope.KindGroup (unchanged)
      propertySeparator : HorizontalSeparatorView
      propertyStack : VStackView          one PropertyRow per RuntimeObjectScope.Property.allCases
        propertyHeaderLabel : Label       "Properties"
        PropertyRow : NSView              × 9 existing rows
+       PropertyRow : NSView              property: .cImported; hidden when no object carries .isCImported
+         titleLabel : Label              "Imported from C", tooltip: scopePopoverToolTip
+         segmented : NSSegmentedControl  Any / Only / Exclude → stateChangedRelay → input setPropertyState
```

## 详细设计

新标志：

```swift
public enum Flag: Int, CaseIterable, Sendable {
    // … cases 0 through 9 unchanged
    case isNotExported = 9
    case isCImported = 10
}

/// Marks a Swift type whose descriptor sits in the Clang importer's `__C` or
/// `__C_Synthesized` module: a struct or enum imported from a C or Objective-C
/// header, or a class it makes of a Core Foundation type (`CFStringRef`),
/// which the image carries a copy of only because it uses the type's metadata.
/// … The image's own extensions and conformances of such a type are listed as
/// extension and conformance entries of their own, which never carry it.
public static let isCImported = Self(.isCImported)
```

`RuntimeSwiftSection` 里的判定与分流（都是 `private`）：

```swift
private func isCImported(_ typeDefinition: TypeDefinition) -> Bool {
    (try? typeDefinition.typeContextDescriptorWrapper.contextDescriptor
        .isCImportedContextDescriptor(in: machO.context)) ?? false
}

private func isCImported(_ typeName: SwiftDeclaration.TypeName) -> Bool {
    indexer.allTypeDefinitions[typeName].map(isCImported) ?? false
}

/// The extensions a type's entry prints after the type: every extension and
/// conformance of a type this image declares, only the conformances the Clang
/// importer synthesized of a C-imported type.
private func typeEntryExtensionDefinitions(of typeName: SwiftDeclaration.TypeName) -> [ExtensionDefinition] {
    let conformanceDefinitions = indexer.conformanceExtensionDefinitions[typeName.extensionName] ?? []
    guard !isCImported(typeName) else {
        return conformanceDefinitions.filter(Self.isSynthesizedByClangImporter)
    }
    return (indexer.typeExtensionDefinitions[typeName.extensionName] ?? []) + conformanceDefinitions
}

/// The conformances a conformance entry lists and prints: every one of a type
/// outside this image, only the image's own of a C-imported type, none of a
/// type this image declares.
private func listedConformanceDefinitions(for extensionName: SwiftDeclaration.ExtensionName) -> [ExtensionDefinition] {
    guard let typeName = extensionName.typeName else { return [] }
    let definitions = indexer.conformanceExtensionDefinitions[extensionName] ?? []
    if indexer.allTypeDefinitions[typeName] == nil { return definitions }
    guard isCImported(typeName) else { return [] }
    return definitions.filter { !Self.isSynthesizedByClangImporter($0) }
}

/// The kinds of the extension and conformance entries: the extended type's
/// own kind when this image carries its descriptor, the name's otherwise.
private func extensionEntryKind(of extensionName: SwiftDeclaration.ExtensionName) -> RuntimeObjectKind {
    extendedTypeKind(of: extensionName).map { .swift(.extension($0)) } ?? extensionName.runtimeObjectKindOfSwiftExtension
}

private func conformanceEntryKind(of extensionName: SwiftDeclaration.ExtensionName) -> RuntimeObjectKind {
    extendedTypeKind(of: extensionName).map { .swift(.conformance($0)) } ?? extensionName.runtimeObjectKindOfSwiftConformance
}

private func extendedTypeKind(of extensionName: SwiftDeclaration.ExtensionName) -> RuntimeObjectKind.Swift.Kind? {
    guard let typeName = extensionName.typeName,
          let typeDefinition = indexer.allTypeDefinitions[typeName],
          case .swift(.type(let typeKind)) = typeDefinition.typeName.runtimeObjectKind
    else { return nil }
    return typeKind
}

private static func isSynthesizedByClangImporter(_ definition: ExtensionDefinition) -> Bool {
    definition.protocolConformanceDescriptor?.layout.flags.isSynthesizedNonUnique ?? false
}
```

`allObjects()` 的两处过滤改成：

```swift
let typeExtensionName = try indexer.typeExtensionDefinitions
    .filter { $0.key.typeName.map { indexer.allTypeDefinitions[$0] == nil || isCImported($0) } ?? false }
    .map { try makeRuntimeObject(for: $0.value, extensionName: $0.key, kind: extensionEntryKind(of: $0.key), definitionName: .typeExtension($0.key)) }
let conformanceExtensionName = try indexer.conformanceExtensionDefinitions.keys
    .map { extensionName in (extensionName, listedConformanceDefinitions(for: extensionName)) }
    .filter { !$0.1.isEmpty }
    .map { try makeRuntimeObject(for: $0.1, extensionName: $0.0, kind: conformanceEntryKind(of: $0.0), definitionName: .conformance($0.0)) }
```

`objcCategoryConformanceName` 的过滤不动：Objective-C 类别上的一致性只挂在类上，C 结构体与枚举没有。`makeRuntimeObject(for:isChild:unspecializedTypeName:)` 里取扩展子项的那一行改成 `typeDefinition.isSpecialized || isCImported(typeDefinition) ? [] : …`。`.rootType` / `.childType` 的打印改成 `[.type(definition)] + typeEntryExtensionDefinitions(of:)`（再加原有的 Objective-C 类别一致性），`.conformance` 的打印与成员地址都改读 `listedConformanceDefinitions(for:)`。

Filter Scope：

```swift
public enum Property: String, Hashable, CaseIterable, Sendable {
    // … existing cases unchanged
    case notExported
    case cImported
}

// rows(filtering:)
case .isCImported: return [.cImported]

// SidebarRuntimeObjectScopeViewController
case .cImported: return "Imported from C"
case .cImported:
    return "Swift types imported from C and Objective-C headers: structs, enums and Core Foundation types; the image's own extensions and conformances of them are listed separately and are not included"
```

## 影响

### 用户可见变化

- Filter Scope 的 Properties 一节多一行 **Imported from C**。只在镜像里有 C 导入类型时出现，默认 Any。
- Swift 列表：对镜像扩展过的 C 类型，`__C.X` 旁边多出一条同名的 Extension 条目和 / 或 Conformance 条目，种类与 `__C.X` 一致（枚举的扩展是 Enum Extension）。镜像扩展了、却没带描述符的 C 类型（列表里本来就没有 `__C.X`，例如 AppKit 的 `__C.NSBezelStyle`），扩展条目照旧按名字取种类，导入的枚举仍是 Struct Extension。`__C.X` 的内容页不再包含镜像自己的扩展。原来挂在 `__C.X` 下、在镜像自己的扩展里声明的嵌套类型，改挂在扩展条目下。以前到 `__C.X` 里找 SwiftUI 扩展的用户，改到同名的扩展条目里找。
- 导出、Find、MCP、CLI 用的是同一份对象列表，也跟着变：`__C.X` 的条目不再含镜像自己的扩展，这些扩展随扩展条目一起导出、搜到、列出。CLI 与 MCP 按名字取接口与成员时，先取第一个匹配，再补上同一 `name` 的 Swift 扩展与一致性条目（步骤 3），所以 `interface __C.AudioChannelLayout` 照旧印出镜像给它写的扩展；顺带，别的模块的类型「扩展条目与一致性条目同名、只能拿到第一条」的老问题也好了。输出的数据结构不变；agent 插件的 skill 写明这条规则，版本升到 1.7.0。
- Inspector 能显示这些扩展的成员地址了（以前拿不到）。
- iOS 与 visionOS 的列表同样拆分，没有 Filter Scope。

### 可发现性

- 这一行和其他属性行在同一个弹窗里，只在用得上的镜像里出现，tooltip 说明范围，Wiki 的 Filter Scope 表加一行。
- 默认 Any（什么都不隐藏），因为没有理由替用户藏东西。

### 数据与配置兼容

- 记住的 scope 新增 raw value `cImported`。旧版读到它只丢这一条（既有的宽松解码）。
- 书签、历史和标签指向 `__C.X` 的照常打开（身份是镜像、mangled 名、种类，没变）。嵌套类型的身份也没变，只是在侧栏里换了父项。
- 派生数据里的语料按产出代码的 `LC_UUID` 分目录，新构建自然重建，不用迁移。
- 线上格式：多一个标志位，新旧两边互相忽略不认识的部分，见提议方案「旧版对端」。

## 落地步骤

1. **C 导入类型带上标志，Filter Scope 出现新行**（已完成） —— 改动地图步骤为 1 的各行
   - 依赖：无
   - 行为：
     - `cImportedStructCarriesTheFlag`（`__C.AudioChannelLayout` 带 `isCImported`）
     - `typeDeclaredByTheImageDoesNotCarryTheFlag`（`ManagedAudioChannelLayout` 不带）
     - `typeNestedInTheImagesExtensionDoesNotCarryTheFlag`（`AudioChannelLayout.UnsafePointer` / `UnsafeMutablePointer` 不带，虽然名字以 `__C.` 开头）
     - `jumpTargetOfACImportedTypeCarriesTheFlag`（`makeRuntimeObject(forMangledTypeName:)`）
     - `cImportedKeepsTheImagesOwnEntries`，以及按标志逐行生成的 Only / Exclude 用例
   - 验收：`queued-build swift test` 跑 `CImportedTypeEntryTests` 与 `RuntimeObjectScopeTests` → 退出码 0、新用例全部通过；App target 编译通过。
   - 证据（Ultra，本地依赖模式）：Core `swift test --filter 'CImportedTypeEntryTests|SwiftIndexConfigurationTests'` → exit 0，7 tests in 2 suites passed；Packages `swift test --filter 'RuntimeObjectScopeTests|RuntimeObjectScopeMemoryTests|SidebarRuntimeObjectScopeMemoryTests'` → exit 0，51 tests in 4 suites passed；`xcodebuild build -workspace RuntimeViewer-Local.xcworkspace -scheme 'RuntimeViewer macOS' -configuration Debug … CODE_SIGNING_ALLOWED=NO` → exit 0，BUILD SUCCEEDED
2. **镜像自己的扩展与一致性另列条目**（已完成） —— 改动地图步骤为 2 的各行
   - 依赖：步骤 1
   - 行为：
     - `ownExtensionOfACImportedTypeIsListedAsAnExtensionEntry`（`AudioChannelLayout` 的扩展条目存在且不带标志）
     - `extensionAndConformanceEntriesNeverCarryTheFlag`（拆分前 `libswiftCoreAudio` 没有这样的条目可查，所以放在这一步）
     - `SwiftIndexConfigurationTests.typesNestedInAnExtensionOfACImportedTypeAreListed`（`UnsafePointer` / `UnsafeMutablePointer` 挂在扩展条目下）
     - `cImportedTypeEntryDoesNotPrintTheImagesOwnExtensions`
     - `synthesizedConformancesStayInTheTypeEntry`（`__C.AudioChannelFlags`，且不出现它的 Conformance 条目）
     - `ownConformanceOfACImportedTypeIsListedAsAConformanceEntry`（`__C.AudioObjectPropertyAddress: Hashable`，overlay 自己写的）
     - `entriesOfAnImportedEnumHaveTheEnumsKind`（测试包给 `ComparisonResult` 的扩展与一致性列成 Enum Extension / Enum Conformance）
     - `coreFoundationTypeAndItsConformanceEntry`（`__C.CFStringRef` 带标志，测试包给它的一致性列成 Class Conformance）
     - `memberAddressesOfAnOwnExtensionAreReported`
   - 验收：`queued-build swift test` 跑 `CImportedTypeEntryTests` 与 `SwiftIndexConfigurationTests` → 退出码 0。再用一个不提交的临时探针测试，在本地引擎里读 SwiftUI：`__C.NSControlSize` 的接口里没有 `init?(_: SwiftUI.ControlSize)`，同名扩展条目里有；`__C.AGAttribute` 没有扩展条目，也没有一致性条目。
   - 证据（Ultra，本地依赖模式）：Core `swift test --filter 'CImportedTypeEntryTests|SwiftIndexConfigurationTests'` → exit 0，14 tests in 2 suites passed（实现前 5 个行为用例失败；撤掉按描述符取种类时 `entriesOfAnImportedEnumHaveTheEnumsKind` 失败）；补上 CF 用例后同一组再加 4 个相关套件 → exit 0，39 tests in 7 suites passed。SwiftUI 探针：5204 个对象、96 个带标志；`Swift Enum __C.NSControlSize` 只剩声明与合成的 `Equatable` / `RawRepresentable`，`Swift Enum Extension __C.NSControlSize` 里是 `init?(_: SwiftUI.ControlSize)`；`__C.AGAttribute` 只有类型条目；`__C.CGPoint` 多一条只含 `PressableEventValue` 的一致性条目

3. **CLI 与 MCP 按名字取接口、成员时带上同名的扩展与一致性条目**（已完成） —— 改动地图步骤为 3 的各行
   - 依赖：步骤 2
   - 行为：
     - `interfaceOfACImportedTypeIncludesTheImagesOwnExtension`（CLI：`interface __C.AudioChannelLayout` 印出 `sizeInBytes`）
     - `membersOfACImportedTypeIncludeTheImagesOwnExtension`（CLI：`members … --member sizeInBytes` 不为空）
     - `interfaceOfNSObjectLeavesTheProtocolOut`（CLI：Objective-C 类与同名协议不拼在一起）
     - `typeInterfaceIncludesTheImagesOwnExtension`、`memberAddressesIncludeTheImagesOwnExtension`（MCP 的两个工具同上）
   - 验收：`queued-build swift test` 跑 CLI 的 `EndToEndTests` 与 MCP 的 `MCPSameNamedEntriesTests` → 退出码 0；实现前新用例失败。
   - 证据（Ultra，本地依赖模式）：实现前 CLI 2 条、MCP 2 条新用例失败（接口里没有 `sizeInBytes`、成员为空）。实现后 CLI `--filter 'EndToEndTests|ResolutionTests|ReviewFindingRegressionTests|CrossReferenceCommandTests'` → exit 0，46 tests in 4 suites passed；MCP 全量 → exit 0，104 tests in 16 suites passed

C1. **检查点：在真实镜像里排除 C 导入类型** —— 依赖：步骤 1、2
   - 验收：要你看：用这次的 Debug 构建打开 SwiftUI，Filter Scope 里把 **Imported from C** 设成 Exclude，列表里不再有 `__C.` 开头的 Struct / Enum，`NSControlSize` 的扩展条目还在；设成 Only，只剩 `__C.` 条目。
   - 证据：落地时还没看，待用户验收

## 实测结果

都在 Ultra 上、用本地依赖模式（`USING_LOCAL_DEPENDENCIES=1`）跑，跑时另有别的会话的测试把负载压到 50 上下。

- **RuntimeViewerCore 全量**：`swift test` 退出码 1，红的是交叉引用准备 2 条、`cancelBatchStopsPendingItemsAndEmitsCancelledEvent`、请求取消计时、语料存储一条（都在项目记录的满载才红之列），以及本改动造成的 `CImportedTypeNameSpellingEngineTests` 2 条。拼写测试改写后，这几组单独重跑全过（18 + 90 条）。
- **RuntimeViewerAppCoreTests 全量**：1193 条里红 3 条（书签等列表、Call Hierarchy、语料构建持有活动），都是项目记录的既有红灯；单独重跑 37 条全过。
- **App**：`RuntimeViewer-Local.xcworkspace` 的 `RuntimeViewer macOS`（Debug，`CODE_SIGNING_ALLOWED=NO`）BUILD SUCCEEDED，改动的文件没有警告。
- **自审修复后**：第 1 轮后 Core `--filter 'CImportedTypeEntryTests|SwiftIndexConfigurationTests|CImportedTypeNameSpellingEngineTests|CrossImageSwiftJumpTests|RuntimeSwiftPrivateDeclarationsTests|SwiftExportedDeclarationsTests'` 退出码 0、39 tests in 7 suites passed；第 2 轮后 `--filter 'CImportedTypeNameSpellingEngineTests|RuntimeObjectTests'` 退出码 0、50 tests in 3 suites passed（含新的两条拼写用例与 11 个位值）。
- **SwiftUI 实测**（不提交的探针）：5204 个对象、96 个带 `isCImported`（其中 12 个是 CF 类），拆分与种类见步骤 2 的证据。
- **CLI 与 MCP**（步骤 3）：CLI 的端到端、解析、自审回归与交叉引用命令四组 46 条全过；MCP 包全量 104 条全过。
- **没做的验证**：`RuntimeViewerAppUITests` 全量没跑：它会开窗口、抢焦点，而这台正是用户在用的机器，本改动也不碰 AppUI。CLI 包的其余测试组（宿主生命周期、接管、生成等）没跑：步骤 3 只改了 `interface` 与成员地址两条命令。检查点 C1 要你在界面上看。

## 后续项

- **Objective-C 列表 C 组的结构体与联合体**：同样只是引用，要不要给它们类似的筛选，等有需要再说。
- **在 `__C.X` 条目上提示类型索引查到的来源模块**：只作提示、不作筛选依据。它依赖索引，私有框架查不到，这次不做。
- **描述符不在本镜像的导入枚举，扩展条目的种类**：没有描述符可取，按名字仍是 Struct Extension；要纠正得跨镜像找描述符，这次不做。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-13 | Created as Draft | 用户在 SwiftUI 的 Swift 列表里想只看镜像自己定义的类型，`__C.X` 条目太多 |
| 2026-12-13 | 不按来源镜像筛 | 元数据不记来源；类型索引只覆盖公开 SDK、要等索引建完，私有框架只能猜。改为只判定「是否 C 导入」 |
| 2026-12-13 | 镜像自己的扩展与一致性另列条目 | 用户选定。否了「整条隐藏」：会连 SwiftUI 自己的扩展一起藏掉。也否了「带自有扩展的条目不打标」：Only 时会漏掉这些条目 |
| 2026-12-13 | 可选工序：用了带验收，没用独立方案对比、做小实验 | 合成一致性的判定已在 Swift 编译器源码里查实，没有剩下会改变步骤的技术未知 |
| 2026-12-13 | Accepted | 用户批准，开始实现；在当前会话里逐步实现，不交给 subagent |
| 2026-12-13 | In Progress；包测试用本地依赖模式 | 功能分支从本地 `next` 切出，那里已合进注解反汇编功能，它依赖 MachOSwiftSection 还没发版的 `AnnotatedTextStyle`，照锁文件编不过；包测试改用 `USING_LOCAL_DEPENDENCIES=1`，App 用 `RuntimeViewer-Local.xcworkspace` |
| 2026-12-13 | 扩展与一致性条目的种类按描述符取 | SwiftUI 实测：导入的 `NS_ENUM` 按 struct 的后缀 mangle（`So13NSControlSizeV`），按名字会把它的扩展列成 Struct Extension；本镜像有描述符时改取描述符的种类，其余条目照旧 |
| 2026-12-13 | 标志也覆盖 Core Foundation 类型 | SwiftUI 实测带标志的有 12 个类（`CFStringRef`、`CGColorRef` 等），它们同样是 `__C` 里的导入类型；文档、tooltip 与 Wiki 由「结构体与枚举」改为把它们也写进去 |
| 2026-12-13 | 类型条目的打印用 `typeEntryExtensionDefinitions(of:)` | 提案原写只分一致性的 `typeEntryConformanceDefinitions(of:)`；类型条目打印的扩展与一致性在一个函数里决定，更不容易各算各的 |
| 2026-12-13 | `extensionAndConformanceEntriesNeverCarryTheFlag` 挪到步骤 2 | 拆分之后它才有 C 类型的扩展条目可查 |
| 2026-12-13 | 自审第 1 轮 | 补同步走读文档与术语表；行为清单的测试名改成实际的；判定只算一次；补 CF 类型的用例；Objective-C 类别一致性可能印两次一条构造不出，记为疑似误报（`Documentations/KnownIssues/2026-12-13-c-imported-type-filter-review-findings.md`） |
| 2026-12-13 | 自审第 2 轮 | 位值表补新标志、模块地图改计数；证据补上修复后的运行；方案与「用户可见变化」写清成员地址与描述符不在本镜像时的种类；拼写测试的夹具按用例取条目，并补「同一份接口里拼写一致」两条；走读文档第 5 节改掉一句无据的话 |
| 2026-12-13 | CLI 与 MCP 带上同名的扩展与一致性条目（步骤 3） | 用户选定（自审 CT.14）：按名字取接口与成员时，第一个匹配之外再补上同一 `name` 的 Swift 扩展与一致性条目。只补 Swift 扩展与一致性，不把 Objective-C 类与同名协议拼在一起；否了「记为后续项」与「加按种类选择的参数」 |
| 2026-12-13 | 实现完成，待用户看过后收尾 | 文档判断：用户手册的 Filter Scope 一节、走读文档与术语表都已同批更新，不另写指南；新术语「C 导入类型」已进术语表。检查点 C1 等用户；CT.14 已按用户选定的做法在步骤 3 修掉，CLI 指南、Wiki 与插件 skill 同批更新 |
| 2026-12-13 | 自审第 3 轮 | 提案索引行补上 CF 类型；模块地图的行号按它的核对基准批量对账，不零星改。CLI 与 MCP 按名字拿不到镜像给 C 类型写的扩展（CT.14），修它要改两处按名查找、插件 skill 与版本，超出范围，停下来问用户 |
| 2026-12-13 | 改写 `CImportedTypeNameSpellingEngineTests` 的两条拼写用例 | 它们在 `__C.AGWeakAttribute` 的类型条目里找扩展；拆分后 AttributeGraph 自己写的一致性在一致性条目里，测试改为分两个条目核对拼写，本意（声明、成员、扩展拼写一致）不变 |
| 2026-12-14 | Implemented，编号 0129 | 两次合并已随 `next` 推送。检查点 C1 还没验收：功能分支与 worktree 先留着，有问题在那里修。文档判断同 2026-12-13「实现完成」一行：不另写指南，新术语已进术语表 |
