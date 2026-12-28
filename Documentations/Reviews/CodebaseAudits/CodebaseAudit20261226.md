# 代码库体检 2026-12-26

- **分支与提交**: `next` @ `e42b915c`（工作树干净）
- **范围**:
  - 改动集：自上一轮 `d4c3b67f` 起 533 个提交、397 个源码文件、约 1.7 万新增行。主要内容是三种按需打开的系统缓存（DriverKit、内核、ExclaveKit）、C++ 对象、为搜索放掉索引、iOS 侧栏与标签条，以及把窗口外壳和通用控件移到 IDEKit 与 UIFoundation；
  - 整块深审，约 2.8 万行：
    - Core：`Sections/Swift/`、`Search/Corpus/`、`File/`、`LocalService/`、`FrameworkInstance/`、`RuntimeInterfaceExportMetadata.swift`；
    - `RuntimeViewerCrossReferences` 的 `Analysis/`；
    - `RuntimeViewerEngineManagement`、`RuntimeViewerSettings`、`RuntimeViewerMCP`、iOS App；
    - AppCore：`EditorArea/`、`Find/`、`BackgroundWork/`、`Sidebar/RuntimeObject/`、`Storage/`、`Document/`、`Engine/`；
    - 命令行：`Execution/`、`Host/`、`Protocol/`；
  - 全仓机械扫描
- **降级**:
  - 子 agent 预算（8 个）用在 6 个查找和 2 个复核上；补漏由主线程做，没有找到新的过门槛问题；
  - 结构类发现由主线程逐条核对，没有再派独立复核；
  - 全部结论来自读代码，没有构建或运行；
  - 有 `swiftlint` 但仓库没有配置，没跑。`jscpd` 这一轮已装，跑了
- **对照已裁决清单**:
  - 跳过 CF.12、CR.10、TH.9、TH.11、PR112.17 与体检自己的 CA.11、CA.28、CA.29、CA.31–CA.34、CA.39、CA.46；
  - 往轮未修的 CA.9、CA.10、CA.13、CA.15、CA.20–CA.27、CA.30、CA.45 不重报；
  - **一条旧裁决的理由已不成立**：PR100.1（候选表串接口）判「不可达」，理由之一是 `removeSection(for:)` 全仓没有调用方。这期加了调用方，见 CA.51

编号接着上一轮，从 `CA.47` 起。

## 总评

26 条严重 bug 候选经独立复核，17 条过门槛，全部 CONFIRMED；另外 9 条机制属实，但后果太轻或触发窗口太窄，列在「下一轮」。

数量比上一轮（6 条）多，主要因为这一轮第一次整块深审了 Swift 解析、引擎管理和 MCP 这几个大模块：**17 条里 14 条早已存在，只有 3 条（CA.49、CA.51、CA.56）是这期新引入的，都还没有随任何版本发布**。其中七条（含这三条）已经修复，见「修复与验证」。

最该先处理的：

- **CA.47**：App 的 MCP 服务不校验请求来自哪个网页，浏览器里打开的任意网页都可能读到窗口内容、调用全部工具。修法只有一行；
- **CA.48**：用户做出的泛型特化，在后台索引结束或重进镜像后从侧栏消失，是 2026-05 一次重构带来的回归，很容易碰到；
- **三条新引入的**：趁 3.1 还没发，先修掉。

其余集中在两处：MCP 与命令行给出错误或不完整的答案（CA.50、CA.53、CA.57），两台 Mac 之间的引擎镜像（CA.60、CA.61）。

结构上，三种系统缓存是照着抄了三遍加进来的，全仓有 27 个源码文件分别提到它们，`RuntimeEngineManager` 因此从 2,500 行涨到 3,039 行。

## 严重 bug

### CA.47 任意网页都能调用本机的 MCP 服务

- **位置**: `RuntimeViewerMCP/Sources/RuntimeViewerMCPBridge/MCPService.swift:117`
- **判定**: CONFIRMED
- **失败场景**: 创建 `HTTPSSETransport` 时只传了 `server`、`host`、`port`。锁定的 SwiftMCP 1.14.0：
  - `allowedOrigins` 默认 `nil`，注释写明「disables validation」；也没有令牌，`authorizationHandler` 默认一律放行；
  - 跨域预检一律通过，所有响应带 `Access-Control-Allow-Origin: *`。

  于是 App 开着、用户的浏览器打开一个恶意网页时，网页经旧协议 `GET /sse` 拿到会话地址，再 `POST /messages/<id>` 就能调全部工具：读窗口标题、已打开文件的路径与接口文本，还能用 `loadImage` 让本机服务加载磁盘上任意路径的动态库（会执行它的初始化代码，但文件得先在磁盘上）。
- **能复现吗**: 读代码与 SwiftMCP 源码确认，没有写攻击性的复现。MCP 默认开启；端口默认由系统分配，网页要扫端口，开了固定端口则默认是 9277。没有验证的是：较新的浏览器对网页访问本机地址可能另有限制，那会降低可达性，但不是 App 自己的防护。
- **新的还是旧的**: 引入于 `e0ecf054`（2026-03-09，refactor: migrate MCP integration from official SDK to SwiftMCP framework），自 v2.0.0 起的发布版本与 `main` 上都有。
- **值不值得修**: 修。把 `allowedOrigins` 设成空集即可：带 `Origin` 的请求一律 403，原生客户端不带 `Origin`，不受影响。
- **以前修过吗**: 没有，也没裁决过。CA.39 说的是 helper daemon，是另一个进程、另一种调用方，不覆盖这条。
- **同类实例**: 全仓只有这一个 HTTP 监听器。命令行 host 用 Unix 域 socket，浏览器碰不到。

### CA.48 用户做出的泛型特化会从侧栏和 Inspector 消失

- **位置**: `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/Swift/RuntimeSwiftSection.swift:296-328`（`allObjectsCache`）；表现在 `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Sidebar/RuntimeObject/SidebarRuntimeObjectViewModel.swift:730`
- **判定**: CONFIRMED
- **失败场景**: `allObjects()` 建好 `allObjectsCache` 后，全文件没有任何地方清它；`specialize(for:with:)`（`:1613`）只清接口缓存。引擎再列对象时，父类型仍是特化之前的那一份：
  - 特化之后，任意一批后台索引结束或加载别的镜像触发整表重载，旧对象盖回侧栏，特化行被删；
  - 退回镜像列表再进同一镜像，特化不在；
  - Inspector 的 Specialization 页读 `runtimeObject.children`，也显示没有。

  特化本身还在引擎里，已打开的标签页和历史仍能打开它。
