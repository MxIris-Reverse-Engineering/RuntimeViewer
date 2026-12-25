# 2026-12-25 内核 C++ 名字的自审

来由：提案 [`draft-kernel-cplusplus-names`](../Evolutions/draft-kernel-cplusplus-names.md) 实现完成后，对三个仓库 `feature/kernel-cplusplus-names` 的全部改动做三轮独立审查：RuntimeViewer 相对 `004067d5`，MachOKernelCache 相对 `59b486a`，MachOKitExtensions 相对 `c19cf4d`。每轮新开一个只读审查者，第 2 轮起先盲审全量 diff、交回后再复核上一轮。每条都按四问核实。除另外注明的以外，涉及的代码都由本分支引入，基线上没有，此前也没有针对它们的修复。

**约定**：ID 为 `KCN.<N>`，括号内是审查报告的编号 `R<轮>-<序号>`。修掉一条时在这里注明修复与回归测试名，条目不删。没有写明仓库的代码与测试都在 MachOKernelCache。

## 第一轮

结论 `issues`：0 条严重、6 条一般、4 条建议。第 2 轮复核：10 条全部「已修好」，`KCN.2` 里不改的那一半「拒绝成立」。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| KCN.1 (`R1-1`) | KDK 符号的缓存只按内核 UUID 命中，存的却是按某一份内核的段位置换算过的地址：同一进程先后读内核缓存与 KDK 里的同一个内核，后读的那份名字全部错位 | 一般 | 能：合成两份 UUID 相同、段位置不同的内核 | 已修：键改为 UUID 加各段地址。回归测试 `aKernelLaidOutTwiceGetsAddressesOfEachLayout` |
| KCN.2 (`R1-2`) | 本机内核缓存打不开时直接放弃，不改用 KDK 的内核；第一份 KDK 打不开也不试下一份；失败还会记到进程结束 | 一般 | 能：放一份损坏的内核缓存和一份损坏的 KDK | 前两点已修，回归测试 `anUnreadableKernelGivesWayToTheNextOne`。**第三点不改**：每个要命名的镜像都会问一次对照表，不记住失败，几百个镜像就会反复重试几百次；代价只是同一进程里不再重试，结果是没有名字，不会给错名字。需要重新判断的条件：出现一个长期运行、又会在中途装上 KDK 或恢复可写的进程 |
| KCN.3 (`R1-3`) | 没有符号、虚表也没有签名的内核照样去生成对照表，白等约 5 秒，一个名字也得不到 | 一般 | 能：合成没有签名的无符号内核 | 已修：先确认虚表有签名。回归测试 `aStrippedKernelWithoutSignedVirtualTablesNeverAsksForMethodNames` |
| KCN.4 (`R1-4`) | 几条行为只有真机测试覆盖，缺条件时测试直接返回、显示通过（与 `KC.7` 同类） | 一般 | 能：读测试 | 已修：补合成测试 `supplementalSymbolsBringNewClassesAndPureVirtualFunctions`，真机测试改用 `.enabled(if:)`，缺条件时显示跳过 |
| KCN.5 (`R1-5`) | RuntimeViewer：类头部的说明与析构函数改名的接线只有靠环境变量才跑的测试 | 一般 | 能：删掉接线，默认全套仍通过 | 已修：`CPlusPlusInferredNameTests` 的三条测试走真实的 `RuntimeCPlusPlusSection` |
| KCN.6 (`R1-6`) | 地址上只剩一个别的类的名字时照样采用，会给错名字 | 一般 | 能：合成；真实内核里没有找到样本 | 已修：留空。回归测试 `aLoneNameOfAnUnrelatedClassIsNotTaken` |
| KCN.7 (`R1-7`) | 换类名时只查 `S_`，嵌套类回指自己写作 `S0_`，换完编号错位 | 建议 | 能：合成 | 已修。回归测试 `anOverrideInANestedClassNamingItselfIsNotRespelled` |
| KCN.8 (`R1-8`) | RuntimeViewer：析构函数改显示当前类名对所有 C++ 类生效，手册没写 | 建议 | 能：读该页 | 已修 |
| KCN.9 (`R1-9`) | 提案对「卸掉 KDK 后要不要重新生成」前后矛盾 | 建议 | 能：读提案 | 已修：写明继续用旧表 |
| KCN.10 (`R1-10`) | MachOKitExtensions：`BaseFunction.className` 的注释与新行为不符 | 建议 | 能：读代码 | 已修 |

## 第二轮

