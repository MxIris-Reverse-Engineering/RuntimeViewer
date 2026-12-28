# Installation and Updates

This page covers installing Runtime Viewer, keeping it up to date, where it keeps its data, and how to
remove it.

## Requirements

- macOS 15 or later.
- Attaching to running processes also needs System Integrity Protection (SIP) disabled and the helper
  service installed; see [Attaching to Processes](Attaching-to-Processes). Everything else works with
  SIP on.

## Installing

1. Open the [latest release](https://github.com/MxIris-Reverse-Engineering/RuntimeViewer/releases/latest)
   on GitHub. Betas and release candidates of the version in progress are listed there too, marked
   *Pre-release*; they are taken down once that version's final release is out.
2. Download `RuntimeViewer-macOS.zip` from the release's assets. (`RuntimeViewer-iOS-Simulator.zip` is
   the iOS app for the Simulator, which this manual does not cover.)
3. Unzip it and move `RuntimeViewer.app` to your Applications folder.

The app is signed and notarized, so it opens like any other downloaded app. GitHub Releases is the only
official source of prebuilt builds; the project publishes no Homebrew cask.

### First Launch

- The first launch shows a short welcome page. After an update to a new feature release, a
  What's New page appears once, when that release has one; **Help › What’s New in RuntimeViewer**
  shows it again.
- The Welcome window lists the files you opened recently and offers **New Window on My Mac** and
  **Open File…**. Turn off **Settings › General › Show Welcome Window at Launch** to start with a
  window on My Mac instead, and reopen the Welcome window with **Window › Welcome to RuntimeViewer**
  (⇧⌘1).
- Closing the last window leaves the app running. To quit with the last window, turn on
  **Settings › General › Quit After Closing Last Window**.

## Updates

Runtime Viewer updates itself with [Sparkle](https://sparkle-project.org/). Its options are in
**Settings › Updates**:

| Setting | Default | What it does |
|---|---|---|
| **Automatically check for updates** | On | Checks the update feed in the background. |
| **Check every** | **Daily** | How often to check: **Hourly**, **Daily** or **Weekly**. |
| **Automatically download and install updates** | Off | Downloads an update in the background and installs it when you quit, instead of asking first. Needs automatic checks on. |
| **Include pre-release versions (Beta)** | Off | Offers betas and release candidates as well as final releases. The change applies to the next check. |

The **Status** section shows the **Current Version**, the **Last Check** and its result. Click
**Check Now** there, or choose **RuntimeViewer › Check for Updates…**, to check right away.

### The Beta Channel

Betas and final releases come through the same feed. With **Include pre-release versions (Beta)** off
you are offered final releases only; turn it on to be offered betas and release candidates too. Sparkle
never installs an older version, so turning the channel off again keeps the beta you have until a newer
final release comes out.

## Where Runtime Viewer Keeps Its Data

| What | Where |
|---|---|
| Settings | `~/Library/Application Support/RuntimeViewer/settings.json` |
| The MCP server's port, for MCP clients; see [MCP Integration](MCP-Integration#the-port) | `~/Library/Application Support/RuntimeViewer/mcp-http-port` |
| The command-line tool's background host; see [Command Line Interface](Command-Line-Interface#the-background-host) | `~/Library/Application Support/RuntimeViewer/CommandLineHost/` |
| Bookmarks, recent filters and other remembered state | `~/Library/Application Support/AppStorage/` |
| Other preferences, such as the update checker's | the `com.JH.RuntimeViewer` user defaults domain |
| Derived data — the searchable interfaces kept between launches | `~/Library/Caches/com.JH.RuntimeViewer/DerivedData` |
| The SDK index that resolves imported type names | `~/Library/Caches/com.JH.RuntimeViewer/TypeIndex` |
| The libraries Runtime Viewer loads into attached processes | `/Library/Frameworks/RuntimeViewerServer.framework` and `RuntimeViewerMobileServer.framework` |

**Settings › Indexing** shows the derived data's location and size under **Derived Data**, with
**Show in Finder** and **Delete Derived Data…**; **RuntimeViewer › Delete Derived Data…** does the same.
Deleting removes the SDK index too. It loses nothing you can see: both are made again the next time
they are needed. See [Indexing and Derived Data](Indexing-and-Derived-Data#derived-data).

## Uninstalling

1. If you installed the helper service, open **Settings › Helper** and click **Uninstall** while the
   app is still on your Mac.
2. Quit Runtime Viewer and move `RuntimeViewer.app` to the Trash.
3. To remove its data as well, delete the locations in the table above:
   - `~/Library/Application Support/RuntimeViewer` and `~/Library/Caches/com.JH.RuntimeViewer`.
   - `~/Library/Application Support/AppStorage`. Other apps can use a folder of this name too; check
     what is in it before you delete it.
   - The preferences, with `defaults delete com.JH.RuntimeViewer` in Terminal.
   - The two frameworks in `/Library/Frameworks`, if you attached to processes. Deleting them needs an
     administrator password.

## Related Pages

- [Attaching to Processes](Attaching-to-Processes) — the helper service and SIP.
- [Runtime Sources](Runtime-Sources) — what to inspect once the app is running.
- [Settings Reference](Settings-Reference) — every setting, with its default.
- [Troubleshooting](Troubleshooting) — when something does not work as described.
