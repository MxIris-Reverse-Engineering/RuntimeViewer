# 0125 - 侧栏镜像列表的智能展开

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-09
- **最后更新**: 2026-12-09
- **所属愿景**: 无
- **关联提案**: [0123 侧边栏刷新与过滤提速](0123-sidebar-outline-refresh-performance.md)（逐层批量展开 `expandLevelByLevel` 的来历）、[0086 补全右键菜单](0086-context-menus.md)（镜像行的 Open 与双击同义）
- **实现分支 / PR**: `feature/sidebar-smart-folder-expansion`（从 `next` 切出，worktree `.worktrees/RuntimeViewer-SidebarSmartFolderExpansion`）
- **配套文档**: 使用指南 —— 用户手册 [Browsing Images and Objects](../Wiki/Browsing-Images-and-Objects.md)；不另写实现说明（规则写在 `smartExpansionItems` 的文档注释里）
- **网页版**: 同目录同名的 `.html`

## 摘要

侧栏镜像列表（目录页与书签页）里，双击或回车一个收起的文件夹行时，不再按 Settings › General › Sidebar
Max Expansion Depth 递归展开固定层数，而是看这一行是什么：**普通文件夹只展开它自己这一层**，露出下面的每一项
（双击 `Frameworks` 露出全部 framework，不顺带展开它们）；**bundle**（`.framework`、`.app`、`.xpc`、`.bundle` 等
`RuntimeImageKind` 认得的 bundle）**展开它里面的全部普通文件夹，到二进制或嵌套 bundle 为止**——
`Versions/A/<二进制>` 露出来，`Frameworks`、`XPCServices`、`PlugIns` 这些文件夹也展开，露出其中的嵌套 bundle，
嵌套 bundle 本身不顺带展开，要看再双击它。已展开的行双击照旧收起。展开深度这个设置随之删除。规则写在 AppCore，
由单元测试覆盖；视图层只负责把 ViewModel 给出的行逐层批量展开。

## 动机

双击文件夹现在按固定深度递归展开（默认 3 层），一个数字套在两种需求完全不同的行上，两头都不对：

- **普通文件夹展开太多。** macOS 的 `/System/Library/Frameworks` 有 340 个 framework（本机
  `ls /System/Library/Frameworks | wc -l` → 340）。双击 shared cache 树里的 `Frameworks`，3 层把每个
  `X.framework`、它的 `Versions`、`Versions` 下的 `A`/`C` 都展开，列表一下子多出一千多行，想找的
  framework 被埋在里面。用户要的只是「露出下面全部 framework」。
- **bundle 展开得不够、也不准。** macOS 的 framework 是深结构：`AppKit.framework/Versions/C/AppKit`
  从 framework 数起正好 3 层，所以二进制刚好露出来；可嵌套的东西都在第 4 层以下——
  `CoreServices.framework/Versions/A/Frameworks/` 下有 9 个子 framework（AE、CarbonCore、LaunchServices……），
  `WebKit.framework/Versions/A/XPCServices/` 下是 `com.apple.WebKit.WebContent.xpc` 等 XPC service
  （均为本机磁盘实查），固定 3 层看不到它们。反过来，iOS 的 framework 是扁平结构
  （`UIKit.framework/UIKit`），3 层又多余。
- 加大深度只会让第一种更糟，调小深度让第二种更糟；把深度交给用户调，也只是在两种错之间选一种。

问题在于「展开多少」该由这一行是什么来决定，而不是一个全局数字。节点是普通文件夹还是哪种 bundle，代码里早就
判断好了（`RuntimeImageKind`，镜像种类图标用的就是它），直接拿来用即可。

## 前期调研

