# VoidHide — Project Status

Working file: `voidhide.lua` (single file, ~3.5k lines, no build step, no deps)
Platform: Roblox LocalScript (StarterPlayerScripts or executor local context)
Last reviewed: 2026-12-16 (menu-not-appearing / local-budget fix pass)

- Current script version: **v1 (local latest, 2026-12-16)** — blink, manual blink pop, history+ping lead, snap detection, config v2, Cfg tab, local-budget menu fix. Local file is 107,522 bytes / 3,537 lines.
- Loadstring: `loadstring(game:HttpGet("https://raw.githubusercontent.com/PersonalQB/voidhide/main/voidhide.lua?v=1"))()`
- Loadstring status: **NOT updated to the latest version.** Remote `main` still serves the older pre-blink build (86,684 bytes, no blink/history/Cfg tab/local-budget fix). Local `voidhide.lua` and `voidhide-status.md` are uncommitted and unpushed, so the loadstring stays stale until the user says to push. Config format is separately `Version = 2`.

---

## What it is

Client-side Roblox cheat menu with four tabs:

| Tab | Purpose |
|---|---|
| Main | Jitter teleport (random CFrame writes inside a disk/vertical band), velocity noise, camera park, keybind, config persistence |
| Rage | Pin root to a selected player, contact mode, orbit mode, Heartbeat **blink** (hidden far out, ping-sized expose, hold `E` for clean expose, left-click attack pop, timer decoys/yaw scramble), history+ping lead, face, ground bob, auto-switch, team filter, target HP HUD |
| Aim | Camera aimbot (FOV cone, smoothing, prediction, wall/team filters) + silent aim (`__namecall` hook on FireServer/InvokeServer/Fire, mouse Hit/Target/UnitRay spoof) |
| Cfg | Live config as JSON text: Export (state→box), Copy (clipboard), Paste, Apply (box→state, refreshes every widget), Save File / Load File against `VoidHide_config.json` |

Menu toggle: `RightShift`. Feature toggle: configurable key (default `V`). Panic/unload: `End` (restores metatable, gravity, collision/query, camera, CFrame, unbinds render step, kills loops, destroys GUI). Config saved to `VoidHide_config.json` via executor `writefile`; format version 2, and `Enabled`/`AimOn`/`SilentOn` are never persisted or armed on load.

---

## Current ownership / usage

- Primary use right now: **jitter + rage/blink** (Main jitter loop and Rage tab).
- Aim and Silent tabs exist and work but are **out of scope** for current tuning unless asked.
- Do not touch `voidhide.lua` unless the task explicitly says to edit it.
- Panic key is `End`; keep it working when changing loops, hooks or the metatable wrapper.

---

## File map (section order in voidhide.lua)

