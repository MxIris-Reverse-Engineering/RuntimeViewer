# Editor

The editor area, in the middle of the window, shows interfaces. Like Xcode's, it can be split into
editor panes, each pane has tabs, and each tab keeps its own back and forward history. This page
covers panes, tabs, history, the jump bar, the start page and the commands of the text itself.

## Panes and Tabs

A window starts with one pane holding one tab. The **Add Editor** button in the toolbar, and the File
menu, add more:

| Command | Shortcut | Does |
|---|---|---|
| **New Tab** (**Tab** in **Add Editor**) | ⌘T | An empty tab at the end of the focused pane. |
| **New Editor Pane On Right** (**Editor Pane On Right**) | ⌃⌘T | A pane beside the focused one. |
| **New Editor Pane Below** (**Editor Pane Below**) | ⌃⌥⌘T | A pane under the focused one. |
| **Close Tab** | ⌘W | The focused pane's tab; with only one tab left, the pane (the item then reads **Close Editor Pane**). With one pane holding one tab, the item is hidden and ⌘W goes to **Close Window**. |
| **Close Editor Pane** | ⌃⇧⌘W | The focused pane. |
| **Close Other Editor Panes** | ⌃⌥⇧⌘W | Every pane but the focused one. |
| **Close Window** | ⇧⌘W | The window. |

A new pane shows what the focused tab shows, without its history. Panes follow Xcode's rules: they
line up side by side or stacked, and a row or column can be split once more in the other direction,
but no deeper. **View › Change Editor Orientation** turns the arrangement from side by side to stacked
and back; **View › Reset Editor Sizes** makes the panes equal again. You can also drag the dividers.

