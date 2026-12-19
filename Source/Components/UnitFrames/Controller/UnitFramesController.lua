----------------------------------------------------------------
-- CustomUI.UnitFrames — Controller
--
-- View: UnitFrames.xml (CustomUIBGMember row template, HP/AP art, borders). No View/*.lua.
-- Load order: CustomUI.mod loads UnitFramesEvents → UnitFramesArchetypes → UnitFramesSort → UnitFramesRoster → UnitFramesScenario → UnitFramesWarband → this file → XML.
--
-- Runtime behavior:
--   • Layout: showActionPointsBar always false; useTargetHudHpBarTexture (EA_StatusBar_DefaultTintable strip like TargetHUD — tint archetype); colorCareerIconRingByArchetype always true; sortPartyMembersByRole (default false — reorder party/warband/scenario rows; scenario keeps rosterSlot for hits/HP merge).
--   • Display modes (CustomUI.Settings.UnitFrames groupsParty / groupsWarband / groupsScenario): scenario roster,
--     open-world warband (4×6), warband-own-party-only (player's battlegroup party via IsPlayerInWarband, no GetPartyData), plain party (Enemy slot order),
--     or idle — hides custom frames and restores stock
--     BattlegroupHUD / FloatingScenarioGroup windows when mode is "none".
--   • Window lists: CustomUI.UnitFramesEvents (stock vs CustomUI group names for LayoutEditor UserShow/UserHide).
--   • CustomUIUnitFramesRoot: hosts OnUpdate (scenario map distance scan; global hover → mouseover border; no periodic visibility poll)
--     and engine events; WindowSetShowing(true) while component enabled so ticks run (see EnsureRootWindowInstances).
--   • Hooks BattlegroupHUD background opacity menu/slide to keep CustomUI member tint in sync with stock control.
--   • Target ring (friendly selffriendlytarget), mouseover ring via SystemData.MouseOverWindow + parent walk + WStringToString.
--   • Scenario roster/HITS/distance parity target Enemy.Core.Groups (Enemy/Code/Core/Groups/Groups.lua + EnemyPlayer:LoadFromScenarioData),
--     not Enemy/Code/UnitFrames/*.lua (those frames mostly pull ScenarioSummaryWindow for unrelated UI paths).
--     RoR-only extras: IsScenarioModeActive uses instance flags + live GetScenarioPlayerGroups rows
--     (not isInScenarioGroup — that flag lingers in queue). Open-world party mode wins over stale
--     scenario signals so Party UnitFrames still show while queued.
--     ScenarioCareerLineFromScenarioPlayer adds Icons careerNames fallback after Enemy.ScenarioCareerIdToLine-equivalent map.
----------------------------------------------------------------

if not CustomUI then
    CustomUI = {}
end

if not CustomUI.UnitFrames then
    CustomUI.UnitFrames = {}
end

local UnitFrames = CustomUI.UnitFrames
local UnitFramesArchetypes = UnitFrames.Archetypes or {}
local UnitFramesRoster = UnitFrames.Roster or {}
local UnitFramesScenario = UnitFrames.Scenario or {}
local UnitFramesSort = UnitFrames.Sort or {}
local UnitFramesWarband = UnitFrames.Warband or {}
UnitFrames.WindowSettings = UnitFrames.WindowSettings or {}

local c_ROOT_WINDOW_NAME = "CustomUIUnitFramesRoot"
local c_MAX_GROUP_WINDOWS = 6
local c_WARBAND_GROUPS = 4
local c_GROUP_MEMBERS = 6
-- Career icon + ring: same UV and proportions as GroupIcons (ring display 48 / icon 38×38 slice → 48px window, icon draw 34).
-- Uniform scale for row layout — must keep ring_win/tex_dim ~= 48/38 like GroupIcons (never shrink slice below ~48× scale or the band looks thin).
local c_UF_CAREER_RING_TEXTURE = "EA_HUD_01"
local c_UF_CAREER_RING_TEX_X = 295
local c_UF_CAREER_RING_TEX_Y = 475
local c_UF_CAREER_RING_TEX_DIM = 38
local c_UF_CAREER_GROUPICON_SCALE = 42 / 48
local c_UF_CAREER_RING_OUTER = math.floor(48 * c_UF_CAREER_GROUPICON_SCALE + 0.5) -- GroupIcons scales crown tuck by (48 / this); keep in sync with GroupIconsController.c_UF_RING_OUTER_REF
local c_UF_CAREER_ICON_ATLAS = 32
local c_UF_CAREER_ICON_DRAW = math.floor(34 * c_UF_CAREER_GROUPICON_SCALE + 0.5)
-- Warband leader crown: same EA_HUD_01 UV as GroupIconsController WarbandCrown; sizes scale with UnitFrames icon vs GroupIcons roster icon (c_ICON_DRAW 34).
local c_GI_ROSTER_ICON_DRAW_REF = 34
local c_UF_LEADER_CROWN_TEXTURE = "EA_HUD_01"
local c_UF_LEADER_CROWN_TEX_X = 162
local c_UF_LEADER_CROWN_TEX_Y = 138
local c_UF_LEADER_CROWN_TEX_W = 25
local c_UF_LEADER_CROWN_TEX_H = 16
-- Match GroupIconsController c_CROWN_ANCHOR_OPTICAL_OFFSET_X (same atlas crown glyph bias).
local c_UF_LEADER_CROWN_ANCHOR_OPTICAL_OFFSET_X = -2
local c_UF_LEADER_CROWN_ANCHOR_TOUCH_OFFSET_Y = 5 -- sync GroupIconsController c_CROWN_ANCHOR_TOUCH_OFFSET_Y
local c_SCENARIO_DISTANCE_POLL_INTERVAL = 0.5
local c_DISTANT_DISTANCE = 250
local c_OPACITY_MIN = 0
local c_OPACITY_MAX = 1
local c_OPACITY_FULL_SNAP_THRESHOLD = 0.995
local c_DEFAULT_BACKGROUND_ALPHA = 0.25
-- Target HUD–style HP: CastBar background tint (missing HP); foreground uses archetype RGB.
local c_UF_TARGETHUD_HP_MISSING_R, c_UF_TARGETHUD_HP_MISSING_G, c_UF_TARGETHUD_HP_MISSING_B = 200, 55, 55

-- Career ring archetype palette (UnitFrames-only setting; matches GroupIcons roster colors when enabled).
local c_UF_RING_GREY_R, c_UF_RING_GREY_G, c_UF_RING_GREY_B = 160, 160, 160

local IsScenarioModeActive

local function EnsureUnitFramesGroupsSettings()
    CustomUI.Settings = CustomUI.Settings or { Components = {} }
    if CustomUI.Settings.Components == nil then
        CustomUI.Settings.Components = {}
    end
    if type(CustomUI.Settings.UnitFrames) ~= "table" then
        CustomUI.Settings.UnitFrames = {}
    end
    local s = CustomUI.Settings.UnitFrames
    if s.groupsParty == nil then
        s.groupsParty = false
    end
    if s.groupsWarband == nil then
        s.groupsWarband = true
    end
    if s.groupsScenario == nil then
        s.groupsScenario = true
    end
    -- AP bar UI removed: always off. Archetype career rings UI removed: always on.
    s.showActionPointsBar = false
    s.colorCareerIconRingByArchetype = true
    s.colorMemberNamesByArchetype = nil
    if s.sortPartyMembersByRole == nil then
        s.sortPartyMembersByRole = false
    end
    if s.useTargetHudHpBarTexture == nil then
        s.useTargetHudHpBarTexture = false
    end
    return s
end

local function ShouldUseTargetHudHpBarTexture()
    return EnsureUnitFramesGroupsSettings().useTargetHudHpBarTexture == true
end

--- Archetype RGB for HP bar when Target HUD tintable style is on (same palette as career ring / GroupIcons).
local function UnitFramesHpBarArchetypeRgbForCareerLine(careerLine)
    return CustomUI.Archetypes.GetColorForCareerLineOrDefault(
        careerLine,
        c_UF_RING_GREY_R,
        c_UF_RING_GREY_G,
        c_UF_RING_GREY_B
    )
end

local function ShouldSortPartyMembersByRole()
    return EnsureUnitFramesGroupsSettings().sortPartyMembersByRole == true
end

local function ShouldColorUnitFramesCareerRingByArchetype()
    return true
end

local function UnitFramesCareerRingRgbForCareerLine(careerLine)
    if not ShouldColorUnitFramesCareerRingByArchetype() then
        return c_UF_RING_GREY_R, c_UF_RING_GREY_G, c_UF_RING_GREY_B
    end
    return CustomUI.Archetypes.GetColorForCareerLineOrDefault(
        careerLine,
        c_UF_RING_GREY_R,
        c_UF_RING_GREY_G,
        c_UF_RING_GREY_B
    )
end

local function UnitFramesHpBarArchetypeRgbForPlayer(playerName, careerLine)
    if not playerName then
        return UnitFramesHpBarArchetypeRgbForCareerLine(careerLine)
    end

    if type(UnitFramesArchetypes.ResolvePaletteRgbForPlayer) ~= "function" then
        return UnitFramesHpBarArchetypeRgbForCareerLine(careerLine)
    end

    local r, g, b, matched = UnitFramesArchetypes.ResolvePaletteRgbForPlayer(playerName, careerLine)
    if r and g and b then
        return r, g, b
    end
    if matched then
        return UnitFramesHpBarArchetypeRgbForCareerLine(careerLine)
    end

    return UnitFramesHpBarArchetypeRgbForCareerLine(careerLine)
end

local function UnitFramesCareerRingRgbForPlayer(playerName, careerLine)
    if not playerName then
        return UnitFramesCareerRingRgbForCareerLine(careerLine)
    end

    if type(UnitFramesArchetypes.ResolvePaletteRgbForPlayer) ~= "function" then
        return UnitFramesCareerRingRgbForCareerLine(careerLine)
    end

    local r, g, b, matched = UnitFramesArchetypes.ResolvePaletteRgbForPlayer(playerName, careerLine)
    if r and g and b then
        return r, g, b
    end
    if matched then
        return UnitFramesCareerRingRgbForCareerLine(careerLine)
    end

    return UnitFramesCareerRingRgbForCareerLine(careerLine)
end

local function ShouldShowUnitFramesActionPointsBar()
    return false
end

local function ApplyUnitFramesApBarWindowShowing(memberWindow)
    local apWin = tostring(memberWindow or "") .. "APBar"
    if DoesWindowExist(apWin) then
        WindowSetShowing(apWin, ShouldShowUnitFramesActionPointsBar())
    end
end

--- True when GetScenarioPlayerGroups has rows in an assigned scenario party (sgroupindex > 0).
local function ScenarioRosterHasAssignedGroups()
    if type(GameData.GetScenarioPlayerGroups) ~= "function" then
        return false
    end
    local pg = GameData.GetScenarioPlayerGroups()
    if type(pg) ~= "table" then
        return false
    end
    for _, pl in ipairs(pg) do
        local gi = tonumber(pl and pl.sgroupindex)
        if gi ~= nil and gi > 0 then
            return true
        end
    end
    return false
end

--- True when physically inside a scenario or city-siege instance (not queue).
local function IsInScenarioOrSiegeInstance()
    local p = GameData and GameData.Player
    return p ~= nil and (p.isInScenario == true or p.isInSiege == true)
end

--- PartyUtils cache can stay empty after /reloadui if partyDirty was cleared before GetGroupData
--- was ready. Force one refresh before treating the party as inactive.
local function IsPlainPartyActive()
    if type(PartyUtils) ~= "table" or type(PartyUtils.IsPartyActive) ~= "function" then
        return false
    end
    if PartyUtils.IsPartyActive() then
        return true
    end
    if GameData and GameData.Party then
        GameData.Party.partyDirty = true
    end
    return PartyUtils.IsPartyActive() == true
end

--- Full scenario roster (CustomUI 6×6) when the user opted in, even if IsWarBandActive() wins first:
--- open ShowWarband uses EA_Window_OpenPartyManageWarband*Show toggles and often leaves only party 1 visible.
local function ShouldUseScenarioGroupLayout(s)
    if s.groupsScenario ~= true then
        return false
    end
    if IsScenarioModeActive() then
        return true
    end
    if not ScenarioRosterHasAssignedGroups() then
        return false
    end
    if type(IsWarBandActive) == "function" and IsWarBandActive() then
        return true
    end
    -- Instance flags only — do not use isInScenarioGroup (lingers in queue; see KillTracker).
    if IsInScenarioOrSiegeInstance() then
        return true
    end
    return false
end

--- Resolved visibility mode for ApplyModeVisibility / borders / scenario polls (not identical to IsScenarioModeActive alone).
local function GetActiveUnitFramesDisplayMode()
    local s = EnsureUnitFramesGroupsSettings()

    -- Open-world party must win over queue/stale scenario signals. isInScenarioGroup used to
    -- keep IsScenarioModeActive true while queued, which picked empty scenario layout and hid
    -- UnitFrames. Do not require an empty scenario roster here — leftover rows after leave
    -- would otherwise keep blocking party mode.
    if s.groupsParty == true
        and not IsInScenarioOrSiegeInstance()
        and not (type(IsWarBandActive) == "function" and IsWarBandActive())
        and IsPlainPartyActive() then
        return "party"
    end

    if ShouldUseScenarioGroupLayout(s) then
        return "scenario"
    end
    if IsScenarioModeActive() then
        if s.groupsParty == true then
            return "party"
        end
        return "none"
    end
    -- In a battlegroup, PartyUtils.GetPartyData is for "other members" (group window); use warband APIs instead.
    -- Enemy: warband uses GetWarbandData; plain group uses GetPartyData with self at slot 1 (see Enemy._GroupsUpdate).
    if type(IsWarBandActive) == "function" and IsWarBandActive() then
        if s.groupsWarband == true then
            return "warband"
        end
        if s.groupsParty == true then
            return "warband_party1"
        end
        return "none"
    end
    if s.groupsParty == true and IsPlainPartyActive() then
        return "party"
    end
    return "none"
end

local m_enabled = false
local m_windowsInitialized = false
local m_applyModeDirty = false
local SafeLayoutUserShow
local SafeLayoutUserHide
local m_stockOnOpacitySlide = nil
local m_stockRoRGroupScoreboardPacket = nil
local g_onOpacitySlideWrapper = nil
local g_rorGroupScoreboardPacketWrapper = nil
-- When a later addon wraps on top of ours, teardown must not nil stock upvalues
-- (orphaned wrapper would nil-call / recurse). Leave a pass-through and gate with flags.
local m_archetypeHookActive = false
local m_bgHudHookActive = false
local m_stockReplaceTracked = {} -- stock warband/scenario windows we hid for replace
local m_grpStatsPacketCallback = nil
local m_eventsRegistered = false
local m_debugLastMode = nil
local m_debugLastInitSig = nil
local m_debugLastScenarioSig = nil
local m_scenarioDistancePollElapsed = 0
local m_wasScenarioDistanceMode = false
--- When mode is warband_party1, UI uses CustomUIUnitFramesGroup1* but data comes from this battlegroup party index (PartyUtils.IsPlayerInWarband).
local m_warbandPartyOnlyDataPartyIndex = nil

--- sortPartyMembersByRole: display slot -> member for hit-test/target parity (display slot != PartyUtils slot when sorted).
local m_partySortedDisplayMembers = nil
local m_warbandSortedDisplayMembers = {}
--- Scenario sort: [groupIndex][displaySlot] = { player, rosterSlot } (rosterSlot = server sgroupslotnum for hits / merged HP).
local m_scenarioDisplayPlan = {}

-- Scenario distance snapshot from map points (Enemy-style).
-- { [nameKey] = { distance = number, isDistant = boolean } }
local m_scenarioDistanceByKey = {}
-- Same-frame reuse for BuildScenarioGroupMap (hits bursts + distance scan).
local m_scenarioGroupMapCache = nil
local m_scenarioGroupMapCacheValid = false

local function InvalidateScenarioGroupMapCache()
    m_scenarioGroupMapCacheValid = false
    m_scenarioGroupMapCache = nil
end

local function ScenarioDistantFlagsChanged(oldMap, newMap)
    oldMap = oldMap or {}
    newMap = newMap or {}
    for key, info in pairs(newMap) do
        local oldDistant = oldMap[key] ~= nil and oldMap[key].isDistant == true
        local newDistant = info ~= nil and info.isDistant == true
        if oldDistant ~= newDistant then
            return true
        end
    end
    for key, info in pairs(oldMap) do
        if newMap[key] == nil and info ~= nil and info.isDistant == true then
            return true
        end
    end
    return false
end

local function DebugLog(msg)
    if CustomUI.DebugLogging ~= true then
        return
    end
    if type(d) == "function" then
        -- Must not depend on local ToWString (defined later in file).
        d(towstring("[CustomUI.UnitFrames] " .. tostring(msg)))
    end
end

-- Scenario HP overrides from SCENARIO_PLAYER_HITS_UPDATED (Enemy Groups_OnScenarioPlayerHitsUpdated).
-- Invalidate cache whenever roster slots change: overrides are keyed by (group, slot); stale entries cause wrong HP (e.g. stuck at 1%).
local m_scenarioHitHp = {}

-- Forward decls (used by target-highlight helpers below).
local IsWarbandModeActive
local MemberWindowName
local TryGetWarbandMember
local TryGetPartyFrameMember
local GetGroupMemberIndicesFromWindowName
local BuildScenarioGroupMap
local ShowScenarioDualModeWindows

-- Target highlight state (friendly target only; same classification string as EA_BattlegroupHUD).
local c_FRIENDLY_TARGET = "selffriendlytarget"
local m_currentTargetId = 0
local m_currentTargetName = nil
local m_pendingFriendlyTargetRefresh = false
local m_mouseOverMemberWindow = nil
local m_lastHoverWindowName   = nil  -- cached raw MouseOverWindow name; skip chain walk when unchanged

local function ToWString(v)
    if v == nil then
        return nil
    end
    if type(v) == "string" then
        return towstring(v)
    end
    return v
end

local function ToNameString(name)
    if name == nil then
        return nil
    end
    if type(name) == "wstring" and type(WStringToString) == "function" then
        name = WStringToString(name)
    end
    if type(name) ~= "string" then
        name = tostring(name)
    end
    return name
end

local function NormalizeNameKey(name)
    local s = ToNameString(name)
    if s == nil or s == "" then
        return nil
    end
    return string.lower(s)
end

--- Match Enemy.FixString + lowercase for overhead-map pip names (strip grammar segment from first '^').
local function FixScenarioMapNameKey(name)
    local s = ToNameString(name)
    if s == nil or s == "" then
        return nil
    end
    local caret = string.find(s, "^", 1, true)
    if caret then
        s = string.sub(s, 1, caret - 1)
    end
    return string.lower(s)
end

local function NamesMatch(memberName, targetName)
    local memberKey = FixScenarioMapNameKey(memberName)
    local targetKey = FixScenarioMapNameKey(targetName)
    if memberKey == nil or targetKey == nil or memberKey == "" or targetKey == "" then
        return false
    end
    return memberKey == targetKey
end

local function MemberHasDisplayName(member)
    local memberName = ToWString(member and member.name)
    return member ~= nil and memberName ~= nil and memberName ~= L""
end

--- Stable ordering: role bucket → career name A→Z → renown rank (battleLevel) descending → original collection order.
local function SortMembersForUnitFramesDisplay(members)
    if type(UnitFramesSort.MembersForDisplay) ~= "function" then
        return members
    end
    return UnitFramesSort.MembersForDisplay(members)
end

local function IsMemberCurrentFriendlyTarget(member)
    if member == nil then
        return false
    end
    local currentTargetId = tonumber(m_currentTargetId) or 0
    local memberWorldObjNum = tonumber(member.worldObjNum) or 0
    -- When both sides have an entity id, id is authoritative. A stale TargetInfo name
    -- must not keep the previous row selected after the target has already changed.
    if currentTargetId ~= 0 and memberWorldObjNum ~= 0 then
        return memberWorldObjNum == currentTargetId
    end
    local memberName = member and member.name
    if m_currentTargetName ~= nil and memberName ~= nil then
        return NamesMatch(memberName, m_currentTargetName)
    end
    return false
end

--- Career line for icons/AP tint: match EnemyPlayer:LoadFromScenarioData → Enemy.ScenarioCareerIdToLine[careerId] first,
--- then RoR Icons reverse-map when careerId is in Careers-names space; raw roster careerLine only if still unknown.
local function ScenarioCareerLineFromScenarioPlayer(player)
    if type(UnitFramesScenario.GetCareerLineFromPlayer) ~= "function" then
        return nil
    end
    return UnitFramesScenario.GetCareerLineFromPlayer(player)
end

local function GetMergedScenarioHealthPercent(groupIndex, memberIndex, player)
    if type(UnitFramesScenario.GetMergedHealthPercent) ~= "function" then
        return tonumber(player and player.health) or 0
    end
    return UnitFramesScenario.GetMergedHealthPercent(m_scenarioHitHp, groupIndex, memberIndex, player)
end

local function ClampPercent(v)
    if type(UnitFramesScenario.ClampPercent) ~= "function" then
        local n = tonumber(v) or 0
        if n < 0 then n = 0 end
        if n > 100 then n = 100 end
        return n
    end
    return UnitFramesScenario.ClampPercent(v)
end

--- Scenario roster / hits often carry float noise; sub-1% reads as dead UX-wise (stock ScenarioGroupWindow uses integer % bands).
local function SnapScenarioHpPercentNearZero(hpPct)
    if type(UnitFramesScenario.SnapHpPercentNearZero) ~= "function" then
        local x = ClampPercent(hpPct)
        if x > 0 and x < 1 then
            return 0
        end
        return x
    end
    return UnitFramesScenario.SnapHpPercentNearZero(hpPct)
end

--- Integer HP % for labels + bar fill in party, warband, and scenario (uniform rounding).
--- snapNearZero: teammates / roster rows — mirrors scenario hits noise handling; false for local player row (cur/max-derived %).
local function RoundHpPercentForDisplay(hpPct, snapNearZero)
    if type(UnitFramesScenario.RoundHpPercentForDisplay) ~= "function" then
        local x = ClampPercent(tonumber(hpPct) or 0)
        if snapNearZero then
            x = SnapScenarioHpPercentNearZero(x)
        end
        return math.floor(x + 0.5)
    end
    return UnitFramesScenario.RoundHpPercentForDisplay(hpPct, snapNearZero)
end

local function RoundApPercentForDisplay(apPct)
    if type(UnitFramesScenario.RoundApPercentForDisplay) ~= "function" then
        return math.floor(ClampPercent(tonumber(apPct) or 0) + 0.5)
    end
    return UnitFramesScenario.RoundApPercentForDisplay(apPct)
end

local function RoundScenarioHpForDisplay(hpPct, snapNearZero)
    if type(UnitFramesScenario.RoundScenarioHpForDisplay) ~= "function" then
        return RoundHpPercentForDisplay(hpPct, snapNearZero)
    end
    return UnitFramesScenario.RoundScenarioHpForDisplay(hpPct, snapNearZero)
end

--- Minimal warband-shaped row for targeting / borders (scenario roster lacks PartyUtils fields).
local function ScenarioPlayerAsTargetMember(player, groupIndex, memberIndex)
    if type(UnitFramesScenario.BuildTargetMember) ~= "function" then
        return nil
    end
    return UnitFramesScenario.BuildTargetMember(player, groupIndex, memberIndex, m_scenarioHitHp, NamesMatch)
end

--- Resolve roster player + server slot for a scenario UI row (displaySlot = Member suffix). rosterSlot keys m_scenarioHitHp / merged HP.
--- groups: optional result of BuildScenarioGroupMap() when sort is off (avoids rebuilding every slot).
local function TryGetScenarioDisplayRow(groupIndex, displaySlot, groups)
    if type(UnitFramesScenario.TryGetDisplayRow) ~= "function" then
        return nil, nil
    end
    return UnitFramesScenario.TryGetDisplayRow(groupIndex, displaySlot, {
        sortByRole = ShouldSortPartyMembersByRole(),
        displayPlan = m_scenarioDisplayPlan,
        groups = groups,
        namesMatchFn = NamesMatch,
        memberHasDisplayNameFn = MemberHasDisplayName,
    })
end

local function RefreshTargetBorders()
    if not m_enabled then
        return
    end
    local mode = GetActiveUnitFramesDisplayMode()
    if mode == "scenario" then
        local groups = BuildScenarioGroupMap()
        for groupIndex = 1, c_MAX_GROUP_WINDOWS do
            for displaySlot = 1, c_GROUP_MEMBERS do
                local memberWindow = MemberWindowName(groupIndex, displaySlot)
                local border = memberWindow .. "TargetBorder"
                if DoesWindowExist(border) then
                    local player, rosterSlot = TryGetScenarioDisplayRow(groupIndex, displaySlot, groups)
                    local pseudo = ScenarioPlayerAsTargetMember(player, groupIndex, rosterSlot or displaySlot)
                    WindowSetShowing(border, IsMemberCurrentFriendlyTarget(pseudo))
                end
            end
        end
        return
    end
    if mode == "warband" or mode == "warband_party1" then
        local maxG = (mode == "warband_party1") and 1 or c_WARBAND_GROUPS
        for groupIndex = 1, maxG do
            for memberIndex = 1, c_GROUP_MEMBERS do
                local memberWindow = MemberWindowName(groupIndex, memberIndex)
                local border = memberWindow .. "TargetBorder"
                if DoesWindowExist(border) then
                    local member = TryGetWarbandMember(groupIndex, memberIndex)
                    WindowSetShowing(border, IsMemberCurrentFriendlyTarget(member))
                end
            end
        end
        return
    end
    if mode == "party" then
        for memberIndex = 1, c_GROUP_MEMBERS do
            local memberWindow = MemberWindowName(1, memberIndex)
            local border = memberWindow .. "TargetBorder"
            if DoesWindowExist(border) then
                local member = TryGetPartyFrameMember(1, memberIndex)
                WindowSetShowing(border, IsMemberCurrentFriendlyTarget(member))
            end
        end
    end
end

local function SetMouseOverBorderShowing(memberWindow, show)
    local border = tostring(memberWindow or "") .. "MouseOverBorder"
    if DoesWindowExist(border) then
        WindowSetShowing(border, show == true)
    end
end

local function RefreshMouseOverBorders()
    if not m_enabled then
        m_mouseOverMemberWindow = nil
    end

    for groupIndex = 1, c_MAX_GROUP_WINDOWS do
        for memberIndex = 1, c_GROUP_MEMBERS do
            local memberWindow = MemberWindowName(groupIndex, memberIndex)
            SetMouseOverBorderShowing(memberWindow, m_mouseOverMemberWindow == memberWindow)
        end
    end
end

function UnitFrames.OnMemberMouseOver()
    local groupIndex, memberIndex = GetGroupMemberIndicesFromWindowName(SystemData.ActiveWindow.name)
    if groupIndex == nil or memberIndex == nil then
        return
    end

    local memberWindow = MemberWindowName(groupIndex, memberIndex)
    if m_mouseOverMemberWindow ~= memberWindow then
        if m_mouseOverMemberWindow ~= nil then
            SetMouseOverBorderShowing(m_mouseOverMemberWindow, false)
        end
        m_mouseOverMemberWindow = memberWindow
    end

    SetMouseOverBorderShowing(memberWindow, true)
end

function UnitFrames.OnMemberMouseOverEnd()
    local groupIndex, memberIndex = GetGroupMemberIndicesFromWindowName(SystemData.ActiveWindow.name)
    if groupIndex ~= nil and memberIndex ~= nil then
        local memberWindow = MemberWindowName(groupIndex, memberIndex)
        SetMouseOverBorderShowing(memberWindow, false)
        if m_mouseOverMemberWindow == memberWindow then
            m_mouseOverMemberWindow = nil
        end
        return
    end

    if m_mouseOverMemberWindow ~= nil then
        SetMouseOverBorderShowing(m_mouseOverMemberWindow, false)
        m_mouseOverMemberWindow = nil
    end
end

local function NameLooksPresent(name)
    if name == nil or name == L"" or name == "" then
        return false
    end
    local key = FixScenarioMapNameKey(name)
    return key ~= nil and key ~= ""
end

local function ApplyDeferredFriendlyTarget()
    if not m_pendingFriendlyTargetRefresh then
        return
    end
    m_pendingFriendlyTargetRefresh = false

    local id = 0
    local name = nil
    local tp = CustomUI.TargetPresence
    if type(tp) == "table" then
        if type(tp.GetEntityId) == "function" then
            id = tonumber(tp.GetEntityId(c_FRIENDLY_TARGET)) or 0
        end
        if type(tp.GetName) == "function" then
            name = tp.GetName(c_FRIENDLY_TARGET)
        end
        if type(tp.ShouldShow) == "function" and tp.ShouldShow(c_FRIENDLY_TARGET) ~= true then
            m_currentTargetId = 0
            m_currentTargetName = nil
            RefreshTargetBorders()
            return
        end
    end

    if type(TargetInfo) == "table" then
        if id == 0 and type(TargetInfo.UnitEntityId) == "function" then
            id = tonumber(TargetInfo:UnitEntityId(c_FRIENDLY_TARGET)) or 0
        end
        if not NameLooksPresent(name) and type(TargetInfo.UnitName) == "function" then
            name = TargetInfo:UnitName(c_FRIENDLY_TARGET)
        end
    end

    if id == 0 and not NameLooksPresent(name) then
        m_currentTargetId = 0
        m_currentTargetName = nil
    else
        if id ~= 0 then
            m_currentTargetId = id
        end
        if NameLooksPresent(name) then
            if type(name) == "string" then
                name = towstring(name)
            end
            m_currentTargetName = name
        end
    end
    RefreshTargetBorders()
end

function UnitFrames.OnTargetUpdated(targetClassification, targetId, targetType)
    if targetClassification ~= c_FRIENDLY_TARGET then
        return
    end
    -- targetId is often 0 on friendly HP/status ticks (TargetPresence / NerfedButtons).
    -- Do not clear the selector here; resolve from TargetInfo next frame after UpdateFromClient.
    local id = tonumber(targetId) or 0
    if id ~= 0 then
        m_currentTargetId = id
        RefreshTargetBorders()
    end
    m_pendingFriendlyTargetRefresh = true
end

IsScenarioModeActive = function()
    if GameData == nil or GameData.Player == nil then
        return false
    end
    local p = GameData.Player
    if p.isInScenario == true or p.isInSiege == true then
        return true
    end
    -- Do not use isInScenarioGroup — it lingers in the scenario queue and is not an instance
    -- (same rule as KillTracker). Roster rows can still arrive before isInScenario flips on zone-in.
    return ScenarioRosterHasAssignedGroups()
end

IsWarbandModeActive = function()
    if IsScenarioModeActive() then
        return false
    end

    if type(IsWarBandActive) == "function" then
        return IsWarBandActive()
    end

    return false
end

local function GroupWindowName(groupIndex)
    return "CustomUIUnitFramesGroup" .. groupIndex .. "Window"
end

MemberWindowName = function(groupIndex, memberIndex)
    return GroupWindowName(groupIndex) .. "Member" .. memberIndex
end

local function IsLayoutEditorReady()
    return type(LayoutEditor) == "table"
        and type(LayoutEditor.RegisterWindow) == "function"
        and type(LayoutEditor.UserShow) == "function"
        and type(LayoutEditor.UserHide) == "function"
        and type(LayoutEditor.windowsList) == "table"
end

local function ForEachWindow(windowList, callback)
    if type(callback) ~= "function" then
        return
    end

    for _, windowName in ipairs(windowList or {}) do
        callback(windowName)
    end
end

local function SafeLayoutRegister(windowName, displayName, description)
    if not IsLayoutEditorReady() then
        return false
    end

    if not DoesWindowExist(windowName) then
        return false
    end

    if LayoutEditor.windowsList[windowName] ~= nil then
        return true
    end

    LayoutEditor.RegisterWindow(windowName, displayName, description, false, false, true, nil)
    return LayoutEditor.windowsList[windowName] ~= nil
end

SafeLayoutUserShow = function(windowName)
    if not DoesWindowExist(windowName) then
        return
    end
    if IsLayoutEditorReady() and LayoutEditor.windowsList[windowName] ~= nil then
        LayoutEditor.UserShow(windowName)
        return
    end
    -- Fallback: if the layout editor isn't ready/registered yet, still show the window.
    if type(WindowSetShowing) == "function" then
        WindowSetShowing(windowName, true)
    end
end

SafeLayoutUserHide = function(windowName)
    if not DoesWindowExist(windowName) then
        return
    end
    if IsLayoutEditorReady() and LayoutEditor.windowsList[windowName] ~= nil then
        LayoutEditor.UserHide(windowName)
        return
    end
    -- Fallback: if the layout editor isn't ready/registered yet, still hide the window.
    if type(WindowSetShowing) == "function" then
        WindowSetShowing(windowName, false)
    end
end

local function GetWindowSets()
    local events = CustomUI.UnitFramesEvents or {}
    return {
        customDualMode = events.CustomDualModeWindows or {},
        stockWarband = events.StockWarbandWindows or {},
        stockScenario = events.StockScenarioFloatingWindows or {},
    }
end

local function RegisterCustomWindowsForLayout()
    -- LayoutEditor owns persistence + browser entries + drag frames. Show/hide still works via
    -- WindowSetShowing if registration is not ready yet (early load / scenario transition).
    if not IsLayoutEditorReady() then
        return false
    end

    local windowSets = GetWindowSets()
    local expected = #(windowSets.customDualMode or {})
    if expected == 0 then
        return false
    end

    local registeredCount = 0

    for i, windowName in ipairs(windowSets.customDualMode) do
        local alreadyRegistered = LayoutEditor.windowsList[windowName] ~= nil
        local displayName = towstring("CustomUI: Unit Frames Group " .. tostring(i))
        local registered = SafeLayoutRegister(
            windowName,
            displayName,
            L"CustomUI UnitFrames dual-mode group window"
        )
        if registered then
            registeredCount = registeredCount + 1
            -- Only hide on first registration so Enable → InitializeWindow does not yank visible groups.
            if not alreadyRegistered then
                SafeLayoutUserHide(windowName)
            end
        end
    end

    return registeredCount == expected
end

local function HideAllStockWindows()
    local windowSets = GetWindowSets()
    local function hideOne(windowName)
        if type(CustomUI.HideStockForReplace) == "function" then
            CustomUI.HideStockForReplace(windowName, m_stockReplaceTracked)
        else
            SafeLayoutUserHide(windowName)
        end
    end
    ForEachWindow(windowSets.stockWarband, hideOne)
    ForEachWindow(windowSets.stockScenario, hideOne)
end

local function HideAllCustomWindows()
    local windowSets = GetWindowSets()
    ForEachWindow(windowSets.customDualMode, SafeLayoutUserHide)
end

local function SetMemberWindowShowing(groupIndex, memberIndex, isShowing)
    local memberWindow = MemberWindowName(groupIndex, memberIndex)
    if DoesWindowExist(memberWindow) then
        WindowSetShowing(memberWindow, isShowing)
    end
end

--- Engine window names are often wstrings; string.match fails unless normalized.
local function NarrowWindowName(raw)
    if raw == nil then
        return ""
    end
    if type(raw) == "string" then
        return raw
    end
    if type(WStringToString) == "function" then
        return CustomUI.NarrowWString(raw)
    end
    return tostring(raw) or ""
end

local function SetUnitFramesTickWindowShowing(show)
    if not DoesWindowExist(c_ROOT_WINDOW_NAME) or type(WindowSetShowing) ~= "function" then
        return
    end
    WindowSetShowing(c_ROOT_WINDOW_NAME, show == true)
end

local function IsUnitFramesMemberWindowName(windowName)
    local narrow = NarrowWindowName(windowName)
    if narrow == "" then
        return false
    end

    return string.match(narrow, "^CustomUIUnitFramesGroup%d+WindowMember%d+$") ~= nil
end

local function SetUnitFramesBackgroundAlpha(alpha)
    for groupIndex = 1, c_MAX_GROUP_WINDOWS do
        for memberIndex = 1, c_GROUP_MEMBERS do
            local memberWindow = MemberWindowName(groupIndex, memberIndex)
            local backgroundWindow = memberWindow .. "Background"
            if DoesWindowExist(backgroundWindow) then
                WindowSetAlpha(backgroundWindow, alpha)
            end
        end
    end
end

local function ClampAlpha(value)
    local alpha = tonumber(value)
    if alpha == nil then
        return c_OPACITY_MIN
    end

    if alpha < c_OPACITY_MIN then
        return c_OPACITY_MIN
    end

    if alpha > c_OPACITY_MAX then
        return c_OPACITY_MAX
    end

    if alpha >= c_OPACITY_FULL_SNAP_THRESHOLD then
        return c_OPACITY_MAX
    end

    return alpha
end

local function GetStockWarbandBackgroundAlpha()
    local stockBackgroundWindow = "BattlegroupHUDGroup1LayoutWindowMember1Background"
    if DoesWindowExist(stockBackgroundWindow) then
        local liveAlpha = tonumber(WindowGetAlpha(stockBackgroundWindow))
        if liveAlpha ~= nil then
            if liveAlpha < 0 then
                return 0
            end
            if liveAlpha > 1 then
                return 1
            end
            return liveAlpha
        end
    end

    if type(BattlegroupHUD) ~= "table"
    or type(BattlegroupHUD.WindowSettings) ~= "table" then
        return nil
    end

    local alpha = tonumber(BattlegroupHUD.WindowSettings.backgroundAlpha)
    if alpha == nil then
        return nil
    end

    if alpha < 0 then
        return 0
    end

    if alpha > 1 then
        return 1
    end

    return alpha
end

local function SetStockWarbandBackgroundAlpha(alpha)
    if type(BattlegroupHUD) ~= "table" then
        return
    end

    local resolvedAlpha = ClampAlpha(alpha)

    if type(BattlegroupHUD.WindowSettings) ~= "table" then
        BattlegroupHUD.WindowSettings = {}
    end

    BattlegroupHUD.WindowSettings.backgroundAlpha = resolvedAlpha

    if type(BattlegroupHUD.SetBackgroundAlpha) == "function" then
        BattlegroupHUD.SetBackgroundAlpha(resolvedAlpha)
    end
end

local function IsWarbandGroupVisibleByStockToggle(groupIndex)
    if EA_Window_OpenPartyManage == nil then
        return true
    end

    local buttonName = "EA_Window_OpenPartyManageWarband" .. groupIndex .. "Show"
    if not DoesWindowExist(buttonName) then
        return true
    end

    return ButtonGetPressedFlag(buttonName)
end

local function IsScenarioGroupVisibleByStockToggle(groupIndex)
    local buttonName = "ScenarioGroupWindowGroup" .. groupIndex .. "VisibleButton"
    if DoesWindowExist(buttonName) then
        return ButtonGetPressedFlag(buttonName)
    end

    if ScenarioGroupWindow ~= nil
    and ScenarioGroupWindow.GroupWindowSettings ~= nil
    and ScenarioGroupWindow.GroupWindowSettings.floatingVisibility ~= nil then
        local saved = ScenarioGroupWindow.GroupWindowSettings.floatingVisibility[groupIndex]
        if saved ~= nil then
            return saved
        end
    end

    -- Fallback to visible when scenario controls are not available.
    return true
end

--- README §Notes anchor order: ring.top (target) ↔ crown.bottom (anchored child).
local function LayoutUnitFramesLeaderCrownOnCareerRing(groupLeaderIconWin, memberWindow)
    if groupLeaderIconWin == nil or memberWindow == nil then
        return
    end
    local ringWin = memberWindow .. "CareerIconRing"
    if not DoesWindowExist(groupLeaderIconWin) or not DoesWindowExist(ringWin) then
        return
    end
    local scale = c_UF_CAREER_ICON_DRAW / c_GI_ROSTER_ICON_DRAW_REF
    local crownW = math.floor(c_UF_LEADER_CROWN_TEX_W * scale + 0.5)
    local crownH = math.floor(c_UF_LEADER_CROWN_TEX_H * scale + 0.5)
    local touchY = math.max(1, math.floor(c_UF_LEADER_CROWN_ANCHOR_TOUCH_OFFSET_Y * crownH / c_UF_LEADER_CROWN_TEX_H + 0.5))

    WindowClearAnchors(groupLeaderIconWin)
    WindowSetDimensions(groupLeaderIconWin, crownW, crownH)
    WindowAddAnchor(groupLeaderIconWin, "top", ringWin, "bottom", c_UF_LEADER_CROWN_ANCHOR_OPTICAL_OFFSET_X, touchY)
    DynamicImageSetTexture(groupLeaderIconWin, c_UF_LEADER_CROWN_TEXTURE, c_UF_LEADER_CROWN_TEX_X, c_UF_LEADER_CROWN_TEX_Y)
    DynamicImageSetTextureDimensions(groupLeaderIconWin, crownW, crownH)
end

local function ApplyUnitFramesCareerIconRingTint(memberWindow, careerLine, playerName)
    local ringWin = memberWindow .. "CareerIconRing"
    if not DoesWindowExist(ringWin) then
        return
    end
    if careerLine == nil then
        WindowSetShowing(ringWin, false)
        return
    end
    DynamicImageSetTexture(ringWin, c_UF_CAREER_RING_TEXTURE, c_UF_CAREER_RING_TEX_X, c_UF_CAREER_RING_TEX_Y)
    DynamicImageSetTextureDimensions(ringWin, c_UF_CAREER_RING_TEX_DIM, c_UF_CAREER_RING_TEX_DIM)
    WindowSetDimensions(ringWin, c_UF_CAREER_RING_OUTER, c_UF_CAREER_RING_OUTER)
    local r, g, b
    if playerName then
        r, g, b = UnitFramesCareerRingRgbForPlayer(playerName, careerLine)
    else
        r, g, b = UnitFramesCareerRingRgbForCareerLine(careerLine)
    end
    WindowSetTintColor(ringWin, r, g, b)
    WindowSetShowing(ringWin, true)
end

local function ApplyUnitFramesCareerIconTexture(memberWindow, iconTexture, iconX, iconY, careerLineForRing, playerName)
    local iconWin = memberWindow .. "CareerIcon"
    if not DoesWindowExist(iconWin) or iconTexture == nil then
        ApplyUnitFramesCareerIconRingTint(memberWindow, careerLineForRing, playerName)
        return
    end
    DynamicImageSetTexture(iconWin, iconTexture, iconX, iconY)
    DynamicImageSetTextureDimensions(iconWin, c_UF_CAREER_ICON_ATLAS, c_UF_CAREER_ICON_ATLAS)
    WindowSetDimensions(iconWin, c_UF_CAREER_ICON_DRAW, c_UF_CAREER_ICON_DRAW)
    ApplyUnitFramesCareerIconRingTint(memberWindow, careerLineForRing, playerName)
end

local function SetCareerIcon(memberWindow, member)
    ApplyUnitFramesCareerIconRingTint(memberWindow, nil)
    if member == nil or member.careerLine == nil then
        return
    end

    local iconId = Icons.GetCareerIconIDFromCareerLine(member.careerLine)
    if iconId == nil then
        return
    end

    local iconTexture, iconX, iconY = GetIconData(iconId)
    ApplyUnitFramesCareerIconTexture(memberWindow, iconTexture, iconX, iconY, member.careerLine, member.name)
end

local function SetMemberHpBarValues(memberWindow, maxVal, curVal)
    if maxVal == nil or curVal == nil then
        return
    end
    maxVal = tonumber(maxVal) or 100
    curVal = tonumber(curVal) or 0
    if maxVal < 1 then
        maxVal = 1
    end
    -- Always stop interpolate before applying: with interpolate="true", a slow
    -- 100→85 tween can leave the fill visually full while LabelHealth already shows 85%.
    for _, suffix in ipairs({ "HPBar", "HPBarTargetHud" }) do
        local w = memberWindow .. suffix
        if DoesWindowExist(w) then
            if type(StatusBarStopInterpolating) == "function" then
                StatusBarStopInterpolating(w)
            end
            StatusBarSetMaximumValue(w, maxVal)
            StatusBarSetCurrentValue(w, curVal)
        end
    end
end

local function SetScenarioCareerIcon(memberWindow, player)
    ApplyUnitFramesCareerIconRingTint(memberWindow, nil)
    if player == nil then
        return
    end

    local careerLine = ScenarioCareerLineFromScenarioPlayer(player)
    local iconId = nil
    if careerLine ~= nil then
        iconId = Icons.GetCareerIconIDFromCareerLine(careerLine)
    end
    if iconId == nil and player.careerId ~= nil then
        iconId = Icons.GetCareerIconIDFromCareerNamesID(player.careerId)
    end
    local ringLine = careerLine or tonumber(player.careerLine)
    if iconId == nil then
        ApplyUnitFramesCareerIconRingTint(memberWindow, ringLine, player.name)
        return
    end

    local iconTexture, iconX, iconY = GetIconData(iconId)
    ApplyUnitFramesCareerIconTexture(memberWindow, iconTexture, iconX, iconY, ringLine, player.name)
end

--- Local player: PartyUtils / GROUP_STATUS healthPercent often lags GameData.Player by one or more ticks.
--- Scenario path already paints self from hitPoints; party/warband must too or the self row sticks until the next status event.
--- One reused table: callers must read the fields before the next call.
local m_selfResourcePercents = { hpPct = 0, apPct = 0, dead = false }

local function TryGetSelfResourcePercents()
    local p = GameData and GameData.Player
    if p == nil then
        return nil
    end
    local hpCur = tonumber(p.hitPoints and p.hitPoints.current)
    local hpMax = tonumber(p.hitPoints and p.hitPoints.maximum)
    if hpCur == nil or hpMax == nil or hpMax < 1 then
        return nil
    end
    local apCur = tonumber(p.actionPoints and p.actionPoints.current) or 0
    local apMax = tonumber(p.actionPoints and p.actionPoints.maximum) or 1
    if apMax < 1 then
        apMax = 1
    end
    m_selfResourcePercents.hpPct = 100 * hpCur / hpMax
    m_selfResourcePercents.apPct = 100 * apCur / apMax
    m_selfResourcePercents.dead = hpCur <= 0
    return m_selfResourcePercents
end

local function SetMemberBars(memberWindow, member)
    local isSelfRow = GameData and GameData.Player and member and member.name
        and NamesMatch(member.name, GameData.Player.name)
    local hp
    local ap
    if isSelfRow then
        local selfRes = TryGetSelfResourcePercents()
        if selfRes ~= nil then
            local hpPct = selfRes.hpPct
            local apPct = selfRes.apPct
            hp = RoundHpPercentForDisplay(hpPct, false)
            ap = RoundApPercentForDisplay(apPct)
        else
            hp = RoundHpPercentForDisplay(member.healthPercent, false)
            ap = RoundApPercentForDisplay(member.actionPointPercent)
        end
    else
        hp = RoundHpPercentForDisplay(member.healthPercent, true)
        ap = RoundApPercentForDisplay(member.actionPointPercent)
    end

    if hp < 0 then hp = 0 end
    if hp > 100 then hp = 100 end
    if ap < 0 then ap = 0 end
    if ap > 100 then ap = 100 end

    SetMemberHpBarValues(memberWindow, 100, hp)
    StatusBarSetMaximumValue(memberWindow .. "APBar", 100)
    StatusBarSetCurrentValue(memberWindow .. "APBar", ap)
    ApplyUnitFramesApBarWindowShowing(memberWindow)
end

local function SetScenarioMemberBars(memberWindow, player, groupIndex, memberIndex)
    -- Local player: match PlayerStatusWindow — absolute current/max on bars (not 0–100 scale).
    if player ~= nil and GameData and GameData.Player and GameData.Player.name
        and NamesMatch(player.name, GameData.Player.name) then
        local p = GameData.Player
        local hpCur = tonumber(p.hitPoints and p.hitPoints.current) or 0
        local hpMax = tonumber(p.hitPoints and p.hitPoints.maximum) or 1
        local apCur = tonumber(p.actionPoints and p.actionPoints.current) or 0
        local apMax = tonumber(p.actionPoints and p.actionPoints.maximum) or 1
        if hpMax < 1 then hpMax = 1 end
        if apMax < 1 then apMax = 1 end
        SetMemberHpBarValues(memberWindow, hpMax, hpCur)
        StatusBarSetMaximumValue(memberWindow .. "APBar", apMax)
        StatusBarSetCurrentValue(memberWindow .. "APBar", apCur)
        ApplyUnitFramesApBarWindowShowing(memberWindow)
        return
    end

    local hp = tonumber(player.health) or 0
    if groupIndex ~= nil and memberIndex ~= nil then
        hp = GetMergedScenarioHealthPercent(groupIndex, memberIndex, player)
    end
    -- Self uses absolute HP bar above; this path is roster/teammates only — same snap+integer rounding as scenario labels.
    hp = RoundHpPercentForDisplay(hp, true)
    local ap = RoundApPercentForDisplay(player.ap)

    if hp < 0 then hp = 0 end
    if hp > 100 then hp = 100 end
    if ap < 0 then ap = 0 end
    if ap > 100 then ap = 100 end

    SetMemberHpBarValues(memberWindow, 100, hp)
    StatusBarSetMaximumValue(memberWindow .. "APBar", 100)
    -- Match ScenarioGroupWindow.UpdateSingleMemberHitPoints: AP reads 0 while dead.
    if hp <= 0 then
        StatusBarSetCurrentValue(memberWindow .. "APBar", 0)
    else
        StatusBarSetCurrentValue(memberWindow .. "APBar", ap)
    end
    ApplyUnitFramesApBarWindowShowing(memberWindow)
end

--- Match ScenarioGroupWindow.UpdateSingleMemberHitPoints: alive iff hp==100 or (0 < hp < 100). Uses integer percent only.
local function ScenarioStockAliveIntegerBand(hpRounded)
    if type(UnitFramesScenario.IsAliveIntegerBand) ~= "function" then
        local h = tonumber(hpRounded) or 0
        if h == 100 then
            return true
        end
        if h > 0 and h < 100 then
            return true
        end
        return false
    end
    return UnitFramesScenario.IsAliveIntegerBand(hpRounded)
end

local function ScenarioHitsExplicitZero(groupIndex, memberIndex)
    if type(UnitFramesScenario.HitsExplicitZero) ~= "function" then
        local t = m_scenarioHitHp[groupIndex]
        if t == nil then
            return false
        end
        local hit = t[memberIndex]
        return hit ~= nil and tonumber(hit) == 0
    end
    return UnitFramesScenario.HitsExplicitZero(m_scenarioHitHp, groupIndex, memberIndex)
end

local function TryBuildSelfScenarioRow()
    if type(UnitFramesScenario.BuildSelfRow) ~= "function" then
        return nil
    end
    return UnitFramesScenario.BuildSelfRow()
end

local function IsSelfScenarioName(name)
    if type(UnitFramesScenario.IsSelfName) ~= "function" then
        return false
    end
    return UnitFramesScenario.IsSelfName(name, NamesMatch)
end

local function ResolveScenarioPlayer(player)
    if type(UnitFramesScenario.ResolvePlayer) ~= "function" then
        return player
    end
    return UnitFramesScenario.ResolvePlayer(player, NamesMatch)
end

local function KickScenarioDistanceScan()
    if type(UnitFramesScenario.KickDistanceScan) == "function" then
        UnitFramesScenario.KickDistanceScan()
    end
end

local function ScanScenarioDistancesFromMapPoints()
    CustomUI.Perf.Begin("UF.ScenDist")
    local groups = BuildScenarioGroupMap()
    local distanceByKey = m_scenarioDistanceByKey
    local updated = 0
    if type(UnitFramesScenario.TickDistanceScan) == "function" then
        distanceByKey, updated = UnitFramesScenario.TickDistanceScan(groups, {
            fixMapNameKeyFn = FixScenarioMapNameKey,
            mapWindowName = "EA_Window_OverheadMapMapDisplay",
            distantDistance = c_DISTANT_DISTANCE,
        })
    end

    local previous = m_scenarioDistanceByKey
    m_scenarioDistanceByKey = distanceByKey or {}

    -- Rebuild when distant flags change, including drop-only wraps (updated may be 0).
    if ScenarioDistantFlagsChanged(previous, m_scenarioDistanceByKey) then
        DebugLog("Scenario distance scan: distant flags changed; updated=" .. tostring(updated))
        if m_enabled and m_windowsInitialized and GetActiveUnitFramesDisplayMode() == "scenario" then
            ShowScenarioDualModeWindows()
        end
    end
    CustomUI.Perf.End("UF.ScenDist")
end

--- showBars is legacy (reserved). dimFrames: frame-wide DimOverlay only (offline / distant) — no per-widget alpha fade.
--- Row backdrop stays the same EA_FullResizeImage tint as stock BGMember; do not hide it (stock keeps it when distant).
--- LabelHealth: always white at full opacity; career ring/icon/HP/AP bars stay at 1.0 unless DimOverlay covers them.
--- careerLineForHpTint: used when useTargetHudHpBarTexture — foreground archetype tint; background red (missing HP).
local function ApplyStatusSettings(memberWindow, showBars, dimFrames, careerLineForHpTint, playerName)
    LabelSetTextColor(memberWindow .. "LabelHealth", 255, 255, 255)
    WindowSetFontAlpha(memberWindow .. "LabelHealth", 1.0)
    local useTh = ShouldUseTargetHudHpBarTexture()
    local hpClassic = memberWindow .. "HPBar"
    local hpTh = memberWindow .. "HPBarTargetHud"
    local dimOverlay = memberWindow .. "DimOverlay"

    if DoesWindowExist(dimOverlay) then
        local showDim = dimFrames == true
        WindowSetShowing(dimOverlay, showDim)
        if showDim then
            WindowSetAlpha(dimOverlay, 0.5)
        end
    end

    if DoesWindowExist(hpClassic) then
        WindowSetShowing(hpClassic, showBars and not useTh)
        WindowSetAlpha(hpClassic, 1.0)
    end
    if DoesWindowExist(hpTh) then
        WindowSetShowing(hpTh, showBars and useTh)
        WindowSetAlpha(hpTh, 1.0)
        if useTh and showBars then
            local fr, fg, fb = UnitFramesHpBarArchetypeRgbForPlayer(playerName, careerLineForHpTint)
            StatusBarSetForegroundTint(hpTh, fr, fg, fb)
            StatusBarSetBackgroundTint(hpTh, c_UF_TARGETHUD_HP_MISSING_R, c_UF_TARGETHUD_HP_MISSING_G, c_UF_TARGETHUD_HP_MISSING_B)
        end
    end
    
    local ringWin = memberWindow .. "CareerIconRing"
    local iconWin = memberWindow .. "CareerIcon"
    if DoesWindowExist(ringWin) then
        WindowSetAlpha(ringWin, 1.0)
    end
    if DoesWindowExist(iconWin) then
        WindowSetAlpha(iconWin, 1.0)
    end

    WindowSetShowing(memberWindow .. "Background", true)
    local bgWin = memberWindow .. "Background"
    if DoesWindowExist(bgWin) then
        local a = UnitFrames.WindowSettings and UnitFrames.WindowSettings.backgroundAlpha
        if a == nil then
            a = c_DEFAULT_BACKGROUND_ALPHA
        end
        WindowSetAlpha(bgWin, ClampAlpha(a))
    end
    local apBar = memberWindow .. "APBar"
    if DoesWindowExist(apBar) then
        WindowSetAlpha(apBar, 1.0)
    end
    ApplyUnitFramesApBarWindowShowing(memberWindow)
end

--- BattlegroupHUD.SingleMemberUpdate name colors: RvR → yellow; else NAME_COLOR_PLAYER (final assignment wins over dead/offline tint).
local function ApplyMemberLabelNameColor(memberWindow, isRvrFlagged)
    if isRvrFlagged then
        LabelSetTextColor(memberWindow .. "LabelName", DefaultColor.YELLOW.r, DefaultColor.YELLOW.g, DefaultColor.YELLOW.b)
    else
        LabelSetTextColor(memberWindow .. "LabelName", DefaultColor.NAME_COLOR_PLAYER.r, DefaultColor.NAME_COLOR_PLAYER.g, DefaultColor.NAME_COLOR_PLAYER.b)
    end
end

local function ApplyDistantHealthIndicator(memberWindow, showClock)
    local icon = memberWindow .. "DistantIcon"
    local skull = memberWindow .. "SkullIcon"
    local skullShowing = DoesWindowExist(skull) and WindowGetShowing(skull)
    if DoesWindowExist(icon) then
        WindowSetShowing(icon, showClock == true and not skullShowing)
    end
end

local function SafePartyUtilsGetWarbandMember(dataParty, memberIndex)
    if type(UnitFramesWarband.GetWarbandDisplayMember) == "function" then
        return UnitFramesWarband.GetWarbandDisplayMember(dataParty, memberIndex)
    end
    if type(UnitFramesRoster.GetWarbandMember) ~= "function" then
        return nil
    end
    return UnitFramesRoster.GetWarbandMember(dataParty, memberIndex)
end

TryGetWarbandMember = function(groupIndex, memberIndex)
    if type(PartyUtils) ~= "table" or type(PartyUtils.GetWarbandMember) ~= "function" then
        return nil
    end

    local dataParty = groupIndex
    if m_warbandPartyOnlyDataPartyIndex ~= nil and groupIndex == 1 then
        dataParty = m_warbandPartyOnlyDataPartyIndex
    end
    if ShouldSortPartyMembersByRole() then
        local row = m_warbandSortedDisplayMembers[dataParty]
        if row ~= nil then
            return row[memberIndex]
        end
    end
    return SafePartyUtilsGetWarbandMember(dataParty, memberIndex)
end

local function BuildLocalPlayerPartyMemberSnapshot()
    if type(UnitFramesRoster.BuildLocalPlayerSnapshot) ~= "function" then
        return nil
    end
    return UnitFramesRoster.BuildLocalPlayerSnapshot()
end

--- Plain-party source rows: slot 1 = local snapshot; mates = PartyUtils.GetPartyMember / GetPartyData.
--- With sortPartyMembersByRole, display order is reshuffled (no slot-1 self guarantee).
local function GetPartySlotMemberForUnitFrames(memberIndex, fallbackData)
    if fallbackData == nil and type(UnitFramesWarband.GetPartyDisplayMember) == "function" then
        return UnitFramesWarband.GetPartyDisplayMember(memberIndex)
    end
    if type(UnitFramesRoster.GetPartySlotMember) ~= "function" then
        return nil
    end
    return UnitFramesRoster.GetPartySlotMember(memberIndex, fallbackData)
end

TryGetPartyFrameMember = function(groupIndex, memberIndex)
    if groupIndex ~= 1 then
        return nil
    end
    if ShouldSortPartyMembersByRole() and m_partySortedDisplayMembers ~= nil then
        return m_partySortedDisplayMembers[memberIndex]
    end
    return GetPartySlotMemberForUnitFrames(memberIndex, nil)
end

--- Member data for the painted row at (groupIndex, memberIndex). Must follow
--- GetActiveUnitFramesDisplayMode — never prefer raw warband slots while party
--- (or scenario) layout is showing, or career-icon tooltips / menus mismatch names.
local function ResolveDisplayedMember(groupIndex, memberIndex)
    if groupIndex == nil or memberIndex == nil then
        return nil
    end
    local mode = GetActiveUnitFramesDisplayMode()
    if mode == "party" then
        return TryGetPartyFrameMember(groupIndex, memberIndex)
    end
    if mode == "scenario" then
        local groups = BuildScenarioGroupMap()
        local player = select(1, TryGetScenarioDisplayRow(groupIndex, memberIndex, groups))
        player = player ~= nil and ResolveScenarioPlayer(player) or nil
        if player == nil or not MemberHasDisplayName(player) then
            return nil
        end
        local line = ScenarioCareerLineFromScenarioPlayer(player)
        return {
            name = player.name,
            level = tonumber(player.rank) or tonumber(player.level) or 0,
            battleLevel = tonumber(player.battleRank) or tonumber(player.battleLevel) or 0,
            zoneNum = nil,
            isRVRFlagged = false,
            online = true,
            careerLine = line,
            careerName = (line ~= nil and GetCareerLine(line, nil)) or L"",
        }
    end
    if mode == "warband" or mode == "warband_party1" then
        return TryGetWarbandMember(groupIndex, memberIndex)
    end
    return nil
end

GetGroupMemberIndicesFromWindowName = function(windowName)
    local narrow = NarrowWindowName(windowName)
    local groupIndex, memberIndex = string.match(narrow or "", "^CustomUIUnitFramesGroup(%d+)WindowMember(%d+)")
    groupIndex = tonumber(groupIndex)
    memberIndex = tonumber(memberIndex)

    if groupIndex == nil or memberIndex == nil then
        return nil, nil
    end

    return groupIndex, memberIndex
end

--- HP/AP bars and labels sit above the member root; hit-tested widget is often a child, not BGMember.
--- Walk parents from SystemData.MouseOverWindow (stock pattern) until we hit CustomUIUnitFramesGroup*WindowMember*.
local function ResolveMemberWindowFromHoverWindowChain(startWindowName)
    local cur = NarrowWindowName(startWindowName)
    if cur == "" then
        return nil
    end
    local depth = 0
    while depth < 32 do
        local gi, mi = GetGroupMemberIndicesFromWindowName(cur)
        if gi ~= nil and mi ~= nil then
            return MemberWindowName(gi, mi)
        end
        if type(WindowGetParent) ~= "function" then
            break
        end
        if not DoesWindowExist(cur) then
            break
        end
        local parent = WindowGetParent(cur)
        if parent == nil or parent == "" then
            break
        end
        local nextNarrow = NarrowWindowName(parent)
        if nextNarrow == "" or nextNarrow == cur then
            break
        end
        cur = nextNarrow
        depth = depth + 1
    end
    return nil
end

--- True when at least one custom dual-mode group container is engine-visible (hit-testable subtree).
--- Used to skip global hover polling in Update when no surface can be hovered and no stale border to clear.
local function AnyCustomGroupWindowShowing()
    for groupIndex = 1, c_MAX_GROUP_WINDOWS do
        local gw = GroupWindowName(groupIndex)
        if DoesWindowExist(gw) and WindowGetShowing(gw) then
            return true
        end
    end
    return false
end

local function SyncMouseOverBorderFromGlobalHover()
    if not m_enabled or not m_windowsInitialized then
        return
    end
    local startName = nil
    local mo = SystemData and SystemData.MouseOverWindow
    if type(mo) == "table" and mo.name ~= nil then
        startName = mo.name
    elseif type(mo) == "string" or type(mo) == "userdata" then
        startName = mo
    end
    -- Skip the parent-chain walk when the hovered window hasn't changed.
    if startName == m_lastHoverWindowName then
        return
    end
    m_lastHoverWindowName = startName
    local hoverMember = ResolveMemberWindowFromHoverWindowChain(startName)
    if hoverMember ~= m_mouseOverMemberWindow then
        m_mouseOverMemberWindow = hoverMember
        RefreshMouseOverBorders()
    end
end

local function SetMemberSkullIconShowing(memberWindow, show)
    local skull = tostring(memberWindow or "") .. "SkullIcon"
    if DoesWindowExist(skull) then
        WindowSetShowing(skull, show == true)
    end
    if show == true then
        local distant = tostring(memberWindow or "") .. "DistantIcon"
        if DoesWindowExist(distant) then
            WindowSetShowing(distant, false)
        end
    end
end

--- Career rank per row (party / warband / scenario). Local player prefers live GameData.Player.level.
local function CareerRankForMemberRow(member)
    if not MemberHasDisplayName(member) then
        return nil
    end
    if GameData and GameData.Player and GameData.Player.name
        and NamesMatch(member.name, GameData.Player.name) then
        local live = tonumber(GameData.Player.level)
        if live ~= nil then
            return live
        end
    end
    local r = tonumber(member.level) or tonumber(member.rank)
    if r ~= nil then
        return r
    end
    return nil
end

local function ApplyMemberCareerRankLabel(memberWindow, member)
    local labelWin = tostring(memberWindow or "") .. "LabelCareerRank"
    if not DoesWindowExist(labelWin) then
        return
    end
    local rank = CareerRankForMemberRow(member)
    if rank ~= nil then
        LabelSetText(labelWin, towstring(rank))
        WindowSetShowing(labelWin, true)
    else
        LabelSetText(labelWin, L"")
        WindowSetShowing(labelWin, false)
    end
end

local function RefreshCareerRankLabelsOnVisibleMemberRows()
    if not m_windowsInitialized or GameData == nil or GameData.Player == nil then
        return
    end
    local mode = GetActiveUnitFramesDisplayMode()
    for gi = 1, c_MAX_GROUP_WINDOWS do
        for mi = 1, c_GROUP_MEMBERS do
            local mw = MemberWindowName(gi, mi)
            if DoesWindowExist(mw) and WindowGetShowing(mw) then
                local member = nil
                if mode == "scenario" then
                    local groups = BuildScenarioGroupMap()
                    local player = select(1, TryGetScenarioDisplayRow(gi, mi, groups))
                    if MemberHasDisplayName(player) then
                        member = { name = player.name }
                    end
                elseif mode == "party" then
                    member = TryGetPartyFrameMember(gi, mi)
                else
                    member = TryGetWarbandMember(gi, mi)
                end
                ApplyMemberCareerRankLabel(mw, member)
            end
        end
    end
end

--- Force empty HP/AP when dead so skull cannot sit on a stale full (archetype-tinted) bar.
--- Must StatusBarStopInterpolating: both HP bars use interpolate="true"; SetCurrentValue(0) alone
--- can leave the fill at the previous visual value (skull + full green).
local function ForceMemberBarsDead(memberWindow)
    SetMemberHpBarValues(memberWindow, 100, 0)
    local apBar = tostring(memberWindow or "") .. "APBar"
    if DoesWindowExist(apBar) then
        if type(StatusBarStopInterpolating) == "function" then
            StatusBarStopInterpolating(apBar)
        end
        StatusBarSetMaximumValue(apBar, 100)
        StatusBarSetCurrentValue(apBar, 0)
    end
end

local function SetMemberTextAndState(memberWindow, member)
    local memberName = ToWString(member and member.name) or L""
    LabelSetText(memberWindow .. "LabelName", memberName)

    local isSelfRow = GameData and GameData.Player and member and member.name
        and NamesMatch(member.name, GameData.Player.name)
    local hpSource = member.healthPercent
    local selfDead = nil
    if isSelfRow then
        local selfRes = TryGetSelfResourcePercents()
        if selfRes ~= nil then
            -- Copy out now: the helper reuses one table on the next call.
            hpSource = selfRes.hpPct
            selfDead = selfRes.dead == true
        end
    end
    local hpRounded = RoundHpPercentForDisplay(hpSource, not isSelfRow)

    local healthText = towstring(hpRounded) .. L"%"
    local hpRaw = tonumber(hpSource) or 0

    -- Dead before distant so skull + corpse styling win when both apply.
    local isDead = hpRaw <= 0 and member.online == true
    if selfDead ~= nil then
        isDead = selfDead and member.online == true
    end

    local careerLine = member and member.careerLine
    local playerName = member and member.name
    local dimFrames = false
    if member.online ~= true then
        healthText = GetString(StringTables.Default.LABEL_PARTY_MEMBER_OFFLINE)
        dimFrames = true
        SetMemberSkullIconShowing(memberWindow, false)
    elseif isDead then
        healthText = L""
        SetMemberSkullIconShowing(memberWindow, true)
        -- Must run after SetMemberBars so dead styling wins over stale/interpolated fill.
        ForceMemberBarsDead(memberWindow)
    elseif member.isDistant then
        healthText = L""
        dimFrames = true
        SetMemberSkullIconShowing(memberWindow, false)
    else
        SetMemberSkullIconShowing(memberWindow, false)
    end

    ApplyStatusSettings(memberWindow, true, dimFrames, careerLine, playerName)
    LabelSetText(memberWindow .. "LabelHealth", healthText)
    ApplyDistantHealthIndicator(memberWindow, member.isDistant == true and member.online == true and not isDead)
    WindowSetGameActionData(memberWindow, GameData.PlayerActions.SET_TARGET, 0, memberName)

    if DoesWindowExist(memberWindow .. "TargetBorder") then
        WindowSetShowing(memberWindow .. "TargetBorder", IsMemberCurrentFriendlyTarget(member))
    end

    ApplyMemberCareerRankLabel(memberWindow, member)
end

local function SetScenarioMemberTextAndState(memberWindow, player, groupIndex, memberIndex)
    local playerName = ToWString(player and player.name) or L""
    LabelSetText(memberWindow .. "LabelName", playerName)
    local hpPct = tonumber(player.health) or 0
    if groupIndex ~= nil and memberIndex ~= nil then
        hpPct = GetMergedScenarioHealthPercent(groupIndex, memberIndex, player)
    end
    local selfScenario = player ~= nil and GameData and GameData.Player and GameData.Player.name
        and NamesMatch(player.name, GameData.Player.name)
    local selfHpCurZero = false
    if selfScenario and GameData.Player.hitPoints then
        local cur = tonumber(GameData.Player.hitPoints.current) or 0
        local max = tonumber(GameData.Player.hitPoints.maximum) or 1
        selfHpCurZero = (cur <= 0)
        if max > 0 then
            hpPct = ClampPercent(100 * cur / max)
        end
    end
    local hpDisplay = RoundScenarioHpForDisplay(hpPct, not selfScenario)

    WindowSetGameActionData(memberWindow, GameData.PlayerActions.SET_TARGET, 0, playerName)

    local careerLine = ScenarioCareerLineFromScenarioPlayer(player)
    if careerLine == nil and player ~= nil then
        careerLine = tonumber(player.careerLine)
    end

    local explicitHitsDead = (groupIndex ~= nil and memberIndex ~= nil) and ScenarioHitsExplicitZero(groupIndex, memberIndex)
    local isDead = explicitHitsDead
        or selfHpCurZero
        or not ScenarioStockAliveIntegerBand(hpDisplay)

    if DoesWindowExist(memberWindow .. "TargetBorder") then
        local pseudo = ScenarioPlayerAsTargetMember(player, groupIndex, memberIndex)
        WindowSetShowing(memberWindow .. "TargetBorder", IsMemberCurrentFriendlyTarget(pseudo))
    end

    -- Apply "distant" in scenario mode using map-point scan (Enemy-style).
    local isDistant = false
    local key = FixScenarioMapNameKey(player and player.name)
    local distInfo = key and m_scenarioDistanceByKey[key]
    if distInfo and distInfo.isDistant == true then
        isDistant = true
    end

    local dimFrames = false
    if isDead then
        LabelSetText(memberWindow .. "LabelHealth", L"")
        SetMemberSkullIconShowing(memberWindow, true)
        -- Must run after SetScenarioMemberBars so skull cannot sit on a full archetype-tinted bar.
        ForceMemberBarsDead(memberWindow)
    elseif isDistant then
        LabelSetText(memberWindow .. "LabelHealth", L"")
        dimFrames = true
        SetMemberSkullIconShowing(memberWindow, false)
    else
        LabelSetText(memberWindow .. "LabelHealth", towstring(hpDisplay) .. L"%")
        SetMemberSkullIconShowing(memberWindow, false)
    end

    ApplyStatusSettings(memberWindow, true, dimFrames, careerLine, player and player.name)

    ApplyMemberLabelNameColor(memberWindow, player and player.isRVRFlagged == true)

    ApplyDistantHealthIndicator(memberWindow, isDistant == true and not isDead)

    ApplyMemberCareerRankLabel(memberWindow, player)
end

local function UpdateWarbandMember(groupIndex, memberIndex, member)
    local memberWindow = MemberWindowName(groupIndex, memberIndex)
    if not DoesWindowExist(memberWindow) then
        return
    end

    -- Bars first; TextAndState applies skull and forces empty bars when dead.
    SetMemberBars(memberWindow, member)
    SetMemberTextAndState(memberWindow, member)
    SetCareerIcon(memberWindow, member)

    local groupLeaderIcon = GroupWindowName(groupIndex) .. "GroupLeaderIcon"

    if member.isGroupLeader then
        LayoutUnitFramesLeaderCrownOnCareerRing(groupLeaderIcon, memberWindow)
    end

    ApplyMemberLabelNameColor(memberWindow, member and member.isRVRFlagged == true)
end

--- @param respectStockWarbandToggle boolean|nil Default true — false forces visible when non-empty (CustomUI battlegroup "party only" mode).
--- @param warbandDataPartyIndex number|nil PartyUtils battlegroup party index for roster/stats; defaults to groupIndex (same slot on screen and in warband).
local function UpdateWarbandGroup(groupIndex, respectStockWarbandToggle, warbandDataPartyIndex)
    local groupWindow = GroupWindowName(groupIndex)
    if not DoesWindowExist(groupWindow) then
        return
    end

    if groupIndex > c_WARBAND_GROUPS then
        SafeLayoutUserHide(groupWindow)
        return
    end

    if respectStockWarbandToggle == nil then
        respectStockWarbandToggle = true
    end

    local dataParty = warbandDataPartyIndex or groupIndex
    local groupData = nil
    if type(UnitFramesWarband.BuildWarbandGroupData) == "function" then
        groupData = UnitFramesWarband.BuildWarbandGroupData(dataParty, {
            respectStockWarbandToggle = respectStockWarbandToggle,
            isGroupVisibleFn = IsWarbandGroupVisibleByStockToggle,
            sortByRole = ShouldSortPartyMembersByRole(),
            memberHasDisplayNameFn = MemberHasDisplayName,
            sortMembersFn = SortMembersForUnitFramesDisplay,
            toWString = ToWString,
        })
    end

    if groupData == nil then
        m_warbandSortedDisplayMembers[dataParty] = nil
        SafeLayoutUserHide(groupWindow)
        return
    end

    m_warbandSortedDisplayMembers[dataParty] = groupData.displayMembers

    if groupData.showGroup ~= true then
        SafeLayoutUserHide(groupWindow)
        return
    end

    SafeLayoutUserShow(groupWindow)

    local foundLeader = groupData.foundLeader == true

    for memberIndex = 1, c_GROUP_MEMBERS do
        local member = groupData.members and groupData.members[memberIndex]
        local memberName = ToWString(member and member.name)
        if member ~= nil and memberName ~= nil and memberName ~= L"" then
            SetMemberWindowShowing(groupIndex, memberIndex, true)
            UpdateWarbandMember(groupIndex, memberIndex, member)
        else
            SetMemberWindowShowing(groupIndex, memberIndex, false)
        end
    end

    WindowSetShowing(groupWindow .. "GroupLeaderIcon", foundLeader)
end

local function UpdatePartyOnlyGroup()
    local groupIndex = 1
    local groupWindow = GroupWindowName(groupIndex)
    if not DoesWindowExist(groupWindow) then
        return
    end

    local groupData = nil
    if type(UnitFramesWarband.BuildPartyGroupData) == "function" then
        groupData = UnitFramesWarband.BuildPartyGroupData({
            sortByRole = ShouldSortPartyMembersByRole(),
            memberHasDisplayNameFn = MemberHasDisplayName,
            sortMembersFn = SortMembersForUnitFramesDisplay,
            toWString = ToWString,
        })
    end
    m_partySortedDisplayMembers = groupData and groupData.displayMembers or nil

    local hasAny = groupData and groupData.hasAny == true
    local foundLeader = groupData and groupData.foundLeader == true

    for memberIndex = 1, c_GROUP_MEMBERS do
        local member = groupData and groupData.members and groupData.members[memberIndex] or nil
        local memberName = ToWString(member and member.name)
        if member ~= nil and memberName ~= nil and memberName ~= L"" then
            SetMemberWindowShowing(groupIndex, memberIndex, true)
            UpdateWarbandMember(groupIndex, memberIndex, member)
        else
            SetMemberWindowShowing(groupIndex, memberIndex, false)
        end
    end

    if hasAny then
        SafeLayoutUserShow(groupWindow)
    else
        SafeLayoutUserHide(groupWindow)
    end

    WindowSetShowing(groupWindow .. "GroupLeaderIcon", foundLeader)

    for g = 2, c_MAX_GROUP_WINDOWS do
        local gw = GroupWindowName(g)
        SafeLayoutUserHide(gw)
        if DoesWindowExist(gw) then
            WindowSetShowing(gw .. "GroupLeaderIcon", false)
        end
        for m = 1, c_GROUP_MEMBERS do
            SetMemberWindowShowing(g, m, false)
        end
    end
end

local function ShowPartyDualModeWindows()
    UpdatePartyOnlyGroup()
end

local function HideExtraGroupWindows(fromIndex)
    for g = fromIndex, c_MAX_GROUP_WINDOWS do
        local gw = GroupWindowName(g)
        SafeLayoutUserHide(gw)
        if DoesWindowExist(gw) then
            WindowSetShowing(gw .. "GroupLeaderIcon", false)
        end
        for m = 1, c_GROUP_MEMBERS do
            SetMemberWindowShowing(g, m, false)
        end
    end
end

local function ResolveLocalPlayerWarbandPartyIndex()
    if type(UnitFramesRoster.ResolveLocalPlayerWarbandPartyIndex) ~= "function" then
        return nil
    end
    return UnitFramesRoster.ResolveLocalPlayerWarbandPartyIndex()
end

local function ShowWarbandParty1DualModeWindows()
    local previousPartyIndex = m_warbandPartyOnlyDataPartyIndex
    local dataParty = ResolveLocalPlayerWarbandPartyIndex()
    if dataParty == nil then
        -- Keep last known party index so self HP/AP updates still resolve the correct party.
        if previousPartyIndex == nil then
            HideExtraGroupWindows(1)
        end
        return
    end
    m_warbandPartyOnlyDataPartyIndex = dataParty
    HideExtraGroupWindows(2)
    UpdateWarbandGroup(1, false, dataParty)
end

local function ShowWarbandDualModeWindows()
    for groupIndex = 1, c_MAX_GROUP_WINDOWS do
        UpdateWarbandGroup(groupIndex, true)
    end
end

-- Only scenario parties with sgroupindex > 0 (assigned groups). Ungrouped roster entries are intentionally ignored (GroupIcons covers broader marking separately).
BuildScenarioGroupMap = function()
    if m_scenarioGroupMapCacheValid and m_scenarioGroupMapCache ~= nil then
        return m_scenarioGroupMapCache
    end

    local groups
    if type(UnitFramesScenario.BuildGroupMap) ~= "function" then
        groups = {}
        for groupIndex = 1, c_MAX_GROUP_WINDOWS do
            groups[groupIndex] = {}
        end
    else
        groups = UnitFramesScenario.BuildGroupMap()
    end

    m_scenarioGroupMapCache = groups
    m_scenarioGroupMapCacheValid = true
    return groups
end

local function UpdateScenarioGroup(groupIndex, groups)
    local groupWindow = GroupWindowName(groupIndex)
    if not DoesWindowExist(groupWindow) then
        return
    end

    local groupSlots = groups[groupIndex] or {}
    local hasMembers = false

    local sortedProxies = nil
    if type(UnitFramesScenario.BuildSortedDisplayPlan) == "function" then
        local displayPlan = nil
        sortedProxies, displayPlan = UnitFramesScenario.BuildSortedDisplayPlan(groupSlots, {
            sortByRole = ShouldSortPartyMembersByRole(),
            resolvePlayerFn = ResolveScenarioPlayer,
            memberHasDisplayNameFn = MemberHasDisplayName,
            getCareerLineFn = ScenarioCareerLineFromScenarioPlayer,
            sortMembersFn = SortMembersForUnitFramesDisplay,
        })
        m_scenarioDisplayPlan[groupIndex] = displayPlan
    elseif ShouldSortPartyMembersByRole() then
        local collected = {}
        for rosterSlot = 1, c_GROUP_MEMBERS do
            local player = ResolveScenarioPlayer(groupSlots[rosterSlot])
            if MemberHasDisplayName(player) then
                table.insert(collected, {
                    rosterSlot = rosterSlot,
                    player = player,
                    careerLine = ScenarioCareerLineFromScenarioPlayer(player),
                    battleLevel = player.battleLevel,
                    battleRank = player.battleRank,
                })
            end
        end
        sortedProxies = SortMembersForUnitFramesDisplay(collected)
        m_scenarioDisplayPlan[groupIndex] = {}
        local n = table.getn(sortedProxies)
        for i = 1, n do
            local p = sortedProxies[i]
            m_scenarioDisplayPlan[groupIndex][i] = { player = p.player, rosterSlot = p.rosterSlot }
        end
        for i = n + 1, c_GROUP_MEMBERS do
            m_scenarioDisplayPlan[groupIndex][i] = nil
        end
    else
        m_scenarioDisplayPlan[groupIndex] = nil
    end

    for displaySlot = 1, c_GROUP_MEMBERS do
        local rosterSlot = displaySlot
        local player = ResolveScenarioPlayer(groupSlots[displaySlot])
        if sortedProxies ~= nil then
            local proxy = sortedProxies[displaySlot]
            if proxy ~= nil then
                player = proxy.player
                rosterSlot = proxy.rosterSlot
            else
                player = nil
            end
        end
        local memberWindow = MemberWindowName(groupIndex, displaySlot)

        local playerName = ToWString(player and player.name)
        if player ~= nil and playerName ~= nil and playerName ~= L"" then
            hasMembers = true
            SetMemberWindowShowing(groupIndex, displaySlot, true)
            SetScenarioMemberBars(memberWindow, player, groupIndex, rosterSlot)
            SetScenarioMemberTextAndState(memberWindow, player, groupIndex, rosterSlot)
            SetScenarioCareerIcon(memberWindow, player)
        else
            SetMemberWindowShowing(groupIndex, displaySlot, false)
        end
    end

    -- CustomUI UnitFrames replaces stock scenario floating groups; do not honor the stock
    -- ScenarioGroupWindow floating visibility toggle (it can be false by default, hiding everything).
    local showGroup = hasMembers
    if showGroup then
        SafeLayoutUserShow(groupWindow)
    else
        SafeLayoutUserHide(groupWindow)
    end

    -- Scenario floating groups do not use group-leader crown.
    WindowSetShowing(groupWindow .. "GroupLeaderIcon", false)
end

ShowScenarioDualModeWindows = function()
    local groups = BuildScenarioGroupMap()

    local members = 0
    for gi = 1, c_MAX_GROUP_WINDOWS do
        for mi = 1, c_GROUP_MEMBERS do
            if groups[gi] and groups[gi][mi] and groups[gi][mi].name ~= nil then
                members = members + 1
            end
        end
    end
    local sig = tostring(members)
    if sig ~= m_debugLastScenarioSig then
        m_debugLastScenarioSig = sig
        DebugLog("ShowScenarioDualModeWindows: rosterMembers=" .. tostring(members))
    end

    for groupIndex = 1, c_MAX_GROUP_WINDOWS do
        UpdateScenarioGroup(groupIndex, groups)
    end
end

--- Coalesce HideAll+Show* rebuilds: multiple roster/visibility events often fire in one frame.
local function RequestApplyModeVisibility()
    m_applyModeDirty = true
end

local function ApplyModeVisibility()
    m_applyModeDirty = false
    if not m_enabled or not m_windowsInitialized then
        if m_enabled and not m_windowsInitialized then
            DebugLog("ApplyModeVisibility: enabled but not initialized; skipping")
        end
        return
    end

    CustomUI.Perf.Begin("UF.ApplyMode")
    EnsureUnitFramesGroupsSettings()
    local currentMode = GetActiveUnitFramesDisplayMode()
    local previousPartyOnlyIndex = m_warbandPartyOnlyDataPartyIndex
    if currentMode ~= "warband_party1" then
        m_warbandPartyOnlyDataPartyIndex = nil
    end

    if currentMode ~= m_debugLastMode then
        m_debugLastMode = currentMode
        DebugLog("Mode=" .. tostring(currentMode)
            .. " isScenario=" .. tostring(IsScenarioModeActive())
            .. " isWarband=" .. tostring(IsWarbandModeActive())
        )
    end

    -- IMPORTANT: only hide stock frames when we're actively replacing them.
    -- If we hide stock while mode is "none" (eg scenario roster/flags not ready yet),
    -- the player can end up with *no* group frames at all.
    if currentMode == "none" then
        HideAllCustomWindows()
        m_mouseOverMemberWindow = nil
        m_lastHoverWindowName = nil
    else
        HideAllStockWindows()
        HideAllCustomWindows()

        if currentMode == "scenario" then
            ShowScenarioDualModeWindows()
        elseif currentMode == "warband" then
            ShowWarbandDualModeWindows()
        elseif currentMode == "warband_party1" then
            ShowWarbandParty1DualModeWindows()
            if m_warbandPartyOnlyDataPartyIndex == nil then
                m_warbandPartyOnlyDataPartyIndex = previousPartyOnlyIndex
            end
        elseif currentMode == "party" then
            ShowPartyDualModeWindows()
        end
    end

    RefreshTargetBorders()
    RefreshMouseOverBorders()
    CustomUI.Perf.End("UF.ApplyMode")
end

--- In-place row repaint (no HideAll/stock churn). Used for GRP_STATS tint and HP status paths.
local function RefreshVisibleUnitFramesRows()
    if not m_enabled or not m_windowsInitialized then
        return
    end

    local mode = GetActiveUnitFramesDisplayMode()
    local didWork = false
    if mode == "party" then
        CustomUI.Perf.Begin("UF.Status")
        ShowPartyDualModeWindows()
        didWork = true
    elseif mode == "warband" then
        CustomUI.Perf.Begin("UF.Status")
        ShowWarbandDualModeWindows()
        didWork = true
    elseif mode == "warband_party1" then
        CustomUI.Perf.Begin("UF.Status")
        ShowWarbandParty1DualModeWindows()
        didWork = true
    elseif mode == "scenario" then
        CustomUI.Perf.Begin("UF.Status")
        ShowScenarioDualModeWindows()
        didWork = true
    else
        return
    end
    RefreshTargetBorders()
    RefreshMouseOverBorders()
    if didWork then
        CustomUI.Perf.End("UF.Status")
    end
end

local function HideCustomShowStock()
    local windowSets = GetWindowSets()

    HideAllCustomWindows()
    if type(CustomUI.RestoreAllStockAfterReplace) == "function" then
        -- Restore only windows we hid; also clear tracking for any stock we never touched.
        CustomUI.RestoreAllStockAfterReplace(m_stockReplaceTracked)
        -- Any stock still user-hidden by the player stays hidden (not in tracked-as-we-hid).
        return
    end
    ForEachWindow(windowSets.stockWarband, SafeLayoutUserShow)
    ForEachWindow(windowSets.stockScenario, SafeLayoutUserShow)
end

local function ClearScenarioHitHpOverrides()
    m_scenarioHitHp = {}
end

--- Role sort maps displaySlot → rosterSlot; hits events use server roster slot (stock groupSlotNum).
local function FindScenarioDisplaySlotForRosterSlot(groupIndex, rosterSlot)
    local rs = tonumber(rosterSlot)
    local gi = tonumber(groupIndex)
    if gi == nil or rs == nil or rs < 1 or rs > c_GROUP_MEMBERS then
        return nil
    end
    if not ShouldSortPartyMembersByRole() then
        return rs
    end
    local plan = m_scenarioDisplayPlan[gi]
    if type(plan) == "table" then
        for displaySlot = 1, c_GROUP_MEMBERS do
            local entry = plan[displaySlot]
            if entry and tonumber(entry.rosterSlot) == rs then
                return displaySlot
            end
        end
        return nil
    end
    local groups = BuildScenarioGroupMap()
    for displaySlot = 1, c_GROUP_MEMBERS do
        local _, slot = TryGetScenarioDisplayRow(gi, displaySlot, groups)
        if slot == rs then
            return displaySlot
        end
    end
    return nil
end

--- Incremental HP refresh for one scenario roster row (mirrors stock ScenarioGroupWindow.OnUpdatePlayerHits).
local function RefreshScenarioMemberFromHits(groupIndex, rosterSlot)
    if not m_enabled or not m_windowsInitialized then
        return
    end
    if GetActiveUnitFramesDisplayMode() ~= "scenario" then
        return
    end

    local gi = tonumber(groupIndex)
    local rs = tonumber(rosterSlot)
    if gi == nil or rs == nil then
        return
    end

    local displaySlot = FindScenarioDisplaySlotForRosterSlot(gi, rs)
    if displaySlot == nil then
        return
    end

    local groups = BuildScenarioGroupMap()
    local raw = groups[gi] and groups[gi][rs]
    local player = ResolveScenarioPlayer(raw)
    if not MemberHasDisplayName(player) then
        return
    end

    local groupWindow = GroupWindowName(gi)
    if not DoesWindowExist(groupWindow) or not WindowGetShowing(groupWindow) then
        return
    end

    local memberWindow = MemberWindowName(gi, displaySlot)
    if not DoesWindowExist(memberWindow) or not WindowGetShowing(memberWindow) then
        return
    end

    SetScenarioMemberBars(memberWindow, player, gi, rs)
    SetScenarioMemberTextAndState(memberWindow, player, gi, rs)
end

--- RoR fires this with (groupIndex, groupSlotNum, hits); Enemy maps it to roster HP updates.
function UnitFrames.OnScenarioPlayerHitsUpdated(groupIndex, groupSlotNum, hits)
    local gi = tonumber(groupIndex)
    local mi = tonumber(groupSlotNum)
    if gi == nil or mi == nil then
        return
    end
    CustomUI.Perf.Begin("UF.Hits")
    m_scenarioHitHp[gi] = m_scenarioHitHp[gi] or {}
    m_scenarioHitHp[gi][mi] = tonumber(hits)
    if m_enabled and m_windowsInitialized and GetActiveUnitFramesDisplayMode() == "scenario" then
        RefreshScenarioMemberFromHits(gi, mi)
    else
        RefreshTargetBorders()
    end
    CustomUI.Perf.End("UF.Hits")
end

function UnitFrames.OnScenarioLifecycleRefresh()
    ClearScenarioHitHpOverrides()
    InvalidateScenarioGroupMapCache()
    KickScenarioDistanceScan()
    RequestApplyModeVisibility()
end

function UnitFrames.OnVisibilityStateChanged()
    if type(UnitFramesArchetypes.SyncCacheFromScoreboard) == "function" then
        UnitFramesArchetypes.SyncCacheFromScoreboard()
    end
    InvalidateScenarioGroupMapCache()
    RequestApplyModeVisibility()
end

--- GROUP_STATUS_UPDATED is the party HP/AP heartbeat — refresh bars in place, never a full mode rebuild.
function UnitFrames.OnGroupStatusUpdated(memberIndex)
    if not m_enabled or not m_windowsInitialized then
        return
    end

    local mode = GetActiveUnitFramesDisplayMode()
    if mode == "party" then
        CustomUI.Perf.Begin("UF.Status")
        -- Rebuild party rows only (no HideAllCustomWindows / stock churn).
        ShowPartyDualModeWindows()
    elseif mode == "warband" then
        CustomUI.Perf.Begin("UF.Status")
        ShowWarbandDualModeWindows()
    elseif mode == "warband_party1" then
        CustomUI.Perf.Begin("UF.Status")
        ShowWarbandParty1DualModeWindows()
    else
        -- Scenario HP uses SCENARIO_PLAYER_HITS_UPDATED; ignore party status spam here.
        return
    end
    RefreshTargetBorders()
    RefreshMouseOverBorders()
    CustomUI.Perf.End("UF.Status")
end

--- Scenario roster or assigned-slot changes: drop cached hits so GetScenarioPlayerGroups().health wins until fresh hits arrive.
function UnitFrames.OnScenarioRosterOrSlotsUpdated()
    ClearScenarioHitHpOverrides()
    InvalidateScenarioGroupMapCache()
    KickScenarioDistanceScan()
    RequestApplyModeVisibility()
end

function UnitFrames.OnWarbandMemberUpdated()
    if not m_enabled or not m_windowsInitialized then
        return
    end

    local mode = GetActiveUnitFramesDisplayMode()
    local didWork = false
    if mode == "warband" then
        CustomUI.Perf.Begin("UF.Status")
        ShowWarbandDualModeWindows()
        didWork = true
    elseif mode == "warband_party1" then
        CustomUI.Perf.Begin("UF.Status")
        ShowWarbandParty1DualModeWindows()
        didWork = true
    elseif mode == "party" then
        CustomUI.Perf.Begin("UF.Status")
        ShowPartyDualModeWindows()
        didWork = true
    end
    RefreshTargetBorders()
    RefreshMouseOverBorders()
    if didWork then
        CustomUI.Perf.End("UF.Status")
    end
end

function UnitFrames.OnGroupsSettingsChanged()
    if not m_enabled or not m_windowsInitialized then
        return
    end
    RequestApplyModeVisibility()
end

--- Settings snapshot for CustomUISettingsWindow / tooling (same table as CustomUI.Settings.UnitFrames once ensured).
function UnitFrames.GetSettings()
    return EnsureUnitFramesGroupsSettings()
end

--- Scenario self row: keep HP/AP in sync with PlayerStatusWindow (event-driven, not only visibility poll).
function UnitFrames.OnPlayerSelfResourcesUpdated()
    if not m_enabled or not m_windowsInitialized then
        return
    end
    if GameData == nil or GameData.Player == nil or GameData.Player.name == nil then
        return
    end

    local mode = GetActiveUnitFramesDisplayMode()
    if mode == "scenario" then
        local groups = BuildScenarioGroupMap()
        for gi = 1, c_MAX_GROUP_WINDOWS do
            for displaySlot = 1, c_GROUP_MEMBERS do
                local player, rosterSlot = TryGetScenarioDisplayRow(gi, displaySlot, groups)
                if player ~= nil and NamesMatch(player.name, GameData.Player.name) then
                    local memberWindow = MemberWindowName(gi, displaySlot)
                    if DoesWindowExist(memberWindow) then
                        SetScenarioMemberBars(memberWindow, player, gi, rosterSlot)
                        SetScenarioMemberTextAndState(memberWindow, player, gi, rosterSlot)
                    end
                end
            end
        end
        return
    end

    if mode == "party" or mode == "warband" or mode == "warband_party1" then
        local maxGroups = (mode == "warband") and c_WARBAND_GROUPS or 1
        for gi = 1, maxGroups do
            for memberIndex = 1, c_GROUP_MEMBERS do
                local member = ResolveDisplayedMember(gi, memberIndex)
                if member ~= nil and NamesMatch(member.name, GameData.Player.name) then
                    local memberWindow = MemberWindowName(gi, memberIndex)
                    if DoesWindowExist(memberWindow) then
                        SetMemberBars(memberWindow, member)
                        SetMemberTextAndState(memberWindow, member)
                    end
                end
            end
        end
    end
end

function UnitFrames.OnPlayerCareerRankUpdated()
    if not m_enabled then
        return
    end
    RefreshCareerRankLabelsOnVisibleMemberRows()
end

function UnitFrames.OnMouseOverCareerIcon()
    local windowName = NarrowWindowName(SystemData.ActiveWindow and SystemData.ActiveWindow.name)
    local groupIndex, memberIndex = string.match(windowName or "", "^CustomUIUnitFramesGroup(%d+)WindowMember(%d+)CareerIcon$")
    groupIndex = tonumber(groupIndex)
    memberIndex = tonumber(memberIndex)
    if groupIndex == nil or memberIndex == nil then
        return
    end

    local member = ResolveDisplayedMember(groupIndex, memberIndex)
    if member == nil then
        return
    end

    if (member.careerName == nil or member.careerName == L"") and member.careerLine ~= nil then
        member.careerName = GetCareerLine(member.careerLine, nil) or L""
    end

    local levelString = L""
    if type(PartyUtils) == "table" and type(PartyUtils.GetLevelText) == "function" then
        local ok, txt = CustomUI.TryCallQuiet(
            "UnitFrames.ShowMemberTooltip.GetLevelText",
            PartyUtils.GetLevelText,
            tonumber(member.level) or 0,
            tonumber(member.battleLevel) or 0
        )
        if ok and txt ~= nil then
            levelString = txt
        end
    end

    Tooltips.CreateTextOnlyTooltip(windowName)
    Tooltips.SetTooltipText(1, 1, ToWString(member.name) or L"")
    Tooltips.SetTooltipColorDef(1, 1, Tooltips.COLOR_HEADING)
    Tooltips.SetTooltipText(2, 1, GetStringFormat(StringTables.Default.LABEL_RANK_X, { levelString }))
    Tooltips.SetTooltipText(3, 1, GetStringFormatFromTable("HUDStrings", StringTables.HUD.LABEL_HUD_PLAYER_WINDOW_TOOLTIP_CAREER_NAME, { member.careerName }))

    local tooltipLine = 4
    if tonumber(member.zoneNum) ~= nil and tonumber(member.zoneNum) > 0 then
        Tooltips.SetTooltipText(tooltipLine, 1, GetZoneName(member.zoneNum))
        tooltipLine = tooltipLine + 1
    end

    if member.isRVRFlagged then
        Tooltips.SetTooltipText(tooltipLine, 1, GetStringFromTable("HUDStrings", StringTables.HUD.LABEL_PLAYER_IS_RVR_FLAGGED))
    end

    Tooltips.Finalize()
    Tooltips.AnchorTooltip(Tooltips.ANCHOR_WINDOW_VARIABLE)
end

function UnitFrames.OnMemberRightClick()
    local groupIndex, memberIndex = GetGroupMemberIndicesFromWindowName(SystemData.ActiveWindow.name)
    if groupIndex == nil or memberIndex == nil then
        return
    end

    local member = ResolveDisplayedMember(groupIndex, memberIndex)
    local memberName = ToWString(member and member.name)
    if member == nil or memberName == nil or memberName == L"" then
        return
    end

    if type(BattlegroupHUD) == "table" and type(BattlegroupHUD.ShowMenu) == "function" then
        BattlegroupHUD.contextMenuOpenedFrom = MemberWindowName(groupIndex, memberIndex)
        BattlegroupHUD.ShowMenu(memberName, member.online ~= true)
    end
end

function UnitFrames.OnMemberLeftClick()
    -- Targeting is handled by WindowSetGameActionData(...SET_TARGET...) on each member row.
    if GetDesiredInteractAction() == SystemData.InteractActions.TELEPORT then
        UseItemTargeting.SendTeleport()
    end
end

function UnitFrames.InitializeWindow()
    -- CustomUIUnitFramesRoot OnInitialize can fire while EnsureRootWindowInstances is still
    -- creating Group1–6. Do not latch m_windowsInitialized true until those windows exist,
    -- and always (re)attempt LayoutEditor registration once they do — otherwise the early
    -- call permanently skips RegisterWindow and the groups never appear in the Window Browser.
    local windowsExist = DoesWindowExist(c_ROOT_WINDOW_NAME) and DoesWindowExist(GroupWindowName(1))
    local layoutRegistered = false
    if windowsExist then
        layoutRegistered = RegisterCustomWindowsForLayout() == true
        m_windowsInitialized = true
    else
        m_windowsInitialized = false
    end

    local sig = tostring(m_windowsInitialized)
        .. "|root=" .. tostring(DoesWindowExist(c_ROOT_WINDOW_NAME))
        .. "|g1=" .. tostring(DoesWindowExist(GroupWindowName(1)))
        .. "|layoutReg=" .. tostring(layoutRegistered)
        .. "|layoutReady=" .. tostring(IsLayoutEditorReady())
    if sig ~= m_debugLastInitSig then
        m_debugLastInitSig = sig
        DebugLog("InitializeWindow: " .. sig)
    end

end

function UnitFrames.ShutdownWindow()
end

local function RefreshUnitFramesArchetypeColors()
    -- Re-render visible rows when GRP_STATS / alt-spec data arrives or updates.
    -- Tint/role data only — avoid HideAll + stock churn of ApplyModeVisibility.
    if not m_windowsInitialized or not m_enabled then
        return
    end
    if type(UnitFramesArchetypes.SyncCacheFromScoreboard) == "function" then
        UnitFramesArchetypes.SyncCacheFromScoreboard()
    end
    RefreshVisibleUnitFramesRows()
end

local function OnGrpStatsPacket(text)
    if type(UnitFramesArchetypes.IngestGrpStatsPacket) == "function" then
        UnitFramesArchetypes.IngestGrpStatsPacket(text)
    end
    -- Sync + repaint live in RefreshUnitFramesArchetypeColors (avoid double Sync).
    RefreshUnitFramesArchetypeColors()
end

local function EnsureArchtypePacketListener()
    if m_grpStatsPacketCallback ~= nil then
        return
    end

    -- Already wrapped (including orphaned pass-through after a later addon wrapped).
    if m_stockRoRGroupScoreboardPacket ~= nil and g_rorGroupScoreboardPacketWrapper ~= nil then
        m_archetypeHookActive = true
        if type(UnitFramesArchetypes.SyncCacheFromScoreboard) == "function" then
            UnitFramesArchetypes.SyncCacheFromScoreboard()
        end
        return
    end

    -- Stock RoRGroupScoreboard already registers GRP_STATS. Prefer wrapping its
    -- Packet so exclusive ror_PacketHandling.Register builds do not ERROR with
    -- "GRP_STATS is already registered by another addon".
    if type(RoRGroupScoreboard) == "table" and type(RoRGroupScoreboard.Packet) == "function" then
        m_stockRoRGroupScoreboardPacket = RoRGroupScoreboard.Packet
        g_rorGroupScoreboardPacketWrapper = function(text)
            local nextFn = m_stockRoRGroupScoreboardPacket
            if type(nextFn) == "function" then
                nextFn(text)
            end
            if m_archetypeHookActive then
                OnGrpStatsPacket(text)
            end
        end
        m_archetypeHookActive = true
        RoRGroupScoreboard.Packet = g_rorGroupScoreboardPacketWrapper
        if type(UnitFramesArchetypes.SyncCacheFromScoreboard) == "function" then
            UnitFramesArchetypes.SyncCacheFromScoreboard()
        end
        return
    end

    if type(ror_PacketHandling) ~= "table" or type(ror_PacketHandling.Register) ~= "function" then
        return
    end

    -- Skip Register when the phrase is already owned (exclusive Register).
    local existing = ror_PacketHandling.RP and ror_PacketHandling.RP["GRP_STATS"]
    if type(existing) == "table" and next(existing) ~= nil then
        return
    end

    m_grpStatsPacketCallback = OnGrpStatsPacket
    ror_PacketHandling.Register("GRP_STATS", m_grpStatsPacketCallback)
    if type(UnitFramesArchetypes.SyncCacheFromScoreboard) == "function" then
        UnitFramesArchetypes.SyncCacheFromScoreboard()
    end
end

local function RemoveArchtypePacketListener()
    m_archetypeHookActive = false

    if m_grpStatsPacketCallback ~= nil
       and type(ror_PacketHandling) == "table"
       and type(ror_PacketHandling.Unregister) == "function" then
        ror_PacketHandling.Unregister("GRP_STATS", m_grpStatsPacketCallback)
        m_grpStatsPacketCallback = nil
    end

    if m_stockRoRGroupScoreboardPacket == nil then
        return
    end

    -- Only restore if our wrapper is still installed (FollowLeader pattern).
    -- If a later addon wrapped on top, leave ours as a pass-through and keep the
    -- captured original so the orphaned closure does not nil-call or recurse.
    if type(RoRGroupScoreboard) == "table"
        and RoRGroupScoreboard.Packet == g_rorGroupScoreboardPacketWrapper
    then
        RoRGroupScoreboard.Packet = m_stockRoRGroupScoreboardPacket
        m_stockRoRGroupScoreboardPacket = nil
        g_rorGroupScoreboardPacketWrapper = nil
    end
end

local function EnsureBgHudOpacityHooks()
    -- Already wrapped (including orphaned pass-through after a later addon wrapped).
    if m_stockOnOpacitySlide ~= nil and g_onOpacitySlideWrapper ~= nil then
        m_bgHudHookActive = true
        return
    end

    if type(BattlegroupHUD) ~= "table"
        or type(BattlegroupHUD.OnOpacitySlide) ~= "function"
    then
        return
    end

    -- Only OnOpacitySlide carries CustomUI behavior. Do not wrap
    -- OnMenuClickSetBackgroundOpacity (it was a pure pass-through and made
    -- Enable/Disable half-install possible when paired with a combined early-return).
    m_stockOnOpacitySlide = BattlegroupHUD.OnOpacitySlide
    g_onOpacitySlideWrapper = function(slidePos)
        if m_bgHudHookActive then
            local contextWindow = BattlegroupHUD.contextMenuOpenedFrom
            if IsUnitFramesMemberWindowName(contextWindow) then
                local resolvedAlpha = ClampAlpha(slidePos)
                UnitFrames.WindowSettings.backgroundAlpha = resolvedAlpha
                SetUnitFramesBackgroundAlpha(resolvedAlpha)
                return
            end
        end
        local nextFn = m_stockOnOpacitySlide
        if type(nextFn) == "function" then
            nextFn(slidePos)
        end
    end
    BattlegroupHUD.OnOpacitySlide = g_onOpacitySlideWrapper
    m_bgHudHookActive = true
end

local function TearDownBgHudOpacityHooks()
    m_bgHudHookActive = false

    if m_stockOnOpacitySlide == nil then
        return
    end

    -- Only restore if our wrapper is still installed. If a later addon wrapped
    -- on top, leave ours as a pass-through and keep the captured original.
    if type(BattlegroupHUD) == "table"
        and BattlegroupHUD.OnOpacitySlide == g_onOpacitySlideWrapper
    then
        BattlegroupHUD.OnOpacitySlide = m_stockOnOpacitySlide
        m_stockOnOpacitySlide = nil
        g_onOpacitySlideWrapper = nil
    end
end

function UnitFrames.Update(elapsedTime)
    if not m_enabled then
        return
    end

    ApplyDeferredFriendlyTarget()

    -- Fresh roster map for this tick; hit events after Update may reuse it until the next tick/roster change.
    InvalidateScenarioGroupMapCache()

    if not m_windowsInitialized then
        UnitFrames.InitializeWindow()
    end

    if m_applyModeDirty then
        ApplyModeVisibility()
    end

    if GetActiveUnitFramesDisplayMode() == "scenario" then
        if not m_wasScenarioDistanceMode then
            KickScenarioDistanceScan()
            m_wasScenarioDistanceMode = true
        end
        local sweepActive = type(UnitFramesScenario.IsDistanceSweepActive) == "function"
            and UnitFramesScenario.IsDistanceSweepActive() == true
        if sweepActive then
            -- Drain Pass B budget every frame until this wrap finishes (or all pips found).
            m_scenarioDistancePollElapsed = 0
            ScanScenarioDistancesFromMapPoints()
        else
            m_scenarioDistancePollElapsed = m_scenarioDistancePollElapsed + (elapsedTime or 0)
            if m_scenarioDistancePollElapsed >= c_SCENARIO_DISTANCE_POLL_INTERVAL then
                m_scenarioDistancePollElapsed = 0
                ScanScenarioDistancesFromMapPoints()
            end
        end
    else
        m_scenarioDistancePollElapsed = 0
        if m_wasScenarioDistanceMode then
            m_wasScenarioDistanceMode = false
            m_scenarioDistanceByKey = {}
            if type(UnitFramesScenario.ResetDistanceScan) == "function" then
                UnitFramesScenario.ResetDistanceScan()
            end
        end
    end

    -- Hover hits children (bars/icons); member-root OnMouseOver rarely fires. Use global hover + parent walk.
    -- Idle skip: no group visible and no active hover border — avoids MouseOverWindow reads + parent walks every frame.
    if m_mouseOverMemberWindow ~= nil or AnyCustomGroupWindowShowing() then
        CustomUI.Perf.Begin("UF.Hover")
        SyncMouseOverBorderFromGlobalHover()
        CustomUI.Perf.End("UF.Hover")
    end

    EnsureArchtypePacketListener()
end

function UnitFrames.Initialize()
    UnitFrames.InitializeWindow()

    if not m_eventsRegistered and DoesWindowExist(c_ROOT_WINDOW_NAME) then
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.GROUP_UPDATED, "CustomUI.UnitFrames.OnVisibilityStateChanged")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.GROUP_STATUS_UPDATED, "CustomUI.UnitFrames.OnGroupStatusUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.GROUP_PLAYER_ADDED, "CustomUI.UnitFrames.OnVisibilityStateChanged")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.BATTLEGROUP_UPDATED, "CustomUI.UnitFrames.OnVisibilityStateChanged")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.BATTLEGROUP_MEMBER_UPDATED, "CustomUI.UnitFrames.OnWarbandMemberUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_PLAYERS_LIST_GROUPS_UPDATED, "CustomUI.UnitFrames.OnScenarioRosterOrSlotsUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_PLAYERS_LIST_RESERVATIONS_UPDATED, "CustomUI.UnitFrames.OnScenarioRosterOrSlotsUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_PLAYER_HITS_UPDATED, "CustomUI.UnitFrames.OnScenarioPlayerHitsUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_GROUP_JOIN, "CustomUI.UnitFrames.OnScenarioRosterOrSlotsUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_GROUP_LEAVE, "CustomUI.UnitFrames.OnScenarioRosterOrSlotsUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_GROUP_UPDATED, "CustomUI.UnitFrames.OnVisibilityStateChanged")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_PLAYERS_LIST_UPDATED, "CustomUI.UnitFrames.OnVisibilityStateChanged")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.LOADING_END, "CustomUI.UnitFrames.OnVisibilityStateChanged")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_ZONE_CHANGED, "CustomUI.UnitFrames.OnVisibilityStateChanged")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.ENTER_WORLD, "CustomUI.UnitFrames.OnVisibilityStateChanged")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_BEGIN, "CustomUI.UnitFrames.OnScenarioLifecycleRefresh")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.CITY_SCENARIO_BEGIN, "CustomUI.UnitFrames.OnScenarioLifecycleRefresh")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_END, "CustomUI.UnitFrames.OnScenarioLifecycleRefresh")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.CITY_SCENARIO_END, "CustomUI.UnitFrames.OnScenarioLifecycleRefresh")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_TARGET_UPDATED, "CustomUI.UnitFrames.OnTargetUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_CUR_HIT_POINTS_UPDATED, "CustomUI.UnitFrames.OnPlayerSelfResourcesUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_MAX_HIT_POINTS_UPDATED, "CustomUI.UnitFrames.OnPlayerSelfResourcesUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_CUR_ACTION_POINTS_UPDATED, "CustomUI.UnitFrames.OnPlayerSelfResourcesUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_MAX_ACTION_POINTS_UPDATED, "CustomUI.UnitFrames.OnPlayerSelfResourcesUpdated")
        WindowRegisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_CAREER_RANK_UPDATED, "CustomUI.UnitFrames.OnPlayerCareerRankUpdated")
        m_eventsRegistered = true
    end
end

function UnitFrames.Enable()
    m_enabled = true

    EnsureBgHudOpacityHooks()
    EnsureArchtypePacketListener()

    -- Root hosts OnUpdate; CreateWindow(..., false) leaves it hidden — hidden windows may not tick.
    SetUnitFramesTickWindowShowing(true)
    UnitFrames.InitializeWindow()

    if not m_windowsInitialized then
        return true
    end

    ApplyModeVisibility()
    m_pendingFriendlyTargetRefresh = true
    ApplyDeferredFriendlyTarget()
    RefreshMouseOverBorders()

    local alpha = UnitFrames.WindowSettings.backgroundAlpha
    if alpha == nil then
        alpha = c_DEFAULT_BACKGROUND_ALPHA
    else
        alpha = ClampAlpha(alpha)
    end

    if alpha ~= nil then
        SetUnitFramesBackgroundAlpha(alpha)
    end

    return true
end

function UnitFrames.Disable()
    ClearScenarioHitHpOverrides()
    m_enabled = false
    m_applyModeDirty = false
    m_wasScenarioDistanceMode = false
    m_scenarioDistanceByKey = {}
    if type(UnitFramesScenario.ResetDistanceScan) == "function" then
        UnitFramesScenario.ResetDistanceScan()
    end
    m_mouseOverMemberWindow = nil
    m_lastHoverWindowName   = nil
    RefreshMouseOverBorders()
    SetUnitFramesTickWindowShowing(false)
    HideCustomShowStock()

    TearDownBgHudOpacityHooks()
    RemoveArchtypePacketListener()

    return true
end

function UnitFrames.Shutdown()
    if m_eventsRegistered and DoesWindowExist(c_ROOT_WINDOW_NAME) then
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.GROUP_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.GROUP_STATUS_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.GROUP_PLAYER_ADDED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.BATTLEGROUP_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.BATTLEGROUP_MEMBER_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_PLAYERS_LIST_GROUPS_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_PLAYERS_LIST_RESERVATIONS_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_PLAYER_HITS_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_GROUP_JOIN)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_GROUP_LEAVE)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_GROUP_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_PLAYERS_LIST_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.LOADING_END)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_ZONE_CHANGED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.ENTER_WORLD)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_BEGIN)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.CITY_SCENARIO_BEGIN)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.SCENARIO_END)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.CITY_SCENARIO_END)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_TARGET_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_CUR_HIT_POINTS_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_MAX_HIT_POINTS_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_CUR_ACTION_POINTS_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_MAX_ACTION_POINTS_UPDATED)
        WindowUnregisterEventHandler(c_ROOT_WINDOW_NAME, SystemData.Events.PLAYER_CAREER_RANK_UPDATED)
    end
    m_eventsRegistered = false

    TearDownBgHudOpacityHooks()
    RemoveArchtypePacketListener()
end

local function ResetUnitFramesWindowDefaults()
    if type(CustomUI.ResetWindowToDefault) == "function" then
        CustomUI.ResetWindowToDefault(c_ROOT_WINDOW_NAME)
        for groupIndex = 1, c_MAX_GROUP_WINDOWS do
            CustomUI.ResetWindowToDefault(GroupWindowName(groupIndex))
        end
        return
    end

    if DoesWindowExist(c_ROOT_WINDOW_NAME) then
        WindowRestoreDefaultSettings(c_ROOT_WINDOW_NAME)
    end

    for groupIndex = 1, c_MAX_GROUP_WINDOWS do
        local groupWindow = GroupWindowName(groupIndex)
        if DoesWindowExist(groupWindow) then
            WindowRestoreDefaultSettings(groupWindow)
        end
    end
end

local UnitFramesComponent = {
    Name = "UnitFrames",
    WindowName = c_ROOT_WINDOW_NAME,
    DefaultEnabled = false,
}

function UnitFramesComponent:Initialize()
    UnitFrames.Initialize()
end

function UnitFramesComponent:Enable()
    return UnitFrames.Enable()
end

function UnitFramesComponent:Disable()
    return UnitFrames.Disable()
end

function UnitFramesComponent:ResetToDefaults()
    UnitFrames.WindowSettings.backgroundAlpha = nil

    ResetUnitFramesWindowDefaults()
    SetStockWarbandBackgroundAlpha(c_DEFAULT_BACKGROUND_ALPHA)

    if m_enabled and m_windowsInitialized then
        m_applyModeDirty = false
        ApplyModeVisibility()
        SetUnitFramesBackgroundAlpha(c_DEFAULT_BACKGROUND_ALPHA)
    end

    return true
end

function UnitFramesComponent:Shutdown()
    UnitFrames.Shutdown()
end
CustomUI.RegisterComponent("UnitFrames", UnitFramesComponent)