1. Header doc comment (feature summary)
2. Services, `player` guard
3. `state` table — all settings live here; sliders write, loops read
4. Config persistence: `CONFIG_KEYS`, `loadConfig` (v1→v2 pulse migration, forces `Enabled`/`AimOn`/`SilentOn` off), `saveConfig` (`Version = 2`), 1s debounced save loop
5. Teleport core: `expectedPos`/`snapCount`, `netPing`, `HISTORY` + `positionHistory`, `historyVelocity`, `sameTeam`, sampler + ping Heartbeat connection (`sampleConn`), `lowestSafeY`, `jitterCFrame`, `applyJitter`, `getTargetRoot`, `pickAliveTarget`, `randomBall`, `groundY`, `rageCFrame`, `setJitterStates`, `setRageCollision`, `syncVelocityNoise`, `setRage`, `voidHide` (single Heartbeat loop: jitter / rage / blink, local `hiddenMs`/`exposeMs`/`detectSnap`)
6. UI helpers: `COLORS`, `corner`, `outline`
7. Slider factory (`makeSlider(parent, y, labelText, min, max, key, fmt, onChange)`, registers its refresher in `state._ui`) + global input handlers
8. Menu construction: tabs, Main controls, Rage controls (Blink, Hidden ms, Expose ms), mini toggles
9. Aim controls + silent debug log panel (detachable, draggable, copyable)
10. Buttons wiring: aim target cycle, aim part cycle
11. Position readout (child of main, follows drag) — X/Y/Z, MOVES, SNAPS
12. Target HP HUD (center-top, health resolution from attributes/ValueBase/leaderstats/Humanoid)
13. Camera park: `setCamLock`, `BindToRenderStep` at `Camera + 1`, sensitivity calibration, Scriptable unstick loop
14. Aim runtime: `PART_NAMES`, `aliveChar`, `aimPartOf`, `isTeammate`, `angleTo`, `visible`, `aimPoint`, `pickAim` (AimRange-capped), `pickSilent` (20ms cache, no range/LOS cap, alive check), RenderStepped camera lock
15. Silent aim hook: metatable `__namecall` + on-demand `__index` mouse spoof, arg rewriter (Instance/CFrame/Vector3/table, depth 3), `uninstallHooks` for panic
16. Drag handling for menu header
17. Panic/unload (`panic`, `End` key listener)
18. Keybind capture + toggle
19. Cfg tab (wrapped in a top-level IIFE so widget locals stay out of the chunk): JSON TextBox, Export/Copy/Apply/Save File/Load File/Paste buttons, `applyFromText` applying `CONFIG_KEYS` clamps then rerunning every `state._ui` refresher plus `syncVelocityNoise`/`applyCamPolicy`/`markDirty`. Slider + mini-toggle refreshers register at construction; custom button refreshers register in the Cfg block.
20. Auto-localize kill (`AutoLocalize = false` on all Text objects)
21. Start: layout self-check print, initial `voidHide`, `CharacterAdded` hook, GUI reattach loop
22. Luau caps a function at **200 active locals**. The chunk peaked around 199 after the config-tab pass, so Roblox/Studio/executor debug or wrapper overhead pushed it over the limit and the whole script failed to compile (no menu, no output). Fixed by putting independent sections in lexical `do ... end` blocks (log panel, position readout, HP HUD, camera park, aim/silent runtime). Peak chunk locals are now around ~145/200; verified with `luau-compile --null -g2 -O0` plus 55 dummy top-level locals. Keep new shared state in tables/closures, and wrap new self-contained sections in `do ... end` instead of adding flat top-level locals.

---

## Good

- **Clear sectioning and comments.** Each module is findable and the "why" is usually explained.
- **Defensive config load.** Type checks, NaN reject, clamp ranges, guarded `readfile`/`writefile`/`isfile`, debounced write.
- **Bounded state.** Debug log capped at 200 lines with consecutive-run collapse `(xN)`; arg rewrite recursion capped at depth 3; `pickSilent` cache bounded to 20ms.
- **pcall around risky engine calls** (`FallenPartsDestroyHeight`, HUD loop, render park, hooks, `groundY`-adjacent jitter writes).
- **Jitter randomness quality.** Mixed radius distribution (short hop / full disk / far annulus), random 3-axis orientation, randomized tick interval `PinRate * (0.75..1.25)`, 50/50 underground vs sky split when Full Vertical is on.
- **Safe floor caching.** `lowestSafeY()` reads `workspace.FallenPartsDestroyHeight` once with fallback `-400`, adds 100 margin so the root never gets destroyed.
- **Rage details.** `CanCollide`/`CanQuery` stripped during rage and restored by table; contact mode uses a proper uniform-in-ball sample (`randomBall` with cube-root); `groundY` excludes both characters; `lookAt` guarded against vertical degeneracy; target auto-switch on death; dead-target fallback back to Main jitter.
- **Silent aim design.** Mouse spoof hook only installed while active (`__index` restored on off); only touches real RemoteEvent/RemoteFunction/UnreliableRemoteEvent; `newcclosure` used; debug describe helper.
- **UX/polish.** `AutoLocalize=false` passed down + `DescendantAdded`; GUI reattach loop if a game sweeps PlayerGui; position readout, HP HUD with multi-source health, layout self-check print.
- **Safer defaults for a cheat**: `Enabled`, `AimOn`, `SilentOn` are not persisted and are forced off on load; `RageOn`, `RageTarget`, `AimTarget`, `RageAutoSwitch`, `RageLeadTime`, `AimRange` are not persisted; `RagePulse` (Blink) defaults ON.
- **Blink rage.** Heartbeat-driven hidden/exposed phases with randomized hidden duration and random initial phase; expose window auto-raised by `GetNetworkPing() + 30ms`; hidden phase uses full jitter writes every pin tick. Timer-exposed frames write a far decoy 25% of the time (`state.BlinkDecoy`) and yaw-scramble `RageFace` otherwise; a clean pin only happens on forced frames.
- **Manual blink pop.** Hold `state.BlinkHoldKey` (default `E`) to force a clean expose, release hides next frame; left click during Rage+Blink opens a short attack-triggered pop sized like `exposeMs()`. Both override the timer; loop self-heals hold state with `UIS:IsKeyDown`. Not persisted.
- **Position history + lead.** 30-tick ring buffer per player, ~0.10s velocity estimate with teleport rejection (>800 studs/s), used by `rageCFrame` when `RageLead` is on plus one-way ping.
- **Snap detection.** Compares root position to last write each Heartbeat, counts `SNAPS`, forces immediate re-jitter and drops an exposed blink back to hidden.
- **Panic/unload (`End`).** Restores `__namecall` and `__index`, gravity, collision/query, camera, saved CFrame, health and rotation; unbinds `VoidHideCamPark`; disconnects sampler/history connections; stops all loops via `alive = false`; destroys GUI.
- **Config v2 migration.** Old v1 pulse keys (seconds) are detected by missing `Version` and reset once to the ms-based blink defaults; save writes `Version = 2`.

