# Command Line Interface

`runtime-viewer-cli` is Runtime Viewer without its window: from a terminal or a script, list images and
types, print a type's Objective-C header or Swift interface, its hierarchy and member addresses, find
callers and type references, or export a whole image to disk — as text or as JSON. This page covers
installing the tool, its commands, choosing a source, scripting with it, the background process that
answers its commands, and the plugin that teaches coding agents to use it.

## Installing the Tool

The tool ships inside the app, signed and notarized with it:

```
/Applications/RuntimeViewer.app/Contents/Applications/runtime-viewer-cli
```

There is no installer. To call it by its short name, put a symbolic link to it in a directory on your
`PATH`, for example:

```bash
ln -s /Applications/RuntimeViewer.app/Contents/Applications/runtime-viewer-cli /usr/local/bin/runtime-viewer-cli
```

A link, rather than a copy, keeps the tool in step with the app when Runtime Viewer updates. Check
that it works:

```bash
runtime-viewer-cli --version
runtime-viewer-cli --help
```

`runtime-viewer-cli help <subcommand>` describes every option of a subcommand, for example
`runtime-viewer-cli help interface` or `runtime-viewer-cli help host run`.

## Commands

| Command | What it does |
|---|---|
| `images [--loaded] [--query <text>]` | Lists the images the tool can inspect. Without `--loaded` this includes every image of the dyld shared cache — thousands — so pair it with `--query`, a case-insensitive part of the path. |
| `load <image-path> [--include-cpp]` | Loads a Mach-O image by path (or kernel bundle identifier on `--source kernel`) and indexes it. |
| `types [--image <image>] [--kind <kind>]... [--include-cpp]` | Lists the types of an image. |
| `search <query> [--image <image>] [--regex] [--kind <kind>]... [--include-cpp]` | Finds types whose name contains the text, or matches a regular expression with `--regex`. |
| `interface <type-name> [--image <image>]` | Prints a type's interface (automatically falls back to C++ types when not found in Objective-C/Swift). |
| `hierarchy <type-name> [--image <image>]` | Prints a class's superclass chain (including C++ and cross-kext IOKit hierarchies). |
| `relationships <type-name> [--image <image>]` | Lists a type's subclasses and conforming types across the loaded images. |
| `members <type-name> [--image <image>] [--member <text>]` | Lists the addresses of a type's members, optionally only those whose name contains the text. |
| `specialize <type-name> --image <image> [--list] [--argument <Parameter=Type>]...` | Specializes a generic Swift type and prints the result. |
| `export <image> --output <directory> [--objc <layout>] [--swift <layout>] [--cpp <layout>]` | Writes every interface of an image to a directory. |
| `callers <target>` | Lists the code that calls a function or method, or sends a selector. |
| `callees <target>` | Lists what a function or method calls, sends and uses, in instruction order. |
| `references <type-name>` | Lists the code that uses an Objective-C class or a Swift struct, enum or class. |
| `symbolicate <addresses>...` | Says what each address is: inside which function, a stub, a pointer slot, a string, or the nearest symbol. |
| `functions --image <image>` | Lists an image's functions in address order, with their size and name — or, for a function nothing names, who calls it. |
| `disassemble --image <image> (--address <address> \| --name <name>) [--compact]` | Prints a function's annotated disassembly. |
| `sources [--wait <seconds>]` | Lists the sources the tool can reach and the selector for each. |
| `attach <target>` / `detach [<target>]` | Attaches to a running process to make it a source, or drops one. |
| `host [status]`, `host stop`, `host restart`, `host run` | Manages the background host; see [The Background Host](#the-background-host). |

`callers`, `callees`, `references`, `symbolicate`, `functions` and `disassemble` are in the official
releases only. The tool in a copy of Runtime Viewer built from the public sources leaves them out of its
help, and fails them with `crossReferencesUnavailable` and the message *This build of RuntimeViewer does
not include cross references; official releases do.* Whether a call succeeds depends on the copy that
answers it: the running app, or else the background host the tool starts from itself.

`--kind` takes `objc-class`, `objc-protocol`, `objc-category`, `swift-class`, `swift-struct`,
`swift-enum`, `swift-protocol`, `swift-typealias`, `swift-extension`, `swift-conformance`, `c-struct`,
`c-union`, `cpp-class`, `cpp-class-template` and `cpp-namespace`, and can be given more than once.
Passing any `cpp-*` kind or targeting `--source kernel` enables C++ objects automatically; on other
sources, pass `--include-cpp` to `types`, `search` or `load` to include C++ objects. Single-type
commands (`interface`, `hierarchy`, `relationships` and `members`) fall back to C++ automatically.

An image can list one name more than once: a type imported from C (`__C.AudioChannelLayout`) and the
image's own extension and conformances of it, or the extension and the conformances an image gives a
type of another module. `interface` prints the first and then each Swift extension and conformance
of that name, and `members` lists all their members; `hierarchy`, `relationships`, `references` and
`specialize` take the first alone. An Objective-C class and a protocol of the same name, such as
`NSObject`, are not printed together.

Every subcommand except `host run` also takes these options:

| Option | Effect |
|---|---|
| `--source <selector>` | The source to inspect; see [Choosing a Source](#choosing-a-source). `local` when left out. |
| `--json` | Prints the result as one JSON document; see [Scripting](#scripting). |
| `--timeout <seconds>` | Gives up after this many seconds — including the time spent starting the background host. |
| `--no-spawn` | Fails instead of starting the background host when none is running. |

## A First Lookup

The usual lookup takes three commands — find the exact name, read the declaration, take the addresses:

```bash
runtime-viewer-cli search TextInput --image AppKit
runtime-viewer-cli interface NSTextInputContext --image AppKit
runtime-viewer-cli members NSTextInputContext --image AppKit --member insertText
```

More examples:

```bash
runtime-viewer-cli images --query SwiftUI
runtime-viewer-cli types --image Foundation --kind objc-class
runtime-viewer-cli hierarchy NSButton --image AppKit
runtime-viewer-cli relationships NSResponder --image AppKit
runtime-viewer-cli load ~/Projects/MyApp/Build/MyFramework.framework/MyFramework
```

### Naming Images

`--image` takes an absolute path or a short name. A short name is looked up among the images already
loaded, then the images mapped into the process that answers the command, then the dyld shared cache
and the system framework directories. Each step tries the file name without its extension first —
exactly, ignoring case — and then as a part of the name; when several images match, the first by full
path wins. So `--image AppKit` works on the first command of the day, and `--image libobjc.A` finds
`libobjc.A.dylib`. When a short name could match more than one image, pass the full path.

- *Without `--image`*, a command looks only in the images already loaded, and right after the
  background host starts there are none: the command fails with `imageNotFound`. Pass `--image`, or
  `load` the image first.
- *Paths are relative to your current directory*, as in any command. A name that is also a file in
  the current directory counts as a path: with a file called `AppKit` there, `--image AppKit` reads that
  file, not the framework.
- `export` exports one image: when a short name matches several, it takes the first by full path,
  so pass the full path when in doubt.

### Naming Types

A type is matched by its name, then by its display name, then by either one ignoring case. A Swift
type's display name includes its module: write `Combine.Just`, not `Just`, or the command fails with
`typeNotFound`. When unsure, run `search` first and copy the name it prints.

### Generic Swift Types

`specialize` binds the generic parameters of a Swift type, as
[Generic Specialization](Reading-Interfaces#generic-specialization) does in the app. List the
parameters and their candidates first, then pass one `--argument` per parameter, with the names `--list`
printed:

```bash
runtime-viewer-cli specialize Combine.Just --image Combine --list
runtime-viewer-cli specialize Combine.Just --image Combine --argument <Parameter>=<Type>
```

A candidate that is generic itself — marked `generic` in the list — cannot be bound from the command
line; specialize it in the app.

## What an Interface Includes

`interface`, `specialize` and `export` take `--options`:

| `--options` | The output |
|---|---|
| `default` (when left out) | The interface without address comments, with macro expansions folded as in the source — a class compiled from `@Observable` reads as it was written. |
| `full`, or `--full` | Everything: the implementation address of each method, each property's getter and setter, each ivar's offset, Swift vtable offsets, and every member a macro generated, as the binary holds it. The same options the [MCP server](MCP-Integration) prints with, except that the MCP server also applies your **Settings › Transformer** rules and `--full` does not. |
| `app` | What you set in the app: **Settings › Generation Options** and **Settings › Transformer**. Options you set for one image only, with the toolbar's **Generation Options** button, are not applied. |

See [Generation Options](Reading-Interfaces#generation-options) for what each option does.

```bash
runtime-viewer-cli interface NSView --image AppKit --full
runtime-viewer-cli interface NSView --image AppKit --options app
```

Addresses are *unslid* — the addresses a disassembler shows for the image on disk or in the dyld
shared cache — so they match a disassembler's database of the same build, and no other.

## Cross References and Addresses

`callers`, `callees` and `references` read the arm64 machine code of the images, as the Find
navigator's [cross references](Find-and-Cross-References#cross-references) do, and need a source that
runs arm64 code — on a Mac, one with Apple silicon. They read only images that have been indexed: name
the image with `--image`, which loads it, or `load` the others first.

A target is written as one of:

- `-[NSWindow makeKeyAndOrderFront:]` or `+[NSColor redColor]` — an Objective-C method.
- A Swift member as `members` prints it, such as `SwiftUI.ViewGraph.updateOutputs(at:)`.
- A symbol, with or without its leading underscore: `_objc_msgSend`, `CFRelease`, a mangled Swift name.
- An unslid address, `0x…`, together with `--image`.
- With `--selector` (for `callers` only), a selector: every send of it is listed.

```bash
runtime-viewer-cli callers '-[NSWindow makeKeyAndOrderFront:]' --image AppKit --scope image
runtime-viewer-cli callers makeKeyAndOrderFront: --selector --limit 200
runtime-viewer-cli callees '-[NSWindow makeKeyAndOrderFront:]' --image AppKit --include-runtime
runtime-viewer-cli references NSWindow --image AppKit
runtime-viewer-cli symbolicate 0x18a403a08 --image AppKit
```

- `--scope indexed` (the default) looks for callers and references in every indexed image;
  `--scope image` only in the image `--image` names.
- `--receiver <class>` keeps only the sends whose receiver is that class or is not known.
- `--include-runtime` keeps the calls to retains, releases and other runtime helpers in `callees`.
- `--limit <count>` stops after that many references.
- `symbolicate` takes any number of unslid addresses, in hexadecimal or decimal; without `--image`,
  each is read in the first image that contains it.

Quote a target that contains spaces, brackets or other characters your shell treats specially.

## Functions and Disassembly

`functions` lists the functions of the image `--image` names, in address order: where each starts,
its size, where its name came from — `symbol` (the symbol table), `objc` (an Objective-C method
list), `swift` (Swift metadata) or `-` (nothing) — and the name. A function nothing names shows who
calls it and where its address is taken instead, such as `(only called from -[NSCache initWithName:])`.

`disassemble` prints one function, decoded instruction by instruction, its operands as Capstone prints
them — a call's or a branch's target included, as an address. A comment at the end of each line names
what a call or a branch reaches, then every other address an instruction uses — a class, a
selector, a string, a variable.

```bash
runtime-viewer-cli functions --image Foundation --matching 'NSOperation '
runtime-viewer-cli functions --image Foundation --unnamed-only --limit 20
runtime-viewer-cli disassemble --image Foundation --name '-[NSOperation start]'
runtime-viewer-cli disassemble --image Foundation --address 0x180bcf260
runtime-viewer-cli disassemble --image Foundation --name '-[NSOperation start]' --compact
```

- `--matching <text>` keeps the named functions whose name, as printed, contains the text; the case
  must match.
- `--unnamed-only` lists only the functions nothing names. Finding who calls them reads the whole
  image's code, which takes a few seconds for a large framework.
- `--name` must equal the function's whole name, as the image spells it (`-[NSOperation start]`,
  `_CFRelease`) or demangled (`Foundation.Data.init(_:)`). When several functions share the name, the
  error lists their addresses: pick one with `--address`, which takes any address inside the function.
- Names here keep a C function's leading underscore and print a Swift name with its module.
- `--compact` prints the same heading and the same names in about 30% fewer characters — for a
  long function, or text handed to an agent. Each line starts with the instruction's offset into
  the function (`+0x1c`) instead of its address, and no column is padded. A branch to an
  instruction of the function goes to that offset (`cbz x0, +0x40`); a target outside it keeps
  its address, with its name in the comment. A message send's comment names the method alone
  (`-[NSOperation isReady]`), without the `_objc_msgSend$isReady` stub before it. With `--json`, the
  `text` field holds the compact text.

  ```text
  +0x34 cbz x0, +0x40
  +0x38 add x8, sp, #0x30
  +0x3c bl 0x1900375a0 ; -[NSView _transformToView:]
  +0x40 ldp q0, q1, [sp, #0x30]
  ```

  A source running an older RuntimeViewer — a process attached before an update, a Bonjour peer
  on an older version — answers with the default layout rather than an error.

## Exporting an Image

`export` writes every interface of one image to a directory, as
[Exporting Interfaces](Exporting-Interfaces) does in the app:

```bash
runtime-viewer-cli export AppKit --output ~/Desktop/AppKit-Interfaces --full --objc directory --swift directory
```

- `--objc`, `--swift` and `--cpp` choose the layout: `single` (the default) writes one `<Image>.h`,
  `<Image>.swiftinterface`, or `<Image>.hpp`; `directory` writes one file per type into
  `ObjCHeaders`, `SwiftInterfaces`, or `CPlusPlusHeaders` folders. Passing `--cpp` enables C++ export
  on any source; `--source kernel` includes C++ automatically.
- A `README.md` beside them records where the interfaces came from — the image's path, versions and
  UUID, the counts, and the options used. `--no-metadata` leaves it out.
- With `--options default` (the default), the files carry no address comments.
- The directory is created when missing but never emptied: files of the same name are overwritten and
  everything else stays. Export into a new directory each time.
- Progress is printed to standard error.

## Choosing a Source

Every command runs against one source, chosen with `--source`:

| Selector | Reaches |
|---|---|
| `local` (the default) | This Mac — the **My Mac** source. |
| `catalyst` | The Mac Catalyst runtime — **My Mac (Mac Catalyst)**. |
| `driverkit` | This Mac's DriverKit dyld shared cache — **My Mac (DriverKit)**, loaded on demand (alias `driverkitcache`). |
| `kernel` | *(Official releases)* This Mac's active boot kernelcache — **My Mac (Kernel)**, loaded on demand (alias `kernelcache`). |
| `exclavekit` | *(Official releases)* This Mac's ExclaveKit dyld shared cache — **My Mac (ExclaveKit)**, available on Exclave-capable Macs (M5 / A18 Pro and later) and loaded on demand (aliases `exclave`, `exclavekitcache`). |
| `pid:<number>` | A process attached earlier, by process identifier. |
| `process:<name>` | A process attached earlier, by name, ignoring case. When several attached processes share the name, the error lists their `pid:` selectors. |
| `engine:<identifier>` | Any other source: another Mac or device running Runtime Viewer on your network, or a source it shares. The identifier changes when the peer reconnects. |

`sources` lists every source the tool can reach, grouped by Mac or device, with the selector to pass
to `--source`. Devices on the network take a few seconds to connect; `--wait` keeps looking for that
many seconds, and answers sooner once the list has stopped changing:

```bash
runtime-viewer-cli sources --wait 5
```

While Runtime Viewer is running, the tool reaches every source the app has — the processes you
attached to in the app and the devices it found — see [The Background Host](#the-background-host).
Files you opened in the app and frameworks loaded with **Load Frameworks** are not available to the
tool; see [Runtime Sources](Runtime-Sources) for the kinds of source.

### Attaching from the Command Line

`attach` attaches to a running process, as **Attach Process** does in the app, and prints the selector
to use next — `pid:<number>` for a Mac process, `engine:<identifier>` for a process in the iOS
Simulator:

```bash
runtime-viewer-cli attach Finder
runtime-viewer-cli interface NSView --source pid:550 --image AppKit
runtime-viewer-cli detach 550
```

- Attaching needs what it needs in the app: System Integrity Protection disabled and the helper service
  installed in **Settings › Helper**; see [Attaching to Processes](Attaching-to-Processes). It also
  needs Runtime Viewer itself on the Mac, to take the library it loads into the process from.
- A name is matched against the process name and the executable's file name, exactly and ignoring case.
  When several running processes match, the error lists their identifiers; attach by identifier then.
- A process attached before is not attached twice: the existing source answers.
- Attaching changes the target process. Attach only when the question is about that live process.
- `detach` takes a process identifier, a `pid:` or `process:` selector, or the `engine:` selector of a
  device on the network; without one it uses `--source`. `local`, `catalyst`, `driverkit`, `kernel`,
  `exclavekit` and other
  sources cannot be detached. A detached
  process stays attached but is no longer a source, and is not reconnected later. A device on the
  network is only disconnected, and may be found and connected again.

When the app is not running, `catalyst` also needs the helper service.

### Shared Cache Images of an Attached Process

For a process attached on this Mac, the system's own images — AppKit, Foundation, UIKitCore and every
other image of the dyld shared cache — are answered by `local` or `catalyst`, which index each of them
once for every source. So `interface`, `members` and `load` of such an image never touch the target
process. The target's own images are still read in the target. A process running under Rosetta and
every process in the iOS Simulator read all their images themselves.

## Scripting

### JSON Output

With `--json`, standard output carries exactly one JSON document — except for a usage error (exit
status 64), which is printed to standard error only: the result, or on failure

```json
{
  "error": {
    "code": "typeNotFound",
    "message": "…"
  }
}
```

Progress and warnings always go to standard error, so a script can parse standard output whole. A type
appears with `name`, `displayName`, `kind`, `imagePath` and `imageName`; `kind` is a description such as
`Objective-C Class`, not a `--kind` value. Addresses in cross-reference and symbolication results are
hexadecimal strings, and `isComplete` is `false` when `--limit` cut the result short.

### Exit Status

| Status | Meaning |
|---|---|
| `0` | Success. |
| `1` | The command failed. Without `--json`, standard error ends with the failure code in brackets, such as `[typeNotFound]`; with it, the code is `error.code`. |
| `64` | The arguments could not be read: an unknown option, a missing value. |
| `69` | No background host was running and none could be started — or `--no-spawn` was given and none was running. |

The failure codes:

| Code | Meaning |
|---|---|
| `sourceUnavailable` | The source does not exist or is not connected. |
| `imageNotFound` | No image matches the path or name. |
| `imageLoadFailed` | The image exists but could not be loaded or indexed. |
| `typeNotFound` | No type matches the name. |
| `invalidArgument` | A value is malformed: a regular expression, a specialization argument, a path. |
| `specializationFailed` | The type could not be specialized with those arguments. |
| `exportFailed` | The export could not be written. |
| `targetNotFound` | No method, member, symbol or function answers to a cross-reference target. |
| `crossReferencesUnavailable` | The source cannot answer cross references, or this copy of Runtime Viewer was built without them. |
| `helperUnavailable` | The helper service is not installed or cannot be reached. |
| `applicationBundleNotFound` | No copy of Runtime Viewer was found to attach with. |
| `processNotFound` | No running process matches the identifier or name. |
| `ambiguousProcessName` | Several running processes share the name; the message lists them. |
| `attachFailed` | Attaching failed. |
| `hostBusy` | The background host is shutting down. Run the command again. |
| `cancelled` | The command was cancelled, or ran past `--timeout`. |
| `internalError` | Anything else. |

## The Background Host

The tool itself only sends commands. They are answered by a *host*, a process that keeps the sources
and their indexes ready between commands:

- *While Runtime Viewer is running, the app is the host.* Every source the app has is then available to
  the tool. When a second copy of the app runs, the first one stays the host.
- *Otherwise the first command starts a background host*, and later commands reuse it. Starting one
  costs a few seconds of indexing. It quits on its own after 600 seconds (ten minutes) without commands,
  and the next command starts another. Launching the app takes over from it; after the app quits, the
  next command starts a background host again, which reconnects the processes attached before.

```bash
runtime-viewer-cli host status
runtime-viewer-cli host stop
runtime-viewer-cli host restart
```

`host` and `host status` show whether a host is running, which kind it is — `application` or
`standalone` — and the images it has loaded; with no host running they print *No CLI host is running.* `host stop` asks the host to
quit once its commands finish; `host restart` stops it and starts a fresh one.

To watch a host at work, run one in the foreground; `--idle-timeout 0` keeps it running until you
press Control-C:

```bash
runtime-viewer-cli host run --idle-timeout 0
```

A background host's output goes to `~/Library/Application Support/RuntimeViewer/CommandLineHost/host.log`.
A host serves only the user who started it.

### Environment Variables

| Variable | Effect |
|---|---|
| `RUNTIME_VIEWER_CLI_IDLE_TIMEOUT` | Seconds a background host waits without commands before quitting; `0` never quits. |
| `RUNTIME_VIEWER_CLI_HOST_DIRECTORY` | Where the host keeps its socket and records, instead of `~/Library/Application Support/RuntimeViewer/CommandLineHost`. |
| `RUNTIME_VIEWER_APP_BUNDLE` | The copy of Runtime Viewer a background host attaches with, when it is not the installed one. |

## Agent Plugin

The `runtime-viewer` plugin teaches coding agents such as Claude Code and Codex to use the tool: which
command answers which question, how images, types and sources are named, which options carry member
addresses, the JSON and exit-status contract, and the traps that give a plausible but wrong answer. It
contains instructions only — the tool itself comes with the app, so install the tool as described
[above](#installing-the-tool) first.

In Claude Code, inside a session:

```
/plugin marketplace add MxIris-Reverse-Engineering/RuntimeViewer
/plugin install runtime-viewer@runtimeviewer
```

In Codex:

```bash
codex plugin marketplace add MxIris-Reverse-Engineering/RuntimeViewer
codex plugin add runtime-viewer@runtimeviewer
```

An installed plugin picks up a new revision only when its version changes. To update it, run
`claude plugin marketplace update runtimeviewer` and then
`claude plugin update runtime-viewer@runtimeviewer` for Claude Code, or
`codex plugin marketplace upgrade runtimeviewer` for Codex.

## Limits

- *Files are not available.* Arbitrary files opened in File Mode — a dyld shared cache of another
  macOS version or a binary built for another platform — are not served by the tool; open those in
  the app (see [Opening Files](Opening-Files)). This Mac's own DriverKit dyld shared cache is
  available through `--source driverkit`, and in official releases this Mac's active boot kernelcache
  (`--source kernel`) and ExclaveKit dyld shared cache on Exclave-capable Macs (`--source exclavekit`)
  are available too — all without cross references.
- *The tool and the app must speak the same protocol.* The current protocol version is 8 (adding
  `--source exclavekit`). When the app that answers speaks another
  protocol version, commands fail with `internalError` and a message that says so; update the app, or
  use the tool inside it. A background host that speaks another protocol version is replaced on its
  own, unless you pass `--no-spawn`.
- *A dropped connection* is retried once for commands that only read. `export`, `attach` and `detach`
  are not retried; run them again.
- *`Socket path is longer than 103 bytes`* means a long user name pushed the host's directory past the
  limit for a socket's path. Set `RUNTIME_VIEWER_CLI_HOST_DIRECTORY` to a short directory such as
  `/tmp/rvcli`.
- *The first interface that uses an SDK module waits* while Runtime Viewer reads that module's
  interface from the SDK — about two minutes for UIKit, then it is kept. See
  [Imported C Types](Reading-Interfaces#imported-c-types).

## Related Pages

- [MCP Integration](MCP-Integration) — the same engine for LLM clients, through the app.
- [Runtime Sources](Runtime-Sources) — the kinds of source the app and the tool can reach.
- [Attaching to Processes](Attaching-to-Processes) — the helper service and SIP.
- [Exporting Interfaces](Exporting-Interfaces) — exporting from the app, C++ included.
