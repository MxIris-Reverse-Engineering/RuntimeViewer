# 0130 - 发正式版时删除它的测试版

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-15
- **最后更新**: 2026-12-15
- **所属愿景**: 无
- **关联提案**: 无
- **实现分支 / PR**: `feature/delete-pre-releases-on-stable-release`，从 `next` 切出，已合进 `next`
- **配套文档**: [`SparkleRelease.md`](../SparkleRelease.md)（发版手册，「Release cadence」一节）
- **网页版**: 同目录同名的 `.html`

## 摘要

发布正式版 `vX.Y.Z` 时，`ArchiveScript.sh` 顺带把这个版本的测试版（`vX.Y.Z-beta.N`、`vX.Y.Z-RC.N`、`vX.Y.Z-alpha.N`）收掉：Sparkle 更新源 `docs/appcast.xml` 里它们的条目与正式版条目同一次更新删掉，正式版的 appcast 进了 main（CI 的 PR 合并）之后再删掉它们的 GitHub Release（连同 zip 与 dSYM），本机发版只警告、留待手动删。git tag 保留。GitHub 的 Releases 页面从此只剩正式版和正在进行的下一个版本的测试版。

## 动机

- **Releases 页面堆满了过期的测试版。** 到 2026-12-15，仓库共有 43 个 GitHub Release，其中 34 个是早已有了正式版的测试版：3.0.0 的 beta.1–12、2.1.0 的 8 个 beta 与 3 个 RC、2.0.0 的 7 个 beta 与 4 个 RC。用户手册的安装一节让人去 Releases 页面下载，页面上翻几屏都是过期的 beta。
- **appcast 留着指向测试版的条目。** 3.0.0 发布后，`docs/appcast.xml` 里仍有一条 beta 频道条目指向 `v3.0.0-beta.12` 的 zip。它不再有用（见前期调研的 Sparkle 选版规则），却要等后面发了 3 个更新的测试版，才会被 `generate_appcast` 挤掉。
- **全靠手动清理。** 2026-12-15 手动删了这 34 个 Release，又经 PR #140 删掉 appcast 里那条失效条目。发版流程里没有这一步，每个版本都要有人记得做。

## 前期调研

行号指基线 `d466313e`（改动前的 `next`）。

- **发版都经 `ArchiveScript.sh`**：CI（`.github/workflows/release.yml` 的 Run ArchiveScript 步骤）和本机手动发版（`Documentations/SparkleRelease.md`「Local release」）调用的是同一个脚本，发布由三个开关控制：`--update-appcast`、`--upload-to-github`、`--commit-push`。
- **频道由 tag 推断**（`ArchiveScript.sh:143-148`）：`*-RC*|*-beta*|*-alpha*` 归 `beta`，其余 `v[0-9]*` 归 `stable`；`--channel` 可以覆盖。`--upload-to-github` 给 beta 频道的 Release 加 `--prerelease`（`ArchiveScript.sh:681`），所以测试版在 GitHub 上都标着 pre-release。
- **appcast 的生成**（`ArchiveScript.sh:644-674`）：`generate_appcast` 读入现有的 `docs/appcast.xml`，只为 staging 目录里的这一个 zip 生成新条目，保留其余条目。每个频道最多保留最近 3 个版本（2026-10 发 beta.8 时挤掉了 beta.4，从 appcast 历史看到的）。每个 `<item>` 都是格式固定的一段，`enclosure` 的地址是 `https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/releases/download/<tag>/RuntimeViewer-macOS.zip`，所以条目属于哪个 tag，看地址里的 `/releases/download/<tag>/` 就知道。
- **删掉测试版条目不改变任何客户端拿到的更新**：Sparkle 只提供 build 号比正在运行的版本更高的条目（`SparkleRelease.md`「Rolling back a bad release」）。允许进 beta 频道的客户端是在默认频道之外**另外**查看 beta 条目，频道本身就是「在默认频道追上来之前」的分支（Sparkle 文档 *Publishing an update › Channels*，sparkle-project.org/documentation/publishing/）。build 号是打包时刻 `date +"%Y%m%d.%H.%M"`（`ArchiveScript.sh:31`），同一版本的测试版一定比正式版早打包、号更小。所以正式版条目一出现，同版本的测试版条目就不会再被任何客户端选中。
- **删条目的写法已在真实文件上验证过**：2026-12-15 清理 PR #140 用的 perl 多行替换，只匹配地址含 `/releases/download/v<版本>-` 的 `<item>` 块。对 main 上的 appcast 跑，正好删掉 `v3.0.0-beta.12` 那 9 行，其余三条不变，`xmllint --noout` 通过。
- **CI 有删 Release 的权限**：`release.yml` 的 job 声明了 `permissions: contents: write`（第 39 行），ArchiveScript 步骤带着 `GH_TOKEN: ${{ github.token }}`，2026-12-15 用同一类令牌删除 Release 成功。
- **`gh release delete` 默认保留 tag**：只有加 `--cleanup-tag` 才会删 tag。2026-12-15 删掉 34 个 Release 后，远端 36 个测试版 tag 都还在。
- **测试版的更新说明不靠 Release 页面保存**：`Changelogs/` 里有 25 个测试版的 `<tag>.md`，`release.yml` 从那里取 Release 正文。
- **会过时的文档**：
  - 手册 `Documentations/Wiki/Installation-and-Updates.md:16` 写着 Releases 页面也列出 beta 与 RC。
  - `SparkleRelease.md` 的「Symbolicating a crash report」与「Where things live」说 v3.0.0-beta.10 之后的每个 Release 都带 dSYM，而 beta.11、beta.12 的 dSYM 已随 2026-12-15 的清理删掉。
  - 仓库 `AGENTS.md`「Branching Model」只讲测试版怎么打 tag，没提正式版会收掉它们。
