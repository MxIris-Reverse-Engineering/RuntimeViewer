# 2026-12-09 Debug 版后台索引第一批结束即崩溃：两份向后部署 thunk 合并后，代码与上下文大小对不上

**调查日期：** 2026-12-09
**修复落地：** 分支 `fix/background-indexing-task-dealloc-crash`，提案 [Debug 构建里我们的 target 以 Swift 6.0 运行时为最低系统](../Evolutions/draft-debug-concurrency-thunk-deployment-floor.md)。
Debug 配置下我们的 target 构建为 macOS 15.0、iOS 18.0、tvOS 18.0、visionOS 2.0（`Configurations/OptimizedDependencies.xcconfig`、`Tuist/Package.swift`
的 `debuggableSettings`），`./TuistScript.sh check --build` 扫描我们的目标文件，不许定义异步的向后部署 thunk
**Severity：** Major —— 只影响 Debug 构建，但开着 Always Index 时每次启动都崩
**触发场景：** 用户在 Xcode 里运行 Tuist workspace 的 Debug 版，双击侧栏 Dyld Shared Cache 根节点时崩溃，lldb 停在
`RuntimeBackgroundIndexingManager.runBatch(id:)`（`RuntimeBackgroundIndexingManager.swift:646`，`await withTaskGroup`）里的
`swift_task_dealloc`，控制台是 `freed pointer was not the last allocation`

---

## 一览

| 字段 | 内容 |
|---|---|
| **现象** | Debug 版启动、打开 My Mac 窗口后，第一批后台索引在任务组结束那一刻 abort，`finalize` 都没进去。和双击无关：不碰界面也会崩 |
| **影响范围** | 所有 Debug 构建（Tuist workspace 与原生 `RuntimeViewer-Debug.xcworkspace`），所有平台；Release 不受影响 |
| **根因** | Debug 下三方包按 `-O`、RuntimeViewerCore 按 `-Onone` 编，部署目标都低于 Swift 6.0 运行时，两边各生成一份 `withTaskGroup` 的向后部署 thunk。链接器把 thunk 代码和它的异步函数指针分开合并：代码来自 `-Onone`，异步函数指针来自 `-O`，记的上下文大小 0x20 比代码用到的小，thunk 越界写坏了任务内存分配器的下一块 |
| **起点** | 2026-12-02 提案 0120 让 Debug 下的三方包按 `-O` 编；之前所有模块都是 `-Onone`，各份 thunk 完全一样 |
| **系统与工具链** | macOS 27.2（26B123），Xcode 27.2（27B52），Swift 6.4.2 |
| **Status** | **Fixed** |

---

## 怎么定位的

1. **先排除界面。** 用户贴来的全部线程栈里没有侧栏代码：主线程在处理 libswiftCore 索引完后的搜索语料构建，崩溃线程是
   一批索引的驱动任务。
2. **单元测试复现不出。** 后台索引的 53 个测试在 SwiftPM Debug 下反复跑 30 轮、在 Tuist 测试 scheme 下反复跑 51 个 20 轮，
   都不崩（Tuist 那轮有一次 `cancelAllCancelsEveryBatch` 的偶发断言失败，与本问题无关）。
3. **拿到稳定的复现。** 用 llmdb 启动用户的 Debug 版，不做任何操作，一分钟内必崩，3 次崩 3 次；从 `0cb622c7` 全新编的
   Tuist Debug 版同样崩，排除了增量构建不一致。
4. **断点看路径。** 在 `runBatch` 各分支下断点：前几批走的都是拿名额的快路径、进 `waitForAll` 等子任务，取消相关的分支一次
   都没走；第一个结束的批次在任务组返回、释放上下文的那条指令上崩溃。
5. **逐字节看任务内存。** 停在那条 `bl swift_task_dealloc` 上，读当前任务（`swift_task_getCurrent()`，它就是这一批的
   `drivingTask`）里的分配器字段，对照 `swift/Runtimes/Core/runtime/StackAllocator.h` 的布局（`lastAllocation`、`firstSlab`，块头
   16 字节：前一块、所在 slab），发现「最后一块」指向一个不合法的块头，而要释放的那块之后紧挨着的块头被改写了。
