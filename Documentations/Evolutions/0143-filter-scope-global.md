# 0143 - Filter Scope 的全局设定，镜像可逐项覆盖

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-25
- **最后更新**: 2026-12-25
- **所属愿景**: 无
- **关联提案**: [0085](0085-filter-scope-memory.md)（按 engine + 镜像记住 Filter Scope，本提案取代它的存储与 Reveal 清除规则）、[0111](0111-generation-options-image-overrides.md)（Generation Options 的全局 + 逐项覆盖，本提案照搬其模型）、[0117](0117-generation-options-toolbar-popover.md)（覆盖在弹窗里改）、[0049](0049-scope-filter-all-object-properties.md)（Filter Scope 的属性行）、[0022](0022-reveal-in-sidebar-navigator.md)（Reveal in Sidebar Navigator）
- **实现分支 / PR**: `feature/filter-scope-global`（已合入 `next`）
- **配套文档**: 无（用法在 Wiki 的 *Browsing Images and Objects* 与 *Settings Reference*；自审记录见 [`KnownIssues`](../KnownIssues/2026-12-25-filter-scope-global-review-findings.md)）
- **网页版**: 同目录同名的 `.html`

## 摘要

侧栏对象列表的 Filter Scope 多出一份全局设定，在设置窗口新的 Filter Scope 页里改，默认什么都不过滤。每个镜像可以逐项覆盖它：没动过的项跟着全局走，覆盖过的项在侧栏弹窗里加粗并带还原按钮，设置页列出所有覆盖。Reveal in Sidebar Navigator 遇到被 Scope 挡住的对象时只临时放开这一页，不再改存下来的设定。书签页不再按 Filter Scope 过滤。

## 动机

- **同样的过滤要在每个镜像里重设一遍。** Scope 按 engine + 镜像各存一份，没设过的镜像从空 Scope 开始（`RuntimeObjectScopeMemory.scope(in:)` 找不到就返回 `RuntimeObjectScope()`，`RuntimeObjectScopeMemory.swift:39`）。想在所有镜像里都隐藏 C 导入类型或未导出的类型，只能逐个打开镜像去点。
- **没有地方能看到哪些镜像设过 Scope。** 它存在 `AppStorage/runtimeObjectScopesByEngineAndImagePath.json`，设置窗口不显示，只有重新进入那个镜像才知道。
- **同类选项已经有成型的做法。** Generation Options 从 0111 起就是「全局 + 镜像逐项覆盖」，Filter Scope 是另一个按镜像设的选项，两者规则不同，用户要记两套。

## 前期调研

### 现状代码怎么走的

- **模型**：`RuntimeObjectScope`（`RuntimeViewerAppCore/Sidebar/RuntimeObject/RuntimeObjectScope.swift`）有两部分——`includedKinds`（白名单，空集表示不限制）与 `propertyStates`（每个 `Property` 一个 Any / Only / Exclude，Any 不存）。文件只 import `Foundation` 与 `RuntimeViewerCore`。它的编码存「被排除的种类」与起作用的属性，读取时认不出的项只丢那一项（同文件 `Codable` 扩展）。
- **存储**：`AppDefaults.runtimeObjectScopesByEngineAndImagePath`，`[engine 键: [镜像路径: Scope]]`（`AppDefaults.swift:191`），文件在 `~/Library/Application Support/AppStorage/`。这个目录不分 Debug 与正式版，两者共用一份；`settings.json` 则分开（`Settings.applicationDirectoryName`）。
- **侧栏页面**：`SidebarRuntimeObjectViewModel` 是列表页与书签页的共同基类，初始化时取出记住的 Scope，`rememberScopeChanges()` 在 `scope` 与存储之间双向同步（`SidebarRuntimeObjectViewModel.swift:219-243`）。镜像路径用侧栏节点的 `imageNode.path`，不做规范化。
- **弹窗**：侧栏过滤栏的 Filter Scope 按钮触发 `SidebarRuntimeObjectRoute.scope(relay:availableKinds:availableProperties:)`，弹窗的 ViewModel 直接写那个 relay（`SidebarRuntimeObjectScopeViewModel.commit(_:)`）。弹窗由 `.presentOnRoot(…, mode: .asPopover(…, behavior: .transient))` 弹出，是 presented view controller，所以能用 `.dismiss()` 关。
- **Reveal**：`SidebarRuntimeObjectListViewModel.resolveReveal(of:)` 发现那一行被过滤挡住，就调 `clearFilter()`，清掉过滤文字并把 `scope` 设回空，同步机制随即把存储里的那一条也删掉（`SidebarRuntimeObjectViewModel.swift:809-821`）。
- **书签排序**：`isMoveBookmarkEnabled` 是 `isFiltering` 取反（`SidebarRuntimeObjectBookmarkViewModel.swift:99`），而 `isFiltering` 把 Scope 也算在内（`scheduleRefilter()`）。
- **iOS / visionOS**：`SidebarRuntimeObjectCoordinator` 对 `.scope` 返回 `.none()`，没有任何入口能设 Scope。

### 可以照搬的先例

- `Settings.GenerationOptionsSettings`（`global` + `imageOverrides`）的 `effectiveOptions`、`updateOverride`、`revert`、`removeOverride`，以及 `ImageGenerationOptionsOverride` 手写的宽松解码。
- 设置页 `GenerationOptionsSettingsView` 的 Image Overrides 一组；弹窗 `ImageGenerationOptionsViewController` 的加粗、还原按钮、Revert All 与 Global Options…。
- 一次性迁移的写法：`SettingsAccess.migrateLegacyGenerationOptionsIfNeeded()`（标记存在 user defaults，旧数据留着不删）与 `migrateResidentLimitDefaultsIfNeeded()`（标记存在设置里）。
- 模块依赖允许：`RuntimeViewerSettings` 已依赖 `RuntimeViewerCore`，`RuntimeViewerAppCore` 与 `RuntimeViewerSettingsUI` 都依赖 `RuntimeViewerSettings`（`RuntimeViewerPackages/Package.swift:522-552`），所以模型要从 AppCore 移到 `RuntimeViewerSettings`，设置页才用得到。

