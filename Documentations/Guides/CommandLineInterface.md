# 使用指南：`runtime-viewer-cli`

- **面向**: 在终端或脚本里查本机运行时的人；把 RuntimeViewer 接进 agent 工作流的人
- **对应提案**: [0034-command-line-interface-foundation](../Evolutions/0034-command-line-interface-foundation.md)、[0036-command-line-interface-multi-source](../Evolutions/0036-command-line-interface-multi-source.md)、[0081-shared-cache-images-across-engines](../Evolutions/0081-shared-cache-images-across-engines.md)；交叉引用的六个子命令只在官方构建里，见 [交叉引用只进官方构建](../Evolutions/0134-cross-references-official-builds-only.md)
- **最后更新**: 2026-12-22

不打开 RuntimeViewer 的窗口，用一条命令拿到某个类型的接口、某个镜像的类型清单，或把整个镜像
的接口导出到目录。来源覆盖 GUI 支持的系统与远端来源：本机进程内引擎（`--source local`，默认值）、Mac
Catalyst 运行时、本机 DriverKit dyld shared cache（`--source driverkit`）、本机 KernelCache（`--source kernel`，仅官方构建）、本机 ExclaveKit dyld shared cache（`--source exclavekit`，仅官方构建且需带 Exclaves 的 Mac，如 M5 / A18 Pro 及更新芯片）、attach 进的进程、Bonjour 发现的设备，以及对端转发过来的镜像引擎；`sources`
列出此刻能用的来源和回填 `--source` 的 selector。App 在跑时由 App 充当 host（见「App 优先与
接管」），否则第一条命令在后台拉起独立 host。

## 构建与运行

```bash
cd RuntimeViewerCommandLine
swift build -c release --product runtime-viewer-cli
.build/release/runtime-viewer-cli interface NSView --image AppKit
```

第一条命令会在后台拉起一个 **CLI host**（见下文），之后的命令都复用它。要看它在做什么，
可以在前台跑一个：`runtime-viewer-cli host run --idle-timeout 0`。

上面这样不带 trait 编出的是开源构建，没有交叉引用、本机 KernelCache 与本机 ExclaveKit 来源。能读私有包
swift-disassembler、MachOKernelCache 与 MachOExclaveKit 的机器上，加 `--traits SwiftDisassembler,MachOKernelCache,MachOExclaveKit` 编出官方构建；随 App 发布的那份（`Contents/Applications/runtime-viewer-cli`）
是官方构建。带 trait 构建会把私有包的 pin 写进包级 `Package.resolved`，跑完 `git checkout -- Package.resolved` 还原：

```bash
swift build -c release --product runtime-viewer-cli --traits SwiftDisassembler,MachOKernelCache,MachOExclaveKit
git checkout -- Package.resolved
```

## 命令一览

全局选项对每条子命令都有效：`--source <selector>`、`--json`、`--timeout <秒>`、`--no-spawn`。
从 `callers` 到 `disassemble` 的六条交叉引用子命令只在官方构建里，见下文「交叉引用的六个子命令只在官方构建里」。

