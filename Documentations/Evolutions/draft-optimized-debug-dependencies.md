# Draft - Debug 构建里三方包开优化

- **状态**: Accepted
- **作者**: JH
- **创建日期**: 2026-12-02
- **最后更新**: 2026-12-02
- **所属愿景**: 无
- **关联提案**: [0053](0053-tuist-coexistence.md)（Tuist 与原生工程共存，`TuistScript.sh` 与 `Tuist/Package.swift` 的来处）、[0078](0078-local-dependencies-workspace.md)（本地依赖 workspace，`--local-deps` 下上游库同样按本提案开优化）
- **实现分支 / PR**: `feature/optimized-debug-dependencies`（worktree `.worktrees/RuntimeViewer-OptimizedDebugDependencies`），从 `next` 切出
- **配套文档**: 待定 —— 落地时登记实现说明 / 使用指南的链接
- **网页版**: 同目录同名的 `.html`

## 摘要

Debug 与 Debug-arm64e 下，经 `RunScript.sh` 和 Tuist workspace 构建的 App，把**三方 Swift 包**（MachOKit、MachOSwiftSection、swift-demangling、Capstone、RxSwift……）按 `-O` 编译，**自家的 target**（名字以 `RuntimeViewer` 开头的原生 target 与本地包 target，加上 `runtime-viewer-cli` 和两个 daemon target）照旧 `-Onone`，单步调试不受影响。原生 workspace 靠一份命令行覆盖文件 `Configurations/OptimizedDependencies.xcconfig`（`xcodebuild -xcconfig`，按 `[config=Debug*]` 与 `[target=…]` 条件求值），Tuist workspace 靠 `Tuist/Package.swift` 里按配置写的包设置。默认开；要在三方库里看局部变量时，`RunScript.sh --unoptimized-dependencies` 或 `TUIST_UNOPTIMIZED_DEPENDENCIES=1` 关掉。Release、Distribution 与发版流程不变。

## 动机

Debug 版的 App 索引镜像、加载 Find 语料、准备交叉引用都要等很久，而 Release 版几乎立即完成。开发时要验证改动只能用 Debug 构建，于是每次试功能都在等这几项后台工作；要判断真实体感又只能另编 Release，Release 没有 Debug 菜单和 Settings › Developer，也编得更慢。

证据：

- [`ResolvedIssues/2026-10-17-cross-reference-queries-slow-and-cpu-bound.md`](../ResolvedIssues/2026-10-17-cross-reference-queries-slow-and-cpu-bound.md) 第 ④ 条：Debug 构建的测试只扫 Foundation 一个镜像的类型引用要 3.4 秒，库在 Release 下六个大镜像单线程合计 1.15 秒——同样的工作量差一个数量级以上。那份记录的结论是「没有按目标单独打开优化的办法，不修」；下面的调研表明，这个结论只对 SwiftPM 命令行（`swift build` / `swift test`）成立，对 `xcodebuild` 不成立。
- 这三项工作的热点代码——解析 Mach-O、读 Swift / ObjC 元数据、demangle、打印接口、反汇编——几乎都在三方包里（MachOKit、MachOKitExtensions、MachOObjCSection、MachOSwiftSection、swift-demangling、swift-semantic-string、swift-capstone）。它们大量使用泛型，`-Onone` 下泛型不特化、不内联，每次调用都经元数据间接分派，这是 Debug 与 Release 差距的主要来源（推测，第 1 步实测确认）。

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
- Tuist 4.210 的 `PackageSettings.targetSettings` 类型是 `[String: Settings]`（`ProjectDescription.swiftinterface`），`Settings` 带 `configurations`，可以只在 Debug 两套配置下给本地包 target 写回 `-Onone`。Tuist 对包 target 是否照搬 `targetSettings` 的按配置部分，**尚未实测**，第 3 步用生成工程的 `-showBuildSettings` 核对。
- 三方包大多来自 Tuist 的二进制缓存。缓存键含构建设置，改设置后旧缓存不再命中，要重跑一次 `./TuistScript.sh warm`（每种用到的配置各一次）；没预热时 Tuist 从源码编这些包，结果正确、只是慢。
- `Tuist/Package.swift` 已经用 `TUIST_LOCAL_UPSTREAM_*` 环境变量（`ProcessInfo` 读取）切换清单内容，新开关照同一写法。
- `TuistScript.sh` 的 `build_app_in`（第 1302–1319 行）照 `RunScript.sh` 的参数编 App，`build` 与 `check --build` 都用它；`check --build` 用它编原生 workspace 作对照，两边要同样开优化才算比较同一种 App。

