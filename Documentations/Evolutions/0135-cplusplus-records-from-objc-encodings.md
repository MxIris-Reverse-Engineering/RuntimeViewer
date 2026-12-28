# 0135 - ObjC 类型编码里的 C++ 类型并入 C++ 分组

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-17
- **最后更新**: 2026-12-18
- **所属愿景**: 无
- **关联提案**: [0103 C++ 对象](0103-cplusplus-objects.md)（C++ 分区与「只有列 C++ 对象的请求才拿到 C++」的边界）；[0112 C++ 类模板分组](0112-cplusplus-class-template-groups.md)（模板实例按模板名分组的规则）；[0107 导出 C++ 对象](0107-cplusplus-export.md)；[0133 ObjC 结构体借字段名](0133-objc-struct-field-names-from-shared-cache.md)（数据成员照用它的借名规则）。MachOObjCSection 一侧的改动也由本提案维护，落地时在它的提案索引加一行 cross-repository
- **实现分支 / PR**: RuntimeViewer 与 MachOObjCSection 各一条 `feature/cplusplus-records-from-objc-encodings`，都从 `next` 切出；两条都已合进各自的 `next`
- **配套文档**: 使用指南 [Reading Interfaces](../Wiki/Reading-Interfaces.md)、[Exporting Interfaces](../Wiki/Exporting-Interfaces.md)；实现说明 [RuntimeViewerCore 模块地图](../ModuleMaps/RuntimeViewerCore/RuntimeViewerCore.md) 的 C++ 分区一节与 `RuntimeViewerCore/Sources/AGENTS.md` 的认领规则；自审记录 [2026-12-17-cplusplus-records-review-findings](../KnownIssues/2026-12-17-cplusplus-records-review-findings.md)；MachOObjCSection 一侧见它的 `Documentations/Guides/ObjCSectionCommandLine.md` 与 `Documentations/Internal/ObjCRenderingAndIndexingImplementation.md`
- **网页版**: 同目录同名的 `.html`

## 摘要

侧栏的 C Struct 与 C Union 里混着 C++ 类型：AppSupportUI 的 `_NUIGridArrangement`、`vector<CALayer *, std::allocator<CALayer *>>`，WebKit 几乎全部。它们来自 Objective-C 实例变量、属性与方法的类型编码，编码不分 C 与 C++。改为在列 C++ 对象的地方（侧栏、路径栏、起始页、勾选 C++ 的导出），把编码看得出是 C++、或与本镜像某个 C++ 类同名的结构体移出 C 分组：有同名 C++ 类就并进去，类的页面多一段数据成员；没有就单独列为 C++ 类，模板实例按模板名分组。Find、Open Quickly、MCP 与命令行照旧。

## 动机

- **同一个类型拆成两条，各缺一半。** macOS 27.2 上 AppSupportUI 的侧栏，C Struct 里有 `_NUIGridArrangement`（有字段，没有成员函数），C++ Class 里又有一条 `_NUIGridArrangement`（有虚表和成员函数，没有字段）。读者要两边对照才拼得出这个类。`_NUIBoxArrangement`、`_NUIFlowArrangement`、`nui_size_cache` 也是这样。
- **「C Struct」这个标签常常是错的，在 C++ 写的框架里几乎全错。** 用与 RuntimeViewer 同一套索引的 `swift-section objc dump` 统计（见前期调研）：AppSupportUI 14 个结构体里 7 个光看编码就是 C++；WebKit 430 个结构体与联合体里，401 个名字带模板参数，另有 16 个字段里有模板类型。WebKit 的 C 分组实际上是一张 WTF 与 libc++ 容器的清单。
- **模板实例在 C 分组里各占一行。** 同一个模板的几十个实例散着排，看不出它们属于同一个模板；而 C++ 分组已经有按模板名分组的规则（0112）。

## 前期调研

- **现状代码怎么走的**
  - MachOObjCSection 的 `ObjCInterfaceIndexer.prepare()` 用 `setObjCType`（`Sources/ObjCIndexing/ObjCInterfaceIndexer.swift:316`）记录实例变量、方法返回值与参数、属性类型的最外层结构体和联合体。同一个 tag 保留有名字的字段最多的那份，全是位域的不记，不递归进字段与指针。记录存在私有的 `CStructOrUnion`（:90）里，经 `structNames` / `unionNames`（:968）与 `containsStruct(named:)`（:978）对外。
  - 打印：`CStructOrUnion.semanticString`（:121）输出 `struct <tag> {`、字段的 `MemberList(level: 1)`、`}`。没名字的字段先按 0133 借名（`namingFields`）。嵌套的有名记录内联展开，除非本镜像单独列了它（`Sources/ObjCInterface/ObjCInterfaceBuilder.swift:115` 的 `isExpandHandler`）。
  - 字段类型的语义标记（`Sources/ObjCDeclarationRendering/ObjCDump+SemanticString.swift:593`、:640–780、:832）：ObjC 类是 `.type(.class, .name)`，协议是 `.type(.protocol, .name)`，结构体 tag 是 `.type(.struct, .name)`，联合体 tag 与 C 类型替换（`int32_t`）是 `.type(.other, .name)`。
  - RuntimeViewer 把每条记录列成 `.c(.struct)` / `.c(.union)`（`RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/RuntimeObjCSection.swift:116`）。`RuntimeEngine._objects(in:includesCPlusPlusObjects:includesCPlusPlusClassTemplates:)`（`Engine/RuntimeEngine.swift:883`）与带进度的版本（:1614）只在请求要求时附上 C++ 分区的对象。
  - 要 C++ 对象的请求方：侧栏（`SidebarRuntimeObjectListViewModel.swift:186`、:208）、路径栏（`EditorJumpBarItemStore.swift:316`）、镜像页（`ContentImageViewModel.swift:58`）、起始页最近对象（`ContentPlaceholderViewModel.swift:176`）、导出（`ExportingProgressViewModel.swift:76`、`BatchExportingProgressViewModel.swift:270`，计数在 `ExportingConfigurationViewModel.swift:72`）。不要的：Find 语料（`Search/RuntimeEngine+Search.swift:392`，直接读 ObjC 与 Swift 分区）、Open Quickly（`OpenQuicklyCatalog.swift:81`）、词云、后台索引、MCP、命令行、shared cache 转发。iOS 共用这些 AppCore 的 ViewModel。
  - C++ 分区（`Sections/CPlusPlus/RuntimeCPlusPlusSection.swift:50`）在 `init` 里由 `CPlusPlusObjectTreeBuilder` 用符号作用域与 RTTI 类一次建好对象树，之后不再变。类对象的 `displayName` 是名字的最后一段；同一作用域里一个模板的实例归到以模板名命名的 `.classTemplate` 节点下，同层已有同名对象就不建节点（`CPlusPlusObjectTreeBuilder.swift:205`）。分区在三种时候建：列 C++ 对象时、打印 C++ 对象时，以及经基类查找替别的镜像建（`RuntimeCPlusPlusSectionFactory.section(definingClassWithMangledTypeName:)`）。最后一种情况下，那个镜像可能没有 ObjC 分区。
  - `CPlusPlusInterfacePrinter.interface(of: ClassDeclaration)`（:162）依次打印：注释头、`class <名字> : 基类 {`、虚表、构造与析构、成员函数、变量、嵌套类型，没有数据成员。它只用 `.type(.class, …)` 与 `.type(.other, …)` 两种类型标记，从不用 `.struct` 或 `.protocol`。
  - 点链接：`ContentInterface.linkTargetKind`（`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Content/ContentInterface.swift:209`）按页面语言解释标记。
    - C/ObjC 页面：`.class`、`.protocol`、`.struct`、`.other` 分别指 ObjC 类、ObjC 协议、C 结构体、C 联合体。
    - C++ 页面：`.class` 指 `.cPlusPlus(.class)`，`.other` 指 `.cPlusPlus(.namespace)`，其余不成链接。
    - App 拿引擎**返回**的对象（`interface.object`）继续打开，它决定标签页、历史和侧栏选中哪一行；侧栏按镜像、名字、种类认行（`ContentTextViewModel.swift:664–695`、`DocumentState.swift:553`、`RuntimeObjectKey.swift:15`）。
    - 引擎答不出（返回 nil）时，显示「?」提示。
  - `RuntimeEngine._interface(for:)`（:907）：
    - `.c` 与 `.objc`：用本镜像已有的 ObjC 分区打印；`.c` 不跨镜像。
    - `.cPlusPlus`：先用本镜像的 C++ 分区，再找导出该基类 typeinfo 的镜像；C++ 分区不认识的名字得到 nil。
  - `SemanticType.TypeKind` 只有 `enum`、`struct`、`class`、`protocol`、`other` 五种（swift-semantic-string `Sources/Semantic/SemanticType.swift:2`），一个标记说不出它是 ObjC 类还是 C++ 类。
  - 导出：按 `includesCPlusPlusObjects` 列对象，每个对象经 `interface(for:)` 打印（`RuntimeEngine+Export.swift:23–66`）。`.c` 写进 `ObjCHeaders/<名字>.h`，`.cPlusPlus` 写进 `CPlusPlusHeaders/<名字>.hpp`，名字里的 `::` 换成 `__`（`RuntimeObject+Export.swift:30–70`）。
