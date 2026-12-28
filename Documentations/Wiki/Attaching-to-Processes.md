# Attaching to Processes

Attaching loads a small Runtime Viewer library into a running process, so you can inspect what that
process has loaded — its own executable, its private frameworks, and code it loaded at run time. This
page covers what attaching needs, how to attach, and what to expect afterwards.

## What You Need

- *System Integrity Protection (SIP) disabled.* Runtime Viewer checks `csrutil status`; while SIP is
  on, the **Attach Process** button is dimmed and its tooltip says *Attaching to a process on this Mac
  needs System Integrity Protection disabled.* To turn SIP off, start up in macOS Recovery and run
  `csrutil disable` in Terminal, then restart. Think about the security trade-off before you do.
- *The helper service installed.* The helper is a background service that does the attaching on
  Runtime Viewer's behalf.

## Installing the Helper Service

1. Open **Settings › Helper**.
2. Click **Install**.
3. macOS may ask you to allow it: if the status says it needs approval, click **Open Settings** and
   allow RuntimeViewer to run in the background in System Settings.

When the helper is running, its status turns green and the buttons change to **Reinstall** and
**Uninstall**. **Refresh Status** reads the status again, and **Open Login Items Settings** opens the
System Settings pane where background items are allowed.

### After an Update

At launch, Runtime Viewer checks that the installed helper matches the app. If it does not, it
reinstalls the helper on its own and asks you to restart (**Helper Service Updated**, with
**Restart Now** and **Later**). If the reinstall fails, it says so; its **Open Settings** button opens
the Login Items page of System Settings. To try again, click **Reinstall** in **Settings › Helper**.

## Attaching

1. Click **Attach Process** in the toolbar.
2. Pick the target in the sheet: **Attach To Application** lists running apps, **Attach To Process**
   lists every process.
3. Click **Attach**.

When it succeeds, the sheet closes and the process appears in the runtime source picker, named after
the app; a process of this Mac is listed under this Mac's name. Switch a window to it to browse what
it has loaded; see [Runtime Sources](Runtime-Sources).

Attaching to a process of this Mac that is attached already keeps the source it has, as long as that
source still answers.

What you can attach to:

- macOS apps and processes, system apps included.
- Sandboxed apps. They reach Runtime Viewer over a connection on this Mac instead of the usual one,
  which makes no difference to what you see.
- Mac Catalyst apps.
- Apps running in the iOS Simulator. Apps in the tvOS, watchOS and visionOS Simulators are not
  supported.

Attaching works on the machine of the window's source. For My Mac, My Mac (Mac Catalyst), an attached
process, an isolated instance or a Simulator app, that is this Mac, and the sheet lists this Mac's
processes. Otherwise:

- A window on a file cannot attach: *A file has no processes to inject into.*
- A window on a source another Mac shares cannot attach, whether it is that Mac's own runtime or a
  source that Mac passes on, such as a process attached there; for the latter the tooltip says
  *Attaching to a process on an engine shared by another Mac is not supported yet.* Installing the
  helper on the other Mac does not change this: attach in Runtime Viewer on that Mac, and the process
  appears here among the sources it shares. (Some messages call a source an *engine*; see
  [Runtime Sources](Runtime-Sources#one-source-per-window).)
- A window on an iPhone or iPad would attach on that device, which the regular iOS app cannot do.

The tooltip of **Attach Process** always says why it is dimmed.

## After Attaching

- *The library stays in the process.* The app has no command to detach: the source goes away when the
  process quits. The command-line tool's `detach` only takes the process off the source list and
  does not reconnect to it later; the library stays loaded. See
  [Attaching from the Command Line](Command-Line-Interface#attaching-from-the-command-line).
- *Restarting Runtime Viewer reconnects.* If you quit Runtime Viewer while an attached process keeps
  running, the next launch connects to it again, and it is back in the source list.
- *Other Macs see it too.* Attached processes are among the sources Runtime Viewer shares with other
  Macs on your local network; see [Runtime Sources](Runtime-Sources#other-macs-and-devices-on-your-network).
- *The library is installed in `/Library/Frameworks`.* Runtime Viewer copies it there through the
  helper before attaching, and nothing removes it, not even uninstalling the helper.
  [Uninstalling](Installation-and-Updates#uninstalling) says how to remove it.

## Removing the Helper Service

Click **Uninstall** in **Settings › Helper**. Do this before you delete the app; see
[Installation and Updates](Installation-and-Updates#uninstalling).

## Related Pages

- [Runtime Sources](Runtime-Sources) — switching between sources, and Load Frameworks for frameworks
  no process has loaded.
- [Installation and Updates](Installation-and-Updates) — requirements and removing Runtime Viewer.
