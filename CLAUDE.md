# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

XMCP is an MCP (Model Context Protocol) server written in **Xojo** that gives AI assistants direct control over the Xojo IDE. It communicates via stdin/stdout JSON-RPC (MCP protocol) and forwards IDE commands via a Unix domain socket to the running Xojo IDE process.

## Building

This is a **Xojo native application** — there is no Makefile, npm, or shell-based build system.

- **Project file**: `src/XMCP.xojo_project`
- **Build**: Open the project in Xojo IDE and use Build > Build
- **Output**: `src/Builds - XMCP/macOS ARM 64 bit/XMCP/` — contains the `XMCP` binary, `usage-guide.md`, and `examples/`
- **Alternatively**: Use the `mcp__xmcp__build_project` MCP tool if XMCP itself is running

There are no automated tests and no CI. Validation happens through Xojo IDE's built-in compiler (`analyze_project`), manual integration testing with an MCP client, and XMCP's own `lint_project_file` tool, which checks the `#tag` format of `.xojo_code`/`.xojo_window` files edited on disk.

## Architecture

### Communication Flow

```
MCP Client (stdin/stdout JSON-RPC)
    → MCPKit.ServerApplication  (request routing)
        → Tool.Run()            (each of 34 tools)
            → IDECommunicator   (IPCSocket to Xojo IDE)
                → Xojo IDE      (executes IDE scripts, returns results)
```

### Key Components

**`App.xojo_code`** — Entry point. Registers the tools listed in `ConfiguredTools` in `Configure()` (34 on macOS with `--enable-file-tools`, 31 without; one fewer on Windows, where `get_system_log` is not registered), auto-detects the Xojo documentation path under `~/Library/Application Support/Xojo/Xojo/` on macOS or `%APPDATA%\Xojo\Xojo\` on Windows (`Platform.DocsRootPath`), initializes `IDECommunicator` and optionally `SemanticSearch`. The global `App.IDE` instance is used by all IDE tools; `App.SemanticSearch` is used by `SearchDocs` when available.

**`IDECommunicator.xojo_code`** — Handles all IDE socket communication. Uses IDE Communicator Protocol v2 over an `IPCSocket`: a Unix domain socket (`/tmp/XojoIDE` or `/private/tmp/XojoIDE`) on macOS and Linux, a TCP socket on `localhost` on Windows. `Platform.IPCSocketPaths` supplies the candidate paths for each platform. Messages are NUL-terminated JSON. Sends a `{"protocol": 2}` handshake, then uses tag-based correlation for synchronous request/response. Each tool has its own time limit, changeable with a `timeout` argument where the tool takes one: 10 seconds for `run_ide_script` and the tools that go through `RunScript`, 5 minutes for `analyze_project`, 30 minutes for `build_project` and `run_project`. A request that runs past its limit is not failed and not resent: XMCP keeps the connection open until the IDE answers ("parked") - see Development Notes for why the client must not be quit meanwhile.

**`MCPKit/`** — The MCP protocol framework (8 classes):
- `ServerApplication` — JSON-RPC stdin/stdout loop, tool dispatch, and MCP resources handling (`resources/list` / `resources/read`)
- `Tool` — Base class all tools inherit from; includes `BuildStringVariableScript(varName, value)` helper for safely passing multiline strings into IDE scripts
- `ToolParameter`, `ToolArgument`, `ToolResult` — Parameter/result types
- `OptionParser`, `Option`, `OptionException` — CLI argument parsing

**`Build Automation.xojo_code`** — Xojo build steps that copy `usage-guide.md` and the `examples/` folder next to the binary at build time. Both are also exposed as MCP resources (`file://usage-guide.md` and `file://examples/<filename>`) so compatible clients like Claude Code can fetch them automatically at session start.

