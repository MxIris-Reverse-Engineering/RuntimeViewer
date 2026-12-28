# RuntimeViewer 文档索引

本目录收录 RuntimeViewer 的全部设计、演进与排障文档。**新增或重命名任何文档都必须同步更新这份索引。**

| 目录 | 用途 |
|------|------|
| [`Visions/`](Visions/) | **愿景** —— 一个方向的边界与取舍原则，统领多个提案。不做具体决定，具体做什么写在提案里 |
| [`Evolutions/`](Evolutions/) | **提案** —— 今后所有新功能与架构改动的唯一入口，一次改动一份文件，见 [提案索引](Evolutions/README.md) |
| [`Guides/`](Guides/) | **使用指南** —— 面向调用方：怎么用、必须遵守的契约、已知的坑 |
| [`Wiki/`](Wiki/) | **用户手册** —— 面向 App 使用者的英文手册，推送到 `next` 时由 `.github/workflows/wiki.yml` 同步到 GitHub Wiki |
| [`FeatureMaps/`](FeatureMaps/) | **功能地图** —— 一个功能的代码在哪：文件树、关键流程（每步一个 `file:line`）、地标、测试、复杂度热点；头部记着核对时的 commit，对账从那里开始 |
| [`ModuleMaps/`](ModuleMaps/) | **模块地图** —— 给接手维护的开发者：一个 target 做什么、代码在哪、关键流程、常见改动怎么下手、测试与坑；按包分子目录，格式与功能地图相同，同样记着核对时的 commit |
| [`Plans/`](Plans/) | 提案制确立前的设计与实现计划，同一件事常拆成 `-design` / `-plan` 两份。保留归档，不再新增 |
| [`ResolvedIssues/`](ResolvedIssues/) | 已定位并修复的疑难问题纪要，含根因与验证过程 |
| [`KnownIssues/`](KnownIssues/) | 代码审查发现但当时未修的问题快照，见 [子索引](KnownIssues/README.md) |
| [`Reviews/`](Reviews/) | 针对某项工作的多轮审查闭环记录 |
| [`TaskReports/`](TaskReports/) | 单次任务的落地纪要：起因、调研经过、选定方案与实际执行到哪一步 |

## 演进地图

- [`EvolutionMap.html`](EvolutionMap.html) —— 一页看完这个项目怎么走过来、现在到哪了、接下来往哪走、哪些决定不做。由 `EvolutionMap.json` 生成，只改后者；每发一版，或「接下来」里有一条做完时更新。

## 架构与运维

- [`CommunicationAndEngineArchitecture.md`](CommunicationAndEngineArchitecture.md) —— `RuntimeViewerCommunication` 的连接实现，以及 `RuntimeEngineManager` / `ProxyServer` 的整体架构。
- [`EngineMirroringWalkthrough.md`](EngineMirroringWalkthrough.md) —— 跨主机 RuntimeEngine 共享系统的只读走读：四类 engine 集合如何拼合、Bonjour 如何建立管理通道、runtime 数据如何流经 proxy 层。读 `RuntimeEngineManager.swift`（`RuntimeViewerEngineManagement`）等源码前建议先看。
- [`SwiftObjectTreeWalkthrough.md`](SwiftObjectTreeWalkthrough.md) —— 侧栏里一个镜像的 Swift 条目是怎么来的：编译器何时把嵌套类型的父级记成扩展上下文、MachOSwiftSection 索引器把类型放进哪几张表、`RuntimeSwiftSection.allObjects()` 哪些扩展单独列出哪些并入类型节点、每个节点的 interface 与子节点从哪来，以及 C 导入类型的索引配置为何不能运行时切换。按 libswiftObservation / libswiftCoreAudio / AppKit / SwiftUI 逐个举实测例子。
- [`DevicePayloadReverseConnection.md`](DevicePayloadReverseConnection.md) —— 真机注入的载荷为什么反着连，以及读 `RuntimeViewerServer.main()` / `RuntimeSource.injectedTCP` / `RuntimePayloadRendezvous` 之前该知道的三条实测事实：载荷继承的是**目标**的沙盒（多数 iOS daemon 被拒 `network-bind`）、身份不能在别人的进程里推导、宿主地址只有到那台设备的那条活连接知道。附「注了但没连上」的排查顺序与已知不支持的目标。
- [`DerivedData.md`](DerivedData.md) —— 派生数据（存盘的 Find 语料）为什么是这个形状：只有两个服务进程读写、App 只统计与删除；生产者身份为什么读内存里映像的 `LC_UUID`、带名字不带路径；清理为什么按最近使用而不是「不是我的就删」；坏文件最多让服务崩一次的三道关（容器校验、快照校验、等遍历完才删的读取标记）；什么不存；有语料不等于镜像已加载；新增一种派生数据的步骤与实测数字。改 `DerivedDataStorage/` 或语料仓库的读取阶段之前先看。
- [`SparkleRelease.md`](SparkleRelease.md) —— 发布流程、EdDSA 密钥管理与应急处理手册。

## 愿景（Visions）

- [`CodeViewEngine.md`](Visions/CodeViewEngine.md) —— **自建代码视图引擎**。把 interface 显示出来的那一层要往哪走：抄 SourceEditor 的架构而不是它的 API，自己写一台按行分层的只读视口引擎，语义由生成侧直供。统领 0009、0010 及后续的布局核心、边栏、折叠、查找等提案。
- [`HeadlessRuntimeViewer.md`](Visions/HeadlessRuntimeViewer.md) —— **无头 RuntimeViewer**。不开窗口也能用上每一项能力：引擎管理下沉为无 UI 模块，命令行走「常驻 CLI host + 薄客户端」的命令级协议，App 在跑就由 App 充当 host，查询全覆盖而管理只带 attach 必需的。统领四篇命令行提案与将来的 MCP 无头化。
- [`IOSFeatureParity.md`](Visions/IOSFeatureParity.md) —— **iOS 版功能对齐**。iOS 上的 RuntimeViewer 自己就能当完整的查看器用：越狱版做到与 Mac 版几乎相同，普通 iOS 与 visionOS 编同一份代码、做不到的按能力隐藏；每个 UIScene 一份 `DocumentState`，一套分栏界面在 iPhone 上折叠，文件在 App 进程里读，引擎管理器只有一个、平台差异收进接缝，两个前端守同一套分层。分五步：引擎管理跨平台、iOS 设置存储、App 层逻辑下沉与窗口模型、AppCore 放开平台限定、iOS 前端逐项补齐。

## 功能地图（FeatureMaps）

- [`EditorJumpBar.md`](FeatureMaps/EditorJumpBar.md) —— 编辑栏路径栏（jump bar）与附带的 Report「Manual Loading」：代码按层分在哪些文件，路径怎么跟着标签变、选一个未索引镜像时从菜单到镜像页再到索引完成的九步，两条栏怎么摆，六个手动加载入口，测试覆盖什么，以及路径项身份、读对象竞态等难懂处。核对基准 `2ecf759e`。

## 模块地图（ModuleMaps）

`RuntimeViewerCore` 包的七个 target 各一份，核对基准 `be8e9fd5`。从总览读起：

- [`RuntimeViewerCore/README.md`](ModuleMaps/RuntimeViewerCore/README.md) —— 包总览：七个 target 各做什么、依赖方向、跑在哪些进程以及每个进程入口必须做的一次性调用、改动前要知道的五件事、阅读顺序、构建与测试、怎么对账。
- [`RuntimeViewerCore/RuntimeViewerCore.md`](ModuleMaps/RuntimeViewerCore/RuntimeViewerCore.md) —— 引擎本身，分三部分：引擎骨架（命令表、`.local` 转发进 service、借用系统镜像、打开文件）、从镜像到接口（三种 section、对象身份、接口打印、Inspector 关系）、搜索与后台工作（后台索引、Find 语料、派生数据、导出）；上游库分工与十类常见改动的步骤。
- [`RuntimeViewerCore/RuntimeViewerCommunication.md`](ModuleMaps/RuntimeViewerCore/RuntimeViewerCommunication.md) —— 传输层：每种来源走哪种传输、建连与 `hello`、一次请求的往返、XPC service 断开后的重连、线上兼容的坑。
- [`RuntimeViewerCore/RuntimeViewerCrossReferences.md`](ModuleMaps/RuntimeViewerCore/RuntimeViewerCrossReferences.md) —— 交叉引用的九条命令：一次查询怎么预筛与扫描、预建引用表、每条命令的路由声明，以及分两层、只在官方构建（`SwiftDisassembler` trait）带分析。
- [`RuntimeViewerCore/RuntimeViewerInjection.md`](ModuleMaps/RuntimeViewerCore/RuntimeViewerInjection.md) —— 注入的五条命令，命令扩展的样板：安装与登记、本机与远端两条注入路径、怎么写新的命令扩展模块。
- [`RuntimeViewerCore/RuntimeViewerUtilities.md`](ModuleMaps/RuntimeViewerCore/RuntimeViewerUtilities.md)、[`RuntimeViewerObjC.md`](ModuleMaps/RuntimeViewerCore/RuntimeViewerObjC.md)、[`RuntimeViewerService.md`](ModuleMaps/RuntimeViewerCore/RuntimeViewerService.md) —— 三个小 target：设备标识与沙盒探测、只能用 C 写的几个调用、特权 helper daemon 的入口。

## 使用指南（Guides）

- [`CommandLineInterface.md`](Guides/CommandLineInterface.md) —— `runtime-viewer-cli` 的命令一览、类型 / 镜像 / 来源的解析规则（含 `--source kernel`、`--source exclavekit`、C++ 类型筛选与 `--cpp` 导出）、必须遵守的契约（协议 v8、相对路径在客户端解析、Debug / Release 成对、host 空闲退出、退出码）、CLI host 的文件布局、App 优先与接管、attach 的前提与手动验证清单；交叉引用的六个子命令、`--source kernel` 与 `--source exclavekit` 只在官方构建里，开源构建隐去并报不可用错误。

- [`FileMode.md`](Guides/FileMode.md) —— 从磁盘读 Mach-O 文件、`.app` / `.framework` / `.kext` 包、文件夹、dyld shared cache 与（官方构建）Apple kernelcache / ExclaveCore 固件包：能打开什么、从哪打开，包和文件夹列出什么、只在用到时打开二进制，`AEA1` 加密镜像提示，ExclaveCore 两层隔室树，依赖 cache（含本机 Kernel Cache 与同卷/本机 ExclaveKit Cache）怎么配对与更换，每个文件一个进程、无人使用 30 秒后停放，哪些功能不支持，文件 cache（含离线与本机 ExclaveKit 缓存）的派生数据以及 kernelcache / `ExclaveBundles` 解压缓存。
- [`JailbrokenDeviceInjection.md`](Guides/JailbrokenDeviceInjection.md) —— 注入越狱 iOS 设备上的进程：三条 entitlement 前提、网络方向是「设备连 Mac」（防火墙与虚拟机网络模式的要求）、越狱版必须在设备屏幕上、能注什么不能注什么，以及每条错误文案该怎么读。