### 验证过什么

- **旧格式本来就是「与空全局的差异」**：它只存被排除的种类和非 Any 的属性。全局默认为空，所以每一条旧 Scope 都能原样变成覆盖，生效结果不变。
- **推测（未验证）**：`Observable.tracking` 订阅时会同步发出初值。方案不依赖它，初始化时显式取一次。

## 提议方案

1. **全局设定**：设置窗口在 Generation Options 之后加一页 **Filter Scope**（仅 macOS），内容与侧栏弹窗相同：Kind 四组复选框（可展开到单个种类）、每个 Property 一行 Any / Only / Exclude。默认什么都不过滤，所以升级后没有变化。
2. **逐项覆盖**：可覆盖的「一项」是一个种类要不要列出，或一个属性取哪种状态。镜像生效的 Scope = 全局，再把它覆盖的项换成自己的值。
   - 在弹窗里改一项，值与全局不同就记成覆盖，改回与全局相同就去掉这一项，一项不剩就删掉整条。
   - 全局改了，没覆盖的项跟着变，覆盖过的项不动，即使两者恰好变成同值。
   - 覆盖可以比全局更宽：全局 Exclude 的属性，镜像可以覆盖成 Any。
3. **侧栏弹窗**：显示这个镜像生效的 Scope。
   - 被覆盖的行标题加粗，旁边有还原按钮；一个语言分组里有任何种类被覆盖，组标题也加粗，它的还原按钮还原整组。
   - 标题下写镜像名。原来的 Reset 按钮去掉，底部换成 **Revert All**（全部跟回全局）与 **Global Scope…**（关掉弹窗，打开设置页）。
   - 镜像里没有对象带的种类与属性照旧隐藏，但有约束的属性、被覆盖的属性，以及有种类被覆盖的分组一律显示，否则看不出列表为什么空，也无从单独还原。
4. **按钮高亮**：只要列表此刻被 Scope 收窄就用强调色，不分约束来自全局还是覆盖。
5. **Reveal 只临时放开**：要显示的对象被过滤框或 Scope 挡住时，过滤框照旧清空，这一页的 Scope 暂停、列出全部对象，存下来的全局与覆盖都不动。
   - 暂停期间按钮不高亮；打开弹窗，顶部有一行说明和 **Resume** 按钮。
   - 以下任一情况恢复过滤：点 Resume、在弹窗里改任何一项、这个镜像生效的 Scope 变了（例如改了全局）、重新进入这个镜像。
6. **书签页不过滤**：书签页始终列出全部书签，过滤栏上去掉 Filter Scope 按钮，只有过滤框里有内容时才不能拖动排序。
7. **设置页的 Image Overrides**：每条覆盖一行（镜像名、engine 名、几项覆盖），展开后逐项列出并可还原，整条可删除。一个语言分组的种类全部被覆盖成同一个值时合成一行。
8. **存储与迁移**：全局与覆盖存进 `settings.json` 的新分支 `filterScope`。首次启动把旧文件里的每条 Scope 转成覆盖，旧文件留着不删。

### 非目标

- **iOS / visionOS 的设置页**：那边的对象列表没有 Scope 按钮，过滤后既看不出也解不开；等有了入口再加。
- **Scope 作用到侧栏以外**（Find、Open Quickly、jump bar、导出、MCP、CLI）：它是列表过滤器，不是「这些对象不存在」。
- **按 engine 设一层默认**：两层已经够用，三层的来源难以在弹窗里说清。
- **Filter Mode 与 Match Case**：它们本来就对所有镜像生效。
- **在设置页里新建或修改覆盖的值**：与 Generation Options 一致，只有窗口知道是哪个镜像。
- **「一个种类都不列」**：模型里没有这个状态，勾掉最后一个种类照旧等于全部勾上。

### 没问就定的假设

- 镜像路径沿用侧栏节点的写法，不用 `canonicalImagePath(_:)`。只有侧栏页面读写 Scope，写法始终一致；而旧条目按这个写法存，规范化反而会对不上。
- engine 键不变（`EngineReference.key(for:)`），0054 记下的「镜像过来的同类 engine 共用一份」缺口照旧。

## 改动地图

