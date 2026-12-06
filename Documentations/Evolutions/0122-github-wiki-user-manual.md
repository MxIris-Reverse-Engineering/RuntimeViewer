# 0122 - GitHub Wiki 用户手册

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-06
- **最后更新**: 2026-12-06
- **所属愿景**: 无
- **关联提案**: 无
- **实现分支 / PR**: `feature/github-wiki-user-manual`
- **配套文档**: 无 —— Wiki 页面（`Documentations/Wiki/`）本身就是这次交付的用户文档，发布与维护规则写在根 `AGENTS.md` 的 *Where the Rules Live*
- **网页版**: 同目录同名的 `.html`

## 摘要

给 RuntimeViewer 写一套英文的用户手册，发布在仓库的 GitHub Wiki 上。Wiki 的源文件放在主仓库
`next` 分支的 `Documentations/Wiki/`，由新增的 `.github/workflows/wiki.yml` 在每次推送到 `next`
时整体同步到 Wiki 仓库，这样手册能和改动它所描述功能的代码同批提交。范围只有用户手册：安装与更新、
各种运行时来源、浏览与阅读接口、查找与交叉引用、索引、导出、命令行工具、MCP、设置与排障；
不写从源码构建与架构说明。手册按 3.0（当前 beta）写。

## 动机

- **README 已经装不下**：`README.md` 的 Highlights 一节把二十多个功能各压成一段，最长的一条（Naming
  Word Cloud）一段就有九十多个词；Getting Started 只覆盖安装、Helper、MCP、CLI、更新几件事。过滤
  token、Filter Scope、编辑栏分栏、Jump Bar、Report 导航器、Generation Options 按镜像覆盖、交叉
  引用等功能，用户在 README 里只能读到一句话，没有地方讲清怎么用、在哪打开、有什么限制。
- **现有的使用指南是内部文档**：`Documentations/Guides/` 里的 `CommandLineInterface.md`、`FileMode.md`
  等是中文、面向维护者与 agent 的，夹着实现细节，不能直接给用户看。
- **Wiki 开关原先是关的**：2026-12-06 查 `gh repo view --json hasWikiEnabled` 为 `false`，已按用户
  批准打开；Wiki 仓库要等第一页在网页上建好才存在（`git ls-remote …RuntimeViewer.wiki.git` 当时报
  `Repository not found`）。
- **项目变化快**：3.0 的 beta 从 beta.8 到 beta.12 只用了一个多月（`gh release list`），功能和菜单
  每版都在变。手册如果只写在 Wiki 仓库里，改代码时没有人会顺手改它，几版之后就会过时。

## 前期调研

- **GitHub Wiki 的存储方式** —— Wiki 是独立的 git 仓库 `<repo>.wiki.git`，页面是仓库根目录下的
  Markdown 文件，文件名里的连字符显示成空格（`Runtime-Sources.md` → 页面 “Runtime Sources”）；
  `_Sidebar.md`、`_Footer.md` 是所有页面共用的侧栏与页脚；页面之间的链接写成 `[Text](Page-Name)`。
- **用 `GITHUB_TOKEN` 推送 Wiki 可行** —— `Andrew-Chen-Wang/github-wiki-action` 的 README 写明：job
  有 `contents: write` 权限时，自动生成的 `${{ github.token }}` 就能推送到本仓库的 `.wiki.git`；同时
  要求先在网页上手工建一页，Wiki 的 git 存储才会创建（2026-12-06 用 `curl` 读其 README 第 57–67 行）。
  不需要个人令牌或 secret。
- **默认分支是 `main`** —— `gh repo view --json defaultBranchRef` 为 `main`，而 `main` 只承载 Sparkle
  feed、代码停在 2.x，不接受别的改动（`AGENTS.md` 的 *Branching Model*）。所以 workflow 只能放在
  `next`：推送事件按被推送的那个 commit 里的 workflow 文件运行，不要求它在默认分支上。`workflow_dispatch`
  通常要求 workflow 文件在默认分支上，手动触发不一定可用（推测，未实测）；要重新发布时改一下 Wiki 目录里
  任意文件即可。
- **现有 workflow 的写法** —— `.github/workflows/release.yml` 用 `actions/checkout@v4`（不钉 SHA），
  `permissions` 写在 job 上。新 workflow 照这个风格。
- **根 `AGENTS.md` 已超过它自己定的上限** —— `wc -c AGENTS.md` 为 77150 字节，文件里要求「well under
  64 KiB」，Codex 只读前 64 KiB。本提案要往它的 *Documentation* 一节（文件末尾附近）加一条规则，这条
  对 Codex 不可见；超限是既有问题，不在本提案里处理。
- **能复用的截图** —— `Resources/Screenshots/` 下有 7 张：`Overview`、`ObjCInterface`、`Protocols`、
  `SwiftTypeLayout`、`GenericSpecialization`、`DyldSharedCache`、`TabsAndHistory`，已在 `next` 上。