| 命令 | 作用 |
|---|---|
| `images [--loaded] [--query 文本]` | 列出 host 能看到的镜像：dyld 已映射的加上系统目录（共享缓存、`/System/Library/Frameworks` 等）。`--loaded` 只列已经加载并建好索引的 |
| `load <路径> [--include-cpp]` | 把一个 Mach-O（或 `--source kernel` 下的内核 bundle ID）加载进 host 并建索引 |
| `types [--image i] [--kind k]... [--include-cpp]` | 列类型。`--kind` 可重复：`objc-class`、`objc-protocol`、`objc-category`、`swift-class`、`swift-struct`、`swift-enum`、`swift-protocol`、`swift-typealias`、`swift-extension`、`swift-conformance`、`c-struct`、`c-union`、`cpp-class`、`cpp-class-template`、`cpp-namespace`；传任意 `cpp-*` 或 `--source kernel` 时自动包含 C++ |
| `search <文本> [--image i] [--regex] [--kind k]... [--include-cpp]` | 按子串（不分大小写）或正则匹配类型名与显示名 |
| `interface <类型> [--image i] [--full \| --options default\|full\|app]` | 打印接口文本（未命中 ObjC/Swift 时自动回退查找 C++ 类型） |
| `hierarchy <类型>` / `relationships <类型>` / `members <类型> [--member 文本]` | 类层级 / 子类与遵循者 / 成员地址（均自动支持 C++ 与跨 kext IOKit 继承链） |
| `specialize <泛型类型> --image i [--list] [--argument 参数=类型]...` | 先 `--list` 看泛型参数与候选，再逐个 `--argument` 绑定；输出特化后的接口 |
| `export <镜像> --output 目录 [--objc single\|directory] [--swift single\|directory] [--cpp single\|directory] [--no-metadata]` | 导出整个镜像的接口，进度打到 stderr；传 `--cpp` 或 `--source kernel` 时包含 C++ `.hpp` 导出 |
| `callers <目标> [--selector] [--image i] [--scope image\|indexed] [--receiver 类] [--limit n]` | 谁调用一个函数或方法、谁发送一个 selector：在引擎已索引的镜像里读 arm64 机器码。目标写法见下文「交叉引用的目标写法」；进度打到 stderr |
| `callees <目标> [--image i] [--include-runtime] [--limit n]` | 一个函数或方法按指令顺序引用了什么：调用、发送、类型 |
| `references <类型> [--image i] [--scope image\|indexed] [--limit n]` | 谁引用了一个类型：ObjC 类，或 Swift 的 struct、enum、class |
| `symbolicate <地址>... [--image i]` | 每个未滑动地址是什么：在哪个函数里、偏移多少，桩与它通向哪里，指针槽与里面装的东西，字符串，或最近的符号 |
| `functions --image i [--unnamed-only] [--matching 文本] [--limit n]` | 一个镜像的函数清单，按地址排序：起点、字节数、名字来源（`symbol` / `objc` / `swift` / `-`）与显示名；无名函数改印它的上下文（唯一调用者是谁、在哪里被取了地址）。`--matching` 按显示名做区分大小写的子串过滤 |
| `disassemble --image i (--address 地址 \| --name 名字) [--compact]` | 一个函数的带注解反汇编：操作数照 Capstone 原样印（调用与跳转的目标也是地址），名字都写在行尾注释里。文本出自 swift-disassembler 的注解反汇编（`FunctionDisassembly.annotatedText`）；加 `--compact` 印它的紧凑写法（`FunctionDisassembly.AnnotatedTextStyle.compact`） |
| `sources [--wait 秒]` | 按主机分组列出 host 能服务的来源，每行给出可回填 `--source` 的 selector、种类与连接状态。`--wait` 给还在连接的 Bonjour 对端留时间；列表连续 3 s 没变就提前返回 |
| `attach <pid \| 进程名>` | 注入运行中的进程并把它变成来源，进度打到 stderr；成功后打印该用的 selector（Mac 进程 `pid:<n>`，Simulator 进程 `engine:<id>`）。前提见「来源寻址」 |
| `detach <pid \| selector>` | 断开 attach 进的进程或一个 Bonjour 对端；不给参数时用 `--source` |
| `host [status]` / `host stop` / `host restart` / `host run [--app-bundle 路径] [--local-only]` | 查看、停止、重启 CLI host；`run` 在当前进程里前台运行一个 host，`--local-only` 只起一个进程内引擎（基础提案的行为） |

### 类型与镜像怎么解析

多个镜像都匹配同一个短名时（子串匹配尤其常见），按完整路径排序取第一个——同一条命令在冷 host
与热 host 上因此得到同一个答案。`--argument Param=Type` 的候选同理，用的是与 App 类型选择器
相同的排序。

- **`--image`** 接受绝对路径或短名。短名按这个顺序找：已加载的镜像 → host 进程已映射的镜像 →
  系统目录（共享缓存与框架目录）。host 不会把短名当路径解析——那会用到它自己的工作目录。每一步都先按去掉扩展名的文件名精确匹配（不分
  大小写），再退回到文件名包含该子串。所以 `--image AppKit` 在全新的 host 上也能用，`--image
  objc` 会命中 `libobjc.A.dylib`。
