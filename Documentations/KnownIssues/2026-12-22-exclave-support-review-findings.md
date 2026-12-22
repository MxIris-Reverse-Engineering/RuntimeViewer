# 2026-12-22 官方构建接入 Apple Exclaves（ExclaveKit 与 ExclaveCore）浏览支持的自审

来由：提案 [`draft-exclave-support`](../Evolutions/draft-exclave-support.md) 实现并完成检查点 C1 验收后，对 `feature/exclave-support` 相对 `next`（`4ae9900d`，分支切出处）的全部改动做三轮独立审查：每轮新开一个全新的只读审查者，只给 diff 范围、提案 `.md`/`.html`、项目 agent 指令文件与既有已裁决清单；第 2、3 轮均严格按「先盲审全量 diff、交回后再复核上一轮」两阶段执行。每条发现均按四问核实（能否复现、`next` 基线上有没有、值不值得修、以前修过没有），涉及代码与文档均由本分支引入，此前无历史修复记录；全部 19 条发现均按「先写红灯复现测试、再修复变绿」落地并经 `JH's Mac Studio Ultra` 官方/开源双配置验证通过（第 3 轮为最后一轮，其 4 条修复已全绿验证、未再开第 4 轮复审）。

**约定**
- ID 为 `EX.<N>`（按三轮顺序编号，括号内标注对应审查报告编号 `R<轮>-<序号>`）。
- 修掉一条时注明修复 commit 与回归测试名，条目不删。

## 第一轮