- **能复现吗**: 读代码确认。Core 测试里特化一个类型后再调 `allObjects()`，断言结果含新的子项，就能变红。
- **新的还是旧的**: 引入于 `8f04704b`（2026-05-23，refactor(core): split RuntimeSwiftSection into focused extensions）。它之前的 `allObjects()` 每次现算，所以是那次重构带来的回归。自 v2.1.0 起的发布版本与 `main` 上都有。
- **值不值得修**: 修。用户能走到的主流程，结果看起来像是丢了。修法：`specialize` 成功后更新或清掉 `allObjectsCache`。
- **以前修过吗**: 没有，也没裁决过。它违反提案 0003：那里写明重载不清掉特化、特化作为最后的子项出现，只有关闭文档才丢。
- **同类实例**: CA.59（同一功能的另一处缺口）。

### CA.49 打不开 `.kext` 包

- **位置**: `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeDirectoryImageScanner.swift:125`
- **判定**: CONFIRMED
- **失败场景**: 列镜像时只收 `[.execute, .dylib, .bundle]` 三种文件类型，内核扩展的主程序是 `MH_KEXT_BUNDLE`，被滤掉。这期 `RuntimeFile.swift:231-245` 已经把 `.kext` 认作包并标成内核扩展，扫描器没跟着改：
  - 只装着内核扩展二进制的包（`/Library/Extensions` 下的第三方 kext）打开时报「The bundle … has no executable」；
  - 包里另有命令行工具的，能打开，但内核扩展本身不在列表里，也没有提示；
  - 打开装着 kext 的文件夹，同样漏列。

  直接打开包里的二进制文件是好的。
- **能复现吗**: 稳定复现。本机 `/Library/Extensions` 的两个 kext，`file` 都报 kext bundle。测试里合成一个 `.kext` 包即可变红。
- **新的还是旧的**: 上一轮以来新出现。`f8b544fa`（2026-12-21，feat(core): add RuntimeKernelCache…）开始支持 `.kext`，没改扫描器。未发布，`main` 上没有。
- **值不值得修**: 修，3.1 发布前。用户手册 `Opening-Files.md` 写明支持打开 `.kext`。修法：`loadableFileTypes` 加上 `.kextBundle`。
- **以前修过吗**: 没有。现有测试没拦住：合成用例打开的是裸二进制，不是包；用真机系统目录的那条，取到的是带诊断工具的 kext，所以能打开。
- **同类实例**: 无，按文件类型筛镜像的只有这一处。

### CA.50 MCP 不指定镜像时只搜当前选中的那个，却说搜了全部

- **位置**: `RuntimeViewerMCP/Sources/RuntimeViewerMCPBridge/MCPBridgeServer.swift:599-601`
- **判定**: CONFIRMED
- **失败场景**: 没给 `imagePath` 与 `imageName` 时，只要窗口侧栏开着某个镜像，就只返回那一个。工具描述写的是「omitting both searches all previously loaded images」（`:200`），找不到时的报错写「all loaded images」（`:255`、`:303`、`:361`、`:445`）。侧栏停在 AppKit 时查 `NSURLSession`，模型得到「所有已加载镜像里都没有」，并据此下错误结论。
- **能复现吗**: 读代码确认；`RuntimeViewerMCP` 的测试能给出选中镜像后直接调工具。
- **新的还是旧的**: 引入于 `bd0856fc`（2026-03-06，feat: add image_name parameter support to MCP tools），自 v2.0.0 起的发布版本与 `main` 上都有。
- **值不值得修**: 修。窗口开着某个镜像是常态，几乎每次不带镜像的调用都会碰到。两种修法：照描述搜全部已加载镜像；或者保留「先看选中的」，但没找到时接着搜其余镜像。
- **以前修过吗**: 没有，也没找到有意只搜选中镜像的理由。
- **同类实例**: 同一个 `resolveImagePaths` 供 `typeInterface`、`listTypes`、`searchTypes`、`memberAddresses`，以及交叉引用工具按类型名找对象时使用（`MCPBridgeServer+CrossReferences.swift:246`、`:250`），一处修好即全部修好。

### CA.51 为搜索放掉索引之后，别的镜像里的同名类型跳转失败

- **位置**: `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/Swift/RuntimeSwiftSectionFactory.swift:233-248`、`:260-275`
- **判定**: CONFIRMED
- **失败场景**: 跨镜像找 Swift 类型靠一张「标识 → 定义所在镜像」的候选表，先注册的占位，后注册的同名条目被跳过。`removeSection(for:)` 只删被移除镜像的条目，不从仍在的镜像补回来：
  1. 依赖镜像 B 先注册了某个类型（例如 C 导入类型 `__C.X`，每个用到它的镜像都自带一份描述符），镜像 A 的同名条目被跳过；
  2. 后台给 B 建完搜索语料，按默认设置放掉它的索引，这个标识从表里消失，而 A 仍有定义；
  3. 在第三个镜像的接口里点这个类型，显示找不到。结构体与枚举没有 Objective-C 一侧的退路；做泛型特化时，这个候选也报「没有索引」。

  从 A 自己的列表里打开不受影响。
- **能复现吗**: 读代码确认。工厂测试里按顺序注册两个镜像、移除前一个，再查表即可变红。
- **新的还是旧的**: 上一轮以来新出现。表来自 2026-05，当时 `removeSection` 没有调用方；`de12f766` 与 `ef81433b`（2026-12-08，为搜索准备镜像、放掉索引）给了它调用方。未发布，`main` 上没有。
- **值不值得修**: 修，3.1 发布前。Keep Indexes of Dependencies 默认关闭，所以这是默认路径。修法：移除之后让仍在的镜像重新登记被删掉的标识，或者每个标识记下全部定义镜像。
- **以前修过吗**: 没修过。它推翻了已裁决的 PR100.1（判候选表串接口「不可达」）的一条理由，修的时候一并重判那条：它自己写的重新判断条件就是「给 `removeSection` 加上调用方」。
- **同类实例**: 同一文件里的协议表与 `declaringImagePathByObjCProtocolName` 有同样的缺口，一起修。Objective-C 与 C++ 两个工厂不维护这种表，没有这个问题。

### CA.52 对已附加的进程再点一次 Attach，得到一个不应答的来源