- **clang 怎么编码 C++ 记录**（`llvm-project/clang/lib/AST/ASTContext.cpp`，本机 `/Volumes/SwiftProjects/swift-project`）
  - :10047–10060：tag 只是记录自己的标识符，不带外层命名空间或类。类模板特化在后面接上模板参数，按 clang 的打印策略输出：参数里的命名空间保留，libc++ 的内联命名空间 `__1` 不打印，例如 `std::allocator<CALayer *>`。
  - :10316–10328：有虚函数的类在带字段名的编码（实例变量）里，第一个字段是 `"_vptr$<tag>"^^?`。
  - :10356–10363：非虚基类的字段被逐个摊进派生类，不套一层嵌套记录。所以一个从容器派生的类，编码看起来就是那个容器的三个指针。`nui_size_cache` 正是这样，推测它派生自 libc++ 的 `vector`。
- **验证过什么**
  - 在 macOS 27.2（26B123）上执行 `swift-section objc dump --uses-system-dyld-shared-cache -n <镜像> -s structs,unions`，统计如下：

    | 镜像 | 记录 | 名字带模板参数 | 里面有模板类型 | 两者都不是 |
    |---|---|---|---|---|
    | AppSupportUI | 14 | 4（`map<…>` ×3、`vector<CALayer *, …>`） | 3（`_NUIBoxArrangement`、`_NUIFlowArrangement`、`_NUIGridArrangement`） | 7 |
    | AppKit | 35 | 5 | 0 | 30 |
    | QuartzCore | 28 | 3 | 1（`ModeSet` 里有 `vector<CA::WindowServer::Display::Mode, …>`） | 24 |
    | WebKit | 430 | 401 | 16 | 13 |

  - AppSupportUI「两者都不是」的 7 个是 `CGPoint`、`CGRect`、`CGSize`、`NSEdgeInsets`、`NUIDirectionalEdgeInsets`、`_NSRange` 和 `nui_size_cache`。最后一个在侧栏的 C++ Class 里有同名条目，只能靠同名匹配认出来。
  - WebKit 剩下的 13 个里，`WallTime`、`Seconds`、`IntPoint`、`FloatPoint` 等推测是 WTF、WebCore 的类。它们定义在别的镜像，同镜像的同名匹配认不出（见非目标）。QuartzCore 的 `Mutex`、`SpinLock` 推测是 `CA::Mutex` 一类，编码同样看不出。
  - `_vptr$` 字段在这四个镜像的导出里一次也没出现：按值持有多态 C++ 对象的实例变量很少。这条规则照 clang 的源码保留，测试里用手造的类型验证。
  - AppSupportUI 里用到这些类型的实例变量，例如 `NUIContainerGridView._arrangement`（`struct _NUIGridArrangement`）、`NUIContainerStackView._customSpacings`（`struct map<NSView *, double, …>`）、`NUISizeCache._sizeCache`（`struct nui_size_cache`）。
  - 同一份导出里还看到一个解码错误：`vector<_NUIFlowRowContainer *, …>` 打印成 `__end_ * * __begin_;`。推测是类型编码里 `@"类名"` 和字段名的歧义，与本提案无关（见非目标）。

## 提议方案

**判定一条记录是 C++ 的两种依据。**

1. **编码本身**（MachOObjCSection 判定，任何时候都能用）。下面任何一种出现在记录自身或它里面任何一层（字段、数组元素、指针指向的类型、嵌套记录），就是 C++：
   - 记录的 tag 带模板参数；
   - 里面某个记录的 tag 带模板参数；
   - 有名为 `_vptr$…` 的字段。

   C 没有模板，写不出带模板参数的 tag；`_vptr$…` 是 clang 自己合成的名字，C 代码不会这样起名。判定为否只说明编码看不出来，不说明它是 C。
2. **与本镜像的 C++ 类同名**（RuntimeViewer 判定，只在引擎同时有这个镜像的 ObjC 分区与 C++ 分区时）。记录的 tag 与 C++ 分区里恰好一个类的最后一段名字相同，就是 C++。比较前两边都去掉空白和 libc++ 的内联命名空间 `__1::`：编码写 `std::allocator<CALayer *>`，符号写 `std::__1::allocator<CALayer*>`，规范化后一样。

**判定之后放到哪。**

- **只匹配上一个同名 C++ 类**：不管编码怎么说，都并进那个类，不新增对象。
- **没有同名类，但编码说是 C++**：在 C++ 对象树顶层单独列为一个 C++ 类，名字照编码写。带模板参数的照 0112 归到以模板名命名的类模板节点下；同层已有同名对象就不建节点。不认识类模板节点的请求方，照旧收到展开后的列表。
- **同名类不止一个**：编码说是 C++ 的就单独列出，否则留在 C 分组。不猜它是哪一个。
- **都不是**：留在 C 分组。

**列表。** 只改带 `includesCPlusPlusObjects` 的请求：并进去的和单独列出的记录，都不再出现在 C Struct / C Union 里。其余请求方照旧在 C 分组里列出全部记录：Find 语料、Open Quickly、词云、后台索引、MCP、命令行，以及不勾 C++ 的导出。

**C++ 类的页面。**

- **数据成员**：在虚表之前加一段，注释标题是 `// Data members (from Objective-C type encodings)`。内容就是今天 C 结构体页面花括号里的那些行：借来的字段名（0133）、C 类型替换、嵌套记录的展开规则都一样。
- **单独列出的记录**：页面依次是镜像名一行、来历说明一行，然后是 `class <tag> {`、数据成员、`};`。联合体写 `union`。结构体照 C++ 分区一贯的写法写 `class`，因为编码和修饰名都分不出 `struct` 与 `class`。
- **其余部分**：页面其余部分不变。

**C++ 分区怎么拿到这些记录（认领）。**

- **何时认领**：引擎第一次同时握有某个镜像的 ObjC 分区与 C++ 分区时，把 ObjC 分区的记录交给 C++ 分区一次。C++ 分区据此算出哪些记录并进哪个类，并把单独列出的记录加进对象树。
- **三处入口**：列 C++ 对象、打印 C++ 对象、解析指向 C 结构体或联合体的链接，这三处都先确保认领过。
- **缺 ObjC 分区时**：经基类查找替别的镜像建的 C++ 分区，那个镜像可能还没有 ObjC 分区。列表、层级与关系查询这时不认领，等那个镜像被列出时再认领，从不为认领新建 ObjC 分区，否则等于给用户没打开的镜像建索引。
- **打印 C++ 页面时例外**：这个镜像的 ObjC 分区不在就先建，再认领、取数据成员，与 ObjC 跨镜像链接建定义镜像的分区一样——这是用户打开的页面。App 的接口缓存只在数据变化时清空，所以第一次打印出来的就必须是最终的样子（0133 让结构体打印先等借名也是这个道理）。

**跳转。**

- **C++ 页面里只有 ObjC 渲染会用的两种标记**：`.type(.struct)` 链到 C 结构体，`.type(.protocol)` 链到 ObjC 协议。C++ 打印器自己从不用这两种，所以不会认错。
- **两边都用的 `.type(.class)` 与 `.type(.other)`**：链接仍按 C++ 类、C++ 命名空间生成。引擎找不到这个 C++ 对象时（本镜像没有、定义基类的镜像也没有），改按这个标记在 ObjC 页面里的意思去找：
  - `.class` 找 ObjC 类：先找本镜像，允许跨镜像时再找定义它的镜像；
  - `.other` 找本镜像的 C 联合体。

  这样，数据成员里的 `NSView`，以及 C++ 成员函数参数里出现的 ObjC 类都能点。
- **App 对 C 结构体或联合体的请求**，下面两种情况改答 C++ 对象的页面。只有请求带上 `answersClaimedRecordsWithCPlusPlusClasses` 时才这样答：App 只在解析内容区里的链接时带上；按 C 对象打开的（Open Quickly、书签、Find、词云、起始页的最近对象）照旧拿 C 页面，与它们自己的列表一致；导出、MCP、命令行也不带。
  - 本镜像的 C++ 分区认领了这条记录：答认领它的那个 C++ 对象；
  - 本镜像的 ObjC 分区没有这条记录，而 C++ 分区恰好有一个同名类：答那个类。例如数据成员里的 `struct _NUIGridArrangementCell *`，编码里只有指针、没有定义。

  App 拿返回的对象打开，所以标签页、历史和侧栏选中都落在 C++ 那一条上。带标志的请求先建好这个镜像的 C++ 分区再认领（ObjC 分区已在，它正是打印这条 C 记录的分区），所以不论这个镜像的 C++ 对象列没列过，答案都一样；不带标志的请求不建 C++ 分区。