审查基线：`4ae9900d...6785d70e`，结论 `issues`：0 条严重、7 条一般、2 条建议（112/112 改动文件全覆盖，无覆盖缺口）。第 2 轮复核：7 条「已修好」，2 条（`EX.3`、`EX.6`）因派生新问题并入第 2 轮收口。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| EX.1 (`R1-1`) | ExclaveCore 两层隔室树的 `SYSTEM` 在前、`APP` 在后顺序在侧栏、Jump Bar 与批量导出 UI 中被 `.sorted { $0.name < $1.name }` 重排为 `APP` 在前、`SYSTEM` 在后 | Major (一般) | 能：构造含 `SYSTEM` 与 `APP` 的根节点，三处 UI 均输出 `["APP", "SYSTEM"]` | 已修（`e93622ea`，第 2 轮复核已修好）：`RuntimeImageNode` 新增向后兼容 `Codable` 的 `preservesChildOrder` 与 `displayOrderedChildren`，`RuntimeFileImageCatalog` 为 `.exclaveCoreBundle` 根节点置 `true`，三处 UI 统一改用 `displayOrderedChildren`。回归测试：`twoLevelCompartmentNodeRoundTrip`、`exclaveCoreTreePreservesSystemBeforeAppInSidebarAndBatchExport`、`jumpBarPreservesSystemBeforeAppOrder`（修前红，修后绿） | — |
| EX.2 (`R1-2`) | ExclaveCore 组节点 `SYSTEM` / `APP` 未设 `explicitPath`，其 `path` 为 `"/SYSTEM"` / `"/APP"`，在默认大小写不敏感 APFS 上撞上本机 `/System` 致 Jump Bar Command-Click 打开 `/System` 且 Copy Full Path 不一致 | Major (一般) | 能：本地 APFS 上 `EditorJumpBarItem.representedFileURL` 对 `SYSTEM` 组节点返回 `file:///SYSTEM`，相对路径 `"."` 亦未拦截 | 已修（`e93622ea`，第 2 轮复核已修好）：组节点调用 `rootNode.child(named:explicitPath:)` 写入无前导 `/` 路径，`EditorJumpBarItem.representedFileURL` 增加 `path.hasPrefix("/")` 守卫。回归测试：`catalogOpensType3AndType4BundlesWithTwoLevelTreeAndLazyMachO`、`jumpBarDoesNotResolveVirtualExclaveSystemGroupToHostSystemDirectory`（修前红，修后绿） | — |
| EX.3 (`R1-3`) | 本机 M4+ ExclaveOS 卷内的独立框架命中同卷查找后返回 `.dyldSharedCache(url)` 绕过 `.systemExclaveKitDyldSharedCache`；离线卷未注册同卷缓存生效时工具栏 Dependency Cache 菜单无项打勾且切走后无法选回 | Major (一般) | 能：本机同卷路径返回 `.dyldSharedCache` 而非 `.systemExclaveKitDyldSharedCache`；离线同卷缓存在 `choices` 中缺失 | 已修（初修 `e93622ea`，经第 2 轮 `EX.10` / `EX.12` 与第 3 轮 `EX.16` 彻底收口）：`RuntimeExclaveKit.isHostExclaveKitCacheFile` 提为 `public`，`Settings.File.defaultDependencyCache` 同卷命中本机缓存时提升为 `.systemExclaveKitDyldSharedCache`；`RuntimeFileDependencyCaches` 经纯内存表展示 **Sibling ExclaveKit Cache — …**（零主线程 I/O、不与本机/已注册缓存重复、切至 `None` 可重选）。回归测试：`exclaveKitBinaryDefaultDependencyCacheSelection`、`offlineUnregisteredSiblingExclaveKitCacheAppearsCheckedAndReselectable`、`choicesDoesNotScanFilesystemSynchronouslyOnMainActor`、`siblingExclaveKitCacheSurvivesRegisteredSwitchesAndStaysAccurate` | — |
| EX.4 (`R1-4`) | 推翻已裁决项 `KC.6`：官方工作区两份提交锁文件已在本分支 `ef9ad95b` 钉住全部三个私有包，但 `OfficialBuildWorkspaceTests` 仍仅校验 `swift-disassembler` | Major (一般) | 能：读 `OfficialBuildWorkspaceTests.swift:84-90` | 已修（`e93622ea`，第 2 轮复核已修好）：`officialLockFilePinsPrivatePackages` 遍历 `privatePackageIdentities` 校验全部三个私有包并清理过时注释与 `swiftDisassemblerIdentity`；同步在 `2026-12-21-kernelcache-support-review-findings.md` 标注 `KC.6` 已收口 | — |
| EX.5 (`R1-5`) | 提案网页版 `draft-exclave-support.html` 停留在开工前旧稿（`Accepted`、`2026-12-21`） | Major (一般) | 能：对比 `.html` 与 `.md` | 已修（`e93622ea`、`05c3a161`，第 2 轮复核已修好）：按 `.md` 完整重写并经 `sync_proposal_styles.py --check` 退出码 0 | — |
| EX.6 (`R1-6`) | 提案 `.md` 存在改动地图步骤错位、`RuntimeImageKind.swift` 误列、`SourceSelectorTests` 不存在、接口细节漂移及 `Evolutions/README.md` 状态仍为 `Accepted` | Major (一般) | 能：逐条核对 `.md`、`README.md` 与源码 | 已修（初修 `e93622ea`，经第 2 轮 `EX.13` 与第 3 轮 `EX.18` / `EX.19` 彻底对齐）：同步全部步骤编号、文件列表、真实接口签名、实测计数与索引状态 | — |
| EX.7 (`R1-7`) | `ExclaveRealFirmwareIntegrationTests` 使用缩写标识符 `candidateSpecs` / `availableSpecs` / `spec` / `aeaPath`，未标准化符号链接路径，且 `connect()` 后未 `stop()` 引擎 | Major (一般) | 能：读 `ExclaveFileModeTests.swift:563-653` | 已修（`e93622ea`、`819dac76`，第 2 轮复核已修好）：改为完整描述性名称 `candidateFixtures` / `availableFixtures` / `fixture` / `encryptedArchivePath`，标准化路径断言，三处补齐 `await engine.stop()` 与清理多余 `try` | — |
| EX.8 (`R1-8`) | 缺少针对 FIFO 命名管道的非阻塞探针测试与 `FileSettingsView.dependencyCachesFooterText` 四象限测试 | Minor (建议) | 能：对 `mkfifo` 管道调用 `RuntimeFile(contentsOf:)` 直接卡死在 `leadingBytes(of:)` | 已修（`e93622ea`，第 2 轮复核已修好）：暴露并修复 `RuntimeFile(contentsOf:)` 缺少 `.isRegularFileKey` 守卫的真实卡死问题；补齐 FIFO 非阻塞测试（`ExclaveFileDetectionTests`）与四象限文案测试（`ExclaveAppUITests.fileSettingsFooterFollowsTraitQuadrants`） | — |
| EX.9 (`R1-9`) | `RuntimeFileOpener.fileToRead(at:)` 在 `@MainActor` 同步调用 `defaultDependencyCache(for:)`，慢速卷上会阻塞主线程 | Minor (建议) | 能：读 `RuntimeFileOpener.swift:111-120` | 已修（`e93622ea`，第 2 轮复核已修好）：在 `Task.detached(priority: .userInitiated)` 中执行默认依赖缓存计算 | — |

