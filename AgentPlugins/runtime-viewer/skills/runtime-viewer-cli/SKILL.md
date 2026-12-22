---
name: runtime-viewer-cli
description: >-
  Reading Objective-C, Swift and C++ interfaces, class hierarchies and member addresses from a live
  runtime or this Mac's DriverKit / Kernel / ExclaveKit cache — this Mac, Mac Catalyst, DriverKit,
  Kernel, ExclaveKit (official releases), an attached process, a Bonjour peer — with
  runtime-viewer-cli, RuntimeViewer's command-line tool: images, types, search, interface, members,
  specialize, export, callers, callees, references, symbolicate, functions, disassemble, sources,
  attach and its background host. Read before running it. Triggers on runtime-viewer-cli,
  RuntimeViewer CLI, "export this framework's headers", "who calls this method", "disassemble this
  method".
---

# runtime-viewer-cli

RuntimeViewer without its window. The tool runs the same engine as the
[RuntimeViewer](https://github.com/MxIris-Reverse-Engineering/RuntimeViewer) app and its MCP
server, driven from a shell or a script: list images and types, print a type's Objective-C,
Swift or C++ interface, its hierarchy, relationships and member addresses, specialize a generic Swift
type, or export every interface of an image to disk — as text or as JSON.

**It reads this Mac's live runtimes, installed DriverKit shared cache, and (in official builds)
active boot kernelcache and ExclaveKit shared cache, never arbitrary files at rest.** Answers come
from a process running now — this Mac's local runtime, its Mac Catalyst runtime, a process you
attach to, or another RuntimeViewer reached over Bonjour — or from this Mac's own DriverKit dyld
shared cache (`--source driverkit`), Preboot kernelcache (`--source kernel`, official builds only),
or ExclaveKit dyld shared cache (`--source exclavekit`, official builds only on Exclave-capable Macs such as M5 / A18 Pro and later),
all loaded on demand without cross references. Every answer — declarations and addresses alike —
belongs to the OS build of that host. It cannot read files opened in File Mode, an archived dyld
shared cache of another OS version, or a binary built for another platform; use a static Mach-O
reader for those, such as the `swift-section` CLI (the `swift-section-cli` skill of the
`swift-section` plugin).

## 0. Find the tool

RuntimeViewer ships it inside the app from 3.0.0-beta.5 on, signed and notarised with it:

```bash
command -v runtime-viewer-cli \
  || ls /Applications/RuntimeViewer.app/Contents/Applications/runtime-viewer-cli
runtime-viewer-cli --version
```

There is no installer step: to call it by its short name, symlink that file into a directory on
`PATH`. A checkout of the repository also builds it — `swift build -c release --product
runtime-viewer-cli` in `RuntimeViewerCommandLine/`, macOS 15 or later. Build release: a debug
build pairs with the debug app and never sees the released one (§5). Such a build from the public
sources has **no cross references** (below); the copy inside the app has them.

`runtime-viewer-cli help <subcommand>` is generated from the code and is authoritative for every
flag. For the `host` subcommands write `runtime-viewer-cli host <subcommand> --help` —
`help host run` falls back to the top-level help.

## 1. Pick the command

| The question | Command |
|---|---|
| Which images can be queried | `images [--loaded] [--query <text>]` |
| Load a Mach-O by path (or kernel bundle ID on `--source kernel`) and index it | `load <path> [--include-cpp]` |
| The types of an image | `types --image <image> [--kind <kind>]... [--include-cpp]` |
| The exact name of a type | `search <text> [--image <image>] [--regex] [--kind <kind>]... [--include-cpp]` |
| A type's declaration | `interface <type> --image <image> [--full \| --options default\|full\|app]` |
| Its superclass chain | `hierarchy <type> --image <image>` |
| Its subclasses and conforming types, across the loaded images | `relationships <type> --image <image>` |
| The implementation addresses of its members | `members <type> --image <image> [--member <text>]` |
| A generic Swift type with its parameters bound | `specialize <type> --image <image> --list`, then one `--argument <Parameter>=<Type>` per parameter |
| Every interface of one image, on disk | `export <image> --output <directory> [--full] [--objc single\|directory] [--swift single\|directory] [--cpp single\|directory] [--no-metadata]` |
| Which sources the host can reach, and how to name each | `sources [--wait <seconds>]` |
| Who calls a function or method, or sends a selector | `callers <target> [--selector] [--image <image>] [--scope image\|indexed] [--receiver <class>] [--limit <n>]` |
| What a function or method calls, sends and uses, in order | `callees <target> [--image <image>] [--include-runtime] [--limit <n>]` |
| Who uses a class or a Swift type | `references <type> [--image <image>] [--scope image\|indexed] [--limit <n>]` |
| What an address is: a function and the offset into it, a stub, a slot, a string | `symbolicate <address>... [--image <image>]` |
| An image's functions, named or not; who calls one nothing names | `functions --image <image> [--unnamed-only] [--matching <text>] [--limit <n>]` |
| A function's code, every address named in a comment | `disassemble --image <image> (--address <address> \| --name <name>) [--compact]` |
| A running process as a source | `attach <pid \| name>`, later `detach` (§6) |
| The background host | `host [status]`, `host stop`, `host restart`, `host run` (§5) |

Every subcommand also takes `--source <selector>` (§2), `--json` (§3), `--timeout <seconds>`
and `--no-spawn` (fail instead of starting a host). `--kind` takes `objc-class`,
`objc-protocol`, `objc-category`, `swift-class`, `swift-struct`, `swift-enum`,
`swift-protocol`, `swift-typealias`, `swift-extension`, `swift-conformance`, `c-struct`,
`c-union`, `cpp-class`, `cpp-class-template`, `cpp-namespace`. Passing any `cpp-*` kind or
`--source kernel` enables C++ objects automatically; on other sources pass `--include-cpp` to
`types`, `search` or `load`. `interface`, `hierarchy`, `relationships` and `members` fall back
to C++ automatically.

The usual lookup is three commands — find the exact name, read the declaration, take the
addresses:

```bash
runtime-viewer-cli search TextInput --image AppKit
runtime-viewer-cli interface NSTextInputContext --image AppKit --full
runtime-viewer-cli members NSTextInputContext --image AppKit --member insertText
```

Cross references read the arm64 code of the images the engine has **indexed** — `load` the
others, or name one with `--image`, which loads it. A target is `-[Class selector]` /
`+[Class selector]`, a Swift member as `members` prints it, a symbol with or without its
leading underscore, or an unslid `0x…` address, which needs `--image`. Addresses in and out
are unslid, as IDA and `dyld_info` show them. `--json` rows carry hexadecimal-string
addresses and the same fields as the MCP tools; `isComplete: false` means `--limit` cut the
result short. A file source, `--source driverkit`, `--source kernel` or `--source exclavekit` cannot
answer (`crossReferencesUnavailable`).

**`callers`, `callees`, `references`, `symbolicate`, `functions` and `disassemble` exist in
official builds only** — the tool inside a released app. A tool built from the public sources
leaves them out of `--help` and fails every one of them with `crossReferencesUnavailable`
(*This build of RuntimeViewer does not include cross references; official releases do.*). The
host that runs the command decides: the running app, or else the background host the tool starts
from itself. Missing from `--help`? Use the app's copy, not a checkout's build.

```bash
runtime-viewer-cli callers '-[NSWindow makeKeyAndOrderFront:]' --image AppKit --scope image
runtime-viewer-cli callers makeKeyAndOrderFront: --selector --limit 200 --json
runtime-viewer-cli callees _objc_storeStrong --image libobjc --include-runtime
runtime-viewer-cli symbolicate 0x18a403a08 --image AppKit
```

`functions` and `disassemble` print a Swift name demangled with its module, and a C name with its
leading underscore — unlike `callers` / `callees`, which drop it. When nothing matches,
`functions` prints `No functions matched in <image>.`; each reports its count on stderr. Both need
`--image`; the image need not be indexed. A function nothing names is listed and headed with
who calls it and where its address is taken (`(only called from …)`, `(no caller found)`),
which takes a scan of the whole image. `--name` must equal the whole name, as spelled
(`-[NSOperation start]`, `_CFRelease`, `_$s…`; a Swift name rebuilt from metadata is `$s…`) or demangled; a name several functions share fails
with their addresses — use `--address`, any address inside the function. `--matching` is a
case-sensitive substring of the printed name.

```bash
runtime-viewer-cli functions --image Foundation --unnamed-only --limit 20
runtime-viewer-cli disassemble --image Foundation --name '-[NSOperation start]'
runtime-viewer-cli disassemble --image Foundation --name '-[NSOperation start]' --compact
```

`disassemble --compact` prints the same heading and every name but a repeated selector stub's, in about 30% fewer characters. Use it for a long
function, or whenever the text is for you to read rather than for a person to line up against
IDA. What changes, and nothing else does:

- Each line starts with the instruction's **offset into the function** (`+0x1c`, the first one
  `+0x0`) instead of its address; the heading's start address plus the offset is the address
  `callers`, `symbolicate` and the default layout print. No column is padded.
