# 使用指南：Tuist 开发 workspace

- **面向**: 在本仓库做日常开发、想让第三方依赖走二进制缓存的人；改原生工程的 target、依赖、嵌入方式或构建设置的人（同步规则）
- **对应提案**: [0053](../Evolutions/0053-tuist-coexistence.md)；本地依赖模式见 [0082](../Evolutions/0082-tuist-local-dependencies.md)；增删文件后自动重新生成见 [Tuist workspace 随本地包的文件增删自动重新生成](../Evolutions/0119-tuist-watch.md)；Debug 下三方包开优化见 [Debug 构建给三方包开优化](../Evolutions/0120-optimized-debug-dependencies.md)；Debug 下我们 target 的部署版本见 [Debug 构建里我们的 target 以 Swift 6.0 运行时为最低系统](../Evolutions/0126-debug-concurrency-thunk-deployment-floor.md)；它算官方构建、带交叉引用见 [交叉引用只进官方构建](../Evolutions/0134-cross-references-official-builds-only.md)
- **最后更新**: 2026-12-22

`RuntimeViewer-Tuist.xcworkspace` 是构建 macOS App 的第二条路，只供日常开发。它由
`./TuistScript.sh` 用 Tuist 生成，和原生工程用同样的 target、同样的源码、同一批
`Configurations/` 下的 xcconfig；差别在于约 80 个第三方依赖取自本机的 Tuist 二进制缓存，只编一次，
四个本地包（`RuntimeViewerCore` / `RuntimeViewerPackages` / `RuntimeViewerMCP` /
`RuntimeViewerCommandLine`）照常是源码、可跳转可编辑。

**MachOSwiftSection、MachOObjCSection、MachOKernelCache、MachOExclaveKit、swift-disassembler、swift-semantic-string、swift-type-indexing、MachOKitExtensions
这八个第三方包不进缓存，始终从源码编。**
它们经常跟着本仓库一起改，pin 动得勤，放进缓存就得一次次重新预热，缓存里也越积越多旧版本。除了彼此，没有别的第三方包
依赖它们，所以其余缓存照常命中。名单在 `Tuist.swift` 的 `sourceDependencyTargetNames`，包名在 `TuistScript.sh` 的
`SOURCE_DEPENDENCIES`。

**Tuist workspace 是官方构建，带交叉引用、kernelcache 与 Exclave 支持。** 交叉引用基于私有包 swift-disassembler（`SwiftDisassembler` trait），kernelcache 与非 RTTI 内核 C++ 支持基于私有包 MachOKernelCache（`MachOKernelCache` trait），ExclaveCore / ExclaveKit 支持基于私有包 MachOExclaveKit（`MachOExclaveKit` trait），三个 trait 均默认关闭。`Tuist/Package.swift` 给四个本地包的路径依赖都带上这三个 trait，与原生的
Debug、Distribution、Local workspace 收录的 `RuntimeViewerOfficialBuild` 包做的事一样；另外三个包只把它们转交给
RuntimeViewerCore，也要打开，它们核对转交是否生效的测试才与 Core 一致。Tuist 4.210.0 自己把打开的 trait 写进对应包
target 的 `SWIFT_ACTIVE_COMPILATION_CONDITIONS`，并只链接在已打开的 trait 下依赖的 product，所以不用在 `targetSettings`
里补 trait 的宏（下文 `check` 第 4 项管的是另一回事：以 trait 为条件的 `.define` 之类设置）。没有三个私有仓库读权限的机器生成不了这个 workspace，只能编开源的 `RuntimeViewer.xcworkspace`（根 `AGENTS.md`「Official and open-source builds」）。

实测（Xcode 27，完整 App，按 `RunScript.sh` 的参数从空的 DerivedData 构建 Debug）：不用缓存 504 秒，走缓存
155 秒；预热一次约 8 分钟。没有预热过的 Debug-arm64e 与 Release 从源码编，分别约 9 分钟和 18 分钟（这两套配置下
包要多编一个 arm64e 切片，见「已知的坑」）。这些数字是上面这几个包还在缓存里时测的；现在从空的 DerivedData 构建要多编
它们（MachOSwiftSection 约占全部编译任务的 13%），没有重新实测。

**Debug 与 Debug-arm64e 下第三方包按 `-O` 整模块编译，四个本地包的 target 按 `-Onone` 编**，与 `RunScript.sh` 一致：
索引、建语料、准备交叉引用的时间几乎都花在第三方的 MachO 库里，不优化要慢一个数量级。设置写在 `Tuist/Package.swift`
（`baseSettings` 的 Debug 两项开优化，`localPackageTargetSettings` 给本地包写回 Debug 的设置，写法的来由见「已知的坑」）；原生构建那一份是
`Configurations/OptimizedDependencies.xcconfig`，两边要一起改。在本地依赖模式下，从本地检出编的上游库也算第三方包、
按整模块编译；常改的库例外，按文件增量编译，改一个库不用把整个库按 `-O` 重编。哪些库算常改写在
`Configurations/IncrementalLocalDependencies.txt`（与 `RunScript.sh` 共用），只想这一条命令换名单，就在命令前加
`TUIST_INCREMENTAL_DEPENDENCIES=MachOSwiftSection,MachOObjCSection`（空值表示一个都不增量）。脚本从这些库的清单读出
target 名交给 `Tuist/Package.swift`（`incrementalUpstreamTargetSettings`），换了名单要重新 `generate`。
要在 lldb 里单步进第三方包，每条命令前加 `TUIST_UNOPTIMIZED_DEPENDENCIES=1`；二进制缓存把两种设置的产物分开存，
第一次切换时先带着变量 `warm` 一次，切回来不带变量再 `warm`（缓存里已有就只是生成）。

**发版、CI、`RunScript.sh`、`ArchiveScript.sh` 和其余脚本只走原生工程**，Tuist 这边出问题不影响
它们。生成的工程文件都在 `.gitignore` 里，不提交。

## 第一次使用