第一部分（盲审）结论 `issues`：0 条严重、3 条一般、6 条建议；复核第 1 轮时另发现 1 条严重（`KCN.20`）。第 3 轮复核：`KCN.11`–`KCN.19` 全部「已修好」。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| KCN.11 (`R2-1`) | `KCN.6` 的修复收得过严：由没有虚表的中间类实现的方法，名字也被丢掉，本机对照表少了 80 个名字 | 一般 | 能：对比修复前后的两份对照表 | 已修。回归测试 `anOverrideKeptFromAClassWithoutATableStillNamesTheBase` |
| KCN.12 (`R2-2`) | `OSMetaClass::alloc()` 在对照表里没有名字，没有符号的内核里每个 `<类>::MetaClass` 都少一个名字 | 一般 | 能：查真实对照表的第 21 槽 | 已修：遍历全部 `MetaClass` 虚表。真实内核上还差一处，见 `KCN.25` |
| KCN.13 (`R2-3`) | 对照表的内容规则变了，格式版本没有跟着加一，旧表会被继续使用 | 一般 | 能：旧文件还在就读旧的 | 已修：每次改规则都加一 |
| KCN.14 (`R2-4`) | RuntimeViewer：新测试在共享登记处登记提供者，与 `CPlusPlusSectionTests` 并行时可能让它偶发失败 | 建议 | 推测：窗口很小，没有实际撞上 | 已修：移进那个串行的 suite |
| KCN.15 (`R2-5`) | 被截断的 KDK 文件会让进程崩溃，而不是跳过 | 建议 | 能：修复前新测试让测试进程以信号 5 退出 | 已修：先核对文件够不够长。回归测试 `aTruncatedDebugFileIsPassedOver` |
| KCN.16 (`R2-6`) | 28 个名字带编译器的局部后缀（`.7267` 之类），永远对不上哈希 | 建议 | 能：查真实对照表 | 已修。回归测试 `aCompilersSuffixIsLeftOut` |
| KCN.17 (`R2-7`) | 文档漏写首次生成对照表时要解包本机内核缓存，约占 130 MB | 建议 | 能：读文档 | 已修 |
| KCN.18 (`R2-8`) | README 的致谢没有写明借鉴了「PAC 值是方法名的哈希」 | 建议 | 能：读 README | 已修 |
| KCN.19 (`R2-9`) | Intel Mac 改用 KDK 内核的路径没有测试 | 建议 | 能：读测试 | 已修：`anIntelMacReadsADebugKitsKernel` |
| KCN.20 (`R2-10`、`R3-1`) | RuntimeViewer：`RuntimeViewerCore/Package.resolved` 被构建改写后误提交，钉住了私有包，还丢了 `machokitextensions`；没有私有仓库权限的人会解析失败 | 严重 | 能：对照 `next` 的锁文件 | **还没修**：合并前恢复成 `next` 的版本 |

## 第三轮

第一部分（盲审）结论 `issues`：0 条严重、3 条一般（其一即 `KCN.20`）、1 条建议。按规则不再开第 4 轮，下面几条的修复没有再经审查。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| KCN.21 (`R3-2`) | 提案里对照表的文件名还是旧版本号 | 一般 | 能：读提案 | 已修：不再写死版本号 |
| KCN.22 (`R3-3`) | 跳过截断的 KDK 内核、改用同一 KDK 里另一份，这一半没有测试 | 一般 | 能：改回去，现有测试照样通过 | 已修：`aTruncatedKernelGivesWayToAnotherOfTheSameKit` |
| KCN.23 (`R3-4`) | 向覆写借名时只取第一个，换名后对不上哈希也采用，可能给错名字 | 建议 | 能：合成；真实内核里 26,185 个名字有 159 个对不上哈希，抽查的几条都是由没有虚表的父类声明的方法 | 已修：先找换名后能对上哈希的，找不到再退回第一个。回归测试 `anOverrideThatSpellsTheDeclarationIsPreferred` |

## 审查之外发现

`KCN.24` 由实现时的合成测试发现，`KCN.25` 在核对实测数字时发现。

| ID | 发现 | 严重度 | 复现 | 处理 |
|---|---|---|---|---|
| KCN.24 | 子类经过没有虚表的父类时，继承来的槽位全部断了名字（MachOKitExtensions） | 一般 | 能：合成 | 已修：基类命名越过没有虚表的基类，测试在 `CPlusPlusVirtualFunctionNamingTests` |
| KCN.25 | `KCN.12` 修过之后，真实内核里 `OSMetaClass::alloc()` 仍没有名字：那里 `OSMetaClass` 自己就是普通的 IOKit 类，走的是另一条分支，合成测试没有造出这种情形 | 一般 | 能：iOS 内核缓存 45,766 个 `MetaClass` 槽位有缺 | 已修，全部有名字；没有再经审查。回归测试 `theMetaClassBaseTakesNamesFromAnyClassThatHasThem(isListedAsAClass:)` |