路径省略前缀：`Settings/` 指 `RuntimeViewerPackages/Sources/RuntimeViewerSettings/`，`SettingsUI/` 指 `…/RuntimeViewerSettingsUI/`，`AppCore/` 指 `…/RuntimeViewerAppCore/`，`App/` 指 `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/`，`Tests/` 指 `RuntimeViewerPackages/Tests/`。

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `AppCore/Sidebar/RuntimeObject/RuntimeObjectScope.swift` → `Settings/RuntimeObjectScope.swift` · `RuntimeObjectScope` | 移动、修改 | 步骤 1 移到 `RuntimeViewerSettings`，加 `Item`、`includes(_:)`，`toggleGroup(_:showing:)` 按看得见的种类判断整组是勾上还是去掉，`LenientlyDecodable` 遵循暂留在 AppCore 的 `RuntimeObjectScope+LenientlyDecodable.swift`；步骤 2 删掉这个文件 | 设置页与存储要用它；步骤 2 起旧文件不再经 `ResilientFileStorage` 读 | 1、2 |
| `Settings/RuntimeObjectScope+Titles.swift` | 新增 | `Property.title`、`Property.explanation`、`RuntimeObjectKind.scopeTitle` | 弹窗与设置页用同一套文字，原来私有在弹窗里 | 1 |
| `Settings/Settings+FilterScopeSettings.swift` · `Settings.FilterScopeSettings` | 新增 | `global`、`imageOverrides` 与解析、更新、还原、删除 | 规则只写一处 | 1 |
| `Settings/Settings+ImageFilterScopeOverride.swift` · `Settings.ImageFilterScopeOverride` | 新增 | 一条覆盖：engine、镜像路径、覆盖的种类与属性；`entries` 供设置页列出 | 同上 | 1 |
| `Settings/Settings+IndexingEngineReference.swift` · `EngineReference`；`RuntimeViewerCore/Bookmarks/RuntimeBookmarkScope.swift` · `RuntimeBookmarkScope.Identity` | 修改 | 加 `init(namedAfterKey:)` 与 `displayName`：从键推出可读的 engine 名 | 旧文件只有键，设置页要显示名字；键里的身份由 Core 解析 | 1 |
| `Settings/Settings.swift` · `Settings`、`SettingsAccess` | 修改 | 加 `filterScope`；`accessPersistedValues()` 读它；`migrateLegacyFilterScopesIfNeeded()`；`init` 加 `legacyFilterScopesFileURL` | 持久化与迁移 | 1 |
| `Tests/RuntimeViewerSettingsTests/FilterScopeSettingsTests.swift`、`LegacyFilterScopesMigrationTests.swift` | 新增 | 解析、覆盖增删、编码、迁移 | 见步骤 1 | 1 |
| `Tests/RuntimeViewerSettingsTests/SettingsPersistenceTests.swift` | 修改 | 覆盖清单加 `filterScope` | 守住 `accessPersistedValues()` | 1 |
| `Tests/RuntimeViewerAppCoreTests/RuntimeObjectScopeMemoryTests.swift` | 删除 | 编码的几条移到 `Tests/RuntimeViewerSettingsTests/RuntimeObjectScopePersistenceTests.swift`（新增），其余随类型删除 | 跟着模型走 | 1、2 |
| `AppCore/Sidebar/RuntimeObject/RuntimeObjectScopeMemory.swift` · `RuntimeObjectScopeMemory` | 删除 | — | 由 `FilterScopeSettings` 取代 | 2 |
| `AppCore/Storage/AppDefaults.swift` · `AppDefaults` | 修改 | 删 `runtimeObjectScopesByEngineAndImagePath` 及其初始化 | 存储搬走 | 2 |
| `AppCore/Sidebar/RuntimeObject/SettingsAccess+FilterScope.swift` | 新增 | `filterScopeSettingsObservable()` | 侧栏页面与弹窗都订阅它 | 2 |
| `AppCore/Sidebar/RuntimeObject/SidebarRuntimeObjectViewModel.swift` · `SidebarRuntimeObjectViewModel` | 修改 | `scope` 改为由设置算出；加 `isScopeSuspended`、`appliesFilterScope`；`clearFilter()` 改名 `suspendFiltering()`，只暂停；删 `rememberScopeChanges()` | 列表按生效的 Scope 过滤；Reveal 不改设定 | 2 |
| `AppCore/Sidebar/RuntimeObject/SidebarRuntimeObjectBookmarkViewModel.swift` · `SidebarRuntimeObjectBookmarkViewModel` | 修改 | `appliesFilterScope` 返回 `false` | 书签页不过滤 | 2 |
| `AppCore/Sidebar/RuntimeObject/SidebarRuntimeObjectScopeViewModel.swift` · `SidebarRuntimeObjectScopeViewModel` | 修改 | 不再泛型；读写 `settings.filterScope`；输出生效 Scope、被覆盖的项、是否暂停；输入加还原、Resume、Global Scope… | 弹窗编辑的是覆盖 | 2 |
| `AppCore/Sidebar/SidebarRoutes.swift` · `SidebarRuntimeObjectRoute` | 修改 | `.scope` 改带 `imagePath` 与暂停状态的 relay；加 `.dismissScope` | 弹窗自己从设置取值；Global Scope… 要先关弹窗 | 2 |
| `App/Sidebar/RuntimeObject/SidebarRuntimeObjectCoordinator.swift` · `SidebarRuntimeObjectCoordinator` | 修改 | 按新路由建弹窗；锚点只问列表页；`.dismissScope` 返回 `.dismiss()` | 同上 | 2 |
| `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Sidebar/SidebarRuntimeObjectCoordinator.swift` | 修改 | `.dismissScope` 并入返回 `.none()` 的一组 | 路由多了一个 case | 2 |
| `App/Sidebar/RuntimeObject/SidebarRuntimeObjectViewController.swift` · `SidebarRuntimeObjectViewController`、`ImageLoadedView` | 修改 | 加 `showsFilterScopeItem`，为 `false` 时过滤栏只放 Filter Mode | 书签页去掉按钮 | 2 |
| `App/Sidebar/RuntimeObject/SidebarRuntimeObjectBookmarkViewController.swift` | 修改 | `showsFilterScopeItem` 返回 `false` | 同上 | 2 |
| `App/Sidebar/RuntimeObject/SidebarRuntimeObjectScopeViewController.swift` · `SidebarRuntimeObjectScopeViewController`、`KindGroupRow`、`PropertyRow` | 修改 | 标题区、暂停说明、行的加粗与还原按钮、底部两个按钮；文字改用步骤 1 的 | 见界面原型图 | 3 |
| `Settings/Settings+PageIdentifier.swift` · `Settings.PageIdentifier` | 修改 | 加 `filterScope`；步骤 4 加 `CaseIterable` | 弹窗要能打开这一页；测试核对每个标识都有页面 | 2、4 |
| `SettingsUI/Components/FilterScopeSettingsView.swift` · `FilterScopeSettingsView` | 新增 | 全局的 Kind、Properties 与 Image Overrides 三部分 | 设置页 | 4 |
| `SettingsUI/SettingsWindowController.swift` · `SettingsWindowController` | 修改 | 在 Generation Options 之后注册 Filter Scope 页，图标 `slider.horizontal.3`，`tint: .primary` | 同上；图标与侧栏按钮一致 | 4 |
| `Tests/RuntimeViewerAppUITests/SettingsWindowPagesTests.swift` | 修改 | 每个 `PageIdentifier` 都要有对应的页面 | 打开没注册的页面不会报错 | 4 |
| `Tests/RuntimeViewerAppCoreTests/SidebarRuntimeObjectScopeMemoryTests.swift` → `SidebarRuntimeObjectFilterScopeTests.swift` | 移动、修改 | 改测全局、覆盖、暂停、书签页；Match Case 两条保留 | 见步骤 2 | 2 |
| `Tests/RuntimeViewerAppCoreTests/SidebarRuntimeObjectScopeViewModelTests.swift` | 新增 | 弹窗的读写、还原、Resume、Global Scope… | 见步骤 2 | 2 |
| `Tests/RuntimeViewerAppCoreTests/` 其余用到 Scope 的套件（`SidebarRuntimeObjectViewModelTests`、`SidebarRuntimeObjectListViewModelTests`、`RuntimeObjectScopeTests`、`SidebarFilter*Tests`、`SidebarRuntimeObject*Tests`、`CPlusPlusPresentationTests`） | 修改 | 加 `import RuntimeViewerSettings`；写 `$scope` 的改为写设置 | 类型搬家；`scope` 不再由外部写 | 1、2 |
| `RuntimeViewerUI/AppKit/NSView+FittingSize.swift` · `NSView.box.fittingSize(insetBy:)`；`Tests/RuntimeViewerAppUITests/FittingSizeTests.swift` | 新增 | 按内容本身量弹窗大小 | 量控制器的视图只会变大、不会变小，藏掉的行仍占着高度 | 3 |
| `App/MCP/MCPStatusPopoverViewController.swift`、`App/Sidebar/RuntimeObject/PrivateDeclarationViewController.swift` | 修改 | 改用 `fittingSize(insetBy:)` | 同类写法 | 3 |
| `RuntimeViewerUsingAppKit/AGENTS.md`（*Routes carry no views*） | 修改 | 按弹出方式区分两种关弹窗的写法；弹窗大小按内容量 | 原文只写了 `.closePopover()`，侧栏的弹窗要用 `.dismiss()` | 3、5 |
| 根 `AGENTS.md` 开发规则第 9 条、`Documentations/Glossary.md`「镜像覆盖」 | 修改 | 新的存储位置与文字所在文件；术语扩到 Filter Scope | 文档与代码同批 | 5 |
| `Documentations/Wiki/Browsing-Images-and-Objects.md`、`Settings-Reference.md`、`Troubleshooting.md`、`README.md` | 修改 | 弹窗、设置页、Reveal 与书签页的新行为 | 用户手册 | 5 |