- A branch to an instruction of the function is written as that offset (`cbz x0, +0x40`,
  `b.eq +0x468`) — the only operand rewritten. A target outside the function keeps its address,
  which `disassemble --address` and `symbolicate` take as it is, with its name in the comment.
- A message send's comment names the method alone (`bl 0x18800edd0 ; -[NSOperation isReady]`),
  without the `_objc_msgSend$isReady` stub the default layout puts before it; a send nothing
  recognized keeps the stub's name.

```text
+0x6c tbnz w0, #0, +0xb0
+0x7c ldr x20, [x8, #0x9f8] ; class NSString (GOT slot)
+0x8c bl 0x180d82f80 ; __NSMethodExceptionProem
```

`--compact` goes with `--json`: the result's `text` is the compact text.
The MCP tool `Disassemble` takes the same choice as `compact: true`. A source running an older
RuntimeViewer (a process attached before an update, an older Bonjour peer) answers with the
default layout instead.

## 2. How names resolve

### Images: `--image`

- An absolute path is taken as is. A short name is looked up in the images already loaded,
  then the images mapped into the host process, then the system catalog (the shared cache,
  framework directories, or kernelcache fileset bundle IDs). Each step tries an exact match on
  the full image identifier (such as `com.apple.kernel` or `com.apple.iokit.IOSurface`), then the
  file name without its extension, then the trailing dot-separated segment of a bundle ID (so
  `--image IOSurface` hits `com.apple.iokit.IOSurface`), and finally a substring, case-insensitively;
  several hits resolve to the first by full path — the answer does not depend on how warm the host
  is. `--image AppKit` works on a fresh host; `--image objc` hits `libobjc.A.dylib`.
