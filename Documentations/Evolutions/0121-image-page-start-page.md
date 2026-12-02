# 0121 - 镜像页改成起始页

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-02
- **最后更新**: 2026-12-02
- **所属愿景**: 无
- **关联提案**: [0092 编辑栏的路径栏](0092-editor-jump-bar.md)（镜像页的来历）、[0106 空编辑栏的起始页](0106-editor-start-page.md)（起始页的来历）
- **实现分支 / PR**: `feature/image-page-start-page`（已合进 `next`）
- **配套文档**: 无（判断见决策日志）
- **网页版**: 同目录同名的 `.html`

## 摘要

编辑栏打开一个镜像、还没选对象时显示的「镜像页」，索引完成后不再显示摘要（镜像图标、名字、路径、各种类的对象数和「Choose an object in the jump bar」），改成起始页：顶部是 Open Quickly 搜索框，下面的 Recent Objects 列出**这个镜像**的最近对象，与侧栏停在哪里无关。索引中的进度视图、加载失败时的错误与 Try Again 照旧。实现上镜像页嵌入一个起始页子控制器，`ContentPlaceholderViewModel` 多一种最近列表来源 `.objects(ofImageAt:)`，`ContentImageViewModel` 的摘要随之删掉。只涉及 macOS：iOS 版没有镜像页。

## 动机

0092 加镜像页时，索引完成后的那一页只是一块写着镜像信息的占位：用户在这里能做的只有回到路径栏末段的「No Selection」菜单里挑对象。用户看过这一页后决定不要它，要换成起始页——起始页（0106）本身就是 Xcode 初始编辑器的样子，有 Open Quickly 搜索框和最近列表，在这一页上就能直接打开对象。

最近列表不能照搬空标签页的规则「跟着侧栏走」：从路径栏打开镜像时侧栏不动（0092 的设计，`DocumentState` 不发 `.switchImage`），侧栏这时可能停在镜像列表或别的镜像里，跟着侧栏就会在 AppKit 的镜像页上列出别的镜像的最近对象。所以镜像页上的最近列表固定列这一页的镜像。

## 前期调研

- **镜像页现状**：`ContentCoordinator` 的第四种 scene（`.image`），`enterImageScene(for:forceRebind:)` 每次绑定镜像时新建一个 `ContentImageViewModel` 绑到每栏一份的 `ContentImageViewController`（`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Content/ContentCoordinator.swift:136`）。ViewModel 的状态枚举 `.starting` / `.indexing` / `.indexed(Summary)` / `.failed(message:)`，`Summary` 只是按种类数对象（`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Content/ContentImageViewModel.swift:18`）。视图在 `.indexed` 时显示 `summaryStackView`（图标、名字、路径、计数、提示），`.indexing` 时显示 `ImageIndexingProgressView`，`.failed` 时显示错误与 Try Again（`ContentImageViewController.swift:136`）。
- **为什么进度与失败页必须留下**：路径栏自己不索引镜像，它末段的对象菜单只在引擎报告镜像已索引后才读对象；索引由镜像页或内容区发起（`RuntimeViewerUsingAppKit/AGENTS.md`，*Filter fields* 一节「The jump bar indexes nothing itself」）。去掉镜像页的索引，路径栏选了没索引的镜像就再也列不出对象。
- **起始页现状**：`ContentPlaceholderViewController` / `ContentPlaceholderViewModel`，每栏一份、给所有空标签共用（`ContentCoordinator.placeholderViewController`）。最近列表在 `followRecentItems()` 里按 `documentState.$currentImageNode` 选：侧栏在镜像列表时列引擎的最近镜像（标题 Recent Images），在某个镜像里时列它的最近对象（标题 Recent Objects），并先等侧栏对象列表加载完（`waitsForImageList(ofImageAt:in:)`，来由见 `Documentations/ResolvedIssues/2026-11-22-bookmarks-and-start-page-open-objects-while-indexing.md`）。路径按引擎的 canonical 形式比较（`engine.canonicalImagePath(_:)`）。最近列表为空时标题与列表一起隐藏，只剩搜索框（`ContentPlaceholderViewController.swift:323`）。
- **最近对象从哪来**：`RecentRuntimeImagesRecorder` 在侧栏进入镜像、焦点栏显示镜像页或对象时把镜像与对象记进 `AppDefaults.recentRuntimeImagesByEngine`；`RecentRuntimeImages.objects(ofImageAt:in:)` 按 canonical 路径取一个镜像的最近对象（`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/EditorArea/RecentRuntimeImages.swift:51`）。镜像页本来就会被记录，不需要新的存储。
- **打开最近对象走哪条路**：起始页经 `DocumentState.open(_:in:)`，对象发 `.open(object, in:)`，镜像额外发 `.switchImage`（`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/OpenQuickly/DocumentState+OpenQuicklyItem.swift`）。打开前先 `.focusEditorPane(editorPaneID)`，所以嵌在镜像页里的起始页打开的对象落在同一栏。
- **侧栏对象列表的等待在镜像页上不需要**：那次等待是为了让起始页不比侧栏先列出还在索引的镜像的对象；镜像页的起始页只在 `ContentImageViewModel` 报告 `.indexed` 之后才显示，镜像已经在引擎里索引好了。
- **起始页能否重复绑定**：`setupBindings(for:)` 里的订阅都进 `rx.disposeBag`，`viewDidLoad` 里只设一次的 delegate 与闭包不依赖 ViewModel（`ContentPlaceholderViewController.swift:209`、`:236`），可以每个镜像换一个 ViewModel 重新绑定。重新绑定会让表格的 `rx.items` 从空列表开始（UI 层 AGENTS.md 的 *Reusable panes*），但绑定时镜像页处在 `.starting`，起始页是隐藏的，看不到清空。
- **焦点**：编辑区让一栏拿焦点时取栏内顶层控制器的 `EditorPaneContent.focusableView`（`EditorPaneViewController.swift:93`、`EditorAreaViewController.swift:149`）。镜像页现在返回 `nil`，起始页返回搜索框。
- **iOS**：`ContentImageViewModel` 只在 macOS 的 `ContentCoordinator` 里用，iOS 前端没有镜像页（`grep` 全仓）。

