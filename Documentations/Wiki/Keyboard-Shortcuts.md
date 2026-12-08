# Keyboard Shortcuts

This page lists the menu commands of Runtime Viewer that have a keyboard shortcut, menu by menu, and the
modifier keys that change what a click does. Most shortcuts are Xcode's for the same command.

The symbols are ⌘ Command, ⌥ Option, ⌃ Control and ⇧ Shift.

## Menu Commands

### RuntimeViewer

| Command | Shortcut | Does |
|---|---|---|
| **Settings…** | ⌘, | Opens the Settings window; see [Settings Reference](Settings-Reference). |
| **Simulator App Installer…** | ⇧⌘I | Opens a window that downloads the iOS Simulator build of Runtime Viewer from GitHub and installs it in a Simulator. |
| **Hide RuntimeViewer** | ⌘H | Hides the app. |
| **Hide Others** | ⌥⌘H | Hides the other apps. |
| **Quit RuntimeViewer** | ⌘Q | Quits the app. |

### File

| Command | Shortcut | Does |
|---|---|---|
| **New** | ⌘N | A new window on **My Mac**. |
| **Open…** | ⌘O | Opens a file from disk; see [Opening Files](Opening-Files). |
| **Open Quickly…** | ⇧⌘O | Searches images and objects by name; see [Browsing Images and Objects](Browsing-Images-and-Objects#open-quickly). |
| **New Tab** | ⌘T | An empty tab in the focused editor pane. |
| **New Editor Pane On Right** | ⌃⌘T | A pane beside the focused one. |
| **New Editor Pane Below** | ⌃⌥⌘T | A pane under the focused one. |
| **Close Tab** | ⌘W | Closes the focused tab; with one tab left, the pane (the item then reads **Close Editor Pane**). |
| **Close Editor Pane** | ⌃⇧⌘W | Closes the focused pane. |
| **Close Other Editor Panes** | ⌃⌥⇧⌘W | Closes every pane but the focused one. |
| **Close Window** | ⇧⌘W | Closes the window. When the window has only one pane with one tab, and in windows other than document windows, it takes ⌘W instead. |
| **Export** | ⌘E | Exports the image the sidebar has open; see [Exporting Interfaces](Exporting-Interfaces). |
| **Export Multiple Images…** | ⇧⌘E | Exports several images at once. |

The commands that add a tab or an editor pane are also in the **Add Editor** menu of the toolbar, as
**Tab**, **Editor Pane On Right** and **Editor Pane Below**;
see [Editor](Editor#panes-and-tabs).

### Edit

| Command | Shortcut | Does |
|---|---|---|
| **Copy** | ⌘C | Copies the selected text; in a list of the sidebar, the name of the selected row. |
| **Select All** | ⌘A | Selects all the text of the interface. |
| **Find › Find…** | ⌘F | Shows the find bar over the focused editor pane. |
| **Find › Find in Searchable Images…** | ⇧⌘F | Shows the Find navigator with the cursor in its search field; see [Find and Cross References](Find-and-Cross-References). |
| **Find › Find Call Hierarchy** | ⌃⇧⌘H | Finds the callers of the method or property at the insertion point; see [Cross References](Find-and-Cross-References#cross-references). |

**Find Callees** and **Find Type References**, in the same submenu, have no shortcut. The other
standard editing commands — Undo, Cut, Paste and so on — work in text fields as in any Mac app, and
the other standard macOS menu items the app keeps, such as Find Next, Find Previous, Print… and
RuntimeViewer Help, have their usual macOS shortcuts.

### View

| Command | Shortcut | Does |
|---|---|---|
| **Show Toolbar** | ⌥⌘T | Shows or hides the toolbar. |
| **Show Sidebar** | ⌃⌘S | Shows or hides the sidebar. |
| **Show Report Navigator** | ⌘9 | Shows the Report navigator; see [Indexing and Derived Data](Indexing-and-Derived-Data#the-report-navigator). |
| **Enter Full Screen** | ⌃⌘F | Shows the window full screen. |
| **Increase Font Size** | ⌘+ (press ⇧⌘=) | Makes the interface text larger in every window. |
| **Decrease Font Size** | ⌘- | Makes it smaller. |
| **Reset Font Size** | ⌘0 | Puts it back to 13 points. |

### Navigate

| Command | Shortcut | Does |
|---|---|---|
| **Reveal in Sidebar Navigator** | ⇧⌘J | Selects the focused tab's object in the sidebar; see [Browsing Images and Objects](Browsing-Images-and-Objects#reveal-in-sidebar-navigator). |
| **Move Focus to Next Editor Pane** | ⌃\` | Moves the focus to the next editor pane. |
| **Move Focus to Previous Editor Pane** | ⌃⇧\` | Moves the focus to the previous one. |
| **Show Previous Tab** | ⇧⌘[ | Brings the previous tab of the focused pane forward. |
| **Show Next Tab** | ⇧⌘] | Brings the next tab forward. |
| **Go Back** | ⌃⌘← | Goes back in the focused tab's history; see [Editor](Editor#back-and-forward). |
| **Go Forward** | ⌃⌘→ | Goes forward. |

**Generated Interface**, in this menu, has no shortcut; see
[Reading Interfaces](Reading-Interfaces#generated-interface).

### Editor

The **Editor** menu is there only where interfaces are shown in SourceEditor — official releases on a
Mac with Apple silicon; see [Editor](Editor#code-folding-and-display-options).

| Command | Shortcut | Does |
|---|---|---|
| **Code Folding › Fold** | ⌥⌘← | Folds the declaration at the insertion point. |
| **Code Folding › Unfold** | ⌥⌘→ | Unfolds it. |
| **Code Folding › Fold Comment Blocks** | ⌃⇧⌘← | Folds every comment block. |
| **Code Folding › Unfold Comment Blocks** | ⌃⇧⌘→ | Unfolds them. |

**Unfold All** has no shortcut.

### Window

| Command | Shortcut | Does |
|---|---|---|
| **Minimize** | ⌘M | Minimizes the window to the Dock. |
| **Welcome to RuntimeViewer** | ⇧⌘1 | Shows the Welcome window; see [Installation and Updates](Installation-and-Updates#first-launch). |

## Clicks with Modifier Keys

Wherever objects are listed — the sidebar, the Inspector, the jump bar, Open Quickly, the start page and
the Find results — the modifier keys decide where a clicked object opens; see
[Editor](Editor#opening-objects):

| Click | Opens the object |
|---|---|
| Click | In the focused tab. |
| ⌥-click | In the next editor pane, making one if there is only one pane. |
| ⇧⌥-click | In a new tab of the focused pane. |

In the text of an interface:

| Click | Does |
|---|---|
| ⌘-click a type name | Opens the type (**Jump to Definition**). |
| ⌥⌘-click | Opens it in the next editor pane. |
| ⇧⌘-click | Opens it in a new tab. |

## Other Keys

- *Return* opens the selected image in the image list, and the selected item of the start page's list.
- *Delete* removes the selected bookmark in the bookmark tab.
- *⌃⌥⌘P* in the Find navigator's search field inserts a pattern, in **Text** mode; see
  [Find and Cross References](Find-and-Cross-References#patterns-and-recent-queries).

## Related Pages

- [Editor](Editor) — panes, tabs and history, which most of these commands act on.
- [Settings Reference](Settings-Reference) — the settings some of these commands change.
