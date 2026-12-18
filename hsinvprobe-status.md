# hsinvprobe — Project Status

Working file: `hsinvprobe.lua` (standalone, no deps)
Platform: Roblox LocalScript, executor context (mobile)
Loadstring: `loadstring(game:HttpGet("https://raw.githubusercontent.com/PersonalQB/voidhide/main/hsinvprobe.lua?v=1"))()`
Status: **pushed to `main` in `62f0484`** — raw verified serving v1.

## What it is

Runtime probe for Hoodside's inventory, which is not replicated as `Tool`s (hsaim v68 `inv` tab shows `no tools replicated` confirms it lives server-side). Does not decompile anything: wraps `__namecall`, records `FireServer` / `InvokeServer` calls (path, method, args, per-path counts, first/last time) and the `InvokeServer` return values, while you open your inventory and equip/switch items. Also snapshots the client-visible places an inventory copy could live:

- `LocalPlayer` children, attributes, `CollectionService` tags
- `Backpack` and `Character` children
- `ReplicatedStorage` children + deep look into top-level names matching inventory-ish words
- visible `PlayerGui` `TextLabel`/`TextButton`/`TextBox` texts grouped by `ScreenGui` (so an item list rendered in UI shows up even if the data store is hidden)
- live `Instance.AttributeChanged` and `ChildAdded` logs on Player / Character / Backpack

## Use

1. Load `hsinvprobe.lua`.
2. In game: open your inventory, then switch/equip an item (and pick up / buy something if you can).
3. Tap `copy` (also writes `hsinvprobe.txt` if `writefile` exists) and paste the report.
4. `snap` forces an immediate snapshot; `close` hides the panel; `END` unloads and restores the hook.

Panel does not need the game paused; snapshots auto-refresh every 2.5s while loaded.

## Report format

```
hsinvprobe report
remotes=12 inventory-ish=5 dropped=0 noise=340 attrsChanged=2 childrenAdded=1
flow: open inventory in game, equip/switch an item, snap, copy

== remotes (inventory-ish first, then by first seen)
  ReplicatedStorage.Inventory.Get  x3  t=1.2..9.4
     t=9.4 InvokeServer [{"...":...}]
     t=9.4 ret={items={...}, slots={...}}
...
== live changes
  t=9.1 attr Player Inventory={"...":...}
  t=9.2 Char + ItemModel:Model
== snapshot t=9.5
  Player children: ...
  Player attrs: ...
  RS candidate ...
  PlayerGui visible texts=14 (showing 14)
     [InventoryGui] TextLabel: AK-47
...
```

## Good

- Forward FIRST, then record: the hook never changes what the game's remote call returns or when it returns (`InvokeServer` preserves all return values via `table.pack`/`table.unpack`), and recording is wrapped in `pcall` so a formatter bug cannot break `FireServer`.
- Recorder is namecall-free (path = `.Parent`/`.Name` property walk, formatter = `typeof`/properties/table pairs), so it cannot clobber the thread namecall method.
- `Track`/`Aim`/`Ping`/`Heartbeat` remote leaves are counted only (`noise=`), never sampled; caps: 80 distinct remotes, 6/2 arg samples, 5/2 return samples, 40 attribute/child log entries, 80 UI labels, 4000 descendant walk.
- If another hook (hsaim) wraps on top, unload only restores `__namecall` when ours is still the top wrapper, so the chain is not broken.
- Report capped at 16k chars; copy tries `setclipboard`/`toclipboard`/`writeclipboard`.

## Bad / known issues

- Only `FireServer`/`InvokeServer` are hooked. Server→client pushes (`RemoteEvent.OnClientEvent` / `RemoteFunction.OnClientInvoke`) and `GetAttribute` reads are not intercepted; a game that pushes inventory only via `OnClientEvent` will show only its UI texts / attribute changes, not the payload.
- Inventory data read from `ModuleScript`s or `_G`/shared tables is not visible to the probe; only replication containers and rendered UI labels are.
- `PlayerGui` snapshot only records currently visible text; an inventory UI that keeps labels `Visible=false` while closed shows nothing (open it before `copy`).
- Attribute snapshot key readback uses string keys only; Roblox attribute names are always strings so that is fine.
- `attrLog` connections from old characters stay connected after respawn (harmless, capped log).
- `Instance.AttributeChanged` does not fire for attributes set before load and not re-set later; the snapshot attrs line covers current values.
- Needs `getrawmetatable` + `setreadonly` + `getnamecallmethod`; without them `hook=false`, remote section stays empty and only the snapshot works.
- If hsaim is loaded, both wrap `__namecall`; that is fine while both are loaded, but unload hsaim first if you want the probe's hook definitely back on top.

## Next step

Read the report, find which remote returns the inventory (or which container holds it), then extend hsaim's `inv` tab with a reader for that source (RemoteFunction call on refresh, attribute/container scan) instead of guessing folder names.

## Notes

- Companion tools: `hsprobe.lua` (counters), `hsshotdump.lua` (shot timeline), `hsdump.lua`, `hsgrep.lua`.
- `hsaim-status.md` — `inv` tab (v68) live result: Hoodside hides inventory server-side, shows `no tools replicated`.