## 提议方案

1. **`ContentPlaceholderViewModel` 多一种最近列表来源**：新增 `RecentItemsSource`，`.sidebar`（默认，空标签页照旧）与 `.objects(ofImageAt:)`。后者只列那个镜像（按引擎 canonical 形式）的最近对象，标题固定 Recent Objects，不看 `$currentImageNode`，也不等侧栏对象列表。其余行为——Open Quickly 搜索、Show All、`startOver()`、打开前先聚焦本栏、读文件时的占位——不变。
2. **`ContentImageViewModel` 去掉摘要**：`.indexed(Summary)` 改为 `.indexed`，删除 `Summary` 与 `ObjectCount`。索引、进度、失败与重试不变；`Indexer` 与 `index(imageAt:on:reportProgress:)` 的签名不动（后者的测试要核对建出的对象），页面只是不再读返回的对象。
3. **`ContentImageViewController` 嵌入起始页**：删除图标、名字、路径、计数、提示与 `summaryStackView`；构造时接收一个 `ContentPlaceholderViewController` 作为子控制器，铺满 `containerView`，`.indexed` 时显示、其余状态隐藏。`focusableView` 在 `.indexed` 时转给起始页（即搜索框），其余状态仍为 `nil`。
4. **`ContentCoordinator` 负责创建**：每栏一份镜像页专用的起始页控制器（与空标签页那份分开），`enterImageScene` 每次绑定镜像时新建 `ContentPlaceholderViewModel(…, recentItemsSource: .objects(ofImageAt: imagePath))` 绑上去，再照旧绑 `ContentImageViewModel`。`.back` 重新进入同一镜像时两者都不重新绑定。

本方案采用的假设（用户可以推翻）：

- 索引中的进度视图与失败页保留，只换掉索引完成后的那一页。
- 镜像页上的 Open Quickly 搜索与空标签页一样搜整个引擎的镜像与已索引对象，不限于这个镜像。
- 索引完成、起始页出现时不把焦点抢进搜索框：用户可能正在侧栏里操作。之后这一栏拿到焦点时焦点进搜索框，与空标签页一致。
- 这个镜像还没有最近对象时，页面只剩搜索框（起始页对空列表的现有处理）。

### 非目标