**对端。** 合并在提供引擎的进程里做，线上的对象种类不变；`InterfaceCommand` 多一个可选字段 `answersClaimedRecordsWithCPlusPlusClasses`，照 `resolvesReferencesAcrossImages` 的写法，缺省为 `nil`。较早版本的注入 payload 不认识这个字段，照旧回答，App 就显示旧的样子。

### 非目标

- **跨镜像的同名匹配**（WebKit 里 WTF、WebCore 的 `Seconds`、`IntPoint`）：要为别的镜像建 C++ 分区，等于给用户没打开的镜像建索引。
- **把数据成员改写成 C++ 源码的样子**（`std::vector<CGRect> viewFrames;`）：编码不记命名空间和 typedef，改写只能靠猜。
- **让 Find、Open Quickly、MCP、命令行、词云、后台索引看到 C++ 对象**：这是 0103 定下的边界，要另立提案。
- **按 libc++ 字段名（`__begin_`）之类的启发式判定**：C 也能这样起名，不算证据。
- **修正类型编码里 `@"类名"` 与字段名的歧义**：这是另一个 bug，单独处理。
- **让 `swift-section objc dump` 标出 C++ 记录**：命令行导出的格式不在本提案范围内。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| MachOObjCSection `Sources/ObjCIndexing/ObjCType+CPlusPlusRecord.swift` · `ObjCType.namesCPlusPlusRecord`（internal） | 新增 | 递归判断一个类型里有没有带模板参数的 tag 或 `_vptr$` 字段 | 判定依据 1 | 1 |
| MachOObjCSection `Sources/ObjCIndexing/ObjCInterfaceIndexer.swift` · `ObjCInterfaceIndexer` | 修改 | `prepare()` 末尾记下 C++ 记录的名字；新增 `isCPlusPlusStruct(named:)`、`isCPlusPlusUnion(named:)` | 宿主按名字问 | 1 |
| 同上 · `ObjCInterfaceIndexer`、私有 `CStructOrUnion` | 修改 | 新增 `structMembersSemanticString(forName:context:fieldNameIndex:)`、`unionMembersSemanticString(…)`；`CStructOrUnion` 把花括号之间的部分抽成 `membersSemanticString`，`semanticString` 改为调用它 | 数据成员与 C 定义逐行一致 | 2 |
| MachOObjCSection `Sources/ObjCInterface/ObjCInterfaceBuilder.swift` · `ObjCInterfaceBuilder` | 修改 | 新增 `structMembers(named:options:cTypeReplacements:ivarOffsetCommentBuilder:)`、`unionMembers(…)` | 宿主打印数据成员，带借名 | 2 |
| MachOObjCSection `Tests/ObjCIndexingTests/CPlusPlusRecordTests.swift` | 新增 | 三条依据的手造类型，本机 AppSupportUI 的名单 | 步骤 1 的行为 | 1 |
| MachOObjCSection `Tests/ObjCInterfaceTests/RecordMembersRenderingTests.swift` | 新增 | 成员段与完整定义的一致性、借名、联合体、未知名字 | 步骤 2 的行为 | 2 |
| MachOObjCSection `Documentations/Guides/ObjCSectionCommandLine.md` | 修改 | 「库调用方」一节加 C++ 记录判定与只打印成员 | 文档同批 | 2 |
| MachOObjCSection `Documentations/Internal/ObjCRenderingAndIndexingImplementation.md` | 修改 | 判定规则与 clang 出处 | 文档同批 | 2 |
| MachOObjCSection `Documentations/Evolutions/README.md` | 修改 | cross-repository 一行 | 提案只在 RV 维护 | 8 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/RuntimeObjCEncodedRecord.swift` · `RuntimeObjCEncodedRecord` | 新增 | 一条记录：名字、结构体或联合体、编码是否显示 C++ | 两个分区之间传递记录 | 3 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/RuntimeObjCSectioning.swift` · `RuntimeObjCSectioning` | 修改 | 新增 `encodedRecords()`、`dataMembers(of:using:transformer:)` | 引擎经协议取记录与成员 | 3 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/RuntimeObjCSection.swift` | 修改 | 实现上两项；数据成员先等引擎的字段名收集，与结构体打印相同 | 同上 | 3 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/CPlusPlus/CPlusPlusEncodedRecordClaim.swift` · `CPlusPlusEncodedRecordClaim` | 新增 | 纯值逻辑：名字规范化、同名匹配、并入与单独列出、顶层加入并按模板分组 | 规则在手造树上可测 | 3 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/RuntimeCPlusPlusSectioning.swift` · `RuntimeCPlusPlusSectioning` | 修改 | 新增 `hasAdoptedEncodedRecords`、`adoptEncodedRecords(_:)`、`claimedRecords()`、`encodedRecord(ofClassNamed:)`、`object(claiming:)`、`uniqueClass(withComponent:)`；`interface(for:options:)` 加 `dataMembers:` 参数 | 引擎经协议认领与打印 | 4, 5 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/CPlusPlus/RuntimeCPlusPlusSection.swift` | 修改 | `objects`、`objectsByName` 改为可在认领时更新；实现上面各项；为单独列出的记录生成声明 | 同上 | 4, 5 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/CPlusPlus/CPlusPlusInterfacePrinter.swift` · `ClassDeclaration` | 修改 | 新增 `dataMembers`、`isKnownFromEncodingsOnly`、`isUnion`；数据成员段排在最前 | 页面 | 5 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/CPlusPlus/RuntimeEngine+EncodedRecords.swift` | 新增 | `adoptEncodedRecordsIfPossible(forImageAt:)`、`removingClaimedRecords(from:inImageAt:)`、`cPlusPlusObject(answering:)`、`objectiveCCounterpart(ofUnresolved:)` | 引擎把两个分区接起来 | 4, 6 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/RuntimeEngine.swift` · `_objects`、`_objectsWithProgress`、`_interface` | 修改 | 调用上一行的四个方法；C++ 打印前取数据成员 | 接入点 | 4, 5, 6 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/CPlusPlusEncodedRecordClaimTests.swift` | 新增 | 手造树上的认领规则 | 步骤 3 的行为 | 3 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/CPlusPlusEncodedRecordTests.swift` | 新增 | 经引擎读本机 AppSupportUI：列表、页面、跳转 | 步骤 4–6 的行为 | 4–6 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/CPlusPlusInterfacePrinterTests.swift` | 修改 | 数据成员段的位置、来历说明、`union` | 步骤 5 的行为 | 5 |
| `RuntimeViewerCore/Tests/RuntimeViewerCoreTests/CPlusPlusExportTests.swift` | 修改 | 勾 C++ 时并进去的记录写进 `CPlusPlusHeaders/`，不勾时仍在 `ObjCHeaders/` | 导出跟着列表走 | 7 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Content/ContentInterface.swift` · `linkTargetKind` | 修改 | C++ 页面里 `.struct` → `.c(.struct)`，`.protocol` → `.objc(.type(.protocol))` | 数据成员里的结构体与协议可点 | 6 |
| `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/RuntimeEngine+Commands.swift` · `InterfaceCommand`、`RuntimeEngine.interface(for:options:)`、`SharedCache/RuntimeEngine+SharedCacheRelays.swift` | 修改 | 可选字段与参数 `answersClaimedRecordsWithCPlusPlusClasses`，转发时一路带上 | 只让 App 的请求改答 C++，导出、MCP、命令行照旧 | 6 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Content/RuntimeInterfaceCache.swift`、`Content/ContentTextViewModel.swift`、`Content/ContentPlaceholderViewModel.swift` | 修改 | 缓存的请求带一个默认 `false` 的 `answersClaimedRecordsWithCPlusPlusClasses`，并按它分开存放；内容区的取数接口 `InterfaceProvider` 多这个参数，解析链接时带 `true`，显示页面与起始页打开最近对象时带 `false` | 只有点链接改开 C++，按 C 对象打开的页面、对象与链接一致 | 6 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/CPlusPlusPresentationTests.swift` | 修改 | 两种新链接 | 步骤 6 的行为 | 6 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/RuntimeInterfaceCacheTests.swift`、`ContentTextPipelineTests.swift`、`ContentTextViewModelTests.swift` | 修改 | 缓存按标志分开存放、只有链接带标志、按 C 打开显示 C 页面；注入 `InterfaceProvider` 与 fetcher 的测试改用三个参数 | 步骤 6 的行为 | 6 |
| `Documentations/Wiki/Reading-Interfaces.md` | 修改 | C 结构体一节说明 C++ 类型移去哪里；C++ 一节加数据成员与来自编码的类 | 手册同批 | 7 |
| `Documentations/Wiki/Exporting-Interfaces.md` | 修改 | 勾 C++ 时这些类型写成 `.hpp` | 手册同批 | 7 |
| `RuntimeViewerCore/Sources/AGENTS.md` | 修改 | 新的一节：C++ 分区认领类型编码里的 C++ 记录，何时建分区，谁的请求改答 C++ | 规则落档，放在它管的最窄目录（根 `AGENTS.md` 已超篇幅上限） | 7 |
| `Documentations/ModuleMaps/RuntimeViewerCore/RuntimeViewerCore.md` | 修改 | C++ 分区一节加认领流程 | 模块地图同批 | 7 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 草案一行，落地时改编号 | 索引 | 7 |
| 六个 `Package.resolved`（`RuntimeViewer-Debug.xcworkspace`、`RuntimeViewer-Distribution.xcworkspace`、`RuntimeViewerServer.xcodeproj` 的 workspace、`RuntimeViewerCore`、`RuntimeViewerPackages`、`RuntimeViewerCommandLine`） | 修改 | MachOObjCSection 抬到含本改动的 `next` 修订号 | 与 0133 落地时改的六个文件相同 | 8 |

