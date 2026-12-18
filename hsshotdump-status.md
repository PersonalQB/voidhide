# hsshotdump — Project Status

Working file: `hsshotdump.lua` (standalone, no deps)
Platform: Roblox LocalScript, executor context (mobile)
Loadstring: `loadstring(game:HttpGet("https://raw.githubusercontent.com/PersonalQB/voidhide/main/hsshotdump.lua?v=1"))()`
Status: **not pushed** — local only until the user says push.

## What it is

Timeline recorder for the shot path. Unlike `hsprobe` (counters + samples), it writes every shot-shaped engine call and every remote fire **in call order** with timestamps, so the exact shot signature can be read off instead of guessed:

- which `Raycast` is the shot vs. ambient (per-ray `y=`, `|d|`, camera distance, params filter)
- which remote actually fires per shot (full path, method, argc, formatted args)
- the order and spacing (`dt`) between them, so the commit window is measured, not assumed
- the script frame that issued the call (`debug.info` sources, first 3 non-probe frames)

## Use

1. Load with **Silent Aim OFF** and Debug Shots off (raw game path).
2. Tap a mark button — `player`, `car`, `wall`, or `clear` (also `F7` = mark on desktop).
3. Fire 3–5 shots of that kind.
4. Tap the next mark, shoot the next kind.
5. Tap `copy` (also writes `hsshotdump.txt` if `writefile` exists) and paste the report.

## Panel

| Control | Effect |
|---|---|
| `player` / `car` / `wall` | Start a new mark segment (events are tagged `[mN]` and the mark list gets a `t=` clock) |
| `clear` | Wipe events, marks, counters, restart the clock |
| `copy` | Build report, clipboard via `setclipboard`/`toclipboard`/`writeclipboard`, save file |
| `close` | Hide the panel only |
| `END` | Full unload, hooks restored |

## Report format

```
hsshotdump report
hook=true events=27 dropped=0 rays=412 shotRays=9 loggedRays=9 quietRays=403 fires=11
mark 1: player @ t=4.120
[m1] t=  4.881 dt=0.761 FIRE Remotes.Event FireServer argc=0
      args []
      at =Workspace.Weapon:42 < ...
[m1] t=  4.883 dt=0.002 RAY y=0.03 |d|=5.1 cam=6.2 params=Exclude:1
      from V3(...) -> V3(...)
      hit  Workspace.Player.Body @ V3(...) d=48.2
      at =Workspace.Weapon:51 < ...
```

## Good

- Reads the real signature: remote path/args, call order, `dt`, ray filter params, emitting script line.
- Bounded: 320-event ring, `MAX_ARGS 4`, paths capped at 5 parent hops, stack capped at 3 frames.
- Hook path is namecall-free (property reads and plain functions only), so `oldNamecall` is never clobbered — the v56 bug class cannot happen here.
- Ray noise filtered twice: only `|unit.Y| < 0.95` or origin within 15 studs of the camera becomes a candidate, and a candidate is only kept when it lands within 0.45s of a remote fire (48-ray rolling pre-buffer flushed on fire, 0.45s post-fire window). Everything else is just counted (`shotRays=` / `loggedRays=` / `quietRays=`), so ambient per-frame rays cannot flood the event ring.
- Restores `__namecall` on unload (`hookmetamethod` replace-back, raw metatable fallback).

## Bad / known issues

- Needs `getnamecallmethod` + (`hookmetamethod` or `getrawmetatable`+`setreadonly`); prints `hook=false` otherwise.
- Fires are logged with no name filter, so background remote traffic can fill the ring on a chatty game — marks + `dt` still separate a shot burst from idle chatter; `clear` before a run.
- Only `Raycast` and `FindPartOnRay*` are traced; a game that shoots through `GetPartBoundsInBox`/ray-cast helpers or cached method refs is not covered.
- `debug.info` frame sources are engine-formatted (`=Workspace.Weapon:42` on some executors, `@path:line` on others); treat them as hints.
- Tool fires its own no remotes/rays, but the panel's `Clear`/`copy` clicks are not engine calls; no self-noise filtering needed.

## Backlog

1. Optional name filter field for fires (`Remotes.` only) once the real remote is known.
2. Auto-mark: start a new segment on each trigger/click instead of a button tap.
3. Correlate `res.Instance` with a character and print `Humanoid` HP delta inline (currently done by hsaim's own overlay).

## Result on Hoodside (2026-12-17)

One marked ground shot decoded the real pair:
- fire: `WeaponRemotes.Fire` (`Client.WeaponController:365`) `argc=4` `[V3 origin, V3 dir, unixMs, {...}]`
- ray: `ReplicatedStorage.Shared.Hitbox:75` `workspace:Raycast` with the same origin and direction, ~1 ms earlier, variable length (not the constant 900 ray)
- noise: `WeaponRemotes.Track`/`.Aim` ~30-60/s, `Remotes.Event("here")` from `Presence:17` ~1/s, 900-stud `Hitbox` ray, `StrafeLegs:175`, `Popper:275` camera zoom, micro `Hitbox` rays

Fed into `hsaim` v61 (`commitShotMatch` + `isShotRemote` cleanup; see `hsaim-status.md`).

## Notes

- Read `hsaim-status.md` first. This tool exists because v53–v58 debug shots matched ray↔remote by heuristics (name list, 0.5s symmetric window); the report replaces those guesses with the measured pair.
- Companion tools: `hsprobe.lua` (counters), `hsdump.lua` (script browser), `hsgrep.lua` (source grep).
