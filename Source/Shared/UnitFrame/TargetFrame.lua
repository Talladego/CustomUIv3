----------------------------------------------------------------
-- CustomUI.TargetFrame
-- **Current (shipped):** used by TargetWindow only. Not legacy. See README "Source/Shared".
-- Subclasses the stock TargetUnitFrame class.  Most methods
-- (UpdateStatusFrame, UpdateCombatState, StopInterpolatingStatus,
-- SetCareerIcon, etc.) are inherited from TargetUnitFrame unchanged.
-- Create(), UpdateLevel(), UpdateUnit(), and UpdateHealth() are overridden
-- (HP% on the bar; Champion/Hero/Lord via portrait skulls instead of TierLabel;
-- optional LibQuery renown badge opposite the rank corner).
--
-- Create() mirrors TargetUnitFrame:Create() but substitutes
-- CustomUI.BuffTracker for BuffTracker, and does NOT register with
-- UnitFrames so stock ea_targetwindow keeps its own slot undisturbed.
--
-- Usage:
--   local frame = CustomUI.TargetFrame:Create(
--       "CustomUIHostileTargetFrame",  -- unique window name
--       "selfhostiletarget",           -- unitId
--       GameData.BuffTargetType.TARGET_HOSTILE,
--       maxBuffSlots, buffStride )
--
--   frame:SetParent( "CustomUIHostileTargetWindow" )
--   frame:SetScale ( WindowGetScale( "CustomUIHostileTargetWindow" ) )
--   frame:SetAnchor( { ... } )
--   frame.m_BuffTracker:SetBuffGroups( CustomUI.BuffTracker.BuffGroups )
--
-- Controller event routing (call these from WindowRegisterEventHandler):
--   frame:UpdateUnit()
--   frame:StopInterpolatingStatus()
--   frame:UpdateCombatState( isInCombat )
--   frame.m_BuffTracker:UpdateBuffs( updatedEffects, isFullList )
--   frame.m_BuffTracker:Update( timePassed )
--
-- Cleanup:
--   frame.m_BuffTracker:Shutdown()  -- must precede Destroy()
--   frame:Destroy()
----------------------------------------------------------------

if not CustomUI then CustomUI = {} end

----------------------------------------------------------------
-- Module guard
----------------------------------------------------------------

CustomUI.TargetFrame         = TargetUnitFrame:Subclass( "TargetUnitFrame" )
CustomUI.TargetFrame.__index = CustomUI.TargetFrame

----------------------------------------------------------------
-- Anchor tables mirroring stock TargetUnitFrame:Create layout
----------------------------------------------------------------

-- Status frame (health bar + name + tier + con) positioning.
-- Hostile: right of portrait.  Friendly: left of portrait (mirrored).
local c_STATUS_ANCHOR_HOSTILE =
{
    Point         = "left",
    RelativePoint = "right",
    XOffset       = 2,
    YOffset       = -4,
}

local c_STATUS_ANCHOR_FRIENDLY =
{
    Point         = "right",
    RelativePoint = "left",
    XOffset       = -18,
    YOffset       = -4,
}

-- Portrait corner layout matches PlayerStatus (career top, rank bottom); hostile mirrors horizontally.
local c_NAME_LABEL_HEIGHT = 23
local c_NAME_LABEL_WIDTH_FRIENDLY = 150
local c_NAME_LABEL_WIDTH_HOSTILE = 150

