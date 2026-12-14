# iOS 编辑区标签条：自审发现与裁决

提案 [draft-ios-editor-tab-strip](../Evolutions/draft-ios-editor-tab-strip.md) 实现后的整体自审。编号为 `TS.<N>`，括号里是审查者交回时的编号；修掉的条目注明处理，不删。每轮由新开的审查者审功能分支相对 `next` 的全部改动；这里记每条发现的裁决，之后的审查先对照它，理由仍成立的不再报。

UIKit 的视图代码（`RuntimeViewerUI/UIKit/`、`EditorTabStripAdapter`、iOS target）编不进 macOS 的包测试，这一类修复没有回归测试，靠 iOS、越狱版与 visionOS 三个构建和模拟器上的观察验证；能落到 AppCore 的规则（宽度、上 / 下一个标签、单栏的命令）都有测试。

## 第 1 轮（2026-12-14）

| 编号 | 位置 | 发现 | 裁决 | 理由与处理 |
|---|---|---|---|---|
| TS.1（R1-1） | `ContentNavigationController.layoutTabStrip()`、`TabStripView` 的约束 | 标签条横贯整宽、内部贴边，横屏 iPhone 的第一个标签和「+」压进安全区 | 已修 | 行与「+」改贴 `safeAreaLayoutGuide`，集合视图 `contentInsetAdjustmentBehavior = .never`，宽度按行自己的宽度算 |
| TS.2（R1-2） | `TabStripView.collectionView(_:performDropWith:)` | 空的 `performDrop` 靠 diffable 的 `reorderingHandlers` 提交拖动，没有证据会生效 | 已修 | 去掉 `reorderingHandlers`，落点时自己挪动数据源、`coordinator.drop` 到落点，再回报新顺序 |
| TS.3（R1-3） | `TabStripView` 的回报与 `apply` | 回报同步触发新快照，重入正在提交的数据源 | 已修 | 回报放在挪动之后；`apply` 遇到与屏幕上相同的列表与选中直接返回 |
| TS.4（R1-4） | 提案「实测结果」 | 步骤标完成，界面行为没有证据 | 部分采纳 | 本次没选「带验收」，「实测结果」在收尾时照实写明哪些看过、哪些没看（拖动、长按、键盘要手指或键盘） |
| TS.5（R1-5） | 提案落地步骤 | 列的测试名与代码对不上，改动地图写错测试文件 | 已修 | 改成实际的测试名与 `EditorTabCommandTests.swift` |
| TS.6（R1-6） | `EditorTabStripMetrics` | `rowWidth`、`scrollsHorizontally` 没人用，前者留白与视图不符 | 已修 | 两个函数与对应测试删掉；视图从自己的布局量行宽 |
| TS.7（R1-7） | 网页版与索引 | 状态停在 Accepted | 已修（索引）/ 收尾时（网页版） | 索引与愿景改为 In Progress；网页版在收尾时按最终提案重新生成 |
| TS.8（R1-8） | `MainSplitViewController.keyCommands` | ⌘⇧[ / ⌘⇧] 按 Shift 后的字符可能是 `{` `}` | 已修 | 另注册隐藏的 `{` `}` 变体 |
| TS.9（R1-9） | `MainSplitViewController.keyCommands` | 覆写吞掉分栏控制器自己的快捷键 | 已修 | 拼上 `super.keyCommands` |
| TS.10（R1-10） | `MainSplitViewController.canPerformAction` | 设置页盖在窗口上时 ⌘W 关掉背后的标签 | 已修 | 有 `presentedViewController` 时四个标签命令都不接 |
| TS.11（R1-11） | `TabStripView.Cell` | 往文本样式的描述符里加字重可能不生效 | 已修 | 改为按脚注字号做 semibold 系统字体，再经 `UIFontMetrics` 缩放 |
| TS.12（R1-12） | 提案详细设计 | 适配器的 `init` 与 `Item` 的相等性和提案写的不同 | 已修（文档） | 提案改为实际做法：适配器自己建标签条；`Item` 整体比较，用来判断要重配哪些单元格 |

## 第 2 轮（2026-12-14）

第 1 轮的 12 条复核为已修好或拒绝成立。

| 编号 | 位置 | 发现 | 裁决 | 理由与处理 |
|---|---|---|---|---|
| TS.13（R2-1） | `RuntimeViewerUsingUIKit/AGENTS.md`、`MainCoordinator.splitViewControllerDidExpand` | 两处仍写折叠时「把页面从共用的栈上取下」，与嵌套的实测不符 | 已修 | 改为弹出嵌套的内容导航控制器、页面仍在它的栈上 |
| TS.14（R2-2） | `EditorTabStripAdapter`、`RuntimeViewerUsingUIKit/AGENTS.md`、`TabStripView` 的说明 | 仍写「标签条只回报、等快照」，与第 1 轮改成的落点自挪不符 | 已修 | 三处说明改为实际做法：关闭只回报，拖动落点时自挪再回报 |
| TS.15（R2-3） | `ContentNavigationController` 的整套摆放 | iPhone 上标签条能否出现只在 iOS 27.2 上验证过 | 部分验证 | 在 iOS 26.5 的 iPhone 模拟器上补跑小实验，同样嵌套、标签条正常；iOS 18–25 本机没有运行时，记为未验证，写进提案与 AGENTS |
| TS.16（R2-4） | `EditorTabStripAdapter.hasAppliedSnapshot` | 注释像存着快照 | 已修 | 改为说明它是「是否已放过快照」 |
| TS.17（R2-5） | `ContentNavigationController` | 侧滑返回中途标签条显隐切换后取消，回来的页面边距是旧的 | 已修 | `viewDidLayoutSubviews` 每次给栈上全部页面补设安全区（值不变时不写） |

## 第 3 轮（2026-12-14，最后一轮）

第 2 轮的 5 条复核为已修好或拒绝成立。这一轮的修复是最后一轮才做的，没有下一轮复审。

| 编号 | 位置 | 发现 | 裁决 | 理由与处理 |
|---|---|---|---|---|
| TS.18（R3-1） | `EditorTabCommandTests.adjacentTabWithOneTabDoesNothing` | 测试证明不了「一个标签时不发路由」：去掉守卫后照样通过 | 已修 | 文档对「切到已在前面的标签」本就不发路由，看路由信号分辨不出；改为直接断言单标签时 `adjacentTabID` 为 `nil`。去掉 `guard tabCount > 1` 后这条测试变红，还原后通过 |
| TS.19（R3-2） | `TabStripView.metrics`、`EditorPaneViewModel.allowsMultipleEditorPanes` | 访问级别比需要的宽 | 已修 | 两者改为 `private` |
| TS.20（R3-3） | `EditorTabStripAdapter` | 镜像类标签的图标会被染成强调色 | 已修 | 镜像种类的图标用种类自己的颜色画（`withTintColor(_:renderingMode: .alwaysOriginal)`），与 Mac 标签的 `coloredIcon` 一致 |
| TS.21（R3-4） | `TabStripView.Cell` | 辅助功能字号下标题溢出胶囊 | 已修 | 标签条把动态字体封顶在 `extraExtraExtraLarge` |
| TS.22（R3-5） | `RuntimeViewerUsingUIKit/AGENTS.md`、`ContentCoordinator` | 两处仍写「只在 iOS 27 嵌套」 | 已修 | 改为 iOS 26 与 27 |
