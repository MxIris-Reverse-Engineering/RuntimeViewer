# 0145 - 补齐 Generation Options：C++ 自己的地址选项与 swift-section 已有的 Swift 选项

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-25
- **最后更新**: 2026-12-25
- **所属愿景**: 无
- **关联提案**: [0103](0103-cplusplus-objects.md)（C++ 对象；本提案推翻它「不为 C++ 另加地址开关」的决定）、[0104](0104-multiline-type-formatting.md)（Break Long Types，行宽当时没给界面）、[0111](0111-generation-options-image-overrides.md)（全局选项加镜像覆盖）、[0117](0117-generation-options-toolbar-popover.md)（镜像选项的弹窗）
- **实现分支 / PR**: `feature/generation-options-completion`（已合入 `next`）
- **配套文档**: 无（用法在 Wiki 的 *Settings Reference* 与 *Reading Interfaces*）
- **网页版**: 同目录同名的 `.html`

## 摘要

Generation Options 多一组 **C++**，里面一个 **Print Member Address**，C++ 页面的地址从此由它决定，不再借用 ObjC 的 IMP 地址选项。**Swift** 一组补上 7 个 `swift-section interface` 有而这里没有的选项：导出状态、私有声明的源文件、搬过家的类型、模块选择器、`any` 关键字、协议约束的位置、换行宽度。除 C++ 地址的归属外，默认值都保持现在的输出。

## 动机

- **C++ 地址开着也找不到开关。** C++ 页面的函数、虚函数、变量、typeinfo 与 vtable 早就能带地址，但只在 ObjC 组的 **Add Method IMP Address Comments** 打开时才印。选项名、所在分组和 Wiki 都没提到 C++，实际用的时候会以为 C++ 成员没有地址。
- **Swift 选项不全。** `swift-section interface` 的打印开关里有 6 个在 App 里没有对应的选项，另有换行宽度存进了选项却没有控件（0104 有意暂缓）。要看导出状态、源文件名或 `Swift::Int` 写法，只能退回命令行。

## 前期调研

- **C++ 地址现状**：`RuntimeCPlusPlusSection.interface(for:options:dataMembers:)` 用 `options.objcHeaderOptions.addMethodIMPAddressComments` 建 `CPlusPlusInterfacePrinter(showsAddresses:)`。用 `runtime-viewer-cli interface std::bad_array_new_length --image /usr/lib/libc++abi.dylib` 实测：`--options full` 每个成员都带地址，按 App 当前设置（ObjC 选项关着）一个都没有。
- **上游的开关**：MachOSwiftSection 在本仓库钉住的 `435f5ef8` 上，`SwiftDeclarationPrintConfiguration` 有 `printExportStatus`、`usesModuleSelectors`、`usesExistentialAny`（默认开）、`protocolRequirementPlacement`；`SwiftDeclarationPrinter.setPrivateDeclarationSourceFileProvider(_:)` 接源文件名，`TypeDatabaseMovedTypeModuleResolver` 接搬过家的类型。都是公开接口，不用改上游。
- **ObjC 与注释模板已经齐全**：`ObjCGenerationOptions` 的 11 个开关都有选项；`swift-section` 的注释模板都在 Settings › Transformer 里。
- **Find 语料只印一次**：`RuntimeSwiftSection.corpusPrinter(for:typeNameResolution:)` 用 `GenerationOptions.mcp` 的 Swift 选项印，所有选项组合共用；能用区间标出来的选项（`SwiftVisibilityOption`）搜索时再投影，其余只作用于显示。新增的 6 个开关都不在 `SwiftVisibilityOption` 里。
- **源文件名的代价**：MachOSwiftSection 0074 实测，一次还原整个镜像在 release 里要 14 秒（SwiftUICore）到 46 秒（SwiftUI），Debug 里 30–144 秒；逐个问时，还原不出的每个在 Debug 里 3–4 秒，答案都会记住。
- **搬过家的类型只读 SDK 文本**：MachOSwiftSection 0107 与 swift-type-indexing 0.2.0，搬家记录随平台的第一个批次读入，不经 sourcekitd，也不需要指定模块。

## 提议方案