## 第二轮

审查基线：`4ae9900d...819dac76`，第一部分结论 `issues`：0 条严重、4 条一般、2 条建议（119/119 改动文件全覆盖，无覆盖缺口）；第二部分复核第 1 轮 7/9 已修好、2 条并入本轮。第 3 轮复核：本轮 6/6 全部「已修好」。

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| EX.10 (`R2-1`) | `RuntimeFileDependencyCaches.choices` 在 `@MainActor` `Driver.combineLatest` 链中同步执行无缓存的 `locateSiblingExclaveKitCacheURL` 与 `resolvingSymlinksInPath()`，慢速卷上反复阻塞主线程 | Major (一般) | 能：未记录文件调用 `choices(for:)` 会在主线程扫描磁盘并返回磁盘上的 `siblingCacheURL` | 已修（`8661a74d`，第 3 轮复核已修好）：移除主线程磁盘扫描与 `resolvingSymlinksInPath()`，改由 `RuntimeFileOpener` 后台发现后写入纯内存表并用纯字符串 `.standardizedFileURL` 比较。回归测试：`choicesDoesNotScanFilesystemSynchronouslyOnMainActor`（修前红，修后绿） | — |
| EX.11 (`R2-2`) | `DocumentController.openPanelMessage` 声明为 `internal` 而无外部调用方，违反根 `AGENTS.md` 默认 `private` 规则 | Major (一般) | 能：全仓搜索仅同文件调用 | 已修（`8661a74d`，第 3 轮复核已修好）：收紧为 `private static func openPanelMessage` | — |
| EX.12 (`R2-3`) | `Wiki/Opening-Files.md` 与 `Guides/FileMode.md` 漏写 Dependency Cache 菜单新增的 **Sibling ExclaveKit Cache — …** 项 | Major (一般) | 能：读两份文档 | 已修（`8661a74d`，第 3 轮复核已修好）：同步更新两份文档说明 | — |
| EX.13 (`R2-4`) | `draft-exclave-support.md` 详细设计第 2 节遗漏 3 个 `RuntimeExclaveKit` 成员且实测结果滞后于第 1 轮修复与 `819dac76` | Major (一般) | 能：对照 `.md`、`.html` 与源码 | 已修（`8661a74d`、`05c3a161`，第 3 轮复核已修好）：补全签名并更新实测证据与决策日志 | — |
| EX.14 (`R2-5`) | 官方构建 `RuntimeExclaveKit.inspectExclaveCoreBundle` 将所有 `.invalidContainer` 吞为 `.notExclaveCoreBundle`，损坏/截断 `IM4P(excl)` 报错退化为 `unsupportedContent` | Minor (建议) | 能：打开 4 字节截断载荷或非法 `DNUB` 的 `IM4P(excl)` 抛出 `unsupportedContent` | 已修（`8661a74d`，第 3 轮复核已修好）：官/开源共用 64 字节头探针，命中 ExclaveCore 头且解析 `.invalidContainer` 时改抛 `RuntimeFileError.unreadableContent`。回归测试：`officialBuildRejectsMalformedExclaveIM4PWithUnreadableContent`（修前红，修后绿） | — |
| EX.15 (`R2-6`) | `String.runtimeImageDisplayName` 对无前导 `/` 隔室路径中带点号的隔室名（如 `"APP/com.apple.exclave.service"`）误裁去末段 | Minor (建议) | 能：`"APP/com.apple.exclave.service".runtimeImageDisplayName` 返回 `"com.apple.exclave"` | 已修（`8661a74d`，第 3 轮复核已修好）：无前导 `/` 路径仅裁已知二进制后缀（`dylib`/`so`/`a`/`o`），保留反域名点号。回归测试：`compartmentLogicalPathDisplayNames`（修前红，修后绿） | — |