```bash
mise install                                 # 装 mise.toml 钉的 Tuist（4.210.0）
./TuistScript.sh warm                        # 解析依赖 → 把第三方依赖编进缓存 → 生成 workspace
open RuntimeViewer-Tuist.xcworkspace
```

**Xcode 版本要和原生锁文件解析时用的一致**（`next` 上是 Xcode 27）。脚本和 Tuist 都用
`DEVELOPER_DIR` 或 `xcode-select` 选中的那个；不是默认那个时：

```bash
export DEVELOPER_DIR=/Applications/Xcode-27.0.app/Contents/Developer
./TuistScript.sh warm
```

打开 workspace 也用同一个 Xcode。原因：有些包按 Swift 版本选用不同的 `Package@swift-x.y.swift`
清单，换个 Xcode 解析出的是另一组包（实测 Xcode 26.6 解析出 `xctest-dynamic-overlay` 1.13，
Xcode 27 解析出 `swift-issue-reporting` 2.1），锁文件就和原生的对不上了；二进制缓存也按 Xcode
版本分开。

## 日常用法

| 要做的事 | 做法 |
|---|---|
| 编辑、构建、运行 | Xcode 里 scheme `RuntimeViewer macOS`，配置 Debug |
| 跑测试 | scheme `RuntimeViewer Tests`：四个本地包的全部测试 target 加 `RuntimeViewerSourceEditorBridgeTests` |
| 命令行构建（同 `RunScript.sh` 的参数） | `./TuistScript.sh build [--configuration Debug-arm64e] [--launch]` |
| 本地包里增删了源文件 | 开着 `./TuistScript.sh watch` 就不用管；没开就 `./TuistScript.sh generate`（Tuist 转换包时按 glob 展开文件；只改已有文件不用）。见下文「增删文件后自动重新生成」 |
| 改了某个 `Package.swift`（依赖、target、设置） | 同上，watch 会替你跑，没开就 `./TuistScript.sh generate`；清单变了，它先自己重新 `install` |
| 依赖升级 | `./UpdatePackagesScript.sh`（顺带跑一次 `./TuistScript.sh install`），再 `./TuistScript.sh warm`（只重编变了的）；只动了那八个从源码编的包时，`generate` 就够了 |
| 让另一个第三方包也从源码编 | 它的库与宏 target 加进 `Tuist.swift` 的 `sourceDependencyTargetNames`，它的 checkout 目录名加进 `TuistScript.sh` 的 `SOURCE_DEPENDENCIES`，再 `generate`。先确认没有留在缓存里的第三方包依赖它：那种情况 Tuist 怎么处理没有实测 |
| 换了 Xcode 版本 | `./TuistScript.sh warm` |
| 要在 lldb 里单步进第三方包 | `TUIST_UNOPTIMIZED_DEPENDENCIES=1 ./TuistScript.sh warm`，之后的命令都带这个变量；切回优化时不带变量再 `warm`。见上文 |
| 本地依赖模式下换一批库按增量编 | 长期换就改 `Configurations/IncrementalLocalDependencies.txt`；只这一次就 `TUIST_INCREMENTAL_DEPENDENCIES=MachOSwiftSection,MachOObjCSection ./TuistScript.sh generate`。见上文 |
| 换钉住的 SourceEditor 版本 | `./UpdateSourceEditorScript.sh [<版本>]`：换版并下载，之后在 Xcode 里直接编，不用重新生成 |
| 同时改 MachO 那几个上游库 | `./TuistScript.sh generate --local-dependencies`，之后的命令沿用；用完 `generate --remote-dependencies` 切回。见下文「用本地检出的上游库」 |
| 改了原生工程的结构或设置 | 同批更新 Tuist 描述，提交前 `./TuistScript.sh check`（见下文） |

**`generate`、`warm`、`build`、`check` 都先跑 `FetchSourceEditorScript.sh`**，把钉住的重建版 SourceEditor
下载到位，和 `RunScript.sh` 编之前做的一样。取不到（没装 `gh`、没登录、没有私有仓库的权限）就提示一句照常往下走，
App 用内置的文本视图显示接口。在 Xcode 里编也一样：桥接 target 的第一个阶段（`fetchSourceEditorFrameworks`）
按所编的平台跑同一个脚本，下载的不是钉住的那一版就换掉，下不了只报 warning，所以别人换了版本以后拉下来直接编即可。

缓存按配置分开预热：Debug 是默认；要在命令行编 Debug-arm64e 就先
`./TuistScript.sh warm --configuration Debug-arm64e`，否则第三方依赖会从源码编。

**生成出的工程只链接一套配置的缓存。** Xcode 里开着的 workspace 是按 Debug 生成的，拿它编 Debug-arm64e
会失败：Debug 缓存里的第三方库只有 arm64 与 x86_64，实测报的是不相干的
`cannot find 'SMGCopyAnswerAsString' in scope`。`build` 与 `check` 先按自己要编的配置生成，结束时不管成败再按
Debug 生成回来；`warm` 收尾也生成 Debug。要在 Xcode 里编别的配置，先
`./TuistScript.sh generate --configuration <配置>`，编完用不带参数的 `generate` 回到 Debug。

生成之后，四个本地包目录里各多一个 `<包名>.xcodeproj` 和 `Derived/`。直接在 Xcode 里打开包目录时，
Xcode 可能打开的是这个工程而不是 `Package.swift`；双击 `Package.swift` 不受影响。