## 架构图

改了什么：

```text
MachOObjCSection
  ObjCIndexing
+   ObjCType.namesCPlusPlusRecord                      (internal)
    ObjCInterfaceIndexer
      structNames / unionNames / containsStruct(named:)  (unchanged)
+     isCPlusPlusStruct(named:) / isCPlusPlusUnion(named:)
+     structMembersSemanticString / unionMembersSemanticString
  ObjCInterface
    ObjCInterfaceBuilder
      structInterface(named:) / unionInterface(named:)   (unchanged)
+     structMembers(named:) / unionMembers(named:)

RuntimeViewerCore
  Sections/ObjC
+   RuntimeObjCEncodedRecord
~   RuntimeObjCSection          + encodedRecords(), + dataMembers(of:using:transformer:)
  Sections/CPlusPlus
+   CPlusPlusEncodedRecordClaim
~   RuntimeCPlusPlusSection     + adoptEncodedRecords(_:), claims, ~ interface(for:options:dataMembers:)
~   CPlusPlusInterfacePrinter   ClassDeclaration + dataMembers, isKnownFromEncodingsOnly, isUnion
+   RuntimeEngine+EncodedRecords
  Engine
~   RuntimeEngine               _objects / _objectsWithProgress / _interface call the above

RuntimeViewerAppCore
~ ContentInterface.linkTargetKind   C++ page: .struct -> C struct, .protocol -> ObjC protocol
```

列出对象：

```text
objects(in: image, includesCPlusPlusObjects: true)
└─ RuntimeEngine._objects
   ├─ RuntimeObjCSection.allObjects()                    C structs, C unions, ObjC
   ├─ RuntimeSwiftSection.allObjects()
   ├─ cPlusPlusSectionFactory.section(for: image)
+  ├─ adoptEncodedRecordsIfPossible(forImageAt: image)   once per section
+  │   ├─ RuntimeObjCSection.encodedRecords()            -> ObjCInterfaceIndexer.isCPlusPlusStruct/Union
+  │   └─ RuntimeCPlusPlusSection.adoptEncodedRecords(_:)
+  │       └─ CPlusPlusEncodedRecordClaim(records:objects:imagePath:)
+  ├─ removingClaimedRecords(from: objcObjects)          C list minus claimed records
   └─ RuntimeCPlusPlusSection.allObjects()               tree + standalone records

includesCPlusPlusObjects: false   (Find corpus, Open Quickly, MCP, CLI, word cloud)
└─ unchanged: every record stays .c(.struct) / .c(.union)
```

打印与跳转：

```text
interface(for: .cPlusPlus(.class) "_NUIGridArrangement")
└─ RuntimeEngine._interface
+  ├─ build the image's ObjC section if missing, adoptEncodedRecordsIfPossible
+  ├─ RuntimeCPlusPlusSection.encodedRecord(ofClassNamed:)      -> record?
+  ├─ RuntimeObjCSection.dataMembers(of: record, …)             -> ObjCInterfaceBuilder.structMembers(named:)
~  ├─ RuntimeCPlusPlusSection.interface(for:options:dataMembers:)
   ├─ cPlusPlusInterfaceInDefiningImage                         (unchanged, bases only)
+  └─ objectiveCCounterpart(ofUnresolved:)                      .class -> ObjC class, .namespace -> C union

interface(for: .c(.struct) "_NUIGridArrangement", answersClaimedRecordsWithCPlusPlusClasses: true)
│                                                       only when the content pane resolves a link, e.g. NUIContainerGridView._arrangement
└─ RuntimeEngine._interface
+  ├─ flag set: build the image's C++ section if missing, adoptEncodedRecordsIfPossible
+  ├─ cPlusPlusObject(answering:)   claimed record, or the one class of that name the ObjC section has no record of
+  │   └─ found -> _interface(for: that C++ object)       App opens interface.object
   └─ not found -> RuntimeObjCSection prints the C struct      (unchanged)
```

## 界面原型图

无。侧栏、路径栏与内容区的布局都不变：变的只是对象落在哪个已有的分组里，以及 C++ 类页面里多出的文字。

## 详细设计

### MachOObjCSection

```swift
// Sources/ObjCIndexing/ObjCType+CPlusPlusRecord.swift
extension ObjCType {
    /// Whether clang could only have written this type for C++: somewhere in
    /// it — itself, a field, an array element, a pointee, a nested definition —
    /// is a struct or union whose tag carries template arguments, or a field
    /// named `_vptr$…`, the virtual table pointer clang encodes first in a class
    /// with virtual functions. `false` says nothing about the language: a C++
    /// class without either encodes as a C struct would.
    var namesCPlusPlusRecord: Bool { get }
}

extension ObjCInterfaceIndexer {
    /// Whether the type encodings show that the `struct` named `name` is a C++
    /// class (`ObjCType.namesCPlusPlusRecord` over its definition). `false`
    /// for a name the image has no struct of, and for a definition the
    /// encodings cannot tell from C.
    public func isCPlusPlusStruct(named name: String) -> Bool
    public func isCPlusPlusUnion(named name: String) -> Bool

    /// The fields of the `struct` named `name` as
    /// ``structSemanticString(forName:context:fieldNameIndex:)`` prints them
    /// between its braces — field names borrowed alike — one field a line,
    /// indented one level, beginning and ending with a line break. `nil` when
    /// absent.
    public func structMembersSemanticString(
        forName name: String,
        context: ObjCRenderingContext<MachO>,
        fieldNameIndex: ObjCFieldNameIndex = ObjCFieldNameIndex()
    ) -> SemanticString?
    public func unionMembersSemanticString(
        forName name: String,
        context: ObjCRenderingContext<MachO>,
        fieldNameIndex: ObjCFieldNameIndex = ObjCFieldNameIndex()
    ) -> SemanticString?
}

extension ObjCInterfaceBuilder {
    /// The fields of the `struct` named `name`, as ``structInterface(named:options:cTypeReplacements:ivarOffsetCommentBuilder:)``
    /// prints them between the braces; `nil` when absent.
    public func structMembers(
        named name: String,
        options: ObjCGenerationOptions = .default,
        cTypeReplacements: [ObjCPrimitiveTypePattern: String] = [:],
        ivarOffsetCommentBuilder: (@Sendable (Int) -> String)? = nil
    ) -> SemanticString?
    public func unionMembers(
        named name: String,
        options: ObjCGenerationOptions = .default,
        cTypeReplacements: [ObjCPrimitiveTypePattern: String] = [:],
        ivarOffsetCommentBuilder: (@Sendable (Int) -> String)? = nil
    ) -> SemanticString?
}
```

- 判定：`CStructOrUnion` 判定为 C++ 的条件是 `name.contains("<")`，或者某个字段的名字以 `_vptr$` 开头，或者某个字段的 `type.namesCPlusPlusRecord` 为真。`namesCPlusPlusRecord` 的递归规则如下：
  - `.struct` / `.union`：tag 带 `<`，或任一字段满足上面的条件；
  - `.pointer` / `.array`：看所指或元素的类型；
  - `.modified`：看被修饰的类型；
  - 其余类型：为假。
- `prepare()` 在写入 `structs` / `unions` 的同一处，把判定为 C++ 的名字存进两个 `@Mutex` 集合。记录的定义不变，所以 `structNames`、API 快照与 diff 都不受影响。
- `semanticString` 改为 `Keyword` + `TypeName` + `Joined { membersSemanticString } prefix: " {" suffix: "}"`。`membersSemanticString` 就是原来的 `MemberList(level: 1)`，原有打印逐字不变，由现有快照测试兜底。

### RuntimeViewerCore

