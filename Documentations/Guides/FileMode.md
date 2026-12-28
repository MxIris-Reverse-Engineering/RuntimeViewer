# 使用指南：文件模式

RuntimeViewer 可以不运行任何东西，直接从磁盘读一个 Mach-O 文件、一个 `.app` / `.framework` / `.kext` 包、一个文件夹、一份
dyld shared cache，或（在官方构建中）一份 Apple kernelcache 或 ExclaveCore 固件包，像看「My Mac」一样浏览它的 ObjC、Swift 与 C++ 接口。设计与取舍见提案
[文件模式](../Evolutions/0069-file-mode.md)、[文件模式打开文件夹](../Evolutions/0077-file-folders.md)、[KernelCache 支持](../Evolutions/0138-kernelcache-support.md)、[kernelcache 的插件分组](../Evolutions/0140-kernelcache-plugin-kext-groups.md)与[Exclave 支持](../Evolutions/0139-exclave-support.md)。

## 能打开什么、从哪打开

- **能打开**：薄或胖的 Mach-O 文件（胖文件按 arm64e、arm64、x86_64 的顺序取本机优先的切片）；`.app`、
  `.framework`、`.kext` 等包（主程序排第一）；文件夹，即不是包的目录，`.xcframework`、`.xcarchive` 与没有主程序的包也按文件夹
  打开；dyld shared cache 的主文件（选子缓存或符号文件也行，会换成主文件，子缓存自动带上）；官方构建还支持压缩（`IMG4` / `IM4P` / `LZFSE` / `complzss`）或未压缩的 `MH_FILESET` kernelcache（`com.apple.kernel` 置顶，然后是带插件的扩展，如 `IOUSBHostFamily.kext` 下是它自己的镜像与插件，其余按 kext bundle ID 平铺；文件没记扩展原路径时全部平铺），以及未加密的 ExclaveCore 固件包（`exclavecore_bundle.*.im4p` / `IMG4` / `IM4P` 或裸 `BUND`，侧栏按 `SYSTEM`（如 `kernel`）与 `APP`（`hib_server`、`pmm_exclave`、`roottask`、`sharedcache` 等）两层展示各隔室并按需懒加载）。
- **包和文件夹列出什么**：它和所有子目录里——包括其中的 App 与框架——的可执行文件、动态库、插件与内核扩展，按路径排序。不列
  `.o` 目标文件和 dSYM 里的调试符号文件（读不出类），也不列小于 4 KB 的文件和符号链接（框架的 `Versions/Current`
  因此不会重复）。隐藏目录照样进去，SwiftPM 的 `.build` 里就是产物。
- **从哪打开**：File › Open…、Open Recent、把文件或文件夹拖到 Dock 图标上，以及工具栏来源选择器弹出列表底部的
  Open File…。每次打开都开一个新窗口；同一个文件再开，新窗口和旧窗口用同一个引擎。Finder 里每个文件夹的「打开方式」
  都会列出 RuntimeViewer，但不会变成默认的打开方式。
- **窗口立刻出现**：文件在后台读，读完之前内容区显示转圈和「Reading “…”…」，侧栏是空的；一份 dyld cache
  要读一会儿，单个文件通常一闪而过（读得快就不显示）。读完文件才进 Open Recent。
- **包和文件夹只在用到时打开二进制**：打开时只读每个文件的开头，侧栏随即列出全部二进制；点开某一个、或后台索引用到
  它时才真正打开。所以文件夹再大也能打开，花的时间在遍历上：像 Xcode.app 这样十几万个文件的目录要几秒。
- **路径从打开的那一层开始**：侧栏和编辑区的 jump bar 里，文件那一组就代表打开的包或文件夹，往下列它里面的目录；
  单个二进制直接列在组下。上层目录（如 `/Volumes/…`）不显示：右键菜单的 Copy Path 拷界面上显示的这段路径，Copy Full Path 与 Show in Finder 用完整路径。侧栏的文件夹行与编辑栏路径栏的每一段也有这两项。
- 打不开时弹出原因：认不出的文件（不是 Mach-O 文件、包、dyld cache、kernelcache 或 ExclaveCore 固件包，包里没有主程序，胖文件里没有能读的切片，
  文件夹里一个可执行文件、动态库、插件或内核扩展都没有）在开窗口之前就报错；拖入未解密的 `AEA1` 加密镜像（如 IPSW 里的 `.dmg.aea`）会直接报错并提示先用 `ipsw fw aea` 解密后再打开；开源构建打开 ExclaveCore 固件包也会报错提示仅官方构建支持；后台读失败的（文件读不了、配对的 cache 打不开）
  在窗口上弹提示，点 OK 后窗口关掉。判断一个文件夹里有没有二进制，要遍历到第一个为止，一个很大、又一个二进制都没有的
  文件夹要走完才知道。

## 依赖从哪来：配对的 cache

文件链接的系统库不在文件里。读的时候要配一份 dyld cache，侧栏里文件一组、cache 一组：