- **现状代码怎么走的**
  - 双击与回车走同一条路：`SidebarRootViewController.setupBindings(for:)` 把
    `outlineView.rx.modelDoubleClicked()` 与 `returnPressedRelay` 合并成 `Input.clickedNode`
    （`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Sidebar/Root/SidebarRootViewController.swift`）。
  - `SidebarRootViewModel.transform(_:)` 对非叶子行发出 `Output.toggleExpansion: Signal<(item:, maxDepth:)>`，
    `maxDepth` 取 `settings.general.sidebarMaxExpansionDepth`
    （`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Sidebar/Root/SidebarRootViewModel.swift:275`、`:328-334`）。
  - 视图控制器收到后：已展开就 `collapseItem(_:)`，否则 `expandItem(_:toDepth:)`。后者是
    `RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/NSOutlineView+ExpandToDepth.swift` 里对 `NSOutlineView`
    的扩展，沿 data source 递归、**一个一个地** `expandItem(_:)`，不在行更新批次里。它只有这一个调用方。
  - 目录页 `SidebarRootDirectoryViewController` 与书签页 `SidebarRootBookmarkViewController` 共用这个基类，
    ViewModel 也是同一个基类 `SidebarRootViewModel` 的子类，所以两页行为一致。
  - iOS 的 `RuntimeViewerUsingUIKit/.../Sidebar/SidebarRootViewController.swift` 只传 `clickedNode`，不消费
    `toggleExpansion`（`grep toggleExpansion RuntimeViewerUsingUIKit` 无结果）。
- **节点是什么已经判断好了**：`RuntimeImageKind(node:)`
  （`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/RuntimeImage/RuntimeImageKind.swift`）——叶子是文件
  （`.dynamicLibrary` / `.image`）；非叶子按扩展名不分大小写认 bundle：`.framework`、`.application`、
  `.applicationExtension`、`.xpcService`、`.systemExtension`、`.kernelExtension`、`.preferencePane`、
  `.screenSaver`，以及 `bundleExtensions` 里列全的其余 bundle 后缀（`.bundle`、`.plugin`、`.platform`……）；
  其余目录一律 `.folder`。`RuntimeImageNode.kind` 是它的便捷属性。
- **树里有什么**：`RuntimeImageNode.rootNode(for:name:startingAt:)` 每个路径成分一个节点，树里只有通往镜像的
  路径。shared cache 的路径是真实路径（`Versions/C/AppKit`），文件模式扫描目录时跳过符号链接
  （`RuntimeDirectoryImageScanner.swift:11` 起的注释：`Versions/Current` 不列），所以一个 framework 下不会出现
  `Current` 与顶层同名二进制这类重复项。各类根节点的名字：shared cache 的组、`Others`、文件模式打开的文件
  （`file.displayName`，即 `lastPathComponent`，打开 `Xcode.app` 时根就叫 `Xcode.app`，是 bundle）、
  shared cache 文件（`"<平台> dyld cache (<架构>)"`，扩展名不是 bundle 后缀，算文件夹）。
- **批量展开已有现成代码**：`StatefulOutlineView` 私有的 `expandLevelByLevel(_:)`（提案 0123 引入）——每一层
  一次 `beginUpdates()` / `endUpdates()`，只展开当前已经有行的项，因为「一项只有在它上面的行展开后才有行，
  才能展开」（`RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/StatefulOutlineView.swift` 的
  `// MARK: - Expanding Many Rows`）。0123 实测：2 万行里展开 540 项，逐个展开 85 ms，批内 9.8 ms。
- **展开深度设置的来历**：commit `80edfeac`（2026-05-23）为防双击 shared cache 根时递归展开整棵树卡死主线程
  而加，没有提案。它只在三处出现：`Settings.General.sidebarMaxExpansionDepth`（`@Default(3)`）、设置页
  `GeneralSettingsView` 的「Sidebar」一节（这一节只有它一项）、`SettingsPersistenceTests`。用户手册有三处写到它：
  `Browsing-Images-and-Objects.md`、`Settings-Reference.md`、`Troubleshooting.md` 的「Double-Clicking a Folder
  Pauses the App」。
- **设置文件的兼容**：`Settings` 用 MetaCodable 的 `@Codable`，解码只读声明过的键（推测，未实测；步骤 3 用一条
  解码旧 `settings.json` 的测试锁住）。旧版本读新文件时缺这个键，取 `@Default(3)`。

## 提议方案

### 规则

双击或回车一个**收起的非叶子行**时，展开哪些行由这一行的种类决定（`RuntimeImageKind(node:)`）：