## 架构图

### 改了什么

```text
Before                                          After
──────                                          ─────
SidebarRuntimeObjectScopeViewController         SidebarRuntimeObjectScopeViewController
  SidebarRuntimeObjectScopeViewModel<Route>     ~ SidebarRuntimeObjectScopeViewModel
        │ writes relay                                  │ updateOverride / revert
        ▼                                               ▼
SidebarRuntimeObjectViewModel.$scope            + Settings.filterScope   (settings.json)
        │ two-way sync                              global: RuntimeObjectScope  ◀── + FilterScopeSettingsView
        ▼                                           imageOverrides: [ImageFilterScopeOverride]
- RuntimeObjectScopeMemory                              │ effectiveScope(forImageAt:engineKey:)
        │                                               ▼
        ▼                                       ~ SidebarRuntimeObjectViewModel.scope  (derived)
- AppDefaults.runtimeObjectScopes…                      │
  (AppStorage/….json)                                   ▼
                                                SidebarRuntimeObjectFilterPipeline   (unchanged)

RuntimeViewerAppCore                            RuntimeViewerSettings
- RuntimeObjectScope                            + RuntimeObjectScope  (moved)
```

### 一页列表用的 Scope 从哪来

```text
settings.filterScope ──▶ effectiveScope(image) ──┐
                              │ changed          │
                              ▼                  ▼
                    isScopeSuspended = false   scope = isScopeSuspended ? empty : effective
                              ▲                  ▲              │
popover: Resume, any edit ────┘                  │              ▼
Reveal of a hidden row ──▶ isScopeSuspended = true       scheduleRefilter()

bookmark page: appliesFilterScope == false ──▶ scope stays empty
```

## 界面原型图

### 侧栏弹窗

平时（Not Exported 被这个镜像覆盖，Swift 组里有一个种类被覆盖）：

```text
┌─ ~ SidebarRuntimeObjectScopeViewController (NSPopover, width 340 + insets) ─┐
│ titleLabel "Filter Scope"                                                   │
│ + imageNameLabel "AppKit" (secondary)                                       │
│ ─────────────────────────────────────────────────────────────────────────── │
│ Kind                                                                        │
│ ▸ [x] Objective-C                                                           │
│ ▾ [-] **Swift** + [r]                                                       │
│       [x] Class                                                             │
│       [ ] **Class Extension** + [r]                                         │
│ ─────────────────────────────────────────────────────────────────────────── │
│ Properties                                                                  │
│ Generic                                      [ Any | Only | Exclude ]       │
│ **Not Exported** + [r]                       [ Any | Only | Exclude ]       │
│ ─────────────────────────────────────────────────────────────────────────── │
│ + [Revert All]                                          + [Global Scope…]   │
└─────────────────────────────────────────────────────────────────────────────┘
```

`[r]` 是还原按钮，放在标题旁边，右侧的分段控件才能逐行对齐。Reveal 暂停过滤之后，标题区下面多一行，其余相同：

```text
│ titleLabel "Filter Scope"                                                   │
│ + imageNameLabel "AppKit"                                                   │
│ + "Paused to show the revealed object."                       + [Resume]    │
```