**`SemanticSearch.xojo_code`** — RAG search provider with two tiers: `Available()` (semantic — DB + embedding server on `http://localhost:8089`, probed once at startup with a 2 s timeout) and `HasDatabase()` (keyword/BM25 — DB only, via `KeywordSearch`). Also serves `SearchNotesKeyword` for the `search_notes` tool and validates `metadata.embedding_dim` (≠768 disables the semantic tier). DB discovery order (in `App.Configure`): `--db-path` → `~/Library/Application Support/dk.o3jvind.xdox/xdox.db` (the XDOX app's canonical DB — the hardcoded bundle id is deliberate) → legacy `DocsPath/xojo_rag.db`. `App.SemanticSearch` is `Nil` only when no DB exists at all. Uses async `URLConnection` + `DoEvents` loop, `SQLiteDatabase`, and cosine similarity over float32 blobs.

**`Tools/`** — 34 tool implementations, each inheriting `MCPKit.Tool` and implementing `Run(args() As MCPKit.ToolArgument) As MCPKit.ToolResult`:
- **19 IDE tools**: list/navigate/read/write project items, build, run, stop, save, analyze, debug control, create items, run IDE scripts, get project info, revert, get/set item description, get/set constant value, get/set selected text
- **4 documentation tools**: search docs (guides/tutorials), lookup class (API reference), list topics (operate on cached `llms-full.txt` / `llms.txt`), search notes (`SearchNotes`, via `SemanticSearch`)
- **3 docset tools**: `ListDocsets`, `SearchDocset`, `GetDocsetEntry` (Dash/Zeal `.docset` bundles registered with `--docset-path`)
- **2 debug tools**: `GetDebugLog` (reads `/tmp/xmcp_debug.log` on macOS/Linux, `%TEMP%\xmcp_debug.log` on Windows — `Platform.DebugLogFile`), `GetSystemLog` (reads macOS unified log via `Shell`; macOS only, not registered elsewhere)
- **3 opt-in file tools**: `ReadFile`, `WriteFile`, `HashFile` — registered only with `--enable-file-tools`, sandboxed to `--file-root` directories by `FileGuard`
- **1 cost tool**: `EstimateRequestCost` (static heuristics, no IDE call)
- **2 disk-file generation/validation tools** (no IDE call, work even when the IDE is closed): `ScaffoldCodeBlock` generates a correctly formatted `#tag` block (Method/Property/Constant/Event/Shared method/control event/window event) for the caller to insert directly; `LintProjectFile` validates a `.xojo_code`/`.xojo_window` file on disk for the four known failure modes (block ordering, Flags/keyword mismatches, unclosed/mismatched `#tag` pairs, Constant `Default` escaping). Both read their format rules from a machine-readable JSON block embedded in `usage-guide.md` via `FormatRules.Load()` (shared module, `src/FormatRules.xojo_code`) — editing that JSON changes both tools' behavior with no rebuild, only a `usage-guide.md` file copy next to the running binary.

### Semantic search

`SearchDocs` degrades through three tiers: semantic (DB + embedding server — XDOX runs one on port 8089 while it is open), keyword BM25 (DB only), plain `llms-full.txt` scan (no DB). The RAG database is built and maintained by the XDOX app (XMCP-RAG-Indexer is deprecated for end users).

If either is absent, `search_docs` falls back to keyword search transparently. The AI sees the same tool name and output format either way.

The RAG database now lives at XDOX's canonical path (`~/Library/Application Support/dk.o3jvind.xdox/xdox.db`), built and kept up to date by the XDOX app — see the DB discovery order above. Placing a legacy `xojo_rag.db` next to `llms-full.txt` (i.e. in `DocsPath`) still works as a fallback for setups predating XDOX, but is no longer the recommended or primary location.

**SemanticSearch pipeline (current implementation):**

1. **Embed query** — HTTP POST to `mEmbeddingUrl`; returns float32 MemoryBlock.
2. **Vector search** — SELECT all rows from `embeddings JOIN chunks`; compute cosine similarity for each.
3. **FTS5 hybrid** — SELECT top 200 from `chunks_fts MATCH ?`; normalise BM25 scores to [0,1]; combine: `final = 0.7×cosine + 0.3×fts`. Falls back to vector-only if `chunks_fts` is absent (old DB).
4. **Partial selection sort** — find top `maxResults×2` candidates by combined score.
5. **Deduplication** — skip chunks from the same `source` whose score is within 0.04 of the previous chunk from that source (avoids returning near-identical sections).
6. **Neighbour expansion** — for chunks with cosine score ≥ 0.72, fetch `prev_id` and `next_id` from the DB and include them (context window expansion).
7. **Logical sort** — group results by `source`, ordered by best score; sort chunks within each source group by `chunk_index` ascending.
8. **Cache** — result string stored in `mCache` (Dictionary, max 50 entries, full clear on overflow).

**Performance:**
- `mDB` is a persistent `SQLiteDatabase` held open for the process lifetime (no reconnect per query).
- WAL mode (`PRAGMA journal_mode=WAL`), 256 MB mmap (`PRAGMA mmap_size`), 64 MB page cache (`PRAGMA cache_size=-65536`) applied at startup.
- Cache (`mCache`) prevents redundant vector scoring for repeated queries within a session.

### Tool Implementation Pattern

Every tool follows this structure:

```xojo
Function Run(args() As MCPKit.ToolArgument) As MCPKit.ToolResult
  ' 1. Extract parameters from args
  Var myParam As String = ""
  For Each arg In args
    If arg.Name = "my_param" Then myParam = arg.Value.StringValue
  Next

  ' 2. Build an IDE script string
  Var script As String = "Print SomeIDEFunction()"

  ' 3. Send to IDE and handle response
  Var response As JSONItem = App.IDE.SendAndReceive(script)
  If response = Nil Then
    Return MCPKit.ToolResult.Failure(App.IDE.LastErrorMessage)
  End If

  Return MCPKit.ToolResult.Success(response.Value("response").StringValue)
End Function
```

Documentation tools skip step 3 and operate on the in-memory doc cache instead.

### IDE Script Communication

`IDECommunicator.SendAndReceive(script As String) As JSONItem` sends:
```json
{"tag": "xmcp_3f9a1c2e_1", "script": "Print Location"}
```
And receives:
```json
{"tag": "xmcp_3f9a1c2e_1", "response": "App.Constructor"}
```

The IDE script language is the Xojo IDE Scripting language (not Xojo itself). Scripts use `Print` to return values. Use `RunIDEScript` tool or `mcp__xmcp__run_ide_script` to experiment with scripts interactively.

**One reply per `Print`, and none without one.** Measured against the IDE socket directly (macOS 15.7.5 and Windows 11, both Xojo 2026r2.1): `Print "one"` answers with one frame; `Print "one"` followed by `Print "two"` answers with **two** frames under the same tag; a script with **no `Print` never answers at all**; and `Print ""` answers with an empty object, so an empty object means "printed an empty string", not "printed nothing". Code that returned on the first matching frame therefore looked as though the IDE returned only the first `Print` and discarded the rest - it did not, the reader stopped early. `IDECommunicator` now reads until the answer is complete and merges the frames (`MergeReply` picks one part as `response` for the tools and keeps every printed string, in arrival order, under `xmcp_outputs`, which `run_ide_script` returns one per line), and `SendAndReceive` appends a `Print` to every request - in the transport rather than in each tool - so a silent script cannot time out and park its socket. That `Print` outputs a marker unique to the request (`xmcp-end:<tag>`), which is never passed on; once it arrives XMCP waits only 50 ms more, for the compiler warning the IDE sends just after the last `Print` (measured under 1 ms on both platforms). The IDE sends each `Print` the moment it runs, so the parts of one answer can be minutes apart and a pause never means the answer is finished: without the marker, only a compile or runtime error (`StopsScript`) completes an answer (then 250 ms) - or, for a script that gets no marker because it ends in a line continuation, its first part that is not warnings alone - and otherwise the request parks at its time limit. `PendingRequest.ReplyComplete` releases a parked request by the same rule. The marker `Print` is skipped only when the script genuinely ends in a line continuation (`EndsWithLineContinuation`: a trailing comment is stripped first, and an underscore that ends a name such as `foo_` does not count). A `Print` of only whitespace is collapsed by the IDE into the same empty reply as `Print ""` - `Print "[   ]"` keeps its spaces. No code outside the one classifier (`ReplyKind`/`ReplyDiagnostics`/`ReplyWarnings`) decides whether a reply is an error - `revert_project`'s helpers only check that a reply is a string; tools other than `run_ide_script` keep warnings about XMCP's own generated scripts out of the data they return.

`DoCommand "RunApp"` and `DoCommand "BuildApp"` are special: they return a `buildError` JSON object directly as the response value (not via `Print`) on failure, or `{}` on success. Both `run_project` and `build_project` call the no-argument `DoCommand` form followed by `Print ""`, then parse the response value. `DoCommand "BuildApp"` uses the IDE's configured Build Settings (`BuildMac`, `BuildWin32`, etc.).

The `BuildApp(buildType, reveal)` function form exists for IDE scripts that need to build a specific target (returns the build path as a string). Valid `buildType` values: 3=Win32, 4=Linux32, 9=macOS Universal, 16=macOS, 17=Linux64, 18=LinuxARM32, 19=Win64, 24=macOSARM, 25=WinARM64, 26=LinuxARM64. Invalid values (e.g. 0) produce no build and return an empty string.

**Do not** use `DoCommand "BuildApp 24 True"` — `DoCommand "BuildApp"` is the no-argument form and silently ignores trailing tokens.

## Development Notes

- **macOS and Windows** — both are supported and tested with Xojo 2026r2.1; Linux is untested. Platform differences (IPC socket paths, documentation path, `get_system_log`) live in `Platform.xojo_code`; see the README for details.
- **Xojo IDE must be open** with a project loaded for IDE tools to work.
- To test changes, rebuild with Xojo IDE, then restart the MCP client session. **A full restart is required, not just a client-side reconnect** — a stale XMCP process keeps running and serving old tool logic even after the MCP client reconnects; kill the process (`pgrep -fl XMCP`, `kill <PID>`) before the client starts a fresh one. **Never quit or restart the client while a request to the IDE is still waiting for an answer** ("parked": it ran past its time limit, and XMCP is holding the connection open until the IDE replies). Quitting stops XMCP, that closes the connection, and on macOS/Linux the Xojo IDE crashes when it then replies. The messages XMCP returns while a request is waiting say this. XMCP cannot guard against it yet: Claude Code stops it with a signal, and XMCP also never notices when a client simply closes the connection it sends requests on - see the README, "Decisions and known limits", including the deferred fix A′. For the same reason, do not kill an XMCP process to "unstick" a waiting request; let the build finish or dismiss the dialog. Also verify which project is actually open (`get_project_info`) before calling `build_project` — the IDE may have a different project open (e.g. `src/examples/Examples.xojo_project`) than the one you intend to rebuild.
- Source files are `.xojo_code` (plain text, one class/module per file) and `.xojo_project` (key/value text format project manifest). These can be edited as plain text or through the IDE.
- Verbose logging to stderr can be enabled with the `-v/--verbose` CLI flag.
- Documentation is auto-detected from versioned paths; the `--docs-path` flag overrides this.
- **`String.BeginsWith` and `String.IndexOf` are case-INSENSITIVE by default** in this Xojo version (`ComparisonOptions.CaseInsensitive` is the default parameter value) — this bit `LintProjectFile`'s `#tag` scanning in practice: Xojo writes an unrelated `#Tag Instance, Platform = ...` sub-line (capital T) inside a `#tag Constant` block for per-platform Default value overrides, and a case-insensitive `BeginsWith("#tag ")` matched it, permanently desyncing the tag-balance stack. Pass `ComparisonOptions.CaseSensitive` explicitly whenever comparing against a `#tag`-format literal.
- **The bare `Tab` identifier is not valid in a Console Application target** and produces a cascade of confusing, unrelated-looking compile errors ("item does not exist", "Expected Int32, but got TextLiteral") anchored at the line using it — not an error pointing at `Tab` itself. Use `Chr(9)` instead. Confirmed by bisecting a method down to a stub and reintroducing code line-by-line with `analyze_project scope=item` after each addition.
- **`EndOfLine` is LF-only on macOS** — `String.Split(EndOfLine)` silently leaves a raw CR byte inside a segment for any `\r\n` or lone-`\r` line break, and if that segment is then written into a generated IDE script between literal quotes, the raw control byte can break the script's syntax. `Tool.BuildStringVariableScript` (used by `constant_value`, `get_item_description`, `set_code`, `set_selected_text` to build multiline values safely) splits on CRLF/CR/LF individually and re-inserts the exact separator as a `Chr(13)`/`Chr(10)` call outside the string literals, rather than splitting on `EndOfLine` and appending `+ EndOfLine` after every segment (which also silently added a spurious blank line whenever the input already ended in a line break).
- **A tool's own read-back verification can validate a bug instead of catching it** — `constant_value`'s "read the value back and compare" check (added to work around `ConstantValue()` assignment never raising an error) compared against the same locally-corrupted value it had just built and sent, so a bug in `BuildStringVariableScript` passed its own check silently. When a tool re-derives an expected value to verify a write, make sure the expected value is computed independently of whatever transformation might be buggy, or verify against the original untransformed input.

## Direct File Editing (primary approach)

Edit source files directly on disk and use `revert_project` to reload. This is the primary way to edit Xojo project code — not a fallback.

**Always edit directly on disk for:**
- All `.xojo_code` files (classes, modules, app-level code)
- Window event handlers (`Window1.Opening`, `Window1.Close`, etc.) — these live in `.xojo_window` files and are invisible to IDE scripting

**Workflow:**
1. Edit the `.xojo_code` or `.xojo_window` file directly as plain text
2. Call `revert_project` (or `DoCommand "Revert"` in an IDE script) to reload the project

**File structure reference:**
- `src/<ClassName>.xojo_code` — class, module, or app-level code
- `src/<WindowName>.xojo_window` — window UI, controls, and event handlers
- `src/XMCP.xojo_project` — project manifest (key/value text format)
- `src/usage-guide.md` — the MCP resource distributed next to the binary
- `src/examples/` — reference templates for common Xojo file structures (`App.xojo_code`, `Module1.xojo_code`, `MyClass.xojo_code`, `MyButton.xojo_code`, `Window1.xojo_window`, `DetailWindow.xojo_window`, `MainMenuBar.xojo_menu`); copy from these when creating new project files. **This directory is itself a real, buildable Xojo project** (`src/examples/Examples.xojo_project`, Desktop type) — every file in it is IDE-generated and IDE-validated, not just hand-written text. Open `Examples.xojo_project` in Xojo IDE (separately from `XMCP.xojo_project`) to Analyze/Build it after editing any example file, so a mistake in a reference template is caught by the compiler instead of silently shipping to every future AI session that copies from it. (Two real, silent bugs were found and fixed this way on 2026-09-05: `App.xojo_code`'s `Inherits Application` was deprecated API 1 — fixed to `Inherits DesktopApplication`; and hand-written Constant `Default` values with an unescaped opening quote compiled fine but silently dropped the value's first character at runtime.)

## usage-guide.md

`usage-guide.md` is XMCP's self-awareness layer. It is distributed next to the XMCP binary at build time and exposed via the MCP `resources` protocol (`resources/list` / `resources/read`). Compatible clients like Claude Code fetch it automatically at session start.

The file gives the AI immediate context about:
- What XMCP can and cannot do
- Known IDE scripting API limitations and their workarounds
- When to use IDE tools vs. direct file editing (window files always use direct editing)
- Correct `.xojo_window` event handler format
- Debug logging behavior (debug vs. built apps)

**To update AI guidance without rebuilding:** edit `src/usage-guide.md` directly — the binary reads it from disk at runtime from the same directory as the executable. When distributing XMCP, place `usage-guide.md` next to the binary.

## App.UnhandledException pattern

When building a Xojo app with XMCP, add this event to `App` to enable `get_debug_log` crash reporting. It fires in built apps and in debug runs: with the IDE's Break On Exceptions off it runs at once, with it on only after `debug_control` `resume` (see "Crash reporting" in `usage-guide.md`). Use the `Function ... As Boolean` signature: a `Sub` behaves like `Return False`, and the app then hangs in Xojo's modal "must shut down" dialog.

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

	  // Must match the path get_debug_log reads (Platform.DebugLogFile)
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

Add this directly to `App.xojo_code` before the `#tag ViewBehavior` section, then call `revert_project` to reload.