**workspace 的导航栏照原生 workspace 排**：四个本地包与 App 工程按 `RuntimeViewer-Debug.xcworkspace` 列出的
顺序放在顶层（Core、Packages、MCP、CommandLine、App 工程、swift-syntax），第三方工程收在 Dependencies 组里。
Tuist 自己没有这个选项，它按路径排序，并以所有工程（依赖也算）的公共父目录为根逐层分组——依赖在
`/Volumes/DerivedData` 下时，公共父目录只剩 `/Volumes`，本地工程就从 `Repositories/Private/…` 一层层嵌套下来。
所以 Tuist 只写一个谁也不打开的 `RuntimeViewer-Tuist-Generated.xcworkspace`（`Workspace.swift` 的名字，Finder 里隐藏），
脚本每次生成之后据它组装 `RuntimeViewer-Tuist.xcworkspace`：按原生的顺序排好 `contents.xcworkspacedata`，复制 Tuist
写的共享 scheme、workspace 设置和 scheme 顺序，**每个文件只在内容变了时才写**。Xcode 对打开着的 workspace 不比较内容，
文件一被改写就问「Use Version on Disk / Keep Xcode Version」，两边写同一个 workspace 时每次生成都会问一次
（[经过](../ResolvedIssues/2026-12-03-tuist-workspace-reload-prompt-on-every-generation.md)）；现在只有工程真的增减时才问。
别打开 `RuntimeViewer-Tuist-Generated.xcworkspace`，也别直接跑 `tuist generate`（Xcode 里的 `Generate Project` scheme
就是这么跑的）：它只更新那个隐藏的 workspace，你打开的那个不跟着变。用 `./TuistScript.sh generate`。

**App 工程的导航栏和 target 顺序照 `RuntimeViewerUsingAppKit.xcodeproj` 排**，也是脚本在每次生成之后改写
`RuntimeViewer-Tuist.xcodeproj` 得来的。Tuist 原样生成的工程把所有目录包在一个 `Project` 组里，列的是它拿到的
那几个 xcconfig 而不是整个 Configurations 文件夹，图标归在 `Resources` 组下，target 按名字排。改写后：

- 原生导航栏里的每一项按它指向的位置找到 Tuist 工程里的对应项，挪到原生的位置；原生有、Tuist 没有的
  （测试计划、旧 service 的目录、Configurations 文件夹、`Recovered References` 组）补上，只供浏览，不进任何
  target。工程文件例外：`RuntimeViewerServer.xcodeproj` 的 target 在这个工程里编，补上它 Xcode 会把它当子工程
  加载，所以它的位置放这些 target 的源码组 `RuntimeViewerServer`。
- 各配置改成经 Configurations 文件夹引用自己的 xcconfig（原生工程也是这样），Tuist 为它们单建的文件引用随之删掉。
- 原生没有的东西留在原生各项之后、保持 Tuist 的样子：服务器的两个 target、依赖的产物、`Frameworks` 里的
  xcframework；引用的依赖工程收进末尾的 Dependencies 组。

脚本写回之前会核对：除了导航栏、target 顺序和 xcconfig 的引用方式，工程里别的内容都没动，每个文件仍指向原处；
有一条不成立就保留 Tuist 原样的工程并给出警告。实测改写前后三套配置下 11 个 target 的 `-showBuildSettings` 逐项相同。
包的四个工程没有改写，仍是 Tuist 的样子（`Project` 组下分 `Sources`、`Tests`、`Derived`）。

## 增删文件后自动重新生成

四个本地包的工程里，源文件是 Tuist 按 glob 一个个写进去的普通 group，不会跟着磁盘变：在 Xcode 之外新建、删除、
改名的文件（agent 写的、切分支或合并带来的），不重新生成就编不进去，删掉的还会报 `Build input file cannot be found`。
在一个终端里开着 watch，就不用再记着跑 `generate`：

```bash
./TuistScript.sh watch        # Ctrl-C 停；每个检出只能开一个
./TuistScript.sh watch --dry-run   # 只打印它盯哪些目录和文件
```

- **盯什么**：四个本地包 `Sources/`、`Tests/` 下有哪些文件（本地依赖模式下换成四个包的 `Sources/` 加上游库检出的
  `Sources/`，那个模式没有包的测试），以及各 `Package.swift`、`Tuist.swift`、`Workspace.swift`、`Tuist/Package.swift`、
  `Tuist/ProjectDescriptionHelpers/`、App 的 `Project.swift` 的内容。只改已有文件的内容不算；隐藏文件和 `~` 结尾的备份
  不算；`.xcassets` 这类 Tuist 当成一个文件的目录，里面的增删也不算。App 工程的 target 是同步文件夹，Xcode 自己跟着
  目录变，不用盯。
- **什么时候生成**：每 2 秒看一次，和上次生成时记下的不一样、并且又过了 2 秒没再变，才跑 `generate`，所以切一次分支
  只生成一次。实测一次 7～9 秒，要先重新解析依赖时（清单变了、头一回）要半分钟到一分钟；完了 Xcode 会重新载入 workspace。
  Xcode 正在编的时候撞上生成，这次构建可能失败，再编一次即可。
- **按什么生成**：按上次生成用的配置（`build` / `check` 收尾后是 Debug，`generate --configuration` 之后是那个配置）和
  记录的依赖模式。watch 不接受这两类参数，要换就照常用 `generate`，watch 跟着走。
- **已是最新就不动**：每次生成（不管是谁跑的）都在 `Tuist/.generated-workspace` 记下配置和当时的文件摘要，watch 拿它
  比较，所以你自己跑过 `generate` 或 `build`，watch 不会再生成一遍。另一个命令正在跑时它先等，跑完再比较。
- **失败**：终端打出最后 20 行并弹一条系统通知，完整输出在 `Products/Logs/Tuist/watch-generate.log`；同样的文件不再
  重试，改一下再试，或者手动 `generate`。
- **命令排队**：同一个检出里一次只跑一个 `TuistScript.sh` 命令，后启动的先说一句
  `waiting for the other ./TuistScript.sh command in this checkout to finish` 再等；不同的 worktree 互不影响。锁文件
  `Tuist/.command.lock` 按检出算，所以用自己 `TUIST_SCRIPT_ROOT` 的 agent 也会和你排队。

## 用本地检出的上游库

同时改 MachO 那几个上游库和本仓库时，Tuist workspace 也能像 `RuntimeViewer-Local.xcworkspace`
（[本地依赖 workspace](LocalDependencies.md)）那样，直接编它们的本地检出，其余第三方依赖照旧走缓存：

```bash
./TuistScript.sh generate --local-dependencies    # 打开；之后不带参数的命令都沿用
./TuistScript.sh generate --remote-dependencies   # 回到锁文件钉住的版本（默认）
```