| 这一行是 | 展开 | 例子 |
|---|---|---|
| 普通文件夹（`.folder`，含名字不带 bundle 扩展名的根节点：shared cache 的组、`Others`、文件夹或 dyld cache 文件的根） | 只展开它自己 | `Frameworks` → 露出 340 个 framework，不顺带展开 |
| bundle（任何非 `.folder` 的非叶子，含文件模式打开的 bundle 的根，如 `Xcode.app`） | 它自己，加上它下面的每一个普通文件夹，遇到嵌套 bundle 就停 | `AppKit.framework` → `Versions`、`C` 展开，露出 `AppKit` |

已展开的行双击照旧只收起它自己。叶子（镜像）照旧打开。

bundle 的规则不按名字认 `PlugIns`、`XPCServices`、`Frameworks`：它们本来就是 bundle 里的普通文件夹，规则自然把
它们展开；`Contents/MacOS`、`Library/LoginItems`、`SharedFrameworks`、`Helpers` 这类同样如此。嵌套 bundle
（`LaunchServices.framework`、`com.apple.WebKit.WebContent.xpc`、`.appex`）只露出一行、不顺带展开（之前展开过的行，AppKit 收起父行时会记住它的展开状态，再展开父行时照旧展开），一次双击只
展开一个 bundle 自己的内容，不递归进下一个 bundle。

展开后的样子：

```text
▾ CoreServices.framework              ← double-clicked
  ▾ Versions
    ▾ A
        CoreServices                  ← the framework's own binary
      ▾ Frameworks                    ← plain folder inside the bundle: expanded
        ▸ AE.framework                ← nested bundle: shown, collapsed
        ▸ CarbonCore.framework
        ▸ LaunchServices.framework
        …

▾ WebKit.framework                    ← double-clicked (macOS, file mode)
  ▾ Versions
    ▾ A
        WebKit
      ▾ Frameworks
        ▸ WebCore.framework
      ▾ XPCServices
        ▸ com.apple.WebKit.WebContent.xpc
        ▸ com.apple.WebKit.Networking.xpc

▾ UIKit.framework                     ← double-clicked (iOS: flat bundle)
    UIKit
```

过滤时整棵树本来就全展开（`StatefulOutlineView` 的 `.filtering` 状态），规则只按当前可见的子行
（`SidebarRootCellViewModel.children`，过滤后的）计算，与现在一样不另做处理。

### 删除展开深度设置

规则不再有可调的数字，`Settings.General.sidebarMaxExpansionDepth` 与设置页的「Sidebar」一节一并删除；用户手册里
写到它的三处随之改写：浏览一页改写双击的说明，设置参考删掉这一行，排障一条改写成 ⌥-点击展开三角的版本
（⌥-点击仍会递归展开全部子孙）。设置文件里残留的旧键解码时忽略。

### 不设上限

不给 bundle 的展开加深度或行数上限（先质疑实现再设上限）：设置当初防的是「双击 shared cache 根递归整棵树」，
而根现在是普通文件夹，只展开一层；bundle 只展开到嵌套 bundle 为止，展开量就是这个 bundle 自己的文件夹数。
最大的情形是在文件模式里打开 `Xcode.app` 再双击它的根，`Contents/Developer` 下的工具链文件夹会一起展开——
这正是「露出这个 bundle 的全部二进制」，而且走逐层批量展开（每层一次行更新，0123 的数据：540 项 9.8 ms）。

### 非目标

