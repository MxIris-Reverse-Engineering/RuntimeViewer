<p align="center">
  <img width="180" src="Resources/AppIcon.png" alt="Runtime Viewer app icon">
</p>

<h1 align="center">Runtime Viewer</h1>

<p align="center">
  A modern alternative to RuntimeBrowser for inspecting Objective-C and Swift runtime interfaces
</p>

<p align="center">
  <a href="https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/releases/latest"><img src="https://img.shields.io/github/v/release/MxIris-Reverse-Engineering/RuntimeViewer?include_prereleases&sort=semver" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2015%2B-lightgrey" alt="Platform macOS 15+">
  <img src="https://img.shields.io/badge/Swift-6.2-orange" alt="Swift 6.2">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/MxIris-Reverse-Engineering/RuntimeViewer" alt="MIT License"></a>
</p>

<p align="center">
  <img src="Resources/Screenshots/Overview.png" alt="Runtime Viewer showing the Objective-C interface of NSScrollView in Xcode's source editor, with AppKit's objects in the sidebar and the class hierarchy in the inspector">
</p>

## Powered By

| Language    | Library                                                                              | Upstream                                                        |
| ----------- | ------------------------------------------------------------------------------------ | --------------------------------------------------------------- |
| Objective-C | [MachOObjCSection](https://github.com/MxIris-Reverse-Engineering/MachOObjCSection)   | fork of [p-x9/MachOObjCSection](https://github.com/p-x9/MachOObjCSection) |
| Swift       | [MachOSwiftSection](https://github.com/MxIris-Reverse-Engineering/MachOSwiftSection) | —                                                               |
| C++         | [MachOKitExtensions](https://github.com/MxIris-Reverse-Engineering/MachOKitExtensions) | —                                                             |
| Mach-O      | [MachOKit](https://github.com/MxIris-Reverse-Engineering/MachOKit)                   | fork of [p-x9/MachOKit](https://github.com/p-x9/MachOKit)       |
| Injection   | [MachInjector](https://github.com/MxIris-Reverse-Engineering/MachInjector)           | —                                                               |

## Highlights

- **Swift & Objective-C Interfaces** – Generate Swift type interfaces (with type/enum layouts and VTable offsets) alongside Objective-C headers directly from Mach-O binaries
- **C++ Classes & Namespaces** – The sidebar lists an image's C++ classes and namespaces beside its Objective-C and Swift objects: the classes its run-time type information shows — stripped ones included — and the classes and namespaces its symbols name. A class prints as a pseudo-header with its bases and every vtable slot in order, a slot without a name of its own named through its base and marked as overriding or inheriting it, then its other member functions and variables; click a base to open it, even in another image. The Inspector shows a class's primary bases and the classes of its image deriving from it, and the Filter Scope has a C++ group. Find, MCP and the command line tool do not cover C++ yet; exporting from the app writes C++ headers too
- **Generated Interface** – Show an Objective-C class, category or protocol as Swift imports it, like Xcode's Generated Interface: names follow the ClangImporter's rules, and what Swift implements — a Swift class, an `@objc @implementation` class, a Swift extension — shows as Swift declares it, while the Objective-C header marks `NS_REFINED_FOR_SWIFT` on the members Swift knows by another name. **Navigate → Generated Interface** or the right-click menus open it as a navigation step; Back returns to the header
- **Xcode-Style Syntax Highlighting** – On a Mac with Apple silicon, official releases show interfaces in SourceEditor, a reconstruction of Xcode's source editor, with type-defined jumps, code folding and Xcode's rendering; on an Intel Mac, or in a build without SourceEditor, a built-in text view shows them instead
- **Editor Panes** – Split the content area into Xcode-style editor panes, side by side, stacked or both, each with its own tabs and a back/forward history per tab (**Navigate → Go Back / Go Forward**, ⌃⌘← / ⌃⌘→); ⌥-click opens an object in the next pane and ⇧⌥-click in a new tab, and an object already open in a tab is brought forward instead of opened twice. Drag tabs to reorder them, or right-click one to close the others or those to its right
- **Jump Bar** – An editor pane showing an image or an object has Xcode's jump bar: click any part of the path to reach what could take its place — another folder, image or object — without moving the sidebar. Choosing an image that is not indexed yet indexes it right in the pane, with its progress, and lists its objects in the jump bar. The images you load this way, with **Load now** or with **Load Frameworks…** are listed in the Report navigator under **Manual Loading**
- **Context Menus** – Every list that shows a runtime object — the sidebar, the Inspector, the content pane's links, the editor tabs — offers the same commands: open in a new tab or the next pane, Generated Interface, Find Type References and Copy Name. Image rows add Find in This Image…, Show Naming Word Cloud, Copy Path and Show in Finder; ⌘C copies the selected row's name
- **Customizable Color Themes** – Pick a syntax theme in **Settings → Theme**; duplicate the built-in Xcode preset to edit per-token colors (with bold/italic), the editor background, and selection color. Each theme carries light and dark variants that adapt to the system appearance
- **Command Line Interface** – `runtime-viewer-cli` answers the same questions from a terminal or a script without opening a window: list images and types, print interfaces, hierarchies, relationships and member addresses, specialize generics, export whole images, find a function's callers and callees or a type's references, and say what an address is, as text or JSON, against any source the app has (local, Mac Catalyst, attached processes, Bonjour peers). The running app serves the tool; otherwise a background host keeps the indexes warm between calls and exits when idle
- **MCP Integration** *(macOS 15+)* – Let LLM clients (e.g., Claude) inspect runtime information via the Model Context Protocol, with an in-process bridge and a toolbar status indicator
- **Bonjour Multi-Device Mirroring** – Discover and connect to iOS/macOS devices on the local network; remote engines appear in the toolbar's source switcher grouped by host
- **Export Interface Wizard** – Xcode-style multi-step wizard for exporting ObjC/Swift interfaces to single or multiple files
- **Runtime Interface Transformers** – Customizable transformer modules for C type replacement, Swift type/enum layouts, VTable offsets, and member addresses, with reorderable token template presets
- **Code Injection** – Inject into x86_64 and arm64e processes (system apps supported via helper service; requires SIP disabled). Injected processes automatically reconnect across app restarts; sandboxed apps are supported over local TCP sockets
- **Auto-Update** – Sparkle-powered updates with daily checks, manual **Check for Updates…**, EdDSA-signed archives, and an opt-in beta channel for RC / beta builds
- **Framework Support** – Browse `macOS` frameworks, `iOSSupport` frameworks, and load custom Mach-O binaries or frameworks
- **File Mode** – Open a Mach-O file, an `.app` or `.framework` bundle, a folder of binaries, or a dyld shared cache — including another platform's — straight from disk with **File → Open…**, without running it. A bundle or a folder lists every executable, library and plug-in inside it at once and opens each only when you look at it. Each file is read in a process of its own and paired with a dyld shared cache for what it links: this Mac's, or one registered in **Settings → Files**
- **Determinate Loading Progress** – Phase-based progress feedback while indexing Swift and Objective-C sections
- **Filter Engine** – Fuzzy search across runtime classes, protocols, and members. The sidebar's filter fields take Xcode's navigator tokens — `NS*` begins with, `*View` ends with, `!Private` excludes, `*` and `?` match as wildcards — and remember recent filters. The Filter Scope is set for every image in Settings and overridden per engine and image from the sidebar
- **Bookmarks** – Reorderable, persisted bookmarks for runtime objects
- **Naming Word Cloud** – See how a framework names things: **View → Show Naming Word Cloud**, or **Show Naming Word Cloud** on an image row, counts the words of its type names (their last word, or every word) and member names (every word, or the first word of each method) and draws them as a word cloud in a window of its own, sized by count and coloured by the kind of name each word is most typical of. The image's class prefix comes off, function words are left out and words like `DataSource` stay whole (editable in **Compound Words…**). Click a word to list the names using it and a name to open it in the main window, sort the ranking by word or count from its header, zoom and pan with the controls in the canvas's corner; export the cloud as PNG and the counts as CSV or JSON. Member names come from the Find corpus, built on demand

## User Manual

The [Runtime Viewer Wiki](https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/wiki) is the full user manual: installing and updating, every kind of runtime source, the sidebar and the editor, Find and cross references, indexing, exporting, the command line tool, MCP, a settings reference, keyboard shortcuts and troubleshooting. The sections below are a quick start.

## Getting Started

### Install Runtime Viewer

Download the macOS release archive from [GitHub Releases](https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/releases/latest), extract it, and move **RuntimeViewer.app** to your Applications folder. GitHub Releases is the official source for prebuilt versions of Runtime Viewer. The project does not publish a Homebrew cask; any such cask is unofficial and unsupported. See [Requirements](#requirements) for supported macOS versions.

### Choose a Runtime Source

Runtime Viewer does not automatically list every application on your Mac. After launching it, choose one of these ways to obtain content:

- Browse the **My Mac** source to inspect the local runtime and framework directory.
- Use **Attach Process** in the toolbar to explicitly attach to a running process. Process attachment requires System Integrity Protection (SIP) to be disabled; see [Requirements](#requirements) and [Troubleshooting](#troubleshooting).
- Select another Runtime Viewer instance discovered on your local network. See [Connecting to Other Devices](#connecting-to-other-devices) for Bonjour details.
- Open a Mach-O file, an app or framework bundle, a folder, or a dyld shared cache from disk with **File → Open…** (or drop it on the Dock icon) to read it without running it.

### Helper Service Installation

To enable inter-process communication and code injection, register the `SMAppService` helper from **Settings → Helper** by clicking **Install**. Installing the helper does not install the main app or automatically create connection targets. When the helper does not match the app, Runtime Viewer reinstalls it at launch and asks you to restart.

### MCP Client Configuration

To expose runtime information to an LLM client:

1. Open **Settings → MCP**
2. Copy the server configuration via the **Copy MCP JSON Configuration** button
3. Paste it into your LLM client's MCP configuration

The MCP bridge starts automatically on app launch; check the toolbar status indicator to confirm.

### Command Line Interface

The app ships the tool at `RuntimeViewer.app/Contents/Applications/runtime-viewer-cli`. There is no installer step yet; symlink it onto your `PATH` to call it by its short name. To build it from source instead, use the `RuntimeViewerCommandLine` package and point it at a type (a build from the public sources has no cross-reference subcommands; see [Building from Source](#building-from-source)):

```bash
cd RuntimeViewerCommandLine
swift build -c release --product runtime-viewer-cli
.build/release/runtime-viewer-cli interface NSView --image AppKit
.build/release/runtime-viewer-cli types --image Foundation --kind objc-class --json
.build/release/runtime-viewer-cli export AppKit --output ~/Desktop/AppKit-Interfaces
.build/release/runtime-viewer-cli sources --wait 5              # every source, with the selector to reach it
.build/release/runtime-viewer-cli attach Finder                  # inject; prints e.g. "use --source pid:550"
.build/release/runtime-viewer-cli interface NSView --source pid:550 --image AppKit
```

Every source the app can inspect is available from the terminal: the local runtime, the Mac Catalyst runtime, processes you attach to (the helper daemon and an installed RuntimeViewer.app are needed, as in the app), devices on the local network and engines other RuntimeViewers forward. While the app is running it answers the commands itself, so its attached processes and peers are visible to the tool; otherwise the first call starts a background host that owns the engines and exits on its own after ten minutes without work (`host status`, `host stop` and `host restart` manage it). Details, contracts and exit codes: [`Documentations/Guides/CommandLineInterface.md`](Documentations/Guides/CommandLineInterface.md).

### Agent Plugin

The `runtime-viewer` plugin teaches coding agents to drive `runtime-viewer-cli`: which subcommand answers which question, how image, type and source names resolve, the annotation level that carries member addresses, the `--json` and exit-status contract, the background host, and the traps that produce a plausible but wrong answer. It is a skill only — the tool itself comes with the app (see [Command Line Interface](#command-line-interface)).

**Claude Code** — inside a session:

```
/plugin marketplace add MxIris-Reverse-Engineering/RuntimeViewer
/plugin install runtime-viewer@runtimeviewer
```

**Codex**:

```bash
codex plugin marketplace add MxIris-Reverse-Engineering/RuntimeViewer
codex plugin add runtime-viewer@runtimeviewer
```

An installed plugin only picks up a new revision when its `version` changes. To pull one in: `claude plugin marketplace update runtimeviewer` then `claude plugin update runtime-viewer@runtimeviewer` for Claude Code, `codex plugin marketplace upgrade runtimeviewer` for Codex.

### Connecting to Other Devices

Runtime Viewer discovers other instances on the local network via Bonjour. On iOS, allow the local-network permission when prompted. Remote engines appear in the toolbar source switcher grouped by host.

### Window Behavior

Closing the last window leaves Runtime Viewer running, and clicking its Dock icon opens a new window. To have the app quit together with its last window instead, enable **Settings → General → Quit After Closing Last Window**.

### Derived Data

The searchable interfaces Find prints for the system's own images are kept on disk, under `~/Library/Caches/<bundle identifier>/DerivedData`, much as Xcode keeps its DerivedData. The next launch on the same macOS build reads them back instead of printing them again, so the images on the **Always Index** list are searchable right after launch, before they are indexed. What is kept belongs to one macOS build and one build of Runtime Viewer: a macOS update or another Runtime Viewer build starts over, and data nothing has used for 14 days is removed on its own. **Settings → Indexing → Derived Data** shows where it is and how much space it takes; **Runtime Viewer → Delete Derived Data…** removes it.

### Updates

Runtime Viewer uses [Sparkle](https://sparkle-project.org/) for automatic updates.

- The app checks for updates once a day by default. You can adjust the interval or disable automatic checks in **Settings → Updates**.
- To try pre-release builds, enable **Settings → Updates → Include pre-release versions (Beta)**. RC and beta builds are delivered through the same feed on an opt-in channel.
- You can always run a manual check from **Runtime Viewer → Check for Updates…**.
- Release feed: `https://mxiris-reverse-engineering.github.io/RuntimeViewer/appcast.xml`.

### Troubleshooting

- If Catalyst or code-injected applications don't appear in the directory list, try restarting the application.
- **Running a source build from Xcode:** if **My Mac (Mac Catalyst)** never appears, Xcode's view debugger is the cause. While Xcode debugs the app it also attaches to the app's embedded XPC services and injects its macOS view-debugging library into them, and that library cannot load into the Mac Catalyst runtime service, which then stops before it starts. Run this once, then start the debug session again:

  ```bash
  defaults write com.apple.dt.Xcode DBGViewDebuggerInsertDylibOnDemand -bool YES
  ```

  Xcode then loads the view debugger only when you capture a view hierarchy, so **Debug View Hierarchy** keeps working. Release builds and builds launched outside Xcode are not affected.

## Building from Source

The project signs with the maintainers' team, set in `Configurations/CodeSigning.xcconfig`. Before the first build, copy `Configurations/custom.xcconfig.example` to `Configurations/custom.xcconfig`, which git ignores, and set `RUNTIME_VIEWER_DEVELOPMENT_TEAM` in it to your own team ID; if you publish under a different prefix, also override the bundle identifiers it lists.

Then open `RuntimeViewer.xcworkspace` in Xcode 27.2 or later and run the **RuntimeViewer macOS** scheme in the Debug configuration, or build and launch it from the terminal:

```bash
./RunScript.sh --open-source
```

A build from the public sources is Runtime Viewer without two features, which are in the official releases only:

- **Cross references** — the call hierarchy, callees and type references, and the command line tool's and MCP's `callers`, `callees`, `references`, `symbolicate`, `functions` and `disassemble`. They are built on a private package; a build without it leaves every entry to them out of the menus, the Find navigator, the Inspector and the settings, and the tool and the MCP server do not offer them.
- **SourceEditor** — interfaces show in the built-in text view instead.

The other workspaces (`RuntimeViewer-Debug`, `-Distribution` and `-Local`) are the maintainers' official builds and need read access to that private package. `./RunScript.sh` without `--open-source` builds the Debug workspace, and when GitHub refuses this Mac access to the package, falls back to `RuntimeViewer.xcworkspace` by itself, saying so. When it cannot reach GitHub to check (offline, a proxy, an outage), it builds the Debug workspace anyway and warns; add `--open-source` then if you have no access.

## Requirements

- **Main application**: macOS 15+
- **Process attachment**: System Integrity Protection (SIP) disabled
- **RuntimeViewerCore** (inspection engine): macOS 10.15+, iOS 13+, Mac Catalyst 13+, watchOS 6+, tvOS 13+, visionOS 1+
- **MCP integration**: macOS 15+
- **Build toolchain**: Xcode 27.2+ (Swift 5 language mode)

## Screenshots

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="Resources/Screenshots/SwiftInterface.png" alt="The Swift interface of SwiftUI.NavigationSplitView in Xcode's source editor, with the Specializations inspector">
      <p><b>Swift &amp; Objective-C Interfaces</b><br>Interfaces generated straight from Mach-O, shown in a reconstruction of Xcode's own source editor with code folding and type-defined jumps; notes mark what the binary leaves out. Generic types can be specialized from the inspector.</p>
    </td>
    <td width="50%" valign="top">
      <img src="Resources/Screenshots/Find.png" alt="The Find navigator listing matches for scrollPocket across AppKit, with the selected match highlighted in NSWindow">
      <p><b>Find</b><br>Search the interfaces of every searchable image at once, then step through each match with the editor's find bar.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="Resources/Screenshots/CrossReferences.png" alt="The call hierarchy of -[NSScrollView tile] in the navigator, with NSScrollView's type references in the inspector">
      <p><b>Cross References</b><br>Call hierarchies, callees and type references, read straight from arm64 code.</p>
    </td>
    <td width="50%" valign="top">
      <img src="Resources/Screenshots/CPlusPlus.png" alt="CA::Layer from QuartzCore with its member functions, selected in the sidebar's tree of C++ namespaces">
      <p><b>C++ Classes &amp; Namespaces</b><br>Classes and namespaces recovered from run-time type information, vtables and symbols, listed beside the image's Objective-C and Swift objects.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="Resources/Screenshots/EditorPanes.png" alt="Two editor panes side by side: SwiftUI.NavigationSplitView in Swift and NSSplitView in Objective-C, each with its own tabs and jump bar">
      <p><b>Editor Panes</b><br>Split the editor side by side or stacked; every pane keeps its own tabs, history and jump bar.</p>
    </td>
    <td width="50%" valign="top">
      <img src="Resources/Screenshots/OpenFiles.png" alt="RuntimeViewer.app opened from disk: its bundle's tree in the sidebar and a class from its AppKitPlus framework in the editor">
      <p><b>Files from Disk</b><br>Open a Mach-O file, an app or framework bundle, a folder or a dyld shared cache in a window of its own, without running it.</p>
    </td>
  </tr>
</table>