- **哪几个库、从哪取**：本地 workspace 从检出旁边取的那几个，也就是它的 `group:../<名字>` 成员，现在是
  MachOKit、MachOKitExtensions、MachOObjCSection、MachOSwiftSection、MachOKernelCache、MachOExclaveKit、swift-demangling、swift-disassembler、
  swift-semantic-string、swift-type-indexing；本地 workspace 加了库，这里自动跟上，下一条命令先重新 `install`。默认从检出的上一级目录取，worktree 里就是 `.worktrees/` 下那组链接，与本地
  workspace 相同。打开时设了 `TUIST_LOCAL_UPSTREAM_CHECKOUTS`，就改从它指的目录取：每个库一个子目录，名字与包名
  相同（SwiftPM 按目录名认包）。
- **效果**：`Tuist/Package.swift` 按路径声明这几个库，顶替依赖图里所有按 URL 声明的同名包。它们从本地源码编，
  没提交的改动也算；改已有文件后在 Xcode 里直接编就生效，不用重新生成。MachOKit 与 swift-demangling 也改从源码编，
  这几个库的编译警告照常显示。
- **模式会记住**：记在 `Tuist/.local-dependencies`（已忽略），之后不带参数的 `install`、`generate`、`build` 都沿用；
  每条命令开头都打印当前用的是哪种依赖。
- **什么时候重新解析**：两种模式各有一份依赖 checkout（见「存放位置」），但共用 `Tuist/Package.resolved`。
  脚本每次 `install` 后记下模式，以及这几样内容的摘要：`Tuist/Package.swift`、四个本地包的 `Package.swift`、
  Debug workspace 的锁文件，本地模式下再加本地取的是哪几个库和它们各自的 `Package.swift`。之后的命令发现模式或摘要
  不同，就先重新 `install`。所以切换模式、库的清单加了依赖或 target、本地 workspace 加了库，都不用手动 `install`；
  增删源文件只要 `generate`。本地模式下锁文件比对跳过这几个库。
- **切换模式后构建目录里可能留下空壳产物**：有的包在一种模式下取自二进制缓存，在另一种模式下从源码编，两边的产物
  写进同一个构建目录——Xcode 给这个 workspace 的 DerivedData，以及 `build` 用的 `Work/<checkout>/DerivedData/`
  （见「存放位置」）。切换后的第一次构建会把旧模式的产物当过期文件删掉，却不一定重新生成：2026-11-30 从远程模式切到
  本地模式后，模拟器那份 `Ccapstone.framework` 只剩头文件，模拟器载荷链接时报 `ld: framework 'Ccapstone' not found`，
  构建日志里有 `Removed stale file …/Ccapstone.framework`。切换后报某个 framework `not found`，就在 Xcode 里
  Product › Clean Build Folder（`build` 则删掉它的 DerivedData）；只涉及一两个包时，删掉构建目录里那个包的
  `Build/Intermediates.noindex/<工程名>.build/` 和 `Build/Products/` 各平台目录下它的 framework 也行，不必全量重编。
  脚本切换模式时会打印这条提醒。
- **`warm` 与 `check` 总在远程模式下做**，做完按记住的模式重新生成：其余第三方依赖的二进制两种模式通用，`check`
  对照的原生工程用的也是钉住的版本。在本地模式下跑它们，前后各要重新解析一次依赖。
- **没有包的测试**：这个模式下不映射四个本地包的测试 target，也没有 `RuntimeViewer Tests` scheme。Tuist 的
  `includeLocalPackageTestTargets` 对所有按路径声明的包一视同仁，打开就会连这几个库的测试一起映射，其中
  MachOSwiftSection 的 `SwiftSectionCommandTests` 依赖可执行 target，Tuist 不支持。要跑测试，切回远程模式，或用
  原生的本地 workspace。
- **写进库目录的文件**：Tuist 会在每个按路径声明的包目录里生成 `<包名>.xcodeproj/` 和 `Derived/`。脚本把这两项写进
  那个仓库的 `info/exclude`（只在本机，不提交），`git status` 里看不到；切回远程模式时删掉 `<包名>.xcodeproj/`，
  之后用 Xcode 打开那个库的目录，打开的仍是它的 `Package.swift`。`Derived/` 留着。git 跟踪着 `<包名>.xcodeproj`
  的库，脚本不会让 Tuist 覆盖它，直接报错。
- **同一时刻只让一个检出用这组库**：生成进库目录的工程属于生成它的那个检出。MachOSwiftSection 的 Tuist 开发
  workspace（它的 `./TuistScript.sh`）也往同样的检出里生成工程——它自己的检出总是，本地模式下还有上游那几个库——
  所以两个脚本共用一份占用记录：被占检出的 git 目录里写 `tuist-generated-project-owner`（占用者路径、在占用者那里
  释放它的命令、生成进来的工程名），占用者在自己的 `Tuist/.claimed-checkouts`（已忽略）里列出手里的检出，列着才算
  有效。另一个检出（本仓库的另一个 worktree，或 MachOSwiftSection 的检出）占着某个库时，打开本地模式会报错，并给出
  在那边要跑的释放命令：本仓库的是 `./TuistScript.sh generate --remote-dependencies`，MachOSwiftSection 的是
  `./TuistScript.sh release`。旧版脚本写的 `runtimeviewer-tuist-local-dependencies` 记录仍然认，下次占用时换成新记录。

## 必须遵守的约定

1. **App 只能用 `RuntimeViewer macOS` scheme 构建。** 模拟器注入载荷和 Catalyst 插件不是任何
   target 的依赖（原因见「已知的坑」），由这个 scheme 按固定顺序先编，再由 App 的拷贝阶段放进包里。单独构建
   App target，拷贝阶段会报文件不存在。
