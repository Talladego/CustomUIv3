CustomUISettingsWindowTabQoL = {}

CustomUISettingsWindowTabQoL.contentsName = "SWTabQoLContentsScrollChild"

local function EnsureQoLSettings()
    if CustomUI and CustomUI.QoL and type(CustomUI.QoL.EnsureSettings) == "function" then
        return CustomUI.QoL.EnsureSettings()
    end
    CustomUI.Settings = CustomUI.Settings or { Components = {} }
    CustomUI.Settings.QoL = CustomUI.Settings.QoL or {}
    return CustomUI.Settings.QoL
end

local function ApplyQoLSettings()
    if CustomUI and CustomUI.QoL and type(CustomUI.QoL.OnSettingsChanged) == "function" then
        CustomUI.QoL.OnSettingsChanged()
    end
end

local function ReadDaysEdit(windowName, fallback)
    if not DoesWindowExist(windowName) then
        return fallback
    end
    local text = TextEditBoxGetText(windowName)
    if text == nil or text == L"" then
        return fallback
    end
    local n = tonumber(text)
    if n == nil and type(WStringToString) == "function" then
        n = tonumber(WStringToString(text))
    end
    if n == nil or n < 0 then
        return fallback
    end
    return math.floor(n)
end

local function FillDaysEdit(windowName, value)
    if not DoesWindowExist(windowName) then
        return
    end
    value = tonumber(value) or 30
    if value < 0 then
        value = 0
    end
    TextEditBoxSetText(windowName, towstring(math.floor(value)))
end

local function FillNumericCombo(windowName, options, current)
    if not DoesWindowExist(windowName) then
        return
    end
    ComboBoxClearMenuItems(windowName)
    local selected = 1
    current = tonumber(current) or options[1]
    for i = 1, #options do
        ComboBoxAddMenuItem(windowName, towstring(options[i]))
        if options[i] == current then
            selected = i
        end
    end
    if #options > 0 then
        ComboBoxSetSelectedMenuItem(windowName, selected)
    end
end

local function ReadNumericCombo(windowName, options, fallback)
    if not DoesWindowExist(windowName) or #options == 0 then
        return fallback
    end
    local idx = tonumber(ComboBoxGetSelectedMenuItem(windowName)) or 1
    if idx < 1 then idx = 1 end
    if idx > #options then idx = #options end
    return options[idx]
end

local function FillThresholdCombo(windowName, current)
    if not DoesWindowExist(windowName) then
        return
    end
    local opts = (CustomUI and CustomUI.QoL and CustomUI.QoL.RedAlert and CustomUI.QoL.RedAlert.THRESHOLD_PERCENTS) or { 25, 50, 75, 100 }
    ComboBoxClearMenuItems(windowName)
    local selected = 1
    current = tonumber(current) or 50
    for i = 1, #opts do
        ComboBoxAddMenuItem(windowName, towstring(opts[i]) .. L"%")
        if opts[i] == current then
            selected = i
        end
    end
    ComboBoxSetSelectedMenuItem(windowName, selected)
end

local function ReadThresholdCombo(windowName, fallback)
    local opts = (CustomUI and CustomUI.QoL and CustomUI.QoL.RedAlert and CustomUI.QoL.RedAlert.THRESHOLD_PERCENTS) or { 25, 50, 75, 100 }
    if not DoesWindowExist(windowName) or #opts == 0 then
        return fallback
    end
    local idx = tonumber(ComboBoxGetSelectedMenuItem(windowName)) or 1
    if idx < 1 then idx = 1 end
    if idx > #opts then idx = #opts end
    return opts[idx]
end

local function SyncCombos()
    local c = CustomUISettingsWindowTabQoL.contentsName
    local s = EnsureQoLSettings()
    FillThresholdCombo(c .. "RedAlertThreshold", s.redAlert.thresholdPercent)
    local scoreOpts = (CustomUI and CustomUI.QoL and CustomUI.QoL.SCORE_DIFF_OPTIONS) or { 50, 100, 150, 200, 250 }
    local preOpts = (CustomUI and CustomUI.QoL and CustomUI.QoL.PRESTART_RETRY_OPTIONS) or { 15, 30, 45, 60 }
    FillNumericCombo(c .. "AutoSurrenderScoreDiff", scoreOpts, s.autoSurrender.scoreDiff)
    FillNumericCombo(c .. "AutoSurrenderPreStart", preOpts, s.autoSurrender.preStartRetry)
end

