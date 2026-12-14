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

## 第 2 轮（2026-12-14）

第 1 轮 10 条的复核：9 条已修好，SN.6 的拒绝理由成立。SN.7 的同类问题在 Find 页（SN.14），SN.5 的网页版没跟上（SN.23），都在这一轮修。

| 编号 | 位置 | 发现 | 裁决 | 理由与处理 |
|---|---|---|---|---|
| SN.11（R2-1） | iOS 的对象书签页 | 行按种类分节显示，Move Up / Move Down 却按存储顺序移动，界面上看不出变化 | 已修 | 照 Mac：书签页是一张按存储顺序的平铺列表（`groupsObjectsByKind` 为 `false`，经 RxUIKit 的平铺 `nodes` 绑定，列表不显示节头） |
| SN.12（R2-2） | iOS 的对象书签页 | 空时显示「镜像里没有类或协议」，不是 No Bookmarks | 已修 | 基类加 `emptyListText`，书签页给 "No Bookmarks" |
| SN.13（R2-3） | iOS 的 `ReportViewController` | 视图模型要求展开的行每次重建都再展开，用户收不起来 | 已修 | 改为待展开集合：每行只在第一次出现时展开一次，之后照用户留下的状态 |
| SN.14（R2-4） | iOS 的 `FindViewController` | 展开箭头不随子行增减（SN.7 的同类） | 已修 | 记录每行的外观与有无子行，任一变化就重新配置 |
| SN.15（R2-5） | iOS 的 `ReportCell` | 每次外观更新都换掉 Cancel / Eject 按钮，手指按着时点击被吞 | 已修 | 按钮每个单元格只建一次，附件只在显示内容（进行中、可推出、可取消、有子行）变化时重设 |
| SN.16（R2-6） | iOS 的导航器容器 | iOS 26 以前切换栏、Find 与 Report 页没有背景 | 已修 | 容器在 iOS 26 以前画列表原来的背景色 |
| SN.17（R2-7） | 新页面里的菜单与按钮回调 | `[weak self] … self?.relay.accept` 不合 `guard let self` 的规则 | 已修 | 只用到 relay 的闭包改为捕获 relay 本身，需要 `self` 的改写成 `guard let self` |
| SN.18（R2-8） | `RuntimeEngineSymbol.deviceSymbol`、`FindMenus.recentQueryTitle`、`RuntimeImageAction.menuSymbol` | 访问级别比需要的宽 | 已修 | 三者改为 `private` |
| SN.19（R2-9） | `SearchSettingsView`、`IndexingSettingsView` 的页脚 | iOS 上仍写存盘、派生数据与「Mac」 | 已修 | 页脚按平台分写：iOS 上语料不在内存时重新打印，依赖的索引在语料打印后放掉，「Mac」写作「device」 |
| SN.20（R2-10） | iOS 的 `FindViewController` 查询框 | 编辑中选最近查询，框里仍是打的字，回车会覆盖所选查询 | 已修 | 选最近查询时结束编辑并把框里的文字换成那条查询 |
| SN.21（R2-11） | `RuntimeEngineSymbol` | 局域网里的 iPad 显示成 iPhone | 已修 | 按 `RuntimeDeviceMetadata.modelIdentifier` 认 iPad。测试 `iPadByItsModel`；去掉型号判断时失败 |
| SN.22（R2-12） | iOS 的 `FindViewController` | 记录配置过的行只增不减 | 已修 | 每次应用快照后只保留屏幕上的行 |
| SN.23（R2-13） | 网页版、`RuntimeViewerUsingUIKit/AGENTS.md` | 网页版仍是 Accepted 与旧做法；AGENTS 仍写对象列表发 `.switchImage(nil)` | 已修（文档） | 网页版对齐提案；AGENTS 改为对象层的导航器容器发这个路由 |
| SN.24（R2-14） | 书签页的长按菜单 | 书签下列出的子行（特化）也有 Remove from Bookmarks，选了没反应 | 已修 | `bookmarkMenuElements` 对不是书签本身的行不给书签命令，与 Mac 一致 |

## 第 3 轮（2026-12-14，最后一轮）

第 2 轮 14 条的复核：13 条已修好；SN.23 只修了一部分（网页版的决策日志、接口段与架构图标签，`.md` 自己的架构图与详细设计），并入这一轮的 SN.27 一起改完。这一轮的修复是最后一轮才做的，没有下一轮复审。

| 编号 | 位置 | 发现 | 裁决 | 理由与处理 |
|---|---|---|---|---|
| SN.25（R3-1） | iOS 的 `ReportViewController`、`SidebarRootViewController` | 绑定先于视图加载，`viewDidLoad` 又把空状态标签设回隐藏，第一次打开时空的 Report 与根层书签页不显示提示 | 已修 | 空状态标签在创建时就隐藏，`viewDidLoad` 不再设；同类的 Find 页本来靠读 `view.tintColor` 顺带先加载视图，SN.28 去掉这个读之后改为在绑定开头 `loadViewIfNeeded()` |
| SN.26（R3-2） | iOS 的 `FindViewController`、`FindMenus.recentQueriesMenu` | 放大镜菜单里最近查询包成一层子菜单 | 已修 | 交出菜单的 `children`；查询一节带 Recent Searches 标题、直接展开 |
| SN.27（R3-3） | 提案、网页版 | 架构图写 `RuntimeEngineSymbol` 两端共用、详细设计的签名与 `Item` 的图片可选性与实现不符；网页版决策日志停在 8 条 | 已修（文档） | 提案改为只给 iOS 一族、实际签名与可选图片；网页版决策日志按提案重建，接口段与架构图标签对齐 |
| SN.28（R3-4） | iOS 的 `FindViewController` | 强调色抄的是当时的 `view.tintColor`，之后 tint 变化不跟 | 已修 | 强调时设 `nil`，继承上层的 tint |
| SN.29（R3-5） | iOS 的 `FindViewController` 查询框 | 搜索指示常驻右侧，占了清除按钮的位置 | 已修 | 只在搜索进行时放进 `rightView`，结束后拿掉 |
| SN.30（R3-6） | `SidebarNavigatorViewController.didMove(toParent:)` | `[weak self]` 后写了 `if let self` | 已修 | 改为 `self?.parent != nil`：`self` 已释放时照样要报离开，不能写成 `guard`。基类 `UIKitViewController.didMove` 的同一写法是基线上的，不在本分支修 |
| SN.31（R3-7） | iOS 的 Find 与 Report 大纲 | 按节快照建的大纲又用普通快照 `reconfigureItems` 整体应用，可能拍平层级、丢展开状态 | 已修（换写法） | 读代码定不了会不会拍平，改成不依赖它的写法：记下每个标识的最新节点，单元格从它配置；快照应用后只就地重配屏幕上变了的单元格，屏幕外的在出现时按最新节点配置 |
