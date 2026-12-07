# Naming Word Cloud

The naming word cloud shows the words an image's names are made of — `View`, `Controller`, `Delegate` —
sized by how many names use them. It is a quick way to see a framework's vocabulary and naming habits.
This page covers opening it, what it counts, and how to read and export it.

## Opening It

- **View › Show Naming Word Cloud** shows the cloud of the image the sidebar has open; it is dimmed while
  the sidebar is at its image list.
- **Show Naming Word Cloud** in an image's right-click menu in the image list shows that image's cloud.

The cloud opens in a window of its own, titled **Naming Word Cloud** with the image's name under it.
Each image has one such window: asking again brings it forward. The windows close with the document
window they belong to.

If the image is not indexed yet, the window indexes it first and shows the progress; see
[Indexing and Derived Data](Indexing-and-Derived-Data). If something fails, it says why and offers
**Retry**.

## What It Counts

The **Measure** pop-up in the window's toolbar chooses what is counted:

| Measure | Counts | Each word counted once per |
|---|---|---|
| **Type Suffixes** (the default) | The last word of each type name, such as `Controller` in `NSWindowController`. | type ending in it |
| **Type Words** | Every word of each type name. | type holding it |
| **Member Words** | Every word of each member name — properties, methods, instance variables, enum cases. | member holding it |
| **Method First Words** | The first word of each method name, such as `set` or `is`. | method starting with it |

The types counted are Objective-C classes and protocols, Swift structs, enums, classes, protocols and
type aliases, and C structs and unions, nested ones included. Categories, extensions and conformances
are not new types, and neither are the Objective-C entry of a Swift class, specialized types and local
types, so they are left out. [Generation Options](Reading-Interfaces#generation-options) has a
**Print Exported Declarations Only** option for each language, and each leaves out only its own
language's types the image does not export: the one under **ObjC** leaves out Objective-C classes and
protocols, the one under **Swift** Swift types. C structs and unions are always counted. See
[Settings Reference](Settings-Reference#generation-options).

With **Member Words**, the **Members** pop-up limits the count to **Properties**, **Methods**,
**Instance Variables** or **Enum Cases**, or counts **All Members**. Initializers and subscripts have no
name of their own and are not counted.

The two member measures read the image's searchable interfaces, the same ones Find uses, and build them
first when needed; the progress then says *Building the Find corpus for member names…*, the Find
corpus being those searchable interfaces. They need
**Settings › Search › Keep Interfaces Searchable** on; see
[Find and Cross References](Find-and-Cross-References#where-results-come-from). Members are counted as the
document's Generation Options show them, without the accessors and instance variables the compiler
synthesizes for a property, so a property is counted once.

### How Names Are Split

A name is split where the case changes and at underscores, colons and dots. A run of capitals is one
word — `URLSession` gives `URL` and `Session` — and digits stay with the word before them, as in
`UTF8String`. Words of one letter and words made only of digits are dropped.

The **Options** menu (the gear in the toolbar) changes the counting; the choices are remembered for every
cloud:

- **Remove Prefixes** (on) — takes the image's class prefix off type names first, such as `NS` for
  AppKit or `MTL` for Metal. The prefix is worked out from the image's own type names.
- **Ignore Common Words** (on) — drops `and`, `as`, `at`, `by`, `for`, `from`, `in`, `into`, `of`, `on`,
  `or`, `the`, `to` and `with`.
- **Merge Compound Words** (on) — counts words that belong together as one, so `NSTableViewDataSource`
  ends in `DataSource`, not `Source`.
- **Words in the Cloud** — how many of the most common words the cloud draws: **150 Words** (the
  default), 300, 500, 1,000 or **All Words**. The list beside the cloud always holds every word.
- **Compound Words…** — the list of compound words. It comes with presets such as `ViewController`,
  `DataSource`, `IndexPath` and `KeyPath`. Type a word of two or more capitalized parts and click
  **Add**, select one and click **Remove**, or **Restore Presets** to undo your changes.

## Reading the Cloud

Each word is drawn larger the more names use it, and colored by the kind of name it is most typical of
— **Classes**, **Protocols** or **Value Types** for the type measures, **Properties**, **Methods** or
**Other Members** for member words, **Instance Methods** or **Class Methods** for method first words. The
legend at the bottom left names the colors, beside a status line such as *Showing 150 of 631 words*.
Point at a word to see its count, for example *Manager — 128 types*.

- *Zoom and pan.* The buttons at the bottom right zoom out, show the actual size, zoom in, and fit the
  whole cloud in the window; pinch to zoom on a trackpad. Turn on the **Hand Tool** button to drag the
  cloud around.
- *See where a word is used.* Click a word in the cloud, or in the **Words** list beside it, to list the
  names that use it under **Used By**, with each type's **Kind** or, for members, the type it is
  **Declared In**. The **Words** list sorts by **Word** or **Count**; click a column header to switch or
  reverse the order.
- *Go to a name.* Click a row under **Used By** to open that type, or the type that declares that member,
  in the document window's focused editor tab.

## Exporting

The **Export** menu in the toolbar saves what the window shows:

- **Export Image…** — the cloud as a PNG image.
- **Export Word Counts as CSV…** — a `word,count` line for every counted word, the most common first.
- **Export Word Counts as JSON…** — every counted word with its count, its category and the names that
  use it, along with the image, the measure and the options in effect.

Both word-count files hold every counted word, not only the ones the cloud draws. The suggested file
name is the image and the measure, such as `AppKit - Type Suffixes.png`.

## Related Pages

- [Browsing Images and Objects](Browsing-Images-and-Objects) — the image list and its right-click menu.
- [Find and Cross References](Find-and-Cross-References) — searching names and text across images.
- [Reading Interfaces](Reading-Interfaces) — Generation Options, which decide which members are counted.
