# 2026-12-23 换用 IDEKit 窗口外壳的自审

来由：提案 [`draft-idekit-window-shell`](../Evolutions/draft-idekit-window-shell.md) 实现完成后，对 `feature/idekit-window-shell` 相对 `next`（`48fa85d7`）的全部改动做独立审查：每轮新开一个只读审查者，第 2 轮起先盲审全量 diff、交回后再复核上一轮。每条发现照四问判断。

**约定**：ID 为 `IWS.<N>`，括号内是审查报告的编号 `R<轮>-<序号>`。修掉一条时在这里注明修复与回归测试名，条目不删。

## 第一轮

结论 `issues`：0 条严重、1 条一般、6 条建议。第 2 轮复核：5 条已修好，1 条推迟、1 条不修的理由都成立；网页版一条留到交付时做。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| IWS.1 (`R1-1`) | 提案写「一份工作刚完成、下一份从头开始时进度环不再倒转」，库里的实现仍会转这一圈，只是晚 0.15 秒 | 一般 | 能：对照 `TitleActivityIndicatorView` 的 `setFractionCompleted` 与 `playRetraction` | 已修：提案改成实际行为。代码不改，库的行为是有意的 |
| IWS.2 (`R1-2`) | 提案漏了 macOS 15 切换条的一处变化：离开的标签恢复成普通图标，旧实现一直留着填充图标 | 建议 | 能：对照 `AreaSegmentedControl` 新旧实现 | 已修：补进差别表与用户可见变化 |
| IWS.3 (`R1-3`) | 查找框的最近查询菜单按下标取查询；菜单开着时列表换了内容，点到的是新列表同一下标的那条 | 建议 | 只在代码里核实。要在菜单开着时窗口换了引擎才会遇到 | 已修：IDEKit `0.1.2` 的菜单项携带查询本身。回归测试在 IDEKit：`findQueryFieldMenuAdapterChoosesTheShownQuery`（修前红，修后绿） |
| IWS.4 (`R1-4`) | 来源列表开着时依赖缓存变了，再点 Dependency Cache 看到的是打开那一刻的列表 | 建议 | 能：对照 `RuntimeSourcePopoverAdapter.prepareContent()`；关掉重开就对 | 不修：选中一项的效果不变，只有勾选与期间增减的条目可能过时；库的子页内容在打开时给定 |
| IWS.5 (`R1-5`) | `FindModePathControlAdapterTests` 只比较菜单标题，不再核对每项代表的选择 | 建议 | 能：节点标题对而选择配错时测试仍过 | 已修：`menusListTheOfferedChoices` 逐项触发并核对上报的选择 |
| IWS.6 (`R1-6`) | `RuntimeViewerPackages/Sources/AGENTS.md` 列出的界面库名单没有加 `IDEKit` | 建议 | 能：读该段 | 已修 |
| IWS.7 (`R1-7`) | 提案网页版没有随 `.md` 更新 | 建议 | 能：打开网页版 | 已修：交付时按最终提案重新生成 |

## 第二轮

第一部分（盲审）结论 `issues`：0 条严重、2 条一般、2 条建议。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| IWS.8 (`R2-1`) | 六处过滤框丢了 0.2 秒的键入停顿，每按一个键就过滤一次：IDEKit 的 `NavigatorTextFilterFieldAdapter` 在 `controlTextDidChange(_:)` 里读 `encodedState`，编辑中读它会让过滤框当场上报 | 一般 | 能：在过滤框里连打四个字符，停顿之前已有上报。`next` 上没有 | 已修：IDEKit `0.1.2` 删掉这个方法。回归测试：本仓库 `NavigatorTextFilterFieldAdapterTests.typingIsReportedAfterAPause`、IDEKit 的 `navigatorTextFilterFieldAdapterReportsTypingAfterAPause`（都是修前红，修后绿）。两个仓库里没有第二处同类写法 |
| IWS.9 (`R2-2`) | Tuist 的 `RuntimeViewer Tests` 编不过：第三方包在 Debug 下默认没有可测性，而界面测试用 `@testable import IDEKit` | 一般 | 能：按 `TuistDevelopment.md` 编这个 scheme。`next` 上这个 scheme 也编不过，但原因是另一处：`RuntimeViewerCoreTests` 从 2026-12-10 起用 `@testable import ObjCIndexing`；IDEKit 这一处是本分支带来的 | 已修：`Configurations/OptimizedDependencies.xcconfig` 与 `Tuist/Package.swift` 给 IDEKit 在 Debug 下保留可测性。在临时副本里给 `ObjCIndexing` 加上同样的例外后，整个 scheme 编译通过。`ObjCIndexing` 那处不在这次修：给索引库开可测性会影响 Debug 下的优化，列进提案后续项 |
| IWS.10 (`R2-3`) | 提案有三处与实现对不上：进度环转速叠加在本应用里遇不到、标签容器载入时的默认选中项没列、`RuntimeViewerCommandLine` 的锁文件没有换 `originHash` | 建议 | 能：对照代码 | 已修：改提案 |
| IWS.11 (`R2-4`) | 界面测试怎么用 `@testable import IDEKit` 只写在提案里，`RuntimeViewerPackages/Tests/AGENTS.md` 没有 | 建议 | 能：读该文件 | 已修：补进该文件 |

## 第三轮（终轮）

第一部分结论 `issues`：0 条严重、1 条一般、6 条建议。审查者中途误看到了前两轮清单，当时逐个对照已基本做完，除 `R3-7` 外都在那之前发现。以下修复没有再审，除两处测试里的文字外都是文档。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| IWS.12 (`R3-1`) | iOS 内容栏的重建规则变了，`RuntimeViewerUsingUIKit/AGENTS.md` 仍写旧规则与旧的所在模块 | 一般 | 能：读该段 | 已修（没再审） |
| IWS.13 (`R3-2`) | `RuntimeViewerUsingAppKit/AGENTS.md` 把胶囊排版规则指向 `ToolbarActivityView` 的文档注释，库里的注释没有这些规则 | 建议 | 能：对照两处 | 已修（没再审）：规则直接写进该文件 |
| IWS.14 (`R3-3`) | IDEKit 的可测性例外没有写进 `Configurations/AGENTS.md` | 建议 | 能：读该文件 | 已修（没再审） |
| IWS.15 (`R3-4`) | 旁白名称的用例改成自己传、自己比，App 漏传名称时没有测试会失败 | 建议 | 能：App 两处构造去掉参数，测试仍过 | 不修，只把用例名改准：名称是 App 给的常量，两处共用一个，App target 没有界面测试 |
| IWS.16 (`R3-5`) | `EditorTabBarAdapterTests` 的辅助函数留着旧参数的说明 | 建议 | 能：读该函数 | 已修（没再审） |
| IWS.17 (`R3-6`) | 提案的改动地图多列了三个没改的文件，两条被删的用例没记进决策日志 | 建议 | 能：对照 `git diff --name-only` | 已修（没再审） |
| IWS.18 (`R3-7`) | iOS 停在更深的页、从侧栏重新选中底下那个对象时，换页动画可能是推入的方向 | 建议 | 推测：没有在模拟器上看过 | 不改，写进提案风险：看过实际动画再定 |