- **macOS 与 Mac Catalyst 的文件**：自动配本机的 cache。
- **DriverKit 二进制（如 `.dext`）**：本机装有可读的 DriverKit dyld shared cache 时自动配本机的 DriverKit cache；否则回退到 Settings › Files 登记的 DriverKit cache。
- **独立内核扩展（`.kext` 包或 `MH_KEXT_BUNDLE`，官方 macOS 构建）**：本机存在可读的 Preboot kernelcache 时自动配本机 Kernel Cache，使跨 kext 基类（如 `IOService`）能直接跳转到 `com.apple.kernel`。
- **独立 ExclaveKit 二进制（如独立 ExclaveKit `.framework`）**：官方构建优先沿所在卷自动匹配同卷的 ExclaveKit dyld shared cache；找不到时，`macOSExclaveKit` 二进制在带 Exclaves 的 Mac（M5 / A18 Pro 及更新芯片）上若存在可读本机 ExclaveKit 共享缓存则自动配对本机 ExclaveKit Cache（**This Mac's ExclaveKit Cache**）；否则回退到 Settings › Files 登记的同平台 ExclaveKit cache。
- **别的平台的文件**：从 Settings › Files 登记的 cache 里挑——同平台的（模拟器的文件只配模拟器的
  cache），取版本不低于文件 SDK 版本的最旧一份，都更旧就取最新的；没有同平台的就只读文件本身。
- **文件夹**：按名字逐层找到的第一个二进制决定平台，再照上面几条挑。一个文件夹可能混着几个平台的二进制（比如
  `.xcframework`），所以它的 Dependency Cache 列出本机的 cache、本机 DriverKit cache（装有时）、本机 Kernel Cache（官方构建且可读时）、本机 ExclaveKit Cache（官方构建且带 Exclaves 的本机可读时）和所有登记的 cache，每份都带平台名。
- **换一份**：窗口在文件引擎上时，工具栏来源选择器弹出列表的底部多一项 Dependency Cache，选它进入下一层，
  列出可选的 cache（包括离线卷上自动配对出的同卷 ExclaveKit 缓存 **Sibling ExclaveKit Cache — …**，切到 None 后仍保留可选回）与 None，正在用的带勾。换了之后文件在新进程里重读，所有在这个引擎上的窗口跟着刷新。
- 打开的本来就是 dyld cache、kernelcache 或 ExclaveCore 固件包时没有配对这一说，Dependency Cache 不出现（ExclaveCore 隔室自包含，不链接 dyld 共享缓存）。
- **包和文件夹里的依赖**：一个二进制链接的框架先在它所在的 App 里找，再在不属于任何 App 的二进制里找，不会拿别的
  App 里同名的框架顶替；`@executable_path` 按它所在 App 的主程序展开，App 扩展（`.appex`）、XPC service 用它们自己的。

## 必须知道的行为

- **每个文件一个进程**：每个文件在一个只属于它的文件 service 进程里解析，一个文件崩了不影响别的窗口与
  「My Mac」。进程崩了会自动拉起新的、重读文件，窗口退回镜像列表。
- **停放**：最后一个窗口离开某个文件引擎 30 秒后，它的进程退出、内存还回去，引擎留在菜单里。再选它（或再打开
  那个文件）会重新拉起进程、重新解析，窗口立刻切过去并显示「Reading…」，大文件要等一会儿。
- **不跨重启**：退出 App 后文件引擎不保留，重新打开文件即可。
- **读过的二进制一直开着**：解析结果留在文件进程的内存里，关掉窗口等停放后才还回去。它们不占文件描述符，所以在一个
  窗口里读几千个二进制（比如把很大的文件夹整个批量导出）不会再因为描述符用完而打不开后面的，只是内存会一直涨。
- **不支持的功能**：注入（文件没有进程）、Load Frameworks…（工具栏按钮置灰）、交叉引用与「Keep Cross
  References Ready」（Find 与 Report 显示「此来源不支持」）。命令行 `runtime-viewer-cli` 第一版看不到文件引擎；
  MCP 按窗口工作，照常可用。
- **文件变了不会自动刷新**：改了磁盘上的文件，要关掉它的窗口等停放、或换一次 Dependency Cache，才会重读。
- **派生数据与解压缓存**：打开外部 dyld cache（含离线 ExclaveKit 共享缓存）或配对外部 cache 时，cache 镜像的 Find 语料会存进派生数据（目录名
  `File-<平台>-<版本>-<UUID>`，离线 ExclaveKit 缓存如 `File-iOSExclaveKit-<版本>-<UUID>`），下次打开同一份 cache 时直接读回，这些目录只由「删除派生数据」清掉；本机
  DriverKit cache 以及配对它的 `.dext` 共享按本机系统 build 归属的派生数据（`driverKit-<版本>-<build>-<UUID>`），本机 ExclaveKit cache 以及配对它的 ExclaveKit 二进制共享 `macOSExclaveKit-<版本>-<build>-<UUID>`，分别与 **My Mac (DriverKit)**、**My Mac (ExclaveKit)** 共用并在系统升级后自动清理。KernelCache（含 **My Mac (Kernel)**、打开的压缩/未压缩
  kernelcache 文件以及配对本机 Kernel Cache 的独立 `.kext`）与 ExclaveCore 固件包当前不写入 Find 派生数据；压缩 kernelcache 容器（`IMG4` / `IM4P` /
  `LZFSE` / `complzss`）解压后的只读 raw Mach-O 缓存在 `~/Library/Caches/<App Bundle ID>/KernelCache/`，ExclaveCore 固件包重建后的隔室 Mach-O 缓存在 `~/Library/Caches/<App Bundle ID>/ExclaveBundles/`（非 App 包时回退临时目录），同一份容器再次打开时直接复用映射。没有符号的 kernelcache（如 iOS 的）要用本机内核给虚函数命名，那份「类 + PAC 值 → 方法名」对照表首次用到时现场生成（约 5 秒，会先把本机内核缓存也解包到这个目录，约 130 MB），存在 `KernelCache/MethodNames/` 下，本机内核换了或后来装上匹配的 KDK 时重新生成；见提案[给内核 C++ 补上缺失的名字](../Evolutions/0144-kernel-cplusplus-names.md)。