- **仓库没有 shell 脚本的测试设施**：所有 `*Script.sh` 都是独立脚本，互不 `source`，仓库里没有 `.bats` 或 shell 测试目录，本机也没有 `shellcheck`。本机 `/bin/bash` 是 3.2。

## 提议方案

**什么时候执行。** 只在发正式版时执行：频道是 `stable`，而且 `--version-tag` 正好是 `v<数字>.<数字>.<数字>`。用 `--channel stable` 强行发一个带后缀的 tag 时不执行，并在日志里说明跳过了。发测试版、只打包不发布的演练都不受影响。

**哪些算「它的测试版」。** tag 以 `vX.Y.Z-` 开头的版本，即正式版 tag 加一个连字符。GitHub Release 还要求标着 pre-release，标成正式版的 Release 一律不删，`v3.0.1` 也不会被 `v3.0.10` 误伤。更早、没发正式版就跳过的版本，它们的测试版不碰；正在进行的更高版本的测试版也不碰。

**appcast。** 带 `--update-appcast` 时，`generate_appcast` 写完正式版条目后，再删掉地址落在 `/releases/download/vX.Y.Z-…/` 下的所有 `<item>`。删多少条记进日志。改动留在同一个 `docs/appcast.xml` 里，所以 `--commit-push` 把它和正式版条目放进同一个提交：CI 走 main 的那个 PR，本机直接提交到当前分支。

**GitHub Release。** 带 `--upload-to-github` 时，在脚本的最后一步列出这个版本的测试版 Release，逐个执行 `gh release delete <tag> --yes`。tag 保留，Release 上的 zip、dSYM、iOS Simulator 包随 Release 一起删掉。放在最后：前面任何一步失败，脚本会因 `set -e` 先退出，不会出现「正式版没发出来、测试版先没了」的情况。

**只在 appcast 已进 main 之后删。** 线上更新源是 main 上的 `docs/appcast.xml`。main 还没有正式版条目时，它仍向 beta 频道提供最新的测试版；这时删掉那个 Release，这些客户端就会拿到一个下载不了的更新。所以只有这次运行确实把 appcast 放进了 main，才删：tag 触发的 CI 是 detached HEAD，经 PR 合进 main，合并后（或 main 上已经是同一份）才算。本机发版的 appcast 只推到当前分支，脚本不删，只给一条警告，说明等 main 上有了正式版条目再删、命令见发版手册。`--dry-run` 照常打印会删哪些。PR 合并后到 GitHub Pages 重建完之间，仍有一小段时间旧的更新源在线，这期间检查更新的 beta 客户端可能下载失败，下一次检查就会拿到正式版；不为这段时间等待。

