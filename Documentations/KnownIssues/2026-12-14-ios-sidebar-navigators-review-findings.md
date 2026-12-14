# iOS 侧栏导航器：自审发现与裁决

提案 [draft-ios-sidebar-navigators](../Evolutions/draft-ios-sidebar-navigators.md) 实现后的整体自审。编号为 `SN.<N>`，括号里是审查者交回时的编号；修掉的条目注明处理，不删。每轮由新开的审查者审功能分支相对 `next` 的全部改动；这里记每条发现的裁决，之后的审查先对照它，理由仍成立的不再报。

iOS target 里的页面与协调器编不进 macOS 的包测试，App target 也没有测试，这一类修复没有回归测试，靠 iOS、越狱版与 visionOS 三个构建验证；能落到 AppCore 的规则都带先变红的测试。

## 第 1 轮（2026-12-14）

| 编号 | 位置 | 发现 | 裁决 | 理由与处理 |
|---|---|---|---|---|
| SN.1（R1-1） | `FindViewModel` 的 `resultClickedInCollapsedColumn` | 单栏时返回结果页再点同一条结果没有反应 | 已修 | 单栏时结果盖住内容，「这一条还在屏幕上」不成立，去掉守卫，与侧栏对象行一致。测试 `clickingSameHitAgainInCollapsedColumnShowsItAgain` 修前失败、修后通过 |
| SN.2（R1-2） | `ReportCellViewModel.update`、iOS 的 `ReportCell` | 外观先发出、可取消状态后设，工作结束后取消按钮留着 | 已修 | `update` 先设两个标志再发外观；可取消状态单独变化也发一次。测试 `cancellabilityIsCurrentWhenTheAppearanceArrives`、`cancellabilityAlonePublishes` 修前失败、修后通过 |
| SN.3（R1-3） | `FindScopeChooserViewController` | 每行的状态文字只在配置时读一次，不随语料构建更新 | 已修 | 行改为 `FindScopeImageCell`，绑定行模型的 `$status`；行模型按镜像路径复用，绑定一直有效 |
| SN.4（R1-4） | `RuntimeEngineSymbol` 与测试 | 参数标签 `hostID`、`localHostID` 违反「不缩写」 | 已修 | 改为 `hostIdentifier`、`localHostIdentifier`；读既有属性 `hostInfo.hostID` 的地方不动 |
| SN.5（R1-5） | 提案、索引 | 摘要、步骤、层级树仍写左滑与拖动、已不存在的适配器与单元格文件，改动地图要求改 `Sources/AGENTS.md` | 已修（文档） | 改为实际做法；`Sources/AGENTS.md` 没有把侧栏路由列为平台阻塞，不需要改，决策日志记一行 |
| SN.6（R1-6） | 提案第 1 步 | 列的 `reportGroupHasEngineIconOnEveryPlatform` 没有落地 | 部分采纳 | 引擎分组行的图标已由既有的 `groupRowsShowTheirEnginesIcons` 钉住；包测试只在 macOS 上跑，加回平台限定在那里测不出，不另加重复测试。提案改为指向既有测试；顺带删掉 `ReportGroupWork.engineIcon` 注释里过时的「None off macOS」 |
| SN.7（R1-7） | iOS 的 `ReportViewController.apply(_:)` | 行的展开箭头只在绑定时算，子行后来出现或清空时不变 | 已修 | 子行有无变化的行与换了 cell view model 的行一样重新配置 |
| SN.8（R1-8） | `SidebarNavigatorViewController.showActivity` | 切换栏还没建时发来的活动标记丢失 | 已修 | 容器记下每个导航器最后的标记，建切换栏时补上 |
| SN.9（R1-9） | iOS 的 `FindViewController` 查询框 | 带 pattern 的最近查询显示为 `‹名字›`，原样回车会按字面搜 | 已修 | 新增 `FindQueryTerm.textWithPatternTitles` 与 `committed(fieldText:showing:)`：文字没改就提交原查询。测试 `patternTitlesStandInForTokens`、`committingTheShownTextKeepsItsPatterns`；把 `committed` 改成总按文字提交时后者失败 |
| SN.10（R1-10） | 提案改动地图 | 写「两处平台限定不动」，代码去掉了 | 已修（文档） | 代码符合 `Sources/AGENTS.md`，改提案那一行并记决策日志 |
