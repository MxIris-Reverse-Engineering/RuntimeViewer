# 2026-12-06 换了 SourceEditor 的 pin，构建照样成功，App 一启动就找不到符号

**调查日期：** 2026-12-06
**修复落地：** 直接提交到 `next`：bridge 的 Copy SourceEditor Frameworks to Products 阶段挪到编译之前（原生工程与 Tuist 描述）
**Severity：** Major —— 只影响移动 pin 之后的那次增量构建，但它不报错，问题推迟到启动时才出现，看着像框架本身坏了
**触发场景：** macOS 的 pin 从 `27.2.0-alpha.2` 移到 `27.2.1`，在 Xcode 里用 `RuntimeViewer-Local.xcworkspace` 增量构建并运行

---

## 一览

| 字段 | 内容 |
|---|---|
| **现象** | 构建成功，启动即退出：`Symbol not found: _$s18SourceModelSupport0aB16NodeTypeAdjusterP06adjustdE03forySo08SMSourceB4ItemC_tFTq`，引用方是产物目录里的 `RuntimeViewerSourceEditorBridge`，提供方是同目录的 `SourceModelSupport.framework` |
| **影响范围** | 任何在用过的 DerivedData 里移动 pin 后的第一次构建；新版本改了 bridge 用到的接口时才会表现出来 |
| **根因** | bridge 的拷贝阶段排在编译之后，而产物目录在框架搜索路径里排在下载目录前面，所以编译与链接用的是上一次构建留在产物目录里的旧版框架，之后才把新版放进去 |
| **Status** | **Fixed** |

---

## 现场

缺的符号是协议要求 `SourceModelNodeTypeAdjuster.adjustNodeType(for:)` 旧签名（无返回值）的方法描述符。27.2.0 把它改成返回 `Bool`，所以按 27.2.1 编译的 bridge 根本不该引用它；而且 bridge 在 27.2.1 下编译会报 `type 'SemanticNodeTypeAdjuster' does not conform to protocol 'SourceModelNodeTypeAdjuster'`，这次构建却成功了。

- 用户那次构建的 bridge 二进制 14:15 生成，下载目录里的 27.2.1 在 14:01 就已到位；二进制里引用的仍是旧签名，以及 27.2.0 已删掉的 `TextFindableDisplayable` 的两个符号。
- bridge 的构建阶段顺序是 Fetch SourceEditor Frameworks → 编译 → 链接 → 资源 → Copy SourceEditor Frameworks to Products。编译命令的框架搜索路径是 `-F <产物目录> -F RuntimeViewerPrecompiledLibraries/SourceEditor/Frameworks`，产物目录在前。
- `FetchSourceEditorScript.sh` 用 `ditto -x -k` 解压，保留了发布包里的文件时间：27.2.1 是 12 月 3 日，alpha.2 是 11 月 12 日，都早于用户上一次构建。起初怀疑是它让增量构建不重编，下面的对照否定了这一点。

## 复现

在一个从 `next` 检出的临时 worktree 里，用一个只含 `RuntimeViewerSourceEditorBridgeTests` 的 scheme 做 `build-for-testing`，代码保持 alpha.2 时的写法（`adjustNodeType(for:)` 无返回值）。每组先清掉产物目录里的框架副本、用 alpha.2 编一次（都成功），再把 pin 换成 27.2.1、下载、接着构建：

| 拷贝阶段 | 下载时把文件时间改成当前 | 换 pin 后第一次构建 | 第二次构建 |
|---|---|---|---|
| 编译之后（原样） | 是 | **成功**：bridge 重编了，但对着产物目录里的 alpha.2 编，仍引用旧签名 | 报协议不符 |
| 编译之前 | 是 | 报协议不符 | — |
| 编译之前 | 否 | 报协议不符 | — |

第一行就是用户遇到的情形：构建成功后拷贝阶段才把 27.2.1 放进产物目录，运行时 bridge 拿着旧签名去找新框架。后两行说明只要拷贝在编译之前，第一次构建就会对着新版编译，文件时间早不早都一样。

再对照一次测试 target：拷贝阶段在编译之前，alpha.2 下编好 bridge 与测试，换成 27.2.1 并只换上适配后的 bridge 源码、测试源码不动，改不改文件时间，测试 target 都重编了，构建成功、测试 bundle 链接通过。

调查中还见过一次测试 target 没重编、链接时缺 `TextFindableDisplayable` 的符号，那次用的是原来的阶段顺序，前后还改动过工程文件，原因没有查清；挪动阶段之后没有再出现。

## 修复

- bridge 的 Copy SourceEditor Frameworks to Products 挪到 Fetch 之后、编译之前：原生工程 `RuntimeViewerUsingAppKit.xcodeproj` 里移动构建阶段，Tuist 描述 `RuntimeViewerUsingAppKit/Project.swift` 里由 `.post` 改为 `.pre`、排在 Fetch 之后。产物目录里的副本从此在编译前就是当前 pin 的版本。
- `EmbedSourceEditorFrameworks.sh` 的注释、`Configurations/RuntimeViewerSourceEditorBridge/Shared.xcconfig` 里 x86_64 那段注释、`RuntimeViewerPrecompiledLibraries/SourceEditor/AGENTS.md` 的两处说明跟着改：拷贝阶段在编译前，x86_64 编译从第一次构建起就看得到这些框架。
- 修复之前在用过的 DerivedData 里换过 pin 的，要 Clean Build Folder 一次。

## 验证

同一个临时 worktree，换上修复后的工程与拷贝脚本，清掉 bridge 与测试 target 的中间产物和产物目录里的副本：

1. alpha.2 + 旧写法：构建成功。
2. 换成 27.2.1、下载：第一次构建就报 `type 'SemanticNodeTypeAdjuster' does not conform to protocol 'SourceModelNodeTypeAdjuster'`。
3. 换上适配 27.2.1 的 bridge 与测试：构建成功，测试 bundle 链接通过，`SemanticRetypingTests` 与 `FindInterfaceTests` 的 8 条通过。

`./TuistScript.sh check` 通过。仓库里没有构建脚本的测试 target，这些核对没有留成自动测试。
