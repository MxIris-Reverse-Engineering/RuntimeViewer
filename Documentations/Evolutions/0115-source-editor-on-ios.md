# 0115 - iOS 版内容区接入重建版 SourceEditor

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-11-28
- **最后更新**: 2026-11-29
- **所属愿景**: [iOS 功能对齐](../Visions/IOSFeatureParity.md)（第五步「iOS 前端逐项补齐」里的一项）
- **关联提案**: [0009-content-editor-engine-selection](0009-content-editor-engine-selection.md)（macOS 选用 SourceEditor）；[0072-reconstructed-source-editor](0072-reconstructed-source-editor.md)（直接链接重建版、钉版本加 SHA-256）；[0080-source-editor-release-update](0080-source-editor-release-update.md)（`UpdateSourceEditorScript.sh`）；[0074-source-editor-reading-aids](0074-source-editor-reading-aids.md)（回到上次读到的位置、同名高亮）；[0101-settings-screen-on-ios](0101-settings-screen-on-ios.md)（iOS 设置页复用 Mac 的 SwiftUI 页面）；重建版仓库的 0014（UIKit 层）与 0015（UIKit 示例 App）
- **实现分支 / PR**: `feature/source-editor-on-ios`（从 `next` 切出），worktree `.worktrees/RuntimeViewer-SourceEditorOnIOS`
- **配套文档**: 无专题文章 —— 规则写在 `RuntimeViewerPrecompiledLibraries/SourceEditor/AGENTS.md`、`RuntimeViewerUsingUIKit/AGENTS.md` 与根 `AGENTS.md` 的 SourceEditor 一节
- **网页版**: 同目录同名的 `.html`

## 摘要

iOS 版（`RuntimeViewerUsingUIKit`，iPhone 与 iPad）的内容区从 `UITextView` 换成重建版 SourceEditor 的 UIKit 版，和 macOS 一样经 `RuntimeViewerSourceEditorBridge` 驱动。重建版的 UIKit 层只发在 26.6 线上，所以 iOS 单独钉 `26.6.10`（新的 `PinnedRelease-iOS.txt`，框架下载到 `Frameworks-iOS/<平台>/`），macOS 留在 `27.2.0-alpha.2` 不动。桥接框架从只编 macOS 改为 macOS、iOS 真机、iOS 模拟器三处都编：平台无关的逻辑（语义着色、同名高亮、阅读位置）两边共用，视图层 iOS 另写一个 `UIKitSourceEditorBridge`。第一版在 iOS 上提供语法与语义着色、设置里的主题、行号、小地图、MARK 分隔线、插入点、同名高亮、系统查找（导航栏的放大镜按钮与 ⌘F）和回到上次读到的位置；Settings › Editor 页在嵌了框架的 iOS 版上出现，只列这几项。越狱版（arm64e，框架没有这个切片）、visionOS（上游不支持）和没下载到框架的检出照旧用 `UITextView`。实现后范围扩了三项（第 7 步）：字体是 SF Mono，与 macOS 一致；桥接 target 在构建时自己下载框架，从 Xcode 编的 iOS 版不再悄悄退回 `UITextView`；点一下类型名弹出的菜单里有「Jump to Definition」，iOS 的内容协调器接住 `SelectionRoute.open`、压入定义页。注释标签与折叠、行内展开、长按菜单不在这一篇。

## 动机

完整动机见愿景《[iOS 功能对齐](../Visions/IOSFeatureParity.md)》：iOS 上的 RuntimeViewer 自己就能当完整的查看器用。这一步特有的部分：

- **iOS 的内容区还停在早期 Mac 版的水平。** `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Content/ContentTextViewController.swift` 是一个不可编辑的 `UITextView`，显示 `ContentTextRenderer` 上了色的属性字符串：没有行号、没有小地图、没有查找、没有同名高亮，长接口滚回去也找不到刚才读到哪里。macOS 早在 0009 / 0072 就换成了 SourceEditor。
- **上游已经具备能力。** 重建版仓库的 0014 照 Swift Playgrounds 4.7 给 26.6 复刻加了 iOS 与 Mac Catalyst 的 UIKit 层，0015 补了 UIKit 示例 App，从 26.6.7 起每个 release 的 xcframework 都带 `ios-arm64` 与 `ios-arm64-simulator` 切片（26.6.10 于 2026-11-27 发布）。RuntimeViewer 只差接上。
- **macOS 的桥接已经把难点做完。** 语义着色（`SemanticNodeTypeAdjuster`）、声明解析短路（`SourceModelDeclarationShortCircuitOverride`）、同名高亮（`SymbolOccurrenceProvider`）这几块只依赖共享框架类型，在 UIKit 下能原样编译（前期调研第 3 条），iOS 不必重写。

## 前期调研

以下出处中，重建版的文件都在 tag `26.6.10` 上、相对 `/Volumes/Repositories/Private/Personal/Library/macOS/SourceEditor`；RuntimeViewer 的文件相对仓库根。缩写：SEV = `SourceEditor/iOS/SourceEditorView.swift`。

### 1. 重建版的 UIKit 版在哪条线、带什么切片

- UIKit 层由重建版 0014 加在 main（26.6 线）上，随 26.6.7 发布；之后 26.6.8–26.6.10 都带。`26.6.10:Package.swift:11` 声明 `platforms: [.macOS(.v14), .iOS(.v18), .macCatalyst(.v17)]`。
- **27 线没有 UIKit**：合进 UIKit 的提交 `2fb58a810` 不是 `27.2.0-alpha.2`、也不是 `origin/xcode-27` 的祖先；`27.2.0-alpha.2:Package.swift` 只声明 `.macOS(.v14)`。27 线目前停工（`origin/xcode-27` 最新一条记录的是周额度重置时停在哪里）。0014 的非目标里写着「`xcode-27` 线的 UIKit 支持：那条线合 main 时再说」。
- 26.6.10 的 `_CodeCompletionFoundation.xcframework/Info.plist`（2026-11-28 下载核对）有四片：`macos-arm64`、`ios-arm64`、`ios-arm64-simulator`、`ios-arm64-maccatalyst`，**每片只有 arm64**。README 的「Platforms」一节：iOS 18、模拟器与 Catalyst 只编 arm64，Intel Mac 不支持。
- 越狱版 target `RuntimeViewerUsingUIKit-JB` 是 `ARCHS = arm64e`（`RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit.xcodeproj/project.xcproj:203`），链接不了只有 arm64 的框架。visionOS 不在 0014 的平台里。
- iOS 真机切片未签名（重建版 `Configurations/Project.xcconfig` 的 `CODE_SIGNING_ALLOWED[sdk=iphoneos*] = NO`），runpath `@executable_path/Frameworks`、动态库、开了 library evolution（`Configurations/Framework.xcconfig`）：App 要自己嵌入并签名。主题资源在框架里，不需要另外的资源 bundle；iOS 不需要额外链接系统框架（`Configurations/SourceEditor.xcconfig`，只有 Catalyst 另链 AppKit）。

### 2. UIKit 版缺什么

UIKit 下不编的文件在 `Documentations/Reference/UIKit/UIKitExcludedFiles20261122.tsv`（632 行，第二列 `macos`）。与 RuntimeViewer 有关的：

- **折叠**：`Folding/FoldingController.swift`、`FoldedRegionDisplay.swift`、`MarginAccessories/FoldingRibbon.swift` 等都排除。
- **行内展开**：`Gaps/SourceEditorGapController.swift` 等 Gap 系列全部排除。
- **吸顶标题**：`StickyHeaders/` 整个排除；**缩进参考线**：`LayoutVisualizations/ScopeGuides/` 排除。
- **macOS 的查找面板**：`macOS/FindAndReplacePanel/` 排除；iOS 用系统的 `UIFindInteraction`（SEV:134 的 `findInteraction`）。
- macOS 版 `SourceEditor/macOS/SourceEditorView.swift` 整个排除；iOS 版 `SourceEditorView` 继承 `UIScrollView`，自己实现 `UITextInput`。

### 3. 桥接用到的 API 在 UIKit 下的情况

逐项核对了 `RuntimeViewerUsingAppKit/RuntimeViewerSourceEditorBridge/` 的 10 个文件（2026-11-28，读 26.6.10 源码，未编译）：

- **有**：`SourceEditorView(frame:)`、`contentView`（SEV:585）、`layoutManager`（584）、`dataSource`（600）、`isEditingEnabled`（1317）、`hideCursorWhenEditingDisabled`（1325）、`gutter`（443；`MarginAccessories/SourceEditorGutter.swift:91` 的 `lineNumberFont` 是 `UIFont`、`enableLineNumbers()` 在 :68）、`installMinimap()` / `uninstallMinimap()`（495、505）、`setMinimapLandmarkIconProvider`（513；图标协议返回 `CGImage`，`Minimap/MinimapLandmarkIconProvider.swift:3`）、`showInvisibles()` / `hideInvisibles()`（400、404）、`showMarkSeparators()` / `hideMarkSeparators()`（537、542）、`selectedSymbolHighlightDelay`（1295）、`showCallout(for:)`（1043）、`findQuery`（1051）、`setTheme(_:)`（56）、`colorTheme` / `fontTheme`（74、66）、`contentViewContentMargins`（104）。
- **共享、无平台条件**：`SourceEditorDataSource(usingMutableString:language:formattingOptions:)`（`DataSource/SourceEditorDataSource.swift:35`）、`SourceModelLanguageService.nodeTypeAdjuster` / `hostExtension`（`SourceModelSupport/LanguageService/SourceModelLanguageService.swift:172、164`）、`tokenRangeAtPosition`（:1575）、`SourceEditorTheme(name:dictionary:fontSizeModifier:)`（`CoreEditor/Layout/SourceEditorTheme.swift:14`）、布局覆盖与 `LayoutVisualization`（`CoreEditor/Layout/`）。
- **换了签名**：`selectTextRange(_:scrollIfNeeded:)`（SEV:1340）；`positionAtPoint(_:absolute:)`（1847）；`perform(TextFindAction)`（`FindAndReplace/TextFindable.swift:73`）。`setSelection(…scrollPlacement:)` 与 `scrollTo(position:…)` 在 iOS 上是空壳（SEV:1331、926），能滚的是 `scrollToLine` 与 `scrollToSelection`（1205、887）。
- **没有**：`scrollView`（iOS 版本身就是滚动视图）、`enableCmdClickMultiCursor`、`contextualMenuItemProvider`、`addCursorRectOverrideProvider`、`scrollStateForStateRestoration` / `applyScrollState`、`defaultScrollViewContentInsets`、`scopeGuidesVisualization`、`install/uninstallFoldingRibbon`、`install/uninstallStickyHeaders`、`editorGapController`、`foldingController`。
- **四个逻辑文件能原样编**：`SemanticNodeTypeAdjuster.swift`（`SMSourceNodeTypes.h:11–12`、`SMSourceModelItem.h:51、54` 无平台条件，只需把 `import AppKit` 换掉）、`SymbolOccurrenceProvider.swift`、`SourceModelDeclarationShortCircuitOverride.swift`（`SMSourceModel.h:123`）。`ReadingStateCache.swift` 本身只用 Foundation，但它存的折叠状态与滚动状态在 iOS 上都取不到，iOS 改存 `contentOffset`。
- **注释标签与行尾标签**（`CommentDecorationController.swift`、`LineEndTagController.swift`）用的布局覆盖与 `LayoutVisualization` 在 UIKit 下都在，画得出来；但「可折叠」整套靠 `FoldingController`，点击靠 `handleMouseEvent(NSEvent)` 的 event consumer。iOS 上事件管理器的点击识别器只收间接指针（`iOS/EventHandling/SourceEditorEventManager.swift:29、37、44`），`SEEvent` 的字段不公开（`Utils/UIView+SourceEditorLayout.swift:69–75`）。
- **26.6.10 与 27.2.0-alpha.2 之间，桥接用到的共享 API 签名没有一处不同**：`SourceModelNodeTypeAdjuster.swift`、`SourceModelLanguageService.swift`、`SourceEditorLanguageService.swift`、`SMSourceNodeTypes.h`、`SMSourceModelItem.h`、`MinimapLandmarkIconProvider.swift`、`LandmarkType.swift` 在两个 tag 间完全相同；其余共享文件只差 27 把 `PlatformView` 之类的别名直接写成了 AppKit 类型。所以同一份共享逻辑能同时对着两个版本编。

