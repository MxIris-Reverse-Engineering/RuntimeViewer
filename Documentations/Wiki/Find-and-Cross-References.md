# Find and Cross References

The Find navigator searches across images, as Xcode's Find navigator searches a workspace: the text of
interfaces, member names, type hierarchies, and — read from the machine code — who calls a method and
which functions use a type. This page covers writing a query, where the results come from, and the
cross-reference queries.

Cross references are in the official releases only. A copy you build yourself from the public sources
has none of them: no cross-reference commands, Find modes, References tab or settings; see
[Troubleshooting](Troubleshooting#a-build-you-made-yourself-has-no-cross-references).

## Opening the Find Navigator

The Find navigator is the magnifying-glass tab at the top of the sidebar. These open it too:

- **Edit › Find › Find in Searchable Images…** (⇧⌘F) shows it and puts the cursor in its search field.
- **Find in This Image…** in an image's right-click menu in the image list shows it with the search
  limited to that image.
- The cross-reference commands — **Find Call Hierarchy**, **Find Callees** and
  **Find Type References** — run a query at once; see [Cross References](#cross-references).

The query and its results belong to the window: both levels of the sidebar show the same search.

## Writing a Query

The top of the navigator has three rows:

1. *The mode path*, `Find › Text › Containing`. Click its second part to choose what to look for and its
   third part to choose how the text you type is matched. A choice other than the default is drawn in
   the accent color. The **Aa** button at the end of the row (**Case Sensitive**) tells upper from
   lower case.
2. *The search field.* Type and press Return to search.
3. *The scope*, `In Searchable Images`; see [Scope](#scope).

### Modes

| Mode | Finds | You type |
|---|---|---|
| **Text** | Lines of the interfaces that contain the text. | Text |
| **Regular Expression** | Lines that match an ICU regular expression. | A regular expression |
| **Ancestor Types** | For each matching type, its superclass chain and the protocols it adopts or refines. | A type name |
| **Descendent Types** | Every subclass of each matching class, level by level, and every protocol that refines each matching protocol. | A type name |
| **Conforming Types** | The types that adopt each matching protocol directly. | A type name |
| **Members** | Methods, properties, instance variables, fields, enum cases and other members by name. | A member name |
| **Call Hierarchy** | Who calls a method, property or function. | A method, property or function name |
| **Callees** | What a method, property or function calls. | A method, property or function name |
| **Type References** | The functions that use an Objective-C class or a Swift struct, enum or class. | A type name |

The last three are cross references, described [below](#cross-references).

### Matching

In **Text**, the three type modes and the cross-reference modes, the third part of the path offers
**Containing** (the default), **Matching Word**, **Starting With** and **Ending With**. One choice
serves all of these modes: **Matching Word** chosen in **Text** is still chosen in
**Ancestor Types**. In **Members** the same four are offered plus **Regular Expression**, and a second
pop-up at the end of the scope row, **Member Kind**, limits the search to one kind — **ObjC Method**,
**Swift Variable** and so on — or **Any Member**.

### Patterns and Recent Queries

The magnifying glass at the start of the search field opens a menu:

- **Insert Pattern** (⌃⌥⌘P), in **Text** mode only, puts a pattern — digits, word characters, an
  email address and others — among the text as a token, as in Xcode. A search with patterns runs as a
  regular expression.
- **Recent Queries** lists your last searches with their mode, match style and scope; choose one to
  run it again. **Clear Recents** empties the list. Recent queries are kept between launches.

## Results

Results stream in image by image while the search runs. Text and member matches are grouped under the
type they are in; the type modes show a tree under each matching type. A bar above the results sums
them up, for example *25 results in 8 types*. A search stops collecting at 1,000 matches, and the
summary then says how many it shows.

Click a result to open it in the focused editor tab, with the matching line highlighted. Hold Option to
open it in the next editor pane, or Shift-Option for a new tab; see [Editor](Editor#opening-objects).
Right-click a result for **Open in New Tab**, **Open in Next Editor Pane**, **Copy**, and the
cross-reference commands that apply to it: **Find Call Hierarchy** and **Find Callees** for a method,
property or function, **Find Type References** for a type.

The filter field at the bottom (**Show results with matching text**) narrows the results on screen
without searching again. It is not available for the cross-reference trees, whose rows load as you
expand them.

### Where Results Come From

Find searches the images Runtime Viewer has read. An image is *indexed* — loaded and read, so that its
classes and types are known — when you open it in the sidebar, load it, export it, or when background
indexing reaches it. Background indexing is off until you turn it on; see
[Indexing and Derived Data](Indexing-and-Derived-Data).

**Text**, **Regular Expression** and **Members** search the images that are *searchable*: their
interfaces printed once into a form these searches read. This starts by itself for every indexed image,
one image at a time, and takes from a moment for a small image to a while for a large framework. Until
it is done, the image is left out of these searches; the summary says so, for example *2 images being
made searchable · building AppKit 37%*, and each image's results join the list as soon as it is ready,
without running the search again.

A searchable image need not be indexed. The images background indexing reaches by following links are
made searchable and then let go of their index, or read back from derived data without being indexed
at all; see
[Dependencies Searchable Without an Index](Indexing-and-Derived-Data#dependencies-searchable-without-an-index).
Those images are found by **Text**, **Regular Expression** and **Members**, but not by the three type
modes or the [cross references](#what-cross-references-read), which read the index; they join those
searches once you open them. **Call Hierarchy** and **Callees** need it too when you type a name, to find the method
the name means; the three type modes, **Type References**, and a call query started from a menu
command or a result row do not.

What these searches see is the text as the editor shows it under the current
[Generation Options and Transformers](Reading-Interfaces#generation-options). Change either, and the
search on screen runs again.

**Settings › Search › Keep Interfaces Searchable** (on by default) turns the searchable form off. With
it off, **Text**, **Regular Expression** and **Members** find nothing, nor do **Call Hierarchy** and
**Callees** when you type a name, and the naming word cloud cannot
count member names.

## Scope

The scope button under the search field limits a search to some images. Its menu offers:

| Choice | Searches |
|---|---|
| **Searchable Images** | Every image of the window's source that Find can search: the indexed images, and the dependencies [searchable without an index](Indexing-and-Derived-Data#dependencies-searchable-without-an-index). The default. |
| **Indexed Images** | Only the images indexed when the search runs, without the dependencies searchable without an index. |
| **Current Image** | The image the sidebar has open, as it is when the search runs. Shows the image's name; dimmed while the sidebar is at its image list. |
| **Current Find Results** | The images the results on screen come from. |
| **Custom Scopes…** | A sheet listing the indexed images and the images searchable without an index: select any number, then click **OK**. The filter field narrows the list by name. |

The type modes and cross references read an image's index, so under either of the first two they read
the indexed images; the two differ for **Text**, **Regular Expression** and **Members**. A scope other
than **Searchable Images** is drawn in the accent color. Choosing a scope moves its images
to the front of the queue of images being made searchable, so they are ready sooner.

## Cross References

**Call Hierarchy**, **Callees** and **Type References** read the arm64 machine code of the images: which
instructions call a method or function, and which ones use a type. They need a source whose process
runs arm64 code — on a Mac, one with Apple silicon — and are not available for a file opened from disk,
which reports **Not supported by this source**; see
[Opening Files](Opening-Files#what-is-different-for-a-file).

They are part of the official releases only. In a copy built from the public sources every
cross-reference entry described on this page is left out — the three commands in **Edit › Find** and
the right-click menus, the three Find modes, the Inspector's **References** tab, the **Cross References**
group in **Settings › Search** and the **Cross References** row of the Report — even when that copy
connects to another Mac running an official release.

### Running a Cross-Reference Query

- *From the text.* Put the insertion point on a method or property and choose
  **Edit › Find › Find Call Hierarchy** (⌃⇧⌘H) or **Find Callees**; with a type on screen,
  **Find Type References**. The right-click menu of the text offers the same commands for the member
  on the clicked line and the type under the pointer.
- *From a list.* The right-click menus of the sidebar's object list, the tab bar, the Inspector and
  the Find results offer **Find Type References** for a type, and the Find results offer the call
  commands for a method or function.
- *By name.* Choose the mode in the path and type a name: every method, property, function or type
  that matches becomes a root of the tree, up to 200 roots. Type a longer name when a short one matches
  more.

### Reading the Tree

Each root is what you asked about. Expand a row to load the level below it: who calls that function
(**Call Hierarchy**), what it calls (**Callees**), or, for **Type References**, the images that use the
type and the functions in each. Roots open by themselves; any other level loads the first time you
expand its row, one level at a time, while the summary says how far the scan has come.

Each row shows the function's image, how many calls it stands for when there are several, and how
sure the match is:

- *by selector* — an Objective-C message whose receiver's class is not known, so every send of that
  selector is listed.
- *candidate* — one of several functions an indirect call may reach.

Functions that no symbol names are titled *Unnamed function 0x…* and gathered under one
**Unnamed Functions** row at the end of their level. A function that already appears higher up its own
branch is marked and not expanded again. A level lists at most 10,000 references; when one is cut
short, the summary says *Some rows show only their first 10000 references*.

While the mode is **Callees**, **Show Runtime Calls** — the memory-chip button at the end of the filter
bar — adds the calls to retains, releases and the other runtime helpers, which are hidden by default.

Click a row to go to the method or type it stands for. Right-click it to start a new query from it.

### What Cross References Read

Cross references read the indexed images only: an image that is not indexed — including a dependency
that background indexing made searchable and let go of its index — is not searched for callers or
references until you open it. The scope limits where callers and references are looked for; **Callees**
reads only the one function a row stands for, so it ignores the scope.

Reading an image's machine code takes a moment for each image. To keep queries fast,
**Settings › Search › Keep Cross References Ready** (on by default) reads indexed images in the
background ahead of your queries, the **Always Index** images first, until
**Resident Limit (MB)** (64 MB by default) is full; the Report navigator shows how far it has come. A
query reads any other image it needs, and drops the images queried least recently to stay within the
limit. **Max Concurrent Scans** (4 by default) sets how many images are read at the same time: higher
values finish sooner, lower ones leave more of the Mac to other apps. See
[Indexing and Derived Data](Indexing-and-Derived-Data#memory) for how this memory is shown and freed.

### The Inspector's References Tab

For a quick look, the Inspector's References tab shows one level of **Callers** and **Callees** of the
method or property at the insertion point, and the **Type References** of the type on screen, read
from the object's own image only and up to 200 rows each. Click a row to open it. Each section's
**Show in Find Navigator** button runs the full query in the Find navigator, across every indexed image.

## Limits

- C++ objects are not searched; see [Reading Interfaces](Reading-Interfaces#c).
- A source running an older version of Runtime Viewer may answer **Not supported by this source**.
- An indirect call's target is not always known; such rows are marked *candidate*, or titled
  *Indirect call*.

## Related Pages

- [Indexing and Derived Data](Indexing-and-Derived-Data) — what makes images searchable, and the Report
  navigator.
- [Browsing Images and Objects](Browsing-Images-and-Objects) — the sidebar and the Inspector.
- [Reading Interfaces](Reading-Interfaces) — Generation Options and Transformers, which decide what Find
  sees.