**代价的参照**：

- [`Guides/TuistDevelopment.md`](../Guides/TuistDevelopment.md)：按 `RunScript.sh` 的参数从空 DerivedData 编 Debug 全量 App 要 504 秒（不用 Tuist 缓存）。三方包开 `-O` 后全量编译会更慢，增量编译基本不受影响（三方包很少变）；增加多少第 1 步实测。
- `-O` 去掉三方包里的 `assert`。包测试经 `swift test` 编，仍是 `-Onone`，断言照样在测试里生效；只有 Debug App 不再因三方包的断言停下。

**尚未验证**：开优化后 Debug App 与 Release 的差距还剩多少。如果热点有相当一部分在 RuntimeViewerCore 自己的代码里，只优化三方包的收益有限——第 1 步先测，测出来收益不够就停下汇报。

## 提议方案

1. **新增 `Configurations/OptimizedDependencies.xcconfig`**：只在 `[config=Debug*]` 下生效，先给所有 target 写 `SWIFT_OPTIMIZATION_LEVEL = -O`、`GCC_OPTIMIZATION_LEVEL = s`、`ENABLE_TESTABILITY = NO`，再对 `RuntimeViewer*`、`runtime-viewer-cli`、`com.JH.RuntimeViewerService`、`com.mxiris.runtimeviewer.service` 写回 `-Onone`、`0`、`YES`。Release 与 Distribution 下没有一行匹配，传了也不起作用。
2. **`RunScript.sh` 默认传 `-xcconfig Configurations/OptimizedDependencies.xcconfig`**；新开关 `--unoptimized-dependencies` 不传。启动时打一行日志说明三方包是否优化、怎么关。`--local-deps` 与本地 workspace 下的上游库同样算三方包。
3. **Tuist 同步**：`Tuist/Package.swift` 在 `baseSettings` 的 `Debug`、`Debug-arm64e` 两个配置里加同样三项，在 `targetSettings` 里给本地包的 target 在这两个配置下写回原值；环境变量 `TUIST_UNOPTIMIZED_DEPENDENCIES=1` 时两处都不加。`TuistScript.sh` 的 `build_app_in` 编原生 workspace 时也传覆盖文件（环境变量设了就不传），`check --build` 两边保持同一种构建。
4. **文档同批更新**，并更正那份「没有办法」的旧结论。

### 非目标