- [`TuistDevelopment.md`](Guides/TuistDevelopment.md) —— Tuist 开发 workspace（`RuntimeViewer-Tuist.xcworkspace`）：第一次使用与日常命令、必须用与原生锁文件相同的 Xcode、只能用 `RuntimeViewer macOS` scheme 构建 App、构建设置只写在 xcconfig 里、改原生工程时同批同步并跑 `./TuistScript.sh check`（逐项说明它查什么）、存放位置、与原生构建的已知差异，以及清单里各处绕开 Tuist 限制的写法为什么不能改；它是官方构建，四个本地包带 `SwiftDisassembler`、`MachOKernelCache` 与 `MachOExclaveKit` 三个 trait，八个常改上游包走源码编译；另有本地依赖模式（`--local-dependencies`，十个上游库从检出旁边那组链接编进去，其余照旧走缓存，没有包的测试），以及增删文件后自动重新生成（`./TuistScript.sh watch` 盯着本地包的文件集合与各清单，变了就 `generate`；同一检出的命令改为排队）。
- [`LocalDependencies.md`](Guides/LocalDependencies.md) —— 本地依赖 workspace（`RuntimeViewer-Local.xcworkspace`，官方构建）：十个上游库（含私有的 swift-disassembler、MachOKernelCache 与 MachOExclaveKit）改用本地检出、其余依赖照锁文件，什么时候开它、什么时候开 Debug workspace，`RunScript.sh` 怎么换过来，`.worktrees/` 下的十个链接与「包按目录名认」，不进仓库的锁文件从 Debug workspace 拷，为什么不用各个 `Package.swift` 里的本地开关代替它，以及 Tuist workspace 的同类模式。

## 用户手册（Wiki）

- [`Wiki/`](Wiki/) —— RuntimeViewer 3.0 的英文用户手册，一个文件一个 Wiki 页面（文件名即页面名，如 `Runtime-Sources.md`），`Home.md` 是首页、`_Sidebar.md` 是侧栏导航、`_Footer.md` 是页脚。推送到 `next` 且改到这个目录时，`.github/workflows/wiki.yml` 先检查页面间链接、再整体覆盖到仓库的 GitHub Wiki；Wiki 不在网页上改。改了手册描述的界面、设置或命令，同一个 commit 更新对应页面。

## 术语表

- [`Glossary.md`](Glossary.md) —— 项目自造的名字与易混淆的近义词对：CLI host、source selector、host takeover（App 优先）、helper daemon、Catalyst helper、rendezvous、认领令牌、反向连接、镜像引擎、合成扩展、并入、Find 语料、补搜、协议副本、书签作用域、Tuist 开发 workspace 与原生工程、派生数据、系统身份、生产者身份、读取标记、框架实例、加载诊断。

## 提案（Evolutions）