- 不改点击展开三角（AppKit 默认只展开一层）与 ⌥-点击展开三角（AppKit 展开全部子孙）的行为。
- 不做「单子文件夹链自动连开」（比如 `usr` 下只有 `lib` 时一并展开）这类紧凑文件夹行为。
- 不改 iOS、visionOS 的侧栏（它们不消费 `toggleExpansion`）。
- 不改对象列表（`SidebarRuntimeObject…`）、Find 结果、Report、批量导出镜像选择等其他大纲的展开。
- 不按目录名硬编码要展开的文件夹，也不读 bundle 的 `Info.plist` 找主二进制（树里没有它）。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Sidebar/Root/SidebarRootCellViewModel+SmartExpansion.swift` · `SidebarRootCellViewModel.smartExpansionItems` | 新增 | 按规则返回要展开的行，自己在前、父在子前；internal，App 层只经 `Output.toggleExpansion` 拿到结果 | 规则放在 AppCore，可单测 | 1 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/SidebarRootSmartExpansionTests.swift` | 新增 | 规则的单元测试（文件夹、深/扁平 framework、嵌套 bundle、App、叶子、顺序） | 锁住规则 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Sidebar/Root/SidebarRootViewModel.swift` · `Output.toggleExpansion` | 修改 | 元组从 `(item:, maxDepth: Int)` 改成 `(item:, itemsToExpand: [SidebarRootCellViewModel])`，取 `item.smartExpansionItems` | 不再读深度设置 | 2 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/SidebarRootViewModelTests.swift` · `clickingFolderTogglesExpansion` | 修改 | 断言 `itemsToExpand` 而不是 `maxDepth` | 跟上输出的新形状 | 2 |
| `RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/StatefulOutlineView.swift` · `expandItems(_:)` | 新增 | 公开方法，把给定的项交给已有的 `expandLevelByLevel(_:)` | 复用逐层批量展开，视图控制器不再一个个展开 | 2 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/StatefulOutlineViewExpandItemsTests.swift` | 新增 | 嵌套项不论顺序都展开、每层一次行更新（数 `beginUpdates()`）；同层的行一次行更新；不在树里的项被跳过 | 锁住批量展开 | 2 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Sidebar/Root/SidebarRootViewController.swift` | 修改 | `toggleExpansion` 收到后：已展开则收起，否则 `outlineView.expandItems(itemsToExpand)` | 接上新输出 | 2 |
| `RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/NSOutlineView+ExpandToDepth.swift` | 删除 | 整个文件 | 唯一调用方已不用，死代码 | 2 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettings/Settings+Types.swift` · `Settings.General.sidebarMaxExpansionDepth` | 删除 | 属性与文档注释 | 规则不再有可调数字 | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettingsUI/Components/GeneralSettingsView.swift` | 修改 | 删掉「Sidebar」一节（只有这一项） | 同上 | 3 |
| `RuntimeViewerPackages/Tests/RuntimeViewerSettingsTests/SettingsPersistenceTests.swift` | 修改 | `general` 的覆盖项改用 `terminatesAfterLastWindowClosed`；删掉默认值断言里的这一行；新增一条解码带旧键的 `settings.json` 的测试 | 跟上删除，并锁住旧文件兼容 | 3 |
| `Documentations/Wiki/Browsing-Images-and-Objects.md` | 修改 | 双击文件夹一段改写成新规则 | 用户手册与行为同批 | 4 |
| `Documentations/Wiki/Settings-Reference.md` | 修改 | 删掉 Sidebar Max Expansion Depth 一行 | 设置已删 | 4 |
| `Documentations/Wiki/Troubleshooting.md` | 修改 | 「Double-Clicking a Folder Pauses the App」改写成「Expanding a Folder Pauses the App」：起因换成 ⌥-点击展开三角，解法换成双击 | 双击不再递归展开整棵树、深度设置已删；⌥-点击仍会，手册正文又教了它 | 4 |
| `Documentations/KnownIssues/2026-12-09-sidebar-smart-folder-expansion-review-findings.md`、`Documentations/KnownIssues/README.md` | 新增 / 修改 | 自审的发现与裁决（`SE.<N>`） | 已裁决清单 | 5 |
| `Documentations/Evolutions/0125-sidebar-smart-folder-expansion.md`、`.html`、`Evolutions/README.md`、`Documentations/README.md` | 新增 / 修改 | 本提案、网页版与两处索引 | 提案制 | 0 / 4 |

## 架构图

改了什么：

```text
RuntimeViewerAppCore
  SidebarRootCellViewModel
+   smartExpansionItems: [SidebarRootCellViewModel]        (+SmartExpansion.swift)
  SidebarRootViewModel.Output
-   toggleExpansion: Signal<(item, maxDepth: Int)>
+   toggleExpansion: Signal<(item, itemsToExpand: [SidebarRootCellViewModel])>
  RuntimeImageKind(node:)                                   (kept, now also read here)

RuntimeViewerUI
  StatefulOutlineView
+   expandItems(_:)  ──▶ expandLevelByLevel(_:)             (existing, private)
- NSOutlineView.expandItem(_:toDepth:)                      (file removed)

RuntimeViewerSettings / RuntimeViewerSettingsUI
- Settings.General.sidebarMaxExpansionDepth
- GeneralSettingsView "Sidebar" section
```