- **手册内容的来源** —— 界面名称与行为以代码为准，不以 README 为准：
  - 主菜单与快捷键：`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/App/MainMenuController.swift`
  - 设置页：`RuntimeViewerPackages/Sources/RuntimeViewerSettingsUI/SettingsWindowController.swift` 列出的
    General、Editor、Theme、Generation Options、Notifications、Transformer、Indexing、Search、Files、MCP、
    Updates、Helper 十二页（Appearance 是 General 页里的一节，不是单独的页；Developer 页只在 Debug 构建里有，
    手册不写），各页内容在 `Components/` 下
  - 各功能的 ViewModel 与界面：`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/` 下的
    `Sidebar`、`Filtering`、`EditorArea`、`Find`、`Reports`、`Exporting`、`BatchExporting`、
    `NamingWordCloud`、`Specialization`、`GenerationOptions`、`AttachToProcess`、`FrameworkLoading`、
    `OpenQuickly`、`RuntimeSourcePicker`，以及 `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/` 下的同名目录
  - 内部使用指南（取用户能用到的部分，译成英文）：`Documentations/Guides/CommandLineInterface.md`、
    `FileMode.md`；派生数据：`Documentations/DerivedData.md`
  - MCP 工具：`RuntimeViewerMCP/Sources/RuntimeViewerMCPBridge/MCPBridgeServer.swift`
- **验证过什么** —— 没有做小实验：唯一的技术未知是 `GITHUB_TOKEN` 能否推送 Wiki，第三方 action 的
  文档已写明可以；真正推送只能在合进 `next` 之后验证，放在落地步骤 7。万一失败（403），退路是加一个
  有 Wiki 写权限的令牌 secret，由用户添加。

## 提议方案

1. **源文件放在 `Documentations/Wiki/`**，每个页面一个 Markdown 文件，文件名就是 Wiki 页面名（连字符
   分词，例如 `Command-Line-Interface.md`）。这是对「文档文件名用 PascalCase」的有意例外：GitHub 用
   文件名生成页面标题。目录里只放会发布的东西，不放 README 或 agent 指令文件。
2. **发布**：`.github/workflows/wiki.yml` 在推送到 `next`、且改到 `Documentations/Wiki/**` 或 workflow
   自身时运行：先检查页面之间的链接都指向存在的页面，再克隆 Wiki 仓库、用 `rsync --delete` 把目录整体
   覆盖过去，有变化才提交推送。Wiki 是这个目录的镜像，在网页上直接改的内容会在下次发布时被覆盖——
   `_Footer.md` 在每页底部写明这一点和源文件位置。
3. **同步的规矩写进根 `AGENTS.md`**：改了手册描述的东西（菜单项、设置、来源、CLI 参数、MCP 工具），
   同一个 commit 更新对应页面；新页面在 `_Sidebar.md` 里加一行。
4. **页面（英文，按 3.0 写）**：

   | 页面文件 | 内容 |
   |---|---|
   | `Home.md` | 是什么、手册对应哪个版本、页面导航、系统要求 |
   | `Installation-and-Updates.md` | 下载安装、Sparkle 自动更新与 beta 通道、设置与数据存放位置、卸载 |
   | `Runtime-Sources.md` | 来源切换器：My Mac、My Mac (Mac Catalyst)、附加的进程、Bonjour 设备与转发的 engine、文件；Load Frameworks… |
   | `Attaching-to-Processes.md` | Helper Service 安装与重装、SIP 要求、Attach Process、沙盒 App、重启后自动重连 |
   | `Opening-Files.md` | 文件模式：能打开什么、依赖的 shared cache 怎么配对与更换（Settings › Files）、不支持什么 |
   | `Browsing-Images-and-Objects.md` | 侧栏镜像树、Load now、镜像页、对象列表、过滤 token、Filter Scope、书签、Inspector、Open Quickly |
   | `Editor.md` | 分栏、标签、每个标签的前进后退、Jump Bar、起始页、右键菜单、代码折叠、Minimap |
   | `Reading-Interfaces.md` | Objective-C 头文件、Swift 接口与布局注释、C++ 类、Generated Interface、泛型特化、Generation Options（含按镜像覆盖）、Transformers |
   | `Find-and-Cross-References.md` | Find 导航器与查询写法、可搜索接口从哪来、Callers / Callees / Type References、Keep Cross References Ready |
   | `Indexing-and-Derived-Data.md` | 后台索引、Always Index、Report 导航器（Manual Loading、Searchable Interfaces、Cross References 与弹出）、内存上限、派生数据 |
   | `Exporting-Interfaces.md` | 导出向导、单文件与多文件、导出的 C++ 头文件（App 的导出总是包含 C++，没有开关） |
   | `Naming-Word-Cloud.md` | 打开方式、统计口径、复合词、交互与导出 |
   | `Command-Line-Interface.md` | 安装、子命令一览、来源选择、JSON 与退出码、后台 host、Agent 插件 |
   | `MCP-Integration.md` | 开启、端口与配置 JSON、提供的工具、Debug 与正式版并存 |
   | `Settings-Reference.md` | 逐页列出设置项及含义（含主题） |
   | `Keyboard-Shortcuts.md` | 从主菜单整理的快捷键表 |
   | `Troubleshooting.md` | 常见问题与对策 |
   | `_Sidebar.md` / `_Footer.md` | 侧栏导航；页脚写「本页由 next 上的 `Documentations/Wiki/` 生成，在那里修改」 |

5. **截图**：只复用 `Resources/Screenshots/` 现有的 7 张，用 `https://raw.githubusercontent.com/MxIris-Reverse-Engineering/RuntimeViewer/next/Resources/Screenshots/<名字>.png`
   引用，不往 Wiki 目录里复制。
6. **事实核对**：每一页的界面名称、菜单路径、设置项、默认值都从代码里确认，不照抄 README；每批页面写完后
   跑链接检查与界面名称核对，再派一个没看过写作过程的 subagent 拿页面对照代码挑错。