- **位置**: `RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/RuntimeProcessAttacher.swift:127`；`RuntimeEngineManager.swift:1497`
- **判定**: CONFIRMED
- **失败场景**: App 的附加面板对本机进程一律允许选择，`AttachToProcessViewModel.swift:129` 直接调 `attach`，都不查是否已附加。对一个非沙盒进程再附加一次：
  1. 来源列表里多出第二个同名引擎，但注入的代码早已加载、不会再连一次，它永远不应答；
  2. 确认连接时按来源找到的是旧引擎，旧引擎正常应答，于是报成功；
  3. 移除来源也按来源匹配，两个一起断开。
- **能复现吗**: 读代码确认。少数进程走另一条注入路径（`mach_vm_remap`），第二次可能真能连上，表现不同，没有验证。沙盒进程第二次监听同一端口会先失败，不受影响。
- **新的还是旧的**: 附加功能来自 `53c88bf8`（2024-11-29）；「确认的是旧引擎」来自 `ea139588`（2026-07-14，fix(attach): verify injected engine connectivity），自 v2.1.0 起发布，`main` 上有。
- **值不值得修**: 修。启动时会自动重连已注入的进程，用户很容易忘了它已附加。修法照命令行：已附加就直接切到现有引擎。
- **以前修过吗**: 命令行一侧处理对了（`EngineManagerSourceResolver.swift:300` 起，「already attached: answer with the existing engine」），App 一侧没有。
- **同类实例**: 注入设备的入口 `launchInjectedDeviceEngine` 会先换掉旧引擎，没有这个问题。

### CA.53 查成员地址时绕过打印锁，可能把混合的接口文本存进缓存

- **位置**: `RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/Swift/RuntimeSwiftSection.swift:1186`
- **判定**: CONFIRMED
- **失败场景**: `memberAddresses` 直接调私有的 `interface(for:)`，而它的注释写明只能在 `displayPrintGate`（保证一次只有一个打印、配置不会中途被换的锁）里调。打印进行到一半时，另一个请求用不同选项打印同一镜像的别的类型，换掉打印配置并清空缓存；前一个打印随后把旧配置、或一半一半的文本写回缓存。用户再打开那个类型，看到的就是错的，直到下次改配置。
- **能复现吗**: 读代码确认。触发要 MCP 的 `memberAddresses` 或命令行的 `members`，与另一个不同选项的请求并发；agent 同时调几个工具就会这样。
- **新的还是旧的**: 引入于 `0d93cfb8`（2026-02-23，feat(mcp): add get_member_addresses tool…），自 v2.0.0 起的发布版本与 `main` 上都有。
- **值不值得修**: 修，改动小：在这里也进锁，或只建索引、不写接口缓存。
- **以前修过吗**: 同一缺陷在首次体检修过（CA.1，`328536d4`），锁就是那次加的；那次的同类排查漏了这一处。
- **同类实例**: 全文件其余两个入口（`:581`、`:588`）都在锁里。
- **已解决（2026-12-29）**: 成员列表改由 MachOSwiftSection 的 `SwiftInterfaceDefinition.members(in:)` 给出，只建索引、不打印，`memberAddresses` 不再调用 `interface(for:)`，也就碰不到打印配置与接口缓存。

### CA.54 等类型索引时占着打印锁，内容区跟着转圈

- **位置**: `RuntimeSwiftSection.swift:581-589`、`:2026-2034`
- **判定**: CONFIRMED
- **失败场景**: 导出、命令行与 MCP 要等 SDK 类型索引（把 `__C.X` 换成 Swift 名字用的）建完再打印，这段等待发生在 `displayPrintGate` 里面。内容区本来不等索引、先显示 C 名字，却要排在同一把锁后面。SDK 索引还没缓存时，UIKit 那一批约两分钟，期间打开同一镜像的任何 Swift 对象都一直转圈。取消 MCP 请求也放不开锁。
- **能复现吗**: 读代码确认。需要这台机器没有类型索引缓存（首次使用、升级 Xcode 或删除派生数据之后）；缓存好之后只剩约两秒。
- **新的还是旧的**: 引入于 `635705a8`（2026-11-23，resolve imported type names through swift-type-indexing），v3.0.0 起发布，`main` 上有。`4cdb00aa`（2026-12-25）又加了一条等待分支，影响小。
- **值不值得修**: 修。与设计相反（0145 写明显示不等索引）。修法：把等待挪到拿锁之前。
- **以前修过吗**: 没有。
- **同类实例**: 只有这两个入口会在锁里等。

### CA.55 导出别的系统版本的框架时，README 里写的是这台 Mac 的版本信息

- **位置**: `RuntimeViewerCore/Sources/RuntimeViewerCore/Engine/RuntimeEngine+Commands.swift:152-154`；`Export/RuntimeInterfaceExportMetadata.swift:512`、`:565`
- **判定**: CONFIRMED
- **失败场景**: 取导出元数据的命令完全不用收到的引擎，按路径查当前进程加载的镜像和本机磁盘上的包。用文件模式打开别的 macOS 版本的 dyld shared cache、导出系统框架时，README 里的 UUID、源码版本、包标识与版本都是这台 Mac 的；本机没有这个镜像时整段缺失。接口文本本身是对的。
- **能复现吗**: 读代码确认；README 元数据默认打开。
- **新的还是旧的**: 元数据来自 `02877d91`（2026-05-10）；随文件模式 `77ed8516`（2026-11-03，feat(core): read a Mach-O file, a bundle or a dyld shared cache from disk）变成错的。v3.0.0 起发布，`main` 上有。
- **值不值得修**: 修。导出的来源信息写错且没有提示，拿它比对版本的人会被误导。修法：从引擎的镜像目录取这个镜像来读。
- **以前修过吗**: 同类症状修过一次（`9a3716b5`，2026-06-09），改成由拥有镜像的引擎解析；文件模式沿用时没有跟上。
- **同类实例**: 逐个查过全部引擎命令，不用引擎参数却该用的只有这一个。

### CA.56 起始页打开最近对象时，等待期间打开的内容会被换掉

- **位置**: `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Content/ContentPlaceholderViewModel.swift:777-799`
- **判定**: CONFIRMED
- **失败场景**: 点一个最近对象，要先取到它的接口才打开。所在镜像还没索引时，这要几秒到几十秒。这段等待只会被「再点一个最近对象」取代：
  - 期间用户打开了别的对象，等待结束后焦点被抢走，正在看的内容换成先前点的那个；
  - 期间切换了引擎，多半弹出「找不到对象」，也可能把旧引擎的对象打开在新引擎的窗口里。
