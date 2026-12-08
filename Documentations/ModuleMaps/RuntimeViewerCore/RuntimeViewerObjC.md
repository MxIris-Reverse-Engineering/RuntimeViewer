# RuntimeViewerObjC 模块地图

- **核对基准**: `4d227675`（`next`，提交于 2026-12-08）——下面每个 `file:line` 都对照过这个 commit，之后的改动从这里对账
- **所属**: [RuntimeViewerCore 包总览](README.md)

## 这是什么

一个 Objective-C target（2 个文件、59 行），放 Swift 里写不了、只能交给 C 编译器的几个调用。它不是包的产品，只被包内两个 target 依赖（`RuntimeViewerCore/Package.swift:290`）。提案 0033 之前叫 `RuntimeViewerCoreObjC`。

| 函数 | 做什么 | 谁用 |
|------|------|------|
| `RVClassFromString`、`RVProtocolFromString` | 按名字取类或协议对象的裸指针 | Core 拿它找定义这个类或协议的镜像（`RuntimeViewerCore/Sources/RuntimeViewerCore/Sections/ObjC/MachOImage+RuntimeObjCName.swift:28`） |
| `RVSandboxCheckGlobalName` | 包装私有的 `sandbox_check`：某个 pid 的沙盒会不会拒绝查找某个全局名字 | `SandboxProbe`（`RuntimeViewerCore/Sources/RuntimeViewerUtilities/SandboxProbe.swift:41`） |

`sandbox_check` 必须用 C 调：它是可变参数函数，arm64 的可变参数放在栈上，Swift 的 `@convention(c)` 函数指针表达不了（`RuntimeViewerCore/Sources/RuntimeViewerObjC/include/RuntimeViewerObjC.h:18` 的注释）。

## 代码在哪

```
RuntimeViewerCore/Sources/RuntimeViewerObjC/
├── include/RuntimeViewerObjC.h   声明
└── RuntimeViewerObjC.m           实现
```

## 常见改动怎么下手

- **加一个只能用 C 发出的调用**（可变参数、私有函数的原型）：在 `.h` 声明，在 `.m` 实现。私有函数在 `.m` 里用本地的 `extern` 声明原型，不引入私有头文件，照 `sandbox_check` 的写法。
- 这个头文件对 `RuntimeViewerCore` 与 `RuntimeViewerUtilities` 都可见，改动两边都要编一遍。

## 测试

没有自己的测试。`RVSandboxCheckGlobalName` 经 `SandboxProbe` 的调用方间接测到。

## 坑

- `sandbox_check` 带了 `NO_REPORT` 标志，否则每次探测都会在系统日志里记一条沙盒违规。返回 `0` 是允许、正数是拒绝、`-1` 是出错，调用方只把正数当拒绝。
- Core 里除了 `MachOImage+RuntimeObjCName.swift`，另有几个文件 `import RuntimeViewerObjC` 却没用它的符号，看着像多余的 import，删之前编一遍确认。

## 相关文档

- `Documentations/ResolvedIssues/2026-07-14-seatbelt-daemon-injection-socket-fallback.md`：`RVSandboxCheckGlobalName` 的由来。
- [0033-runtime-bookmark-scope](../../Evolutions/0033-runtime-bookmark-scope.md)：target 改名的记录。
