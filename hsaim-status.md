# hsaim — Project Status

Working file: `hsaim.lua` (single file, no build step, no deps)
Platform: Roblox LocalScript, executor context (primary target: **mobile** executor, e.g. Delta/Codex)
Last reviewed: 2026-12-17 (`v58` debug-shot fire-remote window is now symmetric: ray-after-remote shots commit too)

## Version / loadstring status

- **Local `hsaim.lua` version: `v58`** (header `[hsaim] v58 loaded` print).
- **GitHub `main` raw serves: `v57`** — last pushed 2026-12-17. Local v58 is NOT pushed yet (push rule: only on user's word).
- **Loadstring is NOT up to date with local code until v58 is pushed.** Local edits do nothing for the player until push; the loadstring pulls from GitHub `main`.
- Loadstring: `loadstring(game:HttpGet("https://raw.githubusercontent.com/PersonalQB/voidhide/main/hsaim.lua?v=58"))()`
- **Update this block every time `hsaim.lua` changes or is pushed** (local version, raw version, up-to-date yes/no).

> **Keep this file updated.** Every change to `hsaim.lua` (push or not) must update the "Done" list, the Good/Bad sections and the open backlog here, so the next session can pick up without re-reading the whole script.
>
> **Push rule (user, 2026-12-16): DO NOT push unless the user explicitly says so.** Commit/push only on their word. Every time, before ending a reply that touched `hsaim.lua` or `hsaim-status.md`, remind the player that local edits are not live for them until they say to push — the loadstring pulls from GitHub `main`. When they do say push: `git add hsaim.lua hsaim-status.md && git commit && git push`, then confirm the raw URL serves the new `vNN` before replying.

---

## Current task (open)

**Live-verify v58 debug shots (fire-remote window made symmetric) + the v57 seated-shooter path.**

Reported (2026-12-17, after v57): Debug Shots draws nothing when a shot actually hits someone, even though silent aim lands. Root cause in v53/v55 commit: the fire remote and the shot ray were only matched in one order ("ray first, then remote fires within 0.5s"), and the pending ray was discarded the moment any fire remote fired. If the game fires its remote first and raycasts after (or the ray it counts is the one right after the fire), `pendingShot` is always stale at remote time and cleared, so no line ever commits. v58 records `lastFireAt` on every recognized fire remote and checks the symmetric window in BOTH places: at remote time (commit the pending ray if it is within `SHOT_REMOTE_WINDOW` of now — same as before) and right after a shot-like Raycast is buffered (commit it if a recognized fire remote fired within the window before it). `isShotRemote` also accepts shot-ish remote names (shot/fire/shoot/gun/weapon/bullet/damage) and no-arg RemoteFunction fires, covering renamed/arg-carrying fire remotes. F8 `debugshots:` now prints `lines=` and `fireAgo=`.

Verify live: toggle `Debug Shots (ray+dmg)`, shoot a ground player (green line + `Name dmg N hp A>B`, `committed=` climbs), shoot a car/wall (orange `(no dmg)`), check F8 `debugshots: pending= committed= lines= remote= fireAgo=` after the first shot. If `committed=` climbs but no line appears, the visual layer is at fault; if `fireAgo=` stays large, the fire remote is not being recognized (dump `remote=`).

Prior open item still pending: live-verify the v46 car-target exposed-part path, and the v57 seated-shooter path (sit in a car, shoot a ground player with Silent Aim on — expect hit, not the car; also seated target, and on-foot unchanged).

---

## What it is

Hoodside aim assist: FOV-based visual aim (camera steering through mouse deltas), silent aim (namecall / index hooks), ESP chams + name/HP tags, menu with autosaving config.

| Feature | What it does |
|---|---|
| Visual aim (Mouse Aim) | Drives the game's own camera via `mousemoverel` deltas until the target sits on the cursor/crosshair. Falls back to writing `Camera.CFrame` if the game ignores injected mouse for ~1.5s. |
| Visual aim (Camera fallback) | `aimCFrame` owned rotation, written at `RenderPriority.Last` + `PreRender`. Used when `Mouse Aim` off or ignored. |
| Silent aim | `hookmetamethod` `__namecall` spoofs `ScreenPointToRay`, `ViewportPointToRay`, `workspace:Raycast`, `FindPartOnRay*`, `GetMouseLocation`; lazy `__index` hook spoofs `mouse.Hit/Target/UnitRay/Origin/X/Y`. Installed only while `SilentAim` is on. Ray spoofing is gated by `looksLikeShot` so movement raycasts are untouched. Vehicle targets prefer an exposed body part (clear camera line, zero piercing); fully enclosed targets are skipped unless `Car Wallbang` is ON, in which case car layers are pierced one part at a time and a real hit is always returned. |
| ESP | Quiet `Highlight` chams (AlwaysOnTop, 84% fill transparency) + two separate no-backdrop BillboardGuis: centered Gotham name plate above the head (120×18), and a detached health widget left of the body. The health bar is an upright square-cornered bar (no `UICorner`, `HP_BAR_ANGLE = 0`, width tapers 2–5px with projected height, min height 8px) whose pixel height is the character's projected body height (from `GetBoundingBox()` + `WorldToViewportPoint`, fallback focal/distance), so it always spans the player top-to-bottom at any range; `updateHpWidget` runs every render frame to place it 1.75 studs to camera-left of the live body center and resize to projected height (bounding box cached at the 0.15s ESP tick, live root position + cached center offset per frame). Bar fills bottom-up with a thin black outline, HP number sits unrotated under the bar's bottom end; bar color is bright green→yellow→red (`barColor`), chams keep the muted mint→amber→coral ramp (`healthColor`); refreshed every 0.15s. |
| Target pick | `Screen` (closest to cursor/crosshair), `Distance` (closest in studs), `Health` (lowest HP). |
| Aim Part | `Head`, `Body` (UpperTorso → Torso → LowerTorso → HumanoidRootPart), `Random` (per-target roll, honours `Head Chance`, capped at 2 heads in a row). |
| Config | `hsaim_config.txt` (`hsaim_config v2` line format, enums as `enum:KeyCode:Name` via `tostring`), plus in-session memory cache `getgenv().hsaim_mem`. Debounced 0.25s autosave. |
| Lifecycle | `RightShift` menu, menu `Unload` + `Reload (fetch latest)` buttons, `END` key unload, `getgenv().hsaim_unload()`, `getgenv().hsaim_reload(url)`. |
| Debug shots | Menu toggle `Debug Shots (ray+dmg)` (`DebugShots`, default off). Every shot-like `workspace:Raycast` that reaches the hook (redirected, skipped or plain) is buffered and commits only when a recognized fire remote (`FireServer`/`InvokeServer` on a shot-ish/known remote) fires within 0.5s either before or after it (v58 symmetric), then draws a screen line from the ray origin to the returned hit point and a label at the hit: green line + `Name dmg N hp A>B` when the hit is a character with a Humanoid (damage tracked as HP delta over 1.5s; first frame HP hits 0 freezes the kill label so a fast respawn cannot overwrite it), orange line + part name `(no dmg)` otherwise. A run holds at most 8 lines and each fades out after 1.5s. |

---

## Current ownership / usage

- Primary use: **Mouse Aim** on a mobile executor against a game that owns its camera (`CameraType.Scriptable`, `MouseBehavior.LockCenter`, cursor pinned to center, ADS swaps camera to third-person shoulder).
- `Silent Aim` ON by default; the game was probe-confirmed to build shots from `workspace:Raycast`, so it is the feature that matters — visual aim is the fallback.
- `Wall Check` OFF is the user's usual setting; `Near Ignore 0`.
- Menu key `RSHIFT`, aim key user-bound (`X`), aim mode `Toggle`.
- User's typical config: `Smoothness 30`, `Prediction 0`, `Near Ignore 0`, `Aim Part Random`, `Head Chance 40–60`, `Target Pick Distance`.
- `voidhide.lua` is unrelated; companion diagnostics: `hsdump.lua` (script browser), `hsgrep.lua` (headless source grep), `hsprobe.lua` (runtime shot-path probe — the one that answered the question).

---

## File map (section order in hsaim.lua)

1. Header comment
2. Services + `getgenv().hsaim_loaded` guard (if an older instance exists, calls its `getgenv().hsaim_unload()` and replaces it)
3. `CONFIG` table — all persisted settings and their defaults
4. Config persistence: `CONFIG_RANGES`, `encodeValue` / `decodeValue` (enum via `tostring`, no `EnumType.Name`), `enumParts`, `MEM` in-session cache (`getgenv().hsaim_mem`), `applyConfig`, `parseConfig`, `saveConfig` (per-value pcall, read-back verify, `getgenv().hsaim_config_ok`), `loadConfig` (file then memory on top, junk validation), `scheduleSave` (0.25s debounce)
5. `configLoaded` + startup load
6. GUI helpers (`make`, `drawGui`: FOV ring frame + stroke, HUD label)
7. Aim helpers: `isCenterMode`, `realMouseLocation` (`internalRef` guard), `referencePoint`
8. Aim part picking: `randomPart` (weak table), `headStreak`, `bodyPart`, `headPart`, `rollPart`
9. `isDead` (Humanoid `Dead` state first, health only as fallback), `resolve` (filters self, dead, team, 3D range, screen FOV ring, optional wall ray)
10. Aim state: `aiming`, `toggled`, `locked`, `aimCFrame`, `smoothPos`, `lastTargetPart`, `AIM_POS_STABILIZE = 28`
11. Silent state: `silentPos`, `silentPart`, `silentChar`, `silentHum`, `silentVehicle`, `silentShots`, `silentVehicleExcluded`, `silentScreen`, `internalRay`, `hookState`, `setMouseHook` placeholder
12. `scoreFor`, `getTarget` (sticky: Screen = early return, Distance/Health = 15% hysteresis candidate; per-player `pcall` via `safeResolve`/`safeResolveWide`; `randomPart` reset on new target / no target)
13. ESP: `healthColor`, `destroyEspEntry`, `clearEsp`, `makeEsp`, `updateEsp` (no backdrop; name plate billboard above head, separate health billboard pinned beside the shoulder with vertical bar + HP number)
14. `aimCamera` (camera fallback: screen offset → yaw/pitch, far snap, angle clamp 0.75 rad per frame)
15. `steerMouse` (mouse aim: feedback loop, adaptive `mouseGain` 0.06–3, distance-aware `tolPx` dead zone, sub-pixel accumulator `mAccX/mAccY`, camera FOV/type change resets gain, stall detector falls back after ~90 frames)
16. `render(dt)` — target resolve, smoothPos filter, aim write, silent point + `silentScreen`, `setMouseHook`, FOV ring, HUD text, ESP refresh
17. Menu: colors, `buildMenu` (rows: Aim Mode, FOV Mode, Target Pick, Aim Part, toggles Wall Check / Team Check / Sticky Lock / Snap Aim / Silent Aim / Visual Aim / Mouse Aim / ESP / FOV Ring / HUD, binds Aim Key / Menu Key, sliders FOV / Smoothness / Prediction / Near Ignore / Head Chance, buttons Reload + Unload), bind capture, drag, touch
18. `overMenu`, input: `isAimInput`, `unload` forward declaration
19. `dumpInfo` / `collectDump` / `buildDebug` — `F8` on-screen debug panel with `copy` (clipboard via `setclipboard`/`toclipboard`/`writeclipboard`), `getgenv().hsaim_dump`
20. `inputBeganConn` (F8, MenuKey, UnloadKey ungated by `processed`, aim input), `inputEndedConn`, `focusConn`
21. Silent aim hooks: `restoreHooks`, `__namecall` wrapper (pass-through unless silent active; methods list), lazy `__index` wrapper for `Mouse` fields, `setMouseHook` real implementation, install/restore
22. `unload` (save config, restore hooks, reset state, unbind render, disconnect, destroy GUIs incl. debug)
23. `getgenv().hsaim_unload`, `getgenv().hsaim_reload` (`SELF_URL`, `pickRequest` fallbacks `request`/`http_request`/`syn.request`/`http.request`, watchdog 9s, fetch BEFORE unload, `loadstring` then run)
24. Start: render bind priority (`RenderPriority.Last` or `Camera+1`), `BindToRenderStep`, `PreRender` re-write, `RenderStepped`/`Heartbeat` connection fallback, initial print (`vNN` matching the header), ESP refreshed from render every 0.15s

---

## Good

- **Camera ownership fixed.** `aimCFrame` is authoritative; game rewrites cannot erase the lock.
- **Mouse aim feedback loop works on camera-owning games.** Adaptive gain, overshoot/stall detection, gain reset on ADS camera/FOV swap, distance-aware tolerance + sub-pixel accumulation so long range does not park several pixels off.
- **Silent aim hooks are lazy and restorable**: `__index` installed only while `SilentAim` on, `__namecall` always installed; `restoreHooks` on unload; `internalRay` bypasses own wall-check raycast.
- **Config now actually saves** (was silently throwing on `EnumType.Name` every flush). `tostring`-based enum encoding, per-value pcall, read-back verification, in-session cache surviving `Reload`, file→memory merge order.
- **Reload cannot brick the session**: fetch before unload, multiple HTTP entry points, 9s watchdog, visible failure text, button resets.
- **Unload reachable on mobile**: menu `Unload`/`Reload` buttons; `END` also works regardless of `processed`.
- **Target picking**: `Distance`/`Health` no longer shadowed by sticky lock (15% hysteresis), random part per engagement, `Head Chance` slider with max 2 head picks in a row.
- **Defensive scan**: per-player `pcall`, part-parent checks, guarded raycast, guarded collision velocity read, dead detection by `Humanoid:GetState() == Dead` (tolerates custom health systems that zero Health on hit).
- **Debug info**: `F8` dump panel includes hook status, cursor API, mouse state, camera, silent state, config, file existence/size/cache count/verified.
- **Silent aim no longer fights the game's movement controller.** Hoodside raycasts ~25k times per session (ground/step probes pointing almost straight down); `looksLikeShot` (direction magnitude ≥1, `|unit.Y| < 0.9`, origin within 12 studs of camera) keeps those out of the spoofer. Screen-ray spoofing is also limited to points within 160px of viewport center, since the game uses corner `ViewportPointToRay` calls for UI occlusion.
- **Car shots no longer wallbang by default (v46)**: when a silent target is in a vehicle, `visibleVehiclePart` tests the chosen part then head/torso/root with a 0.1s-cached camera ray (own char + own vehicle excluded) and aims at the first exposed part, so the shot lands on a clear line the server can reproduce (`pierced=` stays 0). Fully enclosed targets get `silentCarSkip`: the game's own ray plays out on the shell, F8 shows `skipped=`. `CarWallbang` toggle (default OFF) restores the v34 pierce path for enclosed targets.
- **In-car targets handled, without breaking the fire loop**: `vehicleOf` finds the seat/car via `Humanoid.SeatPart` (fallback: seat occupant scan near the hit), `silentChar` comes from `Player.Character` so car systems that parent the seated character under the car model no longer confuse it, and the redirected shot *pierces one part at a time* (≤ `SilentPierceDepth` layers) instead of deleting the whole vehicle from the game's raycast. The shooter's own car is pierceable with its own budget (`SilentPierceDepth + 3`, v57), so a third-person shot through the shooter's own roof/window cannot starve the target's depth; a seated shot origin anywhere inside the own vehicle's box passes the shot gate (v57, gated on `SeatPart`). If the redirect returns nothing the game's own shot is handed back untouched, so the weapon can never wedge on a `nil` hit. F8 dump shows `silent: vehicle= char= shots= hits= pierced= skipped=`.
- **Loadstring reruns replace the old instance**: if `getgenv().hsaim_loaded` is set, the new script calls the previous `hsaim_unload()` instead of silently returning, so updated menu/ESP code actually appears without rejoining.
- **ESP is no-backdrop and readable**: `Highlight` chams with 84% fill transparency. Name plate (120×18) and health widget (40×bodyH+14) are two independent BillboardGuis; the health bar sits upright with square corners on the left side of the body and its height equals the player's projected body height (top-to-bottom) at any range; bar width (2–5px) and HP text size (7–11) taper with projected height so far targets do not get a chunky bar; the HP number sits below the bar. Bar color is a bright green→yellow→red ramp with a black outline; chams keep the muted mint→amber→coral ramp.
- **Debug shots no longer silently dead in remote-first games (v58)**: the commit window between fire remote (`lastFireAt`) and shot-like Raycast (`pendingShot`) is now checked symmetrically — at remote time and right after the ray is buffered — so games that fire `Remotes.Event` before raycasting still draw lines. `isShotRemote` also accepts shot-ish remote names and no-arg RemoteFunction fires; F8 `debugshots:` prints `pending= committed= lines= remote= fireAgo=`. Old v53/v55 over-tight one-way window could clear `pendingShot` on every remote and never commit.
- **`GetMouseLocation` spoof is off by default** (`SpoofMouseLocation = false`): the probe showed the game reads it ~5.7k times for UI, and the shot path does not need it. This stops the aim from eating the game's 1/2/3 weapon keys.
- **Shot path measured, not guessed**: a purpose-built probe (`hsprobe.lua`) counted live engine calls; no decompiling needed (decompiling 42,570 ModuleScripts crashed the mobile client twice).

---

## Bad / known issues

### Aim correctness
- **Long range still limited by the game's own spread and damage falloff.** Controller chases sub-pixel error; random cone spread cannot be compensated client-side.
- **`Aim Part = Random` streak cap is global (2), not per-target.** After two heads, next target forced body even if chance is 100%.
- **`Head Chance` only affects `Random` mode** — `Head`/`Body` are absolute.
- **Sticky hysteresis threshold 15% is hardcoded**; may need tuning per game.
- **`smoothPos` filter (`AIM_POS_STABILIZE = 28`)** still lags fast strafers slightly; `Prediction` is the only lead lever.
- **`Visual Aim` camera fallback** still centers target on viewport center, not cursor. Only matters if `Mouse Aim` off or ignored.
- **Mouse aim can still oscillate** on very high in-game sensitivity; gain floor is 0.06 and auto-corrects, but no manual strength slider.
- **Relative mouse moves behave differently when the game hides/locks cursor** vs. when it is free; v51 gates camera driving on `MouseBehavior ~= Default` or a hidden cursor, so a free cursor disables visual/mouse aim (silent aim still resolves).
- **No per-weapon config profiles.**

### Silent aim
- **Shot path confirmed client-side** (Hoodside: `workspace:Raycast` from camera, no-arg `Remotes.Event` afterwards). Silent aim can work; it cannot help games that validate server-side.
- **Ray gate is heuristic** (`|unit.Y| < 0.9`, origin within `SilentRayMaxOrigin` of the camera / local root / own seat; v57 also accepts any origin inside the own vehicle box while seated on a `SeatPart`). A shot fired from far off those, or a ray that happens to be near-vertical, is not redirected. Tune `SilentRayMaxOrigin` (4–40, persisted) if shots stop registering.
- **Own-car pierce budget is `SilentPierceDepth + 3` (6 at defaults)**; an own vehicle with more separate shell layers than that still blocks the seated shot and the blocker hit is returned. The vehicle-box origin gate needs `Humanoid.SeatPart` — custom cars that never seat the Humanoid get piercing via the parent scan but not the box gate.
- **Vehicle piercing relies on `SeatPart` / a `Seat` occupant in the hit's model.** Custom car systems that neither seat the Humanoid nor expose a seat are not detected; F8 `silent: vehicle=none` while shooting a driver means the game uses such a system (needs a probe/dump of the car model hierarchy). If the game's `RaycastParams.FilterType` is `Include`, the params cannot be extended, so nothing gets pierced.
- **Visible-part check is camera-ray based (v46)**: it only accepts a part if `Workspace:Raycast(cameraPos → partPos)` hits the target char first under `rayParams` (respects `CanCollide`; glass/non-collidable parts don't block). If the game uses its own weapon filter or a muzzle origin far from the camera, an exposed part could still be judged enclosed; `CarWallbang` is the escape hatch. The 0.1s cache can keep a blocked part for up to 0.1s after cover changes.
- **Car shots in exposed-part mode cannot hit an enclosed target at all** while `CarWallbang` is OFF; that is deliberate (server-reproducible hits only), not a bug.
- **`SilentPierceDepth` caps at 6 layers**: an armoured car with more separate query-able layers than that still blocks the shot, and the game gets the last (car) hit instead of the player.
- **Piercing is limited to parts of the target's car, the shooter's car, or a hit within 24 studs of the target**; anything else is returned untouched (no general wallbang).
- **`__namecall` hook is always installed** (needed for `GetMouseLocation` spoof); if the executor restores metatable or game replaces it, silent aim silently stops working until reload.
- **Never add an Instance `:` method call inside `namecallHook` (or its helpers) before `oldNamecall`** — it overwrites the thread namecall method the executor's `oldNamecall` reads and the game gets `argument #1 expects a string, but Vector3 was passed`. Use `safeCall(obj, name, ...)` there. `recordShot`/`vehicleOf`/`excludeVehicle`/`resolve` namecall freely only outside the hook (render or deferred).
- **Debug shots commit needs a recognized fire remote within 0.5s of the shot-like ray (either order, v58)**. `isShotRemote` accepts `Event`/`WeaponEvent`, any child of `Remotes`, shot-ish names (`shot`/`fire`/`shoot`/`gun`/`weapon`/`bullet`/`damage`), or a no-arg `RemoteEvent`/`RemoteFunction` fire. A renamed arg-carrying remote with none of those words will not commit (F8 `remote=` shows the last fire, `fireAgo=` shows its age). Only `workspace:Raycast` is traced; `FindPartOnRay*` paths are not recorded.
- **Not verified against a real game dump yet** — `hsdump` exists for exactly this; pending user dump.

### Config / lifecycle
- **Mobile executor file persistence is unverified** (`config file: exists= size=` in F8 dump). If it writes to a per-session folder, only the in-session `MEM` cache restores; settings are lost on rejoin.
- **`Reload` depends on `game:HttpGet`/`request` inside a running script**; some mobile executors block it (button shows `reload failed: fetch failed`).
- **`hsaim_mem` lives in `getgenv()`** — if the executor wipes `getgenv` or uses a different global env per execution, memory cache is gone.
- **Auto-replace depends on the previous instance exposing `getgenv().hsaim_unload`**: if the old instance crashed before defining it, rerunning the loadstring still hits `already loaded` and returns; clear `hsaim_loaded` manually or rejoin.
- **Config file has no schema version migration beyond rejecting non-v2 header.**
- **`MaxDistance` not exposed in UI** (1500 studs hardcoded default).
- **`AimPart` head-fallback logic duplicates** in `rollPart`/`headPart`/`bodyPart`.
- **ESP has no distance cull and no scale control**: every visible player gets a tag regardless of range, and the 120×58 BillboardGui uses fixed pixel offsets, so names can crowd on distant targets. Text relies on a dark stroke for legibility because the card backdrop was removed.
- **ESP health widget geometry is hardcoded**: side gap `HP_SIDE_GAP = 1.75`, bar width `clamp(bodyPx * 0.03, 2, 5)`, min height `HP_BAR_MIN_PX = 8`, tilt `HP_BAR_ANGLE = 0` (upright), widget width `HP_W = 40`, HP text size `clamp(bodyPx * 0.045, 7, 11)`, all recomputed in `updateEsp` every 0.15s. The bar height is read from the current camera projection, so when no camera is available it falls back to focal/distance; extreme off-screen/behind-camera targets keep the last size. Name plate does not scale with distance.

### Code structure
- **Single file ~2.6k lines**, menu builder and render loop share many top-level locals.
- **Magic numbers**: `AIM_POS_STABILIZE`, 15% hysteresis, `maxStep 90`, `mStuck 90`, `tolPx` half stud, 9s reload watchdog.
- **No automated Lua syntax check** in repo; only the temp crude block checker.
- **`F8` dump references `MEM`/`CONFIG_FILE`** from outer scope; keep names stable if refactoring config.

---

## Priority backlog (next tasks)

### Immediate
1. **Live test the v57 seated-shooter path**: sit in a car and shoot a ground player with Silent Aim on — expect a hit (`hits=` up, `pierced=` counting the own-car layers), not the car. Repeat with a seated target, and confirm on-foot shooting/movement is unchanged from v56.
2. **Live test the v58 debug overlay**: toggle `Debug Shots (ray+dmg)`, fire at a ground player (green line, `dmg` reflects real health drop) and at a car/shell (orange line on car part, `(no dmg)`), confirm lines bound at 8 and clear on unload; F8 `debugshots: pending= committed= lines= remote= fireAgo=` should show `committed=` climbing and `fireAgo=` small right after a shot.
3. **Live test the v46 car path**: shoot a seated driver with an exposed part (`hits=` up, `pierced=` 0, no flag), shoot a fully enclosed driver with `Car Wallbang` OFF (`skipped=` up, shell hit, no flag), then turn `Car Wallbang` ON to confirm old behavior returns if needed.
4. **Verify config persistence on user's mobile executor** (`config file:` line in F8 dump after a change + reload). If file write is dead, config is memory-only and a clipboard export/import is needed.
5. **Confirm target-pick fix** in live game: `Distance` + Sticky ON, closer player entering ring should take lock within ~1 frame.
6. **ESP pass after live look**: check name/bar alignment at distance and in cars, decide whether to add a distance cull, `StudsOffsetWorldSpace`, or a scale option.

### Aim tuning
7. Optional `Mouse Aim Strength` slider (scales `mouseGain`), because `Smoothness` does not affect the mouse loop.
8. Per-weapon/ADS sensitivity profiles; reset `mouseGain` on FOV change already exists — extend to known weapon changes if needed.
9. Manual `MaxDistance` slider.
10. Optional aim smoothing key or hold behavior on mobile touch.

### Robustness
11. Silent aim fallback: detect when game's metatable is replaced or hooks are dead and surface in HUD (`hook dead`).
12. `randomPart`/`headStreak` per-player cap option.
13. Repo syntax check script (`luaparser` one-liner is currently ad-hoc).
14. `unload` on `Player.CharacterRemoving`? (not needed unless issues).
15. Surface failed auto-replace in HUD (`old instance has no unload - clear hsaim_loaded`) instead of only a warn.
16. Probe custom vehicle hierarchies when `silent: vehicle=none` so the exclusion path can cover non-Seat cars.

### Done log (newest first)
- **2026-12-17** — Debug shots not showing on real hits fixed. v53/v55 matched the shot ray to the fire remote one-way ("ray first, remote within 0.5s") and cleared `pendingShot` at the first fire remote, so when the game fires its remote before raycasting the buffer was always stale and no line ever committed. Now `lastFireAt` is recorded on every recognized fire remote and the window is symmetric: `commitShotIfFresh()` runs both at remote time (commits a pending ray within `SHOT_REMOTE_WINDOW` of now) and right after each shot-like Raycast is buffered (commits if a recognized remote fired within the window before it). `isShotRemote` broadened: shot-ish remote names (shot/fire/shoot/gun/weapon/bullet/damage) and no-arg `RemoteFunction` fires. F8 `debugshots:` adds `lines=` and `fireAgo=`. Syntax parsed with luaparser. Version `v58` (local only, not pushed).
- **2026-12-17** — Seated-shooter silent aim fixed. (a) `pierce` now gives the shooter's own vehicle a separate layer budget (`SilentPierceDepth + OWN_PIERCE_BONUS`, bonus 3) so own-car roof/window parts hit first by a third-person shot no longer exhaust the target vehicle's `SilentPierceDepth` and kill the redirect on the car; own parts are checked before target-vehicle parts. Bounded (`depth + ownDepth` steps); when any budget runs out the blocker hit is returned (never nil), same as v56. Standing shots (`myVehicle == nil`) keep the old loop exactly. (b) `nearShotOrigin` also accepts a seated (`Humanoid.SeatPart` non-nil) shot origin anywhere inside the own vehicle's bounding box (`GetExtentsSize`/`GetPivot` via `safeCall`, no namecall in the hook), covering vehicle muzzle parts farther than `SilentRayMaxOrigin` from camera/root/seat. Hook path stays namecall-free; syntax parsed with luaparser. Version `v57`.
- **2026-12-17** — `argument #1 expects a string, but Vector3 was passed` spam with Silent Aim + Debug Shots fixed. Cause: any Instance namecall (`obj:FindFirstChild(...)`) executed inside our `__namecall` hook overwrites the thread's current namecall method that `oldNamecall` still reads; the forward then invoked the wrong method (e.g. `FindFirstChild`) with Vector3 args (traces at `pierce` 2796, fallback 2933, plain forward 2902 from `WheelSpin.step`). Fix: every helper the hook can reach before forwarding is now namecall-free via `safeCall(obj, name, ...)` (method fetched through the saved `__index`, called as a plain function): `nearShotOrigin`, `isShotRemote`, `paramsWith` (Clone), `pierce` (`IsDescendantOf` + new `vehicleFromHitSafe`), `fromCameraModule` (`string.find`), own-vehicle lookup moved to render (`refreshHookVehicle` → `hookOwnVehicle`), and `recordShot` deferred with `task.defer` after the FireServer forward. Also `visibleVehiclePart`'s own `Workspace:Raycast` now sets `internalRay` so the hook never redirects or counts our visibility probe (it was self-feeding `silentShots`/`silentHits` and triggering the error path). Version `v56`.
- **2026-12-17** — Debug-shot remote commit fixed. v53's 0.15s window was too tight on mobile frames, so real shots missed the commit while silent aim worked. Now `SHOT_REMOTE_WINDOW = 0.5s`; the fire remote matches `Event`/`WeaponEvent`/child of `Remotes`, with a fallback for any no-arg `RemoteEvent` `FireServer` (probed `Remotes.Event` fires with no args), so unrelated arg-carrying remotes cannot spam lines. F8 dump adds `debugshots: pending= committed= remote=<last remote label>`. Version `v55`.
- **2026-12-17** — Restored cursor-follow under a free cursor. v51 gated both `steerMouse` and `aimCamera` on `gameOwnsCamera`, which disabled mouse steering whenever the cursor was free/visible (the user's cursor mode), so the pointer no longer moved to the target. `steerMouse` now runs again regardless of cursor lock (it only injects mouse deltas and is safe); `aimCamera`/`PreRender` stay gated on `gameOwnsCamera` + `cameraOwned`, which is what actually froze the camera. Version `v54`.
- **2026-12-17** — Debug shots no longer record ambient raycasts. Every shot-like `Workspace:Raycast` used to draw a line immediately, so the game's own continuous target/aim rays spammed lines that never expired (looked stuck and showed damage on a player who was never shot). Now a shot-like ray is buffered in `pendingShot` and only committed by `recordShot` when the game's fire remote (`FireServer`/`InvokeServer` on `Event`/`WeaponEvent` or a child of `Remotes`, probed as `Remotes.Event`) fires within `SHOT_REMOTE_WINDOW = 0.15s`. Toggling Debug Shots off clears the buffer. Version `v53`.
- **2026-12-17** — Skip camera-module namecalls. The game's `PlayerModule.CameraModule.ZoomController.Popper` calls `Camera:ViewportPointToRay` / `Workspace:Raycast` every frame for zoom collision; the hook was spoofing/redirecting those, so the camera got bogus hits and froze in third person (console spammed `argument #1 expects a string, but Vector3 was passed` / `Unable to cast Vector3 to bool` from `queryPoint` line 275). Added `fromCameraModule()` (pcall'd `debug.info(level,"s")` walk for `CameraModule` / `ZoomController`); any such call goes straight to `oldNamecall(self, ...)` untouched by ScreenPointToRay/ViewportPointToRay/GetMouseLocation/FindPartOnRay*/Raycast spoofing and by debug-shot tracing. Also debug-shot Raycast forwarding now uses exact `oldNamecall(self, ...)` varargs instead of rebuilding `origin, dir, params`. Version `v52`.
- **2026-12-17** — Camera stuck fix + debug overlay hardening. (a) Camera driving (steerMouse + aimCamera) is now gated on the game actually owning the camera (`MouseBehavior ~= Default` or cursor hidden): with the weapon down and a free cursor, mouse injection dragged the cursor and `Camera.CFrame` writes froze the real camera forever; silent aim target resolution still runs. (b) `cameraOwned` flag: set only when `aimCamera` writes this frame (cleared at the top of render), and `PreRender` only rewrites `Camera.CFrame` when `cameraOwned`, so idle/mouse-driven/errored frames can never pin a stale `aimCFrame`. (c) Debug overlay errors can no longer leak: `recordShot` call sites in the `__namecall` hook and `updateShotDebug` in `render` are wrapped in `pcall`, so a debug-shot failure cannot abort the game's Raycast or the render loop mid-frame. Version `v51`.
- **2026-12-17** — Pre-push review fixes. (a) `internalRay` was declared at line 886 but used by `resolve` at line 843, so the wall-check ray wrote a global while the `__namecall` hook read the later local (always false): the wall-check `Workspace:Raycast` was being treated as a game shot and redirected to `silentPos`, which both defeated Wall Check and inflated `silentShots`. Moved the `local internalRay = false` declaration up before `resolve`. (b) `loadConfig()` was only called when `fsOK` was true, so on executors without file functions the in-session `MEM` cache was never applied on reload; now `loadConfig()` runs unconditionally in both branches. Version `v50`.
- **2026-12-16** — ESP name bridge for the separate local-only name spoofer `hsname.lua`: new `displayNameFor(plr)` reads `getgenv().hsname_display` (pcall, falls back to `plr.Name`) and is used in `makeEsp` + `updateEsp` so ESP tags show the spoofed name instead of fighting the label sweep. No behavior change when hsname is not loaded. Version `v49`.
- **2026-12-16** — Shot debug kill freeze: in `updateShotDebug`, when a tracked Humanoid's HP reaches 0 (`hp <= 0` while `hp0 > 0`), the entry is marked `done` and its label frozen at `dmg <hp0> hp <hp0>>0`, so a respawn inside the 1.5s window cannot overwrite the kill with the new character's full HP. Normal live deltas unchanged. Version `v48`.
- **2026-12-16** — Shot debug overlay: new persisted toggle `DebugShots` (menu `Debug Shots (ray+dmg)`), `recordShot`/`updateShotDebug`/`clearShotDebug` on `drawGui`. Draws origin→hit screen line per shot-like `Raycast` (redirected, car-skip or plain game shot), green for Humanoid hits with `Name dmg N hp A>B` tracked from `Humanoid.Health` delta over 1.5s, orange with part name + `(no dmg)` for world hits; max 8 lines, 1.5s fade, cleared on unload / toggle off. Version `v47`.
- **2026-12-16** — Car-shot anticheat flagging fix: new `visibleVehiclePart` picks an exposed body part (camera ray, 0.1s cache, own char/vehicle excluded) so car shots land on a clear line instead of piercing the car shell; fully enclosed car targets are skipped (`silentCarSkip`, F8 `skipped=`) unless new persisted toggle `CarWallbang` (default false) is ON. Menu row `Car Wallbang`. Version `v46`.
- **2026-12-15** — ESP health bar drifting upward with distance fixed: the half-label-strip vertical compensation was applied with the wrong sign (+shiftWorld), pushing the bar up (and the fixed pixel offset looked worse the smaller the far target got); now shifted DOWN by half the label strip so bar center = body center and the HP label hangs below the feet. Version `v45`.
- **2026-12-15** — ESP health widget no longer choppy when moving: placement/height moved out of the 0.15s `updateEsp` tick into `updateHpWidget(e, cam)` called every render frame; bounding box cached (`worldH`, center offset relative to `HumanoidRootPart`) at the ESP tick, live root position per frame; `pcall` per entry in render. Version `v44`.
- **2026-12-15** — ESP health bar: removed `UICorner` from track/fill (square corners); far-distance fix: min bar height 24 → 8px, bar width tapers `clamp(bodyPx * 0.03, 2, 5)`, HP text size tapers `clamp(bodyPx * 0.045, 7, 11)` so distant targets no longer get an oversized bar/text covering the name. Version `v43`.
- **2026-12-15** — ESP health bar slanted was wrong: `HP_BAR_ANGLE` 18 → 0 so the body-height bar is upright; HP number still below. Version `v42`.
- **2026-12-15** — ESP health widget reworked to match the reference: body-height bar (5px wide) on the left side of the player, pixel height driven by the character's projected body height from `GetBoundingBox` + `WorldToViewportPoint` (fallback focal/distance), world-space left offset via camera `RightVector` × `HP_SIDE_GAP` (1.75) using `StudsOffsetWorldSpace`; HP text moved beneath the bar's bottom end; removed distance-based `UIScale`. Version `v41`.
- **2026-12-15** — ESP health bar recolored to bright green→bright yellow→bright red (`barColor`), with 1px black `UIStroke` outline on the track; chams still use the muted `healthColor` ramp. Version `v40`.
- **2026-12-15** — ESP health widget restyled to reference: tall thin body-height bar (5×120 in a 20×136 widget) spanning roughly shoulder-to-feet beside the left side of the player; `StudsOffset` X −0.85, Y −1.1; HP number stays under the bar. Version `v39`.
- **2026-12-15** — ESP health widget pulled in tight to the body: `StudsOffset` X −0.75 → −0.25 (approx 3× smaller screen gap), Y stays −1.2. Version `v38`.
- **2026-12-15** — ESP health widget now scales with camera distance: contents wrapped in a centered `root` Frame with `UIScale`; each refresh sets `Scale = clamp(22 / dist, 0.45, 1.75)` so near players get a larger bar/HP number and far players a smaller one. Version `v37`.
- **2026-12-15** — ESP health widget moved closer and lower: `StudsOffset` X −1.05/Y 0.15 → X −0.75/Y −1.2, so the bar sits beside the torso/hip instead of up at shoulder height. Version `v36`.
- **2026-12-15** — ESP health split from the name plate: name is its own 120×18 BillboardGui above the head; bar + HP number live in a separate 34×44 BillboardGui anchored beside the shoulder (`StudsOffset` X −1.05, Y 0.15) so the bar sits close to the player instead of at the far left edge of a 120px tag. `destroyEspEntry` centralises teardown of chams/name/health GUIs. Version `v35`.
- **2026-12-15** — Seated / in-car silent aim fix. (a) The redirected shot no longer excludes the whole vehicle model; it pierces the individual car parts in the line of fire (`paramsWith` + `pierce`, `SilentPierceDepth` = 3, persisted, range 1–6) and, when the redirect finds nothing, returns the game's own untouched `Raycast` result so the fire loop cannot wedge on a `nil` hit — this was the "one shot then the weapon stops firing". (b) `silentChar` is read from `Player.Character` instead of `FindFirstAncestorOfClass("Model")`, so characters parented inside a car model no longer lose their Humanoid/vehicle lookup. (c) The shooter's own vehicle is pierceable (memoised 0.5s), fixing silent aim dying when both players are seated. (d) `looksLikeShot` origin tolerance now also accepts the local `HumanoidRootPart` and `SeatPart`, since seated shots cast from the seat/muzzle. F8 shows `hits=`/`pierced=`. Version `v34`.
- **2026-12-15** — Running the loadstring while an older hsaim is already active now auto-unloads the old instance (via `getgenv().hsaim_unload`) instead of returning "already loaded" and leaving stale menu/ESP on screen. Version `v33`.
- **2026-12-15** — ESP back to no backdrop: removed card Frame/UICorner/UIStroke, vertical 4×28 health bar on the left filling bottom-up, HP number bottom of bar, name centered top. Version `v32`.
- **2026-12-15** — ESP tag layout: card 140×48, name top full-width, 4px bar middle, HP number bottom-left. Version `v31`.
- **2026-12-15** — ESP redesign (unslop direction: quiet chrome, one semantic color ramp): subtle 0.84-transparency Highlight chams, dark neutral card with hairline stroke + 6px radius, GothamMedium name (13) + muted HP figure (12) + 4px health bar; name no longer colored by HP. Version `v30`.
- **2026-12-15** — In-car silent aim: vehicle lookup (`Humanoid.SeatPart`, character parent, hit-seat occupant fallback), cloned `RaycastParams` excluding the target's vehicle on the redirected shot and wall check, silent aim uses live `targetPos` instead of `smoothPos`, F8 dump `silent:` counters. Version `v29`.
- **2026-12-15** — Silent aim gated to shot-shaped rays (`looksLikeShot`: magnitude ≥1, `|unit.Y| < 0.9`, origin within `SilentRayMaxOrigin` = 12 studs of camera); `ScreenPointToRay`/`ViewportPointToRay` spoof only for points within 160px of viewport center; `SpoofMouseLocation` off by default. Fixes aim hooks hijacking Hoodside's ~25k movement raycasts. Version `v28`.
- **2026-12-15** — `Head Chance` slider for `Aim Part = Random`, max 2 head picks in a row (anti pattern detection).
- **2026-12-15** — Sticky lock no longer overrides `Distance`/`Health` pick: 15% hysteresis; `scoreFor` helper.
- **2026-12-15** — Dead detection by `Humanoid:GetState() == Dead`; `isDead`; per-player `pcall`, guarded part/velocity/raycast so one broken character cannot blind the scan.
- **2026-12-15** — Config rewrite: enum encode via `tostring`, `MEM` in-session cache, verified writes, per-value pcall, `config file: exists/size/mem` in F8 dump.
- **2026-12-15** — Reload rewritten: fetch before unload, 4 HTTP paths, 9s watchdog, visible failure reason.
- **2026-12-15** — Config save bug root-caused (stack trace: `Name is not a valid member of Enum.KeyCode` at `encodeValue` line 60).
- **2026-12-15** — `Aim Part` selector `Head`/`Body`/`Random`.
- **2026-12-14** — Unload button in menu, `Reload (fetch latest)` button, `END` ungated from `processed`, `getgenv().hsaim_unload`/`hsaim_reload`.
- **2026-12-14** — Sub-pixel mouse accumulator + distance-aware dead zone in `steerMouse` (long range fix).
- **2026-12-14** — Mouse aim mode (`steerMouse`) with adaptive gain; `Move Cursor` replaced by `Mouse Aim`.
- **2026-12-14** — ADS camera type/FOV change resets mouse gain.
- **2026-12-14** — F8 on-screen debug panel with copy button.
- **2026-12-14** — Target pick mode `Screen`/`Distance`/`Health`.
- **2026-12-14** — Silent aim namecall + lazy index hooks, mouse spoof (`GetMouseLocation`, `Mouse.X/Y`, `Hit/Target/UnitRay/Origin`).
- **2026-12-13** — Visual aim camera centering, prediction, sticky lock, team/wall check, ESP, autosave config.

---

## Notes for follow-up agents

- **Always update this file** after any change to `hsaim.lua`: edit the "Version / loadstring status" block (local version, raw version, up to date yes/no), Done log, Good/Bad, backlog. Keep it short and factual. Never claim the loadstring is current without checking the raw URL.
- **Push only when the user says so.** Local edits do nothing for the player — the loadstring pulls `https://raw.githubusercontent.com/PersonalQB/voidhide/main/hsaim.lua?v=N`, which only serves what is pushed to `main` (this happened: v35–v39 were local-only, raw stayed on v34 and the user saw the stale ESP). Do not commit or push unprompted; instead **remind the player every time** that the changes are local-only until they say push. Once they say push: `git add hsaim.lua hsaim-status.md && git commit && git push`, verify the raw URL serves the expected `vNN` (grep the `[hsaim] vNN loaded` print via `Invoke-WebRequest` with a cache-buster) before telling them it's live. Commit only `hsaim.lua` + `hsaim-status.md` unless asked; leave `voidhide.lua`/`voidhide-status.md` alone.
- User is on **mobile** (no console copy, no END key) — every new action needs a menu button or `getgenv()` hook, and diagnostics need the `F8` panel + copy button or a similar UI.
- Use tabs, `pcall` around engine reads, comments explain why.
- `Reload` fetches raw GitHub with a cache-buster query; the `?v=N` in the loadstring is only CDN cache-busting, the script's own version is the `print("[hsaim] vNN loaded...")` string. Bump it on every push.
- `voidhide.lua` and `voidhide-status.md` are separate; do not edit unless asked.
- Companion tools: `hsdump.lua` (script browser, `+hsdump-status.md`), `hsgrep.lua` (headless source grep, `+hsgrep-status.md`), `hsprobe.lua` (runtime call probe, `+hsprobe-status.md`), `hsname.lua` (local-only name spoofer for recordings, `+hsname-status.md`; sets `getgenv().hsname_display`, which v49 ESP reads).
- **Do not decompile this game to answer questions.** It replicates ~42,570 ModuleScripts; `hsdump`/`hsgrep` both crashed the mobile client on a full sweep. `hsprobe` answered the shot-path question in one session with no decompiling — reach for it first.
- Probe findings (2026-12-15): shots = `workspace:Raycast(cameraPos, aimDir, params)`; `Remotes.Event` fired with no args; `Remotes.WeaponRemotes.Select` for weapon switch; `ViewportPointToRay` only at viewport corners; `GetMouseLocation` heavy for UI.
- Lua syntax is checked with `luaparser` (`python -c "from luaparser import ast; ast.parse(open('hsaim.lua').read())"`) before every push.
- Config format: `hsaim_config v2` header, `key=value` lines, booleans `true/false`, enums `enum:KeyCode:Name`, strings raw. Add new persisted keys to `CONFIG` and `CONFIG_RANGES` if numeric; update defaults in this doc.