local function LayoutTargetPortraitDecor(windowName, portraitWindow, isFriendly)
    local Badge = CustomUI.PortraitCareerBadge
    if Badge == nil or not DoesWindowExist(portraitWindow) then
        return
    end

    local careerIconWindow = windowName .. "CareerIcon"
    local careerBgWindow = windowName .. "CareerIconBackground"
    local levelBackground = windowName .. "LevelBackground"

    if DoesWindowExist(careerIconWindow) then
        if isFriendly then
            Badge.EnsureBackgroundTopLeft(careerBgWindow, windowName, portraitWindow)
        else
            Badge.EnsureBackgroundTopRight(careerBgWindow, windowName, portraitWindow)
        end
        Badge.LayoutIcon(careerIconWindow, careerBgWindow)
    end

    if DoesWindowExist(levelBackground) then
        Badge.LayoutTargetRankBadge(levelBackground, portraitWindow, isFriendly)
    end

    -- Keep ring on secondary and text on popup (PlayerStatus renown); do not
    -- PrepareBadgeLayers the ring to POPUP or it covers the rank digits.
    local renownBg = windowName .. "RenownRankBackground"
    local renownText = windowName .. "RenownRankText"
    if DoesWindowExist(renownBg) and type(Badge.LayoutTargetRenownBadge) == "function" then
        Badge.LayoutTargetRenownBadge(renownBg, portraitWindow, isFriendly)
    end
    if DoesWindowExist(renownText) and type(WindowSetLayer) == "function" and Window.Layers then
        WindowSetLayer(renownText, Window.Layers.POPUP)
    end

    if isFriendly ~= true then
        local aggroBg = windowName .. "AggroBadgeBackground"
        local aggroText = windowName .. "AggroBadgeText"
        if DoesWindowExist(aggroBg) and type(Badge.LayoutTargetAggroBadge) == "function" then
            Badge.LayoutTargetAggroBadge(aggroBg, portraitWindow)
        end
        if DoesWindowExist(aggroText) and type(WindowSetLayer) == "function" and Window.Layers then
            WindowSetLayer(aggroText, Window.Layers.POPUP)
        end
    end
end

-- Stock TargetUnitFrame skull layouts (eatemplate_unitframes targetunitframe.lua).
-- ThreatLevel N = N skulls on the portrait (Champion/Hero/Lord + special).
local c_TIER_SKULL_ANCHORS =
{
    [1] =
    {
        [1] = { Point = "bottom", RelativeTo = "PortraitFrame", RelativePoint = "bottom", XOffset = 0, YOffset = 0 },
    },
    [2] =
    {
        [1] = { Point = "bottom", RelativeTo = "PortraitFrame", RelativePoint = "bottom", XOffset = -10, YOffset = -3 },
        [2] = { Point = "bottom", RelativeTo = "PortraitFrame", RelativePoint = "bottom", XOffset = 10, YOffset = -3 },
    },
    [3] =
    {
        [1] = { Point = "bottom", RelativeTo = "PortraitFrame", RelativePoint = "bottom", XOffset = 0, YOffset = 0 },
        [2] = { Point = "center", RelativeTo = "Skull1", RelativePoint = "center", XOffset = -20, YOffset = -5 },
        [3] = { Point = "center", RelativeTo = "Skull1", RelativePoint = "center", XOffset = 20, YOffset = -5 },
    },
    [4] =
    {
        [1] = { Point = "bottom", RelativeTo = "PortraitFrame", RelativePoint = "bottom", XOffset = -25, YOffset = -10 },
        [2] = { Point = "bottom", RelativeTo = "PortraitFrame", RelativePoint = "bottom", XOffset = -10, YOffset = -3 },
        [3] = { Point = "bottom", RelativeTo = "PortraitFrame", RelativePoint = "bottom", XOffset = 10, YOffset = -3 },
        [4] = { Point = "bottom", RelativeTo = "PortraitFrame", RelativePoint = "bottom", XOffset = 25, YOffset = -10 },
    },
}

----------------------------------------------------------------
-- Create
-- Mirrors TargetUnitFrame:Create() but uses CustomUI.BuffTracker.
-- buffTargetType  GameData.BuffTargetType.TARGET_HOSTILE or TARGET_FRIENDLY
-- maxBuffSlots    Total buff icon slots.
-- buffStride      Icons per row before wrapping.
--
-- Buff slots are always anchored relative to windowName.."Status", matching
-- the layout that stock TargetUnitFrame:Create() uses.
----------------------------------------------------------------