6. **找到越界写的人。** 要释放的是 `withTaskGroup` 向后部署 thunk 的上下文。thunk 的异步函数指针记的大小是 0x20，指向的代码
   却是 `-Onone` 那份，它把为系统实现分配的上下文地址存在「本上下文 +0x20」处。二进制里这个 thunk 的恢复片段有两份
   （`-Onone` 和 `-O` 各一份），代码留了一份、异步函数指针留了另一份。

## 根因

- **向后部署 thunk。** `withTaskGroup`、`withThrowingTaskGroup` 等是 `@backDeployed(before: SwiftStdlib 6.0)`
  （`swift/stdlib/public/Concurrency/TaskGroup.swift:49`、`:173`），`SwiftStdlib 6.0` 即 macOS 15.0、iOS 18.0、tvOS 18.0、visionOS 2.0。部署目标
  低于这些版本的模块，在每个调用它们的目标文件里生成一份 thunk：运行时判断系统版本，够新就调系统里的实现，否则调编进
  自己的那份。thunk 是可合并的隐藏弱符号，异步的 thunk 还带一个异步函数指针（符号以 `TwBTu` 结尾），记着调用方要为它
  分配多大的上下文。
- **两种优化级别各一份。** 2026-12-02 起 Debug 下三方包按 `-O` 编，RuntimeViewerCore 仍按 `-Onone`。两边都调用了
  `withTaskGroup`（三方里有 FrameworkToolbox、swift-certificates、swift-subprocess、SourceKitD、JSONFoundation、swift-type-indexing），
  各生成一份 thunk。`-Onone` 的代码把参数全部存到栈上，上下文要用到 +0x28；`-O` 的只要 0x20。
- **分开合并。** 链接器按名字为每个弱符号各挑一份定义，代码挑了 RuntimeViewerCore 的，异步函数指针挑了三方的。于是：

```text
runBatch (driving task)
  swift_task_alloc(AFP.size = 0x20)            -> ctxA
  back deployment thunk(ctxA)
    swift_task_alloc(...)                       -> ctxB, header right after ctxA's 0x20 bytes
    store ctxB at ctxA + 0x20                   -> overwrites ctxB.header.previous     (overflow)
    -> libswift_Concurrency withTaskGroup ... body ... returns
    swift_task_dealloc(ctxB)                    -> allocator.lastAllocation = corrupted previous
  swift_task_dealloc(ctxA)                      -> "freed pointer was not the last allocation", abort
```

- **为什么测试测不出来。** SwiftPM 构建里所有模块都是 `-Onone`，各份 thunk 一样；Tuist 的测试包链接的模块组合与 App
  不同，没有碰上这种搭配。