7. **README 加一句指向 Wiki**（`next` 上的 README；`main` 不改）。

### 非目标

- 不写从源码构建、贡献指南、架构说明（用户选了只写用户手册）。
- 不写 iOS / visionOS / 越狱 iOS 版：发布产物里只有 iOS 模拟器版，功能还在对齐 macOS（`iOS 版功能对齐`
  系列提案），等稳定后另写。
- 不写 2.x：`main` 上的 2.x 不再开发。
- 不新拍截图：要启动 App 并操作界面，另作后续项。
- 不处理根 `AGENTS.md` 超过 64 KiB 的既有问题。
- 不引入第三方 Wiki action：同步只有十几行 shell，不值得多一个供应链依赖。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `.github/workflows/wiki.yml` | 新增 | 推送到 `next` 时检查页面链接、同步到 Wiki 仓库 | 手册与代码同批提交、自动发布 | 1 |
| `Documentations/Wiki/_Sidebar.md` | 新增 | 全部页面的分组导航 | Wiki 侧栏 | 1、6 |
| `Documentations/Wiki/_Footer.md` | 新增 | 源文件位置、「网页上的修改会被覆盖」 | 防止有人在网页上改 | 1 |
| `Documentations/Wiki/Home.md` | 新增 | 首页 | Wiki 入口 | 1、6 |
| `Documentations/Wiki/Installation-and-Updates.md` | 新增 | 见上表 | 用户手册 | 2 |
| `Documentations/Wiki/Runtime-Sources.md` | 新增 | 见上表 | 用户手册 | 2 |
| `Documentations/Wiki/Attaching-to-Processes.md` | 新增 | 见上表 | 用户手册 | 2 |
| `Documentations/Wiki/Opening-Files.md` | 新增 | 见上表 | 用户手册 | 2 |
| `Documentations/Wiki/Browsing-Images-and-Objects.md` | 新增 | 见上表 | 用户手册 | 3 |
| `Documentations/Wiki/Editor.md` | 新增 | 见上表 | 用户手册 | 3 |
| `Documentations/Wiki/Reading-Interfaces.md` | 新增 | 见上表 | 用户手册 | 3 |
| `Documentations/Wiki/Find-and-Cross-References.md` | 新增 | 见上表 | 用户手册 | 4 |
| `Documentations/Wiki/Indexing-and-Derived-Data.md` | 新增 | 见上表 | 用户手册 | 4 |
| `Documentations/Wiki/Exporting-Interfaces.md` | 新增 | 见上表 | 用户手册 | 4 |
| `Documentations/Wiki/Naming-Word-Cloud.md` | 新增 | 见上表 | 用户手册 | 4 |
| `Documentations/Wiki/Command-Line-Interface.md` | 新增 | 见上表 | 用户手册 | 5 |
| `Documentations/Wiki/MCP-Integration.md` | 新增 | 见上表 | 用户手册 | 5 |
| `Documentations/Wiki/Settings-Reference.md` | 新增 | 见上表 | 用户手册 | 6 |
| `Documentations/Wiki/Keyboard-Shortcuts.md` | 新增 | 见上表 | 用户手册 | 6 |
| `Documentations/Wiki/Troubleshooting.md` | 新增 | 见上表 | 用户手册 | 6 |
| `AGENTS.md` · *Where the Rules Live* | 修改 | 加一段：Wiki 源文件在哪、改功能同批改页面、命名与链接写法；*Documentation* 一节只留一行指过去 | 让后续改动顺手维护手册；放在文件开头，Codex 只读前 64 KiB | 1 |
| `Documentations/README.md` | 修改 | 新增「用户手册（Wiki）」一节，登记目录 | 文档索引规则 | 1 |
| `Documentations/Evolutions/README.md` | 修改 | 登记本提案 | 提案索引规则 | 1 |
| `README.md` | 修改 | Getting Started 前加一句指向 Wiki | 让用户找到手册 | 6 |

## 架构图

改了什么：

```text
RuntimeViewer (repo, branch next)
├── README.md                              ~ link to the wiki
├── AGENTS.md                              ~ rule: user-visible change updates its wiki page
├── .github/workflows/
│   ├── release.yml
│   └── wiki.yml                           + check links, mirror Documentations/Wiki/ to the wiki
└── Documentations/
    ├── README.md                          ~ index row
    ├── Guides/ (internal, Chinese)          source material, unchanged
    └── Wiki/                              + English user manual, one file per page
        ├── Home.md, _Sidebar.md, _Footer.md
        └── <Page-Name>.md × 16

RuntimeViewer.wiki.git                     + mirror of Documentations/Wiki/ (never edited by hand)
```

发布流程：

```text
git push origin next   (touches Documentations/Wiki/** or wiki.yml)
└── GitHub Actions: Publish Wiki (ubuntu-latest, contents: write)
    ├── actions/checkout@v4
    ├── check links: every [..](Page-Name) has Page-Name.md  ── fail → job fails, wiki untouched
    └── publish
        ├── git clone https://x-access-token:$GITHUB_TOKEN@github.com/<repo>.wiki.git
        ├── rsync -a --delete --exclude .git Documentations/Wiki/ → clone
        └── nothing staged ? exit 0 : commit "Publish <sha> from next" && git push
```

## 详细设计

### `wiki.yml`