function CustomUI.TargetFrame:Create( windowName, unitId,
                                      buffTargetType,
                                      maxBuffSlots, buffStride )

    local newFrame = self:CreateFromTemplate( windowName )
    if newFrame == nil then return nil end

    -- Always draw HP% on the bar (TargetInfo health is already 0–100).
    newFrame.m_AlwaysShowHitPoints = true
    newFrame.m_UnitId              = unitId
    newFrame.m_Type                = 0
    newFrame.m_IsAStaticObject     = false
    newFrame.m_IsThePlayer         = false
    newFrame.m_IsFriendly          = ( unitId == "selffriendlytarget" )

    local portraitWindow = windowName .. "PortraitFrame"

    -- Mirror portrait for the friendly side.
    if newFrame.m_IsFriendly then
        WindowClearAnchors( portraitWindow )
        WindowAddAnchor( portraitWindow, "topleft", windowName, "topleft", 0, 0 )
    else
        -- Sigil button (hostile only).
        local sigilButtonName = windowName .. "SigilButton"
        if CreateWindowFromTemplate( sigilButtonName, "UnitFrameHostileSigilButton", windowName ) then
            WindowAddAnchor( sigilButtonName, "right", portraitWindow, "right", 0, 0 )
            WindowSetShowing( sigilButtonName, false )
        end
    end

    -- Status frame (health bar, name, tier, con, swords).
    -- Copy the constant so we don't mutate the module-level table.
    local src          = newFrame.m_IsFriendly and c_STATUS_ANCHOR_FRIENDLY or c_STATUS_ANCHOR_HOSTILE
    local statusAnchor = { Point = src.Point, RelativePoint = src.RelativePoint,
                           XOffset = src.XOffset, YOffset = src.YOffset,
                           RelativeTo = portraitWindow }

    newFrame.m_StatusFrame = TargetUnitFrameStatus:Create(
        windowName .. "Status", windowName, statusAnchor, newFrame.m_IsFriendly )

    -- Career badge top corner; rank badge bottom corner (PlayerStatus layout).
    -- Renown badge opposite rank (LibQuery); created before decor layout.
    local renownBgName = windowName .. "RenownRankBackground"
    local renownTextName = windowName .. "RenownRankText"
    if not DoesWindowExist(renownBgName) then
        CreateWindowFromTemplate(renownBgName, "CustomUITargetRenownRankBackground", windowName)
    end
    if not DoesWindowExist(renownTextName) then
        CreateWindowFromTemplate(renownTextName, "CustomUITargetRenownRankText", windowName)
    end
    if DoesWindowExist(renownTextName) and DoesWindowExist(renownBgName) then
        WindowClearAnchors(renownTextName)
        WindowAddAnchor(renownTextName, "center", renownBgName, "center", -1, 0)
        WindowSetShowing(renownBgName, false)
        WindowSetShowing(renownTextName, false)
    end
    newFrame.m_RenownEntityId = 0
    newFrame.m_RenownQueryName = nil
    newFrame.m_RenownShownRank = nil

    -- Hostile-only: player threat % vs top NPC_AGGRO holder (top-left portrait).
    if not newFrame.m_IsFriendly then
        local aggroBgName = windowName .. "AggroBadgeBackground"
        local aggroTextName = windowName .. "AggroBadgeText"
        if not DoesWindowExist(aggroBgName) then
            CreateWindowFromTemplate(aggroBgName, "CustomUITargetAggroBadgeBackground", windowName)
        end
        if not DoesWindowExist(aggroTextName) then
            CreateWindowFromTemplate(aggroTextName, "CustomUITargetAggroBadgeText", windowName)
        end
        if DoesWindowExist(aggroTextName) and DoesWindowExist(aggroBgName) then
            WindowClearAnchors(aggroTextName)
            WindowAddAnchor(aggroTextName, "center", aggroBgName, "center", -1, 0)
            WindowSetShowing(aggroBgName, false)
            WindowSetShowing(aggroTextName, false)
            if type(WindowSetHandleInput) == "function" then
                WindowSetHandleInput(aggroBgName, true)
                WindowSetHandleInput(aggroTextName, true)
            end
            if type(WindowRegisterCoreEventHandler) == "function" then
                WindowRegisterCoreEventHandler(aggroBgName, "OnMouseOver", "CustomUI.TargetWindow.OnAggroBadgeMouseOver")
                WindowRegisterCoreEventHandler(aggroBgName, "OnMouseOverEnd", "CustomUI.TargetWindow.OnAggroBadgeMouseOverEnd")
                WindowRegisterCoreEventHandler(aggroTextName, "OnMouseOver", "CustomUI.TargetWindow.OnAggroBadgeMouseOver")
                WindowRegisterCoreEventHandler(aggroTextName, "OnMouseOverEnd", "CustomUI.TargetWindow.OnAggroBadgeMouseOverEnd")
            end
        end
    end

    local statusName = windowName .. "StatusName"
    local healthBarBG = windowName .. "StatusHealthBarBG"
    local nameWidth = newFrame.m_IsFriendly and c_NAME_LABEL_WIDTH_FRIENDLY or c_NAME_LABEL_WIDTH_HOSTILE
    LayoutTargetPortraitDecor(windowName, portraitWindow, newFrame.m_IsFriendly)
    if DoesWindowExist(statusName) and DoesWindowExist(healthBarBG) then
        WindowSetDimensions(statusName, nameWidth, c_NAME_LABEL_HEIGHT)
        WindowClearAnchors(statusName)
        WindowAddAnchor(statusName, "topleft", healthBarBG, "bottomleft", 10, 4)
        WindowAddAnchor(statusName, "topright", healthBarBG, "bottomright", -10, 0)
    end

    -- Hostile: keep stock ConLabel placement (below HP bar); nudge X toward the portrait.
    -- Stock TargetUnitFrameStatus: left → HealthBarBG right @ (147, 26).
    local conLabel = windowName .. "StatusConLabel"
    if not newFrame.m_IsFriendly and DoesWindowExist(conLabel) and DoesWindowExist(healthBarBG) then
        WindowClearAnchors(conLabel)
        WindowAddAnchor(conLabel, "left", healthBarBG, "right", 170, 26)
    end

    -- HP% label over the dynamically created HealthPercentBar (stock status
    -- container has TierLabel on the bar, but no HealthText like PlayerWindow).
    local healthTextName = windowName .. "StatusHealthText"
    local healthBarName  = windowName .. "StatusHealthPercentBar"
    if CreateWindowFromTemplate( healthTextName, "CustomUITargetHealthText", windowName .. "Status" ) then
        WindowClearAnchors( healthTextName )
        WindowAddAnchor( healthTextName, "topleft",     healthBarName, "topleft",     0, 0 )
        WindowAddAnchor( healthTextName, "bottomright", healthBarName, "bottomright", 0, 0 )
        WindowSetShowing( healthTextName, false )
    end

    -- Buff tracker — CustomUI subclass with square frame aesthetic.
    -- Prefix windowName.."CUIBuffs" avoids collision with the stock
    -- TargetUnitFrame tracker's windowName.."Buffs" slot names.
    -- Container is anchored below the Status frame, inset slightly to clear the border.
    newFrame.m_BuffTracker = CustomUI.BuffTracker:Create(
        windowName .. "CUIBuffs", windowName,
        buffTargetType, maxBuffSlots, buffStride, SHOW_BUFF_FRAME_TIMER_LABELS )

    local buffXOffset = newFrame.m_IsFriendly and 14 or 2
    local buffYOffset = newFrame.m_IsFriendly and -3 or -4
    WindowClearAnchors( windowName .. "CUIBuffs" )
    WindowAddAnchor( windowName .. "CUIBuffs", "bottomleft", windowName .. "Status", "topleft", buffXOffset, buffYOffset )
    newFrame.m_BuffTracker:Show( true )

    -- RvR flag indicator.
    newFrame.m_RvRFrame = RvRIndicator:Create( windowName .. "RvRFlagIndicator", windowName )

    -- Bail out if any required sub-frame failed.
    if newFrame.m_StatusFrame == nil
    or newFrame.m_BuffTracker == nil
    or newFrame.m_RvRFrame    == nil then
        newFrame:Destroy()
        return nil
    end

    newFrame.m_RvRFrame:SetAnchor({
        Point = "top",
        RelativePoint = "top",
        RelativeTo = portraitWindow,
        XOffset = CustomUI.PortraitCareerBadge and CustomUI.PortraitCareerBadge.AxisXForPortraitFrame(portraitWindow) or 0,
        YOffset = CustomUI.PortraitCareerBadge and CustomUI.PortraitCareerBadge.RVR_TOP_Y or 11,
    })

    -- Name label colour; left-align so the career icon sits cleanly in front of the text.
    local nameColor = newFrame.m_IsFriendly and DefaultColor.NAME_COLOR_PLAYER or DefaultColor.NAME_COLOR_THREAT
    LabelSetTextColor(windowName .. "StatusName", nameColor.r, nameColor.g, nameColor.b)
    LabelSetTextAlign(windowName .. "StatusName", "leftcenter")

    -- Mirror health-bar frame texture for hostile target.
    DynamicImageSetTextureOrientation( windowName .. "StatusHealthBarFrame",
                                       newFrame.m_IsFriendly )

    -- Combat swords start hidden.
    WindowSetShowing( windowName .. "StatusSwordLeft",  false )
    WindowSetShowing( windowName .. "StatusSwordRight", false )

    -- Hide unused TierLabel (HP% owns the bar); start with no skulls.
    local tierLabel = windowName .. "StatusTierLabel"
    if DoesWindowExist(tierLabel) then
        WindowSetShowing(tierLabel, false)
    end
    for skull = 1, 4 do
        local skullWin = windowName .. "Skull" .. skull
        if DoesWindowExist(skullWin) then
            WindowSetShowing(skullWin, false)
        end
    end

    return newFrame
