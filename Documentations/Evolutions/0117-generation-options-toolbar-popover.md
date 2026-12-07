# 0117 - 镜像的 Generation Options 回到工具栏弹窗

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-11-29
- **最后更新**: 2026-11-30
- **所属愿景**: 无
- **关联提案**: [0111](0111-generation-options-image-overrides.md)（把 Generation Options 搬进设置、加按镜像覆盖，并把窗口入口从工具栏弹窗改成 Editor 菜单的 sheet；本提案只改回其中的窗口入口）
- **实现分支 / PR**: `feature/generation-options-toolbar-popover`
- **配套文档**: 无 —— 只换入口，规则与存储都不变（见落地步骤末尾的判断）
- **网页版**: 同目录同名的 `.html`

## 摘要

工具栏重新放回 Generation Options 按钮（三种工具栏样式都有，位置与 0111 之前相同：Load Frameworks 之后、Save 之前）。点它在按钮下方弹出 popover，内容就是现在 Editor › Generation Options for “<镜像名>”… 那个 sheet 的内容：屏上镜像生效的选项，改一项记成这个镜像的覆盖，被覆盖的行加粗并带还原按钮，底部 Revert All 与 Global Options…。popover 是 transient 的，点外面或按 Esc 就关，所以去掉 Done 按钮；Global Options… 先关 popover 再打开 Settings › Generation Options。屏上没有镜像时按钮灰掉。Editor 菜单里的 Generation Options for “<镜像名>”… 删掉。Settings › Generation Options 的全局选项与 Image Overrides 组不动，只改页脚里指向入口的那句话。存储、解析规则、各消费者都不变。

## 动机

- **菜单入口不顺手。** 0111 把窗口里的入口放进 Editor 菜单（`MainMenuController.swift:388-410`），每次改一个镜像的选项都要打开菜单栏、找到 Editor、再在 sheet 里改完点 Done。用户用过之后的反馈是放在菜单里不方便，要回到工具栏的弹窗。
- **sheet 挡住了要看的内容。** sheet 从窗口顶部落下，盖在内容区上面；popover 挂在工具栏按钮下，旁边的内容区仍能看到，改一项就能看到内容区跟着重取。
- 0111 当时删按钮的理由是「偶尔才改的配置却常驻占位」，但按镜像覆盖之后它变成按镜像、随手改的东西，常驻入口反而合适；全局选项仍留在设置里。

## 前期调研

### 现状代码怎么走的

- **菜单入口**：`MainMenuController.editorMenuItem()` 在 Code Folding 前放 `imageGenerationOptionsItem()` 与一条分隔线（`MainMenuController.swift:388-410`），动作是 `MainWindowController.showImageGenerationOptions(_:)`（`MainWindowController.swift:532-538`），它取 `documentState.imagePathForGenerationOptions` 再 `router.trigger(.imageGenerationOptions(imagePath:))`；`validateMenuItem` 设动态标题并在没有镜像时灰掉（`MainWindowController.swift:685-690`）。
- **选哪个镜像**：`DocumentState.imagePathForGenerationOptions`（`RuntimeViewerAppCore/GenerationOptions/DocumentState+ImageGenerationOptions.swift`）——聚焦编辑栏活动标签的对象所在镜像或镜像页的镜像，空标签退到侧栏打开的镜像，都没有为 `nil`。它读的 `editorArea` 与 `currentImageNode` 都是 `@RxObserved`（`DocumentState.swift:217`、`:268`），可以订阅。
- **sheet 怎么开**：`MainCoordinator.prepareTransition` 的 `.imageGenerationOptions` 分支（`MainCoordinator.swift:108-118`）建 `ImageGenerationOptionsViewController` 与 `ImageGenerationOptionsViewModel`，按窗口内容区高度减 40pt（至少 240pt）设 `maximumContentHeight`，返回 `.presentOnRoot(viewController, mode: .asSheet)`。
- **sheet 的内容**：`ImageGenerationOptionsViewController`（`RuntimeViewerUsingAppKit/.../Generation Options/`）——标题（镜像名）、副标题（engine 名）、可滚动的选项区、底部 Revert All / Global Options… / Done；`ImageGenerationOptionsViewModel` 的 `Input.done` 触发 `.dismiss`，`showGlobalOptions` 触发 `appRouter.trigger(.settingsPage(.generationOptions))`。
- **0111 之前的工具栏按钮**（`git show c5d047eb^`）：`MainToolbarController.generationOptionsItem = IconButtonToolbarItem(itemIdentifier: .Main.generationOptions, icon: .ellipsisCurlybraces)`，标签 Generation Options；在 `defaultItemIdentifiers` 的 `.Main.loadFrameworks` 与 `.Main.save` 之间（三种样式共用这一段），也在 `toolbarAllowedItemIdentifiers` 里；`MainViewModel.Input.generationOptionsClick` → `MainRoute.generationOptions` → `MainCoordinator` 用 `popoverAnchorView(of:)` 取按钮做锚点，`.popover(…, preferredEdge: .maxY, behavior: .transient)`。工具栏 `allowsUserCustomization = false`，没有存下来的工具栏配置要处理。
- **按钮的启用**：同类按钮由 `MainViewModel.Output` 的 `Driver<Bool>` 绑到 `button.rx.isEnabled`（Save 用 `isSavable`，`MainWindowController.swift:219`；Load Frameworks 用 `isLoadFrameworksEnabled`，`:134`）。