```swift
// Sections/ObjC/RuntimeObjCEncodedRecord.swift
/// A struct or union an image's Objective-C type encodings define, as the
/// image's C++ section claims it (proposal `cplusplus-records-from-objc-encodings`).
struct RuntimeObjCEncodedRecord: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case `struct`
        case union
    }

    let name: String
    let kind: Kind
    /// The encodings alone show a C++ record
    /// (`ObjCInterfaceIndexer.isCPlusPlusStruct(named:)`).
    let isCPlusPlusByEncoding: Bool

    /// The kind of object the C list makes of it.
    var cObjectKind: RuntimeObjectKind { kind == .struct ? .c(.struct) : .c(.union) }
}

// RuntimeObjCSectioning
/// Every struct and union of the image's type encodings, with what the
/// encodings say of each one's language.
nonisolated func encodedRecords() -> [RuntimeObjCEncodedRecord]

/// The fields of `record` as its C definition prints them between the
/// braces, for a C++ class's data members. Waits for the engine's field name
/// harvest first, as a struct's print does. `nil` for a record the image
/// does not have.
func dataMembers(of record: RuntimeObjCEncodedRecord, using options: ObjCGenerationOptions, transformer: Transformer.ObjCConfiguration) async -> SemanticString?

// Sections/CPlusPlus/CPlusPlusEncodedRecordClaim.swift
/// Which of an image's encoded records its C++ section claims, and where each
/// one goes: merged into the one class of its name, or listed as a class of
/// its own at the top of the tree. Works on plain values, so that its rules
/// are tested on made-up trees.
struct CPlusPlusEncodedRecordClaim: Sendable {
    /// The tree with the standalone records added at its top, specializations
    /// gathered under their template as `CPlusPlusObjectTreeBuilder` gathers them.
    let objects: [RuntimeObject]
    /// The record each claiming class prints the data members of, by the
    /// class's qualified name; standalone records included.
    let recordsByClassName: [String: RuntimeObjCEncodedRecord]
    /// Every claimed record: what the C list leaves out.
    let claimedRecords: Set<RuntimeObjCEncodedRecord>
    /// The standalone records' names: classes known from encodings only.
    let standaloneClassNames: Set<String>

    init(records: [RuntimeObjCEncodedRecord], objects: [RuntimeObject], imagePath: String)

    /// The qualified name of the one class whose last name component is
    /// `component`; `nil` for none or several.
    func uniqueClassName(withComponent component: String) -> String?

    /// `name` as names are compared: without white space and without libc++'s
    /// inline namespace `__1::`.
    static func comparableName(_ name: String) -> String
}

// RuntimeCPlusPlusSectioning
var hasAdoptedEncodedRecords: Bool { get }
/// Claims the image's encoded records; a second call does nothing.
func adoptEncodedRecords(_ records: [RuntimeObjCEncodedRecord])
func claimedRecords() -> Set<RuntimeObjCEncodedRecord>
func encodedRecord(ofClassNamed qualifiedName: String) -> RuntimeObjCEncodedRecord?
func object(claiming record: RuntimeObjCEncodedRecord) -> RuntimeObject?
func uniqueClass(withComponent component: String) -> RuntimeObject?
func interface(for object: RuntimeObject, options: RuntimeObjectInterface.GenerationOptions, dataMembers: SemanticString?) throws -> RuntimeObjectInterface

// Sections/CPlusPlus/RuntimeEngine+EncodedRecords.swift
extension RuntimeEngine {
    /// Hands the image's encoded records to its C++ section the first time
    /// both sections exist. Never builds either section.
    func adoptEncodedRecordsIfPossible(forImageAt imagePath: String) async
    /// `objcObjects` without the records the image's C++ section claimed.
    func removingClaimedRecords(from objcObjects: [RuntimeObject], inImageAt imagePath: String) async -> [RuntimeObject]
    /// The C++ object answering a request for the C struct or union `object`:
    /// the one claiming it, or — when the ObjC section has no such record — the
    /// one class of that name. Builds the image's C++ section first while its
    /// Objective-C section exists, so the answer is the same before and after
    /// the image is listed. Asked only for a request with
    /// `answersClaimedRecordsWithCPlusPlusClasses`.
    func cPlusPlusObject(answering object: RuntimeObject) async -> RuntimeObject?
    /// What a C++ name no C++ section knows stands for when an Objective-C
    /// renderer wrote it: an Objective-C class for `.class`, a C union for
    /// `.namespace`.
    func objectiveCCounterpart(ofUnresolved object: RuntimeObject) -> RuntimeObject
}

// RuntimeEngine — public, and InterfaceCommand's optional field of the same name
public func interface(for object: RuntimeObject, options: RuntimeObjectInterface.GenerationOptions, answersClaimedRecordsWithCPlusPlusClasses: Bool = false) async throws -> RuntimeObjectInterface?
```

- **认领的顺序**：认领时，先给 C++ 树里每个 `.cPlusPlus(.class)` 对象（嵌套的也算）建一张表，键是 `comparableName(displayName)`，值是限定名。然后逐条看记录：
  - 表里只有一个类：并进那个类；
  - 没有或不止一个类：`isCPlusPlusByEncoding` 为真就单独列出，否则不认领。
- **单独列出的记录**：用 `CPlusPlusObjectTreeBuilder.ClassName(path: [record.name], baseName: <去掉模板参数的名字>)` 的同一套规则放进顶层。模板分组与「同层已有同名就不建节点」都复用树构建器的逻辑，所以把它抽成可以在已有对象列表上追加的静态方法。

页面样例：

```cpp
// AppSupportUI
class _NUIGridArrangement {
    // Data members (from Objective-C type encodings)
    id<_NUIGridArrangementContainer> container;
    int32_t horzDist : 8;
    int32_t vertDist : 8;
    BOOL baselineRelative;
    BOOL hasValidMeasurement;
    struct vector<_NUIGridArrangementCell, std::allocator<_NUIGridArrangementCell>> {
        struct _NUIGridArrangementCell * __begin_;
        struct _NUIGridArrangementCell * __end_;
        struct {
            struct _NUIGridArrangementCell * __cap_;
        } ;
    } cells;
    …

    // Member functions
    …
};
```

```cpp
// AppSupportUI
// Known only from Objective-C type encodings: no symbol or run-time type information of the image names it, and an encoding records no namespace.
class map<NSView *, double, std::less<NSView *>, std::allocator<std::pair<NSView *const, double>>> {
    // Data members (from Objective-C type encodings)
    struct __tree<…> {
        …
    } __tree_;
};
```

### RuntimeViewerAppCore

`ContentInterface.linkTargetKind` 的 `.cPlusPlus` 分支补两行：`.struct` → `.c(.struct)`，`.protocol` → `.objc(.type(.protocol))`。

```swift
// RuntimeInterfaceCache
typealias Fetcher = @Sendable (RuntimeObject, RuntimeObjectInterface.GenerationOptions, _ answersClaimedRecordsWithCPlusPlusClasses: Bool) async throws -> RuntimeObjectInterface?
public func interface(for object: RuntimeObject, options: RuntimeObjectInterface.GenerationOptions, answersClaimedRecordsWithCPlusPlusClasses: Bool = false) async throws -> RuntimeObjectInterface?

// ContentTextViewModel; ContentPlaceholderViewModel takes the same type
typealias InterfaceProvider = @Sendable (RuntimeObject, RuntimeObjectInterface.GenerationOptions, _ answersClaimedRecordsWithCPlusPlusClasses: Bool) async throws -> RuntimeObjectInterface?
```

- **缓存的键**：`Key` 多一个 `answersClaimedRecordsWithCPlusPlusClasses`，只出现在请求键上。存放键一律不带它，因为接口按它所属的对象存放，那个对象已经由标志决定了。所以带标志的 C 记录请求永远读不到同一对象下按 C 打开时存的 C 页面，只能经「请求键 → 存放键」的重定向表找到自己的答案；它答回 C 记录本身（没被认领）时也记一条重定向。
- **标志只对答案可能变的对象保留**：`.c` 与 `.cPlusPlus` 的请求保留，`.objc` 与 `.swift` 的去掉。前者是可能被认领的 C 记录，以及引擎在 C++ 分区不认识时回退到 C 联合体的 C++ 名字；后者不论带不带都答同一个对象，去掉后，点到一个已经显示过的 ObjC 类或 Swift 类型仍直接命中，不多问一次引擎。发给引擎的也是键上的标志，与共用这次取数的请求一致。
- **谁带标志**：只有 `ContentTextViewModel` 解析链接（点击、在新标签页打开、在下一个编辑区打开）带 `true`；显示页面、起始页打开最近对象、`MainViewModel` 的保存与分享都带 `false`，它们取的就是标签页上的那个对象。

## 影响

### 用户可见变化

