# 2026-12-22 kernelcache 的插件扩展收进上级扩展的自审

来由：提案 [`kernelcache-plugin-kext-groups`](../Evolutions/draft-kernelcache-plugin-kext-groups.md) 实现完成后，对 `feature/kernelcache-plugin-kext-groups` 相对 `next`（`ee7d7324`）的全部改动，以及 MachOKernelCache 的 `feature/entry-bundle-path` 相对 `c220845` 的全部改动做独立审查：每轮新开一个只读审查者，第 2 轮起先盲审全量 diff、交回后再复核上一轮。每条都按四问核实。涉及的代码都由本分支引入，`next` 基线上没有，此前也没有针对它们的修复。

**约定**：ID 为 `KPG.<N>`，括号内是审查报告的编号 `R<轮>-<序号>`。修掉一条时在这里注明修复与回归测试名，条目不删。

## 第一轮

结论 `issues`：0 条严重、2 条一般、3 条建议。第 2 轮复核：5 条全部「已修好」。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| KPG.1 (`R1-1`) | MachOKernelCache 的 `KernelCachePrelinkInformation` 先取 `Section64.size` 再查边界，而这个访问器遇到超过 `Int.max` 的值会 trap：损坏的 kernelcache 让读文件的进程崩溃，不是退回平铺 | 一般 | 能：合成 kernelcache 的 `__info` 段大小写成 `Int.max + 1`，进程以「Not enough bits to represent the passed value」终止 | 已修（MachOKernelCache `59b486a`）：改用 MachOKit 的 `SectionProtocol.data(in:)`，它按无符号数查段与文件的边界。回归测试 `PrelinkInformationTests.truncatedSection` 加三个超大值（修前崩溃，修后通过） |
| KPG.2 (`R1-2`) | 提案步骤 1 的证据写 29 条测试，提交的只有 28 条 | 一般 | 能：多出的一条是没提交的临时计时测试 | 已修：证据改成 28 条，并写明耗时由临时测试量得 |
| KPG.3 (`R1-3`) | 上级扩展的文件名与某个平铺镜像的 bundle ID 相同时，那个镜像从树里消失，组的完整路径也被改写 | 建议 | 能：包名 `com.example.driver.kext` 带插件，另有镜像的 bundle ID 也是它。本机 kernelcache 没有这种重名 | 已修：与镜像同名的上级不成组。回归测试 `RuntimeKernelCacheImageTreeTests.hostNamedLikeAnImage`（修前红，修后绿） |
| KPG.4 (`R1-4`) | 批量导出按 Full Path 搜上级扩展的名字，搜不到组里的镜像：候选字符串是 bundle ID，不含上级 | 建议 | 能：匹配目标选 Full Path，输入 `IOUSBHostFamily.kext`，结果为空 | 已修：以标识符命名的镜像按它在列表里的位置匹配。回归测试 `BatchExportingImageTreeTests.fullPathOfAnImageNamedByBundleIdentifier`（修前红，修后绿） |
| KPG.5 (`R1-5`) | `KC.14` 指向的函数与回归测试已被移走，记录没有同步 | 建议 | 能：按名字搜不到 | 已修：在 `KC.14` 注明新位置 |

## 第二轮

第一部分（盲审）结论 `issues`：0 条严重、2 条一般、2 条建议。第 3 轮复核：4 条全部「已修好」。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| KPG.6 (`R2-1`) | 压缩容器里装的是单个内核（`MH_EXECUTE`）时，唯一的镜像以解压后文件的绝对路径为标识符，整条路径成了侧栏里的行名、Copy Name 的内容与批量导出的目录名 | 一般 | 能：用以 `/` 开头的标识符建树，行名是整条路径。`next` 上按目录拆成多层，叶子是文件名 | 已修：行名取最后一段，完整路径不变。回归测试 `RuntimeKernelCacheImageTreeTests.imageNamedByPath`（修前红，修后绿） |
| KPG.7 (`R2-2`) | 批量导出 Full Path 的匹配规则变了，用户手册 `Exporting-Interfaces.md` 没有同批更新 | 一般 | 能：读该页 | 已修：补上 kernelcache 的说明 |
| KPG.8 (`R2-3`) | 修 `KPG.4` 时把候选字符串换成列表里的位置，以 bundle ID 开头锚定的正则（`^com\.apple\.driver\.usb`）不再命中组里的镜像 | 建议 | 能：Regular Expression 加 Full Path 搜它，结果为空；`next` 上能命中 | 已修：标识符与位置任一命中即算。回归断言在 `BatchExportingImageTreeTests.fullPathOfAnImageNamedByBundleIdentifier`（修前红，修后绿） |
| KPG.9 (`R2-4`) | 提案写的比较方法名与实现不一致 | 建议 | 能：按提案的名字搜不到 | 已修：提案改用现名 |

## 第三轮

第一部分（盲审）结论 `clean`：0 条严重、0 条一般、2 条建议。按规则不再开第 4 轮。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| KPG.10 (`R3-1`) | 提案写组行右键只有 Copy Path 与 Copy Full Path，实际还有侧栏给每一行都加的 Add Item to Bookmark | 建议 | 能：读 `SidebarRootDirectoryViewController.contextMenuItems(for:clickedRow:)` | 已修：改提案措辞，代码行为不变 |
| KPG.11 (`R3-2`) | 两个不成组的镜像都以含 `/` 的路径为标识符、末段又相同时，树里只剩一行 | 建议 | 构造不出真实输入：fileset 的条目以 bundle ID 命名，不含 `/`；只有单个内核以路径命名，那时只有一个镜像 | 不修：疑似误报。出现标识符含 `/` 的真实 kernelcache 时重新判断 |
