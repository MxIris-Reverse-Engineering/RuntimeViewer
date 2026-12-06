# Runtime Viewer

Runtime Viewer is a macOS app for inspecting the Objective-C, Swift and C++ interfaces in Mach-O
images — a modern alternative to RuntimeBrowser. It reads the images loaded on your Mac, in Mac
Catalyst, in a process you attach to, in another instance of Runtime Viewer on your local network, or
in a file on disk without running it, and shows each class, protocol and type as an Objective-C
header or a Swift interface with Xcode-style syntax highlighting.

This manual describes Runtime Viewer 3.0. While 3.0 is in beta, it follows the latest beta release,
available from [GitHub Releases](https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/releases).

## Requirements

- macOS 15 or later.
- Attaching to another process requires System Integrity Protection (SIP) to be disabled.

## Quick Start

1. *Install.* Download `RuntimeViewer-macOS.zip` from GitHub Releases, unzip it and move
   `RuntimeViewer.app` to your Applications folder; see [Installing](Installation-and-Updates#installing).
2. *Launch it.* The first launch shows a short welcome page, then the Welcome window, where
   **New Window on My Mac** opens a window; see [First Launch](Installation-and-Updates#first-launch).
3. *Start on My Mac.* A new window shows **My Mac**, this Mac's own runtime: the dyld shared cache and
   the images loaded from outside it; see [Runtime Sources](Runtime-Sources#my-mac).
4. *Open an image.* In the sidebar's image list, type a name such as `AppKit` in the filter field at
   the bottom, then double-click the image to list its classes, protocols and types; see
   [The Image List](Browsing-Images-and-Objects#the-image-list).
5. *Read an interface.* Click an object to show its header or Swift interface in the editor; see
   [The Object List](Browsing-Images-and-Objects#the-object-list) and
   [Reading Interfaces](Reading-Interfaces).

## Contents

The pages of this manual are also listed in the sidebar.

### Getting Started

- [Installation and Updates](Installation-and-Updates) — installing, automatic updates and the beta
  channel, where data is kept, and uninstalling.
- [Runtime Sources](Runtime-Sources) — what a window can inspect, how to switch between sources, and
  Load Frameworks.
- [Attaching to Processes](Attaching-to-Processes) — the helper service, SIP, and attaching to a
  running app.
- [Opening Files](Opening-Files) — reading a binary, a bundle, a folder or a dyld shared cache from
  disk.

### Browsing and Reading

- [Browsing Images and Objects](Browsing-Images-and-Objects) — the image and object lists, filter
  tokens and Filter Scope, bookmarks, the Inspector, and Open Quickly.
- [Editor](Editor) — editor panes and tabs, back and forward, the jump bar, the start page, and code
  folding.
- [Reading Interfaces](Reading-Interfaces) — Objective-C, Swift and C++ interfaces, Generated
  Interface, generic specialization, Generation Options and Transformers.

### Searching and Analyzing

- [Find and Cross References](Find-and-Cross-References) — the Find navigator, its queries and scope,
  and callers, callees and type references.
- [Indexing and Derived Data](Indexing-and-Derived-Data) — background indexing, the Report navigator,
  the memory it shows, and derived data.
- [Exporting Interfaces](Exporting-Interfaces) — writing the interfaces of one image or many to disk.
- [Naming Word Cloud](Naming-Word-Cloud) — the words an image's names are made of.

### Command Line and MCP

- [Command Line Interface](Command-Line-Interface) — `runtime-viewer-cli`, its commands and sources,
  scripting with JSON and exit statuses, and the plugin for coding agents.
- [MCP Integration](MCP-Integration) — turning the MCP server on, adding it to an LLM client, and its
  tools.

### Reference

- [Settings Reference](Settings-Reference) — every page and setting of the Settings window, with its
  default.
- [Keyboard Shortcuts](Keyboard-Shortcuts) — the menu commands with shortcuts, and the modifier keys
  for clicks.
- [Troubleshooting](Troubleshooting) — common problems and what to do about them, and how to report one.
