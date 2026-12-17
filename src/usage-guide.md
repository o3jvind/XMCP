# XMCP Usage Guide for AI Assistants

This file is automatically loaded as an MCP resource when you connect to XMCP. It describes XMCP's capabilities, known limitations, and how to choose the right approach for each task. You can edit this file to add project-specific notes or customise the guidance.

---

## Prerequisites — before using any XMCP tools

**XMCP cannot start Xojo IDE.** All tools communicate via an IPC socket that Xojo IDE creates when it launches — a Unix domain socket at `/tmp/XojoIDE` on macOS and Linux, a TCP socket on `localhost` on Windows. If the IDE is not running, every tool call will fail with "IPC socket not found" (or, on Windows, a connect timeout naming the paths tried).

**The user must:**

1. Start Xojo IDE manually
2. Open the project they want to work with (File > Open) — XMCP cannot open projects
3. Wait a few seconds after launch before the IPC socket is ready — if tools fail immediately after IDE start, ask the user to wait and retry

**Do not attempt any XMCP tool calls until the user confirms that Xojo IDE is open and the project is loaded.**

---

## Xojo Agentic Mode (Xojo 2026r3 and later)

Xojo 2026r3 added **Agentic Mode** (File > Agentic Mode). It requires a text-format project and is saved in the manifest as `AgenticMode=True`. Check for that line in the `.xojo_project` file at the start of a session — it changes three things.

**1. The IDE reloads edited files on its own.** When Agentic Mode is on, do not call `revert_project` after editing files on disk; the IDE has already picked up the change.

**2. You can run the project without IPC.** Create an empty file named `XojoRunProject.txt` in the project folder. Xojo deletes it within a few seconds and starts a debug run. If the build fails, Xojo writes the compile errors to `XojoCompileErrors.txt` in the same folder, one per line, with item, event and line number, e.g.:

    Window1.CountButton.Pressed, line 2: Type mismatch error.  Expected TextLiteral, but got Integer: ...

Wait until `XojoRunProject.txt` is gone, then allow time for the compiler (Xojo suggests 5–10 seconds, more for a large project) before concluding that there are no errors. A stale `XojoCompileErrors.txt` is removed by the next successful run. Clients without their own file tools need the opt-in `write_file`/`read_file` with the project folder in `--file-root`.

Xojo's own instructions ask the agent to run the project this way before finishing, and the user opted into that by turning Agentic Mode on — so using `XojoRunProject.txt` as a compile check is fine without asking each time. It still launches the app in the debugger: stop it with `stop_project` when you are done. `run_project` and `build_project` keep the rule in "Never act without explicit user request".

**3. Agentic Mode only reports compile errors.** Runtime exceptions and `System.DebugLog` output appear only in the IDE's debugger and Messages panel; Xojo writes them to no file. "No `XojoCompileErrors.txt`" means "it compiled", not "it runs correctly". After a run, use XMCP:

- `get_debug_log` — exception message, number and stack, **if** `App` has the `UnhandledException` handler (see "Crash reporting"). With Project > Break On Exceptions off, the log is written immediately; with it on, only after `debug_control` `resume`.
- `get_system_log` with `<AppName>.debug` — `System.DebugLog` output (macOS only). Exceptions do not appear here.
- `get_current_location` — returns `<ProjectName> (Debugger)` while a debug session is active, whether the app is running or stopped on an exception. It tells you a session exists, not that it has stopped.
- `stop_project` — ends the run (verified: the debug process exits).

**Other rules in Agentic Mode:**

- Xojo creates `AGENTS.md` and `XOJO-CODING.md` in the project folder. Read them; they contain Xojo's own conventions for agents and complement this guide.
- Prefer on-disk edits to `set_code`. Xojo warns that changes made in the IDE while an agent works may be overwritten, and the IDE's reload and its in-memory editor can overwrite each other.
- Do not edit the `.xojo_project` file while a debug run is in progress. Stop the run first.
- The rest of XMCP (IDE scripting, `build_project`, debugger control, documentation) still uses the IPC socket and works alongside Agentic Mode.

Observed with Xojo 2026r3 on macOS; Windows and Linux are untested.

---

## What XMCP can do

XMCP gives you direct control over the Xojo IDE via 31 tools on macOS and 30 on Windows (34 and 33 with the opt-in file tools enabled). The difference is `get_system_log`, which reads the macOS unified log and is not registered on other platforms:

- **Navigate**: `list_project_items`, `get_current_location`, `select_project_item`
- **Read/write code**: `get_code`, `set_code`, `get_selected_text`, `set_selected_text`
- **Build and run**: `build_project`, `run_project`, `stop_project`
- **Save and analyze**: `save_project`, `analyze_project`
- **Debug sessions**: `debug_control`
- **Create items**: `create_project_item`
- **Inspect and modify**: `get_item_description`, `constant_value`, `get_project_info`, `revert_project`
- **Generate and validate disk edits**: `scaffold_code_block` (generate a correctly formatted `#tag` block), `lint_project_file` (validate a `.xojo_code`/`.xojo_window` file for known structural errors)
- **IDE scripting**: `run_ide_script` (escape hatch for anything not covered)
- **Documentation**: `search_docs`, `lookup_class`, `list_doc_topics`
- **Third-party docsets**: `list_docsets`, `search_docset`, `get_docset_entry` (Dash/Zeal `.docset` bundles registered via `--docset-path`)
- **Debugging**: `get_debug_log`, `get_system_log` (macOS only — reads the unified log; not registered on other platforms)
- **Cost estimation**: `estimate_request_cost` — call this proactively before broad or documentation-heavy tasks to check whether the approach is likely to be expensive, and to get suggestions for cheaper alternatives