- **直接在 Xcode 里打开 Debug / Local workspace 编译**：Xcode 界面传不了 `-xcconfig`，这条路照旧全部 `-Onone`。要覆盖它只能另建一个名字不含 `debug` 的配置，代价见替代方案 1。用户确认平时走 `RunScript.sh` 与 Tuist；在 Xcode 里打开 Tuist workspace 也享受得到。
- **SwiftPM 命令行的包测试**（`swift build` / `swift test`）：没有按包开优化的办法，保持 `-Onone`，断言照常生效。
- **自家代码**：RuntimeViewerCore 等自家 target 保持 `-Onone`（用户决定）。
- **编译模式**：三方包保持 Debug 的增量编译，不改整模块编译（`wholemodule`）；第 1 步顺带测一次整模块，差距大就记成后续项，不在本提案做。
- **Release、Distribution、`ArchiveScript.sh`、发版工作流**：不碰。
- **iOS 端**（`RuntimeViewerUsingUIKit`、`BuildJailbrokenIPAScript.sh`）：不走 `RunScript.sh`，不在本次范围。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| 临时基准测试（不提交，放在 Ultra 的验证分支） | 新增 | 用本地 engine 对一组固定的系统镜像索引、建 Find 语料、准备交叉引用，分别计时，照 `RuntimeInterfaceCorpusStoreTests`、`CrossReferencePreparedByteCountTests` 的写法 | 拿数字决定值不值得做、做完收益多少 | 1 |
| `Configurations/OptimizedDependencies.xcconfig` | 新增 | 上面第 1 条的全部内容，带注释说明为什么是命令行覆盖、为什么要写回自家 target | 唯一能同时到达包 target 又能按 target 区分的设置层 | 2 |
| `RunScript.sh` | 修改 | 新变量 `OPTIMIZE_DEPENDENCIES=true`；解析 `--unoptimized-dependencies`；构建命令加 `-xcconfig`；日志一行；文件头用法注释加一行（`--help` 打印的行号范围随之调整） | 默认开、可关 | 2 |
| `Configurations/AGENTS.md` | 修改 | 新增一节「Optimized third-party packages in the Debug configurations」：机制、写回自家 target 的名单、新 target 不以 `RuntimeViewer` 开头时要加进覆盖文件、开关 | 改构建设置的 agent 先读这里 | 2 |
| `AGENTS.md`（根） | 修改 | Build Commands 代码块加 `./RunScript.sh --unoptimized-dependencies` 一行，正文一句指向 `Configurations/AGENTS.md` | 用法一眼可见 | 2 |
| `Documentations/Guides/LocalDependencies.md` | 修改 | 说明本地上游库在 Debug 下同样开优化，要单步进去时加 `--unoptimized-dependencies` | 本地模式正是常在上游库里调试的场景 | 2 |
| `Documentations/ResolvedIssues/2026-10-17-cross-reference-queries-slow-and-cpu-bound.md` | 修改 | 第 ④ 条末尾补一句后记：结论只对 SwiftPM 命令行成立，`xcodebuild` 构建已由本提案开优化，附链接 | 旧结论会误导后来的人 | 2 |
| `Tuist/Package.swift` | 修改 | 读 `TUIST_UNOPTIMIZED_DEPENDENCIES`；`baseSettings` 的 `Debug`、`Debug-arm64e` 加三项；新 `localPackageDebuggability` 字典按配置写回本地包 target（含测试 target）的原值，并入 `targetSettings` | Tuist workspace 与原生构建一致，在 Xcode 里打开也生效 | 3 |
| `TuistScript.sh` · `build_app_in` | 修改 | 编原生 workspace 时传 `-xcconfig`（环境变量设了就不传）；用法注释提一句环境变量 | `check --build` 两边比较同一种构建 | 3 |
| `Documentations/Guides/TuistDevelopment.md` | 修改 | 「日常用法」加开关与「改完要重新 warm」；「与原生构建的已知差异」核对后不需要新条目则不加 | 使用指南跟上 | 3 |
| `Documentations/Evolutions/README.md` | 修改 | 草案一行；落地时改编号与状态 | 索引 | 2、4 |

## 架构图

改了什么：原生 workspace 的设置栈多了一层，三方包 target 的优化级别变了，自家 target 不变。

```text
xcodebuild (RunScript.sh; TuistScript.sh build_app_in for the native workspace)
+ -xcconfig Configurations/OptimizedDependencies.xcconfig      (omitted with --unoptimized-dependencies)

Settings stack per target, highest precedence first (Swift Build):
+ command-line xcconfig     SWIFT_OPTIMIZATION_LEVEL[config=Debug*] = -O
+                           SWIFT_OPTIMIZATION_LEVEL[config=Debug*][target=RuntimeViewer*] = -Onone
  command-line settings     EXCLUDED_ARCHS=x86_64, build stamps
  target xcconfig           Configurations/<target>/...                  (native targets only)
  project xcconfig          Configurations/RuntimeViewerUsingAppKitProject/Debug*.xcconfig
  package configuration     "Debug" (configuration name contains "debug") -> -Onone

Debug-arm64e build, effective SWIFT_OPTIMIZATION_LEVEL:
  RuntimeViewerUsingAppKit, RuntimeViewerServicePlugin, ... (native)    -Onone        (unchanged)
  runtime-viewer-cli, com.mxiris.runtimeviewer.service, ...             -Onone        (unchanged)
  RuntimeViewerCore, RuntimeViewerAppCore, ... (local packages)          -Onone        (unchanged)
~ MachOKit, MachOSwiftSection, Demangling, Capstone, RxSwift, ...        -Onone -> -O
```

Tuist workspace：同样的结果写进清单。