2. **构建设置写在 xcconfig 里，不写在工程文件里。** 两边的 target 都从 `Configurations/<target>/`
   取设置（daemon 在 `Configurations/LaunchDaemon/`，AppKit 工程级在
   `Configurations/RuntimeViewerUsingAppKitProject/`）。不要用 Xcode 的 Build Settings 编辑器或
   target 的 General 页改设置：它们把值写进工程文件的 target 层，盖过 xcconfig，Tuist 那边看不见。
   发版改版本号只改 `Configurations/Version.xcconfig`；daemon 的名字只在
   `Configurations/ServiceName/<配置>.xcconfig` 里。
3. **改原生工程的 target、依赖、嵌入方式或设置的提交，同批更新 Tuist 描述**
   （`RuntimeViewerUsingAppKit/Project.swift`、`Tuist/Package.swift`、`Workspace.swift`、
   `Tuist/ProjectDescriptionHelpers/LocalPackages.swift`、`Tuist.swift`），提交前 `./TuistScript.sh check`
   通过。
4. **`Tuist/Package.resolved` 不提交（已忽略），版本跟着原生锁文件走。** `./TuistScript.sh install` 每次都先把
   Debug workspace 的锁文件拷过来当初值再解析，所以它钉的就是原生锁文件的版本；`UpdatePackagesScript.sh` 更新完
   Debug workspace 后会顺带跑这一步。解析完与原生的不一致（`install` 结束时与 `check` 都会报），多半是 Xcode
   不对（见上文）。
5. **Tuist workspace 不用来归档或发版。**

## `check` 查什么

`./TuistScript.sh check` 先重新生成 workspace，再逐项核对，任何一项不符就以非零退出码结束并列出原因：

> 原生工程存成 Xcode 27 的 `project.xcproj` 格式（见提案
> [0109](../Evolutions/0109-xcode27-project-format.md)）。`check` 与生成后照原生
> 工程重排导航栏，都经 `Tuist/ReadNativeProject.py` 读原生工程：它把 `project.xcproj` 换算成 `plutil` 读
> `project.pbxproj` 得到的那种对象表；工程里仍是 `project.pbxproj` 时直接交给 `plutil`。两种格式都认。

1. **设置的接线**（读工程文件，不编译）：原生工程里对应的 target 和 AppKit 工程级在工程文件里一项设置都
   没有；Tuist 工程的每个 target、每个配置引用的 xcconfig 与原生的相同；Tuist 在 target 层只写了已知的
   几类键（交还给 xcconfig 的 `${inherited}`、产物名、Tuist 链接依赖用的 search path 与 flags 且都以
   `$(inherited)` 开头、少数只属于 Tuist 的设置）；`RuntimeViewerServer.xcodeproj` 与 AppKit 工程的
   工程级设置有差别的键，两个载荷 target 的 xcconfig 都自己给出了值（Tuist 工程里它们处在 AppKit 的工程级
   之下）；Tuist 工程的每个 target 都带 `-ObjC`（见「已知的坑」）。
2. **target 名单**：四个本地包的非测试 target（加 Tuist 为带资源的 target 生成的 `<包>_<target>`）与
   `Tuist.swift` 的 `localPackageTargetNames`、helpers 里的名单一致；`SOURCE_DEPENDENCIES` 那八个第三方包的库与宏
   target 与 `sourceDependencyTargetNames` 一致（读它们 checkout 里的清单），且别的依赖没有同名的 target——缓存例外
   按名字匹配所有包，同名的会被一起留成源码；测试 target 都在测试 scheme 里；三个只给 macOS App
   用的包的 product 都声明成了 macOS；macOS 最低版本声明在 14 以下的包，测试 target 的部署版本抬到了 14.0；
   每个测试 target 都带 `-ObjC`。
3. **锁文件**：两份锁文件逐条一致，LookInside-Release 除外（见「与原生构建的已知差异」）。
4. **trait 宏**：按 SwiftPM 的规则从 `Tuist/Package.swift` 推算每个依赖开启了哪些 trait，凡是开启的
   trait 才定义的宏，都要在 `Tuist/Package.swift` 的 `targetSettings` 里补上（Tuist 会丢掉只以 trait
   为条件的设置）。
5. **`--build`（可选，慢）**：用两个 workspace 按 `RunScript.sh` 的参数各编一次 App，比较包内文件清单、每个
   Info.plist 的值、每个可执行文件的平台、架构、签名 identifier、entitlements 与定义的 ObjC 类（静态链接漏掉的
   代码不会让链接失败，只会在运行时出事，比的就是这个）。Catalyst 插件版式不同，
   只比它的可执行文件和关键 Info.plist 键；第三方包的产物按「已知差异」一节放宽。Debug 配置下还扫描两份构建里
   我们自己 target 上次链接的目标文件（按各自的 `*.LinkFileList`），不许定义任何异步的向后部署 thunk（见「已知的坑」里的部署版本一条）。

常见报错的意思：

| 报错 | 处理 |
|---|---|
| `… sets X in the project file` | 有人在 Xcode 里改了设置。把值挪进它说的那个 xcconfig，工程文件里删掉 |
| `Target … has no counterpart …` | 原生工程加了 target 而 `Project.swift` 没跟上（或反之） |
| `… localPackageTargetNames: X is missing` | 本地包加了 target：`Tuist.swift` 与 `LocalPackages.swift` 两处都加上 |
| `… sourceDependencyTargetNames: X is missing` | 从源码编的八个包之一加了 target：加进 `Tuist.swift` 的 `sourceDependencyTargetNames`，不加它就进缓存 |
| `the cache exception X is no longer a target …` | 名单里的 target 被删了或改了名：从 `Tuist.swift` 里删掉或改名 |
| `… X is also a target of …` | 别的依赖有同名 target。例外只能按名字写，两个会一起从源码编：接受的话给 `check` 加一条豁免，否则就得给其中一个改名 |
| 锁文件不一致 | 用原生锁文件那个 Xcode 跑 `./TuistScript.sh install` |
| `… is missing from Tuist/Package.swift's targetSettings` | 某个依赖开启了新的 trait 宏，照 Capstone 的写法补进 `targetSettings` |
| `… lacks -ObjC` / `… leaves out N Objective-C class(es)` | 有 target 没带 `-ObjC`：新 target 走 `targetSettings`、新测试 target 进 `LocalPackages.testTargetNames` 就会带上 |
| `… define async back deployment thunks` | 我们某个 target 在 Debug 下低于 macOS 15.0 / iOS 18.0 / tvOS 18.0 / visionOS 2.0，又调用了向后部署到 Swift 6.0 的并发 API：原生 target 查 `Configurations/OptimizedDependencies.xcconfig` 是否覆盖到它（名字不以 `RuntimeViewer` 开头的要自己加行），本地包 target 查 `Tuist/Package.swift` 的 `debuggableSettings`。报出的目标文件属于已删或改名的 target 时，是 `Check-*` 构建目录里的残留：删掉那个目录再跑 |
| `… needs MACOSX_DEPLOYMENT_TARGET 14.0` | 某个本地包把 macOS 最低版本降到了 14 以下：照 Core 的写法在 `localTestTargetSettings` 里给它的测试 target 抬部署版本 |

