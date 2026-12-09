# 2026-12-09 Debug 构建以 Swift 6.0 运行时为最低系统的自审

来由：提案 [`debug-concurrency-thunk-deployment-floor`](../Evolutions/draft-debug-concurrency-thunk-deployment-floor.md) 实现完成后，对
`fix/background-indexing-task-dealloc-crash` 相对 `next`（`0cb622c7`）的全部改动做多轮独立审查：每轮新开一个审查者，只给
diff 范围、提案、agent 指令文件与本清单。每条发现按四问核实：能否复现、`next` 上有没有、值不值得修、以前修过没有。
涉及的设置与脚本都是这条分支新写的，所以「以前修过没有」一律是没修过；IssueReporting 那条在 `next` 上同样存在（0120 起）。

**约定**
- ID 为 `DT.<N>`（审查报告里的编号写在括号里）。
- 修掉一条时在这里注明处理，条目不删。

## 第一轮

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| DT.1（R1-1） | 依赖不优化时（`TUIST_UNOPTIMIZED_DEPENDENCIES=1`）`check --build` 的 thunk 检查必然误报：那时 RuntimeViewerCore 不抬部署目标、照旧定义 thunk，可所有模块都是 `-Onone`、并无风险 | Minor | 能：带这个变量对修复前的构建跑检查函数，退出码 1 | **已修**：这种模式下检查跳过并说明原因；同一场景修复后退出码 0 | — |
| DT.2（R1-2） | IssueReporting（唯一保持 `-Onone` 的三方 target，Tuist 下是静态框架、原生下静态链接）定义 `TaskLocal.withValue`、`withValueImpl` 的异步 thunk，与 `-O` 的同名 thunk 并存，链接器仍可能把 `-Onone` 的代码配上 `-O` 的上下文大小 | Minor | 部分：`nm` 证实它的归档里有两个 `…TwBTu`；2026-12-09 的链接里两个 AFP 记的大小（0xb0、0x80）够它的 `-Onone` 代码用，没有越界 | **不修**：抬它的部署目标会让所有 import 它的三方包编不过（「compiling for macOS 10.15, but module 'IssueReporting' has a minimum deployment target …」），按 `-O` 编又会让 Swift 6.4.2 崩溃；提案与复盘已改正「只剩 `-O` 那一种 thunk」的说法并写明残留 | Swift 修好 IssueReporting 在 `-O` 下的崩溃、能去掉 `-Onone` 例外时；或某次链接后 Debug 版在 `TaskLocal.withValue` 相关路径上出现同样的报错 |
| DT.3（R1-3） | 没有设 tvOS：iOS App 的支持平台含 tvOS，在装了 XcodeOverridingBuildSettings 插件的 GUI 里编 tvOS Debug 时与 macOS 上的崩溃条件相同 | Minor | 推测：工程声明支持 tvOS，未实际编过 tvOS | **已修**：Debug 下 `TVOS_DEPLOYMENT_TARGET = 18.0` 加进原生 xcconfig、Tuist 的 `debuggableSettings` 与 `RuntimeViewerServer` 的 Debug xcconfig | — |
| DT.4（R1-4） | `nm` 的错误被丢弃、管道失败没人检查，`nm` 读不了某个目标文件时检查静默通过 | Minor | 能：放一个非 Mach-O 的 `.o`，修复前退出码 0 | **已修**：检查 `nm` 的退出状态，失败时报出 `nm` 的错误并失败；同一场景修复后退出码 1 | — |
| DT.5（R1-5） | 按第一个空白切文件路径，路径含空格时列表残缺、前缀也去不掉（判定本身不受影响） | Trivial | 能：带空格的目录下放一个有 thunk 的 `.o`，修复前列成 `/tmp/…/with` | **已修**：按行尾的「地址 类型 符号」解析，路径保持完整 | — |
| DT.6（R1-6） | 原生 Debug 设置（`OptimizedDependencies.xcconfig`）与 Tuist 描述分在两个提交（`54121443`、`35c05f34`），违反「改原生工程设置的提交同批更新 Tuist 描述」 | Trivial | 能：`git show --stat` | **不修**：两个提交都已推送到功能分支，改只能强推；合进 `next` 时一起落地，中间那个提交只在这条分支上 | — |