见 [`Evolutions/README.md`](Evolutions/README.md)。当前 144 篇：Bonjour 可靠性、IDA 兼容导出（已撤回）、后台索引、泛型类型特化、DifferentiableBox 渲染范式、高基数 Cell ViewModel 的 Appearance 单流化、MCP Transport 绑定失败回收、ObjC 关系索引归还应用侧、ObjC 与 Swift 索引层对称化、内容视图编辑器选型、接口导出成图片（已撤回）、接入 UIFoundation Settings、用 AppKitPlus 取代 UXKit、支持注入 iOS Simulator 进程、构建阶段产出嵌入的 iOS-family 产物（已撤回）、RuntimeViewerApplication ViewModel 测试覆盖、`@Observed` 惰性创建 relay、`@RxObserved` 宏、Helper 设置页的重装按钮、App 图标按 Icon Composer 版本分两份文档、RuntimeObject 的相等性只表达身份、Reveal in Sidebar Navigator（在侧栏里选中并滚到当前对象）、加载指示换成系统菊花并把内容区加载改成 Xcode 式的整块遮罩、`BaseViewController` 改接 UIFoundation 的 `LayerBackedViewController`、一条命令更新三个 workspace 的依赖、ObjC 类与 Swift 类互标角标并互相跳转、后台索引给前台加载让路、Catalyst helper 的图标加 CATALYST 角标、Find navigator（查找文本 / 类型关系 / 成员，文本语料按全局搜索设计稿）、Report navigator（后台索引与语料构建的状态搬进侧栏）、私有类型的鉴别器收进可点击的 Private tag（名字不再打印鉴别器、改从 Node 取，点 tag 弹 popover 看完整鉴别器与反推出的源文件名）、接入 AppKitPlus 的过滤框、过滤栏与弹出式路径控件（Find 模式路径换成 `NSPopUpPathControl`，各处过滤框换成 `NSFilterSearchField`，导航器底部的过滤栏换成 `NSFilterControlBar`）、RuntimeBookmarkScope（把持久化身份从显示名手里拿走）、`runtime-viewer-cli` 基础（协议 / 常驻 host / 本地来源）、引擎管理下沉为无 UI 模块、`runtime-viewer-cli` 多来源与 App 充当 host、本地运行时引擎搬进内嵌 XPC service（`.local` 身份不变，App 的本地引擎在 service 里执行）、给 `@objc @implementation` 实现的 ObjC 类加粉色角标、运行时对象列表的图标加 tooltip、字号调整从工具栏挪到 View 菜单（⌘+ / ⌘- / ⌘0）、批量导出的镜像选择改成三态勾选树（搜索支持正则，可按完整路径匹配）、把 `runtime-viewer-cli` 的用法做成 agent 插件随仓库发布（Claude Code / Codex 均可安装）、越狱版 RV iOS（枚举设备进程并注入，补 0014 列为非目标的真机那一半）、真机注入载荷改为反向连接（载荷继承目标的沙盒、多数 daemon 被拒 `network-bind`，改为向外连宿主）、阻止进程被挂起（一条 RunningBoard assertion 同时解决越狱版保活与注入已启动的 App）、设备进程 picker 显示 app 图标、把注入能力搬出 `RuntimeViewerCore`（新 target `RuntimeViewerInjection`，命令表对外开放，线上格式零改动）、Route 不携带视图（popover 锚点改由 coordinator 向视图层要，`Input` 也不再收视图）、Filter Scope 补齐 RuntimeObject 的全部属性（ObjC / Swift 类互标三位与局部类型两位，以后新加的位没有过滤项就编译不过）、Find 导航器的查找 pattern 与最近查询（查询框换成 AppKitPlus 的 `NSFindPatternSearchField`，Text 模式可插 Digits 等 pattern、以正则交给引擎；放大镜菜单列出每个来源最近 10 条查询，跨启动保存）、Mac Catalyst 运行时改用内嵌 XPC service（App 的 Catalyst 引擎改连内嵌 service，launchd 按需拉起、崩溃后自动重连；CLI 独立 host 保留 helper App，两个外壳共用一个 plugin）、侧栏照 Xcode 导航区布局（浮在列表上的分段控件栏与过滤栏、滚动边缘效果，栏登记为滚动视图的 pocket 容器；为此 Core 的 FrameworkToolbox 不再钉死版本）、Tuist 与原生工程共存（独立的 Tuist workspace 专供开发、第三方依赖走二进制缓存，发版与 CI 仍只走原生工程；原生工程的构建设置全部搬进 xcconfig）、Always Index 按 Engine 区分（每个条目自己选适用的 Engine，本机 Attach 的进程按进程名认，旧条目照旧对所有 Engine 生效）、后台工作按 Engine 共享（后台索引与语料协调器每个 Engine 一份，同一 Engine 的窗口看同一份 Report，最后一个窗口离开时停掉并清空）、交叉引用（从机器码读出方法调了谁、谁调了它与类型引用，Find 导航页与 Inspector 可用，跨库先筛库再按需扫描，不做存盘索引；命令行与 MCP 入口暂缓）、Inspector 的类与协议层级（类的每一级父类显示成带图标与镜像名的对象行、用箭头连成时间线，协议用 Outline 显示它继承的协议树，点一行跳到那个类型）、DocumentState 瘦身（Engine 与它的共享后台工作合成 `RuntimeEngineSession`，切换时只赋值一次，后台工作显式启动；同批修掉 Engine 重启时文档有内容打开就撞断言崩溃的既有缺陷）、`runtime-viewer-cli` 嵌入 App 包（愿景《无头 RuntimeViewer》第四步；设置页与安装器暂缓）、侧边栏过滤框换成 Xcode 导航区的文字 token 框（六处过滤框换成 `NSFilterTokenField`：文字回车变成 token，`loo*` / `*loo` / `!loo` 与通配符，所有条件都要满足，比较不跟随系统语言，最近过滤跨启动保存；代码审查的裁决见 [KnownIssues](KnownIssues/2026-10-27-pr127-review-findings.md)）、派生数据（类似 Xcode DerivedData，按系统版本与产出数据的代码把 Find 语料存盘：建语料前先查盘，Always Index 的镜像在后台索引一派发就提前读取，启动后即可搜；section 照旧重建，上游索引加速与第二期另立提案；实现说明见 [`DerivedData.md`](DerivedData.md)）、ObjC 列表标出 Swift 定义的协议（Swift 定义的 `@objc` 协议带 Swift 的 `P` 角标，改过名的也认得出；Filter Scope 新增「Defined in Swift」一行，只去掉 ObjC 一侧的 Swift 类与协议、Swift 列表不变）、Swift 列表列出 Swift 定义的 `@objc` 协议（打印声明、要求与默认实现，类声明头部带上采纳的 ObjC 协议，给别的模块的类加的遵循列成 conformance 条目；同一协议的 ObjC 与 Swift 两个条目互标角标、右键互相跳转，Filter Scope 新增「Bridged Swift Protocol」一行同时选中两面）、SourceEditor 注释标签（用 Xcode 编辑器显示时，生成的注释画成淡灰底、标签名按类别带色的胶囊标签，字段偏移树与枚举 case 说明块可折叠，复制与导出仍是注释原文；注释结构由 swift-semantic-string 与两个打印器标出，引擎分离后随 interface 下发）、降低引擎进程的常驻内存（语料里重复的可见性条件只存一份，Report 导航栏的语料与交叉引用两行显示占用并带推出按钮、由用户决定清不清，两项预算按实际占用算）、语料与交叉引用表只常驻用得着的部分（两项默认各留 64 MB；派生数据里存着的语料不在内存里也算建好，搜索时逐个读回；交叉引用表按 Always Index 的顺序预建到装满为止，不挤掉已留下的）、只看导出的 Swift 声明（侧栏的 Not Exported 属性与 Swift 生成选项开关，内容区、批量导出与 Find 一起去掉未导出的成员；Find 部分依赖 MachOSwiftSection 提案 0083）、只看导出的 ObjC 声明（未导出的 ObjC 类用同一个 Not Exported 标志，ObjC 生成选项加同名开关，去掉未导出的类、挂在它们上面的类别与 ivar）、文件模式（打开磁盘上的 Mach-O 文件、bundle 与 dyld shared cache：每个文件由自己的进程解析，当作一种引擎接入，系统依赖由配对的 dyld cache 提供）、工具栏的来源选择器（照 Xcode 的 scheme 选择器自绘，点开是 AppKitPlus 的导航 popover；Xcode 26 样式下放进活动胶囊左侧，设置里另有回到原样的 Classic 样式）、工具栏照 Xcode 显示后台工作的进度（Xcode 26 式的中间活动胶囊，或 Xcode 27 式的标题区进度环、完成时收拢成方块再变回图标；在设置里切换，默认按系统）、直接链接重建的 SourceEditor（官方构建直接链接照 Xcode 26.6 重建的框架、随 App 带上，不再从用户的 Xcode 加载；外部构建只用 `NSTextView`）、RuntimeViewerCore 源码按功能分目录（一个顶层类型一个文件，只搬家、拆文件，规则写在 `RuntimeViewerCore/Sources/AGENTS.md`）、内容面板接入 SourceEditor 现成的四项阅读功能（记住阅读位置、Code Folding 菜单、查找栏带上 Find 的查询、高亮同名出现）、Debug 版换用 Xcode 26.6 原版 SourceEditor（启动脚本经 `DYLD_FRAMEWORK_PATH` 换上原版框架，另开一个实例与重建版左右对照，只在关了 SIP 的 Mac 上生效）、编辑器分栏（照 Xcode 27.2 把内容区分成行列嵌套的多栏，每栏有自己的标签栏、每个标签有自己的历史，侧栏与 Inspector 跟着焦点栏）、文件模式打开文件夹（不是包的目录按文件夹打开，列出其中全部可执行文件、动态库与插件；包与文件夹都改成用到时才打开二进制，不设数量上限；依赖按二进制所在的 App 查找）、本地依赖 workspace（`RuntimeViewer-Local.xcworkspace` 让六个 MachO 库用本地检出、顶替依赖图里的同名包，其余依赖照锁文件；开关放在 workspace 一层，不放进各个 `Package.swift`）、local 与 file 两个 XPC service 改成加载共享插件的外壳（四个外壳进程共用 App 包里一份 `RuntimeViewerServicePlugin`，不再各带一份 RuntimeViewerCore；Core 做动态库的四种做法都被 Xcode 的菱形依赖规则卡住；顺带 local-runtime service 改名为 local service）、一条命令换钉住的 SourceEditor 版本（`UpdateSourceEditorScript.sh` 换到指定版本或最新版并下载校验，Tuist 构建前也取框架）、系统镜像的数据跨 engine 只存一份（只为 Mac Catalyst 构建的系统镜像归 Mac Catalyst、其余归 My Mac，两者互相借用，本机附加进程直接借这两份，路由做在 `RuntimeEngine` 这一层）、Tuist workspace 用六个上游库的本地检出（`TuistScript.sh` 加一个会记住的本地依赖模式，六个 MachO 系列库从检出旁边那组链接编进去、未提交的改动直接生效，其余依赖照旧走缓存；这个模式下跑不了四个本地包的测试）、语料用一次性的 Swift section 打印（每次打印语料另建一个用完即丢的 Swift section，没有派生数据的首次启动少占约 68 MB，代价是语料构建变慢）、Generated Interface（照 Xcode 把 ObjC 类、category 与协议显示成 Swift 导入后的样子，由 Swift 实现的成员取真实声明，作为一次导航打开，Back 回到头文件；请求只多一个生成选项，旧版对端照常工作）、Filter Scope 按 Engine 与 Image 记住（同一个镜像的列表页、书签页与别的窗口共用一份，重开 App 仍在；Match Case 改为全局记住）、补全右键菜单（一份共用的对象命令供侧栏、Inspector、内容区、编辑区标签与 Find 结果的菜单使用，Inspector 与标签补上菜单、标签可拖动排序，镜像行加打开、查找、拷贝与 Show in Finder）、键盘与标准命令（Go Back / Go Forward 的菜单项与 ⌃⌘← / ⌃⌘→，镜像列表回车打开，书签按 ⌫ 删除，侧栏列表按 ⌘C 拷贝名字）、识别 @Observable 宏（宏生成的成员默认折叠、生成选项可切回展开，用 SourceEditor 显示时照 Xcode 分两层原地展开）、编辑区内容从工具栏与标签栏下滚过并透出模糊（每一栏的内容铺满整栏，从工具栏与标签栏下滚过；编辑区最前面一块横跨所有分栏的 scroll pocket 盖住工具栏那一条，标签栏与路径栏背后各一块，照 Xcode 27.2）、镜像种类图标换成 Xcode 的符号与颜色（framework、bundle、App、系统扩展与内核扩展用从 Xcode 提取的符号，文件夹、App 扩展、XPC service、偏好设置面板、屏保、dylib 与其他二进制用 Xcode 给它们的系统符号，bundle 后缀照镜像路径上实际出现的逐个列全；种类只在一处判定，各处图标按种类上 Xcode 的颜色，选中的行变白）、把 `RuntimeViewerApplication` 拆成 AppCore 与 AppUI（ViewModel、路由与应用逻辑进不含 UI 组件、不依赖任何 UI 库、可测试的 AppCore，控件 adapter 这类 UI 胶水与三个跨层服务的真实实现进 AppUI，旧模块留作只做再导出的门面；测试随之拆成两个 target，另有检查拦住越界）、编辑栏的路径栏（每个编辑栏一条 Xcode 式路径栏，在编辑栏里切换镜像而不动侧栏，没索引的镜像自动索引、进度显示在这一栏；用户手动加载的镜像记进 Report 的 Manual Loading）、⌥-点击开到另一栏（⌥ 与 ⇧⌥ 的去处对调，⌥ 开到下一栏、⇧⌥ 开新标签；开新标签或开到下一栏之前先切到已经显示该对象的标签，普通点击不变）、AppCore 不再使用 AppKit/UIKit 模型（图标、颜色、行文字与内容页改成描述值，主题与上色搬进 AppUI，为状态序列化铺路）、整理 AppCore 与 AppUI 的目录分类（按功能重新归目录、AppUI 镜像 AppCore、Engine 的后台工作收进 `BackgroundWork/`，只移动不改行为）、macOS App 的 ViewModel 移进 AppCore（App target 不再有 ViewModel，UI 类型的输出改成值，MCP 状态走跨层服务，通用视图进 `RuntimeViewerUI`，`AppTargetBoundaryTests` 防止 ViewModel 回到 App）、框架的命名词云（类型名、属性名与方法名拆词计数，独立窗口照原生窗口排，点词列出用到它的名字并跳转，画布带缩放与抓手按钮，导出 PNG、CSV 与 JSON）、Load Frameworks 改在独立实例里加载（每次加载新起一个 XPC service 实例与新窗口、关窗即卸载，侧栏与路径栏从框架所在的文件夹开始；加载失败时在失败的进程里模拟 dyld 的查找，缺的依赖在宿主 App 或框架旁边就先加载再重试；右键菜单的 Copy Path 拷界面路径、Copy Full Path 拷完整路径）、引擎管理在 iOS 上可用（愿景《iOS 版功能对齐》第一步：管理器在 iOS 与 visionOS 上也编、Mac 行为不变，只属于 macOS 的部分收进闭包接缝，iOS app 改由管理器启动引擎）、iOS 上的设置真正存盘（愿景第二步：上游 UIFoundation 0.48.0 放开设置存储的平台限定，iOS 启动时同步读、进后台或终止时写盘；设置界面另做）、iOS 上的设置页（愿景第五步里的设置页，提前做：侧栏的齿轮按钮弹出外观、主题、转换选项三页，复用 Mac 版页面、宿主由上游 UIFoundation 0.49.0 提供；外观一节照 iOS「显示与亮度」画，内容区跟随设置的主题）、iOS 的窗口模型与打开文件（愿景第三步：Mac 与 iOS 共用的文档会话 `DocumentSession`，iOS 每个窗口一份、iPad 与 visionOS 多窗口；iOS 能经文档选择器、越狱版的 Open Path… 与「用其他 App 打开」打开磁盘上的文件，iPhone 上叠在当前窗口上面）、C++ 对象（对象列表多出从 RTTI、vtable 与符号恢复的 C++ 类与命名空间，排在 C 与 Objective-C 之间；内容区打印成伪头文件、用 C++ 语言着色，基类与签名里的类型可跳转；Find、导出、MCP、CLI 暂不接）、长类型拆行（生成选项加「Break Long Types」，Swift interface 里放不下的类型按括号拆成多行，查找能跨被拆开的行定位）、欢迎窗口（启动时弹 UIFoundation 的 Xcode 26 式欢迎窗口代替自动打开的 My Mac 窗口，列出最近打开的文件，设置里可关）、空编辑栏的起始页（空标签显示 Open Quickly 搜索框与跟着侧栏分层的最近列表——镜像列表时是最近镜像、进到镜像后是它的最近对象，照 Xcode 的初始页；⇧⌘O 与它同一个搜索）、导出 C++ 对象（单个与批量导出在 ObjC、Swift 之外写出 C++ 类与命名空间，目录格式进 `CPlusPlusHeaders/`、单文件合成 `.hpp`，CLI 的 `export` 不变）、首次启动欢迎页与更新后的 What's New（接入 swift-onboardingkit：新用户第一次启动弹欢迎页，升级到新的功能版本后弹这一版的新功能，Help 菜单可再看；页面取 App Store 的样式）、原生工程改用 Xcode 27 的新工程格式（命令行工具 target 改名为与产物同名、Tuist 描述跟上、`TuistScript.sh` 两种工程格式都认）、Debug 构建的图标（照 BETA 的画法加 DEBUG 角标，Release 与 beta 渠道不变）、Generation Options 搬进设置并可按 engine + 镜像逐项覆盖（工具栏按钮改为 Settings 页与 Editor 菜单的 sheet，Find 与导出都按镜像的选项）、C++ 类模板的特化收进一个节点（侧栏与路径栏里同一模板的特化归到模板名之下，选中节点列出全部特化；命名空间界面与导出不变）、对象图标改用 AppKitPlus 的 NSIcon 绘制（字母图标换成 Xcode 的画法，16pt 及以下的框里底板铺满、更大的框留半点边，字形颜色照搬 `NSIconColor`、C++ 改为紫色，iOS 经 UIKitPlus 共用同一份代码）、没有焦点的编辑栏变暗（照 Xcode 27.2 把非焦点栏的主题色在 OKLCH 里降亮度与色度，Settings › Theme 可关）、iOS 版内容区接入重建版 SourceEditor（iPhone 与 iPad 的内容区换成重建版的 UIKit 版，iOS 单钉 26.6 线、桥接改成双平台；字体是 SF Mono，点一下类型名弹出的菜单里有 Jump to Definition，构建时自己下载框架；越狱版与 visionOS 照旧 `UITextView`）、AppCore 放开 macOS 限定（AppCore 里没有硬阻塞的文件对 iOS 放开，iOS 删掉自己的 `MainViewModel` / `MainRoute`，照 Mac 经 `SelectionRoute` 导航）、镜像的 Generation Options 回到工具栏弹窗（Editor 菜单的 sheet 改回工具栏按钮下的 popover）、编辑栏的标签栏改用 AppKitPlus 的 NSTabBar（macOS 27.2 窗口标签栏的移植版，AppKitPlus-Release 下限 0.25.0）、Tuist workspace 随本地包的文件增删自动重新生成（`TuistScript.sh watch`，同一检出的命令一次一个）、镜像页改成起始页（编辑栏打开镜像、索引完成后显示 Open Quickly 搜索框与这个镜像的最近对象，不再显示镜像名、路径与各类对象数）、GitHub Wiki 用户手册（英文用户手册的源文件放在 `Documentations/Wiki/`，推送到 `next` 时由 workflow 检查页面链接并整体同步到仓库的 GitHub Wiki）、侧边栏刷新与过滤提速（`StatefulOutlineView` 刷新时复用屏幕上的 cell、展开合并成一次批量更新，分组的对象列表过滤后不再多刷一次；2 万行时过滤每按一键从最慢 195 ms 降到 38 ms）、依赖镜像为搜索建完语料就放掉索引（语料优先：有派生数据的直接读回不建索引，沿依赖展开的镜像建完语料即放，搜索范围按有语料算；Find 的默认范围改为 Searchable Images，Indexed Images 只搜已索引的镜像）、侧栏镜像列表的智能展开（双击文件夹只展开一层，双击 bundle 展开到它的二进制与嵌套 bundle，取代展开深度设置）、Debug 构建里我们的 target 以 Swift 6.0 运行时为最低系统（避免 `-O` 与 `-Onone` 各自生成的向后部署 thunk 合并后对不上，导致后台索引崩溃）、iOS 的标签页、历史与内容区跳转（愿景《iOS 版功能对齐》5a 的第一篇：导航栈即当前标签的历史，加前进按钮、标签菜单与内容区的对象命令，越狱版的文本页可点链接）、Filter Scope 筛出 C 导入类型（`__C.X` 条目可一键排除或只看，镜像给 C 类型写的扩展与一致性另列条目）、发正式版时删除它的测试版（`ArchiveScript.sh` 删掉同版本测试版的 GitHub Release 与 appcast 条目，tag 保留）、侧边栏拖滚动条不再掉帧（对象行的 cell 改为按 frame 手算布局、绑定不经 Rx，主窗口按需重算焦点顺序；上万行的列表拖滑块每 4 秒从丢十几帧降到 0–1 帧；Debug 菜单留下测帧工具）、支持本机 DriverKit dyld shared cache（macOS 本机分组新增按需拉起、闲置 30 秒停放的 **My Mac (DriverKit)**，`.dext` 自动配对本机 DriverKit cache，派生数据按本机 build 共享并随系统升级清理，CLI 协议 v6 支持 `--source driverkit`）。草案：ObjC 结构体从整个 shared cache 借字段名（结构体声明里的 `x0`、`x1` 改用 cache 里别的镜像实例变量记下的真名，布局一致且只有一套名字才借）、RuntimeViewerIntelligence（Debug 专用，让大模型推断 ObjC 接口里 `id` / `Unknown` 的具体类型）、iOS 的编辑区标签条（内容页导航栏下与 Mac 相同的标签条，取代标签菜单按钮）、iOS 侧栏的书签、Find 与 Report 导航器（侧栏顶部一排导航器图标，Find 与 Mac 全套一致但不含 find pattern）、索引瘦身（ObjC 成员打印时才解析，Swift 符号索引紧凑存放）、交叉引用只进官方构建（改接私有的 swift-disassembler；开关包为官方工作区打开四个本地包的 trait，`RuntimeViewer.xcworkspace` 编出的版本隐藏界面里全部交叉引用入口，CLI 的六个子命令与 MCP 的六个工具一并隐去；构建脚本按读权限回退或检查）、ObjC 类型编码里的 C++ 类型并入 C++ 分组（列 C++ 对象的地方，编码看得出是 C++ 或与本镜像唯一一个 C++ 类同名的结构体移出 C 分组，并进同名类、类页面多一段数据成员，或单独列为 C++ 类）、接入 Apple KernelCache 与非 RTTI 内核 C++ 浏览支持（官方构建经独立默认关闭 `MachOKernelCache` trait 接入私有库 `MachOKernelCache`：本机分组新增按需拉起、30 秒停放的 **My Mac (Kernel)**，文件模式支持打开 kernelcache / 独立内核 / `.kext` 并自动配对本机 Kernel Cache，打通无 RTTI 跨 kext 跳转与继承链、IOKit 伪头文件展示 `metaclass` 与 `size`，CLI 协议 v7 支持 `--source kernel` 与 C++ 查询和导出）、官方构建接入 Apple Exclaves（ExclaveKit 与 ExclaveCore）浏览支持（官方构建经独立默认关闭 `MachOExclaveKit` trait 接入私有库 `MachOExclaveKit`：文件模式直开 `exclavecore_bundle.*.im4p` / `BUND` 按 `SYSTEM` / `APP` 两层展示隔室、补齐 Exclave 平台与 DerivedData 持久化及独立框架配对，带 Exclaves 的 Mac（M5 / A18 Pro 及更新芯片）本机分组复用按需停放状态机新增 **My Mac (ExclaveKit)**，CLI 协议 v8 支持 `--source exclavekit`）、kernelcache 的插件扩展收进上级扩展（按文件里记录的原路径分组，内核固定在最前）、换用 UIFoundation 里的共享控件（删掉 24 个重复文件，侧栏过滤与设置文件的处理随之修正）、换用 IDEKit 的窗口外壳（标签栏、分栏、工具栏与它们的状态模型改用共享库，删掉 43 个重复文件）、Filter Scope 的全局设定（镜像可逐项覆盖）、给内核 C++ 补上缺失的名字（用本机装的 KDK 补 Mac 内核，iOS 内核缓存按虚表指针里的 PAC 值对照本机内核）。已落地提案里拆出、暂时不做的剩余部分，集中列在提案索引的「暂缓的后续项」。