## 存放位置

`/Volumes/DerivedData` 挂载时，全部放在 `/Volumes/DerivedData/RuntimeViewer/Tuist/` 下；没挂载时放在
仓库内（`Tuist/.build/`、本地依赖模式的 `Tuist/.build-LocalDependencies/`、`DerivedData/Tuist/`，都已忽略）。
`TUIST_SCRIPT_ROOT` 可以指定别处。

| 目录 | 内容 | 大小 |
|---|---|---|
| `Cache/` | Tuist 的二进制缓存与清单缓存，所有 checkout 共用（按内容寻址） | 每套配置、每个 Xcode 版本约 1.5 GB |
| `Dependencies/<checkout>/` | 依赖的 checkout 与 git 镜像，每个 checkout 一份 | 约 3.6 GB |
| `Dependencies/<checkout>-LocalDependencies/` | 本地依赖模式的那一份，用过这个模式才有 | 约 3.6 GB |
| `WarmScratch/<checkout>/` | 预热时的临时构建目录，每次预热前清空 | 预热期间 |
| `Work/<checkout>/` | `build` 与 `check` 的 DerivedData、`check` 的中间文件，上次解析依赖用的模式，本地模式读库清单的中间文件 | 视构建而定 |

`<checkout>` 是 checkout 目录名加路径的短 hash，同名的两个 worktree 不会混用。想从头来：删掉
`Dependencies/<checkout>/` 后 `install`，删掉 `Cache/` 后 `warm`。

检出里的 `Tuist/` 下另有几个本机文件，都已忽略：`.local-dependencies`（本地依赖模式的目录）、`.claimed-checkouts`
（本地模式占用的上游库检出）、`.command.lock` 与 `.watch.lock`（命令排队与 watch 的锁）、`.generated-workspace`
（上次生成用的配置与文件摘要）。后三个删掉没有坏处：锁会重建，没有记录时 watch 再生成一次。

脚本的日志在仓库内的 `Products/Logs/Tuist/`（已忽略），watch 每次生成的完整输出在其中的 `watch-generate.log`。Tuist 命令（`install`、`generate`、`cache warm`）的输出
原样显示在终端，同时记进日志——在终端里经 `script` 运行，颜色与直接跑 Tuist 一样；`xcodebuild` 的输出只记进日志，
失败时终端只显示错误摘要。

Agent 运行时用 `TUIST_SCRIPT_ROOT=/Volumes/DerivedData/Agents.noindex/<agent>/Tuist`，并经
`queued-build` 运行脚本。

## 与原生构建的已知差异

- Catalyst 插件（App 的 `Contents/PlugIns/` 里那一份，Catalyst helper 与 Catalyst XPC service 都加载它）是
  framework 版式（`Versions/A`），不是平铺的 bundle；两个外壳按路径加载，行为不变。
- Catalyst 插件在 Debug 与 Debug-arm64e 下只编当前架构（原生编全部架构）；原因见下一节。
- 模拟器载荷和插件靠 scheme 的固定顺序先编，不是 target 依赖。Xcode 会提示固定顺序已弃用，已用
  `DISABLE_MANUAL_TARGET_ORDER_BUILD_WARNING` 关掉。
- daemon 由构建阶段脚本拷进 `Contents/Library/LaunchServices/` 并重签名，原生是 Copy Files 阶段。
- 第三方包的 `.strings` 复制时不做校验，与 Xcode 自带的 SwiftPM 集成一致。
- 包的 target 是 Tuist 生成的普通 Xcode target（UIFoundation 与 swift-onboardingkit 的 Swift target 是静态库，其余默认静态
  framework），原生构建里是 SwiftPM 的产物、每个 target 整块链接。这里靠 `-ObjC` 把定义了类型、extension 或
  ObjC 类的成员都拉进来（见「已知的坑」），只剩没人引用、也不定义类型的成员不进 App（两个符号语言注册例外，
  整块链进去）；构建目录的布局也不同。
- `Tuist/Package.swift` 把三个只给 macOS App 用的本地包的 product 声明成 macOS，原生 workspace 里它们
  按包声明支持全部平台。
- **LookInsideServer 在这里始终是发布版**：`Tuist/Package.swift` 按 URL 声明 LookInside-Release，App 嵌入它的
  `LookInsideServer.framework`。原生 workspace 在本机有 LookInside 单仓的本地覆盖版时改用它，从源码编、静态链进 App，
  原生锁文件里也就没有这条 pin（见[本地依赖 workspace](LocalDependencies.md)「LookInside-Release」一节）。所以 `check`
  比锁文件时跳过它，`check --build` 把这个 framework 算作只有 Tuist 版才有的产物。RuntimeViewerPackages 的清单也
  声明了它，但那里没有 target 用它，而在 Tuist 的依赖图里这个包不是根，SwiftPM 不解析这种依赖，所以根清单要自己声明。