**失败只警告。** 列 Release 失败、或某个 Release 删除失败时，脚本不退出，也不改变退出码。它在日志里列出没删掉的 tag 和补删命令；在 GitHub Actions 里还会输出 `::warning::` 注解，让警告显示在运行摘要上。正式版此时已经发出，把整次发版报成失败会误导人。

**演练。** `--dry-run` 时照常列出要删的 Release（只读查询），删除命令与 appcast 改写只打印、不执行。

**没有关闭开关。** 规则是发正式版必收测试版，不加 `--keep-pre-releases` 一类的选项。

### 非目标

- **不删 git tag**：tag 是代码历史，需要时还能从 tag 重建 Release 页面。
- **不收跳过的版本的测试版**：跳过的版本很少，判断起来也比「同一版本」复杂，遇到时手动删。
- **不保留测试版的 dSYM**：beta 用户很快会被自动更新到正式版，把 dSYM 搬到正式版上只会让下载列表变杂。
- **不动发测试版的流程**：测试版仍照旧上传、进 beta 频道，`generate_appcast` 的 3 版上限不变。
- **不删 `Changelogs/` 里测试版的更新说明**：它们是仓库内容，不是 Release 附件。
- **不为 `ArchiveScript.sh` 建 shell 测试设施**：仓库里没有，这次用一次性的验证脚本跑一遍（见落地步骤），不提交。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `ArchiveScript.sh` · 参数解析之后 | 修改 | 新增 `RETIRES_PRE_RELEASES`：频道为 `stable` 且 tag 匹配 `^v[0-9]+\.[0-9]+\.[0-9]+$` 时为 `true`；`--channel stable` 配带后缀的 tag 时记一行日志说明跳过；开头的状态日志加上这个值。另加 `APPCAST_REACHED_MAIN`，初值 `false` | 一处判定，两个调用点共用；后者记录这次运行有没有把 appcast 放进 main | 1 |
| `ArchiveScript.sh` · `warn` | 新增 | 打一行 `warning:` 日志，GitHub Actions 里再输出 `::warning::` | 失败只警告时让警告在运行摘要上看得见 | 1 |
| `ArchiveScript.sh` · `remove_pre_release_items_from_appcast` | 新增 | 用 perl 删掉 appcast 里地址落在 `/releases/download/<tag>-` 下的 `<item>`，记录删了几条；经 `run`，`--dry-run` 时只打印 | 让测试版条目和正式版条目进同一次 appcast 更新 | 1 |
| `ArchiveScript.sh` · `delete_pre_releases_on_github` | 新增 | 用 `gh release list` 取出 pre-release 且 tag 以 `<tag>-` 开头的 Release，逐个 `gh release delete --yes < /dev/null`（不带 `--cleanup-tag`）；任何失败只警告 | 删掉过期的测试版 Release，同时不让删除失败把已发出的正式版报成失败 | 1 |
| `ArchiveScript.sh` · `retire_pre_releases_on_github` | 新增 | `UPLOAD_TO_GITHUB` 与 `RETIRES_PRE_RELEASES` 都为真时：`APPCAST_REACHED_MAIN` 为真或 `--dry-run` 时调用 `delete_pre_releases_on_github`，否则警告并说明之后怎么删 | 线上更新源还没有正式版条目时不删测试版 | 1 |
| `ArchiveScript.sh` · `--update-appcast` 段 | 修改 | `generate_appcast` 之后，`RETIRES_PRE_RELEASES` 为真时调用 `remove_pre_release_items_from_appcast` | 见上 | 1 |
| `ArchiveScript.sh` · `--commit-push` 段的 detached HEAD 分支 | 修改 | `gh pr merge` 之后、以及 main 上已是同一份 appcast 时，置 `APPCAST_REACHED_MAIN=true` | 只有这条路径会把 appcast 放进 main | 1 |
| `ArchiveScript.sh` · `--commit-push` 段之后 | 修改 | 调用 `retire_pre_releases_on_github` | 放在最后，前面失败就不会删 | 1 |
| `ArchiveScript.sh` · 文件头注释（`--help` 的来源） | 修改 | 加一句：正式版发布时会收掉它的测试版 | `--help` 打印的就是这段注释 | 1 |
| `Documentations/SparkleRelease.md` | 修改 | 「Release cadence」加一段正式版收掉测试版的规则（含只在 appcast 进了 main 后删、本机发版不删）；「Local release」提一句本机正式版不删测试版；「CI release」那句说 tag 推送会做什么的话补上这一步；「Recovering when CI publishes but the appcast push fails」补手动收尾（删 appcast 条目、补删 Release 的命令）；「Symbolicating a crash report」与「Where things live」改正 dSYM 的范围 | 发版手册要与脚本一致；dSYM 的说法已经过时 | 2 |
| `Documentations/Wiki/Installation-and-Updates.md` | 修改 | 第 16 行改成：正在进行的版本的 beta 与 RC 也在 Releases 页面上，正式版发布后撤下 | 手册描述的 Releases 页面变了 | 2 |
| `AGENTS.md` · Branching Model 的 `next` 条 | 修改 | 加一句：发正式版 `vX.Y.Z` 会删掉 `vX.Y.Z-*` 的 Release 与 appcast 条目、保留 tag，详见 `SparkleRelease.md` | agent 发版时不会把自动删除误当成事故 | 2 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记本提案 | 索引规则 | 0（随提案） |