- 不把镜像页的搜索限定在这个镜像里。
- 不把被删掉的信息（镜像路径、各种类对象数）挪到别处显示；路径在路径栏里，对象种类在侧栏的分组标题里。
- 不改空标签页的起始页：它的最近列表照旧跟着侧栏走。
- 不合并 `ContentImageViewModel` 与 `ContentPlaceholderViewModel`。
- 不给 iOS 加镜像页。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Content/ContentPlaceholderViewModel.swift` · `ContentPlaceholderViewModel` | 修改 | 新增 `RecentItemsSource` 枚举与 `init` 的 `recentItemsSource:` 参数（默认 `.sidebar`）；`followRecentItems()` 按来源取镜像路径，`.objects(ofImageAt:)` 下不等侧栏对象列表；类型注释补上镜像页的用法 | 镜像页的起始页列固定镜像的最近对象 | 1 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/ContentStartPageViewModelTests.swift` | 修改 | `makeStartPage` 加 `recentItemsSource` 参数；加镜像来源的用例 | 覆盖新来源 | 1 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Content/ContentImageViewModel.swift` · `ContentImageViewModel` | 修改 | `State.indexed(Summary)` → `.indexed`；删除 `Summary`、`ObjectCount` 与只剩测试在用的 `imageName`；类型与状态的注释改写 | 摘要不再显示 | 2 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/ContentImageViewModelTests.swift` | 修改 | 期望改为 `.indexed`；删除「按种类计数」用例 | 跟上状态枚举 | 2 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Content/ContentImageViewController.swift` · `ContentImageViewController` | 修改 | 删除摘要的五个视图、`summaryStackView`、`objectCountsText(of:)`；`init(startPageViewController:)` 嵌入子控制器，`apply(_:)` 按状态显隐；`focusableView` 转给起始页 | 索引完成后显示起始页 | 3 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Content/ContentCoordinator.swift` · `ContentCoordinator` | 修改 | 新增每栏一份的 `imageStartPageViewController`；`imageViewController` 用它构造；`enterImageScene` 同时新建并绑定镜像来源的 `ContentPlaceholderViewModel` | 协调器负责创建控制器与 ViewModel | 3 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Content/ContentPlaceholderViewController.swift` · `ContentPlaceholderViewController` | 修改 | 只改类型注释：它也是镜像页索引完成后的那一页 | 注释与行为一致 | 3 |
| `RuntimeViewerUsingAppKit/AGENTS.md` | 修改 | *Navigator Pages Run Under Their Bars* 里起始页那一条补一句：镜像页索引完成后也显示起始页，最近列表列这个镜像的对象 | 规则文件与代码一致 | 4 |
| `Documentations/Glossary.md` | 修改 | 「镜像页」条目改写：完成后显示起始页；出处加本提案 | 术语定义变了 | 4 |
| `Documentations/Evolutions/README.md` | 修改 | 登记本草案，落地时改为编号 | 提案索引 | 0 |

## 架构图

改了什么：

```text
ContentCoordinator                                   (one per editor pane)
├── placeholderViewController: ContentPlaceholderViewController        (empty tabs, unchanged)
│     └── ContentPlaceholderViewModel(recentItemsSource: .sidebar)
+├── imageStartPageViewController: ContentPlaceholderViewController    (image scene only)
└── imageViewController: ContentImageViewController(startPageViewController:)
      ├── ImageIndexingProgressView                                    (.indexing, kept)
      ├── failureStackView: message + Try Again                        (.failed, kept)
-     ├── summaryStackView: icon, name, path, object counts, hint      (.indexed)
+     └── child: imageStartPageViewController                          (.indexed)
+           └── ContentPlaceholderViewModel(recentItemsSource: .objects(ofImageAt: imagePath))

ContentImageViewModel.State
  .starting | .indexing | .failed(message:)
- .indexed(Summary)          - struct Summary, - struct ObjectCount
+ .indexed
```

数据流：

```text
jump bar / Open Quickly / start page picks an image
  → SelectionRoute.openImage(path) → ContentRoute.image(path)
  → ContentCoordinator.enterImageScene(for: path)
+     ContentPlaceholderViewModel(.objects(ofImageAt: path))
+       appDefaults.$recentRuntimeImagesByEngine
+         → RecentRuntimeImages.objects(ofImageAt: canonicalImagePath(path))
+         → recentItems, title "Recent Objects"           (no sidebar, no image list wait)
      ContentImageViewModel(imagePath: path)
        .starting → .indexing (progress) → .indexed | .failed (Try Again)
  ContentImageViewController.apply(state)
-     .indexed → summaryStackView
+     .indexed → start page child: Open Quickly field + Recent Objects of path
```

## 详细设计

`ContentPlaceholderViewModel` 的新接口：

```swift
public final class ContentPlaceholderViewModel: ViewModel<ContentRoute> {
    /// Where the start page's recent list comes from.
    public enum RecentItemsSource: Equatable, Sendable {
        /// What the sidebar picks: the engine's recent images while it is at its image list, the
        /// recent objects of the image it is in once its object list has loaded. An empty tab's page.
        case sidebar

        /// The recent objects of the image at `imagePath`, wherever the sidebar is: the page an
        /// image page shows once the image is indexed.
        case objects(ofImageAt: String)
    }