- **不给 `--image`** 就在已加载的镜像里找；一个也没加载时报 `imageNotFound`，提示先 `load`。
- **类型名**先精确匹配内部名 `name`，再精确匹配 `displayName`，最后不分大小写匹配两者；会深入
  已有的特化子节点。
- **一个名字列了几条时**：镜像把 C 导入类型和它自己给这个类型写的扩展、一致性列成同名的几条
  （`__C.AudioChannelLayout`），把别的模块的类型列成同名的扩展条目和一致性条目。`interface` 先印第一条，
  再印同一 `name` 的每条 Swift 扩展与一致性条目，`members` 列出它们全部的成员；`hierarchy`、
  `relationships`、`references`、`specialize` 只取第一条。Objective-C 类与同名的协议（`NSObject`）不算，
  照旧只取第一条（提案 `c-imported-type-filter`）。
- **`hierarchy` 列的名字**：第一行是类自身的短名（ObjC 类是 runtime 名），往上每层是侧边栏里的名字，Swift
  父类带模块；Swift 运行时的根类 `Swift._SwiftObject` 不算 Swift 类的父类。声明父类的镜像没建索引时，没有
  ObjC class object 的 Swift 类只列到那个父类为止（`hierarchy SwiftUI.HoverResponder --image SwiftUI` 停在
  SwiftUICore 的 `DefaultLayoutViewResponder`），先 `load` 那个镜像就能列全。attach 进的进程不一样：它的类
  往往继承 shared cache 镜像里的类，规则见下文「attach 进的进程与 shared cache 镜像」。

### 来源怎么解析

| selector | 命中什么 | 找不到时 |
|---|---|---|
| `local` | 系统引擎组里的本机进程内引擎 | 刚拉起的 host 还没把它起来，稍后重试 |
| `catalyst` | 系统引擎组里 `source == .macCatalystClient` 的引擎 | 报 `sourceUnavailable`，附上管理器记录的失败原因。App 充当 host 时它是 App 内嵌的 Catalyst service，不需要 helper daemon；独立 host 需要 helper daemon 与 App 包里的 Catalyst helper |
| `driverkit`（别名 `driverkitcache`） | 系统引擎组里 `source == .driverKitCache` 的引擎（本机 DriverKit dyld shared cache） | 报 `sourceUnavailable`（仅在装有可读 DriverKit cache 的 macOS 上出现）。首次请求自动按需拉起：App 充当 host 时唤醒 File Service 实例并在无窗口占用 30 s 后自动停放释放；独立 host 时在进程内加载并复用至 host 退出 |
| `kernel`（别名 `kernelcache`，仅官方构建） | 系统引擎组里 `source == .kernelCache` 的引擎（本机 Preboot kernelcache） | 开源构建报 `sourceUnavailable`（提示仅官方发布版提供）；官方构建仅在存在可读 Preboot kernelcache 的 macOS 上出现，按需唤醒与停放策略同 `driverkit` |
| `exclavekit`（别名 `exclave`、`exclavekitcache`，仅官方构建） | 系统引擎组里 `source == .exclaveKitCache` 的引擎（本机 ExclaveKit dyld shared cache，带 Exclaves 的 Mac，M5 / A18 Pro 及更新芯片） | 开源构建报 `sourceUnavailable`（提示仅官方发布版提供）；官方构建仅在存在可读 ExclaveOS ExclaveKit 共享缓存的 Mac 上出现，旧芯片自动隐藏；按需租约、唤醒与停放策略同 `driverkit`（不默认开启 C++，不可 `detach`） |
| `pid:<n>` | attach 组里 identifier 等于该 pid 的引擎（XPC 或 local socket 都算） | 提示先 `attach <n>` |
| `process:<名>` | attach 组里显示名等于该名字（不分大小写）的引擎；多个同名报 `sourceUnavailable` 并列出各自的 `pid:` | 提示 `attach <名>` |
| `engine:<id>` | 四组里 `engineID` 相等的引擎——Bonjour 直连、镜像引擎，以及 sections 里隐藏的管理连接都靠它 | 提示 `sources --wait 5` 重新发现；对端重连后 id 会变 |