## 架构图

改了什么（发正式版时 `ArchiveScript.sh` 的流程）：

```text
ArchiveScript.sh --version-tag vX.Y.Z (channel: stable)
  archive → export → notarize → zip → dSYMs zip
  --update-appcast
    generate_appcast → docs/appcast.xml          adds the vX.Y.Z item
+   remove_pre_release_items_from_appcast        drops items under /releases/download/vX.Y.Z-*/
  --upload-to-github
    gh release create vX.Y.Z
  --commit-push
    (CI, detached HEAD) PR → main, squash merge
+     APPCAST_REACHED_MAIN=true
    (local) commit + push to the current branch    main untouched
+ retire_pre_releases_on_github                  only with --upload-to-github
+   APPCAST_REACHED_MAIN or --dry-run
+     delete_pre_releases_on_github
+       gh release list → pre-release, tag starts with "vX.Y.Z-"
+       gh release delete <tag> --yes < /dev/null    tag kept; any failure → warning only
+   otherwise
+     warn: delete them once main's appcast carries vX.Y.Z
```

发布前后留下什么：

```text
                                    before vX.Y.Z ships     after vX.Y.Z ships
GitHub Releases
  vX.Y.Z-beta.1 … vX.Y.Z-RC.N       pre-release             - deleted (tag kept)
  vX.Y.Z                            —                       + latest
  vX.Y+1.0-beta.1 (if any)          pre-release             kept (another version)
  vX.Y.(Z-1)-beta.1 (never shipped) pre-release             kept (not this version)
docs/appcast.xml
  item vX.Y.Z-beta.N (beta channel) present                 - removed
  item vX.Y.Z (stable channel)      —                       + added
```

## 界面原型图

无。改动只在发版脚本与文档里，App 的界面不变。

## 详细设计

判定、`warn` 与三个函数，摘自 `ArchiveScript.sh`（bash 3.2 也能跑；`run`、`log` 是脚本里已有的函数）：