## 设计与实现计划（Plans，归档）

按时间倒序。同一主题的设计与计划并列给出。

- **全局搜索**（2026-07-26，已由提案 0029 实现）—— 在已索引镜像的全部 interface 正文里搜索：语料探针实测、引擎侧 Frozen 语料、驻留预算与查询模型。
  [设计](Plans/2026-07-26-global-search-design.md) · [审查](Reviews/2026-07-27-global-search-design-review.md)
- **Swift Jump to Definition**（2026-07-23）—— 让 Swift 类型 token 支持右键跳转定义与 ⌘-click，补齐与 ObjC token 的差距。
  [设计](Plans/2026-07-23-swift-jump-to-definition-design.md)
- **导航时间线与 Tab 解耦**（2026-07-23，已实施）—— 改为 Xcode 式全局历史。
  [设计](Plans/2026-07-23-navigation-timeline-tab-independence-design.md)
- **多 Tab 内容导航**（2026-07-20，已实施）—— 窗口内轻量 tab，复用 `UIFoundationAppKit.TabsControl`；含对私有 `NSTabBar` 与自绘方案的否决理由。
  [设计](Plans/2026-07-20-multi-tab-content-navigation-design.md)
- **sharingd 注入：mach_vm_remap**（2026-07-16）—— 复刻 Apple 的 `mach_vm_remap` 设计以注入 seatbelt 沙盒进程。
  [设计](Plans/2026-07-16-sharingd-injection-via-mach-vm-remap-design.md)
- **主题外观配置面板**（2026-06-23）—— 把此前硬编码的单一语法高亮主题改为可配置。
  [设计](Plans/2026-06-23-theme-settings-panel-design.md)
- **Helper Service 抽离**（2026-05-23）—— 把特权 helper 守护进程与客户端 XPC 通信三个 target 整合进 `swift-helper-service`，再以薄包装集成回来。
  [设计](Plans/2026-05-23-helper-service-extraction-design.md) · [计划](Plans/2026-05-23-helper-service-extraction-plan.md)
- **Inspector Relationships**（2026-05-19）—— Inspector 中的类型关系展示。
  [设计](Plans/2026-05-19-inspector-relationships-design.md) · [计划](Plans/2026-05-19-inspector-relationships-plan.md)
- **Content 文本 AttributedString 性能优化**（2026-05-17）—— `ContentTextViewController` 的富文本构建开销。
  [文档](Plans/2026-05-17-content-text-attributedstring-optimization.md)
- **嵌套泛型特化**（2026-05-11）—— 把特化表单从 `NSGridView` 平铺升级为 `NSOutlineView` 树形，支持 `Box<Array<Int>>` 这类递归填充。
  [设计](Plans/2026-05-11-nested-generic-specialization-design.md) · [计划](Plans/2026-05-11-nested-generic-specialization-plan.md) · [性能补充](Plans/specialization-typepicker-perf-r2.md)
- **Debug arm64e RunScript**（2026-05-06）—— 新增 Debug workspace 与 `Debug-arm64e` 配置，用命令行 xcodebuild 绕开 Xcode GUI 在 arm64e 下的编译 bug。
  [设计](Plans/2026-05-06-debug-arm64e-runscript-design.md) · [计划](Plans/2026-05-06-debug-arm64e-runscript-plan.md)
- **CodeEditorView Gutter 与 Minimap 移植**（2026-05-05）—— 从 mchakravarty/CodeEditorView 移植行号栏与缩略图。
  [设计](Plans/2026-05-05-codeeditorview-gutter-minimap-port-design.md) · [计划](Plans/2026-05-05-codeeditorview-gutter-minimap-port-plan.md)
- **后台索引 — 历史区**（2026-04-29）—— 弹出框内新增 `HISTORY` 区，回看本次会话的每一批索引结果。
  [计划](Plans/2026-04-29-background-indexing-history-plan.md)
- **后台索引**（2026-04-24）—— 提案 [0002](Evolutions/0002-background-indexing.md) 的实现计划。
  [计划](Plans/2026-04-24-background-indexing-plan.md)
- **Sparkle 自动更新集成**（2026-04-21，部分实施：单 feed 多通道已实施，`ReleaseScript.sh` 没有做，发版仍走 `ArchiveScript.sh`）—— 单 feed EdDSA 多通道，并用统一的 `ReleaseScript.sh` 取代 `ArchiveScript.sh` 与臃肿的 CI workflow。
  [设计](Plans/2026-04-21-sparkle-integration-design.md) · [计划](Plans/2026-04-21-sparkle-integration-plan.md) · [遗留事项](Plans/2026-04-21-sparkle-integration-followup.md)
- **Switch Source 改用 NSMenuToolbarItem**（2026-04-04）—— 解耦标题/图标与菜单内容，使断开的 engine 能显示「(Disconnected)」而不被菜单重建吞掉选中项。
  [设计](Plans/2026-04-04-switch-source-menu-toolbar-item-design.md) · [计划](Plans/2026-04-04-switch-source-menu-toolbar-item-plan.md)
- **Sidebar 加载进度条**（2026-04-03）—— 把不确定进度的转圈换成能报告 ObjC/Swift section 逐项进度的确定式进度条。
  [设计](Plans/2026-04-03-sidebar-loading-progress-design.md) · [计划](Plans/2026-04-03-sidebar-loading-progress-plan.md)
- **Socket 注入端点重连**（2026-03-31）—— 让沙盒（socket）注入的 App 在宿主重启后自动重连，对齐 XPC 路径的能力。
  [计划](Plans/2026-03-31-socket-injected-endpoint-reconnection-plan.md)
- **XPC 注入端点重连**（2026-03-26）—— 用 Mach Service 守护进程作为持久 XPC 端点注册表，使宿主重启后能重新发现已注入的非沙盒 App。
  [设计](Plans/2026-03-26-injected-endpoint-reconnection-design.md) · [计划](Plans/2026-03-26-injected-endpoint-reconnection-plan.md)
- **Engine 图标**（2026-03-22）—— 按机型标识符显示设备图标，附加进程显示 App 图标，远程镜像 engine 单独区分。
  [设计](Plans/2026-03-22-engine-icons-design.md)
- **远程 Engine 镜像**（2026-03-21 / 03-22）—— macOS 客户端镜像远程主机经 Bonjour 发现的全部 RuntimeEngine，支持传递共享、环检测与按主机分组。
  [设计](Plans/2026-03-21-remote-engine-mirroring-design.md) · [计划](Plans/2026-03-22-remote-engine-mirroring-plan.md)
- **MCP 工具栏状态指示**（2026-03-09）—— 工具栏彩色图标显示 MCP server 的 disabled/stopped/running 状态，弹出框提供详情与控制。
  [计划](Plans/2026-03-09-mcp-toolbar-status.md)
- **Bonjour 可靠性**（2026-03-03）—— 提案 [0000](Evolutions/0000-bonjour-reliability.md) 的实现计划。
  [计划](Plans/2026-03-03-bonjour-reliability.md)
- **MCP 多客户端**（2026-03-02，未实施：仍是 stdio 的 MCP server 经 TCP 连 App 内的 bridge）—— 用应用内 Streamable HTTP server 取代单客户端 stdio 架构，支持多个 LLM 客户端并发连接。
  [设计](Plans/2026-03-02-mcp-multi-client-design.md) · [计划](Plans/2026-03-02-mcp-multi-client-plan.md)
