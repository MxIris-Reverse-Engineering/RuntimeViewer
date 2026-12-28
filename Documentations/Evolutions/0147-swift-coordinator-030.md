# 0147 - 升级到 swift-coordinator 0.3.0

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-28
- **最后更新**: 2026-12-28
- **所属愿景**: 无
- **关联提案**: 前序：[迁移到 swift-coordinator](0146-adopt-swift-coordinator.md)。依赖 swift-coordinator 仓库的《AppKit 端的 Transition 改成单个参数》（那边的 0007），紧接着它发布 0.3.0 落地
- **实现分支 / PR**: `feature/swift-coordinator-0.3`
- **配套文档**: 无：约束写进各 `AGENTS.md`
- **网页版**: 同目录同名的 `.html`

## 摘要

把 `swift-coordinator` 从 0.1.0 升到 0.3.0。macOS 端的 `Transition<Void, X>` 写成 `Transition<X>`，窗口协调器对分栏、导出步骤的转场写明作用在哪个控制器上。iOS 端只处理一条改名警告。用户看不到任何变化。

## 动机

- 0.3.0 是破坏性版本。依赖写的是 `from: "0.1.0"`，它发布后重新解析依赖会自动升上来，macOS 端随之编不过，不如主动升。
- macOS 端 8 处 `Transition<Void, X>` 里的 `Void` 不表达任何东西；三组自己的转场扩展都要判断控制器是否为空，而它从不为空。
- 两端的转场写法从此相同，`Transition+Navigation.swift` 这类扩展以后可以照搬。

## 前期调研

先在 0.1.0 的迁移分支上试迁，再合进 3.1.0。

- **小实验：整个 macOS 端按 0.3.0 的写法改一遍** —— 做法：依赖指向 swift-coordinator 的功能分支，照它迁移指南的对照表改；结论：17 个文件，加 61 行、减 59 行，没有遇到对照表之外的情况；证据：`RuntimeViewerAppUITests` 345 条，失败的 5 条与改动前相同；macOS app 编译通过。
- **行为变化对本项目没有影响**：0.3.0 起，窗口协调器一串转场里先 `.show(_:)` 再弹窗，会从新内容弹出。`MainCoordinator` 的 `.main` 只在 `.show` 之后设置分栏，不弹窗。
- **直接继承 `Coordinator` 的只有一处**：RuntimeViewerAppUI 的 `AppCoordinator`。它的路由都返回 `.none()`，改成直接实现 `Router`。
- **iOS 端为文件开新窗口时要知道失败**：`FileController.showWindow` 在系统拒绝时取消 `DocumentSessionRegistry` 的预留，并弹出提示。库的 `.openScene(userActivity:)` 失败只记警告，调用方不知道，所以现在不能换过去。
- **iOS 端的 `SceneDelegate`** 自己建窗口、套用外观设置、持有 `MainCoordinator`、关闭时销毁 scene。库的 `SceneCoordinator` 可以接手建窗口、持有和关闭，能省十几行；iPhone 上叠在窗口上的文件窗口不走 scene，照旧。

## 提议方案

- 依赖要求改成 `.upToNextMinor(from: "0.3.0")`：库还在 0.x，次版本号会带破坏性改动，不让它自动升。
- macOS 端照 swift-coordinator 迁移指南「From swift-coordinator 0.2.0」一节改，不调整协调器的分工。
- 窗口协调器里的内容转场写成 `.perform(.set(…), on: rootWindowController.splitViewController)`；两个导出协调器各持有自己的 `ExportingViewController`。
- iOS 端把 `extension Transition where ViewController == …` 改成 `where Target == …`，消掉弃用警告。

### 非目标