function CustomUISettingsWindowTabQoL.Initialize()
    local c = CustomUISettingsWindowTabQoL.contentsName
    LabelSetText(c .. "RedAlertTitle", L"Red Alert")
    LabelSetText(c .. "RedAlertEnabledLabel", L"Enabled")
    LabelSetText(c .. "RedAlertCenterMessageLabel", L"Center-screen message")
    LabelSetText(c .. "RedAlertThresholdLabel", L"HP threshold")
    ButtonSetText(c .. "RedAlertTestButton", L"Test flash")
    LabelSetText(c .. "AutoSurrenderTitle", L"Auto Surrender")
    LabelSetText(c .. "AutoSurrenderEnabledLabel", L"Enabled")
    LabelSetText(c .. "AutoSurrenderStatusMessagesLabel", L"Status chat messages")
    LabelSetText(c .. "AutoSurrenderKillRuleLabel", L"Kill-leader rule")
    LabelSetText(c .. "AutoSurrenderScoreDiffLabel", L"Score deficit")
    LabelSetText(c .. "AutoSurrenderPreStartLabel", L"Pre-start retry (sec)")
    LabelSetText(c .. "RezzAcceptTitle", L"Rezz Accept")
    LabelSetText(c .. "RezzAcceptEnabledLabel", L"Enabled")
    LabelSetText(c .. "RezzAcceptInfo", L"Automatically accepts resurrection prompts.")
    LabelSetText(c .. "AutoSellTrashTitle", L"Auto Sell Trash")
    LabelSetText(c .. "AutoSellTrashEnabledLabel", L"Enabled")
    LabelSetText(c .. "AutoSellTrashInfo", L"Automatically sells grey junk when you open a vendor.")
    LabelSetText(c .. "BattleFatigueHealTitle", L"Auto Heal Fatigue")
    LabelSetText(c .. "BattleFatigueHealEnabledLabel", L"Enabled")
    LabelSetText(c .. "BattleFatigueHealInfo", L"Automatically clears battle penalties when you visit a healer.")
    LabelSetText(c .. "TravelTitle", L"Travel")
    LabelSetText(c .. "TravelEnabledLabel", L"Enabled")
    LabelSetText(
        c .. "TravelInfo",
        L"Compact flight-master destination list (pairing tabs). Disable the standalone TravelAddon addon while enabled. /cuitravel"
    )
    LabelSetText(c .. "ZoneQuestsTitle", L"Zone Quests")
    LabelSetText(c .. "ZoneQuestsEnabledLabel", L"Enabled")
    LabelSetText(
        c .. "ZoneQuestsInfo",
        L"Auto HUD-track and map-pin quests for your current zone. Only clears tracks/pins it set; manual ones stay."
    )
    LabelSetText(c .. "AltTrackerTitle", L"Alt Tracker")
    LabelSetText(c .. "AltTrackerEnabledLabel", L"Enabled")
    LabelSetText(c .. "AltTrackerTrackGoldLabel", L"Track gold (backpack hover)")
    LabelSetText(c .. "AltTrackerIncludeBankLabel", L"Include bank in item counts")
    LabelSetText(c .. "AltTrackerCrossFactionLabel", L"Show cross-faction alts")
    LabelSetText(c .. "AltTrackerPruneDaysLabel", L"Prune stale characters")
    LabelSetText(c .. "AltTrackerPruneDaysSuffix", L"days (0 = off)")
    LabelSetText(c .. "AltTrackerInfo", L"Tracks bag items and gold across characters on this PC. Stale alts are removed on login.")
    LabelSetText(c .. "ActionBarTitle", L"Action Bar")
    LabelSetText(c .. "ActionBarActionOnDownLabel", L"Cast abilities on button down")
    LabelSetText(
        c .. "ActionBarActionOnDownInfo",
        L"Normal hotbar abilities cast when the key is pressed. Items, macros, and crafting stay on button up."
    )
    LabelSetText(c .. "ActionBarOneClickGtLabel", L"One-click ground targets")
    LabelSetText(
        c .. "ActionBarOneClickGtInfo",
        L"Ground-target abilities show the template while held and place it at the cursor on release."
    )
    LabelSetText(c .. "UiSoundTitle", L"UI Sound")
    LabelSetText(c .. "UiSoundMuteButtonClickLabel", L"Mute button click sound")
    LabelSetText(c .. "UiSoundInfo", L"Disables the standard UI button click sound while QoL is enabled.")
    LabelSetText(c .. "MacroWindowTitle", L"Macro Window")
    LabelSetText(c .. "MacroWindowEnabledLabel", L"Enabled")
    LabelSetText(
        c .. "MacroWindowInfo",
        L"Larger movable Macros editor with paged icons and Delete. Disable bigger_macrowindow and MacroIcons while enabled. Open from Main Menu > Macros."
    )
    LabelSetText(c .. "AutoPotionTitle", L"Auto Potion")
    LabelSetText(c .. "AutoPotionEnabledLabel", L"Enabled")
    LabelSetText(c .. "AutoPotionCombatOnlyLabel", L"Combat only")
    LabelSetText(c .. "AutoPotionUseInRvrLabel", L"Use in RvR (flagged / scenario / siege)")
    LabelSetText(c .. "AutoPotionUseInPveLabel", L"Use in PvE")
    LabelSetText(c .. "AutoPotionConserveHealerLabel", L"PvE: critical-only with group healer")
    LabelSetText(c .. "AutoPotionFleeOverrideLabel", L"Flee AP potion override")
    LabelSetText(c .. "AutoPotionUseHealLabel", L"Use heal potions")
    LabelSetText(c .. "AutoPotionUseHotLabel", L"Use heal-over-time potions")
    LabelSetText(c .. "AutoPotionUseShieldLabel", L"Use shield potions")
    LabelSetText(c .. "AutoPotionUseApLabel", L"Use AP potions")
    LabelSetText(c .. "AutoPotionChatAnnounceLabel", L"Chat announce on use")
    LabelSetText(c .. "AutoPotionScreenAlertLabel", L"On-screen alert on use")
    LabelSetText(c .. "AutoPotionDecisionLogLabel", L"Decision log (uilog DEBUG)")
    LabelSetText(
        c .. "AutoPotionInfo",
        L"Picks bags by deficit and combat pressure (GCD-aware). Independent of AutoPot/PotionBar — disable AutoPot while enabled. Decision log writes [AutoPotion] lines to logs/uilog.log."
    )
    ButtonSetCheckButtonFlag(c .. "MacroWindowEnabledButton", true)
    SyncCombos()
    FillDaysEdit(c .. "AltTrackerPruneDaysEdit", EnsureQoLSettings().altTracker.pruneStaleDays)
