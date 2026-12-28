# Browsing Images and Objects

The sidebar is where you find what to read: first the images of the window's runtime source, then the
classes, protocols and types of the image you open. This page covers both lists, their filters and
bookmarks, the Inspector, and Open Quickly.

## The Sidebar

The sidebar has two levels. At the top is the image list; opening an image takes the sidebar into that
image's object list, and the **Back** button in the toolbar (the chevron next to the sidebar button)
returns to the image list. Show or hide the sidebar with the sidebar button at the left of the toolbar.
The sidebar's **Back** moves only the sidebar; the back and forward buttons over the editor move
through what an editor tab showed; see [Editor](Editor#back-and-forward).

A row of four tabs runs across the top of the sidebar at both levels:

| Tab | Shows |
|---|---|
| Folder | The image list, or the object list of the image you opened. |
| Bookmark | Your bookmarked images, or the bookmarked objects of the image you opened. |
| Magnifying glass | The Find navigator, which searches the interfaces of every searchable image; see [Find and Cross References](Find-and-Cross-References). |
| Report | The Report navigator: background indexing and the other work in progress. It is marked while work is running. See [Indexing and Derived Data](Indexing-and-Derived-Data#the-report-navigator). |

## The Image List

The image list shows every image the source can show, as a tree of folders that follows each image's
path. For **My Mac** and **My Mac (Mac Catalyst)** it has two roots:

- **Dyld Shared Cache** — every image in the dyld shared cache, whether or not it is loaded.
- **Others** — the images loaded from outside the cache.

An app or framework outside the cache appears under **Others** only once something loads it: load it
with [Load Frameworks](Runtime-Sources#load-frameworks), open it as a [file](Opening-Files), or
[attach](Attaching-to-Processes) to a process that has it loaded.

A file you opened from disk is listed under its own name instead; see [Opening Files](Opening-Files).

To open an image, double-click it or select it and press Return. Doing the same on a folder expands or
collapses it, and how far it expands depends on what the folder is:

- **A plain folder** expands one level. Double-click **Frameworks** to list every framework in it,
  without expanding the frameworks themselves.
- **A bundle** — a framework, an app, an XPC service, a plug-in or any other bundle — expands down to
  its binaries: `Versions/A` with the binary in it, and folders such as **Frameworks**, **XPCServices**,
  **PlugIns** and `Contents/MacOS` with what they hold. The bundles inside it are listed but not
  expanded along with it; double-click one to expand it the same way.

Clicking a folder's disclosure triangle expands one level, and Option-clicking it expands everything
inside. The list remembers which folders you expanded, separately for each source.

Right-click an image for these commands:

- **Open** — the same as a double-click.
- **Find in This Image…** — the Find navigator, limited to this image.
- **Show Naming Word Cloud** — the words the image's names are made of, in a window of their own;
  see [Naming Word Cloud](Naming-Word-Cloud).
- **Copy Name**, **Copy Path** (the path as the list shows it) and **Copy Full Path**. A folder row
  offers only the two path commands and **Add Item to Bookmark**.
- **Show in Finder** — only for an image that is a file on this Mac's disk. Images read from a dyld
  shared cache, or from another Mac or device, have no file to show.
- **Add Item to Bookmark** — adds the image to the bookmark tab.

⌘C copies the name of the selected row.

## The Object List

When you open an image, the object list shows its objects. If the source has not loaded the image yet,
the list says *name is not yet loaded*; click **Load now** to load it into the source's process. While
an image is read, the list shows its progress. If loading fails, the list says why, and **Load now**
tries again.

Objects are grouped under headers by kind — **Objective-C Class**, **Objective-C Protocol**,
**Objective-C Class Category**, **Swift Struct**, **Swift Class Extension**, **C++ Class** and so on —
and sorted by name within each group. Types nested in a type, and the specializations made from a
generic type (see [Reading Interfaces](Reading-Interfaces#generic-specialization)), are listed under
it with a disclosure triangle.

Click an object to show it in the editor; the arrow keys do the same as they move the selection.
Hold Option to open it in the next editor pane instead, or Shift-Option to open it in a new tab; see
[Editor](Editor#opening-objects).

Some rows carry a tag after the name:

- **Private** — the type's name runs through a `private` or `fileprivate` declaration. Click the tag
  to see each such declaration with its **Discriminator** and the **Source File** it was compiled
  from; **Unknown** means Runtime Viewer could not match the discriminator to a file name.
- **Local** — a Swift type declared inside a function or closure. Point at the tag to see whether the
  binary names that function.

Right-click an object for these commands:

- **Open in New Tab** and **Open in Next Editor Pane**.
- For a class or protocol that both Objective-C and Swift list, a command that jumps to its other
  entry, such as **Jump to Swift Class** or **Jump to Objective-C Class**.
- **Open Generated Interface** for an Objective-C class, category or protocol: the object as Swift
  imports it; see [Reading Interfaces](Reading-Interfaces#generated-interface).
- **Find Type References** for a type: the functions that use it; see
  [Find and Cross References](Find-and-Cross-References#cross-references).
- **Copy Name** and **Add Item to Bookmark**.

## Filtering a List

Every list in the sidebar has a filter field at the bottom. Typing narrows the list as you type; the
object list also keeps an object whose nested types match.

### Filter Tokens

The filter field works like the filter in Xcode's navigators. When you press Return, Tab or type a
comma — or paste text — what you typed becomes a token, and the kind of token depends on how you
wrote it:

| You type | Token | Keeps names that |
|---|---|---|
| `View` | **Contains** | contain `View` |
| `!Private` | **Does Not Contain** | do not contain `Private` |
| `NS*` | **Begins With** | begin with `NS` |
| `*Delegate` | **Ends With** | end with `Delegate` |
| `NS*View`, `NS?iew` | Wildcard pattern | match the pattern somewhere: `*` is any run of characters, `?` any one character |

All tokens and the text after them must match: there is no “any of” mode. Comparisons ignore case;
in the object list, turn on **Match Case** — the `Aa` button at the end of the field — to tell upper
from lower case. It is remembered for every image.

Click a token's arrow to switch it between **Contains**, **Does Not Contain**, **Begins With** and
**Ends With**; a wildcard pattern has no menu. Double-click a token to edit it as text. To search for a
name that starts with `!`, type `\!`; to include a space in a token, type `\ `.

The filter icon at the start of the field opens a menu of recent filters. The image list's two tabs
share one list of recent filters, and so do the object list's.

### Filter Mode

The first button left of the object list's filter field is **Filter Mode**. It is off by default.
Choose **Fuzzy Search** or **Ifrit** to match the plain words you type loosely — not as one exact run
of letters — against each object's name and the names of the objects nested in it; matches are then
ranked by how well they fit and the matched letters are highlighted. Tokens and the special forms
above still compare exactly. Choose the selected mode again to turn it off. The mode applies to every
image.

### Filter Scope

The second button, **Filter Scope**, narrows the object list by what objects are rather than by name.
It opens a popover with two sections:

- **Kind** — a checkbox for each language group (**C**, **C++**, **Objective-C**, **Swift**), all
  checked at first. Uncheck a group to hide its objects, or click anywhere else in its row to open it
  and uncheck single kinds, such as Swift extensions.
- **Properties** — for each property, choose **Any**, **Only** or **Exclude**:

| Property | Selects |
|---|---|
| **Generic** | Generic types. |
| **Specialized** | Generic types specialized with concrete type arguments. |
| **@objc @implementation** | Objective-C classes implemented in Swift through `@objc @implementation`, and the Swift extensions implementing them. |
| **Bridged Swift Class** | Swift classes the Objective-C runtime also lists, in both lists. |
| **Bridged Swift Protocol** | `@objc` protocols defined in Swift, in both lists. |
| **Defined in Swift** | Objective-C classes and protocols defined in Swift; their Swift entries are not included. |
| **Local** | Swift types declared in a function or closure. |
| **Position-Named Local** | Local types whose function or closure the binary does not name. |
| **Not Exported** | Swift types and protocols, and Objective-C classes, that the image does not export. |
| **Imported from C** | Swift types imported from C and Objective-C headers — structs, enums and Core Foundation types — the `__C.` types. The image only uses them; nothing in the binary says which image declares them. Exclude keeps everything the image wrote itself, because its own extensions and conformances of these types are listed as entries of their own. |

The popover shows only the kinds and properties the image has, besides the properties that are set or
that the image overrides, and any language group it has nothing of but overrides. A type stays in the
list when one of its nested types or specializations passes the scope. While a scope narrows the list,
the button is drawn in the accent color.

There is one global scope for every image, which leaves nothing out until you set it in
[Settings › Filter Scope](Settings-Reference#filter-scope); **Global Scope…** in the popover opens it.
What you change in the popover applies to this image of this source only, and is remembered for it.
Such an item is in **bold** and no longer follows the global scope; the arrow beside it puts it back,
and **Revert All** puts back every item of the image. Setting an item to the global value again does
the same.

The bookmark tab has no **Filter Scope**: it always lists every bookmark of the image.

## Bookmarks

Choose **Add Item to Bookmark** on an image or an object to keep it in the bookmark tab. The image
list's bookmark tab holds images; the object list's bookmark tab holds the bookmarked objects of the
image you opened. Bookmarks are kept separately for each source.

Drag bookmarks to reorder them (not while a filter is set). To remove one, choose **Remove Bookmark**
from its menu or select it and press Delete.

## Reveal in Sidebar Navigator

**Navigate › Reveal in Sidebar Navigator** (⇧⌘J) shows the sidebar, selects the object of the focused
editor tab in the object list, and scrolls it into view. If the filter or the **Filter Scope** hid it,
the filter field is cleared and the scope paused: the list shows everything until you click **Resume**
in the **Filter Scope** popover, change the scope, or open the image again. The scope itself stays as
you set it. The command is available when the object belongs to the image the sidebar has open. The
content's right-click menu offers it too.

## The Inspector

The Inspector, at the right of the window, describes the object the focused editor tab shows. Show or
hide it with the button at the right end of the toolbar. With nothing to describe, it says
**No Selection**.

Its tabs depend on the object:

| Tab | For | Shows |
|---|---|---|
| **Hierarchy** | Classes and protocols | A class's chain of superclasses, nearest first; a protocol's tree of the protocols it refines. A C++ class shows its primary bases. |
| Relationships | Classes and protocols | **Subclasses** of a class, **Conforming Types** of a protocol, **Derived Classes** of a C++ class. |
| **Specializations** | Generic Swift types | The specializations you made, and **+ Add Specialization**; see [Reading Interfaces](Reading-Interfaces#generic-specialization). |
| References | Types with code | **Callers**, **Callees** and **Type References**; see [Find and Cross References](Find-and-Cross-References#the-inspectors-references-tab). |

Subclasses and conforming types are looked up in the images that have been indexed, so the list grows
as background indexing goes on; a C++ class's derived classes come from its own image and any other
image whose C++ section has already been loaded. A
superclass that is in no indexed image is marked as not found. The Inspector keeps the tab you chose
when you move to another object.

Click a row to open that object. As in the sidebar, Option-click opens it in the next editor pane and
Shift-Option-click in a new tab, and the right-click menu offers **Open in New Tab**, **Open in Next Editor Pane**,
**Open Generated Interface**, **Find Type References** and **Copy Name**.

## Open Quickly

**File › Open Quickly…** (⇧⌘O) opens a search bar over the window, as in Xcode. It searches the
source's images by name and the objects of every image that has been indexed, best matches first,
with the characters you typed highlighted in each name.
It does not find C++ objects; open those from the sidebar, the jump bar or the image page.
Choose a match to open it in the focused editor pane; hold Option as you choose it to open it in the
next pane, or Shift-Option for a new tab. An image you choose is shown as its image page, and the
sidebar opens it too.

An empty editor tab has the same search in its start page; see [Editor](Editor#the-start-page).

## Related Pages

- [Editor](Editor) — panes, tabs, history and the jump bar.
- [Reading Interfaces](Reading-Interfaces) — what the content shows and how to change it.
- [Runtime Sources](Runtime-Sources) — choosing what the image list shows.
