# hsitemdump — Project Status

Working file: `hsitemdump.lua` (standalone, no deps)
Platform: Roblox LocalScript, executor context (mobile)
Loadstring: `loadstring(game:HttpGet("https://raw.githubusercontent.com/PersonalQB/voidhide/main/hsitemdump.lua?v=1"))()`
Status: **pushed to `main` in `144987a`** — raw `main/hsitemdump.lua` verified serving v1 (36985 bytes, `[hsitemdump] v1 loaded`).

## What it is

Runtime probe for world pickups so the item ESP (`hsaim` v73 Item ESP) can be matched to what a dropped/collectable item actually looks like. Does not decompile anything.

While loaded it records:

1. **Near items** — every 0.4s BFS over workspace (depth 3, 900 nodes) finds non-Humanoid, non-vehicle `Model`/`Tool`/`Accessory` within 55 studs of the player's HRP that looks item-ish (catalog name from `ToolModels`/`WeaponModels`/`MeleeModels`/`GoodsModels`/`FishModels`, any attribute, `ProximityPrompt`/`ClickDetector` descendant, `Tool`/`Accessory`, or under a loot-ish folder). Each gets a full hierarchy dump at first sight (depth 4, 90 nodes, attrs + BasePart pos/size/transparency/collide/anchored + prompt/tool/mesh/decal props). New items are dumped as they enter range.
2. **Picked up** — when a tracked near item is no longer in workspace (destroyed or reparented out) within 22 studs of the player, its cached dump is saved as a pickup entry; later correlated (±3s) with a carried push that gained a slot. Deduped per path for 5s.
3. **Carried pushes** — listens to `ReplicatedStorage.Remotes.Data.OnClientEvent("carried", payload)`; flattens `e1..e3`, `b1..bN` and `payload.backpack[n]`, diffs slots by key/kind/id/seq/qty/ammo/dur/hp and logs `+ NEW` / `~ CHANGED` / `- REMOVED` with every scalar field. First push is a `baseline`.
4. **Prompt interactions** — `ProximityPromptService.PromptButtonHoldBegan` logs the prompt path, `ActionText`, `ObjectText`, `HoldDuration`, `MaxActivationDistance`, key, attrs.
5. **Remotes** — `__namecall` hook logs `FireServer` / `InvokeServer` path, method, args, first 3 caller frames; forward-first, namecall-free recorder (`Track`/`Aim`/`Ping`/`Heartbeat` leaves counted as noise only).
6. **Near player now** — report includes current near items (closest 12) with full dumps, so copying while standing next to an item already answers what it is.

## Use

1. Load `hsitemdump.lua` (needs `writefile`/clipboard or just the panel).
2. Stand next to an item (it shows in the panel), walk over / tap it to collect it.
3. Repeat for a couple of different pickups (weapon, goods, car if cars are picked up too).
4. Tap `copy` (`hsitemdump.txt` written too) and paste the report.
5. `clear` wipes logs (keeps last carried as diff baseline); `close` hides panel; `END` unloads and restores the namecall hook.

## Report format

```
hsitemdump report
t=12.4 near=2 picked=1 carriedPushes=2 carriedTotal=2 prompts=1 remotes=5 noise=90 hook=true carriedHook=true catalog=N carCatalog=M
== picked up (vanished near player) (1)
  #1 t=9.80 dist=3.1 Workspace.Drops.sack_3  -> carried push #2 (dt=0.20s)
      sack_3 [Model]  attrs{...}
        Mesh [MeshPart]  pos=(...) size=(...) ...
        Prompt [ProximityPrompt]  action="Recoger" object="..." hold=0.2 maxDist=8 ...
== carried pushes (2)
  push #2 t=10.00 size=14 used=4
    + NEW     b5: key="sack", kind="goods", qty=1, id="...", seq=7
== prompt interactions (1)
== remotes FireServer/InvokeServer (last 5, noise skipped 90)
== near player now (2)
```

## Good

- Forward-first namecall hook (`InvokeServer` preserves all returns via `table.pack`/`table.unpack`), recorder pcall'd and namecall-free; restores on unload or replaces old instance on reload.
- Bounded: near 40/scan, dumps 90 nodes/4 deep, picked 24, pushes 24, prompts 20, remotes 80, report 30k chars.
- Cars excluded from item tracking via `VehicleSeat` descendant + `CarBodies` name catalog; characters excluded via `Humanoid`.
- Diff-based carried log only prints changed slots after the baseline.

## Bad / known issues

- If pickup removes only a child part / swaps mesh rather than removing the model, pick detection misses; carried push diff still shows the gained item's key/kind/qty/etc.
- Reparented items that leave workspace also count as picked (intended: backpack/reparent pickup).
- If the server never pushes `carried` on pickup (carried only updates on inventory ops), only the world-side dump + remote log show what happened.
- `ProximityPromptService.PromptButtonHoldBegan` does not cover ClickDetector/touch-only pickups.
- Non-proximity prompt "E to pick up" custom UIs may not appear in prompts section; the remote log should still catch the interaction call.
- Detection depends on item-ish filter; a pickup named generically with no attrs/prompt/parent folder is only visible via carried push / remotes.
- `debug.info` sources are executor-formatted hints.
