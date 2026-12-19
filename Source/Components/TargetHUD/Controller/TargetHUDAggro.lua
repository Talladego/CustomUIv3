----------------------------------------------------------------
-- CustomUI.TargetHUD.Aggro
-- Hostile TargetWindow: your threat % on the portrait aggro badge (top-left),
-- plus role-aware center-screen warnings (non-tank pull / tank loss).
-- Server feed is channel-9 JSON via ror_PacketHandling (same as AggroMeter).
----------------------------------------------------------------

if not CustomUI then
    CustomUI = {}
end
CustomUI.TargetHUD = CustomUI.TargetHUD or {}
CustomUI.TargetHUD.Aggro = CustomUI.TargetHUD.Aggro or {}

local Aggro = CustomUI.TargetHUD.Aggro

local c_PHRASE = "NPC_AGGRO:"
local c_STALE_SECONDS = 3
local c_HOSTILE_FRAME = "CustomUIHostileTargetFrame"
local c_BADGE_BG = c_HOSTILE_FRAME .. "AggroBadgeBackground"
local c_BADGE_TEXT = c_HOSTILE_FRAME .. "AggroBadgeText"
local c_ALERT_WINDOW = "CustomUITargetAggroAlert"
local c_ALERT_LABEL = "CustomUITargetAggroAlertText"
local c_MSG_FADE_IN = 0.35
local c_MSG_DISPLAY = 2.2
local c_MSG_FADE_OUT = 0.8
local c_MSG_LIFE = c_MSG_DISPLAY + c_MSG_FADE_OUT

local m_active = false
local m_cache = {} -- [oid] = { name, hatred, playerPct, at }
local m_warnOid = 0
local m_nonTankLatched = false
local m_tankWasTop = nil -- nil until first matching packet for this oid

local m_directCallback = nil
local m_rpExclusiveWrap = nil
local m_rpExclusiveOrig = nil
local m_rpListWrap = nil
local m_rpWrapTable = nil
local m_rpWrapKey = nil
local m_rpWrapOrig = nil

local m_alertTimer = 0
local m_alertFading = false
local m_alertActive = false
local m_badgePct = nil
local m_badgeHolder = nil
local m_badgeR, m_badgeG, m_badgeB = nil, nil, nil
local m_evalOid = 0
local m_evalAt = nil
local m_evalHolder = nil
local m_evalWarnOn = nil
local m_paintOid = 0
local m_paintAt = nil
local m_paintBadgeOn = nil
local m_paintScale = nil

local function NowSeconds()
    if type(GetGameTime) == "function" then
        return tonumber(GetGameTime()) or 0
    end
    return 0
end

local function NarrowName(name)
    if name == nil then
        return nil
    end
    local Lookup = CustomUI.TargetRenownLookup
    if type(Lookup) == "table" and type(Lookup.FormatQueryName) == "function" then
        return Lookup.FormatQueryName(name)
    end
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

local function NamesEqual(a, b)
    local na = NarrowName(a)
    local nb = NarrowName(b)
    if na == nil or nb == nil then
        return false
    end
    return string.lower(na) == string.lower(nb)
end

local function PlayerName()
    return GameData and GameData.Player and GameData.Player.name or nil
end

local function PlayerIsTank()
    local line = GameData and GameData.Player and GameData.Player.career and GameData.Player.career.line
    local Arch = CustomUI.Archetypes
    if type(Arch) ~= "table" or type(Arch.GetArchetypeForCareerLine) ~= "function" then
        return false
    end
    return Arch.GetArchetypeForCareerLine(tonumber(line) or line) == Arch.TANK
end

local function TargetWindowSettings()
    if type(CustomUI.TargetWindow) == "table" and type(CustomUI.TargetWindow.GetSettings) == "function" then
        return CustomUI.TargetWindow.GetSettings()
    end
    return CustomUI.Settings and CustomUI.Settings.TargetWindow or {}
end

local function ShowAggroBadgeEnabled()
    local s = TargetWindowSettings()
    local badges = s and s.badges
    if type(badges) == "table" then
        return badges.aggro ~= false
    end
    return true
end