## 第三轮（最后一轮）

审查基线：`4ae9900d...05c3a161`，第一部分结论 `issues`：0 条严重、3 条一般、1 条建议（120/120 改动文件全覆盖，无覆盖缺口）；第二部分复核第 2 轮 6/6 全部「已修好」。本轮 4 条发现及横向排查发现的同类访问级别问题均已修复并经 Ultra 双配置全绿验证（最后一轮修复，未再开第 4 轮复审）。

| ID | 发现 | 严重度 | 复现 | 处理（修了但没复审） | 重新判断的条件 |
|---|---|---|---|---|---|
| EX.16 (`R3-1`) | `RuntimeFileDependencyCaches.pair` 与 `RuntimeFileOpener.fileToRead` 无条件将任意 `.dyldSharedCache(url)` 写入同卷内存表，导致 `S → R → None` 覆写丢失离线同卷缓存 `S`、已注册回退缓存 `R` 被误标为同卷缓存、移除 `S` 后重开未清理旧记录 | Major (一般) | 能：`S → R → None` 后菜单彻底丢失 `S`（修前红测） | 已修（`82daf76c`、`afa0ea08`）：`RuntimeFileOpener.fileToRead` 在 `Task.detached` 中单次计算真正的非本机同卷缓存并通过 `setRememberedSiblingExclaveKitCache(_:forFileAt:)` 精确写入或清空；`pair` 不再覆写内存表；`choices` 仅对未记录且未在 Settings 注册的非本机外部缓存做兜底记录。回归测试：`siblingExclaveKitCacheSurvivesRegisteredSwitchesAndStaysAccurate`（修前红，修后官方/开源双配置绿） | — |
| EX.17 (`R3-2`) | `FileSettingsView.dependencyCachesFooterText` 无参属性无外部调用方却从 `private` 放宽为 `internal`，违反默认 `private` 规则 | Major (一般) | 能：全仓搜索无外部引用 | 已修（`82daf76c`）：收紧为 `private static var`，并横向排查将同类未外调的 `RuntimeExclaveKit.looksLikeExclaveCoreBundleHeader(_:)` 一并收紧为 `private` | — |
| EX.18 (`R3-3`) | 提案步骤 2 验收命令与证据将文件名 `RuntimeBookmarkScopeTests` 当作套件名传给 `--filter`，实际三个套件名为 `RuntimeBookmarkScopeIdentityRawValueTests` / `RuntimeBookmarkScopeRecoveryTests` / `RuntimeBookmarkScopeLegacyFallbackTests`，直接运行会跳过书签测试 | Major (一般) | 能：读 `RuntimeBookmarkScopeTests.swift` | 已修（本收尾提交）：提案改为 `--filter 'RuntimeDerivedDataSystemIdentityTests|RuntimeBookmarkScope'` 并在 Ultra 上双配置实测跑过全部三个 `RuntimeBookmarkScope` 套件（退出码 0） | — |
| EX.19 (`R3-4`) | 提案实测结果中 `ExclaveKitAppCoreTests` 计数停留在 `9 项`（实际已增至 11 项） | Minor (建议) | 能：统计 `ExclaveKitAppCoreTests.swift` 中 `@Test` 数量 | 已修（本收尾提交）：同步 `draft-exclave-support.md` 与 `draft-exclave-support.html` 为最新提交 `afa0ea08` 的实测计数（11 项，Packages 双配置各 167/167 全绿） | — |
