# Troubleshooting

This page collects common problems, grouped by area. Each entry says what you see, why it happens and
what to do, and links to the page that explains the feature. If your problem is not here, see
[Reporting a Problem](#reporting-a-problem).

## Installing and Updating

### Your Settings Went Back to Their Defaults

*Why:* Runtime Viewer could not read its settings file at launch, so it started with the defaults.

*What to do:* Runtime Viewer kept the unreadable file beside the new one, as
`settings.corrupted-<date and time>.json` in `~/Library/Application Support/RuntimeViewer`. Set your
settings again; the kept file is there if you want to report the problem. See
[Settings Reference](Settings-Reference).

### A `settings.corrupted-….json` File Appeared but Your Settings Are Fine

*Why:* The settings file was changed by hand while Runtime Viewer was running, into something it
cannot read. Runtime Viewer stops saving over such a file, and when it quits it keeps the broken file
under that name and saves the settings it was using.

*What to do:* Nothing, unless you want your edit back: correct it and put it in `settings.json`. A
settings file you change into something Runtime Viewer can read takes effect right away, without
restarting it.

### Checking for Updates Fails

*Why:* The update feed could not be reached or read.

*What to do:* **Settings › Updates** shows the reason as the **Result** of the **Last Check**. Fix
what it names, then click **Check Now**. See
[Installation and Updates](Installation-and-Updates#updates).

### A Beta Stays After You Turn the Beta Channel Off

*Why:* Runtime Viewer never installs an older version, and a beta is newer than the last final
release.

*What to do:* Nothing: the next final release newer than your beta is offered as usual. See
[The Beta Channel](Installation-and-Updates#the-beta-channel).

## Runtime Sources

### No Other Mac or Device Appears

*Why:* Runtime Viewer finds other copies of itself on your local network, which macOS allows only with
the Local Network permission. The other Mac or device also has to be running Runtime Viewer on the
same network.

*What to do:* Turn Runtime Viewer on in System Settings › Privacy & Security › Local Network. See
[Other Macs and Devices on Your Network](Runtime-Sources#other-macs-and-devices-on-your-network).

### The Source Picker Shows “(Disconnected)”

*Why:* The source went away while the window showed it: the attached process quit, or the other Mac
quit Runtime Viewer or left the network.

*What to do:* Choose another source in the runtime source picker. See
[When a Source Goes Away](Runtime-Sources#when-a-source-goes-away).

### An Attached Process Is Missing After Runtime Viewer Restarts

*Why:* At launch, Runtime Viewer reconnects to the processes it attached to, as long as they are still
running. A process that quit meanwhile is gone for good.

*What to do:* If the process is running, give Runtime Viewer a moment after launch. If it was
restarted, attach to it again. See [After Attaching](Attaching-to-Processes#after-attaching).

### My Mac (Mac Catalyst) Is Missing

*Why:* The Mac Catalyst runtime could not be started. With notifications on, a
**Mac Catalyst Runtime Unavailable** notification gives the reason.

*What to do:* Quit and reopen Runtime Viewer, which starts it again. See
[My Mac (Mac Catalyst)](Runtime-Sources#my-mac-mac-catalyst).

### Your App or a Third-Party Framework Is Not in the Image List

*Why:* **My Mac** and **My Mac (Mac Catalyst)** list the whole dyld shared cache, but only the images
loaded from outside it. An app or framework outside the cache that nothing has loaded is not listed.

*What to do:* Load a framework with **Load Frameworks**; read an app, a framework or any other binary
from disk without running it with **File › Open…**; or attach to a running process that has it
loaded. See [Load Frameworks](Runtime-Sources#load-frameworks),
[Opening Files](Opening-Files) and [Attaching to Processes](Attaching-to-Processes).

### Your Loaded Images Disappeared from My Mac

*Why:* The process that reads this Mac's images for **My Mac** stopped and was started again. Runtime
Viewer itself keeps running, but the images you loaded are gone, and the windows on **My Mac** go back
to the image list. With notifications on, a **Local Runtime Restarted** notification says so.

*What to do:* Open the images again and click **Load now**. See
[Browsing Images and Objects](Browsing-Images-and-Objects#the-object-list).

## Attaching to Processes

### Attach Process Is Dimmed

*Why:* The tooltip of **Attach Process** says why, for example:

- System Integrity Protection is on.
- The window shows a file, which has no processes.
- The window shows a source another Mac shares. No source of another Mac can attach, whether or not
  that Mac has the helper installed.

*What to do:* Turn SIP off, or switch the window to **My Mac** to attach to a process of this Mac. To
inspect a process on another Mac, attach to it in Runtime Viewer on that Mac. See
[What You Need](Attaching-to-Processes#what-you-need) and
[Attaching](Attaching-to-Processes#attaching).

### The Helper Service Needs Approval

*Why:* macOS lets the helper run only after you allow it in the Login Items page of System Settings.
**Settings › Helper** then says it requires approval.

*What to do:* Click **Open Settings** in **Settings › Helper** and allow RuntimeViewer to run in the
background. See [Installing the Helper Service](Attaching-to-Processes#installing-the-helper-service).

### The Helper Could Not Be Reinstalled After an Update

*Why:* After an update, Runtime Viewer reinstalls a helper that does not match the app, and that can
fail.

*What to do:* In **Settings › Helper**, click **Reinstall** — or **Install**, if that is the button
shown. See
[After an Update](Attaching-to-Processes#after-an-update).

### Settings Shows a Legacy Helper Service

*Why:* A helper from an old version of Runtime Viewer is still installed.

*What to do:* Install the current helper first, then click **Uninstall** under
**Legacy Helper Service**. See [Helper](Settings-Reference#helper).

## Opening Files

### Runtime Viewer Does Not Open What You Chose

*Why:* It is not a Mach-O file, a bundle or a dyld shared cache, a universal file has no slice
Runtime Viewer can read, or a folder holds no binary. Runtime Viewer says so before opening a window.

*What to do:* Choose the binary itself, or the main file of a dyld shared cache, such as
`dyld_shared_cache_arm64e`. See [What You Can Open](Opening-Files#what-you-can-open).

### A Window Closes with “could not be read”

*Why:* The file was recognized but could not be read; the alert says why.

*What to do:* Fix what the alert names, then open the file again. See
[How to Open a File](Opening-Files#how-to-open-a-file).

### A File for iOS Shows Nothing from the System Libraries

*Why:* A binary built for another platform reads what it links from a dyld shared cache of that
platform. With no such cache registered, it is read alone.

*What to do:* Register a cache of its platform in **Settings › Files**, or pick one with
**Dependency Cache** in the runtime source picker. See
[Where Dependencies Come From](Opening-Files#where-dependencies-come-from).

### Changes to a File Do Not Show

*Why:* Runtime Viewer reads a file once and does not watch it.

*What to do:* Close the file's windows, wait thirty seconds for Runtime Viewer to let it go, and open it
again. See [What Is Different for a File](Opening-Files#what-is-different-for-a-file).

### Some Features Are Dimmed or Unsupported for a File

*Why:* **Attach Process**, **Load Frameworks** and cross references need a running process; a file is
not run.

*What to do:* Inspect the binary in a running process instead: attach to a process that loads it, or,
for a framework, load it with **Load Frameworks** on **My Mac**. See [What Is Different for a File](Opening-Files#what-is-different-for-a-file).

## Browsing and Reading

### An Image Says It Is Not Yet Loaded

*Why:* The source's process has not loaded the image. The object list says *name is not yet loaded*.

*What to do:* Click **Load now**. If loading fails, the list says why, and **Load now** tries again;
on an image page the button is **Try Again**. See
[The Object List](Browsing-Images-and-Objects#the-object-list).

### An Object Is Missing from the Object List

*Why:* The filter field or the **Filter Scope** hides it, either the image's own scope or the global
one. While a scope narrows the list, its button is drawn in the accent color.

*What to do:* Clear the filter field, and open the **Filter Scope** popover: check the kinds that are
unchecked and set the properties back to **Any**. That changes this image alone; the global scope is in
**Settings › Filter Scope**. With the object open in an editor tab, **Navigate › Reveal in Sidebar
Navigator** clears the field and pauses the scope for you, as long as the sidebar has the object's
image open. See
[Filtering a List](Browsing-Images-and-Objects#filtering-a-list).

### Expanding a Folder Pauses the App

*Why:* Option-clicking a folder's disclosure triangle expands everything inside it, and a very large
folder, such as the dyld shared cache, takes a moment.

*What to do:* Double-click the folder instead: a plain folder expands one level, and a bundle down to
its binaries. See [Browsing Images and Objects](Browsing-Images-and-Objects).

### A Swift Interface Shows `__C.` Type Names

*Why:* Runtime Viewer reads the Swift names of imported C and Objective-C types from the SDK on the
Mac serving the source. Until it has indexed that SDK, or where that Mac has no SDK for the image's
platform, such types keep their `__C.` names. The Report navigator's **Imported Type Names** row shows
which: still indexing, *No SDK for this platform*, or
*No developer directory (install Xcode or the Command Line Tools)*.

*What to do:* Install Xcode or the Command Line Tools, or wait for the indexing to finish; the names
change on screen when it does. Also check that **Imported Type Names** is **Swift** and
**Resolve Imported Type Names** is on in Generation Options. See
[Imported C Types](Reading-Interfaces#imported-c-types).

### There Is No Editor Menu, and the Editor Settings Are Dimmed

*Why:* Interfaces are shown in the built-in text view instead of SourceEditor: on an Intel Mac, or in a
build without SourceEditor. **Settings › Editor** says which.

*What to do:* Nothing to fix: links, menus and the find bar work as usual; folding, the minimap and
comment tags need SourceEditor. See [Editor](Editor#code-folding-and-display-options).

## Find and Indexing

### Find Does Not Find Something You Can See

*Why:* Find searches only the images Runtime Viewer has read. **Text**, **Regular Expression** and
**Members** also need an image to be made searchable first, which takes a while for a large framework;
the summary above the results lists the images still being made searchable. Under the **Indexed Images**
scope they also leave out the dependencies searchable without an index.

*What to do:* Open the image, or turn on **Settings › Indexing › Enable Background Indexing**. Check
that **Settings › Search › Keep Interfaces Searchable** is on and that the scope is
**Searchable Images**. See
[Where Results Come From](Find-and-Cross-References#where-results-come-from).

### A Report Row Says “Turned off in Settings”

*Why:* Background indexing or searchable interfaces are turned off.

*What to do:* Double-click the row to open Settings and turn it on. See
[The Report Navigator](Indexing-and-Derived-Data#the-report-navigator).

### Cross References Say “Not supported by this source”

*Why:* The window shows a file, which has no process to read, or a source running an older version of
Runtime Viewer. Cross references also need a source running arm64 code, which on a Mac means Apple
silicon.

*What to do:* Use a source with a running process, and update Runtime Viewer on the other Mac. See
[Cross References](Find-and-Cross-References#cross-references).

### A Build You Made Yourself Has No Cross References

*Why:* Cross references are built on a private package that only the official releases include. A copy
built from the public sources — `RuntimeViewer.xcworkspace`, or `./RunScript.sh` on a Mac without access
to that package — leaves out every cross-reference command, Find mode, the Inspector's **References**
tab and the **Cross References** settings; its `runtime-viewer-cli` hides `callers`, `callees`,
`references`, `symbolicate`, `functions` and `disassemble` and fails them with
`crossReferencesUnavailable`, and its MCP server lists none of the six cross-reference tools. It has no
SourceEditor either: interfaces show in the built-in text view instead. Everything else works as in a
release.

*What to do:* Install an official release to use cross references. Your settings do not carry over from
a copy built as described in the README: that is a Debug build, which keeps its settings in
`~/Library/Application Support/RuntimeViewer-Debug/settings.json`, apart from a release's
`~/Library/Application Support/RuntimeViewer/settings.json`, so set them again in the release. See
[Installation and Updates](Installation-and-Updates).

### Callers or Type References Are Missing

*Why:* Cross references read only indexed images, within the scope of the search. A level lists at most
10,000 references; the summary then says *Some rows show only their first 10000 references*.

*What to do:* Index the images where you expect callers, and set the scope to **Searchable Images** or
**Indexed Images**. See
[What Cross References Read](Find-and-Cross-References#what-cross-references-read).

### Opening an Image Is Slow While Background Indexing Runs

*Why:* Images indexed at the same time slow each other down, the one you open included.

*What to do:* Lower **Settings › Indexing › Max Concurrent Tasks** (4 by default). See
[Background Indexing](Indexing-and-Derived-Data#background-indexing).

### Runtime Viewer Uses a Lot of Memory

*Why:* The searchable interfaces and the prepared cross references stay in memory, up to their limits,
so that the next search is fast.

*What to do:* Click the eject button on the **Searchable Interfaces** or **Cross References** row of the
Report navigator, or lower **Resident Limit (MB)** in **Settings › Search**. See
[Memory](Indexing-and-Derived-Data#memory).

### The Derived Data Takes Too Much Disk Space

*Why:* The searchable interfaces of system images are kept on disk between launches.

*What to do:* Choose **RuntimeViewer › Delete Derived Data…**. Nothing stops being searchable; what was
deleted is made again when needed. See [Derived Data](Indexing-and-Derived-Data#derived-data).

### The Naming Word Cloud Counts No Members

*Why:* **Member Words** and **Method First Words** read the searchable interfaces, which
**Keep Interfaces Searchable** turns off.

*What to do:* Turn on **Settings › Search › Keep Interfaces Searchable**. See
[What It Counts](Naming-Word-Cloud#what-it-counts).

## Command Line Interface

### The Tool Exits with Status 69

*Why:* No background host was running and none could be started, or you passed `--no-spawn` and none
was running.

*What to do:* Run the command again without `--no-spawn`, or launch Runtime Viewer, which answers the
tool itself. See [The Background Host](Command-Line-Interface#the-background-host).

### Commands Fail with `internalError` and Mention the Protocol

*Why:* The app that answers the tool speaks another protocol version than the tool.

*What to do:* Update Runtime Viewer, or use the tool inside the app you run. See
[Limits](Command-Line-Interface#limits).

### “Socket path is longer than 103 bytes”

*Why:* A long user name made the path of the host's socket too long.

*What to do:* Set `RUNTIME_VIEWER_CLI_HOST_DIRECTORY` to a short directory, such as `/tmp/rvcli`. See
[Environment Variables](Command-Line-Interface#environment-variables).

### The First Interface Takes Minutes

*Why:* The first interface that uses an SDK module waits while Runtime Viewer reads that module from the
SDK — about two minutes for UIKit. After that it is kept.

*What to do:* Wait once. See [Limits](Command-Line-Interface#limits).

### The Tool Cannot Reach a File You Opened in the App

*Why:* The tool reads running processes only, never a file on disk, and not frameworks loaded with
**Load Frameworks**.

*What to do:* Use the app for files. See [Choosing a Source](Command-Line-Interface#choosing-a-source).

## MCP

### The Client Stops Connecting After Runtime Viewer Restarts

*Why:* By default the system assigns the server a new port each time it starts.

*What to do:* Turn on **Use Fixed Port** in **Settings › MCP** and add the server to the client once
more. See [The Port](MCP-Integration#the-port).

### The Status Popover Says “MCP Server Stopped”

*Why:* You clicked **Stop Server**, or the server could not start, usually because another app — or
another copy of Runtime Viewer — holds the port.

*What to do:* Free the port or choose another **Port** in **Settings › MCP**, then click
**Start Server** in the **MCP Status** popover. See [The Status Popover](MCP-Integration#the-status-popover).

### The Client Finds Nothing to Inspect

*Why:* The tools work on the windows you have open; with Runtime Viewer not running, or with no window
open, there is nothing to work on.

*What to do:* Open a window on the source you want the client to inspect. See
[Turning the Server On](MCP-Integration#turning-the-server-on).

## Reporting a Problem

Report problems on [GitHub Issues](https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/issues).
To include a log, choose **Debug › Export Logs…** right after the problem happens: it saves the
messages Runtime Viewer's app process logged since launch to a file of your choice. Say which version
you run (**RuntimeViewer › About RuntimeViewer**) and which source the window showed.

## Related Pages

- [Settings Reference](Settings-Reference) — every setting mentioned on this page.
- [Installation and Updates](Installation-and-Updates) — where Runtime Viewer keeps its data.
- [Keyboard Shortcuts](Keyboard-Shortcuts) — the menu commands.
