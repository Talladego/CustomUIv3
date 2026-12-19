CustomUISettingsWindowTabTarget = {}

CustomUISettingsWindowTabTarget.contentsName = "SWTabTargetContentsScrollChild"

local BADGE_CHECKBOX_KEYS = {
    BadgesCareer = "career",
    BadgesRank   = "rank",
    BadgesRenown = "renown",
    BadgesAggro  = "aggro",
}

local function InitBuffTrackerSection(prefix)
    LabelSetText(prefix .. "CategoryLabel", L"Category")
    LabelSetText(prefix .. "BuffsLabel", L"Buffs")
    ButtonSetCheckButtonFlag(prefix .. "BuffsButton", true)
    LabelSetText(prefix .. "DebuffsLabel", L"Debuffs")
    ButtonSetCheckButtonFlag(prefix .. "DebuffsButton", true)
    LabelSetText(prefix .. "NeutralLabel", L"Neutral")
    ButtonSetCheckButtonFlag(prefix .. "NeutralButton", true)
    LabelSetText(prefix .. "DurationLabel", L"Duration")
    LabelSetText(prefix .. "ShortLabel", L"Short (<60s)")
    ButtonSetCheckButtonFlag(prefix .. "ShortButton", true)
    LabelSetText(prefix .. "LongLabel", L"Long (60s+)")
    ButtonSetCheckButtonFlag(prefix .. "LongButton", true)
    LabelSetText(prefix .. "PermanentLabel", L"Permanent")
    ButtonSetCheckButtonFlag(prefix .. "PermanentButton", true)
    LabelSetText(prefix .. "SourceLabel", L"Source")
    LabelSetText(prefix .. "PlayerCastOnlyLabel", L"My casts only")
    ButtonSetCheckButtonFlag(prefix .. "PlayerCastOnlyButton", true)
end

local function SyncBuffButtonsToCfg(prefix, cfg)
    ButtonSetPressedFlag(prefix .. "BuffsButton", cfg.showBuffs)
    ButtonSetPressedFlag(prefix .. "DebuffsButton", cfg.showDebuffs)
    ButtonSetPressedFlag(prefix .. "NeutralButton", cfg.showNeutral)
    ButtonSetPressedFlag(prefix .. "ShortButton", cfg.showShort)
    ButtonSetPressedFlag(prefix .. "LongButton", cfg.showLong)
    ButtonSetPressedFlag(prefix .. "PermanentButton", cfg.showPermanent)
    ButtonSetPressedFlag(prefix .. "PlayerCastOnlyButton", cfg.playerCastOnly)
end

local function ReadBuffButtonsToCfg(prefix, cfg)
    cfg.showBuffs = ButtonGetPressedFlag(prefix .. "BuffsButton") == true
    cfg.showDebuffs = ButtonGetPressedFlag(prefix .. "DebuffsButton") == true
    cfg.showNeutral = ButtonGetPressedFlag(prefix .. "NeutralButton") == true
    cfg.showShort = ButtonGetPressedFlag(prefix .. "ShortButton") == true
    cfg.showLong = ButtonGetPressedFlag(prefix .. "LongButton") == true
    cfg.showPermanent = ButtonGetPressedFlag(prefix .. "PermanentButton") == true
    cfg.playerCastOnly = ButtonGetPressedFlag(prefix .. "PlayerCastOnlyButton") == true
end

