# 使用指南：本地依赖 workspace

- **面向**: 同时改本仓库和 MachO 那几个上游库、要在 App 里直接编进未推送改动的人
- **对应提案**: [0078](../Evolutions/0078-local-dependencies-workspace.md)
- **最后更新**: 2026-12-22

`RuntimeViewer-Local.xcworkspace` 的内容与 `RuntimeViewer-Debug.xcworkspace` 相同，另外多了十个上游库的本地检出：
MachOKit、MachOKitExtensions、MachOObjCSection、MachOSwiftSection、MachOKernelCache、MachOExclaveKit、swift-demangling、swift-disassembler、
swift-semantic-string、swift-type-indexing。
workspace 里的本地包会顶替依赖图里所有同名的包，不论哪个清单、用哪个 URL 引用它。所以在这个 workspace 里，
这十个库用本地检出编进 App，其余依赖照锁文件里的版本。

它和 Debug workspace 一样是官方构建：都收录 `RuntimeViewerOfficialBuild` 包，打开 `SwiftDisassembler`、`MachOKernelCache` 与 `MachOExclaveKit` 三个 trait，交叉引用基于私有的 swift-disassembler 编进 App，kernelcache / 非 RTTI 内核 C++ 基于私有的 MachOKernelCache 编进 App，ExclaveCore / ExclaveKit 支持基于私有的 MachOExclaveKit 编进 App（根 `AGENTS.md`「Official and open-source builds」）。这三个私有库的本地检出只在这里、以及包级 `USING_LOCAL_DEPENDENCIES=1` 加对应 `--traits` 的构建里用到；开源工作区 `RuntimeViewer.xcworkspace` 与不带 trait 的包级构建从不解析它们。

## 什么时候开哪个

- 改了这十个库、要在 App 里马上看到效果：开 `RuntimeViewer-Local.xcworkspace`。
- 要按 RV 钉住的版本编（推送前核对、对照 CI 与发版）：开 `RuntimeViewer-Debug.xcworkspace`。
- 同一个工程不能同时开在两个 workspace 里，先关掉一个再开另一个。两个 workspace 各用各的 DerivedData，
  来回切换都是增量编译。
- `RunScript.sh` 默认用 Debug workspace 和一个固定的构建目录。用本地 workspace 时两样都换掉，否则两个 workspace
  共用一个构建目录，每次切换都要重编大半个 App：

  ```bash
  ./RunScript.sh --workspace RuntimeViewer-Local.xcworkspace --derived-data /Volumes/DerivedData/RuntimeViewer/Debug-arm64e-Local
  ```

  这个 workspace 已经用本地检出，不要再加 `--local-deps`。
- `RunScript.sh` 在 Debug 配置下把第三方包按 `-O` 编、自家 target 按 `-Onone` 编（[Debug 构建给三方包开优化](../Evolutions/0120-optimized-debug-dependencies.md)），
  这十个库在这里也算第三方包，照样开优化，按整模块编译。常改的库例外：`Configurations/IncrementalLocalDependencies.txt`
  列出的库（现在只有 MachOSwiftSection）按文件增量编译，改一个文件只重编这个文件，不用把整个库按 `-O` 重编一遍；
  MachOKit、MachOKitExtensions 这些不常改的库按整模块编，运行接近 Release。只想这一次换名单，加
  `--incremental-dependencies MachOSwiftSection,MachOObjCSection`（空字符串表示一个都不增量）。要在 lldb 里单步进
  它们，加 `--unoptimized-dependencies`。在 Xcode 里直接编这个 workspace 不经过 `RunScript.sh`：装了 XcodePlugins 仓库的
  `XcodeOverridingBuildSettings` 插件时，它读 workspace 里的 `xcshareddata/OverridingBuildSettings.xcconfig`，第三方包
  同样开优化，但这十个库全部整模块编译，不照增量名单；要单步进三方库，把这个文件临时改名，下一次构建就不带它。没装插件时
  所有 target 都不优化。

