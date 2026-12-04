# Draft - RuntimeViewerIntelligence：让大模型推断 ObjC 接口里的具体类型

- **状态**: Draft
- **作者**: JH
- **创建日期**: 2026-12-03
- **最后更新**: 2026-12-03
- **所属愿景**: 无
- **关联提案**: 跨项目共用的大模型配置扩展（另立仓库与提案，名字未定，见「依赖的外部组件」）
- **实现分支 / PR**: 待定
- **配套文档**: 待定 —— 落地时登记实现说明 / 使用指南的链接
- **网页版**: 同目录同名的 `.html`

## 摘要

新增一个只在 Debug 构建里出现的 `RuntimeViewerIntelligence` 模块。用户对内容区正在显示的
Objective-C 类、协议或分类发起 **Infer Types**，RV 把这个对象的 ObjC 接口、它的 Swift 对应物
的接口（有的话）以及它直接引用的协议声明打包成上下文，经
[AnyLanguageModel](https://github.com/huggingface/AnyLanguageModel) 的 `LanguageModelSession`
用 guided generation 让模型**只返回结构化结果**：哪个成员的哪个位置、推断出的类型、把握程度、
一句理由。RV 校验这些结果（成员确实存在、那个位置确实印成 `id` / `Unknown`、类型名在引擎里查得到），
然后在内容区把接口里的 `id` / `Unknown` 就地换成推断出的类型并在行尾标注。推断全部交给模型，
RV 不写启发式规则。模型由一个跨项目共用的大模型配置扩展提供（ExtensionKit 面板，像系统设置的
面板那样嵌进各 App 的设置窗口；另立仓库与提案）；它就绪之前，Debug 构建从环境变量读取要用的模型。
不对外发布：Release 构建没有入口。

## 动机

**ObjC 元数据给不出对象的具体类型。** 方法的类型编码对任何对象只记一个 `@`，于是所有对象参数和
返回值都印成 `id`；Swift 写的类（Swift 类、`@objc @implementation` 类）的 ivar 类型编码是空串，
印成 `Unknown`。macOS 27.2 AppKit 的 `NSApplicationSceneWorkspace` 就是典型
（`/Volumes/DyldSharedCaches/macOS/27.2/AppKit/ObjCHeaders/AppKit.h:4289`）：

```objc
@interface NSApplicationSceneWorkspace : NSObject <FBSWorkspaceDelegate> {
    Unknown sceneHandlers;
    Unknown underlyingWorkspace;
    Unknown bridgingSceneHandlers;
    ...
}
+ (id)shared;
- (void)registerBridgingSceneHandler:(id)registerBridgingSceneHandler;
- (void)unregisterBridgingSceneHandler:(id)unregisterBridgingSceneHandler;
@end
```

读的人只能靠属性、命名、相关的类去猜，费时，也容易猜错。

**光靠命名和属性猜会错，所以上下文必须带上 Swift 对应物。** 照属性去猜，`registerBridgingSceneHandler:`
的参数像是 `id<NSApplicationSceneHandler>`（`appkitHandler` / `uikitHandler` 的类型）。可同一个类的
Swift 接口（`/Volumes/DyldSharedCaches/macOS/27.2/AppKit/SwiftInterfaces/AppKit.swiftinterface:27841`）
写的是：

```swift
var bridgingSceneHandlers: [__C.NSApplicationSceneLifecycleHandler]?
@objc func registerBridgingSceneHandler(_: __C.NSApplicationSceneLifecycleHandler)
static func shared() -> __C.NSApplicationSceneWorkspace
```

真实类型是另一个协议 `NSApplicationSceneLifecycleHandler`，`+shared` 返回的是类本身。这是用户决定
不写启发式规则、改由模型综合所有材料来推断的直接原因，也说明喂给模型的上下文要尽量全：一份 ObjC
头文件不够。

**模型怎么接、怎么配，要能跨项目复用。** 用户还有别的项目会用到大模型，所以服务商的选择、API key、
模型选择不在 RV 里各做一套，而是做成一个所有 App 共用的 ExtensionKit 设置面板（见「依赖的外部组件」）。
RV 这一侧只消费它交出来的 `any LanguageModel`。

## 前期调研

### RV 现状（只读核对，2026-12-03 的 `next`）

- **内容区取接口**：`RuntimeViewerAppCore/Content/ContentTextViewModel.swift:20`；取接口的闭包在
  155–170 行，经 `interface(of:fetchingWith:runtimeEngine:indexingImage:)`（380 行）；显示用的
  `displayedInterfaceString(of:options:)`（414 行）与 `displayedInterface(of:runtimeObject:options:)`（466 行）
  产出 `FetchedInterface`（88 行），以 `@RxObserved interface: ContentInterface?` 发给视图。
- **单个对象的接口一律经缓存取**：`RuntimeViewerAppCore/Content/RuntimeInterfaceCache.swift:146`
  `interface(for:options:)`，选项用 `ViewModel.mergedGenerationOptions(for:)`
  （`RuntimeViewerAppCore/Base/ViewModel.swift:49`）。根 `AGENTS.md` 的开发规则第 7 条要求这样做。
- **应用自己写进接口文本的先例**：`displayedInterfaceString` 会把整段文本换成 `SemanticString { Comment(...) }`
  写的说明，`noteCommentStructure(of:)`（520 行）再给它配一份注释结构。没有「改写接口里某个 token」的现成机制。
- **成员定位在哪一行**：`RuntimeObjectInterface.declaredMembersByLineNumber()`
  （`RuntimeViewerCore/.../Search/Matching/RuntimeObjectInterface+DeclaredMembers.swift:9`）经
  `RuntimeMemberDeclarationLocator` 按「种类 + 是否 static + 名字」把 ObjC 属性、方法、ivar 对到行号；
  内容区的 `ContentInterface.declaredMemberLines`（`ContentInterface.swift:243`）就是这样算的。
- **Swift 对应物**：`RuntimeObject.counterpartKind`（`RuntimeViewerCore/.../Objects/RuntimeObject+CounterpartKind.swift:10`）
  不问引擎就能判断有没有对应物；`RuntimeEngine.counterpart(for:)`（`RuntimeEngine.swift:1693`）取出它，
  镜像没索引时返回 `nil`。用法见 `SidebarRuntimeObjectViewModel.swift:432-455`。
- **Settings › Developer**：`RuntimeViewerSettings/Settings+Developer.swift:14`，`isEnabled` 是总开关，
  消费者只读 `effective…` 属性（40、46 行）；页面 `RuntimeViewerSettingsUI/Components/DeveloperSettingsView.swift:8`，
  在 `SettingsWindowController.swift:49-53` 里 `#if DEBUG` 注册。`Developer` 是顶层属性 `developer` 下的
  值类型，往里加字段不用改 `accessPersistedValues()`。
- **Debug 菜单**：`RuntimeViewerUsingAppKit/.../App/DebugMenuController.swift:12`，Responder Debugger 在
  32–39 行的 `#if DEBUG` 里。窗口级命令照 `MainWindowController.exportInterface(_:)`（411 行）的写法走
  responder chain，焦点对象从 `documentState.editorArea.focusedPane.activeTab.currentEntry` 读，窗口的
  ViewModel 是 `MainViewModel`。
- **网络与钥匙串**：App 没开沙盒（`Configurations/RuntimeViewerUsingAppKit/Shared.xcconfig` 只开了
  hardened runtime），对外连接不需要 `network.client` entitlement。仓库里没有钥匙串封装，也没有通用的 HTTP 客户端。
- **工具栏活动**：没有「临时起一个活动」的 API；要加得新增 `ReportCategory` 和一个 tracker
  （`RuntimeViewerAppCore/Activity/ToolbarActivity.swift:11`、`RuntimeEngineActivityReporter.swift:12`）。
  第一版不做。
- **AppCore 的边界**：`AppCoreBoundaryTests` 只禁止 UI 库、AppKit / UIKit 和 UI 组件；AnyLanguageModel
  不是 UI 库。
- **swift-syntax**：`RuntimeViewerPackages/Package.resolved` 钉的是 603.0.2，预编译包 `RuntimeViewerPrecompiledLibraries/swift-syntax`
  是 603.0.1。

### AnyLanguageModel（1.4.1，2026-11-20 发布，Apache-2.0）

- 与 Apple Foundation Models 同名同义的 API（`LanguageModelSession`、`@Generable`、`@Guide`、`Tool`），
  外加多家服务商：Apple Foundation Models、Private Cloud Compute、Core ML、MLX、llama.cpp、Ollama、
  Anthropic Messages、Gemini、OpenAI Chat Completions / Responses、Open Responses。
- 云端服务商和 Ollama 都支持 guided generation，包括嵌套的 `@Generable` 类型和它们的数组。
- 最低 macOS 14 / iOS 17 / visionOS 1，`swift-tools-version: 6.3`（要 Xcode 26.4 及以上；RV 的 `next` 用 Xcode 27 构建）。
- 依赖 swift-syntax `602.0.0 ..< 605.0.0`，与 RV 的 603 相容。
- trait：`CoreML`、`MLX`、`Llama`、`AsyncHTTPClient`，默认一个都不开。**但清单的 `dependencies:` 里无条件列着**
  swift-transformers、swift-huggingface、EventSource、JSONSchema、llama.swift、mlx-swift-lm、swift-syntax、
  async-http-client、swift-http-types。**推测**：trait 关着时这些包可能仍会被解析、拉取并写进锁文件；
  **未验证**，落地第 1 步先实测（见「风险」）。

### AnyDecisionModel（0.10.0，2026-11-18 发布）

- 给出类型化的决策：是非题概率、多选一（每个选项带概率）、有序打分。可以用来在候选类型之间打分。
- **最低 macOS 26 / iOS 26**。SwiftPM 不允许最低版本更低的 target 依赖它（RV 的包是 macOS 15），
  所以它**不进 RV**。共享扩展自己的 App 可以要求 macOS 26，它适合放在那里，经 XPC 提供给各 App
  （由通用层的提案决定）。

### ExtensionKit 与系统设置（核对过的事实）

- 系统设置的每个面板都是一个 ExtensionKit 扩展：`/System/Library/ExtensionKit/Extensions/` 下有 289 个
  `.appex`，例如 `DisplaysExt.appex` 的 `EXAppExtensionAttributes.EXExtensionPointIdentifier` 是
  `com.apple.Settings.extension.ui`。
- 宿主侧用 `EXHostViewController` 显示扩展提供的界面，macOS 13 起可用。
- 用 Swift 声明扩展点（`AppExtensionPoint`、`@AppExtensionPoint.Definition`、`@AppExtensionPoint.Bind`）
  要 macOS 26；更早的系统要在宿主 bundle 里放扩展点的 plist。扩展绑定宿主的扩展点时写
  `AppExtensionPoint.Identifier(host:name:)`，要写明宿主 App 的 bundle identifier。
- **未验证**：一个扩展能不能同时被好几个宿主 App 使用。这决定共享扩展的形状，由通用层的原型去验证；
  不影响本提案 RV 一侧的结构（RV 只依赖 `any LanguageModel`）。

## 依赖的外部组件

**跨项目共用的大模型配置扩展**（名字未定，另立仓库，有它自己的提案）。用户已定的方向：

- 像系统设置的面板那样，以 ExtensionKit 扩展的形式嵌进各 App 的设置窗口。
- **所有 App 共用一个扩展**：由一个承载它的小 App 分发，服务商配置与 API key 只存一份，配一次处处生效。
- 底层各 App 用同一套接口取模型。

本提案对它只有一个要求：**交出一个 AnyLanguageModel 的 `any LanguageModel`**（无论它在 App 进程里
直接调服务商，还是经 XPC 让扩展代为调用）。在它就绪之前，RV 用环境变量指定的模型开发和试用
（`EnvironmentLanguageModelProvider`，见详细设计），就绪后换成它的客户端，并在 RV 的设置窗口里嵌入它的面板。

## 提议方案

1. **入口**：Debug 构建的 Debug 菜单里加 **Infer Types**（target 为 `nil`，走 responder chain 到
   `MainWindowController`），作用于焦点编辑栏当前标签页的对象。只对 ObjC 类、协议、分类可用；推断进行中
   置灰。Settings › Developer 的 Intelligence 开关关着时整条命令不出现。
2. **组上下文**（`IntelligenceContextBuilder`，AppCore）：
   - 对象的 ObjC 接口：经 `interfaceCache.interface(for:options:)`、用 `mergedGenerationOptions(for:)`，
     也就是内容区正在显示的那份文本，推断结果才能对回显示的行。
   - Swift 对应物的接口：`counterpartKind` 不为 `nil` 时经 `RuntimeEngine.counterpart(for:)` 取对应物，
     再经缓存取它的接口。
   - 直接引用的协议：对象遵循的协议、属性类型里出现的协议，各取 ObjC 接口，总长度设上限（默认 48 KB 文本），
     超出的按出现顺序截掉。
3. **请求模型**（`TypeInferenceService`，`RuntimeViewerIntelligence`）：一次请求一个对象，
   `LanguageModelSession(model:instructions:)` 加 `respond(to:generating: TypeInferenceResponse.self)`。
   instructions 讲清任务、输出约定（只填有证据的位置；类型用 ObjC 写法；证据不足就不填）；prompt 里放上下文。
4. **校验**（`InferredTypeValidator`，AppCore）：
   - 成员必须在对象的接口里（按 `declaredMembersByLineNumber()` 能定位到行），否则丢弃；
   - 指定的位置在那一行里必须确实印成 `id` 或 `Unknown`，否则丢弃；
   - 类型里出现的每个类名、协议名都去引擎里查；全查到的标 verified，有查不到的仍保留、标 unverified。
5. **保存**（`InferredTypeStore`，每个 `DocumentState` 一份，只在内存）：键是对象身份、接口文本的摘要、
   模型标识三者，接口或模型变了就不再命中。
6. **显示**（`InferredTypeMerger`，AppCore）：Settings › Developer 的 **Show Inferred Types** 开着、且存储里有
   这个对象的结果时，`ContentTextViewModel` 把合并后的文本交给视图：对应位置的 `id` / `Unknown` 换成推断出的
   类型，行尾追加注释 `// inferred (high): <reason>`，unverified 的写成 `// inferred, unverified (low): …`。
   关掉开关立刻恢复原文。别的行逐字节不变。
7. **模型从哪来**（`LanguageModelProviding`，`RuntimeViewerIntelligence`）：第一版只有
   `EnvironmentLanguageModelProvider`，读 `RUNTIME_VIEWER_INTELLIGENCE_PROVIDER`（`anthropic` / `openai` /
   `ollama`）、`RUNTIME_VIEWER_INTELLIGENCE_MODEL`、`RUNTIME_VIEWER_INTELLIGENCE_API_KEY`（Ollama 不要 key，另读
   `RUNTIME_VIEWER_INTELLIGENCE_BASE_URL`）。共享扩展就绪后加它的 provider，再删掉环境变量这一条。
8. **只在 Debug**：入口与设置都在 `#if DEBUG` 里；Developer 页本来就只在 Debug 注册。模块与依赖在 Release 里
   照样编译、链接（SwiftPM 不能按构建配置取舍依赖），但没有任何调用方。

### 非目标

- 对外发布、Release 构建里的入口。
- 启发式规则推断（用户定了全交给模型）。
- 推断 Swift 接口里的类型（Swift 一侧本来就有完整类型）。
- 改 MachOObjCSection 的渲染；改 Find 语料、导出、MCP、命令行工具的输出——推断结果只出现在内容区。
- 把结果存盘、跨窗口或跨启动共享。
- 一次推断整个镜像（批量），只做当前对象。
- 用交叉引用（方法里给参数发了哪些消息）当证据——作为后续项，见「暂缓」。
- 不靠模型、直接从 Swift 元数据补全 `@objc @implementation` 类的 ObjC 类型——这是确定性的改进，值得另起提案，
  与本提案互补。
- AnyDecisionModel（下限 macOS 26，交给共享扩展）。
- 共享扩展本身的实现（另立仓库与提案）。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `RuntimeViewerPackages/Package.swift` | 修改 | 加依赖 AnyLanguageModel（`from: "1.4.1"`，不开 trait）；新 product 与 target `RuntimeViewerIntelligence`；`RuntimeViewerAppCore` 依赖它；新测试 target `RuntimeViewerIntelligenceTests` | 模型调用的唯一入口 | 1 |
| 五个 `Package.resolved`（三个 workspace、`RuntimeViewerPackages`、Tuist 起步用的 Debug 那份） | 修改 | 经 `UpdatePackagesScript.sh` 写入 AnyLanguageModel 及其依赖 | 锁文件跟清单走 | 1 |
| `Tuist.swift`、`Tuist/ProjectDescriptionHelpers/LocalPackages.swift`、`Tuist/Package.swift` | 修改 | 本地包 target 清单加 `RuntimeViewerIntelligence`；需要时给 AnyLanguageModel 及其依赖配 product 类型 | 根 `AGENTS.md`：改了包的 target 要同批改 Tuist 描述，`./TuistScript.sh check` 要过 | 1 |
| `RuntimeViewerIntelligence/TypeInference/TypeInferenceRequest.swift` · `TypeInferenceRequest` | 新增 | 上下文：对象名、主接口、对应物接口、相关声明 | 与 AppCore 之间的值类型边界 | 2 |
| `RuntimeViewerIntelligence/TypeInference/TypeInferenceResponse.swift` · `TypeInferenceResponse`、`MemberTypeInference`、`InferredMember`、`InferredMemberKind`、`InferenceConfidence` | 新增 | `@Generable` 的输出结构 | 让模型只返回需要的内容 | 2 |
| `RuntimeViewerIntelligence/TypeInference/TypeInferenceInstructions.swift` · `TypeInferenceInstructions` | 新增 | instructions 与 prompt 的拼装 | 提示词集中在一处，测试能直接读 | 2 |
| `RuntimeViewerIntelligence/TypeInference/TypeInferenceService.swift` · `TypeInferenceService` | 新增 | 建 session、发请求、返回 `TypeInferenceResponse`；`@DependencyEntry` 暴露 | 推断的唯一入口 | 2 |
| `RuntimeViewerIntelligence/Models/LanguageModelProviding.swift` · `LanguageModelProviding` | 新增 | `modelIdentifier` 与 `makeLanguageModel()` | 模型来源可换：环境变量，以后换共享扩展 | 2 |
| `RuntimeViewerIntelligence/Models/EnvironmentLanguageModelProvider.swift` · `EnvironmentLanguageModelProvider` | 新增 | 读四个环境变量，造 `AnthropicLanguageModel` / `OpenAILanguageModel` / `OllamaLanguageModel` | 共享扩展就绪前的临时来源 | 2 |
| `RuntimeViewerPackages/Tests/RuntimeViewerIntelligenceTests/` | 新增 | 桩模型（实现 `LanguageModel`，返回固定内容）与服务、提示词、provider 的测试 | 不联网也能测 | 2 |
| `RuntimeViewerAppCore/Intelligence/IntelligenceContextBuilder.swift` · `IntelligenceContextBuilder` | 新增 | 经接口缓存取主接口、对应物接口、相关协议接口，按上限截断 | 上下文要带 Swift 对应物（见动机） | 3 |
| `RuntimeViewerAppCore/Intelligence/InferredTypeValidator.swift` · `InferredTypeValidator`、`ValidatedTypeInference` | 新增 | 丢掉对不上成员或位置的结果，查类型名标 verified / unverified | 不信任模型输出 | 3 |
| `RuntimeViewerAppCore/Intelligence/InferredTypeStore.swift` · `InferredTypeStore`、`InferredTypeStore.Key` | 新增 | 每个文档一份的内存存储，`@RxObserved` 发出变化 | 内容区跟着结果刷新 | 4 |
| `RuntimeViewerAppCore/Intelligence/InferredTypeMerger.swift` · `InferredTypeMerger` | 新增 | 把结果合进接口的 `SemanticString`：换类型、行尾加注释 | 就地显示 | 4 |
| `RuntimeViewerAppCore/Document/DocumentState.swift` · `DocumentState` | 修改 | 加 `lazy var inferredTypeStore` | 结果跟着文档走 | 4 |
| `RuntimeViewerAppCore/Intelligence/TypeInferenceCoordinator.swift` · `TypeInferenceCoordinator` | 新增 | 串起组上下文、请求、校验、写存储；同一对象同时只跑一次；`isRunning` 给菜单置灰用 | 让 `MainViewModel` 只发一个输入 | 4 |
| `RuntimeViewerSettings/Settings+Developer.swift` · `Settings.Developer` | 修改 | 加 `isIntelligenceEnabled`、`showsInferredTypes`（都 `@Default(false)` / `@Default(true)`）及对应 `effective…` | 总开关之下再开关 | 5 |
| `RuntimeViewerSettingsUI/Components/DeveloperSettingsView.swift` · `DeveloperSettingsView` | 修改 | 加 Intelligence 一节：两个开关、当前模型来源的说明 | 用户能开关 | 5 |
| `RuntimeViewerAppCore/Content/ContentTextViewModel.swift` · `ContentTextViewModel` | 修改 | 跟随 `inferredTypeStore` 与 `showsInferredTypes`，有结果时显示合并后的接口 | 就地显示 | 5 |
| `RuntimeViewerAppCore/Main/MainViewModel.swift` · `MainViewModel` | 修改 | 新输入 `inferTypes`、输出 `isInferringTypes`、错误经现有的提示路径给出 | MVVM-C：窗口命令进 ViewModel | 6 |
| `RuntimeViewerUsingAppKit/.../Main/MainWindowController.swift` · `MainWindowController` | 修改 | `@objc func inferTypes(_:)` 与 `validateMenuItem` 分支，`#if DEBUG` | 菜单经 responder chain 到窗口 | 6 |
| `RuntimeViewerUsingAppKit/.../App/DebugMenuController.swift` · `DebugMenuController` | 修改 | Debug 菜单加 **Infer Types**（⌃⌥⌘I），target 为 `nil` | 入口 | 6 |
| `RuntimeViewerPackages/Tests/RuntimeViewerAppCoreTests/Intelligence/` | 新增 | 上下文、校验、合并、存储、协调器的测试 | 每步先写测试 | 3–6 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记本提案 | 文档索引 | 0 |

## 架构图

改了什么：

```text
RuntimeViewerPackages
  RuntimeViewerAppCore
    Content/ContentTextViewModel            ~ shows merged interface when results exist and switch is on
    Document/DocumentState                  ~ + inferredTypeStore
    Main/MainViewModel                      ~ + input inferTypes, output isInferringTypes
  + Intelligence/IntelligenceContextBuilder   ObjC interface + Swift counterpart + adopted protocols
  + Intelligence/InferredTypeValidator        member / position / type-name checks
  + Intelligence/InferredTypeStore            per document, in memory
  + Intelligence/InferredTypeMerger           SemanticString rewrite, trailing "// inferred" comment
  + Intelligence/TypeInferenceCoordinator
        │ depends on
        ▼
+ RuntimeViewerIntelligence
  + TypeInferenceService  ──►  AnyLanguageModel.LanguageModelSession (+ @Generable response)
  + LanguageModelProviding
      + EnvironmentLanguageModelProvider     until the shared extension exists
      · SharedExtensionLanguageModelProvider later step
  RuntimeViewerSettings
    Settings.Developer                      ~ + isIntelligenceEnabled, showsInferredTypes
  RuntimeViewerSettingsUI
    DeveloperSettingsView                   ~ + Intelligence section
RuntimeViewerUsingAppKit
  DebugMenuController                       ~ + Infer Types (DEBUG)
  MainWindowController                      ~ + inferTypes(_:) (DEBUG)

+ AnyLanguageModel 1.4.1 (third party, no traits)

External, separate repository and proposal
  Shared language model extension (name TBD)
    ExtensionKit settings pane hosted in every app's settings window
    one extension for all apps: provider configuration and API keys stored once
```

一次推断的流程：

```text
Debug ▸ Infer Types
└─ MainWindowController.inferTypes(_:)
   └─ MainViewModel.Input.inferTypes
      └─ TypeInferenceCoordinator.inferTypes(for: focusedObject)
         ├─ IntelligenceContextBuilder.makeRequest(for:)
         │  ├─ interfaceCache.interface(for: object, options: mergedGenerationOptions(for: object))
         │  ├─ runtimeEngine.counterpart(for: object)
         │  │  └─ interfaceCache.interface(for: counterpart, options: mergedGenerationOptions(for: counterpart))
         │  └─ interfaceCache.interface(for: adoptedProtocol, …)   bounded by total size
         ├─ TypeInferenceService.inferTypes(for: request)
         │  └─ LanguageModelSession.respond(to: prompt, generating: TypeInferenceResponse.self)
         ├─ InferredTypeValidator.validate(response, against: interface, engine: runtimeEngine)
         └─ documentState.inferredTypeStore.record(validated, for: key)

ContentTextViewModel   (store or showsInferredTypes changes)
└─ InferredTypeMerger.merge(validated, into: interface) ─► ContentInterface ─► view
```

## 详细设计

### `RuntimeViewerIntelligence` 的公开类型

```swift
import AnyLanguageModel

public struct TypeInferenceRequest: Sendable, Hashable {
    public struct Declaration: Sendable, Hashable {
        /// What the text is, as the prompt names it: "NSApplicationSceneWorkspace (Objective-C)".
        public var title: String
        public var text: String
        public init(title: String, text: String)
    }

    /// The object whose `id` / `Unknown` positions are to be inferred, by its displayed name.
    public var subjectName: String
    /// The Objective-C interface the content pane shows for it.
    public var subject: Declaration
    /// The Swift counterpart's interface, when the object has one.
    public var counterpart: Declaration?
    /// Declarations the subject refers to, most relevant first, already cut to the size limit.
    public var relatedDeclarations: [Declaration]

    public init(subjectName: String, subject: Declaration, counterpart: Declaration?, relatedDeclarations: [Declaration])
}

@Generable
public enum InferredMemberKind: Sendable {
    case instanceMethod, classMethod, instanceProperty, classProperty, instanceVariable
}

@Generable
public enum InferenceConfidence: Sendable {
    case low, medium, high
}

@Generable
public struct InferredMember: Sendable, Hashable {
    public var kind: InferredMemberKind
    @Guide(description: "The selector of a method, such as registerBridgingSceneHandler:, or the name of a property or an instance variable, exactly as the interface prints it.")
    public var name: String
    @Guide(description: "For a method, 0 for the return value and n for its nth argument. 0 for a property or an instance variable.")
    public var position: Int
}

@Generable
public struct MemberTypeInference: Sendable, Hashable {
    public var member: InferredMember
    @Guide(description: "The inferred type in Objective-C spelling, such as NSString *, id<NSCopying>, NSArray<NSWindow *> *.")
    public var type: String
    public var confidence: InferenceConfidence
    @Guide(description: "One sentence naming the evidence, such as the Swift counterpart's declaration.")
    public var reason: String
}

@Generable
public struct TypeInferenceResponse: Sendable, Hashable {
    @Guide(description: "One entry per position the interface prints as id or Unknown that the evidence supports a more specific type for. Leave out every position the evidence does not support.")
    public var inferences: [MemberTypeInference]
}

public protocol LanguageModelProviding: Sendable {
    /// Names the model in cache keys, such as "anthropic/<model ID>".
    var modelIdentifier: String { get }
    func makeLanguageModel() throws -> any LanguageModel
}

public struct TypeInferenceService: Sendable {
    public init(provider: any LanguageModelProviding)
    public var modelIdentifier: String { get }
    public func inferTypes(for request: TypeInferenceRequest) async throws -> TypeInferenceResponse
}

extension DependencyValues {
    @DependencyEntry(liveValue: TypeInferenceService(provider: EnvironmentLanguageModelProvider()))
    public var typeInferenceService: TypeInferenceService
}
```

- `@Generable` 的枚举带关联值也能用，但第一版用平铺的 `kind` + `position`：校验时好比较，模型也少出错。
- 具体的服务商初始化参数（`AnthropicLanguageModel` 等）在第 2 步照 AnyLanguageModel 1.4.1 的源码写，
  动手前读 `claude-api` skill 定默认模型名；本提案不写死。
- `EnvironmentLanguageModelProvider` 缺变量时 `makeLanguageModel()` 抛 `EnvironmentLanguageModelProvider.ConfigurationError`，
  错误信息写明缺的是哪个变量。

### AppCore 一侧

```swift
package struct IntelligenceContextBuilder {
    package init(documentState: DocumentState)
    /// `nil` for an object that is not an Objective-C class, protocol or category.
    package func makeRequest(for object: RuntimeObject) async throws -> TypeInferenceRequest?
}

package struct ValidatedTypeInference: Sendable, Hashable {
    package var member: RuntimeDeclaredMember        // the locator's key: kind, isStatic, name
    package var position: Int
    package var type: String
    package var confidence: InferenceConfidence
    package var reason: String
    package var isTypeVerified: Bool
}

package enum InferredTypeValidator {
    package static func validate(_ response: TypeInferenceResponse,
                                 against interface: RuntimeObjectInterface,
                                 typeNameExists: (String) async -> Bool) async -> [ValidatedTypeInference]
}

package final class InferredTypeStore {
    package struct Key: Hashable {
        package var object: RuntimeObject
        package var interfaceDigest: String
        package var modelIdentifier: String
    }
    @RxObserved package private(set) var inferencesByKey: [Key: [ValidatedTypeInference]]
    package func record(_ inferences: [ValidatedTypeInference], for key: Key)
}

package enum InferredTypeMerger {
    package static func merge(_ inferences: [ValidatedTypeInference],
                              into interface: RuntimeObjectInterface) -> FrozenSemanticString
}
```

- `RuntimeDeclaredMember` 是 `declaredMembersByLineNumber()` 已有的值类型（`RuntimeViewerCore/.../Search/Matching/RuntimeDeclaredMember.swift:9`）。
- **位置怎么对到 token**：方法行里，返回值是 `-` / `+` 之后第一对括号里的类型，第 n 个参数是第 n 个
  `.function(.declaration)` 片段之后那对括号里的类型；属性行是属性特性之后、名字之前的类型；ivar 行是名字之前的类型。
  只替换文本恰好是 `id` 或 `Unknown` 的那一段。
- **改写 `SemanticString`**：第 4 步先确认 swift-semantic-string 能否按组件遍历并重建（替换一个组件、在行尾插入
  `Comment`）；能就在组件层改，新类型作为类型名组件，跳转与高亮照常；不能就退回「按行拆开、改文本、对改过的行重建组件」，
  并在决策日志里记下原因。
- **类型名查得到吗**：从类型文本里取出标识符（去掉 `*`、`id<…>`、泛型参数里的嵌套），逐个问引擎。具体用哪个查名字的
  API（Open Quickly 用的那套，或 ObjC 索引的类名、协议名表）第 3 步核对，`typeNameExists` 闭包把它与校验逻辑隔开，测试里传桩。
- **摘要**：`interfaceDigest` 取主接口文本的 SHA-256（CryptoKit），接口选项或镜像变了自然不命中。
- **并发**：`TypeInferenceCoordinator` 是 `@MainActor`，同一个 `Key` 进行中再发起直接忽略；模型请求跑在非隔离的
  `async` 函数里，结果回到主线程写存储。
- **错误**：模型或网络失败经 `MainViewModel` 现有的错误提示路径弹出，不写进存储；校验后一条都不剩时提示「没有能推断的位置」。

### 提示词的要点（第 2 步写成 `TypeInferenceInstructions`，测试固定它的关键句）

- 你在读一个 Objective-C 运行时导出的接口，`id` 与 `Unknown` 是类型信息缺失，不是真实类型。
- 有 Swift 对应物时它的类型是最强的证据；`__C.` 前缀表示 ObjC 类型，要译回 ObjC 写法（`[__C.X]` → `NSArray<X *> *`
  或 `NSArray<id<X>> *`，取决于 X 是类还是协议，相关声明里能查到）。
- 只填证据支持的位置；`confidence` 是对证据的把握；不要编造上下文里没出现过的类型名。

## 替代方案考量

- **规则式推断**（按属性类型、命名后缀、`+shared` 之类的规则猜）——否：用户定了交给模型；动机里的例子也说明命名规则会猜错。
- **自己写 Anthropic / OpenAI 的 HTTP 客户端**——否：用户指定 AnyLanguageModel，服务商可换，guided generation 现成。
- **只用 Apple 端上模型**——否：要 macOS 26 并开 Apple Intelligence，上下文窗口小（26 上约 4K token），一个大类的接口就放不下；
  经 AnyLanguageModel 它仍是可选的服务商之一。
- **在 MachOObjCSection 的渲染层加「宿主给的类型覆盖」**（类似 `swiftImportNotes`）——暂不：渲染更稳，但要给一个公开库加
  公开 API，只为一个不发布的功能；先在 App 一侧合并，若合并逻辑证明脆弱再提。
- **结果单独列在 Inspector 里，接口文本不动**——否：就地替换更贴近「读接口」的场景，用户确认采用就地替换。
- **在引擎进程（XPC service）里跑推断**——否：组上下文要用 App 的接口缓存和焦点对象，服务进程没有理由联网。
- **先用 Swift 元数据确定性补全 `@objc @implementation` 类**——不在本提案：不需要模型、结果确定，值得另起一份提案；
  做了之后这类类就不必再问模型。
- **RV 自己做服务商设置页**——否：用户要的是跨项目共用的配置扩展。
- **用 AnyDecisionModel 给候选类型打分**——不在 RV：它要 macOS 26，放到共享扩展里更合适。

## 影响

### 用户可见变化

只在 Debug 构建里：

- Debug 菜单多一项 **Infer Types**（⌃⌥⌘I）。
- Settings › Developer 多一节 Intelligence：**Enable Intelligence**、**Show Inferred Types** 两个开关，以及当前模型来源的说明。
- 内容区的 ObjC 接口在有推断结果时，`id` / `Unknown` 换成推断出的类型，行尾带 `// inferred …` 注释。

Release 构建没有任何变化。

### 可发现性

不需要被发现：只给开发时用。Intelligence 默认关；**Show Inferred Types** 默认开（总开关打开就能看到结果）。

### 数据与配置兼容

- `Settings.Developer` 的新字段都有 `@Default`，旧的 `settings.json` 照常解码。
- 推断结果只在内存里，不写盘、不进钥匙串。API key 在第一版只来自环境变量。

### 平台与最低版本

不变。入口只在 macOS；`RuntimeViewerIntelligence` 随 AnyLanguageModel 也能在 iOS 17+、visionOS 1+ 编译，
iOS 版不加入口。

### 发布

- 不需要新的 entitlement（App 没开沙盒）。公证、Sparkle 不受影响。
- **锁文件与依赖图会变**：三个 workspace（含发版用的 Distribution）的 `Package.resolved` 都会加上 AnyLanguageModel 及其依赖，
  Release 构建也会编译这个模块。规模取决于「风险」里那条实测。
- 推断时接口文本会发给所选的服务商；只在 Debug、由开发者自己打开，不涉及隐私清单。

### 风险

- **AnyLanguageModel 的重依赖可能被拉进来**：trait 关着时 MLX、llama.cpp、swift-transformers、async-http-client 等是否仍被
  解析、拉取、写进锁文件，第 1 步实测。若是，停下报告；可选的出路有：等通用层把 AnyLanguageModel 收进共享扩展、RV 只依赖
  一个轻量客户端，或者给 AnyLanguageModel 提议把这些依赖也按 trait 声明。
- **Tuist 的二进制缓存**：新的三方包要能进 Tuist 的缓存，`./TuistScript.sh check` 要过。
- **模型输出不可信**：校验只保证「对得上成员与位置、类型名存在」，不保证对；unverified 的结果照样显示，靠标注提醒。

## 落地步骤

0. **登记草案** —— 改动地图最后一行
   - 行为：`proposalIsListedInBothIndexes`
1. **依赖与空模块** —— `Package.swift`、五个锁文件、Tuist 三处
   - 先实测依赖规模：加依赖、跑 `UpdatePackagesScript.sh`、看锁文件多了哪些包；超出 AnyLanguageModel 自身与
     EventSource、JSONSchema、swift-http-types 的部分要先报告再继续。
   - 行为：`packagesResolveWithAnyLanguageModelWithoutTraits`、`appBuildsWithIntelligenceModuleLinked`、`tuistCheckPasses`
2. **推断服务** —— `RuntimeViewerIntelligence` 的六行与它的测试 target
   - 行为：`instructionsNameIdAndUnknownAsMissingInformation`、`promptContainsSubjectCounterpartAndRelatedDeclarations`、
     `promptOmitsCounterpartSectionWhenThereIsNone`、`serviceReturnsInferencesTheModelGenerates`、
     `environmentProviderBuildsAnthropicModelFromVariables`、`environmentProviderNamesTheMissingVariable`
3. **上下文与校验** —— `IntelligenceContextBuilder`、`InferredTypeValidator`
   - 行为：`contextIncludesSwiftCounterpartForObjCImplementationClass`、`contextHasNoCounterpartForPlainObjCClass`、
     `contextCutsRelatedDeclarationsAtSizeLimit`、`contextIsNilForSwiftAndCObjects`、
     `validatorDropsInferenceForMemberNotInInterface`、`validatorDropsInferenceForPositionNotPrintedAsIdOrUnknown`、
     `validatorMarksTypeWithUnknownNameUnverified`、`validatorKeepsVerifiedProtocolQualifiedType`
4. **存储、合并与协调** —— `InferredTypeStore`、`InferredTypeMerger`、`TypeInferenceCoordinator`、`DocumentState`
   - 行为：`mergerReplacesIdReturnTypeOfClassMethod`、`mergerReplacesTypeOfNthArgument`、`mergerReplacesUnknownIvarType`、
     `mergerReplacesIdPropertyType`、`mergerAppendsInferredCommentWithConfidence`、`mergerMarksUnverifiedInference`、
     `mergerLeavesOtherLinesUnchanged`、`storeMissesWhenInterfaceOrModelChanges`、`coordinatorIgnoresSecondRequestForRunningKey`
   - 用动机里的 `NSApplicationSceneWorkspace` 接口文本做测试夹具。
5. **设置与内容区** —— `Settings.Developer`、`DeveloperSettingsView`、`ContentTextViewModel`
   - 行为：`developerSettingsDecodeWithoutIntelligenceKeys`、`effectiveIntelligenceIsOffWhenDeveloperSwitchIsOff`、
     `contentShowsMergedInterfaceWhenResultsExistAndSwitchIsOn`、`contentShowsOriginalInterfaceWhenSwitchIsOff`
6. **菜单命令** —— `MainViewModel`、`MainWindowController`、`DebugMenuController`
   - 行为：`inferTypesIsUnavailableForSwiftObjects`、`inferTypesIsDisabledWhileRunning`、`inferTypesReportsModelError`、
     `inferTypesReportsWhenNothingSurvivesValidation`
   - 手工验收：开 Debug 构建，对 `NSApplicationSceneWorkspace` 跑一次，看 `registerBridgingSceneHandler:` 是否得到
     `id<NSApplicationSceneLifecycleHandler>`、`+shared` 是否得到 `NSApplicationSceneWorkspace *`。
7. **接上共享扩展**（通用层就绪之后）—— 新 `SharedExtensionLanguageModelProvider`；RV 的设置窗口嵌入共享扩展的面板；
   删掉 `EnvironmentLanguageModelProvider`。这一步的细节等通用层的提案定了再补进来。

### 暂缓

- 交叉引用当证据：用 `RuntimeViewerCrossReferences` 取方法的被调用者（给参数发了哪些 selector），一并放进上下文。
- 工具栏活动显示推断进度（要新增 `ReportCategory`）。
- 结果存盘。

**收尾时必须判断两件事**（判断结果写进决策日志）：要不要配套专题文章；有没有引入新术语。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-03 | Created as Draft | 逆向时 ObjC 接口里大量 `id` / `Unknown`，用户想让 RV 推断出具体类型（例如由属性推断方法参数类型）；功能暂不对外发布，不急。 |
| 2026-12-03 | 推断全交给大模型，不写启发式规则 | 用户决定。RV 只负责组上下文、收结构化结果；核对例子时发现按属性猜会猜错，也支持这个决定。 |
| 2026-12-03 | 模型接入用 AnyLanguageModel | 用户指定（同时给出 AnyDecisionModel）。AnyDecisionModel 要 macOS 26，不能进 RV 的包，留给共享扩展。 |
| 2026-12-03 | 模型配置做成跨项目共用的 ExtensionKit 设置面板，所有 App 共用一个扩展 | 用户决定：像系统设置的面板那样嵌进各 App 的设置窗口，配置与 key 只存一份。另立仓库与提案；本提案只依赖它交出的 `any LanguageModel`，就绪前用环境变量。 |
| 2026-12-03 | 结果就地替换并在行尾标注 | 先是 agent 的默认选择，看过简报后用户确认；放弃的选项是只在 Inspector 里列表。 |
| 2026-12-03 | 暂停，先做共享扩展 | 用户决定先起草跨项目共用的大模型配置扩展的提案，并做跨 App 绑定的原型；本草案留在 Draft，等那边有了结论再开工，第 7 步的细节届时补上。 |
| 2026-12-03 | 共享层改为库 `swift-language-model-settings`，不用 ExtensionKit，也不跨 App 共享 | 原型证实 ExtensionKit 不让别的 App 嵌入另一个 App 的扩展（一个扩展只能绑一个扩展点），用户随即决定不用 ExtensionKit、API key 存钥匙串、每个 App 只读写自己的条目。库已在本地写好：`LanguageModelPreferencesStore` 存取配置，`LanguageModelConfiguration.makeLanguageModel()` 交出 `any LanguageModel`，`LanguageModelSettingsView` 是 SwiftUI 设置页。SwiftPM 实测 AnyLanguageModel 在 trait 全关时只带进 6 个包，「依赖规模」风险基本解除（Xcode 的解析接入时再核对）。本草案的「依赖的外部组件」、模型来源（`EnvironmentLanguageModelProvider` 可以不要了）、第 7 步与架构图仍按旧设想写着，恢复本草案时整体改写。 |
| 2026-12-04 | 库只管配置界面与存储，不封装 AnyLanguageModel | 用户决定：拿到 key 之后怎么用是各 App 自己的事。库删掉了 `makeLanguageModel()`、它的错误类型和设置页的 Test 按钮，不再有任何依赖。恢复本草案时由 RV 自己依赖 AnyLanguageModel，从读到的 `LanguageModelConfiguration` 生成模型：去掉首尾空白，按服务商分支，缺 model 或缺 key 时报错（库原先那段实现可在其 git 历史里找到）。 |