- **Without `--image`, only images already loaded are searched**, and a fresh host has none:
  the command fails with `imageNotFound`. Pass `--image`, or `load` the image first.
- The client turns paths into absolute ones before they reach the host, whose working directory
  has nothing to do with yours. **A bare name that is a regular file in the current directory
  counts as a path**: with a file called `AppKit` in the working directory, `--image AppKit`
  reads that file, not the framework. Directories never count.
- `export` needs a name that resolves to exactly one image.

### Types

The type argument is matched against the type's `name`, then its `displayName`, then either one
case-insensitively, descending into specializations that already exist. A Swift type's
`displayName` is **module-qualified** and its `name` is a mangled form, so it is
`Combine.Just`, never `Just` — the bare name fails with `typeNotFound`. The exception is a type
declared in a function or closure body, which is listed the way a reader says it, after the
function and without modules: `Visitor #1 in TableDataSource.performDrop(to:)`. C++ types use
their qualified names (such as `std::bad_alloc`, `IOSurfaceRoot`, or nested `IOFence::MetaClass`),
and `types` / `search` print that qualified name in flat tables. When unsure,
`search` first and copy the name it prints.

### Sources: `--source`

| Selector | Reaches |
|---|---|
| `local` (default) | The local runtime of the host |
| `catalyst` | The Mac Catalyst runtime. With RuntimeViewer running it is the app's own and needs nothing else; a standalone host needs the helper daemon and the Catalyst helper inside RuntimeViewer.app |
| `driverkit` (alias `driverkitcache`) | This Mac's DriverKit dyld shared cache (`My Mac (DriverKit)`), listed when a readable DriverKit cache is installed and loaded on demand. When the app is the host, it wakes a dedicated file service instance and suspends it 30 s after the last CLI request finishes (while no window is on it); in a standalone host it loads in-process until the host exits. Cannot be detached; cross references report `crossReferencesUnavailable` |
| `kernel` (alias `kernelcache`, official builds only) | This Mac's active boot kernelcache (`My Mac (Kernel)`), listed when a readable Preboot kernelcache is present and loaded on demand with the same wakeup/parking lifecycle as `driverkit`. Images are named by bundle identifier (`com.apple.kernel`, `com.apple.iokit.IOSurface`) and C++ types are enabled by default. Cannot be detached; cross references report `crossReferencesUnavailable` |
| `exclavekit` (aliases `exclave`, `exclavekitcache`, official builds only) | This Mac's ExclaveKit dyld shared cache (`My Mac (ExclaveKit)`), listed on Exclave-capable Macs (M5 / A18 Pro and later) when a readable ExclaveOS ExclaveKit shared cache is present and loaded on demand with the same wakeup/parking lifecycle as `driverkit`. Does not enable C++ by default; cannot be detached; cross references report `crossReferencesUnavailable` |
| `pid:<n>` | A process attached earlier, by process identifier |
| `process:<name>` | A process attached earlier, by name, case-insensitively; several matches are an error that lists their `pid:` selectors |
| `engine:<id>` | Any engine the host knows — Bonjour peers and the engines they forward; the identifier changes when the peer reconnects |