### 4. iOS 版的接法（重建版的 UIKit 示例）

`Examples/SourceEditorUIKitExample/SourceEditorUIKitExample/SampleEditorViewController.swift`（下称 Sample）：

- 主题：`SourceEditorTheme.defaultDark` / `.defaultLight` 按 `userInterfaceStyle` 选，`setTheme(_:)`，外观变化时 `registerForTraitChanges` 重设（Sample:132–135、67）。两个内置 `.xccolortheme` 经 `Bundle(for:)` 读取（`SourceEditorTheme.swift:546`），iOS 版也带着。
- 行号：自建 `SourceEditorGutter` 赋给 `editorView.gutter`；**每次换主题都要重设 `lineNumberFont` 并再调一次 `enableLineNumbers()`**；文字左边距在设主题前写 `contentViewContentMargins.left`（Sample:98、134、140–141）。
- 文本：每次新建 `SourceEditorDataSource` 赋给 `dataSource`（Sample:157–160）。语言：`SourceModelEditorLanguage.swift`、`.objc`、`.cpp`（`SourceModelSupport/LanguageService/SourceModelEditorLanguage.swift:88、73、55`）。
- 查找：`editorView.findInteraction.presentFindNavigator(showingReplace: false)`（Sample:196）；视图成为第一响应者后系统的 ⌘F、⌘G 自动可用（0015 调研）。
- 不可见字符：**要 App 自带 SF Mono 的三个字重并登记在 `UIAppFonts`，缺一个就在画不可见字符时崩溃**（示例 README「Invisible characters need SF Mono」）。
- 首响应者：页面出现时由控制器自己抢首响应者，免得键盘自己弹出（Sample:84–86）。示例里没有 `isEditingEnabled = false` 的用法。

### 5. 只读时点按（推测，未实测）

- 单击走 `SetSelectionRange`：光标附近 20pt 内选中单词，否则放光标，然后 `becomeFirstResponder()`（`iOS/EventHandling/Actions/SetSelectionRange.swift:7–17、41`）；双击还会走 `ShowKeyboard`（SEV:189–196）。`canBecomeFirstResponder` 只看 `isInteractive`（SEV:1996），框架里没有压住软键盘的代码。**推测只读时一点也会弹键盘**，没实测。
- 打字改不了文本：`replaceTextInRange` 经 `isEditableInRange` 拦下（`EditAssistant/SourceEditorEditAssistant.swift:153` → SEV:2197）。

### 6. 头文件冲突

- macOS 不让 App 直接 import SourceEditor，是因为它的头文件声明了 AppKit 私有的 `NSScrollViewDelegate`，与 `UIFoundationAppleInternalObjC` 冲突（`RuntimeViewerPrecompiledLibraries/SourceEditor/AGENTS.md`）。那个声明在 `TARGET_OS_OSX` 条件里（`Headers/SourceEditorScrollViewSupport.h:3、22`），iOS 上不出现。
- iOS 上伞头文件会带进 `UIKitSPI.h`（`SourceEditorSupport.h:27`），声明 `@interface UIKeyboardImpl : UIView` 与 UIView、UIScrollView、UIWindow、UIEvent 的私有 category（`UIKitSPI.h:11–42`）。UIFoundation 与 AppKitPlus 的本地检出里没有同名声明（查的是检出当前代码，不是 RV 钉的发布版）。module map 没有 `export *`。所以 iOS 照旧只在桥接里 `internal import`，App 不碰 SourceEditor 模块。

### 7. RuntimeViewer 这边的现状

- **桥接 target**：`RuntimeViewerUsingAppKit.xcodeproj/project.xcproj:471–492`，framework，synchronized folder 在 :144，最后一个脚本 phase「Copy SourceEditor Frameworks to Products」跑 `BuildPhases/EmbedSourceEditorFrameworks.sh "${BUILT_PRODUCTS_DIR}"`（:485–490）。设置在 `Configurations/RuntimeViewerSourceEditorBridge/Shared.xcconfig`：`FRAMEWORK_SEARCH_PATHS[arch=arm64*] = $(SRCROOT)/../RuntimeViewerPrecompiledLibraries/SourceEditor/Frameworks`（:20）、`BUILD_LIBRARY_FOR_DISTRIBUTION = YES`、`MACOSX_DEPLOYMENT_TARGET = 15.0`；平台来自工程级 `SDKROOT = macosx`（`Configurations/RuntimeViewerUsingAppKitProject/Shared.xcconfig:54`）。
- **公开接口全是 AppKit**：`SourceEditorBridging.swift` 与 `SourceEditorBridgeFactory.swift` 无条件 `import AppKit`，协议里用到 `NSView`、`NSColor`、`NSFont`、`NSMenuItem`、`NSImage`、`NSTextView`。其余 8 个文件在 `#if arch(arm64) && canImport(SourceEditor)` 里，其中 5 个 `import AppKit`。
- **下载脚本只取 macOS 切片**：`FetchSourceEditorScript.sh:104` 取 `"$name.xcframework"/macos-*/"$name.framework"`，要求恰好一个；`Frameworks/PinnedRelease.txt` 是「已下载哪一版」的标记，:65 用 `cmp` 判断要不要下载，:111–112 整体替换 `Frameworks/`。`EmbedSourceEditorFrameworks.sh:43–46` 发现标记与 pin 不一致就报错；没下载时删掉旧拷贝、给 note、正常结束（:35–39）。`UpdateSourceEditorScript.sh` 只认一个 pin 文件（:35），按 pin 的大版本线取最新（:99–113）。
- **调用 Fetch 的地方**：`RunScript.sh:217`、`TuistScript.sh:1850`（失败继续），`ArchiveScript.sh:399`（失败就停），`.github/workflows/release.yml:134–141`（CI 用 `SOURCE_EDITOR_RELEASES_TOKEN`）。**正式发版每次都编 iOS 模拟器版**：`release.yml:168` 总带 `--include-ios-simulator`，`ArchiveScript.sh:481–496` 用 scheme「RuntimeViewer iOS」、`generic/platform=iOS Simulator`、`CODE_SIGNING_ALLOWED=NO`；另有 `BuildSimulatorScript.sh:9`。
- **iOS 工程**：三个 target 共用 synchronized folder `RuntimeViewerUsingUIKit/`（:36–68），build settings 全写在工程文件里，没有 xcconfig 层、没有 Debug-arm64e。iOS 版 `IPHONEOS_DEPLOYMENT_TARGET = 18.0`（:142）、没设 `ARCHS`、没有 embed phase；工程级 `ENABLE_USER_SCRIPT_SANDBOXING = YES`（:351）。越狱版已有跨工程依赖 `RuntimeViewerServer.xcodeproj` 的 `RuntimeViewerMobileServer`（:168–180）。依赖按它自己的 `SDKROOT` 编，只有 `SDKROOT = auto` 才跟随宿主 App 的平台（`Configurations/AGENTS.md:27–33`）。iOS 工程不在 Tuist 里。
- **macOS 内容区怎么选**：`RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Content/ContentCoordinator.swift:78–91`，`sourceEditorBridgeProvider.isAvailable` 为真用 `ContentSourceEditorViewController`，否则 `ContentTextViewController`，两者绑同一个 `ContentTextViewModel`。`ContentSourceEditorViewController.swift` 里平台无关、可抽出来的：`semanticNodeTypes(of:)`（:441）、`languageIdentifier(for:interfaceLanguage:)`（:462）。`SourceEditorThemeConversion.swift`（151 行）只在 `themeString(for: NSColor)` / `themeString(for: NSFont)`（:142、148）用到 AppKit；它的 `syntaxColorKey(for:)` 也被语义区间用作节点类型名；AppUI 的 `ThemeProfile` 已用 `NSUIColor` / `NSUIFont`（`RuntimeViewerPackages/Sources/RuntimeViewerAppUI/Theme/ThemeProfile.swift:16–24`）。
- **`ContentTextViewModel` 在 iOS 上可用**，`Output` 的字段都在；但取数一段在 iOS 走 `#else`（`RuntimeViewerPackages/Sources/RuntimeViewerAppCore/Content/ContentTextViewModel.swift:190–221`）：转换选项固定为默认值，注释结构、宏展开、C 导入类型名标签都关着；三个派生开关在 `Base/ViewModel.swift:62–89`，只在 AppKit 下编。**附带发现：iOS 已有的 Transformer 设置页因此不作用于内容区**——不在本篇修，登记为后续项。
- **iOS 没有任何代码跟随 `SelectionRoute`**：`ContentTextViewModel` 解析出点中的对象后发 `.focusEditorPane` 与 `.open(…)`（:698–700），但只有 macOS 的 `MainCoordinator.swift:85` 订阅 `documentState.routeSignal`；iOS 的 `MainCoordinator.swift:55–70` 只靠 `MainRoute.select`。愿景第四步原本就计划让 iOS 照 Mac 走 `SelectionRoute`。
- **设置**：`Settings.Editor`（`RuntimeViewerSettings/Settings+Types.swift:93–141`）无平台限定。`RuntimeViewerSettingsUI/Components/EditorSettingsView.swift` 整个是 `#if os(macOS)`，依赖 `SourceEditorFrameworks.availability`；`RuntimeViewerSettings/SourceEditorFrameworks.swift` 整个是 `#if os(macOS)`，二进制路径写死 `Versions/A`。iOS 的页面列表在 `RuntimeViewerSettingsUI/SettingsViewController.swift:17–29`（四页）。

## 提议方案

### 版本与下载