---

## Bad / known issues

### Correctness / behavior
- **`setRageCollision` restore skips parts whose `Parent` is nil**, then clears the saved tables — harmless in practice but the saved CFrame/flag data is dropped for destroyed parts.
- **`probeHealth` prints raw attribute/ValueBase list once per target** — noisy in games with many attributes.
- **`aimPartOf` only checks Head / UpperTorso / Torso / HumanoidRootPart**; ignores R15 limbs and games with renamed parts.
- **Blink manual pop exists now**, but the key is hardcoded in `state.BlinkHoldKey` (default `E`, not persisted or rebindable from the UI); attack pop only covers left click, not keyboard fire or touch.
- **Blink uses `os.clock` deadlines sampled once per Heartbeat**, so expose/hide quantizes to the frame grid (1 frame minimum). That is intended, but a stall frame can stretch an exposure by one frame.
- **`GetNetworkPing()` is one-way latency.** Expose floor is `ping*1000 + 30ms`; if a game's hit validation needs a full round trip, tune `Expose` up or switch to RTT.
- **Rage team filter is global with `AimTeam`** — there is no separate Rage team switch. Manual target selection also skips teammates while `AimTeam` is on.
- **v2 migration resets a v1 config's pulse timing once** (`PulseEvery 8`/`PulseStay 2` seconds become `180`/`40` ms and Blink turns on). Everything else is kept.
- **History buffer feeds lead but is not yet a full target-state tracker** — dead/blinked targets still fall back to `getTargetRoot`/`pickAliveTarget`; no cross-blip last-known-position fallback yet.

