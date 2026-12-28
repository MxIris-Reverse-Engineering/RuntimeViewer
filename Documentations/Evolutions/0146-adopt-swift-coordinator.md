# 0146 - 迁移到 swift-coordinator

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-26
- **最后更新**: 2026-12-28
- **所属愿景**: 无
- **关联提案**: 后续：[升级到 swift-coordinator 0.3.0](0147-swift-coordinator-030.md)。同批起草：swift-coordinator 仓库的《swift-coordinator：AppKit 与 UIKit 共用的协调器库》（起草时在 CocoaCoordinator 的 `docs/Evolutions/draft-swift-coordinator.md`）。本提案排在它的检查点 C1 之后；它的 0.1.0 发版排在本提案的 C1 之后，两个旧仓库的归档排在本提案整体验收之后
- **实现分支 / PR**: `feature/adopt-swift-coordinator`（从 `next` 切出）
- **配套文档**: 无：约束写进各 `AGENTS.md`
- **网页版**: 同目录同名的 `.html`

## 摘要

把 RuntimeViewer 两端的导航库换成 `swift-coordinator`：macOS 端由 CocoaCoordinator 换过来，iOS / visionOS 端由 XCoordinator fork 换过来。两端从此共用同一套路由写法，为抹平两个库的差异而写的平台分支、空实现和边界测试例外全部删除。用户看不到任何变化。

## 动机

完整论证见 swift-coordinator 的提案，这里只写 RuntimeViewer 自己要还的账：

- `DocumentState.swift:500` 的 `SelectionRouter` 与 `AppRoute.swift:39` 的 `UnimplementedRouter` 在 iOS 上各有一段返回 `nil` 的 `viewController` 与 `router(for:)`；空转场上下文按平台写了两份（`DocumentState.swift:622`、`:627`）。
- `AppCoreBoundaryTests.swift:174` 为它们开了 6 行例外，AppCore 因此仍有两处 `import UIKit`。
- `SpecializationViewModel.swift:310` 的 `completeSpecialization(with:)` 只为躲开 XCoordinator 的异步 `trigger` 而存在。
- macOS 端约 60 处调用用的是 CocoaCoordinator 已弃用的写法。

## 前期调研

以 `next` 的 `b1effbc6` 为准。

- **依赖声明**：`RuntimeViewerPackages/Package.swift` 里 `XCoordinator` 从 3.0.0-beta.1、`CocoaCoordinator` 从 0.6.0；只有 `RuntimeViewerArchitectures` 一个 target 直接依赖它们，并再导出给全部上层。
- **不用改的部分**：`.trigger(…)` 约 400 处，写法不变；路由枚举已经都遵循 `Routable`。
- **自定义路由器共 5 个**：`SelectionRouter`、`UnimplementedRouter`、iOS 的 `AppRouter`、测试支持库的 `MockRouter`、`ExportingCompletionViewController.swift:69` 供预览用的另一个 `MockRouter`。
- **自定义转场**：macOS 的 `Transition+Navigation.swift`（驱动 AppKitPlus 的 `NSNavigationController`）与 3 处内联闭包；iOS 的 `SidebarNavigatorViewController.swift:137-165` 与 `MainCoordinator.swift` 末尾没有调用者的 `SplitShowColumn`。
- **初始路由**：iOS 冷启动时，侧栏两级协调器的初始路由今天推迟到窗口成为 key window 之后；换库后在 `init` 里执行。已有 key window 时（第二个窗口）今天走的就是这条路。
- **子协调器靠父节点持有**：`SidebarRuntimeObjectCoordinator` 只被 `SidebarCoordinator` 弱引用，靠导航转场把它加为子节点才活着；侧滑返回后由库剪掉。新库保留这两点。
- **导航控制器的 delegate 仍被库占用**：`ContentNavigationController` 靠覆写 `pushViewController` 与 `setViewControllers` 绕开，不受影响。