function CustomUISettingsWindowTabTarget.Initialize()
    LabelSetText(CustomUISettingsWindowTabTarget.contentsName .. "GeneralTitle", L"General")
    LabelSetText(CustomUISettingsWindowTabTarget.contentsName .. "GeneralTargetWindowEnabledLabel", L"Enabled")
    ButtonSetCheckButtonFlag(CustomUISettingsWindowTabTarget.contentsName .. "GeneralTargetWindowEnabledButton", true)

    local badges = CustomUISettingsWindowTabTarget.contentsName .. "Badges"
    LabelSetText(badges .. "Title", L"Badges")
    LabelSetText(badges .. "CareerLabel", L"Career Badge")
    ButtonSetCheckButtonFlag(badges .. "CareerButton", true)
    LabelSetText(badges .. "RankLabel", L"Rank Badge")
    ButtonSetCheckButtonFlag(badges .. "RankButton", true)
    LabelSetText(badges .. "RenownLabel", L"Renown Badge")
    ButtonSetCheckButtonFlag(badges .. "RenownButton", true)
    LabelSetText(badges .. "AggroLabel", L"Aggro Badge")
    ButtonSetCheckButtonFlag(badges .. "AggroButton", true)
    LabelSetText(badges .. "AggroWarningLabel", L"Aggro Warning")
    ButtonSetCheckButtonFlag(badges .. "AggroWarningButton", true)

    local btH = CustomUISettingsWindowTabTarget.contentsName .. "BuffTrackerHostile"
    local btF = CustomUISettingsWindowTabTarget.contentsName .. "BuffTrackerFriendly"
    LabelSetText(btH .. "Title", L"Buff Tracker - Hostile target")
    LabelSetText(btF .. "Title", L"Buff Tracker - Friendly target")
    InitBuffTrackerSection(btH)
    InitBuffTrackerSection(btF)
end

function CustomUISettingsWindowTabTarget.UpdateSettings()
    ButtonSetPressedFlag(CustomUISettingsWindowTabTarget.contentsName .. "GeneralTargetWindowEnabledButton", CustomUI.IsComponentEnabled("TargetWindow"))

    local badgeCfg = CustomUI.TargetWindow.GetSettings().badges
    local badges = CustomUISettingsWindowTabTarget.contentsName .. "Badges"
    ButtonSetPressedFlag(badges .. "CareerButton", badgeCfg.career ~= false)
    ButtonSetPressedFlag(badges .. "RankButton", badgeCfg.rank ~= false)
    ButtonSetPressedFlag(badges .. "RenownButton", badgeCfg.renown ~= false)
    ButtonSetPressedFlag(badges .. "AggroButton", badgeCfg.aggro ~= false)
    ButtonSetPressedFlag(badges .. "AggroWarningButton", CustomUI.TargetWindow.GetSettings().aggroWarning ~= false)

    local btH = CustomUISettingsWindowTabTarget.contentsName .. "BuffTrackerHostile"
    local btF = CustomUISettingsWindowTabTarget.contentsName .. "BuffTrackerFriendly"
    SyncBuffButtonsToCfg(btH, CustomUI.TargetWindow.GetBuffFilterHostile())
    SyncBuffButtonsToCfg(btF, CustomUI.TargetWindow.GetBuffFilterFriendly())
end

function CustomUISettingsWindowTabTarget.ApplyCurrent()
    local enabled = ButtonGetPressedFlag(CustomUISettingsWindowTabTarget.contentsName .. "GeneralTargetWindowEnabledButton")
    CustomUI.SetComponentEnabled("TargetWindow", enabled)

    local prefix = CustomUISettingsWindowTabTarget.contentsName
    local badgeCfg = CustomUI.TargetWindow.GetSettings().badges
    for suffix, key in pairs(BADGE_CHECKBOX_KEYS) do
        badgeCfg[key] = ButtonGetPressedFlag(prefix .. suffix .. "Button") == true
    end
    CustomUI.TargetWindow.GetSettings().aggroWarning = ButtonGetPressedFlag(prefix .. "BadgesAggroWarningButton") == true
    if type(CustomUI.TargetWindow.ApplyBadgeSettings) == "function" then
        CustomUI.TargetWindow.ApplyBadgeSettings()
    end

    local btH = CustomUISettingsWindowTabTarget.contentsName .. "BuffTrackerHostile"
    local btF = CustomUISettingsWindowTabTarget.contentsName .. "BuffTrackerFriendly"
    ReadBuffButtonsToCfg(btH, CustomUI.TargetWindow.GetBuffFilterHostile())
    ReadBuffButtonsToCfg(btF, CustomUI.TargetWindow.GetBuffFilterFriendly())
    CustomUI.TargetWindow.ApplyBuffSettings()
end

function CustomUISettingsWindowTabTarget.ResetSettings()
end

function CustomUISettingsWindowTabTarget.OnBuffFilterChanged()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabTarget.OnToggleBadge()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabTarget.OnToggleAggroWarning()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabTarget.OnToggleTargetWindow()
    EA_LabelCheckButton.Toggle()
end