```bash
# A stable release vX.Y.Z retires its own pre-releases, the tags vX.Y.Z-*. A
# tag with a suffix forced into the stable channel has no pre-releases of its
# own to retire.
RETIRES_PRE_RELEASES=false
if [[ "$CHANNEL" == "stable" && "$VERSION_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    RETIRES_PRE_RELEASES=true
elif [[ "$CHANNEL" == "stable" && -n "$VERSION_TAG" ]]; then
    log "Tag $VERSION_TAG is not vX.Y.Z; no pre-releases are retired"
fi
# Whether this run put the appcast on main, the branch the live feed is served
# from. Only the detached-HEAD (tag-triggered CI) path does: a local run
# pushes the appcast to the branch it is on.
APPCAST_REACHED_MAIN=false

# A problem that must not fail the run; on GitHub Actions it also shows up in
# the run's summary.
warn() {
    log "warning: $*"
    if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
        echo "::warning::$*"
    fi
}

# Drops every appcast <item> downloaded from one of the stable release's
# pre-releases (…/releases/download/vX.Y.Z-…/). The stable item itself
# (…/releases/download/vX.Y.Z/) and every other version's items stay.
# A pre-release item is never chosen once the stable item is in the feed: its
# build number is older, and Sparkle offers only the highest one.
remove_pre_release_items_from_appcast() {
    local appcast_path="$1"
    local stable_tag="$2"
    local item_count_before
    item_count_before=$(grep -c '^[[:space:]]*<item>' "$appcast_path" || true)
    run env STABLE_TAG="$stable_tag" perl -0777 -i -pe '
        my $download_prefix = quotemeta("/releases/download/$ENV{STABLE_TAG}-");
        s{\n[ \t]*<item>(?:(?!</item>).)*?$download_prefix(?:(?!</item>).)*?</item>}{}gs;
    ' "$appcast_path"
    if $DRY_RUN; then
        return 0
    fi
    local item_count_after
    item_count_after=$(grep -c '^[[:space:]]*<item>' "$appcast_path" || true)
    log "Removed $((item_count_before - item_count_after)) pre-release item(s) of $stable_tag from the appcast"
}

# Deletes the GitHub Releases of the stable release's pre-releases: those
# marked pre-release whose tag starts with "vX.Y.Z-". Their tags stay, so a
# Release page can be recreated from one. Runs once the stable release is
# published, so a failure only warns: failing the run would report a release
# that did go out as failed.
delete_pre_releases_on_github() {
    local stable_tag="$1"
    local pre_release_tags
    if ! pre_release_tags=$(gh release list --limit 1000 --json tagName,isPrerelease \
            --jq ".[] | select(.isPrerelease and (.tagName | startswith(\"${stable_tag}-\"))) | .tagName"); then
        warn "Could not list the GitHub Releases; delete the pre-releases of $stable_tag by hand (gh release delete <tag> --yes)"
        return 0
    fi
    if [[ -z "$pre_release_tags" ]]; then
        log "No pre-releases of $stable_tag on GitHub"
        return 0
    fi
    # A string, not an array: bash 3.2 treats an empty array as unbound under set -u.
    local undeleted_tags=""
    local pre_release_tag
    while IFS= read -r pre_release_tag; do
        log "Deleting the GitHub Release $pre_release_tag (its tag stays)"
        # stdin is the list being read; gh must not consume the tags still to delete.
        run gh release delete "$pre_release_tag" --yes < /dev/null || undeleted_tags="$undeleted_tags $pre_release_tag"
    done <<< "$pre_release_tags"
    if [[ -n "$undeleted_tags" ]]; then
        warn "Could not delete the GitHub Releases of:$undeleted_tags; run gh release delete <tag> --yes for each"
    fi
}

# The run's last step for a published stable release. Its pre-releases are
# deleted only once the feed on main carries the stable item: until then the
# feed still offers the newest pre-release to the beta channel, and deleting
# it would leave those clients a download that is gone. A local run pushes the
# appcast to its own branch, so it leaves the deletion for later and says so.
retire_pre_releases_on_github() {
    if ! $UPLOAD_TO_GITHUB || ! $RETIRES_PRE_RELEASES; then
        return 0
    fi
    if $DRY_RUN || $APPCAST_REACHED_MAIN; then
        delete_pre_releases_on_github "$VERSION_TAG"
    else
        warn "The appcast for $VERSION_TAG did not reach main in this run, so its pre-releases stay on GitHub; delete them once main's docs/appcast.xml carries $VERSION_TAG (Documentations/SparkleRelease.md, Release cadence)"
    fi
}
```

调用点：

```bash
# In the --update-appcast block, right after generate_appcast:
if $RETIRES_PRE_RELEASES; then
    remove_pre_release_items_from_appcast "$APPCAST_PATH" "$VERSION_TAG"
fi

# In the --commit-push block's detached-HEAD (CI) branch, once main has the appcast:
run gh pr merge "$APPCAST_BRANCH" --squash --delete-branch
APPCAST_REACHED_MAIN=true      # also when main already had the same appcast

# After the --commit-push block, before opening Finder:
retire_pre_releases_on_github
```

