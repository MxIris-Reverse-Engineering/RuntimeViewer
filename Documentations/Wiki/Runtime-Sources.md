# Runtime Sources

A runtime source is where a window reads its images from: this Mac, the Mac Catalyst runtime, a
process you attached to, another Runtime Viewer on your network, frameworks you loaded, or a file on
disk. This page explains each kind and how to switch between them.

![Three windows, each on its own source: Xcode attached as a process, My Mac, and My Mac (Mac Catalyst)](https://raw.githubusercontent.com/MxIris-Reverse-Engineering/RuntimeViewer/next/Resources/Screenshots/RuntimeSources.png)

## One Source per Window

Every window shows one source at a time; its name is in the toolbar's runtime source picker. Choosing
another source there switches the window you are in, so to compare two sources side by side, open a
second window (**File › New** opens one on **My Mac**) and switch it.

Some labels and messages in the app say *engine* where this manual says source — **All Engines** in
the Always Index list, for example. The two words mean the same thing.

Where the picker sits depends on **Settings › General › Activity Style**:

| Style | The runtime source picker |
|---|---|
| **Xcode 26** | At the leading edge of the capsule in the middle of the toolbar. |
| **Xcode 27** | In the middle of the toolbar. |
| **Classic** | A pop-up menu before the buttons on the right. |
| **Automatic** (default) | **Xcode 27** on macOS 27 and later, **Xcode 26** before. |

Click the picker to open the list of sources. It groups them under headers — one per Mac or device,
plus **Files** and **Isolated Frameworks** — and checks the one the window is on. In the Xcode
styles the list has a filter field: type to narrow it down.
Below the list, **Open File…** opens a file from disk (see [Opening Files](Opening-Files)), and while
the window is on a file other than a dyld shared cache, kernelcache or ExclaveCore bundle, **Dependency Cache** picks the cache the file reads its
dependencies from.

## The Kinds of Source

### My Mac

The macOS runtime of this Mac: the whole dyld shared cache, whether or not an image of it is loaded,
plus the images loaded from outside the cache; see
[The Image List](Browsing-Images-and-Objects#the-image-list). It is always there, and a new window
starts on it.

An app or framework outside the cache is listed only once something loads it. To inspect one, load a
framework with [Load Frameworks](#load-frameworks), read the binary from disk as a
[file](Opening-Files), or [attach](Attaching-to-Processes) to a process that has it loaded.

### My Mac (Mac Catalyst)

The same for Mac Catalyst: the dyld shared cache, with the `iOSSupport` versions of UIKit and the
other iOS frameworks, plus the images loaded from outside it.

### My Mac (DriverKit)

This Mac's DriverKit dyld shared cache (`DriverKit`, `USBDriverKit`, `AudioDriverKit`,
`HIDDriverKit`, `libswiftCore`, and the other DriverKit system libraries), listed on macOS when a
readable DriverKit cache is installed. Nothing is loaded at launch; switching a window to it reads
the cache in a dedicated file service process on demand, and thirty seconds after the last window
leaves it, Runtime Viewer stops that process to free the memory while keeping the source in the list.

Because DriverKit binaries cannot be loaded into a regular macOS process, **Attach Process** and
**Load Frameworks** are dimmed, Find's cross references report **Not supported by this source**, and
the source is not shared with other Macs over Bonjour.

### My Mac (Kernel)

In official releases on macOS, this Mac's active boot kernelcache (`com.apple.kernel` and its
prelinked kernel extensions, such as `com.apple.iokit.IOSurface`), listed when a readable Preboot
kernelcache is present. Nothing is loaded at launch; switching a window to it reads the cache in a
dedicated file service process on demand, and thirty seconds after the last window leaves it,
Runtime Viewer stops that process to free the memory while keeping the source in the list. A kext
that contains others, such as `IOUSBHostFamily.kext`, expands to its own image and its plug-ins.

`com.apple.kernel` itself keeps only a quarter of its symbols in a kernelcache. Install the
**Kernel Debug Kit** of your macOS build (a free download from
[developer.apple.com](https://developer.apple.com/download/all/?q=Kernel%20Debug%20Kit) with a
developer account; its installer puts it in `/Library/Developer/KDKs`) and the rest of its C++
functions, variables and classes are named from it, with nothing to switch on. Runtime Viewer looks
for a kit made for exactly the kernel it reads, so a kit for another build changes nothing.

Kernel C++ classes (recovered from IOKit `OSMetaClass` metadata and virtual tables) support cross-kext
base-class jumps, full superclass hierarchies, loaded-kext subclasses, member addresses, and `.hpp`
export. **Attach Process** and **Load Frameworks** are dimmed, Find's cross references report **Not
supported by this source**, and the source is not shared with other Macs over Bonjour.

### My Mac (ExclaveKit)

In official releases on macOS on Exclave-capable Macs (M5 / A18 Pro and later), this Mac's ExclaveKit dyld shared cache, listed
after **My Mac (Kernel)** under this Mac when a readable ExclaveOS ExclaveKit shared cache is
present and automatically hidden on older Macs without Exclaves hardware. Nothing is loaded at
launch; switching a window to it reads the cache in a dedicated file service process on demand, and
thirty seconds after the last window leaves it, Runtime Viewer stops that process to free the memory
while keeping the source in the list.

It supports Objective-C, Swift and C++ browsing, Find (with derived data saved between launches),
bookmarks and export. **Attach Process** and **Load Frameworks** are dimmed, Find's cross references
report **Not supported by this source**, and the source is not shared with other Macs over Bonjour.

### Attached Processes

A running app or process you attached to with **Attach Process** in the toolbar appears under this
Mac's name, named after the app. It shows what that process has loaded, its own executable and
frameworks included. Attaching needs the helper service and SIP disabled; see
[Attaching to Processes](Attaching-to-Processes).

### Other Macs and Devices on Your Network

Runtime Viewer finds other copies of itself on your local network with Bonjour, and connects to them
on its own:

- *Another Mac* running Runtime Viewer shares its sources — its My Mac, its My Mac (Mac Catalyst)
  and the processes attached there — and they appear under that Mac's name. Your Mac's sources appear
  on it the same way.
- *An iPhone or iPad* running the Runtime Viewer iOS app appears under the device's name, and so does
  a Simulator running it. The iOS app is provided separately, and this manual does not cover it;
  **RuntimeViewer › Simulator App Installer…** downloads its Simulator build and installs it in a
  Simulator.

The first time, macOS may ask whether Runtime Viewer may find devices on your local network. Allow
it, or turn it on later in System Settings › Privacy & Security › Local Network; without it no other
Mac or device appears.

> Sharing has no off switch: while Runtime Viewer is running, any Runtime Viewer on the same local
> network can browse this Mac's sources, attached processes included.

### Files

A Mach-O file, an app or framework bundle, a folder, a dyld shared cache, or (in official releases)
a kernelcache, standalone `.kext` or ExclaveCore bundle you opened from disk,
listed under **Files** and read without running anything. See [Opening Files](Opening-Files).

### Isolated Frameworks

Frameworks you loaded with **Load Frameworks** on My Mac, each batch in a process of its own; see
[Load Frameworks](#load-frameworks) below.

## Load Frameworks

The **Load Frameworks** button in the toolbar loads `.framework` bundles of your choice, so you can
inspect frameworks that no running process has loaded. Choose one or more bundles in the panel that
opens. What happens next depends on the source of the window:

| Window on | What Load Frameworks does |
|---|---|
| **My Mac** | Opens a new window on a new isolated instance, a separate process listed under **Isolated Frameworks** as, for example, *Foo.framework (Isolated)*. The button's tooltip says **Load Frameworks in a New Isolated Instance**. |
| An isolated instance | Loads the frameworks into that instance (tooltip: **Load Frameworks into This Instance**). |
| A file, **My Mac (DriverKit)**, **My Mac (Kernel)** or **My Mac (ExclaveKit)** | Nothing: the button is dimmed. |
| Any other source | Loads the frameworks into that source's process, for example the app you attached to. |

Loading a framework runs its code, such as its initializers, in the process it is loaded into. That
is why My Mac loads into an instance of its own: whatever the framework does stays there. An isolated
instance ends as soon as no window shows it — when you close its window or switch the window to
another source — and its frameworks go with it. Such windows are not restored at the next launch and
do not appear in **Open Recent**, because opening them again would run the frameworks again.

## When a Source Goes Away

When an attached process quits, or another Mac quits Runtime Viewer or leaves the network, its source
leaves the list. A window that was showing it says so: the picker shows the source's name followed by
*(Disconnected)*, and the list keeps it at the top, dimmed, until you choose another source. **Settings › Notifications** can tell you when a connection is made
(**Connection Established**) or lost (**Connection Lost**).

## Related Pages

- [Attaching to Processes](Attaching-to-Processes) — the helper service, SIP and the attach sheet.
- [Opening Files](Opening-Files) — reading binaries and dyld shared caches from disk.
- [Browsing Images and Objects](Browsing-Images-and-Objects) — the images and objects a source shows.
- [Installation and Updates](Installation-and-Updates) — requirements and where data is kept.