1. **C++ 选项**：`GenerationOptions` 加 `cPlusPlusInterfaceOptions`，目前只有 `printMemberAddress`，默认关。它管函数、虚函数、变量的地址，以及类头注释里的 typeinfo、metaclass 与 vtable；槽位号与「overrides / inherited」照旧总是印。类里取自 ObjC 类型编码的数据成员由 ObjC 一侧打印，照旧跟 ObjC 选项。
2. **Swift 选项**：加导出状态、私有源文件、搬过家的类型、模块选择器、`any`、协议约束位置六项；换行宽度给出控件，40–500 列，一步 10 列。
3. **只作用于显示**：六项都不进 Find 语料。语料用的 `GenerationOptions.mcp` 让它们保持默认，MCP 与 `runtime-viewer-cli --full` 的 Swift 输出因此不变；`mcp` 的 C++ 地址打开，`--full` 的 C++ 输出也不变。
4. **私有源文件边印边问**：打印器遇到一个 discriminator 问一次，答案记住，不像 `swift-section` 那样先还原整个镜像——一个界面只用到其中几个。
5. **搬过家的类型共用类型索引**：与 Resolve Imported Type Names 同一个数据库。单独打开它时，只为镜像的平台排一个不带模块的批次，不生成任何模块接口。
6. **选项的第三种控件**：`GenerationOption.Control` 加 `number`（字段、范围、步长）。设置页是带输入框的步进器；镜像弹窗是数字加步进器，不放输入框，否则弹窗一打开焦点就落进去并滚动到那一行。

### 非目标

- **文件头注释（`--emit-header`）**：它说的是整个镜像，而这里一页是一个对象；导出时的 README 已经写了镜像信息。
- **补充 apinotes（`--supplementary-apinotes`）**：要在设置里做选文件的列表，不是一个打印开关。
- **C++ 地址画成标签（Comment Tags）**：要给 C++ 打印器加注释结构，另做。
- **MCP 与 `--full` 打开新的 Swift 选项**：会改变已有调用方拿到的文本。

## 改动地图

路径省略 `RuntimeViewerCore/Sources/RuntimeViewerCore/`（记作 `Core/`）与 `RuntimeViewerPackages/Sources/`（记作 `Packages/`）。

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Core/Interfaces/CPlusPlusGenerationOptions.swift` | 新增 | `printMemberAddress`，默认关 | C++ 自己的选项组 | 1 |
| `Core/Interfaces/RuntimeObjectInterface+GenerationOptions.swift` · `GenerationOptions` | 修改 | 加 `cPlusPlusInterfaceOptions`；`mcp` 打开 C++ 地址 | 线上与设置共用这个类型 | 1 |
| `Core/Sections/CPlusPlus/RuntimeCPlusPlusSection.swift`、`CPlusPlusInterfacePrinter.swift` | 修改 | 地址看新选项 | 不再借用 ObjC 选项 | 1 |
| `Core/Interfaces/SwiftGenerationOptions.swift` | 修改 | 六个新字段与 `ProtocolRequirementPlacement` | 新的 Swift 选项 | 2 |
| `Core/Sections/Swift/RuntimeSwiftSection.swift` | 修改 | 四个开关进 `buildPrintConfiguration`；装卸源文件 provider；登记搬家解析器 | 接到打印器 | 2 |
| `Core/TypeNames/RuntimeTypeIndex.swift`、`RuntimeTypeNames.swift` | 修改 | `movedTypeModuleResolution(for:builtSDKVersion:)`、`builtSDKVersion(of:)` | 按镜像编译时的 SDK 判断类型搬没搬 | 2 |
| `Core/Export/RuntimeInterfaceExportMetadata.swift` | 修改 | 导出 README 列出新选项；导出 C++ 时多一节 C++ Interface Options | README 写明按什么选项印的 | 1、2 |
| `Packages/RuntimeViewerSettings/Settings+GenerationOption.swift` | 修改 | 8 个新 case、`Section.cPlusPlus`、`Control.number` | 设置页与弹窗都从这里生成 | 3 |
| `Packages/RuntimeViewerSettingsUI/Components/GenerationOptionsSettingsView.swift` | 修改 | 数字选项的一行 | 换行宽度 | 3 |
| `RuntimeViewerUsingAppKit/…/ImageGenerationOptionsViewController.swift` · `OptionRow` | 修改 | 数字选项的一行；分段与步进控件共用一个 action | 换行宽度 | 3 |
| `RuntimeViewerCoreTests`、`RuntimeViewerSettingsTests` | 新增 / 修改 | 见「落地步骤」的行为清单 | — | 1–3 |
| `Documentations/Wiki/Settings-Reference.md`、`Reading-Interfaces.md`、`ModuleMaps/…/RuntimeViewerCore.md` | 修改 | 新选项、C++ 地址归谁管、只改显示的选项加在哪 | 用户手册与代码同批 | 3 |

## 架构图

```text
Settings.GenerationOption (one case per option)
  Section:  objectiveC | swift | + cPlusPlus
  Control:  toggle | choice | + number(keyPath, range, step)
       |
       v