end

-- TargetWindow level: friendly matches PlayerStatus XP-orange rank text; hostile keeps
-- black text on the con/difficulty tinted Rank-Circle (LevelBackgroundTint).
function CustomUI.TargetFrame:UpdateLevel(level, battleLevel, conColor)
    local windowName = self:GetName()
    local showRank = true
    if type(CustomUI.TargetWindow) == "table" and type(CustomUI.TargetWindow.IsBadgeEnabled) == "function" then
        showRank = CustomUI.TargetWindow.IsBadgeEnabled("rank")
    end
    if not showRank or self.m_IsAStaticObject == true then
        WindowSetShowing(windowName .. "LevelBackgroundTint", false)
        WindowSetShowing(windowName .. "LevelText", false)
        WindowSetShowing(windowName .. "LevelBackground", false)
        return
    end

    local levelColor
    if self.m_IsFriendly then
        levelColor = (DefaultColor and DefaultColor.COLOR_EXPERIENCE_GAIN) or { r = 255, g = 170, b = 0 }
    else
        levelColor = DefaultColor.BLACK
    end

    LabelSetText(windowName .. "LevelText", L"" .. level)
    LabelSetTextColor(windowName .. "LevelText", levelColor.r, levelColor.g, levelColor.b)
    WindowSetTintColor(windowName .. "LevelBackgroundTint", conColor.r, conColor.g, conColor.b)
    WindowSetShowing(windowName .. "LevelBackgroundTint", not self.m_IsFriendly)
    WindowSetShowing(windowName .. "LevelText", true)
    WindowSetShowing(windowName .. "LevelBackground", true)