### Optional file tools (opt-in)

Three additional tools — `write_file`, `read_file`, and `hash_file` — provide direct filesystem access for MCP clients that lack built-in file tools (e.g. Claude Desktop). They are **disabled by default** and only registered when the server is started with `--enable-file-tools`, bringing the tool count to 34 on macOS, 33 on Windows. If your MCP client already has its own file tools (e.g. Claude Code), leave these off — that's the point of the opt-in flag.

When enabled, access is restricted to an allowlist of directories given via `--file-root` as comma-separated absolute paths (default: `/tmp`; on Windows the user's temporary folder, `%TEMP%`). On Windows, paths need a drive letter (`C:\...`) or must be network paths (`\\server\share\...`), and they are normalised and resolved with the Windows API instead, which follows symlinks and junctions — see the README's "File tool sandbox". On macOS and Linux, paths are lexically canonicalised (`.`/`..` segments resolved, duplicate slashes collapsed, macOS's symlinked `/tmp`, `/var`, `/etc` mapped to their `/private` equivalents), then resolved through `realpath(3)` and re-normalised before comparison, so a symlink inside an allowed root cannot be used to write outside it. Residual risk: the check and the subsequent file open are separate syscalls, so a symlink swapped in between the two would still escape — Xojo exposes no `openat`-style primitive to close that gap. Requests outside the allowed roots fail with an "Access denied" result.

- `write_file` — write UTF-8 text to a file (whole-file replace); parent directory must exist. An optional `expected_hash` parameter (from `hash_file`) refuses the write if the file changed since you last read it, so a concurrent edit by the user or another agent is never silently discarded.
- `read_file` — read UTF-8 text; `offset`/`length` are **character** offsets, so chunked reads never split a multibyte sequence. Returns content verbatim with no added header, so it's always safe to write straight back with `write_file`.
- `hash_file` — MD5 or SHA-256 hex digest, streamed in 1 MB chunks (arbitrarily large files supported)

Typical Claude Desktop configuration — combine with `--docs-path` in the same `args` array if you also want a custom documentation path (see the README's [Claude Desktop setup](../README.md#installation) for the config file's location on macOS/Windows):

```json
"args": ["--enable-file-tools", "--file-root", "/tmp,/Users/you/GitHub"]
```

---

## Trust model — XMCP is a full-trust local bridge

XMCP runs as a local process that drives a real Xojo IDE on the user's machine. It is **not** a sandbox. In particular:

- **`run_ide_script` is an unrestricted escape hatch.** It executes arbitrary Xojo IDE scripting code with the IDE's full authority — read or write any file the IDE can reach, modify project code, build, run, install, or shell out via the IDE's scripting surface.
- **`set_code`, `create_project_item`, `build_project`, `run_project`, `revert_project`, `save_project`, `analyze_project`, `debug_control`** all mutate the user's project, run user-authored code, or discard work. None of them ask the IDE for confirmation.
- **Direct file edits** to `.xojo_code` / `.xojo_window` / `.xojo_project` files happen at the filesystem layer with the user's normal write permissions.

This is appropriate for the intended use case: a single trusted MCP client (Claude Code) on the developer's own workstation acting on their explicit instructions. It is **not** appropriate to expose XMCP to an untrusted client or a multi-tenant context — there is no privilege separation, no per-tool capability check, and no audit trail (the debug log `get_debug_log` reads holds only crash reports from the user's app, not a record of tool calls).

If you (the AI assistant) are about to take a destructive or hard-to-reverse action (build, run, revert, overwriting code, mass file edits), confirm with the user first, even when a tool will technically succeed without asking. The trust the user extends to XMCP is the trust they extend to you.

---

## Starting work on a new project — recommended first steps

When you connect to a new Xojo project via XMCP:

1. Call `get_project_info` to confirm the IDE is connected and get the project directory path
2. Check whether the `.xojo_project` file contains `AgenticMode=True`. If it does, follow "Xojo Agentic Mode" above: no `revert_project` after disk edits, and read the `AGENTS.md`/`XOJO-CODING.md` Xojo placed in the project folder.
3. Check whether `App` already has an `UnhandledException` handler (see below)
4. **If not, proactively offer to add it** — it is the only way to see exception details, from debug runs and built apps alike

---

## Crash reporting — add UnhandledException to App

Runtime exceptions are invisible to XMCP unless you add an `UnhandledException` handler — in built apps and debug runs alike. Exceptions never reach the system log, so `get_system_log` will not show them.

Add this to `App.xojo_code` (before the `#tag ViewBehavior` section):

```xojo
#tag Event
    Function UnhandledException(error As RuntimeException) As Boolean
      Var msg As String = "Error: " + error.Message + EndOfLine
      msg = msg + "Error Number: " + Str(error.ErrorNumber) + EndOfLine
      If error.Stack <> Nil Then
        msg = msg + "Stack:" + EndOfLine
        For Each frame As String In error.Stack
          msg = msg + "  " + frame + EndOfLine
        Next
      End If

      // Must match the path get_debug_log reads
      Var f As FolderItem
      #If TargetWindows Then
        f = SpecialFolder.Temporary.Child("xmcp_debug.log")
      #Else
        f = New FolderItem("/tmp/xmcp_debug.log", FolderItem.PathModes.Native)
      #EndIf
      Var stream As TextOutputStream = TextOutputStream.Open(f)
      stream.Write(msg)
      stream.Close

      // True keeps a debug run going instead of showing Xojo's modal
      // "must shut down" dialog; a built app still quits as usual
      Return DebugBuild
    End Function
#tag EndEvent
```

Use this signature, a `Function` returning `Boolean`. A `Sub` also compiles and writes the log, but behaves like `Return False`: the app then shows Xojo's modal "The application must shut down" dialog, which you cannot dismiss — the run hangs until `stop_project` or until the user clicks OK.

After adding, ask the user for permission to call `revert_project` to reload the project — unless Agentic Mode is on, in which case the IDE has already reloaded it.

Once in place, use `get_debug_log` after a crash — in a built app, or in a debug run (see below) — to retrieve the full exception message and stack trace. Without this handler, `get_debug_log` will always return empty — there is nothing to log.

**`UnhandledException` also fires in debug runs** (observed with Xojo 2026r3 on macOS). What happens first depends on the IDE's Project > Break On Exceptions setting:

- **Break On Exceptions off (recommended for agent work):** the debugger does not stop; the handler runs at once and `get_debug_log` returns the full message and stack. Ask the user to switch it off when you want to see exceptions from debug runs yourself. It is an IDE-wide setting, not stored in the project — it applies to every project the user opens, so mention that they may want to switch it back on afterwards. On macOS, a client with a shell can check it without asking: `defaults read com.xojo.xojo "Break On All Exceptions"` returns `1` (on) or `0` (off) and updates as soon as the menu item is toggled.
- **Break On Exceptions on (the default):** the debugger stops on the exception first and shows it in the IDE. Call `debug_control` with `resume`; the handler then runs and writes the log. `get_current_location` cannot tell you whether the run is stopped — it reports `(Debugger)` for the whole session — so ask the user, or resume and then check `get_debug_log`.

**The log file is not cleared automatically.** It may contain data from a previous crash rather than the current one. Always call `get_debug_log` with `clear: true` after reading, so the next crash produces a fresh log.

---

## How to edit code

**Always edit source files directly on disk** — for both `.xojo_code` and `.xojo_window` files. This is the primary editing path, not a fallback.

The recommended workflow, when adding a new `#tag` block (a method, property, constant, event, or event handler):
1. Call `scaffold_code_block` to generate the correctly formatted block instead of hand-writing `#tag` syntax from memory — it produces the right `Flags`/keyword pairing and `.xojo_window` escaping automatically.
2. Insert the generated block into the file on disk (using your client's own `Edit`/`Write` tools).
3. Call `lint_project_file` on the file as a safety net — it catches the four known failure modes (wrong block ordering, `Flags`/keyword mismatches, unclosed `#tag` pairs, `.xojo_window` escape errors), including ones introduced by freehand edits `scaffold_code_block` wasn't used for.
4. Call `revert_project` to reload the file in the IDE — skip this step when Agentic Mode is on (see above).

For edits that only touch code *inside* an existing method body (no new `#tag` blocks), steps 1 and 3 are optional — `scaffold_code_block` has nothing to generate, but running `lint_project_file` afterward is still cheap insurance if you're at all unsure the edit preserved the surrounding tag structure. The minimal workflow is still available:
1. Edit the file on disk (using your client's own `Edit`/`Write` tools)
2. Call `revert_project` to reload it in the IDE — skip this step when Agentic Mode is on (see above).

**Do not route edits through `run_ide_script` + `DoShellCommand` + Python/sed.** That path exists as a last resort; it adds fragile quoting, whitespace-sensitivity, and encoding failure modes that the direct approach avoids entirely. If you find yourself writing a shell script to modify a Xojo source file, stop and use your file editing tools instead.

**Do not use `set_code` to write code** — it replaces a whole method body in the IDE's memory without saving it, cannot tell overloaded methods apart, and cannot change a method's signature or add new members. Editing on disk does all of that.

The only exception is when the user explicitly asks you to read or edit code they have selected in the IDE. In that case, `get_code` and `set_code` without a location parameter work reliably for reading the current selection or replacing it. After writing with `set_code`, always remind the user to save the project (Cmd+S) — `set_code` writes to the IDE editor but does not save to disk.

---

## Direct file editing — how to do it

Reference examples of all common file structures are in the `examples/` folder next to this file. Use them as templates when creating or editing `.xojo_code` and `.xojo_window` files. If you are editing one of these example files itself (not just copying from it), open `examples/Examples.xojo_project` in Xojo IDE and run Analyze/Build on it afterward — the examples are a real, buildable Desktop project, so a mistake there is caught by the compiler instead of silently being copied into every future session's code.

| File type | Used for | Example |
| --- | --- | --- |
| `<Name>.xojo_code` | Class, module, interface, app-level code | `MyClass.xojo_code`, `App.xojo_code` |
| `<Name>.xojo_window` | Window UI layout, controls, window events, control events | `MainWindow.xojo_window` |
| `<Name>.xojo_menu` | Menu bar definition (separate file, not embedded in window) | `MainMenuBar.xojo_menu` |
| `<Name>.xojo_project` | Project manifest — lists all files and build settings | edit sparingly |

1. **Find the project directory**
   Call `get_project_info` — it returns a `Project Directory:` line with the full path.

2. **Find the right file**
   - Classes, modules, interfaces, app-level code → `<ClassName>.xojo_code`
   - Window UI, controls, and event handlers → `<WindowName>.xojo_window`
   - Menu bars → `<MenuBarName>.xojo_menu`
   - Project manifest → `<ProjectName>.xojo_project`

3. **Edit the file**
   `.xojo_code` and `.xojo_window` are plain text with `#tag` markers. Follow the existing structure exactly — Xojo is sensitive to block ordering (see below).

   Window-level event handlers go in `#tag WindowCode`:

   ```xojo
   #tag WindowCode
       #tag Event
           Sub Opening()
             ' your code here
           End Sub
       #tag EndEvent
   #tag EndWindowCode
   ```

   Control event handlers (e.g. a `DesktopButton`'s `Pressed` event) go in a `#tag Events ControlName` block *after* `#tag EndWindowCode`:

   ```xojo
   #tag Events Button1
       #tag Event
           Sub Pressed()
             MessageBox("Hi")
           End Sub
       #tag EndEvent
   #tag EndEvents
   ```

   Menu item handlers go in `#tag WindowCode` as `#tag MenuHandler` blocks:

   ```xojo
   #tag MenuHandler
       Function FileOpen() As Boolean Handles FileOpen.Action
         ' handle File > Open
         Return True
       End Function
   #tag EndMenuHandler
   ```

4. **Reload in the IDE**
   **If Agentic Mode is on, skip this step** — the IDE reloads changed files automatically. Otherwise ask the user for permission first, then call `revert_project`. The reload is destructive to any unsaved IDE-side edits — saving them first would overwrite the disk changes we just made, so the tool deliberately does not save.

---

## Xojo file structure rules

### Block ordering in `.xojo_code` files

Blocks **must** appear in this order or Xojo will reject or silently corrupt the file:

**Class file:**
1. `#tag Event` definitions (custom events the class can raise)
2. `#tag Method` blocks (Constructor first by convention, then others)
3. `#tag Property` blocks
4. `#tag Constant` blocks
5. `#tag ViewBehavior` — **always last, never add anything after it**

**Module file** (same as class but no `#tag Event`):
1. `#tag Method` blocks
2. `#tag Constant` blocks
3. `#tag Property` blocks
4. `#tag ViewBehavior` — **always last**

**`#tag Note` blocks are exempt from this ordering** — confirmed by direct testing in the Xojo IDE, `#tag Note` compiles successfully anywhere after the opening `#tag Method`/`#tag Class`/`#tag Module` line (e.g. `OptionParser.xojo_code` in this codebase places `Note` blocks between `Method` and `Property`). Only avoid placing a `Note` after `#tag ViewBehavior`, which must still always be last.

**Window file:**
1. `#tag DesktopWindow` … `#tag EndDesktopWindow` (control layout block)
2. `#tag WindowCode` … `#tag EndWindowCode` (window events, menu handlers, methods, properties)
3. `#tag Events ControlName` … `#tag EndEvents` blocks (one per control that has events)
4. `#tag ViewBehavior` — **always last**

### Access modifier flags

Every `#tag Method` and `#tag Property` line carries a `Flags = &hXX` value. The flag **and** the keyword in the declaration line must match — both are required.

| Flag | Modifier | Applies to |
| --- | --- | --- |
| `&h0` | Public | Methods, Properties |
| `&h1` | Protected | Methods, Properties |
| `&h21` | Private | Methods, Properties |

The keyword goes on the declaration line inside the block:

```xojo
#tag Method, Flags = &h1
    Protected Function Helper() As String
      Return "x"
    End Function
#tag EndMethod

#tag Property, Flags = &h21
    Private mName As String
#tag EndProperty
```

**Constants use a different format** — all metadata is on the `#tag Constant` line itself, nothing inside the block:

```xojo
#tag Constant, Name = kMaxItems, Type = Integer, Dynamic = False, Default = "100", Scope = Public
#tag EndConstant

#tag Constant, Name = kSecret, Type = String, Dynamic = False, Default = "", Scope = Private
#tag EndConstant
```

Valid `Scope` values for constants: `Public`, `Protected`, `Private`. Valid `Type` values: `String`, `Integer`, `Double`, `Boolean`, `Color`.

### Shared (class-level) methods

Add the `Shared` keyword before `Function` or `Sub`. The flag value is identical to instance methods:

```xojo
#tag Method, Flags = &h0
    Shared Function Create(name As String) As MyClass
      Return New MyClass(name)
    End Function
#tag EndMethod
```

Called as `MyClass.Create("foo")` — no instance needed.

### Custom event definitions

A `#tag Hook` block inside a **class body** *defines* a new event the class can fire — confirmed by direct IDE testing (2026-09-06, `examples/MyClass.xojo_code`). It contains only the signature — no body:

```xojo
#tag Hook, Flags = &h0
    Event CountChanged(newCount As Integer)
#tag EndHook
```

**`#tag Event` (no `Hook`) is used only for overriding an event the class already inherits** — e.g. a `DesktopButton` subclass overriding its inherited `Pressed` event (see `examples/MyButton.xojo_code`). Writing a hand-authored `#tag Event, Description = "..."` block to *define* a brand-new custom event (rather than override an inherited one) does not match what the IDE itself generates — use `#tag Hook` for that case instead.

Raise a custom event from within the class with `RaiseEvent CountChanged(mCount)`. Consumers implement the handler via `AddEventImplementation` in the IDE, or by editing the `.xojo_window` file directly.

### Non-singleton windows (`ImplicitInstance = False`)

Windows that can be opened multiple times (editor dialogs, detail panels) use `ImplicitInstance = False` in the control block. They must be instantiated explicitly:

```xojo
Var w As New DetailWindow
w.LoadItem("Title", "Body text")
w.Show        ' non-blocking — caller continues
' -- or --
w.ShowModal   ' blocks until window closes
```

The `DetailWindow.xojo_window` example in `examples/` demonstrates this pattern including a `LoadItem()` method, `LayoutControls()`, and `Default`/`Cancel` button flags.

### Note blocks

`#tag Note` blocks are plain-text documentation embedded in the file. They appear before `#tag ViewBehavior`:

```xojo
#tag Note, Name = DesignNotes
    Explain design decisions, invariants, or usage here.
    Free-form text — no special markup needed.
#tag EndNote
```

### String constants in `.xojo_code` and `.xojo_window` files

**Both** file types use the same escaping for `,` / `=` / `'` / non-ASCII characters in a Constant's `Default` value — confirmed empirically (2026-09-05) by round-tripping test values through `constant_value` on a real `.xojo_code` file and reading the resulting bytes on disk. The two file types differ only in how they escape the double quote character.

| Character | `.xojo_code` and `.xojo_window` encoding |
| --- | --- |
| `'` (single quote) | `\'` |
| `=` | `\x3D` |
| `,` (comma) | `\x2C` |
| newline | `\n` |
| Non-ASCII (e.g. `°`) | UTF-8 bytes e.g. `\xC2\xB0` — **not** `\uXXXX` |

**Double quote (`"`) — the two file types differ:**

- **`.xojo_window`**: every `"` in the value is escaped as `\"`.
- **`.xojo_code`**: every `"` in the value is escaped as `\"`, **except the very last `"` character on the line**, which is left raw (`"`) because it is what the parser uses to find the end of the `Default = "..."` field. This holds regardless of where that quote falls in the text — even a value that is a single `"` character encodes as `Default = \"\""` (the first `\"` opens the field, the second bare `"` closes it). A value with quotes only in the middle, e.g. `a"b`, encodes as `Default = \"a\"b"` — the middle quote is escaped, the trailing one is not.

Note: this differs from the isolated, in-method string literal escaping in `.xojo_code` (`""` for an embedded quote inside ordinary code, e.g. `"He said ""hi"""`) — that ordinary-code rule is unrelated to and does not apply to a `#tag Constant` line's `Default` field.

**Fully plain values are written with NO escaping at all, including the opening quote itself** — the IDE only escapes the opening quote when something later in the value requires escaping. `Default = "MyApp"` (a value with no special characters) is written exactly like that, with a raw opening quote and no backslash anywhere on the line. Confirmed directly in the Xojo IDE: this compiles and builds with **no error whatsoever**, but Xojo silently drops the value's first character when the constant is read back — `Default = "MyApp"` round-trips as `"yApp"`, not `"MyApp"`. This is a real, silent data-corruption bug distinct from the truncation bugs below, and it cannot be told apart from a legitimately unescaped plain value just by reading the file — the only fix is to re-enter the value through the IDE's own constant editor (which will then escape it correctly, or leave it alone if it's genuinely safe).

**Never write HTML, JavaScript, or any string containing commas, quotes, or single quotes directly into a constant `Default` value in a `.xojo_code` or `.xojo_window` file on disk.** Missed characters silently truncate the value with no error — this is a project-file-level `#tag Constant` parsing limitation, not limited to `.xojo_window` as earlier assumed.

Use one of these approaches instead:

1. **Paste via the IDE** — enter the raw value in the constant's Default Value field in the Xojo IDE, let the IDE escape it, then save (Cmd+S).
2. **Build at runtime** — assemble the string in a Xojo method using string concatenation. This avoids escaping entirely and is more readable.

### Format Rules (machine-readable — do not restructure this block)

The rules above (block ordering, Flags/keyword mapping, `.xojo_window` escaping) are also encoded here as JSON. `scaffold_code_block` and `lint_project_file` both parse this exact block at runtime — it is their single source of truth, kept next to the prose explanation so a person only edits one place. If Xojo's own format ever changes, or a new edge case is found in practice (like the ones logged in XDOX's project notes — e.g. a literal comma also truncating `.xojo_code` constant defaults, not just `.xojo_window` ones), update the JSON here; both tools pick it up on their next call, no rebuild required.

Keep the fenced block valid JSON. Do not remove keys the tools rely on without updating both tools to match.

```json
{
  "flags": {
    "&h0": {"keyword": "", "visibility": "public"},
    "&h1": {"keyword": "Protected", "visibility": "protected"},
    "&h21": {"keyword": "Private", "visibility": "private"}
  },
  "block_order": {
    "xojo_code_class": ["Event", "Method", "Property", "Constant", "ViewBehavior"],
    "xojo_code_module": ["Method", "Constant", "Property", "ViewBehavior"],
    "xojo_window": ["DesktopWindow", "WindowCode", "Events", "ViewBehavior"]
  },
  "constant_escape": {
    "'": "\\'",
    "=": "\\x3D",
    ",": "\\x2C",
    "\n": "\\n",
    "\r": ""
  },
  "constant_quote_rule": {
    "xojo_window": "all quotes escaped as \\\"",
    "xojo_code": "all quotes escaped as \\\" except the last quote character on the line, which stays raw \""
  },
  "constant_types": ["String", "Integer", "Double", "Boolean", "Color"]
}
```

---

## IDE tool limitations to be aware of

### The IDE answers once per `Print` - and not at all without one

Measured against the IDE socket directly on macOS and Windows, both Xojo 2026r2.1:

| Script | Reply |
|---|---|
| `Print "one"` | one reply |
| `Print "one"` then `Print "two"` | **two replies** - XMCP merges them and reports the most significant part |
| no `Print` | **no reply at all** |
| `Print ""` | one reply, an empty object |
| `Print "   "` (only spaces) | the same empty reply - the IDE collapses it; `Print "[   ]"` keeps its spaces |

So **print once**, at the point whose value you want back. Printing twice does not
concatenate: XMCP merges the replies and reports the most significant part - an error
outranks printed output, which outranks a warnings-only reply. With two plain `Print`s
you therefore see the first, but if a later part carries an error that is what you get
back, so a second `Print` is not a reliable way to return a second value.

A script with no `Print` would never be answered, so XMCP appends one to every request
before sending and reports "The script ran but produced no value." You do not need to
add a trailing `Print` yourself. Some commands genuinely have no value to give -
`PropertyValue` returns nothing for an item it does not support - and that is not a
failure: verify the effect in a separate call.

Structured tools that go through the same IDE communication (`list_project_items`,
`constant_value`) normalise an empty reply internally, so an empty-looking result from
them means the value genuinely is empty. (`debug_control` is the exception: it turns an
empty reply into a success message - see below.) Because the IDE
collapses a `Print` of only spaces, `constant_value` cannot return a constant whose
value is nothing but whitespace - it reads as empty.

Compiler warnings are reported by `run_ide_script` together with the output, because
the script is yours. Other tools keep warnings about the scripts XMCP generates for
them out of the result, since that result is data (selected text, a constant's value)
and a diagnostic appended to it would corrupt it; they mention a warning only when the
script printed nothing. `debug_control` and `stop_project` report success even when no
debug session is running - confirm the state another way.

A runtime error in a script comes back without detail: the Xojo IDE gives no message and
no line number, so XMCP can only say that the script stopped with a runtime error. To find
where, split the script, or `Print` intermediate values before the line you suspect.

### Every IDE tool has a time limit, and running past it is not a failure

Each tool waits a limited time for the IDE: 10 seconds for `run_ide_script` and most tools,
five minutes for `analyze_project`, 30 minutes for `build_project` and `run_project`. All
four of those take a `timeout` argument in milliseconds to change it (a zero or negative
value means "use the default").

When a request runs past its limit, the IDE is not stopped - it carries on and finishes
the work - but XMCP stops waiting for the answer and keeps the connection open until it
arrives (it is *parked*). So a timeout does not mean the build failed, and it does mean the
next rule below applies. If you know a build or analysis will be long, pass a larger
`timeout` up front instead of letting it run over.

### While the IDE is still answering a request, do not quit or restart the client

When a request takes longer than its time limit - a long build, or a dialog waiting for a
click - XMCP keeps its connection to the IDE open until the answer arrives, and turns
down new requests meanwhile, naming the one that is still waiting. Both messages say not
to quit or restart Claude Code (or whichever MCP client is in use) until the IDE has
answered. Take that literally: quitting stops XMCP, which closes the connection, and on
macOS and Linux the Xojo IDE crashes when it then answers. Tell the user to let the build
finish or click the dialog, and wait for the refusals to stop. Do not kill XMCP processes
to "unstick" it - that closes the connection in the same way.

### Never use `DoCommand "Insert..."` to add controls to windows

Using `DoCommand "Insert..."` commands (e.g. `DoCommand "InsertDesktopButton"`) to add UI controls to a window **disconnects the Xojo IDE's IPC socket**, making all subsequent XMCP tool calls fail until the IDE is restarted.

Always add controls by editing the `.xojo_window` file directly on disk instead. Use `examples/Window1.xojo_window` as a reference for the correct control block format and event handler structure.

**`create_project_item` is not affected by this and is safe to use.** The disconnect bug is specific to inserting a control instance onto an already-open window design canvas (`DoCommand "InsertDesktopButton"` and similar `Insert...` commands), not to creating new top-level project items — `create_project_item`'s `item_type` list (`NewMethod`, `NewNote`, `NewWindow`, `NewContainerControl`, etc.) doesn't include any `Insert...` commands, so it can't trigger this bug. New items land only in the IDE's in-memory project state until `save_project` is called, same as `set_code`.

### Navigating to methods, properties and events

`select_project_item`, and the `location` parameter of `get_code`, `set_code`, `get_item_description` and `create_project_item`, reach items and their members: `Module1.AddNumbers`, `MyClass.MyProperty`, `Window1.Opening` (a window event) and `Window1.Button1.Pressed` (a control event). The IDE script function `SelectProjectItem` only reaches Navigator items and returns False for members, so XMCP then assigns `Location`, which does reach them. In your own `run_ide_script` scripts, use `Location = "Module1.AddNumbers"` the same way.

Two things to know:
- **Overloaded methods:** the IDE always opens the first overload, and adding a signature to the path does not help. To change one specific overload, edit the `.xojo_code` file on disk.
- **A wrong member name moves to its parent:** `Location = "Module1.Nope"` gives no error and lands on `Module1`. XMCP checks that `Location` matches the requested path and reports `"Could not navigate to: ..."` otherwise, but in your own scripts check `Location` after assigning it.

Editing on disk stays the main way to change code; see "How to edit code".

`list_project_items` also does not list events — only methods, properties, and constants appear as children.

**In practice this is narrower than it sounds.** `list_project_items` wraps the IDE's `SubLocations` scripting function directly, with no XMCP-side filtering. It returns real children for a location that contains sub-*classes* (e.g. a module like `MCPKit` that holds several classes returns those class names correctly), but returns an empty result for a plain module or class whose only children are methods/properties/constants (e.g. a module with just a `Load` method) — with no error to distinguish that from "this location has no members." There is no reliable way to enumerate a module's methods via IDE tools; read the `.xojo_code` file directly instead.

### `get_current_location` only reflects code-level selections, not module/class rows

The underlying IDE scripting function `Location` (and therefore `get_current_location`, plus `list_project_items` / `get_code` called with no `location` argument, which implicitly use it) updates correctly when the user clicks a **code-level item** in the Navigator — a method, property, or event implementation.

It does **not** update when the user clicks a **module or class row itself** in the Navigator — `Location` keeps reporting the last code-level item that was open inside it instead. The IDE scripting API has no concept of "a module is selected," only "the last code item that was open."

**During a debug session**, `Location` returns `<ProjectName> (Debugger)` — while the app runs normally, while it is stopped on an exception, and after `resume`. Once the session ends it returns an ordinary location again. Use it to tell whether a debug session is active, not whether it has stopped. (Observed with Xojo 2026r3 on macOS.)

**How to apply:** Don't rely on `get_current_location` (or the no-argument form of other tools) to infer what the user is currently looking at, unless you already know they're focused on a specific method/property/event rather than browsing at the module/class level. When in doubt, ask the user, or use an explicit `location` argument instead of relying on IDE-side "current" state.

### `get_item_description` — real scope limit: code-level items only

`ItemDescription` in the IDE scripting language only applies to code-level items — methods, properties, constants, events. Setting it on a **module or class itself** (e.g. a bare module or class name) silently does nothing: no error, but the value is never readable afterward and is never written to disk, because Xojo's `.xojo_code` format has no `Description=` slot on the class/module header itself. Setting it on a method/property/constant/event works correctly and persists to disk (as a hex-encoded `Description=` attribute on that item's `#tag` line) once `save_project` is called.

**How to apply:** only use `get_item_description`'s `value` parameter on a method/property/constant/event location, not a bare class or module name — the module case reports `"OK"` without actually doing anything.

**Note:** `save_project` can rewrite more of a `.xojo_code` file than the one property being changed — it may normalize trailing whitespace and add the module's default `ViewBehavior` property block (Name/Index/Super/Left/Top) if that module didn't already have one on disk. This is normal Xojo IDE save behavior, not an XMCP bug, but it means a `save_project` call after an unrelated small edit can produce a larger git diff than expected.

### `constant_value` — always use the fully-qualified name

The IDE scripting assignment `ConstantValue(name) = value` never raises an error, even for a name that doesn't exist at all — it silently no-ops. A bare name (e.g. `kVersion`) never resolves, even with the containing module currently selected in the IDE — only the fully-qualified form (`Module.ConstantName`) works. `constant_value` reads the value back after a write and compares it, returning a proper error (`"Constant '...' was not found or the value did not take effect. Use the fully-qualified form Module.ConstantName."`) if the write didn't actually take effect, instead of a false `"OK"`.

**How to apply:** always pass `Module.ConstantName` (or `App.kSomething`) to `constant_value` — never a bare constant name, even if the module is currently selected in the IDE.

### Documentation tools — use search_docs and lookup_class, not list_doc_topics

- `search_docs` — search guides and tutorials by natural-language query. Use this first for any conceptual or how-to question.
- `lookup_class` — look up a specific class or method in the API reference. Defaults to a summary (description + member table); pass `member` for one member's full entry, or `full=true` for the complete unabridged page (large - avoid unless you need it).
- `list_doc_topics` — returns the full documentation index (143,000+ characters). **Never call this to find information** — it wastes tokens and requires multiple slow read passes. Use `search_docs` instead. Only call `list_doc_topics` if the user explicitly asks for a topic overview.

### Third-party docsets — list_docsets, search_docset, get_docset_entry

These three tools are separate from `search_docs`/`lookup_class`/`list_doc_topics` above: they search **Dash/Zeal `.docset` bundles** the user registered with one or more `--docset-path` flags (e.g. framework, language, or library docs unrelated to Xojo itself), not the Xojo documentation. If none are registered, all three fail with a message telling the user to use `--docset-path`.

- `list_docsets` — lists the registered docsets by name with entry counts. Call this first when a docset search might be relevant, to learn the exact docset names available.
- `search_docset` — searches entry names (class, method, function, guide, etc.) across all registered docsets, or a single one via the optional `docset_name` parameter. Prefer scoping to one docset with `docset_name` once you know which one is relevant — it avoids irrelevant matches from unrelated docsets.
- `get_docset_entry` — reads the full plain-text content of one entry. Requires both `docset_name` and the exact `entry_name` as returned by `search_docset`.

Recommended flow: `list_docsets` → `search_docset` (optionally scoped) → `get_docset_entry` for the full content of a specific match.

### IDE scripting quirks (run_ide_script)

- `SelectProjectItem` returns a Boolean — always capture the return value: `Dim r As Boolean = SelectProjectItem("Window1")`
- `GetProjectItem` does not exist in the IDE scripting language — using it causes a compile error
- Avoid declaring variables as `ProjectItem` — it is a method name in the scripting language, not a type
- **Never leave a script early with `Return`.** XMCP marks the end of every answer with a `Print` it appends as the script's last line; a top-level `Return` compiles and ends the script before that line runs, so the answer is never recognised as complete. The request then parks and every later request is turned down until the two-hour give-up. Use `If ... Else ... End If` so the script always runs to its last line.

### Parallel tool calls are not supported

The Xojo IDE accepts only one IPC connection at a time. Always use sequential tool calls.

### IPC socket timing after navigation

After certain navigation operations, the IDE briefly closes its IPC socket (~2–3 seconds). XMCP retries automatically. If a tool times out immediately after navigation, retry once.

---

## Running and building — rules and workflow

### Never act without explicit user request

- **Never call `build_project` unless the user explicitly asks you to build**
- **Never call `run_project` unless the user explicitly asks you to run** (in Agentic Mode, a compile check via `XojoRunProject.txt` is the one exception — see "Xojo Agentic Mode")
- **Never call `revert_project` without asking the user first** — it discards any unsaved IDE-side edits. (XMCP cannot save them first: that would overwrite the disk changes the reload is meant to ingest.)

Always wait for the user's answer before proceeding. Asking a question and then acting anyway defeats the purpose.

### Recommended workflow when the user asks to build

1. **Offer to run first**: Before building, offer to call `run_project` (or, in Agentic Mode, create `XojoRunProject.txt`) to catch syntax errors. **Note:** Without an `UnhandledException` handler, runtime exceptions are visible only in the IDE debugger. With the handler, read them with `get_debug_log` (after `debug_control` `resume` if the debugger stopped on them).
2. **Run and ask for feedback**: After `run_project` returns, always ask the user whether the app behaves correctly and whether they see errors or exceptions in the IDE — even with the handler, XMCP sees only exceptions, not wrong behaviour.
3. **Only build if run succeeds** — or if the user explicitly wants to build anyway.

### What run_project and build_project can and cannot see

| | `run_project` | `build_project` |
| --- | --- | --- |
| Syntax errors | ✓ Returns error | ✓ Returns error |
| Runtime exceptions (debug mode) | ◐ With `UnhandledException`: via `get_debug_log` (after `resume` if the debugger stopped). Without: invisible | — |
| Runtime exceptions (built app) | — | ✗ Invisible without `UnhandledException` |
| Build output on disk | — | ✓ Verify `.app` exists after build |

**After `run_project` returns "Project launched in debug mode"**: always ask the user if the app is behaving correctly and if they see any exceptions in the IDE debugger.

**Note:** `run_project` catches syntax errors. Runtime exceptions reach XMCP only through the `UnhandledException` handler and `get_debug_log`; without the handler they are visible only to the user, in the Xojo IDE debugger.

### save_project — when and why to call it

`set_code` writes to the IDE's in-memory editor but does **not** save to disk. After writing code with `set_code`, call `save_project` before building or running so that the changes are persisted. (Direct file edits on disk are already saved; `save_project` is only needed after `set_code`.)

### analyze_project — check before building

Use `analyze_project` to catch errors and warnings without triggering a full build. It is faster than `build_project` and useful for a quick sanity check after editing code.

- **`scope="project"`** (default) — analyzes the entire project. Use before a build.
- **`scope="item"`** — analyzes only the currently selected item. Use for a fast check on the item you just edited.
- **`timeout`** — how long to wait, in milliseconds (default 300000, five minutes). Raise it for a large project.

Warnings return as success (they don't block building). Errors return as failure. Each error line is formatted exactly as `build_project` formats it, but the heading reads "Analysis results (N error(s), M warning(s)):" rather than "Build errors (N):", since no build takes place.

**Recommended pre-build workflow:**
1. Edit code (direct file edit or `set_code`)
2. `save_project` (if you used `set_code`)
3. `analyze_project` — fix any errors before proceeding
4. `run_project` or `build_project`

### debug_control — stepping through a debug session

When a debug session is active (started with `run_project`, or with `XojoRunProject.txt` in Agentic Mode) and the app is paused at a breakpoint or exception, use `debug_control` to drive execution:

| Action | Equivalent IDE action |
| --- | --- |
| `step_over` | Step over the current line |
| `step_into` | Step into the method call on the current line |
| `step_out` | Step out of the current method |
| `resume` | Continue running until the next breakpoint or pause |
| `pause` | Pause a running debug session |

**Note:** XMCP cannot read variable values, set breakpoints, or inspect the call stack — those require the Xojo IDE debugger UI. `debug_control` only drives execution flow.

### build_project uses the IDE's Build Settings

`build_project` takes one optional parameter, `timeout` (see below); which platforms it builds for is not a parameter — it builds using whatever target platforms the user has configured in the IDE's Build Settings (`BuildMac`, `BuildWin32`, etc.). On success it returns "Build succeeded."; on failure it returns the list of build errors. The success message does not include a path, so to confirm the build location, check the project's `Builds - <ProjectName>/` directory.

### Debug mode vs. built app — exception visibility

| Scenario | Exceptions visible to XMCP? | Where to look |
| --- | --- | --- |
| Debug run (`run_project` or `XojoRunProject.txt`) with `UnhandledException` | Yes — via `get_debug_log`, after `debug_control` `resume` if Break On Exceptions is on | Same log file as built apps |
| Debug run without `UnhandledException` | No | User sees them in Xojo IDE debugger |
| Built app with `UnhandledException` | Yes — via `get_debug_log` | `/tmp/xmcp_debug.log` on macOS/Linux, `%TEMP%\xmcp_debug.log` on Windows |
| Built app without `UnhandledException` | No | Nowhere — add the handler |

---

## Tips for working effectively with XMCP

- Call `get_project_info` early to understand the project structure and get the directory path
- Use `list_project_items` to explore the project tree before navigating
- Use `run_ide_script` to run arbitrary IDE scripting commands when no dedicated tool exists
- On macOS, use `get_system_log` to retrieve `System.DebugLog` output — works for both debug builds (`AppName.debug`) and built apps (`AppName`). Not available on other platforms — the tool is not registered there.
- If the project has `AgenticMode=True`, use on-disk edits plus `XojoRunProject.txt` for the edit/compile loop, and XMCP for what Agentic Mode does not expose: exception details (`get_debug_log`), `System.DebugLog` (`get_system_log`), stepping, stopping, release builds and documentation.

---

*This file can be edited to add project-specific notes, custom conventions, or additional guidance for your AI assistant.*