- 命中的引擎还要处于连接态；没连上时报 `sourceUnavailable` 并说明状态（still connecting / disconnected）。
- **刚拉起的 host 有 8 s 启动宽限**：管理器是异步把引擎起来的（`.local` 立刻，Catalyst 引擎与
  已注入进程的重连稍后），resolver 创建后 8 s 内的未命中会每 100 ms 重试，宽限过了才报错。所以
  第一条命令不会因为时序失败，但一个确实不存在的 `pid:` 在这 8 s 里要等到宽限结束才得到错误。
- **attach 的前提**：helper daemon 已安装（RuntimeViewer → Settings → Helper Service），以及一份
  RuntimeViewer.app 用来取注入载荷与 Catalyst helper。独立 host 按这个顺序找 App 包：
  `host run --app-bundle <路径>` → 环境变量 `RUNTIME_VIEWER_APP_BUNDLE` → 自己所在的 `.app`（嵌入 App
  时）→ Launch Services 里按 bundle identifier 登记的已安装 App（Debug 工具找 `dev.JH.RuntimeViewer.arm64e`
  / `dev.JH.RuntimeViewer`，Release 找 `com.JH.RuntimeViewer`）。不存在的路径会被跳过。四步都落空时
  `attach` 报 `applicationBundleNotFound`，`catalyst` 报 `sourceUnavailable`；local 与 Bonjour 来源
  不受影响。`host.log` 的第一行会写明用了哪个 App 包。
- **进程名怎么匹配**：`attach <名>` 对进程名（`proc_name`）与可执行文件名不分大小写地精确匹配，
  多个命中报 `ambiguousProcessName` 并列出 pid；`attach <pid>` 对不可读的进程（别的用户的）用
  `pid <n>` 作为名字继续。已经 attach 过的进程直接回答现有引擎，不会注入第二次。
- **Simulator 进程**的引擎经 Bonjour 回连，identifier 是 `{deviceID}-{pid}`，所以 `attach` 对它输出
  `engine:<id>` 而不是 `pid:<n>`。

### attach 进的进程与 shared cache 镜像

本机 attach 的进程（`pid:<n>` / `process:<名>`）不再自己处理 dyld shared cache 里的镜像：AppKit、
Foundation 这类只为 macOS 构建或双平台的镜像由 `local` 回答，UIKitCore 这类只为 Mac Catalyst 构建的
由 `catalyst` 回答，每个镜像在整个 host 里只建一份索引、语料与交叉引用（提案
[0081-shared-cache-images-across-engines](../Evolutions/0081-shared-cache-images-across-engines.md)）。
对脚本可见的差别：

- 对 shared cache 镜像的 `interface`、`members`、`hierarchy`、`load` 都在 `local` / `catalyst` 里做，
  **不碰目标进程**。`load` 一个目标没加载的系统镜像之后，`images --loaded` 在这个来源上也把它算作
  已加载，但目标进程的镜像列表不变。
- 对目标自己的类，`hierarchy` 从第一个声明在 shared cache 镜像里的父类起，由 `local` / `catalyst` 接着往上列；
  那个父类是 ObjC 类、声明它的镜像还没建索引时，它们先建好索引再列，不用自己 `load`。仍要先 `load` 才能列全的，是
  没有 ObjC class object 的类（例如泛型类），而且父类是系统镜像里的 Swift 类，或者在目标自己的另一个镜像里。
- `search` 与类型关系覆盖 `local` 与 `catalyst` 已索引的全部系统镜像，不只是目标加载了的那些。目标的镜像用扩展或
  分类给系统类型加上的协议也算在内：`relationships` 查那个协议，会列出这些系统类型。
- 目标自己的镜像照旧在目标进程里读。对目标自己的泛型类型第一次 `specialize` 前，目标要为它已加载、
  且之前借来用过的系统镜像建索引，第一次会慢一些。