- **iOS 端改用 `SceneCoordinator`**：只省十几行，却要在 iPhone、iPad、visionOS 上重新验收冷启动、文件窗口和断开重连。
- **`FileController` 改走路由**：等库能回报失败。
- **把 `Transition+Navigation.swift` 移进库**：它依赖 AppKitPlus 的 `NSNavigationController`。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Package.swift` 与四份锁定文件 | 改 | `.upToNextMinor(from: "0.3.0")`，只换这一个依赖 | 升级 | 1 |
| `RuntimeViewerUsingAppKit/**` 的 11 个类型别名 | 改 | 去掉 `Void` 与内容控制器的类型 | 单个参数 | 1 |
| `Main/MainCoordinator.swift` | 改 | 分栏的 5 处转场写明控制器 | 内容转场不再直接作用在窗口上 | 1 |
| `Exporting/ExportingCoordinator.swift`、`BatchExporting/BatchExportingCoordinator.swift` | 改 | 持有 `ExportingViewController`，步骤转场写明它 | 同上 | 1 |
| `Base/TabViewController.swift`、`Exporting/ExportingViewController.swift`、`RuntimeViewerAppUI/Base/Transition+Navigation.swift` | 改 | `where Target:`，去掉判空 | 上下文不再可选 | 1 |
| `RuntimeViewerAppUI/App/AppCoordinator.swift` | 改 | 直接实现 `Router` | 基类不再开放继承 | 1 |
| `Tests/RuntimeViewerAppUITests/TransitionPushAboveRootTests.swift` | 改 | `perform(on:)` 的新签名 | 同上 | 1 |
| `RuntimeViewerUsingUIKit/.../Sidebar/SidebarNavigatorViewController.swift` | 改 | `where Target ==` | 消掉弃用警告 | 2 |

## 架构图

```text
macOS, coordinators and what they work on
  MainCoordinator            Transition<MainWindowController, MainSplitViewController>   -
                             Transition<MainWindowController>                            +
    .set(sidebar:...)          .perform(.set(sidebar:...), on: splitViewController)      ~
    .expandItem(at: 0)         .perform(.expandItem(at: 0), on: splitViewController)     ~
  ExportingCoordinator       Transition<ExportingWindowController>                       ~
    .select(index:)            .perform(.select(index:), on: exportingViewController)    ~
  SidebarCoordinator, ...    Transition<Void, X>  ->  Transition<X>                      ~
  AppCoordinator             Coordinator subclass  ->  LiveAppRouter: Router             ~
```

## 界面原型图

无：不涉及界面。

## 影响

用户可见的变化：无。

## 落地步骤

1. **macOS 端升级（完成）** —— 改动地图标步骤 1 的各行
   - 依赖：swift-coordinator 0.3.0 已发布
   - 行为：
     - 主窗口三栏、查找与报告时展开侧边栏、导出与批量导出的步骤切换，与升级前一致
     - 设置窗口照常从各处打开
   - 验收：macOS scheme 编译 → 退出码 0；四个包的测试失败的条目不多于升级前
   - 证据：macOS 与命令行工具编译 → 退出码 0。界面层整个目标在分支与 `next` 上各跑三遍，每遍失败的都是同样 5 条；其余多出来的失败单独重跑都通过，见「实测结果」
2. **iOS 端升级（完成）** —— 改动地图标步骤 2 的一行
   - 依赖：步骤 1
   - 行为：侧边栏切换导航器与升级前一致
   - 验收：iOS、越狱版、visionOS 编译 → 退出码 0，没有弃用警告
   - 证据：三个平台编译 → 退出码 0；越狱版要用 `RuntimeViewer-Debug` 工作区编

## 实测结果

2026-12-28，Ultra，Xcode 27.2。发布前用库的功能分支跑全套，发布后用 0.3.0 重编。

| 验证 | 结果 |
|---|---|
| macOS、iOS、visionOS、越狱版编译（库的功能分支） | 退出码全为 0 |
| macOS、iOS、命令行工具编译（0.3.0） | 退出码全为 0 |
| Debug 与 Distribution 工作区只按锁定文件解析 | 都解析到 0.3.0 |
| `RuntimeViewerCommandLine`、`RuntimeViewerMCP` | 173（带私有 trait 174）条、107 条，全过 |
| `RuntimeViewerCore` | 1431 条，1 条失败，单独跑 5 遍全过；这个包没有改动，也不依赖协调器库 |
| `RuntimeViewerAppUITests` | 345 条，5 条失败，与 `next` 相同；全套那次另有一条侧边栏刷新的失败，单独跑 10 遍全过 |
| `RuntimeViewerAppCoreTests` | 1352 条全过；带私有 trait 时 4 条等后台索引超时，单独跑全过 |
| `RuntimeViewerEngineManagementTests` | 132 条，1 条失败，单独跑 12 遍全过；不引用协调器库 |

界面：在 MacBook 上把 3.1.0 加这次改动与原版 3.1.0 走同样步骤，主窗口、导出与批量导出的每一步、各个弹出层和设置窗口都没有差别。附加进程的 sheet 有一次点取消没有收起，之后 13 次都正常，没有找到原因。

## 后续项

- **iOS 端改用 `SceneCoordinator` 与 `AppCoordinator`**：等库的 `.openScene` 能把失败告诉调用方。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-28 | Created as Draft | swift-coordinator 0.3.0 是破坏性版本，macOS 端要跟着改；试迁已在一次性分支上做完 |
| 2026-12-28 | iOS 端这次不改用 `SceneCoordinator` | 省的代码少，要重新验收的多；等库能回报打开 scene 失败再一起换 |
| 2026-12-28 | 先对比界面再发布 0.3.0 | 与 3.1.0 走同样步骤逐张比截图，没有差别 |
| 2026-12-28 | Accepted，Implemented | 用户批准发布 0.3.0 并马上换过来；取号 0147。约束已写进各 `AGENTS.md`，不另配文档；没有新术语要登记 |