- **iOS 单独一个 pin**：新增 `RuntimeViewerPrecompiledLibraries/SourceEditor/PinnedRelease-iOS.txt`，格式同 `PinnedRelease.txt`，钉 `26.6.10` 与四个框架（SourceEditor、SourceModel、SourceModelSupport、_CodeCompletionFoundation；桥接不用 SourceEditorRegExSupport）的 SHA-256，取自 26.6.10 的 `Package.swift`。macOS 的 `PinnedRelease.txt` 不动。等 27 线有了 UIKit，再合成一个 pin（后续项）。
- **iOS 的框架放 `Frameworks-iOS/`**：`Frameworks-iOS/iphoneos/<Name>.framework`（`ios-arm64` 切片）、`Frameworks-iOS/iphonesimulator/<Name>.framework`（`ios-arm64-simulator` 切片），加标记文件 `Frameworks-iOS/PinnedRelease-iOS.txt`。子目录用 `PLATFORM_NAME` 的值命名，嵌入脚本直接拼路径。macOS 的 `Frameworks/` 布局不变，所以 macOS 的搜索路径、测试 rpath、`ArchiveScript.sh` 的核对都不用改。`.gitignore` 加这个目录。
- **`FetchSourceEditorScript.sh` 加 `--platform macos|ios|all`**，默认 `all`；每个平台独立做「标记相同就跳过」与整体替换，互不影响。`RunScript.sh`、`TuistScript.sh` 只编 macOS，改传 `--platform macos`；`ArchiveScript.sh` 在带 `--include-ios-simulator` 时取 `all`，取不到照旧停下；`release.yml` 的取框架一步取 `all`。
- **构建时自动下载**（第 7 步）：桥接 target 的第一个阶段「Fetch SourceEditor Frameworks」（`RuntimeViewerUsingAppKit/BuildPhases/FetchSourceEditorFrameworks.sh`，原生工程与 Tuist 的 `Project.swift` 各加一处）按 `PLATFORM_NAME` 跑 `FetchSourceEditorScript.sh --platform macos|ios`。iOS 版只能从 Xcode 编、不经 `RunScript.sh`，没下载过框架的检出会悄悄编空桥接、退回 `UITextView`，用户在常驻检出里就是这样看到的。已就位时脚本立即返回；下不了（没有 `gh`、没登录、没有私有仓库的权限）只报 warning、不让构建失败，`ArchiveScript.sh` 照旧自己检查。嵌入脚本发现没下载时也从 note 改成 warning。
- **`UpdateSourceEditorScript.sh` 加 `--platform macos|ios`**（默认 `macos`，保持现有用法），按所选 pin 文件的大版本线取最新：iOS 停在 26 线、macOS 停在 27 线。
- **`EmbedSourceEditorFrameworks.sh` 按 `PLATFORM_NAME` 选 pin 与来源**：`macosx` → `Frameworks/` 与 `PinnedRelease.txt`；`iphoneos` / `iphonesimulator` → `Frameworks-iOS/$PLATFORM_NAME` 与 `PinnedRelease-iOS.txt`。iOS 框架是浅层 bundle，`ditto` 与 `codesign` 照常用；没签名身份（模拟器、`CODE_SIGNING_ALLOWED=NO`）就不签。

### 桥接框架改成双平台

- `RuntimeViewerSourceEditorBridge` 的 xcconfig：`SDKROOT = auto`、`SUPPORTED_PLATFORMS = macosx iphoneos iphonesimulator`、`IPHONEOS_DEPLOYMENT_TARGET = 18.0`；搜索路径按 SDK 分开（`[sdk=macosx*][arch=arm64*]` → `Frameworks`，`[sdk=iphoneos*][arch=arm64*]` → `Frameworks-iOS/iphoneos`，`[sdk=iphonesimulator*][arch=arm64*]` → `Frameworks-iOS/iphonesimulator`）；iOS 的 runpath `@executable_path/Frameworks @loader_path/Frameworks`。macOS 的值一个不改。
- **守卫照旧是 `#if arch(arm64) && canImport(SourceEditor)`**：模拟器的通用构建（`generic/platform=iOS Simulator`）也编 x86_64，与 macOS 的 Intel 切片同样编空，`isAvailable` 为 `false`。只在 macOS 用的文件在这层守卫之外再加 `#if os(macOS)`，只在 iOS 用的加 `#if os(iOS)`。
- **公开协议 `SourceEditorBridging` 按平台声明**：成员名与参数在两个平台上相同，只有平台类型不同的成员用 `#if os(macOS) … #else … #endif` 各写一份（`editorView`、`applyBackgroundColor(_:)`、`applyTheme(…lineNumberFont:)`、地标图标协议的返回值）；只有 macOS 能做的成员整个包进 `#if os(macOS)`（导航委托、注释标签外观、顶部内边距、`revealCharacterRange(_:)`、行内展开、行尾标签、折叠命令）。不引入新的公开别名，macOS 的调用点一行不改（详细设计）。
- **iOS 的视图层是新类 `UIKitSourceEditorBridge`**（`#if os(iOS)`，与 macOS 的 `SourceEditorBridge` 同在一个 target；Swift 不允许一个模块里有两个同名源文件，所以类名也不同）。它用 `ReadOnlySourceEditorView`（`SourceEditorView` 的子类，压住软键盘）做编辑器视图，实现 `setSource`、主题、四项显示选项、查找、同名高亮与阅读位置。`SourceEditorBridgeFactory.makeBridge()` 按平台返回两者之一，`builtInThemeDictionary(named:)` 同样。
- **iOS 的字体是 SF Mono**（第 7 步）：UIKit 版按名字找主题的字体（`UIFont(name:size:)`），系统等宽字体的名字以点开头、找不到，SF Mono 在 iOS 上也没有能按名字找到的字体名。所以主题字典里仍写同字重、同斜体的 Menlo 面，只为带上字号与字形；iOS 的桥另给视图设一个字体主题 `SystemMonospacedFontTheme`（`SourceEditorView.fontTheme` 与颜色主题分开设，框架不会把它转回 `SourceEditorTheme`），把每种字体换成同字号的 `UIFont.monospacedSystemFont`，粗体用 semibold、斜体加斜体特征。
- **四个逻辑文件两边共用**：`SemanticNodeTypeAdjuster`、`SourceModelDeclarationShortCircuitOverride`、`SymbolOccurrenceProvider` 只换 import；`ReadingStateCache` 改成按存储状态泛型，macOS 存原来的折叠与滚动状态，iOS 存「视图十分之一高处的那一行」，且所有 iOS 桥共用一份、每次布局完成时记录（实现中改的，见决策日志）。

### App 这边

- **两端共用的值下沉到 AppUI**：`SourceEditorThemeConversion` 从 macOS App 搬到 `RuntimeViewerAppUI/Theme/`，颜色与字体改用 `NSUIColor` / `NSUIFont`（UIKit 下另写颜色转字符串）；新增 `SourceEditorSourceConversion`（`RuntimeViewerAppUI/Content/`），给出 `setSource` 要的语言标识（`languageIdentifier(for:interfaceLanguage:)`）与 UTF-16 语义区间及节点类型名（`semanticRuns(of:)`，输入是语义字符串，macOS 的宏展开片段也用它）。macOS 的 `ContentSourceEditorViewController` 改用它，删掉自己的两个私有静态方法。
- **iOS App 只有 iOS target 接入**：`RuntimeViewerUsingUIKit` target 加对桥接 target 的跨工程依赖、「Embed SourceEditor Bridge」copy phase、「Embed SourceEditor Frameworks」脚本 phase（同一个脚本）、`ENABLE_USER_SCRIPT_SANDBOXING = NO` 与编译条件 `RUNTIME_VIEWER_SOURCE_EDITOR`。新文件放在三个 target 共用的 synchronized folder 里，整个包在 `#if RUNTIME_VIEWER_SOURCE_EDITOR` 中：越狱版与 visionOS 没有这个条件，编出来是空文件，不链接桥接。**不用 `canImport(RuntimeViewerSourceEditorBridge)` 判断**：越狱版与 iOS 版同在 `Debug-iphoneos` 产物目录，iOS 版编过之后越狱版也能 import 到桥接模块，链接时才失败。
- **iOS 的内容页**：新增 `ContentSourceEditorViewController`（`UIKitViewController<ContentTextViewModel>`），`ContentCoordinator` 在桥接可用时用它、否则照旧 `ContentTextViewController`。它订阅 `output.interface` → `SourceEditorSourceConversion` → `bridge.setSource`，之后报 `interfaceDisplayed`；订阅 `ContentTextRenderer.theme` → `SourceEditorThemeConversion.themeDictionary` → `applyTheme` 与 `applyBackgroundColor`（深浅以 `traitCollection.userInterfaceStyle` 选内置的 `Default (Dark)` / `Default (Light)` 作底）；`observe` `settings.editor` → `applyDisplayOptions(from:)`；导航栏标题照旧用 `runtimeObjectName`；导航栏右侧加放大镜按钮，点了 `showFindInterface(query: "", pattern: .contains, isCaseSensitive: false)`。
- **Jump to Definition**（第 7 步，用户选的触发方式）：点一下单词，框架选中它并弹出编辑菜单（拷贝、全选），菜单向编辑器委托要额外的项（`SourceEditorViewDelegate.additionalMenuItems(_:for:)`）。iOS 的桥把选区换成 UTF-16 区间（选区只是一个插入点时取它所在的 token），问 iOS 版的 `SourceEditorBridgingNavigationDelegate` 要 `SourceEditorBridgingMenuAction`；内容页像 macOS 处理 ⌘-点击那样，用 `ContentInterface.linkedRuntimeObject(at:)` 查这个位置链接的运行时对象，有就给一项「Jump to Definition」，选了交给 `ContentTextViewModel` 的 `runtimeObjectClicked`。框架把菜单项包成动作选择子临时生成的 `PlaygroundMenuItem`，而 `UIMenuController` 只显示第一响应者能响应的动作；让视图响应这些选择子要宿主调一次 `PlaygroundMenuItem.installMenuHandler(on:)`，桥在建视图时调。ViewModel 解析出对象后发 `SelectionRoute.open`；iOS 的 `ContentCoordinator` 开始订阅 `documentState.routeSignal`，只接 `.open`：只有占位页时换根页，否则压入下一页，带高亮请求时用对应的高亮路由。目标所在镜像还没建索引时 ViewModel 要先建（跳进 UIKitCore 在 Debug 模拟器上约一分钟），iOS 的内容页此前没有任何加载指示，所以导航栏放大镜旁加一个，绑 ViewModel 的 `delayedLoading`。
- iOS 的 `SourceEditorBridgeProvider` 与 `SourceEditorBridging+Settings` 各写一份 iOS 版（`@Dependency` 规则照旧），只做可用性、建桥与取内置主题，不做 macOS 那套为小地图预热的事（小地图默认关）。

### 设置