## 提议方案

- 用一个依赖换掉两个：macOS 用 `AppKitCoordinator`，iOS、tvOS、visionOS 用 `UIKitCoordinator`，全平台用 `SwiftCoordinator` 与 `RxCoordinator`。`RuntimeViewerArchitectures` 照旧再导出，上层文件不需要新的 import。
- 改名照 swift-coordinator 提案「源码兼容性」的对照表做，不改变任何路由的行为，不调整协调器的分工。
- AppCore 的路由器去掉全部平台分支与 UIKit，边界测试的例外清单清空。
- 先依赖新库的功能分支试迁；两端跑通之后，新库才发 0.1.0，本仓库再改成按版本依赖。

### 非目标

- **把 iOS 的 `AppRouter` 改成协调器**：它要按当前最前的窗口决定在哪弹出，保持自定义路由器。
- **改动导航结构、转场动画或界面**：这次只换库。
- **把 `Transition+Navigation.swift` 移进新库**：见 swift-coordinator 提案的后续项。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Package.swift` | 改 | 删两个旧依赖，加 `swift-coordinator`；试迁时依赖新库的功能分支，之后 `from: "0.1.0"` | 换库 | 1、4 |
| `RuntimeViewerArchitectures/RuntimeViewerArchitectures.swift` | 改 | 再导出新模块；删 `typealias Routable = Route` | 两端同名 | 1 |
| `RuntimeViewerAppCore/Document/DocumentState.swift` · `SelectionRouter` | 改 | 实现 `trigger(_:with:completion:)`；删平台分支、`viewController`、`import UIKit` | 不再需要 | 1 |
| 同上 · `EmptyRouteTransitionContext`（两份） | 删 | completion 不再带上下文 | 不再需要 | 1 |
| `RuntimeViewerAppCore/App/AppRoute.swift` · `UnimplementedRouter`、`AppRouterKey` | 改 | 删 UIKit 段落；`any Router<AppRoute> & Sendable` 简化为 `any Router<AppRoute>` | `Router` 已是 `Sendable` | 1 |
| `RuntimeViewerAppCore/Specialization/SpecializationViewModel.swift` · `completeSpecialization(with:)` | 改 | 并回调用处 | 新库没有异步 `trigger` | 1 |
| `RuntimeViewerAppUI/App/AppRouter+UIKit.swift` · `AppRouter` | 改 | 只实现 `trigger(_:with:completion:)` | 同上 | 1 |
| `RuntimeViewerAppUI/App/AppCoordinator.swift` · `AppCoordinator` | 改 | 换 import；能去掉 `@unchecked Sendable` 就去掉 | 同上 | 1 |
| `RuntimeViewerAppUI/Base/Transition+Navigation.swift` | 改 | 换 import；五个转场改成 `{ context, completion in }` 闭包 | 弃用写法已删 | 1 |
| `Tests/RuntimeViewerAppTestingSupport/MockRouter.swift` | 改 | 实现 `trigger(_:with:completion:)` | 同上 | 1 |
| `Tests/RuntimeViewerAppCoreTests/AppCoreBoundaryTests.swift` | 改 | 清空 `allowedLines`；协调器类名单照新库更新 | 例外已不存在 | 1 |
| `Tests/RuntimeViewerAppCoreTests/CrossPlatformSourceGuardTests.swift` | 改 | 写死的 `CocoaCoordinator` 换成 `AppKitCoordinator` | 库名变了 | 1 |
| `RuntimeViewerUsingAppKit/**/*Coordinator.swift`（12 个中 9 个）、`Base/TabViewController.swift`、`Exporting/ExportingCompletionViewController.swift` | 改 | 按对照表改名；3 处内联闭包改用 `.perform { }` | 弃用写法已删 | 2 |
| `RuntimeViewerUsingUIKit/**/*Coordinator.swift`（7 个） | 改 | `BaseCoordinator` → `ViewCoordinator` 等改名 | 两端统一 | 3 |
| `RuntimeViewerUsingUIKit/Sidebar/SidebarNavigatorViewController.swift` | 改 | 两个转场改闭包；自写的 `perform(_:)` 删掉，用库里的 | 库已提供 | 3 |
| `RuntimeViewerUsingUIKit/Main/MainCoordinator.swift` · `SplitShowColumn`、`show(column:)` | 删 | 没有调用者 | 清理 | 3 |
| `RuntimeViewerPackages/Package.resolved`、`RuntimeViewerCommandLine/Package.resolved`、三个 workspace 的 `Package.resolved` | 改 | 换成新库的版本 | 依赖变了 | 4 |
| `AGENTS.md`、`RuntimeViewerPackages/Sources/AGENTS.md`、`RuntimeViewerUsingUIKit/AGENTS.md` | 改 | 库名；删掉异步 `trigger` 的坑与 AppCore 例外的说明 | 与代码一致 | 5 |

## 架构图

```text
RuntimeViewerPackages
~ RuntimeViewerArchitectures      re-exports
-   CocoaCoordinator, RxCocoaCoordinator            (macOS)
-   XCoordinator, XCoordinatorRx                    (iOS family)
-   typealias Routable = Route
+   SwiftCoordinator, RxCoordinator                 (every platform)
+   AppKitCoordinator                               (macOS)
+   UIKitCoordinator                                (iOS family)
~ RuntimeViewerAppCore
~   SelectionRouter, UnimplementedRouter            trigger(_:with:completion:) only
-   EmptyRouteTransitionContext x2, import UIKit x2
~ RuntimeViewerAppUI
~   AppCoordinator (macOS), AppRouter (iOS), Transition+Navigation
~ RuntimeViewerUsingAppKit        9 of 12 coordinators, deprecated spellings
~ RuntimeViewerUsingUIKit         7 coordinators, BaseCoordinator -> ViewCoordinator
```

## 界面原型图

无：只换导航库，窗口、面板与视图的布局都不变。

## 详细设计

路由器在两端收敛成同一段代码，没有 `#if`：

