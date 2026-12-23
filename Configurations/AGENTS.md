# AGENTS.md — build settings

Every target's build settings live here, never in the project files (root `AGENTS.md`, *Build Settings
and the Tuist Development Workspace*): `Configurations/<target>/` holds a `Shared.xcconfig` plus a file per
configuration that has values of its own; the daemon's are in `LaunchDaemon/`, the AppKit project level's
in `RuntimeViewerUsingAppKitProject/`. Two values are written once for everyone:

- `Version.xcconfig` — `MARKETING_VERSION`, the one place a release bumps (the `ArchiveScript.sh` check
  against `--version-tag` reads it back);
- `ServiceName/<configuration>.xcconfig` — `RUNTIME_VIEWER_SERVICE_NAME`, see below.

The app icon names are picked in `RuntimeViewerUsingAppKit/Shared.xcconfig` and
`RuntimeViewerCatalystHelper/Shared.xcconfig`; read `Resources/AGENTS.md` before changing them.

## Optimized third-party packages in the Debug configurations

`OptimizedDependencies.xcconfig` is no target's configuration: `RunScript.sh` hands it to xcodebuild
with `-xcconfig`, and so does `TuistScript.sh` when `check --build` builds the native workspace. In
Debug and Debug-arm64e it builds every third-party package target with `-O`, whole-module
(`GCC_OPTIMIZATION_LEVEL = s`, `ENABLE_TESTABILITY = NO` but for IDEKit, below), and gives our own targets back what the
Debug configurations make them, so they stay debuggable. Indexing, building the Find corpora and
preparing cross references spend most of their time in the MachO libraries (MachOKit,
MachOKitExtensions, MachOObjCSection, MachOSwiftSection, swift-demangling, swift-disassembler,
swift-semantic-string, swift-type-indexing) and Capstone: measured on three system images, a Debug build took 3.4 times
Release's time, 1.7 times with the packages at `-O` compiled file by file, and 1.1 times whole-module.
Background: proposal `optimized-debug-dependencies`.

- **Against local dependency checkouts** (`--local-deps`, `RuntimeViewer-Local.xcworkspace`)
  the libraries edited often compile incrementally, so that an edit to one recompiles the files it
  touches rather than the whole library with `-O`; every other library stays whole-module.
  `IncrementalLocalDependencies.txt` lists them (MachOSwiftSection; MachOKit and MachOKitExtensions
  rarely change and gain the most from whole-module). `RunScript.sh` then hands over a file it
  generates under the DerivedData directory, `OptimizedDependencies/LocalDependencies.xcconfig`: an
  `#include` of this one, then `SWIFT_COMPILATION_MODE = singlefile` for each target of those
  libraries, read from the checkout's manifest with `swift package dump-package`, so a target a
  library adds needs no edit here. `--incremental-dependencies <names>` overrides the list for one
  build.

- **Why a command-line xcconfig.** In a configuration whose name contains `debug` (or
  `development`), Swift Build builds every package with the package's own Debug configuration, and
  the project and target xcconfig files here never reach a package target. The command-line layers
  (`NAME=value`, `-xcconfig`, `XCODE_XCCONFIG_FILE`) reach every target, and an xcconfig among them
  can condition on `[target=…]` and `[config=…]`. `unsafeFlags` cannot do it: remote packages may not
  use them.
- **Our own targets are named in the file.** Every target whose name starts with `RuntimeViewer`, in
  the native projects and in the four local packages, plus `runtime-viewer-cli`,
  `com.mxiris.runtimeviewer.service` and `com.JH.RuntimeViewerService`. **A new target of ours whose
  name does not start with `RuntimeViewer` needs lines of its own there**, or it quietly builds
  optimized. Within the file a later assignment wins, so the exceptions follow the general lines.
