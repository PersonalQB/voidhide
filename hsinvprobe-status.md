# hsinvprobe — Project Status

Working file: `hsinvprobe.lua` (standalone, no deps)
Platform: Roblox LocalScript, executor context (mobile)
Loadstring: `loadstring(game:HttpGet("https://raw.githubusercontent.com/PersonalQB/voidhide/main/hsinvprobe.lua?v=5"))()`
Status: **pushed to `main` in `383c947`** — raw `main/hsinvprobe.lua` verified serving v5 (34824 bytes, `[hsinvprobe] v5 loaded`). v5 adds `RemoteEvent.OnClientEvent` listeners (server→client pushes such as inventory state; generic `Event` buses treated like `Request` with an op list) and a `Screens` GUI node dump (slot frames, image ids, buttons). v4 fixed the snapshot throw; v3 auto-replaced older instances.

## What it is

Runtime probe for Hoodside's inventory, which is not replicated as `Tool`s (hsaim v68 `inv` tab shows `no tools replicated`). Does not decompile anything. v5: connects `OnClientEvent` on every `RemoteEvent`/`UnreliableRemoteEvent` under `ReplicatedStorage` (cap 200; listener is additive, game handlers untouched) and records path, count and args samples; a generic `Event` bus gets 20 samples and an `ops:` list from `args[1]` just like `Request`. Snapshot adds a `Screens` GUI node dump: every shown `Frame`/`ImageLabel`/`ImageButton`/`ViewportFrame`/`TextButton` under the `Screens` ScreenGui with relative path, instance name, numeric image asset id and button text (cap 140). v4: `isShown` no longer walks `.Visible` past `ScreenGui` onto `PlayerGui` (that threw on every snapshot in v2/v3, leaving `snapshot: none yet`); snapshot errors are captured by `takeSnapSafe` and shown in the report as `== snapshot FAILED: <err>`. v3: if `getgenv().hsinvprobe_loaded` is set, the new load calls the previous instance's `getgenv().hsinvprobe_unload()` and continues, instead of returning `already loaded` and leaving the stale panel on screen. v2 additions after the first report:

- **`Remotes.Request` treated as the op protocol**: every `InvokeServer`/`FireServer` on a remote whose leaf is `Request` gets up to 24 arg samples and 12 return samples (full formatter: tables 4 deep, 20 keys/entries, strings 100 chars), an aggregated op list (`args[1]` -> count), and the first caller stack frames (`debug.info` `"sl"`, 3 frames).
- **Active-GUI snapshot fixed**: only instances whose whole Visible chain up to an `Enabled` ScreenGui is true are collected, so hidden HUD labels no longer eat the cap; every active ScreenGui is listed with its descendant count; labels include their instance `Name`; visible GUI instance attributes are captured (slot/item data often sits in attributes on frames); `TextLabel`/`TextButton`/`TextBox` text capped at 250 rows, GUI attrs at 60, 6000-descendant walk.
- Still snapshots `LocalPlayer` children/attributes/tags, `Backpack`, `Character`, `ReplicatedStorage` children + inventory-ish folders, live `AttributeChanged`/`ChildAdded` logs.

## Use

1. Load `hsinvprobe.lua` (v5; it auto-replaces any older instance).
2. In game: open **MOCHILA**, tap an item (e.g. GLOCK) so its details show, leave MOCHILA open; then equip/unequip or drop one item once so the server pushes updated state.
3. Tap `copy` **while MOCHILA is still open** (copy takes a fresh snapshot first, then builds the report and writes `hsinvprobe.txt`).
4. Paste the report against the commit-pinned URL if `main` raw is still caching the previous version.

`snap` forces a snapshot without copying; `close` hides the panel; `END` unloads and restores the hook (only if ours is still the top `__namecall` wrapper).

## First Hoodside result (v1 report, 2026-12-17)

