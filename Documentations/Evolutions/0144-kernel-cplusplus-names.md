# 0144 - 给内核 C++ 补上缺失的名字（KDK 与 PAC 对照）

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-25
- **最后更新**: 2026-12-25
- **所属愿景**: 无
- **关联提案**: [0138](0138-kernelcache-support.md)（接入 kernelcache）、[0140](0140-kernelcache-plugin-kext-groups.md)（kernelcache 的插件分组）；MachOKitExtensions 仓库的 0009（kernelcache 与无 RTTI 的 C++ 类，本提案接续它的后续项「PAC diversity 辅助恢复」）与 0011（真机缓存的本地符号名，本提案沿用它在符号采集里的接入方式）
- **实现分支 / PR**: 三个仓库统一用 `feature/kernel-cplusplus-names`（已合入各自的集成分支；MachOKitExtensions 随 3.12.0 发布）
- **配套文档**: 用户手册 [Opening Files](../Wiki/Opening-Files.md)、[Runtime Sources](../Wiki/Runtime-Sources.md)、[Reading Interfaces](../Wiki/Reading-Interfaces.md) 与[文件模式指南](../Guides/FileMode.md)；自审记录见 [`KnownIssues`](../KnownIssues/2026-12-25-kernel-cplusplus-names-review-findings.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

浏览 Apple 内核缓存时，很多 C++ 虚函数只显示成 `/* unnamed */`。本提案补两类名字：

- 装了版本匹配的 KDK（Apple 的内核调试包）时，Mac 内核本体的 C++ 函数、变量和类补全；
- 打开没有任何符号的 iOS 内核缓存时，虚函数的名字从 0 补到约 98%。

两者都自动生效；没有 KDK、没有可用的 Mac 内核时，结果与现在相同。只影响官方构建。

## 动机

2026-12-25 用现有的 `MachOKernelCache` 代码实跑两份真实内核缓存：

| 内核缓存 | 镜像 | 还原的 IOKit 类 | 主虚表槽位 | 有名字的槽位 |
|---|---|---|---|---|
| 本机 macOS 27.2.1（26B131，t6031） | 355 | 3,826 | 705,489 | 698,731（99.0%） |
| iOS 27.3.1（24C101，iPhone17,1） | 305 | 3,284 | 386,401 | **0** |

- **iOS 内核没有任何符号**：305 个镜像、198,510 个函数，符号表全空。类名、父类、实例大小与虚表都能还原，但每个虚表的每一行都是 `virtual /* unnamed */;`，看得到结构、看不到内容。
- **Mac 内核本体也只剩一部分**：`com.apple.kernel` 的 23,020 个函数里只有 6,018 个（26%）有符号名；它的虚表里有 641 个不同的函数没有名字。kext 不缺，约 99.5% 的函数有名字。

## 前期调研

**现状代码怎么走的**

- 名字的唯一来源是镜像自己的符号表：`SymbolSweep`（MachOKitExtensions `Sources/Symbols/MachOSymbols/SymbolSweep.swift`）遍历 `machO.symbols`，再并入 `MachOFile.unmappedLocalSymbols`（真机 dyld cache 的 `.symbols` 文件）。`CPlusPlusSymbolIndexStore` 建在它上面。
- 虚表槽位的命名在 `CPlusPlusClassIndexStore`：先取实现地址上的符号，没有就沿主基类往上找同一槽位的名字（`VirtualFunctionNaming.baseFunction`）。所以只要「首次声明这个方法的类」有名字，全部子类都会跟着有。
- `KernelVirtualTableScanner.scanImage` 与 `IOKitClassIndexStore.ContainerContext` 直接遍历 `image.symbols` 找 `__ZTV*`、`___cxa_pure_virtual`，不经 `SymbolSweep`。
- RuntimeViewer 里内核缓存的名字只用在 C++ 分组：交叉引用与反汇编对 `.file`、`.kernelCache` 来源一律答「不支持」（`RuntimeEngine+CrossReferences.swift:175`），所以 C 函数的名字目前没有地方显示。
- 读文件的 `RuntimeViewerFileService` 没有沙盒（entitlements 为空），读得到 `/Library/Developer/KDKs`。

**KDK 能补多少**（本机装有 `KDK_27.2.1_26B131.kdk`，与当前系统同版本）

- `kernel.release.t6031.dSYM` 与内核缓存里 `com.apple.kernel` 的 `LC_UUID` 相同（`e54474b1…`）。
- 两边地址不同：内核进缓存时每个段各自挪动了位置（`__TEXT` 挪 `0x8000`，`__TEXT_EXEC` 挪 `0x49bc000`）。按同名段换算后，缓存自带的 6,834 个符号地址在 dSYM 里全部找得到，名字全部一致。
- 有名字的函数从 6,018 个涨到 22,707 个（98.6%）。新增 39,227 个名字，其中 C++ 3,339 个，含 107 个虚表符号；上面 641 个无名虚函数全部补齐。
- KDK 里不带 dSYM 的 `kernel.release.t6031` 自身只有 6,951 个符号，与缓存相同，没有用。
- kext：808 个二进制里有 336 个与缓存对得上 UUID，但 dSYM 只有 12 个对得上，而缓存里的 kext 本来就不缺名字。
- 用 MachOKit 打开 dSYM 并读完 46,179 个符号只要 4 毫秒。

**PAC 对照能补多少**

- arm64e 虚表的每个指针都带一个 16 位的 PAC 值（pointer authentication discriminator），它等于「首次声明这个方法的函数」的 mangled name 的 SipHash-2-4，再对 65,535 取余加 1。内核缓存的 chained fixup（格式 8）把它放在指针的第 32–47 位。
- 本机缓存 834,401 个虚表槽位里，674,546 个的 PAC 值直接等于实现函数自己名字的哈希，其余是覆写基类方法、按基类那个名字算的。
- 只看 PAC 值不够：7.3 万个名字落在 4.4 万个值上，2 万个值有重名。限定在同一个类里就几乎不冲突：27.2.1 与 15.5 共有的 321 个内核类里只有 42 处，其中 41 处是同一对方法碰巧撞值（`IORegistryEntry` 的一个保留槽位与 `IOService::activityTickle`），分属两个首次声明的类。只看各类新增的槽位，本机全部 27,557 个值里重复的只有 18 个。
- **准确率**：用 15.5 的 KDK 做对照表去猜 27.2.1 的内核，22,676 个槽位里 22,672 个与真名完全一致（99.98%）。剩下 4 个是新版才加的覆写，方法名对，只是类名写成了基类；本方案由首次声明的类命名，不会出现这种偏差。
- **覆盖率**：用本机内核缓存加 KDK 做对照表去配 iOS 27.3.1，iOS 的 3,284 个类里有 2,703 个 Mac 上也有。

  | 对照表来源 | 有名字的槽位 | 有名字的不同函数 |
  |---|---|---|
  | 只有本机内核缓存 | 95.2% | 38,955 / 48,730（79.9%） |
  | 再加 KDK | 96.1% | 42,318 / 48,730（86.8%） |

- 对照表只需要存「每个类新增的方法」：27,591 条，其中 24,133 条有名字，名字共 1.4 MB，覆盖率 96.6%。
- 生成对照表要扫一遍本机内核缓存的全部镜像，release 构建实测 4.8 秒。

**前人怎么做的**

- [`iometa`](https://github.com/Siguza/iometa)（MPL-2.0）用随仓库分发的「符号对照表」文本给虚函数命名，再用 PAC 值校验。我们只借鉴「PAC 值等于方法名哈希」这个事实，不用它的代码和对照表文件。
- 哈希算法是 LLVM 公开的 `getPointerAuthStableSipHash`；本组织的 swift-disassembler 已有一份独立实现（`Sources/CrossReferenceTestingSupport/PointerAuthenticationStableHash.swift`）。

**同名不同址的符号怎么登记**（KDK 里有多个 `__ZL…` 静态符号）

- `SymbolSweep` 里一个名字只占一行，每处地址都登记这一行，但按名字查到的地址是**最后登记**的那处，按地址查名字也以它为准。所以额外符号排在后面会把镜像自己的同名符号挤掉（`Documentations/Internal/SymbolIndex.md`「同名多处定义」）。

## 提议方案

**一、额外符号入口（MachOKitExtensions）**

符号采集除了读镜像自己的符号表，再问一遍已登记的「额外符号提供者」。提供者给出名字与该镜像地址空间里的地址，之后与镜像自带的符号走同一条路，C++ 索引、作用域树、虚表命名都不用另外处理。没有登记提供者时行为不变。镜像自己已有名字的地址不补；额外符号先于镜像自己的登记，同名时以镜像自己的地址为准。

虚表槽位另外允许提供者直接给出「声明名」：方法是纯虚函数、或函数没有自己的符号时用它。槽位取名的顺序是：实现地址上的符号、声明名、基类同一槽位的名字。经由声明名得来的名字标为「推断」。

往基类找名字时，越过没有虚表的基类：编译器会省掉没有人构造的抽象类的虚表（本机 26 个 IOKit 类、iOS 上 29 个），它的子类从更上面继承来的槽位原先因此全部无名。

**二、KDK 符号（MachOKernelCache）**

- 只处理 `com.apple.kernel` 与单独打开的内核文件。在 `/Library/Developer/KDKs` 下所有 KDK 的 `kernel.*.dSYM` 里找 `LC_UUID` 相同的那一个，与版本号无关，所以打开其他版本 Mac 的内核缓存也能用。
- 按同名段换算地址；大小为 0 或两边大小不同的段不换算。
- 换算后拿镜像自带的符号核对，一致的不到 99% 就整份弃用并记日志，宁可没有名字也不给错名字。
- 补来的 `__ZTV*` 同样参与虚表扫描，内核里不属于 IOKit 的 C++ 类会因此变多。

**三、方法名对照表（MachOKernelCache）**

- 内容是「类名 → 按槽位顺序排列的（PAC 值，mangled name）」，只收每个类比父类多出来的槽位。
- 首次需要时从本机的内核缓存现场生成（装了 KDK 就一并用上），写进内核缓存的解包目录，之后直接读。文件名带内核的 UUID 与格式版本，文件里记着有没有用上 KDK；系统升级或后来装上 KDK 时重新生成，生成时删掉旧的。
- 纯虚函数没有符号，名字取自任一子类的覆写（实现留在没有虚表的中间类里也算），优先取换名后能对上 PAC 值的那个，把类名换回声明它的类；换名后对不上 PAC 值、原名里又有回指自身的缩写（`S_`、`S0_`）时不换。
- 几个相同的函数被合并到一个地址时，地址上可能有几个名字，也可能只剩别的类的那个。取哈希等于 PAC 值的名字；没有就取属于本类的，再取属于基类的，都不是就留空。
- `OSMetaClass` 也作为一个类收进去，给每个 `<类>::MetaClass` 的虚表用。
- 不随 App 附带任何从 Apple 内核取出的名字。

**四、用对照表给没有符号的镜像命名**

- 只用于一个 C++ 符号都没有、且虚表指针带 PAC 值的镜像。
- 对每个类新增的槽位，按「类名 + PAC 值」查表；这个类查不到，再查它上面那些在本镜像里没有虚表的抽象父类（编译器会把抽象类的虚表优化掉，方法并进子类）。
- 同一个类里有几个槽位的 PAC 值相同时，两边数量一致才按顺序对应，否则留空。
- 继承与覆写的槽位由现有的基类命名规则得到名字。
- `<类>::MetaClass` 的虚表整张按 `OSMetaClass` 查：没有符号就找不到 `OSMetaClass` 自己的虚表，没有基类可借。

**五、界面文本（RuntimeViewerCore）**

- 用了推断名字的类，头部注释多一行说明；不逐行标注。`members` 命令给出的名字相同。
- 只有基类名字的析构函数，类名换成当前类：`IOSurfaceRoot` 里显示 `~IOSurfaceRoot()`，不显示 `~OSObject()`。

**没问就定的假设**

- KDK 找到就用，不加设置项，也不在界面上提示去下载；用户手册里写明装了有什么好处。
- 推断的名字只在类的头部说明一次。准确率足够高，逐行标注会让接口难读。

### 非目标

- **iOS 的普通函数**：PAC 值只有虚表指针才有，非虚函数没有任何线索。能补的约占 iOS 全部函数的五分之一。
- **iOS 上不属于 IOKit 的 C++ 类**：它们靠虚表符号才知道类名，符号没了就无从谈起。
- **显示内核的 C 函数**：KDK 带来的约 3.6 万个 C 名字目前没有界面可用，等内核来源支持反汇编与交叉引用时再接。
- **kext 的 KDK 符号**：缓存里的 kext 本来就有名字。
- **下载 KDK**：需要开发者账号，由用户自己装。
- **导入 iometa 的对照表文件**：版本停在旧系统，且许可证与本仓库不同。
- **iOS 12–15 的旧格式**：0009 已列为后续项，与名字无关。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| MachOKitExtensions · `Sources/Symbols/MachOSymbols/SupplementalSymbolProviderRegistry.swift` · `SupplementalSymbol`、`SupplementalSymbolProviding`、`SupplementalSymbolProviderRegistry` | 新增 | 额外符号的值类型、协议与登记处 | 让库外的包提供符号，形状与已有的 `CPlusPlusClassProviderRegistry` 一致 | 1 |
| MachOKitExtensions · `Sources/Symbols/MachOSymbols/SymbolSweep.swift` · `SymbolSweep` | 修改 | 读完 `unmappedLocalSymbols` 之后并入提供者给的符号 | 唯一的采集入口，改一处全部索引受益 | 1 |
| MachOKitExtensions · `Sources/Symbols/CPlusPlusSymbols/CPlusPlusClassProviderRegistry.swift` · `CPlusPlusSupplementalVirtualTable` | 修改 | 加 `declaredFunctionNames` | 纯虚函数与无符号函数没有地址可挂名字 | 1 |
| MachOKitExtensions · `CPlusPlusVirtualTable.swift` · `CPlusPlusVirtualFunction` | 修改 | 加 `declaredName`、`isNameInferred`，`name` 的取值顺序加一级 | 区分读到的名字与推断的名字 | 1 |
| MachOKitExtensions · `CPlusPlusClassIndexStore.swift`、`VirtualFunctionNaming.swift` | 修改 | 槽位描述带上声明名与是否推断，沿基类传递 | 子类继承到的名字也要知道是推断来的 | 1 |
| MachOKitExtensions · `Tests/` 下 `MachOSymbols`、`CPlusPlusSymbols` 的测试 | 修改 | 新增提供者与声明名的测试 | 锁住行为 | 1 |
| MachOKitExtensions · `Documentations/Internal/SymbolIndex.md` | 修改 | 写明额外符号从哪并入 | 维护者文档 | 1 |
| MachOKernelCache · `Sources/MachOKernelCache/DebugKit/KernelDebugKit.swift` · `KernelDebugKit` | 新增 | 列出已装的 KDK，按 UUID 找内核 dSYM | KDK 的定位与读取分开，便于测试 | 2 |
| MachOKernelCache · `DebugKit/KernelDebugSymbols.swift` · `KernelDebugSymbols` | 新增 | 按段换算地址、核对、去重 | 同上 | 2 |
| MachOKernelCache · `Integration/KernelSymbolProvider.swift` · `KernelSymbolProvider` | 新增 | 实现 `SupplementalSymbolProviding` | 接进额外符号入口 | 2 |
| MachOKernelCache · `Analysis/KernelVirtualTableScanner.swift`、`Analysis/IOKitClassIndexStore.swift` | 修改 | 直接遍历 `image.symbols` 的两处改为连同 KDK 符号一起看 | 否则 KDK 里的 107 个虚表符号用不上 | 2 |
| MachOKernelCache · `MethodNames/PointerAuthenticationDiscriminator.swift` | 新增 | mangled name → PAC 值 | 生成对照表时核对名字 | 3 |
| MachOKernelCache · `MethodNames/KernelMethodNameTable.swift` · `KernelMethodNameTable` | 新增 | 对照表的内容与查找 | 方案三、四 | 3 |
| MachOKernelCache · `MethodNames/KernelMethodNameTableBuilder.swift` · `KernelMethodNameTableBuilder` | 新增 | 从有符号的内核生成对照表 | 方案三 | 3 |
| MachOKernelCache · `MethodNames/KernelMethodNameTableStore.swift` | 新增 | 存盘、按键失效、清旧文件、同进程只生成一次 | 首次之后不再等 | 3 |
| MachOKernelCache · `Analysis/KernelMemoryReader.swift` | 修改 | 读出虚表指针的 PAC 值 | 生成与查找都要用 | 3 |
| MachOKernelCache · `MethodNames/IOKitClassIndexStore+MethodNames.swift` | 新增 | 公开的 `enableNameRecovery(cacheDirectory:)`；没有符号的镜像按对照表查出声明名 | 方案四 | 4 |
| MachOKernelCache · `Integration/CPlusPlusClassStoreBridge.swift`、`Analysis/IOKitClassIndexStore.swift` | 修改 | 把声明名填进 `declaredFunctionNames`；构造器多一个提供者登记处参数 | 方案四 | 4 |
| MachOKernelCache · `Tests/`（新增 `KernelDebugKitTests`、`KernelMethodNameTableTests`、`TestingSupport/SyntheticMachO.swift`、`TemporaryDebugKitDirectory.swift`） | 新增 / 修改 | 合成内核、KDK 与真实缓存的测试 | 锁住行为 | 2、3、4 |
| MachOKernelCache · `README.md` | 修改 | 写明两种补名字的能力，并致谢 iometa | 对外说明 | 4 |
| RuntimeViewer · `RuntimeViewerCore/Package.swift`、MachOKernelCache · `Package.swift` | 修改 | MachOKitExtensions 下限升到 3.12.0，第一个含步骤 1 的版本 | 用到新 API | 收尾 |
| RuntimeViewer · `Images/RuntimeKernelCache.swift` | 修改 | 登记时传入解包目录，打开补名字 | 库默认不启用，由使用方决定 | 5 |
| RuntimeViewer · `Sections/CPlusPlus/RuntimeCPlusPlusSection.swift`、`CPlusPlusInterfacePrinter.swift` | 修改 | 头部说明、析构函数的类名 | 方案五 | 5 |
| RuntimeViewer · `RuntimeViewerCoreTests/RuntimeKernelCacheCPlusPlusTests.swift` 与打印测试 | 修改 | 对应测试 | 锁住行为 | 5 |
| RuntimeViewer · 受跟踪的 6 份 `Package.resolved`、`AGENTS.md` 的 Dependency floors | 修改 | 新下限与理由；MachOKit 随 MachOKitExtensions 3.11.1 的要求升到 0.55.108 | 发版按锁文件解析 | 收尾 |
| RuntimeViewer · 用户手册三页与文件模式指南 | 修改 | KDK 与 iOS 内核的说明 | 用户可见变化 | 5 |

## 架构图

模块与新增类型：

```text
MachOKitExtensions (public package)
├── MachOSymbols
│   ├── ~ SymbolSweep                        merges supplemental symbols
│   └── + SupplementalSymbolProviderRegistry
│         + SupplementalSymbolProviding (protocol)
│         + SupplementalSymbol
└── CPlusPlusSymbols
    ├── ~ CPlusPlusSupplementalVirtualTable  + declaredFunctionNames
    ├── ~ CPlusPlusVirtualFunction           + declaredName, isNameInferred
    └── ~ CPlusPlusClassIndexStore           slot naming order

MachOKernelCache (private package, official builds)
├── + DebugKit/
│     + KernelDebugKit                       finds the dSYM by LC_UUID
│     + KernelDebugSymbols                   moves addresses segment by segment
├── + MethodNames/
│     + PointerAuthenticationDiscriminator   mangled name -> 16-bit value
│     + KernelMethodNameTable                class -> [(value, name)]
│     + KernelMethodNameTableBuilder         reads one out of a kernel with symbols
│     + KernelMethodNameTableStore           on disk, keyed by host kernel UUID
├── Analysis/
│   ├── ~ KernelMemoryReader                 reads a slot's discriminator
│   ├── ~ KernelVirtualTableScanner          sees the KDK's __ZTV symbols
│   └── ~ IOKitClassIndexStore               enableNameRecovery(cacheDirectory:)
└── Integration/
    ├── + KernelSymbolProvider               : SupplementalSymbolProviding
    └── ~ KernelCacheCPlusPlusClassProvider  fills declaredFunctionNames

RuntimeViewerCore
├── ~ RuntimeKernelCache                     turns name recovery on
└── ~ RuntimeCPlusPlusSection / CPlusPlusInterfacePrinter
```

一个槽位的名字从哪来：

```text
slot of class C
 │
 ├─ 1. symbol at the implementation's address
 │      ├── the image's own LC_SYMTAB
 │      └── + SupplementalSymbolProviderRegistry
 │             └── KernelSymbolProvider ── KernelDebugKit ── /Library/Developer/KDKs/*.kdk
 │
 ├─ 2. + declared name (inferred)
 │      └── KernelMethodNameTable[C, discriminator]
 │             └── built once from this Mac's kernelcache (+ KDK), then read from disk
 │
 └─ 3. the same slot of the primary base, walking up (unchanged)
```

## 界面原型图

无。只有接口文本里多一行注释、`/* unnamed */` 变成方法名，不改界面布局。

## 详细设计

**MachOKitExtensions：额外符号**

```swift
/// A symbol of an image that the image's own symbol table does not carry.
public struct SupplementalSymbol: Hashable, Sendable {
    /// The name as a symbol table spells it (`__ZN9IOService5startEPS_`).
    public let name: String
    /// The unslid address in the image's own address space.
    public let address: UInt64

    public init(name: String, address: UInt64)
}

/// Supplies names an image's own symbol table leaves out.
public protocol SupplementalSymbolProviding: Sendable {
    /// Stable unique identifier used to deduplicate registrations.
    var identifier: String { get }

    /// The symbols to add to `machO`'s own; empty when the provider knows
    /// nothing about it.
    func supplementalSymbols(for machO: MachOFile) -> [SupplementalSymbol]
}

public final class SupplementalSymbolProviderRegistry: Sendable {
    public static let shared: SupplementalSymbolProviderRegistry
    public init()
    /// Registers `provider` unless one with its identifier already is.
    /// Images swept before the registration keep the index they have.
    public func register(_ provider: any SupplementalSymbolProviding)
    /// Every provider's symbols for `machO`, in registration order.
    public func supplementalSymbols(for machO: MachOFile) -> [SupplementalSymbol]
}

extension CPlusPlusSymbolIndexStore {
    /// A store of its own, whose images also carry the symbols
    /// `supplementalSymbolProviders` have for them.
    public convenience init(supplementalSymbolProviders: SupplementalSymbolProviderRegistry)
}
```

- 形状照同仓库的 `CPlusPlusClassProviderRegistry`（协议、`identifier` 去重、`shared` 加可单独新建）。
- `SymbolSweep.init(sweeping:routing:languageRegistry:)` 加参数 `supplementalSymbolProviders: SupplementalSymbolProviderRegistry = .shared`，提供者的符号经 `collectCopiedSymbol` 入表，`isLocal` 记为 `true`。

**MachOKitExtensions：声明名**

```swift
extension CPlusPlusSupplementalVirtualTable {
    /// Mangled names of the functions slots declare, by slot position, for
    /// slots whose implementation no symbol names. A name found this way is
    /// inferred: the image itself does not spell it.
    public let declaredFunctionNames: [Int: String]   // init parameter, default [:]
}

extension CPlusPlusVirtualFunction {
    /// The function the slot declares, as a class provider inferred it.
    public let declaredName: CPlusPlusSymbolName?

    /// Whether ``name`` was inferred, here or in the base it comes from.
    public let isNameInferred: Bool

    /// ``symbolName``, else ``declaredName``, else the name of ``baseFunction``.
    public var name: CPlusPlusSymbolName?
}
```

`VirtualFunctionNaming.Slot` 同样加 `isNameInferred`，`BaseFunction` 找到名字时一并带回。

**MachOKernelCache：登记入口**

```swift
extension IOKitClassIndexStore {
    /// Names what kernel images leave unnamed, from here on: a kernel's
    /// symbols from the installed Kernel Debug Kit with its UUID, and the
    /// virtual functions of a kernelcache without symbols from this Mac's own.
    ///
    /// Call it before the first image is read. `cacheDirectory` keeps the
    /// method names read from this Mac's kernelcache between launches.
    public static func enableNameRecovery(cacheDirectory: URL)
}
```

不调用时库的行为与现在一样，其余类型都是 internal。

**MachOKernelCache：地址换算**

```swift
struct KernelDebugSymbols {
    /// `nil` when fewer than 99% of the kernel's own symbols sit where the
    /// moved debug symbols say they do.
    init?(debugFile: MachOFile, kernel: MachOFile)
    let symbols: [SupplementalSymbol]
}
```

- 段表：对 dSYM 的每个段，取内核里同名、同大小且大小不为 0 的段；符号地址落在 dSYM 段内时，加上两段起点之差。实测 `__LINKINFO` 两边大小不同、`__PRELINK_*` 大小为 0，都不换算。
- 镜像没有自带符号时跳过核对，只认 UUID。

**MachOKernelCache：对照表**

```swift
struct KernelMethodNameTable: Codable, Hashable, Sendable {
    struct Method: Codable, Hashable, Sendable {
        let discriminator: PointerAuthenticationDiscriminator
        /// `nil` for a function the source kernel does not name either, kept
        /// so that repeated discriminators still line up.
        let mangledName: String?
    }
    let introducedMethodsByClassName: [String: [Method]]

    /// The names of the slots a class adds to its nearest base with a table.
    /// `classNames` is the class, then its bases without a table of their own.
    func names(forSlotsWithDiscriminators discriminators: [PointerAuthenticationDiscriminator?], of classNames: [String]) -> [String?]
}
```

- 名字一趟扫过全部镜像的符号表取得，不给每个镜像建 C++ 符号索引，否则要慢很多倍。
- 生成用一个独立的 `IOKitClassIndexStore`，完成后释放，不把本机全部内核镜像的分析结果留在内存里。
- 存为二进制 plist：`<cacheDirectory>/MethodNames/<kernel UUID>-v<格式版本>.plist`，原子写入；读不出来就当没有，重新生成。
- 同一进程由 `Mutex` 保证只生成一次。File Service 每个文件一个进程，几个进程同时首次生成时各写各的，后写的覆盖先写的，内容相同。
- 本机没有可读的内核缓存、或它是 x86_64（Intel Mac，没有 PAC 值）时，改从已装 KDK 里最新的一份 release 内核生成；也没有就不命名。

**RuntimeViewerCore：文本**

```text
// com.apple.iokit.IOSurface · metaclass 0xFFFFFFF00A1C2D38 · size 0x4A0 · vtable 0xFFFFFFF008341218
// Recovered from IOKit OSMetaClass metadata.
// Method names are inferred: the image has no symbols, and they were matched against a macOS kernel.
class IOSurfaceRoot : public IOService {
    // Virtual functions (primary vtable)
    virtual ~IOSurfaceRoot();  // slots 0–1  0xFFFFFFF0092A1100, 0xFFFFFFF0092A1104  overrides OSObject
```

大小与虚表地址取自 iOS 27.3.1，其余地址为示意。第三行只在该类有推断名字时出现。

## 影响

### 用户可见变化

- 打开 iOS 内核缓存，C++ 接口里的虚函数大多有了名字和参数，类头部多一行说明。CLI 与导出的文本相同。
- 装了匹配的 KDK 时，**My Mac (Kernel)** 的 `com.apple.kernel` 多出 C++ 函数、变量和不属于 IOKit 的类。
- 自己没有符号的析构函数，在子类里显示子类自己的名字。这一条对所有 C++ 类生效，不限于内核。
- 首次打开 iOS 内核缓存时，C++ 列表要多等几秒生成对照表，之后不再有。

### 可发现性

自动生效，没有开关。用户手册写明：装哪个版本的 KDK、放在哪、能多看到什么。

### 数据与配置兼容

解包目录 `~/Library/Caches/<App Bundle ID>/KernelCache/` 下新增 `MethodNames/`，约 2 MB。从没看过 My Mac (Kernel) 的机器，首次打开 iOS 内核缓存时还会解包本机内核缓存，约 130 MB，之后两边共用。删掉只会重新生成。Settings 的「删除派生数据」不涉及它，与解包后的内核缓存相同。

### 发布

不需要新权限。`ArchiveScript.sh --verify-kernel-cache` 数的符号会变多，判定不变。RuntimeViewer 要用 MachOKitExtensions 3.12.0 以上。

## 落地步骤

1. **额外符号入口与声明名**（MachOKitExtensions）—— 改动地图步骤 1 的各行
   - 依赖：无
   - 行为：
     - 没有登记提供者时，索引结果与现在逐项相同
     - 提供者给的符号能按名字、按地址、按作用域查到
     - 镜像已有名字的地址保留自己的名字，同名的额外符号不挤掉镜像自己的
     - 没有符号的槽位用声明名，并标为推断
     - 子类继承或覆写的槽位沿用基类的声明名，同样标为推断
     - 实现地址有符号时不用声明名
     - 基类没有虚表时，从更上面的基类取名
   - 验收：`swift test --filter 'MachOSymbolsTests|CPlusPlusSymbolsTests'` → 退出码 0；实跑本机内核缓存，槽位命名数仍为 698,731
   - 证据：`swift test --filter "MachOSymbolsTests|CPlusPlusSymbolsTests"` 退出码 0（112 + 69 项）；实跑本机内核缓存不登记提供者：`slots 705489 named 698731`
2. **KDK 符号**（MachOKernelCache）—— 改动地图步骤 2 的各行
   - 依赖：步骤 1
   - 行为：
     - 按 UUID 找到 dSYM，文件夹名里的版本号不参与
     - 段被挪动后符号仍落在正确的函数上
     - 大小不同或为 0 的段不换算
     - 与镜像自带的符号对不上时整份弃用
     - 没有装 KDK 时结果与现在相同
     - KDK 里的虚表符号能带出新的 C++ 类
   - 验收：对本机内核缓存加 27.2.1 的 KDK 跑普查测试 → `com.apple.kernel` 有名字的函数不少于 22,700 个，除纯虚与已删除的函数外没有无名槽位
   - 证据：普查测试 `theInstalledDebugKitNamesTheHostKernel` 通过：`23022 functions, named 6018 -> 22709; classes 309 -> 321; unnamed slots 655 -> 0`
3. **方法名对照表**（MachOKernelCache）—— 改动地图步骤 3 的各行
   - 依赖：步骤 2
   - 行为：
     - 算出的 PAC 值与 LLVM 的已知结果一致
     - 每个类只收比父类多出来的槽位
     - 同一个类里 PAC 值重复且两边数量相同时按顺序对应，数量不同时留空
     - 存盘后再次打开直接读，不重新扫描
     - 内核 UUID 或格式版本变了、后来装上匹配的 KDK，就重新生成，并删掉旧文件；卸掉 KDK 后继续用旧表
     - 本机内核缓存读不了时，改用 KDK 的内核；最新的一份也读不了就试下一份
     - 文件损坏时重新生成，不报错
   - 验收：用 15.5 KDK 的内核生成对照表去猜 27.2.1 的内核 → 与真名一致的不低于 99.9%；首次生成不超过 10 秒，再次读取不超过 0.5 秒（release 构建）
   - 证据：`namesFromAnOlderKernelMatchTheNewerOnesOwn` 通过：`1217, 0 differ`（只比各类新增的槽位）；release 构建首次多 5.4 秒，再次多 0.1 秒
4. **给没有符号的内核命名**（MachOKernelCache）—— 改动地图步骤 4 的各行
   - 依赖：步骤 3
   - 行为：
     - 有符号的镜像、虚表没有签名的镜像都不查对照表，也不去生成它
     - 抽象父类的虚表被优化掉时，它的方法在子类里仍有名字
     - Mac 上没有的类，新增的方法留空，继承来的方法有名字
     - 没有调用登记入口时结果与现在相同
   - 验收：实跑 iOS 27.3.1（24C101，iPhone17,1）的内核缓存 → 有名字的槽位不低于 95%；抽查 `IOWorkLoop`、`IOUserClient`、`AGXAcceleratorG17P` 的方法名
   - 证据：实跑 iOS 27.3.1：`slots 386401 named 381000 (98.6%)`，`<类>::MetaClass` 的槽位 `45766 named 45766`；`IOWorkLoop`、`IOUserClient` 新增的方法名与 Mac 上一致；`AGXAcceleratorG17P` 继承的 475 个有名字，自己新增的 7 个 Mac 上没有，留空
5. **接进 RuntimeViewer**（RuntimeViewer）—— 改动地图步骤 5 的各行
   - 依赖：步骤 4；MachOKitExtensions 新版本已发布，或用 `RuntimeViewer-Local.xcworkspace` 验证
   - 行为：
     - 有推断名字的类头部有一行说明，没有的不出现
     - 析构函数显示当前类的名字
     - 开源构建照常编译，不含任何相关入口
   - 验收：`runtime-viewer-cli interface IOSurfaceRoot --source kernel --image com.apple.iokit.IOSurface` → 除 `= 0` 与 `= delete` 外没有 `/* unnamed */`；RuntimeViewerCore 两种配置（带与不带 trait）的测试退出码均为 0
   - 证据：验收里的命令退出码 0，387 行，除 `= 0` 与 `= delete` 外的 `/* unnamed */` 为 0 处；RuntimeViewerCore 官方配置全套 1,555 项、开源配置相关 242 项，退出码均为 0；其中 `hostKernelCacheCrossKextNavigationAndInspection` 查本机 `IOSurfaceRoot` 没有非纯虚的无名槽位，`strippedKernelCachePrintsInferredMethodNames` 查 iOS 的 `IOSurfaceRoot` 印出 `virtual ~IOSurfaceRoot()`、没有 `/* unnamed */`

C1. **检查点：在 App 里看两份内核** —— 依赖：步骤 5
   - 验收：要你看：用本机编的 App 打开 iOS 内核缓存，点 `com.apple.iokit.IOSurface` 的 `IOSurfaceRoot` → 虚函数有名字，头部有说明；切到 My Mac (Kernel)，`com.apple.kernel` 的类比现在多
   - 证据：用户用 `RuntimeViewer-Local.xcworkspace` 编译运行了合并后的 App，没有提出问题并批准收尾。引擎一侧由步骤 5 的两条测试覆盖

## 实测结果

| 内核缓存 | 量什么 | 之前 | 之后 |
|---|---|---|---|
| iOS 27.3.1（24C101，iPhone17,1） | 有名字的主虚表槽位（共 386,401） | 0 | 381,000（98.6%） |
| 同上 | 有名字的虚函数（共 48,730） | 0 | 45,281（92.9%） |
| 同上 | `<类>::MetaClass` 有名字的槽位（共 45,766） | 0 | 45,766 |
| macOS 27.2.1 内核本体（装有同版本 KDK） | 有名字的函数（共 23,022） | 6,018 | 22,709（98.6%） |
| 同上 | 无名的虚表槽位（不计纯虚与已删除） | 655 | 0 |
| 同上 | C++ 类 | 309 | 321 |

- **名字的可靠程度**：对照表里 26,185 个名字，26,026 个（99.4%）的哈希与 PAC 值一致；其余 159 个没有这层验证；抽查的几条是由没有虚表的抽象父类声明、由本类实现的方法，类名写的是实现它的类。
- **耗时**（release 构建）：首次打开 iOS 内核缓存多 5.4 秒，之后多 0.1 秒。
- **内存**：首次生成对照表时峰值 286 MB，之后打开峰值 110 MB；不补名字时是 98 MB。
- **测试**（用已发布的 MachOKitExtensions 3.12.0）：MachOKernelCache 全套 65 项，RuntimeViewerCore 官方配置全套 1,555 项、开源配置相关 242 项，命令行工具官方配置全套 181 项，都通过。RuntimeViewerCore 有 2 个 known issue，`next` 上就有。官方配置用的是 swift-disassembler `a6704c31`。
- **命令行工具**：步骤 5 验收里的那条命令实跑通过，`IOSurfaceRoot` 没有漏名的方法。
- **App**：合并后的代码由用户用 Local 工作区编译运行过。

## 后续项

- **内核的 C 函数名**：等内核来源支持反汇编与交叉引用时，直接用本提案的额外符号入口，不用再改 KDK 部分。
- **按虚函数调用反推名字**：调用虚函数的指令里也带 PAC 值，能反推调用的是哪个方法，要等内核来源支持反汇编。
- **iOS 上的纯虚函数**：没有符号就认不出 `__cxa_pure_virtual`，纯虚槽位照普通函数打印。可以从对照表来源里同一槽位是不是纯虚反推。
- **iPhone 专有类的新增方法**：Mac 上没有这些类，对照表里没有名字；能不能从日志字符串里推出来，另行调研。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-25 | Created as Draft | 起因：对比 iometa 后发现没有符号的内核还补不了虚函数名，并要求评估从 KDK 取符号是否可行。 |
| 2026-12-25 | KDK 与 iOS 两部分一起做 | 用户选定：两者共用同一个额外符号入口。 |
| 2026-12-25 | 对照表现场生成，不随 App 附带 | 用户选定：不分发从 Apple 内核取出的名字，也能跟着系统更新；代价是首次多等几秒，Intel Mac 没装 KDK 时用不上。 |
| 2026-12-25 | 可选工序：用了带验收，没用独立方案对比 | 用户选定。技术未知在调研时已实测，没有另做小实验。 |
| 2026-12-25 | 名字挂在「首次声明的类」上，不逐槽位猜 | 子类由现有的基类命名规则得到名字，避免把基类名错写到新版才有的覆写上，对照表也从 70 万条降到 2.8 万条。 |
| 2026-12-25 | 否了「全局按 PAC 值查名字」 | 2 万个值有重名，不限定类会给错名字。 |
| 2026-12-25 | Accepted | 用户批准，开始实现。五步前后相连，在同一个会话里依次做，不另派 agent 写。 |
| 2026-12-25 | 额外符号先登记、已有名字的地址不补 | 一个名字以最后登记的地址为准，KDK 的同名静态符号会挤掉镜像自己的。 |
| 2026-12-25 | 基类命名越过没有虚表的基类 | 合成测试发现抽象父类的虚表被省掉时，子类继承来的槽位全部断了名字；修在 MachOKitExtensions，Mac 内核同样受益。 |
| 2026-12-25 | 纯虚函数借用覆写的名字 | 首次声明处没有符号；子类同一槽位、同一 PAC 值，必是同一个方法。 |
| 2026-12-25 | 地址上只剩别的类的名字时留空 | 相同的函数会被合并到一个地址；宁可没有名字，也不给错名字。 |
| 2026-12-25 | `OSMetaClass` 的纯虚方法从各个 `MetaClass` 借名 | 现在的内核里 `OSMetaClass` 自己有 `gMetaClass`，是普通的 IOKit 类；而各个 `MetaClass` 没有，按父类关系找不到它们。 |
| 2026-12-25 | 跳过不完整的 KDK 文件 | MachOKit 读到超出文件末尾的加载命令或符号表会直接崩溃，一个没装完的 KDK 会让每次打开内核都失败。 |
| 2026-12-25 | 依赖下限留到收尾时改 | MachOKitExtensions 还没发版，提前改会让依赖解析失败。 |
| 2026-12-25 | 对照表读取失败后，同一进程里不重试 | 每个镜像都会问一次对照表，不记住失败会反复重试几百次；裁决见 `KCN.2`。 |
| 2026-12-25 | 实现完成，待用户看过后收尾 | 剩检查点 C1 要在 App 里看，以及 MachOKitExtensions 发版后抬依赖下限。 |
| 2026-12-25 | MachOKitExtensions 发 3.12.0 | 用户批准。只新增接口，按语义化版本升中间一位；MachOKernelCache 与 RuntimeViewerCore 的下限都抬到它。 |
| 2026-12-25 | swift-disassembler 等不相关的依赖不跟着升 | 它的 `main` 比钉住的版本多一千多个提交，与本提案无关，要单独验证。`next` 的交叉引用代码在本提案合入前就已经要用它的新版，官方的 Debug 与 Distribution 工作区要等它升上去才编得过。 |
| 2026-12-25 | Implemented | 用户批准收尾，落地为 0144。不另写使用指南或实现说明：用法在用户手册，取名规则在 MachOKitExtensions 的 `SymbolIndex.md`、`CPlusPlusClasses.md` 与代码的文档注释里。没有要登记的术语。后续项登记进提案索引的「暂缓的后续项」。 |