- 没删掉的 tag 用字符串累积，不用数组：bash 3.2 在 `set -u` 下展开空数组会报 unbound variable。
- `run … || …` 放在 `||` 左侧，`set -e` 不会因为删除失败退出。
- 删除用 `--yes`，没有交互；不带 `--cleanup-tag`，所以 tag 保留；stdin 接 `/dev/null`，`gh` 读不到循环正在读的列表。

## 影响

### 用户可见变化

- GitHub 的 Releases 页面上，某个版本的正式版一发布，它的 beta 与 RC 就从页面上消失，下载链接随之失效。想装测试版的用户只能装正在进行的下一个版本的测试版。
- 已装测试版的用户不受影响：开着 beta 频道的会被提供同版本的正式版（build 号更高）；没开的照常等正式版。

### 可发现性

手册 `Installation-and-Updates` 页说明 Releases 页面只保留正在进行的版本的测试版。

### 发布

- Sparkle 更新源：正式版那次 appcast 更新同时删掉同版本的测试版条目，不影响任何客户端选到的版本（见前期调研）。
- 公证与签名不变；CI 不需要新的权限或机密，现有的 `contents: write` 已够删 Release。
- 测试版的 dSYM 随 Release 删掉：正式版发布后，测试版的崩溃报告无法还原函数名。

## 落地步骤

1. **`ArchiveScript.sh` 收掉测试版**（已完成） —— 改动地图里 `ArchiveScript.sh` 的九行
   - 行为：stableReleaseRemovesItsPreReleaseItemsFromAppcast
   - 行为：stableReleaseKeepsItsOwnItemAndOtherVersionsItems（`v3.0.10`、`v3.1.0-beta.1` 的条目不动）
   - 行为：preReleaseRunLeavesAppcastAndReleasesAlone
   - 行为：stableTagWithSuffixUnderForcedStableChannelSkipsRetiring
   - 行为：stableReleaseDeletesOnlyItsOwnPreReleasesOnGitHub（标成正式版的、别的版本的不删）
   - 行为：deletingPreReleasesKeepsTheirTags（命令里没有 `--cleanup-tag`）
   - 行为：failedListingOrDeletionWarnsAndExitsZero
   - 行为：dryRunPrintsDeletionsAndAppcastRewriteWithoutRunningThem
   - 行为：localReleaseWhoseAppcastIsNotOnMainDeletesNothingAndSaysWhatIsLeft
   - 行为：ciReleaseDeletesOnceTheAppcastPullRequestHasMerged
   - 行为：ghReadingStdinDoesNotSwallowTheTagsStillToDelete
   - 行为：scriptRunsUnderBash32WithSetU
   - 验证方式：`bash -n ArchiveScript.sh`；再写一个一次性的验证脚本（放 `/tmp`，不提交），从 `ArchiveScript.sh` 取出判定、`warn` 与三个函数，在 `/bin/bash` 3.2 下运行。appcast 用 `90697fcb` 那份（清理前、带 `v3.0.0-beta.12` 条目）的副本，外加手工插入的 `v3.0.10`、`v3.1.0-beta.1` 条目；`gh` 换成 `PATH` 里的替身，它返回构造的 Release 列表（含 `v3.0.1` 对 `v3.0.10-beta.1` 这类前缀重叠）、记录收到的删除命令，并能模拟失败。再把两处前缀里的连字符去掉做一次变异检查，确认验证会变红。审查发现的两个问题（appcast 没进 main 就删、`gh` 可能吃掉循环的 stdin）各加了用例，修复前变红、修复后通过。另用替身 `git` 跑真实的 `--commit-push` 段，核对「appcast 已进 main」的标记只在 CI 的 PR 合并后（或 main 上已是同一份）成立，本机分支、没有变化、合并失败三种情况都不成立。
2. **文档同步**（已完成） —— 改动地图里 `SparkleRelease.md`、`Installation-and-Updates.md`、`AGENTS.md` 三行
   - 行为：sparkleRunbookDescribesRetiringAndManualRecovery
   - 行为：dSYMScopeMatchesWhatReleasesCarry
   - 行为：wikiDescribesReleasesPageAfterRetiring
   - 行为：agentsBranchingModelMentionsRetiring