- `SourceEditorFrameworks` 放开平台限定：iOS 上看 `Bundle.main.privateFrameworksURL` 下的浅层 bundle（`<Name>.framework/<Name>`），macOS 照旧 `Versions/A`；路径的拼法写成按布局参数化的纯函数，以便在 macOS 上测。Settings › Developer 里显示「运行在哪份副本上」的部分仍只在 macOS。
- `EditorSettingsView` 在 iOS 上也编，**iOS 只列四项**：行号、小地图、MARK 分隔线、插入点；折叠条、吸顶标题、缩进参考线、不可见字符、注释标签只在 macOS 列。macOS 的页面不变。
- iOS 的 `SettingsViewController` 在 `SourceEditorFrameworks.availability` 为可用时加「Editor」页，否则不加——越狱版与 visionOS 看不到这一页。

### 非目标

- **其余 selection route 与 `UITextView` 页的跳转**：内容协调器只接 `.open`（第 7 步），其余路由仍等愿景第四步；越狱版与 visionOS 的 `UITextView` 页不跳。
- **注释标签与折叠、C 导入类型名的行尾标签**：iOS 的 `ContentTextViewModel` 不取注释结构与宏展开，放开它属于愿景第四步「AppCore 放开平台限定」；折叠在 UIKit 版里没有。
- **行内展开（宏展开预览）、吸顶标题、缩进参考线、折叠条**：UIKit 版没有。
- **不可见字符**：要在 App 里自带 SF Mono 三个字重，涉及字体的授权，另议。
- **越狱版与 visionOS**：框架没有 arm64e 切片，上游不支持 visionOS。
- **iOS 上的长按菜单、在新标签打开、交叉引用**：iOS 只有一栏、没有标签页；另做。
- **macOS 的任何行为变化**、**合成一个 pin**、**Tuist 覆盖 iOS 工程**、**修 iOS 的 Transformer 设置不生效**（登记为后续项）。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPrecompiledLibraries/SourceEditor/PinnedRelease-iOS.txt` | 新增 | 钉 `26.6.10` 与四个框架的 SHA-256 | UIKit 版只在 26.6 线 | 1 |
| `.gitignore` | 修改 | 加 `/RuntimeViewerPrecompiledLibraries/SourceEditor/Frameworks-iOS/` | 下载目录不进仓库 | 1 |
| `FetchSourceEditorScript.sh` | 修改 | `--platform macos\|ios\|all`；iOS 取 `ios-arm64` 与 `ios-arm64-simulator` 切片放 `Frameworks-iOS/<PLATFORM_NAME>/`；每个平台独立的标记与替换 | iOS 要两片、另一个版本 | 1 |
| `UpdateSourceEditorScript.sh` | 修改 | `--platform macos\|ios`，选 pin 文件，按它的大版本线取最新 | 两条线各自换版 | 1 |
| `RuntimeViewerUsingAppKit/BuildPhases/EmbedSourceEditorFrameworks.sh` | 修改 | 按 `PLATFORM_NAME` 选 pin 与来源目录 | iOS App 与 iOS 版桥接共用这个脚本 | 1 |
| `RunScript.sh`、`TuistScript.sh` | 修改 | 调 Fetch 时传 `--platform macos` | 只编 macOS，不多下 iOS | 1 |
| `ArchiveScript.sh` | 修改 | 带 `--include-ios-simulator` 时取 `--platform all`，取不到就停 | 发版的 iOS 模拟器版要带框架 | 1 |
| `.github/workflows/release.yml` | 修改 | 取框架一步传 `--platform all` | 同上 | 1 |
| `Configurations/RuntimeViewerSourceEditorBridge/Shared.xcconfig` | 修改 | `SDKROOT = auto`、`SUPPORTED_PLATFORMS`、`IPHONEOS_DEPLOYMENT_TARGET = 18.0`、按 SDK 分开的搜索路径与 iOS runpath | 桥接跟着宿主 App 的平台编 | 2 |
| `RuntimeViewerUsingAppKit/Project.swift`、`Tuist/` | 不改 | 平台设置都在 xcconfig 里，Tuist 的桥接 target 照旧声明为 macOS；`./TuistScript.sh check` 的设置接线与 target 名单一致 | 根 `AGENTS.md` 要求同一 commit 更新 Tuist 描述，核对后不需要 | 2 |
| `RuntimeViewerSourceEditorBridge/SourceEditorBridging.swift` · `SourceEditorBridging` 等 | 修改 | 平台类型成员按平台各写一份；macOS 独有成员与类型包进 `#if os(macOS)` | 让公开接口在 iOS 上编得过 | 2 |
| `RuntimeViewerSourceEditorBridge/SourceEditorBridgeFactory.swift` | 修改 | 按平台 import；`makeBridge()`、`builtInThemeDictionary(named:)` 按平台选实现 | 同上 | 2、4 |
| `RuntimeViewerSourceEditorBridge/SourceEditorBridge.swift`、`CommentDecorationController.swift`、`LineEndTagController.swift`、`InlineExpansionView.swift` | 修改 | 外层再包 `#if os(macOS)` | 它们只能在 AppKit 下编 | 2 |
| `RuntimeViewerSourceEditorBridge/SemanticNodeTypeAdjuster.swift`、`SymbolOccurrenceProvider.swift`、`SourceModelDeclarationShortCircuitOverride.swift` | 修改 | `import AppKit` 换成 Foundation | 两边共用 | 2 |
| `RuntimeViewerSourceEditorBridge/ReadingStateCache.swift` · `ReadingStateCache` | 修改 | 按存储状态泛型（`ReadingStateCache<ReadingState>`） | iOS 存一行（所有 iOS 桥共用一份） | 2、4、6 |
| `RuntimeViewerSourceEditorBridge/SourceEditorBridgeLookup.swift` · `SourceEditorBridgeLookup` | 新增 | 语言标识到 SourceModel 语言、`LandmarkType` 到地标种类的两个映射，从 macOS 桥里挪出 | 两个桥都用 | 4 |
| `RuntimeViewerSourceEditorBridge/UIKitSourceEditorBridge.swift` · `UIKitSourceEditorBridge` | 新增 | iOS 的桥：数据源、语言服务与语义类型、主题与行号、四项显示选项、查找、同名高亮、阅读位置 | iOS 的视图层 | 4 |
| `RuntimeViewerSourceEditorBridge/ReadOnlySourceEditorView.swift` · `ReadOnlySourceEditorView` | 新增 | `SourceEditorView` 子类，`inputView` 返回空视图、`isEditingEnabled = false` | 只读时点按不弹键盘 | 4 |
| `RuntimeViewerSourceEditorBridgeTests/` | 修改 | 更新两处提到 `SourceEditorThemeConversion` 的注释；补 `ReadingStateCache` 泛型后的用例 | 搬家与泛型化 | 2、3 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Content/SourceEditorThemeConversion.swift` | 移动 | 搬到 `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/Theme/SourceEditorThemeConversion.swift`，改用 `NSUIColor` / `NSUIFont`，UIKit 下另写颜色转字符串 | 两端共用 | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerAppUI/Content/SourceEditorSourceConversion.swift` · `SourceEditorSourceConversion` | 新增 | `languageIdentifier(for:interfaceLanguage:)` 与 `semanticRuns(of:)`（输入是语义字符串，宏展开的片段也用它） | 从 macOS 控制器抽出，两端共用 | 3 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Content/ContentSourceEditorViewController.swift` | 修改 | 改用 `SourceEditorSourceConversion`，删掉 `semanticNodeTypes(of:)`、`languageIdentifier(for:interfaceLanguage:)` | 去重；macOS 行为不变 | 3 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppUITests/SourceEditorThemeConversionTests.swift`、`SourceEditorSourceConversionTests.swift` | 新增 | 主题字典的键与值、UTF-16 区间、语言标识 | 共用逻辑在 macOS 上测 | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettings/SourceEditorFrameworks.swift` | 修改 | 放开平台限定；iOS 的浅层 bundle 路径；路径拼法按布局参数化；「运行在哪份副本上」仍只在 macOS | iOS 判断框架是否嵌入 | 3 |
| `RuntimeViewerPackages/Tests/…/SourceEditorFrameworksTests.swift` | 新增 | 两种布局的二进制路径 | 在 macOS 上测 iOS 的路径 | 3 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettingsUI/Components/EditorSettingsView.swift` | 修改 | 放开平台限定，iOS 只列四项 | iOS 的 Editor 页 | 5 |
| `RuntimeViewerPackages/Sources/RuntimeViewerSettingsUI/SettingsViewController.swift` | 修改 | 框架可用时加「Editor」页 | 越狱版、visionOS 不显示 | 5 |
| `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit.xcodeproj/project.xcproj` | 修改 | 引用 AppKit 工程；iOS target 加桥接依赖、两个 embed phase、`ENABLE_USER_SCRIPT_SANDBOXING = NO`、`SWIFT_ACTIVE_COMPILATION_CONDITIONS` 加 `RUNTIME_VIEWER_SOURCE_EDITOR` | 只有 iOS 版接入 | 5 |
| `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Content/ContentSourceEditorViewController.swift` · `ContentSourceEditorViewController` | 新增 | iOS 的 SourceEditor 内容页 | 替代 `UITextView` | 5 |
| `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Content/SourceEditorBridgeProvider.swift` · `SourceEditorBridgeProvider` | 新增 | 可用性、建桥、内置主题；`@DependencyEntry` | 控制器经 `@Dependency` 取 | 5 |
| `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Content/SourceEditorBridging+Settings.swift` | 新增 | `applyDisplayOptions(from:)` | 设置变化时一次传给桥 | 5 |
| `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Content/ContentCoordinator.swift` | 修改 | 桥接可用时建 SourceEditor 内容页 | 选择显示方式 | 5 |
| `RuntimeViewerPrecompiledLibraries/SourceEditor/AGENTS.md`、根 `AGENTS.md`、`RuntimeViewerUsingUIKit/AGENTS.md`、`Configurations/AGENTS.md` | 修改 | 两个 pin、iOS 布局与守卫、编译条件、iOS 内容页、桥接跟随宿主平台 | 规则跟着代码走 | 5 |
| `Documentations/Visions/IOSFeatureParity.md`、`Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 相关提案表加一行；索引；后续项 | 文档索引 | 6、7 |
| `RuntimeViewerUsingAppKit/BuildPhases/FetchSourceEditorFrameworks.sh` | 新增 | 按 `PLATFORM_NAME` 跑 `FetchSourceEditorScript.sh --platform macos\|ios`，其余平台直接返回；失败只报 warning，退出 0 | 从 Xcode 编的 App 也带上框架 | 7 |
| `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit.xcodeproj/project.xcproj`、`RuntimeViewerUsingAppKit/Project.swift` | 修改 | 桥接 target 的第一个阶段「Fetch SourceEditor Frameworks」（Tuist 里是 `fetchSourceEditorFrameworks`） | 同上；Tuist 描述同批更新 | 7 |
| `RuntimeViewerUsingAppKit/BuildPhases/EmbedSourceEditorFrameworks.sh` | 修改 | 没下载时从 note 改成 warning | 退回内置文本视图要看得见 | 7 |
| `RuntimeViewerSourceEditorBridge/SystemMonospacedFontTheme.swift` · `SystemMonospacedFontTheme` | 新增 | iOS 的字体主题：每种字体换成同字号的系统等宽字体 | SF Mono 按名字找不到 | 7 |
| `RuntimeViewerSourceEditorBridge/SourceEditorBridging.swift` | 修改 | iOS 上也有 `navigationDelegate`；iOS 版 `SourceEditorBridgingNavigationDelegate` 与 `SourceEditorBridgingMenuAction` | 跳转的菜单项由 App 给 | 7 |
| `RuntimeViewerSourceEditorBridge/SourceEditorBridgeLookup.swift`、`SourceEditorBridge.swift` | 修改 | `characterRange(of:in:)`、`characterIndex(of:in:)` 从 macOS 桥挪进共用的 lookup | 两个桥都要把编辑器位置换成 UTF-16 | 7 |
| `RuntimeViewerSourceEditorBridge/UIKitSourceEditorBridge.swift` | 修改 | 设 `fontTheme`；`additionalMenuItems(_:for:)`；建视图时 `PlaygroundMenuItem.installMenuHandler(on:)` | 字体与跳转 | 7 |
| `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Content/ContentSourceEditorViewController.swift` | 修改 | 菜单项「Jump to Definition」接 `runtimeObjectClicked`；导航栏加载指示 | 跳转与等待时的反馈 | 7 |
| `RuntimeViewerUsingUIKit/RuntimeViewerUsingUIKit/Content/ContentCoordinator.swift` | 修改 | 订阅 `documentState.routeSignal`，`.open` 换根页或压入下一页 | ViewModel 解析出的定义要有人打开 | 7 |
| `Documentations/Guides/TuistDevelopment.md` | 修改 | 在 Xcode 里编也会先下载框架 | 原文说要先手动跑命令 | 7 |

## 架构图

改了什么：

```text
RuntimeViewerPrecompiledLibraries/SourceEditor/
  PinnedRelease.txt                     macOS, 27.2.0-alpha.2          (unchanged)