- **导出向导增强**（2026-02-17）—— 基于 `NSTabViewController` 的多步向导，支持选择性导出与 ObjC/Swift 分别配置格式。
  [设计](Plans/2026-02-17-export-wizard-enhancement-design.md) · [计划](Plans/2026-02-17-export-wizard-enhancement-plan.md)
- **Interface 导出 API**（2026-02-16）—— 在 `RuntimeViewerCore` 中提供统一的 ObjC/Swift 接口导出 API，经 `AsyncStream` 报告进度。
  [设计](Plans/2026-02-16-interface-export-design.md)

## 已解决的疑难问题（ResolvedIssues）

按时间倒序。

- [swift-asn1 1.8 起，关掉新的 package PIF builder 就编不过](ResolvedIssues/2026-12-26-swift-asn1-1-8-breaks-xcode-build.md)（2026-12-26）—— 它的清单要求把一类警告当错误，旧 builder 把它和 `-suppress-warnings` 一起传给编译器，两者冲突。开源 workspace 不锁版本，先在 CI 上失败；`RuntimeViewerMCP/Package.swift` 把它限制在 1.8.0 以下，官方版更新依赖时也不会升上去。
- [Debug 版后台索引第一批结束即崩溃：两份向后部署 thunk 合并后，代码与上下文大小对不上](ResolvedIssues/2026-12-09-debug-back-deployment-thunk-context-overflow.md)（2026-12-09）—— Debug 下三方包按 `-O`、RuntimeViewerCore 按 `-Onone` 编，部署目标都低于 Swift 6.0 运行时，两边各生成一份 `withTaskGroup` 的向后部署 thunk；链接器把代码和异步函数指针分开合并，`-Onone` 的代码配上 `-O` 记的 0x20 上下文，thunk 越界改坏任务内存分配器的下一块，批次结束时报 `freed pointer was not the last allocation`。改为 Debug 下我们的 target 构建为 macOS 15.0、iOS 18.0、tvOS 18.0、visionOS 2.0，`check --build` 扫描我们的目标文件
- [Xcode 26 样式下窗口一窄，标题被压成省略号：空间不够时只有标题让位](ResolvedIssues/2026-12-08-toolbar-title-squeezed-to-an-ellipsis.md)（2026-12-08）—— 标题的最小宽度只有一个省略号，AppKit 又只按最小宽度决定溢出、先给胶囊 40 % 再定位置，于是缩的永远是标题。改为 Xcode 26 与 Classic 的标题保住全文（`TitleToolbarItem.prefersWholeText`）：胶囊先缩到 160 pt 并让开，再由右侧按钮进 `»`；全文比按钮全部收走后的空间还宽时，标题回答 AppKit 的私有 `compressedMinSize` 留在工具栏上截断（15.5、26.6、27.2 读代码一致）。Classic 的来源弹出按钮设为高优先级，Generation Options 与 MCP 状态在 `»` 里也能弹出弹窗。Xcode 27 样式照旧让选择器固定在正中。
- [macOS 15 上工具栏胶囊停在最小宽度，来源名被截成「My M」：背景按钮的 hugging 压过了工具栏的测量拉力](ResolvedIssues/2026-12-07-activity-capsule-held-at-minimum-before-macos26.md)（2026-12-07）—— macOS 26 之前胶囊背后的 textured 按钮用约束贴满胶囊，默认横向 hugging 250 高于工具栏测最大宽度时的拉力 200，胶囊量出的最大宽度就是最小的 160 pt，40 % 落不下去；15.5 的居中排版函数反汇编后与 27.x 一致，排除了标题吃空间。按钮 hugging 降到 1，`ToolbarCenteredItemTests` 在任何系统上把两种样式都摆一遍，修复前 160 对 560 pt。
- [macOS 15 上 Mac Catalyst 服务一索引 UIKitCore 就崩：macOS 代码在 Catalyst 进程里的 `#available` 判断不可靠](ResolvedIssues/2026-12-06-catalyst-service-macos15-availability-misfire.md)（2026-12-06）—— 服务插件按 macOS 编译、跑在 Catalyst 进程里，swift-demangling 的 `#available(macOS 26)` 在 macOS 15 上误判为成立，调用了运行时没有的 `String.utf8Span`，跳到地址 0；改为按符号是否存在在插件加载时选旧路径。
- [换了 SourceEditor 的 pin，构建照样成功，App 一启动就找不到符号](ResolvedIssues/2026-12-06-source-editor-pin-move-built-against-old-release.md)（2026-12-06）—— bridge 的 Copy SourceEditor Frameworks to Products 阶段排在编译之后，而产物目录在框架搜索路径里排在下载目录前面，换 pin 后的第一次构建对着上一次留下的旧版编译、链接，成功之后才把新版放进去，启动时缺符号。拷贝阶段挪到编译之前（原生工程与 Tuist 描述）。发布包里早于上次构建的文件时间起初也被怀疑，对照实验表明阶段挪前之后它不影响结果，没有改。
- [每次生成 Tuist workspace，Xcode 都问「Use Version on Disk / Keep Xcode Version」](ResolvedIssues/2026-12-03-tuist-workspace-reload-prompt-on-every-generation.md)（2026-12-03）—— 脚本每次生成后都把 `contents.xcworkspacedata` 重排成原生 workspace 的样子，磁盘上那份永远不是 Tuist 会写的，Tuist 就每次先写回自己的版本、脚本再写回重排版，没改动也写两遍；而 Xcode 对打开着的 workspace（IDEKit 的 `responseToExternalChangesToBackingFileForContainer:fileWasRemoved:`），文件一被外部改写就弹框，不比较内容。Tuist 改为生成到隐藏的 `RuntimeViewer-Tuist-Generated.xcworkspace`，脚本据它组装打开的那个，内容相同的文件不写。

- [同一台 Mac 上的几个 RuntimeViewer 互相识别、轮流重建对方的镜像](ResolvedIssues/2026-11-29-instances-on-one-mac-rebuild-each-others-mirrors.md)（2026-11-29）—— 正式版与 Debug 版的安装 ID 各存一份，彼此不是「自己」，互相镜像，列表里多出一组同名的 Mac。镜像注册表又按管理通道的设备级 host ID 记账，一个观察者连着两个同机实例时，两份清单写进同一格，谁推一次就删光、重建对方的镜像，几个实例轮流全量拉取。注册表改按通道自己的 `source.identifier` 记账，浏览时跳过同一台 Mac 上的另一个 RuntimeViewer for Mac。
- [侧栏浮动分组标题下的细线横穿常显滚动条：滚动边缘的分隔线跟着顶部安全区横跨整个滚动视图](ResolvedIssues/2026-11-29-floating-header-separator-across-scroller.md)（2026-11-29）—— 滚动条常显时，浮动分组标题下那条 0.5 点细线越过列表、横穿竖滚动条。线是顶部 `NSScrollPocket` 的 `Separator` 图层，不是标题行画的：AppKit 自己把浮动分组行登记成顶部滚动边缘的容器，而顶部滚动边缘以整条顶部安全区为底子、横跨整个滚动视图。提案 0052 第一期让栏高变成列表的安全区之后才出现，与私有 pocket 调用无关（六种布局的对照探针）。UIFoundation 0.53.0 的 `scrollPocketSeparatorsStopAtScroller`（0.53.1 补上页面刚上屏时的时机）给这条线挂 mask、截掉压在滚动条中段的那段，`NavigatorScrollViewLayout` 打开它；栏的下沿与浮动滚动条旁的线保持整条。
- [macOS 26 上开不了新窗口、开文件后随机闪退：独立 scroll pocket 发了 macOS 27 才有的消息](ResolvedIssues/2026-11-22-macos-26-windows-fail-to-open.md)（2026-11-22）—— UIFoundation 0.50.0 的 `ScrollPocketView` 初始化时直接设 `NSScrollPocket.allowsSeparator`，它和 `backdropGroupName` 都是 macOS 27 才有的，3.0.0-beta.10 在 macOS 26 上每建一个窗口都抛 `unrecognized selector`。开文件时窗口在 Swift 任务里建，异常展开出 `swift_job_run`，主线程留下一份指向失效栈帧的执行器记录，之后的隔离检查随机 SIGSEGV。UIFoundation 0.50.1 先查 `responds(to:)`、头文件标成 macOS 27 起可用，RuntimeViewer 抬到 0.50.1；对发布包与两版 shared cache 的选择器扫描没找到别处。修复没在 macOS 26 上实测。

- [侧栏对象列表的选中过一会儿自己消失：后台索引每个批次结束都把列表整个换新](ResolvedIssues/2026-11-22-sidebar-selection-cleared-by-indexing-reloads.md)（2026-11-22）—— 每个批次结束 engine 都重载数据，对象列表给每一行新建 cell ViewModel，分节适配器整表 `reloadData()`，`NSOutlineView` 认不出按指针判等的新 cell，选中被清空（实测 `selectedRow` 为 -1）；`selectCell` 只在换对象时跟随，不会选回去。重载改为按 `StableID` 沿用已列出的 cell，列表没变就不发布，已在屏幕上的列表不再切到加载页；侧栏打开 `preservesSelectedItemAcrossReloads`。不是焦点问题：失焦是变灰，这次是选中没了。`SidebarSelectionAcrossEngineReloadTests` 两条修复前红、修复后绿。

- [image 还在索引，书签页和起始页的条目就能点开](ResolvedIssues/2026-11-22-bookmarks-and-start-page-open-objects-while-indexing.md)（2026-11-22）—— 侧栏对象列表在显示索引进度时，同一个 image 的书签页和起始页的 Recent Objects 已列出条目、能双击打开：两处都从本地存储读，不经过引擎，也不知道列表加载到了哪一步。对象列表改为把自己的阶段报给 `DocumentState.sidebarImageListLoad`（`.switchImage` 先置为等待，只听最后一个列表），书签页在列表加载完之前显示同一块进度页并转发列表的进度，起始页等待时整页只显示同款进度视图（`Placeholder.waitingForImageList`，与读文件时的转圈同一写法），经共用的 loading 时序。`SidebarImageListLoadWaitTests` 两条修复前红、修复后绿。

- [Mac Catalyst 类的 Hierarchy 把父类 `NSObject` 显示成 AppKit 里的 `NSObject` 协议](ResolvedIssues/2026-11-20-borrowed-superclass-resolved-as-protocol.md)（2026-11-20）—— 0081 之后借用方不索引借来的系统镜像，父类只剩名字，交给归属 engine 按名字解析；归属 engine 取第一棵名字对得上的树，不分类和协议，没索引 libobjc 时只对得上别的镜像带的协议副本。关系节点加了可选的 `typeKind`，跨 engine 按名字和种类解析；父类链在归属 engine 没索引定义镜像时按需索引。Find 的 Ancestor Types 同样修好。
- [不带版本号运行 UpdateSourceEditorScript.sh，把 pin 从 27.2.0-alpha.1 退回 26.6.6](ResolvedIssues/2026-11-12-update-source-editor-moved-the-pin-back.md)（2026-11-12）—— 脚本不带版本号时取 GitHub 的 Latest 发布，Latest 不含预发布版，于是从 27 线的预发布版退回 26.6 线；比钉的版本旧也照退。改为在钉的版本所在的线（主版本号相同）里取最新的发布、含预发布版，不带版本号时绝不往回退；`version_is_after` 改按语义化版本比较，正式版排在它的预发布版之后。