```text
Tuist/Package.swift  PackageSettings
~ baseSettings.configurations
~   Debug          + SWIFT_OPTIMIZATION_LEVEL=-O  GCC_OPTIMIZATION_LEVEL=s  ENABLE_TESTABILITY=NO
~   Debug-arm64e   + (same)                       ENABLE_POINTER_AUTHENTICATION=YES
    Release          ENABLE_POINTER_AUTHENTICATION=YES                          (unchanged)
~ targetSettings
+   localPackageDebuggability[local package targets]
+     Debug, Debug-arm64e: SWIFT_OPTIMIZATION_LEVEL=-Onone  GCC_OPTIMIZATION_LEVEL=0  ENABLE_TESTABILITY=YES

TUIST_UNOPTIMIZED_DEPENDENCIES=1  ->  none of the + lines above
Binary cache key includes the settings  ->  ./TuistScript.sh warm once per configuration
```

## 详细设计

### 覆盖文件

```xcconfig
// Configurations/OptimizedDependencies.xcconfig
//
// Passed to xcodebuild with -xcconfig by RunScript.sh (and by TuistScript.sh for the native
// workspace), unless --unoptimized-dependencies. A command-line xcconfig is the one settings layer
// that reaches SwiftPM package targets and can still tell targets apart: in a configuration whose
// name contains "debug", Swift Build builds every package with the package's own Debug
// configuration (-Onone), and the project's xcconfig files never reach package targets.
//
// [config=Debug*] matches Debug and Debug-arm64e for native targets and the packages' own "Debug";
// nothing here applies to Release or Distribution.

// Third-party packages: optimized, as in Release.
SWIFT_OPTIMIZATION_LEVEL[config=Debug*] = -O
GCC_OPTIMIZATION_LEVEL[config=Debug*] = s
ENABLE_TESTABILITY[config=Debug*] = NO

// Our own targets keep what the Debug configurations give them. Later assignments win, so these
// come after the lines above. A new target whose name does not start with RuntimeViewer gets a
// block of its own here.
SWIFT_OPTIMIZATION_LEVEL[config=Debug*][target=RuntimeViewer*] = -Onone
GCC_OPTIMIZATION_LEVEL[config=Debug*][target=RuntimeViewer*] = 0
ENABLE_TESTABILITY[config=Debug*][target=RuntimeViewer*] = YES

SWIFT_OPTIMIZATION_LEVEL[config=Debug*][target=runtime-viewer-cli] = -Onone
GCC_OPTIMIZATION_LEVEL[config=Debug*][target=runtime-viewer-cli] = 0
ENABLE_TESTABILITY[config=Debug*][target=runtime-viewer-cli] = YES

SWIFT_OPTIMIZATION_LEVEL[config=Debug*][target=com.*.service] = -Onone
SWIFT_OPTIMIZATION_LEVEL[config=Debug*][target=com.JH.RuntimeViewerService] = -Onone
// (GCC_OPTIMIZATION_LEVEL and ENABLE_TESTABILITY likewise for both daemon targets)
```

实现时 daemon 的两个名字写成精确匹配还是 `com.*` 通配，以 `-showBuildSettings` 核对结果为准；三方包里不能有 target 被通配误伤。

### `RunScript.sh`

```bash
OPTIMIZE_DEPENDENCIES=true
# ...
        --unoptimized-dependencies) OPTIMIZE_DEPENDENCIES=false; shift;;
# ...
OPTIMIZED_DEPENDENCIES_XCCONFIG="$PROJECT_DIR/Configurations/OptimizedDependencies.xcconfig"
DEPENDENCY_OPTIMIZATION_ARGUMENTS=()
if $OPTIMIZE_DEPENDENCIES; then
    DEPENDENCY_OPTIMIZATION_ARGUMENTS=(-xcconfig "$OPTIMIZED_DEPENDENCIES_XCCONFIG")
    log "Third-party packages build optimized in Debug configurations (--unoptimized-dependencies to step into them in lldb)"
else
    log "Third-party packages build unoptimized (-Onone)"
fi
# ... xcodebuild build ... "${DEPENDENCY_OPTIMIZATION_ARGUMENTS[@]}" "${COMMON_XCODEBUILD_SETTINGS[@]}"
```

`set -u` 下空数组展开在 macOS 自带的 bash 3.2 里会报 unbound variable，实现时用 `${DEPENDENCY_OPTIMIZATION_ARGUMENTS[@]+"${DEPENDENCY_OPTIMIZATION_ARGUMENTS[@]}"}` 写法并用 `--dry-run` 核对两种开关。

### `Tuist/Package.swift`

