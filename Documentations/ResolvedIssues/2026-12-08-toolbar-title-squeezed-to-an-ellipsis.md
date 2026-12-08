# 2026-12-08 Xcode 26 样式下窗口一窄，标题被压成省略号：空间不够时只有标题让位

**调查日期：** 2026-12-08
**修复落地：** 本日，直接在 `next` 上。`TitleToolbarItem` 新增 `prefersWholeText`，并回答 AppKit 的 `compressedMinSize`；
Xcode 26 与 Classic 共用的标题项打开它；Classic 的来源弹出按钮设为高可见优先级；Generation Options 与 MCP 状态两个按钮
在溢出菜单里也能弹出弹窗。回归测试在 `TitleToolbarItemOverflowTests` 与 `ToolbarCenteredItemTests`（`RuntimeViewerAppUITests`）
**Severity：** Minor —— 不丢功能，但窗口不够宽时标题完全看不出是什么
**触发场景：** 用户在 macOS 26 虚拟机与本机上截图：Xcode 26 样式下，标题与副标题只剩「…」和「N…」，而胶囊照旧占着
40 % 的宽度，右侧 7 个按钮一个不少。用户问是提高标题的抗压缩，还是减小胶囊宽度，随后定了要的效果：标题完整显示，右侧
按钮可以收进 `»` 溢出菜单

---

## 一览

| 字段 | 内容 |
|---|---|
| **现象** | 侧栏开着、编辑区不宽时，Xcode 26 样式的标题被压到只剩省略号；胶囊保持 40 % 宽，中心还比两条 divider 的中点偏左约 150 pt |
| **影响范围** | Xcode 26 样式（macOS 27 之前的 Automatic 就是它）与 Classic 样式的标题。Xcode 27 样式有意保持原样，见「定下的行为」 |
| **根因** | 2026-10-02 起标题的最小宽度只有一个省略号，2026-11-05 起它在居中项的排版里按最小宽度计；AppKit 先给每项最小宽度，再决定溢出和居中位置，所以空间不够时缩的永远是标题，胶囊和按钮不会让位 |
| **系统版本** | AppKit 的相关逻辑在 macOS 27.2（26B123）上读代码核对，26.6 与 15.5 的同名函数逻辑一致；测试在 27.2 上跑 |
| **Status** | **Fixed** |

---

## 根因

- **溢出只看最小宽度。** `-[NSBarLayout _visibleItems:inRect:]` 按可见优先级逐项累加最小宽度，放不下才把项挪进 `»`（2026-10-02
  的文档）。标题的最小宽度只是一个省略号，所以按钮永远放得下，不会进 `»`。
- **居中项先拿宽度。** 带居中项的分区里，`_centerRectGivenItems:…` 先给每项最小宽度，再把胶囊定在
  `preferredPrincipalItemWidthRatio` 给的宽度上（整个工具栏宽度的 40 %，侧栏开着时也算侧栏），然后以两条 divider 的中点为中心
  摆放；后面那组按钮放不下时把它往前推。标题在这一步按最小宽度计（2026-11-05 的文档），只能用胶囊左边剩下的地方。
- 截图里胶囊的中心偏左，就是右侧 7 个按钮的最小宽度把它往左推的结果，标题的那点地方又被挤掉一截。

## 定下的行为

用户在两个问题上做了决定：

1. **标题保住全文**。空间不够时胶囊先缩窄并让开，缩到最窄 160 pt 之后，右侧按钮再进 `»`。
2. **只改 Xcode 26 与 Classic 样式**，两者共用 `.Main.title`。Xcode 27 样式维持 2026-11-05 的决定：来源选择器固定在正中，
   长标题截断。

单是「提高抗压缩」等于撤回 2026-10-02 的修复：标题的最小宽度变成全文宽，比放得下的空间还宽时，标题自己连同其后所有项
都进 `»`。单是「减小胶囊比例」只把问题推迟到更窄的窗口：标题仍只能用胶囊左边的地方，胶囊也照样被后面的按钮往左推。

