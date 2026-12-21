# CustomUI

CustomUI is a modular Return of Reckoning addon that replaces and enhances stock UI components behind a single settings surface and slash-command workflow.

**Version:** CustomUI `1.4.29` (see `CustomUI.Version` / `CustomUI.mod`). One addon-level semver (not per-component); the active profile also stores `CustomUI.Settings.version` on init. Settings UI is included in the same AddOn (`Source/SettingsWindow/`).

**1.4.29**

- Play feels smoother. Session XP and Renown tracking no longer hitch the game with a periodic disk save.
- After a crash and relog, Rank and Renown badge tooltips keep session XP and Renown per-hour rates accurate.

**1.4.28**

- Hostile TargetWindow shows your boss threat percent on the portrait (AggroMeter `NPC_AGGRO:` feed). Toggles: `/cui` → Target → **Aggro Badge** / **Aggro Warning**.
- LibPerf trails skip idle frames, and CustomUI no longer raises a saved `/libperf` threshold to 250 ms on load.
- Session XP/RP tooltips keep totals in memory during play. `ModulesSaveSettings` runs on arm, logout, and `/reloadui`, not on the 60-second XP/renown path.

**1.4.27**

- AutoFPS is gone on the 64-bit client. Travel contested coloring no longer needs the SoR addon. QoL AutoPotion, mouseover renown, session RP/XP restore fixes, and SCT combat-chat gap-fill.

**1.4.26**

- Zone Quests auto HUD-tracks and map-pins quests for your current zone. Opt-in under /cui, QoL; only clears tracks/pins it set.
- Rank and Renown badge tooltips show session XP/RP gained and per-hour rates (carry across `/reload`, reset on logout).

**1.4.25**

- Licensing cleanup: an unused image that shipped with the addon was removed. The game image on the SmartAssist button belongs to its owners and is not part of this addon's license.

**1.4.24**

- SmartAssist is smoother in a full warband fight. Someone who leaves your party or warband is no longer kept as the assist target, and turning SmartAssist off does not stop other addons that show group combat stats.
- Travel is a compact flight-master list with pairing tabs. Turn it on under /cui, QoL. /cuitravel only opens while you are talking to a flight master.
- Right-click your portrait in a party to form a warband, leave the group, or make yourself the main assist.
- Your health on party and warband frames stays in step with your character, instead of lagging behind the rest of the group.
- Reloading the UI brings your pet's ability bar back when you have a pet out and the pet frame is turned on.

## License

CustomUI is released under the MIT license. Copyright (c) 2026 Talladego. See [LICENSE](LICENSE).

Game-client assets are the property of their owners and are not covered by that license. This addon includes one:

- `Source/Components/SmartAssist/media/archetype_rangeddpsbow_unshakablefocus_disabled.dds` (the grey SmartAssist button image)

## Documentation

**This README is the architecture and conventions reference.** Runtime backlog and validation checklists live in [TODO.md](TODO.md). Settings-window XML/layout pitfalls live in [Source/SettingsWindow/README.md](Source/SettingsWindow/README.md); settings-specific backlog in [Source/SettingsWindow/TODO.md](Source/SettingsWindow/TODO.md).

| Document | Purpose |
|----------|---------|
| [README.md](README.md) | Architecture, components, conventions, runtime usage |
| [TODO.md](TODO.md) | Open issues, in-game validation, optional follow-ups |
| [guard_whitelist.csv](guard_whitelist.csv) | Guard / Save Da Runts ability IDs (ingested into `DefaultWhitelistAbility`) |
| [Source/SettingsWindow/README.md](Source/SettingsWindow/README.md) | Settings UI — tab layout, XML pitfalls, diagnostics |
| [Source/SettingsWindow/TODO.md](Source/SettingsWindow/TODO.md) | Settings UI backlog |

## Installation

From this repo, deploy runtime files only (mirrors StockPiler3):

```powershell
.\tools\deploy.ps1
```