## 第二轮

复核：DT.1、DT.3、DT.4、DT.5 确认修好；DT.2、DT.6 的拒绝成立。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| DT.7（R2-1） | tvOS 与检查的新写法没有同步进文档：指南的 `debuggableSettings` 只列三个系统，复盘写「三行」，提案写「三项」，提案的检查还是 awk 版 | Minor | 能：读文档与代码对照 | **已修**：四处改为四个系统 / 四行，提案按实现重写检查的步骤 | — |
| DT.8（R2-2） | 网页版停在最初的 Draft，没有 tvOS、`waitForAll`、两个 payload、检查等内容 | Trivial | 能：grep 计数为 0 | **已修**：按最终提案重新生成 | — |
| DT.9（R2-3） | 检查扫描长期复用的 `Check-*` 构建目录里所有 `.o`，删掉或改名的源文件留下的旧 `.o` 会让它误报，而且报错把人引向 xcconfig | Minor | 能：目录里留一个带 thunk 的旧 `.o`、清单只列干净的，修复前退出码 1 | **已修**：改读各 target 的 `*.LinkFileList`，只留我们 target 自己目标文件目录里的条目；同一场景修复后退出码 0。原生 App 的清单还列着三方包的 `.o`，不过滤时 Ultra 的原生构建误报，过滤后通过 | — |
| DT.10（R2-4） | 四行是直接赋值、不取较大值，以后声明更高系统的 `RuntimeViewer*` target 在 Debug 下会被压低 | Trivial | 机制成立，当前没有这样的 target | **已处理**：xcconfig 与 `Configurations/AGENTS.md` 写明这样的 target 要在后面单写一行 | 新增声明 macOS 15 / iOS 18 / tvOS 18 / visionOS 2 以上的 `RuntimeViewer*` target 时 |

## 第三轮（最后一轮）

复核：DT.8、DT.9、DT.10 确认修好；DT.7 还差提案「提议方案」里检查的旧描述与改动地图的「三项」，见 DT.11。本轮的修改没有下一轮复审。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| DT.11（R3-1） | 提案「提议方案」里检查还写着扫描目录里全部 `.o`，改动地图写「这三项」 | Minor | 能：读提案 | **已修**：按实现改写，改为「这四项」 | — |
| DT.12（R3-2） | 读 `LinkFileList` 排除了删掉的源文件留下的 `.o`，排除不了整个被删或改名的 target 留在 `Check-*` 目录里的清单与 `.o` | Trivial | 推测：要先删掉或改名一个 `RuntimeViewer*` target，又保留修复前编出的 `Check-*` 目录 | **不修**：很少见，报错会列出那个旧 target 的路径；`TuistDevelopment.md` 的报错对照写明删掉 `Check-*` 目录重跑 | 删改 target 后这种误报真的出现、并让人走了弯路 |
| DT.13（R3-3） | 文档说 import RuntimeViewerCore 的 payload 有两个，漏了越狱版 `RuntimeViewerMobileServer`（不在 Tuist 里，原生构建靠 `[target=RuntimeViewer*]` 覆盖） | Trivial | 能：读工程文件 | **已修**：`Configurations/AGENTS.md` 与提案补上 | 把它加进 Tuist workspace 时，要像另两个 payload 一样写自己的下限 |
| DT.14（R3-4） | 「Release 保持声明的最低系统」标为完成却没有证据 | Trivial | 能：决策日志里没有 | **已修**：补上原生 Debug 产物的 `minos` 与 `RuntimeViewerServer` 在 Debug / Release 下取到的部署目标 | — |

