# 2026-12-26 swift-asn1 1.8 起，关掉新的 package PIF builder 就编不过

**调查日期：** 2026-12-26
**修复落地：** 本日，`RuntimeViewerMCP/Package.swift` 把 swift-asn1 限制在 1.8.0 以下
**触发场景：** 推送 `next` 后，开源版 CI（`open-source-build.yml`）在编译 App 这一步失败

## 现象

```text
error: Conflicting options '-Werror' and '-suppress-warnings' (in target 'SwiftASN1' from project 'swift-asn1')
```

前一天的 CI 还是绿的，两次之间的提交没有动过 swift-asn1。

## 根因

swift-asn1 从 1.8.0 起在清单里写了 `.treatWarning("StrictMemorySafety", as: .error)`，编译时变成 `-Werror StrictMemorySafety`。Xcode 编译依赖包时又会加 `-suppress-warnings`，编译器不接受两者同时出现。Xcode 27 新的 package PIF builder 会去掉前者，旧的会原样传下去。上游在 1.8.1 把这个设置限制到 Swift 6.4 及以上（[apple/swift-asn1#146](https://github.com/apple/swift-asn1/pull/146)），理由是 Swift 6.4 之前的 `xcodebuild` 才会这样。

我们的归档与 CI 都传 `-IDEEnableNewPackagePIFBuilder=NO`（新 builder 会让包丢掉 x86_64，见 [2026-09-27 的记录](2026-09-27-release-archive-packages-lost-x86-64.md)），用的是 Swift 6.4 加旧 builder，上游的修复正好没覆盖到。

用一个只依赖 swift-asn1 的小包在 Xcode 27.2 上对照：

| swift-asn1 | package PIF builder | 结果 |
|---|---|---|
| 1.8.1 | 旧（`NO`） | 失败，报同一个错 |
| 1.8.1 | 新（`YES`） | 通过，编译参数里没有 `-Werror` |
| 1.7.6 | 旧（`NO`） | 通过 |

为什么前一天没事：`RuntimeViewer.xcworkspace` 不提交锁文件，每次 CI 都重新解析。前一天解析到 1.6.0，而 1.8.1 早在 12 月 16 日就发布了，各层清单也都没有上限，所以多半是 runner 上缓存的依赖镜像当时还没更新（推断，没有去 runner 上核对）。可以确定的是与代码无关：同一份代码在本机不加限制地解析，得到的也是 1.8.1。

## 影响范围

- **开源版**：`RuntimeViewer.xcworkspace` 编不过，换哪个提交都一样。
- **官方版**：Debug 与 Distribution 的锁文件停在 1.6.0，当时不受影响。但跑一次 `UpdatePackagesScript.sh` 就会升到 1.8.x，而 `ArchiveScript.sh` 固定用旧 builder，之后的归档会同样失败。

## 修复

在 `RuntimeViewerMCP/Package.swift` 里声明 `.package(url: "https://github.com/apple/swift-asn1.git", "1.2.0"..<"1.8.0")`。没有 target 使用它，只用来限制版本，代价是解析时多一行 `dependency 'swift-asn1' is not used by any target`。

swift-asn1 有两条来路：SwiftMCP（经 swift-certificates 与 swift-crypto），以及 RuntimeViewerCore 用的 MachOKit（经 swift-crypto）。四个本地包都在同一个 workspace 里，写在一处就能管住两条。用同一份代码解析两遍对照：

| 解析方式 | 不加限制 | 加限制 |
|---|---|---|
| `swift package resolve`（RuntimeViewerMCP） | 1.8.1 | 1.7.6 |
| `xcodebuild -resolvePackageDependencies`（`RuntimeViewer.xcworkspace`） | 1.8.1 | 1.7.6 |

swift-crypto、swift-certificates 与 SwiftMCP 的版本两边相同。

单独解析 RuntimeViewerCore、RuntimeViewerPackages 或 RuntimeViewerCommandLine 时不受这条限制，它们用 `swift build` 编译，锁文件停在 1.6.0。

## 什么时候可以去掉

swift-asn1 不再写这个设置，或者归档与 CI 不再需要关掉新的 builder 时。去掉之前，先用 1.8 以上的版本编过一次 `RuntimeViewer.xcworkspace`，并做一次归档。
