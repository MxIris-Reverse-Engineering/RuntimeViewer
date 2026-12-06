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
- when background indexing reaches it.

Once indexed, an image's objects are found by Open Quickly, its classes take part in the Inspector's
subclass and conformance lists and in Find's type queries, and its interfaces are made searchable for
Find's text and member searches; see
[Find and Cross References](Find-and-Cross-References#where-results-come-from).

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
  depth. The menu under the path, **Indexed on**, picks the sources the row applies to: **All Engines**,
  which includes sources connected later, or only the ones you check. A process attached on this Mac is
  remembered by its name, so the choice still holds after it relaunches.

**Max Concurrent Tasks** (4 by default) sets how many images are indexed at the same time. Higher
values finish sooner, but an image you open meanwhile loads more slowly; no new background work starts
while it loads.

Turning **Enable Background Indexing** off cancels the indexing under way.

## The Report Navigator

The Report navigator lists the work Runtime Viewer does for the window's source, as Xcode's Report
navigator lists builds. Open it with **View › Show Report Navigator** (⌘9), the Report tab at the top of
the sidebar, or a click on the activity area in the middle of the toolbar, which shows what is running
— for example *Indexing │ 12 of 48 images* — and what ended last.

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
  images of the dyld shared cache on **My Mac**, **My Mac (Mac Catalyst)** or a dyld shared cache
  opened as a file, the rest stay on disk as [derived data](#derived-data) and are read
  back one image at a time when a search needs them; other images are dropped and made searchable again
  when next needed.
- *Cross references* — **Keep Cross References Ready** reads images until the limit is full, and leaves
  the rest to the queries that need them; a query drops the images queried least recently.

## Derived Data

The searchable interfaces of the system's own images — those in the dyld shared cache, on **My Mac**
and **My Mac (Mac Catalyst)**, and in a dyld shared cache you open as a file — are saved on disk once
printed, so that the next launch reads them instead of printing them again. The Always Index
images are read back at launch, before they are indexed, so they are searchable at once; the Report
lists them under **Restored from Derived Data**.

What is saved belongs to the system version and to the build of Runtime Viewer that saved it: a system
update or another build of the app starts over, and what nothing has used for 14 days is removed. A dyld
shared cache you open as a file keeps its searchable interfaces too, apart from this Mac's, and they are
removed only when you delete the derived data.

**Settings › Indexing › Derived Data** shows the **Location** — `~/Library/Caches/com.JH.RuntimeViewer/DerivedData`
— and **Size**, with **Show in Finder** and **Delete Derived Data…**; **RuntimeViewer › Delete Derived Data…**
does the same. Deleting asks first, and removes the SDK index of imported type names as well. Nothing
searchable now stops being searchable; what was deleted is made again the next time it is needed.

## Related Pages

- [Find and Cross References](Find-and-Cross-References) — searching what is indexed.
- [Installation and Updates](Installation-and-Updates#where-runtime-viewer-keeps-its-data) — where
  Runtime Viewer keeps its other data.
- [Runtime Sources](Runtime-Sources) — what a source is, and Load Frameworks.
- [Settings Reference](Settings-Reference#indexing) — the indexing and search settings in one place.
