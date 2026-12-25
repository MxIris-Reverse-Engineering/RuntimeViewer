# MCP Integration

Runtime Viewer is an MCP (Model Context Protocol) server: an LLM client such as Claude Code or Codex can
ask it, while it runs, for the windows you have open, the types in an image, a type's interface, member
addresses, callers and type references, an image's functions, and a function's annotated disassembly. This page covers turning the server on, adding it to a
client, and the tools it offers.

## Turning the Server On

The server runs inside the app and starts when Runtime Viewer launches.
**Settings › MCP › Enable MCP Server** turns it on and off; it is on by default. The server listens on the loopback
address, `127.0.0.1`, so only clients on this Mac can reach it, and it refuses every request a web page
sends.

The client works with the windows you have open: with Runtime Viewer not running, or with no window
open, it has nothing to inspect.

### The Port

Under **Port Configuration**:

- *By default the system assigns a free port* each time the server starts, so the port changes from
  one launch to the next. Runtime Viewer writes the current one to
  `~/Library/Application Support/RuntimeViewer/mcp-http-port`.
- *To keep one port*, turn on **Use Fixed Port** and set **Port** (9277 by default). A client configured
  once then keeps working after Runtime Viewer restarts.

When you change these settings or turn the server off and on, the server starts again on the new port
within a moment. If the port is taken — by another app, or another copy of Runtime Viewer — the server
does not start, and the **MCP Status** popover in the toolbar says **MCP Server Stopped**.

## Adding the Server to a Client

The **MCP Status** button in the toolbar opens a popover with the server's state and port. Under
**Copy Install Command**, click the button for your client to copy what adds the server to it:

- **Claude Code** copies a command to run in Terminal:

  ```bash
  claude mcp add RuntimeViewer --transport http http://127.0.0.1:9277/mcp
  ```

- **Codex** copies:

  ```bash
  codex mcp add RuntimeViewer --url http://127.0.0.1:9277/mcp
  ```

- **JSON** copies the configuration most other clients accept in their MCP settings file:

  ```json
  {
    "mcpServers": {
      "RuntimeViewer": {
        "type": "http",
        "url": "http://127.0.0.1:9277/mcp"
      }
    }
  }
  ```

The copy button beside the port copies just the port. Each copied command and configuration carries the
port the server is using now — 9277 in the examples above. Without a fixed port, add the server again
whenever the port changes.

**Settings › MCP** offers the JSON too: **Copy MCP JSON Configuration** under **Client Configuration**.
It is dimmed while the server is turned off; when the system assigns the port and the server is not
running, the copied JSON has `<port>` where the port goes.

### The Status Popover

| The popover says | The button |
|---|---|
| **MCP Server Running**, with the port | **Stop Server** stops the server until you start it again or relaunch Runtime Viewer. |
| **MCP Server Stopped** | **Start Server** starts it again. |
| **MCP Server Disabled** | **Open Settings…** opens the settings, where **Enable MCP Server** turns it on. |

## The Tools

The server names a window by an identifier that `ListWindows` returns, and every other tool takes one:
a tool works on that window's source — **My Mac**, an attached process, a file, and so on. A client
usually calls `ListWindows` first.

| Tool | What it does |
|---|---|
| `ListWindows` | Lists the open windows: each one's identifier, title, whether it is the key window, and the type it shows. |
| `SelectedType` | The type a window shows, with its interface. |
| `TypeInterface` | A type's interface, by name. |
| `ListTypes` | The types of an image. |
| `SearchTypes` | Types whose name contains some text. |
| `ListImages` | Every image the window's source can see. |
| `SearchImages` | Images whose path contains some text. |
| `MemberAddresses` | The addresses of a type's members. |
| `LoadImage` | Loads an image by path, and optionally lists its types. |
| `IsImageLoaded` | Whether an image is loaded. |
| `LoadObjects` | Lists the types of an image, loading it first if needed. |
| `IsObjectsLoaded` | Whether an image's types have been listed. |
| `Callers` | The code that calls a function or method, or sends a selector, across the indexed images. |
| `Callees` | What a function or method calls, sends and uses, in instruction order. |
| `TypeReferences` | The code that uses an Objective-C class or a Swift struct, enum or class, across the indexed images. |
| `Symbolicate` | What each unslid address is: inside which function, a stub, a pointer slot, a string, or the nearest symbol. |
| `Functions` | An image's functions in address order, with their size and name — or, for a function nothing names, who calls it and where its address is taken. |
| `Disassemble` | One function's annotated disassembly, picked by an address inside it or by its whole name; `compact: true` for the compact layout. |

The last six — `Callers`, `Callees`, `TypeReferences`, `Symbolicate`, `Functions` and `Disassemble` —
are in the official releases only: a copy of Runtime Viewer built from the public sources does not
offer them, and a client sees neither them in the tool list nor any way to call them. See
[Troubleshooting](Troubleshooting#a-build-you-made-yourself-has-no-cross-references).

A tool that takes an image reads that one alone. Named none, `TypeInterface`, `SearchTypes` and
`MemberAddresses` search every image the window's source has indexed, starting with the one its sidebar
is in, and `ListTypes` lists the types of the image the sidebar is in.

The server also offers prompts that walk a client through inspecting a type, exploring a framework, and
comparing two types.

- *Interfaces carry everything*: the server prints them with every comment and address turned on,
  whatever [Generation Options](Reading-Interfaces#generation-options) you set in the app, and applies
  your **Settings › Transformer** rules.
- *Cross references* read the indexed images only, as in the
  [Find navigator](Find-and-Cross-References#cross-references), and are not available for a file.
  `Callers` and `TypeReferences` answer within 30 seconds: a longer scan returns what it found so far,
  marked incomplete, and calling again continues with the images not yet scanned.
- *Functions and disassembly* read one image, which need not be indexed. `Disassemble` returns the
  same text as [`runtime-viewer-cli disassemble`](Command-Line-Interface#functions-and-disassembly):
  Capstone's operands, addresses included, and a comment at the end of
  each line naming what a call or a branch reaches and every other address an instruction uses. Names keep a C function's
  leading underscore and print a Swift name with its module. Listing the
  functions nothing names, or disassembling one, reads the whole image's code first. `Functions`
  lists at most 200 functions unless given a `limit`: when more match, the answer is marked incomplete
  and says how many there are — narrow it with `nameContains` or `unnamedOnly`, or raise `limit`. The
  command line has no such default.
- *Compact disassembly*: `Disassemble` with `compact: true` returns the text
  [`runtime-viewer-cli disassemble --compact`](Command-Line-Interface#functions-and-disassembly)
  prints — the same heading and names in about 30% fewer
  characters. Each line starts with the instruction's offset into the function (`+0x1c`), no column is
  padded, a branch inside the function goes to its offset while a target outside it keeps its address,
  and a message send's comment names the method without repeating the stub's name. Without
  `compact`, or with `false`, the text is the default layout. A source running an older RuntimeViewer
  answers with the default layout.

## Debug Builds

A Debug build of Runtime Viewer, built from source, runs its own server under the name
`RuntimeViewer-Debug` and writes its port to `~/Library/Application Support/RuntimeViewer-Debug/mcp-http-port`,
so it can run beside the released app without either one disturbing the other.

## Related Pages

- [Command Line Interface](Command-Line-Interface) — the same engine from a terminal or a script, and
  the plugin that teaches coding agents to use it.
- [Find and Cross References](Find-and-Cross-References) — callers, callees and type references in the
  app.
- [Installation and Updates](Installation-and-Updates#where-runtime-viewer-keeps-its-data) — where
  Runtime Viewer keeps the port file and its other data.