+ PinnedRelease-iOS.txt                 iOS, 26.6.10
  Frameworks/<Name>.framework           macos-arm64 slices             (unchanged)
+ Frameworks-iOS/iphoneos/              ios-arm64 slices
+ Frameworks-iOS/iphonesimulator/       ios-arm64-simulator slices

RuntimeViewerUsingAppKit.xcodeproj
~ RuntimeViewerSourceEditorBridge.framework      macosx -> macosx + iphoneos + iphonesimulator (SDKROOT = auto)
~   SourceEditorBridging                         per-platform members; macOS-only ones under #if os(macOS)
~   SourceEditorBridgeFactory                    picks the platform's bridge
~   SourceEditorBridge                           #if os(macOS)
~   CommentDecorationController, LineEndTagController, InlineExpansionView    #if os(macOS)
~   SemanticNodeTypeAdjuster, SymbolOccurrenceProvider,
~   SourceModelDeclarationShortCircuitOverride   shared by both platforms
~   ReadingStateCache<ReadingState>              folds + scroll on macOS, contentOffset on iOS
+   phase "Fetch SourceEditor Frameworks"       first phase, FetchSourceEditorScript.sh --platform <built platform>
+   UIKitSourceEditorBridge                      #if os(iOS); fontTheme, edit-menu items
+   SystemMonospacedFontTheme                    #if os(iOS), SF Mono for every font
+   ReadOnlySourceEditorView                     #if os(iOS), no software keyboard
  RuntimeViewerUsingAppKit (macOS app)
~   Content/ContentSourceEditorViewController    uses SourceEditorSourceConversion
-   Content/SourceEditorThemeConversion          moved to RuntimeViewerAppUI

RuntimeViewerPackages
  RuntimeViewerAppUI
+   Theme/SourceEditorThemeConversion            moved here, NSUIColor / NSUIFont
+   Content/SourceEditorSourceConversion         language identifier, semantic runs
  RuntimeViewerSettings
~   SourceEditorFrameworks                       builds on iOS, shallow bundle layout
  RuntimeViewerSettingsUI
~   Components/EditorSettingsView                builds on iOS, lists 4 options there
~   SettingsViewController (iOS)                 + "Editor" page when the frameworks are embedded

RuntimeViewerUsingUIKit.xcodeproj
~ RuntimeViewerUsingUIKit (iOS app)              + bridge dependency, + 2 embed phases, + RUNTIME_VIEWER_SOURCE_EDITOR
+   Content/ContentSourceEditorViewController
+   Content/SourceEditorBridgeProvider
+   Content/SourceEditorBridging+Settings
~   Content/ContentCoordinator                   picks the pane; follows SelectionRoute.open
  RuntimeViewerUsingUIKit-JB, RuntimeViewerUsingVision    (unchanged: no flag, UITextView)
```

iOS 上一页内容怎么显示、框架怎么进 App：

```text
ContentCoordinator, route .root(object)
└─ sourceEditorBridgeProvider.isAvailable
   ├─ true  → ContentSourceEditorViewController(ContentTextViewModel)
   │    output.interface ─► SourceEditorSourceConversion.semanticRuns / languageIdentifier
   │                        └─► bridge.setSource(text, language, semanticRanges, nodeTypeNames)
   │                            └─► input.interfaceDisplayed
   │    ContentTextRenderer.theme ─► SourceEditorThemeConversion.themeDictionary(...)
   │                                 └─► bridge.applyTheme / applyBackgroundColor
   │    observe settings.editor ─► bridge.applyDisplayOptions(from:)
   │    find bar button ─► bridge.showFindInterface(...) ─► UIFindInteraction
   └─ false → ContentTextViewController (UITextView, unchanged)

FetchSourceEditorScript.sh --platform ios
└─► Frameworks-iOS/$(PLATFORM_NAME)/<Name>.framework
    ├─► bridge: FRAMEWORK_SEARCH_PATHS[sdk=iphone*][arch=arm64*]
    └─► iOS app phase "Embed SourceEditor Frameworks" ─► App/Frameworks (+ codesign)
```

Jump to Definition（第 7 步）：

```text
tap a word ─► SourceEditorView selects it ─► EditingTextMenu.showEditingTextMenu()
└─► editorDelegate.additionalMenuItems(_:for:)                       UIKitSourceEditorBridge
    └─► SourceEditorBridgeLookup.characterRange(of: token range)    (insertion point → its token)
        └─► navigationDelegate.sourceEditorBridge(_:menuActionsForTokenIn:)
            └─► ContentInterface.linkedRuntimeObject(at:)           ContentSourceEditorViewController
                └─► [MenuItem "Jump to Definition"] ─► PlaygroundMenuItem (shown once installMenuHandler(on:) ran)