- Inventory remote protocol: **`Ugc.ReplicatedStorage.Remotes.Request:InvokeServer(op, payload)`**. Observed: `["inv.drop", {from="e2"}]` -> `{ok=true}`. Weapon equip uses `WeaponRemotes.Select` (`["e3"]` equip, `[]` unequip) + `Char.WeaponId="glock"`, `Player.HeldSlot="e3"` attributes and a `Weapon:Model` child under `Character`. Opening inventory did not fire a `Request` in that session.
- No `Tool`s in `Backpack` / `Character`; Player attributes had no inventory (`BoostEnds`, `BoostX`, `CombatUntil`, `HomeDoor`, `HomeId`, `InCity`, `Loaded`, `ProtectedUntil`, `RepLevel`, `Zone`).
- `ReplicatedStorage` top-level: `Shared`, `GlockAssets`, `WeaponAssets`, `MeleeAssets`, `GoodsModels`, `CarBodies`, `Remotes`, `WeaponModels`, `WeaponRemotes`, `MeleeModels`, `ToolModels` (`cana_*`, `diablito*`, ...), `FishModels`, `LaundryLook`, `DefaultChatSystemChatEvents`, `MapData`.
- `WeaponRemotes` children: `Track`, `Spin`, `AimSync`, `Select`, `Hurt`, `Reload`, `ShotFx`, `HitBlocked`, `HitConfirm`, `Fire`, ...
- UI is Spanish: modal menu `MainMenu` (`🎒 MOCHILA`, `TRABAJOS`, `TIENDA`, `CREW`, ...), hotbar in `Hud` (slots `1`..`4`, `Puños`, `×5`, `Monstro`, `+2`), `HudTop` money, `Waypoints`, etc. v1 snapshot had zero `MOCHILA` labels (taken 12s after the drop, with the panel closed, and the 80-label cap was eaten by always-on HUD).

## Second report (still v1 output, 2026-12-17)

Tells that the panel is still old v1: body line says `open inventory + equip item, then copy`; v2+ says `open MOCHILA, keep it open, tap copy`. Load v3 by running the loadstring again (it now replaces the old instance itself) and check the print says `[hsinvprobe] v3 loaded`.

The copied report had v1's `flow:` line and no `active ScreenGuis:` / `GUI instance attrs:` sections: the old v1 instance was still loaded, so the v2 loadstring hit `already loaded` and returned. Content still useful:

- `Request:InvokeServer("inv.equip", {from="b3"})` -> `{ok=true}`. Slots are `e1..` (hotbar) and `b1..` (bag/backpack); `from="b3"` = backpack slot 3.
- MOCHILA lives under ScreenGui **`Screens`**: labels `🎒 MOCHILA`, `5/14` (used/capacity), counts `×5`, `×2`, `+1`, ` 50`, and the empty-selection hint `No llevas nada encima` ("you're not carrying anything on you"). Item names are not plain TextLabel text — likely ImageLabels/ViewportFrames + attributes, which v2's GUI attr dump / instance names and active-screen list cover.
- Still no inventory in Player attributes, no Backpack tools, no ChildAdded/AttributeChanged during the run.

## Third report (v3, 2026-12-17)

- New `flow:` line and `at ...Presence:17` stack lines prove v3 ran; remote hook works. Only `Remotes.Event` "here" was seen (no `inv.*` in this run).
- `snapshot: none yet`: the v2/v3 snapshot threw inside `pcall(takeSnap)` because `isShown` kept walking up to `PlayerGui` and read `.Visible` (PlayerGui has no Visible property). Fixed in v4 (`takeSnapSafe` + report `== snapshot FAILED:` line if anything else throws).

## Fourth report (v4, 2026-12-17) — snapshot works

- Selected GLOCK item in MOCHILA renders as plain labels under `Screens`: `Title: GLOCK`, `Descripcion: La de siempre: ligera, fiable y con un cargador generoso`, and stat rows `Daño: 16`, `Cadencia: 300 por minuto`, `Cargador: 1/17`, `Alcance: 67 studs`, `Munición: Munición ligera`, `Durabilidad: 144/200`; buttons `SOLTAR`, `DESEQUIPAR`. The grid itself (counts `5/14`, `×5`, `×2`, `+1`) is not in text labels -> images/frames, hence the v5 `Screens` node dump.
- `Hud` hotbar frames have only `Key` attrs (`fists` 1, `e1` 2, `e2` 3, `e3` 4) and `e2/Tarjeta/Vida` has `Max=200, Vertical=true`; no item-id attributes anywhere in the active GUI.
- Active ScreenGuis: `Screens:87`, `Hud:139`, `MainMenu:203`, `ContrabandKeypad:133`, ... ; no new `inv.*` request fired by opening MOCHILA or selecting the item.
- No `OnClientEvent` capture existed in v4; inventory state from the server likely arrives there (or only the item definition lives in memory). v5 listens.

## Fifth report (v5, 2026-12-18) - inventory source found

