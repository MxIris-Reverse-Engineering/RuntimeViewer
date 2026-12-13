# 2026-12-13 iOS 标签页、历史与内容区跳转的自审

来由：提案 [`draft-ios-tabs-history-and-content-jumps`](../Evolutions/draft-ios-tabs-history-and-content-jumps.md)（iOS 的标签页、
历史与内容区跳转）实现完成后，对功能分支 `feature/ios-tabs-history-and-content-jumps` 相对切出点 `06a96e53` 的全部改动做多轮
独立审查。每轮新开审查者，只给 diff 范围、提案、项目的 agent 指令文件与本清单。每条发现按四问核实：能否复现、基线上有没有、
值不值得修、以前修过没有。

**约定**
- ID 为 `TH.<N>`，括号里是审查者交回时的编号。
- 修掉一条时在这里注明处理，条目不删。
- iOS 系列 App 没有测试 target，也没有授权模拟器：只能在界面上看到的问题，复现一栏写明靠什么判断。

## 第一轮

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| TH.1（R1-1） | iPhone 折叠、停在对象列表时长按一行选 Open in New Tab，对象已在别的标签里显示，`DocumentState` 把路由改发成 `.switchTab`，窗口只对 `.open` / `.selectAtRoot` / `.openImage` 带出内容栏，标签悄悄换了、用户还在列表上 | 一般 | 能：读代码核实路径（`DocumentState` 的 `.open` 把已开的对象改发 `.switchTab`）；回归测试 `SelectionRouteContentColumnTests.openingInANewTabWhatAnotherTabShowsBringsTheContentForward` 修前编译失败 | 已修：`SelectionRoute.bringsContentForward` 加上 `.newTab`、`.switchTab`，窗口改用它；`routesThatBringTheContentForward` 逐个路由钉住 | — |
| TH.2（R1-2） | 折叠时长按选 Open Generated Interface 发 `.open(B, .focusedTab, .swift)`，历史成了 `[A, B']`，从 B' 返回回到 A 而不是列表，违背「折叠时换掉历史」 | 一般 | 能：`SidebarRuntimeObjectViewModelTests.collapsedColumnGeneratedInterfaceStartsTheTabAtTheHeader` 修前失败（历史不是 `[B, B']`） | 已修：新输入 `runtimeObjectActionRequestedInCollapsedColumn`，Open Generated Interface 先 `.selectAtRoot` 再切形式；`collapsedColumnOtherCommandsActAsUsual` 钉住其余命令不变 | — |
| TH.3（R1-3） | 折叠时退回列表弹掉内容页、历史不动；窗口再拉宽展开，内容栏的导航控制器可能没有页面，内容栏空白、没有前进与标签按钮 | 一般 | 推测：iOS 没有测试 target、未授权模拟器，构造不出可执行的复现；基线（0116）同样不在展开时对齐 | 已修（无复现测试）：`MainCoordinator.splitViewControllerDidExpand(_:)` 触发 `.sync`，栈本来就对时 `NavigationStackChange` 给 `.none`、不改任何东西 | 在模拟器上验证：iPad 窗口拉窄、退回列表、再拉宽，内容栏应显示当前标签 |
| TH.4（R1-4） | `ContentTextViewModel.Output.runtimeObjectName` 的注释说 iOS 页面用它当标题，实际已改用 `NavigationEntry.historyTitle` | 建议 | 是文字问题 | 已修：注释写现状 | — |
| TH.5（R1-5） | 明确的再次打开（iPad 上再点正在显示的对象、链接跳到正在显示的对象）不重建页面：生成失败后无法再点重试，同一对象的新形式不显示；Mac 对明确打开强制重新绑定 | 一般 | 能：`NavigationStackChangeTests.rebuildingTopPageReplacesTheTop` 改成期望不带动画后修前失败；`SelectionRouteContentColumnTests.routesThatRebuildTheTopPage` 修前编译失败 | 已修：`SelectionRoute.rebuildsTopPage`（`.open`、`.selectAtRoot`），协调器据此重建顶页；只为重建顶页的替换不带动画 | — |
| TH.6（R1-6） | 提案详细设计写的 `final class ContentCoordinator`、`pagesDidLeave()` 与代码不符 | 建议 | 是文字问题 | 已修：提案改成 `class ContentCoordinator` 与 `pageDidLeaveNavigationStack()` | — |

横向排查（TH.1、TH.2、TH.5）：别处没有按路由决定带出内容栏或重建页面的代码；内容页的链接菜单在内容栏里，打开的东西接在当前历史后，返回顺序正确，不属同类。

## 第二轮

复核：第一轮 `TH.1`–`TH.6` 全部确认修好（`TH.3` 仍只能在模拟器上看）。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| TH.7（R2-1） | 同一轮连来两条路由（iPhone 折叠时长按 Open Generated Interface：`.selectAtRoot` 后紧跟 `.open(.swift)`；或窗口正把内容栏带动画推出）时，第二次改栈落在第一次转场中，UIKit 可能报 nested push、导航栏错乱或丢页，栈与历史不再一致 | 一般 | 推测：UIKit 转场时序，iOS 没有测试 target、未授权模拟器；合并规则的 `NavigationStackSynchronizationRequestTests` 修前失败（桩实现 7 个 issue） | 已修（转场部分无复现测试）：`ContentCoordinator` 在装着页面的导航控制器有 `transitionCoordinator` 时不改栈，到来的路由合并成一个 `NavigationStackSynchronizationRequest`，转场完成回调里对齐一次；等待期间用户退掉的页先让历史跟上；完成回调排不上队（`animate(alongsideTransition:completion:)` 返回 `false`）时改在主线程下一轮对齐，等待不会卡住 | 2026-12-13 在 iPhone 模拟器上验证：折叠时停在列表长按 Open Generated Interface，栈为头文件页之上一页 Swift 形式，两次返回依次回到头文件与列表。侧滑中途收到路由的情形没验 |
| TH.8（R2-2） | 提案改动地图与架构图仍写侧栏长按菜单全部经 `runtimeObjectActionRequested`、Open in New Tab 经 `runtimeObjectOpenedInNewTab`，与代码（折叠时走 `runtimeObjectActionRequestedInCollapsedColumn`）不符 | 建议 | 是文字问题 | 已修：两处改写 | — |
| TH.9（R2-3） | 页面离开的报告推迟到主线程下一轮；若这段间隙里有别的路由触发对齐，历史仍停在退掉的那一步，协调器会把用户刚退掉的页压回来 | 建议 | 推测：间隙是 `didMove(toParent: nil)` 到主队列下一次执行之间，只有毫秒级，手势与点按的事件落不进去；能落进去的只有异步完成的路由，例如 Jump to Definition 经引擎解析后的 `.open`（`ContentTextViewModel` 的链接打开是 `Observable.async`），落进去的结果是把用户要的定义页接进历史，栈与历史仍一致 | 不修：点按触发不了，异步路由落进去也不出错。转场进行中到来的路由另由 TH.7 等到转场结束，等待期间的退页在那里先跟上 | 出现代码在页面离开的同一轮里发路由的入口（定时器、通知），或在设备上观察到退掉的页回来 |

## 第三轮

复核：`TH.7`、`TH.8` 确认修好；`TH.9` 不修的结论成立，理由已按审查者的意见改准（异步完成的路由能落进间隙，但结果一致）。第三轮是最后一轮，下面的修复没有再经下一轮复审。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| TH.10（R3-1） | 转场完成回调里对齐时，导航控制器可能仍把这段正在收尾的转场当作当前转场返回；对齐又去等它，完成回调却不会再来，待办一直挂着，之后的路由只合并不对齐，内容栏从此不跟历史 | 一般 | 推测：缺 UIKit 的两条事实（完成回调期间 `transitionCoordinator` 是否仍返回它；对收尾中的转场登记回调会不会再执行），没有模拟器 | 已修（无复现测试，未复审）：完成回调里的对齐带上这段已结束的转场，不再等它（`synchronize(fulfilling:endedTransitionCoordinator:)`） | 在模拟器上验证 TH.7 的场景时一并看：连续两条路由后内容栏仍随历史变化 |
| TH.11（R3-2） | 用户正侧滑退掉 B 时另一只手点侧栏的 C（iPad 展开、同一标签），转场结束时「先让历史跟上退页」把历史跳回 A，C 只留在前进历史里，屏幕停在 A | 建议 | 能：按代码推演（`historyRoute(afterStackShrankTo:)` 对 A 返回 `.jump(0)`）；要双手同时操作 | 不修：只在侧滑进行中同时点另一处时出现，C 仍可用前进键打开，不丢任何东西；区分「退页之后的打开」与「退页之前的打开」要给历史加时间顺序，代价远大于收益 | 出现单手就能触发的路径（例如侧滑中途由代码发出的同标签 `.open`） |