- **Our own targets also build for macOS 15.0, iOS 18.0, tvOS 18.0 and visionOS 2.0 in the Debug
  configurations**, the systems that carry the Swift 6.0 runtime, so that they call the concurrency
  API back-deployed to Swift 6.0 (`withTaskGroup`, `withThrowingTaskGroup`, `TaskGroup.next`,
  `TaskLocal.withValue` and the like) directly. A target below those systems emits a *back
  deployment thunk* for each such call, and so does every third-party package built `-O`; the
  linker coalesces a thunk's code and its async function pointer separately, so the image can end
  up with our `-Onone` code behind the `-O` context size, and the thunk writes past its context into
  the task allocator's next block. That made the Debug app abort as its first background indexing
  batch ended (`freed pointer was not the last allocation`;
  `Documentations/ResolvedIssues/2026-12-09-debug-back-deployment-thunk-context-overflow.md`). Only
  RuntimeViewerCore and a few native targets declare lower systems, and Release keeps every declared
  minimum, so a Debug build no longer reports an API missing below those systems: the SwiftPM
  builds and Release still do. The two payloads that import RuntimeViewerCore and are in the Tuist workspace,
  `RuntimeViewerServer` and `RuntimeViewerSimulatorServer`, restate the floor in their own Debug
  settings, because that workspace reads no `OptimizedDependencies.xcconfig` and a target cannot
  import a module built for a later system than its own; the jailbroken `RuntimeViewerMobileServer`,
  not in it, gets the floor from the lines above. The lines set the value rather than raise it, so a target of ours
  that declares a later system than these gets a line of its own after them (none does today).
  `./TuistScript.sh check --build` fails when an object file of one of our targets defines an async
  back deployment thunk. IssueReporting, the one third-party target left `-Onone` (below), still
  defines two for `TaskLocal.withValue`, which no floor can remove without breaking every package
  that imports it. Background: proposal `debug-concurrency-thunk-deployment-floor`.
- **One third-party target stays unoptimized**: swift-issue-reporting's `IssueReporting`. The Swift
  Testing bridge it compiles only with `DEBUG` crashes Swift 6.4.2's IR generation under `-O`
  (`While emitting IR SIL function … IssueReporting …`), whole-module or not; Release builds it
  without `DEBUG`. A compiler crash in another third-party package that only the Debug
  configurations hit gets the same one-line exception, in this file and in
  `unoptimizedDependencyTargets` in `Tuist/Package.swift`.
- **One third-party target stays testable**: IDEKit, optimized like the rest. `RuntimeViewerAppUITests`
  reads the `package` members of the window's shell through `@testable import IDEKit`, so without the
  exception — here and in `testableDependencyTargets` in `Tuist/Package.swift` — it does not build in the
  Tuist workspace. RuntimeViewerCoreTests imports MachOObjCSection's `ObjCIndexing` the same way and has no
  such exception, so the `RuntimeViewer Tests` scheme there does not build as a whole.
- **Release and Distribution are untouched**: every line is conditioned on `[config=Debug*]`, which
  for a package target matches the package's own `Debug`. `ArchiveScript.sh` does not pass the file.
- **The Tuist workspace** gets the same result from `Tuist/Package.swift` (the entries of
  `baseSettings`, `thirdPartyDefaultSettings`, which keeps Tuist from putting `-Onone` and
  incremental compilation on every package target, `localPackageTargetSettings` for the local
  packages' targets and `incrementalUpstreamTargetSettings` for the targets of the listed upstream
  libraries in its local dependency mode, whose names `TuistScript.sh` reads from the same list);
  keep the two in step. Why it takes three pieces: `Documentations/Guides/TuistDevelopment.md`, *已知的坑*.
- **Builds started in the Xcode GUI** pass no `-xcconfig`. They get this file through the
  `XcodeOverridingBuildSettings` Xcode plug-in (the `MxIris-Reverse-Engineering/XcodePlugins`
  repository), which puts a workspace's `xcshareddata/OverridingBuildSettings.xcconfig` above every
  target's settings, the layer `XCODE_XCCONFIG_FILE` is for `xcodebuild`.
  `RuntimeViewer-Debug.xcworkspace` and `RuntimeViewer-Local.xcworkspace` each carry one that only
  includes this file, so in the Local workspace every library compiles whole-module, the ones in
  `IncrementalLocalDependencies.txt` included. Without the plug-in Xcode ignores those files and a
  GUI build stays unoptimized throughout. A new workspace that should build the same way gets a
  file of its own with the same `#include`.
- **Turning it off**, to step through a third-party library in lldb:
  `./RunScript.sh --unoptimized-dependencies`, or `TUIST_UNOPTIMIZED_DEPENDENCIES=1` in the
  environment of a `TuistScript.sh` command; in the Xcode GUI, rename the workspace's
  `OverridingBuildSettings.xcconfig`, and the next build goes without it. Package tests built with
  `swift build` / `swift test` stay `-Onone` either way, SwiftPM having no per-package optimization.