RuntimeObjectInterface.GenerationOptions
  objcHeaderOptions
  swiftInterfaceOptions            + 6 fields (maximumLineWidth gets a control)
+ cPlusPlusInterfaceOptions        printMemberAddress
       |
       +--> RuntimeCPlusPlusSection
       |      - showsAddresses = objcHeaderOptions.addMethodIMPAddressComments
       |      + showsAddresses = cPlusPlusInterfaceOptions.printMemberAddress
       |
       +--> RuntimeSwiftSection.updateConfiguration          (display printer only)
              + printExportStatus, usesModuleSelectors,
              +   usesExistentialAny, protocolRequirementPlacement -> print configuration
              + printPrivateDeclarationSourceFiles -> PrivateDiscriminatorSourceFileIndex
              + resolvesMovedTypeModules -> RuntimeTypeIndex.movedTypeModuleResolution

RuntimeSwiftSection.corpusPrinter  <- GenerationOptions.mcp (all six at their defaults)
```

## 界面原型图

设置页 Settings › Generation Options，Swift 组末尾与新的 C++ 组：

```text
┌─ GenerationOptionsSettingsView : View ───────────────────┐
│ Swift                                                    │
│   ...                                                    │
│ + Print Export Status                             [ ]    │
│ + Print Private Source Files                      [ ]    │
│ + Resolve Moved Type Modules                      [ ]    │
│ + Use Module Selectors                            [ ]    │
│ + Use Existential Any                             [x]    │
│ + Protocol Requirements   [Where Clause|Associated Types]│
│ + Maximum Line Width                          [100] [^v] │
│ + C++                                                    │
│ + Print Member Address                            [ ]    │
└──────────────────────────────────────────────────────────┘
```

镜像弹窗用同一份选项清单，数字那一行的层级：

```text
  ImageGenerationOptionsViewController : BaseViewController
    ScrollView
      VStackView (options)
~       OptionRow.view : HStackView
+         titleLabel : Label
+         valueLabel : Label          value: options[keyPath: number.keyPath]
+         stepper : NSStepper         action: controlChanged(_:)
          revertButton : NSButton
```

## 详细设计

```swift
public struct CPlusPlusGenerationOptions: Sendable, Equatable, Hashable {   // @Codable
    public var printMemberAddress: Bool                                      // false
}

// SwiftGenerationOptions
public enum ProtocolRequirementPlacement: String { case protocolWhereClause, associatedTypes }
public var printExportStatus: Bool                                           // false
public var printPrivateDeclarationSourceFiles: Bool                          // false
public var resolvesMovedTypeModules: Bool                                    // false
public var usesModuleSelectors: Bool                                         // false
public var usesExistentialAny: Bool                                          // true
public var protocolRequirementPlacement: ProtocolRequirementPlacement        // .protocolWhereClause

