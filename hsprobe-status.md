# hsprobe — Project Status

Working file: `hsprobe.lua`
Platform: Roblox LocalScript, executor context (mobile)
Loadstring: `loadstring(game:HttpGet("https://raw.githubusercontent.com/PersonalQB/voidhide/main/hsprobe.lua?v=1"))()`

## What it is

Runtime shot-path probe. Decompiles nothing — that is what crashed the executor on hsgrep. Instead it wraps `__namecall` and counts the engine calls the game makes while you shoot, so the aim can be wired to the real path.

| Part | What it does |
|---|---|
| Watch list | `Raycast`, `ScreenPointToRay`, `ViewportPointToRay`, `GetMouseLocation`, `FindPartOnRay*`, `GetPartBoundsInBox/Radius`, `FireServer`, `InvokeServer`. |
| Counters | per method: call count + up to 6 argument samples with `Vector3`/`Ray`/`CFrame`/`Instance` formatting. |
| Remotes | `FireServer`/`InvokeServer` targets recorded by full path + count (`MaxRemotes 40`). |
| UI | 330x220 panel top-left, live 1s refresh, `copy`, `close`. |
| Lifecycle | `END` or `getgenv().hsprobe_unload()`; `getgenv().hsprobe_report()` returns the report. |

## Good

- No decompilation, no `GetDescendants` sweep, bounded memory: survives a 42k-module game.
- Answers the actual question empirically: which methods the game calls per shot, with arguments.
- Restores the original `__namecall` on unload.

## Bad / known issues

- Needs `hookmetamethod`-grade executor (`getrawmetatable`, `setreadonly`, `getnamecallmethod`); prints `hooks=false` if not.
- `__namecall` wrapping sees every engine method call; measurable overhead on mobile, acceptable for short sessions.
- Only counts methods called through namecall; direct C closures or cached method refs may be missed.
- No filtering of the probe's own calls (it makes few).
- Samples are capped, so a later distinct call pattern can be missed — reload and repeat if needed.

## Backlog

1. Also wrap `__index` for `mouse.Hit` / `mouse.UnitRay` reads.
2. Per-remote argument histograms instead of a flat sample list.
3. Auto-filter report to the remotes that fired within 200ms of a `Raycast`.

## Notes

- Read-only diagnostics; never changes aim state.
- Use with the aim unloaded, so hsaim's own `__namecall` hook does not sit on top.