### popover 怎么关

- CocoaCoordinator 的 `.popover` 转场把内容放进一个全局 `NSPopover`（`CocoaCoordinator/Utils/GlobalPopover.swift`），**不是** presented view controller，所以 `.dismiss()`（`dismiss(toRoot:false)`，从 `presentingViewController` 一侧 dismiss）关不掉它；要关得用 `.closePopover()`（`Transition+Global.swift`）。项目里的先例是 `SpecializationCoordinator` 的 `.didSelectCandidate` 返回 `.closePopover()`（`SpecializationCoordinator.swift:57`）。
- `MainRoute` 现在没有关 popover 的路由；MCP 状态弹窗只靠 transient 关闭。

### 提到 Editor 菜单入口的文字

- `ContentTextViewModel.generationOptionsLocation`（`ContentTextViewModel.swift:411-417`）：macOS 上是 “Settings › Generation Options, or for this image under Editor › Generation Options,”，拼进「Turn it off in … to show what X does not export.」的注释；没有测试钉住这句。
- `GenerationOptionsSettingsView` 的页脚与类型注释（`GenerationOptionsSettingsView.swift:10`、`:127`）。
- 术语表「镜像覆盖」一条（`Documentations/Glossary.md:79`）、CLI 指南 `--options app` 一行（`Documentations/Guides/CommandLineInterface.md:111`）。
- `RuntimeViewerUsingAppKit/AGENTS.md` *Routes carry no views* 只举了 MCP 状态弹窗做「coordinator 自己够得到的固定控件」的例子。
- 0111 的提案原文与提案索引里那一行是落地时的快照，不改。

## 提议方案

1. **工具栏按钮**：恢复 `generationOptionsItem`（`ellipsis.curlybraces`，标签 Generation Options），放回 `defaultItemIdentifiers` 里 Load Frameworks 与 Save 之间，并加回 `toolbarAllowedItemIdentifiers` 与 `toolbar(_:itemForItemIdentifier:…)`。
2. **点击**：`MainViewModel.Input` 加回 `generationOptionsClick`；ViewModel 取 `documentState.imagePathForGenerationOptions`，有就 `router.trigger(.imageGenerationOptions(imagePath:))`。
3. **启用**：`MainViewModel.Output` 加 `isGenerationOptionsEnabled: Driver<Bool>`，跟着 `$editorArea` 与 `$currentImageNode` 算 `imagePathForGenerationOptions != nil`；窗口把它绑到按钮的 `rx.isEnabled`。
4. **弹窗**：`MainCoordinator` 的 `.imageGenerationOptions` 改为用 `popoverAnchorView(of: generationOptionsItem)` 取锚点（按钮在溢出菜单里时 `.none()`），返回 `.popover(…, preferredEdge: .maxY, behavior: .transient)`。最大高度改按屏幕算：按钮在屏幕上的下沿到所在屏幕 `visibleFrame` 底边的距离减 40pt，至少 240pt；放不下时选项区照旧滚动。
5. **弹窗内容**：`ImageGenerationOptionsViewController` 去掉 Done 按钮，底部只留 Revert All 与 Global Options…；其余（标题、副标题、行、加粗、还原按钮、滚动）不变。`ImageGenerationOptionsViewModel` 删 `Input.done`；`showGlobalOptions` 先 `router.trigger(.closePopover)` 再 `appRouter.trigger(.settingsPage(.generationOptions))`。
6. **关 popover 的路由**：`MainRoute` 加 `closePopover`，`MainCoordinator` 返回 `.closePopover()`。
7. **删菜单入口**：删 `MainMenuController.imageGenerationOptionsItem()` 与它后面的分隔线，删 `MainWindowController.showImageGenerationOptions(_:)` 与 `validateMenuItem` 里的分支。Editor 菜单回到只有 Code Folding。
8. **文字**：内容区注释、设置页页脚、术语表、CLI 指南里的入口改指向工具栏按钮；代码注释里的「sheet」「Editor ›」一并改掉。