- **能复现吗**: 读代码确认；ViewModel 在 AppCore，能用挂起的接口提供者写成测试。
- **新的还是旧的**: 上一轮以来新出现。`1179302b`（2026-12-14，fix(start-page): leave out recent objects gone from their image）为了不打开已不存在的对象，改成先取后开；之前是点了立即打开。未发布，`main` 上没有。
- **值不值得修**: 修，3.1 发布前。重启后点一个大框架里的最近对象，等待时去点别的，就会碰到。修法：选择变化或引擎切换时放弃这次打开。
- **以前修过吗**: 没有。
- **同类实例**: `Find/CrossReferences/FindCrossReferences.swift:416` 跳到交叉引用的成员之前也要先等一次查询，同样不核对引擎。等待很短，单独够不上门槛，随本条一起修。

### CA.57 用短名指定镜像时，名字更长的镜像会抢先命中

- **位置**: `RuntimeViewerCommandLine/Sources/RuntimeViewerCommandLineInterface/Execution/ImageResolver.swift:48-56`；`MCPBridgeServer.swift:561-585`、`:609-639`
- **判定**: CONFIRMED
- **失败场景**: 解析分几级（已加载、已映射、目录），每一级内部先精确匹配、再子串匹配，前一级的子串命中就直接返回，轮不到后一级的精确命中。只加载过 `CoreFoundation` 时，`--image Foundation` 得到 `CoreFoundation`；`UIKit` 与 `UIKitCore`、`SwiftUI` 与 `SwiftUICore` 同理。列出的类型、打印的接口、导出的内容都是另一个镜像的，输出里只有路径能看出来。
- **能复现吗**: 读代码确认；`ImageResolver` 有现成测试，加一条即可变红。
- **新的还是旧的**: 命令行是 `6c7bc74f`（2026-09-06，v3.0.0 起），MCP 是 `7f6f0039` 与 `0ebc99e0`（2026-03，v2.0.0 起），`main` 上有。
- **值不值得修**: 修。先在所有级别找精确匹配，都没有再找子串。
- **以前修过吗**: PR112.12 只修了同一级之内的顺序，PR112.17 只裁决「两份实现重复」。逐级「先精确后子串」是写进注释与手册的，但它违背命令行技能文档里「结果不取决于 host 已经加载了什么」的说法，理由不成立。
- **同类实例**: 两份实现各改一次。

### CA.58 模板输入框粘贴标记后撤销，会报越界或改乱模板

- **位置**: `RuntimeViewerPackages/Sources/RuntimeViewerSettingsUI/Components/TransformerSettingsView.swift:367`、`:447`
- **判定**: CONFIRMED（是否会让 App 退出未证实）
- **失败场景**: 设置 › Transformer 的模板框允许撤销，但把 `${offset}` 换成标记小块时直接改 `textStorage`，9 个字符变成 1 个，撤销栈里记的范围没跟着变。复制标记、粘贴、按 ⌘Z：
  - 粘贴在末尾时，撤销的范围越界，AppKit 抛 `NSRangeException`；
  - 粘贴在中间时不抛，但多删掉后面的字符，改乱的模板随即写进设置。
- **能复现吗**: 读代码并反汇编本机 AppKit 的撤销实现确认它不检查边界。没有实际操作过：异常是让 App 退出，还是被 AppKit 接住、只是撤销失效，需要手动试一次。
- **新的还是旧的**: 引入于 `2fe10632`（2026-01-31，Add SwiftTypeLayout transformer…），自 v2.0.0 起的发布版本与 `main` 上都有。
- **值不值得修**: 修。界面上的标记按钮就是「复制后粘贴」，紧接着撤销很自然。修法：替换走 `shouldChangeText` / `didChangeText`，或替换后清掉撤销栈。
- **以前修过吗**: 没有。
- **同类实例**: iOS 版 `TokenTemplateTextField+UIKit.swift:138` 用同样的办法改 `UITextView` 的 `textStorage`（未复核）。

### CA.59 附加到模拟器进程后，新的特化不进侧栏

- **位置**: `SidebarRuntimeObjectViewModel.swift:191`
- **判定**: CONFIRMED
- **失败场景**: 收到「新增特化」事件时，拿引擎给的规范路径与侧栏节点的原始路径直接比较。附加到 iOS 模拟器进程时，前者带模拟器运行时的根目录、后者不带，两边永远不等，新特化不显示；又因为 CA.48，重载也补不回来。
- **能复现吗**: 读代码确认，在模拟器引擎上必现。
- **新的还是旧的**: 引入于 `2082c141`（2026-05-11，refactor(specialization): broadcast specializationAdded for incremental sidebar update），自 v2.1.0 起发布，`main` 上有。
- **值不值得修**: 修，一行：比较前先过 `canonicalImagePath`，与 `DocumentState.swift:335` 一致。随 CA.48 一起修。
- **以前修过吗**: 同类问题 PR121.33（模拟器上同一镜像按两种路径各记一份）修过多处，漏了这里。
- **同类实例**: 查过 AppCore、AppUI 与两个 App target 里全部的镜像路径比较，没有第二处。

### CA.60 两台 Mac 互连时，对面新出现的引擎可能一直连不上

- **位置**: `RuntimeViewerPackages/Sources/RuntimeViewerEngineManagement/RuntimeEngineManager.swift:1910`、`:2004`；`RuntimeEngineMirrorRegistry.swift:96-101`
- **判定**: CONFIRMED（需要特定先后）
- **失败场景**: 供对面连接的代理服务器还没启动完就登记进 `proxyServers`，这时地址是空、端口是 0，照样写进发给对面的清单。对面按这份清单连接失败，条目停在「连接中」。代理就绪后再发一次清单，但对面只比较引擎标识的集合，集合没变就当成重复跳过；30 秒一次的心跳也一样。直到对面的引擎集合变化或 Bonjour 断开才恢复。
- **能复现吗**: 读代码确认。一次只登记一个引擎时通常没事；一次登记几个（启动时重连几个已注入进程、转发另一台机器的引擎）时容易撞上。
- **新的还是旧的**: 引入于 `026f97d4` 与 `097666e1`（2026-03-22），自 v2.0.0 起的发布版本与 `main` 上都有。
- **值不值得修**: 修，改动小：没就绪的代理先不写进清单。去重也应当连同地址和端口一起比较，这样能一并修好 CA.61。
- **以前修过吗**: 没有。历次引擎镜像的记录（EM、CA.4、2026-11-29）都没提到。
- **同类实例**: CA.61。

### CA.61 镜像来的引擎断开后以同一标识回来，对面不再显示