双击一行的流程：

```text
double-click / Return on a row
└─ SidebarRootViewController: Input.clickedNode
   └─ SidebarRootViewModel.transform
      ├─ leaf    → selectionRouter.trigger(.switchImage(node))            (unchanged)
      └─ folder/bundle
-        → toggleExpansion(item, settings.general.sidebarMaxExpansionDepth)
+        → toggleExpansion(item, item.smartExpansionItems)
            └─ smartExpansionItems
               ├─ kind == .folder → [item]
               └─ bundle          → item + plain folders below it, stop at nested bundles
   └─ SidebarRootViewController
      ├─ isItemExpanded(item) → collapseItem(item)                         (unchanged)
-     └─ expandItem(item, toDepth: maxDepth)      one by one, no row update
+     └─ outlineView.expandItems(itemsToExpand)   one row update per tree level
```

## 详细设计

### 规则（AppCore）

```swift
// SidebarRootCellViewModel+SmartExpansion.swift
import RuntimeViewerCore

extension SidebarRootCellViewModel {
    /// The rows a double-click on this collapsed row expands, this row first and every row before its
    /// children: a plain folder expands itself alone, showing what is in it; a bundle also expands every
    /// plain folder inside it — `Versions/A`, `Contents/MacOS`, `Frameworks`, `XPCServices`, `PlugIns` —
    /// down to its binaries and to the bundles nested in it, which it lists without expanding. A row
    /// expanded before keeps its state, as AppKit keeps it under a collapsed row. Empty for a leaf.
    ///
    /// Follows the children the row shows (`children`, the filtered ones while a filter is on).
    var smartExpansionItems: [SidebarRootCellViewModel] {
        guard !isLeaf else { return [] }
        guard node.kind != .folder else { return [self] }
        var expandedItems: [SidebarRootCellViewModel] = []
        var pendingItems: [SidebarRootCellViewModel] = [self]
        while let item = pendingItems.popLast() {
            expandedItems.append(item)
            let plainFolders = item.children.filter { !$0.isLeaf && $0.node.kind == .folder }
            pendingItems.append(contentsOf: plainFolders.reversed())
        }
        return expandedItems
    }
}
```

深度优先、先序，所以每个父行都排在它的子行前面，同层保持列表的顺序（`children` 已按名字排好）。`node.kind`
按 `RuntimeImageNode` 自己的子节点判断叶子，与 `SidebarRootCellViewModel.isLeaf`（过滤后的子行）可能不同：
过滤掉全部子行的文件夹在这里不会被加入（`!$0.isLeaf` 先挡住），也就不会展开一个空行。

### ViewModel 输出

```swift
@MemberwiseInit(.public)
public struct Output {
    // …
    /// A row the user double-clicked or pressed Return on that is not an image: the view collapses
    /// `item` when it is expanded and otherwise expands `itemsToExpand` (`smartExpansionItems`).
    public let toggleExpansion: Signal<(item: SidebarRootCellViewModel, itemsToExpand: [SidebarRootCellViewModel])>
}

// transform(_:)
toggleExpansion: input.clickedNode
    .filter { !$0.isLeaf }
    .map { (item: $0, itemsToExpand: $0.smartExpansionItems) }
    .asSignal(onErrorSignalWith: .empty()),
```

`compactMap` 与 `[weak self]` 不再需要：输出不再读 `settings`。

### 批量展开（RuntimeViewerUI）

```swift
// StatefulOutlineView, under // MARK: - Expanding Many Rows
/// Expands `items`, in whatever order they come, in one row update per level of the tree
/// (`expandLevelByLevel(_:)`), never one row at a time. An item has a row, and so can be
/// expanded, only once every item above it is expanded: an item below a collapsed row that is
/// not among `items`, or one no longer in the tree, is left out.
public func expandItems<Item: Hashable>(_ items: some Sequence<Item>) {
    expandLevelByLevel(Set(items.map { AnyHashable($0) }))
}
```