    public init(
        documentState: DocumentState,
        router: any Router<ContentRoute>,
        editorPaneID: EditorPane.ID? = nil,
        recentItemsSource: RecentItemsSource = .sidebar
    )
}
```

调用点：

```swift
// An empty tab (unchanged).
ContentPlaceholderViewModel(documentState: documentState, router: self, editorPaneID: editorPaneID)

// An image page.
ContentPlaceholderViewModel(documentState: documentState, router: self, editorPaneID: editorPaneID, recentItemsSource: .objects(ofImageAt: imagePath))
```

`followRecentItems()` 只换掉「列哪个镜像」的那一路输入：

```swift
let listedImagePath: Observable<String?> = switch recentItemsSource {
case .sidebar:
    documentState.$currentImageNode.asObservable().map { $0?.path }.distinctUntilChanged()
case .objects(let imagePath):
    .just(imagePath)
}
```

`flatMapLatest` 里有镜像路径时照旧按 canonical 路径取最近对象；只有 `.sidebar` 才与 `waitsForImageList(ofImageAt:in:)` 合并。标题仍由「有没有镜像路径」决定，所以 `.objects(ofImageAt:)` 总是 Recent Objects。`recentListSource` 的比较与 Show All 的复位逻辑不变。

`ContentImageViewController`：

```swift
final class ContentImageViewController: BaseViewController<ContentImageViewModel> {
    /// The start page shown once the image is indexed, which the coordinator makes and binds.
    private let startPageViewController: ContentPlaceholderViewController

    init(startPageViewController: ContentPlaceholderViewController)
}

