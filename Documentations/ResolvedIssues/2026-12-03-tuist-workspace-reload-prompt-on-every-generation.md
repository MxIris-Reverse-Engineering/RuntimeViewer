# 2026-12-03 每次生成 Tuist workspace，Xcode 都问「Use Version on Disk / Keep Xcode Version」

**调查日期：** 2026-12-03
**处理落地：** 本日，`next`（`TuistScript.sh`、`Workspace.swift`、`.gitignore`、[Tuist 开发指南](../Guides/TuistDevelopment.md)）
**Severity：** Low —— 只影响开着 `RuntimeViewer-Tuist.xcworkspace` 时跑生成；点哪个按钮都不丢东西，但每次都打断手上的事
**触发场景：** Xcode 开着 Tuist workspace，跑 `./TuistScript.sh generate`（或 `build`、`check`、`warm`、`watch`，它们都会生成）

---

## 一览

| 字段 | 内容 |
|---|---|
| **现象** | 每次生成后 Xcode 都弹「The file for the container at … has been modified by another application. Do you want to keep the Xcode version or revert to the version on disk?」，什么都没改也弹。FormMaster 的 Tuist workspace 不弹 |
| **影响范围** | `RuntimeViewer-Tuist.xcworkspace`。原生 workspace、发版和其余脚本不受影响 |
| **根因** | 脚本每次生成后都把 workspace 的 `contents.xcworkspacedata` 重排成原生 workspace 的样子。Tuist 自己在内容不变时不写文件，但磁盘上那份永远是重排过的、不是它会写的，所以它每次都先写回自己的版本，脚本再写回重排版：没有改动也写两遍。而 Xcode 对打开着的 workspace，文件一被外部改写就一定弹这个框 |
| **Status** | **Fixed** —— Tuist 改为生成到隐藏的 `RuntimeViewer-Tuist-Generated.xcworkspace`，脚本据它组装 Xcode 打开的 `RuntimeViewer-Tuist.xcworkspace`，逐个文件比较，内容相同就不写 |

---

## 复现

在一个新 worktree 里用修复前的脚本连跑两次 `./TuistScript.sh generate`，中间什么都不改，比较两次之后
`RuntimeViewer-Tuist.xcworkspace` 里每个文件的 inode 与修改时间：第二次把 6 个文件全部重写了——
`contents.xcworkspacedata`、`xcshareddata/WorkspaceSettings.xcsettings`、三个共享 scheme 和
`xcuserdata/<用户>.xcuserdatad/xcschemes/xcschememanagement.plist`。`contents.xcworkspacedata` 的 inode 是新的
（Tuist 写的），修改时间又晚一点（脚本原地写回的）。

同一天在开着 workspace 的常驻检出里，一次无改动的生成之后，统一日志里 Xcode 立刻重新读工程
（`[IDEIndexing:critical] Object re-registered without having been unregistered`）。对照：FormMaster 的生成脚本只重排
`.pbxproj`、不碰 workspace，它的 `contents.xcworkspacedata` 停在两周前，此后的生成都没写过它。

## Xcode 什么时候弹这个框

反汇编 Xcode 27.2（27B52）IDEKit 的 `-[IDEDocumentController responseToExternalChangesToBackingFileForContainer:fileWasRemoved:]`
（`0x4E2A8`），它在 container 的文件被外部改写时决定怎么办：

- container 是 `IDEWorkspace`，或者它的 `containerEditedByUserInUI` 为真，就弹框——除非 user default
  `IDEDocumentController_AlwaysReloadFromDiskOnFileChange` 为 YES。
- 弹框的两个按钮是「Use Version on Disk」（`runModal` 返回 1000，走从磁盘重新载入的分支）和「Keep Xcode Version」
  （返回 2，保留内存里的版本）。上面那个 default 为 YES 时直接走前者，不再问。
- 其余情况（没在 Xcode 里改过的工程）静默重新载入。

所以对 workspace，Xcode 不比较内容：文件被写过就问。工程文件只有在 Xcode 里改过才问，这也是 App 工程虽然每次也被脚本
重写（导航栏重排），平时却不弹框的原因。

## 修复

- `Workspace.swift` 的名字改为 `RuntimeViewer-Tuist-Generated`：Tuist 只写这个 workspace，谁也不打开它，脚本给它加了
  Finder 的隐藏标记。两个 workspace 都在检出根目录，`container:` 路径在两边含义相同，所以 scheme 原样可用。
- `TuistScript.sh` 的 `assemble_workspace`（取代 `arrange_workspace_like_native`）按原生 workspace 重排
  `contents.xcworkspacedata`，并复制 Tuist 写的共享 scheme、`WorkspaceSettings.xcsettings` 和各用户的
  `xcschememanagement.plist`，Tuist 的 workspace scheme 改回原来的名字 `RuntimeViewer-Tuist-Workspace`。每个文件只在内容
  不同时写，Tuist 不再生成的共享 scheme 删掉（与 Tuist 自己的做法一致）。`xcshareddata/swiftpm`、`UserInterfaceState`、
  断点这些 Xcode 自己的文件不碰。
- 名字不带点：Tuist 按名字给所有 scheme 排 `orderHint`，带点的名字排在最前，会把 workspace scheme 挪到 scheme 菜单顶部；
  `RuntimeViewer-Tuist-Generated-Workspace` 与原来的 `RuntimeViewer-Tuist-Workspace` 排在同一个位置，组装出的文件与修复前
  逐字节相同，现有检出第一次用新脚本时一个文件都不用写。

验证（同一个 worktree）：把打开用的 workspace 换回修复前的产物，连跑两次生成，两次都没有写任何文件，与修复前的产物逐字节
相同；改坏 `contents.xcworkspacedata`、删一个 scheme、塞一个多余的 scheme 后再生成，三处都恢复；`xcshareddata/swiftpm` 与
`xcuserdata` 里 Xcode 的文件原样保留。改名前后各工程文件没有被 Tuist 重写，说明名字不影响生成的工程内容。

## 没有处理的

- **App 工程仍然每次写两遍**（Tuist 写原样、脚本写重排版），和 FormMaster 一样。只有在 Xcode 里改过这个工程（`containerEditedByUserInUI`）
  时才会因此弹框；要根治得让 Tuist 把工程也生成到别处，改动面大得多，没做。
- **capstone 的工程每次生成都被 Tuist 重写**，说明它的生成结果每次不一样。不弹框，但 Xcode 每次都重新载入它、重建它的索引；原因没查。
- Xcode 里 Tuist 生成的 `Generate Project` scheme 直接跑 `tuist generate`，现在只更新隐藏的 workspace，不更新打开的那个；
  照指南用 `./TuistScript.sh generate`。
