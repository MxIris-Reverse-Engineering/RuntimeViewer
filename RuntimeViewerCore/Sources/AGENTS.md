# AGENTS.md — RuntimeViewerCore sources

Where a file goes in this package's six Swift targets, and what every engine command declares.
Background: `Documentations/Evolutions/0073-core-source-layout.md`.

New to this package? Its module maps — what each target does, where its code is, its key flows, how
to make the common changes, its tests and traps — start at
`Documentations/ModuleMaps/RuntimeViewerCore/README.md`.

## Every command says how it is routed

An engine that borrows shared cache images hands a request about one of them to the image's owner
(`RuntimeEngine.dispatch`), so every `RuntimeEngineCommand` — Core's own and a command extension's —
declares which kind it is:

- **About one image**: `subjectImagePath` returns that image's path, and the owner answers. Add
  `isForegroundLoad` when the request loads an image for the user, `indexesSubjectImage` when it
  indexes its image.
- **About every image**: the command conforms to `RuntimeEngineSpanningCommand` (or
  `RuntimeEngineSpanningProgressCommand`) — Core's in `SharedCache/RuntimeEngine+SpanningCommands.swift`,
  an extension module's in a file of its own — saying how the participants' answers combine.
- **Neither**: `subjectImagePath` stays `nil` and nothing conforms; the serving process alone answers.
  Say why in the command's doc comment: a question about the process itself, or one an owner cannot
  answer for this engine (its dependencies, its rpaths).

`SharedCacheRoutingDeclarationTests` lists every built-in command with its kind and fails on one it
does not list; a command extension's module tests its own the same way, against what its `install()`
puts on a connection (`CrossReferenceSharedCacheRoutingTests`; that check runs in official builds only,
since an open-source build installs no cross-reference command).
Never make a payload answer a new command before it can work: an injected payload of an earlier
release drops the connection on a command it does not know (PR121.73). Background:
`Documentations/Evolutions/0081-shared-cache-images-across-engines.md`.

## The C++ records of Objective-C type encodings

An image's Objective-C type encodings record the structs and unions they use, C and C++ alike. **An image's
C++ section claims the ones that are C++** (`Sections/CPlusPlus/RuntimeEngine+EncodedRecords.swift`,
`CPlusPlusEncodedRecordClaim`): merged into the one class of their name, or listed as classes of their own.

- Only requests that list C++ objects see the claim; every other requester keeps every record in the C list.
- The claim happens once the engine holds both sections of the image. Listing, hierarchy and relationships
  never build a section for it, or an image the user never opened would be indexed; printing a C++ page
  builds the image's Objective-C section, and a request answering C records with C++ builds the C++ section,
  because the app's interface cache keeps a first answer until the next data change.
- A C record is answered with its C++ class only for an `interface(for:)` with
  `answersClaimedRecordsWithCPlusPlusClasses`, which the app sends when it resolves a link and nowhere else:
  an object opened as a C record — from Open Quickly, a bookmark, Find — shows its C page, as its own list
  shows it, and exports, MCP and the CLI print C.

Background: proposal `cplusplus-records-from-objc-encodings`.

## One top-level type per file

- Every top-level type gets a file named after it (`RuntimeObjectKey.swift`). An extension of a type
  declared elsewhere gets one named `ExtendedType+Purpose.swift` (`RuntimeEngine+Search.swift`,
  `String+PathComponents.swift`).
- A type's own extensions stay in its file. One that belongs to another feature goes into that
  feature's directory as `Type+Feature.swift`, the way each feature's `RuntimeEngine+Feature.swift`
  does.
- These stay with the type they serve instead of getting a file: `private` and `fileprivate` helper
  types and extensions; nested types, which stay inside their parent or in the extension that declares
  them (the command structs of `RuntimeEngine+Commands.swift`); a typealias, global variable or function
  only one type uses. `HelperService/RuntimeRequests.swift`, a list of one-line retroactive
  conformances, is the one file that holds several.
- A member that a type in another file needs is `internal`, not `fileprivate`. Splitting the old
  multi-type files widened a few for that reason: the XPC connection base classes' members their
  subclasses use, and the `RuntimeSwiftSection` methods its factory calls.
- `@Loggable`'s logger is private to the file that declares it. An extension in a file of its own that
  logs, a `RuntimeEngine` extension above all, gets a `private` log type of its own
  (`RuntimeEngineCommandExtensionLog` in `Engine/Commands/RuntimeEngine+CommandExtensions.swift`).