## Embedded non-macOS products

The app embeds three products that are not macOS, and all three are ordinary target dependencies of the
app: building `RuntimeViewer macOS` builds them in the app's configuration, and the app's copy phases
embed the built products.

| Product | Target | Platform settings | Built into | Embedded by, at |
|---------|--------|-------------------|------------|-----------------|
| Catalyst service | `RuntimeViewerCatalystService` | `SDKROOT = macosx`, `SDK_VARIANT = iosmac` | `<configuration>-maccatalyst/` | `Embed XPC Services`, `Contents/XPCServices/` |
| Catalyst helper | `RuntimeViewerCatalystHelper` | `SDKROOT = macosx`, `SDK_VARIANT = iosmac` | `<configuration>-maccatalyst/` | `Embed Catalyst Helpers`, `Contents/Applications/` |
| Simulator payload | `RuntimeViewerSimulatorServer` (in `RuntimeViewerServer.xcodeproj`) | `SDKROOT = iphonesimulator` | `<configuration>-iphonesimulator/` | `Embed RuntimeViewerMobileServer Framework`, `Contents/Resources/` |

**This works only because each of those targets pins its own platform.** Swift
Build builds a dependency for the platform named by its own `SDKROOT` /
`SDK_VARIANT`; only `SDKROOT = auto` takes the app's. Leave these settings alone:
the usual Catalyst spelling, `SDKROOT = iphoneos` with
`SUPPORTS_MACCATALYST = YES`, turns into Catalyst only when the run destination
is Mac Catalyst, and under the app's macOS destination it builds an `iphoneos`
product instead. They live in the targets' xcconfig files,
`RuntimeViewerCatalystService/Shared.xcconfig`, `RuntimeViewerCatalystHelper/Shared.xcconfig` and
`RuntimeViewerSimulatorServer/Shared.xcconfig` — Xcode's build settings editor does not show
`SDK_VARIANT` at all — and every configuration of the three targets gets them from there, along with:

- `SKIP_INSTALL = YES`, so archiving the app does not also install the service,
  the helper or the payload as a product of its own — that would make the archive
  a generic one, which `-exportArchive` refuses. Exporting the app re-signs them
  for Developer ID along with everything else.
- On the helper, `RUNTIME_VIEWER_SERVICE_NAME`, per configuration (`com.mxiris…`
  for Release, `dev.mxiris…` for Debug, `dev.arm64e.mxiris…` for Debug-arm64e).
  It must match the app's: the helper reaches its host through the helper daemon
  of that name, and a helper on another daemon never finds the host's endpoint,
  so the Catalyst engine loads forever. The name is written once per
  configuration, in `ServiceName/<configuration>.xcconfig`, which
  the app, the helper and the daemon target (whose `PRODUCT_NAME` it is) all
  include, and building both in one configuration keeps them in step — **a new
  configuration needs a file of its own there, included by all three**.
  Background: `Documentations/ResolvedIssues/2026-09-09-catalyst-helper-wrong-daemon.md`.
  The service needs no such name: launchd finds it by bundle identifier inside
  the app, never through the daemon. A new configuration gives it a bundle
  identifier, in a `RuntimeViewerCatalystService/<configuration>.xcconfig`
  of its own, and sets `RUNTIME_VIEWER_CATALYST_SERVICE_BUNDLE_IDENTIFIER` in the
  app's xcconfig to match, the way the local service is done.
- On the service and the helper,
  `TOOLCHAIN_DIR = $(DEVELOPER_DIR)/Toolchains/XcodeDefault.xctoolchain`. The
  SDK's Catalyst variant adds `$(TOOLCHAIN_DIR)/usr/lib/swift/maccatalyst`, and
  Xcode 27.2 puts the downloadable Metal toolchain first in `TOOLCHAINS`, above
  any target setting, so `TOOLCHAIN_DIR` names a toolchain without that
  directory and every link warns "search path … not found". Nothing narrower
  works: Swift Build appends the SDK variant's search paths after the target's
  own `LIBRARY_SEARCH_PATHS`, rejects `DT_TOOLCHAIN_DIR` in a search path, and a
  target-level `TOOLCHAINS` loses to Xcode's. The cost is that with a custom
  Swift toolchain selected, these two targets still see Xcode's toolchain in
  `TOOLCHAIN_DIR`; both only load the service plugin. A new Catalyst target
  needs the same line. Drop it once an Xcode stops putting the Metal toolchain
  first: the `export TOOLCHAINS` line of a build log shows the order.

