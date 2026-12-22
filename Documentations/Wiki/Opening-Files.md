# Opening Files

Runtime Viewer can read a binary straight from disk without running it: a Mach-O file, an app or
framework bundle, a folder of binaries, a dyld shared cache — including one from another platform,
such as an iOS cache — or (in official releases) an Apple kernelcache, standalone `.kext` or
ExclaveCore bundle. This page covers what you can open, where a file's dependencies come from, and
what works differently for a file.

## What You Can Open

- *A Mach-O file* — an executable, a dynamic library, a plug-in, or a standalone kernel / kext binary. Of a universal (fat) file,
  Runtime Viewer reads the slice this Mac prefers, in the order arm64e, arm64, x86_64.
- *A bundle* such as an `.app`, a `.framework`, or a `.kext`. Its main executable is listed first.
- *A folder.* A directory that is not a bundle — and an `.xcframework`, an `.xcarchive` or a bundle
  without a main executable — opens as a folder.
- *A dyld shared cache.* Choose its main file, such as `dyld_shared_cache_arm64e`; its other parts
  come along. For an iOS, watchOS, tvOS or visionOS device's cache, keep its `.symbols` file
  (`dyld_shared_cache_arm64e.symbols`) in the same folder: the names of the C++ and Swift functions
  its frameworks do not export are only in there, and without it they are left out. Caches from before
  iOS 15 and watchOS 8 have no such file and need none.
- *A kernelcache (official releases).* Compressed (`IMG4` / `IM4P` / `LZFSE` / `complzss`) or
  uncompressed `MH_FILESET` kernelcaches. `com.apple.kernel` comes first, then the kexts that
  contain others — `IOUSBHostFamily.kext` holds its own image, `com.apple.iokit.IOUSBHostFamily`,
  followed by its plug-ins — and then every other prelinked kext by bundle identifier. A
  kernelcache that does not record where its kexts were on disk is one flat list.
- *An ExclaveCore bundle (official releases).* Unencrypted `exclavecore_bundle.*.im4p` (`IMG4` /
  `IM4P`) or raw `BUND` bundles. Compartments are grouped in two levels under the bundle root —
  `SYSTEM` (such as `kernel`) followed by `APP` (`hib_server`, `pmm_exclave`, `roottask`,
  `sharedcache`, and so on) — and reconstructed compartment binaries are cached on disk under
  `~/Library/Caches/com.JH.RuntimeViewer/ExclaveBundles/` so reopening the same bundle reuses them.

A bundle or a folder lists every executable, library and plug-in inside it and in all its
subfolders, the apps and frameworks within included, sorted by path. It leaves out object files
(`.o`), the debug-symbol files inside dSYMs, symbolic links, and files too small to be a binary.

## How to Open a File

- **File › Open…** or **Open Recent**.
- **Open File…** at the bottom of the runtime source picker's list, or in the Welcome window.
- Drop a Mach-O file, a bundle or a folder on Runtime Viewer's icon in the Dock. Finder's Open With
  menu offers Runtime Viewer for these too, without making it their default app.

Each file opens in a new window, and the window appears at once: until the file is read, it shows
*Reading “name”…* and the sidebar is empty. A single binary is read in a moment; a dyld shared cache
takes a while. Once read, the file joins **Open Recent** and the Welcome window's list, and it is listed
under **Files** in the runtime source picker. Opening a file that is already open opens another window
on the same source.

A large bundle or folder opens quickly too: Runtime Viewer reads only the start of each file to list
it, and reads a binary in full when you select it or when background indexing reaches it. Walking a
folder with very many files, such as `Xcode.app`, still takes a few seconds.

If Runtime Viewer does not recognize what you chose — not a Mach-O file, a bundle, a dyld shared
cache, a kernelcache or an ExclaveCore bundle, a fat file without a slice it can read, a folder
without a single binary — it says so before opening a window. If you open an encrypted Apple Archive
(`AEA1`) image such as an IPSW `.dmg.aea`, Runtime Viewer reports that it must be decrypted first
with `ipsw fw aea`; in a copy built from the public sources, opening an ExclaveCore bundle reports
that it is only supported in official releases. If the file cannot be read after the window opens,
an alert says why (*“name” could not be read.*), and the window closes when you click **OK**.

## Where Dependencies Come From

A binary links system libraries that are not in the file. To show the types it uses from them,
Runtime Viewer pairs the file with a dyld shared cache:

- *A macOS or Mac Catalyst binary* is paired with this Mac's dyld shared cache.
- *A DriverKit binary* (such as a `.dext` driver extension) is paired with this Mac's DriverKit dyld
  shared cache when installed; otherwise it falls back to any DriverKit cache registered in
  **Settings › Files**.
- *A standalone kernel extension (`.kext` or `MH_KEXT_BUNDLE`, official releases on macOS)* is paired
  with this Mac's active boot kernelcache when readable, so base classes such as `IOService` resolve
  into `com.apple.kernel`.
- *An ExclaveKit binary* (such as a standalone ExclaveKit `.framework`) is paired automatically with
  a sibling ExclaveKit dyld shared cache on the same volume in official releases; if none is found,
  a `macOSExclaveKit` binary pairs with this Mac's ExclaveKit shared cache when readable, and
  otherwise it falls back to any matching ExclaveKit cache registered in **Settings › Files**.
- *A binary built for another platform* — iOS, an iOS Simulator, and so on — is paired with a cache
  you registered in **Settings › Files**: of the caches of its platform (a Simulator binary pairs only
  with that Simulator's), the oldest one no older than the SDK the binary was built with, or the newest
  when all are older. With no cache registered for its platform, the binary is read alone.
- *A folder* is judged by the first binary in it. Because a folder can mix platforms, its choices
  list this Mac's cache, this Mac's DriverKit cache (when installed), this Mac's Kernel Cache (in
  official releases when readable), this Mac's ExclaveKit Cache (in official releases on Exclave-capable
  Macs when readable), and every registered one, each with its platform.
- *A dyld shared cache, kernelcache or ExclaveCore bundle* needs no pairing.

### Registering Caches

In **Settings › Files**, click **Add Dyld Shared Cache…** under **Dependency Caches** and choose the
main file of a cache. The list shows each cache's platform, version and architecture; the remove
button beside a cache takes it off the list. A file already open keeps reading from a removed cache
until you open it again.

### Choosing Another Cache for an Open File

While a window shows a file other than a dyld shared cache, kernelcache or ExclaveCore bundle, the runtime source picker's list ends
with **Dependency Cache**. Choose it
to see the caches the file can be paired with — **This Mac's Dyld Shared Cache**, **This Mac's
DriverKit Shared Cache** (for DriverKit binaries and folders when installed), **This Mac's Kernel
Cache** (for standalone `.kext`s and folders in official releases when readable), **This Mac's
ExclaveKit Cache** (for ExclaveKit binaries and folders in official releases when readable), the registered caches
of its platform, any automatically discovered offline sibling ExclaveKit cache (**Sibling ExclaveKit
Cache — …**, which stays listed so you can re-select it after switching to **None**), and **None** to read the file alone — with the one in use checked;
**Manage in Settings…** opens **Settings › Files**. After you pick another, the file is read again,
and every window on it follows.

## What Is Different for a File

- *Each file is read in a process of its own.* A file that crashes its reader does not affect other
  windows or My Mac.
- *An unused file is let go.* Thirty seconds after the last window on a file closes or switches away,
  Runtime Viewer frees the memory it took. The file stays in the source list; choosing it again reads
  it again, which for a dyld shared cache takes a while.
- *Changes on disk are not picked up.* After you change a file, close its windows and wait for it to
  be let go, or pick another dependency cache, and it is read again.
- *Some features need a running process* and are not available for a file:
  - **Attach Process** is dimmed: a file has no processes.
  - **Load Frameworks** is dimmed.
  - Find's [callers, callees and type references](Find-and-Cross-References#cross-references) report
    **Not supported by this source**.
  - The [command-line tool](Command-Line-Interface#limits) does not list or read files.
- *Searchable interfaces are kept between launches* for the images of a dyld shared cache — one you
  opened (including an offline ExclaveKit shared cache), or the one a file is paired with — so
  opening the same cache again does not build them again. **RuntimeViewer › Delete Derived Data…**
  removes them; see [Indexing and Derived Data](Indexing-and-Derived-Data#derived-data).

## Related Pages

- [Runtime Sources](Runtime-Sources) — the runtime source picker and the other kinds of source.
- [Browsing Images and Objects](Browsing-Images-and-Objects) — the image list a file shows, and its
  objects.
- [Installation and Updates](Installation-and-Updates#where-runtime-viewer-keeps-its-data) — where
  the kept interfaces are stored.