- 不在这条规则里的：Rosetta 下运行的进程、环境变量里设了 `DYLD_SHARED_REGION` 或
  `DYLD_SHARED_CACHE_DIR` 的进程、Intel Mac、Simulator 进程与 Bonjour 对端——它们照旧自己处理所有镜像。

### 生成选项三档

| 取值 | 含义 |
|---|---|
| `default` | 库默认值：宏生成的成员折叠，`@Observable` 类打印成源码的样子（类上带 `@Observation.Observable`，被跟踪的属性是普通的 `var`） |
| `full`（或 `--full`） | 全部注释与布局细节打开，宏按二进制里的样子展开，等于 App 里 MCP 用的那套（`GenerationOptions.mcp`） |
| `app` | RuntimeViewer App 当前的全局配置：生成选项从 `~/Library/Application Support/RuntimeViewer[-Debug]/settings.json` 的 `generationOptions.global` 读（旧版 App 把它存在自己 `UserDefaults` 域的 `generationOptions` 键里，settings.json 里没有时读那里），transformer 配置从同一文件的 `transformer` 键读；哪一半读不到就用那一半的默认值。App 里给单个镜像设的选项（窗口工具栏的 Generation Options 弹窗）不带到 CLI |

### 交叉引用的六个子命令只在官方构建里

`callers`、`callees`、`references`、`symbolicate`、`functions`、`disassemble` 读机器码的分析来自私有包 swift-disassembler，
只有官方构建带它：随 App 发布的 CLI、官方工作区编出的 App 里那份、包级 `--traits SwiftDisassembler` 编出的。开源构建里：

- `--help` 不列这六个子命令；
- 直接调用时在解析目标之前就失败，退出码 1，错误码 `crossReferencesUnavailable`，信息是
  `This build of RuntimeViewer does not include cross references; official releases do.`。

帮助列不列看 CLI 自己的构建；调用成不成看执行它的 host 的构建——App 在跑时是 App，否则是 CLI 从自己的可执行文件拉起的
独立 host，与 CLI 同一构建。来源回答不了（文件来源、旧版的对端）时报的也是 `crossReferencesUnavailable`，信息不同。

### 交叉引用的目标写法

`callers`、`callees` 的目标与 MCP 的 `Callers` / `Callees` 工具同一套写法，由 `RuntimeViewerCrossReferences` 的 `RuntimeCrossReferenceTargetResolution` 统一解析：

- `-[NSWindow makeKeyAndOrderFront:]`、`+[NSColor redColor]`：ObjC 方法，类在已加载的镜像里找（或 `--image` 指定的镜像）。
- `SwiftUI.ViewGraph.updateOutputs(at:)`：Swift 成员，写法与 `members` 的输出一致；只写名字不写参数时，同名的只有一个就取它。
- 符号名，带不带前导下划线都行：`_objc_msgSend`、`CFRelease`、修饰过的 Swift 名。在引擎进程映射的全部镜像里按导出表与符号表找定义；几个镜像都有时报错，用 `--image` 指定。
- `0x…`：未滑动地址，必须配 `--image`。
- 加 `--selector` 时参数是 selector，列出它的全部发送。

`functions`、`disassemble` 的文本与名字拼写来自 swift-disassembler 的 `CrossReferenceAnalysis` 与 `AnnotatedDisassembly`（`CodeFunction.Name.displayName(swiftSymbols:)`、`UnnamedFunctionContext.summary(swiftSymbols:)`、`FunctionDisassembly.annotatedText(swiftSymbols:style:context:)`；这两个库原在 MachOSwiftSection，已移出）：Swift 名带模块 demangle，C 符号保留前导下划线——与 `callers` / `callees` 去掉下划线的写法不同。两条命令都必须给 `--image`，镜像不必已索引。`--name` 与函数的原样拼写或 demangle 后的显示名**完全相等**才算，同名的有几个时报 `invalidArgument` 并列出候选地址，改用 `--address`；`--name` 的值可以以 `-` 开头（`-[NSOperation start]`）。无名函数的上下文要扫一遍整个镜像的代码，只在要印无名函数时才算。