- [行内宏展开左上角的关闭按钮点了没反应：行号栏盖在它上面，SDK 27 下的普通按钮不接转来的点击](ResolvedIssues/2026-11-11-inline-expansion-dismiss-button-ignores-clicks.md)（2026-11-11）—— 主编辑器的行号栏浮在 gap 之上，hit-test 落在行号栏，点击只能靠 AppKit 转给按钮，而 macOS 27 SDK 下的普通 `NSButton` 由手势识别器跟踪、不接转来的点击；重建版复刻 26.6，按钮是普通 `NSButton`。Xcode 27.2 用覆写 `mouseDown(with:)` 的私有子类 `GapDismissButton` 修好，SourceEditor 在 `xcode-27` 线照搬并发 `27.2.0-alpha.1`，RuntimeViewer 抬 pin。回归测试断言按钮的类有自己的 `mouseDown:`：测试进程里投递的点击区分不了修复前后。

- [Reveal in Sidebar Navigator 把对象行留在钉住的分组标题或顶栏下面](ResolvedIssues/2026-11-11-revealed-row-under-pinned-section-header.md)（2026-11-11）—— 「行是否已在屏幕上」用整个 `visibleRect` 判断，把各栏所在的内容边距与浮动分节标题盖住的那一条也算作可见，于是不滚动；需要滚动时 UIFoundation 的居中又不认内容边距、截在文档顶边，前几行停在顶栏下。滚动到行的逻辑收进 `StatefulOutlineView.selectRowBringingIntoView(_:)`，按「没有被遮住的区域」判断与居中，交给 `NSClipView.constrainBoundsRect` 截断；侧栏对象页与过滤结束后的恢复选中共用。回归测试 `StatefulOutlineViewRevealTests` 修复前四处断言失败、修复后通过。

- [只开 My Mac 窗口，Mac Catalyst 服务也把它自己的 Always Index 建了一遍，多占约 420 MB](ResolvedIssues/2026-11-10-catalyst-indexed-its-own-rows-for-a-window-on-my-mac.md)（2026-11-10）—— 0081 之后 My Mac 文档以借用者身份持有 Catalyst engine 的后台工作，工作里的索引协调器构造时就起了 reload 泵与设置观察，这两条路派发 Always Index 与主程序批次时不查 `hasStarted`，Catalyst engine 一重载就按自己的平台建了 iOSSupport 版 SwiftUI 与 UIKitCore 的索引、语料与交叉引用。检查下沉到两个派发入口；5 条回归测试修复前红、修复后绿。
- [排除「未导出」之后，侧栏仍列出带 Private 标签的类型：没有本地符号的镜像里，扩展中的类型判不出导出与否](ResolvedIssues/2026-11-10-private-types-kept-after-excluding-not-exported.md)（2026-11-10）—— macOS 27.2 dyld shared cache 里的 AppKit 只留导出、导入与 `_symbolic` 符号，写在 ObjC 类扩展里的未导出类型落到 MachOSwiftSection 重拼符号名那一步，又因名字带扩展上下文被放弃，约 45 个没有结论（33 个带 Private 标签）；私有 Swift `@objc` 协议则从不判定。MachOSwiftSection 提案 0091 只在带约束的扩展上放弃，私有与局部声明判不了时判为未导出，私有 `@objc` 协议判为未导出；本仓库的 `@objc` 协议条目读这个结论，自己打印的类别 conformance 照同一规则过滤。
- [文件服务读 Dock.app 时崩溃：每读一个镜像就把 dyld cache 的文件再映射一次，描述符用光](ResolvedIssues/2026-11-05-file-service-ran-out-of-file-descriptors.md)（2026-11-05）—— 服务停在 MachOSwiftSection `DyldCache+.swift:50` 的 `try!`，`EMFILE`。停住时开着 2,560 个描述符（launchd 给的 256 加 CoreFoundation 碰到 `CFSocket` 时自动加的 2,304），2,548 个只指向 85 个 cache 文件：读取层的映射挂在每个 `MachOFile` / `DyldCache` 实例上，MachOKit 每个镜像都新建实例。DockHelper 有个字段是 Swift 声明的 `@objc` 协议，静态布局先把五百多个依赖镜像索引一遍才查 ObjC 协议记录，放大了它。MachOSwiftSection 改为按 MachOKit 的文件身份共享映射、`fileIO` 抛错、协议的两张表一起查；本仓库配对本机 cache 改用进程共享的 `FullDyldCache.cachedHost`，服务读文件前把描述符上限抬到 `min(OPEN_MAX, rlim_max)`。复现要连硬上限一起压，否则 CoreFoundation 会把软上限抬上去。两边共 6 条回归测试，修复前红、修复后绿。
- [标题一长，工具栏正中的选择器被挤到右边：居中项要等前面的项分完剩余宽度才定位置](ResolvedIssues/2026-11-05-long-toolbar-title-pushed-the-centered-item-aside.md)（2026-11-05）—— NSToolbar 给带居中项的分区排版时，把剩余宽度在居中项前面那组、居中项、后面那组之间平分，各组长到自己的最大宽度，然后才定居中项的位置，前面那组长过了它的起点就把它往后推（`_centerRectGivenItems:…`，27.0 与 27.2 相同）。标题的最大宽度是文字宽度，长标题把空间全部拿走，Xcode 27 样式的来源选择器中点从 700 移到 957.5 pt，Xcode 26 样式的胶囊同样右移。视图测出 10000 点以上最大宽度的项在这一步按最小宽度计，于是 `TitleToolbarItem` 的视图改为不设上限的外层视图，标题容器与四项尺寸设置放在里面，空白处的点击穿到工具栏。居中的基准是侧栏与检查器两条 divider 的中点。先前两份笔记把摆放归给只有 Touch Bar 才走的 `_principleRectGivenItems:…`，已一并更正。`ToolbarCenteredItemTests` 修复前红、修复后绿，另有两个变异检验；规则写进 `AGENTS.md`。