end

-- Portrait skulls for Champion / Hero / Lord (stock TierLabel text is hidden for HP%).
-- Prefer UnitTier (1/2/3); fall back to UnitDifficultyMask for special NPCs with no tier.
local function ResolveTierSkullCount(unitId)
    local tier = 0
    local mask = 0
    if type(TargetInfo) == "table" then
        if type(TargetInfo.UnitTier) == "function" then
            tier = tonumber(TargetInfo:UnitTier(unitId)) or 0
        end
        if type(TargetInfo.UnitDifficultyMask) == "function" then
            mask = tonumber(TargetInfo:UnitDifficultyMask(unitId)) or 0
        end
    end
    local count = tier
    if count <= 0 then
        count = mask
    end
    if count < 0 then
        count = 0
    elseif count > 4 then
        count = 4
    end
    return count
end

-- Trim career atlas cell; badge chrome is applied in Create().
function CustomUI.TargetFrame:SetCareerIcon(careerLine)
    local windowName = self:GetName()
    local showCareer = true
    if type(CustomUI.TargetWindow) == "table" and type(CustomUI.TargetWindow.IsBadgeEnabled) == "function" then
        showCareer = CustomUI.TargetWindow.IsBadgeEnabled("career")
    end
    if not showCareer then
        self:ShowCareerIcon(false)
        return
    end
    local Badge = CustomUI.PortraitCareerBadge
    if Badge then
        local layoutFn = self.m_IsFriendly and Badge.LayoutAndApplyTopLeft or Badge.LayoutAndApplyTopRight
        layoutFn(
            windowName .. "CareerIcon",
            windowName .. "CareerIconBackground",
            windowName,
            windowName .. "PortraitFrame",
            careerLine
        )
        return
    end
    local careerIcon = windowName .. "CareerIcon"
    local texture, x, y = GetIconData(Icons.GetCareerIconIDFromCareerLine(careerLine))
    DynamicImageSetTexture(careerIcon, texture, x, y)
end