- 这不是 Swift 的 [#84793](https://github.com/swiftlang/swift/issues/84793)（`withCheckedThrowingContinuation` 的栈嵌套问题，6.3.1 已修）。

## 证据

- **对照实验**（同一份全新的 Tuist Debug 构建）：启动后用调试器把 thunk 异步函数指针里的大小从 0x20 改成 0x30（只改进程
  内存），连续 4 批都正常走到 `finalize`；不改，第一批结束就崩。
- **内存**：要释放的块 `0x7cc52a99b0`（内容 `0x7cc52a99c0`）之后的块头 `0x7cc52a99e0` 里，「前一块」成了 `0x7cc52a99f0`；任务对象
  +0x70 处的 `lastAllocation` 也是 `0x7cc52a99f0`；那里存的是一个异步上下文（父上下文 `0x7cc52a99c0`，恢复函数是 thunk 的
  `(2) await resume partial function`）。
- **符号**：用户构建的异步函数指针在 `0x31773a0`，内容 `0xfe3c7128 0x00000020`，相对偏移指向 thunk 入口 `0x153e4c8`；全新构建在
  `0x3198110`，同样是 0x20、指向 `-Onone` 的入口。thunk 的恢复片段各有两份（`0x153e6xx` 与 `0x210f7cx`）。

## 被证伪的假设

- **双击根节点触发**：崩溃时没有侧栏代码在栈上，不碰界面也崩。
- **驱动任务对象被提前释放、内存被子任务复用**：开 MallocStackLogging 跑 `malloc_history`，驱动任务的地址只在 `launchBatch`
  的 `Task.init` 里分配过一次，从未释放。一度以为当前任务挂着的是子任务的帧，其实是把任务对象里别的字段当成了
  `lastAllocation`。
- **取消路径**：断点显示崩溃前取消相关的分支一次都没走。
- **增量构建不一致**：全新构建同样崩。

## 修复

- Debug 配置下，我们自己的 target 构建为 macOS 15.0、iOS 18.0、tvOS 18.0、visionOS 2.0：原生由 `Configurations/OptimizedDependencies.xcconfig`
  的 `[config=Debug*][target=RuntimeViewer*]` 四行负责（两个 import RuntimeViewerCore 的 payload 在自己的 Debug 设置里重写同样的值），Tuist 由 `Tuist/Package.swift` 的 `debuggableSettings` 负责。它们直接调用系统
  里的实现，不再生成 thunk；镜像里的这类 thunk 只来自三方目标文件，按 `-O` 编的各份一致。Release 不变。
- `runBatch` 去掉任务组末尾多余的 `await group.waitForAll()`：`waitForAll()` 是 `@_alwaysEmitIntoClient`，函数体按自己声明的
  Swift 5.1 可用性编进调用方，不论部署目标多高都经 thunk 调 `awaitAllRemainingTasks(isolation:)`（抬高部署目标后扫描仍报出它与
  `TaskGroup.next(isolation:)`）；`withTaskGroup` 返回前本来就会等完子任务。
- `./TuistScript.sh check --build` 在两份构建里扫描我们 target 的目标文件，发现定义了异步 thunk（`TwBTu`）就失败并列出来；找不到
  任何目标文件时也失败，免得目录布局变了检查却悄悄通过。

## 同类排查

修复前，同一个二进制里被多个目标文件各生成一份的向后部署 thunk 还有 `withThrowingTaskGroup`（7 份）、
`ThrowingTaskGroup.next(isolation:)`（5 份）、`TaskLocal.withValue`/`withValueImpl`（各 2 份）、`TaskGroup.next(isolation:)`（2 份）。
我们这一侧定义异步 thunk 的只有 RuntimeViewerCore 包的 4 个目标文件（`RuntimeBackgroundIndexingManager`、
`RuntimeInterfaceCorpusStore`、`RuntimeSharedCacheParticipant`、`RuntimeViewerCrossReferences` 的 `CrossReferenceQuery`），macOS 与
模拟器两份构建都有；修复覆盖它们全部。同步的 thunk（如 `AsyncStream.makeStream`）没有单独记录的大小，各份自洽，不受影响。

## 残留

IssueReporting 是唯一保持 `-Onone` 的三方 target（`-O` 下 Swift 6.4.2 编译它会崩溃，见 `Configurations/AGENTS.md`），作为静态框架
链进 App，并定义 `TaskLocal.withValue`、`withValueImpl` 的异步 thunk，与 `-O` 的同名 thunk 并存。2026-12-09 的链接里，两者的异步
函数指针记的大小（0xb0、0x80）够它的 `-Onone` 代码用，没有越界；但这取决于链接顺序。要消除它，得把所有 import IssueReporting 的
三方包一起抬高部署目标，或者让它按 `-O` 编，都超出这次修复，登记在已裁决清单里。

## 以后看到同样的报错

`freed pointer was not the last allocation` 出现在 Debug 构建、而 SwiftPM 测试测不出时，先跑一次
`./TuistScript.sh check --build`，或者对 DerivedData 里我们 target 的 `*.LinkFileList` 列出的 `.o` 执行 `nm -A … | grep 'TwBTu$'`，看有没有我们自己的
异步向后部署 thunk；再看二进制里同一个 thunk 的恢复片段是不是不止一份。
