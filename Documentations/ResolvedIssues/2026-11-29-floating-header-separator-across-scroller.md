# 2026-11-29 侧栏浮动分组标题下的细线横穿常显滚动条：滚动边缘的分隔线跟着顶部安全区横跨整个滚动视图

**调查日期：** 2026-11-28 至 2026-11-29
**修复落地：** UIFoundation 0.53.0 新增 `NSScrollView.box.scrollPocketSeparatorsStopAtScroller`（UIFoundation 提案 0046），
0.53.1 补上页面刚上屏时的时机；本仓库 `RuntimeViewerUI/AppKit/NavigatorScrollViewLayout.swift` 打开它，UIFoundation 下限从
0.51.0 抬到 0.53.1。
回归测试：本仓库 `NavigatorScrollViewLayoutTests` 的「the pockets' separators stop at a legacy scroller…」；行为本身由
UIFoundation 的 `ScrollPocketTests`（钉住 AppKit 行为的 4 条、开关的 11 条）覆盖
**所属分支：** `next`
**Severity：** Minor —— 纯视觉问题，只在系统设置的滚动条为「始终显示」时出现
**触发场景：** 用户反馈：侧栏对象列表滚到分组标题（如 `Objective-C Class`）浮在顶部时，标题下面那条线一直伸进右边的滚动条，
横穿滑轨；用户记得以前这条线停在滚动条左边

---

## 一览

| 字段 | 内容 |
|---|---|
| **现象** | 滚动条常显时，浮动分组标题下的 0.5 点细线越过列表右边缘，横穿竖滚动条所在的那一列 |
| **影响范围** | 所有用 `NavigatorScrollViewLayout` 的导航页（侧栏对象列表、Find、Report……），macOS 27；滚动条浮动显示（触控板默认）时看不出来 |
| **谁画的** | 顶部滚动边缘（`NSScrollPocket`）里名为 `Separator` 的图层，不是标题行：标题行（`NSTableRowView`）只有 clip view 那么宽 |
| **根因** | AppKit 在分组行浮动时自己把它登记成顶部滚动边缘的容器，滚动边缘因此一直伸到标题底边；而顶部滚动边缘以滚动视图顶部安全区那一整条为底子，横跨整个滚动视图，包括常显滚动条那一列。分隔线画在它朝向内容的那条边上，宽度等于整个滚动边缘 |
| **何时引入** | 提案 0052 第一期（列表伸到栏下、栏的高度作为安全区）。之前列表夹在两条栏之间、没有顶部安全区，滚动边缘只有浮动行那么宽，线停在滚动条左边 |
| **Status** | **Fixed** |

---

## 怎么查到的

1. **用户导出的视图层级**（Xcode 的 Debug View Hierarchy，macOS 27.2.1）：侧栏滚动视图宽 371.5，clip view 宽 354.5，竖滚动条在
   x = 354.5、宽 17；浮动标题行宽 354.5；顶部 `NSScrollPocket` 宽 371.5、高 107，正好到标题行底边。层级里没有任何
   `NSBannerView`——一开始怀疑的「分组行背景自己画线」不成立：inset / plain 表格的浮动分组行才插 `NSBannerView`，source list
   的不插。
2. **AppKit 27.2 逆向**：浮动行的登记在 `-[NSTableRowData _updateFloatingGroupRowView:row:]` 的 block 里
   （`registerPocketContainer:onEdge:0`）；顶部滚动边缘的几何在 `-[NSScrollView _updateTopPocketGeometry]`，从 `bounds` 起算；
   `Separator` 图层由 AppKit 每次更新时重设 frame、颜色、不透明度，但从不碰它的 mask。地址与细节见 UIFoundation 的
   `Researchs/AppKit-NSScrollView-ScrollPocket-Internals.md` 第 6 节。
3. **对照探针**（MacBook，macOS 27.2.1，用户怀疑是接入私有 pocket 接口引起的）：同样的列表分六种布局各跑一次——0052 之前
   的堆叠布局线宽 355、停在滚动条前；从 0052 第一期（只用公开接口）到原样的 `NavigatorScrollViewLayout`，五种都是 372、横穿
   滚动条。私有调用（常显边、登记栏、bar 样式）都不改变结果，变宽来自顶部安全区。

## 修复

没有公开或私有的开关能改分隔线或滚动边缘的宽度。UIFoundation 0.53.0 的 `scrollPocketSeparatorsStopAtScroller` 给 AppKit 的
`Separator` 图层挂一个只露出列表那一段的 mask，在 clip view、滚动条、滚动边缘的几何变化时跟着更新：

- 只截落在常显滚动条中段（离两端至少 1 点）的线；没有浮动标题时，线就是栏的下沿，贴着滚动条上端，保持整条——这是用户定的。
- 滚动条浮动显示时不截：内容本来就延伸到它底下。
- 滚动边缘的模糊与着色照旧铺满整个滚动视图——用户选了只收短线，而不是收窄整个滚动边缘。

**第一版漏了上屏时机（0.53.1 修复）。** 用户在 0.53.0 下看到：页面刚打开时线还横穿滚动条，滚动一下才截掉。导航页在进窗口前就
打开开关并设好 clip view 的 inset，滚动视图之后才得到图层、在第一次布局里建 pocket 和分隔线，期间 clip view 与滚动条都不再发
通知。0.53.1 改为用 KVO 盯滚动视图的 `layer`、它的 `sublayers` 与每个 pocket 的 `v8` 图层的 `sublayers`；UIFoundation 的回归
测试 `separatorIsMaskedBeforeAnyScrolling` 照导航页的上屏顺序搭，修复前红、修复后绿。

`NavigatorScrollViewLayout` 在 macOS 26 起的分支里打开它，所以每个导航页一起生效。macOS 26 的滚动边缘没有这套图层，开关在那里
什么都不做；26 上有没有同样的现象没有实测。

## 没做的

- Open Quickly（`MainWindowController.openQuickly(_:)`）还在用 UIFoundation 0.52.0 标为废弃的九参数 `present` 与 `rowHeight`，这次
  抬版本后会出现废弃警告；迁到 `QuickActionBar.Configuration` 留给以后。
- 界面目视由用户在常显滚动条下确认（侧栏、Find、Report 三处）。