Xcode's build settings editor shows the payload target's Base SDK as
"iphonesimulator (SDK not found)". That is the editor only: its Base SDK pop-up
offers no simulator SDK, while the build resolves `iphonesimulator` normally.
Leave it — picking any SDK in that pop-up overwrites `SDKROOT`, and the payload
then builds for the wrong platform without an error.

`RuntimeViewerServicePlugin`, the code the five shells load — the Catalyst
helper and the Catalyst, local, file and framework services — is a plain macOS bundle:
it builds into `<configuration>/`, and the app's `Embed Service Plugin` phase
copies it into `Contents/PlugIns/`. **The app ships one copy, not one per
shell** — the plugin is about 56 MB in Release, the shells are kilobytes — and
`ServicePluginLoader` finds it two levels up from every shell's own bundle
(`Contents/XPCServices/…` and `Contents/Applications/…` both sit below
`Contents`). The shells link no package and get the loader and the
`ServicePlugin` protocol from the plugin's folder through their own exception
sets; the plugin itself excludes the loader. Its run path
`@loader_path/../../../../Frameworks` is the app's `Frameworks`, which is where
`libswiftCompatibilitySpan.dylib` comes from on a system whose `/usr/lib/swift`
lacks it; the app's copy covers macOS and Mac Catalyst alike, so every process
that loads the plugin loads it too. Moving the plugin, or a shell, changes those
paths.

**Every binary that runs from inside the app finds its `@rpath` libraries in the app.** The embedded
`runtime-viewer-cli` links the same shim and sits in `Contents/Applications/`, so its run path is
`@executable_path/../Frameworks` (`RuntimeViewerCommandLineTool/Shared.xcconfig`); through 3.0.0's
betas it had only `/usr/lib/swift` and stopped at launch on macOS 15, which nothing on a macOS 26 or 27
build machine shows. `ArchiveScript.sh` (`verify_embedded_run_paths`) fails a release when the app's
executable, the tool, the Catalyst helper, an XPC service or the service plugin links an `@rpath`
library that none of its run paths finds inside the bundle. The two injection payloads in
`Contents/Resources/` are not checked: they run in other processes, and both still lack the shim
(`Documentations/KnownIssues/2026-12-06-release-3-0-0-vm-findings.md`).

**The simulator payload has a target of its own.** `RuntimeViewerSimulatorServer`
compiles the same synchronized `RuntimeViewerServer/` folder and links the same
packages as `RuntimeViewerMobileServer`, which stays `SDKROOT = auto` because
`BuildRuntimeViewerServerXCFramework.sh` builds every other platform from it and
the jailbroken variant depends on it. Its `PRODUCT_NAME` is
`RuntimeViewerMobileServer`, the bundle name `PayloadPlatform` looks for;
`RuntimeInjectClient` reaches the binary through `Bundle.executableURL`, so the
binary's own name does not matter. The payload is copied, never linked — a macOS
app cannot link a simulator binary — and lands in `Contents/Resources/` because
`RuntimeInjectClient` finds it with `Bundle.main.url(forResource:withExtension:)`,
which looks nowhere else.