extension ContentImageViewController: EditorPaneContent {
    /// The start page's Open Quickly field once the image is indexed; nothing before.
    var focusableView: NSView? { isShowingStartPage ? startPageViewController.focusableView : nil }
}
```

子控制器在 `viewDidLoad` 里 `addChild`，视图铺满 `containerView`，加在进度视图与失败页之前。`apply(_:)` 里 `.indexed` 显示子视图、隐藏另外两块，其余状态隐藏子视图；隐藏时先让焦点离开子视图，与起始页读文件时的 `resignFocus(within:)` 同一做法。构造器先存下子控制器再调 `super.init()`（`BaseViewController.init(viewModel:)` 的参数默认 `nil`）；基类把 `init?(coder:)` 标成了不可用，子类不必再写；`AttachToProcessViewController` 是同样写法的先例（`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Attach Process/AttachToProcessViewController.swift:90`）。

`ContentCoordinator.enterImageScene(for:forceRebind:)`：

```swift
if forceRebind || currentScene != .image || boundImagePath != imagePath {
    boundImagePath = imagePath
    let startPageViewModel = ContentPlaceholderViewModel(
        documentState: documentState,
        router: self,
        editorPaneID: editorPaneID,
        recentItemsSource: .objects(ofImageAt: imagePath)
    )
    imageStartPageViewController.setupBindings(for: startPageViewModel)
    let viewModel = ContentImageViewModel(imagePath: imagePath, documentState: documentState, router: self)
    imageViewController.setupBindings(for: viewModel)
    imageViewController.loadViewIfNeeded()
}
```

## 替代方案考量

- **最近列表跟着侧栏走（与空标签页完全一样）**：最省事，但从路径栏打开镜像时侧栏不动，列出来的可能是别的镜像的对象，或者是最近镜像。用户定了列这个镜像的最近对象。
- **索引完成后由协调器把这一栏切到空标签页那份起始页**：索引状态在 `ContentImageViewModel` 里，协调器要另外订阅它；那份起始页跟着侧栏走，还被所有空标签共用，`startOver()` 的时机会混在一起；Back 回到镜像条目时还得重新判断显示哪一页。
- **把索引并进 `ContentPlaceholderViewModel`，镜像页直接就是起始页**：起始页的 `Placeholder` 再加「索引中」「失败」两种即可共用一个控制器，但这个 ViewModel 已有约 600 行、管着读文件与等侧栏两种占位，再接一套索引状态机就是两件事挤在一起；`ContentImageViewModel` 已有的状态机和测试也要整体搬家。
- **摘要留在起始页上方**：用户明确不要那一页。

## 影响

### 用户可见变化

- 编辑栏打开一个镜像（路径栏选镜像，或从 Open Quickly、起始页打开镜像）、索引完成后，显示起始页：Open Quickly 搜索框，加上这个镜像的 Recent Objects。不再显示镜像图标、名字、路径、各种类的对象数和「Choose an object in the jump bar」。
- 索引中的进度、加载失败的错误与 Try Again 不变。
- 被删掉的信息的去处：镜像的路径在路径栏里逐段显示；对象从镜像页的最近列表、搜索框、路径栏末段或侧栏打开。各种类的对象数不再有地方显示。

### 可发现性

没有新入口，镜像页出现的时机不变。

### 数据与配置兼容

只读已有的 `AppDefaults.recentRuntimeImagesByEngine`，不新增、不迁移任何存储。

### 平台与最低版本

只涉及 macOS（iOS、visionOS 没有镜像页）；最低版本不变。

### 发布

不需要新权限或 entitlement，不影响公证与 Sparkle。

## 落地步骤

1. ✅ **起始页按镜像列最近对象** —— 改动地图第 1、2 行
   - 行为：an image page's start page lists that image's recent objects under Recent Objects with the sidebar at its image list
   - 行为：an image page's start page keeps listing its own image when the sidebar goes into another image
   - 行为：an image page's start page lists its objects without waiting for the sidebar's object list
   - 行为：an image page's start page finds objects filed under the image's canonical spelling
   - 行为：an empty tab's start page still follows the sidebar（现有用例保持通过）
2. ✅ **镜像页的 ViewModel 去掉摘要** —— 第 3、4 行
   - 行为：an image indexed already shows its page without the progress view in between（期望改为 `.indexed`）
   - 行为：a slow image shows the progress view with the indexing's progress, then its page
   - 行为：an image that fails says why, and Try Again tries again
3. ✅ **镜像页嵌入起始页** —— 第 5、6、7 行
   - 行为：索引完成后显示起始页，索引中显示进度，失败显示错误与 Try Again（App 构建通过，界面由用户目视）
   - 行为：`.back` 重新进入同一镜像不重新绑定，最近列表与搜索框的内容保留
   - 行为：起始页出现后，这一栏拿到焦点时焦点进搜索框
4. ✅ **文档** —— 第 8、9 行，以及 `ContentImageViewModel`、`ContentImageViewController` 类型注释（已在第 2、3 步改）

验证（2026-12-02）：Ultra 负载高于转机门槛，包级测试在家里的 MacBook Pro（macOS 27.2、Xcode 27.2）上跑——起始页、镜像页、起始页占位、Open Quickly 搜索、两项边界检查、跨平台源码检查与等侧栏列表的两组，共 9 个套件 75 条全过；`--filter RuntimeViewerAppCoreTests` 整包 1150 条里 4 条失败，都是已知在整包跑时才红或基线上同样红的超时与等待（交叉引用的 Call Hierarchy、Always Index 撤掉引擎、语料构建期间的后台活动、书签页等侧栏列表），单独重跑这几个套件 42 条全过，与本次改动无关。App 在 Ultra 上经 Tuist workspace 以 Debug 编译通过。界面没有目视过，交给用户（本仓库约定不在用户开着 App 时另启完整 App）。RuntimeViewerAppUITests 没跑：这次没有改 AppUI 的代码，那里也不引用被删的类型，而它的测试会开窗口，远端要先点亮显示器。

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章** —— 不需要：没有 App 之外的调用方，规则已写进 UI 层 AGENTS.md。
- **有没有引入新术语** —— 没有；术语表「镜像页」条目的定义已随之改写。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-02 | Created as Draft | 用户看过路径栏打开镜像后的摘要页，决定不要它，换成起始页 |
| 2026-12-02 | 最近列表列这个镜像的最近对象，不跟侧栏 | 用户的决定：从路径栏打开镜像时侧栏不动，跟侧栏会列出别的镜像的对象 |
| 2026-12-02 | 走轻量档提案 | 用户的决定 |
| 2026-12-02 | Accepted | 用户批准，开始实现 |
| 2026-12-02 | In Progress | 在功能分支上开始实现；第一个实现提交漏改了状态，随第二个提交补上 |
| 2026-12-02 | 删掉 `ContentImageViewModel.imageName` | 镜像页不再显示镜像名后，它只剩测试在用 |
| 2026-12-02 | 第 2、3、4 步合成一个提交 | 删掉 `Summary` 后旧的镜像页视图编不过，分开提交时中间那个提交的 App 构建不过；文档随代码同批 |
| 2026-12-02 | 实现完成，待用户看过后收尾 | 四步都已提交并推送功能分支；不配套专题文章（没有 App 之外的调用方，规则在 UI 层 AGENTS.md），没有新术语，术语表「镜像页」条目已改写 |
| 2026-12-02 | Implemented，落地为 0121 | 用户确认收尾；四步全部完成，没有暂缓的后续项 |