"Jump to Definition" ─► jumpToDefinitionRelay ─► ContentTextViewModel input.runtimeObjectClicked
└─► interfaceProvider (indexes the object's image first when needed; delayedLoading → spinner)
    └─► selectionRouter.trigger(.open(object, in: .focusedTab, …))
        └─► ContentCoordinator, documentState.routeSignal
            ├─ only the placeholder → .root / .rootHighlighting
            └─ otherwise            → .next / .nextHighlighting (push)
```

## 详细设计

### 桥接的公开协议

macOS 的调用点不变；iOS 上同名成员换成 UIKit 类型，macOS 独有的成员不存在。

```swift
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@objc(RuntimeViewerSourceEditorBridging)
public protocol SourceEditorBridging: NSObjectProtocol {
    init()

    #if os(macOS)
    var editorView: NSView { get }
    var navigationDelegate: SourceEditorBridgingNavigationDelegate? { get set }
    #else
    var editorView: UIView { get }
    var navigationDelegate: SourceEditorBridgingNavigationDelegate? { get set }   // step 7, iOS's own protocol
    #endif

    var minimapLandmarkIconProvider: SourceEditorBridgingMinimapLandmarkIconProvider? { get set }

    /// On iOS `commentDecorations` is ignored: the decorations need the framework's folding,
    /// which its UIKit build does not have.
    func setSource(
        _ source: String,
        languageIdentifier: String,
        semanticRanges: [NSValue],
        semanticNodeTypeNames: [String],
        commentDecorations: SourceEditorBridgingCommentDecorations?,
        restoresScrollPosition: Bool
    )

    /// On iOS `showsFoldingRibbon`, `showsStickyHeaders`, `showsScopeGuides` and `showsInvisibles`
    /// are ignored: the framework's UIKit build has no folding ribbon, sticky headers or scope
    /// guides, and invisibles need SF Mono bundled with the app.
    func applyDisplayOptions(
        showsLineNumbers: Bool,
        showsFoldingRibbon: Bool,
        showsStickyHeaders: Bool,
        showsMinimap: Bool,
        showsScopeGuides: Bool,
        showsInvisibles: Bool,
        showsMarkSeparators: Bool,
        showsInsertionPoint: Bool
    )

    #if os(macOS)
    func applyBackgroundColor(_ backgroundColor: NSColor)
    func applyTheme(name: String, dictionary: NSDictionary, fontSizeModifier: Int, lineNumberFont: NSFont)
    #else
    func applyBackgroundColor(_ backgroundColor: UIColor)
    func applyTheme(name: String, dictionary: NSDictionary, fontSizeModifier: Int, lineNumberFont: UIFont)
    #endif

    /// On iOS this presents the system find navigator (`UIFindInteraction`) with `query` as its
    /// search text; `pattern` and `isCaseSensitive` are macOS-only and ignored.
    func showFindInterface(query: String, pattern: SourceEditorBridgingFindPattern, isCaseSensitive: Bool)

    #if os(macOS)
    func applyCommentTagAppearance(_ appearance: SourceEditorBridgingCommentTagAppearance)
    func applyTopContentInset(_ topInset: CGFloat)
    func revealCharacterRange(_ characterRange: NSRange)
    func showInlineExpansion(/* unchanged */)
    func hideInlineExpansion(identifier: String)
    func isInlineExpansionShown(identifier: String) -> Bool
    func showLineEndTags(_ tags: [SourceEditorBridgingLineEndTag])
    #endif
}
```

- `SourceEditorBridgingMinimapLandmarkIconProvider` 的返回值同样按平台：macOS `NSImage?`，iOS `UIImage?`（桥接取 `cgImage` 交给框架）。iOS 的 App 第一版不设图标提供者，标签照框架的规则「没有提供者就不建」；后续项。
- iOS 版的导航委托与菜单项（第 7 步）与 macOS 的导航委托同名、各自只在一个平台声明：

  ```swift
  #if !os(macOS)
  @objc(RuntimeViewerSourceEditorBridgingNavigationDelegate)
  public protocol SourceEditorBridgingNavigationDelegate: NSObjectProtocol {
      func sourceEditorBridge(_ bridge: SourceEditorBridging, menuActionsForTokenIn characterRange: NSRange) -> [SourceEditorBridgingMenuAction]
  }

  @objc(RuntimeViewerSourceEditorBridgingMenuAction)
  public final class SourceEditorBridgingMenuAction: NSObject {
      public let title: String
      public let handler: () -> Void
      public init(title: String, handler: @escaping () -> Void)
  }
  #endif
  ```

- macOS 的 `SourceEditorBridgingNavigationDelegate`、`SourceEditorBridgingCodeFoldingCommands`、`SourceEditorBridgingCommentTagAppearance`、`SourceEditorBridgingLineEndTag`、行内展开的两个类型整个包进 `#if os(macOS)`；`SourceEditorBridgingCommentDecorations`、`SourceEditorBridgingFindPattern`、`SourceEditorBridgingLandmarkKind`、注释的两个样式枚举两边都编（只用 Foundation）。
- 为什么不加公开的平台别名：桥接不链接 UIFoundation，再声明一组 `NSUIColor` 式的公开别名会让 App 同时看到三家的同名别名；按平台各写一份只多四个成员，且不引入新名字。照 Apple 自己的跨平台 API（同一个名字在 AppKit 与 UIKit 上各自声明）。

### iOS 的桥

```swift
#if os(iOS) && arch(arm64) && canImport(SourceEditor)
internal import SourceEditor
internal import SourceModel
internal import SourceModelSupport
import UIKit

final class UIKitSourceEditorBridge: NSObject, SourceEditorBridging {
    private let sourceEditorView = ReadOnlySourceEditorView(frame: .zero)
    private let gutter = SourceEditorGutter()
    nonisolated(unsafe) private static var readingStates = ReadingStateCache<Int>()  // shared by every iOS bridge
    var editorView: UIView { sourceEditorView }
    // setSource: new SourceEditorDataSource(usingMutableString:language:formattingOptions:) per text,
    // the same SemanticNodeTypeAdjuster and declaration short circuit as macOS, then scrolls back to
    // the cached line with scrollToLine once the lines are laid out; every later layout records the
    // line a tenth of the way down, where scrollToLine puts its line.
    // applyTheme: SourceEditorTheme(name:dictionary:fontSizeModifier:), colorTheme = theme and
    // fontTheme = SystemMonospacedFontTheme(base: theme) (step 7; setTheme(_:) before), then
    // gutter.lineNumberFont = lineNumberFont and enableLineNumbers() again (Sample:134, 140–141).
    // applyDisplayOptions: gutter on/off, installMinimap()/uninstallMinimap() guarded by
    // isMinimapShown, show/hideMarkSeparators(), hideCursorWhenEditingDisabled = !showsInsertionPoint.
    // showFindInterface: findInteraction.searchText = query; presentFindNavigator(showingReplace: false).
    // additionalMenuItems(_:for:): the token's UTF-16 range → navigationDelegate → MenuItem(name:handler:);
    // init calls PlaygroundMenuItem.installMenuHandler(on: sourceEditorView) once (step 7).
}

final class ReadOnlySourceEditorView: SourceEditorView {
    // No software keyboard for a text that cannot be edited; the view still becomes first
    // responder, which the find interaction and the selection need.
    override var inputView: UIView? { UIView(frame: .zero) }
}
#endif
```

- 阅读位置：macOS 的缓存键与规则不变（按显示过的文本记，`restoresScrollPosition` 为假时不恢复）。iOS 存行号而不是 `contentOffset`：换数据源会把偏移与内容高度清零，要等布局完成才回来，`scrollToLine` 则会自己补足高度。iOS 每个内容页一个桥、页面弹出时桥就释放，所以缓存所有 iOS 桥共用一份，且在每次布局完成（滚动也会触发）时记录；记的是视图十分之一高处的那一行，正是 `scrollToLine` 放置目标行的位置，往返不漂移。
- `ReadOnlySourceEditorView` 压键盘的写法是推测（前期调研第 5 条）；第 4 步编完、第 6 步在模拟器上验证，不成立就改用别的办法（例如框架的 `isInteractive`）。

### 两端共用的值

```swift
// RuntimeViewerAppUI/Content/SourceEditorSourceConversion.swift
public enum SourceEditorSourceConversion {
    /// `"swift"`, `"objc"` or `"cpp"`.
    public static func languageIdentifier(for kind: RuntimeObjectKind, interfaceLanguage: RuntimeInterfaceLanguage?) -> String
    /// UTF-16 ranges into the string, and the node type of each, parallel.
    public static func semanticRuns(of semanticString: FrozenSemanticString) -> (ranges: [NSValue], nodeTypeNames: [String])
}

// RuntimeViewerAppUI/Theme/SourceEditorThemeConversion.swift (moved, same members)
public enum SourceEditorThemeConversion {
    public static func syntaxColorKey(for semanticType: SemanticType) -> String
    public static func themeDictionary(
        from themeProfile: ThemeProfile,
        basedOn baseTheme: NSDictionary,
        baseThemeDimming: UnfocusedEditorPaneDimming.ColorScheme?
    ) -> NSDictionary?
}
```

- 语言标识的规则照搬 macOS 的 `languageIdentifier(for:interfaceLanguage:)`：要的是 Swift 接口就 `swift`，否则 Swift 对象 `swift`、ObjC 与 C `objc`、C++ `cpp`。`interfaceLanguage` 从 `ContentInterface` 取（实现时核对它是否带着；没有就改成 `init(interface:objectKind:interfaceLanguage:)`）。
- 主题转换的颜色字符串：AppKit 下保持现在 `NSColor` 的换算；UIKit 下取 sRGB 分量写成同样的 `"r g b a"` 格式。字体照旧写 `"<PostScript 名> - <字号>"`；iOS 上系统等宽字体的 PostScript 名能否被框架的 `UIFont(name:size:)` 解析是**推测**，第 3 步写测试时核对，不成立就在转换里对系统等宽字体写框架认得的名字。

### 设置

```swift
// RuntimeViewerSettings/SourceEditorFrameworks.swift
public enum SourceEditorFrameworks {
    public enum BundleLayout { case versioned, shallow }   // macOS, iOS
    /// `<frameworks>/<Name>.framework/Versions/A/<Name>` or `<frameworks>/<Name>.framework/<Name>`.
    static func binaryURL(forFrameworkNamed name: String, in frameworksURL: URL, layout: BundleLayout) -> URL
    public static var availability: Availability { get }   // now on iOS too
}
```

- iOS 的 Editor 页只列四项，写在 `EditorSettingsView` 里用 `#if os(macOS)` 包住其余五项；可用性说明的文字在 iOS 上不出现（不可用时整页不注册）。

## 替代方案考量

- **两端都退回 26.6.10，只留一个 pin**：否。macOS 会丢掉 27 线上的修复——行内展开的关闭按钮在 macOS 27 SDK 下点不了（`27.2.0-alpha.1`），换回来就是回归。用户定了 iOS 单钉。
- **等重建版把 UIKit 合进 27 线再接**：否。27 线停工，0014 也把它写成非目标，等不到日期。将来合成一个 pin 是后续项。
- **另建一个 iOS 专用的桥接 target**：否。四个逻辑文件要么复制、要么拆成第三个 target；同名模块在两个 target 里还会让两边的 App 各 import 一份。一个 `SDKROOT = auto` 的多平台 target 有现成先例（`RuntimeViewerMobileServer`）。
- **iOS App 直接 import SourceEditor、不经桥接**：否。`UIKitSPI.h` 带进一批 UIKit 私有声明（前期调研第 6 条），和 UIFoundation 钉的版本会不会冲突没验证；经桥接 `internal import` 与 macOS 一致，也让「没下载框架就退回 `UITextView`」只靠一个 `isAvailable`。
- **用 `canImport(RuntimeViewerSourceEditorBridge)` 区分 iOS 版与越狱版**：否。两者共用 `Debug-iphoneos` 产物目录，iOS 版编过之后越狱版也能 import 到桥接模块，链接才失败——与 AGENTS.md 里 x86_64 那条陷阱同理。
- **把 iOS 的框架也放进 `Frameworks/` 的子目录**：否。Fetch 整体替换 `Frameworks/`（`FetchSourceEditorScript.sh:111–112`），两个平台会互相删；放在旁边的 `Frameworks-iOS/` 让 macOS 的一切路径不变。
- **第一版就做点击跳转**：否。iOS 没有跟随 `SelectionRoute` 的代码，点中了不会跳；接上它属于愿景第四步，到时两种内容页一起接。（后改：用户在实现后要了跳转，第 7 步只让内容协调器接 `.open`，不等第四步。）
- **跳转用长按、双击或 ⌘-点击触发**：否。点一下本来就弹出编辑菜单，菜单要的额外项框架已经在问委托，加一项最省；用户在几种触发方式中选了它。
- **App 自带 SF Mono 字体文件、按名字找**：否。涉及字体授权；系统的 `monospacedSystemFont` 本身就是 SF Mono，用字体主题直接给字体对象即可。
- **构建时下载失败就让构建失败**：否。没有 `gh` 或私有仓库权限的检出（例如外部贡献者）也要能编，照旧退回内置文本视图；发版的 `ArchiveScript.sh` 自己会检查。
- **第一版就做注释标签（只画不折叠）**：否。iOS 的 `ContentTextViewModel` 不取注释结构，放开它属于第四步；1025 行的 `CommentDecorationController` 还要改坐标、外观与滚动监听。

## 影响

### 用户可见变化

- iOS 普通版（iPhone、iPad）的内容区变成 Xcode 风格的编辑器：行号、语法与语义着色、设置里的主题，可选小地图、MARK 分隔线、插入点。
- 点一个标识符，同名的其他出现一起高亮；切到别的对象再回来，回到上次读到的位置。
- 内容页导航栏右侧多一个放大镜按钮，打开系统查找；接了硬件键盘时 ⌘F、⌘G 可用。
- Settings 多一页「Editor」，列上面四项。
- 原来 `UITextView` 能选中文字、拷贝；SourceEditor 里点一下会选中单词并弹出「拷贝 / 全选」菜单，不弹键盘（iPhone 模拟器上看过）。
- 点在类型名上，菜单里多一项「Jump to Definition」，选了压入定义页，返回键回来；目标所在镜像还没建索引时要先建，导航栏放大镜旁转圈等它（跳进 UIKitCore 在 Debug 模拟器上约一分钟，Foundation 的类几秒）。
- 字体是 SF Mono，与 macOS 一致。
- 长行在窄屏上自动折行，续行缩进对齐（UIKit 版框架的默认行为）。
- 越狱版与 visionOS 不变。

### 可发现性

- 内容区直接换，不设开关，与 macOS 的 0072 一致（0072 删掉了「用 SourceEditor」开关）。
- 显示选项的默认值沿用 `Settings.Editor` 现有的默认值，与 macOS 相同（小地图默认关）。

### 数据与配置兼容

- 不新增持久化的设置：Editor 页的四项本来就在 `Settings.Editor` 里，iOS 只是开始读它们。`accessPersistedValues()` 与 `SettingsPersistenceTests` 不用改。
- 阅读位置只在内存里，不持久化。

### 平台与最低版本

- iOS 版的最低版本本来就是 iOS 18.0，与框架一致，不变。
- 只有 arm64：真机与 Apple 芯片 Mac 上的模拟器用 SourceEditor；模拟器通用构建的 x86_64 切片退回 `UITextView`。
- macOS 不变。

### 发布

- 不需要新的权限、entitlement 或隐私清单条目。
- 在 Xcode 里编 macOS 或 iOS 版，桥接都会先下载钉住的框架（要 `gh` 已登录且有私有仓库的权限）；下不了只报 warning。
- 发版：`release.yml` 的取框架一步多下 26.6.10 的四个 zip（约 69 MB），每次发版附带的 iOS 模拟器版会带上重建版的四个框架，体积增加。macOS 的公证、Sparkle 不受影响。
- iOS 真机版的签名：框架由 App 的嵌入脚本签；真机版目前不在发版流程里。

## 落地步骤

1. **下载与嵌入两个 pin**（已完成）—— 改动地图里的 `PinnedRelease-iOS.txt`、`.gitignore`、`FetchSourceEditorScript.sh`、`UpdateSourceEditorScript.sh`、`EmbedSourceEditorFrameworks.sh`、`RunScript.sh`、`TuistScript.sh`、`ArchiveScript.sh`、`release.yml`
   - 行为：`fetchWithPlatformIOSPutsDeviceAndSimulatorSlicesUnderFrameworksIOS`
   - 行为：`fetchWithPlatformMacOSLeavesFrameworksIOSUntouched`
   - 行为：`fetchSkipsAPlatformWhoseMarkerMatchesItsPin`
   - 行为：`embedPicksFrameworksByPlatformName`
   - 行为：`embedFailsWhenFrameworksIOSHoldsAnotherPin`
   - 行为：`updateWithPlatformIOSStaysOnThe26Line`
   - 验证：`RunScript.sh --no-launch` 照旧编过；手动跑 Fetch 的三种 `--platform` 与 `--dry-run` 的 Update。
2. **桥接框架改成双平台（还没有 iOS 实现）**（已完成）—— 桥接 xcconfig、Tuist 描述、`SourceEditorBridging.swift`、`SourceEditorBridgeFactory.swift`、四个只在 macOS 编的文件、三个共用的逻辑文件、`ReadingStateCache.swift`
   - 行为：`macOSBridgeTestsPassUnchanged`
   - 行为：`bridgeBuildsForIPhoneOSAndSimulatorWithAndWithoutFrameworks`
   - 行为：`simulatorX86SliceCompilesOutAndReportsUnavailable`
   - 行为：`readingStateCacheRestoresTheStateOfTheTextItWasRecordedFor`
   - 验证：`./TuistScript.sh check` 通过；`RuntimeViewerPrecompiledLibraries/SourceEditor/AGENTS.md` 要求守卫改动用同一 DerivedData 连编两次 Release universal（半小时级，跑之前先说一声）。
3. **两端共用的值下沉到 AppUI 与 Settings**（已完成）—— `SourceEditorThemeConversion` 搬家、`SourceEditorSourceConversion`、macOS 控制器改用它、`SourceEditorFrameworks`、三个新测试文件
   - 行为：`themeDictionaryMatchesTheMacOSConversion`
   - 行为：`semanticRangesCountUTF16OutsideTheBasicPlane`
   - 行为：`languageIdentifierIsSwiftForAGeneratedSwiftInterfaceOfAnObjCObject`
   - 行为：`languageIdentifierIsCppForCPlusPlusObjects`
   - 行为：`shallowLayoutBinaryURLHasNoVersionsDirectory`
   - 验证：`RuntimeViewerAppUITests` 与 Settings 测试全过；macOS App 编过。
4. **iOS 的桥：`UIKitSourceEditorBridge` 与 `ReadOnlySourceEditorView`**（已完成）—— 两个新文件、Factory 的 iOS 分支
   - 行为：`iOSBridgeAppliesSemanticRunsThroughTheSharedNodeTypeAdjuster`
   - 行为：`iOSBridgeReappliesLineNumbersAfterATheme`
   - 行为：`iOSBridgeInstallsTheMinimapOnce`
   - 行为：`iOSBridgeIgnoresTheOptionsUIKitDoesNotHave`
   - 验证：只编译（iOS 真机与模拟器，Debug 与 Release）；iOS 没有能跑的测试宿主，上面的行为在第 6 步的模拟器验证里看。
5. **iOS App 接入**（已完成）—— iOS 工程文件、三个新文件、`ContentCoordinator.swift`、`EditorSettingsView.swift`、`SettingsViewController.swift`
   - 行为：`iOSContentPaneUsesSourceEditorWhenTheBridgeIsAvailable`
   - 行为：`iOSContentPaneFallsBackToTextViewWithoutFrameworks`
   - 行为：`iOSContentPaneReportsInterfaceDisplayedAfterSetSource`
   - 行为：`editorSettingsPageAppearsOnIOSOnlyWithEmbeddedFrameworks`
   - 行为：`jailbrokenAndVisionOSBuildsDoNotLinkTheBridge`
   - 验证：iOS 版真机与模拟器编过（有框架、没框架各一次）；越狱版（`BuildJailbrokenIPAScript.sh`，只产出 ipa、不装机）与 visionOS 编过；macOS 包测试与 `RunScript.sh --no-launch` 照旧。
6. **文档与验收**（已完成）—— 三份 AGENTS.md、愿景、索引
   - 行为：`readOnlyTapDoesNotShowTheKeyboard`（模拟器）
   - 行为：`findButtonPresentsTheSystemFindNavigator`（模拟器）
   - 验证：在 iPhone 与 iPad 模拟器上看效果——**要用户另外同意才能启动模拟器**；看过后登记结论。

7. **范围扩展：构建时下载、SF Mono、Jump to Definition**（已完成）—— 改动地图里标 7 的各行
   - 行为：`fetchPhaseRunsFetchForThePlatformBeingBuilt`
   - 行为：`fetchPhaseWarnsAndSucceedsWhenTheDownloadFails`
   - 行为：`iOSBridgeDrawsEveryThemeFontInTheSystemMonospacedFont`
   - 行为：`tapMenuOffersJumpToDefinitionForALinkedToken`
   - 行为：`tapMenuOnAnInsertionPointUsesTheTokenAroundIt`
   - 行为：`jumpToDefinitionPushesTheDefinitionAndBackReturns`
   - 行为：`contentPaneShowsASpinnerWhileItLoads`
   - 验证：iOS 模拟器版与 macOS App 编过；macOS 桥接测试；`./TuistScript.sh check`；iPhone 模拟器上看字体、菜单、跳转与返回。

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章**：两个 pin 的布局与守卫写进 `RuntimeViewerPrecompiledLibraries/SourceEditor/AGENTS.md`，iOS 内容页写进 `RuntimeViewerUsingUIKit/AGENTS.md`；预计不另写实现说明。
- **有没有引入新术语**：预计没有。

### 后续项（不在本篇）

- 长按菜单、在新标签打开、交叉引用；`UITextView` 内容页（越狱版、visionOS）的跳转；其余 selection route（愿景第四步）。
- 第一次跳进还没建索引的大镜像要等很久（UIKitCore 在 Debug 模拟器上约一分钟）：耗时在引擎给镜像建索引，与本篇无关。
- iOS 的注释标签（先放开 `ContentTextViewModel` 在 iOS 上的取数，再移植 `CommentDecorationController`）。
- iOS 的 Transformer 设置不作用于内容区（`ContentTextViewModel.swift:190–221` 的 `#else` 分支）。
- 小地图的地标图标（`SourceEditorLandmarkIcon` 下沉到 AppUI，iOS 用 UIKitPlus 的 `NSIcon`）。
- 不可见字符（自带 SF Mono 的授权问题）。
- 重建版 27 线有了 UIKit 后合成一个 pin；越狱版要等重建版带 arm64e 切片。
- ~~越狱版自 0113 起链接不了：AppKitPlus-Release 的 `UIKitPlus.xcframework` 没有 arm64e 切片（与本提案无关，调研时发现）。~~ 已另行修好：AppKitPlus 0.24.1 的 UIKitPlus 带 arm64e 切片，RuntimeViewer 把下限抬到 0.24.1（分支 `fix/jailbroken-uikitplus-arm64e`）。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-11-28 | Created as Draft | 用户要给 iOS 版接入 SourceEditor。调研发现重建版的 UIKit 层只在 26.6 线（最新 26.6.10），macOS 钉的 27.2.0-alpha.2 没有 iOS 切片；框架只有 arm64。 |
| 2026-11-28 | iOS 单钉 26.6.10，macOS 不动 | 用户定。两端都退回 26.6.10 会让 macOS 丢掉 27 线的修复；等 27 线合 UIKit 没有日期。 |
| 2026-11-28 | 越狱版与 visionOS 先不接 | 用户定。越狱版是 arm64e，框架没有这个切片；visionOS 上游不支持。两者照旧用 `UITextView`。 |
| 2026-11-28 | 点击跳转、注释标签移出第一版 | 调研发现 iOS 没有任何代码跟随 `SelectionRoute`，`ContentTextViewModel` 在 iOS 上也不取注释结构；两者都属于愿景第四步的放开平台限定，放在这里做会和那一步重叠。 |
| 2026-11-28 | 不做不可见字符 | 框架画不可见字符要 App 自带 SF Mono 三个字重，缺了会崩，自带又涉及字体授权；另议。 |
| 2026-11-29 | Accepted | 用户批准，开始实现；同时同意第 6 步在 iPhone 与 iPad 模拟器上启动 App 看效果。 |
| 2026-11-29 | In Progress；第 1 步完成 | `FetchSourceEditorScript.sh` 每个平台在自己的子 shell 里取，子 shell 自己开 errexit：放在 `\|\|` 左边时 bash 会在里面关掉 errexit，`ditto`、`mv` 失败也不会停。`ArchiveScript.sh` 带 `--include-ios-simulator` 时在 macOS 归档之前就取 iOS，缺 iOS 的框架在长时间的归档之前就停。实测：两个平台各取一次、`--check` 前后退出码 2 与 0、嵌入脚本对模拟器与 macOS 拷贝成功、标记过期与不支持的平台都报错退出 1；iOS 两片分别是 `IOS` 与 `IOSSIMULATOR` 平台、arm64、minos 18.0。 |
| 2026-11-29 | 第 2 步完成 | 桥接单独为 `iphonesimulator`、`iphoneos`、`macosx` 各编一次都过；产物目录已有框架后再编模拟器的 arm64 + x86_64，x86_64 照旧编空。iOS 上导入 SourceEditor 模块会带出框架头文件 `PlaygroundMenuController.h` 的两条 `UIMenuController` / `UIMenuItem` 废弃警告，来自重建版、不是桥接的代码，不处理。Tuist 描述不用改：平台设置都在 xcconfig 里，`./TuistScript.sh check` 的设置接线、target 名单与 trait 都一致；它报的锁文件不符（swift-type-indexing：Tuist 0.2.0、原生 0.1.1）与本次无关，这条分支没动任何锁文件与清单。macOS 桥接测试 37 条里 35 条过，红的两条是 `SourceEditorScroller` 的滚动条自动隐藏，基线上早就红（见 0064、0072）；新增 `ReadingStateCacheTests` 三条。`ReadingStateCache` 的 macOS 状态挪成 `SourceEditorBridge.ReadingState`。同一 DerivedData 连编两次 Release universal 放到第 5 步的完整验证一起跑。 |
| 2026-11-29 | 第 3 步完成；共用值改名为 `SourceEditorSourceConversion` | 提案原写的 `SourceEditorSourceDescription(interface:objectKind:)` 以整份接口为输入，但 macOS 的宏展开片段也要从一个语义字符串算语义区间，所以改成与主题转换并列的 `SourceEditorSourceConversion.semanticRuns(of:)` 加 `languageIdentifier(for:interfaceLanguage:)`。读了重建版 26.6.10 的 `SourceEditorTheme.colorFromString` / `fontFromString`：UIKit 版用 `UIColor(red:green:blue:alpha:)` 读颜色（sRGB，不是 AppKit 版的 calibrated），用 `UIFont(name:size:)` 找字体、找不到就退回 12pt 系统等宽字体。主题的字体都是 `monospacedSystemFont`，它的名字以 `.` 开头、`UIFont(name:)` 找不到（Core Text 会换成 Times），所以 UIKit 下把它写成同字重、同斜体的 Menlo 面（`systemFontStandInName(isBold:isItalic:)`），字号照用户设置；这条在第 6 步的模拟器上确认。macOS 的未聚焦变暗（`dimmedColorTheme`）只在 AppKit 下编，iOS 只有一栏，主题转换在 UIKit 下不做变暗。包级测试：`SourceEditorFrameworksTests` 9 条、新增两组 7 条全过。**基线问题**：三份锁文件钉的 MachOSwiftSection `947d5321` 要用 MachOKitExtensions 3.3.0 之后才有的 `recordsFunctionAddressReferences`，照锁文件解析的包级与 App 构建在 `next` 上本来就编不过（记忆里记过：等 MachOKitExtensions 发版再抬锁）；所以包级测试用 `USING_LOCAL_DEPENDENCIES=1`、macOS App 用 `RuntimeViewer-Local.xcworkspace` 原地编，都过，警告全出自没改动的文件。 |
| 2026-11-29 | 第 4 步完成；iOS 的阅读位置改存第一可见行 | 读了 26.6.10 的 `iOS/SourceEditorView.swift`：换数据源时 `willReplaceDataSource()` 把 `contentOffset.y` 归零、`didReplaceDataSource()` 把 `contentSize` 清零，内容高度要等布局完成（`layoutManager(_:didFinishLayoutInContentView:)` → `updateContentSizeIfNeeded()` → 委托的 `sourceEditorViewDidFinishLayingOutLines`）才回来，所以 iOS 不存 `contentOffset`，改存 `visibleLineRange.lowerBound`，在换源后的第一次布局完成回调里用 `scrollToLine(_:column:animated:forceFullView:)` 滚回去（它会补足内容高度，代价是把那行放在离顶部十分之一视图高处）。语言与地标映射挪进共用的 `SourceEditorBridgeLookup`。只读不弹键盘靠 `ReadOnlySourceEditorView` 覆写 `inputView` 返回空视图（框架没有覆写它，只覆写了 `inputViewController`），未实测，第 6 步在模拟器上看。桥在 `iphonesimulator`、`iphoneos` 都编过，没有出自桥接代码的警告；macOS 桥接测试 84 条里只有 `SourceEditorScroller` 两条基线红。 |
| 2026-11-29 | 第 5 步完成 | iOS target 照越狱版的先例在工程文件里加编译条件（`SWIFT_ACTIVE_COMPILATION_CONDITIONS[sdk=iphone*]`）、对 AppKit 工程桥接 target 的跨工程依赖、「Embed SourceEditor Bridge」与「Embed SourceEditor Frameworks」两个阶段和 `ENABLE_USER_SCRIPT_SANDBOXING = NO`；越狱版与 visionOS 不变。iOS target 的平台里还列着 tvOS，所以桥接也声明支持 tvOS（框架不在 tvOS 的搜索路径上，桥接编空），嵌入脚本对没有框架的平台改为放行而不是报错。`ContentCoordinator` 用 `SourceEditorBridgeFactory.isAvailable` 判断而不是 provider：协调器不是主 actor 隔离的，而这只是构建期常量；iOS 的 provider 因此只负责建桥与取内置主题。Editor 设置页在 iOS 上只在 `SourceEditorFrameworks.availability` 可用时注册，只列四项。内容页的阅读位置、主题跟随外观（`registerForTraitChanges`）、设置跟随（`withObservationTracking`，照 `AppearanceController`）都在 iOS 控制器里。验证（都用 `RuntimeViewer-Local.xcworkspace`，理由见第 3 步那行）：iOS 模拟器版（arm64 + x86_64）与真机版都编过，两个产物都嵌了桥接和四个框架，模拟器的桥是两片；visionOS 编过且不碰桥接；macOS App 编过；Tuist check 的设置接线仍一致。**基线问题**：越狱版在这条分支上链接失败，缺的是 `UIKitPlus` 的符号（`NSIconColorGetColor`、`UIPLIcon`……）——AppKitPlus-Release 的 `UIKitPlus.xcframework` 只有 `ios-arm64` 切片，越狱版要 arm64e，而 `RuntimeViewerAppUI` 自提案 0113（对象图标改用 NSIcon，2026-11-28 进 next）起在 iOS 上链接它；越狱版不链接桥接，这条与本提案无关，记为后续项。 |
| 2026-11-29 | 第 6 步：iPhone 模拟器验收；iOS 阅读位置改为共用缓存 | 用户同意在模拟器上看效果。iPhone 18 Pro（iOS 27.2）模拟器上：AVKit 的 `AVPlayerViewController` 以 SourceEditor 显示，行号、主题配色、语义着色与等宽字体正常（字体不是 Times），长行自动折行；点一下选中单词、出现「拷贝 / 全选」菜单，**不弹键盘**；导航栏放大镜打开系统查找栏，所有匹配高亮；设置里出现 Editor 页、只有四项，打开 Minimap 后内容页右侧出现小地图。**阅读位置第一次验收没恢复**：每个内容页一个桥，弹出页面时桥被释放，而桥只在换下一份文本时才记录位置——iOS 的页面一份桥只显示一份文本，从来走不到那一步。改为所有 iOS 桥共用一份缓存、每次布局完成时记录，并且记「十分之一高处的那一行」而不是第一可见行（`scrollToLine` 把目标行放在那里，记第一可见行会每次重开都往上漂）；重测滚到第 22～23 行离开、重开回到第 22 行附近（长行折成几排，差一两排是行内偏差）。**iPad 没验**：唯一的 iPad 模拟器上正开着别处装的 RuntimeViewer，装上会覆盖它，留给用户决定。macOS Release universal 在同一构建目录连编两次都过，桥是 x86_64 + arm64 两片。没跑会开窗口的 AppUI 全量测试（这台是用户在用的机器），改动到的 AppUI 与 Settings 代码由新增与相关的测试组覆盖。 |
| 2026-11-29 | iPad 模拟器验收 | iPad 也验过：用户同意装到现有那台 iPad Pro 11-inch（iOS 27.2）模拟器上，横屏分栏里右侧内容区以 SourceEditor 显示，行号与着色正常，点按只选中单词、出「拷贝 / 全选」菜单，不弹键盘。越狱版链接失败用户定为另开一项去查去修，不在这条分支上做。 |
| 2026-11-29 | 实现完成，待用户看过后收尾 | 文档：SourceEditor 模块、根、iOS 与 Configurations 四份 AGENTS.md 已随代码更新；不另写实现说明，规则都在 AGENTS.md 里。没有新术语。 |
| 2026-11-29 | 范围扩展：构建时下载、SF Mono、Jump to Definition | 用户在常驻检出里看到的仍是 `UITextView`：iOS 版只能从 Xcode 编，那个检出从没下载过 iOS 的框架，桥接就悄悄编空。用户批准扩三项：桥接 target 在构建时自己下载（下不了只报 warning，不让构建失败）；字体换成 SF Mono；点一下单词弹出的菜单里加 Jump to Definition（用户在几种触发方式中选了这个），iOS 的内容协调器接住 `SelectionRoute.open`。 |
| 2026-11-29 | 第 7 步完成 | 字体：读了 26.6.10 的 `iOS/SourceEditorView.swift`，`fontTheme` 与 `colorTheme` 分开设，框架不会把字体主题转回 `SourceEditorTheme`，所以 iOS 的桥设一个包着颜色主题的 `SystemMonospacedFontTheme`；模拟器上字形从 Menlo 换成 SF Mono，粗体是 semibold。跳转：读了 `EditingTextMenu.showEditingTextMenu()`，菜单项来自 `editorDelegate.additionalMenuItems`、以 `PlaygroundMenuItem` 交给 `UIMenuController`。第一次在模拟器上菜单里没有这一项：它的动作是临时生成的选择子，`UIMenuController` 只显示第一响应者能响应的动作，要宿主调 `PlaygroundMenuItem.installMenuHandler(on:)`（`PlaygroundMenuController.m`）让视图响应，框架自己不调；桥在建视图时调一次。在已选中的词上再点一下时菜单对着一个插入点，选区为空，此时取插入点所在的 token。跳到 `UIViewController`（UIKitCore 还没建索引）要等约一分钟，`NSDictionary` 三秒内；慢在 ViewModel 先给目标镜像建索引，macOS 也走同一条路。iOS 的内容页此前没有任何加载指示，用户点了之后一分钟没反应像是坏了，所以导航栏放大镜旁加一个，绑 `delayedLoading`；`UITextView` 页不跳，没加。iOS 的协调器只接 `.open`：只有占位页时换根页，否则压入下一页。验证：iOS 模拟器版与 macOS App（Local workspace）编过，改到的文件没有警告；iPhone 模拟器上菜单出现 Jump to Definition，选了转圈、压入 `UIViewController` 页，返回回到原页；macOS 桥接测试只有 `SourceEditorScroller` 两条基线红；`./TuistScript.sh check` 全过（锁文件这次也一致），两个工程的桥接 target 都有下载阶段，构建日志里看到它跑过；`SRCROOT` 不存在时阶段只报 warning、退出 0。 |
| 2026-11-29 | 范围扩展完成，待用户看过后收尾 | 文档：SourceEditor 模块、根与 iOS 的 AGENTS.md，`TuistDevelopment.md`，愿景与索引随代码更新；仍不另写实现说明，没有新术语。 |
| 2026-11-29 | Implemented，编号 0115 | 用户看过后收尾，合进 `next`。与方案的偏离都记在前面几行，自己加的只有导航栏的加载指示（范围扩展那行）。没做的留在「后续项」，除已划掉的一条外都登记进提案索引的「暂缓的后续项」。配套文档：不另写使用指南或实现说明，规则都在三份 AGENTS.md 里。新术语：没有。 |