**In Debug and Debug-arm64e the payload builds this Mac's own architecture only**,
through `EXCLUDED_ARCHS` in its `Shared.xcconfig`. `ONLY_ACTIVE_ARCH` does not
reach it: Swift Build switches that off for a target that does not support the
run destination's platform, so under "My Mac" the payload builds arm64 and
x86_64, while the packages it links keep `ONLY_ACTIVE_ARCH` and, under Xcode 27's
new package PIF builder, have no x86_64 for the simulator at all. A Debug build
from the Xcode GUI then failed in the payload's x86_64 pass with `Unable to
resolve module dependency: 'RuntimeViewerCore'` and five more. `RunScript.sh` and
`TuistScript.sh` never hit it, because both pass `EXCLUDED_ARCHS=x86_64`, and
neither does a Mac whose Xcode keeps the old builder
(`IDEEnableNewPackagePIFBuilder` set to `NO`), where the packages build both
simulator slices. The cost is that a Debug payload cannot be injected into an
x86_64 simulator process running under Rosetta.
Release and Distribution are left with both slices: `ArchiveScript.sh` switches
the new builder off, and a Release build from the GUI on a Mac using the new
builder is expected to fail the same way (not tried).

The old staging paths, `RuntimeViewerUsingAppKit/RuntimeViewerCatalystHelper.app` and
`RuntimeViewerUsingAppKit/RuntimeViewerMobileServer.framework`, are still gitignored for checkouts that
predate this; nothing reads or writes them. A build phase that built both from inside the app's build was
tried and withdrawn before this (evolution 0015). `Experiments/CatalystXPCServiceProbe` reproduces both
recipes in a minimal project, and showed that a Mac Catalyst XPC service embedded in a macOS app launches
and works, which is what `RuntimeViewerCatalystService` is built on; its README records what was measured.

## The SourceEditor bridge, built for either app

`RuntimeViewerSourceEditorBridge` is the opposite case of the products above: it has `SDKROOT = auto`
(`RuntimeViewerSourceEditorBridge/Shared.xcconfig`), so the macOS app builds it for macOS and the iOS
app (`RuntimeViewerUsingUIKit.xcodeproj`, which depends on it across projects) for iOS or the simulator,
each with its own framework search path per SDK. Its supported platforms include tvOS only because the
iOS app's target lists it. Do not pin its platform: one of the two apps would then build it for the
other's. The iOS project keeps its settings in the project file, so the iOS target's part — the
dependency, the two embed phases, `ENABLE_USER_SCRIPT_SANDBOXING = NO` for the script phase and the
`RUNTIME_VIEWER_SOURCE_EDITOR` condition — is there. See `RuntimeViewerPrecompiledLibraries/SourceEditor/AGENTS.md`.

## The jailbroken iOS variant

**It embeds the payload from `RuntimeViewerMobileServer` directly.** `RuntimeViewerUsingUIKit-JB` is
itself an iOS app, so the `SDKROOT = auto` target resolves to iOS for it: it carries a plain target
dependency on `RuntimeViewerMobileServer` plus an `Embed RuntimeViewerMobileServer Framework`
copy phase. What is specific to it:

- The payload lands in `Frameworks/`, not `Contents/Resources/` — an iOS bundle
  is flat, so `url(forResource:withExtension:)` would not find it. The variant's
  `InjectionServiceRegistrar` goes through `Bundle.main.privateFrameworksURL`.
- `ARCHS[sdk=iphoneos*] = arm64 arm64e` on the payload target, because iOS
  system processes are arm64e while every third-party app is arm64; one slice
  reaches half the targets. The condition keeps the simulator and Catalyst
  slices as they were, and the `Distribution` configuration — the one
  `BuildRuntimeViewerServerXCFramework.sh` uses — is deliberately left alone, so
  the published XCFramework is unaffected. Debug also needs
  `ONLY_ACTIVE_ARCH[sdk=iphoneos*] = NO`, or a build onto a connected device
  silently drops the arm64 slice.
- **What gets injected is a staged directory, not a lone Mach-O.** The payload links
  `@rpath/libswiftCompatibilitySpan.dylib`, a back-deployment shim that iOS 26.5 ships in
  `/usr/lib/swift` and iOS 27 no longer does, so `RuntimePayloadStaging` copies the app's embedded
  libraries into a `Frameworks` directory beside the staged payload, which the payload's own
  `@loader_path/Frameworks` run-path entry resolves; its doc comments have the details. macOS 27 still
  ships the shim in `/usr/lib/swift`.
- **Signing and packaging are not Xcode's job here.** No provisioning profile
  grants the variant's five entitlements, so the target sets
  `CODE_SIGNING_ALLOWED = NO` and the product comes out unsigned;
  `BuildJailbrokenIPAScript.sh` pseudo-signs every Mach-O in it and packages the
  `.ipa`. A build installed by Xcode carries none of the five and can neither
  list processes nor inject into one. The signing is done by `vphone-cli sign`
  or by `ldid`, whichever is installed (`--signer` overrides): the first is a
  wrapper that writes byte for byte what `ldid -S -M -K -I` writes, so they are
  interchangeable here, and which one a machine has differs.