```yaml
name: Publish Wiki

on:
  push:
    branches: [next]
    paths:
      - 'Documentations/Wiki/**'
      - '.github/workflows/wiki.yml'
  workflow_dispatch:

concurrency:
  group: publish-wiki
  cancel-in-progress: false

jobs:
  publish:
    if: github.ref == 'refs/heads/next'
    runs-on: ubuntu-latest
    permissions:
      contents: write
    steps:
      - name: Checkout
        uses: actions/checkout@v4

      - name: Check links between pages
        working-directory: Documentations/Wiki
        run: |
          missing=0
          for target in $(grep -ohE '\]\([^)#]+' *.md | sed 's/^](//' | grep -vE '^(https?|mailto):' | sort -u); do
            if [[ ! -f "$target.md" ]]; then
              echo "::error::No page named $target"
              missing=1
            fi
          done
          exit $missing

      - name: Publish
        env:
          TOKEN: ${{ github.token }}
        run: |
          wiki="$RUNNER_TEMP/wiki"
          git clone --depth 1 "https://x-access-token:${TOKEN}@github.com/${GITHUB_REPOSITORY}.wiki.git" "$wiki"
          rsync -a --delete --exclude .git Documentations/Wiki/ "$wiki/"
          cd "$wiki"
          git add -A
          if git diff --cached --quiet; then
            echo "The wiki is already up to date."
            exit 0
          fi
          git -c user.name="github-actions[bot]" \
              -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
              commit -m "Publish ${GITHUB_SHA::7} from next"
          git push
```

- `workflow_dispatch` 留着：workflow 跑过一次之后也许能用 `gh workflow run wiki.yml --ref next` 手动重发，
  不能用也无害。job 只在 `refs/heads/next` 上运行，从别的分支手动触发不会把还没合进 `next` 的页面发布出去（整体自审第 1 轮的发现）。
- `concurrency` 不取消进行中的运行；每次都是整目录覆盖，最后一次运行的内容就是最新的。
- 用户在网页上建的那一页占位 `Home.md` 会被第一次发布覆盖。

### 页面写法

- **链接**：页面之间写 `[Runtime Sources](Runtime-Sources)`（不带 `.md`），链到小节写
  `[Filter tokens](Browsing-Images-and-Objects#filter-tokens)`。在主仓库里浏览源文件时这些链接打不开，
  可以接受：源目录是用来编辑的，读手册的地方是 Wiki。
- **界面名称**：菜单、按钮、设置项用粗体，路径用 ` › ` 分隔（`**Settings › Indexing › Derived Data**`），
  与界面上的文字逐字一致。粗体只用于界面文字；列表项开头的引导语等强调用斜体，免得界面名称核对把它们报成找不到。
- **版本**：`Home.md` 写明手册描述 3.0（beta 阶段跟随最新 beta）；某个功能从哪个 beta 开始有，只在
  用户需要据此判断时写。
- **每页结构**：一句话说明这页讲什么 → 怎么打开 / 怎么用 → 要知道的限制 → 相关页面。不写实现细节。
- **体例**：美式英语；标题用 Title Case；代码、命令、路径用代码格式。

### 核对命令（每批页面写完后运行）

链接检查——与 workflow 里那一步相同，在本地以 bash 运行：

```bash
cd Documentations/Wiki && bash -c 'missing=0; for target in $(grep -ohE "\]\([^)#]+" *.md | sed "s/^](//" | grep -vE "^(https?|mailto):" | sort -u); do [[ -f "$target.md" ]] || { echo "missing: $target"; missing=1; }; done; exit $missing'
```

图片地址检查：

```bash
cd Documentations/Wiki && grep -ohE 'https://raw\.githubusercontent\.com/[^) "]+' *.md | sort -u | while read -r url; do curl -sfIo /dev/null "$url" || echo "unreachable: $url"; done
```

界面名称核对——把粗体里的每一段（按 ` › ` 拆开）到源码与字符串表里找，列出找不到的，逐条人工判断
（强调用的粗体不是界面名称，可以忽略）：

```bash
grep -ohE '\*\*[^*]+\*\*' Documentations/Wiki/<页面>.md | perl -CS -Mutf8 -pe 's/\*\*//g; s/ › /\n/g' | sort -u | while IFS= read -r term; do grep -rqF --include='*.swift' --include='*.xcstrings' -- "$term" RuntimeViewerUsingAppKit RuntimeViewerPackages/Sources RuntimeViewerCore/Sources RuntimeViewerMCP/Sources RuntimeViewerCommandLine/Sources || echo "not found: $term"; done
```

## 替代方案考量

- **直接在 Wiki 仓库里写，不放主仓库** —— 最省事，但改功能的 commit 碰不到它，几版之后就会过时；用户
  选了放主仓库。
- **用 `Andrew-Chen-Wang/github-wiki-action`** —— 它还能把 `Page.md` 形式的链接改写成 Wiki 链接，让源
  文件在仓库里也能点；但多一个第三方依赖，而且要给它 `contents: write`。同步本身只有十几行 shell，
  自己写。
- **用 GitHub Pages 或文档站生成器（DocC、MkDocs）** —— 版式更好，但 `main` 的 `/docs` 已被 Pages 用来
  发 appcast（`AGENTS.md` *Branching Model*），再加一个站点要动发布结构；用户要的是 Wiki。
- **扩写 README** —— README 已经很长，再加会更难扫读；手册需要分页和侧栏导航。
- **把内部 `Documentations/Guides/` 译成英文直接当 Wiki** —— 那些是给维护者看的契约与实现细节，读者不同；
  只取其中用户能用到的部分重写。