`expandLevelByLevel(_:)` 不改：它每一轮在行表里找出「有行且待展开」的项，在一次行更新里展开，直到没有剩下的项
或这一轮一项也找不到。调用方顺序无关，所以参数用集合语义即可；元素对任意 `Hashable` 泛型，调用方直接传
`[SidebarRootCellViewModel]`，不必先转成 `AnyHashable`。`SidebarRootCellViewModel` 是 `NSObject`，按身份哈希。展开会照常触发 `StatefulOutlineView` 的展开状态持久化（autosave），与逐个展开时一样。

### 视图控制器

```swift
output.toggleExpansion
    .emitOnNextMainActor { [weak self] item, itemsToExpand in
        guard let self else { return }
        if outlineView.isItemExpanded(item) {
            outlineView.collapseItem(item)
        } else {
            outlineView.expandItems(itemsToExpand)
        }
    }
    .disposed(by: rx.disposeBag)
```

### 设置

删 `Settings.General.sidebarMaxExpansionDepth`。`Settings.accessPersistedValues()` 按顶层属性读（`general`），
不用改。`SettingsPersistenceTests.persistedProperties` 里 `general` 那一项改成
`apply: { $0.general.terminatesAfterLastWindowClosed = true }`（默认 `false`），新增一条测试：解码一份
`general` 里仍带 `"sidebarMaxExpansionDepth": 7` 的 JSON，解码成功、其余值照读。

## 替代方案考量

- **按目录名硬编码**（展开到主二进制的路径，再加 `PlugIns` / `XPCServices` / `Frameworks`）：否。树里没有
  `Info.plist`，找不到 `CFBundleExecutable`，只能猜；名字也列不全（`SharedFrameworks`、`Library/LoginItems`、
  `Helpers`、`Contents/Library/…`）。「bundle 里的普通文件夹都展开、到嵌套 bundle 为止」不靠名字，且覆盖上面
  所有情形。
- **嵌套 bundle 也一起展开到二进制**：否。一次双击会递归进 `Xcode.app` 这类大 bundle 的每个 framework 与插件，
  回到「全部递归展开」，正是要去掉的；一次只展开一个 bundle 的内容，可预测，想看嵌套的再双击。
- **保留深度设置，做成「智能 / 按深度」两种模式**：否。深度模式的两头问题（见动机）没有哪种用户会想要；多一个
  设置只增加说明成本。要一次展开全部子孙，⌥-点击展开三角仍可用（AppKit 自带）。
- **保留深度作为智能展开的上限**：否。智能规则本身已有界（文件夹一层、bundle 到嵌套 bundle 为止），上限只会在
  深 bundle 里把二进制截在外面，又回到「展开得不够」。
- **规则写在视图控制器里，沿 data source 判断**：否。AppCore 的规则能在没有界面的测试里驱动，视图层只执行。
- **沿用 `expandItem(_:toDepth:)` 的逐个展开**：否。逐个展开每次都重建下面的行，代价是行数乘展开次数
  （0123 的数据）；`expandLevelByLevel(_:)` 已有，公开出来即可。

## 影响

### 用户可见变化

- 双击或回车镜像列表里收起的普通文件夹：只展开一层（以前递归 3 层）。
- 双击或回车收起的 bundle：展开到它自己的全部二进制，`Frameworks`、`XPCServices`、`PlugIns` 等文件夹展开、
  露出嵌套 bundle（以前固定 3 层，深处的嵌套 bundle 看不到）。
- 双击已展开的行仍是收起；点击展开三角、⌥-点击展开三角不变。
- 设置页 General 里的「Sidebar › Sidebar Max Expansion Depth」消失。习惯「双击一次展开多层」的用户：bundle 已经
  自动展开到二进制；要一次展开文件夹下的全部子孙，⌥-点击展开三角。
- 目录页与书签页一致；iOS、visionOS 不变。

### 可发现性

行为随双击生效，无开关、默认即新行为。用户手册 *Browsing Images and Objects* 改写双击一段。

### 数据与配置兼容

- 旧 `settings.json` 里的 `general.sidebarMaxExpansionDepth` 解码时忽略，不报错、不丢别的设置（步骤 3 的测试锁住）；
  下次保存时这个键不再写出。