- [工具栏进度环的轨道发黑：取到了给 vibrancy 叠加准备的颜色，叠加却没能穿过它的容器层](ResolvedIssues/2026-11-04-toolbar-progress-ring-track-drawn-dark.md)（2026-11-04）—— 工具栏给视图 vibrant 外观，系统的 fill 与 label 颜色在这里是要用 plus-lighter / plus-darker 叠到背景上的不透明灰。Xcode 27 标题区的轨道是 SwiftUI 在材质上画的 `.fill.secondary`，即 vibrant 色加叠加（深色背景 +20/255、浅色 −25/255）；我们先是直接画，加上 plus-lighter 后又因为轨道装在一个普通 `CALayer` 里——普通 layer 默认把子层的叠加关在自己里面（`allowsGroupBlending`），视图自己的 layer 则被 AppKit 放行——深色下仍是 (20,20,20) 的黑圈。轨道改为直接挂在视图自己的 layer 下。Xcode 26 的 `DVTProgressRing` 按没有 vibrancy 的 App 外观取色，我们的胶囊环按 vibrant 取，同样偏深，一并照改。回归测试用 `CARenderer` 渲染真实的层树、以 SwiftUI 的渲染为准，修复前全红；第一轮只按公式算、没渲染层树，所以没拦住。规则写进 `AGENTS.md`。
- [连接收到的每条消息都留在内存里，直到连接释放](ResolvedIssues/2026-10-28-message-channel-kept-every-received-message.md)（2026-10-28）—— issue #128。`RuntimeMessageChannel` 除了把消息交给 dispatch 流，还 yield 进一条自 `2a0573b7` 起没人读的流；它是无界缓冲的 `AsyncThrowingStream` 套在 Asynchrone 的 `shared()` 里，没有迭代器就不从上游拉，Bonjour、本地 socket、直连 TCP 连接收到的每条消息都留到连接释放，`main` 同样。活动监视器看不出来：Foundation 用 `vm_copy` 复制大块消息，没人碰的页不记进 footprint，所以回归测试量的是 malloc 的在用字节数（修复前 +256 MB，修复后 32 字节）。删掉这条流和整个 Asynchrone 依赖，六份锁文件只删它那一条 pin。
- [启动后侧栏分隔线拖不动：镜像目录页的分隔线被当成竖线，把侧栏钉在最小宽度](ResolvedIssues/2026-10-20-sidebar-divider-locked-by-a-separator.md)（2026-10-20）—— 窗口恢复时 AppKitPlus 导航栏推入根页面的导航项，调了 `layoutSubtreeIfNeeded`，窗口在分栏还没给侧栏宽度时先跑了一轮约束更新；镜像目录页底部那条左右钉满、高 1 的 `NSBox` 分隔线这时 bounds 为 0，AppKit 按引擎里的宽 0、高 1 把它判成竖线，装上 `width == 1`、抱紧 750 的固有尺寸约束，之后再没失效，拖动分隔线压不过它，侧栏停在最小 300；切一次 tab 让页面出入窗口才重建。不是 `NavigatorScrollViewLayout`，也不是隐藏造成的。新增不报告固有宽度的 `HorizontalSeparatorView`（RuntimeViewerUI），macOS 26 起各页面不再加分隔线；`HorizontalSeparatorViewTests` 有前提校验与变异检验，规则写进 `AGENTS.md`。
- [第一次显示类型引用仍要等：服务进程加载了一个共享缓存外的镜像，准备好的引用表全被作废](ResolvedIssues/2026-10-19-prepared-cross-references-dropped-when-an-image-loads.md)（2026-10-19）—— 交叉引用会话把「缓存外的镜像列表有任何变化」当作换代：换分析器，准备好的引用表、名字、扫描结果全部作废。服务进程在常驻镜像准备完之后，生成 Swift 接口时某个元数据访问器触发 FrontBoardServices 的 `+initialize`，ObjC 运行时随之加载 `libobjc-trampolines.dylib`（缓存外），每次启动都会发生；App 以为表还在、不再请求，第一次查询只能当场重建（Debug 下 AppKit 约 6 秒）。lldb 挂在用户的 Debug 包上看到了完整的时间线。改为只加载不换代；查询要用到新镜像时才换分析器，并带着准备好的表，名字在后台重读；分析器认识的镜像被卸载才重来。四个回归测试，三个修复前红。
- [交叉引用查询又慢又占满 CPU：查一个 AppKit 内部结构体的引用，本地运行时服务 2690% 跑了几分钟](ResolvedIssues/2026-10-17-cross-reference-queries-slow-and-cpu-bound.md)（2026-10-17）—— 四处叠加：库对 Swift 类型的预筛只看链接关系，内部类型也扫所有链接其定义镜像的镜像（修复前 231 秒，修复后 6.8 秒，Debug）；Inspector 的 References 标签不在屏幕上也查、查全部镜像；Find 与 Inspector 同时查同一主题各扫一遍；Debug 构建里扫描器没有优化。前三条已修（没导出任何符号的类型只扫定义它的镜像、Inspector 只在可见时查对象所在的镜像、会话共享进行中的扫描），第四条不修；另修了展开行时同步发布引起的 Rx 重入警告。第二轮（2026-10-18）：查询按整个缓存扫、扫描占住服务进程的协作线程池，改为只扫已索引的镜像，扫描移到 utility 队列，同时扫几个由设置 Max Concurrent Scans 决定（默认 4）
- [同一个 Engine 再开一个文档：Report 里冒出一排 0 images，关掉或切走它还会取消前一个窗口的索引](ResolvedIssues/2026-10-16-second-document-disturbs-shared-indexing.md)（2026-10-16）—— 同一个 Engine 上的文档共用一个索引管理器，同一根镜像合并成一个批次，每个文档都看得到所有批次，可文档的打开、关闭、切走都把这些批次当成自己的：新文档把每条 Always Index 重新派发，已索引的镜像照样开出 0 个镜像的批次、每个都 reload 整个 Engine，派发途中的 reload 又起重叠的派发（5 条变成 10 个空批次）；关掉第二个窗口，取消了合并给它的第一个窗口的批次；切走则取消旧 Engine 上的全部批次。改为后台索引与语料协调器每个 Engine 一份、由这个 Engine 上的文档共用（提案 [0055](Evolutions/0055-engine-scoped-background-work.md)「后台工作按 Engine 共享」）：派发按 Engine 只做一次，文档离开时 Engine 上还有别的文档就什么都不取消，最后一个离开才停掉并清空，同一 Engine 的窗口显示同一份 Report；没事可做的根镜像也不再开批次。`ReportSharedByEngineTests` 与 `RuntimeBackgroundIndexingSharedEngineTests` 修复前红、修复后绿，约定写进 `AGENTS.md`。
- [侧栏推进来的页面，列表顶在分段控件栏底下](ResolvedIssues/2026-10-15-sidebar-list-starts-under-the-tab-switcher-bar.md)（2026-10-15）—— `TabViewController` 在 `viewDidLayout` 里读分段控件栏的 frame，把栏高写进 tab view 的 safe area；可 AppKit 调 `viewDidLayout` 时只排好了根视图的直接子视图，栏是孙子，读到的还是上一轮的 frame，第一轮是 0。推进来的页面在最终尺寸上只排一次版，列表就从工具栏 52 + 8 开始，而不是 88，拖一下侧栏才恢复。新增 `FloatingBarSafeAreaLayout`（RuntimeViewerUI）跟随栏的 frame 变化写入，栏的 frame 在父视图排版时就同步通知、早于页面排版；`TabSwitcherBarSafeAreaTests` 修复前三个全红、修复后全绿，规则写进 `AGENTS.md`。
- [从 Xcode 调试运行时看不到「My Mac (Mac Catalyst)」](ResolvedIssues/2026-10-14-xcode-view-debugger-stops-catalyst-service.md)（2026-10-14）—— Xcode 调试 App 时会附加到内嵌的 XPC service，并把 App 的注入原样给它，其中 macOS 版视图调试库在 Mac Catalyst 进程里缺 `ABPeoplePickerView`，dyld 在 `main` 之前中止 service，调试器又扣着进程，App 既看不到引擎也收不到报错。逆向 DebuggerFoundation 确认 Xcode 按会话二进制的平台选库、service 沿用 App 的结论，没有按 service 的设置；Xcode 的 user default `DBGViewDebuggerInsertDylibOnDemand` 让视图调试库改为按需载入，写进了 `README.md` 与 `AGENTS.md`。
- [一启动就崩：`helperServiceManager` 在主线程以外第一次被取](ResolvedIssues/2026-10-14-helper-service-manager-resolved-off-main-actor.md)（2026-10-14）—— 这个键的 live value 在 `MainActor.assumeIsolated` 里构造，只能在主线程第一次解析；`RuntimeInjectClient` 与 `RuntimeHelperClient` 却用存储属性 `@Dependency` 持有它、在线程池上的非隔离 async 方法里读。原先靠 `RuntimeEngineManager.init` 顺带在主线程先解析一次才没崩，0051 让走内嵌 Catalyst service 的 App 不再做那一步，启动时的「重连已注入进程」就崩了。两个客户端改用 `@MainActor` 计算属性取依赖，退出测试复现了 `SIGTRAP` 并锁住修复；横向查过全部 21 个同类键，没有第三处，规则写进 `AGENTS.md`。
- [切到别的 App 后，后台索引与语料构建慢了四到十倍](ResolvedIssues/2026-10-13-background-work-throttled-by-app-nap.md)（2026-10-13）—— 本地引擎的 XPC 服务是 launchd 的 adaptive job，没被提升时就在 Darwin 后台档（优先级 4、只用效率核）；它的提升来自 App 挂着未回复的请求，而 App 进了 App Nap 就不再给出 importance。用户切走约 30 秒后，SwiftUI 的语料从 18 秒变成 187 秒。文档有后台工作时（`DocumentState.reportActivity`），App 改为持有一个 user-initiated 的 process activity，不进 App Nap；工作结束即放掉。导出、MCP 桥、CLI host 同样会受影响，尚未处理。
- [标题一长，工具栏右侧的按钮全进了溢出菜单](ResolvedIssues/2026-10-02-long-toolbar-title-pushed-items-into-overflow.md)（2026-10-02）—— NSToolbar 在独立的布局引擎里以优先级 200 把 item 的 view 压到 0 宽来测最小宽度，再只按最小宽度决定谁进溢出菜单；标题 label 的抗压缩是 250，整段文字就成了最小宽度。只把抗压缩降到 200 以下还不够：测出的宽度恰好为 0 时工具栏退回用 view 的 frame，标题被定成 0 宽；纵向 stack 的 hugging 又把较宽的 label 压到较窄的那么宽。`TitleToolbarItem` 挪进 `RuntimeViewerUI`，加齐四项尺寸设置，回归测试逐项去掉都会失败；15.8.1、26.6、27.0 行为一致。
- [Find 搜不到任何结果：后台索引的事件被两个读者瓜分](ResolvedIssues/2026-09-29-find-corpus-never-built-indexing-events-split.md)（2026-09-29）—— `RuntimeBackgroundIndexingManager.events` 把同一条 `AsyncStream` 交给每个调用者，而 `AsyncStream` 的每个元素只交给一个读者。Find 的语料库协调器成了每个文档的第二个读者，和索引协调器轮流瓜分事件：它一个「任务完成」都没拿到，一次建库都没请求，搜索恒为 0 结果、已索引镜像全报「not yet searchable」；索引协调器则收不到「批次结束」，弹窗把完成的批次一直挂在 ACTIVE 下。`events` 改为每个订阅者一条流、广播给全部订阅者，新订阅者先收到进行中批次的快照；这也修好了 `main` 上多窗口共用 My Mac 引擎时互相瓜分事件的老问题。
- [App 图标里的头文件文字比原来暗淡](ResolvedIssues/2026-09-28-icon-code-listing-too-thin.md)（2026-09-28）—— 09-19 把位图前景拆成矢量图层时，生成脚本只按首行宽度匹配旧位图，选了 SF Mono Regular；等宽字体各字重一样宽，宽度选不出字重，按墨迹量比对应该是 Bold。代码层的深色填充又是灰蓝色而不是白色。两处都已改正；另记一个坑：矢量层删掉 dark 特化不等于保持原色，深色外观会把它染成背景的蓝色。

- [发版归档：包丢了 x86_64，归档又变成了通用归档](ResolvedIssues/2026-09-27-release-archive-packages-lost-x86-64.md)（2026-09-27）—— v3.0.0-beta.5 三次 CI 都挂在 Catalyst 插件的 `Unable to resolve module dependency` 上。当初以为是构建顺序竞态，实际上是 Xcode 27 新的 package PIF builder 把每个包的 macOS 架构写死成 `arm64 arm64e arm64e.x1`，x86_64 没了；用不用新 builder 由各机器的 Xcode 默认值决定，所以开发机能过、runner 过不了。`ArchiveScript.sh` 改为显式关掉新 builder。之后又撞上内嵌 CLI 没设 `SKIP_INSTALL`、归档变成通用归档、Developer ID 导出失败；已补上设置，脚本也会在归档后立刻检查归档类型。
- [侧栏对象列表两行叠在一起](ResolvedIssues/2026-09-27-sidebar-rows-drawn-over-each-other.md)（2026-09-27）—— 按种类分组的 source list 行高不一致，AppKit 对没测量过的行按估算高度排布；列表跳到靠后位置后重载（每次筛选按键）或展开嵌套类型时，估算在中途被修正，已摆好的行不会挪回去，再一滚动新行就画在它们上面。`-[NSOutlineView setDelegate:]` 每次都会重新打开估算，RxCocoa 的 delegate 代理又会自己重设 delegate。`StatefulOutlineView` 在每次 delegate 变化后用 UIFoundation 的 `box.estimatesRowHeights` 关掉估算；15.5、26.6.2、27.0 行为一致。
- [侧栏按住拖动不再逐行选中](ResolvedIssues/2026-09-25-single-selection-drag-stopped-following-the-pointer.md)（2026-09-25）—— macOS 27 的表格把鼠标拖动交给手势识别器，处理函数只在允许多选时把选中扩展到指针下的行；单选的侧栏列表选中停在原处，列表却照样自动滚动。与编译 SDK、与焦点都无关。`StatefulOutlineView` 覆写 `mouseDown(with:)`，退回 macOS 26 的跟踪循环。
- [Relationships 面板丢掉了全部桥出的 Swift 子类](ResolvedIssues/2026-09-24-relationships-dropped-every-bridged-subclass.md)（2026-09-24）—— 用 ObjC 运行时名找 Swift 类时整棵 remangle，`_TtC…` 的 demangle 结果是完整的类型 mangling，remangle 出符号 `$s…CD`，而 Swift 侧的键是 `Type` 节点单独 mangle 的 `…C`，从未对上；原测试只查「不重复」没发现。改为只 remangle `Type` 节点，补回归测试；sidebar 的互相跳转共用这段。
- [侧栏点击后高亮变灰、右键菜单要点很多次](ResolvedIssues/2026-09-24-sidebar-focus-parked-on-a-navigation-container.md)（2026-09-24）—— AppKitPlus 导航控制器在转场结束时把第一响应者交给页面的普通容器视图。第一响应者是表格的祖先容器时，右键点行内文字打不开表格菜单；macOS 27 起表格的鼠标点击改由手势识别器处理、只为 Sidecar 触摸取焦，左键点行也就不再把焦点交给表格（选中画成灰色）。后一半与编译 SDK 无关，macOS 26 上被表格自己的 `mouseDown:` 掩盖。侧栏页面改为把焦点交给列表，AppKitPlus 提案 0041 改默认值。