One pane at a time has the focus: the one you last clicked in. Menu commands, the toolbar's back and
forward buttons over the editor, and what the sidebar opens all act on it.
**Navigate › Move Focus to Next Editor Pane** (⌃\`) and **Move Focus to Previous Editor Pane** (⌃⇧\`)
move it with the keyboard. With **Settings › Theme › Dim Unfocused Editor Panes** on (the default),
the other panes are drawn dimmed.

Each pane's close button, an ✕ with the tooltip **Close this Editor Pane**, sits at the start of its
tab bar, or of its jump bar while the tab bar is hidden. Closing the only pane clears it instead,
leaving one empty tab.

### The Tab Bar

Tab bars appear in every pane as soon as any pane has more than one tab. Click a tab to bring it
forward, drag tabs to reorder them, and close a tab with its close button.
**Navigate › Show Previous Tab** (⇧⌘[) and **Show Next Tab** (⇧⌘]) step through the focused pane's
tabs.

Right-click a tab for **Close Tab**, **Close Other Tabs** and **Close Tabs to the Right**, followed by
**Open in Next Editor Pane**, **Find Type References** and **Copy Name** for the object it shows.

## Opening Objects

Wherever objects are listed — the sidebar, the Inspector, the jump bar, Open Quickly and the start
page — the same modifier keys decide where one opens:

| Click | Opens the object |
|---|---|
| Click | In the focused tab, as the next step of its history. |
| Option-click | In the next pane. With only one pane, a new pane is made beside it. |
| Shift-Option-click | In a new tab of the focused pane. |

With Option or Shift-Option, if another tab already shows the object, that tab is brought forward
instead of opening the object a second time. The right-click menus offer the same choices as **Open in Next Editor Pane** and
**Open in New Tab**.

## Back and Forward

Every tab remembers what it showed. The back and forward buttons in the toolbar, or
**Navigate › Go Back** (⌃⌘←) and **Go Forward** (⌃⌘→), move through the focused tab's history. Press
and hold either button for a menu of the steps in that direction. Switching tabs or panes switches
the history the buttons follow.

These are not the **Back** button next to the sidebar button, which only takes the sidebar from an
image's object list back to the image list; see
[The Sidebar](Browsing-Images-and-Objects#the-sidebar).

## The Jump Bar

Under the tab bar, each pane that shows something has a jump bar: the path from the source through
the folders and the image to the object on screen, as in Xcode. Click any part of the path for a menu
of what could take its place — another folder, image or object — and choose one. A type's nested types
are listed under it, indented. Choosing something in the jump bar leaves the sidebar where it is.

When you choose an image, the pane shows its image page. If the image has not been indexed yet, the
page indexes it first and shows the progress; if it cannot be loaded, the page says why and offers
**Try Again**. Once the image is indexed, the page lists its recent objects (see the start page below),
and the last part of the path, **No Selection**, lists the image's objects.

Right-click a part of the path to copy it: **Copy Path** copies the path as the jump bar shows it,
**Copy Full Path** the whole path of the folder or image.

## The Start Page

An empty tab shows the start page, after Xcode's:

- An **Open Quickly** field at the top. Type at least three characters to search the source's images by
  name and the objects of the images that have been indexed, C++ objects excepted; up to 100 matches
  are listed, best first, with the characters you typed highlighted in each name.
  Use the arrow keys and Return, or click, to open one.
- A list of recent items under it: **Recent Images** while the sidebar is at its image list, the
  **Recent Objects** of the image the sidebar has open otherwise. Eight are shown; **Show All** lists the
  rest, **Show Less** goes back. Double-click an item, or select it and press Return, to open it.
  Recent objects the image no longer has — after an update renamed a type, for example — are left out;
  should one turn out to be gone when you open it, a HUD says *Object Not Found* and nothing opens.

The modifier keys work as everywhere else: hold Option to open in the next pane, Shift-Option for a
new tab. **File › Open Quickly…** (⇧⌘O) runs the same search in a bar over the window, starting from
the first character you type.

While a file is still being read, the start page says *Reading “name”…* instead.

## In the Text

The text of an interface is read-only, but you can select, copy and search it.

- *Follow a type.* ⌘-click a type name to open it (**Jump to Definition**). ⌥⌘-click opens it in the
  next pane, ⇧⌘-click in a new tab.
- *Right-click a type name* for **Jump to Definition**, **Open in New Tab**,
  **Open in Next Editor Pane** and **Copy Name**, the
  [cross-reference commands](Find-and-Cross-References#cross-references) for the member or type
  under the pointer, **Generated Interface** for an Objective-C object, and
  **Reveal in Sidebar Navigator**.
- *Search the text.* **Edit › Find › Find…** (⌘F) opens a find bar over the pane.
- *Change the text size.* **View › Increase Font Size** (⌘+, pressed as ⇧⌘=),
  **Decrease Font Size** (⌘-) and **Reset Font Size** (⌘0) change the size for every window;
  **Settings › Theme › Font Size** sets it too (13 pt by default).

## Code Folding and Display Options

On a Mac with Apple silicon, official releases show interfaces in SourceEditor, a reconstruction of
Xcode's source editor. It adds an **Editor** menu with **Code Folding**:

| Command | Shortcut |
|---|---|
| **Fold** | ⌥⌘← |
| **Unfold** | ⌥⌘→ |
| **Unfold All** | |
| **Fold Comment Blocks** | ⌃⇧⌘← |
| **Unfold Comment Blocks** | ⌃⇧⌘→ |

The code folding ribbon next to the line numbers folds and unfolds a declaration with a click.

**Settings › Editor** turns parts of the editor on and off; changes apply at once:

| Option | Default | Shows |
|---|---|---|
| **Line Numbers** | On | Line numbers in the gutter. |
| **Code Folding Ribbon** | On | The arrows that fold a declaration. |
| **Sticky Headers** | On | The enclosing declarations pinned to the top while you scroll. |
| **Minimap** | Off | An overview of the whole interface down the right edge. |
| **Scope Guides** | On | Vertical guides along the indentation. |
| **Invisibles** | Off | A mark for every space, tab and line ending. |
| **Mark Separators** | On | A rule at every `MARK` comment. |
| **Comment Tags** | On | Generated comments — addresses, offsets, layouts — drawn as tags; see [Reading Interfaces](Reading-Interfaces#comment-tags). |
| **Insertion Point** | Off | The blinking caret where a click leaves it. |

On an Intel Mac, or in a build without SourceEditor, interfaces are shown in a built-in text view
instead. It has the same links, right-click menus and find bar, but no **Editor** menu, no folding,
minimap, comment tags or macro expansions, and the options in **Settings › Editor** are dimmed with a
note saying why.

## Related Pages

- [Browsing Images and Objects](Browsing-Images-and-Objects) — the sidebar, the Inspector and Open
  Quickly.
- [Reading Interfaces](Reading-Interfaces) — what the text shows and how to change it.
- [Keyboard Shortcuts](Keyboard-Shortcuts) — every menu command with a shortcut.
