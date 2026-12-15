# hsgrep — Project Status

Working file: `hsgrep.lua` (single file, no build step, no deps)
Platform: Roblox LocalScript, executor context (mobile)
Last reviewed: 2026-12-15 (created)
Loadstring: `loadstring(game:HttpGet("https://raw.githubusercontent.com/PersonalQB/voidhide/main/hsgrep.lua?v=2"))()`

## What it is

Headless source grep. Load it and it scans every replicated `LocalScript` / `ModuleScript`, decompiles each, greps a fixed term list, then puts one grouped report on the clipboard (and in `hsgrep_report.txt` when `writefile` exists) and `getgenv().hsgrep_report`.

Exists because `hsdump`'s tap-and-copy loop is unusable on Hoodside: ~42,570 ModuleScripts.

| Part | What it does |
|---|---|
| Terms | `CONFIG.Terms`: `screenpointtoray`, `viewportpointtoray`, `fireserver`, `raycast`, `mouse.hit`, `getmouse`, `shoot`, `bullet`, `weapon`, `tool`. Case-insensitive substring, one pass per script. |
| Source | `decompile` → `getscriptbytecode` (+`decompile`) → `getsource`; mode echoed in the status line and report header. |
| Bounds | `MaxReport 140000` chars, `MaxHitsPerScriptPerTerm 8`, `YieldEvery 10`, `MaxSourcePerScript 400000`, `MaxDecompile 400`. |
| Candidate selection | Two buckets: paths containing `PathTerms` (`weapon`, `gun`, `arms`, `shoot`, `bullet`, `combat`, `aim`, `ray`, `camera`, `mouse`, `tool`, `hit`, `damage`) go first, everything else fills the remaining budget. Hard stop at `MaxDecompile` decompiles. |
| UI | 360×240 panel, `n/total readable=x matched=y` status + progress fill, `stop` (cancel), `copy` (re-copy `hsgrep_report`). |
| Lifecycle | `END` or `getgenv().hsgrep_unload()`; `getgenv().hsgrep_running` guard; `getgenv().hsgrep_cancel` flag checked per script. |
| Report | Header + per-term sections `-- path:line` + the matching source line. |

## Done log

- **2026-12-15** — `?v=2`: decompiling all 42,570 modules crashed the mobile executor. Added two-bucket candidate selection (`PathTerms` first, remainder fills), `MaxDecompile 400`, `MaxSourcePerScript` 2MB→400k, `YieldEvery` 15→10. Report header/panel now show priority vs total.

## Good

- One tap-free pass: load, wait, paste. No list rendering, no 42k buttons.
- **Bounded work**: never decompiles more than 400 scripts, so the executor survives a 42k-module game.
- Progress + stop, so a sweep is abortable.
- Report is grouped by term, so the aim-path question is answered in one clipboard payload.
- `PathFilter` config knob to narrow the sweep to e.g. `weapon` paths.

## Bad / known issues

- **Decompiling 42k modules is the wall.** Each `decompile` on mobile is milliseconds to tens of ms, and the unbounded first version crashed the client. Now capped at 400 candidates; anything outside the cap is never read, so a term may sit in an unread script.
- **No resumability**: stop = start over.
- **`getSource` does not validate decompiled output**, same caveat as hsdump (garbage shown as-is).
- **Report truncates at 140k chars**; later terms may be cut. Order in `CONFIG.Terms` decides priority.
- **Whole source is lowercased once** — a second full-size string per script; fine under the 2MB cap, wasteful otherwise.
- No file-read path (`readfile`) to re-grep a saved report.

## Backlog

1. Optional `PathFilter` UI/global so the user can sweep only weapon-ish scripts.
2. Two-phase: path-name pass (instant) then source pass (with progress), so early hits are usable.
3. Save per-term files (`hsgrep_<term>.txt`) instead of one capped blob.
4. Reuse `getSource` from a shared module if `hsdump` and `hsgrep` keep diverging.

## Notes

- Keep it read-only; it never touches gameplay.
- Same self-exclusion rule as hsdump (`hsaim*` / `hsdump*` / `hsgrep*` skipped).
- Lua syntax verified with `luaparser` (`ast.parse`) before push.
