# Reading Interfaces

Runtime Viewer shows each object as a header you could read in Xcode: an Objective-C class or protocol
as an Objective-C header, a Swift type as a Swift interface, a C++ class as a pseudo-header. This page
explains what each one shows, how to see an Objective-C class as Swift imports it, how to specialize a
generic Swift type, and the options that change what is printed.

## What an Interface Shows

### Objective-C

Classes, protocols and categories print as `@interface`, `@protocol` and category declarations, with
their instance variables, properties and methods, and the protocols they adopt. The C structs and
unions these declarations use are listed as objects of their own. Their type encodings do not tell C
from C++, so many of them are C++ types; where an image's C++ objects are listed, the ones known to be
C++ are listed with those instead (see [C++](#c)).

An image that uses a struct only in method signatures has no names for its fields, so their names
may come from another image of the same dyld shared cache, one that declares an instance variable of
that struct. A field no image names prints as `x0`, `x1` and so on.

Comments can add the offset of each instance variable, a property's attributes, and the address of
each method's implementation and of a property's accessors; turn them on in
[Generation Options](#generation-options).

### Swift

Enums, structs, classes, protocols and type aliases print as Swift declarations; extensions and
protocol conformances are listed as objects of their own. Comments can add the offset of each stored
property, a type's or an enum's memory layout, a class's vtable offsets, protocol witness table
offsets and the address of each member.

A type declared in a function or closure, and a type whose name runs through a `private` declaration,
are marked in the sidebar; see
[Browsing Images and Objects](Browsing-Images-and-Objects#the-object-list).

### C++

An image's C++ classes and namespaces are listed beside its Objective-C and Swift objects — the
classes its run-time type information shows, stripped ones included, the classes and namespaces
its symbols name, and (in official builds for Apple kernelcaches, standalone kernels and `.kext`
binaries) non-RTTI kernel C++ classes recovered from IOKit `OSMetaClass` metadata and virtual
tables. The specializations of a class template are gathered under one entry named after
the template.

A class prints as a pseudo-header: its bases, then the slots of each vtable in order, then its
constructors and destructors, its other member functions, its variables and the types declared in it.
A namespace prints its functions, variables and what is declared in it. Slot numbers, and
whether a slot overrides or inherits its base's function, are given in comments, and so are addresses
with **Print Member Address** on in the **C++** section of [Generation Options](#generation-options);
IOKit classes show their `metaclass` address, instance `size` and `vtable` in the header comment instead
of Itanium `typeinfo`. A class of a kernelcache without symbols says **Method names are inferred** there: the
names were matched against a macOS kernel's, and a method that could not be matched prints
`/* unnamed */`. In any C++ class, a destructor without a symbol is printed under the class's own
name, even when only a base's destructor told what the slot is. Only what the binary records is printed: C++ binaries do not record access levels,
whether a member is static, or most return types, so these are not shown. ⌘-click a base class to
open it, even when it is in another image or another kext.

The type encodings of an image's Objective-C instance variables, properties and methods record the
structs and unions they use, C and C++ alike. Wherever the image's C++ objects are listed, a struct or
union leaves **C Struct** and **C Union** for the C++ objects when its encoding shows it is C++ — a
template argument in its name or in a type inside it, or the vtable pointer the compiler adds — or when
it has the name of exactly one C++ class of the same image:

- *Merged into its class*, when exactly one C++ class of the image has its name. The class's page
  lists its data members first, under `// Data members (from Objective-C type encodings)`, printed as
  the C struct printed its fields.
- *A class of its own*, when no single C++ class of the image has its name. It is listed at the top of the
  image's C++ objects under the name the encoding gives it, specializations gathered under their
  template; a comment at the top of its page says it is known only from Objective-C type encodings,
  which record no namespace.

⌘-click such a type in an Objective-C declaration — the `struct _NUIGridArrangement` of an instance
variable, say — to open its C++ entry, which the sidebar then selects. In a C++ page the Objective-C
classes, protocols and C structs of the data members are links too, and so are the Objective-C classes
in member functions' parameters. A type whose encoding cannot be told from C stays a C struct when
another image defines it, such as the `Seconds` that WebKit's encodings take from WTF.

C++ objects are listed in the sidebar, the jump bar, an image's page, and — when requested with
`--include-cpp`, a `cpp-*` `--kind`, `--cpp`, or `--source kernel` — in the
[command-line tool](Command-Line-Interface), while [Find](Find-and-Cross-References), Open Quickly
and MCP do not index them yet. Find, Open Quickly, MCP, and CLI commands run without C++ enabled
still show every struct and union of the type encodings as a C struct or union.

## Following Names

Every type name in an interface is a link: ⌘-click it to open the type, or right-click it for more;
see [Editor](Editor#in-the-text). On a declaration that has two faces — a class both Objective-C and
Swift list — the sidebar's right-click menu jumps between them.

## Generated Interface

An Objective-C class, category or protocol can also be shown the way Swift imports it, as Xcode's
Generated Interface does. Choose **Navigate › Generated Interface**, **Generated Interface** in the
content's right-click menu, or **Open Generated Interface** in an object's right-click menu. It opens
as a new step of the tab's history, so **Go Back** returns to the header; the menu item is checked
while the Swift form is on screen, and choosing it again shows the header. With the Navigate menu item
and the content's right-click item, hold Option to open it in the next pane, or Shift-Option for a new
tab; **Open Generated Interface** in an object's menu always opens it in the focused tab.

Names follow Swift's import rules. What Swift implements — a Swift class, an `@objc @implementation`
class, a Swift extension — shows as Swift declares it.

## Imported C Types

A Swift interface spells the C and Objective-C types it uses in one of two ways, chosen by
**Imported Type Names** in [Generation Options](#generation-options):

- **Swift** (the default) prints the name Swift code uses. With **Resolve Imported Type Names** on, a
  type the binary spells `__C.X` is printed under its module and Swift name, such as
  `UIKit.UITraitCollection`. That name is read from the SDK on the Mac serving the source: where that
  Mac has no SDK for the image's platform, or before Runtime Viewer has indexed the SDK, such types keep
  their `__C.` names.
- **C** prints every such type as the binary spells it.

In SourceEditor — the editor official releases use on a Mac with Apple silicon; see
[Editor](Editor#code-folding-and-display-options) — a type declared under both names carries a tag
after its line, **C name** or **Swift name**, showing the other name. Click the tag to switch the image to that spelling; the
switch is saved as an override of that image's options.

## Swift Macros

Where a Swift type was written with an attached macro such as `@Observable`, the interface shows the
macro the way the source wrote it. In SourceEditor, right-click the macro's attribute and choose
**Expand Macro** to see what it generated in place, and **Hide Macro Expansion** to fold it away
again. To print every type as the binary holds it — the generated storage, accessors and methods
instead of the attribute — turn on **Expand Macros** in [Generation Options](#generation-options).

## Comment Tags

With **Settings › Editor › Comment Tags** on (the default), SourceEditor draws the generated comments —
addresses, offsets, layouts — as compact tags, and lets long field layouts and enum case layouts
collapse. Copying and searching still use the comments as printed.

## Generic Specialization

A generic Swift type can be specialized with concrete type arguments, to see its layout for those
types.

![The Specialize sheet for a generic struct, with the type picker open for its parameter A](https://raw.githubusercontent.com/MxIris-Reverse-Engineering/RuntimeViewer/next/Resources/Screenshots/GenericSpecialization.png)

1. Open the generic type and show the Inspector's **Specializations** tab.
2. Click **+ Add Specialization**. A sheet titled **Specialize** and the type's name lists each generic
   parameter with its constraints.
3. For each parameter, click **Choose Type…** and pick a type from the list; type in **Search types…**
   to narrow it. Each candidate shows the image it comes from. A generic candidate adds rows for its
   own parameters, which need a type as well.
4. Click **Specialize** once every parameter has a type.

The specialized type opens in the editor. It is listed under the generic type in the sidebar and in
the **Specializations** tab, and the sidebar's [Filter Scope](Browsing-Images-and-Objects#filter-scope)
can select it with **Specialized**.

## Generation Options

Generation Options decide what an interface includes. There are two levels:

- **Settings › Generation Options** holds the global options, which every image follows, in an **ObjC**,
  a **Swift** and a **C++** section.
- The **Generation Options** button in the toolbar opens the options of one image — the image of the
  focused tab's object, or of the image page, or else the image the sidebar has open. The button is
  dimmed when there is none. Changing an option here overrides it for that image only; overridden
  options are shown in bold with a button that puts them back on the global value, **Revert All**
  removes every override of the image, and **Global Options…** opens the settings page. A click
  outside closes the popover.

The **Image Overrides** section at the end of **Settings › Generation Options** lists every image with
overrides, by source; expand one to see what it overrides and revert single options, or click
**Remove** to put the whole image back on the global options.

Some of the options; [Settings Reference](Settings-Reference#generation-options) lists every one:

| Option | Effect |
|---|---|
| **Add Ivar Offset Comments** | The offset of each Objective-C instance variable. |
| **Add Property Attributes Comments** | A property's attributes. |
| **Add Method IMP Address Comments**, **Add Property Accessor Address Comments** | Where each method and accessor is implemented. |
| **Mark Swift Names From SDK** | Marks in an Objective-C header the `NS_SWIFT_NAME` and `NS_REFINED_FOR_SWIFT` the SDK gives a class, protocol, category or member. |
| **Print Field Offset**, **Print Type Layout**, **Print Enum Layout** | The offset of each stored property, a type's size, stride and alignment, and how an enum's cases are laid out. |
| **Print VTable Offset**, **Print PWT Offset** | Vtable and protocol witness table offsets. |
| **Print Member Address** | Each member's address (one option for Swift and one for C++). |
| **Print Export Status** | Says which members the image does not export. |
| **Print Private Source Files** | Names the source file of each private declaration, where it can be recovered. |
| **Print Exported Declarations Only** | Leaves out what the image does not export (one option for Objective-C and one for Swift). An object it leaves empty says so instead of showing nothing. |
| **Expand Macros** | Shows what attached macros generated instead of the attribute. |
| **Break Long Types**, **Maximum Line Width** | Breaks a type too long for one line over several lines at its brackets, and how wide a line may be. |
| **Use Module Selectors**, **Use Existential Any**, **Protocol Requirements** | How Swift names, protocol types and associated type requirements are written. |
| **Member Sort Order** | Lists a type's members **By Category** or **By Offset**. |
| **Imported Type Names**, **Resolve Imported Type Names** | See [Imported C Types](#imported-c-types). |
| **Resolve Moved Type Modules** | Prints a Swift type the SDK moved to another module under the module that declares it now. |

Saving an interface uses the same options, so what you save is what you see. [Find](Find-and-Cross-References)
searches one form of the text for every image: how names are spelled and laid out here, and the export
status and source file comments, do not change what a search finds.

## Transformers

**Settings › Transformer** rewrites parts of the printed text:

- **Transform C Types** replaces C primitive types in Objective-C interfaces with names of your choice,
  in **Type Replacements**. **Presets** fills the list with **stdint** or **Foundation** names
  (`CGFloat`, `NSInteger` and so on), or **Mixed**; **Clear** empties it.
- **Transform ObjC Ivar Offset Comment**, **Transform Swift Field Offset Comment**,
  **Transform Swift VTable Offset Comment**, **Transform Swift Member Address Comment**,
  **Transform Swift Type Layout Comment** and **Transform Swift Enum Layout Comment** each change
  the format of one kind of generated comment. Write the **Template** with the tokens listed under
  it, choose **Decimal** or **Hexadecimal** numbers where offered, or start from one of the
  **Presets**.

A transformer changes only the format of a comment; the comment itself is turned on in Generation
Options.

## Saving One Interface

The **Save** button in the toolbar writes the interface on screen to a file, and the Share button
next to it hands it to another app. Both write the text as it is shown, Generated Interface included.
To write whole images, use **File › Export**; see [Exporting Interfaces](Exporting-Interfaces).

## Related Pages

- [Browsing Images and Objects](Browsing-Images-and-Objects) — finding the object to read.
- [Editor](Editor) — panes, tabs, links in the text and the display options.