function CustomUI.TargetFrame:ShowCareerIcon(show)
    local windowName = self:GetName()
    local Badge = CustomUI.PortraitCareerBadge
    local showCareer = true
    if type(CustomUI.TargetWindow) == "table" and type(CustomUI.TargetWindow.IsBadgeEnabled) == "function" then
        showCareer = CustomUI.TargetWindow.IsBadgeEnabled("career")
    end
    local showBadge = show == true and showCareer and ResolveTierSkullCount(self.m_UnitId) == 0
    if Badge then
        Badge.SetShowing(windowName .. "CareerIcon", windowName .. "CareerIconBackground", showBadge)
        return
    end
    WindowSetShowing(windowName .. "CareerIcon", showBadge)
end

function CustomUI.TargetFrame:UpdateTierSkulls()
    local windowName = self:GetName()
    local skullCount = 0
    if not self.m_IsAStaticObject then
        skullCount = ResolveTierSkullCount(self.m_UnitId)
    end

    local layout = c_TIER_SKULL_ANCHORS[skullCount]
    for skull = 1, 4 do
        local skullWinName = windowName .. "Skull" .. skull
        if DoesWindowExist(skullWinName) then
            local show = layout ~= nil and skull <= skullCount
            WindowSetShowing(skullWinName, show)
            if show and layout[skull] then
                local anchor = layout[skull]
                local relativeWin = windowName .. anchor.RelativeTo
                WindowClearAnchors(skullWinName)
                WindowAddAnchor(
                    skullWinName,
                    anchor.Point,
                    relativeWin,
                    anchor.RelativePoint,
                    anchor.XOffset,
                    anchor.YOffset
                )
            end
        end
    end

    if skullCount > 0 then
        self:ShowCareerIcon(false)
    end
end

local function HideTierLabel(windowName)
    local tierLabel = windowName .. "StatusTierLabel"
    if DoesWindowExist(tierLabel) then
        WindowSetShowing(tierLabel, false)
    end
end

local function SetRenownRankShowing(windowName, showing)
    local bg = windowName .. "RenownRankBackground"
    local text = windowName .. "RenownRankText"
    if DoesWindowExist(bg) then
        WindowSetShowing(bg, showing)
    end
    if DoesWindowExist(text) then
        WindowSetShowing(text, showing)
    end
end

function CustomUI.TargetFrame:UpdateRenownRank(rank)
    local windowName = self:GetName()
    local showRenown = true
    if type(CustomUI.TargetWindow) == "table" and type(CustomUI.TargetWindow.IsBadgeEnabled) == "function" then
        showRenown = CustomUI.TargetWindow.IsBadgeEnabled("renown")
    end
    rank = tonumber(rank)
    if not showRenown or rank == nil then
        self.m_RenownShownRank = nil
        SetRenownRankShowing(windowName, false)
        return
    end

    local textWin = windowName .. "RenownRankText"
    local bgWin = windowName .. "RenownRankBackground"
    if not DoesWindowExist(textWin) or not DoesWindowExist(bgWin) then
        return
    end

    local color = (DefaultColor and DefaultColor.COLOR_RENOWN_GAIN)
        or (DefaultColor and DefaultColor.PURPLE)
        or { r = 194, g = 56, b = 153 }
    local Badge = CustomUI.PortraitCareerBadge
    if Badge and type(Badge.ApplyRingNumberText) == "function" then
        Badge.ApplyRingNumberText(textWin, bgWin, rank, color, windowName)
    else
        LabelSetText(textWin, L"" .. rank)
        LabelSetTextColor(textWin, color.r, color.g, color.b)
        LabelSetTextAlign(textWin, "center")
        WindowClearAnchors(textWin)
        WindowAddAnchor(textWin, "center", bgWin, "center", -1, 0)
    end

    self.m_RenownShownRank = rank
    SetRenownRankShowing(windowName, true)
end