`sources` prints every selector the host can serve, grouped by host. A host that has just
started brings its engines up asynchronously and retries a miss every 100 ms for 8 s, so a
selector that really does not exist takes those 8 s to fail with `sourceUnavailable`.

## 3. Reading the output

### Annotations: `--options` and `--full`

| `--options` | What the output carries |
|---|---|
| `default` (the default) | The library defaults — **no address or offset comments** |
| `full`, or `--full` | Everything — the set the app's MCP server uses |
| `app` | Whatever the RuntimeViewer app is configured to show: read live when the app is the host, otherwise from its saved settings |

With `--full`, an Objective-C method ends in `// IMP: 0x…`, a property in
`// getter IMP: 0x… // setter IMP: 0x…`, an ivar in `// offset: <n>`. A Swift member gets its
comments on the lines **above** it: `// Address: 0x…`, `// Address (getter): 0x…`,
`// VTable offset: <n>`.

**Macro expansions are folded except under `--full`.** By default a class compiled from
`@Observable` reads as its source does — `@Observation.Observable` on the class, each tracked
property a plain `var` — and the members the macro generated are left out: the
`_$observationRegistrar`, the `_x` storage, `access(keyPath:)`, `withMutation(keyPath:_:)` and the
`extension …: Observation.Observable`. A folded `var` keeps its storage's field offset comment;
`--full` prints everything the macro generated as the binary holds it.

`members` prints `ADDRESS`, `KIND`, `NAME` and `SYMBOL` for each member; `--member` is a
case-insensitive substring filter on the name.

**A name the image lists more than once is answered as one.** An image lists a type imported from
C and its own extension and conformances of it under one name (`__C.AudioChannelLayout`), and a type
of another module as an extension entry and a conformance entry of one name. `interface` prints the
first entry and then each Swift extension and conformance entry of that name; `members` lists the
members of all of them. `hierarchy`, `relationships`, `references` and `specialize` take the first
alone, and an Objective-C class and a protocol of one name (`NSObject`) are never joined.