### 非目标

- 设置页的全局选项与 Image Overrides 组：除页脚那句入口说明外不动。
- 存储、解析规则、Find、导出、CLI、MCP：都不变。
- 弹窗打开时跟随焦点切换镜像：transient popover 在点别处时就关了，打开时选定的镜像就是它编辑的镜像。
- 按钮的提示文字带上镜像名：弹窗标题已经写明是哪个镜像。
- 在菜单里保留第二个入口（见替代方案）。
- iOS / visionOS：那边本来就没有设置覆盖的入口。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerAppCore/Main/MainRoute.swift` · `MainRoute` | 修改 | `imageGenerationOptions` 的注释改为工具栏弹窗；加 `closePopover` | 弹窗要能被 Global Options… 关掉 | 1 |
| `RuntimeViewerAppCore/Main/MainViewModel.swift` · `MainViewModel` | 修改 | `Input.generationOptionsClick`；`Output.isGenerationOptionsEnabled`；点击时按 `imagePathForGenerationOptions` 触发路由 | 工具栏按钮的点击与启用 | 1 |
| `RuntimeViewerAppCore/GenerationOptions/ImageGenerationOptionsViewModel.swift` · `ImageGenerationOptionsViewModel` | 修改 | 删 `Input.done`；`showGlobalOptions` 先关弹窗；注释改为弹窗 | 弹窗没有 Done | 1 |
| `RuntimeViewerAppCore/GenerationOptions/DocumentState+ImageGenerationOptions.swift` | 修改 | 注释改为工具栏按钮 | 入口换了 | 1 |
| `Tests/RuntimeViewerAppCoreTests/MainViewModelTests.swift`、`MainViewModelLoadFrameworksTests.swift` | 修改 | 空 Input 加 `generationOptionsClick`；新增点击与启用的测试 | 守住第 1 步的行为 | 1 |
| `Tests/RuntimeViewerAppCoreTests/ImageGenerationOptionsViewModelTests.swift` | 修改 | 去掉 `done`；「菜单项」三条改说工具栏按钮；Global Options… 的测试改为先关弹窗再开设置页 | 同上 | 1 |
| `RuntimeViewerUsingAppKit/.../Main/MainToolbarController.swift` · `MainToolbarController` | 修改 | 加回 `generationOptionsItem`、`.Main.generationOptions` 及它在三处列表里的位置 | 按钮回来 | 2 |
| `RuntimeViewerUsingAppKit/.../Main/MainWindowController.swift` · `MainWindowController` | 修改 | 绑 `generationOptionsClick` 与 `isGenerationOptionsEnabled`；删 `showImageGenerationOptions(_:)` 与 `validateMenuItem` 分支 | 按钮接上；菜单入口删掉 | 2 |
| `RuntimeViewerUsingAppKit/.../Main/MainCoordinator.swift` · `MainCoordinator` | 修改 | `.imageGenerationOptions` 改为锚在按钮上的 transient popover，按屏幕算最大高度；`.closePopover` 返回 `.closePopover()` | 弹窗 | 2 |
| `RuntimeViewerUsingAppKit/.../Generation Options/ImageGenerationOptionsViewController.swift` · `ImageGenerationOptionsViewController` | 修改 | 删 Done；底部两个按钮；注释改为弹窗 | 弹窗不用 Done | 2 |
| `RuntimeViewerUsingAppKit/.../App/MainMenuController.swift` · `MainMenuController` | 修改 | 删 `imageGenerationOptionsItem()` 与分隔线 | 菜单入口删掉 | 2 |
| `RuntimeViewerAppCore/Content/ContentTextViewModel.swift` · `generationOptionsLocation` | 修改 | macOS 上改为 “Settings › Generation Options, or for this image in the toolbar's Generation Options,” | 指向新入口 | 3 |
| `RuntimeViewerSettingsUI/Components/GenerationOptionsSettingsView.swift` · `GenerationOptionsSettingsView` | 修改 | 页脚改为 “Set an image's own options from the Generation Options button in the toolbar of a window showing it. …”；类型注释同改 | 同上 | 3 |
| `Documentations/Glossary.md`、`Documentations/Guides/CommandLineInterface.md`、`RuntimeViewerUsingAppKit/AGENTS.md` | 修改 | 「镜像覆盖」与 `--options app` 里的入口；*Routes carry no views* 的固定控件例子加上 Generation Options 弹窗 | 文档与代码同批 | 3 |

## 架构图

### 改了什么

```text
Before (0111)                                   After
─────────────                                   ─────
Editor ▸ Generation Options for "X"…            Toolbar [{…}] generationOptionsItem
  MainWindowController                            MainWindowController
    .showImageGenerationOptions(_:)                 generationOptionsClick ─▶ MainViewModel
    validateMenuItem (title, enabled)               isGenerationOptionsEnabled ◀─ MainViewModel
        │                                                │ imagePathForGenerationOptions
        ▼                                                ▼