## 实测结果

- `bash -n ArchiveScript.sh` 在 `/bin/bash` 3.2 下通过（本机没有 bash 5，CI runner 上的新版 bash 没单独测；改动没用到两者行为不同的写法）；`./ArchiveScript.sh --help` 打印新增的说明。
- 一次性验证脚本在 `/bin/bash` 3.2、`set -euo pipefail` 下 64 项全过，退出码 0。三次变异（去掉两处前缀里的连字符、在本机分支路径里也设「appcast 已进 main」）各让对应用例变红。
- 三轮独立审查，第三轮结论 clean；11 条发现中 8 条已修、3 条不修，记录见 [`KnownIssues/2026-12-15-retire-pre-releases-review-findings.md`](../KnownIssues/2026-12-15-retire-pre-releases-review-findings.md)。
- 没做：完整跑一次 `ArchiveScript.sh`（要归档、公证、真发布）。第一次真实运行是下一个正式版发布时，那时核对 Releases 页面与 appcast，结果补进这里。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-15 | Created as Draft | 用户把「发布正式版后删除它的全部测试版」定为发版收尾的固定一步。当天已手动删除 34 个测试版 Release，并经 PR #140 删掉 appcast 里指向 `v3.0.0-beta.12` 的失效条目 |
| 2026-12-15 | 走完整档 | 改的是发版流程，属于工作流变更 |
| 2026-12-15 | 可选工序 | 没用带验收、独立方案对比、做小实验：改动小、做法基本唯一，删条目的写法已在清理时验证 |
| 2026-12-15 | 只收本版本 `vX.Y.Z-*` 的测试版 | 规则最简单；跳过的版本的测试版很少，遇到时手动删。否了「版本号不高于 X.Y.Z 的全删」 |
| 2026-12-15 | 保留 tag | tag 是代码历史，以后还能从 tag 重建 Release 页面；与当天手动清理的做法一致 |
| 2026-12-15 | dSYM 随 Release 删除 | beta 用户很快会被更新到正式版；否了「把测试版 dSYM 改名搬到正式版 Release」，因为它会让正式版的下载列表变杂 |
| 2026-12-15 | 删除失败只警告 | 删除发生在正式版发出之后，报失败会误导；日志与 Actions 注解给出补删命令 |
| 2026-12-15 | 不加关闭开关 | 规则是发正式版必收测试版，少一个选项，也不会有人顺手关掉 |
| 2026-12-15 | 实现放进 `ArchiveScript.sh`，不放 `release.yml` | 本机手动发版也走这个脚本，两条路径行为一致 |
| 2026-12-15 | GitHub 上同时要求 pre-release 标记与 `vX.Y.Z-` 前缀 | 双重条件，不会误删标成正式版的 Release |
| 2026-12-15 | 用户批准，开始实现 | 在当前会话里实现，不交给 subagent；不带验收 |
| 2026-12-15 | 只在 appcast 进了 main 之后删 GitHub 上的测试版 | 自审发现本机发版的 appcast 只推到当前分支，原先的做法会在线上更新源还提供测试版时就删掉它的下载。改为只在这次运行把 appcast 放进 main（CI 的 PR 合并）后删，本机发版只警告并说明之后怎么删 |
| 2026-12-15 | 不为 GitHub Pages 的重建等待 | PR 合并到 Pages 上线之间，检查更新的 beta 客户端可能下载失败一次，下一次检查就拿到正式版；为这段时间轮询 Pages 得不偿失 |
| 2026-12-15 | `gh release delete` 的 stdin 接 `/dev/null` | 删除在逐行读 tag 列表的循环里运行，防止 `gh` 读 stdin 时吃掉还没删的 tag；目前带 `--yes` 的 `gh` 不读，这是加固 |
| 2026-12-15 | 实现完成，待用户看过后收尾 | 两个落地步骤完成，三轮自审结束；配套文档是 `SparkleRelease.md`，没有引入新术语 |
| 2026-12-15 | Implemented | 合进 `next`，取号 0130。配套文档仍只有 `SparkleRelease.md`：规则、本机发版的警告和补删命令都写在那里，不另写使用指南或实现说明；没有新术语 |