- 想让其余第三方依赖走 Tuist 的二进制缓存：Tuist workspace 有同样的模式，`./TuistScript.sh generate --local-dependencies`
  打开，经同一组链接取这十个库，见 [Tuist 开发 workspace](TuistDevelopment.md)「用本地检出的上游库」。那个模式下
  跑不了四个本地包的测试，要跑就用这个 workspace。

## 它从哪找这十个库

workspace 里这十条的路径写成 `../MachOKit` 这样，相对 workspace 所在的检出，落在检出旁边的 `.worktrees/` 目录里，
也就是本仓库 `.worktrees/` 下的十个符号链接。`RuntimeViewerCore/Package.swift` 的本地候选（`../../MachOKit` 等）
用的也是这组链接。

| 链接 | 指向（都在 `MxIris-Reverse-Engineering/` 下） |
|---|---|
| `MachOKit` | `MachOKit/.worktrees/MachOKit` |
| `MachOKitExtensions` | `MachOKitExtensions`（仓库根，它没有常驻 worktree） |
| `MachOObjCSection` | `MachOObjCSection/.worktrees/MachOObjCSection` |
| `MachOSwiftSection` | `MachOSwiftSection/.worktrees/MachOSwiftSection` |
| `MachOKernelCache` | `MachOKernelCache`（仓库根，它没有常驻 worktree；私有仓库） |
| `MachOExclaveKit` | `MachOExclaveKit`（仓库根，它没有常驻 worktree；私有仓库） |
| `swift-demangling` | `swift-demangling/.worktrees/swift-demangling` |
| `swift-disassembler` | `swift-disassembler`（仓库根，它没有常驻 worktree；私有仓库） |
| `swift-semantic-string` | `swift-semantic-string/.worktrees/swift-semantic-string` |
| `swift-type-indexing` | `swift-type-indexing`（仓库根，它没有常驻 worktree） |

- `.worktrees/` 不进仓库，链接每台机器各建一次。两台 Mac Studio 在 2026-11-08 都已建好，`swift-type-indexing` 那条在 2026-11-23 补上（它的仓库要先克隆到 `MxIris-Reverse-Engineering/swift-type-indexing`），
  `swift-disassembler` 那条在 2026-12-15 补上，`MachOKernelCache` 与 `MachOExclaveKit` 分别在 2026-12-21 与 2026-12-22 补上（均需先克隆对应私有仓库，要有读权限）。新机器上照表在仓库根执行
  `ln -s <指向的绝对路径> .worktrees/<链接名>`。
- 本仓库的任何 worktree（`.worktrees/RuntimeViewer-<用途>`）都经同一组链接找到这十个库，同一个 workspace 文件不用改。
- **包按目录名认**：Xcode 拿路径最后一段的小写当包的身份。要改用某个库的功能 worktree，把对应的链接改指过去
  （链接是本仓库所有检出共用的，改完记得指回来）。直接把 workspace 里的路径改成功能 worktree 的路径（目录名是 `MachOSwiftSection-<用途>` 这种）会解析失败：
  `unable to override package 'MachOSwiftSection' because its identity … doesn't match override's identity (directory name)`。

## 锁文件

本地 workspace 的 `xcshareddata/swiftpm/Package.resolved` 不进仓库（见 `.gitignore`）：它随本机这十个检出的清单变化，
提交了就会频繁改动，两台 Mac 还会互相覆盖。第一次使用、或 RV 的 pin 有了变化之后，从 Debug workspace 拷一份：

```bash
cp RuntimeViewer-Debug.xcworkspace/xcshareddata/swiftpm/Package.resolved RuntimeViewer-Local.xcworkspace/xcshareddata/swiftpm/
```

Xcode 解析时去掉这十个库的条目（它们用的是本地检出），再加上本地检出自己要的测试依赖（如 MachOSwiftSection 的
swift-snapshot-testing），其余 pin 不变。不拷也能用，只是 Xcode 会把其余依赖解析到清单允许的最新版本，与 RV 钉的
版本不一定相同。`UpdatePackagesScript.sh` 不处理这个 workspace。