MainRoute.imageGenerationOptions(imagePath:)    MainRoute.imageGenerationOptions(imagePath:)
        │                                                │
        ▼                                                ▼
MainCoordinator                                 MainCoordinator
  .presentOnRoot(…, mode: .asSheet)               .popover(… of: button, .maxY, .transient)
  maximumContentHeight = window - 40              maximumContentHeight = screen space below button - 40
        │                                                │
        ▼                                                ▼
ImageGenerationOptionsViewController            ImageGenerationOptionsViewController
  [Revert All] [Global Options…]   [Done]          [Revert All]        [Global Options…]
ImageGenerationOptionsViewModel                 ImageGenerationOptionsViewModel
  done ─▶ .dismiss                              - done
  showGlobalOptions ─▶ .settingsPage              showGlobalOptions ─▶ + MainRoute.closePopover
                                                                     ─▶ .settingsPage(.generationOptions)

Settings ▸ Generation Options (global + Image Overrides)   unchanged (footer text only)
Settings.generationOptions / effectiveOptions / Find / export / CLI   unchanged
```

## 详细设计

### 1. `MainViewModel`

```swift
public struct Input {
    // …
    public let generationOptionsClick: Signal<Void>
    // …
}

public struct Output {
    // …
    /// Whether a window has an image the Generation Options button can act on
    /// (`DocumentState.imagePathForGenerationOptions`).
    public let isGenerationOptionsEnabled: Driver<Bool>
    // …
}
```

```swift
input.generationOptionsClick
    .emitOnNext { [weak self] in
        guard let self, let imagePath = documentState.imagePathForGenerationOptions else { return }
        router.trigger(.imageGenerationOptions(imagePath: imagePath))
    }
    .disposed(by: rx.disposeBag)

let isGenerationOptionsEnabled = Driver.combineLatest(
    documentState.$editorArea.asDriver(),
    documentState.$currentImageNode.asDriver()
)
.map { [documentState] _, _ in documentState.imagePathForGenerationOptions != nil }
.distinctUntilChanged()
```

- `Input` 字段放回 0111 之前的位置（`switchSource` 之后），名字照旧。
- 先 `map` 成 `Bool` 再 `distinctUntilChanged()`，不对 `editorArea` 本身去重（根 `AGENTS.md` *Editor panes*：`EditorArea` 的相等按对象身份比较）。

### 2. `MainRoute` 与 `MainCoordinator`

```swift
/// The Generation Options of the image at this path, in a popover under the
/// toolbar's Generation Options button (proposal `generation-options-toolbar-popover`).
/// Like every route, it carries no view: `MainCoordinator` takes the toolbar
/// item's button to anchor it at.
case imageGenerationOptions(imagePath: String)
/// Closes the popover the window shows, such as the Generation Options one.
case closePopover
```

```swift
case .imageGenerationOptions(let imagePath):
    guard let anchorView = popoverAnchorView(of: rootWindowController.toolbarController.generationOptionsItem) else { return .none() }
    let viewController = ImageGenerationOptionsViewController()
    // A popover taller than the room below its button is moved off the button: it stops short
    // of the screen's bottom edge and scrolls its options instead.
    if let window = anchorView.window, let screen = window.screen {
        let anchorFrameOnScreen = window.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
        viewController.maximumContentHeight = max(240, anchorFrameOnScreen.minY - screen.visibleFrame.minY - 40)
    }
    let viewModel = ImageGenerationOptionsViewModel(imagePath: imagePath, documentState: documentState, router: self)
    viewController.loadViewIfNeeded()
    viewController.setupBindings(for: viewModel)
    return .popover(viewController, relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .maxY, behavior: .transient)
