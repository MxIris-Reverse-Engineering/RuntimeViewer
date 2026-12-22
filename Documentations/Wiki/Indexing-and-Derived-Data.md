# Indexing and Derived Data

Before Find, Open Quickly and the Inspector's relationship lists can cover an image, Runtime Viewer has
to read it. This page covers background indexing, the Report navigator that shows all such work, the
memory it keeps, and the derived data saved on disk between launches.

## What Indexing Is

Indexing an image loads it into the source's process, if it is not loaded yet, and reads its
Objective-C and Swift metadata, so that its classes and types are known. An image is indexed:

- when you open it — in the sidebar, the jump bar, Open Quickly or the start page;
- when you click **Load now**, load it with **Load Frameworks**, or include it in
  **Export Multiple Images…**;
- when background indexing reaches it — though the images it reaches by following links may only be
  made searchable; see [Dependencies Searchable Without an Index](#dependencies-searchable-without-an-index).

Once indexed, an image's objects are found by Open Quickly, its classes take part in the Inspector's
subclass and conformance lists and in Find's type queries, and its interfaces are made searchable for
Find's text and member searches; see
[Find and Cross References](Find-and-Cross-References#where-results-come-from).

An image can be *searchable* without being indexed: Find's **Text**, **Regular Expression** and
**Members** searches read a printed copy of its interfaces, which can be read back from
[derived data](#derived-data) without loading the image. Everything else listed above needs the index.

## Background Indexing

Background indexing indexes images ahead of time, so you can search them without opening each one. It
is off by default: turn on **Settings › Indexing › Enable Background Indexing**. It then indexes images
in two ways, each with its own switch:

- **Heuristic Discovery** — **Discover from Main Executable** (on by default) indexes the main
  executable of the source's process and the images it links, following links to the **Depth** set
  (1 by default, up to 5). It runs when the first window opens on a source, when you turn it on, and
  when the source's process starts over. Images the process loads later are not added.
- **Always Index** — **Always Index Listed Images** indexes the images you list when the first window
  opens on a source or switches to it, when the source's process starts over, and whenever the list
  changes. Click **Add Image** and enter a
  full path (starting with `/`) or just a file name, such as `SwiftUICore`, which is matched against the
  loaded images. Entries that match no loaded image are skipped. Each row has a switch to pause it
  without removing it, and **Recursive**, which also indexes the images it links to the Heuristic Discovery
  depth. The menu under the path, **Indexed on**, picks the sources the row applies to: **All Engines**
  (*engine* is the app's word for a source; see
  [Runtime Sources](Runtime-Sources#one-source-per-window)), which includes sources connected later, or
  only the ones you check. A process attached on this Mac is
  remembered by its name, so the choice still holds after it relaunches.

**Max Concurrent Tasks** (4 by default) sets how many images are indexed at the same time. Higher
values finish sooner, but an image you open meanwhile loads more slowly; no new background work starts
while it loads.

Turning **Enable Background Indexing** off cancels the indexing under way.

### Dependencies Searchable Without an Index

Following links to a depth of 5 reaches hundreds of images, and an image's index stays in the memory
of the source's process for as long as the process runs — tens of megabytes for a large framework such
as SwiftUI. Those dependencies are mostly indexed so that Find can search them, and Find's text and
member searches need only their searchable interfaces. So while
**Settings › Search › Keep Interfaces Searchable** is on, the images that Heuristic Discovery and the
**Recursive** Always Index rows reach by following links are made searchable instead of kept indexed:

- A dependency whose searchable interface is in [derived data](#derived-data) already is read back
  from disk. It is not loaded or indexed at all, so with derived data in place a batch of hundreds of
  images ends in moments.
- Any other dependency is indexed, its interface printed and saved as derived data, and then its index
  is let go.

These images keep their index all the same:

- the main executable and each Always Index image itself — a **Recursive** row lets go of the images
  it links, not of its own;
- the images you open, load or have indexed, including one you open while background indexing is
  working on it;
- the images derived data cannot hold, so their index is all there is: images outside a dyld shared
  cache, such as an app's own frameworks, and the images of a source derived data does not cover;
- the images that were indexed already.

A dependency without an index is still found by **Text**, **Regular Expression** and **Members**
searches under Find's default scope, **Searchable Images**, and is listed by its scope chooser; the
**Indexed Images** scope leaves it out. Open Quickly's object search, the Inspector's subclass
and conformance lists, Find's type modes and cross references reach it only once you open it, which
indexes it again — under a second for a small image, a few seconds for a framework the size of
SwiftUI — and it then stays indexed. To have the dependencies covered everywhere from the start, turn
on **Settings › Indexing › Keep Indexes of Dependencies**, under **Depth**, or add the images to
Always Index. That switch, like turning **Keep Interfaces Searchable** off, keeps every image indexed.

Changing the switch takes effect the next time indexing starts: the images already let go are not
indexed again, and those already kept are not let go. Changing the
[Transformer settings](Settings-Reference#transformer) while background indexing is on — with the
Heuristic Discovery or Always Index rows that reached them on too — makes the dependencies searchable
again under the new settings, indexing and letting go of the ones whose interfaces derived data does
not hold under them. The images that kept their index are made searchable again either way. With
background indexing off, a dependency without an index drops out of Find's searches after a change to
the Transformer settings, until indexing next runs — at the next launch, or once you turn it back
on — or you open the image.

## The Report Navigator

The Report navigator lists the work Runtime Viewer does for the window's source, as Xcode's Report
navigator lists builds. Open it with **View › Show Report Navigator** (⌘9) or the Report tab at the top
of the sidebar, whatever the toolbar's style. Where the toolbar shows what is running — for example
*Indexing │ 12 of 48 images* — and what ended last depends on
**Settings › General › Activity Style**:

| Style | Progress in the toolbar |
|---|---|
| **Xcode 26** | In the capsule in the middle of the toolbar. Click the capsule to open the Report navigator. |
| **Xcode 27** | Beside the window title, in place of its icon; point at the title to read what is running. Click the progress to open the Report navigator. |
| **Classic** | None. Use the menu command or the sidebar's Report tab. |
| **Automatic** (default) | **Xcode 27** on macOS 27 and later, **Xcode 26** before. |

Each kind of work is a row of its own, with the work under it, running work first, then what ended:

| Row | Lists |
|---|---|
| **Background Indexing** | Each batch of images indexed: **App Launch Indexing** (Heuristic Discovery), **Indexing Turned On**, an Always Index entry by its path or name, **Specialization Candidates** (images indexed so a generic type can be specialized with their types). Expand a batch for its images; an Always Index entry of one image has no rows under it. |
| **Searchable Interfaces** | The images whose interfaces are being made searchable for Find, those waiting, and those finished, with the time each ended. **Restored from Derived Data** groups the images read from disk instead of printed again; see [Derived Data](#derived-data). |
| **Cross References** | The images read ahead of Find's cross-reference queries by **Keep Cross References Ready**. *Not Kept* means an image did not fit in what the resident limit had left. |
| **Imported Type Names** | The SDK index that gives a Swift interface the module and Swift name of an imported C or Objective-C type, one row per platform: *Ready, 1204 modules*, still indexing, *No SDK for this platform*, or *No developer directory (install Xcode or the Command Line Tools)*. See [Reading Interfaces](Reading-Interfaces#imported-c-types). |
| **Manual Loading** | The images you loaded or had indexed yourself — **Load now**, an image opened before it was indexed, **Load Frameworks**, an image of a batch export, a Find result in an image not indexed yet — with how long each took. |

A row that failed is marked; point at the mark for the reason. Point at an image's row for its full
path.

While background indexing or searchable interfaces are turned off, their row says
**Turned off in Settings**; double-click it, or choose
**Open Settings…** from its right-click menu, to open Settings. A source running an older version of
Runtime Viewer may say **Not supported by this source** instead.

### Acting on Work

- *Cancel one.* Right-click running or waiting work and choose **Cancel**. An image already being
  loaded cannot be stopped.
- *Cancel or clear everything.* The **Report Actions** menu (the ⋯ button at the bottom) offers
  **Cancel All**, **Clear History**, which removes the work that ended, and **Open Settings…**.
- *Narrow the list.* The filter field (**Show reports with matching name**) keeps the rows whose name
  matches; the clock button in it (**Show only reports in progress**) hides what ended.

The work belongs to the source, not to the window: every window on the same source shows the same
Report, and **Cancel**, **Cancel All** and **Clear History** act for all of them. Closing one window
cancels nothing while another window still shows the source; closing the last one cancels the work
still running.

When a window's source uses the system images of another source — an attached process reading the
dyld shared cache through My Mac, for example — the Report lists each source's work in a group of its
own, the window's source first.

## Memory

The searchable interfaces and the prepared cross references are kept in the memory of the source's
process, so that the next search or query is fast. The **Searchable Interfaces** and
**Cross References** rows show how much they take, beside their titles, while they take anything.
Click the eject button on such a row to free that memory; it is made again when a search or a query
needs it. Closing the windows on the source does not free it.

Two limits in **Settings › Search** cap what stays in memory, each **Resident Limit (MB)**, 64 MB by
default:

- *Searchable interfaces* — the images searched most recently stay in memory up to the limit. For
  images of a dyld shared cache — on **My Mac**, **My Mac (Mac Catalyst)**, **My Mac (DriverKit)** or
  (in official releases on Exclave-capable Macs) **My Mac (ExclaveKit)**, in a dyld shared cache
  opened as a file, or in the cache an opened file is paired with — the rest stay on disk as
  [derived data](#derived-data) and are read back one image at a time when a search needs them; other
  images are dropped and made searchable again when next needed.
- *Cross references* — **Keep Cross References Ready** reads images until the limit is full, and leaves
  the rest to the queries that need them; a query drops the images queried least recently.

The indexes take memory too, and no limit or eject button applies to them: an image stays indexed for
as long as the source's process runs. That is why background indexing lets go of the dependencies'
indexes by default; see
[Dependencies Searchable Without an Index](#dependencies-searchable-without-an-index). In one
measurement, the 457 images TextEdit links to a depth of 5 left about 227 MB in the process with every
index kept, about 100 MB with the dependencies' indexes let go, and about 70 MB once derived data held
all their interfaces.

## Derived Data

The searchable interfaces of the images in a dyld shared cache are saved on disk once printed, so that
the next launch reads them instead of printing them again. That covers the cache on **My Mac**,
**My Mac (Mac Catalyst)**, **My Mac (DriverKit)** and (in official releases on Exclave-capable Macs)
**My Mac (ExclaveKit)**, a dyld shared cache you open as a file, and
the cache a file you open is paired with (see
[Where Dependencies Come From](Opening-Files#where-dependencies-come-from)); images
outside a cache, and a file read alone, keep nothing. The Always Index images are read back at launch,
before they are indexed, so they are searchable at once; the Report lists them under
**Restored from Derived Data**.

An image whose interfaces are read back is searchable without an index. Background indexing relies on
that for the dependencies it reaches: one whose interfaces derived data holds is read back instead of
loaded and indexed, and one it has to index is let go of once its interfaces are saved; see
[Dependencies Searchable Without an Index](#dependencies-searchable-without-an-index).

What is saved belongs to the system version and to the build of Runtime Viewer that saved it: a system
update or another build of the app starts over, and what nothing has used for 14 days is removed. A file
paired with this Mac's cache shares this Mac's saved interfaces, a DriverKit file paired with this
Mac's DriverKit cache shares **My Mac (DriverKit)**'s saved interfaces, and an ExclaveKit file paired
with this Mac's ExclaveKit cache shares **My Mac (ExclaveKit)**'s saved interfaces (all cleaned up
automatically after a system update). Another dyld shared cache you open as a file, or another cache a file is paired with,
keeps its searchable interfaces apart from this Mac's, and they are removed only when you delete the
derived data.

**Settings › Indexing › Derived Data** shows the **Location** — `~/Library/Caches/com.JH.RuntimeViewer/DerivedData`
— and **Size**, with **Show in Finder** and **Delete Derived Data…**; **RuntimeViewer › Delete Derived Data…**
does the same. Deleting asks first, and removes the SDK index of imported type names as well. What was
deleted is made again the next time it is needed. A dependency whose index was let go, though, cannot
be printed again until it is indexed: one whose interfaces were only on disk drops out of Find's text
and member searches — the Report marks it failed — until background indexing next reaches it, at the
next launch for example, or until you open it.

## Related Pages

- [Find and Cross References](Find-and-Cross-References) — searching what is indexed or searchable.
- [Installation and Updates](Installation-and-Updates#where-runtime-viewer-keeps-its-data) — where
  Runtime Viewer keeps its other data.
- [Runtime Sources](Runtime-Sources) — what a source is, and Load Frameworks.
- [Settings Reference](Settings-Reference#indexing) — the indexing and search settings in one place.