```swift
let optimizesDependencies = processEnvironment["TUIST_UNOPTIMIZED_DEPENDENCIES"] != "1"

#if TUIST
    // Third-party packages build optimized in the Debug configurations, as RunScript.sh builds them
    // through Configurations/OptimizedDependencies.xcconfig; the local packages' targets keep -Onone.
    let optimizedDependencySettings: SettingsDictionary = optimizesDependencies
        ? ["SWIFT_OPTIMIZATION_LEVEL": "-O", "GCC_OPTIMIZATION_LEVEL": "s", "ENABLE_TESTABILITY": "NO"]
        : [:]
    let debuggableSettings: SettingsDictionary =
        ["SWIFT_OPTIMIZATION_LEVEL": "-Onone", "GCC_OPTIMIZATION_LEVEL": "0", "ENABLE_TESTABILITY": "YES"]
    let localPackageDebuggability: [String: Settings] = optimizesDependencies
        ? Dictionary(
            (LocalPackages.sourceTargetNames + LocalPackages.testTargetNames.flatMap(\.targets)).map { targetName in
                (targetName, Settings.settings(configurations: [
                    .debug(name: "Debug", settings: debuggableSettings),
                    .debug(name: "Debug-arm64e", settings: debuggableSettings),
                    .release(name: "Release"),
                ]))
            },
            uniquingKeysWith: { first, _ in first }
        )
        : [:]
    // baseSettings: .debug(name: "Debug", settings: optimizedDependencySettings),
    //               .debug(name: "Debug-arm64e", settings: ["ENABLE_POINTER_AUTHENTICATION": "YES"].merging(optimizedDependencySettings) { $1 }),
    // targetSettings: ... .merging(localPackageDebuggability, uniquingKeysWith: merge both Settings)
#endif
```

`targetSettings` 里同一 target 已有 `localPackageWarnings` 或 `localTestTargetSettings` 的 `Settings`，字典的 `merging { $1 }` 会把前者整个换掉。实现时把三者按 target 合成一个 `Settings`（`base` 取并、`configurations` 取写回的那份），不能直接 `merging`。

## 替代方案考量

1. **另建一个名字不含 `debug` 的配置**（比如 `Develop`），让包按 Release 编。好处是 Xcode 界面里也生效。否：本地包也会按 Release 编——自家代码一起被优化、`DEBUG` 条件消失（`#if DEBUG` 注册的 Settings › Developer 页会不见）；新配置还要一套 `ServiceName/<configuration>.xcconfig`、各 service 的 bundle identifier、Tuist 的配置与缓存，改动面大得多。
2. **在清单里用 `unsafeFlags(["-O"])`**。否：远程包的 `unsafeFlags` 不被允许，自家清单里写只影响自家 target，正好与要的相反。
3. **`XCODE_XCCONFIG_FILE` 环境变量**，让 Xcode 界面也读覆盖文件。否：Xcode 从自己的进程环境读它，对这台 Mac 上 Xcode 编的每个工程都生效，没法限定到本仓库。
4. **命令行直接传 `SWIFT_OPTIMIZATION_LEVEL=-O`、不加条件**。否：自家 target 也被优化，用户要求自家代码保持可调试。
5. **自家 RuntimeViewerCore 也开优化**。否：用户决定保持 `-Onone`，Core 正是日常调试最多的地方；第 1 步的数据若显示热点主要在 Core，再拿数据重新讨论。
6. **维持现状，要看体感就编 Release**。否：这正是现在的痛点。

## 影响

### 用户可见变化

App 的最终用户看不到任何变化：Release 与发版构建不受影响。

对开发者：经 `RunScript.sh` 或 Tuist workspace 编出的 Debug / Debug-arm64e App，索引、建语料、准备交叉引用变快（幅度第 1 步实测后写入）。代价是在 lldb 里停在三方库的帧上时，局部变量多半显示为已优化掉、单步会跳行。需要在三方库里调试时：`./RunScript.sh --unoptimized-dependencies`，或 `TUIST_UNOPTIMIZED_DEPENDENCIES=1 ./TuistScript.sh generate`（`watch` 只在它自己的环境里带着这个变量时才保持关闭）。

### 可发现性

默认开。`RunScript.sh` 每次构建开头打一行日志，说明三方包是否优化、怎么关；`--help` 列出开关。根 `AGENTS.md` 的 Build Commands、`Configurations/AGENTS.md`、`Guides/TuistDevelopment.md`、`Guides/LocalDependencies.md` 都写明。

### 数据与配置兼容

