# hsdump — Project Status

Working file: `hsdump.lua` (single file, no build step, no deps)
Platform: Roblox LocalScript, executor context (primary target: **mobile** executor)
Last reviewed: 2026-12-15 (RightControl keybind + yield pass)
Loadstring: `loadstring(game:HttpGet("https://raw.githubusercontent.com/PersonalQB/voidhide/main/hsdump.lua?v=5"))()`

> **Keep this file updated.** Every change to `hsdump.lua` must update the Done log, Good/Bad and backlog here so the next session has context.

---

## Current task (open)

**Get the dumper running without crashing, then dump Hoodside's client scripts.**

1. User loads `hsdump.lua?v=2` → confirm `RightControl` toggles the panel and no crash/disconnect (previous F7 run froze the client; yields were added + keybind moved).
2. Confirm the status line shows `source=decompile` or `source=getscriptbytecode` (if `unavailable`, executor has no decompiler → fall back to script names + remote list only).
3. User searches `screenpointtoray` → `fireserver` → `raycast`, copies each report, then copies the weapon script source → pastes into chat.
4. Hand the findings to `hsaim` (see `hsaim-status.md` Current task).

---

## What it is

Client-side script browser for roblox games. Lists every `LocalScript` / `ModuleScript` / remote that replicated to the client, decompiles on tap, greps inside source, copies to clipboard. Built because the user is on mobile and cannot copy the developer console.

| Part | What it does |
|---|---|
| List (left) | Every replicated `LocalScript`, `ModuleScript`; remotes (`RemoteEvent`, `RemoteFunction`, `UnreliableRemoteEvent`) marked `[R]`. `hsaim*`/`hsdump*` scripts excluded. |
| Source pane (right) | Decompiled source on tap, or a remote summary (children list) for remotes. |
| Search box | Case-insensitive substring over script path and source. On `find` / focus lost: rebuilds list of matches, then builds a report `== path` + `line| code` (max ~240 lines shown, 220 chars per line). |
| `copy` | Copies right pane text to clipboard via `setclipboard` / `toclipboard` / `writeclipboard`; caps at `CONFIG.MaxCopy` (120000 chars). |
| Lifecycle | Auto-opens 0.5s after load (mobile), `RightControl` toggles, `END` unloads, `getgenv().hsdump_open()`, `getgenv().hsdump_scan()`, `getgenv().hsdump_unload()`. |

---

## Current ownership / usage

- Used by the user to dump Hoodside client scripts so the aim path can be understood (does the game use `ScreenPointToRay` / `Raycast` / mouse / remotes?).
- Companion to `hsaim.lua`; `RightShift` belongs to hsaim, `RightControl` to hsdump, no conflict.
- Auto-open is intentional: mobile has no key to press.

---

## File map (section order in hsdump.lua)

1. Header comment, services, `getgenv().hsdump_loaded` guard
2. `CONFIG`: `MenuKey` (`RightControl`), `UnloadKey` (`End`), `MaxCopy`, `Preview`, `ScanRemotes`, `ScanYield`, `ScanBatch`
3. `isFn`, `copyText` (clipboard fallbacks)
4. Source access: `SOURCE` state, `getSource` (tries `decompile(inst)`, `getscriptbytecode(inst)` + `decompile(bytecode)`, `getsource(inst)` in order)
5. `isSelf` (skips `hsaim*` / `hsdump*` ancestors)
6. `entries`, `scan()` — `game:GetDescendants()`, collects scripts + remotes, yields every `ScanBatch` (150) instances, sorts by full path
7. GUI: colors, `make`, `sg`/`root`/`listScroll`/`codeLabel`/`statusLabel`/`searchBox`/`infoLabel`, `setStatus`, `showSource` (source or remote children), `matches` (path or cached source substring), `rebuildList` (buttons, yields every 8 entries), `search` (scanned report with `task.wait` every 4 scripts), `build` (panel layout, top bar with find/copy/close, left list, right code pane), `open` (lazy build, toggle, async scan, "no decompiler" message)
8. Exports: `getgenv().hsdump_open`, `getgenv().hsdump_scan`
9. Input: `conns`, `addConn`, `InputBegan` (MenuKey toggle, UnloadKey unload), `unload`, `getgenv().hsdump_unload`
10. Startup print + auto-open `task.delay(0.5, ...)`

---

## Good

- **Yielded scan/search/rebuild**: fixed the mobile freeze/disconnect that followed the first F7 report — main-thread work is batched (`ScanBatch 150`, 8 per list, 4 per search).
- **Scan progress bar**: top bar shows `scanning... n/total (pct)` plus a fill bar; hidden once the scan finishes. Search/rebuild still have no progress indicator.
- **Source access tries every common executor API** and surfaces which one worked in the status line (`source=decompile` / `getscriptbytecode` / `unavailable`).
- **Remote listing**: gives names/paths even when no decompiler exists.
- **Clipboard copy** with three fallbacks and a size cap; visible `copied N chars` / `no clipboard` feedback.
- **Mobile-first**: panel auto-opens, no keyboard needed, close button, draggable? (currently centered, no drag) — see Bad.
- **Self-exclusion** so the dumper does not list `hsaim`/`hsdump` scripts.
- **Separate keybinds** from hsaim.