- **侧栏、路径栏与起始页**（Mac 与 iOS 都一样，共用 AppCore）：C Struct / C Union 只留下真正的 C 类型。C++ 类型并进 C++ Class，或者以模板名分组出现在 C++ Class Template 下。AppSupportUI 的 C Struct 从 14 条变成 6 条，WebKit 从约 430 条变成十几条。
- **C++ 类的页面**：开头多一段数据成员。只从编码认出来的类有一行说明它的来历。
- **跳转**：
  - ObjC 类页面里，点实例变量的 `struct _NUIGridArrangement` 或 `struct map<…>`，会打开 C++ 那一条，侧栏也选中它；
  - C++ 页面里，数据成员中的 ObjC 类、协议与 C 结构体能点了；成员函数参数里出现的 ObjC 类也能点。
- **导出**：勾了 C++ 时，这些类型从 `ObjCHeaders/*.h` 改写进 `CPlusPlusHeaders/*.hpp`；不勾时不变。
- **不变的地方**：Find、Open Quickly、MCP、命令行、词云照旧把它们当 C 结构体。

### 可发现性

没有开关，列 C++ 对象的地方一律生效。用户手册的 Reading Interfaces 与 Exporting Interfaces 两页同批更新。

### 数据与配置兼容

- **书签**：书签里存的 `.c(.struct)` 对象照常能打开，显示的是 C 页面，与它的种类一致；从那一页的链接点进去才会到 C++ 那一条。
- **起始页的最近对象**：按名字与种类认对象。以前记下的 `.c(.struct) _NUIGridArrangement` 不在新列表里了，所以不再显示。重新打开一次就会以 C++ 对象记下。
- **其他持久数据**：Filter Scope 的记忆、派生数据与 Find 语料都不受影响，种类和语料内容都没变。
- **对端**：`InterfaceCommand` 只多一个可选字段，旧版发送方不带它、旧版对端不认识它，都照旧答 C 结构体。较早版本的注入 payload 照旧回答，App 显示旧的分组。

### MachOObjCSection 的源码兼容性

只新增 API，已有 API 的签名和输出都不变。

## 落地步骤

1. **MachOObjCSection：判定 C++ 记录**（已完成） —— 改动地图里的 `ObjCType+CPlusPlusRecord.swift`、`ObjCInterfaceIndexer` 的判定两项、`CPlusPlusRecordTests.swift`
   - 依赖：无
   - 行为：
     - `templateArgumentsInTheTagMakeACPlusPlusRecord`
     - `aTemplateRecordInAFieldPointeeOrArrayElementMakesACPlusPlusRecord`
     - `aVirtualTablePointerFieldMakesACPlusPlusRecord`
     - `aCStructIsNotJudgedCPlusPlus`
     - `appSupportUIHasSevenCPlusPlusStructsByEncoding`
   - 验收：在 MachOObjCSection 的 worktree 跑 `queued-build swift test --scratch-path <agent 目录> --filter CPlusPlusRecordTests` → 退出码 0。本机 AppSupportUI 那条测试列出的 7 个名字与前期调研的表一致，且不含 `nui_size_cache`。
   - 证据：`remote-build -- swift test --scratch-path …/MachOObjCSection-CPlusPlusRecords --filter CPlusPlusRecordTests`（Ultra）→ 5 条全过，其中「AppSupportUI's encodings show seven of its structs to be C++」通过；桩实现时同一命令退出码 1、4 条失败。`--filter ObjCIndexingTests` 44 条全过。

2. **MachOObjCSection：只打印成员**（已完成） —— `ObjCInterfaceIndexer` 的成员两项、`ObjCInterfaceBuilder`、`RecordMembersRenderingTests.swift`、两份库文档
   - 依赖：无
   - 行为：
     - `structMembersAreTheLinesBetweenTheDefinitionsBraces`
     - `structMembersBorrowFieldNamesAsTheDefinitionDoes`
     - `unionMembersPrintLikeStructMembers`
     - `membersOfAnUnknownRecordAreNil`
     - `definitionsPrintAsBefore`
   - 验收：`swift test --filter 'RecordMembersRenderingTests|ObjCInterfaceTests|ObjCIndexingTests'` → 退出码 0，原有的结构体打印快照都不变。
   - 证据：`remote-build -- swift test … --filter 'RecordMembersRenderingTests|ObjCInterfaceTests|ObjCIndexingTests'`（Ultra）→ exit 0，120 条与 44 条全过；成员 API 返回 nil 的桩上新套件 3 条失败。Foundation、AppKit、CoreData 全部结构体与联合体的打印快照改动前后 `diff -r` 无差别。

3. **RV：记录与认领规则**（已完成） —— `RuntimeObjCEncodedRecord`、`RuntimeObjCSectioning` / `RuntimeObjCSection` 的两项、`CPlusPlusEncodedRecordClaim`、`CPlusPlusEncodedRecordClaimTests.swift`。开发时 RuntimeViewerCore 用本地的 MachOObjCSection 检出。
   - 依赖：步骤 1、2
   - 行为：
     - `aRecordNamingOneClassMergesIntoIt`
     - `aCRecordNamingOneClassMergesToo`
     - `aRecordNamingSeveralClassesStandsAloneOnlyWhenItsEncodingIsCPlusPlus`
     - `namesCompareWithoutWhiteSpaceAndTheLibcxxInlineNamespace`
     - `standaloneSpecializationsGatherUnderTheirTemplateAtTheTop`
     - `noTemplateNodeWhenATopLevelSiblingHasItsName`
     - `aCRecordWithNoNamesakeIsNotClaimed`
     - `encodedRecordsCarryTheEncodingsJudgment`
   - 验收：只有单元测试：RuntimeViewerCore 里跑 `queued-build swift test --filter CPlusPlusEncodedRecordClaimTests`，不带 trait、带 `--traits SwiftDisassembler` 各跑一次，退出码都为 0。
   - 证据：Ultra 上 RuntimeViewerCore 经 `swift package edit MachOObjCSection` 编进上游功能分支，`swift test --filter 'CPlusPlusEncodedRecordClaimTests|CPlusPlusObjectTreeBuilderTests|CPlusPlusSectionTests'` 不带 trait 与带 trait 各 69 条全过（`plain=0 traits=0`）；认领规则换成桩时同一命令退出码 1、新套件 9 条失败。

4. **RV：列表**（已完成） —— `RuntimeCPlusPlusSectioning` / `RuntimeCPlusPlusSection` 的认领部分、`RuntimeEngine+EncodedRecords.swift` 的前两项、`RuntimeEngine._objects` 与 `_objectsWithProgress`、`CPlusPlusEncodedRecordTests.swift` 的列表部分
   - 依赖：步骤 3
   - 行为：
     - `appSupportUIListsSixCStructsWithCPlusPlusObjects`
     - `appSupportUIListsFourteenCStructsWithoutCPlusPlusObjects`
     - `aMergedRecordAddsNoObject`
     - `standaloneMapsGatherUnderAMapTemplate`
     - `aRequesterWithoutTemplateNodesGetsTheSpecializations`
     - `aSectionBuiltForABaseLookupAdoptsWhenItsImageIsListed`
   - 验收：跑 `CPlusPlusEncodedRecordTests` → 退出码 0。测试日志里，AppSupportUI 在带 C++ 时列出的 C 结构体正好是 `CGPoint`、`CGRect`、`CGSize`、`NSEdgeInsets`、`NUIDirectionalEdgeInsets`、`_NSRange`。
   - 证据：Ultra 上七组 C++ 相关套件（含 `CPlusPlusEncodedRecordTests`、`ObjectsInImageCPlusPlusWireTests`、`CPlusPlusExportTests`）不带与带 trait 各 101 条全过（`plain=0 traits=0`），日志 `AppSupportUI's C structs with C++ objects: ["CGPoint", "CGRect", "CGSize", "NSEdgeInsets", "NUIDirectionalEdgeInsets", "_NSRange"]`；引擎不接入时新套件 6 条全部失败。

5. **RV：C++ 页面的数据成员**（已完成） —— `CPlusPlusInterfacePrinter`、`RuntimeCPlusPlusSection.interface(for:options:dataMembers:)`、`RuntimeObjCSection.dataMembers`、`RuntimeEngine._interface` 的取成员部分、打印器测试
   - 依赖：步骤 4
   - 行为：
     - `dataMembersComeFirstUnderTheirComment`
     - `aClassWithoutRecordPrintsAsBefore`
     - `aClassKnownFromEncodingsOnlySaysSo`
     - `aUnionRecordPrintsWithUnion`
     - `gridArrangementPageHasItsFieldsAndItsFunctions`
     - `dataMembersMatchTheCStructPrint`
   - 验收：跑打印器测试与 `CPlusPlusEncodedRecordTests` → 退出码 0。`_NUIGridArrangement` 的页面文字里依次出现 `// Data members`、`} cells;`，以及一个成员函数或虚表段。
   - 证据：Ultra 上七组 C++ 套件不带与带 trait 各 108 条全过（`plain=0 traits=0`）；日志里的 `_NUIGridArrangement` 页面依次是 `class _NUIGridArrangement {`、`// Data members (from Objective-C type encodings)`、`} cells;`、`// Constructors and destructors`。打印器忽略新字段的桩上两个套件 11 个 issue。

