# 2026-12-06 发 3.0.0 前在 macOS 15 / 26 虚拟机里的检查

来由：发 3.0.0 前，用 `ArchiveScript.sh --skip-notarization` 本机出的包（`next` 上的发版说明提交），装进 VirtualBuddy 的
macOS 15.5 与 macOS 26.6.2 虚拟机，经 ssh 启动 App、看进程与日志、用内嵌的 `runtime-viewer-cli` 查询。
macOS 26 上全部正常；下面五条里 R3.1、R3.4 与 R3.5 在发版前修掉，其余经用户决定留到之后。五条在 `v3.0.0-beta.12` 的发布包里都已存在（R3.5 按依赖版本推断），不是这次引入的。

**约定**
- ID 为 `R3.<N>`。
- 修掉一条时在这里注明修复的提交，条目不删。

## 条目

| ID | 发现 | 严重度 | 复现 | 处理 | 重新判断的条件 |
|---|---|---|---|---|---|
| R3.1 | 内嵌的 `runtime-viewer-cli` 在 macOS 15 上一启动就被 dyld 终止：它链接 `@rpath/libswiftCompatibilitySpan.dylib`，这个回部署库 macOS 26 起才在 `/usr/lib/swift`，而 CLI 的 run path 只有 `/usr/lib/swift` | Major | 能。macOS 15.5 虚拟机里跑 `RuntimeViewer.app/Contents/Applications/runtime-viewer-cli --version`，退出码 134，`Library not loaded: @rpath/libswiftCompatibilitySpan.dylib`。beta.12 的 CLI 同样只有 `/usr/lib/swift` | 已修：`Configurations/RuntimeViewerCommandLineTool/Shared.xcconfig` 加 `@executable_path/../Frameworks`。`ArchiveScript.sh` 的 `verify_embedded_run_paths` 对修复前的包报出这一条、退出码 1，作为永久检查 | — |
| R3.2 | 两个注入载荷（`RuntimeViewerServer.framework` 注入 macOS 进程，`RuntimeViewerMobileServer.framework` 注入 iOS 模拟器进程）也链接 `@rpath/libswiftCompatibilitySpan.dylib`，自己却不带。macOS 注入时只把载荷 framework 装进 `/Library/Frameworks` 再在目标里加载（`RuntimeInjectClient`），run path 只指向 framework 自己的 `Frameworks` 与目标进程的 `Frameworks`，所以在 macOS 15 及更早、以及 iOS 26 之前的模拟器里，目标进程多半加载不了载荷 | Major | 推断，未实测：要在关了 SIP 的 macOS 15 上注入才能证实。依据是同一个库在 macOS 15 上对 CLI 的查找结果（`not in dyld cache`），以及载荷的两条 run path 在一般目标里都没有这个库。越狱 iOS 一路已由 `RuntimePayloadStaging` 把 App 的库拷到载荷旁边，不受影响 | **留到 3.0.1**（用户决定）。修法：把这个库嵌进两个载荷 framework 自己的 `Frameworks` 目录（`@loader_path/Frameworks` 已在 run path 里），并确认装进 `/Library/Frameworks` 时整个目录一起拷过去 | 有关了 SIP 的 macOS 15 环境可以实测时；修好后从 `verify_embedded_run_paths` 的豁免里去掉载荷 |
| R3.3 | App 开着、由 App 作答时，CLI 不带 `--image` 的命令一律报 `No image is loaded`（`imageNotFound`），`images --loaded` 也是空的。App 的 My Mac 引擎把工作转给 local service，App 进程里的 `loadedImagePaths` 一直为空，而 `ImageResolver.resolveImagePaths` 只看它 | Minor | 能。macOS 26 虚拟机里 App 开着，`runtime-viewer-cli search NSObject` → 退出码 1、`[imageNotFound]`；带 `--image libobjc.A` 正常 | **留到 3.0.1**（用户决定）。绕开：带 `--image` | 修 CLI 的镜像解析时 |
| R3.4 | macOS 15 上工具栏中间来源选择器的名字被截成「My M」；macOS 26 上完整显示「My Mac」 | Minor | 能。macOS 15.5，Activity Style 为默认的 Automatic，即 Xcode 26 样式：胶囊只有最小宽度 160 pt。`v3.0.0-beta.10` 起就有 | 已修（用户要求发版前修）：macOS 26 之前胶囊背后的按钮 hugging 压住了胶囊的宽度，降到 1；`ToolbarCenteredItemTests`。经过见 `Documentations/ResolvedIssues/2026-12-07-activity-capsule-held-at-minimum-before-macos26.md` | — |
| R3.5 | macOS 15 上 Mac Catalyst 服务一索引 UIKitCore 就崩溃（SIGSEGV，跳到地址 0），之后 `catalyst` 来源一直断开。服务插件是 macOS 代码，在 Catalyst 进程里 swift-demangling 的 `#available(macOS 26)` 判断误判为成立，调用了 macOS 15 的 libswiftCore 没有的 `String.utf8Span` | Major | 能。macOS 15.5 虚拟机里 `runtime-viewer-cli interface UIView --source catalyst --image UIKitCore` → 退出码 1、`The runtime service exited while handling this request.`，留下 `RuntimeViewerCatalystService` 的崩溃报告 | 已修：`RuntimeSwiftDemanglingRuntime.prepareThisProcess()` 在插件加载时按符号是否存在打开 swift-demangling 的旧路径；`RuntimeSwiftDemanglingRuntimeTests`。经过见 `Documentations/ResolvedIssues/2026-12-06-catalyst-service-macos15-availability-misfire.md`。根治在 swift-demangling：按运行时能力而不是 `#available` 选择路径（后续项） | swift-demangling 改了选择方式之后，这个绕开可以删 |