- **位置**: `RuntimeEngineMirrorRegistry.swift:134`（`clearOwnMirror`）
- **判定**: CONFIRMED
- **失败场景**: 一个镜像断开时只移除它自己，不更新「上次收到的标识集合」。对面某个引擎停掉后 30 秒内又以同一标识回来（iPhone App 从后台恢复、重启 Mac Catalyst 引擎），推来的集合与上次相同，被当成重复跳过，这个引擎就从本机列表里消失，直到对面的集合变化。
- **能复现吗**: 读代码确认；`RuntimeEngineMirrorRegistry` 是纯逻辑，能直接写测试。
- **新的还是旧的**: `b59dab7a`（2026-04-30）抽出这个类型时就是这样，自 v2.0.1 起发布，`main` 上有。
- **值不值得修**: 修，随 CA.60。跳过重复之前，先看清单里的引擎是否都还有活着的镜像。
- **以前修过吗**: 这是有意的写法：`EngineMirroringWalkthrough.md:152` 写明不动去重记录，测试 `clearOwnMirrorIsScoped` 也这样断言。当时的前提是对面会推来不同的清单，本条的场景里清单没有变，前提不成立；修的时候要连同那条测试与文档一起改。
- **同类实例**: `clearAllWithHostID` 有同样的风险（未复核）。

### CA.62 两个窗口同时读同一份搜索语料时，后到的一方漏掉结果

- **位置**: `RuntimeViewerCore/Sources/RuntimeViewerCore/Search/Corpus/RuntimeInterfaceCorpusStore.swift:1249`（`readBack`）；`DerivedDataStorage/RuntimeDerivedDataStore.swift:227`
- **判定**: CONFIRMED（窗口窄）
- **失败场景**: 与本机 shared cache 配对的文件窗口和 My Mac 共用同一批存盘语料。读文件前会留一个标记，另一个进程看到「有人正在读」就返回空，文件完好；`readBack` 却把空结果当成文件没了，把这个镜像从可读回的名单里除名。这次搜索静默少掉它的命中；不限范围的搜索之后也不会再去读它，要等下次派发索引或打开这个镜像。
- **能复现吗**: 读代码确认。需要两边都建过同一镜像的语料、都不在内存里、读的时间重叠（每个文件只有零点几秒）。
- **新的还是旧的**: 引入于 `9e4cc0ec`（2026-11-01，feat(search): keep only a budget of corpora in memory…），v3.0.0 起发布，`main` 上有。
- **值不值得修**: 修，优先级低于前面几条。修法：区分「正在被别人读」与「读不了」，前者稍等重试、不除名。
- **以前修过吗**: 没有。`DerivedData.md` 有意规定别的进程在读时「这次不读也不删」；首次构建有重新打印作退路，后来加的 `readBack` 没有退路，这条理由在这里不成立。

### CA.63 书签文件一时读不出来，下一次加书签会覆盖掉全部旧书签

- **位置**: `RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Storage/ResilientFileStorage.swift:130-136`
- **判定**: CONFIRMED（触发少见）
- **失败场景**: 文件存在但读取失败（权限异常、I/O 错误、文件描述符用尽）时，只记日志并返回默认值。界面显示没有书签，用户加一条，原子写入用只含这一条的内容替换原文件，旧书签全部丢失。
- **能复现吗**: 读代码确认；测试里把文件权限改成不可读、目录保持可写即可变红。
- **新的还是旧的**: 引入于 `ea51ed6a`（2026-08-28，feat(bookmarks): key bookmarks on the scope, and stop losing files quietly），v3.0.0 起发布，`main` 上有。
- **值不值得修**: 修，改动小：照同一文件里另外两个分支，先把文件改名留底；改不动名就不再写。
- **以前修过吗**: CA.38 给 `settings.json` 修过同样的问题，当时的横向排查认为这个文件「早已隔离坏文件」。那只对解析失败成立，漏了读取失败这个分支。
- **同类实例**: 书签迁移（`BookmarkScopeMigration.swift:72`、`:106`）读取失败时只是不迁移，不覆盖原文件，没有这个问题。

### 修复与验证

第一批由用户选定七条：CA.47–CA.52 与 CA.56，在分支 `fix/codebase-audit-2026-12-26` 上修。其余十条排在下一批。每条都先写复现测试、亲眼看它在旧代码上变红，再修。测试都在 Ultra 上跑（macOS 27.2，Xcode 27.2）。

| 编号 | 复现测试 | 修复前 | 修法 |
|------|---------|--------|------|
| CA.47 | `MCPServiceOriginTests`：带三种 `Origin` 的预检、请求与事件流；另有不带 `Origin` 的原生客户端照常可用 | 三种请求都被接受 | `allowedOrigins` 设成空集。它从 SwiftMCP 1.10.0 才有，清单的下限随之从 1.9.0 抬到 1.10.0，锁文件本来就是 1.14.0 |
| CA.48 | `FileEngineTests.specializationStaysInTheImagesList` | 再列对象时没有特化 | 特化另记一份，只在给列表用的 `listedObjects()` 里加上；`allObjects()` 保持镜像自己的样子，因为存盘的搜索语料由它生成 |
| CA.49 | `FileFolderTests` 两条：`.kext` 包、装着 kext 的文件夹 | 包里只列出工具、不列内核扩展；文件夹报「没有二进制」 | 扫描器认 `MH_KEXT_BUNDLE` |
| CA.50 | `MCPUnnamedImageTests` | 都报「所有已加载镜像里没有」 | 不带镜像时搜全部已索引的镜像，侧栏所在的排第一；`listTypes` 仍只列侧栏所在的那个，改的是工具说明，因为列出全部会大到没法用 |
| CA.51 | `CrossImageTypeLookupAfterIndexRemovalTests`（真实镜像）、`RuntimeDefiningImageTableTests`（表的规则） | 六个共有类型全部查不到 | 三张表改用 `RuntimeDefiningImageTable`，记下每个名字的后续定义者，代表它的镜像移除后由下一个接替 |
| CA.52 | `RuntimeProcessAttacherTests` 两条 | 继续去读目标进程并注入 | 已附加且能应答的，直接给出现有引擎；不应答的先拆掉再重新附加，因为进程号可能已归别的进程 |
| CA.56 | `ContentStartPageViewModelTests` 三条、`FindCrossReferenceNavigationTests` 三条、`DocumentScreenTests` | 后来打开的内容被换掉，换引擎后旧对象打开在新引擎里 | 开始等待时记下窗口显示着什么（`DocumentScreen`），等到结果时窗口已去了别处就不打开；交叉引用的跳转一并改 |