case .closePopover:
    return .closePopover()
```

- 40pt 留给 popover 的箭头与离屏幕底边的空隙；240pt 的下限沿用 sheet 的。

### 3. 弹窗

- `ImageGenerationOptionsViewController` 的 `buttonBar` 改成 `revertAllButton`、弹性空白、`globalOptionsButton`；删 `doneButton` 与它的回车键。`fittingContentSize()` 不变。
- `ImageGenerationOptionsViewModel.Input` 只剩 `updateOption`、`revertOption`、`revertAll`、`showGlobalOptions`。
- 勾选框照旧只在点击时发改动（0111 决策日志：`rx.state` 的初值会把与默认值不同的全局选项记成覆盖）。

### 4. 工具栏

```swift
let generationOptionsItem = IconButtonToolbarItem(itemIdentifier: .Main.generationOptions, icon: .ellipsisCurlybraces).then {
    $0.label = "Generation Options"
}
```

- `defaultItemIdentifiers`：`.Main.attach, .Main.loadFrameworks, .Main.generationOptions, .Main.save, .Main.share, .Main.mcpStatus, .Main.addEditor`。
- `toolbarAllowedItemIdentifiers` 加 `.Main.generationOptions`；`itemForItemIdentifier` 返回 `generationOptionsItem`；`NSToolbarItem.Identifier.Main.generationOptions = "generationOptions"`。

## 替代方案考量

- **菜单项与工具栏按钮都留**：两处入口，键盘用户能从菜单找到。但用户的反馈是菜单入口不方便、要回到工具栏，留着菜单项只是多一处要维护的动态标题与校验；需要时可以再加，并给它一个快捷键。被否（agent 自定，用户可推翻）。
- **工具栏按钮打开现在的 sheet**：改动最小，但 sheet 盖住内容区、要点 Done，用户要的是弹窗。被否。
- **弹窗编辑全局（0111 之前的行为）**：用户明确全局留在设置里不动，弹窗要的是当前镜像。被否。
- **弹窗高度照 sheet 按窗口算**：popover 可以超出窗口，限制它的是屏幕；按窗口算会在小窗口里无谓地滚动。被否。
- **Global Options… 不主动关弹窗，靠 transient 自己关**：设置窗口是程序打开的，不是用户点在弹窗外面，弹窗是否跟着关取决于 AppKit 的细节；显式关掉更确定。被否。

## 影响

### 用户可见变化

- 工具栏重新出现 Generation Options 按钮（三种样式都有，在 Load Frameworks 与 Save 之间）；屏上没有镜像时灰掉。
- 点按钮弹出当前镜像的 Generation Options：内容与原 sheet 相同，没有 Done，点外面或按 Esc 关闭。
- Editor 菜单不再有 Generation Options for “<镜像名>”…，替代路径是工具栏按钮。
- 设置页页脚与内容区「只打印导出的声明」注释里的入口说明改为工具栏。

### 可发现性

- 按钮常驻工具栏，与 0111 之前同一个位置、同一个图标，老用户找得到。
- 弹窗标题是镜像名、副标题是 engine 名，打开就知道改的是哪个镜像；Global Options… 通往全局。

### 数据与配置兼容

- 无变化：`settings.json` 的 `generationOptions` 分支、覆盖的存法与迁移都不动。工具栏不可自定义，没有存下来的配置。

### 平台与最低版本

- 只改 macOS App；最低版本不变。iOS / visionOS 不受影响。

### 发布

- 无新权限、entitlement 或隐私清单条目；不影响公证与 Sparkle。

## 落地步骤

1. **ViewModel 与路由**（已完成） —— 改动地图里 AppCore 的四行与三个测试文件
   - 行为：`generationOptionsButtonOpensTheFocusedPanesImage`
   - 行为：`generationOptionsButtonIsDisabledWithoutAnImage`（侧栏打开镜像后变为可点）
   - 行为：`toolbarButtonTargetsTheFocusedPanesImage`、`toolbarButtonFallsBackToTheSidebarsImageOnAnEmptyTab`、`toolbarButtonHasNothingToActOnWithoutAnImage`（原三条菜单项测试改名）
   - 行为：`globalOptionsClosesThePopoverAndOpensTheSettingsPage`
2. **工具栏、弹窗与菜单**（已完成） —— App 的五行
   - 行为（编译核实）：三种工具栏样式都有 Generation Options 项；Editor 菜单只剩 Code Folding
   - 行为（目视，交给用户）：弹窗位置、最大高度与滚动、没有 Done、Global Options… 关弹窗并打开设置页、无镜像时按钮灰掉
3. **文字与文档**（已完成） —— 改动地图最后三行
   - 行为（读代码核实）：仓库里不再有指向 Editor › Generation Options 的说明（0111 原文与提案索引那一行除外）

- 本机是 Ultra，按项目规矩本机构建与测试：`RuntimeViewerPackages` 跑 `RuntimeViewerAppCoreTests` 里受影响的套件，App 用 Tuist workspace 编一次。原生工程的 target、依赖与设置不变（改的文件都在同步文件夹里），不用改 Tuist 描述。
- 不启动 App，界面目视交给用户。

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章** —— 预计不需要：只换入口，规则与存储不变。
- **有没有引入新术语** —— 预计没有；术语表「镜像覆盖」一条只改入口位置。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-11-29 | Created as Draft | 用户用过 0111 的 Editor 菜单入口后认为不方便，要求回到工具栏弹窗，设置页的全局选项不动。 |
| 2026-11-29 | agent 自定的假设 | 弹窗内容沿用 sheet 的按镜像覆盖编辑；Editor 菜单项删除而不是两处都留；去掉 Done；Global Options… 先关弹窗；最大高度按屏幕算。均在简报里列出。 |
| 2026-11-29 | Accepted | 用户批准，开始实现；确认 Editor 菜单项删掉、只留工具栏按钮，其余假设照提案执行。 |
| 2026-11-29 | In Progress | 在 `feature/generation-options-toolbar-popover` 上开始实现。 |
| 2026-11-29 | 第 1、2 步同一个提交 | 第 1 步给 `MainRoute` 加了 case、给 `MainViewModel.Input` 加了字段，App 里 `MainCoordinator` 的穷尽 switch 与 `MainWindowController` 的 `Input` 要到第 2 步才跟上，单独提交编不过 App。 |
| 2026-11-29 | AGENTS 多写一句 | `RuntimeViewerUsingAppKit/AGENTS.md` 的 *Routes carry no views* 除了加上 Generation Options 弹窗，还写明 popover 不是 presented view controller，要用 `MainRoute.closePopover` 关、不能用 `.dismiss`，免得下一个弹窗踩同一个坑。 |
| 2026-11-29 | 实现完成，待用户看过后收尾 | 在 Ultra 上验证：next 的锁文件钉的 MachOSwiftSection 要比钉住的 MachOKitExtensions 更新的版本，按锁文件编包与 App 都报 `extra argument 'recordsFunctionAddressReferences'`（与本提案无关的已知问题），所以包用 `USING_LOCAL_DEPENDENCIES=1` 编，`ImageGenerationOptionsViewModelTests`、`MainViewModelTests`、`MainViewModelLoadFrameworksTests` 24 条全过；macOS App 用 `RuntimeViewer-Local.xcworkspace` 编过。没有启动 App，界面目视交给用户。文档判断：不需要配套文章，没有新术语；术语表「镜像覆盖」、CLI 指南与 AGENTS 已同步。 |
| 2026-11-30 | Implemented，编号 0117 | 用户要求收尾，与同一批收尾的 0116、0118、0119 一起推进 `next`。合进 `next` 后，iOS 的 `MainSplitViewController` 没跟上 `MainViewModel.Input` 新加的 Generation Options 输入，由一个 iOS 修复补上（iOS 与 macOS 共用 AppCore 的 `MainViewModel` 来自 0116）。配套文档：不需要，只换入口，规则与存储不变。新术语：没有，术语表「镜像覆盖」一条只改了入口位置。 |