- [侧栏转场背景在 macOS 27 上永远差一点](ResolvedIssues/2026-09-18-sidebar-transition-backdrop-glass-replica.md)（2026-09-18）—— 26 起 split view 给 sidebar 塞了 `NSGlassEffectView`，任何颜色或材质都对不上，27 又改了玻璃样式，转场时原本的 `windowBackgroundColor` 变成明显一块深色。页面不再常驻背景，改由 `NavigationTransitionBackdropController` 在 push / pop 期间给两页各插一块复刻同组玻璃的 `GlassEffectReplicaView`，转场结束即卸载。2026-12-03 起整套删除，改由 AppKitPlus 0.26.0 的 `coveredPageClipping` 裁掉被盖住的页，露出的就是玻璃本身。
- [批量导出：镜像在索引时行一直显示 Queued](ResolvedIssues/2026-09-18-batch-export-row-stays-queued-while-indexing.md)（2026-09-18）—— `loadImage` 顺手把镜像的两个 section 建完才返回，而行到它返回之后才离开 Queued，PhotosUICore 那种体量的索引就整段隐形。引擎新增带进度的 `loadImage`，行先标 running 再加载并显示索引阶段；附 macOS 26 `NSProgressIndicator` 值动画关不掉的反编译证据，进度条改为每次绑定新建实例。
- [Debug-arm64e 装不上 helper daemon](ResolvedIssues/2026-09-18-arm64e-variant-selected-after-window-restoration.md)（2026-09-18）—— `runtimeViewerIsARM64EVariant` 翻在 `applicationDidFinishLaunching`，而窗口恢复跑在它之前，恢复出来的文档窗口一路把 `HelperServiceManager` 建了出来，installer 存下非 arm64e 的 plist 名；查状态是现算的所以一直显示正常，只有点 Install 才炸。标志移到 `main()` 最前面，并新增「名字发出去之后才翻」的断言。
- [Xcode 27 下编辑器静默退回 NSTextView](ResolvedIssues/2026-09-16-xcode27-shared-frameworks-install-name.md)（2026-09-16）—— 27 把私有框架的安装名改成了 `@rpath/SharedFrameworks/…`，bridge bundle 记的还是旧串，dyld 认不出已经 `dlopen` 进来的那份，bundle 加载失败即回落。改为 `-undefined dynamic_lookup`，产物不再记录任何安装名；同一个 bundle 在 26.5 / 26.6 / 27.0 上实测全通。
- [minimap 悬停只有选中框、没有名字浮层](ResolvedIssues/2026-09-16-minimap-hover-label-needs-icon-provider.md)（2026-09-16）—— `MinimapView.showExpandedLandmarks` 没有 icon provider 就一层浮层都不建，而选中框由更早一步画出、不受影响；bridge 无条件把自己注册为 provider，图标复用 sidebar 的 `RuntimeObjectIcon`。附八条已排除的假设。
- [属性 getter 的地址取成了同名类方法的地址](ResolvedIssues/2026-09-13-objc-property-accessor-address-collision.md)（2026-09-13）—— 访问器查表把实例方法与类方法混在一张表里，`-[NSObject description]` 被 `+[NSObject description]` 覆盖；同一属性的 interface 文本却是对的，因为上游 MachOObjCSection 分两张表。本仓库那份副本从写下起就错了。
- [切到 Mac Catalyst 引擎永远 loading](ResolvedIssues/2026-09-09-catalyst-helper-wrong-daemon.md)（2026-09-09）—— helper 与 App 各自连到不同的 helper daemon（Release helper 被嵌进 Debug-arm64e App、helper 从未翻 arm64e 标志、daemon 重装清空登记表），两端又都不报错；App 侧改为握手确认后才展示，daemon 装好即自动重拉，构建时校验 helper 变体。
- [Sidebar 过滤的大小写开关，意思和图标反着](ResolvedIssues/2026-08-31-sidebar-match-case-toggle-polarity.md)（2026-08-31）—— 按钮叫 "Case Insensitive" 且默认高亮，于是取消高亮反而让搜索更严格；改成通用的 Match Case 极性。
- [`--update-packages` 从来没更新过 `from:` 依赖](ResolvedIssues/2026-08-31-spm-from-dependencies-never-update.md)（2026-08-31）—— 删了 `Package.resolved`，但 `SourcePackages/workspace-state.json` 把旧版本喂了回来。
- [折叠一段代码后切换类，SourceEditor 布局时崩溃](ResolvedIssues/2026-08-31-source-editor-stale-folds-crash.md)（2026-08-31）—— 折叠区属于 view 而非 data source，换 data source 不清空它，旧折叠区遇上更短的新行即触发 `Range` 前置条件。
- [Catalyst 条目变成 RuntimeViewerCatalystHelper](ResolvedIssues/2026-08-29-catalyst-helper-injected-registry-hijack.md)（2026-08-29）—— helper 无差别登记进「已注入 App」名册，同一次启动内被重连扫描当成注入目标、直连顶掉正牌引擎；不需要任何残留进程。
- [幽灵设备：本机广播被当成陌生设备出现在引擎菜单](ResolvedIssues/2026-08-29-bonjour-ghost-device-self-discovery.md)（2026-08-29）—— TXT record 未到的浏览结果让自我过滤、分组、循环检测三道闸同时塌回服务名；双端修复并带 mutation-check 测试。
- [注入 iOS Simulator 进程：宿主的地址不能喂给目标](ResolvedIssues/2026-08-23-simulator-injection-host-address-fallacy.md)（2026-08-23）—— 打崩三个 SpringBoard 的根因、它的三个变体，以及三个会把排查带偏的诊断陷阱。
- [ObjC 父类名被染成"声明"色](ResolvedIssues/2026-08-19-objc-superclass-colored-as-declaration.md)（2026-08-19）—— SourceEditor 在征询我们的 nodeTypeAdjuster 之前就自行判定，父类与被声明的类共用同一种节点。
- [「剥离合成方法」从来没剥掉过 setter](ResolvedIssues/2026-08-15-synthesized-setter-selector-strip.md)（2026-08-15）—— 收集的是 `setFoo`，匹配的是 `setFoo:`。
- [库校验拦住 dlopen 注入](ResolvedIssues/2026-08-06-library-validation-blocks-dlopen-injection.md)（2026-08-06）—— Music 一类 Apple App 附加不上的原因。
- [从 Inspector 跳转时 sidebar 选中高亮闪烁](ResolvedIssues/2026-08-05-sidebar-selection-highlight-flicker.md)（2026-08-05）
- [协议归属过滤导致整个 image 的 ObjC 协议全部消失](ResolvedIssues/2026-08-05-objc-protocol-ownership-filter.md)（2026-08-05）
- [切换 RuntimeObject 时 Inspector 闪烁](ResolvedIssues/2026-08-05-inspector-runtime-object-switch-flicker.md)（2026-08-05）
- [Strict-seatbelt payload runtime handoff 抽离到 MachInjector loader](ResolvedIssues/2026-07-18-strict-seatbelt-payload-runtime-handoff.md)（2026-07-18）
- [mach_vm_remap POC 实证纪要（M1–M3）](ResolvedIssues/2026-07-17-mach-vm-remap-poc-milestones.md)（2026-07-17）
- [sharingd 代码注入调查纪要](ResolvedIssues/2026-07-16-sharingd-sandbox-injection-investigation.md)（2026-07-16）
- [注入 seatbelt 守护进程后 XPC 回连被沙盒拒绝](ResolvedIssues/2026-07-14-seatbelt-daemon-injection-socket-fallback.md)（2026-07-14）—— 回退到 socket 的经过。
- [注入连接被拒后 engine 残留、无 UI 提示](ResolvedIssues/2026-07-14-attached-engine-handshake-confirmation.md)（2026-07-14）
- [注入场景下目标进程主二进制解析错误](ResolvedIssues/2026-05-24-injected-server-main-binary-resolution.md)（2026-05-24）

## 审查记录（Reviews）

全仓定期体检（不针对某次改动，按模块轮流深审）：见 [体检账本](Reviews/CodebaseAudits/README.md)，各轮报告由账本索引。

后台索引（提案 0002）的完整审查闭环，五轮：

- [第一轮](Reviews/2026-04-24-background-indexing-review.md)（2026-04-24）
- [第二轮](Reviews/2026-04-25-background-indexing-review.md)（2026-04-25）
- [第三轮](Reviews/2026-04-26-background-indexing-review.md)（2026-04-26）
- [UltraReview 发现](Reviews/2026-04-26-background-indexing-ultrareview.md)（2026-04-26）
- [实现审查（最终轮）](Reviews/2026-04-26-background-indexing-implementation-review.md)（2026-04-26）

全局搜索设计稿（后由提案 0029 实现）的审查：

- [设计审查](Reviews/2026-07-27-global-search-design-review.md)（2026-07-27）

DocumentState 瘦身（提案 [0058](Evolutions/0058-runtime-engine-session.md)，Engine 与共享后台工作合成 `RuntimeEngineSession`）的审查（实现的代码审查见 [KnownIssues](KnownIssues/2026-10-21-pr125-review-findings.md)）：

- [提案审查](Reviews/2026-10-20-draft-runtime-engine-session-review.md)（2026-10-20）—— 四位审查者分别侧重时序、消费者迁移、Engine 级改动、验收与依据，合并后 1 个 🔴、12 个 🟡
- [第二轮](Reviews/2026-10-20-draft-runtime-engine-session-review-round-2.md)（2026-10-21）—— 第一轮 22 条中 18 条闭环；事件表经逐行核对成立，问题集中在落地步骤的边界（2 个 🔴、6 个 🟡），另提出一个「两个独立值」的替代设计，已定为不采用（理由见提案决策日志）

派生数据（提案 [0061](Evolutions/0061-derived-data.md)，按系统版本把 Find 语料存盘）的审查：

- [对抗审查](Reviews/2026-10-21-draft-derived-data-review.md)（2026-10-21）—— 四位审查者分别侧重缓存键与失效、架构集成、性能论断与证据、范围与验收，合并后 4 个 🔴、12 个 🟡；最重的是：手动打开的镜像没有恢复路径、读回校验有漏项会让 service 崩溃循环、提案引用的命令行实测有归因错误（两处「重复劳动」不成立，且 App 不走那条代码路径）、标题承诺的「不重建」第一期并未做到；提案已按全部意见修订
- [第二轮](Reviews/2026-10-21-draft-derived-data-review-round-2.md)（2026-10-21）—— 同样四位审查者，针对第一次修订稿：第一轮 16 条 🔴🟡 中 7 条闭环、8 条部分闭环、1 条未闭环；合并后 1 个 🔴、17 个 🟡。最重的是 Transformer 摘要的排序键编码对 C 类型替换表无效（键是枚举，被编成无键数组）；其余集中在读取如何并入构建模型、提前读取范围、读取标记、清理归属与成功标准；已全部修进提案
- [实现的代码审查](KnownIssues/2026-10-26-pr126-review-findings.md)（2026-10-26）—— PR #126 的 `/code-review xhigh` 15 条，加 Codex 自动审查 1 条、复核中找到的同类 1 条，逐条按四问核实：没有会崩溃的问题；11 条在分支上修掉（最重的是「搜得到、没建索引」的镜像在 Find Type References 与 Inspector References 页签里漏结果，以及内容区可能一直空白），6 条不修或误报，理由留档

## 任务纪要（TaskReports）

按时间倒序。记录一次具体任务是怎么落地的——与提案（决策）和已解决问题（根因）互补。

- [PR #106 代码审查与修复落地](TaskReports/2026-08-24-pr106-review-and-fixes.md)（2026-08-24 ~ 08-25）—— 注入 iOS Simulator 分支的审查、逐条裁决与修复过程。
- [PR #88 F9/F10/F11 落地复盘](TaskReports/2026-08-10-pr88-f9-f10-f11-landing-retrospective.md)（2026-08-10）
- [落地 PR #88 的 Open Quickly 性能修复](TaskReports/2026-08-10-land-the-pr-88-open-quickly-perf-fixes.md)（2026-08-10）

## 待办问题快照（KnownIssues）

见 [`KnownIssues/README.md`](KnownIssues/README.md)。逐条裁决过的审查发现快照，按 `<slice>.<N>` 编号以便被 commit 与后续审查引用；判为「不修」或「误报」的同样留档，下一轮审查据此跳过。

## 实验工程（Experiments）

仓库根目录 `Experiments/` 下的最小验证工程，连同复现命令与实测结果一起保留。

- [`CatalystXPCServiceProbe`](../Experiments/CatalystXPCServiceProbe/README.md)（2026-10-09）—— 两个问题：Mac Catalyst 版 XPC service 嵌在 macOS app 里能否被拉起、没有 `UIApplication` 时 UIKit 能否使用（都能，这是把 Catalyst helper 换成 XPC service 的前置验证，命令行工具那条路仍是硬冲突）；Catalyst 与模拟器产物能否作为 macOS app 的 target 依赖一起构建（能，主工程已采用）。