function CustomUI.TargetFrame:SyncRenownLookup()
    local windowName = self:GetName()
    local showRenown = true
    if type(CustomUI.TargetWindow) == "table" and type(CustomUI.TargetWindow.IsBadgeEnabled) == "function" then
        showRenown = CustomUI.TargetWindow.IsBadgeEnabled("renown")
    end

    local Lookup = CustomUI.TargetRenownLookup
    if not showRenown
        or self.m_IsAStaticObject
        or type(Lookup) ~= "table"
        or type(Lookup.IsPlayerUnit) ~= "function"
        or not Lookup.IsPlayerUnit(self.m_UnitId)
    then
        self.m_RenownEntityId = 0
        self.m_RenownQueryName = nil
        self:UpdateRenownRank(nil)
        return
    end

    local entityId = 0
    if type(TargetInfo.UnitEntityId) == "function" then
        entityId = tonumber(TargetInfo:UnitEntityId(self.m_UnitId)) or 0
    end

    -- Self: use local renown (no GraphQL round-trip).
    local unitType = type(TargetInfo.UnitType) == "function" and TargetInfo:UnitType(self.m_UnitId) or nil
    local isSelf = SystemData
        and SystemData.TargetObjectType
        and unitType == SystemData.TargetObjectType.SELF
    if isSelf then
        local renown = GameData and GameData.Player and GameData.Player.Renown
        local rank = renown and tonumber(renown.curRank) or nil
        self.m_RenownEntityId = entityId
        self.m_RenownQueryName = nil
        self:UpdateRenownRank(rank)
        return
    end

    local rawName = nil
    if type(TargetInfo.UnitName) == "function" then
        rawName = TargetInfo:UnitName(self.m_UnitId)
    end
    local queryName = Lookup.FormatQueryName and Lookup.FormatQueryName(rawName) or nil

    -- Compare before overwriting so a resync of the same player can keep the
    -- rank already on screen while LibQuery is still in flight.
    local sameLookup = self.m_RenownEntityId == entityId and self.m_RenownQueryName == queryName
    self.m_RenownEntityId = entityId
    self.m_RenownQueryName = queryName

    if queryName == nil or entityId == 0 then
        self:UpdateRenownRank(nil)
        return
    end

    local cached = Lookup.GetCachedRank and Lookup.GetCachedRank(queryName) or nil
    if cached ~= nil then
        self:UpdateRenownRank(cached)
        return
    end

    if type(Lookup.IsRecentMiss) == "function" and Lookup.IsRecentMiss(queryName) then
        if not (sameLookup and self.m_RenownShownRank ~= nil) then
            self:UpdateRenownRank(nil)
        end
        return
    end

    if sameLookup and self.m_RenownShownRank ~= nil then
        -- Cache miss while this same target's lookup is outstanding. Do not
        -- hide the ring. If something else hid it, put the last rank back.
        local bg = windowName .. "RenownRankBackground"
        if not DoesWindowExist(bg) or not WindowGetShowing(bg) then
            self:UpdateRenownRank(self.m_RenownShownRank)
        end
    else
        self:UpdateRenownRank(nil)
    end

    local frame = self
    Lookup.Request(self.m_UnitId, entityId, rawName, function(rank, meta)
        if frame == nil or meta == nil then
            return
        end
        if frame.m_RenownEntityId ~= meta.entityId then
            return
        end
        if frame.m_RenownQueryName ~= meta.queryName then
            return
        end
        frame:UpdateRenownRank(rank)
    end)
end

function CustomUI.TargetFrame:UpdateUnit()
    TargetUnitFrame.UpdateUnit(self)
    -- Stock UpdateUnit sets TierLabel text and DifficultyMask skulls; replace with
    -- UnitTier-driven skulls and keep the bar free for HP%.
    HideTierLabel(self:GetName())
    self:UpdateTierSkulls()
    self:SyncRenownLookup()
end

-- Stock UpdateHealth only fills the bar; overlay current HP as an integer percent
-- (same visual role as PlayerStatusWindow's current/max HealthText).
function CustomUI.TargetFrame:UpdateHealth()
    TargetUnitFrame.UpdateHealth(self)

    local windowName     = self:GetName()
    local healthTextName = windowName .. "StatusHealthText"
    if not DoesWindowExist(healthTextName) then
        return
    end

    local showHealth = (self.m_Type ~= SystemData.TargetObjectType.STATIC) or self.showHealthBar
    if not showHealth then
        WindowSetShowing(healthTextName, false)
        return
    end

    local hp = tonumber(TargetInfo:UnitHealth(self.m_UnitId)) or 0
    if hp < 0 then
        hp = 0
    elseif hp > 100 then
        hp = 100
    end
    local hpRounded = math.floor(hp + 0.5)

    LabelSetText(healthTextName, towstring(hpRounded) .. L"%")
    WindowSetShowing(healthTextName, true)

    -- TierLabel shares the bar with HP%; Champion/Hero/Lord use portrait skulls.
    HideTierLabel(windowName)
end