```text
~ SidebarRuntimeObjectScopeViewController : BaseViewController<SidebarRuntimeObjectScopeViewModel>
    contentStack : VStackView
      headerStack : VStackView
        titleLabel : Label                       "Filter Scope"
+       imageNameLabel : Label                   value: Output.imageName
-       resetButton : NSButton
+     suspensionRow : HStackView                 hidden unless Output.isSuspended
+       suspensionLabel : Label
+       resumeButton : NSButton                  action: Input.resume
      kindStack : VStackView
~       KindGroupRow : NSView                    one per RuntimeObjectScope.KindGroup
          disclosureButton, headerCheckbox : NSButton   action: Input.toggleGroup
~         titleLabel : Label                     bold when any kind of the group is overridden
+         revertButton : NSButton                action: Input.revert(kinds of the group)
          bodyStack : NSStackView
~           KindRow.view : HStackView            one per kind in the image
~             checkbox : NSButton                action: Input.toggleKind; bold when overridden
+             revertButton : NSButton            action: Input.revert(kind)
      propertyStack : VStackView
~       PropertyRow : NSView                     one per RuntimeObjectScope.Property
~         titleLabel : Label                     bold when overridden
          segmented : NSSegmentedControl         action: Input.setPropertyState
+         revertButton : NSButton                action: Input.revert(property)
+     buttonBar : HStackView
+       revertAllButton : PushButton             action: Input.revertAll; enabled: Output.canRevertAll
+       globalScopeButton : PushButton           action: Input.showGlobalScope
```

### 设置窗口的 Filter Scope 页

```text
┌─ SettingsWindowController ──────────────────────────────────────────────────┐
│ General              │ + FilterScopeSettingsView : View (SettingsForm)      │
│ Editor               │ Kind                                                 │
│ Theme                │   ▸ C                                          [x]   │
│ Generation Options   │   ▸ C++                                        [x]   │
│ + Filter Scope       │   ▸ Objective-C                                [x]   │
│ Notifications        │   ▾ Swift                                      [-]   │
│ …                    │       Class Extension                          [ ]   │
│                      │ Properties                                           │
│                      │   Generic                   [ Any | Only | Exclude ] │
│                      │   …                                                  │
│                      │   "These apply to every image. An image can …"       │
│                      │ Image Overrides                                      │
│                      │   ▾ AppKit / My Mac         2 overrides    [Remove]  │
│                      │       Swift Class Extension      Hidden    [revert]  │
│                      │       Not Exported               Any       [revert]  │
└──────────────────────┴──────────────────────────────────────────────────────┘
```

没有覆盖时 Image Overrides 只有一行 “No image overrides the global scope.”。

```text
  SettingsWindowController : UIFoundationSettingsUI.SettingsWindowController
+   SettingsPage "Filter Scope"
+     FilterScopeSettingsView : View            @AppSettings(\.filterScope)
+       SettingsForm
+         Section "Kind"
+           KindGroupRow : View                 DisclosureGroup + Toggle(sources:), one per KindGroup
+         Section "Properties"
+           Picker (.segmented)                 one per Property, value: global[property]
+         Section "Image Overrides"
+           DisclosureGroup                     one per ImageFilterScopeOverride, rows: entries
```

### 书签页的过滤栏

```text
Before  [Filter Mode | Filter Scope] [ filterField ]
After   [Filter Mode]                [ filterField ]
```

## 详细设计

### 1. `RuntimeObjectScope` 的新增部分

```swift
extension RuntimeObjectScope {
    /// One thing a scope decides, and what an image overrides of the global scope: whether objects
    /// of a kind are listed, or which state a property has to have.
    public enum Item: Hashable, Sendable {
        case kind(RuntimeObjectKind)
        case property(Property)
    }

    /// Whether objects of `kind` are listed; every kind is while ``includedKinds`` is empty.
    public func includes(_ kind: RuntimeObjectKind) -> Bool
}
```

### 2. `Settings.FilterScopeSettings`

```swift
extension Settings {
    /// The sidebar's Filter Scope: the global one, and what each image of each engine overrides of it.
    @Codable
    @MemberInit
    public struct FilterScopeSettings: Hashable, Sendable {
        @Default(RuntimeObjectScope())
        public var global: RuntimeObjectScope

        /// At most one per engine and image.
        @Default([Settings.ImageFilterScopeOverride]())
        public var imageOverrides: [Settings.ImageFilterScopeOverride]

        public static let `default` = Self()

        public func override(forImageAt imagePath: String, engineKey: String) -> ImageFilterScopeOverride?

        /// ``global``, with the items the image overrides replaced by the override's values.
        public func effectiveScope(forImageAt imagePath: String, engineKey: String) -> RuntimeObjectScope

        /// Applies `body` to the image's effective scope and records each item it changed: as an
        /// override where the new value differs from ``global``, by removing the item's override
        /// where it is the global value again. An override left with no item is removed.
        public mutating func updateOverride(
            forImageAt imagePath: String,
            engine: Indexing.EngineReference,
            _ body: (inout RuntimeObjectScope) -> Void
        )

        /// Makes `items` of the image follow ``global`` again.
        public mutating func revert(_ items: Set<RuntimeObjectScope.Item>, forImageAt imagePath: String, engineKey: String)

        public mutating func removeOverride(forImageAt imagePath: String, engineKey: String)
    }

    public struct ImageFilterScopeOverride: Codable, Hashable, Sendable, Identifiable {
        public var engine: Indexing.EngineReference

        /// The image's path as the sidebar's image tree spells it (`RuntimeImageNode.path`).
        public var imagePath: String

        /// The kinds the image overrides, and whether it lists each.
        public internal(set) var kindInclusions: [RuntimeObjectKind: Bool]

        /// The properties the image overrides, `.any` included: it lifts a global constraint.
        public internal(set) var propertyStates: [RuntimeObjectScope.Property: RuntimeObjectScope.PropertyState]

        public var overriddenItems: Set<RuntimeObjectScope.Item> { get }

        /// What Settings lists: a language group whose kinds are all overridden to one value as one
        /// entry, every other item as its own, in the popover's order.
        public var entries: [Entry] { get }

        public enum Entry: Hashable, Sendable {
            case group(RuntimeObjectScope.KindGroup, isIncluded: Bool)
            case kind(RuntimeObjectKind, isIncluded: Bool)
            case property(RuntimeObjectScope.Property, RuntimeObjectScope.PropertyState)

            public var items: Set<RuntimeObjectScope.Item> { get }
        }
    }
}
```