- File names are unique within a module: the compiler rejects two files with the same name.
- No directory may be called `build`, `Products`, `DerivedData` or `Archives`. The repository's
  `.gitignore` ignores those names anywhere, and git on macOS matches them regardless of case; that is
  why the derived data code lives in `DerivedDataStorage/`.

## Directories by feature

A feature's models, its implementation and its `RuntimeEngine+Feature.swift` share a directory. Models
that several features use live in `Objects/`, `Interfaces/` and `Images/`.

`RuntimeViewerCore`:

| Directory | What it holds |
|-----------|---------------|
| `Engine/` | `RuntimeEngine` itself, and what every feature uses: host info, data change events, image path canonicalization |
| `Engine/Commands/` | The command mechanism: `RuntimeEngineCommand`, command names, the registrar, progress envelopes, withdrawing and forwarding requests |
| `Engine/Serving/` | Serving an engine to other processes: the connection server, the proxy server, remote engine descriptors |
| `Images/` | Where an engine's images come from and how they are read: reading modes, catalogs, the image index, image nodes, dyld helpers |
| `Objects/` | `RuntimeObject`, its kinds and counterparts, member addresses, private declarations, loading progress |
| `Interfaces/` | `RuntimeObjectInterface`, its wire response, comment structure, text ranges, Swift generation options |
| `Sections/`, `Sections/ObjC/`, `Sections/Swift/`, `Sections/CPlusPlus/` | An image's Objective-C, Swift and C++ sections, their factories, the Objective-C and Swift interface indexers, the C++ object tree builder and interface printer, and the protocols the engine holds them through |
| `Search/`, `Search/Corpus/`, `Search/Matching/` | Find: query and result models; building, keeping and snapshotting the corpora; text and member matching |
| `Relationships/` | The Inspector's relationship rows and the Find navigator's relationship trees |
| `Specialization/` | Generic specialization |
| `Bookmarks/` | Bookmarks and bookmark scopes |
| `SharedCache/` | Borrowing shared cache images from the engines that own them: the owners, handing a request about one image to its owner, and combining the answers of a request about every image |
| `BackgroundIndexing/`, `Export/`, `DerivedDataStorage/`, `File/` | Those features |
| `FrameworkInstance/` | Load Frameworks' instances of the framework service: the instance, its key, credential and launch payload, the host the service runs and the catalog that lists what was loaded into it |
| `ImageLoadDiagnosis/` | Why dyld refused an image: its message read apart, its search retraced in the process that tried, and what to load first |
| `LocalService/` | The local XPC service's key, credential and the host its services run |
| `TypeNames/` | The SDK type index: the per-process switch (`RuntimeTypeNames`), the index, where its cache lives, its status on the wire and the engine's side of it |
| `Transformer/` | `Transformer.Configuration` and the transformer modules it re-exports |
| `Extensions/` | Standard library extensions |

`RuntimeViewerCommunication`: `RuntimeSource`, `RuntimeDeviceMetadata` and `RuntimeCommunicator` at the
root. `Connections/` holds the connection protocols and what every transport shares, with one directory
per transport: `DirectTCP/`, `LocalSocket/`, `Network/` (with the Bonjour discovery), `Stdio/`,
`XPCMachService/`, `XPCService/`. `Messaging/` holds the message channel, `HelperService/` the helper
daemon's request protocols, its mach service name and the protocol version.

`RuntimeViewerCrossReferences`: the commands and the engine interface at the root, the wire types in
`Models/`, scanning and querying in `Analysis/`. **Only `Analysis/` may import swift-disassembler's
`CrossReferenceAnalysis` or `AnnotatedDisassembly`**, and each of its files is wrapped whole in
`#if SwiftDisassembler`: the package's trait of that name, off by default, is what official builds turn on,
and the public sources must build without it. Everything else in the module compiles in both builds —
the wire types, the command structs (the request's wire format), the client methods, `install()`, and the
helpers they use that need no analysis (`MemberAddressMatching`, `ObjectiveCMethodName`, at the root). An
extension of such a type that takes the analysis's types goes into `Analysis/` as `Type+CodeFunction.swift`
(`RuntimeFunctionRow+CodeFunction.swift`); a command's `perform(on:)` that calls the analysis sits in
`#if SwiftDisassembler` and throws `RuntimeCrossReferenceError.unavailableInThisBuild` otherwise. Build
and test with and without `--traits SwiftDisassembler`. Behaviour of the two builds:
`RuntimeCrossReferences.isAvailable`. `RuntimeViewerInjection`, `RuntimeViewerService` (the
helper daemon's entry point) and `RuntimeViewerUtilities` are flat.

This file sits in `Sources/` rather than in a target's directory because SwiftPM reports any file it
has no rule for inside a target as unhandled.