## 影响

### 用户可见变化

- 仓库页面的 Wiki 标签出现一套英文用户手册（17 个页面加侧栏）。
- App 本身没有任何变化。

### 可发现性

- 仓库顶部的 Wiki 标签；`next` 上的 README 加一句指向 Wiki。`main` 的 README 不改（规矩），
  所以仓库首页的 README 里看不到这句，只能靠 Wiki 标签。

### 数据与配置兼容

无：不改 App、设置、缓存。

### 平台与最低版本

无变化。手册只写 macOS 版。

### 发布

- 不影响公证与 Sparkle：Wiki 发布是独立的 workflow，只在 Wiki 文件变化时运行，与 `release.yml` 无关。
- 前置条件（由用户在网页上做，各一次）：在 Wiki 标签里建第一页并保存；建议同时在
  **Settings › General › Features › Wikis** 勾选 *Restrict editing to collaborators only*——公开仓库
  的 Wiki 默认任何人可编辑，而网页上的修改会被下一次发布覆盖。

## 落地步骤

1. **搭骨架与发布通道**（完成） —— 改动地图里的 `wiki.yml`、`_Sidebar.md`、`_Footer.md`、`Home.md`（骨架）、
   `AGENTS.md`、两份索引
   - 依赖：无
   - 行为：推送到 next 且改到 Wiki 目录时运行发布；链接断了 job 失败、Wiki 不变；内容没变不产生提交
   - 验收：用 `ruby -ryaml -e 'YAML.load_file(".github/workflows/wiki.yml")'`（或 `actionlint`，装了的话）解析 → 退出码 0；
     用户建好第一页后，在 agent 目录克隆 Wiki 仓库，照 workflow 的 `rsync` 与 `git add -A` 跑一遍、不推送 →
     `git status --short` 只列出 `Documentations/Wiki/` 里的文件；链接检查对骨架通过，对故意写错的链接报 `missing:` 且退出码 1
   - 证据：`ruby -ryaml -e 'YAML.load_file(".github/workflows/wiki.yml")'` → 退出码 0，steps 为 Checkout / Check links between pages / Publish；链接检查对骨架退出码 0，对故意写错的 `Opening-Files` 链接报 `missing: Opening-Files`、退出码 1，把 workflow 那一步原样取出来跑同样报 `::error::No page named Opening-Files`、退出码 1；Wiki 仓库还不存在，同步改在 `/tmp/wiki-sync-rehearsal` 的本地仓库演练：第一遍 `git status --short` 为 `M Home.md`、`A _Footer.md`、`A _Sidebar.md`，第二遍无输出且 `git diff --cached --quiet` 退出码 0，演练仓库里多出的页面被 `--delete` 删掉（`D Web-Only-Page.md`）。真实克隆与推送在第 7 步

2. **入门页面**（完成） —— `Installation-and-Updates`、`Runtime-Sources`、`Attaching-to-Processes`、`Opening-Files`
   - 依赖：1
   - 行为：用户能照着装好 App、开自动更新与 beta 通道、选来源、装 Helper 并附加进程、打开文件
   - 验收：链接检查与图片检查无输出、退出码 0；界面名称核对的每条「not found」都有说明；独立审阅 subagent
     （medium）对照代码 → 没有未处理的事实错误
   - 证据：链接检查退出码 0、无输出；图片地址检查无输出（只用了 `Overview.png`）；界面名称核对（改正后的命令）：Installation-and-Updates 0 条，Runtime-Sources 2 条，Attaching-to-Processes 6 条，Opening-Files 9 条 not found，全是列表项开头的强调粗体（如 “Another Mac”“A folder.”），不是界面文字。独立审阅（medium，对照代码）核了约 110 条陈述，报 3 条：重装 Helper 失败的弹窗里 **Open Settings** 打开的是系统设置的登录项而不是 App 的设置页（`HelperServiceVersionChecker.swift:51-61`，错误）；**Dependency Cache** 在窗口打开的就是 dyld shared cache 时不出现（`RuntimeFileDependencyCaches.swift:24`，两处歧义）。三条都已核实并改正

3. **浏览与阅读页面**（完成） —— `Browsing-Images-and-Objects`、`Editor`、`Reading-Interfaces`
   - 依赖：1
   - 行为：用户能用过滤 token 与 Filter Scope 找到对象、分栏与标签浏览、读懂三种语言的接口与注释、做泛型特化
   - 验收：同步骤 2
   - 证据：链接检查退出码 0；图片地址检查无输出（只用了 `GenericSpecialization.png`，其余截图是旧界面：侧栏只有两个标签、没有 Jump Bar，没用）；界面名称核对三页各 0 条 not found（含 `_Sidebar`、`Home`）。独立审阅（medium）核了约 190 条陈述，报 5 条，都已核实并改正：文件夹行的右键菜单还有 **Add Item to Bookmark**；未加载提示是 *name is not yet loaded*（名字不带引号，`SidebarRuntimeObjectViewModel.swift:520`）；Inspector 行的右键菜单只有五个对象命令；「已有标签就切过去」只对 ⌥ / ⇧⌥ 点击成立（`EditorArea.swift:124-131`）；对象菜单里的 **Open Generated Interface** 不看修饰键。另删掉一条代码里对不上的说法（Not Exported 要等后台索引才判定：判定其实随对象列表一起算出）