```swift
private final class SelectionRouter: Router {
    unowned let documentState: DocumentState

    let routeRelay = PublishRelay<SelectionRoute>()

    init(documentState: DocumentState) {
        self.documentState = documentState
    }

    func trigger(_ route: SelectionRoute, with options: TransitionOptions, completion: PresentationHandler?) {
        // The body is unchanged, up to the last line:
        completion?()
    }
}
```

iOS 侧栏的自定义转场：

```swift
typealias SidebarNavigatorTransition = Transition<SidebarNavigatorViewController>

extension Transition where ViewController == SidebarNavigatorViewController {
    static func setNavigatorPages(_ pages: [SidebarNavigatorViewController.Page]) -> Self {
        Self { context, completion in
            context.viewController.setPages(pages)
            completion()
        }
    }

    static func selectNavigator(at index: Int) -> Self {
        Self { context, completion in
            context.viewController.select(index: index)
            completion()
        }
    }
}
```

依赖声明，试迁结束后：

```swift
.product(name: "SwiftCoordinator", package: "swift-coordinator"),
.product(name: "RxCoordinator", package: "swift-coordinator"),
.product(name: "AppKitCoordinator", package: "swift-coordinator", condition: .when(platforms: appkitPlatforms)),
.product(name: "UIKitCoordinator", package: "swift-coordinator", condition: .when(platforms: uikitPlatforms)),
```

## 影响

### 用户可见变化

没有。iOS 冷启动时侧栏内容会比现在早一点就绪（不再等窗口成为 key window），界面与操作不变。

### 可发现性

不适用：没有新功能。

## 落地步骤