6. **RV：跳转**（已完成） —— `RuntimeEngine+EncodedRecords.swift` 的后两项、`RuntimeEngine._interface` 的 `.c` 与 C++ 回退、`ContentInterface.linkTargetKind`、`CPlusPlusPresentationTests.swift`
   - 依赖：步骤 5
   - 行为：
     - `aCStructLinkToAClaimedRecordOpensTheCPlusPlusClass`
     - `aCStructLinkToAClassKnownOnlyByPointerOpensTheCPlusPlusClass`（`_NUIGridArrangementCell`）
     - `aCStructLinkBeforeTheImageIsListedOpensTheCPlusPlusClass`
     - `aCPlusPlusPageOpenedBeforeItsImageIsIndexedHasItsDataMembers`
     - `aCStructRequestWithoutTheFlagStillGetsTheCStruct`（导出、MCP、命令行的请求）
     - `anObjectiveCClassInDataMembersOpensTheObjectiveCClass`（AppSupportUI 页面里的 `NSView` 打开 AppKit 的 `NSView`）
     - `aCPlusPlusPageLinksStructsAndProtocols`
     - `CPlusPlusSectionTests.unknownBaseDoesNotResolve`（原有测试「a name no image exports the typeinfo of does not resolve」，回退加进来以后照样通过）
     - `claimedCStructShowsItsCPageAndItsLinkOpensTheCPlusPlusClass`（`ContentTextViewModelTests`：按 C 结构体打开显示 C 页面，点它的链接打开 C++ 类）
     - `onlyLinkResolutionAnswersClaimedRecordsWithCPlusPlusClasses`（`ContentTextPipelineTests`）
     - `flaggedAndUnflaggedRequestsForACRecordAreCachedApart`、`flaggedRequestForAnObjectTheFlagCannotChangeSharesTheEntry`、`liveFetchAnswersAClaimedCStructWithTheCPlusPlusClassOnlyWhenAsked`（`RuntimeInterfaceCacheTests`）
   - 验收：跑 `CPlusPlusEncodedRecordTests`、`CPlusPlusSectionTests` 与 AppCore 的 `CPlusPlusPresentationTests`、`RuntimeInterfaceCacheTests`、`ContentTextPipelineTests`、`ContentTextViewModelTests` → 退出码都为 0。
   - 证据：本机（用户要求，Ultra 暂停）经 `swift package edit` 编进 MachOObjCSection 功能分支：Core 十组套件（七组 C++ 加 `RuntimeObjectInterfaceWireCompatibilityTests`、两组 SharedCache）两种构建各 140 条全过，AppCore `CPlusPlusPresentationTests|RuntimeInterfaceCacheTests` 各 23 条全过（`corePlain=0 coreTraits=0 appPlain=0 appTraits=0`）。去掉门槛时 Core「不带标志」那条、AppCore 缓存那条失败（Ultra 上实现者跑出）。

7. **RV：导出与文档**（已完成） —— `CPlusPlusExportTests.swift`、两页手册、根 `AGENTS.md`、模块地图、两份索引
   - 依赖：步骤 6
   - 行为：
     - `cPlusPlusExportWritesClaimedRecordsAsCPlusPlusHeaders`
     - `exportWithoutCPlusPlusKeepsThemAsCHeaders`
   - 验收：跑 `CPlusPlusExportTests` → 退出码 0；在 `Documentations/Wiki` 里跑 `.github/workflows/wiki.yml` 的「Check links between pages」那段脚本 → 退出码 0。
   - 证据：本机 `--filter 'CPlusPlusExportTests|CPlusPlusEncodedRecordTests|CPlusPlusSectionTests'` 两种构建各 52 条全过，链接检查 `linkcheck=0`。导出代码不用改（第 4、6 步已让它成立），两条新测试做不到先失败，改用变异验证：去掉过滤并让导出带上改答标志后两条各失败 2 处。

8. **抬依赖版本**（已完成） —— 六个 `Package.resolved`、MachOObjCSection 的提案索引
   - 依赖：步骤 1–7
   - 行为：没有单元测试，验收就是下面三项构建检查。
   - 验收：MachOObjCSection 的功能分支合进它的 `next` 并推送后，六个锁文件抬到那个修订号。Debug 工作区的 `RuntimeViewer macOS` 构建退出码为 0，开源工作区（没有被跟踪的锁文件，按 `next` 解析）也一样；`./TuistScript.sh check` 通过。
   - 证据：六个锁文件的 MachOObjCSection 从 `a6c9097` 抬到 `614a184`（它 `next` 上的合并与索引提交）。Ultra 上 `xcodebuild build -workspace RuntimeViewer-Debug.xcworkspace -scheme 'RuntimeViewer macOS' -configuration Debug` 与开源工作区的同一构建都 `BUILD SUCCEEDED`（187 秒、144 秒）；`./TuistScript.sh check` 退出码 0，「the Tuist description agrees with the native projects」。

C1. **检查点：在 App 里看** —— 依赖：步骤 4–8
   - 验收：要你看。打开 Debug 构建 → My Mac → AppSupportUI，确认下面几点：
     - C Struct 只剩 6 条；
     - C++ Class 的 `_NUIGridArrangement` 页面先是数据成员，再是成员函数；
     - C++ Class Template 下的 `map` 收着 3 个特化；
     - 在 `NUIContainerGridView` 页面点 `_arrangement` 的类型 `_NUIGridArrangement`，打开的是 C++ 那一条，侧栏也选中它。
   - 证据：功能先在本地合进常驻检出，用户用 Local 工作区看过效果后要求收尾。

## 实测结果

2026-12-18 在 JH's Mac Studio Ultra（macOS 27.2、Xcode 27.2）上跑，RuntimeViewerCore 与 RuntimeViewerPackages 都经 `swift package edit` 编进 MachOObjCSection 的功能分支。跑的时候机器上另有负载（load average 20–60）。

- **自审第 3 轮的 C 记录改答修法（CR.7）**：修前，`claimedCStructShowsItsCPageAndItsLinkOpensTheCPlusPlusClass` 与 `liveFetchAnswersAClaimedCStructWithTheCPlusPlusClassOnlyWhenAsked` 都失败在「按 C 结构体打开却答成 C++ 类」这一处。修后，受影响的十个 AppCore 套件共 109 条，只剩下面「既有问题」里那条缓存时序测试会红。
- **两个包的全量，两种配置**：

  | 包 | 配置 | 测试数（按 test target） | 全量里失败 | 失败的套件单独重跑后 |
  |---|---|---|---|---|
  | RuntimeViewerPackages（`RuntimeViewerAppCoreTests`、`RuntimeViewerAppUITests`） | 不带 trait | 1282、386 | 13 条 | 只剩 `TitleActivityIndicatorTests` 悬停那条 |
  | 同上 | `--traits SwiftDisassembler` | 1282、386 | 6 条 | 同上 |
  | RuntimeViewerCore | 不带 trait | 1070、251、36、21 | 16 条 | 只剩 `RelationshipsEquivalenceSnapshotTests` 的 Swift 那条 |
  | 同上 | `--traits SwiftDisassembler` | 1070、251、98、36 | 13 条 | 同上 |

  全量里的其余失败都是负载下的既有红灯：后台索引与 shared cache 借用、交叉引用准备、图标渲染、Find 语料、Inspector 不重取、书签等侧栏列表，单独重跑全部通过。Core 不带 trait 那轮的 `RuntimeCrossReferencesAvailabilityTests`「isAvailable is true exactly when…」，是同一个 scratch 先带 trait 编过、残留了 swift-disassembler 的模块，`canImport` 读到了它；换一个干净的 scratch 不带 trait 单独跑，通过。
- **剩下的两条**：在 `next` 上单独跑同样失败，与本提案无关。`TitleActivityIndicatorTests` 悬停时副标题显示活动那条是早已有的红灯；`RelationshipsEquivalenceSnapshotTests` 的 Swift 基线里写的是 `Foundation.Measurement.AttributedStyle`，现在的输出是 `Foundation.Measurement<>.AttributedStyle`，四行都差在泛型外层类型多出的 `<>`。
- **既有问题**：`RuntimeInterfaceCacheTests` 的「a failing fetch does not delete an entry another fetch stored under the same key」与 `ContentTextPipelineTests` 同跑时会红，本分支改动前的提交上也一样（见后续项）。
- **落地时的构建检查**：抬锁文件之后，Debug 工作区与开源工作区的 `RuntimeViewer macOS`（Debug）都编译通过，`./TuistScript.sh check` 一致（见第 8 步证据）；此前用 Local 工作区编过一次，也通过。
- **没做的验证**：Distribution 工作区没有归档；没用模拟器，iOS 界面没有看。

