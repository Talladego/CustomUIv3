----------------------------------------------------------------
-- CustomUI.TargetRenownLookup
-- Async renown rank for other players via optional LibQuery
-- (GraphQL character.identity.renownRank through libquery_worker).
-- No-ops when LibQuery / worker is unavailable.
-- Session-only cache; does not persist across reloads.
----------------------------------------------------------------

if not CustomUI then
    CustomUI = {}
end

CustomUI.TargetRenownLookup = CustomUI.TargetRenownLookup or {}

local Lookup = CustomUI.TargetRenownLookup

-- In-flight: queryName lower -> { { callback, meta }, ... }
local inflight = {}
-- Negative cache: queryName lower -> expireAt (seconds). Avoids refetch spam when
-- LibQuery returns nil for an unknown/error name (#40 M2).
local missUntil = {}
local MISS_TTL_SECONDS = 60

local function NowSeconds()
    if type(LibQuery) == "table" and type(LibQuery.NowSeconds) == "function" then
        return tonumber(LibQuery.NowSeconds()) or 0
    end
    if type(GetGameTime) == "function" then
        return tonumber(GetGameTime()) or 0
    end
    return 0
end

local function StripWarGrammar(name)
    if name == nil then
        return nil
    end
    if type(name) == "wstring" and type(WStringsRemoveGrammar) == "function" then
        return WStringsRemoveGrammar(name)
    end
    return name
end

--- Exact-cased name for LibQuery `name: { eq }` (strip grammar / caret suffix).
function Lookup.FormatQueryName(name)
    if name == nil then
        return nil
    end

    name = StripWarGrammar(name)

    local s = name
    if type(s) == "wstring" and type(WStringToString) == "function" then
        s = WStringToString(s)
    end
    if type(s) ~= "string" then
        s = tostring(s)
    end
    if s == nil or s == "" then
        return nil
    end

    if #s >= 2 and string.sub(s, -2) == " ^" then
        s = string.sub(s, 1, -3)
    end

    local caret = string.find(s, "^", 1, true)
    if caret then
        s = string.sub(s, 1, caret - 1)
    end

    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then
        return nil
    end

    return s
end

function Lookup.IsAvailable()
    return type(LibQuery) == "table"
        and type(LibQuery.GetCharacterRenownRank) == "function"
end

function Lookup.IsPlayerUnit(unitId)
    if unitId == nil or type(TargetInfo) ~= "table" then
        return false
    end
    if type(TargetInfo.UnitIsNPC) == "function" and TargetInfo:UnitIsNPC(unitId) then
        return false
    end
    if type(TargetInfo.UnitCareer) == "function" then
        local career = tonumber(TargetInfo:UnitCareer(unitId)) or 0
        if career ~= 0 then
            return true
        end
    end
    if type(TargetInfo.UnitType) == "function"
        and SystemData
        and SystemData.TargetObjectType
    then
        local t = TargetInfo:UnitType(unitId)
        local T = SystemData.TargetObjectType
        return t == T.ALLY_PLAYER or t == T.ENEMY_PLAYER or t == T.SELF
    end
    return false
end

function Lookup.GetCachedRank(queryName)
    if not Lookup.IsAvailable() or queryName == nil or queryName == "" then
        return nil
    end
    if type(LibQuery.GetCharacterRenownRankCached) == "function" then
        local rank = LibQuery.GetCharacterRenownRankCached(queryName)
        if rank ~= nil then
            return tonumber(rank)
        end
    end
    return nil
end

function Lookup.IsRecentMiss(queryName)
    if queryName == nil or queryName == "" then
        return false
    end
    local key = string.lower(queryName)
    local untilSec = missUntil[key]
    if untilSec == nil then
        return false
    end
    local now = NowSeconds()
    if now <= untilSec then
        return true
    end
    missUntil[key] = nil
    return false
end

local function RememberMiss(queryName)
    if queryName == nil or queryName == "" then
        return
    end
    missUntil[string.lower(queryName)] = NowSeconds() + MISS_TTL_SECONDS
end

local function ClearMiss(queryName)
    if queryName == nil or queryName == "" then
        return
    end
    missUntil[string.lower(queryName)] = nil
end

--- Request renown for a player target.
--- callback(rankOrNil, meta) where meta = { entityId, queryName, unitId }
--- Callers must ignore stale replies (entityId / queryName mismatch).
--- On a positive cache hit, returns true without invoking callback — callers
--- should paint GetCachedRank first and skip Request when cached ~= nil.
function Lookup.Request(unitId, entityId, rawName, callback)
    if type(callback) ~= "function" then
        return false
    end

    local queryName = Lookup.FormatQueryName(rawName)
    local meta = { entityId = entityId, queryName = queryName, unitId = unitId }

    if not Lookup.IsAvailable() or queryName == nil or queryName == "" then
        callback(nil, meta)
        return false
    end

    local cached = Lookup.GetCachedRank(queryName)
    if cached ~= nil then
        ClearMiss(queryName)
        -- No callback: callers already painted GetCachedRank (#40 Low).
        return true
    end

    if Lookup.IsRecentMiss(queryName) then
        callback(nil, meta)
        return false
    end

    local key = string.lower(queryName)
    local waiters = inflight[key]
    if waiters then
        waiters[#waiters + 1] = { callback = callback, meta = meta }
        return true
    end

    inflight[key] = { { callback = callback, meta = meta } }
    LibQuery.GetCharacterRenownRank(queryName, function(rank)
        local list = inflight[key]
        inflight[key] = nil
        local n = tonumber(rank)
        if n ~= nil then
            ClearMiss(queryName)
        else
            RememberMiss(queryName)
        end
        if type(list) ~= "table" then
            return
        end
        for i = 1, #list do
            local entry = list[i]
            if entry and type(entry.callback) == "function" then
                entry.callback(n, entry.meta)
            end
        end
    end, { consumer = "CustomUI" })
    return true
end

----------------------------------------------------------------
-- Stock mouseover tooltip (ea_mouseovertargetwindow)
-- LibQuery renown on hover — same cache as hard-target badges /
-- TargetHUD. Level circle shows battleLevel/renown when known.
----------------------------------------------------------------

local m_mouseOverHooked = false
local m_origShowAndUpdateForNonStatic = nil

local function FormatMouseOverLevelText(battleLevel, renownRank)
    local text = L"" .. (tonumber(battleLevel) or 0)
    if renownRank ~= nil then
        text = text .. L"/" .. towstring(renownRank)
    end
    return text
end

local function PaintMouseOverLevel(frame, battleLevel, renownRank)
    if frame == nil then
        return
    end
    local levelTextName = frame:GetName() .. "LevelText"
    if not DoesWindowExist(levelTextName) then
        return
    end
    LabelSetText(levelTextName, FormatMouseOverLevelText(battleLevel, renownRank))
end

local function SyncMouseOverRenown(frame, unitId)
    if frame == nil or unitId == nil then
        return
    end

    local battleLevel = 0
    if type(TargetInfo.UnitBattleLevel) == "function" then
        battleLevel = tonumber(TargetInfo:UnitBattleLevel(unitId)) or 0
    elseif type(TargetInfo.UnitLevel) == "function" then
        battleLevel = tonumber(TargetInfo:UnitLevel(unitId)) or 0
    end
    frame.m_RenownBattleLevel = battleLevel

    if frame.m_IsAStaticObject or not Lookup.IsPlayerUnit(unitId) then
        frame.m_RenownEntityId = 0
        frame.m_RenownQueryName = nil
        frame.m_RenownShownRank = nil
        return
    end

    local entityId = 0
    if type(TargetInfo.UnitEntityId) == "function" then
        entityId = tonumber(TargetInfo:UnitEntityId(unitId)) or 0
    end

    local unitType = type(TargetInfo.UnitType) == "function" and TargetInfo:UnitType(unitId) or nil
    local isSelf = SystemData
        and SystemData.TargetObjectType
        and unitType == SystemData.TargetObjectType.SELF
    if isSelf then
        local renown = GameData and GameData.Player and GameData.Player.Renown
        local rank = renown and tonumber(renown.curRank) or nil
        frame.m_RenownEntityId = entityId
        frame.m_RenownQueryName = nil
        frame.m_RenownShownRank = rank
        PaintMouseOverLevel(frame, battleLevel, rank)
        return
    end

    local rawName = nil
    if type(TargetInfo.UnitName) == "function" then
        rawName = TargetInfo:UnitName(unitId)
    end
    local queryName = Lookup.FormatQueryName(rawName)

    local sameLookup = frame.m_RenownEntityId == entityId and frame.m_RenownQueryName == queryName
    frame.m_RenownEntityId = entityId
    frame.m_RenownQueryName = queryName

    if queryName == nil or entityId == 0 then
        frame.m_RenownShownRank = nil
        return
    end

    local cached = Lookup.GetCachedRank(queryName)
    if cached ~= nil then
        frame.m_RenownShownRank = cached
        PaintMouseOverLevel(frame, battleLevel, cached)
        return
    end

    if Lookup.IsRecentMiss(queryName) then
        if not (sameLookup and frame.m_RenownShownRank ~= nil) then
            frame.m_RenownShownRank = nil
        else
            PaintMouseOverLevel(frame, battleLevel, frame.m_RenownShownRank)
        end
        return
    end

    if sameLookup and frame.m_RenownShownRank ~= nil then
        PaintMouseOverLevel(frame, battleLevel, frame.m_RenownShownRank)
    else
        frame.m_RenownShownRank = nil
    end

    Lookup.Request(unitId, entityId, rawName, function(rank, meta)
        if frame == nil or meta == nil then
            return
        end
        if frame.m_RenownEntityId ~= meta.entityId or frame.m_RenownQueryName ~= meta.queryName then
            return
        end
        frame.m_RenownShownRank = rank
        -- Still paint if the tooltip is up; harmless if fade-out already started.
        if DoesWindowExist(frame:GetName()) and WindowGetShowing(frame:GetName()) then
            PaintMouseOverLevel(frame, frame.m_RenownBattleLevel or battleLevel, rank)
        end
    end)
end

local function HookedShowAndUpdateForNonStatic(self, unitId, unitName)
    if m_origShowAndUpdateForNonStatic then
        m_origShowAndUpdateForNonStatic(self, unitId, unitName)
    end
    SyncMouseOverRenown(self, unitId or (self and self.m_UnitId))
end

--- Hook stock MouseOverTargetUnitFrame so hover players resolve renown
--- into the shared LibQuery cache (and show level/renown on the circle).
function Lookup.InstallMouseOverHook()
    if m_mouseOverHooked then
        return true
    end
    if type(MouseOverTargetUnitFrame) ~= "table"
        or type(MouseOverTargetUnitFrame.ShowAndUpdateForNonStatic) ~= "function"
    then
        return false
    end
    m_origShowAndUpdateForNonStatic = MouseOverTargetUnitFrame.ShowAndUpdateForNonStatic
    MouseOverTargetUnitFrame.ShowAndUpdateForNonStatic = HookedShowAndUpdateForNonStatic
    m_mouseOverHooked = true
    return true
end