- 降级到旧版本读新文件：缺这个键，取默认 3，行为回到旧版。
- 展开状态的 autosave 键与格式不变。

### 平台与最低版本

只改 macOS 的侧栏；最低系统版本不变。

### 发布

无新权限、entitlement 或隐私清单条目；不影响公证与 Sparkle。

## 落地步骤

1. **智能展开的规则**（已完成） —— 改动地图第 1、2 行
   - 行为：`plainFolderExpandsOnlyItself`
   - 行为：`rootGroupExpandsOnlyItself`
   - 行为：`bundleNamedRootExpandsAsABundle`
   - 行为：`versionedFrameworkExpandsFoldersDownToItsBinary`
   - 行为：`frameworkExpandsNestedBundleFoldersButNotNestedBundles`
   - 行为：`flatFrameworkExpandsOnlyItself`
   - 行为：`applicationExpandsContentsMacOSFrameworksPlugInsAndXPCServices`
   - 行为：`parentsComeBeforeTheirChildren`
   - 行为：`leafExpandsNothing`
   - 行为：`folderWhoseChildrenAreAllFilteredOutIsNotExpanded`
   - 行为：`nestedBundleExpandsDownToItsOwnBinary`
2. **ViewModel 输出、批量展开与视图接线**（已完成） —— 改动地图第 3–8 行
   - 行为：`clickingFolderTogglesExpansionWithItsSmartExpansionItems`
   - 行为：`clickingFrameworkTogglesExpansionDownToItsBinary`
   - 行为：`expandItemsExpandsNestedItemsInOneRowUpdatePerLevel`
   - 行为：`expandItemsExpandsSiblingsInOneRowUpdate`
   - 行为：`expandItemsSkipsItemsNotInTheTree`
3. **删除展开深度设置**（已完成） —— 改动地图第 9–11 行
   - 行为：`eachPersistedPropertyPersistsOnItsOwn`（`general` 一项改用 `terminatesAfterLastWindowClosed`）
   - 行为：`decodingSettingsWithTheRemovedExpansionDepthKeySucceeds`