## AppKit 怎么压缩一个项（macOS 27.2 读代码，26.6 与 15.5 一致）

| 函数 | 地址 |
|---|---|
| `-[NSToolbarItemViewer compressedMinSize]` | 0x18ACF25CC |
| `-[NSToolbarItemViewer respondsToSelector:]` | 0x18ACF252C |
| `-[NSBarLayout _visibleItems:inRect:]` | 0x18AA37B28 |
| `-[NSBarLayout _calculateMinimumLayoutOfItems:inRect:]` | 0x18AA360F4 |
| `-[NSToolbarView _configurePriorityIndexesForViews:relegateSpace:]` | 0x18AD0B4B8 |

26.6 的前四个依次是 0x1856D4D60、0x1856D4CC0、0x18544626C、0x185444938；15.5 是 0x184F65158、0x184F650B8、0x184CDE108、
0x184CDC808（15.5 的库 `/Volumes/DyldSharedCaches/macOS/15.5/AppKit.i64` 本次新建，最后一个函数只看了汇编）。
compressedMinSize 只用宽度，高度另由 `_adjustedHeightForItem:availableHeight:` 定，所以返回 0 高不会压扁项。

- **自定义项可以报自己的 compressedMinSize。** viewer 的 `compressedMinSize` 原样返回 item 的 `-compressedMinSize`，
  `respondsToSelector:` 对这个 selector 改问 item。`NSToolbarItem` 基类不实现它，普通项因此不可压缩；子类实现了，就可以压缩。
  返回值不经 viewer 加内边距，而它对照的最小宽度带着每侧 4 pt 的内边距，所以返回值要自己加上这 8 pt。
- **溢出：** 按 `visibilityPriority` 降序逐项累加，同优先级按位置（稳定排序）。一项的最小宽度放不下时改试 compressedMinSize；
  试过之后，不论它是否靠压缩留了下来，排在它后面的项**全部**进 `»`。
- **有项溢出后的排版：** 改走 `_calculateMinimumLayoutOfItems:inRect:`。整段不再分组、不居中，flexible space 不拉伸，各项按原
  顺序依次排在最小宽度上（可压缩的项先排在 compressedMinSize 上）；剩余空间只分给可压缩的项，最多长回它的最小宽度。
  胶囊因此停在最窄的 160 pt，紧跟在标题后面。

## 修复

| 部分 | 做法 | 为什么 |
|---|---|---|
| `TitleToolbarItem.prefersWholeText` | 打开时，给标题容器加一条 `width >=` 全文宽的约束，优先级 300 | 高于 200，工具栏测最小宽度时才能保住全文；低于 997，工具栏压缩这一项时钉宽度的约束才能赢 |
| `TitleToolbarItem.compressedMinSize` | 返回省略号最窄宽度加 8 pt | 全文比按钮全部收走后的空间还宽时，标题按这个宽度留在工具栏上，截断在剩下的空间里，不会自己也进 `»`；它后面的项则全部进 `»` |
| `MainToolbarController` | `.Main.title` 打开 `prefersWholeText`；Classic 的来源弹出按钮设为 `.high` | 胶囊本来就是 `.high`，排在标题之前计入预算；来源弹出按钮不设的话，会随右侧按钮一起进 `»`，那正是 2026-10-02 的原症状 |
| `MainCoordinator.popoverAnchor(of:)` | 按钮在窗口里，就从按钮弹出；按钮在 `»` 里，就从编辑区右端、工具栏下沿弹出 | 原来按钮不在窗口里时直接放弃。现在右侧按钮常常进 `»`，从菜单里点 Generation Options 或 MCP 状态会毫无反应 |

外层视图不设宽度上限的结构（2026-11-05）与四项尺寸设置（2026-10-02）都没动，Xcode 27 样式的标题照旧靠它们让位。