end

function CustomUISettingsWindowTabQoL.UpdateSettings()
    local c = CustomUISettingsWindowTabQoL.contentsName
    local s = EnsureQoLSettings()
    ButtonSetPressedFlag(c .. "RedAlertEnabledButton", s.redAlert.enabled == true)
    ButtonSetPressedFlag(c .. "RedAlertCenterMessageButton", s.redAlert.centerMessage == true)
    ButtonSetPressedFlag(c .. "AutoSurrenderEnabledButton", s.autoSurrender.enabled == true)
    ButtonSetPressedFlag(c .. "AutoSurrenderStatusMessagesButton", s.autoSurrender.statusMessages == true)
    ButtonSetPressedFlag(c .. "AutoSurrenderKillRuleButton", s.autoSurrender.useKillRule == true)
    ButtonSetPressedFlag(c .. "RezzAcceptEnabledButton", s.rezzAccept.enabled == true)
    ButtonSetPressedFlag(c .. "AutoSellTrashEnabledButton", s.autoSellTrash.enabled == true)
    ButtonSetPressedFlag(c .. "BattleFatigueHealEnabledButton", s.battleFatigueHeal.enabled == true)
    ButtonSetPressedFlag(c .. "TravelEnabledButton", s.travel.enabled == true)
    ButtonSetPressedFlag(c .. "ZoneQuestsEnabledButton", s.zoneQuests.enabled == true)
    ButtonSetPressedFlag(c .. "AltTrackerEnabledButton", s.altTracker.enabled == true)
    ButtonSetPressedFlag(c .. "AltTrackerTrackGoldButton", s.altTracker.trackGold == true)
    ButtonSetPressedFlag(c .. "AltTrackerIncludeBankButton", s.altTracker.includeBank == true)
    ButtonSetPressedFlag(c .. "AltTrackerCrossFactionButton", s.altTracker.showCrossFaction == true)
    ButtonSetPressedFlag(c .. "UiSoundMuteButtonClickButton", s.muteButtonClickSound == true)
    ButtonSetPressedFlag(c .. "ActionBarActionOnDownButton", s.actionOnDown.enabled == true)
    ButtonSetPressedFlag(c .. "ActionBarOneClickGtButton", s.oneClickGtAoe.enabled == true)
    local ap = s.autoPotion or {}
    ButtonSetPressedFlag(c .. "AutoPotionEnabledButton", ap.enabled == true)
    ButtonSetPressedFlag(c .. "AutoPotionCombatOnlyButton", ap.combatOnly ~= false)
    ButtonSetPressedFlag(c .. "AutoPotionUseInRvrButton", ap.useInRvr ~= false)
    ButtonSetPressedFlag(c .. "AutoPotionUseInPveButton", ap.useInPve == true)
    ButtonSetPressedFlag(c .. "AutoPotionConserveHealerButton", ap.pveConserveWithHealer ~= false)
    ButtonSetPressedFlag(c .. "AutoPotionFleeOverrideButton", ap.fleeOverride ~= false)
    ButtonSetPressedFlag(c .. "AutoPotionUseHealButton", ap.useHeal ~= false)
    ButtonSetPressedFlag(c .. "AutoPotionUseHotButton", ap.useHot ~= false)
    ButtonSetPressedFlag(c .. "AutoPotionUseShieldButton", ap.useShield ~= false)
    ButtonSetPressedFlag(c .. "AutoPotionUseApButton", ap.useAp ~= false)
    ButtonSetPressedFlag(c .. "AutoPotionChatAnnounceButton", ap.chatAnnounce == true)
    ButtonSetPressedFlag(c .. "AutoPotionScreenAlertButton", ap.screenAlert ~= false)
    ButtonSetPressedFlag(c .. "AutoPotionDecisionLogButton", ap.decisionLog ~= false)
    if type(CustomUI.IsComponentEnabled) == "function" then
        ButtonSetPressedFlag(c .. "MacroWindowEnabledButton", CustomUI.IsComponentEnabled("MacroWindow") == true)
    end
    FillDaysEdit(c .. "AltTrackerPruneDaysEdit", s.altTracker.pruneStaleDays)
    SyncCombos()