### Aim / silent (silent reach fixed in full-rage pass; camera aimbot still deferred)
- ~~`pickSilent` caches for 50ms — stale during fast target teleport/death~~ fixed: 20ms TTL + cached part's Humanoid health re-checked on every hit; still no `CharacterRemoving` event hook.
- ~~`AimRange = 1000` caps `pickSilent`~~ fixed: silent pick has no range cap (`bestDist = math.huge`). `AimRange = 1000` still caps only the camera aimbot `pickAim`.
- ~~`visible()` raycast blocks silent aim on far targets~~ fixed: `pickSilent` no longer calls `visible()` (remote-level hit doesn't need camera LOS). `visible()` is now only used by `pickAim` and still doesn't exclude enemy characters or account for stale jitter positions.
- Silent aim doesn't backtrack: `aimPoint` only predicts forward from `AssemblyLinearVelocity`. `pickSilent` still returns the nearest live enemy to the camera after the focus targets; no per-remote target iteration.
- Camera lock lerps across target switches (`AimSmooth`), no reset on new target; camera aimbot still cannot see targets parked far outside the map.

### HvH-specific gaps (jitter/rage focus, still open)
- **Rage has no per-frame pin dropout when Blink is OFF.** With `RagePulse` off, `root.CFrame = rageCFrame(tRoot)` runs every Heartbeat; with `RageContact` on a resolver gets a clean 60Hz follow stream. Blink ON already alternates hidden/exposed.
- **Exposed frames are still a pinned cluster.** Blink hides the gaps, but every exposed frame places the root at target/contact position; no asymmetric offset or face scramble yet.
- **`FullVertical` is a flat 50/50 sky/underground split**; sky still intersects downward rays. No bias slider.
- **Jitter regime is memoryless.** `roll` distribution is independent every tick; a Markov-persistent regime is harder to fit.
- **`math.randomseed(os.clock() * 1e6)`** and global `math.random` — predictable seed, shared RNG state (blink randomization uses it too).
- **`Distance` now defaults to `2e7`** (the clamp max) but is still persisted, so an old config keeps its saved value until slid to max; `Height`/`HeightJitter` ceiling is only ~2500 above 0 when Full Vertical is off.
- **`pickSilent` does not iterate targets across remotes** — one target per call (rage target → aim target → nearest live enemy). Killing everyone still requires the game to call the remote once per victim or requires manually cycling focus.
- **`RageFace` + `lookAt` gives a clean root→target vector every exposed frame** — free resolver info.
- **Contact mode jitter is a symmetric ball around `center + (0,0.8,0)`** — trivially averaged to a centroid.
- **No separate keybinds for rage/aim/silent**; only one feature toggle + RightShift menu toggle + End panic.
- **`makeMiniToggle` duplicates toggle boilerplate**; `refreshVelocity/Vertical/CamLock/Aim` are the same pattern repeated.
- **Magic numbers** scattered (`-400`, `+100`, `24`, `0.05`, `0.12`, `0.8`, `4` instant-lead clamp) — should be named constants at top.
- **Menu height fixed at 448**; adding controls to a tab overflows silently.
- **Config save loop wakes every second** even when nothing is dirty (only writes when dirty).

---

## Priority backlog (next tasks)

### Done in the menu-not-appearing / local-budget pass
- **Root cause of the blank menu.** The config-tab pass pushed the top-level chunk to the 200-local ceiling; `luau-compile` at default settings folded constants and hid the overflow, but debug/Studio/wrapped compilation failed with `Out of local registers ... exceeded limit 200`, so the script never ran and no ScreenGui appeared. Verified by compiling at default settings and at `-g2 -O0`; the old file failed after only 2 extra dummy locals.
- **Self-contained sections scoped in `do ... end`.** Log panel widgets (`logPanel`..`logDragOffset`, `refreshDebug` now registers itself in `state._ui` inside its block and was removed from the Cfg refresher list), position readout widgets/updater, the entire HP HUD (colors, widgets, health readers, probe, loop), camera-park state/helpers (only `camera` and `camFrozenPos` stay outer for panic/aim), and aim/silent runtime helpers now free their locals when the block ends.
- **Verified files unchanged in behavior.** `luau-analyze` reports no new unknown globals, a mocked top-level run reaches `[VoidHide] ui ready`, and `luau-compile --null -g2 -O0` passes with 55 dummy top-level locals of headroom.

### Done in the config-tab pass
- **Cfg tab with JSON text box.** `Cfg` tab added to the header (Main/Rage/Aim/Cfg). `Export` writes the live persisted config (same `CONFIG_KEYS` + `Keybind` + `Version = 2` shape the file loader reads) into the TextBox; `Copy` puts the box text on the clipboard; `Paste` reads the clipboard when the executor exposes `getclipboard`/`readclipboard`; `Apply` parses the box JSON, clamps it against `CONFIG_KEYS` (NaN reject, part whitelist, `Enum.KeyCode` validation), then reruns every widget refresher so sliders/toggles/labels snap to the imported state and calls `markDirty`; `Save File`/`Load File` write/read `VoidHide_config.json`. Pasted JSON cannot arm `Enabled`/`AimOn`/`SilentOn` (not in `CONFIG_KEYS`).
- **Widget refresh registry.** `state._ui` (never saved) collects refresh closures: `makeSlider` now takes a state key instead of a value snapshot and registers its own refresher; `makeMiniToggle` registers its refresh; custom button refreshers (`refreshToggle`, `refreshVelocity`, `refreshVertical`, `refreshCamLock`, `refreshDebug`, `rageRefresh`, `refreshTarget`, `refreshAim`, `refreshAimTarget`, `refreshAimPart`, `refreshSilent`, `refreshKeybind`) are registered once in the Cfg block. All call sites pass the key string now.
- **No new flat top-level locals.** Cfg tab code is an IIFE so its widget locals live in their own chunk; independent runtime/UI sections are in `do ... end` blocks. Chunk peak is ~145/200 active locals, with ~55 headroom at debug level 2 / -O0.
- **Preset file shipped.** `VoidHide_config.json` in the project folder (full-rage values: Distance 2e7, Height/HeightJitter 10000, PinRate 0.01, PulseEvery 2000, PulseStay 20, RageLead on, etc.) is what the existing `loadConfig` reads on next start.

### Done in the full-rage pass
- **Silent aim reach uncapped.** `pickSilent` no longer caps candidates at `AimRange = 1000` and no longer requires `visible()` wall check, so targets sitting millions of studs out (or behind map geometry from the camera's POV) are still rewritten by the remote hook and mouse spoof. Silent cache TTL cut 50ms → 20ms and now verifies the cached part's Humanoid is still alive.
- **Silent target priority.** `pickSilent` focuses `RageTarget` while Rage is on, then `AimTarget`, and falls through to the nearest live non-teammate if the focus is dead/unavailable.
- **Full-rage defaults.** `state.Distance` default 5e6 → 2e7 (clamp max); `state.RageAutoSwitch` default false → true, so rage rolls to the next live player on target death (both non-persisted keys except Distance, which only affects fresh configs).
- **Status doc stale lines fixed.** Blink-pass line claiming 0.75–1.25x hidden duration now matches 0.5–1.2x; backlog note that blink still used global `math.random` corrected — global RNG remains only in the Main jitter/rage offsets, blink uses per-character `rng`.

### Done in the manual-blink pass
- **Heavy-tailed hidden duration.** `hiddenMs()` now samples 0.5–1.2x `PulseEvery` with a ~12% chance of a long bait pause (up to ~8s cap); per-character `Random.new` seeded from `tick()`/`os.clock()` instead of shared global `math.random`. Global `math.randomseed` also mixed from clock+tick+time.
- **Clean pin only when forced.** Timer-exposed frames are 25% far decoys (`jitterTick`) and otherwise get random yaw on `RageFace`; forced frames (hold `E` or left-click attack pop) always write exact `rageCFrame(tRoot)` and never decoy/scramble.
- **Hold-to-expose + attack pop.** `BlinkHoldKey` (default `E`) hold exposes clean, release hides immediately; left click while Rage+Blink sets `BlinkPopUntil` to `max(PulseStay, netPing*1000+30)`. Panic clears hold/pop state.

### Done in the blink pass
- **Heartbeat-driven blink (`RagePulse`).** Single Heartbeat loop drives main jitter, pinned rage and blink. Hidden duration randomized (`PulseEvery` ms, 0.5–1.2x after the manual-blink pass; was 0.75–1.25x); expose (`PulseStay` ms) is auto-raised to `netPing + 30ms`. Random initial phase; activation starts hidden. `End` = panic.
- **Position history ring buffer** (`HISTORY`, 30 Heartbeats per player). `historyVelocity` uses a ~0.10s delta and rejects teleports (>800 studs/s); `rageCFrame` lead uses history velocity + ping when `RageLead` is on, falling back to clamped instant velocity.
- **Server-snap detection.** `detectSnap` compares root position to the last written position each Heartbeat; counts in `SNAPS` readout, forces an immediate jitter, and drops an exposed blink back to hidden.
- **Safer defaults / config v2.** Starts disabled; `Enabled`/`AimOn`/`SilentOn` removed from `CONFIG_KEYS` and forced false on load; `RagePulse` defaults on; v1 configs migrate pulse keys to new ms defaults; `Version = 2` saved.
- **Rage team filter.** `sameTeam` uses `AimTeam`; `getTargetRoot` and `pickAliveTarget` skip teammates.
- **Panic/unload (`End`).** Restores metatable (`__namecall` + `__index`), gravity, collision/query, camera, saved CFrame, health; unbinds `VoidHideCamPark`; disconnects history/sample connections; exits all loops via `alive = false`; destroys GUI.

### Jitter / rage (still open)
1. **`RageJitter` per-frame duty cycle** during exposed/non-blink rage (e.g., 60–70% pinned, rest thrown out). Blink already breaks the stream when on.
2. **Underground bias slider** for `FullVertical` (e.g., 70/30 or slider 0–100) — underground beats downward raycasts; sky doesn't.
3. **Non-stationary jitter regime** (Markov: persist regime ~70%, switch ~30%) + per-thread `Random.new()` seeded from `tick()`. Blink already uses per-character `rng`; the Main jitter, `randomBall`/orbit offsets and velocity noise still use global `math.random`.
4. **Asymmetric contact offsets** (front/back/above alternating) instead of symmetric ball; optionally scramble `RageFace` on exposed ticks.
5. **Orbit root-Y randomization** so orbit doesn't average to center (`groundY` raycast is already skipped when `RageVertical == 0`).
6. **Separate keybinds** for rage/aim/silent/panic/menu, and make `BlinkHoldKey` rebindable/persisted. Manual blink pop itself is done.
7. ~~Blink cadence: optional long bait pauses~~ done (~12% heavy tail). Still open: tune the pause rate/curve if HvH testing shows it.

### General
8. Split into modules if the file keeps growing (config / jitter / rage / aim / ui / hooks).
9. Deduplicate toggle-button boilerplate into one `makeToggle` helper.
10. Pull remaining magic numbers into named constants. Chunk peaks around ~145/200 active locals; add new shared state in tables/closures or a fresh `do ... end` block, not flat top-level locals.
11. `makeSlider` label init: call sites pass `state.<key>` at construction so the displayed value is already correct after `loadConfig`; keep that rule for future sliders.

### Aim / silent (deferred)
- Invalidate `pickSilent` cache on death/character removal/large position delta; shorten cache to one frame.
- Keep focus target on `AimRange`/visibility miss; don't return nil for out-of-range focus.
- Bypass `visible()` for silent aim beyond a distance threshold; exclude enemy characters from occlusion? (design decision)
- Backtrack position history for `aimPoint`; reset aim lerp on target switch.

---

## Notes for follow-up agents

- Only edit `voidhide.lua` when the task says to. Otherwise read-only review/advice.
- User's active focus is **jitter + rage jitter**; ignore Aim/Silent unless asked.
- Read the relevant section from the file map above before proposing changes; line ranges shift as the file changes.
- Keep existing style: tabs for indentation, `pcall` around engine calls, named state in `state`, comments explain why not what.
- Do not change user's settings/config format without mention. Current format is **v2**; `Enabled`/`AimOn`/`SilentOn` are intentionally not saved. Any new persisted key needs a `CONFIG_KEYS` entry with clamp range and a default in `state`.
- Luau limit is **200 active locals per function** (the main chunk counts). It is currently around ~145 at peak after the local-budget pass, but keep it that way: new shared state goes inside a table, an existing closure, or a `do ... end` / IIFE block; do not add fresh flat top-level `local` lines. Always test with `luau-compile --null -g2 -O0` (and with a few dummy top-level locals) because default `-O1` folds constants and hides overflows that Roblox Studio/debug builds reject.
- Blink config keys still use the legacy names: `RagePulse` = Blink toggle, `PulseEvery` = hidden ms, `PulseStay` = exposed ms. `BlinkHoldKey`, `BlinkHeld`, `BlinkPopUntil`, `BlinkDecoy` are runtime-only state, not in `CONFIG_KEYS`.
- This status file is a snapshot; update it when a listed item is fixed or a new known issue appears.