- 覆盖直接存值，不像 Generation Options 那样另存一组「覆盖了哪几项」：`RuntimeObjectScope` 不存 `.any`，借它当值容器会分不清「覆盖成 Any」与「没覆盖」。
- `effectiveScope` 先把空的 `includedKinds` 展开成 `allRepresentableKinds`，套上 `kindInclusions`，结果是全集或空集时都写回空集，与 `toggleKind(_:)` 的规则一致。

一条覆盖在 `settings.json` 里的样子（种类用 `RuntimeObjectKind` 自己的编码，按其排序写出；没有内容的键不写）：

```json
{
  "engine": { "key": "scope:v1:local::", "name": "My Mac", "hostName": "…" },
  "imagePath": "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
  "excludedKinds": [{ "swift": { "_0": { "extension": { "_0": { "class": {} } } } } }],
  "propertyStates": { "notExported": "any" }
}
```

解码手写：认不出的种类、属性或状态只丢那一项。`Property` 与 `PropertyState` 的原始值仍是存盘格式，不得改名。

### 3. 迁移

```swift
init(
    store: SettingsStore<Settings>,
    legacyUserDefaults: UserDefaults = .standard,
    settingsFileURL: URL? = nil,
    legacyFilterScopesFileURL: URL? = nil
)

private func migrateLegacyFilterScopesIfNeeded()
```

- 只有 `SettingsAccess.shared` 传 `legacyFilterScopesFileURL`（`Application Support/AppStorage/runtimeObjectScopesByEngineAndImagePath.json`），测试传自己的临时文件，`preview` 不传。
- 标记是 `FilterScopeSettings.hasMigratedLegacyScopes`，存在 `settings.json` 的 `filterScope` 分支里，不论结果每份设置只试一次。不放 user defaults：Debug 与 Debug-arm64e 共用一份设置、各有各的 user defaults，会各迁移一次，把删掉的覆盖带回来。
- 逐条解析：一条解不出只丢那一条；对每条调 `updateOverride(…) { $0 = legacyScope }`，已有覆盖的镜像跳过。
- `EngineReference.init(namedAfterKey:)` 从键推名字：`process:Foo` 得 Foo；`scope:` 后是本机、DriverKit、Kernel、ExclaveKit 的用 `RuntimeSource` 的同名说明；文件与框架取路径最后一段；其余留空，设置页退回显示键（与 Generation Options 相同）。下次在弹窗里改这个镜像时换成 engine 当时的名字。

### 4. 侧栏页面

```swift
public class SidebarRuntimeObjectViewModel: ViewModel<SidebarRuntimeObjectRoute> {
    /// Whether the page's list is narrowed by the Filter Scope. The bookmark page's is not.
    var appliesFilterScope: Bool { true }

    /// The scope the list is filtered by now: the image's effective one, or the empty one while it
    /// is suspended or the page takes none.
    @RxObserved public private(set) var scope: RuntimeObjectScope = .init()

    /// Whether a reveal lifted the scope to show a row it hid. Nothing stored changes; the scope is
    /// back once the user resumes it, once the image's effective scope changes, and on a new page.
    @RxObserved public private(set) var isScopeSuspended: Bool = false
}
```

- 初始化时先同步算一次 `scope`，第一次加载就按它过滤；之后订阅 `filterScopeSettingsObservable()`，生效的 Scope 变了就清掉暂停、更新 `scope`。
- `suspendFiltering()` 返回时列表必须已经没有过滤（Reveal 紧接着就找那一行），所以在同一个调用里设 `isScopeSuspended = true`、`scope = RuntimeObjectScope()`，再走 `scheduleRefilter()` 的同步路径，不等订阅回调。Scope 本来就不起作用时不进入暂停。

### 5. 弹窗

```swift
public final class SidebarRuntimeObjectScopeViewModel: ViewModel<SidebarRuntimeObjectRoute> {
    @MemberwiseInit(.public)
    public struct Input {
        public let toggleKind: Signal<RuntimeObjectKind>
        public let toggleGroup: Signal<RuntimeObjectScope.KindGroup>
        public let setPropertyState: Signal<(RuntimeObjectScope.Property, RuntimeObjectScope.PropertyState)>
        public let revert: Signal<Set<RuntimeObjectScope.Item>>
        public let revertAll: Signal<Void>
        public let resume: Signal<Void>
        public let showGlobalScope: Signal<Void>
    }

    public struct Output {
        public let imageName: Driver<String>
        public let scope: Driver<RuntimeObjectScope>
        public let overriddenItems: Driver<Set<RuntimeObjectScope.Item>>
        public let canRevertAll: Driver<Bool>
        public let isSuspended: Driver<Bool>
    }

    public init(
        imagePath: String,
        isSuspended: BehaviorRelay<Bool>,
        availableKinds: Set<RuntimeObjectKind>,
        availableProperties: RuntimeObject.Properties,
        documentState: DocumentState,
        router: any Router<SidebarRuntimeObjectRoute>
    )
}

// SidebarRuntimeObjectRoute
case scope(
    imagePath: String,
    isSuspended: BehaviorRelay<Bool>,
    availableKinds: Set<RuntimeObjectKind>,
    availableProperties: RuntimeObject.Properties
)
case dismissScope
```

- 每个改动都写 `settings.filterScope`，并把 `isSuspended` 置回 `false`。
- `showGlobalScope` 先 `router.trigger(.dismissScope)`，再 `appRouter.trigger(.settingsPage(.filterScope))`。
- 显示哪些行由 ViewModel 的 `visibleKinds(in:)` 与 `visibleProperties` 决定，弹窗打开时定一次；点组复选框也按看得见的种类判断方向，与它显示的状态一致；弹窗开着时还原一行，这一行留到关闭。

## 影响

### 用户可见变化

