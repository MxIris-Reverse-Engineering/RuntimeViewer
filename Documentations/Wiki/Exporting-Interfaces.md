# Exporting Interfaces

Runtime Viewer can write the interfaces of whole images to disk: Objective-C headers, Swift interface
files and C++ headers, as one file per language or one file per object. This page covers exporting one
image, exporting many at once, and what the files hold. To save only the interface on screen, use the
**Save** button in the toolbar; see [Reading Interfaces](Reading-Interfaces#saving-one-interface).

## Exporting One Image

**File › Export** (⌘E) exports the image the sidebar has open; it is dimmed while the sidebar is at its
image list. A sheet opens with **Export Configuration:**, which names the image and counts its objects,
for example *Image: AppKit · 2914 ObjC · 312 Swift*. For each language, choose one file for the whole
image or one file per object:

| Language | One file | One file per object (**Directory Structure**) |
|---|---|---|
| **Objective-C:** | **Single File (.h)** | `.h` files in an `ObjCHeaders` folder. |
| **Swift:** | **Single File (.swiftinterface)** | `.swiftinterface` files in a `SwiftInterfaces` folder. |
| **C++:** | **Single File (.hpp)** | `.hpp` files, one per class or namespace, in a `CPlusPlusHeaders` folder; the C++ types of Objective-C type encodings among them. |

Only the languages the image has are offered. By default Objective-C and C++ are written as
**Directory Structure** and Swift as **Single File (.swiftinterface)**; your choices are remembered for
the next export.

**Include README metadata** (on by default) adds a `README.md` describing the export: the version of
Runtime Viewer, the image's path, bundle identifier, versions and UUID, the date, the formats and the
number of interfaces written.

Click **Next** and choose a folder. The sheet shows the progress, then **Export Complete** with how many
interfaces were written, how many failed, and how long it took; **Show in Finder** opens the folder.

### File Names

A single file is named after the image, such as `AppKit.h`. In the directory structure each object has
a file of its own:

| Object | File |
|---|---|
| Objective-C class, C struct or union | `NSView.h` (a struct or union known to be C++ is written as a C++ class) |
| Objective-C protocol | `NSTableViewDelegate-Protocol.h` |
| Objective-C category | `NSView+NSDrag.h` |
| Swift type | `Text.swiftinterface` |
| Swift extension | `Text+Extension.swiftinterface` |
| Swift conformance | `Text+Conformance.swiftinterface` |
| C++ class or namespace | its qualified name with `::` written as `__`, such as `std__vector.hpp`; a class known only from Objective-C type encodings by the name the encoding gives it |

Two objects that would get the same name get `-2`, `-3` and so on.

## Exporting Several Images

**File › Export Multiple Images…** (⇧⌘E) exports any number of the source's images in one go. The
sheet has four steps:

1. **Select Images:** — the source's images as a tree, like the image list. Check images, or check a
   folder to select every image under it. The search field narrows the tree: the pop-ups beside it
   choose **Contains** or **Regular Expression**, and whether the text is matched against the image's
   **Name** or its **Full Path**; the `Aa` button (**Match Case**) tells upper from lower case. A
   kernelcache's images go by bundle identifier, so there **Full Path** also looks at where the list
   shows them: `IOUSBHostFamily.kext` finds that kext and all its plug-ins.
   **Select All** and **Deselect All** act on the images that match. The count shows how many are
   selected.
2. **Export Configuration:** — the same formats and README option as for one image, applied to each
   image.
3. Choose a folder; the images are exported several at a time, each row showing its progress. An image
   that is not loaded yet is loaded and indexed first, and is listed in the Report navigator's
   **Manual Loading**.
4. **Export Complete** — or **Export Completed with Errors** — sums up the interfaces, images,
   languages and time, with **Show in Finder**.

Each image goes into a folder of its own, named after the image. Two images with the same name, such
as two copies of WebKit, get `WebKit` and `WebKit-2`.

## What Is Exported

- *As shown.* Each image is written under its own Generation Options — the global options with that
  image's overrides — and the current Transformers, as the editor would show it; see
  [Reading Interfaces](Reading-Interfaces#generation-options).
- *Every language.* The app's exports always include C++ objects when the image has any.
- *C++ types as C++.* The structs and unions of Objective-C type encodings that are known to be C++
  are written as C++ classes, in `.hpp` files, the way the sidebar lists them; see
  [Reading Interfaces](Reading-Interfaces#c). From the [command-line tool](Command-Line-Interface),
  passing `--cpp` (or exporting from `--source kernel`) writes C++ classes as `.hpp` files as well;
  without `--cpp` on non-kernel sources, Objective-C encoded records are written as C headers.
- *Read-only.* Exporting reads the image; it changes nothing in the source's process, apart from
  loading an image that was not loaded.

## Related Pages

- [Reading Interfaces](Reading-Interfaces) — Generation Options and Transformers, which shape the text.
- [Indexing and Derived Data](Indexing-and-Derived-Data#the-report-navigator) — the Report navigator,
  which lists the images an export loads.
- [Browsing Images and Objects](Browsing-Images-and-Objects) — opening the image to export.