**Imported types print under their module and Swift name.** Where the serving Mac has the
image's SDK — Xcode, or the Command Line Tools for macOS and Mac Catalyst images — a Swift
interface prints `__C.UITraitCollection` as `UIKit.UITraitCollection` and a type the SDK renames
under its Swift name (`UIKit.__UICellConfigurationState`, `PencilKit.PKDrawingReference`), and an
Objective-C header carries the SDK's `NS_SWIFT_NAME(...)` / `NS_REFINED_FOR_SWIFT`. The first time
an SDK module is needed, the command waits while its interface is generated — about two minutes for
UIKit, cached after. Without the SDK (an iOS image with only the Command Line Tools, a device, an
injected process) `__C.` names stay — except a C type the binary's own descriptors rename, which
prints under that Swift name with no module (`AnyWeakAttribute` for AttributeGraph's
`AGWeakAttribute`), its declaration, member types and extensions alike. A type imported as a member
(`NSAttributedString.Key`) keeps its C name without the SDK. The app's Settings › Generation Options ›
Imported Type Names: C prints every one as the binary mangles it (`__C.AGWeakAttribute`) instead, which
`--options app` takes over — the global value only: what the app sets for one image does not reach the
tool.

**Addresses are unslid virtual addresses** — what a disassembler shows for the image on disk or
in the dyld shared cache. They are valid in a database built from the same build, which for a
shared-cache image means a cache with the same UUID, and in no other.

### `--json`

Standard output then carries exactly one JSON document: the result, or
`{"error":{"code":…,"message":…}}`. Progress and warnings always go to standard error, so a
script can parse standard output whole. A type appears as `name`, `displayName`, `kind`,
`imagePath` and `imageName`; `kind` is a display string such as `Objective-C Class` or
`Swift Struct`, not a `--kind` value.

### Exit status

| Status | Meaning |
|---|---|
| `0` | Success |
| `1` | The command failed. The code is `error.code` in JSON, or the bracketed word ending the message on standard error (`… [typeNotFound]`) |
| `64` | Bad arguments |
| `69` | No host was running and none could be started — or `--no-spawn` was given |

The failure codes: `imageNotFound`, `imageLoadFailed`, `typeNotFound`, `sourceUnavailable`,
`invalidArgument`, `specializationFailed`, `exportFailed`, `helperUnavailable`,
`applicationBundleNotFound`, `processNotFound`, `ambiguousProcessName`, `attachFailed`,
`hostBusy`, `unsupportedProtocolVersion`, `cancelled`, `internalError`, and for the
cross-reference subcommands `crossReferencesUnavailable` (a file source, an older peer, or a
build without cross references).

## 4. Exporting a whole image

```bash
runtime-viewer-cli export AppKit --output ./AppKit-Interfaces \
  --full --objc directory --swift directory
```

- `--objc`, `--swift` and `--cpp` default to `single`: one `<Image>.h`, `<Image>.swiftinterface`,
  or `<Image>.hpp`. `directory` writes `ObjCHeaders/`, `SwiftInterfaces/` and `CPlusPlusHeaders/`
  with one file per type, which is what lets a type be found by file name. Passing `--cpp` enables
  C++ export on any source; `--source kernel` includes C++ automatically. Two types that would share a file — Swift private
  types of the same name, whose names leave out the discriminator, or names that differ only in
  case — are told apart by `-2`, `-3`, … before the extension.
- A `README.md` beside them records the provenance: the tool's version and commit, the image's
  path, bundle versions, install name and Mach-O UUID, the counts — `Failed:` says whether every
  type made it to disk — and every option used. `--no-metadata` leaves it out.
- **Without `--full` the files carry no address comments.**
- The output directory is created when missing but never emptied: files of the same name are
  overwritten and everything else stays. Export into a fresh directory, or one export ends up
  mixed with another.
- Progress goes to standard error. An export is not retried when the connection to the host
  drops; run it again.

## 5. The background host

The tool is a client. The first command starts a background **host** process (`host run`) that
owns the runtime engines and keeps their indexes warm; later commands reuse it, and a cold
start costs a few seconds of indexing.

- **It exits by itself** after 600 s without connections or commands, and the next command
  starts a new one. `RUNTIME_VIEWER_CLI_IDLE_TIMEOUT` (seconds, `0` for never) changes that for
  the hosts the tool starts.