end

function CustomUISettingsWindowTabQoL.ApplyCurrent()
    local c = CustomUISettingsWindowTabQoL.contentsName
    local s = EnsureQoLSettings()
    s.redAlert.enabled = ButtonGetPressedFlag(c .. "RedAlertEnabledButton") == true
    s.redAlert.centerMessage = ButtonGetPressedFlag(c .. "RedAlertCenterMessageButton") == true
    s.redAlert.thresholdPercent = ReadThresholdCombo(c .. "RedAlertThreshold", 50)
    s.autoSurrender.enabled = ButtonGetPressedFlag(c .. "AutoSurrenderEnabledButton") == true
    s.autoSurrender.statusMessages = ButtonGetPressedFlag(c .. "AutoSurrenderStatusMessagesButton") == true
    s.autoSurrender.useKillRule = ButtonGetPressedFlag(c .. "AutoSurrenderKillRuleButton") == true
    local scoreOpts = (CustomUI and CustomUI.QoL and CustomUI.QoL.SCORE_DIFF_OPTIONS) or { 50, 100, 150, 200, 250 }
    local preOpts = (CustomUI and CustomUI.QoL and CustomUI.QoL.PRESTART_RETRY_OPTIONS) or { 15, 30, 45, 60 }
    s.autoSurrender.scoreDiff = ReadNumericCombo(c .. "AutoSurrenderScoreDiff", scoreOpts, 100)
    s.autoSurrender.preStartRetry = ReadNumericCombo(c .. "AutoSurrenderPreStart", preOpts, 30)
    s.rezzAccept.enabled = ButtonGetPressedFlag(c .. "RezzAcceptEnabledButton") == true
    s.autoSellTrash = s.autoSellTrash or {}
    s.autoSellTrash.enabled = ButtonGetPressedFlag(c .. "AutoSellTrashEnabledButton") == true
    s.battleFatigueHeal = s.battleFatigueHeal or {}
    s.battleFatigueHeal.enabled = ButtonGetPressedFlag(c .. "BattleFatigueHealEnabledButton") == true
    s.travel = s.travel or {}
    s.travel.enabled = ButtonGetPressedFlag(c .. "TravelEnabledButton") == true
    s.zoneQuests = s.zoneQuests or {}
    s.zoneQuests.enabled = ButtonGetPressedFlag(c .. "ZoneQuestsEnabledButton") == true
    s.altTracker.enabled = ButtonGetPressedFlag(c .. "AltTrackerEnabledButton") == true
    s.altTracker.trackGold = ButtonGetPressedFlag(c .. "AltTrackerTrackGoldButton") == true
    s.altTracker.includeBank = ButtonGetPressedFlag(c .. "AltTrackerIncludeBankButton") == true
    s.altTracker.showCrossFaction = ButtonGetPressedFlag(c .. "AltTrackerCrossFactionButton") == true
    s.altTracker.pruneStaleDays = ReadDaysEdit(c .. "AltTrackerPruneDaysEdit", s.altTracker.pruneStaleDays or 30)
    s.muteButtonClickSound = ButtonGetPressedFlag(c .. "UiSoundMuteButtonClickButton") == true
    s.actionOnDown = s.actionOnDown or {}
    s.actionOnDown.enabled = ButtonGetPressedFlag(c .. "ActionBarActionOnDownButton") == true
    s.oneClickGtAoe = s.oneClickGtAoe or {}
    s.oneClickGtAoe.enabled = ButtonGetPressedFlag(c .. "ActionBarOneClickGtButton") == true
    s.autoPotion = s.autoPotion or {}
    s.autoPotion.enabled = ButtonGetPressedFlag(c .. "AutoPotionEnabledButton") == true
    s.autoPotion.combatOnly = ButtonGetPressedFlag(c .. "AutoPotionCombatOnlyButton") == true
    s.autoPotion.useInRvr = ButtonGetPressedFlag(c .. "AutoPotionUseInRvrButton") == true
    s.autoPotion.useInPve = ButtonGetPressedFlag(c .. "AutoPotionUseInPveButton") == true
    s.autoPotion.pveConserveWithHealer = ButtonGetPressedFlag(c .. "AutoPotionConserveHealerButton") == true
    s.autoPotion.fleeOverride = ButtonGetPressedFlag(c .. "AutoPotionFleeOverrideButton") == true
    s.autoPotion.useHeal = ButtonGetPressedFlag(c .. "AutoPotionUseHealButton") == true
    s.autoPotion.useHot = ButtonGetPressedFlag(c .. "AutoPotionUseHotButton") == true
    s.autoPotion.useShield = ButtonGetPressedFlag(c .. "AutoPotionUseShieldButton") == true
    s.autoPotion.useAp = ButtonGetPressedFlag(c .. "AutoPotionUseApButton") == true
    s.autoPotion.chatAnnounce = ButtonGetPressedFlag(c .. "AutoPotionChatAnnounceButton") == true
    s.autoPotion.screenAlert = ButtonGetPressedFlag(c .. "AutoPotionScreenAlertButton") == true
    s.autoPotion.decisionLog = ButtonGetPressedFlag(c .. "AutoPotionDecisionLogButton") == true
    if CustomUI and type(CustomUI.SetComponentEnabled) == "function" and type(CustomUI.IsComponentEnabled) == "function" then
        if not CustomUI.IsComponentEnabled("QoL") then
            CustomUI.SetComponentEnabled("QoL", true)
        end
        CustomUI.SetComponentEnabled("MacroWindow", ButtonGetPressedFlag(c .. "MacroWindowEnabledButton") == true)
    end
    ApplyQoLSettings()