`disassemble --compact` 印紧凑写法（swift-disassembler 的 `FunctionDisassembly.AnnotatedTextStyle.compact`），除了重复的 selector 桩名，名字一个不少，篇幅约少三成：每行以指令在函数内的偏移开头（`+0x1c`），各字段之间只隔一个空格、不补齐列；跳转目标落在本函数内的写成偏移，落在函数外的照旧是 Capstone 印的完整地址，名字照旧在注释里；消息发送的注释只写方法（`-[NSOperation isReady]`），不再重复 selector 桩的名字 `_objc_msgSend$isReady`。表头与其余注释与默认写法一字不差。函数长、或文本要交给 agent 读时用它。`--json` 的 `text` 跟着样式走：加了 `--compact` 就是紧凑文本。样式在引擎命令里是可选字段（`RuntimeDisassemblyTextStyle`）：跑着旧版 RuntimeViewer 的来源（更新前注入的进程、旧版的 Bonjour 对端）不认识它，会回默认写法的文本，不报错。

只读引擎已索引的镜像：`--scope indexed`（默认）是全部已索引镜像，`--scope image` 只扫 `--image` 那一个。`--image` 指定的镜像会先加载并建索引。只服务活的引擎（本机、Catalyst、attach 进的进程）；文件来源、`driverkit`、`kernel` 与 `exclavekit` 均报 `crossReferencesUnavailable`。

## 必须遵守的契约

这些都从命令签名上看不出来，违反了会得到莫名其妙的结果。

1. **相对路径在客户端解析**。`load`、`export --output`、`--image` 里的路径在发给 host 之前就被
   转成绝对路径；host 的工作目录与你的终端无关。脚本里传相对路径没问题，但不要指望 host 会
   按你的 `cwd` 去找。**裸文件名也算路径**：`--image mylib.dylib` 在当前目录下存在时同样会被
   绝对化，host 不会拿自己的工作目录去解析任何东西（它的工作目录是当初拉起它的那个客户端的，
   与你无关）。要指系统框架就用短名（`--image AppKit`），当前目录下没有同名文件即可。
2. **Debug 与 Release 成对**。Debug 构建的 CLI 用 `~/Library/Application Support/RuntimeViewer-Debug/
   CommandLineHost/`，读 Debug App（`dev.JH.RuntimeViewer`）的选项；Release 构建用不带后缀的目录
   和 `com.JH.RuntimeViewer`。两套互不相见，`swift build` 默认是 Debug。
3. **host 会自己退出**。没有连接也没有在途命令持续 600 s 后 host 退出，下一条命令再拉起来（重新
   建索引要几秒）。环境变量 `RUNTIME_VIEWER_CLI_IDLE_TIMEOUT` 改默认值（秒，`0` 表示不退出），
   `host run --idle-timeout` 对前台 host 同样有效。
4. **只服务同一用户**。socket 文件权限 `0600`，host 还会核对对端 uid；别指望跨用户共享一个 host。
5. **`--json` 时 stdout 只有一个 JSON 文档**。成功是结果模型本身（字段名与 MCP 的
   `MCPRuntimeTypeInfo` 对齐：`name` / `displayName` / `kind` / `imagePath` / `imageName`），失败
   是 `{"error":{"code":…,"message":…}}`。进度与警告一律走 stderr。交叉引用、符号化与函数清单的每一行与 MCP
   工具的同名字段一致（都来自 `RuntimeCrossReferenceRow` / `RuntimeAddressSymbolicationRow` /
   `RuntimeFunctionRow`；`disassemble` 的 `text` 就是 MCP `Disassemble` 返回的 `text`），地址一律
   是十六进制字符串；`isComplete` 为 `false` 表示 `--limit` 截断或被中止。
6. **退出码**：`0` 成功；`1` 命令失败（错误码见 stderr 或 JSON 的 `error.code`）；`64` 参数错误；
   `69` 没有 host 且拉不起来（或 `--no-spawn` 时没有 host）。
