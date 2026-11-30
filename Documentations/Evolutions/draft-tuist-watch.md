# Draft - Tuist workspace 随本地包的文件增删自动重新生成

- **状态**: Accepted
- **作者**: JH
- **创建日期**: 2026-11-30
- **最后更新**: 2026-11-30
- **所属愿景**: 无
- **关联提案**: [0053](0053-tuist-coexistence.md)（Tuist 与原生工程共存，`TuistScript.sh` 的来处）、[0082](0082-tuist-local-dependencies.md)（本地依赖模式，watch 要跟着它换监视范围）
- **实现分支 / PR**: `feature/tuist-watch`（worktree `.worktrees/RuntimeViewer-TuistWatch`），从 `next` 切出
- **配套文档**: 待定 —— 落地时更新 [使用指南：Tuist 开发 workspace](../Guides/TuistDevelopment.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

给 `TuistScript.sh` 加一个 `watch` 命令：在终端里一直开着，每 2 秒看一次四个本地包的源码目录，发现有文件新增、删除或改名，或者某个清单
（`Package.swift`、Tuist 描述文件）的内容变了，等它安静 2 秒后自动跑一次 `generate`。它按上次生成用的配置和检出记下的依赖模式生成；
工作区已经是最新的就什么都不做。为了让 watch 不和别的命令同时改生成的工程，同一个检出里的 `install` / `generate` / `warm` / `build` /
`check` 从此一次只跑一个，后来的等前一个跑完；watch 自己只能开一个。为此每次成功生成都在检出里记下用的配置与输入的摘要。只改已有
文件的内容不会触发生成；发版、CI 与原生工程都不受影响。

## 动机

RuntimeViewer 的 App 代码大多在四个本地包里（`RuntimeViewerCore`、`RuntimeViewerPackages`、`RuntimeViewerMCP`、`RuntimeViewerCommandLine`，
共约 1,300 个源文件）。开发用的 `RuntimeViewer-Tuist.xcworkspace` 把这四个包也交给 Tuist 转成 Xcode 工程，而 Tuist 转换时把每个源文件逐个
写进工程（普通 group，不是 Xcode 16 的同步文件夹）。于是：

- 在磁盘上增删、改名一个源文件，Xcode 里的工程不会跟着变：新文件不编译，删掉的文件报 `Build input file cannot be found`，直到手动跑
  `./TuistScript.sh generate`（使用指南「日常用法」表第一行，`Documentations/Guides/TuistDevelopment.md:53`）。
- 这类改动多半不在 Xcode 里发生：agent 新建或拆分文件、切分支、合并都直接写磁盘，每次都要有人记得去重新生成。
- 改了某个 `Package.swift` 也一样要手动 `generate`（同一张表第二行）。

用户的要求是：增删文件以后不必再手动重新生成。

## 前期调研

- **Tuist 转换 package 时只用普通 group，没有开关**：`PackageInfoMapper` 把 `buildableFolders` 写死为空，源文件按 `sources` / `exclude`
  展开成 glob（Tuist main 的 `cli/Sources/TuistLoader/SwiftPackageManager/PackageInfoMapper.swift:1494` 与 `:2384` 起的
  `SourceFilesList.from`，正式版 4.218.5 相同）；`PackageSettings` 里没有相关选项，GitHub 上也没有在做的 issue 或 PR。本仓库钉的是
  4.210.0（`mise.toml`）。所以「让本地包工程改用同步文件夹」只能改 Tuist 本身，见替代方案 1。
- **App 工程不受影响**：`RuntimeViewerUsingAppKit/Project.swift` 的 target 都用 `buildableFolders`，Xcode 自己跟随目录变化，不必监视。
- **四个本地包都是标准布局**：每个 target 一个 `Sources/<名字>` 目录，清单里没有 `sources:`、`exclude:`、`.copy`；两个 target 带
  `.process("Resources")`（`RuntimeViewerPackages/Package.swift:458`、`:529`），几个 ObjC/C target 各有一个 `include/` 头文件。
- **一次生成约 35 秒**：`Products/Logs/Tuist/generate-Debug.log`（2026-11-30）记录 `tuist generate` 用了 32.5 秒，之后脚本还要重排 workspace
  导航栏。这决定了不能每次保存都生成，只能在文件集合变化时生成。
- **扫描很便宜**：对四个包的 `Sources` 与 `Tests` 列出全部文件、排序、算 SHA-256，实测 0.02 秒（约 1,300 个文件），每 2 秒轮询一次的开销
  可以忽略。
- **本机没有事件式文件监视工具**：`fswatch`、`watchexec` 都没装；要用就得给每台开发机加一个 Homebrew 依赖。
- **脚本目前没有任何互斥**：`build` 与 `check` 先按要编的配置生成、退出时再生成回 Debug（`generate_for_this_command`，
  `TuistScript.sh:1102`；`restore_resting_generation`，`:624`）；`warm` 收尾也生成（`:1129`）。watch 若在这期间插进一次生成，两边会交替
  改写同一批工程文件。生成只有两个调用点：`generate_workspace`（`:609`）与 `restore_resting_generation`（`:624`）。
- **锁必须按检出算，不能按存储目录算**：使用指南「存放位置」一节要求 agent 用自己的 `TUIST_SCRIPT_ROOT`，它的 `Work/<checkout>/` 与用户的
  不同，但两边生成的都是同一个检出里的工程与 workspace。检出里已有同类状态文件 `Tuist/.local-dependencies`（`TuistScript.sh:90`，
  `.gitignore:66`）。
- **macOS 自带 `/usr/bin/lockf`**：`lockf [-knsw] [-t seconds] file command`，用 flock(2) 语义，持有锁直到 command 退出，进程怎么结束都会
  释放；`-k` 保留锁文件（并发时保证次序），`-t 0` 拿不到立刻失败，此时退出码为 `EX_TEMPFAIL`（75）（`man lockf`）。
- **每次生成前的 SourceEditor 检查不联网**：`generate` 先跑 `FetchSourceEditorScript.sh`，框架已就位时只比较两份 pin 文件就退出
  （`FetchSourceEditorScript.sh:110`），所以 watch 每次直接调用脚本自己的 `generate` 不会多出网络请求。
- **Tuist 把哪些目录当成一个文件**：Tuist 4.210 的 `isOpaqueDirectory`（`cli/Sources/TuistSupport/Extensions/AbsolutePath+Extras.swift:76`）
  列出 `xcassets`、`scnassets`、`xcdatamodel`、`xcdatamodeld`、`docc`、`playground`、`bundle`、`mlmodelc`、`xcmappingmodel`、`icon`、`nib`。
  这些目录里面的增删（例如往资源目录加一张图）不改变 Tuist 生成的工程，不必触发。
- **本地依赖模式不映射测试**：`Workspace.swift` 与 `TuistScript.sh` 开头的说明都写明这个模式下没有包的测试 target，所以那时 `Tests/`
  的变化不必触发；反过来六个上游库的 `Sources/` 由 Tuist 从它们的检出转换，变化需要触发。
- **推测，未在本仓库验证**：在 Xcode 里用 New File 新建的文件，Xcode 会自己写进生成的工程，眼下不重新生成也能编；真正漏掉的是在 Xcode
  之外发生的增删。

## 提议方案

1. **新命令 `./TuistScript.sh watch`**：前台运行，Ctrl-C 停止。每 2 秒算一次「监视输入」的清单（见详细设计）：四个本地包 `Sources/`、
   `Tests/` 下的文件路径（本地依赖模式下改为四个包的 `Sources/` 加六个上游库检出的 `Sources/`），不透明目录只算一项，隐藏文件与 `~`
   结尾的备份文件不算；再加上清单文件的内容摘要。清单与上次成功生成时记下的摘要不同、且与上一次轮询相同（已安静一个间隔）时，
   调用 `./TuistScript.sh generate --configuration <上次生成用的配置>`。
2. **生成记录**：每次成功生成后，在 `Tuist/.generated-workspace` 写下所用配置与生成前算出的输入摘要；开始生成前先删掉旧记录，生成失败就
   没有记录。watch 以它判断工作区是否最新：用户自己跑的 `generate`、`build`、`check`、`warm` 也会更新它，所以 watch 不会重复生成。
3. **每个检出一次只跑一个命令**：`install`、`generate`、`warm`、`build`、`check` 开头在 `lockf -k` 下重新执行自己，锁文件是
   `Tuist/.command.lock`。锁被占时打印一行「在等这个检出里的另一个 `./TuistScript.sh` 命令跑完」再等；`--dry-run` 不加锁。watch 本身不持有
   这把锁，只有它发起的那次 `generate` 持有。
4. **watch 只能开一个**：watch 在 `Tuist/.watch.lock` 下运行，第二个 watch 直接报错退出。
5. **watch 跟随而不是指定配置与模式**：它不接受 `--configuration`、`--local-dependencies`、`--remote-dependencies`，报错并提示先用
   `generate` 切换；每次轮询都重读 `Tuist/.local-dependencies`，在别处切换模式后它跟着换监视范围。没有生成记录时按 Debug 生成。
6. **输出**：每次生成在终端只打一行（时间、哪些文件变了、所用配置与模式）和一行耗时；`generate` 的完整输出写进
   `Products/Logs/Tuist/watch-generate.log`。失败时打印日志最后 20 行，并发一条系统通知；同一组输入不再重试，下一次变化再试。

### 非目标

- 不改 Tuist 让本地包工程改用同步文件夹（替代方案 1，留作以后）。
- 不监视 App 工程（它已用同步文件夹），也不监视远程模式下的第三方依赖检出（它们只随 `install` 变化，那时本来就要跑 `warm` 或 `generate`）。
- 不因已有文件的内容修改而生成；不监视 `Package.resolved`（原生构建会改写 Debug workspace 的那份，见 `AGENTS.md`，跟着它生成会频繁
  触发重新解析依赖）。
- 不感知 Xcode 里正在进行的构建，也不暂停监视。
- 不做常驻后台服务（launchd agent）；watch 只在用户开着的终端里运行。
- 不加跨检出的锁：不同 worktree 各有各的生成产物，现有的「检出占用」记录已经管着本地依赖模式下的上游库。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `TuistScript.sh` · 参数解析（`:169` 起） | 修改 | 解析前存下 `ORIGINAL_ARGUMENTS`；命令表加 `watch`；记下是否给了 `--configuration`；watch 带配置或模式参数时报错 | 加锁要用原参数重新执行；watch 只跟随记录 | 1、3 |
| `TuistScript.sh` · `run_again_under_lock`（新） | 新增 | 在 `lockf -k` 下用原参数重新执行本脚本，已在该锁下时直接返回 | 每个检出一次一个命令；watch 单例 | 1、3 |
| `TuistScript.sh` · 加锁调用（`LOG_DIR` 设好之后、`:224` 之前） | 新增 | 非 dry-run 时：watch 取 `Tuist/.watch.lock`（占用即报错），其余命令取 `Tuist/.command.lock`（占用即等待） | 放在任何改动状态的步骤（模式切换 `:463`）之前 | 1、3 |
| `TuistScript.sh` · `collect_watched_inputs`、`watched_inputs_listing`、`watched_inputs_digest`（新） | 新增 | 按模式算出监视的目录与清单文件，打印排序后的清单，算摘要 | 生成记录与 watch 共用同一份算法，摘要才对得上 | 2 |
| `TuistScript.sh` · `record_generated_workspace`（新） | 新增 | 写 `Tuist/.generated-workspace`（配置、输入摘要） | watch 判断工作区是否最新 | 2 |
| `TuistScript.sh` · `generate_workspace`（`:609`） | 修改 | 生成前算摘要、删旧记录，成功后写记录 | 两个生成调用点之一 | 2 |
| `TuistScript.sh` · `restore_resting_generation`（`:624`） | 修改 | 同上，配置为 `RESTING_CONFIGURATION` | 两个生成调用点之二（`build` / `check` 的收尾） | 2 |
| `TuistScript.sh` · `watch_command`、`describe_input_changes`、`notify_watch_failure`（新） | 新增 | 轮询、去抖、调用 `generate`、输出与失败通知、`--dry-run` 打印监视范围 | watch 本体 | 3 |
| `TuistScript.sh` · 命令分发（`:1860`） | 修改 | 加 `watch) watch_command;;`（不先跑 `fetch_source_editor`，由每次的 `generate` 自己跑） | 接入新命令 | 3 |
| `TuistScript.sh` · 开头的用法与说明注释 | 修改 | 加 `watch` 一行用法；加一段说明锁与 watch | `--help` 打印的就是这段 | 3 |
| `.gitignore`（`:63` 一段） | 修改 | 加 `/Tuist/.generated-workspace`、`/Tuist/.command.lock`、`/Tuist/.watch.lock` | 检出里的本机状态，不提交 | 1、2 |
| `Documentations/Guides/TuistDevelopment.md` | 修改 | 「日常用法」表前两行指向 watch；新增一节「增删文件后自动重新生成」；「存放位置」登记新文件与日志；更新「最后更新」与「对应提案」 | 文档与代码同批落地 | 4 |
| `Documentations/README.md`（`:43`） | 修改 | TuistDevelopment 一行提到 watch；落地时提案计数与列表加一项 | 索引同步 | 4 |
| `Documentations/Evolutions/README.md` | 修改 | 现在登记 draft 一行；落地时改编号与状态 | 提案索引 | 4 |
| `Documentations/Evolutions/draft-tuist-watch.md` / `.html` | 新增 | 本提案与网页版 | — | — |

## 架构图

改了什么（`TuistScript.sh` 内部）：

```text
TuistScript.sh
+ ORIGINAL_ARGUMENTS=("$@")
  parse arguments                      + watch, CONFIGURATION_GIVEN; watch rejects --configuration / mode flags
  storage setup (WORK_ROOT, LOG_DIR)
+ run_again_under_lock                 (skipped with --dry-run)
+   ├─ watch                -> exec lockf -k -t 0 Tuist/.watch.lock   TuistScript.sh <same arguments>
+   └─ install|generate|warm|build|check
+                           -> exec lockf -k      Tuist/.command.lock TuistScript.sh <same arguments>
  tuist version check, mode switch (no switch for watch: it takes no mode flag)
  dispatch
    generate ─► generate_workspace
+                 ├─ digest = watched_inputs_digest(mode); rm Tuist/.generated-workspace
                  ├─ tuist generate ─► arrange_workspace_like_native ─► arrange_project_like_native
+                 └─ record_generated_workspace(configuration, digest)
    build|check ─► generate_workspace … ─► EXIT trap: restore_resting_generation
+                                                      ├─ digest, rm record
                                                       ├─ tuist generate, arrange_*
+                                                      └─ record_generated_workspace(Debug, digest)
    warm ─► tuist cache warm ─► generate_workspace(Debug)
+   watch ─► watch_command
+              └─ every 2 s: watched_inputs_listing(mode read from Tuist/.local-dependencies)
+                            compare with Tuist/.generated-workspace
+                            TuistScript.sh generate --configuration <recorded>   (child; takes Tuist/.command.lock)
```

watch 的一次轮询：

```text
poll
 ├─ mode      = Tuist/.local-dependencies present ? local : remote
 ├─ listing   = sorted paths below the watched roots + "sha256  path" per manifest + "mode …"
 ├─ digest    = sha256(listing)
 ├─ digest == recorded inputs ──────────────► up to date: baseline = listing ─► sleep 2 s
 ├─ digest != previous poll's digest ───────► still changing: remember it ───► sleep 2 s
 ├─ digest == digest that failed last time ─► wait for the next change ──────► sleep 2 s
 └─ otherwise ─► log "<time> 2 added, 1 removed (Foo.swift, …): generating for Debug (remote dependencies)"
               ─► TuistScript.sh generate --configuration <recorded or Debug>  > Products/Logs/Tuist/watch-generate.log
                    ├─ exit 0  ─► log "generated in 34 s"   (the child wrote the new record)
                    └─ exit ≠0 ─► tail -20 log, notification, failed digest = digest
               ─► sleep 2 s
```

## 详细设计

以下是要加进 `TuistScript.sh` 的代码，bash 3.2 可用（脚本以 `#!/usr/bin/env bash` 运行，`set -euo pipefail`）。实现时措辞与细节可以调，
行为以这里为准。

**解析前存参数、解析 `watch`**：

```bash
ORIGINAL_ARGUMENTS=("$@")
CONFIGURATION_GIVEN=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        install|generate|warm|build|check|watch)
            [[ -z "$COMMAND" ]] || fail "one command at a time: $COMMAND, $1"
            COMMAND="$1"; shift;;
        --configuration)
            [[ $# -ge 2 ]] || fail "--configuration needs a name (Debug, Debug-arm64e or Release)"
            CONFIGURATION="$2"; CONFIGURATION_GIVEN=true; shift 2;;
        # … the other cases stay as they are
    esac
done
# … the existing checks
if [[ "$COMMAND" == watch ]]; then
    ! $CONFIGURATION_GIVEN \
        || fail "watch generates for the configuration the workspace was last generated for; run ./TuistScript.sh generate --configuration $CONFIGURATION first"
    [[ -z "$REQUESTED_DEPENDENCY_MODE" ]] \
        || fail "watch keeps the recorded dependency mode; switch it with ./TuistScript.sh generate --$REQUESTED_DEPENDENCY_MODE-dependencies first"
fi
```

**锁**（放在 `LOG_DIR` 设好之后、查 Tuist 版本之前，也就是任何改动状态的步骤之前）：

```bash
# One command at a time in a checkout: `build` and `check` generate the workspace for the
# configuration they build and again for Debug on the way out, `warm` generates at the end and
# `watch` whenever files come or go, and two generations at once would leave the projects half
# written. The lock files live in the checkout, not under WORK_ROOT: an agent with a
# TUIST_SCRIPT_ROOT of its own generates into the same checkout. lockf holds the lock for as long as
# the command runs, however it ends.
COMMAND_LOCK="$PROJECT_DIR/Tuist/.command.lock"
WATCH_LOCK="$PROJECT_DIR/Tuist/.watch.lock"

# Runs this command again under the lock at $1 and never returns, unless this process already holds
# that lock. $2 is "wait" to wait for another holder, after printing $3, or "refuse" to fail with $3.
run_again_under_lock() {
    local lock_path="$1" when_held="$2" message="$3" timeout_arguments=()
    [[ "${TUIST_SCRIPT_LOCK:-}" == "$lock_path" ]] && return 0
    if ! lockf -k -s -t 0 "$lock_path" true; then
        [[ "$when_held" == wait ]] || fail "$message"
        log "$message"
    fi
    [[ "$when_held" == wait ]] || timeout_arguments=(-t 0)
    export TUIST_SCRIPT_LOCK="$lock_path"
    exec lockf -k -s ${timeout_arguments[@]+"${timeout_arguments[@]}"} "$lock_path" \
        "$PROJECT_DIR/TuistScript.sh" "${ORIGINAL_ARGUMENTS[@]}"
}

if ! $DRY_RUN; then
    if [[ "$COMMAND" == watch ]]; then
        run_again_under_lock "$WATCH_LOCK" refuse "./TuistScript.sh watch already runs for this checkout"
    else
        run_again_under_lock "$COMMAND_LOCK" wait \
            "waiting for the other ./TuistScript.sh command in this checkout to finish"
    fi
fi
```

`TUIST_SCRIPT_LOCK` 只记一把锁：watch 发起的 `generate` 继承到的是 watch 锁的路径，与 `COMMAND_LOCK` 不同，所以它照样去取命令锁。

**监视输入与生成记录**：

```bash
GENERATED_WORKSPACE_RECORD="Tuist/.generated-workspace"
# The directories Tuist treats as one file (isOpaqueDirectory in Tuist 4.210): what changes inside them
# leaves the generated projects as they are.
OPAQUE_DIRECTORY_EXTENSIONS=(xcassets scnassets xcdatamodel xcdatamodeld docc playground bundle mlmodelc xcmappingmodel icon nib)
WATCHED_ROOTS=()
WATCHED_MANIFESTS=()

# Sets WATCHED_ROOTS and WATCHED_MANIFESTS for one dependency mode ($1: local or remote; $2: the
# directory the local mode takes the upstream libraries from). The local mode maps no tests, and maps
# the upstream libraries' sources from their checkouts.
collect_watched_inputs() {
    local mode="$1" local_directory="$2" package_name root candidate_roots=()
    for package_name in "${LOCAL_PACKAGES[@]}"; do
        candidate_roots+=("$package_name/Sources")
        [[ "$mode" == local ]] || candidate_roots+=("$package_name/Tests")
    done
    if [[ "$mode" == local ]]; then
        for package_name in "${LOCAL_UPSTREAM_PACKAGES[@]}"; do
            candidate_roots+=("$local_directory/$package_name/Sources")
        done
    fi
    WATCHED_ROOTS=()
    for root in "${candidate_roots[@]}"; do
        if [[ -d "$root" ]]; then
            WATCHED_ROOTS+=("$root")
        fi
    done
    WATCHED_MANIFESTS=(Tuist.swift Workspace.swift Tuist/Package.swift RuntimeViewerUsingAppKit/Project.swift)
    WATCHED_MANIFESTS+=(Tuist/ProjectDescriptionHelpers/*.swift)
    for package_name in "${LOCAL_PACKAGES[@]}"; do
        WATCHED_MANIFESTS+=("$package_name"/Package*.swift)
    done
    if [[ "$mode" == local ]]; then
        for package_name in "${LOCAL_UPSTREAM_PACKAGES[@]}"; do
            WATCHED_MANIFESTS+=("$local_directory/$package_name"/Package*.swift)
        done
    fi
}

# Prints, sorted, what a generation in that mode takes from the file system: the mode, one line per
# file below the watched roots (an opaque directory as one line; hidden files and `~` backups left
# out) and one "<sha256>  <path>" line per manifest. Only the paths of source files count, so editing
# a file changes nothing here, while adding, removing or renaming one does. A directory that vanishes
# during the walk (a branch switch) only makes find complain; the next poll sees the settled tree.
watched_inputs_listing() {
    collect_watched_inputs "$1" "$2"
    local extension opaque_tests=()
    for extension in "${OPAQUE_DIRECTORY_EXTENSIONS[@]}"; do
        opaque_tests+=(-o -name "*.$extension")
    done
    {
        printf 'mode %s %s\n' "$1" "$2"
        if [[ ${#WATCHED_ROOTS[@]} -gt 0 ]]; then
            find "${WATCHED_ROOTS[@]}" -name '.*' -prune \
                -o -type d \( "${opaque_tests[@]:1}" \) -print -prune \
                -o -type f ! -name '*~' -print 2>/dev/null || true
        fi
        shasum -a 256 "${WATCHED_MANIFESTS[@]}" 2>/dev/null || true
    } | LC_ALL=C sort
}

watched_inputs_digest() {
    watched_inputs_listing "$1" "$2" | shasum -a 256 | cut -d ' ' -f 1
}

# Records that the workspace was generated for configuration $1 from the inputs whose digest, taken
# before Tuist ran, is $2.
record_generated_workspace() {
    $DRY_RUN && return 0
    printf 'configuration %s\ninputs %s\n' "$1" "$2" > "$GENERATED_WORKSPACE_RECORD"
}
```

`generate_workspace` 与 `restore_resting_generation` 在调用 `tuist generate` 之前：

```bash
    local inputs_digest
    inputs_digest="$(watched_inputs_digest "$CURRENT_DEPENDENCY_MODE" "$LOCAL_DEPENDENCIES_DIRECTORY")"
    $DRY_RUN || rm -f "$GENERATED_WORKSPACE_RECORD"
```

两处在 `arrange_project_like_native` 成功之后各加一行 `record_generated_workspace "<所生成的配置>" "$inputs_digest"`。

**watch 本体**：

```bash
WATCH_POLL_SECONDS=2

watch_command() {
    local mode local_directory listing digest recorded_configuration recorded_inputs configuration
    local previous_digest="" failed_digest="" baseline_listing="" started message
    local watch_log="$LOG_DIR/watch-generate.log"
    mkdir -p "$LOG_DIR"
    if $DRY_RUN; then
        collect_watched_inputs "$DEPENDENCY_MODE" "$LOCAL_DEPENDENCIES_DIRECTORY"
        log "would watch, every $WATCH_POLL_SECONDS s, the files below: ${WATCHED_ROOTS[*]}"
        log "and the contents of: ${WATCHED_MANIFESTS[*]}"
        return 0
    fi
    log "Watching the local packages for files added, removed or renamed, and the manifests for edits; Ctrl-C stops"
    while true; do
        local_directory="$(cat "$LOCAL_DEPENDENCIES_MARKER" 2>/dev/null || true)"
        if [[ -n "$local_directory" ]]; then mode=local; else mode=remote; fi
        listing="$(watched_inputs_listing "$mode" "$local_directory")"
        digest="$(printf '%s\n' "$listing" | shasum -a 256 | cut -d ' ' -f 1)"
        recorded_configuration="$(sed -n 's/^configuration //p' "$GENERATED_WORKSPACE_RECORD" 2>/dev/null || true)"
        recorded_inputs="$(sed -n 's/^inputs //p' "$GENERATED_WORKSPACE_RECORD" 2>/dev/null || true)"
        if [[ "$digest" == "$recorded_inputs" ]]; then
            baseline_listing="$listing"
            failed_digest=""
        elif [[ "$digest" == "$previous_digest" && "$digest" != "$failed_digest" ]]; then
            configuration="${recorded_configuration:-$RESTING_CONFIGURATION}"
            log "$(date +%H:%M:%S) $(describe_input_changes "$baseline_listing" "$listing"): generating for $configuration ($mode dependencies)"
            started=$SECONDS
            if "$PROJECT_DIR/TuistScript.sh" generate --configuration "$configuration" > "$watch_log" 2>&1; then
                log "$(date +%H:%M:%S) generated in $((SECONDS - started)) s"
                failed_digest=""
            else
                tail -n 20 "$watch_log" >&2
                message="generating $WORKSPACE failed; the next change tries again (full output: $watch_log)"
                warn "$message"
                notify_watch_failure "$message"
                failed_digest="$digest"
            fi
        fi
        previous_digest="$digest"
        sleep "$WATCH_POLL_SECONDS"
    done
}

# Says what changed between two listings, e.g. "2 added, 1 removed (Foo.swift, Bar.swift, …)". An
# edited manifest counts as one removed and one added line.
describe_input_changes() {
    [[ -n "$1" ]] || { echo "the workspace was generated from other files, or not at all"; return 0; }
    local added removed names
    added="$(comm -13 <(printf '%s\n' "$1") <(printf '%s\n' "$2"))"
    removed="$(comm -23 <(printf '%s\n' "$1") <(printf '%s\n' "$2"))"
    names="$(printf '%s\n%s\n' "$added" "$removed" | sed '/^$/d; s/.* //; s|.*/||' | sort -u | head -3 | paste -sd ',' - | sed 's/,/, /g')"
    printf '%s added, %s removed (%s)' \
        "$(printf '%s' "$added" | grep -c . || true)" "$(printf '%s' "$removed" | grep -c . || true)" "$names"
}

notify_watch_failure() {
    osascript -e 'on run arguments' \
        -e 'display notification (item 1 of arguments) with title "TuistScript.sh watch"' \
        -e 'end run' "$1" >/dev/null 2>&1 || true
}
```

分发处：`watch) watch_command;;`。

**用法注释**（`--help` 打印的就是开头这段）加：

```text
#   ./TuistScript.sh watch                        # generate again whenever a file is added to,
#                                                 # removed from or renamed in a local package, or a
#                                                 # manifest changes, for the configuration and in the
#                                                 # mode the workspace was last generated in
```

并加一段说明：同一检出里的命令一次一个、后到的等待，锁在 `Tuist/.command.lock`；watch 只开一个；watch 判断最新的依据是
`Tuist/.generated-workspace`。

## 替代方案考量

1. **给 Tuist 加开关，把本地包映射成同步文件夹**：根治办法，增删文件连生成都不用。Tuist 给自己的 target 用的同步文件夹已经支持排除文件、
   单文件编译参数、公开头文件、把资源拆进 bundle，改动集中在 `PackageInfoMapper`。没选：要等上游接受并发版，本仓库还得从 4.210.0 升级 Tuist
   并重新验证开发 workspace；而且同步文件夹会收下目录里的所有文件，SwiftPM 不收的（例如测试目录里的快照 `.txt`）都要逐个算出来排除。
   用户选择先做 watch，这条留作以后。
2. **用 FSEvents 事件（`fswatch` / `watchexec`）代替轮询**：反应更快，但要给每台开发机加 Homebrew 依赖；编辑器保存时的原子替换同样产生
   「新建 / 改名」事件，最后还是要比较文件集合。轮询一次只要 0.02 秒，生成要 35 秒，2 秒的延迟无关紧要。
3. **四个本地包改用 Xcode 自带的 package 集成**：Xcode 自己跟随文件变化。不可行：本地包依赖的第三方库会跟着由 SwiftPM 从源码编，
   二进制缓存（提案 0053 的目的）就白做了。
4. **四个本地包改写成 Tuist 的 `Project.swift`、target 用同步文件夹**：要把四份 `Package.swift` 的 27 个 target 再描述一遍，原生构建仍用
   `Package.swift`，两份描述要靠 `check` 持续对齐，维护成本远超收益。
5. **每次保存都生成**：35 秒一次，编辑时不可用。只在文件集合或清单内容变化时生成。
6. **watch 全程持有命令锁**：别的命令就永远等不到；改为只有它发起的 `generate` 持有。
7. **锁与记录放在 `Work/<checkout>/`**：agent 用自己的 `TUIST_SCRIPT_ROOT` 时看不见用户的锁，两边会同时改写同一个检出里的工程；放进检出的
   `Tuist/` 下，与 `Tuist/.local-dependencies` 一致。
8. **watch 自己带 `--configuration` 与模式参数**：会让 watch 和 `build` / `check` 收尾时的「生成回 Debug」互相覆盖；改为跟随生成记录与模式
   标记，切换照旧用 `generate`。
9. **启动时总先生成一次**：工作区已是最新时白等 35 秒；有了生成记录就能跳过。

## 影响

### 用户可见变化

App 本身没有变化。开发者这边：

- 新命令 `./TuistScript.sh watch`。
- 同一个检出里同时跑两个 `TuistScript.sh` 命令时，后一个会先打印「在等另一个命令跑完」再等待，不再和前一个交替改写生成的工程。以前能同时跑
  的组合（例如一边 `build` 一边 `generate`）现在会排队。不同检出（各个 worktree）之间互不影响。
- 开着 watch 时，增删文件后约 2～4 秒开始生成、约 35 秒后 Xcode 重新载入 workspace；在 Xcode 里正构建时撞上一次生成，这次构建可能失败，
  再编一次即可。

### 可发现性

`./TuistScript.sh --help` 列出 watch；使用指南「日常用法」表的前两行改为指向它，并新增一节说明它盯什么、何时生成、局限。默认不开，要用的人在
一个终端里开着。

### 数据与配置兼容

检出的 `Tuist/` 下新增三个本机文件（`.generated-workspace`、`.command.lock`、`.watch.lock`），都加进 `.gitignore`。旧检出没有生成记录，
第一次开 watch 会生成一次，之后正常。删掉这三个文件不会坏任何东西：锁会重建，没有记录时 watch 再生成一次。

### 平台与最低版本

只涉及开发机（macOS）。用到的 `lockf`、`osascript`、`shasum`、`comm` 都是 macOS 自带。

### 发布

无。发版、CI、`RunScript.sh`、`ArchiveScript.sh` 都只走原生工程，不调用 `TuistScript.sh`。

## 落地步骤

1. **每个检出一次一个命令** —— 改动地图：参数解析（`ORIGINAL_ARGUMENTS`）、`run_again_under_lock`、加锁调用、`.gitignore` 的
   `.command.lock`
   - 行为：`secondCommandInSameCheckoutWaitsAndSaysSo`
   - 行为：`commandsInDifferentCheckoutsDoNotWait`
   - 行为：`agentWithOwnScriptRootWaitsForUserCommandInSameCheckout`
   - 行为：`lockIsReleasedWhenCommandFailsOrIsInterrupted`
   - 行为：`dryRunTakesNoLock`
2. **生成记录** —— 改动地图：`collect_watched_inputs` / `watched_inputs_listing` / `watched_inputs_digest`、`record_generated_workspace`、
   `generate_workspace`、`restore_resting_generation`、`.gitignore` 的 `.generated-workspace`
   - 行为：`generateRecordsConfigurationAndInputsDigest`
   - 行为：`buildAndCheckRecordDebugAfterRestoringRestingGeneration`
   - 行为：`failedGenerationLeavesNoRecord`
   - 行为：`editingExistingSourceFileKeepsDigest`
   - 行为：`addingRemovingOrRenamingSourceFileChangesDigest`
   - 行为：`hiddenFilesBackupsAndOpaqueDirectoryContentsKeepDigest`
   - 行为：`editingManifestChangesDigest`
   - 行为：`localModeWatchesUpstreamSourcesInsteadOfTests`
3. **watch 命令** —— 改动地图：参数解析（`watch`、`CONFIGURATION_GIVEN`）、`watch_command` / `describe_input_changes` / `notify_watch_failure`、
   分发、用法注释、`.gitignore` 的 `.watch.lock`
   - 行为：`upToDateWorkspaceIsNotGeneratedAtStart`
   - 行为：`addedFileGeneratesAfterOneQuietPoll`
   - 行为：`burstOfChangesGeneratesOnce`
   - 行为：`generatesForRecordedConfiguration`
   - 行为：`followsDependencyModeSwitchedByAnotherCommand`
   - 行为：`generationByAnotherCommandIsNotRepeated`
   - 行为：`failedGenerationPrintsTailNotifiesAndWaitsForNextChange`
   - 行为：`secondWatchInSameCheckoutRefuses`
   - 行为：`watchRejectsConfigurationAndModeArguments`
   - 行为：`watchDryRunPrintsWatchedInputsAndExits`
4. **文档** —— 改动地图：`TuistDevelopment.md`、`Documentations/README.md`、`Evolutions/README.md`
   - 行为：`guideDailyUsageTablePointsToWatch`
   - 行为：`guideExplainsWhatWatchWatchesAndItsLimits`
   - 行为：`guideStorageSectionListsNewFiles`

**验证方式**：仓库没有 shell 脚本的测试设施，以上行为在 feature worktree 里手工验证（代码先给用户看过再运行）：`bash -n TuistScript.sh`；
`watch --dry-run`；开着 watch 时在一个包里新建、改名、删除一个探针文件，确认各触发一次生成、生成的工程里有或没有该文件；改已有文件内容、
建 `.DS_Store`、往 `.xcassets` 里加文件，确认不触发；watch 生成时另开终端跑 `generate`，确认打印等待并在之后执行；再开第二个 watch 确认报错；
把一个 `Package.swift` 改坏确认失败通知、改回后重新生成。agent 运行时照使用指南设 `TUIST_SCRIPT_ROOT` 并经 `queued-build`。

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章** —— 预计不单独成文，在既有的使用指南里加一节；落地时确认。
- **有没有引入新术语** —— 预计没有；落地时确认。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-11-30 | Created as Draft | 本地包增删文件后要手动重新生成 Tuist workspace；评估过让 Tuist 把本地包映射成同步文件夹（要改 Tuist 并升级，留作以后），用户选择先给 `TuistScript.sh` 加自动重新生成。 |
| 2026-11-30 | 锁与生成记录放进检出 | 使用指南要求 agent 用自己的 `TUIST_SCRIPT_ROOT`，存储目录各不相同，但生成的是同一个检出里的工程，所以按检出加锁。 |
| 2026-11-30 | Accepted | 用户批准，开始实现。 |