## 不要用各个 Package.swift 里的开关代替它

每个 `Package.swift` 都自己决定一个依赖用本地路径还是 URL。只打开 `RuntimeViewerCore` 的本地候选时，MachOSwiftSection、
MachOObjCSection 等库的清单仍然按 URL 引用 MachOKit、MachOObjCSection 这些包，同一个包经路径和 URL 各进一次，
SwiftPM 拒绝解析。`USING_LOCAL_DEPENDENCIES=1` 能让所有清单一致，但它打开每个清单的全部本地候选：UIFoundation、
RxSwiftPlus、RxAppKit、MachInjector、swift-helper-service、swift-injection-peer 等也跟着换成本地。它留给包级别的
`swift build` / `swift test` 和 `RunScript.sh --local-deps`。

## LookInside-Release：清单自己挑本地版，不走这个 workspace

macOS App、iOS App（也出 tvOS）和越狱版在 Release 以外的配置里链接 LookInsideServer（LookInside 界面检查器连接的
进程内服务），Release 用 `EXCLUDED_SOURCE_FILE_NAMES` 排除：macOS App 写在
`Configurations/RuntimeViewerUsingAppKit/Release.xcconfig`，iOS 的两个 App 写在 iOS 工程文件里各自 target 的 Release
设置（这个工程的设置本来就写在工程文件里）。visionOS App 不链接：发布版没有 visionOS 版本。它的包声明在
`RuntimeViewerPackages/Package.swift` 里，本机有 LookInside 单仓的本地覆盖版
（`LocalOverrides/LookInside-Release`，从源码编服务端，包身份与发布版相同）就用它，没有才用发布版。这一条不看
`USING_LOCAL_DEPENDENCIES`，Debug、Distribution、本地三个 workspace 与包级 `swift build` 都一样。

- **经 `.worktrees/LookInside-MonoRepo` 链接找单仓里专给 RuntimeViewer 用的一棵树**：清单写的是
  `../../LookInside-MonoRepo/LocalOverrides/LookInside-Release`，和上表十个库一样落在检出旁边的 `.worktrees/` 里。链接不指向
  单仓的主检出，而指向单仓的 worktree `.worktrees/LookInside-MonoRepo-RuntimeViewer`：`LookInside.xcworkspace` 把覆盖版和
  `LookInside-Server` 当本地包打开，Xcode 把链接展开成真实目录来认本地包，一个目录同一时刻只能在一个 workspace 里打开，
  所以两边要同时开着，RuntimeViewer 只能用另一份目录（MachOSwiftSection 也是这样，链接指向它的 `next` worktree）。
  只经链接指向主检出试过，不行：LookInside 那边的两个包就展不开了。
- **那棵树的样子**：单仓层 detached 在 `main`，`LookInside-Server` 路径上嵌着服务端仓库自己的 worktree，也是 detached；
  其余 submodule 没挂，覆盖版只用到服务端。覆盖版的清单按相对自己的 `../../LookInside-Server` 找服务端，正好落在树里。
  所以 RuntimeViewer 编的是这棵树里检出的服务端，**LookInside 主检出里的改动要提交后再切过来**，在单仓根执行：

  ```bash
  git -C .worktrees/LookInside-MonoRepo-RuntimeViewer/LookInside-Server checkout --detach <服务端的提交或分支>
  ```

  单仓层显示 `LookInside-Server` 有改动，是服务端停的提交与单仓 `main` 记录的不同，不用管。不要在树里跑
  `git submodule update --init`，删树先删服务端那一层（`git -C LookInside-Server worktree remove …`），规则见单仓的约定。