7. **协议版本不匹配时**：host 是独立进程就会被自动换掉（客户端先请它退出、等它真正退出，必要时
   `SIGTERM`，再拉起新的）；host 是 RuntimeViewer App 则报错，请更新 App 或工具。当前协议版本 8
   （`callers` / `callees` / `references` / `symbolicate` 是 3 新增的，`functions` / `disassemble` 是 4 新增的，`disassemble --compact` 是 5 新增的，本机 DriverKit cache 来源 `driverkit` / `SourceKind.driverKit` 是 6 新增的，本机 KernelCache 来源 `kernel` / `SourceKind.kernel` 与 C++ 查询/导出选项是 7 新增的，本机 ExclaveKit 共享缓存来源 `exclavekit` / `SourceKind.exclaveKit` 是 8 新增的——7 版客户端解不出含它的 `sources`，7 版 host 解不出 `--source exclavekit`，所以升了版本）。
   落到 `SIGTERM` 这一步时，只会发给**与 `host.json` 记录相符**的 pid——握手里报的那个 pid 只是
   一面之词，不足以据此对任何进程发信号。
8. **`--timeout` 覆盖整条调用**，包括等 `host.lock`、拉起 host、等它应答（含它 accept 了却迟迟
   不握手的情况），`host status` / `host stop` / `host restart` 同样受它约束。它是脚本可以依赖的
   上限，不只是发送阶段的上限。
9. **注入记录按 Debug / Release 分开**。沙盒进程的注入记录在
   `~/Library/Application Support/RuntimeViewer[-Debug]/injected-socket-endpoints.json`，同一配置的 App
   与 host 共用一份；XPC 端点注册表在 helper daemon 里，而 Debug 与 Release 连的本来就是不同的 daemon。
   host 启动时重连记录里的进程，`detach` 会从记录里删掉它。2026-11-17 之前沙盒进程的记录不分配置，
   Debug 与 Release 会接走、或删掉对方注入的进程（体检 CA.16）。
10. **同一时刻只有一个进程做 Bonjour 客户端与注入者**：App 在跑就是 App，否则是独立 host。独立 host
   不广播自己、不共享引擎；只做客户端。

## CLI host 的生命周期

目录 `<Application Support>/RuntimeViewer[-Debug]/CommandLineHost/`（环境变量
`RUNTIME_VIEWER_CLI_HOST_DIRECTORY` 可改）里有：

| 文件 | 作用 |
|---|---|
| `host.sock` | 监听的 Unix domain socket，`0600` |
| `host.pid` | host 存活期间持有的独占 `flock`；第二个 host 拿不到就退出 |
| `host.lock` | 客户端发现没有 host 时先拿这把锁再拉起，保证并发的客户端只拉起一个 |
| `host.json` | `{processIdentifier, kind, version, protocolVersion, startedAt, socketPath}`；只有写过它的那个 host 会在退出时删它（沿用 0006 的守卫） |
| `host.log` | 客户端后台拉起的 host 的 stdout / stderr |

客户端的拉起序列：`connect` → 失败（`ENOENT` / `ECONNREFUSED`）→ 对 `host.lock` 取独占锁 → 再
`connect` 一次（别的客户端可能刚拉起）→ 仍失败才 `posix_spawn` 自己的可执行文件跑 `host run`
（新会话、stdio 重定向到 `host.log`、除三个标准描述符外全部 close-on-exec）→ 每 100 ms 试连，
最多 10 s → 释放锁。

`host stop` 和 App 接管走同一条路：host 不再接受新连接、删掉 socket 文件、等在途命令跑完、回
ack、退出。等待期间新命令得到 `hostBusy`。

## App 优先与接管

RuntimeViewer App 启动时（`CommandLineHostController.start()`，`applicationDidFinishLaunching` 里一行）
自己充当 host：

1. 连 `host.sock`。连不上就直接绑定。
2. 对方 `Welcome.hostKind == .standalone`：发 `shutdownHost(.applicationTakeover)`，等它排空在途命令并
   退出（最多 5 s；socket 消失且进程不在才算退出，超时按 `host.json` 里的 pid 发 `SIGTERM` 再等 2 s）。
   对方协议版本太旧而握手失败时，直接按 `host.json` 的 pid 发 `SIGTERM`。