- **A running RuntimeViewer app is the host.** On launch it takes over from a standalone host,
  and from then on its attached processes and Bonjour peers are sources for the tool too.
  `host status` shows who is serving: `Kind: application` or `Kind: standalone`. When the app
  quits, the next command starts a standalone host again.
- **Debug and release builds are separate worlds.** A release tool keeps its socket and records
  in `~/Library/Application Support/RuntimeViewer/CommandLineHost/` and pairs with the released
  app; a debug build uses `RuntimeViewer-Debug/` and the debug app. Neither sees the other's
  host. `RUNTIME_VIEWER_CLI_HOST_DIRECTORY` moves the directory.
- `host.log` in that directory holds the output of a host the tool started. To watch one
  directly, run `runtime-viewer-cli host run --idle-timeout 0` in the foreground.
- A host serves only its own user: the socket is `0600` and the peer's uid is checked.
- `--timeout` bounds the whole call — waiting for the start-up lock, starting the host, and its
  answer — so it is a real upper bound for a script.
- When the connection drops, a read-only command is retried once; `export`, `attach` and
  `detach` never are.
- Current protocol version is 8 (adding `--source exclavekit`). A standalone host speaking a
  different protocol version is replaced automatically. An app that does is an error: update the app
  or the tool.

## 6. Attaching to a running process

`attach <pid | name>` injects RuntimeViewer into a running process and makes its runtime a
source, then prints the selector to use — `pid:<n>` for a Mac process, `engine:<id>` for a
Simulator process. It changes the target process: use it only when the question is about that
live process.

- **Prerequisites** are the app's: System Integrity Protection disabled, the helper daemon
  installed (RuntimeViewer → Settings → Helper Service), and a RuntimeViewer.app to take the
  injected payload from. A standalone host looks for the app through `host run --app-bundle`,
  then `$RUNTIME_VIEWER_APP_BUNDLE`, then the app enclosing the tool, then the installed app;
  when all four fail, `attach` reports `applicationBundleNotFound`.
- A name matches the process name or the executable's file name, exactly and
  case-insensitively; several matches fail with `ambiguousProcessName` and list their pids. A
  process attached before is answered from its existing engine, never injected twice.
- Every host that starts reconnects the processes injected earlier. `detach` drops one: it
  stays injected but is no longer a source and is not reconnected. The record of injected
  processes is shared by debug and release builds.
- **The shared cache images of a process attached on this Mac are answered by `local` and
  `catalyst`**, which keep each of them once for every source: `interface`, `members`,
  `hierarchy` and `load` of AppKit, Foundation or UIKitCore never touch the target process, and
  `search` covers every shared cache image indexed in either, not only those the target loaded.
  After `load` of a shared cache image the target never loaded, `images --loaded` lists it for
  the source while the target's own list stays as it was. The target's own images are still read
  in the target; the first `specialize` of one of its own generic types waits for the target to
  index the shared cache images it uses. A process under Rosetta, one started with
  `DYLD_SHARED_REGION` or `DYLD_SHARED_CACHE_DIR`, and every Simulator process keep reading every
  image themselves.

## 7. Traps

- **`images` without `--loaded` lists thousands of shared-cache images.** Pair it with
  `--query`.
- **`Socket path is longer than 103 bytes`** — a long user name pushes the default host
  directory past the Unix-socket path limit. Point `RUNTIME_VIEWER_CLI_HOST_DIRECTORY` at a
  short directory such as `/tmp/rvcli`.
- **`specialize` binds only leaf candidates.** A candidate that is generic itself (marked
  `generic` in `--list`) needs the app.
- **`sources --wait` answers early once the list has not changed for 3 s.** A peer found just
  before that may still show as not connected — run it again.
- **`detach` on a Bonjour peer only disconnects it**; the browser may find it and connect
  again.
- **A debug tool next to the released app**: the debug standalone host sees the running release
  app as a Bonjour peer and mirrors its engines. Use the release tool to avoid the duplicates.