4. **用户手册与提案收尾**（已完成） —— 改动地图第 12–15 行
   - 行为：Wiki 三处与新行为一致，`Settings-Reference.md` 不再列这个设置；本提案登记两处索引

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章** —— 不需要：规则在 `smartExpansionItems` 的文档注释与本提案里说清，用户侧的使用说明就是用户手册改写的那一段（已登记为配套文档）。
- **有没有引入新术语** —— 没有：「智能展开」只是这个功能的称呼，代码里叫 `smartExpansionItems`，不进术语表。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-09 | Created as Draft | 用户要求双击文件夹按种类展开：普通文件夹只露出下一层，framework 等 bundle 展开到二进制，并展开其中的 PlugIns、XPCServices、Frameworks。 |
| 2026-12-09 | 可选工序 | 带验收、独立方案对比、做小实验都没用。 |
| 2026-12-09 | 自定的假设 | 嵌套 bundle 只露出、不展开；按种类而非目录名判断；删除展开深度设置；不设展开上限。均写进简报，待用户确认。 |
| 2026-12-09 | Accepted | 用户批准，开始实现；嵌套 bundle 只露出、删除展开深度设置两条假设经用户确认。实现方式：在当前会话里做，不带验收。 |
| 2026-12-09 | `expandItems(_:)` 的签名 | 详细设计写的是 `some Sequence<AnyHashable>`，实现改成对 `Hashable` 元素泛型：`[SidebarRootCellViewModel]` 不能直接当 `Sequence<AnyHashable>` 传，泛型让调用点不必逐个转换。行为不变；文档注释也写明项按任何顺序给都行（`expandLevelByLevel(_:)` 本来就逐层找有行的项），调用方不必父在前。 |
| 2026-12-09 | 补一条规则测试 | 第 1 步多了 `nestedBundleExpandsDownToItsOwnBinary`：双击嵌套 bundle 时它按同一规则展开到自己的二进制，提案「规则」一节说过「要看再双击它」，补测试锁住。第 3 步的持久化覆盖沿用已有的 `eachPersistedPropertyPersistsOnItsOwn`，不另建同义测试。 |
| 2026-12-09 | 收尾两项判断 | 配套文档：使用说明就是用户手册改写的那一段，不另写实现说明；新术语：无。 |
| 2026-12-09 | 自审第 1 轮 | 独立审查 5 条（2 一般、3 建议），全部修掉，记进 [已裁决清单](../KnownIssues/2026-12-09-sidebar-smart-folder-expansion-review-findings.md)（SE.1–SE.5）：网页版跟上提案；`smartExpansionItems` 改成 internal；手册不再说子行「保持收起」（之前展开过的行 AppKit 会记住）；补上收尾两项判断；排障条目改写成 ⌥-点击展开三角的版本，而不是整条删掉。 |
| 2026-12-09 | 自审第 2 轮 | 第一部分 clean、3 条建议；复核 R1 时发现 SE.3 的横向排查漏了两处（提案详细设计里的注释、提案索引的摘要），补上（SE.6）。建议里修两条：测试用数 `beginUpdates()` 的子类锁住「每层一次行更新」（SE.8，测试改名为 `expandItemsExpandsNestedItemsInOneRowUpdatePerLevel`，加 `expandItemsExpandsSiblingsInOneRowUpdate`），提案里 `expandItems(_:)` 的注释写明不必父在前（SE.9）；不修一条：收起已展开的行时也先算一遍要展开的行（SE.7）。 |
| 2026-12-09 | 变异检查 | 在 Ultra 上把 `expandItems(_:)` 临时改成逐行 `expandItem(_:)`：`StatefulOutlineViewExpandItemsTests` 3 个测试失败、6 处断言不成立（两处行更新计数，其余是子行没展开），退出码 1；还原后 3 个全过、工作区干净。AppKit 的 `expandItem(_:)` 不自己调 `beginUpdates()`，计数可靠。 |
| 2026-12-09 | 自审第 3 轮（最后一轮） | 1 条一般、3 条建议；复核 SE.6、SE.8、SE.9 修好，SE.7 不修的结论成立、理由按实际代价改写。修三条：决策日志补上变异检查（SE.10），嵌套计数测试改成 5 项 4 层并扣基线（SE.11），规则表写明以 bundle 命名的根按 bundle 展开、加 `bundleNamedRootExpandsAsABundle`（SE.12）；不修一条：工具链这类只像 bundle 的目录会一路展开（SE.13，按设计）。这几处修复没有下一轮复审。 |
| 2026-12-09 | 验证 | 包级测试在 Ultra 上跑 `RuntimeViewerAppCoreTests`、`RuntimeViewerAppUITests`、`RuntimeViewerSettingsTests`：设置 107 个全过；AppUI 372 个与 AppCore 1189 个里的失败都是既有红灯（`TitleActivityIndicatorTests`、`FindCrossReferenceTests`、`BackgroundWorkProcessActivityTests`、`ContentImageViewModelTests`、`RuntimeBackgroundIndexingAlwaysIndexEngineTests`）或满载才红的（`OwnerReportingTaskTests`、`SidebarImageListLoadWaitTests`、`FindSessionCorpusTests`），另有两条清单外的超时（`StatefulOutlineViewAutosaveTests` 的 expand-all 合并持久化、`RuntimeObjectIdentityCallSiteTests` 的类面板不重取），在负载降下来后单独重跑全过。最终提交上改过的五个套件单独重跑全过。App 经 Tuist workspace 编 `RuntimeViewer macOS`（Debug、关签名）`BUILD SUCCEEDED`。没做界面上的手动验证。 |
| 2026-12-09 | 实现完成 | 四个落地步骤完成、三轮自审处理完，待用户看过后收尾。 |
| 2026-12-09 | 落地 | 用户看过后收尾：合进 `next`，编号 0125。合并后的 `next`（同时含 0126 的 Debug 部署下限）在 Ultra 上重新验证：经 Tuist workspace 编 `RuntimeViewer macOS`（Debug、关签名）`BUILD SUCCEEDED`；包测试里设置 107 个全过，AppUI 与 AppCore 的失败与上一行「验证」是同一批既有红灯，其中满载才红的四个套件单独重跑 19 个全过。后续项：已裁决清单里不修的 SE.7、SE.13。 |
