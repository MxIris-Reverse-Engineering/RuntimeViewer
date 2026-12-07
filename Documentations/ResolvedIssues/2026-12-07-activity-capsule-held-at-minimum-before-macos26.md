# 2026-12-07 macOS 15 上工具栏胶囊停在最小宽度，来源名被截成「My M」：背景按钮的 hugging 压过了工具栏的测量拉力

**调查日期：** 2026-12-07
**修复落地：** 直接提交到 `next`：`ToolbarActivityView` 把 macOS 26 之前的背景按钮的横向 hugging 降到 1；回归测试在
`ToolbarCenteredItemTests`
**Severity：** Minor —— 不丢功能，但 macOS 26 之前默认样式（Xcode 26 的活动胶囊）里的来源名被截断，活动文字的空间也只剩一点
**触发场景：** 发 3.0.0 前在 macOS 15.5 虚拟机里打开主窗口：工具栏正中的胶囊里，来源选择器只显示「My M」。macOS 26.6.2 上正常

---

## 一览

| 字段 | 内容 |
|---|---|
| **现象** | 胶囊只有 160 pt 宽（截图量得），按 Xcode 26 的规则来源选择器分到约 56 pt，扣掉边距与图标，标题只剩约 17 pt |
| **影响范围** | macOS 26 之前、工具栏为 Xcode 26 样式（Automatic 在 macOS 27 之前就是它）的每个窗口。macOS 26 起胶囊没有这个按钮，不受影响；Xcode 27 样式与 Classic 样式没有胶囊。自 `v3.0.0-beta.10` 起就有 |
| **根因** | macOS 26 之前胶囊背后是一个禁用的 textured 按钮（照 Xcode 的 `ActivityViewBackground`），我们用约束把它贴满胶囊。按钮横向 hugging 是默认的 250，工具栏测一个项的最大宽度时以优先级 200 拉它的视图，拉不动，于是量出的最大宽度等于最小宽度 160，`preferredCenteredItemWidthRatio` 的 40 % 落不下去 |
| **Status** | **Fixed** |

---

## 怎么查到的

1. 截图量胶囊宽度：160 pt，正是 `ToolbarActivityView.minimumWidth`，而 40 % 应在 390 pt 上下。
2. 先排除「macOS 15 没有宽度比」：15.5 的 AppKit 有 `-[NSToolbar preferredPrincipalItemWidthRatio]`。再反汇编 15.5 的
   `-[NSBarLayout _centerRectGivenItems:leadingItems:trailingItems:inRect:]`（0x184CDD674）与 `_maxWidthOfItems:…` 的 block
   （0x184CDECA4）：与 2026-11-05 记录的 27.x 算法一致，最大宽度达到 10000 的项（不设上限的标题）同样按最小宽度计，标题吃不掉空间。
   那么只剩一种可能：胶囊自己量出的最大宽度就是 160——居中项的最大宽度等于最小宽度时，算法不给它任何剩余空间。
3. macOS 26 起胶囊没有背景按钮、宽度正常，而按钮的 hugging（250）高于工具栏测量时的拉力（200，见
   `2026-10-02-long-toolbar-title-pushed-items-into-overflow.md`，15.8.1、26.6、27.0 一致）。Xcode 按 frame 摆它的按钮
   （`/Volumes/RE/Xcode/26.6/README.md` 的 Capsule 一节），不受约束牵连。
4. 复现：`ToolbarActivityView` 加一个只给测试用的 `usesGlassDesign` 参数，在本机（macOS 27.2）的真实工具栏里分别摆两种样式。
   修复前 macOS 26 之前的样式 160 pt、macOS 26 的样式 560 pt（1400 pt 窗口的 40 %）。

## 修复

背景按钮的横向 hugging 设为 1（`legacyBackgroundHuggingPriority`），低于工具栏的 200。约束照旧贴满胶囊，按钮随胶囊变宽。

没采用的办法：照 Xcode 按 frame 摆按钮。效果相同，但还要在 `layout()` 里多一处随尺寸更新，而带选择器与不带选择器的两条布局路径都得照顾到。

## 以后要注意

- 放进会被工具栏拉宽的项（这里是胶囊）里的视图，凡是贴满它的，横向 hugging 必须低于 200。规则写进了
  `RuntimeViewerUsingAppKit/AGENTS.md` 的工具栏一节。
- `ToolbarCenteredItemTests` 的「the activity capsule takes its share of the toolbar before macOS 26's design as from it」在任何系统上都把两种样式摆一遍，
  不必等到 macOS 15 上才发现。