## 后续项

- **借用 shared cache 的进程打印基类页面时，会为借来的镜像建 ObjC 分区**：替借来的镜像建 C++ 分区是 0103 起的旧行为，这里多建 ObjC 分区；基类多在 libc++，那里 ObjC 部分很小。要做就在 `cPlusPlusInterface(of:in:options:)` 里对借来的镜像跳过建分区（已裁决清单 CR.10）。
- **跨镜像的同名匹配**（WTF、WebCore 的类型出现在 WebKit 的编码里）：要先定下「为没打开的镜像建 C++ 分区」的代价能否接受。
- **Find、Open Quickly、MCP、命令行接入 C++ 对象**：届时这些地方的 C 结构体按同样的规则移走。
- **`RuntimeInterfaceCacheTests` 的「a failing fetch does not delete an entry another fetch stored under the same key」与 `ContentTextPipelineTests` 同跑时会红**：它靠两个取数的先后定输赢，怕共享本地引擎的数据变化把缓存清空，却没有按 `SharedLocalEngineTestLock.swift` 的约定持锁；`ContentTextPipelineTests` 的「a finished batch of the type index refetches the interface on screen」持锁广播 `.typeNamesResolved`，正好落在它中间。本分支改动前的提交上同样会红（同一组十个套件，两次里一次），与本提案无关，要修就给它包上 `withSharedLocalEngineLock`。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-17 | Created as Draft | 侧栏的 C Struct 里混着从 ObjC 类型编码来的 C++ 类型，同一个类在 C 与 C++ 两边各缺一半。 |
| 2026-12-17 | 归宿：并入同名 C++ 类 | 用户批准。新开一个「C++ Struct」分组会和 C++ Class 里的同名条目重复，要新增对象种类与兼容开关；直接去掉又让这些布局没了入口。 |
| 2026-12-17 | 可选工序：用了带验收、每步交给 subagent，没用独立方案对比和做小实验 | 需要的事实都能从代码与导出里查清；八步跨两个仓库，每步换新的上下文做。 |
| 2026-12-17 | 判定只认三条编码依据，加同镜像的唯一同名 | libc++ 字段名之类的启发式 C 也能写出来；同名类不止一个时不猜。 |
| 2026-12-17 | 认领不新建 ObjC 分区 | 否则替基类查找建的 C++ 分区会让用户没打开的镜像也被索引。 |
| 2026-12-17 | C++ 页面里 `.class` 与 `.other` 找不到时，回退到 ObjC 类与 C 联合体 | `SemanticType` 没有能区分 ObjC 类与 C++ 类的标记；App 拿返回的对象打开，所以回退在引擎里做最省。 |
| 2026-12-17 | 用户批准，开始实现 | 状态改为 Accepted。 |
| 2026-12-17 | 同一个 tag 的每份定义都参与 C++ 判定 | `prepare()` 只留有名字的字段最多的那份，不带字段的写法可能先占位，把别的定义能证明的东西藏起来。 |
| 2026-12-17 | 改写 `_vptr$` 那条依据的理由 | clang 在 Apple 平台允许标识符里有 `$`，C 也能特意起这个名字；它可靠是因为那是 clang 合成的名字，不是因为 C 写不出来。 |
| 2026-12-17 | 一个类只认领一条记录；单独列出的记录名字已被顶层占用时不认领 | 保证 C++ 树里没有两个同名对象，多出来的记录留在 C 分组。 |
| 2026-12-17 | 单独列出的特化并进顶层已有的同名模板节点 | 与树构建器「同一层、同一模板只有一个节点」的规则一致；模板分组抽成 `CPlusPlusObjectTreeBuilder` 的静态方法供两处共用。 |
| 2026-12-17 | 认领后只在有单独列出的记录时才换掉 C++ 分区的对象树 | 没有新增对象时保留符号建的原树，不让它被重新排一遍。 |
| 2026-12-17 | 「替基类查找建的分区稍后认领」的测试直接经 `section(for:)` 造出只有 C++ 分区的状态 | `loadImage(at:)` 会顺带建 ObjC 分区，造不出那个状态；走的是同一段认领代码。 |
| 2026-12-17 | 并进同名类的联合体记录也写 `union`；跨镜像打印基类页面时同样带数据成员 | 页面与记录一致；基类页面走同一个打印入口。 |
| 2026-12-17 | C 记录改答 C++ 页面只对带 `answersClaimedRecordsWithCPlusPlusClasses` 的请求做，App 的接口缓存带上 | 第 6 步实现时发现改答对所有请求方生效：C++ 分区建好之后，不勾 C++ 的导出、MCP、命令行也会拿到 C++ 页面。照 `resolvesReferencesAcrossImages` 加一个可选字段，旧版两端照旧答 C。 |
| 2026-12-17 | `objectiveCCounterpart(ofUnresolved:)` 返回可选值；ObjC 分区不存在也算「没有这条记录」；回退出错时答 `nil` | 没有对应物的种类（类模板节点）不回退；出错照旧显示「?」。 |
| 2026-12-17 | 第 8 步留给 `finish-feature` | 它要先把 MachOObjCSection 合进它的 `next` 并推送，超出开工时的授权（不推送集成分支）；在那之前 RV 只能经 `RuntimeViewer-Local.xcworkspace` 或包级 edit 模式编进上游改动。 |
| 2026-12-17 | 第 6、7 步的构建与测试在本机跑 | 用户在 Ultra 上调试并配置网络，要求这段时间不用 Ultra、MacBook 与 Mac mini。 |
| 2026-12-17 | 带标志的 C 记录请求先建 C++ 分区；打印 C++ 页面先建 ObjC 分区 | 自审第 1 轮发现同一请求的答案随两个分区建没建而变，App 的接口缓存会一直留着先答的旧页面；照 0133 的先例让第一次答的就是最终答案。列表与层级查询仍不为认领建分区。 |
| 2026-12-17 | 第 6 步行为清单里那条「仍不解析」改用原有测试的真名 `unknownBaseDoesNotResolve` | 自审第 1 轮发现提案写的名字不存在，照它 `--filter` 会空跑。 |
| 2026-12-17 | 只有内容区解析链接时请求改答 C++；按 C 对象打开的照旧显示 C 页面 | 自审第 3 轮发现 Open Quickly、书签、Find 打开被认领的 C 记录时，页面换成了 C++，标签页与链接却仍按 C 对象处理；这些入口自己的列表本来就把它们当 C 结构体。 |
| 2026-12-17 | 认领规则从根 `AGENTS.md` 挪到 `RuntimeViewerCore/Sources/AGENTS.md` | 根文件已超 64 KiB 上限，规则只管 RuntimeViewerCore。 |
| 2026-12-17 | 「每份定义都判定」的理由改为：留下的那份按有名字的字段选，另一种拼写可能展开了它没展开的模板成员 | 自审第 3 轮发现原理由与代码不符：空字段的拼写在位域检查处就被挡掉，既不保留也不判定。 |
| 2026-12-18 | 换到另一台 Mac 接着做；第 3 轮的 C 记录改答修法落进代码：缓存的请求键带标志，内容区取数接口 `InterfaceProvider` 与缓存的 fetcher 多这个参数 | 上一会话把修法写进文档后被打断，代码没改。标志放进参数而不是另开一条取数路径，测试注入的 provider 照样看得到每一次取数。 |
| 2026-12-18 | 缓存的请求键只对 `.c` 与 `.cPlusPlus` 的对象保留标志 | 只有这两种的答案会随标志变；其余去掉后，点到已显示过的 ObjC 类、Swift 类型仍直接命中缓存，不多问一次引擎。 |
| 2026-12-18 | 实现完成，待用户看过后收尾 | 两个仓库的功能分支已推送，并在本地合进各自的常驻检出（不推送）；第 8 步与检查点 C1 留给 `finish-feature`。 |
| 2026-12-18 | 第 8 步改的六个锁文件更正为 Debug、Distribution、`RuntimeViewerServer.xcodeproj` 的 workspace 与三个包的 | 开源工作区没有被跟踪的锁文件，原文把它列进来是笔误；六个文件与 0133 落地时改的相同。第 8 步原来列的行为名不是任何测试，改为写明只有构建检查。 |
| 2026-12-18 | 不另写使用指南或实现说明；术语表加「认领（encoded record claim）」 | Wiki 的 Reading Interfaces 与 Exporting Interfaces、Core 的模块地图与 `RuntimeViewerCore/Sources/AGENTS.md` 已同批更新；「认领」在代码里叫 claim，与注入的「认领令牌」同名不同义，登记以免混淆。 |
| 2026-12-18 | Implemented，编号 0135 | 用户看过效果后要求收尾；MachOObjCSection 的 `next` 已推送，RuntimeViewer 的锁文件抬到它。 |