1. **包：换依赖（新库的功能分支），改 AppCore、AppUI 与测试（完成）** —— 改动地图标步骤 1 的各行
   - 依赖：swift-coordinator 提案的 C1
   - 行为：
     - AppCore 在 iOS 与 macOS 上编译同一份路由器代码，没有 `import UIKit`
     - 边界测试没有任何例外，AppCore 出现界面类型就失败
     - 选中、切换镜像、开关标签等路由照旧改变文档并发出同样的路由
   - 验收：`RuntimeViewerPackages` 的 `swift test --filter 'RuntimeViewerAppCoreTests|RuntimeViewerAppUITests'` → 退出码 0；`grep -rn "import UIKit" Sources/RuntimeViewerAppCore` → 没有输出
   - 证据：`RuntimeViewerAppUITests` 345 条里失败 5 条，与 `next` 上的 5 条相同；`RuntimeViewerAppCoreTests` 1351 条里 5 条在机器满载时等后台索引超时，单独重跑它们所在的 5 个套件 → 退出码 0，34 条；其余 6 个目标 395 条通过。`grep -rn "import UIKit" Sources/RuntimeViewerAppCore` → 没有输出
2. **macOS app：12 个协调器（完成）** —— 改动地图标步骤 2 的一行
   - 依赖：步骤 1
   - 行为：
     - 主窗口打开后侧栏、内容区、检查器照旧出现
     - 查找、报告、在侧栏中显示、导出、特化、词云的窗口与弹出层照旧打开和关闭
   - 验收：编译 `RuntimeViewer macOS` scheme 的 Debug 配置 → 退出码 0；启动后截图 → 三栏都有内容。弹出层与 sheet：要你看，清单随汇报给出
   - 证据：`RuntimeViewer macOS` 编译 → 退出码 0；启动后截图，欢迎窗口正常，没有崩溃报告。主窗口三栏、导出与批量导出的每一步、各个弹出层与 sheet，2026-12-28 在 3.1.0 的调试版上逐个看过，都正常
3. **iOS app：7 个协调器与自定义转场（完成）** —— 改动地图标步骤 3 的各行
   - 依赖：步骤 1
   - 行为：
     - 冷启动第一个窗口时，侧栏的镜像列表立即出现
     - 点镜像进入对象列表，点对象显示接口；返回与侧滑返回后，文档状态跟着界面走
     - 分栏折叠与展开后，内容区与当前标签一致
     - 自定义范围的 sheet 照旧弹出与关闭
   - 验收：编译 `RuntimeViewer iOS` 与 `RuntimeViewer visionOS` 两个 scheme → 退出码 0；在 iPhone 与 iPad 模拟器上各冷启动一次，点击走完上面四条并截图 → 与换库前的截图一致
   - 证据：`RuntimeViewer iOS`、`RuntimeViewer visionOS` 编译 → 退出码 0。模拟器：iPhone（iOS 26.5、27.2）冷启动、进镜像与对象、连续侧滑返回、再进同一镜像；iPhone（27.2）自定义范围 sheet 开关两次；iPad 切对象、收展侧栏、横竖屏、两栏各自返回 → 都正常

C1. **检查点：两端试迁通过（完成）** —— 依赖：步骤 2、3
   - 验收：全部包测试 → 退出码 0；试迁中发现的接口问题已改回 swift-coordinator 并重跑通过。到这里新库可以发 0.1.0
   - 证据：同步骤 1–3，用的是新库发布前最后一个代码提交。带三个私有 trait 的包测试编不过：没钉版本的私有依赖要求比锁定文件更新的 `MachOKit`，`next` 的锁定文件相同；留到步骤 4 更新依赖后再跑