- **新增**：Settings › Filter Scope 一页；弹窗里的加粗、还原按钮、镜像名、Revert All、Global Scope…；Reveal 之后弹窗里的暂停说明与 Resume。
- **改变**：
  - 弹窗的 Reset 换成 Revert All。全局为空时效果与原来相同；全局不为空时它回到全局，不是「全部列出」。想在这个镜像里全部列出，把有约束的项改成 Any 或勾上，或用 Reveal 临时放开。
  - Reveal 不再清掉存下来的 Scope，重新进入镜像后过滤恢复。
- **移除**：书签页过滤栏的 Filter Scope 按钮。书签页的过滤框与 Filter Mode 仍可用。

### 可发现性

- 全局默认为空，升级后不改变任何列表。
- 入口有两个：设置窗口的 Filter Scope 页，侧栏弹窗底部的 Global Scope…。
- 全局生效时，每个镜像的 Filter Scope 按钮都会高亮，对象不见了能从按钮看出原因。

### 数据与配置兼容

- 旧文件的每条 Scope 转成覆盖，生效结果不变。读不出的条目丢弃，那个镜像回到全局，用户看到的是没有过滤。
- 旧文件留着：降级后旧版本还能读到迁移前的 Scope；旧版本保存设置时会丢掉它不认识的 `filterScope`，连同迁移标记，再升级时从旧文件重新迁移，全局值要重设。
- Debug 版与正式版原来共用一份 Scope，此后各存各的，各自从旧文件迁移一次。

### 平台与最低版本

最低版本不变。iOS / visionOS 编译同一份模型与 ViewModel，但没有入口，全局始终为空，行为不变。

## 落地步骤

1. **模型、存储与迁移** —— 改动地图中 `Settings/` 与 `Tests/RuntimeViewerSettingsTests/` 标步骤 1 的行，以及 AppCore 与测试里随类型搬家要加的 import
   - 依赖：无
   - 行为：
     - 没有覆盖的镜像用全局 Scope
     - 覆盖的项用镜像自己的值，其余项跟着全局变
     - 镜像可以把全局 Exclude 的属性覆盖成 Any
     - 改成与全局相同的值就去掉这一项，最后一项去掉时整条删除
     - 全局变得与覆盖同值时，覆盖仍在
     - 还原一组种类只动这一组
     - 分组的种类全部覆盖成同一个值时，`entries` 合成一条
     - 认不出的种类、属性或状态只丢那一项
     - 旧文件的 Scope 迁移后生效结果不变，每份设置只迁移一次，旧文件还在
     - 旧文件里坏掉的一条不影响其余条目
     - 只改 `filterScope` 也会存盘
   - 验收：`queued-build swift test … --filter RuntimeViewerSettingsTests` → 退出码 0；另用本机那份旧文件的副本跑迁移测试 → 得到 1 条覆盖，含 Defined in Swift 的 Exclude
   - 证据：`swift test --filter RuntimeViewerSettingsTests` 退出码 0，144 条通过。用本机旧文件的副本跑 `fileOfAnEarlierBuildMigrates`，得到 `migrated My Mac AppKit: ["C = Hidden", "Defined in Swift = Exclude"]`，与旧文件内容一致。
2. **侧栏页面、弹窗 ViewModel 与路由** —— 标步骤 2 的行。弹窗界面这一步只做能编过的最小改动：Reset 接到 `revertAll`
   - 依赖：步骤 1
   - 行为：
     - 打开没有覆盖的镜像，第一次加载就按全局 Scope 过滤
     - 改全局后，已打开的列表跟着变；有覆盖的项不变
     - 弹窗里改一项记成这个镜像的覆盖，另一个窗口的同一镜像跟着变，别的镜像不变
     - Reveal 一个被 Scope 挡住的对象：那一行被选中，设置里的全局与覆盖都没变
     - 暂停后点 Resume、在弹窗里改一项、或改全局影响到这个镜像，过滤都恢复
     - Scope 没有起作用时 Reveal 不进入暂停
     - 书签页不受全局与覆盖影响，Scope 起作用时仍能拖动排序
     - Global Scope… 先关弹窗再触发打开设置页的路由（页面在步骤 4 注册）
     - Match Case 照旧对所有镜像记住
   - 验收：`queued-build swift test … --filter RuntimeViewerAppCoreTests` 中侧栏与 Scope 相关套件 → 退出码 0；macOS App 编过
   - 证据：侧栏、弹窗 ViewModel 与 Scope 相关套件在 AppCore 全量里全部通过。`RuntimeViewer macOS`（开源 workspace，Debug）编译退出码 0。
3. **弹窗界面** —— 标步骤 3 的行
   - 依赖：步骤 2
   - 行为：
     - 被覆盖的行加粗并显示还原按钮，还原后变回常规
     - 分组里任一种类被覆盖，组标题加粗，还原按钮还原整组
     - 被约束或被覆盖的属性行，以及有种类被覆盖的分组，即使镜像里没有对象带它也显示
     - 组复选框没勾时点一下，看得见的种类全部列出，不受看不见的种类影响
     - 没有覆盖时 Revert All 不可点
     - 暂停时显示说明与 Resume，恢复后消失，弹窗高度跟着变
   - 验收：macOS App 编过；要你看：弹窗的平时、有覆盖、暂停三种状态
   - 证据：`RuntimeViewer macOS` 编译退出码 0。要你看：弹窗平时、有覆盖、暂停三种状态，以及还原按钮是否紧跟在种类标题后面。
4. **设置页** —— 标步骤 4 的行
   - 依赖：步骤 1
   - 行为：
     - 分组复选框在部分勾选时显示混合状态，点一下整组切换（混合时点一下是全勾上，这是 SwiftUI 的行为；弹窗里是全去掉）
     - 弹窗能打开的每个设置页都在设置窗口里
     - Image Overrides 按 engine、再按镜像名排序，可逐项还原或整条删除
     - 从弹窗点 Global Scope… 落在这一页
   - 验收：macOS App 编过；要你看：设置页改一项全局，侧栏列表立即跟着变
   - 证据：`RuntimeViewer macOS` 编译退出码 0；`SettingsWindowPagesTests` 通过。要你看：混合状态的复选框、Image Overrides 列表，改一项全局后侧栏列表立即变化。