local function WarningEnabled()
    local s = TargetWindowSettings()
    return s == nil or s.aggroWarning ~= false
end

local function AlertReady()
    return type(DoesWindowExist) == "function"
        and DoesWindowExist(c_ALERT_WINDOW)
        and DoesWindowExist(c_ALERT_LABEL)
end

local function EnsureAlertWindow()
    if AlertReady() then
        return true
    end
    if type(CreateWindow) ~= "function" then
        return false
    end
    if not DoesWindowExist(c_ALERT_WINDOW) then
        if type(CustomUI.TryCallQuiet) == "function" then
            CustomUI.TryCallQuiet("TargetHUD.Aggro.CreateAlert", CreateWindow, c_ALERT_WINDOW, false)
        else
            pcall(CreateWindow, c_ALERT_WINDOW, false)
        end
    end
    return AlertReady()
end

local function StopAlert()
    m_alertTimer = 0
    m_alertFading = false
    m_alertActive = false
    if DoesWindowExist(c_ALERT_WINDOW) then
        if type(WindowStopAlphaAnimation) == "function" then
            pcall(WindowStopAlphaAnimation, c_ALERT_WINDOW)
        end
        WindowSetShowing(c_ALERT_WINDOW, false)
    end
end

local function ShowAlert(text)
    if not WarningEnabled() then
        return
    end
    if not EnsureAlertWindow() then
        return
    end
    local msg = text
    if type(msg) ~= "wstring" and type(towstring) == "function" then
        msg = towstring(tostring(msg or ""))
    end
    LabelSetText(c_ALERT_LABEL, msg)
    if type(LabelSetTextColor) == "function" then
        LabelSetTextColor(c_ALERT_LABEL, 206, 44, 44)
    end
    local animType = Window and Window.AnimationType and Window.AnimationType.SINGLE_NO_RESET
    if animType == nil then
        WindowSetShowing(c_ALERT_WINDOW, true)
        m_alertTimer = 0
        m_alertFading = false
        m_alertActive = true
        return
    end
    if type(WindowStopAlphaAnimation) == "function" then
        pcall(WindowStopAlphaAnimation, c_ALERT_WINDOW)
    end
    if type(WindowSetAlpha) == "function" then
        WindowSetAlpha(c_ALERT_WINDOW, 0)
    end
    if type(WindowSetFontAlpha) == "function" then
        WindowSetFontAlpha(c_ALERT_WINDOW, 0)
    end
    WindowSetShowing(c_ALERT_WINDOW, true)
    WindowStartAlphaAnimation(c_ALERT_WINDOW, animType, 0, 1, c_MSG_FADE_IN, true, 0, 0)
    m_alertTimer = 0
    m_alertFading = true
    m_alertActive = true
end

local function TickAlert(timePassed)
    if not m_alertActive or type(timePassed) ~= "number" or timePassed <= 0 then
        return
    end
    m_alertTimer = m_alertTimer + timePassed
    local animType = Window and Window.AnimationType and Window.AnimationType.SINGLE_NO_RESET
    if animType == nil then
        if m_alertTimer > c_MSG_LIFE then
            StopAlert()
        end
        return
    end
    if m_alertTimer > c_MSG_FADE_IN and m_alertTimer < c_MSG_DISPLAY and m_alertFading then
        m_alertFading = false
    elseif m_alertTimer > c_MSG_DISPLAY and not m_alertFading then
        WindowStartAlphaAnimation(c_ALERT_WINDOW, animType, 1, 0, c_MSG_FADE_OUT, true, 0, 0)
        m_alertFading = true
    elseif m_alertTimer > c_MSG_LIFE and m_alertFading then
        StopAlert()
    end
end

local function ClearEvalMemory()
    m_evalOid = 0
    m_evalAt = nil
    m_evalHolder = nil
    m_evalWarnOn = nil
end

local function ClearPaintMemory()
    m_paintOid = 0
    m_paintAt = nil
    m_paintBadgeOn = nil
    m_paintScale = nil
end

local function ResetWarnLatch(oid)
    m_warnOid = tonumber(oid) or 0
    m_nonTankLatched = false
    m_tankWasTop = nil
    ClearEvalMemory()