end

function CustomUISettingsWindowTabQoL.ResetSettings()
end

function CustomUISettingsWindowTabQoL.OnToggleRedAlertEnabled()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleRedAlertMessage()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoSurrenderEnabled()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoSurrenderStatus()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoSurrenderKills()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleRezzAcceptEnabled()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoSellTrashEnabled()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleBattleFatigueHealEnabled()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleTravelEnabled()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleZoneQuestsEnabled()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAltTrackerEnabled()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAltTrackerGold()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAltTrackerBank()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAltTrackerCrossFaction()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleMuteButtonClick()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleActionOnDown()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleOneClickGt()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleMacroWindow()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionEnabled()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionCombatOnly()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionUseInRvr()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionUseInPve()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionConserveHealer()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionFlee()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionUseHeal()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionUseHot()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionUseShield()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionUseAp()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionChatAnnounce()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionScreenAlert()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnToggleAutoPotionDecisionLog()
    EA_LabelCheckButton.Toggle()
end

function CustomUISettingsWindowTabQoL.OnComboChanged()
end

function CustomUISettingsWindowTabQoL.OnRedAlertTest()
    if CustomUI and CustomUI.QoL and CustomUI.QoL.RedAlert and type(CustomUI.QoL.RedAlert.TestFlash) == "function" then
        CustomUI.QoL.RedAlert.TestFlash()
    end
end