4. **查找与分析页面**（完成） —— `Find-and-Cross-References`、`Indexing-and-Derived-Data`、`Exporting-Interfaces`、`Naming-Word-Cloud`
   - 依赖：1
   - 行为：用户能写 Find 查询、查调用者与类型引用、看懂 Report 导航器与内存占用、导出接口、用词云
   - 验收：同步骤 2
   - 证据：链接检查退出码 0；图片地址检查无输出（`DyldSharedCache.png` 是旧界面，没用）；界面名称核对四页只剩 1 条 not found：`150 Words` 由 `"\(wordLimit.formatted()) Words"` 拼出，是界面原文。独立审阅（medium）核了约 130 条陈述，报 7 条：Always Index 只在一个来源的第一个窗口打开、进程重启或列表变化时派发（`RuntimeBackgroundIndexingCoordinator.swift:320-337`，错误）；*Ready, 1204 modules* 没有千位分隔符（`ReportViewModel.swift:756`，错误）；按名字查 Call Hierarchy / Callees 也要用可搜索接口（两处歧义）；派生数据只在 My Mac、Mac Catalyst 与以文件打开的 shared cache 上有（两处歧义）；C++ 导出文件名把 `::` 写成 `__`（歧义）——都已改正。另一条 Insert Pattern（⌃⌥⌘P）来自 AppKitPlus，实现者已在 AppKitPlus 文档里核对过，保留

5. **自动化页面**（完成） —— `Command-Line-Interface`、`MCP-Integration`
   - 依赖：1
   - 行为：用户能装好 CLI 与 Agent 插件、选来源、用 JSON 与退出码写脚本；能把 MCP 配进客户端
   - 验收：同步骤 2；另外页面里每条 CLI 示例的子命令与参数在 `runtime-viewer-cli --help` 与各子命令的
     `--help` 里都存在（`swift build` 编出 CLI 后跑 `--help`，经 `queued-build`、远程到 Ultra）
   - 证据：`queued-build swift build --product runtime-viewer-cli …` → 退出码 0（slot 1，62.8 s）；页面里每条 CLI 示例的子命令与参数逐条对上各自的 `--help`（search、interface、members、hierarchy、relationships、types、images、load、specialize、callers、callees、references、symbolicate、export、sources、attach、detach、host status/stop/restart/run），只跑了 `--help` 与 `--version`。链接检查退出码 0，界面名称核对改动的 6 页都是 0 条 not found。独立审阅（medium）核了约 135 条陈述，报 10 条，都已核实并改正：`host run` 不带全局选项；`detach` 只接受进程与网络设备；协议版本不符时实际报 `internalError`（`CommandRunner.swift:55-57`，错误码表删掉从不出现的 `unsupportedProtocolVersion`），只有协议版本不同才替换后台 host、`--no-spawn` 时不替换；`search` 不带 `--image` 时不会搜到借来的 shared cache 镜像（删掉那半句）；`--image objc` 的例子会撞上 `libobjc-trampolines`（换成 `libobjc.A`）；`export` 的短名取按路径排序的第一个；地址注释看 `--options`；退出码 64 时 stdout 没有 JSON；MCP 状态按钮叫 **MCP Status**，**MCP Server Stopped** 是弹窗里的文字

6. **参考页面与收尾**（完成） —— `Settings-Reference`、`Keyboard-Shortcuts`、`Troubleshooting`，补全 `Home`、`_Sidebar`，`README.md`
   - 依赖：2、3、4、5
   - 行为：每个设置页的每一项都有说明；主菜单的每个快捷键都在表里；首页与侧栏链到全部页面
   - 验收：同步骤 2；另外把 `MainMenuController.swift` 里的快捷键逐个对上表格 → 没有遗漏；`Settings-Reference`
     的条目数对上 `RuntimeViewerSettingsUI/Components/` 里各页的控件数
   - 证据：快捷键用 `perl -0777` 列出 `MainMenuController.swift` 里带 `keyEquivalent` 的菜单项，代码 22 个、表里 22 个、缺 0 个，另含 `TabMenuController.swift` 的 7 个与 UIFoundation 标准菜单的 13 个；设置逐页对照 `Components/` 的控件，十二页条目数都对上（只差 Helper 页状态未知时才出现的 Refresh 按钮）；`_Sidebar.md` 与 `Home.md` 的链接集合对 `ls` 做 diff 退出码 0；链接检查退出码 0、锚点全部有效。界面名称核对剩 14 条 not found，都已说明：四个模板名在代码里分两行写，标准菜单项来自 UIFoundation 0.53.1，Hide / Quit / About RuntimeViewer 由应用名拼出。独立审阅（medium）核了约 200 条陈述，报 12 处，改了 11 处：三个提示文字的大小写、Add Editor 菜单的项名、Attach Process 的禁用原因补一条、Helper 的 Install / Reinstall、MCP 停止的另一原因、两处条件显示，以及 README 里「大版本更新才重装 Helper」的错误说法；Insert Pattern 的快捷键来自 AppKitPlus，已核过，保留。README 另改正四处与代码不符的说法（Helper 页名、来源名 My Mac、SourceEditor、MCP 按钮名）和两处（C++ 导出、词云快捷键）