3. 对方已经是 `.application`（另一个 App 实例）：本实例不充当 host，只记日志。
4. 用 App 自己的 `RuntimeEngineManager`（`.application` 配置）跑同一个 `CommandLineHostServer`，
   `kind: application`、不空闲退出；`--options app` 此时读 App 内存里的实时设置而不是文件。

App 退出（`applicationWillTerminate`）时同步删掉自己写的 `host.sock` 与 `host.json`；下一条命令再拉起
独立 host，已注入的进程由它经注册表重连。接管的几秒窗口里，客户端遇到掉线会按契约 4 重试一次只读命令。

`host status` 能看出谁在服务：`Kind: application` 或 `standalone`。

### 手动验证清单

自动化测试用进程内 host 与打桩的注入器覆盖了解析规则、attach 的记账与接管的握手；下面这些要在装了
helper daemon 的机器上手动跑：

1. App 未运行：`sources` 列出 `local`，装了 helper 且能找到 App 包时含 `catalyst`。
2. `attach <pid>`（例如 Finder）后 `interface NSObject --source pid:<pid> --image libobjc.A` 可用，
   `sources` 的本机分组里出现该进程；`detach <pid>` 后它消失。
3. 启动 App：几秒后 `host status` 的 `Kind` 变为 `application`，`sources` 能看到 App 里的引擎（含
   App 里 attach 的进程与 Bonjour 对端）；`host.log` 里旧 host 记录 `Shutdown requested (applicationTakeover)`。
4. 退出 App：下一条命令拉起独立 host，`pid:` 来源经重连仍可用。
5. 有 Simulator 时：`attach <模拟器进程 pid>` 输出 `engine:<id>`，`sources` 在设备分组里列出它。

## 已知的坑

- **`__C` 类型的第一次解析要等**：宿主机有对应 SDK 时，接口里的 `__C.X` 印成真实模块与 Swift 名，ObjC 头文件标出 SDK 的
  `NS_SWIFT_NAME` / `NS_REFINED_FOR_SWIFT`（SDK 类型索引，见 MachOSwiftSection 的提案 `swift-type-indexing-package`）。
  命令行总是等索引就绪再打印：某个 SDK 模块第一次用到时要生成它的接口，UIKit 约两分钟，之后有缓存。没有 SDK 的
  （只装 Command Line Tools 时的 iOS 镜像、设备、注入的进程）照旧印 `__C.`。

- **socket 路径有 104 字节上限**（`sockaddr_un`）。默认目录在多数机器上 80 多字节；用户名很长时
  会报 `Socket path is longer than 103 bytes`，用 `RUNTIME_VIEWER_CLI_HOST_DIRECTORY` 指到短一点
  的目录（例如 `/tmp/rvcli`）。
- **`images` 不带 `--loaded` 会很长**（共享缓存里几千个镜像）。配 `--query` 用。
- **`specialize` 只支持叶子候选**。候选本身是泛型（`--list` 里标了 `generic`）时，命令行没法再
  给内层参数，请在 App 里做。
- **一次连接掉线只重试一次，且只重试只读命令**。`export`、`attach`、`detach` 不重试：前者已经在写
  文件，中者已经在注入，后者在换上来的 host 上可能还没重连到目标。
- **`sources --wait` 的提前返回条件是「3 s 没变」**。`--wait` 不超过 3 s 时会等满；一个对端刚被发现
  就返回的话，它的 `isConnected` 可能还是 `no`，再跑一次即可。
- **`detach` 一个 Bonjour 对端只是断开连接**，浏览器随后可能重新发现并重连；它的用途是 Simulator
  里注入的进程。
- **Debug 工具与 Release App 同时跑**：两者的 host 目录与 App 包各自成对、互不接管，但独立 host 会
  把正在跑的 Release App 当成一个 Bonjour 对端并镜像它的引擎（GUI 里第二个 RuntimeViewer 实例也是
  这样）。要避免就用 Release 构建的工具。
