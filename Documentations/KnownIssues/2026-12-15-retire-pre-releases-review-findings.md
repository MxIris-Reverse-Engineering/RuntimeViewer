# 2026-12-15 发正式版时删除测试版的自审

来由：提案 [`draft-delete-pre-releases-on-stable-release`](../Evolutions/draft-delete-pre-releases-on-stable-release.md)（发正式版
时删除它的测试版）实现完成后，对功能分支 `feature/delete-pre-releases-on-stable-release` 相对基线 `d466313e`（当时的 `next`）的
全部改动做三轮独立审查。每轮新开审查者，只给 diff 范围、提案、`AGENTS.md`、已裁决的条目，以及不提交的一次性验证脚本
（仓库没有 shell 测试设施，见提案非目标）。每条发现按四问核实：能否复现、基线上有没有、值不值得修、以前修过没有。

**约定**
- ID 为 `RP.<N>`，括号里是审查者交回时的编号。
- 修掉一条时在这里注明处理，条目不删。
- 「回归用例」指一次性验证脚本里的用例名；脚本不入库，用例的写法与结论记在提案的落地步骤里。

## 第一轮

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| RP.1（R1-1） | 删除 GitHub 上的测试版只看 `--upload-to-github`，不确认 appcast 已进 main。本机发版的 appcast 只推到当前分支，线上更新源（main）仍向 beta 频道提供指向已删 zip 的条目 | Major | 能：回归用例 `appcast not on main (local release): deletes nothing` 在修复前的脚本上失败 | 已修：新增 `APPCAST_REACHED_MAIN` 与 `retire_pre_releases_on_github`，只在 CI 的 appcast PR 合并后（或 main 已是同一份）删，本机发版只警告；`SparkleRelease.md` 同步 | — |
| RP.2（R1-1 之三） | CI 在 appcast PR 合并后、GitHub Pages 重建前，旧更新源仍在线，检查更新的 beta 客户端可能被提供已删的测试版 | Minor | 推断自 Sparkle 选版规则，没有在真实客户端上复现 | 不修：只让那段时间检查更新的客户端失败一次，下一次检查就拿到正式版；为此轮询 Pages 得不偿失。理由写进提案决策日志与 `SparkleRelease.md` | Pages 重建变慢到以小时计，或用户报告更新失败 |
| RP.3（R1-2） | 提案网页版停在批准前（状态、待批框、步骤、决策日志） | Minor | 是文档不同步 | 已修：按当前提案重新生成 | — |
| RP.4（R1-3） | 违反 `AGENTS.md`「A change to what a page describes … updates that page in the same commit」：脚本的提交与手册页的提交分开 | Minor | 是提交组织问题 | 不修：功能分支已推送，合并两个提交要改写已推送的历史；两个提交随同一次合并进入 `next`，而手册只从 `next` 发布（`.github/workflows/wiki.yml` 只在 push 到 `next` 时运行），`next` 上不会出现只含其中一个的状态。第二轮审查者认可 | 改成从别的分支发布手册，或要单独 cherry-pick 其中一个提交 |
| RP.5（R1-4） | `gh release delete` 在逐行读 tag 列表的循环里继承 stdin，`gh` 若读 stdin 会吃掉后面的 tag | Minor | 推测：带 `--yes` 的 `gh` 目前不读 stdin；替身 `gh` 读 stdin 时，回归用例 `a gh reading stdin still gets every deletion` 在修复前失败 | 已修（加固）：stdin 接 `/dev/null` | — |
| RP.6（R1-5） | 提案「配套文档」一栏没登记 | Minor | 是文档缺项 | 已修：登记 `SparkleRelease.md` 的「Release cadence」 | — |

## 第二轮

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| RP.7（R2-1） | 验证脚本直接注入 `APPCAST_REACHED_MAIN`，没测到 `--commit-push` 段怎么得出它 | Minor | 是覆盖缺口；在本机分支路径里也设标记的变异版本，旧的用例照样通过 | 已修：用替身 `git`、`gh` 跑真实的 `--commit-push` 段，覆盖本机分支、CI 合并、main 已是同一份、合并失败、appcast 无变化五种情况；上述变异版本让 `local run on a branch: the appcast is not on main` 变红 | — |
| RP.8（R2-2） | `SparkleRelease.md` 里的补删命令没像脚本那样把 stdin 接 `/dev/null` | Minor | 同 RP.5，推测 | 已修 | — |
| RP.9（R2-3） | `AGENTS.md`、提案索引行与提案摘要没交代「本机发版只警告、不删」 | Minor | 是文档不全 | 已修：三处与网页版都补上 | — |
| RP.10（R2-4） | 提案前期调研的行号是改动前的 | Minor | 是文档问题 | 已修：注明行号指基线 `d466313e` | — |

## 第三轮（最后一轮，结论 clean）

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| RP.11（R3-1） | `--dry-run` 一律打印会删哪些，本机正式版演练时与真实本机运行（只警告）不一致；没登录 `gh` 时 dry-run 还会打出列表失败的警告 | Minor | 能，读代码核实 | 不修：提案写明 dry-run 用来看一次发布会删哪些，是有意设计；警告文字已说明是列表失败 | 本机演练被误读成会删、或用户要 dry-run 区分本机与 CI |