- **每台机器各建一次**：在单仓根建树，再在 RuntimeViewer 仓库根建链接：

  ```bash
  git worktree add --detach .worktrees/LookInside-MonoRepo-RuntimeViewer main
  git -C LookInside-Server worktree add --detach ../.worktrees/LookInside-MonoRepo-RuntimeViewer/LookInside-Server "$(git -C LookInside-Server rev-parse HEAD)"
  ln -s <单仓绝对路径>/.worktrees/LookInside-MonoRepo-RuntimeViewer .worktrees/LookInside-MonoRepo
  ```

  没有链接就用发布版，不报错。两台 Mac Studio 在 2026-12-13 都已建好；单仓的位置两边不同，家里那台在
  `/Volumes/Repositories/Private/Org/LookInside/LookInside-MonoRepo`，公司那台在
  `/Volumes/Repositories/Private/Org/Lookin/LookInside-MonoRepo`。
- **改了链接的指向，要关掉 RuntimeViewer 的 workspace 再打开**：Xcode 打开 workspace 时按当时的真实路径记下包里的源文件，
  链接自己的路径没变，它就不会重新读这个包。接着编，源文件还从旧目录来，头文件却经链接从新目录找，同一个模块有了两份
  `module.modulemap`，报 `Build a shadowed submodule`。Clean Build Folder 不管用，重新生成的构建描述还是出自那份旧记录；
  重开后还报就退出 Xcode 再开。命令行的 `xcodebuild` 每次都重新读，不受影响。
- **为什么写在包清单里**：只有清单能写「本地有就用、没有才用远程」；工程或 workspace 里引用一个不存在的本地包会直接报错。
- **为什么包里没有 target 依赖它**：`EXCLUDED_SOURCE_FILE_NAMES` 只管 App 自己链接的条目。经包里某个 product 间接链进来
  的依赖排除不掉，而 SwiftPM 的依赖条件只能按平台或 trait 写，不能按 Debug / Release 写。所以 App 直接链接
  `LookInsideServer` 这个 product（工程里不写所属的包，和链接本地包的 product 一样），包里只声明、不使用。包级
  `swift build` 会因此提示这个依赖没有 target 用，是预期的。
- **排除规则按链接的每个文件名匹配，不按 product**：发布版是一个 `LookInsideServer.framework`；本地版从源码编，
  进链接的是外壳的 `LookInsideServerLocalShim.o` 加上 LookInside-Server 每个 target 一个、都以 `Lookin` 开头的目标文件
  （`LookinServer.o`、`LookinCore.o`……）。所以规则写成 `LookInsideServer* Lookin*`：只写前一半时，有单仓的 Mac 上编出的
  Release 把整个服务端链了进去。LookInside-Server 以后加的 target 不以 `Lookin` 开头的话，要把它的名字补进规则；
  漏了的话 `ArchiveScript.sh` 会让发版失败（`verify_no_lookinside_server`：导出的 macOS App 或随发版编的 iOS 模拟器 App
  里有 `LookInsideServer.framework`，或可执行文件的 Objective-C 类名里有以 `Lookin` 开头的，就报错）。越狱版不经这个脚本，
  `BuildJailbrokenIPAScript.sh --configuration Release` 编出的包没有这道检查。
- **锁文件**：用本地版解析时，Xcode 与 `UpdatePackagesScript.sh` 都会把 LookInside-Release 的 pin 从锁文件里去掉，
  提交过的 Debug / Distribution 锁文件在有单仓的 Mac 上会出现这条改动。CI 没有本地版，按清单的版本区间取发布版；
  Release 不链接它，对发版没有影响。
- **Tuist workspace 始终用发布版**，见 [Tuist 开发 workspace](TuistDevelopment.md)「与原生构建的已知差异」。

## 再加一个库

在 `contents.xcworkspacedata` 里照现有条目加一条 `group:../<库名>`，在 `.worktrees/` 下建同名链接，再在上面的表里补一行。
链接名要与包名相同，理由见上一节的「包按目录名认」。Tuist workspace 的本地依赖模式按这个 workspace 的
`group:../<库名>` 成员取库，不用另外改。
