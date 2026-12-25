# Settings Reference

This page lists every page of the Settings window and every setting on it, with its default and what
it does. Where another page of this manual covers a setting in depth, the entry links there.

Open the Settings window with **RuntimeViewer › Settings…** (⌘,). Its sidebar lists thirteen
pages: **General**, **Editor**, **Theme**, **Generation Options**, **Filter Scope**,
**Notifications**, **Transformer**, **Indexing**, **Search**, **Files**, **MCP**, **Updates** and
**Helper**. Changes take effect at once; there is no Save or Apply button. The settings are kept in
`~/Library/Application Support/RuntimeViewer/settings.json`; see
[Installation and Updates](Installation-and-Updates#where-runtime-viewer-keeps-its-data).

## General

| Setting | Default | What it does |
|---|---|---|
| **Appearance** | **System** | The app's appearance: **System** follows macOS, **Light** and **Dark** keep one. |
| **Activity Style** (under **Toolbar**) | **Automatic** | Where the toolbar shows the runtime source picker and the progress of background work: **Xcode 26**, **Xcode 27** or **Classic**. **Automatic** picks **Xcode 27** on macOS 27 and later and **Xcode 26** before. Open windows change over at once. See [Runtime Sources](Runtime-Sources#one-source-per-window). |
| **Show Welcome Window at Launch** (under **Windows**) | On | Shows the Welcome window, with the files you opened recently, at launch and when you click the Dock icon with no window open. Off, a new window on **My Mac** opens instead. |
| **Quit After Closing Last Window** | Off | Quits Runtime Viewer when its last window closes. Off, the app keeps running with no window. |

## Editor

The options of SourceEditor, the editor official releases use on a Mac with Apple silicon. They apply
at once. In a build that shows interfaces in the built-in text view, the **Display** options are dimmed
and an **Engine** note at the top says why; see [Editor](Editor#code-folding-and-display-options).

| Setting | Default | What it does |
|---|---|---|
| **Line Numbers** | On | Line numbers in the gutter. |
| **Code Folding Ribbon** | On | The arrows beside the line numbers that fold a declaration. |
| **Sticky Headers** | On | Pins the enclosing declarations to the top while you scroll. |
| **Minimap** | Off | An overview of the whole interface down the right edge. |
| **Scope Guides** | On | Vertical guides along the indentation. |
| **Invisibles** | Off | A mark for every space, tab and line ending. |
| **Mark Separators** | On | A rule at every `MARK` comment. |
| **Comment Tags** | On | Draws generated comments — addresses, offsets, layouts — as tags, and lets long field and enum case layouts collapse. Copying and searching still use the comments as printed. See [Reading Interfaces](Reading-Interfaces#comment-tags). |
| **Insertion Point** | Off | Draws the blinking caret where a click leaves it. Interfaces cannot be edited, so it is off by default; the arrow keys move the insertion point either way. |

## Theme

### Themes

The list of syntax-highlighting themes. Each theme carries colors for the light and the dark
appearance and follows **Appearance** on the **General** page. The built-in **Xcode** theme, marked
**Built-in**, is the default and cannot be changed.

- *Choose a theme* by clicking its row; the active one is checked.
- *The ⋯ menu* of a row offers **Set as Active** (on a theme that is not the active one), **Duplicate**, and for a theme of your own
  **Edit…** and **Delete**. Deleting the active theme switches back to **Xcode**.
- *To make your own*, choose **Duplicate**: the copy is named after the original with “copy”
  appended, becomes the active theme, and opens for editing.

The editing sheet has the theme's **Name**, a **Light** / **Dark** switch that picks which
appearance's colors you edit, a preview, and a color for each of **Background**, **Selection**,
**Current Line**, **Text**, **Keyword**, **Type Name**, **Declaration**, **Comment**, **Number**,
**Macro** and **Error**. **Text**, **Keyword**, **Type Name**, **Declaration**, **Comment** and
**Macro** also have **Bold** and **Italic** buttons. Changes show in the editor as you make them;
**Done** closes the sheet.

### Editor

| Setting | Default | What it does |
|---|---|---|
| **Font Size** | 13 | The size of the interface text, from 8 to 32 points, in every window. **View › Increase Font Size**, **Decrease Font Size** and **Reset Font Size** change it too; see [Editor](Editor#in-the-text). |
| **Dim Unfocused Editor Panes** | On | Draws every editor pane but the focused one dimmed; see [Editor](Editor#panes-and-tabs). |

## Generation Options

The global Generation Options: what every image's interface includes, unless the image overrides an
option. The **Generation Options** button in the toolbar sets one image's own options; see
[Reading Interfaces](Reading-Interfaces#generation-options). Saving and exporting use the same
options.

### ObjC

| Setting | Default | What it does |
|---|---|---|
| **Strip Protocol Conformance** | Off | Leaves out the properties and methods the adopted protocols declare. The list of adopted protocols stays. |
| **Strip Overrides** | Off | Leaves out methods that only override a superclass method. |
| **Strip Synthesized Ivars** | Off | Leaves out the instance variables `@property` synthesizes. |
| **Strip Synthesized Methods** | Off | Leaves out the getters and setters `@property` synthesizes. |
| **Strip Ctor Method** | Off | Leaves out `.cxx_construct`. |
| **Strip Dtor Method** | Off | Leaves out `.cxx_destruct`. |
| **Add Ivar Offset Comments** | Off | A comment with the offset of each instance variable. |
| **Add Property Attributes Comments** | Off | A comment with each property's attribute string. |
| **Add Property Accessor Address Comments** | Off | A comment with the addresses of each property's getter and setter. |
| **Add Method IMP Address Comments** | Off | A comment with the address of each method's implementation. |
| **Print Exported Declarations Only** | Off | Leaves out the classes, categories and instance variables the image does not export. Methods, properties and protocols always stay. |
| **Mark Swift Names From SDK** | On | Marks the `NS_SWIFT_NAME` and `NS_REFINED_FOR_SWIFT` the SDK gives a class, protocol, category or member. |

### Swift

| Setting | Default | What it does |
|---|---|---|
| **Print Stripped Symbol Description** | On | For a protocol requirement whose symbol is stripped, a comment saying what kind of requirement it is. |
| **Print Field Offset** | Off | A comment with the offset of each stored property. |
| **Print Expanded Field Offset** | Off | With **Print Field Offset** on, also the offsets of the fields inside each stored property's type. |
| **Print VTable Offset** | Off | A class's vtable offsets. |
| **Print PWT Offset** | Off | Protocol witness table offsets. |
| **Print Member Address** | Off | The address of each member. |
| **Print Export Status** | Off | A `not exported` comment on each member the image does not export. |
| **Print Private Source Files** | Off | For a private declaration, a comment naming the source file it was declared in, or saying it could not be recovered. The first time an interface prints one, a large framework can take a few seconds to search. |
| **Print Type Layout** | Off | A type's size, stride and alignment. |
| **Print Enum Layout** | Off | How an enum's cases are laid out in memory. |
| **Synthesize Opaque Type** | Off | Spells out opaque types (`some …`) with the constraints the binary records. |
| **Imported Type Names** | **Swift** | How imported C and Objective-C types are spelled: **Swift**, the name Swift code uses, or **C**, the name the binary records. See [Reading Interfaces](Reading-Interfaces#imported-c-types). |
| **Resolve Imported Type Names** | On | With **Swift** names, prints a type the binary spells `__C.X` under its module and Swift name, read from the SDK. |
| **Resolve Moved Type Modules** | Off | Prints a Swift type the SDK moved to another module under the module that declares it now, such as `CoreFoundation.CGFloat` for the `CoreGraphics.CGFloat` the binary records. Read from the SDK. |
| **Use Module Selectors** | Off | Writes `Swift::Int` instead of `Swift.Int`, as Swift 6.4 writes a `.swiftinterface`. |
| **Use Existential Any** | On | Writes `any` before a protocol used as a type. |
| **Protocol Requirements** | **Where Clause** | Where a requirement about a protocol's associated type is written: in the protocol's **Where Clause**, or on the **Associated Types** themselves. The binary does not record which the source used. |
| **Infers ObjC Overrides From Selector Names** | Off | Prints `@objc override` on a Swift method tied to the Objective-C method it overrides by its name alone, with no symbol to confirm it. |
| **Print Exported Declarations Only** | Off | Leaves out the types, extensions and members the image does not export. |
| **Expand Macros** | Off | Shows what an attached macro such as `@Observable` generated instead of the attribute; see [Reading Interfaces](Reading-Interfaces#swift-macros). |
| **Break Long Types** | Off | Breaks a type too long for one line over several lines at its brackets. |
| **Maximum Line Width** | 100 | With **Break Long Types** on, how many columns a line may take, not counting its indentation. |
| **Member Sort Order** | **By Category** | Lists a type's members **By Category** or **By Offset**. |

### C++

| Setting | Default | What it does |
|---|---|---|
| **Print Member Address** | Off | The address of each function, virtual function and variable, and of a class's typeinfo and vtable. |

### Image Overrides

Lists every image with options of its own, by name and source, with how many options it overrides;
*No image overrides any option.* while there is none. Expand an image to see each overridden option
and its value, with a button beside each that puts it back on the global value. **Remove** puts every
option of the image back on the global options.

## Filter Scope

The global Filter Scope: what the sidebar's object lists leave out for every image, unless the image
overrides an item. The **Filter Scope** button below an image's object list sets that image's own; see
[Browsing Images and Objects](Browsing-Images-and-Objects#filter-scope), which also says what each
property selects.

| Setting | Default | What it does |
|---|---|---|
| **C**, **C++**, **Objective-C**, **Swift** (under **Kind**) | On | Whether objects of the group's kinds are listed. Open a group to choose single kinds, such as Swift extensions. |
| The rows under **Properties** | **Any** | **Only** lists nothing but objects with the property, **Exclude** leaves them out, **Any** ignores it. |

### Image Overrides

The images that override some of the global scope, with their source. Open one to see each item and
the value the image has; the arrow beside an item puts it back on the global scope, and **Remove** puts
back every item of the image.

## Notifications

| Setting | Default | What it does |
|---|---|---|
| **Enable Notifications** | On | Turns all of Runtime Viewer's notifications on and off. |
| **Connection Established** (under **Connection Events**) | On | A notification when a source connects, such as another Mac or an attached process. |
| **Connection Lost** | On | A notification when a source disconnects. See [Runtime Sources](Runtime-Sources#when-a-source-goes-away). |

Two more notifications follow **Enable Notifications** alone: **Mac Catalyst Runtime Unavailable**
when **My Mac (Mac Catalyst)** could not be started, and **Local Runtime Restarted** when the process
behind **My Mac** stopped and was started again; see [Troubleshooting](Troubleshooting#runtime-sources).
macOS asks once whether Runtime Viewer may send notifications; without that permission none appear.

## Transformer

Transformers rewrite parts of the printed text; see [Reading Interfaces](Reading-Interfaces#transformers).
Each one is off by default, and its options appear below its switch once you turn it on.

| Setting | What it does |
|---|---|
| **Transform C Types** | Replaces C primitive types in Objective-C interfaces with the names you enter under **Type Replacements**, one field per type. The buttons beside the heading fill the fields: **stdint** (`uint32_t`, `int64_t` and so on), **Foundation** (`CGFloat`, `NSInteger` and so on) or **Mixed**; **Clear** empties them. |
| **Transform ObjC Ivar Offset Comment** | The format of an Objective-C instance variable's offset comment. |
| **Transform Swift Field Offset Comment** | The format of a Swift stored property's offset comment. |
| **Transform Swift VTable Offset Comment** | The format of a vtable offset comment, with a second **Labeled Template**. |
| **Transform Swift Member Address Comment** | The format of a member address comment. |
| **Transform Swift Type Layout Comment** | The format of a type layout comment. |
| **Transform Swift Enum Layout Comment** | The format of an enum layout comment, in three parts: **Strategy Template**, **Case Template** and **Memory Offset**. |

The comment transformers share one editor under **Output Format**: a **Template** field, the
**Tokens** you can use in it (click one to copy it), **Presets** that fill in a template, and a
**Radix** choice of **Decimal** or **Hexadecimal** numbers. A transformer only changes the format of a
comment; turn the comment itself on in [Generation Options](#generation-options).

## Indexing

See [Indexing and Derived Data](Indexing-and-Derived-Data) for how background indexing works.

### Background Indexing

| Setting | Default | What it does |
|---|---|---|
| **Enable Background Indexing** | Off | The switch for all background indexing. Off, neither **Heuristic Discovery** nor **Always Index** runs. |
| **Max Concurrent Tasks** | 4 | How many images background indexing indexes at the same time, from 1 to the number of processor cores. |

### Heuristic Discovery

| Setting | Default | What it does |
|---|---|---|
| **Discover from Main Executable** | On | Indexes the main executable of the source's process and the images it links. |
| **Depth** | 1 | How many levels of links to follow, from 1 to 5. |
| **Keep Indexes of Dependencies** | Off | Applies to the images Heuristic Discovery and the **Recursive** Always Index rows reach by following links. Off, a dependency's index is let go once its searchable interface is saved as derived data, and one whose interface derived data holds already is not indexed at all, which saves memory. Find's **Text**, **Regular Expression** and **Members** searches still find these images; Open Quickly's object search, the Inspector's subclass and conformance lists, Find's type modes and cross references reach one only once you open it. On, every image stays indexed. The main executable, the Always Index images themselves, images you opened and images outside a dyld shared cache keep their index either way, and so does every image while **Keep Interfaces Searchable** is off. Takes effect the next time indexing starts; dimmed while **Enable Background Indexing** is off. See [Indexing and Derived Data](Indexing-and-Derived-Data#dependencies-searchable-without-an-index). |

### Always Index

| Setting | Default | What it does |
|---|---|---|
| **Always Index Listed Images** | On | Indexes the images in the list below. |
| **Add Image** | — | Adds a row. Enter a full path starting with `/`, or a file name such as `SwiftUICore`. |

Each row has a switch that pauses it without removing it, the path or name, a **Recursive** switch
that also indexes the images it links (to the **Depth** above), a remove button, and the **Indexed on**
menu, which picks the sources the row applies to: **All Engines** (every source; see
[Runtime Sources](Runtime-Sources#one-source-per-window)), or only the sources you check.

### Derived Data

Shows the derived data's **Location** and **Size**, with **Show in Finder** and
**Delete Derived Data…**. See [Indexing and Derived Data](Indexing-and-Derived-Data#derived-data).

## Search

See [Find and Cross References](Find-and-Cross-References) for what these do to searches.

### Find Navigator

| Setting | Default | What it does |
|---|---|---|
| **Keep Interfaces Searchable** | On | Makes indexed images searchable for Find's **Text**, **Regular Expression** and **Members** modes. Off, those modes find nothing, the naming word cloud cannot count member names, and background indexing keeps every image indexed (see **Keep Indexes of Dependencies**). |
| **Resident Limit (MB)** | 64 | How much of the searchable interfaces stays in memory, from 32 to 4096 MB in steps of 32. See [Indexing and Derived Data](Indexing-and-Derived-Data#memory). |

### Cross References

This group is in the official releases only, as cross references are: a copy built from the public
sources does not show it and does not read these settings, but keeps the values its settings file
already holds. Such a copy is normally a Debug build — `RuntimeViewer.xcworkspace` and
`./RunScript.sh --open-source` build the Debug configuration — and a Debug build keeps its settings in
`~/Library/Application Support/RuntimeViewer-Debug/settings.json`, apart from a release's, so a release
you switch to starts from its own settings.

| Setting | Default | What it does |
|---|---|---|
| **Keep Cross References Ready** | On | Reads the machine code of indexed images in the background, ahead of callers and type-reference queries. |
| **Resident Limit (MB)** | 64 | How much of what was read stays in memory, from 32 to 4096 MB in steps of 32. |
| **Max Concurrent Scans** | 4 | How many images are read at the same time, from 1 to the number of processor cores. |

## Files

**Dependency Caches** lists the dyld shared caches that files built for another platform, such as iOS,
read what they link from — each with its platform, version, architecture and path — or
*No dyld shared caches registered.* **Add Dyld Shared Cache…** adds one: choose the main file of a
cache, such as `dyld_shared_cache_arm64e`. The button beside a cache removes it. macOS files pair with
this Mac's dyld shared cache automatically; DriverKit binaries pair with this Mac's DriverKit dyld
shared cache when installed; and in official macOS builds, standalone `.kext` kernel extensions pair
with this Mac's active boot kernelcache automatically when readable, while ExclaveKit binaries pair
with a sibling ExclaveKit shared cache on the same volume or with this Mac's ExclaveKit shared cache
when readable (ExclaveCore bundles are self-contained and read alone). See
[Opening Files](Opening-Files#where-dependencies-come-from).

## MCP

See [MCP Integration](MCP-Integration).

| Setting | Default | What it does |
|---|---|---|
| **Enable MCP Server** | On | Runs the MCP server, which lets LLM clients on this Mac inspect what Runtime Viewer shows. |
| **Use Fixed Port** (under **Port Configuration**) | Off | Off, the system assigns a free port each time the server starts. On, the server listens on **Port**. |
| **Port** | 9277 | The fixed port. Shown while **Use Fixed Port** is on. |
| **Copy MCP JSON Configuration** (under **Client Configuration**) | — | Copies the configuration an MCP client needs to reach the server. Dimmed while the server is turned off. |

## Updates

**Status** shows the **Current Version**, the **Last Check** and, once a check has run, its **Result**; **Check Now** checks
right away. See [Installation and Updates](Installation-and-Updates#updates).

| Setting | Default | What it does |
|---|---|---|
| **Automatically check for updates** | On | Checks for updates in the background. |
| **Check every** | **Daily** | How often: **Hourly**, **Daily** or **Weekly**. |
| **Automatically download and install updates** (under **Installation**) | Off | Downloads an update in the background and installs it when you quit, instead of asking first. Needs automatic checks on. |
| **Include pre-release versions (Beta)** (under **Channel**) | Off | Offers betas and release candidates as well as final releases, from the next check on. |

## Helper

The helper service attaches to processes on Runtime Viewer's behalf; see
[Attaching to Processes](Attaching-to-Processes).

- **Helper Service** shows whether the helper is installed and running, and the button for what can
  be done next: **Install**, **Reinstall** and **Uninstall**, or **Open Settings** while macOS waits
  for you to allow it in the Login Items page of System Settings.
- **Quick Actions**: **Refresh Status** reads the status again; **Open Login Items Settings** opens
  that page of System Settings.
- **Legacy Helper Service** appears only when a helper from an old version of Runtime Viewer is still
  installed. Install the current helper first, then click **Uninstall** there to remove the old one.

## Related Pages

- [Installation and Updates](Installation-and-Updates) — where the settings file is kept.
- [Keyboard Shortcuts](Keyboard-Shortcuts) — the menu commands that change some of these settings.
- [Troubleshooting](Troubleshooting) — when a setting does not seem to take effect.