没采用的办法：按窗口与分栏的几何关系，动态算标题最多能占多宽。要在 App 里复刻工具栏各分区的边界与内边距，每次缩放、
拖分隔线都要重算，算多了标题就会自己进 `»`；compressedMinSize 让 AppKit 自己在放不下时截断，不需要这些。

## 横向排查

找的是「进了 `»` 就不能用」的工具栏项：

| 项 | 进 `»` 后 | 处理 |
|---|---|---|
| Attach Process、Load Frameworks、Save | 菜单项发出按钮的 action，绑定照常收到 | 不用改；测试固定了这条（见「验证」） |
| Generation Options、MCP 状态 | 弹窗锚点要按钮在窗口里，原来不弹 | 本次修好 |
| Share（`NSSharingServicePickerToolbarItem`）、Add Editor（`NSMenuToolbarItem`） | 系统自己在 `»` 里给子菜单 | 不用改 |
| 导航分段控件 | 排在标题前，不会进 `»` | 不用改 |

## 验证

在 Ultra 上跑（macOS 27.2，Xcode 27.2），窗口都在屏幕外。

- **新增的回归测试**：
  - `TitleToolbarItemOverflowTests`，800 pt 窗口，标题后面是 6 个按钮：
    - 比按钮留下的空间宽 40 pt 的标题完整显示，有按钮进了 `»`。
    - 比窗口还宽的标题或副标题留在工具栏上并截断，6 个按钮全进 `»`，标题延伸过窗口中线。
    - `.high` 的按钮不会被挤走。
    - 进了 `»` 的按钮，它的默认菜单项照样把按钮的 action 发给按钮的 target（与主窗口用 Rx 绑在按钮上的方式相同）。
    - 「放得下的标题按全文宽显示」的用例两种模式都跑。
  - `ToolbarCenteredItemTests`，Xcode 26 样式：
    - 比胶囊旁空间宽 60 pt 的标题完整显示，胶囊变窄，但不窄于 160 pt，也没有按钮进 `»`。
    - 比「胶囊最窄、按钮全在」时的空间还宽的标题完整显示，胶囊停在 160 pt，有按钮进 `»`。
    - 比窗口还宽的文字截断在胶囊前，4 个按钮全进 `»`。
  - 「长标题不挪动居中项」那条只留给 Xcode 27 样式。
- **两个 suite**：14 个测试全部通过。
- **变异检验**：每次只改 `TitleToolbarItem` 一处，跑同样两个 suite，结果都变红：

| 改动 | 结果 |
|---|---|
| 去掉 `compressedMinSize`（改名，AppKit 找不到） | 三组「比窗口还宽」的用例和 `.high` 的用例红：标题自己进了 `»` |
| `prefersWholeText` 不再启用全文宽约束 | 所有「保住全文」的用例红：按钮不进 `»`，标题照旧被截断 |
| 全文宽约束的优先级从 300 提到 999 | 两组「比窗口还宽」的用例红：被压缩时约束压过了工具栏的 997，标题不再截断在给它的宽度里 |

- **App**：经 Tuist 工作区编译 `RuntimeViewer macOS`（Debug）成功，改动的文件没有新警告。
- **没做的**：没有在真实 App 里看效果。窗口缩放、拖分隔线、从 `»` 打开 Generation Options 与 MCP 状态这几项，由用户在 Debug
  构建里确认。

## 以后要注意

- `compressedMinSize` 是 AppKit 的私有非正式协议，没有文档，15.5 到 27.2 一直这样问 item。系统升级后先跑 `TitleToolbarItemOverflowTests` 里「wider than the
  window stays on the toolbar」那几条：AppKit 不再问 item 时，标题会自己进 `»`。
- 不能让标题挤走的工具栏项设 `.high`。新加一个点了要弹窗的工具栏按钮，弹窗锚点要像 `popoverAnchor(of:)` 那样不依赖按钮在
  窗口里。规则写进了 `RuntimeViewerUsingAppKit/AGENTS.md` 的工具栏一节。