C1. **检查点：设全局、按镜像覆盖、还原，三处一致** —— 依赖：步骤 2、3、4
   - 验收：`RuntimeViewerPackages` 的 Settings、AppCore、AppUI 三个测试 target 跑完，红的只有已知清单里的；macOS 与 iOS App 都编过；要你看：全局排除 Not Exported → 换几个镜像都生效 → 其中一个覆盖成 Any → 设置页列出它 → 删除后恢复过滤
   - 证据：Settings 144 条、AppCore 1339 条、AppUI 337 条跑完。AppCore 全量有 6 条等待超时，所在的 5 个套件单独跑全过；AppUI 只红 `TitleActivityIndicatorTests` 悬停副标题一条，改动前就红。`RuntimeViewer macOS` 与 `RuntimeViewer iOS` 编译退出码 0。要你看：上面那串操作。

5. **文档** —— 标步骤 5 的行
   - 依赖：C1
   - 行为：Wiki、术语表与规则里不再出现 `RuntimeObjectScopeMemory` 与旧文件；Troubleshooting 说明全局 Scope 也会挡住对象
   - 验收：全仓搜索 `RuntimeObjectScopeMemory`、`runtimeObjectScopesByEngineAndImagePath` → 只剩提案、迁移代码与它的测试
   - 证据：全仓搜索两个旧名字，只命中提案（本份与已落地的几份）、`Settings+FilterScopeSettings.swift` 的说明与 `Settings.swift` 的迁移代码。

## 实测结果

| 验证 | 结果 |
|---|---|
| `RuntimeViewerSettingsTests` | 144 条全过 |
| `RuntimeViewerAppCoreTests` 全量 | 1339 条，6 条等待超时；所在的 5 个套件单独跑全过 |
| `RuntimeViewerAppUITests` 全量 | 337 条，1 条失败：`TitleActivityIndicatorTests` 悬停副标题，改动前就红 |
| `RuntimeViewer macOS`、`RuntimeViewer iOS`（开源 workspace，Debug） | 都编过 |
| 本机旧文件的副本迁移 | AppKit 一条：C = Hidden、Defined in Swift = Exclude，与旧文件一致 |

审查发现的两处行为问题（重复迁移、点语言分组不起作用）都看过测试修前失败、修后通过。用户看过弹窗，发现最后一行上下太空，已修（自审记录 FSG.14），用户用 Local 工作区（官方配置，依赖取本地检出）编译运行后确认收尾。没做的验证：这次修复的回归测试 `FittingSizeTests` 还没有跑过；按锁文件取依赖的官方工作区（Debug、Distribution）没有编，锁文件要先更新才编得过，与本提案无关；没有测过全局 Scope 一直开着时打开大镜像的耗时，走的是原来按镜像设 Scope 的同一条路径。

## 后续项

- iOS / visionOS 的 Filter Scope：对象列表先要有按钮与弹窗，再开放设置页。
- 弹窗内容太高时可以滚动：四个语言分组全部展开、属性行都显示时估计约 1000 点高，小屏幕上可能放不下；标题与按钮行固定，中间滚动，做法同 Generation Options 的弹窗。没有实测过。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-25 | Created as Draft | Filter Scope 要有一份全局设定，镜像在它之上覆盖，做法比照 Generation Options。 |
| 2026-12-25 | 可选工序：用了带验收，没用独立方案对比 | 做小实验不适用：没有查不清的技术事实。 |
| 2026-12-25 | Reveal 只临时放开，不改设定 | 用户选定。否了「记成这个镜像的覆盖」：Reveal 用多了，全局会在越来越多的镜像上失效。 |
| 2026-12-25 | 书签页不按 Filter Scope 过滤 | 用户选定。否了「与对象列表共用」：全局一开，所有镜像的书签都被过滤，也都不能拖动排序。 |
| 2026-12-25 | 存进 `settings.json`，模型移到 `RuntimeViewerSettings` | 设置页要读写全局、列出覆盖。否了「覆盖留在 `AppDefaults` 的文件里」：设置页够不到，也没有 engine 名可显示。 |
| 2026-12-25 | 暂停时在弹窗里说明并给 Resume | 暂停期间存着的约束与列表对不上，不说明会让人以为过滤坏了。 |
| 2026-12-25 | Accepted | 用户批准，开始实现。 |
| 2026-12-25 | 实现时的可选工序：带验收；不交给 subagent，不并行 | 只有五步，改动都在已读过的代码里。 |
| 2026-12-25 | 迁移标记存进设置，不放 user defaults | 审查后改：Debug 与 Debug-arm64e 共用设置、不共用 user defaults，会重复迁移。 |
| 2026-12-25 | Reveal 时过滤框与 Scope 一起放开，不判断是哪一个挡住的 | Reveal 要在同一次调用里找到那一行，而 Scope 起作用时过滤在后台算；沿用原来两样一起清的做法。 |
| 2026-12-25 | 实现完成，待用户看过后收尾 | 文档同批更新：Wiki 三页、术语表「镜像覆盖」、两份 `AGENTS.md`、`README.md`、自审记录。不另写使用指南或实现说明：用法在 Wiki，解析规则在 `Settings.FilterScopeSettings` 的文档注释里。 |
| 2026-12-25 | 弹窗大小改按内容本身量 | 用户看界面时发现最后一行太空：多出的是藏掉的两行的高度。否了「只让按钮行贴紧」：多出的高度会挪到别的行。 |
| 2026-12-25 | Implemented | 用户确认收尾，落地为 0143。没有要新登记的术语：「镜像覆盖」已扩到 Filter Scope。弹窗滚动登记进提案索引的「暂缓的后续项」。 |