C1. **检查点：整套手册自洽**（完成） —— 依赖：步骤 2–6
   - 验收：全部页面跑一遍三项核对 → 链接与图片检查无输出；侧栏覆盖 `Documentations/Wiki/` 下每个页面文件
     （`ls` 与 `_Sidebar.md` 的链接集合相等）；新开一个 subagent 通读全部页面，找互相矛盾与遗漏 → 无未处理项
   - 证据：首轮全书核对通过（链接检查退出码 0、图片可达、`_Sidebar.md` 对 `ls` 的 diff 退出码 0，界面名称核对 15 条 not found 均为前几步已说明的那些）；新开的通读 subagent（medium）报 15 条：7 条页面间矛盾（另一台 Mac 能否 attach、Report 从哪打开、My Mac 含哪些镜像、detach、派生数据的范围、`--full` 与 MCP 的选项、Close Tab）、3 条遗漏（自己的 App 不在列表里、iOS 版、Open Quickly 不含 C++）、4 条读者看不懂（两套后退、engine 与 source、Find corpus、两个同名的导出选项）、1 条首页没有入门指引。当作修复步骤交给一个实现者（high）逐条对照代码核实后改了 14 条，1 条核实无误未改；其中「另一台 Mac 没装 helper」一条按代码改正为另一台 Mac 的来源一律不能 attach（`helperDaemonNotInstalled` 只有定义、没有任何地方产生，主会话已复核）。修复后复验：链接检查退出码 0、侧栏 diff 退出码 0、144 个页内锚点全部对上标题（`anchor failures: 0`）、界面名称核对仍是那 15 条

7. **发布到 Wiki** —— 合进 `next` 并推送之后
   - 依赖：C1、用户已建第一页
   - 行为：推送触发 Publish Wiki，Wiki 内容与 `Documentations/Wiki/` 一致
   - 验收：`gh run list --workflow wiki.yml --branch next --limit 1` → `completed success`；
     `git ls-remote https://github.com/MxIris-Reverse-Engineering/RuntimeViewer.wiki.git` 的 HEAD 是新的发布提交；
     `curl -s https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/wiki/Runtime-Sources` 含页面标题。
     推送失败（403）时停下，请用户加令牌 secret
   - 证据：（实现时填）

**收尾时判断**：要不要配套专题文章（预计不要：Wiki 本身就是使用文档，发布机制写在 `AGENTS.md` 里）；
有没有新术语（预计没有）。结论写进决策日志。

## 后续项

