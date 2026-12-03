# 0120 - Debug 构建里三方包开优化

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-02
- **最后更新**: 2026-12-03
- **所属愿景**: 无
- **关联提案**: [0053](0053-tuist-coexistence.md)（Tuist 与原生工程共存，`TuistScript.sh` 与 `Tuist/Package.swift` 的来处）、[0078](0078-local-dependencies-workspace.md)（本地依赖 workspace，`--local-deps` 下上游库同样按本提案开优化）、XcodePlugins 仓库（`MxIris-Reverse-Engineering/XcodePlugins`）的提案 0002 `workspace-overriding-build-settings`（`XcodeOverridingBuildSettings` 插件，让 Xcode 界面里的构建也读覆盖文件，补上本提案的第一条非目标）
- **实现分支 / PR**: `feature/optimized-debug-dependencies`（worktree `.worktrees/RuntimeViewer-OptimizedDebugDependencies`），从 `next` 切出；2026-12-02 合入 `next`，分支与 worktree 已删
- **配套文档**: 无单独的实现说明或指南：机制写在 `Configurations/AGENTS.md`，用法写在 [`Guides/LocalDependencies.md`](../Guides/LocalDependencies.md) 与 [`Guides/TuistDevelopment.md`](../Guides/TuistDevelopment.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

Debug 与 Debug-arm64e 下，经 `RunScript.sh` 和 Tuist workspace 构建的 App，把**三方 Swift 包**（MachO 系列、swift-demangling、Capstone、RxSwift……）按 `-O` 整模块编译，**自家的 target**（名字以 `RuntimeViewer` 开头的原生 target 与本地包 target，加上 `runtime-viewer-cli` 和两个 daemon target）照旧 `-Onone`，单步调试不受影响。原生 workspace 靠一份命令行覆盖文件 `Configurations/OptimizedDependencies.xcconfig`（`xcodebuild -xcconfig`，按 `[config=Debug*]` 与 `[target=…]` 条件求值），Tuist workspace 靠 `Tuist/Package.swift` 里按配置写的包设置。用本地检出的上游库构建时（`--local-deps`、Local workspace、Tuist 的本地依赖模式），常改的库（`Configurations/IncrementalLocalDependencies.txt`，现在只有 MachOSwiftSection）按文件增量编译，改库时不必整库重编，其余照样 `-O` 整模块。默认开；要在三方库里看局部变量时，`RunScript.sh --unoptimized-dependencies` 或 `TUIST_UNOPTIMIZED_DEPENDENCIES=1` 关掉。Release、Distribution 与发版流程不变。

## 动机

Debug 版的 App 索引镜像、加载 Find 语料、准备交叉引用都要等很久，而 Release 版几乎立即完成。开发时要验证改动只能用 Debug 构建，于是每次试功能都在等这几项后台工作；要判断真实体感又只能另编 Release，Release 没有 Debug 菜单和 Settings › Developer，也编得更慢。

证据：

- [`ResolvedIssues/2026-10-17-cross-reference-queries-slow-and-cpu-bound.md`](../ResolvedIssues/2026-10-17-cross-reference-queries-slow-and-cpu-bound.md) 第 ④ 条：Debug 构建的测试只扫 Foundation 一个镜像的类型引用要 3.4 秒，库在 Release 下六个大镜像单线程合计 1.15 秒——同样的工作量差一个数量级以上。那份记录的结论是「没有按目标单独打开优化的办法，不修」；下面的调研表明，这个结论只对 SwiftPM 命令行（`swift build` / `swift test`）成立，对 `xcodebuild` 不成立。
- 这三项工作的热点代码——解析 Mach-O、读 Swift / ObjC 元数据、demangle、打印接口、反汇编——几乎都在三方包里（MachOKit、MachOKitExtensions、MachOObjCSection、MachOSwiftSection、swift-demangling、swift-semantic-string、swift-capstone）。它们大量使用泛型，`-Onone` 下泛型不特化、不内联，每次调用都经元数据间接分派，这是 Debug 与 Release 差距的主要来源（第 1 步实测已确认，见「前期调研」）。

谁被卡住：开发 RuntimeViewer 的人（用户本人与 agent）用 `RunScript.sh` 或 Tuist workspace 编出的 Debug App 试改动时。

## 前期调研

**包在 Debug 配置下用哪套设置**（Swift Build，本地检出 `/Volumes/SwiftProjects/swift-project/swift-build` @ `807b9cd2`）：

- `Sources/SWBCore/BuildParameters.swift:127-131`：构建配置名小写后含 `debug` 或 `development`，包就用它自己的 `Debug` 配置，否则用 `Release`。`Debug` 与 `Debug-arm64e` 都落在包的 `Debug` 上，即 SwiftPM 给的 `-Onone`、`ENABLE_TESTABILITY = YES`、`DEBUG` 条件。
- 工程级 xcconfig（`Configurations/RuntimeViewerUsingAppKitProject/Debug*.xcconfig`）与 target 级 xcconfig 只作用于原生工程的 target，到不了包 target。

**哪些设置层能到达包 target**：

- `Sources/SWBCore/Settings/Settings.swift:3374-3410`：命令行设置（`NAME=value`）、命令行 xcconfig（`xcodebuild -xcconfig`，即 `commandLineConfigOverridesPath`）、环境变量 `XCODE_XCCONFIG_FILE` 三层，对**每个** target（包括包 target）都压在工程与 target 设置之上。`RunScript.sh` 的 `EXCLUDED_ARCHS=x86_64` 就是靠命令行设置到达包 target 的（见该脚本 `COMMON_XCODEBUILD_SETTINGS` 的注释）。
- `Sources/SWBCore/Settings/BuiltinMacros.swift:21-30` 声明了条件参数 `config`、`target`、`sdk`、`arch` 等；`Settings.swift:2000-2006` 在求值时把 `config` 绑定为 target 实际使用的配置名（包 target 是包自己的 `Debug`，原生 target 是 `Debug` / `Debug-arm64e`），把 `target` 绑定为 target 名。条件值按 `fnmatch()` 匹配（`Sources/SWBMacro/MacroCondition.swift:42-48`），所以 `[target=RuntimeViewer*]`、`[config=Debug*]` 可用。
- 同一张表里，后写的赋值插在前面（`Sources/SWBMacro/MacroValueAssignmentTable.swift:96-101`），求值取第一条条件匹配的（`Sources/SWBMacro/MacroEvaluationScope.swift:377` 的 `firstMatchingCondition`）。所以覆盖文件里「先写通用值、后写带 `[target=…]` 的例外」，例外胜出。

**自家 target 的名字**：

- 原生：`RuntimeViewerUsingAppKit.xcodeproj` 有 `RuntimeViewerUsingAppKit`、`RuntimeViewerCatalystHelper`、`RuntimeViewerServicePlugin`、`com.JH.RuntimeViewerService`、`com.mxiris.runtimeviewer.service`、`RuntimeViewerSourceEditorBridge`、`RuntimeViewerSourceEditorBridgeTests`、`runtime-viewer-cli`、`RuntimeViewerLocalService`、`RuntimeViewerCatalystService`、`RuntimeViewerFileService`、`RuntimeViewerFrameworkService`；`RuntimeViewerServer.xcodeproj` 有 `RuntimeViewerServer`、`RuntimeViewerMobileServer`、`RuntimeViewerSimulatorServer`。不以 `RuntimeViewer` 开头的只有 `runtime-viewer-cli` 与两个 daemon target。
- 四个本地包的 target 全部以 `RuntimeViewer` 开头（`Tuist/ProjectDescriptionHelpers/LocalPackages.swift` 的名单，含 `RuntimeViewerCoreObjC` 这类 C / ObjC target）。三方包里没有以 `RuntimeViewer` 开头的 target。
- 这些 target 在 Debug 两套配置下的值本来就是 `SWIFT_OPTIMIZATION_LEVEL = -Onone`、`GCC_OPTIMIZATION_LEVEL = 0`、`ENABLE_TESTABILITY = YES`：AppKit 工程级 `Configurations/RuntimeViewerUsingAppKitProject/Debug*.xcconfig`，`RuntimeViewerServer.xcodeproj` 工程文件第 259–297 行，本地包由 SwiftPM 的 Debug 配置给出。覆盖文件给它们写回同样的值，等于不变。

**Tuist workspace**：

- Tuist 把每个包变成普通 Xcode target，设置来自 `Tuist/Package.swift` 的 `PackageSettings`；`baseSettings` 已经按配置写了 `ENABLE_POINTER_AUTHENTICATION`（`.debug(name: "Debug-arm64e", settings: …)`），这是给全部包按配置加设置的现成位置。
- Tuist 4.210 的 `PackageSettings.targetSettings` 类型是 `[String: Settings]`（`ProjectDescription.swiftinterface`），`Settings` 带 `configurations`，可以只在 Debug 两套配置下给本地包 target 写回 `-Onone`。Tuist 对包 target 照搬 `targetSettings` 的按配置部分，第 3 步读生成的工程文件核对过；`baseSettings` 的按配置部分却只到工程层，见详细设计。
- 三方包大多来自 Tuist 的二进制缓存。缓存键含构建设置，改设置后旧缓存不再命中，要重跑一次 `./TuistScript.sh warm`（每种用到的配置各一次）；没预热时 Tuist 从源码编这些包，结果正确、只是慢。
- `Tuist/Package.swift` 已经用 `TUIST_LOCAL_UPSTREAM_*` 环境变量（`ProcessInfo` 读取）切换清单内容，新开关照同一写法。
- `TuistScript.sh` 的 `build_app_in`（第 1302–1319 行）照 `RunScript.sh` 的参数编 App，`build` 与 `check --build` 都用它；`check --build` 用它编原生 workspace 作对照，两边要同样开优化才算比较同一种 App。

**代价的参照**：

- [`Guides/TuistDevelopment.md`](../Guides/TuistDevelopment.md)：按 `RunScript.sh` 的参数从空 DerivedData 编 Debug 全量 App 要 504 秒（不用 Tuist 缓存）。三方包开 `-O` 后全量编译会更慢，增量编译基本不受影响（三方包很少变）；App 从空构建目录编要多多少，见落地步骤第 4 步的实测。
- `-O` 去掉三方包里的 `assert`。包测试经 `swift test` 编，仍是 `-Onone`，断言照样在测试里生效；只有 Debug App 不再因三方包的断言停下。

**实测（第 1 步，2026-12-02）**：临时基准测试放在 `RuntimeViewerCrossReferencesTests` 里，用本进程的 `RuntimeEngine` 依次对 Foundation、AppKit、SwiftUICore 索引（`loadImage(at:)`）、建 Find 语料（`buildInterfaceCorpus(for:transformer:)`）、准备交叉引用（`CrossReferenceQuery.prepare`），在 Ultra 上用 `xcodebuild test` 编 RuntimeViewerCore 包，每种构建都用全新的构建目录。期间别的会话在编译，负载 9–18，数字有噪声，但差距是倍数级的。三个镜像合计（秒）：

| 构建 | 索引 | 建语料 | 交叉引用 | 合计 | 对 Release |
|---|---|---|---|---|---|
| Debug（现状） | 69.0 | 91.7 | 16.3 | 177.0 | 3.4× |
| Debug + 覆盖文件 | 30.4 | 54.7 | 1.9 | 87.0 | 1.7× |
| Debug + 覆盖文件，三方包整模块编译 | 18.6 | 38.1 | 1.4 | 58.1 | 1.1× |
| Release（自家 target 加 `ENABLE_TESTABILITY`） | 18.8 | 31.8 | 1.4 | 52.0 | 1× |

- 交叉引用几乎全花在三方包里（Capstone 反汇编与 MachOSwiftSection 的扫描），开优化后就与 Release 持平。
- 索引与建语料剩下的差距一半来自三方包的增量编译：同样是 `-O`，逐文件编译做不了跨文件内联与特化；改成整模块编译后差距只剩一成多，余下的才是 RuntimeViewerCore 自己的 `-Onone`。
- 从空构建目录编这个包加跑测试：Debug 260 秒，加覆盖文件 179 秒，再加整模块 347 秒，Release 439 秒（负载不同，只作量级参考）。
- 构建日志核对：MachOKit、MachOSwiftSection、MachOObjCSection、Demangling、Semantic 的编译命令带 `-O`，RuntimeViewerCore 带 `-Onone`。

## 提议方案

1. **新增 `Configurations/OptimizedDependencies.xcconfig`**：只在 `[config=Debug*]` 下生效，先给所有 target 写 `SWIFT_OPTIMIZATION_LEVEL = -O`、`SWIFT_COMPILATION_MODE = wholemodule`、`GCC_OPTIMIZATION_LEVEL = s`、`ENABLE_TESTABILITY = NO`，IssueReporting 写回 `-Onone`（编译器崩溃，见决策日志），再对 `RuntimeViewer*`、`runtime-viewer-cli`、`com.JH.RuntimeViewerService`、`com.mxiris.runtimeviewer.service` 写回 `-Onone`、`singlefile`、`0`、`YES`。另有 `Configurations/IncrementalLocalDependencies.txt`，列出常改的上游库（MachOSwiftSection）：用本地检出构建时，只有它们的 target 改回 `singlefile`。Release 与 Distribution 下没有一行匹配，传了也不起作用。
2. **`RunScript.sh` 默认传 `-xcconfig Configurations/OptimizedDependencies.xcconfig`**；`--local-deps` 或 `--workspace RuntimeViewer-Local.xcworkspace` 时在构建目录下生成 `OptimizedDependencies/LocalDependencies.xcconfig` 并传它：`#include` 主文件，再给名单里各库的每个 target 写回 `singlefile`，target 名用 `swift package dump-package` 从检出的清单读；`--incremental-dependencies <names>` 只这一次换名单（逗号分隔，空字符串表示一个都不增量）；新开关 `--unoptimized-dependencies` 两份都不传。启动时打一行日志说明三方包怎么编、怎么关。
3. **Tuist 同步**：`Tuist/Package.swift` 在 `baseSettings` 的 `Debug`、`Debug-arm64e` 两个配置里加同样四项，在 `targetSettings` 里给本地包的 target 在这两个配置下写回原值；Tuist 的 recommended 默认设置会在每个包 target 层写 `SWIFT_OPTIMIZATION_LEVEL` 与 `SWIFT_COMPILATION_MODE`，所以三方包的默认设置排除这两项，三套配置的值都写在工程层；本地依赖模式下名单里的上游库在 target 层写回增量编译：`TuistScript.sh` 从同一份名单、从各库的清单读出 target 名，经 `TUIST_INCREMENTAL_UPSTREAM_TARGETS` 交给清单，`TUIST_INCREMENTAL_DEPENDENCIES` 只这一条命令换名单。环境变量 `TUIST_UNOPTIMIZED_DEPENDENCIES=1` 时 Debug 两项回到 `-Onone`、增量编译，本地包不再写回。`TuistScript.sh` 的 `build_app_in` 编原生 workspace 时也传覆盖文件（环境变量设了就不传），`check --build` 两边保持同一种构建。
4. **文档同批更新**，并更正那份「没有办法」的旧结论。

### 非目标

- ~~**直接在 Xcode 里打开 Debug / Local workspace 编译**：Xcode 界面传不了 `-xcconfig`，这条路照旧全部 `-Onone`。要覆盖它只能另建一个名字不含 `debug` 的配置，代价见替代方案 1。用户确认平时走 `RunScript.sh` 与 Tuist；在 Xcode 里打开 Tuist workspace 也享受得到。~~ —— 后来由 XcodePlugins 仓库的 `XcodeOverridingBuildSettings` 插件补上（决策日志 2026-12-03）：装了插件时，两个 workspace 的 `xcshareddata/OverridingBuildSettings.xcconfig` 经它压在所有 target 之上，三方包同样开优化，但 Local workspace 里七个本地库全部整模块编，不照增量名单；没装插件仍全部 `-Onone`。
- **SwiftPM 命令行的包测试**（`swift build` / `swift test`）：没有按包开优化的办法，保持 `-Onone`，断言照常生效。
- **自家代码**：RuntimeViewerCore 等自家 target 保持 `-Onone`（用户决定）。
- ~~**编译模式**：三方包保持 Debug 的增量编译~~ —— 第 1 步实测整模块编译能把差距从 1.7 倍再降到 1.1 倍，用户决定纳入本提案（决策日志 2026-12-02）。
- **Release、Distribution、`ArchiveScript.sh`、发版工作流**：不碰。
- **iOS 端**（`RuntimeViewerUsingUIKit`、`BuildJailbrokenIPAScript.sh`）：不走 `RunScript.sh`，不在本次范围。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| 临时基准测试（不提交，放在验证分支，在 Ultra 上跑） | 新增 | 用本地 engine 对一组固定的系统镜像索引、建 Find 语料、准备交叉引用，分别计时，照 `RuntimeInterfaceCorpusStoreTests`、`CrossReferencePreparedByteCountTests` 的写法 | 拿数字决定值不值得做、做完收益多少 | 1 |
| `Configurations/OptimizedDependencies.xcconfig` | 新增 | 上面第 1 条的全部内容，带注释说明为什么是命令行覆盖、为什么要写回自家 target | 唯一能同时到达包 target 又能按 target 区分的设置层 | 2 |
| `Configurations/IncrementalLocalDependencies.txt` | 新增 | 常改的上游库名单，一行一个（`MachOSwiftSection`），`RunScript.sh` 与 `TuistScript.sh` 共用 | 用本地检出时只有它们按增量编，改它们不必整库按 `-O` 重编；不常改的 MachOKit、MachOKitExtensions 照样整模块 | 5 |
| `RunScript.sh` | 修改 | 新变量 `OPTIMIZE_DEPENDENCIES=true`；解析 `--unoptimized-dependencies`；构建命令加 `-xcconfig`；本地依赖模式下按名单生成覆盖文件、传生成的那份，解析 `--incremental-dependencies`；日志一行；文件头用法注释加一行（`--help` 打印的行号范围随之调整） | 默认开、可关 | 2 |
| `Configurations/AGENTS.md` | 修改 | 新增一节「Optimized third-party packages in the Debug configurations」：机制、实测收益、本地检出时按名单增量、写回自家 target 的名单、新 target 不以 `RuntimeViewer` 开头时要加进覆盖文件、IssueReporting 例外、开关 | 改构建设置的 agent 先读这里 | 2 |
| `AGENTS.md`（根） | 修改 | Build Commands 代码块加 `./RunScript.sh --unoptimized-dependencies` 一行，正文一句指向 `Configurations/AGENTS.md` | 用法一眼可见 | 2 |
| `Documentations/Guides/LocalDependencies.md` | 修改 | 说明本地上游库在 Debug 下同样开优化、整模块编译，名单里常改的库按文件增量编译、怎么临时换名单，要单步进去时加 `--unoptimized-dependencies` | 本地模式正是常在上游库里调试的场景 | 2 |
| `Documentations/ResolvedIssues/2026-10-17-cross-reference-queries-slow-and-cpu-bound.md` | 修改 | 第 ④ 条末尾补一句后记：结论只对 SwiftPM 命令行成立，`xcodebuild` 构建已由本提案开优化，附链接 | 旧结论会误导后来的人 | 2 |
| `Tuist/Package.swift` | 修改 | 读 `TUIST_UNOPTIMIZED_DEPENDENCIES`；`baseSettings` 三套配置写明 Swift 优化级别与编译模式、Debug 两项另加 GCC 与 testability，默认设置用 `thirdPartyDefaultSettings`（排除这两项）；`localPackageTargetSettings(base:)` 给本地包 target（含测试 target）按配置写回原值；Capstone、Ccapstone 的条目改走 `thirdPartyTargetSettings(base:)`；本地依赖模式下名单里上游库的 target（`TUIST_INCREMENTAL_UPSTREAM_TARGETS`）走 `incrementalUpstreamTargetSettings(base:)`（Debug 下增量编译），其余上游库走 `thirdPartyTargetSettings(base:)`；IssueReporting 经 `unoptimizedDependencyTargets` 保持 `-Onone` | Tuist workspace 与原生构建一致，在 Xcode 里打开也生效 | 3 |
| `TuistScript.sh` · `build_app_in`、`read_incremental_upstream_target_names` | 修改 | 编原生 workspace 时传 `-xcconfig`（环境变量设了就不传）；本地依赖模式下读名单（或 `TUIST_INCREMENTAL_DEPENDENCIES`），从已导出的清单取出这些库的 target 名，导出 `TUIST_INCREMENTAL_UPSTREAM_TARGETS`；用法注释提一句环境变量 | `check --build` 两边比较同一种构建 | 3 |
| `Documentations/Guides/TuistDevelopment.md` | 修改 | 开头说明 Debug 下三方包开优化与开关；「日常用法」加两行（关优化、临时换增量名单）；「已知的坑」加两条：为什么三方包的 `SWIFT_OPTIMIZATION_LEVEL` 与 `SWIFT_COMPILATION_MODE` 只写在工程层，IssueReporting 为什么例外 | 使用指南跟上 | 3 |
| `Documentations/Evolutions/README.md` | 修改 | 草案一行；落地时改编号与状态 | 索引 | 2、4 |

## 架构图

改了什么：原生 workspace 的设置栈多了一层，三方包 target 的优化级别变了，自家 target 不变。

```text
xcodebuild (RunScript.sh; TuistScript.sh build_app_in for the native workspace)
+ -xcconfig Configurations/OptimizedDependencies.xcconfig      (default)
+ -xcconfig <DerivedData>/OptimizedDependencies/LocalDependencies.xcconfig
+                                       (--local-deps, RuntimeViewer-Local.xcworkspace; generated per
+                                        build: #include the above, then SWIFT_COMPILATION_MODE =
+                                        singlefile for every target of the libraries listed in
+                                        Configurations/IncrementalLocalDependencies.txt, read with
+                                        swift package dump-package; --incremental-dependencies overrides)
  neither with --unoptimized-dependencies

Settings stack per target, highest precedence first (Swift Build):
+ command-line xcconfig     SWIFT_OPTIMIZATION_LEVEL[config=Debug*] = -O
+                           SWIFT_COMPILATION_MODE[config=Debug*] = wholemodule
+                           SWIFT_OPTIMIZATION_LEVEL[config=Debug*][target=IssueReporting] = -Onone
+                           SWIFT_OPTIMIZATION_LEVEL[config=Debug*][target=RuntimeViewer*] = -Onone
+                           SWIFT_COMPILATION_MODE[config=Debug*][target=RuntimeViewer*] = singlefile
  command-line settings     EXCLUDED_ARCHS=x86_64, build stamps
  target xcconfig           Configurations/<target>/...                  (native targets only)
  project xcconfig          Configurations/RuntimeViewerUsingAppKitProject/Debug*.xcconfig
  package configuration     "Debug" (configuration name contains "debug") -> -Onone

Debug-arm64e build, effective SWIFT_OPTIMIZATION_LEVEL:
  RuntimeViewerUsingAppKit, RuntimeViewerServicePlugin, ... (native)    -Onone        (unchanged)
  runtime-viewer-cli, com.mxiris.runtimeviewer.service, ...             -Onone        (unchanged)
  RuntimeViewerCore, RuntimeViewerAppCore, ... (local packages)          -Onone        (unchanged)
~ MachOKit, MachOSwiftSection, Demangling, Capstone, RxSwift, ...        -Onone -> -O, whole-module
                                                   (MachOSwiftSection incremental against its checkout)
  IssueReporting                                                         -Onone        (compiler crash)
```

Tuist workspace：同样的结果写进清单。

```text
Tuist/Package.swift  PackageSettings
~ baseSettings (set on every package's project)
~   Debug          + SWIFT_OPTIMIZATION_LEVEL=-O  SWIFT_COMPILATION_MODE=wholemodule  GCC_OPTIMIZATION_LEVEL=s  ENABLE_TESTABILITY=NO
~   Debug-arm64e   + (same)                       ENABLE_POINTER_AUTHENTICATION=YES
~   Release        + SWIFT_OPTIMIZATION_LEVEL=-O  SWIFT_COMPILATION_MODE=wholemodule  ENABLE_POINTER_AUTHENTICATION=YES   (same effective values)
+   defaultSettings: thirdPartyDefaultSettings = .recommended(excluding: SWIFT_OPTIMIZATION_LEVEL, SWIFT_COMPILATION_MODE)
~ targetSettings
~   local package targets and their tests: localPackageTargetSettings(base:)
+     Debug, Debug-arm64e: SWIFT_OPTIMIZATION_LEVEL=-Onone  GCC_OPTIMIZATION_LEVEL=0  ENABLE_TESTABILITY=YES
~   Capstone, Ccapstone: thirdPartyTargetSettings(base:)
+     defaultSettings: thirdPartyDefaultSettings
+   IssueReporting: unoptimizedDependencyTargets   Debug, Debug-arm64e: SWIFT_OPTIMIZATION_LEVEL=-Onone
~   upstream libraries (local mode) listed in IncrementalLocalDependencies.txt:
+     incrementalUpstreamTargetSettings(base:)
+     Debug, Debug-arm64e: SWIFT_COMPILATION_MODE=singlefile; defaultSettings: thirdPartyDefaultSettings
~   other upstream libraries (local mode): thirdPartyTargetSettings(base:)   -> whole-module

TuistScript.sh (local mode)
+ read_incremental_upstream_target_names: list (or TUIST_INCREMENTAL_DEPENDENCIES) x dumped manifests
+   -> TUIST_INCREMENTAL_UPSTREAM_TARGETS=Utilities,SwiftDump,MachOSwiftSection,...

Effective in Debug:  third-party target (no target-level value) -> project -O, whole-module
                     local package target -> target -Onone
TUIST_UNOPTIMIZED_DEPENDENCIES=1  ->  project Debug -Onone, incremental; no write-back on local targets
Binary cache key includes the settings  ->  ./TuistScript.sh warm once per configuration
```

## 详细设计

### 覆盖文件

全文见 `Configurations/OptimizedDependencies.xcconfig`，要点：

```xcconfig
// Third-party packages: optimized and whole-module, as in Release.
SWIFT_OPTIMIZATION_LEVEL[config=Debug*] = -O
SWIFT_COMPILATION_MODE[config=Debug*] = wholemodule
GCC_OPTIMIZATION_LEVEL[config=Debug*] = s
ENABLE_TESTABILITY[config=Debug*] = NO

// Except IssueReporting, whose DEBUG-only Swift Testing bridge crashes Swift 6.4.2 under -O.
SWIFT_OPTIMIZATION_LEVEL[config=Debug*][target=IssueReporting] = -Onone

// Our own targets keep what the Debug configurations give them. Later assignments win, so these
// come after the lines above.
SWIFT_OPTIMIZATION_LEVEL[config=Debug*][target=RuntimeViewer*] = -Onone
SWIFT_COMPILATION_MODE[config=Debug*][target=RuntimeViewer*] = singlefile
GCC_OPTIMIZATION_LEVEL[config=Debug*][target=RuntimeViewer*] = 0
ENABLE_TESTABILITY[config=Debug*][target=RuntimeViewer*] = YES
// (the same four lines for runtime-viewer-cli, com.mxiris.runtimeviewer.service and
// com.JH.RuntimeViewerService)
```

用本地检出构建时，`RunScript.sh` 在构建目录下生成 `OptimizedDependencies/LocalDependencies.xcconfig`，例如名单只有 MachOSwiftSection 时：

```xcconfig
// Generated by RunScript.sh for a build against local dependency checkouts; do not edit.
#include "<checkout>/Configurations/OptimizedDependencies.xcconfig"

// MachOSwiftSection
SWIFT_COMPILATION_MODE[config=Debug*][target=Utilities] = singlefile
SWIFT_COMPILATION_MODE[config=Debug*][target=MachOSwiftSection] = singlefile
SWIFT_COMPILATION_MODE[config=Debug*][target=SwiftDump] = singlefile
// ... one line for each of the library's 28 regular and macro targets
```

- **为什么按 target 名列**：xcconfig 的条件只认 target 名，分不出一个 target 属于哪个包。名单按包写，每次构建从检出的清单（`swift package dump-package`，约 2 秒）展开成 target 名，上游增删 target 不必改任何地方。
- **为什么生成、不提交**：清单里的 target 随上游变；提交一份展开后的列表会悄悄过时，漏掉的 target 就按整模块编，改它时整库重编。
- **名字撞车**：别的包若恰好有同名 target（MachOSwiftSection 有个 `Utilities`），它也会改成增量。只是运行慢一点，结果不受影响。
- **名单里的库没有本地检出**：打一行警告后跳过，那个库照样整模块。

daemon 的两个名字写成精确匹配：读三个原生工程的 target 表，不以 `RuntimeViewer` 开头的正好是这两个加 `runtime-viewer-cli`；四个本地包里只有命令插件 `UpdatePackages` 不以它开头，插件不进 App。

### `RunScript.sh`

```bash
OPTIMIZE_DEPENDENCIES=true
# ...
        --unoptimized-dependencies) OPTIMIZE_DEPENDENCIES=false; shift;;
        --incremental-dependencies) INCREMENTAL_DEPENDENCIES_OVERRIDDEN=true; INCREMENTAL_DEPENDENCIES_OVERRIDE="$2"; shift 2;;
# ...
DEPENDENCY_OPTIMIZATION_ARGUMENTS=()
if $OPTIMIZE_DEPENDENCIES; then
    if $LOCAL_DEPENDENCIES || [[ "$(basename "$WORKSPACE")" == "RuntimeViewer-Local.xcworkspace" ]]; then
        local_dependency_optimization_file="$DERIVED_DATA/OptimizedDependencies/LocalDependencies.xcconfig"
        # incremental_dependency_names: --incremental-dependencies, else IncrementalLocalDependencies.txt.
        # write_local_dependency_optimization_file: #include the main file, then for each listed
        # library with a checkout beside this one, swift package dump-package | its regular and
        # macro targets -> SWIFT_COMPILATION_MODE[config=Debug*][target=<name>] = singlefile.
        $DRY_RUN || write_local_dependency_optimization_file "$local_dependency_optimization_file"
        DEPENDENCY_OPTIMIZATION_ARGUMENTS=(-xcconfig "$local_dependency_optimization_file")
        log "Third-party packages build optimized and whole-module, the local checkouts of <list> incrementally (...)"
    else
        DEPENDENCY_OPTIMIZATION_ARGUMENTS=(-xcconfig "$PROJECT_DIR/Configurations/OptimizedDependencies.xcconfig")
        log "Third-party packages build optimized and whole-module in the Debug configurations (...)"
    fi
else
    log "Third-party packages build unoptimized (--unoptimized-dependencies)"
fi
# ... xcodebuild build ... "${DEPENDENCY_OPTIMIZATION_ARGUMENTS[@]}" "${COMMON_XCODEBUILD_SETTINGS[@]}"
```

`set -u` 下空数组展开在 macOS 自带的 bash 3.2 里会报 unbound variable，实现时用 `${DEPENDENCY_OPTIMIZATION_ARGUMENTS[@]+"${DEPENDENCY_OPTIMIZATION_ARGUMENTS[@]}"}` 写法，并用 `--dry-run` 核对默认、本地依赖（`--local-deps` 与 Local workspace）和 `--unoptimized-dependencies` 几种情况。

### `Tuist/Package.swift`

```swift
#if TUIST
    let optimizesDependencies = processEnvironment["TUIST_UNOPTIMIZED_DEPENDENCIES"] != "1"
    // Tuist's recommended settings put SWIFT_OPTIMIZATION_LEVEL and SWIFT_COMPILATION_MODE on every
    // package target, which would outrank the project's values; third-party targets leave both out
    // and the projects state them.
    let thirdPartyDefaultSettings: DefaultSettings = .recommended(excluding: ["SWIFT_OPTIMIZATION_LEVEL", "SWIFT_COMPILATION_MODE"])
    func thirdPartyTargetSettings(base: SettingsDictionary) -> Settings {
        .settings(base: base, defaultSettings: thirdPartyDefaultSettings)
    }
    let dependencyDebugSettings: SettingsDictionary = optimizesDependencies
        ? ["SWIFT_OPTIMIZATION_LEVEL": "-O", "SWIFT_COMPILATION_MODE": "wholemodule", "GCC_OPTIMIZATION_LEVEL": "s", "ENABLE_TESTABILITY": "NO"]
        : ["SWIFT_OPTIMIZATION_LEVEL": "-Onone", "SWIFT_COMPILATION_MODE": "singlefile"]
    let dependencyReleaseSettings: SettingsDictionary = ["SWIFT_OPTIMIZATION_LEVEL": "-O", "SWIFT_COMPILATION_MODE": "wholemodule"]
    // incrementalUpstreamTargetSettings(base:): thirdPartyDefaultSettings, and SWIFT_COMPILATION_MODE =
    // singlefile in Debug and Debug-arm64e, for the targets of TUIST_INCREMENTAL_UPSTREAM_TARGETS.
    // unoptimizedDependencyTargets: IssueReporting at -Onone in Debug and Debug-arm64e.
    let debuggableSettings: SettingsDictionary =
        ["SWIFT_OPTIMIZATION_LEVEL": "-Onone", "GCC_OPTIMIZATION_LEVEL": "0", "ENABLE_TESTABILITY": "YES"]
    // A local package target: `base`, and in the Debug configurations what makes it debuggable again.
    func localPackageTargetSettings(base: SettingsDictionary) -> Settings {
        guard optimizesDependencies else { return .settings(base: base) }
        return .settings(base: base, configurations: [
            .debug(name: "Debug", settings: debuggableSettings),
            .debug(name: "Debug-arm64e", settings: debuggableSettings.merging(pointerAuthenticationSettings) { $1 }),
            .release(name: "Release", settings: pointerAuthenticationSettings),
        ])
    }
    // localPackageWarnings and localTestTargetSettings build their entries with
    // localPackageTargetSettings(base:), Capstone and Ccapstone with thirdPartyTargetSettings(base:),
    // the listed upstream libraries' targets with incrementalUpstreamTargetSettings(base:) and the other
    // upstream libraries' with thirdPartyTargetSettings(base:); baseSettings takes dependencyDebugSettings and
    // dependencyReleaseSettings per configuration and defaultSettings: thirdPartyDefaultSettings.
#endif
```

两个 Tuist 4.210 的行为决定了这个形状（读的是 `PackageInfoMapper.swift` 4.210.0 的源码，生成后读工程文件核对过）：

- **`baseSettings` 的按配置部分只写到包的工程层**，target 层的值来自 Tuist 套的默认设置。recommended 在 target 层写 Debug `-Onone`、增量，Release `-O`、整模块，所以只在工程层写 `-O` 时，GCC 优化级别与 testability 生效、Swift 的却仍是 `-Onone`。排除这两项后 target 层不写，三方 target 继承工程层的值；Release 原来由 target 层给的值改由工程层给，实际值不变。
- **target 的默认设置取它在 `targetSettings` 里那一项的，没有那一项才取 `baseSettings` 的**（`targetSettings?.defaultSettings ?? baseSettings.defaultSettings`）。所以有条目的三方 target（Capstone、Ccapstone、IssueReporting、本地依赖模式的上游库）要在自己的条目里也排除；本地包的条目照常用 recommended，再按配置写回 GCC 与 testability。

同一 target 在 `localPackageWarnings` 与 `localTestTargetSettings` 里不会同时出现（一个只收源码 target，一个只收测试 target），所以各自在构造时就调 `localPackageTargetSettings(base:)`，不需要事后合并两个 `Settings`。

## 替代方案考量

1. **另建一个名字不含 `debug` 的配置**（比如 `Develop`），让包按 Release 编。好处是 Xcode 界面里也生效。否：本地包也会按 Release 编——自家代码一起被优化、`DEBUG` 条件消失（`#if DEBUG` 注册的 Settings › Developer 页会不见）；新配置还要一套 `ServiceName/<configuration>.xcconfig`、各 service 的 bundle identifier、Tuist 的配置与缓存，改动面大得多。
2. **在清单里用 `unsafeFlags(["-O"])`**。否：远程包的 `unsafeFlags` 不被允许，自家清单里写只影响自家 target，正好与要的相反。
3. **`XCODE_XCCONFIG_FILE` 环境变量**，让 Xcode 界面也读覆盖文件。否：Xcode 从自己的进程环境读它，对这台 Mac 上 Xcode 编的每个工程都生效，没法限定到本仓库。后来的 XcodePlugins 插件按 workspace 填同一层，绕开了这一点（决策日志 2026-12-03）。
4. **命令行直接传 `SWIFT_OPTIMIZATION_LEVEL=-O`、不加条件**。否：自家 target 也被优化，用户要求自家代码保持可调试。
5. **自家 RuntimeViewerCore 也开优化**。否：用户决定保持 `-Onone`，Core 正是日常调试最多的地方；第 1 步的数据若显示热点主要在 Core，再拿数据重新讨论。
6. **维持现状，要看体感就编 Release**。否：这正是现在的痛点。

## 影响

### 用户可见变化

App 的最终用户看不到任何变化：Release 与发版构建不受影响。

对开发者：经 `RunScript.sh` 或 Tuist workspace 编出的 Debug / Debug-arm64e App，索引、建语料、准备交叉引用变快：三个系统镜像合计从 Release 的 3.4 倍降到约 1.1 倍；用本地检出的上游库时，名单里的 MachOSwiftSection 按增量编译，约 1.2 倍，改它一个文件的重编比整模块少四五秒（Ultra 实测，见落地步骤第 5 步）。代价是在 lldb 里停在三方库的帧上时，局部变量多半显示为已优化掉、单步会跳行。需要在三方库里调试时：`./RunScript.sh --unoptimized-dependencies`，或 `TUIST_UNOPTIMIZED_DEPENDENCIES=1 ./TuistScript.sh generate`（`watch` 只在它自己的环境里带着这个变量时才保持关闭）。

### 可发现性

默认开。`RunScript.sh` 每次构建开头打一行日志，说明三方包怎么编（整模块、哪些本地库增量、还是不优化）、怎么关、怎么换增量名单；`--help` 列出开关。根 `AGENTS.md` 的 Build Commands、`Configurations/AGENTS.md`、`Guides/TuistDevelopment.md`、`Guides/LocalDependencies.md` 都写明。

### 数据与配置兼容

不改任何用户数据、偏好或缓存格式。构建一侧：第一次带覆盖文件构建时，三方包全部重编一次，整模块 `-O` 比原来的增量 `-Onone` 冷编更久（实测见落地步骤第 4 步）；之后每次切换开关、或在默认与本地依赖模式之间切换，都会重编三方包。Tuist 的二进制缓存键随设置变化，落地后每种用到的配置要重跑一次 `./TuistScript.sh warm`，开关关闭时用的是另一组缓存。派生数据（Find 语料）按 RuntimeViewerCore 所在映像及其依赖的 `LC_UUID` 归档，重编出新映像后语料重建一次，这与以前每次改代码重编时一样。

### 平台与最低版本

只涉及 macOS App 的开发构建。`RunScript.sh` 一并构建的 Catalyst service、Catalyst helper 与模拟器载荷所链的包同样开优化，条件按 target 名与配置名求值，与平台无关。最低系统版本不变。

### 发布

不涉及：`ArchiveScript.sh` 不传覆盖文件，Release 与 Distribution 下覆盖文件也没有一行匹配；权限、entitlement、隐私清单、公证与 Sparkle 都不受影响。

## 落地步骤

1. ✅ **先测值不值得做** —— 改动地图第 1 行，在 Ultra 上跑，不提交（结果见「前期调研」的实测）
   - 行为：`benchmarkIndexingCorpusAndCrossReferences` 在三种构建下各跑一次并记下耗时：Debug、Debug 加覆盖文件、Release（加 `ENABLE_TESTABILITY=YES` 以便 `@testable import`）
   - 行为：`debugWithOptimizedDependenciesClosesMostOfTheGap`——Debug 加覆盖文件的耗时接近 Release 才继续；差距仍在三倍以上就停下，把各项耗时拿给用户
   - 行为：同时测一次三方包整模块编译，结果交用户决定（已纳入本提案，见决策日志）
2. ✅ **覆盖文件、`RunScript.sh` 与文档** —— 改动地图第 2–7、11 行
   - 行为：`runScriptPassesTheOverrideByDefault`——`./RunScript.sh --dry-run` 的 `xcodebuild` 命令带 `-xcconfig …/OptimizedDependencies.xcconfig`
   - 行为：`runScriptOmitsTheOverrideWhenAsked`——加 `--unoptimized-dependencies` 后不带，且不因空数组报错
   - 行为：`runScriptUsesTheGeneratedOverrideForLocalCheckouts`——`--local-deps` 或 `--workspace RuntimeViewer-Local.xcworkspace` 时带生成的 `LocalDependencies.xcconfig`（第 5 步改成按名单生成；最初是一份让所有包增量的固定文件）
   - 行为：`thirdPartyTargetsCompileOptimized`——构建日志里 MachOSwiftSection、MachOKit、Capstone 的编译命令带 `-O`，默认时带 `-whole-module-optimization`
   - 行为：`ownTargetsStayUnoptimized`——同一份日志里 RuntimeViewerCore、RuntimeViewerUsingAppKit、`runtime-viewer-cli` 与 daemon 的编译命令带 `-Onone` / `-O0`
   - 行为：`releaseBuildIsUnaffected`——`-configuration Release` 加覆盖文件时 `-showBuildSettings` 与不加时逐项相同
3. ✅ **Tuist 同步** —— 改动地图第 8–10 行
   - 行为：`tuistPackageTargetsMatchTheNativeBuild`——生成工程里三方包 target 在 Debug 两套配置下是 `-O` 整模块，本地包 target（含测试）是 `-Onone` 增量，Release 不变
   - 行为：`tuistSwitchRestoresUnoptimizedPackages`——`TUIST_UNOPTIMIZED_DEPENDENCIES=1` 生成后三方包回到 `-Onone`
   - 行为：`tuistCheckPasses`——`./TuistScript.sh check` 通过；`check --build` 两边都带优化
   - 本地依赖模式没生成核对：常驻检出的 Tuist workspace 正用着本地检出，`TuistScript.sh` 拒绝在功能 worktree 里再按本地模式生成，以免替换那个 workspace 的工程。第 5 步改用 `tuist dump package` 核对了清单求值的结果
4. ✅ **收尾** —— 全量 `RunScript.sh` 构建一次（Ultra），记下从空 DerivedData 的构建耗时与不带覆盖文件时的对比；用户在自己的 Mac 上编一次 Debug App 看体感；按 `finish-feature` 落地编号
   - ✅ App 构建（2026-12-02，Ultra）：按 `RunScript.sh` 的参数直接调 `xcodebuild` 编 Debug-arm64e 的 `RuntimeViewer macOS`（只多了关签名、去 x86_64），每次都用全新的构建目录，四种都通过、没有编译器崩溃。从空目录起的耗时：不带覆盖文件 183 秒；增量那份（本地检出时的效果）263 秒；整模块那份 227 秒，换新的 package PIF builder 230 秒。期间别的会话在编，负载 5–43，数字只能看量级：整模块冷编比现状多约四分之一；增量 `-O` 反而比整模块慢，因为每个文件都要把跨文件的工作重做一遍
   - ✅ 编译命令核对（整模块，新旧两种 builder 一样）：240 个 Swift 模块里 208 个是 `-O -whole-module-optimization`；32 个 `-Onone` 正好是所有 `RuntimeViewer*` 模块、`runtime_viewer_cli`、daemon 和 IssueReporting
   - ✅ `releaseBuildIsUnaffected`：Release 下 App target 加不加覆盖文件，生效设置逐项相同。加了以后多打印 `GCC_OPTIMIZATION_LEVEL = s` 与 `SWIFT_OPTIMIZATION_LEVEL = -O` 两行，它们本来就是 Xcode 的默认值，只因文件里声明了这两项才列出来
   - ✅ 增量那份的 `#include` 在 `xcodebuild` 里能解析：它只声明编译模式，却列出了主文件里的四个设置
   - ✅ 用户看过后收尾（2026-12-02），落地为 0120
5. ✅ **本地依赖模式只让常改的库增量** —— 改动地图里 `IncrementalLocalDependencies.txt`、`RunScript.sh`、`TuistScript.sh`、`Tuist/Package.swift` 与各文档的相应部分（决策日志 2026-12-02）
   - 行为：`onlyListedLibrariesCompileIncrementally`——生成的 `LocalDependencies.xcconfig` 先 `#include` 主文件，只给名单里的库（默认 MachOSwiftSection 的 28 个 target）写 `singlefile`，MachOKit、MachOKitExtensions 等其余本地库照样整模块
   - 行为：`runScriptGeneratesTheLocalOverride`——每次构建都重新生成（约 2 秒），`--dry-run` 只打印路径不写文件；名单里的库没有本地检出时打警告并跳过
   - 行为：`incrementalListCanBeOverriddenForOneBuild`——`--incremental-dependencies a,b` 换名单，空字符串表示一个都不增量
   - 行为：`tuistReadsTheSameList`——`TuistScript.sh` 本地依赖模式下从同一份名单（或 `TUIST_INCREMENTAL_DEPENDENCIES`）读出 target 名，`Tuist/Package.swift` 只给这些 target 写回增量，其余上游库整模块；不认识的库名打警告
   - ✅ RunScript 的生成逻辑单独跑过：默认名单得到 MachOSwiftSection 的 28 个 target；六种模式的 `--dry-run` 命令都对
   - ✅ Tuist：名单读取在默认、空值、带一个不存在的库名三种情况下都对；`tuist dump package` 带本地模式的环境变量求值，MachOSwiftSection 与 SwiftDump 在两个 Debug 配置下是 `singlefile`，MachOKit 是整模块，IssueReporting 与 RuntimeViewerCore 仍是 `-Onone`；`./TuistScript.sh check` 通过
   - ✅ 实测运行速度（2026-12-02，Ultra，RuntimeViewerCore 包的基准测试，与第 1 步同一套：三个系统镜像的索引、语料与交叉引用，全新构建目录，负载 4–9）：只让 MachOSwiftSection 增量的覆盖文件合计 61.8 秒，全部整模块 56.5 秒；对照第 1 步的 Release 52 秒，分别约 1.2 倍与 1.1 倍（原来全部增量是 1.7 倍）。多出的时间主要在 SwiftUICore 的语料（20.6 对 17.0 秒）
   - ✅ 实测改库的代价（同一台，负载 7–24）：临时 workspace 里放一份钉住版本的 MachOSwiftSection 检出顶替远程包（与 Local workspace 同一机制），编 `RuntimeViewerCore` 产品。改 MachOSwiftSection 一个文件后重编：增量 11–12 秒（只重编改到的文件），整模块 16–17 秒（整个模块按 `-O` 重编），下游模块都没重编；从空构建目录编，增量 215 秒，整模块 263 秒。远程包的检出测不了这一项：`xcodebuild` 每次构建前都把它重置回钉住的版本

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章** —— 不需要：机制写在 `Configurations/AGENTS.md`（维护者）与两份指南（用法）里。
- **有没有引入新术语** —— 没有。

**后续项**（已登记到提案索引的「暂缓的后续项」）：

- Tuist 本地依赖模式下按名单增量的真正生成核对：只用 `tuist dump package` 核对过清单求值，常驻检出下次按本地模式 `generate` 时看一眼生成工程里 MachOSwiftSection 的 target 是不是 `singlefile`、MachOKit 是不是整模块。
- IssueReporting 的 `-Onone` 例外：换了 Swift 工具链后试着去掉，Swift 6.4.2 在 `-O` 加 `DEBUG` 下编它会崩。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-02 | Created as Draft | Debug 版索引、建语料、准备交叉引用远慢于 Release；查明原因是 Debug 配置下所有包都按 `-Onone` 编，而 `xcodebuild -xcconfig` 能按 target 名只给三方包开优化 |
| 2026-12-02 | 定下三个前提 | 用户决定：自家 target（含 RuntimeViewerCore）保持 `-Onone`；只覆盖 `RunScript.sh` 与 Tuist workspace，Xcode 界面直接编 Debug workspace 不在范围；默认开，用开关关掉 |
| 2026-12-02 | Accepted | 用户批准，开始实现 |
| 2026-12-02 | In Progress | 功能分支 `feature/optimized-debug-dependencies` 开始实现 |
| 2026-12-02 | 基准测试改在 MacBook 上跑 | Ultra 当时有别的会话的构建，负载 15–24，测出的耗时不可比；MacBook 空闲，系统与 Xcode 版本和 Ultra 相同 |
| 2026-12-02 | Tuist 侧三方包的默认设置排除 `SWIFT_OPTIMIZATION_LEVEL` | 生成后读工程文件发现 Tuist 在每个包 target 层写 recommended 的 `-Onone`，只改工程层时 Swift 不生效；有 `targetSettings` 条目的 Capstone、Ccapstone 与上游库也要一并排除。依据见详细设计 |
| 2026-12-02 | IssueReporting 在 Debug 下保持 `-Onone` | 第 1 步加覆盖文件的构建里，Swift 6.4.2 为 swift-issue-reporting 只在 `DEBUG` 下编译的 Swift Testing 对接代码生成 IR 时崩溃，增量与整模块编译都崩；Release 不定义 `DEBUG`，不受影响。它不在热点路径上，覆盖文件与 Tuist 各加一行例外 |
| 2026-12-02 | 第 1 步完成，继续 | 加覆盖文件后合计耗时从 Release 的 3.4 倍降到 1.7 倍，低于三倍的停止线；整模块编译能再降到 1.1 倍，但超出本提案范围，交用户决定 |
| 2026-12-02 | 三方包改整模块编译，本地检出的上游库除外 | 用户决定：整模块把差距降到 1.1 倍，值得冷编慢一些；但用 Local workspace 或 `--local-deps` 改 MachO 库时，整库按 `-O` 重编会拖慢改库的循环，所以那时所有包按增量编译（`OptimizedDependenciesIncremental.xcconfig`，Tuist 本地依赖模式的 `localUpstreamTargetSettings`）。MachO 系列始终按三方包处理、开优化，用户特别强调过 |
| 2026-12-02 | 基准测试最终仍在 Ultra 上跑 | 更正上面「改在 MacBook 上跑」那一行：MacBook 上 `git fetch` 与 SwiftPM 拉取断线后挂起，拿不到新的 pin，只好回到 Ultra。负载 9–18，绝对耗时有噪声，但每轮在同一台机器上跑，倍数之间可以比较 |
| 2026-12-02 | 第 2、3 步完成 | 覆盖文件、增量变体、`RunScript.sh`、Tuist 与文档按整模块方案改完；Tuist 一侧的默认设置也排除了 `SWIFT_COMPILATION_MODE`。`./TuistScript.sh check` 通过；Ultra 上新旧两种 package PIF builder 编 App 都通过，编译命令里三方包是 `-O` 整模块，自家 target 是 `-Onone` |
| 2026-12-02 | 实现完成，待用户看过后收尾 | 配套文档：不需要单独的实现说明，机制写在 `Configurations/AGENTS.md`，用法写在 `Guides/LocalDependencies.md` 与 `Guides/TuistDevelopment.md`，落地时再确认。新术语：没有。没做的：用户在自己的 Mac 上看体感 |
| 2026-12-02 | 本地依赖模式下只有常改的库按增量编译 | 用户决定：MachOKit、MachOKitExtensions 很少改，又最吃优化（以前换成预编译的二进制就快了很多），整模块编更划算；常改的是 MachOSwiftSection。名单写在 `Configurations/IncrementalLocalDependencies.txt`，`RunScript.sh` 与 `TuistScript.sh` 共用，可用参数或环境变量临时覆盖；`RunScript.sh` 每次构建按名单生成覆盖文件，取代原来让所有包增量的 `OptimizedDependenciesIncremental.xcconfig` |
| 2026-12-02 | 第 5 步完成，待用户看过后收尾 | Ultra 实测：只让 MachOSwiftSection 增量时运行约是 Release 的 1.2 倍（全部整模块 1.1 倍，原来全部增量 1.7 倍），改它一个文件的重编比整模块少四五秒。名单、生成逻辑与 Tuist 读名单都核对过，`./TuistScript.sh check` 通过；Tuist 本地依赖模式仍没真正生成核对，原因同第 3 步 |
| 2026-12-02 | 落地为 0120，状态 Implemented | 用户看过后收尾。配套文档：不需要单独的实现说明或指南，机制与用法已写在 `Configurations/AGENTS.md` 与两份指南里；新术语：没有。Tuist 本地依赖模式的真正生成核对与 IssueReporting 例外的复查登记为暂缓的后续项 |
| 2026-12-03 | Xcode 界面构建由插件补上 | XcodePlugins 仓库（`MxIris-Reverse-Engineering/XcodePlugins`）的提案 0002 `workspace-overriding-build-settings`于 2026-12-02 落地：`XcodeOverridingBuildSettings` 插件在 Xcode 界面构建时把 workspace 的 `xcshareddata/OverridingBuildSettings.xcconfig` 填进 `XCODE_XCCONFIG_FILE` 那一层；`RuntimeViewer-Debug.xcworkspace` 与 `RuntimeViewer-Local.xcworkspace` 各带一份，只 `#include` `Configurations/OptimizedDependencies.xcconfig`。Local workspace 在界面里七个本地库全部整模块编，不照增量名单；没装插件时照旧全部 `-Onone`。第一条非目标随之划掉；用法写在 `Configurations/AGENTS.md` 与 `Guides/LocalDependencies.md` |