end

local function GetFresh(oid)
    oid = tonumber(oid) or 0
    if oid == 0 then
        return nil
    end
    local row = m_cache[oid]
    if row == nil then
        return nil
    end
    if (NowSeconds() - (row.at or 0)) > c_STALE_SECONDS then
        m_cache[oid] = nil
        return nil
    end
    return row
end

local function FormatThreatPct(pct)
    local n = math.floor((tonumber(pct) or 0) + 0.5)
    if n < 0 then
        n = 0
    end
    return towstring(n) .. L"%"
end

local function FindPlayerThreatPct(targets, maxHatred)
    if type(targets) ~= "table" then
        return nil
    end
    local mine = nil
    for _, row in pairs(targets) do
        if type(row) == "table" and NamesEqual(row.name, PlayerName()) then
            mine = tonumber(row.hatred) or 0
            break
        end
    end
    if mine == nil then
        return nil
    end
    maxHatred = tonumber(maxHatred) or 0
    if maxHatred <= 0 then
        return 0
    end
    return (mine / maxHatred) * 100
end

local function HideAggroBadge()
    m_badgePct = nil
    m_badgeHolder = nil
    m_badgeR, m_badgeG, m_badgeB = nil, nil, nil
    ClearPaintMemory()
    if DoesWindowExist(c_BADGE_TEXT) then
        LabelSetText(c_BADGE_TEXT, L"")
        WindowSetShowing(c_BADGE_TEXT, false)
    end
    if DoesWindowExist(c_BADGE_BG) then
        WindowSetShowing(c_BADGE_BG, false)
    end
end

local function HostileFrameScale()
    if type(WindowGetScale) == "function" and DoesWindowExist(c_HOSTILE_FRAME) then
        return WindowGetScale(c_HOSTILE_FRAME) or 1.0
    end
    return 1.0
end

local function LiveHostileEntityId()
    if type(CustomUI.TargetPresence) == "table"
        and type(CustomUI.TargetPresence.GetLiveEntityId) == "function" then
        return tonumber(CustomUI.TargetPresence.GetLiveEntityId("selfhostiletarget")) or 0
    end
    if type(TargetInfo) == "table" and type(TargetInfo.UnitEntityId) == "function" then
        return tonumber(TargetInfo:UnitEntityId("selfhostiletarget")) or 0
    end
    return 0
end

local function RememberEval(oid, row)
    m_evalOid = tonumber(oid) or 0
    m_evalAt = row and row.at or nil
    m_evalHolder = row and row.name or nil
    m_evalWarnOn = WarningEnabled()
end

local function RememberPaint(oid, at)
    m_paintOid = tonumber(oid) or 0
    m_paintAt = at
    m_paintBadgeOn = ShowAggroBadgeEnabled()
    m_paintScale = HostileFrameScale()
end

local function ColorOrFallback(name, r, g, b)
    local c = DefaultColor and DefaultColor[name]
    if type(c) == "table" then
        return c.r or r, c.g or g, c.b or b
    end
    return r, g, b
end

-- Non-tank: green is safe, then yellow / orange / red as threat climbs.
-- Tank: reversed — green while holding top, warnings as threat falls.
local function ThreatBadgeColor(playerPct)
    local pct = tonumber(playerPct) or 0
    local band
    if pct >= 99.5 then
        band = 4
    elseif pct >= 90 then
        band = 3
    elseif pct >= 75 then
        band = 2
    else
        band = 1
    end
    if PlayerIsTank() then
        band = 5 - band
    end
    if band == 1 then
        return ColorOrFallback("GREEN", 44, 206, 44)
    elseif band == 2 then
        return ColorOrFallback("YELLOW", 226, 216, 45)
    elseif band == 3 then
        return ColorOrFallback("ORANGE", 255, 100, 0)
    end
    return ColorOrFallback("RED", 206, 44, 44)
end