- **回归范围**：
  - 官方构建配置：Core 全部测试通过（1,574 条，含一处往轮登记的已知问题）；MCP 全部通过（118 条）；引擎管理全部通过（132 条）；AppCore 1,350 条，红 4 处，见下条。
  - 开源配置：MCP 全部通过（108 条）；Core 与应用层只跑了相关套件，全部通过（38 条、55 条）。
  - 没跑：AppUI 与设置的测试目标，以及 App 本身的编译。App target 的源码没有改动。
- **红灯**：
  - AppCore 的 `BackgroundWorkProcessActivityTests`、`FindSessionCorpusTests`、`FindViewModelCrossReferenceTests` 各一条，都是等语料或扫描超时，往轮已登记为既有红灯或满载才红。三个套件单独重跑，27 条全过。
  - `OfficialBuildWorkspaceTests` 查锁文件的一条：官方配置把私有包写进了测试用源码副本的锁文件。仓库里的锁文件没有动，也不含私有包。
  - 命令行工具的 `attachByProcessIdentifier`：各阶段的进度回调各起一个 `Task`，到达顺序没有保证（`EngineManagerSourceResolver.swift:329`，2026-09-07 引入）。测试用的是替身附加器，不经过这次改的代码。整套 180 条里只红这一条，单独重跑通过。
- **审查**：两轮，每轮换新的审查者。
  - 第一轮五条，其中两条是这次的修复自己带来的：只凭进程号就认定已附加；别的镜像里的扩展冒充类型本身。都已修，并补了测试。镜像在登记途中被移除的那一条没有测试，时序构造不出来。
  - 第二轮四条，三条已修（一条编译错误、一条取消时误拆引擎、一条手册措辞），一条登记在「下一轮」。
- **顺带解决**：往轮的 CA.15（MCP 把成员地址查询的错误报成加载失败）。
- **裁决的变化**：PR100.1 从「不可达」改为「可达但极窄」，理由写在它的裁决文档里。

## 规则

### 新增违规（上次体检以来）

机械检查式在约 1.7 万新增行上没有命中。判断类规则两处：

| 规则 | 位置 | 说明 |
|------|------|------|
| 子视图用 `hierarchy {}` 加入，不用 `addSubview`（`RuntimeViewerUsingAppKit/AGENTS.md`「Building views」：「Subviews go in with the `hierarchy {}` result builder, NOT `addSubview`」，该文件开头写明也管 RuntimeViewerUI 的视图） | `RuntimeViewerUI/UIKit/TabStripView.swift:136-137`、`TabStripView+Cell.swift:50-53`、`NavigatorSwitcherView.swift:77`、`:93` | 8 处，iOS 标签条与导航切换栏（2026-12-14）。iOS App target 里另有 4 处，那里不归这份规则管，不计 |
| 标识符不缩写（全局指令「编码风格」） | `RuntimeViewerCommandLineInterface/CommandLine/Subcommands.swift:43`、`:71`、`:100` 的 `includeCpp`，`:502` 的 `cpp` | 4 处；同一行传给的参数就叫 `includesCPlusPlusObjects`。改名不影响命令行，`cpp` 要补上 `customLong("cpp")` |

### 存量计数

机械检查式（全仓）：

| 规则 | 本轮 | 上轮 | 变化 |
|------|------|------|------|
| `[unowned self]` / 旧式 Rx 订阅 / `strongSelf` / `layOut`、`setUp` | 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 | 0 |
| `print(` | 1（测试文件） | 1 | 0 |
| 手写 `Logger` / `OSSignposter`（排除 `///` 行） | 5（其中 Catalyst helper 一处已裁决 CA.34） | 5 | 0 |
| `#log` 手写 `[Tag]` | 15（都在 RuntimeViewerCore） | 15 | 0 |
| `static let shared` 不带 `fileprivate` | 4（都在 private 类型里，违规 0） | 4 | 0 |
| 单字母泛型参数 | 13 | 13 | 0 |
| 根 `AGENTS.md` 字节数（要求远低于 65,536） | 90,199 | 77,150 | **+13,049，超出更多** |

- **根 `AGENTS.md` 超出上限 2.4 万字节**：Codex 只读前 64 KiB，超出的部分被悄悄丢掉，丢的是文件后半，包括注入命令、派生数据、代码风格几节。`RuntimeViewerUsingAppKit/AGENTS.md` 也有 88,492 字节。这期涨的主要是「Dependency floors」一节的版本沿革，可以移进单独的指南，根文件只留现在的下限与原因。
- **`layout` / `setup` 的检查式以前一直没起作用**：账本里的式子用了 `\b`，macOS 上的 `git grep -E` 不认它，永远零命中。这一轮改成 `git grep -P`，并对往轮的三个提交补算，真实计数也都是 0，所以往轮结论不变。

判断类规则，老代码只计数：

| 规则 | 模块 | 数量 | 说明 |
|------|------|------|------|
| 一文件一顶层类型（`RuntimeViewerCore/Sources/AGENTS.md`） | RuntimeViewerCore | 2 | 未变：`RuntimeTypeIndex.swift:218`、`RuntimeEngineSpanningCommand.swift:25` |
| `addSubview` | RuntimeViewerUI | 5 | `FloatingPlatterView.swift` 2 处、`HUDView.swift` 3 处，往轮没计 |

## 代码异味与层次

**三种系统缓存照着抄了三遍**（新增）

- **位置**: `RuntimeEngineManager.swift:103-206`、`:787-850`、`:2600-2830`；`RuntimeEngineManager+PlatformServices.swift:80-135`
- **问题**: DriverKit、内核、ExclaveKit 各有一个形状完全相同的 `…CacheLaunching` 结构、一份 `live`、一次登记、一个取凭据的分支和一个测试接口。
- **代价**: 再加一种，单这个类就要改约 8 处；全仓 27 个源码文件分别提到它们。
- **更简单的形状**: 一个 `OnDemandCacheLaunching`（来源、怎么找、凭据）的数组，登记时遍历，取凭据按来源查表。
- **引入**: `2ee78182`（12-21）、`f6c58618`（12-22）等三次功能提交，不是刻意保留。建议在加第四种之前收拢。

**「是不是按需系统缓存」没有放在 `RuntimeSource` 上**（新增）