不改任何用户数据、偏好或缓存格式。构建一侧：第一次带覆盖文件构建时，三方包全部重编一次；之后每次切换开关都会重编三方包。Tuist 的二进制缓存键随设置变化，落地后每种用到的配置要重跑一次 `./TuistScript.sh warm`，开关关闭时用的是另一组缓存。派生数据（Find 语料）按 RuntimeViewerCore 所在映像及其依赖的 `LC_UUID` 归档，重编出新映像后语料重建一次，这与以前每次改代码重编时一样。

### 平台与最低版本

只涉及 macOS App 的开发构建。`RunScript.sh` 一并构建的 Catalyst service、Catalyst helper 与模拟器载荷所链的包同样开优化，条件按 target 名与配置名求值，与平台无关。最低系统版本不变。

### 发布

不涉及：`ArchiveScript.sh` 不传覆盖文件，Release 与 Distribution 下覆盖文件也没有一行匹配；权限、entitlement、隐私清单、公证与 Sparkle 都不受影响。

## 落地步骤

1. **先测值不值得做** —— 改动地图第 1 行，在 Ultra 上跑，不提交
   - 行为：`benchmarkIndexingCorpusAndCrossReferences` 在三种构建下各跑一次并记下耗时：Debug、Debug 加覆盖文件、Release（加 `ENABLE_TESTABILITY=YES` 以便 `@testable import`）
   - 行为：`debugWithOptimizedDependenciesClosesMostOfTheGap`——Debug 加覆盖文件的耗时接近 Release 才继续；差距仍在三倍以上就停下，把各项耗时拿给用户
   - 行为：同时测一次三方包整模块编译，结果写进「非目标」后面的后续项
2. **覆盖文件、`RunScript.sh` 与文档** —— 改动地图第 2–7、11 行
   - 行为：`runScriptPassesTheOverrideByDefault`——`./RunScript.sh --dry-run` 的 `xcodebuild` 命令带 `-xcconfig …/OptimizedDependencies.xcconfig`
   - 行为：`runScriptOmitsTheOverrideWhenAsked`——加 `--unoptimized-dependencies` 后不带，且不因空数组报错
   - 行为：`thirdPartyTargetsCompileOptimized`——构建日志里 MachOSwiftSection、MachOKit、Capstone 的编译命令带 `-O` / `-Os`
   - 行为：`ownTargetsStayUnoptimized`——同一份日志里 RuntimeViewerCore、RuntimeViewerUsingAppKit、`runtime-viewer-cli` 与 daemon 的编译命令带 `-Onone` / `-O0`
   - 行为：`releaseBuildIsUnaffected`——`-configuration Release` 加覆盖文件时 `-showBuildSettings` 与不加时逐项相同
3. **Tuist 同步** —— 改动地图第 8–10 行
   - 行为：`tuistPackageTargetsMatchTheNativeBuild`——生成工程里三方包 target 在 Debug 两套配置下是 `-O`，本地包 target（含测试）是 `-Onone`，Release 不变
   - 行为：`tuistSwitchRestoresUnoptimizedPackages`——`TUIST_UNOPTIMIZED_DEPENDENCIES=1` 生成后三方包回到 `-Onone`
   - 行为：`tuistCheckPasses`——`./TuistScript.sh check` 通过；`check --build` 两边都带优化
4. **收尾** —— 全量 `RunScript.sh` 构建一次（Ultra），记下从空 DerivedData 的构建耗时与不带覆盖文件时的对比；用户在自己的 Mac 上编一次 Debug App 看体感；按 `finish-feature` 落地编号

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章** —— 机制写在 `Configurations/AGENTS.md`（维护者）与两份指南（用法）里，预计不需要单独的实现说明，落地时再确认。
- **有没有引入新术语** —— 预计没有。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-02 | Created as Draft | Debug 版索引、建语料、准备交叉引用远慢于 Release；查明原因是 Debug 配置下所有包都按 `-Onone` 编，而 `xcodebuild -xcconfig` 能按 target 名只给三方包开优化 |
| 2026-12-02 | 定下三个前提 | 用户决定：自家 target（含 RuntimeViewerCore）保持 `-Onone`；只覆盖 `RunScript.sh` 与 Tuist workspace，Xcode 界面直接编 Debug workspace 不在范围；默认开，用开关关掉 |
| 2026-12-02 | Accepted | 用户批准，开始实现 |