4. **改成按版本依赖（完成）** —— 改动地图标步骤 4 的各行
   - 依赖：C1、swift-coordinator 0.1.0
   - 行为：干净检出不带本地路径也能解析和编译；命令行工具照常构建
   - 验收：`./UpdatePackagesScript.sh` 后三个 workspace 都解析到 0.1.0；重编 macOS 与 iOS scheme、`swift build` 命令行工具 → 退出码 0；五份 `Package.resolved` 里没有 `CocoaCoordinator` 与 `XCoordinator`
   - 证据：三个 workspace 以「只认锁定文件」的方式解析到 0.1.0；`RuntimeViewer macOS`、`RuntimeViewer iOS`、`RuntimeViewer iOS Jailbroken`、`swift build` 命令行工具 → 退出码全为 0；锁定文件里没有两个旧库。带三个私有 trait 的包测试能编过，失败 7 条：5 条与 `next` 相同，2 条等后台索引超时，单独跑通过
5. **文档（完成）** —— 改动地图标步骤 5 的一行
   - 依赖：步骤 4
   - 行为：agent 指令里的库名与约束和代码一致
   - 验收：`grep -rnE "CocoaCoordinator|XCoordinator"` 三份 `AGENTS.md` → 没有输出
   - 证据：`grep -rnE "CocoaCoordinator|XCoordinator"` 三份 `AGENTS.md` → 没有输出

## 实测结果

swift-coordinator 0.1.0，Xcode 27.2：

| 验证 | 结果 |
|---|---|
| macOS、iOS、visionOS、越狱版、命令行工具编译 | 退出码全为 0 |
| `RuntimeViewerAppUITests` | 345 条，5 条失败，与 `next` 相同 |
| `RuntimeViewerAppCoreTests` | 1351 条；满载时有 2 到 5 条等后台索引超时，单独跑所在套件全部通过 |
| 其余 6 个包测试目标 | 395 条全部通过 |
| iPhone 模拟器（iOS 26.5、27.2）、iPad 模拟器 | 导航、侧滑返回、分栏收展、横竖屏、sheet 正常 |

macOS 的主窗口、导出与弹出层在 3.1.0 的调试版上看过；只有框架加载失败时才出现的 sheet 没看。没有在真机上跑。

## 后续项

- **换用 `SceneCoordinator`**：swift-coordinator 0.2.0 起在 UIKit 端提供管 `UIWindowScene` 的协调器，`SceneDelegate` 与 `FileController` 开新窗口的代码可以换过去。另起提案。
- **等后台索引的测试满载时会超时**：`BackgroundWorkProcessActivityTests` 等 5 个套件的时限是 120 或 180 秒，全部测试并行、机器又忙时不够用。与换库无关。
- **`SelectionRouter` 在路由没有改变任何东西时不调用 completion**：现状如此，没有调用方依赖它；新库的 `triggerAndWait` 遇到这种路由器会一直等。换库时不改行为，另行处理。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-26 | Created as Draft | 两端共用一套路由写法，删掉为抹平两个库的差异写的代码 |
| 2026-12-26 | 可选工序 | 用了带验收；独立方案对比与小实验在 swift-coordinator 提案里做过，这里不重做 |
| 2026-12-26 | 迁移方式 | 两端在一个分支里一次改完，先用本地路径试迁，再发版；否了先保留弃用 API 分两次迁 |
| 2026-12-26 | iOS 验收 | 用户同意为这次迁移启动 iOS 模拟器并点击验收 |
| 2026-12-26 | 试迁用分支依赖 | 新库的功能分支已推送，按分支依赖在每台机器上都能直接编，不必在各台建本地路径链接 |
| 2026-12-26 | Accepted | 用户批准，排在 swift-coordinator 的检查点 C1 之后开始；每步交给 subagent |
| 2026-12-27 | 试迁通过 | 步骤 5 的文档随试迁一起改完；步骤 4 等新库 0.1.0 发布 |
| 2026-12-27 | 锁定文件只换协调器库 | 更新脚本会连带升 30 多个无关依赖；混在一起，出了问题分不清来源 |
| 2026-12-28 | Implemented | 已随 3.1.0 发布，用户验收通过，取号 0146。约束已写进各 `AGENTS.md`，不另配文档；没有新术语要登记 |