---

## Bad / known issues

- **F7 crash report was probably the unyielding scan, not the key.** Keybind changed to `RightControl` and yields added; not yet re-tested by user.
- **v2 panel never appeared**: `build()` left the `ScreenGui` enabled and `open()` toggled it off on the auto-open call. Fixed in v3 (`Enabled = false` at build). User must reload with `?v=3`; an old v2 instance may still be loaded (`hsdump_loaded` guard) — `END` unload first.
- **Panel is not draggable and has no resize**; list column fixed at 240px, search bar fixed at 210px — cramped on small phones.
- **No line-number gutter / no syntax colouring** — plain monospace text (by design, Roblox TextLabel).
- **`matches()` and `search()` decompile every candidate once and cache on the entry** — first search on a big game can still take seconds with yields.
- **`getSource` bytecode path**: if `decompile` exists but returns garbage for bytecode, it is shown as-is; no validation that decompiled output looks like Lua.
- **No search history, no result navigation, no "open containing script" from a search hit.**
- **Search does not match remote children names**, only remote path.
- **`CONFIG` is local, no persistence** — keybind/range changes need a code edit + reload.
- **Auto-open fires 0.5s after load**; if the game is still streaming, the first scan can miss late-replicated scripts. `getgenv().hsdump_scan()` re-scans but does not auto-refresh the list.
- **No unloading of other copies of itself** if re-executed while loaded (guard prints "already loaded").
- **`SOURCE.ok` is only set after a successful read**; if no script is ever tapped the status line says `source=unavailable` until first search.

---

## Priority backlog (next tasks)

### Immediate
1. **User testing pass**: confirm `RightControl` works and no crash; confirm `source=` line on their executor.
2. **Collect the Hoodside dump**: `screenpointtoray`, `fireserver`, `raycast`, weapon script source. Feed findings into `hsaim` (hook correct ray path or accept mouse-only).

### Usability
3. Make the panel draggable (and optionally resizable) so it does not cover the search box on small screens.
4. Refresh the list automatically when new scripts replicate (`DescendantAdded` after first scan).
5. Add a per-hit "jump to script" button in the search report.
6. Persist `CONFIG` keys (menu key, max copy, preview lines) in `hsdump_config.txt`.

### Robustness
7. Re-scan button in the top bar (`Rescan`).
8. Guard against non-Lua decompile output; mark entry `(unreadable)` instead of pasting garbage.
9. Cap total cached source bytes (entries keep `src` forever).
10. Handle clipboard failure by showing a selectable TextBox path.

### Done log (newest first)
- **2026-12-15** — `MaxList` cap (300 rows): Hoodside replicates 42,570 ModuleScripts; building a button per entry locked mobile. `rebuildList` now stops at `CONFIG.MaxList` and the status reads `shown N of M matches, capped`. Version `?v=5`.
- **2026-12-15** — Scan progress: thin `progressBar`/`progressFill` under the status text in the top bar, `setProgress(done,total)` shows `scanning... n/total (pct)`, hides when done. `setProgress` forward-declared so `scan()` can call it. Version `?v=4`.
- **2026-12-15** — Fixed panel never appearing: `build()` now creates the `ScreenGui` with `Enabled = false` so the auto-open `open()` toggle turns it **on** instead of off. Version `?v=3`.
- **2026-12-15** — Keybind `F7` → `RightControl`; `scan()` yields every `ScanBatch`; `rebuildList()` yields every 8; `search()` yields every 4 scripts; `CONFIG.ScanYield`/`ScanBatch` added.
- **2026-12-15** — Added `hsdump-status.md` (this file).
- **2026-12-15** — Created `hsdump.lua`: script browser with list, source pane, search report, clipboard copy, auto-open on mobile, `RightControl`/`END`.

---

## Notes for follow-up agents

- **Always update this file** after any change to `hsdump.lua`.
- User is on **mobile**: no console copy, no hardware keyboard in practice — the panel must auto-open or expose a `getgenv()` function; `copy` button is the only way text leaves the game.
- Keep yielding in any loop that touches `GetDescendants` or decompiles; that was the crash.
- `decompile` / `getscriptbytecode` availability differs per executor; never assume `decompile` exists — check `isFn`.
- `hsdump` is a read-only diagnostic tool; never add gameplay hooks to it.
- The companion `hsaim-status.md` describes the aim script this tool exists to diagnose.