- **Server pushes inventory via `Ugc.ReplicatedStorage.Remotes.Data:OnClientEvent("carried", payload)`** after an inventory action (`inv.move {to="b3", from="e2"}` -> `{ok=true}` at t=18.69; `Remotes.Data` "carried" arrived at t=18.66).
- Payload shape: `{size=14, e1={key="monstro", id="e412...", kind="tool", seq=14, qty=5}, e2={key="monstro", id="cb0a...", qty=2, seq=28, kind="tool"}, backpack={1={key="bike", qty=1, id="9b9e...", kind="car", hp=360, seq=2}, 2={key="compact", qty=1, id="f17a...", kind="car", hp=1200, seq=22}, 3={qty=1, dur=144, kind="weapon", id="3927...", ammo=1, seq=26, key="glock"}, 4=false, ..., 14=false}}`.
- Slots are `e1..e3` (hotbar/equip, matching `Hotbar/fists,e1,e2,e3`) and `b1..b14` (backpack). `size` is capacity; UI header `5/14`; counts `×5`, `×2`, `+1`; car `Vida` bars `Max=360`/`1200`; weapon `Vida` `Max=200` (durability).
- Screens GUI nodes confirm slot tree: `Screens/inventory/Content/Items/{b1,b2,b3,e1,e2,...}` with `Art` ImageLabels and optional `Vida`/`Tecla` children. Opening MOCHILA alone still sends no request; only an equip/move/drop triggers the server push.
- Other incoming: `Remotes.Event("here")` presence noise, `Remotes.World` world FX (`sfx`, `punch`, `glass`, `punchHit`, `robbery`).
- **Action taken:** `hsaim.lua` v69 (local only, not pushed) now listens to `Remotes.Data.OnClientEvent("carried", ...)` and renders the hoodside inventory in the `inv` tab.

## What v2 should answer

- Op names and payload shapes for inventory read/browse/use/move (`inv.*`) and the caller script:line (`at ...`).
- Whether the inventory screen's contents are `TextLabel`s, `ImageLabel`s with attributes, or nothing textual — the active-GUI label/attr dump taken while MOCHILA is open.
- If no read op ever fires and the UI has no readable text/attrs, the next step is a different source (UI scraping by slot images, or hooking the `Request` response for `inv.*` during a reload/rejoin).

## Good

- Forward FIRST, then record: the hook never changes what the game's remote call returns or when it returns (`InvokeServer` preserves all return values via `table.pack`/`table.unpack`); recording is `pcall`'d so a formatter bug cannot break `FireServer`.
- Recorder is namecall-free (path = `.Parent`/`.Name` property walk, formatter = `typeof`/properties/table pairs, stack = `debug.info`), so it cannot clobber the thread namecall method.
- `Track`/`Aim`/`Ping`/`Heartbeat` remote leaves are counted only (`noise=`), never sampled; caps: 80 distinct remotes, 24/6/2 arg samples, 12/5/2 return samples, 40 attribute/child log entries, 24 active screens, 250 UI labels, 60 GUI attrs, 6000 descendant walk per snapshot (every 2.5s).
- Only UI-class instances (`Frame`, `ImageLabel`, `ImageButton`, `TextLabel`, `TextButton`, `TextBox`, `ViewportFrame`, `ScrollingFrame`, `CanvasGroup`) are attribute-scanned, max 900 reads per snapshot.
- Unload only restores `__namecall` when ours is still the top wrapper, so a nested hsaim hook is not broken.
- Report capped at 24k chars; copy tries `setclipboard`/`toclipboard`/`writeclipboard`.

## Bad / known issues

- Only `FireServer`/`InvokeServer` are hooked. Server→client pushes (`RemoteEvent.OnClientEvent` / `RemoteFunction.OnClientInvoke`) and `GetAttribute` reads are not intercepted; a game that pushes inventory only via `OnClientEvent` will show only its UI texts / attribute changes, not the payload.
- Inventory data held in `ModuleScript` memory / `_G` / private locals is invisible; only replication containers, remote traffic and rendered UI are captured.
- `ops` aggregates `args[1]` for every remote with a string first arg (e.g. `WeaponRemotes.Select` shows `e3 x1`); read Request rows for `inv.*`.
- GUI attrs scan skips non-UI classes and hidden instances; a slot stored in a hidden template or a `Folder` inside PlayerGui is not dumped.
- `attrLog` connections from old characters stay connected after respawn (harmless, capped log).
- Needs `getrawmetatable` + `setreadonly` + `getnamecallmethod`; without them `hook=false`, remote section stays empty and only the snapshot works.
- If hsaim is loaded, both wrap `__namecall`; fine while both are loaded, but unload hsaim first if you want the probe's hook definitely back on top.

## Notes

- Companion tools: `hsprobe.lua` (counters), `hsshotdump.lua` (shot timeline), `hsdump.lua`, `hsgrep.lua`.
- `hsaim-status.md` — `inv` tab (v68) live result: Hoodside hides inventory server-side, shows `no tools replicated`.