- **位置**: 判断只写在命令行包里（`SourceCatalog.swift:102`）；`RuntimeFileOpener.swift:74-76` 用三个 `!=` 手写一遍，`CommandExecutor.swift:151`、`:165`、`:176`、`:518`、`:688` 五处写 `== .kernelCache` 来决定带不带 C++。
- **代价**: `!=` 链漏掉一种来源时编译器不会报，后果是 App 把内置引擎当成普通文件关掉。
- **更简单的形状**: 两个属性下沉到 `RuntimeSource`，各处改问它。改动小，建议先做。

**设置的数据结构里装着依赖缓存的配对规则**（新增）

- **位置**: `RuntimeViewerSettings/Settings+File.swift:88-256`
- **问题**: 给一个文件挑依赖缓存的方法有 7 个参数，内容类型的 `switch` 重复多遍，还要探测本机有哪些缓存。
- **更简单的形状**: 一个描述「本机有哪些缓存」的值，加一个配对类型，放在 AppCore 的 `Engine/`；设置只存登记过的缓存。
- **引入**: `c29151b5`（12-21）起逐种缓存加上去的。

**用全局字典传「同一卷上的 ExclaveKit 缓存」**（新增）

- **位置**: `RuntimeViewerAppCore/Engine/RuntimeFileDependencyCaches.swift:17`
- **问题**: `private static var` 的字典在文件打开与来源选择器之间传值，引擎移除后条目不删，测试要靠专门的重置方法清场。
- **更简单的形状**: 找到的地址随 `RuntimeFile` 或该引擎的记录走，列出选项就成了纯函数。
- **引入**: `8661a74d`（12-22，第二轮审查的修复）。

**`RuntimeFileImageCatalog` 的初始化方法 218 行**（变坏）

- **位置**: `RuntimeViewerCore/Sources/RuntimeViewerCore/Images/RuntimeFileImageCatalog.swift:161-378`
- **问题**: 先按文件内容分支、再按依赖缓存分支，各自夹着条件编译；取镜像、列根节点、列路径等方法又按容器种类各分一遍。
- **更简单的形状**: 一个「镜像集合」协议，每种容器一个实现，目录只负责组合。属较大重构，要先写提案。

**`RuntimeEngineManager` 继续变大**（往轮已记，变坏）：2,500 → 3,039 行，这期又多管了按需缓存的登记与租约计数、挂起与恢复、同一读取的去重。文件引擎的状态散在 6 张按引擎或来源建的字典里，清理时每张都要记得删。更简单的形状：每个引擎一条记录，连同挂起与恢复搬到单独的类型。

**往轮其余两条都还在**：分享对象时文件名与内容语言对不上（`MainWindowController.swift:223-240`）；批量导出期间不挡 App Nap。`HelperServiceManager` 拼界面文案也没有变化。

## 重复代码

全仓重复率 0.52%（`jscpd`，20 行以上 14 组），其中没有新的该合并项；下面是人工比出来的。

| 重复 | 位置 | 该合并到哪里 | 四问 |
|------|------|-------------|------|
| 「按镜像覆盖」的设置页约 64 行，只差类型与文案 | `RuntimeViewerSettingsUI/Components/FilterScopeSettingsView.swift:85-148` 对 `GenerationOptionsSettingsView.swift:79-142`（都叫 `ImageOverridesSection`） | `Components/` 下一个泛型的 `ImageOverridesSection` | 新增（`7b97d160`，12-25，照 11-26 那份写的）；逐行比对过，合并后行为不变。建议修 |
| 覆盖的增删查约 35 行骨架相同 | `RuntimeViewerSettings/Settings+FilterScopeSettings.swift` 对 `Settings+GenerationOptionsSettings.swift` | 一个 `ImageOverride` 协议加 `[Override]` 上的扩展 | 新增；随上一条一起 |
| 三种系统缓存的定位代码约 90 行：「是不是本机那份文件」逐字相同三份，打开并预热两份，造 `RuntimeFile` 三份近同 | `RuntimeDriverKitSharedCache.swift:143-182`、`RuntimeKernelCache.swift:66-104`、`RuntimeExclaveKit.swift:63-86`、`:138-170` | `Images/` 下一个共用类型，三个枚举只留各自的定位逻辑 | 新增；注释自己写着「Mirrors」。建议随「抄了三遍」那条一起 |
| iOS 两个内容页约 40 行：四个 relay、同一份 `Input`、逐字相同的链接命令处理 | `ContentTextViewController.swift:29-45`、`:75-83`、`:196-206` 对 `ContentSourceEditorViewController.swift:42-52`、`:142-150`、`:265-275` | 命令处理放进 AppCore 的 `ContentTextViewModel` | 新增（`893e742c`，12-13）；是 macOS 两个内容面板那条旧重复在 iOS 上又来一遍 |
| iOS 两级侧栏协调器约 45 行 | `SidebarRootCoordinator.swift:20-70` 对 `SidebarRuntimeObjectCoordinator.swift:20-72` | 按路由泛型的公共助手，造 Find 与 Report 两页 | 新增（`fc0836e0`，12-14）；加一个导航页要改两处 |
| iOS 大纲「应用快照后就地重配可见行」约 30 行 | `ReportViewController.swift:222-251` 对 `FindViewController.swift:440-470` | 一个共用的大纲适配器 | 新增；这条做法在 `RuntimeViewerUsingUIKit/AGENTS.md` 里是专门写明的坑，两份要一起改 |
| 列对象的两个方法除进度参数外逐行相同 | `RuntimeEngine.swift:885-908` 对 `:1724-1754` | 前者传 `nil` 调后者 | 老代码，这期两边各加了同样两段，变坏。改动小 |

**往轮各条**：

- 变坏：`symbolicate` 的地址解析在 CLI 与 MCP 上分叉（不带 `0x` 的数字，CLI 按十进制、MCP 按十六进制），这期新的 `disassemble` 两边又各用自己那份（`Subcommands.swift:331`、`MCPBridgeServer+CrossReferences.swift:178`）。
- 没有变化：两个内容面板的右键菜单、AppKit 模板编辑器自写的占位符正则、iOS 版 SourceEditor bridge、隔离坏文件抄了两份、单个与批量导出、列进程写了两份、DirectTCP 与 Bonjour 连接类。

## 死代码

每个符号都在全仓 `*.swift`、`*.m`、`*.h`、`*.plist`、`*.json`（含测试）里按整词搜过；工程没有 nib 与 storyboard。