local function ApplyAggroBadgeText(playerPct)
    local pctInt = math.floor((tonumber(playerPct) or 0) + 0.5)
    if pctInt < 0 then
        pctInt = 0
    end
    local text = FormatThreatPct(pctInt)
    LabelSetText(c_BADGE_TEXT, text)
    local rootScale = 1.0
    if type(WindowGetScale) == "function" and DoesWindowExist(c_HOSTILE_FRAME) then
        rootScale = WindowGetScale(c_HOSTILE_FRAME) or 1.0
    end
    -- Ring is 31px: "9%" / "87%" fit at modest scale. "100%" needs a wider label at full frame scale.
    local textScale = 0.78
    local textW = 31
    if pctInt >= 100 then
        textScale = 1.0
        textW = 64
    elseif pctInt >= 10 then
        textScale = 0.62
    end
    if type(WindowSetScale) == "function" then
        WindowSetScale(c_BADGE_TEXT, rootScale * textScale)
    end
    if type(LabelSetTextAlign) == "function" then
        LabelSetTextAlign(c_BADGE_TEXT, "center")
    end
    WindowSetDimensions(c_BADGE_TEXT, textW, 32)
    WindowClearAnchors(c_BADGE_TEXT)
    WindowAddAnchor(c_BADGE_TEXT, "center", c_BADGE_BG, "center", -1, 0)
end

function Aggro.PaintHostileBadge()
    if not DoesWindowExist(c_BADGE_BG) or not DoesWindowExist(c_BADGE_TEXT) then
        return
    end

    local entityId = LiveHostileEntityId()
    local row = GetFresh(entityId)

    if not m_active or not ShowAggroBadgeEnabled() then
        HideAggroBadge()
        RememberPaint(entityId, row and row.at or nil)
        return
    end

    local holder = row and NarrowName(row.name) or nil
    local playerPct = row and tonumber(row.playerPct) or nil
    if holder == nil or playerPct == nil then
        HideAggroBadge()
        RememberPaint(entityId, row and row.at or nil)
        return
    end

    ApplyAggroBadgeText(playerPct)
    local r, g, b = ThreatBadgeColor(playerPct)
    LabelSetTextColor(c_BADGE_TEXT, r, g, b)
    m_badgePct = playerPct
    m_badgeHolder = holder
    m_badgeR, m_badgeG, m_badgeB = r, g, b
    WindowSetShowing(c_BADGE_BG, true)
    WindowSetShowing(c_BADGE_TEXT, true)
    RememberPaint(entityId, row.at)
end

function Aggro.PaintHostile(hud, entityId)
    Aggro.PaintHostileBadge()
end

function Aggro.HideHostileLabel(windowName)
    HideAggroBadge()
end

function Aggro.HideHostile(hud)
    HideAggroBadge()
    ResetWarnLatch(0)
end

function Aggro.GetBadgeTooltip()
    return m_badgePct, m_badgeHolder, m_badgeR, m_badgeG, m_badgeB
end

local function EvaluateWarning(oid, holderName)
    if not WarningEnabled() or not m_active then
        return
    end
    oid = tonumber(oid) or 0
    if oid == 0 then
        return
    end
    if m_warnOid ~= oid then
        ResetWarnLatch(oid)
    end

    local selfTop = NamesEqual(holderName, PlayerName())
    if PlayerIsTank() then
        if m_tankWasTop == true and not selfTop then
            local who = NarrowName(holderName) or "?"
            ShowAlert(L"Aggro lost: " .. towstring(who))
        end
        m_tankWasTop = selfTop
        return
    end

    if selfTop then
        if not m_nonTankLatched then
            ShowAlert(L"You have aggro")
            m_nonTankLatched = true
        end
    else
        m_nonTankLatched = false
    end
end