That copies `CustomUI.mod` + `Source\` to `Interface\AddOns\CustomUI\`, prunes docs / `.git` / editor clutter from the destination, and **removes** any legacy sibling `Interface\AddOns\CustomUISettingsWindow\` folder (settings are now inside CustomUI). Use `-WhatIf` to preview; override with `-AddOnsRoot "D:\Games\...\Interface\AddOns"`.

Manual install: place **CustomUI** only under the game’s `Interface\AddOns\` (`CustomUI.mod` + `Source\`). You must **delete** any leftover `Interface\AddOns\CustomUISettingsWindow` folder — that old addon still defines and `CreateWindow`s `CustomUISettingsWindowTabbed`, so both copies load and fight. Reload UI (`/reloadui`).

Optional: enable **LibPerf** for frametime hitch breadcrumbs (`/libperf CustomUI on 250` → `logs/libperf_CustomUI.log`).

## What this addon does

- Registers modular components under one addon namespace.
- Lets you enable/disable components at runtime via the settings window (`/cui`) or slash commands.
- Hides the corresponding stock window when a CustomUI replacement is enabled; restores it on disable.
- Provides shared subsystems (buff tracking, unit frames) reused across multiple components.
- Keeps component lifecycle handling (initialize/enable/disable/shutdown) consistent.
- On load (and `/customui status`), prints a colored `[CustomUI]` chat banner with version, enabled count, and a per-component enable/disable list (`PrintStatusMessage` / `PrintComponentStatuses`).

## Components

| Component | Replaces | Status |
|---|---|---|
| `PlayerStatusWindow` | `ea_playerstatuswindow` | ✅ Implemented, `DefaultEnabled = false` — portrait badges (career / rank / renown / influence), stock XP·RP·PQ influence bar hide when matching badges are on |
| `TargetWindow` | `ea_targetwindow` (hostile + friendly slots) | ✅ Implemented, `DefaultEnabled = false` — HP% overlay; optional LibQuery renown badge on player targets; hostile boss aggro % badge on the portrait |
| `PlayerPetWindow` | `PetHealthWindow` in `ea_careerresourceswindow` | ✅ Implemented helper component, not registered separately in `/customui components` |
| `GroupWindow` | `ea_groupwindow` | ✅ Implemented, `DefaultEnabled = false` — optional LibQuery renown badge on member portraits |
| `TargetHUD` | — (world-attached HUDs: hostile, friendly, and self) | ✅ Implemented, `DefaultEnabled = false` — HP% on `HealthBarBarText`; player names show `Name (level/renown)` |
| `UnitFrames` | BattlegroupHUD + FloatingScenarioGroup scenario roster frames | ✅ Implemented, `DefaultEnabled = false` |
| `GroupIcons` | — (career icons on world objects for party / warband / scenario members) | ✅ Implemented, enabled by default on a fresh profile |
| `SCT` | `easystem_eventtext` combat/point-gain floating text | ✅ Complete, `DefaultEnabled = false` |
| `KillTracker` | — (RvR Order/Destruction kill feed) | ✅ Implemented, `DefaultEnabled = false`; `/cui` → **Kills** tab |
| `SmartAssist` | — (scenario + party/warband `/assist` macro by KillDamage → Deathblows → Total Damage) | ✅ Implemented; `/cui` → **Assist** tab — enable creates macro, disable removes it from bars; party/warband uses GRP_STATS (own cache, not RoRGroupScoreboard) |
| `QoL` | — (RedAlert, AutoSurrender, RezzAccept, AutoSellTrash, BattleFatigueHeal, Travel, Zone Quests, AltTracker, mute button click sound, cast on button down, one-click ground targets) | ✅ Implemented, `DefaultEnabled = false`; `/cui` → **QoL** tab |
| `MacroWindow` | `EA_Window_Macro` | ✅ Implemented, `DefaultEnabled = false`; `/cui` → **QoL** tab — larger movable editor, paged icons (~25k, scanned across frames), Delete clears via `SetMacroData`; disable `bigger_macrowindow` / `MacroIcons` while enabled |

All registered components default to **disabled** except `GroupIcons`, which currently omits `DefaultEnabled = false` and therefore comes up enabled on a fresh profile. `PlayerPetWindow` is shipped and has full lifecycle code, but it is still owned through `PlayerStatusWindow` rather than being registered as a separate top-level component.

### PlayerStatus portrait badges

Portrait chrome (career icon TL, rank BL, influence BC, renown BR) is shared via `PortraitCareerBadge.lua`. Influence tracking lives in `PortraitInfluenceTrack.lua` (Current Area / manual live event; no modified EA_ObjectiveTrackers required). Rank and Renown badge tooltips also show session XP/RP gained and per-hour rates (`ProgressSessionStats.lua`; survives `/reload`, clears on logout). Session totals stay in memory during play. `ModulesSaveSettings` runs on arm, logout, and `/reloadui`, not on the 60-second XP/renown path.

### TargetWindow / GroupWindow renown badge

Friendly/hostile target frames and Group member portraits can show a renown rank badge opposite the career-rank corner (group / friendly target: BR; hostile target: BL). Rank comes from optional **LibQuery** (`GetCharacterRenownRank` → waremu GraphQL `character.renownRank` via `libquery_worker`); without LibQuery or the worker the badge stays hidden. A cache hit is not refetched. While a lookup for the same player is still in flight, the last shown rank stays up instead of clearing on each resync. Session-only in-memory cache (no SavedVariables). The stock **mouseover** tooltip also requests the same cache and paints `level/renown` on the rank circle for player hovers. Toggle under `/cui` → Target / Group → **Renown Badge**.

Hostile bosses (Champion/Hero/Lord) reuse the server `NPC_AGGRO:` channel-9 JSON (same feed as AggroMeter). When the packet `oid` matches the live hostile target and is fresh (3s), your threat as a percent of the top holder (same ratio AggroMeter uses) is drawn on a portrait badge at the hostile target window top-left. The badge shows the percent (`87%`) color-coded by role: non-tanks go green → yellow → orange → red as threat climbs; tanks use the reverse so holding top stays green. Hover shows the top hate holder. Center-screen warnings are role-aware via `CustomUI.Archetypes`: non-tanks see **You have aggro** on becoming top; tanks see **Aggro lost: name** when they drop off top. Toggles: `/cui` → Target → **Aggro Badge** / **Aggro Warning**. `ror_PacketHandling` is exclusive, so CustomUI chain-wraps an existing `NPC_AGGRO:` owner (AggroMeter) instead of replacing it. The world TargetHUD is a poor surface for this readout because tall bosses push the overlay off-screen.

| Badge | Shows | Yellow nag (left) | Hides stock bar when badge on |
|-------|--------|-------------------|-------------------------------|
| Career | Career icon | — | — |
| Rank | Career rank | Unspent career advance points | `XpBarWindow` |
| Renown | Renown rank | Unspent renown points | `RpBarWindow` |
| Influence | Tier count 0–3 (or `-`) | Unclaimed rewards for tracked area/event | PQ **Influence bar only** (objectives stay) |

Live-event **unclaimed** = threshold met and no `purchased` record; NPC open is authoritative for claim flags; `SelectEventRewards` is hooked so claims update immediately. Stock bar hide is owned by `StockProgressBars.lua` and only while PlayerStatus is enabled.

### QoL (Auto Potion)

Opt in under `/cui` → **QoL** → Auto Potion. Disable standalone AutoPot to avoid competing requests. Crafted instant heals and heals over time share a cooldown; currency heals have a separate one.

Auto Potion rechecks health, AP and bags when the global cooldown clears. It saves heals for substantial losses, acts sooner under burst damage and prefers instant healing in emergencies. Shields require recent incoming damage. AP normally needs recent spending and 15% AP or less; a low-AP ability error or the Flee override raises that limit to 35%. Healing takes priority.

With decision logging enabled, search `logs/uilog.log` for `[AutoPotion]`. `fire` means a request was sent, `confirm` means the game reported a cooldown in that family, and `idle` lists blocking cooldowns in seconds. Run `lua tests/auto_potion.lua` from the repo root for offline Lua 5.1 checks.

### QoL (AutoSurrender)

Scenario auto-surrender: server rejects votes on a **lead or tie** (“winning”). AutoSurrender treats score `>=` as winning and only resumes deferred attempts when **strictly behind**. Kill-leader rule cannot start a vote while tied/ahead. Settings: enable, status chat, kill rule, score deficit, pre-start retry.

### QoL (Travel)

Compact flight-master destination list with pairing tabs (GvD / EvC / HEvDE / LotD), contested coloring, and cost. Opt-in under `/cui` → **QoL** → Travel; replaces the stock parchment map while enabled. Disable the standalone **TravelAddon** addon to avoid a double hook. Slash: `/cuitravel`.

### QoL (Zone Quests)

When enabled, quests whose `zones[]` include the player's current zone are map-pinned and HUD-tracked (incomplete first; stock 10-track cap). Manual tracks/pins are left alone; disabling only clears ids this feature set. Opt-in under `/cui` → **QoL** → Zone Quests.

### KillTracker (RvR kill feed)

Enriched Order/Destruction kill lines from the Combat TextLog (`RVR_KILLS_ORDER` / `RVR_KILLS_DESTRUCTION`). Primary output is a transparent, click-through LayoutEditor feed; stock chat filters are left alone unless legacy chat rewrite is enabled in code (`replaceChatKills`, off by default).

**Module split** (`Source/Components/KillTracker/`):

| File | Role |
|------|------|
| `KillTrackerController.lua` | Component adapter, settings, world events, `ProcessKillLine` |
| `KillTrackerCapture.lua` | Combat TextLog listener (`TextLogGetUpdateEventId`) |
| `KillTrackerParser.lua` | Parse stock kill grammar into `{ killer, victim, ability, zone, … }` |
| `KillTrackerSession.lua` | Dual kill/death bags + career/ability icon resolution (open-world RvR vs scenario/siege) |
| `KillTrackerFormat.lua` | Shared row/chat model, realm colors, local-zone tint (`FixString` wstring compare) |
| `KillTrackerWindow.lua` + `View/KillTracker.xml` | Feed UI (`CustomUIKillTrackerWindow`), row template, expiry/removal |
| `KillTrackerChat.lua` | Optional chat rewrite hook + custom TextLog filters (legacy, off by default) |

**Feed row layout:** `[killerIcon] Killer[k] killed [victimIcon] Victim[d] with [abilityIcon] Ability in Zone` — connector words stay white; ability names gold; zone name green when it matches the player's current area (cmap-style `GameData.Player.area.name` / zone / `MapGetPlayerLocationMaps`). Open-world RvR only; scenario and city siege omit the zone suffix.

**Counts:** `[N]` brackets are combat-log tallies only (not Scenario Summary). RvR bag persists across zone loads; scenario/siege bag resets on `SCENARIO_BEGIN` (and on `LOADING_END` for city siege / missed begin / `PRE_MODE` rematch). After `POST_MODE` / `SCENARIO_END` the bag is kept for the scoreboard, then cleared on leave. Focus changes announce on System General.

**Settings:** `/cui` → **Kills** tab (`CustomUISettingsWindowTabKillTracker.*`) — enable, chat font, visible time (1–5 min), max rows, career/ability icons, kill/death counts, zone suffix toggle.

**Diagnostics:** `CustomUI.KillTracker.DebugZone = true` logs local-zone match decisions to chat/`uilog.log`.

### GroupIcons (world markers)

Controller helpers live in `GroupIconsController.lua` (lifecycle/event hub), `GroupIconsSpatialProbe.lua`, `GroupIconsOutsiderTracker.lua`, `GroupIconsRoster.lua`, and `GroupIconsWarbandLeaders.lua` (friendly warband-leader name cache for crown sizing); `View/GroupIcons.xml` defines the `CustomUIGroupIcon` template plus **`CustomUIGroupIconsDriver`** (hosts `OnUpdate`, parent `Root`, 1×1) and **`CustomUIGroupIconsWorldProbe`** (position probe for outsider validation).

- **Roster grid**: up to 6 parties × 6 members (`CustomUIGroupIcon_<party>_<member>`). Scenario mode with the scenario toggle ON fills slots from `GameData.GetScenarioPlayerGroups()` (`sgroupindex` / `sgroupslotnum`). Open-world warband uses `GetBattlegroupMemberData` with optional `PartyUtils.GetWarbandMember` hydration. Party-only uses row 1 via `PartyUtils.GetPartyMember` when available.
- **Live `worldObjNum` rule**: an icon attaches only when the current refresh yields a non-zero entity id from party/warband/scenario row data. Cached ids refresh `LearnKnown` / sticky maps but are **not** used alone for attach (invalid ids tend to snap UI to the screen origin).
- **Outsiders**: `PLAYER_TARGET_UPDATED` for hostile / friendly / mouseover classifications is queued and resolved next `OnUpdate` after stock TargetInfo updates. Non-roster players get realm-colored rings attached with **`AttachWindowToWorldObject`** (same as roster). The invisible probe runs on **`c_OUTSIDER_PROBE_INTERVAL`** (~5 Hz) with **`MoveWindowToWorldObject(probe, wid)` only** — to detect dead/unloaded entities and untrack; icon windows are **not** moved each frame. FIFO cap `48` evicts the oldest *non-priority* track: entity IDs for the current **hostile** and **friendly** player targets in `TargetInfo` are never chosen for eviction first.
- **Self**: never shown.
- **Settings**: `CustomUI.Settings.GroupIcons` (party / warband / scenario roster toggles, outsider hostile+friendly, archetype ring colors); UI tab in `Source/SettingsWindow/`.

### UnitFrames (party / warband / scenario rows)

The controller is now split across `Controller/UnitFramesController.lua`, `UnitFramesEvents.lua`, `UnitFramesArchetypes.lua`, `UnitFramesSort.lua`, `UnitFramesRoster.lua`, `UnitFramesScenario.lua`, and `UnitFramesWarband.lua`; `View/UnitFrames.xml` defines **`CustomUIBGMember`** (HP/AP slices aligned with EA_BattlegroupHUD, black contour ring, target/mouseover highlights, distant **`Clock`** icon on `EA_HUD_01`).

- **Dual-mode**: scenario roster path (`GameData.GetScenarioPlayerGroups`) vs open-world warband (`GetBattlegroupMemberData` / `PartyUtils`) vs idle — when idle, custom rows hide and stock **`BattlegroupHUD`** / **`FloatingScenarioGroup*`** windows are restored (`CustomUI.UnitFramesEvents` holds the window name lists).
- **Tick root**: **`CustomUIUnitFramesRoot`** — `OnUpdate` plus engine handlers (distance scan, hover border sync); created in `EnsureRootWindowInstances` and shown only while the component is enabled so the client keeps ticking hidden roots.
- **Stock parity hooks**: BattlegroupHUD background-opacity menu/slider updates propagate into CustomUI row tint.
- **Settings**: `CustomUI.UnitFrames.WindowSettings` etc.; tab UI in `Source/SettingsWindow/`.

## Settings window

`/cui` and `/customui` call `CustomUI.ShowSettings()` (`Source/CustomUI.lua`), which toggles
`CustomUISettingsWindowTabbed`. The UI lives under **`Source/SettingsWindow/`** in the same
AddOn (created from `CustomUI.mod` on initialize). Title bar shows **CustomUI Settings v{version}**.
Tabs are a fixed strip in `CustomUISettingsWindowTabbed.lua` / `.xml` plus one
`CustomUISettingsWindowTab<Name>.*` pair per feature — not a runtime `RegisterTab` broker.

Each per-tab script binds controls to the matching component’s public APIs (for
example `CustomUI.IsComponentEnabled`, `CustomUI.PlayerStatusWindow.GetSettings()`).

**Player** tab sections in use: **General** (enable + pet window), **Badges** (career / rank / renown / influence), and **Buff Tracker**. There is no Player Appearance section — the old minimal chrome and low-HP screen flash were removed (flash belongs in **RedAlert** / QoL if you want that effect).

Footer buttons match stock **User Settings** (`EA_SettingsWindow`):

| Button | Behavior |
|--------|----------|
| **Okay** | Apply all tabs, then close |
| **Apply** | Commit widget state for all tabs; seal baseline; stay open |
| **Reset** | Discard unapplied changes back to last-applied baseline (not factory defaults) |
| **Cancel** / **X** | Reset, then close |

Most tabs defer writes until Apply/Okay (widgets only until then). SCT still
previews live; Cancel/Reset restores the baseline captured on open or last Apply.

Component settings persist in **`CustomUI.Settings`** (declared in `CustomUI.mod` → `SavedVariables.lua` under the active UI profile). After changing settings, keep CustomUI **enabled** through **`/reloadui` or logout** so the profile file is written; disabling the whole mod before reload can leave an empty or missing save file.

Tab layout, `SWTab<Name>Contents*` naming, and the XML section-stacking rules are in
[Source/SettingsWindow/README.md](Source/SettingsWindow/README.md). Open work is in
[TODO.md](TODO.md) and [Source/SettingsWindow/TODO.md](Source/SettingsWindow/TODO.md).


## Shared subsystems

### CustomUI.BuffTracker

A `BuffTracker` subclass that extends the stock frame with:

- **Buff grouping** (`SetBuffGroups`) — collapses multiple ability IDs (e.g. all variants of Nature's Theft) into a single icon using the stable `abilityId` key.
- **Sort modes** (`SetSortMode`) — `PERM_LONG_SHORT` sorts permanent buffs first, then by descending duration.
- **Compression** (`CompressBuffData`) — merges multiple instances of the same logical ability into one icon (including different casters); sums `stackCount` correctly so two casters each with ×3 stacks show as ×6. Groups by `abilityId` when present, else by `effectIndex`. Distinct from **buff grouping** (`SetBuffGroups`), which collapses configured `abilityId` variants (e.g. stat lines) into one icon.
- **Stack display** — shows `xN` on the timer label when `stackCount > 1`; falls back to duration when the count drops to 1 (never shows ×1).
- **Filter** (`SetFilter`) — category (buff/debuff/neutral), duration bucket (short/long/permanent), and caster (`playerCastOnly`) gates. Pass `nil` to show everything.
- **Blacklist / Whitelist** — `BuffLists.lua` defines `DefaultBlacklist`, `DefaultWhitelist`, and `DefaultWhitelistAbility`. Blacklist keys **`effectIndex`**. Whitelist matches **`effectIndex`** and/or **`buffData.abilityId`**. Whitelist rescues buffs the filter hid; blacklist still blocks those rows when keyed on `effectIndex`. Same `effectIndex` on both lists triggers a conflict warning and relies on the filter only. Shipped **`DefaultWhitelistAbility`** includes Guard / Save Da Runts ability IDs from `guard_whitelist.csv`. Target buff trackers apply defaults via **`ApplySharedDefaultLists`** alongside player/group/HUD trackers.
- **Removal Grace Period** — Implements a `0.25` second removal grace period (`_pendingRemovalTime`) for lost buffs. If a duplicate buff with a new server-assigned ID/index arrives before expiration, it immediately purges the pending-removal instance, preventing visual icon flickering during stack transitions or refreshes.
- **Accurate Stack Updates** — Compares incoming data against visual state tracked directly on the `BuffFrame` widget itself (`m_displayedEffectIndex`, `m_displayedIconNum`, and `m_displayedStackCount`) rather than comparing the tracker's buff data reference (which is mutated in-place), ensuring stack count increases and decreases are correctly rendered.

Current helper split under `Source/Shared/BuffTracker/`:

- `BuffTrackerLayout.lua` — container visibility, scaling, alignment, slot layout, hit area.
- `BuffTrackerRules.lua` — category/duration classification plus filter evaluation.
- `BuffTrackerGrouping.lua` — compression and explicit buff-group synthesis.
- `BuffFilterDefaults.lua` — shared filter keys/defaults plus paired hostile/friendly filter normalization.

### CustomUI.TargetFrame

A `TargetUnitFrame` subclass used by `TargetWindow` for both hostile and friendly targets. Inherits all stock health-bar, portrait, and `UpdateUnit` logic; adds a `CustomUI.BuffTracker` instance for per-target buff display.

Also creates a `CustomUITargetHealthText` label over the status bar and overrides `UpdateHealth()` to show current HP as an integer percent (from `TargetInfo:UnitHealth`). While HP% is shown, the stock `TierLabel` (Champion / Hero / etc.) is hidden so the two do not overlap; tier is shown as stock-style portrait skulls (`UpdateTierSkulls`: 1–3 from `UnitTier`, with `UnitDifficultyMask` fallback).

`TargetHUD` uses the same idea on the built-in `HealthBarBarText` (written from `RefreshHUDFromCache`), not via `TargetFrame`.

### TargetHUD (world overlays)

Three independent sides: **hostile**, **friendly**, and **self**. Hostile/friendly follow live `TargetInfo` via `TargetPresence.HasLiveTarget` (no transient hold — a hold leaves a stale world overlay). Self is a permanent player overlay from `GameData.Player.worldObjNum` and does not require self-target; when you do target yourself, Self settings override Friendly.

World-bind lessons (also in RoR-Interface `docs/api/world-object-windows.md`):

- Self window is created at runtime with `CreateWindowFromTemplate(..., "Root")`, then `AttachWindowToWorldObject` on **that** window (BuffHead `Container:Create`). A load-time `CreateWindow` XML instance stayed at screen origin.
- Do not parent the HUD to a 1×1 anchor and bind the 1×1 (Pure’s other-target pattern). Failed binds snap to top-left.
- `AttachWindowToWorldObject` has no success return. A `worldBound` flag after a failed first attach will skip every later rebind — force detach+attach on world/zone/reload and a short grace poll.
- Deselect: engine detach, then `GroupIcons.RebindAllTrackedWorldObjects()`. Component disable: hide / spatial squash only (shared bind table per `worldObjNum`).
- Do not put `OnShutdown` on the shared HUD template — `DestroyWindow` of one instance used to shut down the whole controller.

### CustomUI.TargetPresence

Shared target cache ownership for `TargetWindow` and `TargetHUD`. It centralizes `UpdateFromClient` consumption and reference-counts consumers so one component can disable without wiping the other. `ShouldShow` / snapshot hold is for **screen** TargetWindow frames only. World TargetHUD sides use `HasLiveTarget` / `GetLiveEntityId` so a deselect does not leave a stale overlay.

### BuffGroups.lua

Defines named groups of `abilityId` values to collapse into one icon. Current groups:

- `NaturesTheft` — abilityIds 3687–3693 (all variants, verified in-game)
- `BrutesTheft` — abilityIds 3232–3238 (unverified, needs Black Orc target)

## Current architecture

CustomUI uses a namespace-first, controller/view split pattern.

### Namespace pattern

- Root addon namespace: `CustomUI`
- Component namespaces: `CustomUI.PlayerStatusWindow`, `CustomUI.TargetWindow`, etc.

This avoids global table pollution and makes ownership explicit.

### Separation pattern

Each component uses:

- `Controller/` — state, lifecycle, event registration, business logic, and the component adapter (`Enable`/`Disable`/`Shutdown`).
- `View/` — rendering helpers, tooltip/text formatting, and input forwarding handlers. Only present when there is meaningful view-layer code (e.g. `PlayerStatusWindow`). Controller-only components that delegate all rendering to stock frame APIs do not need a View lua file.
- `View/*.xml` — window definitions and XML event bindings to namespaced Lua functions.

**Load order (important):** `CustomUI.mod` lists each component’s `Controller/*.lua` **before** that component’s `View/*.xml` so the `CustomUI.<Name>.*` API exists when the template is parsed. **Do not** add a second `<Script file="...Controller/...">` in the same XML; that re-executes the controller. The one exception to “controller not in XML” is **PlayerStatusWindow**: `PlayerStatusWindow.xml` loads **only** `View/PlayerStatusWindow.lua` (no controller script) because the mod already included `PlayerStatusWindowController.lua` earlier.

**File headers:** `Source/CustomUI.lua` and the top of each `*Controller.lua` / `View/*.lua` state what belongs in that file (state vs presentation, engine hooks vs tooltips, etc.). **SCT** now keeps shared scaffold in `SCTOverrides.lua`, icon resolution in `SCTAbilityIconResolver.lua`, entry classes in `SCTEventEntry.lua`, tracker runtime in `SCTEventTracker.lua`, handler swapping in `SCTHandlers.lua`, and component ownership in `SCTController.lua` (no separate View lua); templates live under `View/` — the `/cui` settings grid lives in `Source/SettingsWindow/`. Match those headers when you add new code.

### Window visibility contract

- `LayoutEditor.UserHide(windowName)` is called immediately after `RegisterWindow` in every `Initialize()` so windows start hidden regardless of component state.
- `Enable()` calls `LayoutEditor.UserShow`.
- `Disable()` calls `LayoutEditor.UserHide`.
- The corresponding stock window is hidden via `LayoutEditor.UserHide` on `Enable` and restored via `LayoutEditor.UserShow` on `Disable`.

### Folder layout

```text
CustomUI/
	CustomUI.mod
	README.md
	TODO.md
	Source/
		CustomUI.lua
		SettingsWindow/       ← /cui settings UI (tab XML/Lua + README)
		Shared/
			Archetypes.lua
			Shared.xml
			PortraitCareerBadge.lua          ← shared portrait badge layout
			PortraitInfluenceTrack.lua       ← influence badge track / tooltip / claim cache
			ProgressSessionStats.lua         ← session + per-hour XP/RP for Rank/Renown tips
			StockProgressBars.lua            ← hide stock XP/RP/PQ influence when badges on
			BuffTracker/
				BuffFilterDefaults.lua
				BuffTrackerGrouping.lua
				BuffTrackerLayout.lua
				BuffTracker.lua
				BuffGroups.lua
				BuffLists.lua
				BuffTrackerRules.lua
			TargetPresence.lua
			UnitFrame/
				TargetFrame.lua
		Components/
			PlayerStatusWindow/
				Controller/
					PlayerStatusWindowController.lua
					PlayerPetWindowController.lua   ← helper owned by PlayerStatusWindow
				View/
					PlayerStatusWindow.lua        ← view lua (tooltips, label helpers)
					PlayerStatusWindow.xml
					PlayerPetWindow.xml
			TargetWindow/
				Controller/
					TargetWindowController.lua
				View/
					TargetWindow.xml              ← includes CustomUITargetHealthText template
			GroupWindow/
				Controller/
					GroupWindowController.lua
				View/
					GroupWindow.xml
			GroupIcons/
				Controller/
					GroupIconsSpatialProbe.lua
					GroupIconsWarbandLeaders.lua
					GroupIconsOutsiderTracker.lua
					GroupIconsRoster.lua
					GroupIconsScenarioStats.lua
					GroupIconsController.lua
				View/
					GroupIcons.xml
			TargetHUD/
				Controller/
					TargetHUDController.lua
				View/
					TargetHUD.xml
			UnitFrames/
				Controller/
					UnitFramesArchetypes.lua
					UnitFramesController.lua
					UnitFramesEvents.lua          ← stock vs CustomUI window names (used by controller)
					UnitFramesRoster.lua
					UnitFramesScenario.lua
					UnitFramesSort.lua
					UnitFramesWarband.lua
				View/
					UnitFrames.xml
			SCT/
				Controller/
					SCTAbilityIconCache.lua
					SCTAbilityIconResolver.lua
					SCTAnim.lua
					SCTController.lua             ← RegisterComponent adapter
					SCTEventEntry.lua             ← entry classes + icon/suffix layout
					SCTEventTracker.lua           ← tracker runtime + teardown
					SCTHandlers.lua               ← engine handler swap + dispatch
					SCTOverrides.lua              ← constants + anchor/key scaffold
					SCTSettings.lua
				View/
					CustomUI_EventTextLabel.xml
					CustomUI_SCTAbilityNameSuffix.xml
					SCTAbilityIcon.xml
					SCT.xml                       ← CustomUISCTWindow + OnUpdate
					(settings tab: Source/SettingsWindow/CustomUISettingsWindowTabSCT.*)
			KillTracker/
				Controller/
					KillTrackerParser.lua
					KillTrackerSession.lua
					KillTrackerFormat.lua
					KillTrackerChat.lua           ← optional legacy chat rewrite
					KillTrackerCapture.lua
					KillTrackerWindow.lua
					KillTrackerController.lua     ← RegisterComponent adapter
				View/
					KillTracker.xml               ← CustomUIKillTrackerWindow + row template
					(settings tab: Source/SettingsWindow/CustomUISettingsWindowTabKillTracker.*)
			QoL/
				Controller/
					QoLController.lua
					QoLAutoSurrender.lua
					QoLRedAlert.lua
					QoLRezzAccept.lua
					QoLTravel.lua
					QoLZoneQuests.lua
					QoLButtonClickSound.lua
					QoLAltTracker.lua
					QoLAltTrackerData.lua
					QoLAltTrackerTooltips.lua
				View/
					QoLDriver.xml
					QoLTravel.xml
					QoLRedAlert.xml
					QoLAltTracker.xml
					QoLAltTrackerGoldPanel.xml
```

### `Source/Shared` (what is current)

| Path | Status | Role |
|------|--------|------|
| `Shared.xml` | **Current** | Defines `CustomUIBuffContainerTemplate`; `BuffTracker` creates slot windows from it. |
| `Archetypes.lua` | **Current** | Shared career-to-archetype mapping and RGB helpers used by UnitFrames and GroupIcons. |
| `PortraitCareerBadge.lua` | **Current** | Shared portrait badge layout (PlayerStatus / Group / Target). |
| `ProgressSessionStats.lua` | **Current** | Session XP/RP gained + per-hour rates for PlayerStatus Rank / Renown badge tooltips (persists across `/reload`, clears on logout). |
| `PortraitInfluenceTrack.lua` | **Current** | Influence badge track (Current Area / live event), tooltip, claim cache, Select hook. |
| `StockProgressBars.lua` | **Current** | Hides stock XP / Renown / PQ Influence bars while matching PlayerStatus badges are enabled. |
| `BuffTracker/` (`BuffTracker.lua`, `BuffTrackerLayout.lua`, `BuffTrackerRules.lua`, `BuffTrackerGrouping.lua`, `BuffFilterDefaults.lua`, `BuffGroups.lua`, `BuffLists.lua`) | **Current** | Core buff list behavior, helper splits, and shared filter defaults for trackers used by `PlayerStatusWindow`, `TargetWindow` (via `TargetFrame`), `GroupWindow`, and `TargetHUD`. |
| `TargetPresence.lua` | **Current** | Shared target cache owner for `TargetWindow` + `TargetHUD`, including transient-gap holds and shared refresh coordination. |
| `UnitFrame/TargetFrame.lua` | **Current** | Stock `TargetUnitFrame` subclass with `CustomUI.BuffTracker`, HP% overlay, tier portrait skulls, and the hostile aggro % badge; used only by **TargetWindow**. |

All of the above are loaded from `CustomUI.mod` on the main path and are required for shipped components.

### Removed legacy settings / player chrome

The old in-addon `CustomUI.SettingsWindow` / `MiniSettingsWindow` shells and per-component `*Tab.xml` + `CustomUI.<Name>.Tab` handlers were removed; `/cui` uses **`Source/SettingsWindow/`**. Do not reintroduce `CustomUI.SettingsWindow.RegisterTab`, component `View/*Tab.xml`, or `CustomUI.<Name>.Tab`; add settings tabs under `Source/SettingsWindow/` instead.

Also removed from CustomUI (do not reintroduce):

- **Minimal PlayerStatusWindow** appearance (`PlayerStatusWindowMinimal.xml`, dual-chrome settings) — only the standard player frame remains.
- **Low-HP screen flash** (`CustomUILowHpScreenFlashWindow` / `EA_ScreenFlashWindow` dependency) — use **RedAlert** (or similar) for that effect.
- Legacy profile keys cleared in `GetSettings()` when present: `appearance`, `minimalShowApBar`, `minimalHpBarStyle`, `lowHpScreenFlash*`.


## Best Practices and Design Rules

### Safe Hooking and Wrappers
- Use **`CustomUI.TryCall(context, fn, …)`** for hooks, initialization, and user-facing actions. Failures are logged via `LogLuaMessage` at WARNING with a context prefix.
- Use **`CustomUI.TryCallQuiet(context, fn, …)`** for hot-path optional engine lookups (`GetNameForObject`, `GetBuffs`, etc.). Failures log at DEBUG only when `CustomUI.DebugLogging` is true.
- Use **`CustomUI.NarrowWString(value)`** instead of raw `pcall(WStringToString, …)`.
- **No blind `pcall`:** raw `pcall` belongs only inside the helpers above. Capture `ok`, forward every stock return on success, and report failures with a context string.
- RoR engine APIs may still write to `uilog.log` when given invalid arguments, even inside `pcall` — validate inputs first. See RoR-Interface `docs/api/lua-protected-calls.md`.
- Forward all arguments (`...`) and return values in wrappers to preserve original behavior.

### Event Handler Lifecycle
- For every `WindowRegisterEventHandler`, ensure a matching `WindowUnregisterEventHandler` is called in `Shutdown` or `Disable`.
- Prefer registering handlers in `Enable` and unregistering in `Disable` for clear lifecycle management.

### Window Creation Pattern
- Keep `CustomUI.mod` as a **manifest** (`<File>` load order and `OnInitialize` entry). Component roots are **not** created in the `.mod`; the settings shell **`CustomUISettingsWindowTabbed`** is created there (`show="false"`).
- **Root** top-level windows (names in each component’s `View/*.xml`) are instantiated once at the start of `CustomUI.Initialize` via `EnsureRootWindowInstances()` in `Source/CustomUI.lua` (`CreateWindow(name, false)`), so they exist even when a component is **disabled** in settings and its `Initialize()` never runs (layout editor, saved positions, `DoesWindowExist`).
- Each component’s `Initialize()` still calls `RegisterWindow`, `LayoutEditor.UserHide`, and `CreateWindowFromTemplate` for child widgets (target templates, etc.) as documented elsewhere.

### Global Namespace Safety
- Prefer `CustomUI.*` tables and locals. For `ListData table="…"`, use the same `Namespace.field` style as stock (e.g. `LayoutEditor.windowBrowserDataList` in the client); do not introduce a new bare global for list data.
- Optional client debug logging: `CustomUI.GetClientDebugLog()` returns `rawget(_G, "d")` (read-only; addons must not assign global `d`). **`CustomUI.SCTLog(msg)`** mirrors traces when `CustomUI.DebugLogging` is true — calls `d()` when present, otherwise **`LogLuaMessage`** at DEBUG so **`uilog.log`** receives lines without a client `d` hook.

### Shared Defaults and Code
- Extract duplicated tables or logic (such as buff filter defaults) into shared modules under `Shared/`.

### SCT Component Global Overwrites
- SCT must receive engine combat/point events, but it should do so without replacing stock globals. Prefer **handler swapping** (unregister stock event handlers, register CustomUI handlers) and **inheriting stock classes** rather than redefining them. See README § SCT and [TODO.md](TODO.md).

### Code Hygiene
- Remove dead code, commented-out blocks, and dev/test harnesses from release builds.

### Controller extraction (completed)

Large controllers were split into helper modules loaded **before** their coordinator in `CustomUI.mod` (GroupIcons, UnitFrames, BuffTracker, SCT). When adding helpers: preserve public names used by XML, settings tabs, and hooks; keep behavior-preserving moves separate from behavior changes; smoke enable/disable and `/reloadui` after each slice. Extraction history and remaining validation items are in [TODO.md](TODO.md).

---

## Adding a new component

1. Create a namespaced table under `CustomUI` (e.g. `CustomUI.ExampleComponent`).
2. Put mutable state and runtime logic in `Controller/`.
3. Only add a View lua file when there is real view-layer code (tooltips, label updates). Omit it when all rendering is delegated to stock frame APIs.
4. Bind XML event handlers to namespaced functions (e.g. `CustomUI.ExampleComponent.Initialize`).
5. Call `LayoutEditor.UserHide(windowName)` immediately after `RegisterWindow` in `Initialize()`.
6. Register the component adapter from the controller file via `CustomUI.RegisterComponent`.
7. In `Enable`: `UserShow` the CustomUI window, `UserHide` the stock window.
8. In `Disable`: `UserHide` the CustomUI window, `UserShow` (and if needed `UnregisterWindow`) the stock window.
9. Keep manifest load order explicit in `CustomUI.mod`: core shared files first, then each component's controller then xml.
10. Settings UI: add tabs under **`Source/SettingsWindow/`**; components expose data via `GetSettings()`-style APIs (see SCT: `GetSettingsRowDescriptors`, `SliderPosToScale`). Do not add `CustomUI.SettingsWindow.RegisterTab` or per-component `View/*Tab.xml`.

## Runtime usage

- Open settings: `/customui` or `/cui` (window **CustomUISettingsWindowTabbed** in `Source/SettingsWindow/`).
- `/customui mini` — prints a deprecation notice; use `/cui` instead.
- Status / load banner: `/customui status` (same as post-init chat: version, `enabled/registered` count, then each registered component with enable/disable icons). Init also calls this once.
- List components: `/customui components`
- Enable component: `/customui enable <name>`
- Disable component: `/customui disable <name>`
- Toggle component: `/customui toggle <name>`
- UnitFrames scenario-mode debug log: `/customui ufdebug <on|off|status>`
- Call-count debug (BuffTracker / GroupWindow): `/customui perf [on|off|reset]` then `/customui perf` to print
- Hitch log (optional **LibPerf**): `/libperf CustomUI on 250` → `logs/libperf_CustomUI.log`; `/libperf CustomUI summary`
- Help: `/customui help`

## Notes

- XML and Lua files should be saved without BOM to avoid parser errors in RoR's Lua loader.
- Window names in XML (e.g. `CustomUIGroupWindow`) are widget IDs and remain stable even if Lua namespaces are refactored.
- `buffData.abilityId` is the stable server ability ID and is the correct key for buff grouping. `buffData.effectIndex` is a dynamic per-cast slot that changes every cast and must not be used as a grouping key.
- **Anchor convention (easy to get backwards):** `Point` is the anchor point on the *target* window (the one you are anchoring *to*). `RelativePoint` is the point on the *element being anchored*. So `WindowAddAnchor(name, "bottom", target, "top", x, y)` means: attach the `bottom` of `target` to the `top` of `name`. In XML, `point` and `relativePoint` follow the same convention.
- **Lua `local function` order:** a local helper is only visible to code *below* it in the file. Callers that appear earlier must use a forward declaration (`local Foo` then `function Foo() end`) or the helper must be moved above. Otherwise calls resolve to a missing global (`nil` function) at runtime. See `Source/SettingsWindow/README.md` section 6.

## SCT component details

The SCT component cannot follow the standard window-visibility contract because the engine dispatches floating text by calling named global functions (`EA_System_EventText.AddCombatEventText` etc.) rather than through a window show/hide mechanism.

### Architecture

`SCTOverrides.lua`, `SCTAbilityIconResolver.lua`, `SCTEventEntry.lua`, `SCTEventTracker.lua`, and `SCTHandlers.lua` implement CustomUI SCT by **subclassing stock `EA_System_*` entry/tracker classes** and **swapping engine event-handler registrations** on enable/disable (so stock and CustomUI SCT cannot both process the same engine events).

- `SCTAbilityIconResolver.lua` owns cache, ability-table, buff-list, and equipment-proc icon resolution.
- `CustomUI.SCT.EventEntry` and `CustomUI.SCT.PointGainEntry` (in `SCTEventEntry.lua`) subclass the stock entry classes and own icon/suffix window layout, custom scale/color, and crit animation hooks.
- `CustomUI.SCT.EventTracker` (in `SCTEventTracker.lua`) is derived from the stock tracker but spawns CustomUI entries.
- **`CustomUI.SCT.EventTrackers`** has a hard cap (`c_EVENT_TRACKERS_MAX` in `SCTHandlers.lua`); LRU-style eviction (touch sequence + quiescent-first) prevents unbounded growth when many distinct targets appear in one fight.
- `CustomUI.SCT.InstallHandlers()` / `RestoreHandlers()` swap `RegisterEventHandler` bindings between stock `EA_System_EventText.*` handlers and `CustomUI.SCT.*` handlers.

Stock `EA_System_EventText` functions and stock class globals remain intact for other addons to call/hook.

### Enable / disable

- **Enabled**: CustomUI handlers are registered; stock handlers are unregistered; only CustomUI SCT renders.
- **Disabled**: stock handlers are restored; CustomUI handlers are unregistered; stock SCT renders.

CustomUI SCT animation updates run from the placeholder `CustomUISCTWindow` `OnUpdate` handler in `View/SCT.xml`, not from stock `EA_System_EventText.Update`.

### Settings

Settings live in `CustomUI.Settings.SCT` (never in `EA_ScrollingCombatText_Settings`). Per-type rows in the settings tab control:

- **Show** — filter checkbox; hides that event type entirely.
- **Size** — 5-step slider mapped to `{ 0.75, 0.875, 1.0, 1.25, 1.75 }` scale factors.
- **Color** — preset palette combo; index 1 = engine default (no override), indices 2–8 are fixed RGB presets.

The tab uses an `m_refreshing` guard to prevent `OnSelChanged` / `OnSlide` / `OnLButtonUp` events fired during `RefreshControls` from overwriting saved settings.

## PlayerPetWindow stock suppression details

### Problem observed

When `PlayerPetWindow` was enabled, stock `PetHealthWindow` could still reappear on pet summon/update even after `LayoutEditor.UserHide`.

### Root cause

Stock `PetWindow:UpdatePet()` — triggered via `PetWindow.UpdatePetProxy` — calls `FadeInComponent(self.m_UnitFrame)`, which force-shows the stock pet health frame. This bypasses LayoutEditor hidden state.

### Final solution (reversible)

`CustomUI.PlayerPetWindow` wraps `PetWindow.UpdatePet` with a thin hook that calls the original and then forces `PetHealthWindow` hidden again:

- The wrapper is installed on **Enable** and restored on **Disable** / **Shutdown** so stock is untouched while disabled (see [TODO.md](TODO.md) completed notes).
- `Enable` also hides `PetHealthWindow` immediately via `LayoutEditor.UserHide` and `WindowSetShowing`.
- `Disable` restores the wrapper, re-shows `PetHealthWindow`, and unregisters it from `LayoutEditor`.
- The saved original is stored at module scope and re-wrap is guarded, so repeated enable/disable cycles don't produce wrapper-of-wrapper corruption.

This preserves normal stock takeover behavior when the CustomUI component is disabled, without destroying stock windows.