- **第三方包的产物形态不同**（2026-10-10 用 Xcode 27 两边各编一次 Debug、Debug-arm64e、Release 对比，自家产物全部一致，
  连每个可执行文件定义的 ObjC 类都一样，差别都在这里）：
  RxSwift 在 Tuist 里是动态 framework（`Contents/Frameworks/RxSwift.framework`），原生是静态链接、隐私清单放在
  `RxSwift_RxSwift.bundle`——这个包同时声明了一个动态 product，Tuist 因此把 target 编成动态的；第三方包资源
  bundle 的 Info.plist 由 Tuist 生成，`CFBundleIdentifier` 写法不同、多了版本号与版权两个键（代码按名字找这些
  bundle，不受影响）；第三方动态 framework 的切片与标识符也不同。`check --build` 对这三类只比是否存在，比 ObjC 类时
  把 RxSwift 的类算在它自己的 framework 里。

## 已知的坑：清单里那些看着奇怪的写法

都是为了绕开 Tuist 4.210 的行为，改之前先看这里。

- **三方包的 `SWIFT_OPTIMIZATION_LEVEL` 与 `SWIFT_COMPILATION_MODE` 写在工程层，target 层不写**（`Tuist/Package.swift` 的
  `thirdPartyDefaultSettings`）：Tuist 给每个包 target 套 recommended 默认设置，在 target 层写 Debug `-Onone`、增量编译，
  Release `-O`、整模块，盖过工程层的值；只在 `baseSettings` 里写 `-O`，GCC 优化级别生效、Swift 的却还是 `-Onone`。所以
  三方包的默认设置排除这两项，工程层把三套配置的值都写明。`targetSettings` 里有条目的 target 用条目自己的默认设置、
  不用 `baseSettings` 的，所以给三方 target 加条目要经 `thirdPartyTargetSettings(base:)`（Capstone、Ccapstone 是这样；
  本地依赖模式下名单里的上游库经 `incrementalUpstreamTargetSettings(base:)`，同样排除这两项，另在 Debug 下写回增量编译）；本地包的 target 照常用 recommended，再由 `localPackageTargetSettings` 写回 Debug 的设置。
  唯一保持 `-Onone` 的三方 target 是 IssueReporting（`unoptimizedDependencyTargets`），Swift 6.4.2 在 `-O` 下编它会崩溃，
  原因见 `Configurations/AGENTS.md`。
- **本地包 target 的 Debug 设置里写了部署版本**（`Tuist/Package.swift` 的 `debuggableSettings`：macOS 15.0、iOS 18.0、
  tvOS 18.0、visionOS 2.0）：RuntimeViewerCore 声明的最低系统低于 Swift 6.0 运行时，按 `-Onone` 编时会为 `withTaskGroup` 等向后部署
  到 Swift 6.0 的并发 API 生成「向后部署 thunk」，按 `-O` 编的三方包也各生成一份同名的。链接器把 thunk 的代码和它的
  异步函数指针（记着调用方要分配的上下文大小）分开合并，结果 `-Onone` 的代码配上了 `-O` 那份 0x20 的大小，thunk 写出
  上下文、改坏任务内存分配器的下一块，Debug 版在第一批后台索引结束时崩溃（`freed pointer was not the last
  allocation`）。抬到这些版本后本地包直接调用系统实现，不再生成 thunk；原生构建由
  `Configurations/OptimizedDependencies.xcconfig` 做同样的事，`check --build` 扫描两份构建确认没有回来。复盘见
  `Documentations/ResolvedIssues/2026-12-09-debug-back-deployment-thunk-context-overflow.md`。
- **`${inherited}` 而不是 `$(inherited)`**（`Project.swift`）：Tuist 会把含 `$(inherited)` 的值和它
  自己推导的值合并成列表（`SDKROOT` 会变成 `$(inherited) macosx`），不含时才整体替换。Xcode 对两种写法
  一视同仁。所以凡是要「交还给 xcconfig」的键都写 `${inherited}`；target 也都不传 `deploymentTargets`，
  免得 Tuist 推导部署版本。
- **生成时有两条 `PRODUCT_NAME … containing variables` 警告**：App 与 daemon 的产物名随配置变化，只能
  交给 xcconfig，警告是预期的。其余 target 直接把产物名写在 `productName` 里。
- **插件声明成 framework**：Tuist 不往 `.bundle` 里链静态库，而是把它的包依赖上提给依赖它的 target（探针里
  是 Catalyst helper，于是编成了 Catalyst 版），插件自己找不到模块。
- **模拟器载荷和插件不建依赖**：Tuist 会把 App 能走到的每个动态 framework 嵌进 `Frameworks/`（不管链接
  状态）——模拟器 framework 进了 macOS App 会校验失败，插件则会在 `Frameworks/` 多出一份；而开缓存后，
  `status: .none` 的依赖会整条消失。所以两者都由 scheme 的固定顺序先编，再由 App 的拷贝阶段放到
  `Contents/Resources/` 与 `Contents/PlugIns/`。
- **`productDestinations`**（`Tuist/Package.swift`）：包没声明的平台在 SwiftPM 里算「全支持」，Tuist 给
  本地包测试 target 的平台取其依赖平台的并集。Core 的 product 因模拟器载荷要编 iOS，测试就被带上 iOS，
  又依赖着只有 macOS 的 target，于是 lint 报错。把三个只给 macOS App 用的包的 product 声明成 macOS，
  它们的测试也就只剩 macOS。
- **插件的 `ONLY_ACTIVE_ARCH = YES`（只在 Debug 两套配置）**：原生插件在 Debug 也编 x86_64。它的包依赖在这里是普通 target，只按 App 要的架构（Debug 下是当前架构）编一次；插件再要 x86_64，同一批 target 就被编成两套架构写进同一个产物目录，x86_64 的编译读到只含 arm64 的 `-Swift.h` 而失败。原生 workspace 里 SwiftPM 包会按依赖方各自特化，所以没事。
- **Core 的测试 target 部署版本抬到 macOS 14.0**（`Tuist/Package.swift` 的 `localTestTargetSettings`）：
  SwiftPM 给测试 target 的部署版本不低于 XCTest 与 Swift Testing 自身要求的版本（Xcode 26、27 都是 14.0，
  取自这两个框架的 `minos`），包声明的更低也一样；Tuist 照搬包声明的版本。Core 声明的是 10.15，测试里的
  `Duration`、`ContinuousClock`、`timeLimit` 于是全部报「only available in macOS 13.0 or newer」。其余三个包声明的是
  macOS 15，不受影响。`check` 第 2 项防它再次发生。