local function DecodePacket(text)
    if text == nil then
        return nil
    end
    local s = text
    if type(s) == "wstring" and type(WStringToString) == "function" then
        s = WStringToString(s)
    else
        s = tostring(s)
    end
    if string.sub(s, 1, #c_PHRASE) ~= c_PHRASE then
        return nil
    end
    local payload = string.sub(s, #c_PHRASE + 1)
    if type(json) ~= "table" or type(json.decode) ~= "function" then
        return nil
    end
    local ok, decoded = pcall(json.decode, payload)
    if not ok or type(decoded) ~= "table" then
        return nil
    end
    return decoded
end

local function AggroMeterHandler()
    if type(AggroMeter) == "table" and type(AggroMeter.AggroUpdate) == "function" then
        return AggroMeter.AggroUpdate
    end
    return nil
end

local function ListHasFn(list, fn)
    if type(list) ~= "table" then
        return false
    end
    for _, value in pairs(list) do
        if value == fn then
            return true
        end
    end
    return false
end

local function ForwardAggroMeter(text)
    local fn = AggroMeterHandler()
    if fn == nil then
        return
    end
    if m_rpExclusiveOrig == fn or m_rpWrapOrig == fn then
        return
    end
    if type(ror_PacketHandling) == "table"
        and type(ror_PacketHandling.RP) == "table" then
        local slot = ror_PacketHandling.RP[c_PHRASE]
        if slot == fn or ListHasFn(slot, fn) then
            return
        end
    end
    pcall(fn, text)
end

function Aggro.OnPacket(text)
    ForwardAggroMeter(text)
    if not m_active then
        return
    end
    local payload = DecodePacket(text)
    if payload == nil then
        return
    end
    local oid = tonumber(payload.oid) or 0
    local targets = payload.targets
    if oid == 0 or type(targets) ~= "table" or targets[1] == nil then
        return
    end
    local top = targets[1]
    local holder = top.name
    if holder == nil or holder == "" then
        return
    end
    local topHatred = tonumber(top.hatred)
    m_cache[oid] = {
        name = holder,
        hatred = topHatred,
        playerPct = FindPlayerThreatPct(targets, topHatred),
        at = NowSeconds(),
    }

    local liveId = LiveHostileEntityId()
    if liveId ~= oid then
        return
    end

    EvaluateWarning(oid, holder)
    RememberEval(oid, m_cache[oid])
    if type(CustomUI.TargetWindow.RefreshHostileAggro) == "function" then
        CustomUI.TargetWindow.RefreshHostileAggro()
    else
        Aggro.PaintHostileBadge()
    end
end

local function UnhookPacket()
    if m_directCallback ~= nil
        and type(ror_PacketHandling) == "table"
        and type(ror_PacketHandling.Unregister) == "function" then
        pcall(ror_PacketHandling.Unregister, c_PHRASE, m_directCallback)
        m_directCallback = nil
    end

    if m_rpListWrap ~= nil and m_rpWrapTable ~= nil and m_rpWrapKey ~= nil then
        if m_rpWrapTable[m_rpWrapKey] == m_rpListWrap then
            m_rpWrapTable[m_rpWrapKey] = m_rpWrapOrig
        end
        m_rpListWrap = nil
        m_rpWrapTable = nil
        m_rpWrapKey = nil
        m_rpWrapOrig = nil
    end

    if m_rpExclusiveWrap ~= nil
        and type(ror_PacketHandling) == "table"
        and type(ror_PacketHandling.RP) == "table"
        and ror_PacketHandling.RP[c_PHRASE] == m_rpExclusiveWrap
        and type(m_rpExclusiveOrig) == "function" then
        ror_PacketHandling.RP[c_PHRASE] = m_rpExclusiveOrig
        m_rpExclusiveWrap = nil
        m_rpExclusiveOrig = nil
    end

    -- If we owned the exclusive slot and AggroMeter never registered (load
    -- order), hand the phrase back so AggroMeter keeps updating.
    local meter = AggroMeterHandler()
    if meter ~= nil
        and type(ror_PacketHandling) == "table"
        and type(ror_PacketHandling.RP) == "table"
        and ror_PacketHandling.RP[c_PHRASE] == nil
        and type(ror_PacketHandling.Register) == "function" then
        pcall(ror_PacketHandling.Register, c_PHRASE, meter)
    end
end

local function EnsureRpListening()
    if m_rpExclusiveWrap ~= nil or m_rpListWrap ~= nil or m_directCallback ~= nil then
        return true
    end
    if type(ror_PacketHandling) ~= "table" then
        return false
    end
    local RP = ror_PacketHandling.RP
    if type(RP) ~= "table" then
        return false
    end

    local existing = RP[c_PHRASE]

    if type(existing) == "function" then
        if existing == Aggro.OnPacket then
            m_directCallback = existing
            return true
        end
        local prev = existing
        m_rpExclusiveOrig = prev
        local wrap = function(text)
            if type(prev) == "function" then
                prev(text)
            end
            if m_active then
                Aggro.OnPacket(text)
            end
        end
        m_rpExclusiveWrap = wrap
        RP[c_PHRASE] = wrap
        return true
    end

    if type(existing) == "table" then
        if ListHasFn(existing, Aggro.OnPacket) then
            m_directCallback = Aggro.OnPacket
            return true
        end
        if type(ror_PacketHandling.Register) == "function" then
            local ok = pcall(ror_PacketHandling.Register, c_PHRASE, Aggro.OnPacket)
            if ok and ListHasFn(RP[c_PHRASE], Aggro.OnPacket) then
                m_directCallback = Aggro.OnPacket
                return true
            end
        end
        for key, fn in pairs(existing) do
            if type(fn) == "function" and fn ~= Aggro.OnPacket then
                local prev = fn
                local wrap = function(text)
                    if type(prev) == "function" then
                        prev(text)
                    end
                    if m_active then
                        Aggro.OnPacket(text)
                    end
                end
                m_rpWrapTable = existing
                m_rpWrapKey = key
                m_rpWrapOrig = prev
                m_rpListWrap = wrap
                existing[key] = wrap
                return true
            end
        end
        return false
    end

    if type(ror_PacketHandling.Register) == "function" then
        m_directCallback = Aggro.OnPacket
        local ok = pcall(ror_PacketHandling.Register, c_PHRASE, m_directCallback)
        if ok and RP[c_PHRASE] == m_directCallback then
            return true
        end
        m_directCallback = nil
        existing = RP[c_PHRASE]
        if type(existing) == "function" and existing ~= Aggro.OnPacket then
            local prev = existing
            m_rpExclusiveOrig = prev
            local wrap = function(packet)
                if type(prev) == "function" then
                    prev(packet)
                end
                if m_active then
                    Aggro.OnPacket(packet)
                end
            end
            m_rpExclusiveWrap = wrap
            RP[c_PHRASE] = wrap
            return true
        end
    end
    return false
end

function Aggro.Enable()
    m_active = true
    EnsureAlertWindow()
    EnsureRpListening()
end

function Aggro.Disable()
    m_active = false
    UnhookPacket()
    StopAlert()
    HideAggroBadge()
    ResetWarnLatch(0)
    ClearPaintMemory()
    m_cache = {}
end

function Aggro.OnUpdate(timePassed)
    if not m_active then
        return false
    end
    EnsureRpListening()
    local didWork = m_alertActive == true
    TickAlert(timePassed)

    local liveId = LiveHostileEntityId()

    if liveId == 0 then
        if m_warnOid ~= 0 or m_badgePct ~= nil then
            HideAggroBadge()
            ResetWarnLatch(0)
            didWork = true
        end
        return didWork
    end

    if m_warnOid ~= 0 and m_warnOid ~= liveId then
        ResetWarnLatch(liveId)
        didWork = true
    end

    local row = GetFresh(liveId)
    if row == nil then
        if m_badgePct ~= nil then
            HideAggroBadge()
            didWork = true
        end
        if m_warnOid == liveId then
            ResetWarnLatch(0)
            didWork = true
        end
        return didWork
    end

    local warnOn = WarningEnabled()
    if m_evalOid ~= liveId
        or m_evalAt ~= row.at
        or m_evalHolder ~= row.name
        or m_evalWarnOn ~= warnOn then
        EvaluateWarning(liveId, row.name)
        RememberEval(liveId, row)
        didWork = true
    end

    local badgeOn = ShowAggroBadgeEnabled()
    local scale = HostileFrameScale()
    if m_paintOid ~= liveId
        or m_paintAt ~= row.at
        or m_paintBadgeOn ~= badgeOn
        or m_paintScale ~= scale then
        Aggro.PaintHostileBadge()
        if m_paintOid == liveId and m_paintAt == row.at then
            didWork = true
        end
    end
    return didWork
end