// Settings.GenerationOption.Control
case number(Number)      // keyPath, range, step; set(_:in:) clamps to the range
```

- **清缓存**：四个打印开关进打印配置，配置变了自然清掉已印好的界面。源文件 provider 与搬家解析器不在配置里，`updateConfiguration` 各自记下装没装、是类型索引的第几代，变了才重装并清缓存，与已有的类型名解析器同一做法。
- **等不等类型索引**：搬家解析与 Resolve Imported Type Names 一样，显示不等，批次做完后引擎广播 `.typeNamesResolved`，页面重印；`waitsForTypeIndex` 的调用方等到批次做完。

## 影响

### 用户可见变化

- C++ 页面的地址改由 C++ 组的 **Print Member Address** 控制。**原来靠打开 Add Method IMP Address Comments 看 C++ 地址的，要再打开这一项。**
- Swift 组多 7 行，C++ 组 1 行；镜像弹窗同样多出这些行，都能单独覆盖。
- 导出的 README 多出新选项；导出 C++ 时多一节 C++ Interface Options。

### 可发现性

在 Settings › Generation Options 与工具栏的 Generation Options 弹窗里。除 Use Existential Any 外默认关闭，默认输出不变。

### 数据与配置兼容

- 旧的 `settings.json` 缺新键时取默认值，不迁移：C++ 地址不从 ObjC 选项继承。
- 旧版本的设备或注入载荷忽略新键，C++ 地址仍按 ObjC 选项印，新的 Swift 选项不起作用。

### 平台与最低版本

搬过家的类型要读 SDK，只在 Mac 上、且装了 Xcode 或 Command Line Tools 时有效；引擎在设备或注入进程里时不起作用。

## 落地步骤

1. **C++ 选项** —— 改动地图标 1 的各行
   - 行为：C++ 地址只看 `printMemberAddress`；只开 ObjC 的 IMP 地址时 C++ 页面没有地址；`mcp` 打开 C++ 地址；旧设置解码后 C++ 地址为关；只有导出 C++ 时 README 才有 C++ 一节
2. **Swift 选项** —— 标 2 的各行
   - 行为：模块选择器只在打开时写 `::`；`any` 关掉后消失；约束能放在协议或 associatedtype 上；未导出成员带 `not exported`，注释结构里能认出；私有声明带源文件名，关掉后恢复原文；没有类型索引的进程里搬家选项不改文本；读得出镜像编译时的 SDK 版本；`mcp` 里六项都是默认值
3. **设置与文档** —— 标 3 的各行
   - 行为：每个选项恰好对应一个编码字段，没有字段缺选项；数字选项不越界、默认值在范围内；三组列出全部选项

## 实测结果

端到端核对用独立运行的 `runtime-viewer-cli … --options app`，从单独目录里的 `settings.json` 读选项（macOS 27.2）：

| 选项 | 在哪核对 | 看到什么 |
|---|---|---|
| C++ Print Member Address | libc++abi 的 `std::bad_array_new_length`，ObjC 的 IMP 地址关着 | typeinfo、vtable、虚函数与构造函数都带地址 |
| Resolve Moved Type Modules | `Charts.MarkDimension`，Resolve Imported Type Names 关着 | `CoreGraphics.CGFloat` 变成 `CoreFoundation.CGFloat` |
| Use Module Selectors | `Charts.MarkDimension` | `CoreGraphics::CGFloat` |
| Use Existential Any 关掉 | Charts 的 160 个类型 | 17 个类型的 `any` 去掉 |
| Protocol Requirements | `Charts.ChartContent` | `where Self.Body: Charts.ChartContent` 变成 `associatedtype Body: Charts.ChartContent` |
| Print Export Status、Print Private Source Files | `Foundation.__JSONEncoder` | 未导出成员带 `not exported`；类型上方写着 `JSONEncoder.swift` |

- **shared cache 里的框架常常没有 `not exported`**：Charts 的 160 个类型一处都没有，`swift-section interface --emit-export-status` 印整个 Charts 也是 0 处。
- **测试**（相关套件，没有跑全套）：RuntimeViewerCore 开源配置 279 项、官方配置 194 项，RuntimeViewerPackages 40 项，命令行工具 145 项，都通过。iOS 编了共用的设置页。
- **App 用换过版本的 swift-disassembler 编过**：官方 Debug 工作区锁着的 `28ebf041` 太旧，`next` 的交叉引用代码编不过（见 0144 的决策日志），在源码副本里换成 `a6704c31` 后通过，仓库的锁文件没动。
- **界面没有截图核对**：设置页与弹窗只验证编得过。

## 后续项

- **C++ 地址画成标签**：Comment Tags 打开时 ObjC 与 Swift 的地址是彩色标签，C++ 仍是注释文字；要先给 `CPlusPlusInterfacePrinter` 加注释结构。
- **私有源文件一次问完**：边印边问时，每个还原不出的 discriminator 都要搜一遍全部候选；先收齐一个对象用到的再问，可以合成一遍。等实际用起来觉得慢再做。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-25 | Created as Draft | 查看 C++ 成员地址时发现开关藏在 ObjC 组里，并要求把 swift-section 的选项补齐；两件事改同一处，合成一份。 |
| 2026-12-25 | C++ 地址用独立选项，不再跟 ObjC | 用户在「独立选项」「独立选项加标签样式」「不改代码」里选定；推翻 0103「共用 `addMethodIMPAddressComments` 足够」的判断，因为实际用时找不到它。 |
| 2026-12-25 | 7 个 Swift 选项全加 | 用户选定；文件头注释与补充 apinotes 不搬，理由见「非目标」。 |
| 2026-12-25 | 旧设置不把 ObjC 选项的值带给 C++ | 两者从此独立，带过去只对开着 ObjC 选项的人有用，却要为一个布尔值写迁移。 |
| 2026-12-25 | 可选工序都没用 | 改动小，方案没有技术未知。 |
| 2026-12-25 | Implemented | 用户批准收尾，随 v3.1.0-beta.1 发布。界面还没有人看过，用户同意有问题在后面的 beta 里修。不另写指南：用法在 Wiki；没有新术语。 |