- **App 的弹窗文字与设置页名称不一致**：重装 Helper 失败的弹窗正文写 “You can try again from Settings > Helper Service.”（`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/App/HelperServiceVersionChecker.swift:54`），而设置页实际叫 **Helper**（`SettingsWindowController`）。属于 App 代码，不在本提案范围。
- **命名词云窗口的缩放快捷键没有实现**：缩放按钮的提示写着 ⌘−、⌘0、⌘+、⌘9，但 `NamingWordCloudViewController` 与 `CanvasControlsView` 里找不到对应的按键处理；⌘9 还与主菜单的 Show Report Navigator 冲突。手册里只写了按钮的作用，没写快捷键。
- **Export Multiple Images… 的可用判断可能偏严**：用 `runtimeEngine.imageNodes.count >= 2` 判断，而 `imageNodes` 是镜像树的根节点数，只有一个根节点的来源（如单个文件）可能有很多镜像却点不了。未实测。
- **CLI 的错误码 `unsupportedProtocolVersion` 从不出现**：`CommandFailure.Code` 定义了它，但协议不符时 `CommandRunner` 把客户端错误一律转成 `internalError`（`CommandRunner.swift:55-57`）。要么改为报这个码，要么删掉它。
- **疑似：App 当 CLI host 时，不带 `--image` 的命令可能都报 `imageNotFound`**：审阅推测 App 的 `local` engine 把工作转给 XPC service，App 进程里的 `loadedImagePaths` 可能一直为空，`images --loaded` 与 `host status` 也会是空的。未复现，需要先造一条复现命令。
- **几处文字仍写 “Settings → Helper Service”**：`attach --help`、Agent 插件的 skill；设置页实际叫 **Helper**。Agent 插件的 skill 还说 `help host run` 会退回顶层帮助（现已不会），错误码列表缺 `targetNotFound` 与 `crossReferencesUnavailable`。
- **MCP 设置页的端口说明过时**：写着 “Changes take effect after restart.”，而 `MCPService` 改完端口约 0.5 秒就自动重启服务器。
- **MCP 的三个 prompt 引用了不存在的工具名**：让客户端调 `listWindows`、`getTypeInterface`，实际工具名是 `ListWindows`、`TypeInterface`。
- **注入可用性的 `helperDaemonNotInstalled` 从不产生**：`RuntimeInjectionAvailability` 定义了它、`AttachAvailability` 也给它写了提示文字，但没有任何地方返回它；另一台 Mac 的 macOS 进程没有注册注入服务，总回答不支持。要么删掉这个状态，要么在 Mac 之间真正支持附加时用上它。
- **⌘E 两用**：File › Export 与标准的 Edit › Find › Use Selection for Find 用同一个快捷键；Export 变灰时 ⌘E 落到哪个命令没有查实，手册的快捷键表只列了 Export。
- **命名词云的提示文字用了旧设置名**：`NamingWordCloudState.swift:31` 让用户去 Settings › Search 打开 “Searchable Interfaces”，设置页上的开关实际叫 **Keep Interfaces Searchable**。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-06 | Created as Draft | 用户要给 RuntimeViewer 写 GitHub Wiki。一轮澄清定下：源文件放主仓库、由 GitHub Action 同步到 Wiki（能与代码同批更新）；范围只写用户手册；由 agent 打开仓库的 Wiki 开关（已打开），用户在网页上建第一页 |
| 2026-12-06 | 档位 | 轻量档：只加文档与一个发布 workflow，不改 App；新增 workflow 是否算「工作流变更」拿不准，按规矩取低档 |
| 2026-12-06 | Accepted | 用户批准，开始实现 |
| 2026-12-06 | 实现方式 | 每步交给一个新开的 subagent 实现，主会话只调度与核对：每步要读大量菜单、设置与 ViewModel 代码，当前会话预计要压缩 2–3 次 |
| 2026-12-06 | 第 1 步完成 | Wiki 仓库要等用户在网页上建第一页才存在，同步演练改用本地临时仓库；`Home.md` 与 `_Sidebar.md` 只链已存在的页面，后续每步把自己的页面加进去，保证每步链接检查都能通过 |
| 2026-12-06 | 改正界面名称核对命令 | 第 2 步实测发现原命令跑不出结果：`perl -CS` 不加 `-Mutf8` 拆不开 ` › `；`--include` 写在 `--` 之后被当成文件名；界面文字也有定义在 `RuntimeViewerCore/Sources` 的（如 Isolated Frameworks）。改为 `-Mutf8`、选项放在 `--` 之前、搜索范围加上 Core |
| 2026-12-06 | 第 2 步完成 | 独立审阅报的 3 条（1 错误、2 歧义）都改了；页面用界面上的设置页名 **Settings › Helper**，不用 README 里的 “Helper Service”。README 的 Getting Started 还写着 “Settings → Helper Service” 与已不存在的来源名 “Local Runtime”，第 6 步本来就要改 README，一并改正 |
| 2026-12-06 | 粗体只给界面文字 | 第 2 步的核对里 17 条 not found 全是强调用的粗体，淹没了真正的问题；规定粗体只用于界面文字、强调改用斜体，并把第 2 步页面里的 17 处改成斜体 |
| 2026-12-06 | 第 3 步完成 | 设置页实为十二页（没有单独的 Appearance 页、Helper 页名是 Helper），已改正前期调研；README Highlights 里 “Full AppKit text view” 与现在默认用 SourceEditor 不符，第 6 步改 README 时一并改 |
| 2026-12-06 | 第 4 步完成 | 审阅报的 7 条里 6 条改正、1 条（Insert Pattern 来自 AppKitPlus）保留；实现者顺带发现的三处 App 问题记进后续项，不在本提案修 |
| 2026-12-06 | 第 5 步完成 | 审阅报的 10 条都改了；实现者与审阅者顺带发现的 CLI、MCP 与 Agent 插件文字问题，以及一条疑似 App 当 host 时找不到已加载镜像的问题，记进后续项，不在本提案修 |
| 2026-12-06 | 第 6 步完成 | README 除加 Wiki 链接外，改正了几步里查实的与代码不符的说法（Helper 页名、来源名、SourceEditor、MCP 按钮名、C++ 导出、词云快捷键、Helper 重装时机），其余内容不动；快捷键表不列查不清是否生效的标准菜单项，只用一句话带过 |
| 2026-12-06 | 检查点 C1 完成 | 通读发现的 15 条当作修复步骤处理，改了 14 条；首页加了五步 Quick Start；`helperDaemonNotInstalled` 从不产生一事记进后续项 |
| 2026-12-06 | 整体自审第 1 轮 | 4 条建议：同步提案索引的状态、job 加 `if: github.ref == 'refs/heads/next'` 两条改了；链接检查的误报与不查锚点两条不修，理由记在 `Documentations/KnownIssues/2026-12-06-github-wiki-user-manual-review-findings.md` |
| 2026-12-06 | 整体自审第 2 轮 | 第 1 轮的处理全部复核通过；新发现 2 条都改了：`Opening-Files` 两处强调改为斜体（全书用「粗体须出现在字符串字面量开头」的更严条件排查，没有别的同类），页面表里导出页的「C++ 开关」改为「总是包含 C++」 |
| 2026-12-06 | 整体自审第 3 轮 | 第 2 轮两条复核通过；新发现 2 条都改了：Wiki 维护规则原在 `AGENTS.md` 末尾、超出 Codex 读取的 64 KiB，挪到开头的 *Where the Rules Live* 一节（字节偏移 3308），原处只留一行指引；Find 页补上按名字查调用时最多 200 个根。第 3 轮是最后一轮，这两处修复没有再复审 |
| 2026-12-06 | 实现完成，待用户看过后收尾 | 第 1–6 步与检查点 C1 完成，三轮整体自审结束；第 7 步（真正发布到 Wiki）要等合进 `next` 推送、且用户在网页上建好 Wiki 第一页之后由收尾流程做。文档判断：Wiki 本身就是用户文档，发布机制写在 `AGENTS.md`，不另写使用指南或实现说明；没有引入新术语 |
| 2026-12-06 | Implemented，取号 0122 | 用户决定随 3.0.0 一起发布，合进 `next`。第 7 步（首次发布到 Wiki）要等用户在网页上建好 Wiki 第一页、`next` 推送后由 workflow 完成，结果记在下面一行；在此之前 `Publish Wiki` 会因 Wiki 仓库不存在而失败，不影响别的。文档判断：不另写使用指南或实现说明（手册本身就是用户文档，维护规则在 `AGENTS.md`），没有引入新术语 |