- **每个链接包的 target 都带 `-ObjC`**（`Project.swift` 的 `packageLinkingSettings`，`Tuist/Package.swift` 的
  `localTestTargetSettings`）：Tuist 把包编成静态库，链接器只拉被符号引用到的成员；原生的 SwiftPM 集成把每个包
  target 整块链进去。运行时按名字查找的代码因此会丢：RxCocoa 的 `DelegateProxy` 是泛型类，按名字找它的 ObjC
  父类 `_RXDelegateProxy`，类不在，realize 任何一个 `DelegateProxy` 子类都会 `abort`（测试进程在启动时把所有类
  realize 一遍，当时的 `RuntimeViewerApplicationTests`——如今拆成 `RuntimeViewerAppCoreTests` 与
  `RuntimeViewerAppUITests`——就这样整个没跑起来）。Xcode 27 的链接器下 `-ObjC` 会拉进所有定义了
  ObjC 类或分类、Swift 类型或 extension 的成员。没用 `-all_load`：它会把部署到 macOS 10.15 的注入载荷自动链接的
  Swift 兼容静态库也整个拉进来，那是原生不做的。`check` 两层都查：静态核对查每个 target 都带这个参数，
  `check --build` 比对两边每个可执行文件定义的 ObjC 类。
- **两个符号语言注册整块链接**（`Tuist/ProjectDescriptionHelpers/SymbolLanguageRegistration.swift`，`Project.swift`
  的 `linksMachOSwiftSection`，`Tuist/Package.swift` 的 `localTestTargetSettings`）：MachOSwiftSection 的
  `SwiftSymbolsRegistration` 与 MachOObjCSection 的 `MachOObjCSectionC` 各在一个只有加载期 constructor、不定义任何
  被引用符号的 C 文件里，向 MachOKitExtensions 登记 Swift 与 ObjC 两种符号语言。`-ObjC` 不拉这种成员（2026-11-20
  用 Xcode 27.2 的链接器实测），不加 `-force_load` 时这些二进制里的符号语言注册表是空的。链到 MachOSwiftSection
  的 target（App、插件、两个注入载荷、`runtime-viewer-cli` 与十个包测试，名单取自生成工程的链接阶段）整块链接这
  两个 framework；没链到的不能加，`-force_load` 找不到文件会让链接失败。新 target 链到 MachOSwiftSection 时，工程
  target 传 `linksMachOSwiftSection: true`，包测试加进 `SymbolLanguageRegistration.testTargetNames`。
- **包在 Debug-arm64e 与 Release 下都多编一个 arm64e 切片**（`Tuist/Package.swift` 的 `baseSettings`）：这两套配置里
  helper daemon 与 macOS 注入载荷是 arm64e。原生 workspace 按链接方各编一份包，Tuist 里一个包只有一个 target，
  只能让所有包都带上 arm64e，这两套配置下包的编译量因此翻倍。少了它，daemon 那一步报
  `Unable to resolve module dependency: 'RuntimeViewerService'`。
- **bridge 测试不依赖 bridge**：Tuist 不允许测试 target 依赖 bundle；测试在运行时从产物目录加载 bridge，
  由测试 scheme 顺带构建它。
- **UIFoundation 编成静态库**：同名静态 framework 会顶替 AppKit 转导出的私有 `UIFoundation.framework`，
  App 链接时 NSFont 等全部找不到。它的两个 ObjC target 按名字钉回静态 framework，否则缓存的
  xcframework 互相塞了对方的头文件。
- **swift-onboardingkit 的 Swift target 也编成静态库**：它叫 `OnBoardingKit`，与它的 ObjC target 弱链接的私有
  `OnBoardingKit.framework` 同名。编成静态 framework 时，同名产物排在搜索路径前面，ObjC target 的
  `-weak_framework OnBoardingKit` 就链到了依赖它的 Swift target 上，预热报两者循环依赖（2026-11-24 实测）。
  ObjC target `COnBoardingKit` 照 UIFoundation 的做法钉回静态 framework。
- **链接 AppUI 的 target 重复 swift-onboardingkit 的链接参数**（`Tuist/ProjectDescriptionHelpers/OnBoardingKitLinking.swift`，
  `Project.swift` 的 `linksOnBoardingKit`，`Tuist/Package.swift` 的 `localTestTargetSettings`）：这个包在 ObjC target 上用
  unsafe 参数弱链接私有框架。原生的 SwiftPM 集成把包 target 的链接参数传给每个链接它的二进制，Tuist 只留在包自己的静态
  target 上，App 链接时 `OBTemplateView` 等类全部未定义（2026-11-24 实测）。现在 App 与 `RuntimeViewerAppUITests` 两处
  带上；新 target 链到 RuntimeViewerAppUI 时，工程 target 传 `linksOnBoardingKit: true`，包测试加进
  `OnBoardingKitLinking.testTargetNames`。
- **`CAPSTONE_HAS_AARCH64` 手动补上**：Tuist 丢掉只以 trait 为条件的设置；不补的话 Swift 包装编不过，
  C 库能编过但没有任何架构可用。`check` 第 4 项防它再次发生。
- **预热要带 `--cache-profile development`**（`TuistScript.sh warm` 已经带上）：`tuist cache warm` 不读 `Tuist.swift`
  里的默认配置，不传就缓存一切能缓存的，包括本地包和模拟器载荷，后者在为真机构建缓存的那一轮必然失败。直接跑
  `tuist cache warm` 时别漏了这个参数。
- **`VALIDATE_STRINGS_FILES_WHILE_COPYING = NO`**：KeyboardShortcuts 2.4.0 的 `ar.lproj` 有一个未转义的
  引号，原生构建不校验所以没暴露。