| 位置 | 判定依据 | 四问 |
|------|---------|------|
| `RuntimeEngineManager.swift:188-203`、`:215`、`:2648-2690`：三种系统缓存各一套开始、结束、准备、是否在用的便利方法，约 80 行 | 只有测试调用；命令行走按来源传参的通用版 | 新增（12-21 起）；测试改调通用版后可删 |
| iOS App target 里 14 处 `os(tvOS)` 分支 | 工程没有 tvOS App；提案 0113 写明 `RuntimeViewerAppUI` 接入 UIKitPlus 后已不能为 tvOS 编译 | 老代码，这期又新增几处；删时连同 `project.xcproj` 里 `SUPPORTED_PLATFORMS` 的 `appletvos` 与提案 0126 为它补的部署版本 |
| `DyldUtilities.swift:9-43` 的 `observeDyldRegisterEvents` 与两个通知名；`:294` 的 `invalidDyldSharedCacheImagePathsCache`；`:210` 的 `imagePath(for:)` | 前两者无调用、无监听；最后一个是无 case 枚举上的实例方法，根本调不到 | 早期代码；可删 |
| Core `Extensions/`：`Optional+OrEmpty.swift` 整个文件；`String+LetterCase.swift` 除 `uppercasedFirst` 外全部；`String+Parentheses.swift` 的 `allContentsInParentheses`；`Array+Removing.swift` 的 `removingFirst`、`removingAll` 等 | 无引用 | 早期工具代码；可删 |
| AppCore `Extensions/String+IntegerIndex.swift` 整个文件 | 只在自己内部互相调用；`SidebarRuntimeObjectCellViewModel.swift:221` 只在注释里提到 | 可删，顺带改那条注释 |
| iOS `MainCoordinator.swift:143-175` 的 `Transition.show(column:)` 与 `SplitShowColumn` | 展示栏位直接调 `rootViewController.show(_:)` | 早期代码；可删 |
| `RuntimeSwiftSectionFactory.swift:143` 的 `indexedProtocol(forCandidateID:)`；`RuntimeTypeIndex.swift:209` 的 `removeListener` | 无调用。`RuntimeEngine.swift:1159` 的注释说跳转走前者，实际走 `imagePath(definingProtocolWithCandidateID:)` | 可删，改掉那条误导的注释 |
| 零散单项：`RuntimeResolvedDependency` 整个类型、`RuntimeDerivedDataByteReader.readUInt16`、`FindMode.readsCorpus`、`SidebarRootViewModel.swift:347` 的 `isNotEmpty`、`MainWindowController.swift:14` 的 `frameAutosaveName`、`RuntimeViewerSymbols.appFill` | 全仓只出现一次 | 可删 |

**往轮各条**：

- 不再是死代码：`removeSection(for:)`，这期放掉索引时用上了（见 CA.51）。
- 都还在：MCP 的 12 个 `MCP*Request` 与 `MCPGrepTypeInterfaceResponse`、`iconFor*` 三个、`requestRestartConfirmation`、`waitUntilSettled`、`FrameworkLoadState.isIdle`、骨架屏开关挡住的分支（控件本身已随 UIFoundation 移走）、`installWithServiceName`、`registerInjectedEndpoint`、`isInstalledServerFramework`、`performFileOperation`、`locationDisplay`、带 `of:to:` 的两个 `setMessageHandlerBinding`、`RuntimeStdio*Connection`、`InspectorRuntimeNodeViewModel`、`receivingBufferSize`。

## 建议不修（用户确认后登记进已裁决清单）

本轮没有。

## 下一轮

- **够不上门槛的 9 条**（机制都经复核属实，后果轻或窗口窄）：
  - 改动很小，修相邻的 bug 时可以顺手带上：
    - `CommandLineHostServer.swift:314-318`：结果编码超过 256 MB 上限时只写日志，客户端没设超时就一直等；补发一条失败即可。没找到现实中能到这个大小的查询；
    - `RuntimeBackgroundIndexingCoordinator.swift:652`：派发 Always Index 途中关掉总开关，正在展开的批次照样启动；
    - `RuntimeInterfaceCorpusStore.swift:525`：写盘那一刻取消构建，语料留在内存里超出预算；
    - `RuntimeEngineManager.swift:1698`：启动重连期间附加的沙盒进程，记录可能被覆盖，下次启动不自动重连；
    - `RuntimeEngineManager.swift:1078`：命令行 `detach` 一台 Mac 之后，它转发来的引擎还留在列表里，仍可用；
  - 要带证据再看：
    - `SidebarCoordinator.swift:63-69`（iOS）：返回列表的动画没结束就点另一个镜像，可能被弹回列表。需要在 iOS 26 以上试动画期间能不能点；
    - `RuntimeFileEngineParking.swift:93-101`（iPad、Vision Pro）：关掉文件约 30 秒后重开，正好撞上回收时新窗口是空的；
    - `FindCrossReferences.swift:416`：并入 CA.56；
    - `RuntimeKernelCache.swift:41`、`RuntimeExclaveKit.swift:124`：解压出的内核缓存（本机一份 126 MB）按内容留一份，系统每次升级多一份，没有清理入口，手册的数据位置表也没列。
- **修复时发现、没有改的**：
  - `EngineManagerSourceResolver.swift:300-313`：命令行 `attach` 遇到已附加的进程直接报成功，不确认引擎还能不能应答。App 一侧随 CA.52 改了，命令行这边基线上就是这样；
  - `EngineManagerSourceResolver.swift:329`：附加进度的几个阶段可能乱序显示，对应的测试因此偶尔变红。
- **还没整块深审的**，下轮优先轮转：
  - App：`FrameworkLoadViewController`、`NamingWordCloudViewController`、侧栏与 Inspector 各页、`EditorPaneViewController`、Attach Process；
  - SourceEditor bridge（4,386 行，只审过改动）；
  - 设置界面 `RuntimeViewerSettingsUI` 除 `TransformerSettingsView`、`FileSettingsView` 以外的部分；
  - AppCore：`Reports/`、`Specialization/`、`OpenQuickly/`、`Inspector/`、`Main/`；AppUI 除主题与跳转栏以外的部分；
  - Core：`Relationships/`、`Search/Matching/`、`Specialization/`、`BackgroundIndexing/`、`Sections/CPlusPlus/` 的打印与树构建；
  - `RuntimeViewerCommunication` 的 Bonjour、直连 TCP 与 XPC 连接类。
- **移去 IDEKit 与 UIFoundation 的控件**：编辑区模型与三个适配器逐行比过，行为等价；`RuntimeViewerUI` 删掉的控件（大纲视图、导航栏滚动布局、工具栏活动视图、来源选择器）没有与库里的版本逐行比对。
