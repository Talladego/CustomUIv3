----------------------------------------------------------------
-- CustomUI.QoL — coordinator for RedAlert, AutoSurrender, RezzAccept, ...
----------------------------------------------------------------
if not CustomUI then CustomUI = {} end
CustomUI.QoL = CustomUI.QoL or {}

local QoL = CustomUI.QoL
local c_DRIVER = "CustomUIQoLDriver"

local DEFAULT_SETTINGS = {
	-- Opt-in mute: Sound.BUTTON_CLICK = 0 (NicoAddon pattern); stock id 300.
	muteButtonClickSound = false,
	redAlert = {
		enabled = true,
		thresholdPercent = 50,
		centerMessage = true,
	},
	autoSurrender = {
		-- Opt-in: voting/surrender automation must not arm on a fresh profile.
		enabled = false,
		statusMessages = true,
		useKillRule = true,
		scoreDiff = 100,
		preStartRetry = 30,
	},
	rezzAccept = {
		-- Opt-in: auto-accept rez dialogs are unsafe as a default.
		enabled = false,
	},
	autoSellTrash = {
		-- Opt-in: sells grey junk when a vendor store opens.
		enabled = false,
	},
	battleFatigueHeal = {
		-- Opt-in: clears healer penalties when visiting a healer.
		enabled = false,
	},
	travel = {
		-- Opt-in: compact flight-master list (replaces parchment map).
		enabled = false,
	},
	zoneQuests = {
		-- Opt-in: auto HUD-track + map-pin quests for the current zone.
		enabled = false,
	},
	actionOnDown = {
		-- Opt-in: cast normal hotbar abilities on button down.
		enabled = false,
	},
	oneClickGtAoe = {
		-- Opt-in: ground-target abilities place on key release.
		enabled = false,
	},
	altTracker = {
		enabled = true,
		includeBank = true,
		showCrossFaction = true,
		trackGold = true,
		pruneStaleDays = 30,
	},
	autoPotion = {
		-- Opt-in: automatic potion use from bags (independent of AutoPot/PotionBar).
		enabled = false,
		combatOnly = true,
		useInRvr = true,
		useInPve = false,
		pveConserveWithHealer = true,
		fleeOverride = true,
		useHeal = true,
		useHot = true,
		useShield = true,
		useAp = true,
		chatAnnounce = false,
		screenAlert = true,
		-- Decision traces to uilog (LogLuaMessage DEBUG) for selection analysis.
		decisionLog = true,
	},
}

QoL.SCORE_DIFF_OPTIONS = { 50, 100, 150, 200, 250 }
QoL.PRESTART_RETRY_OPTIONS = { 15, 30, 45, 60 }

local FEATURE_LABELS = {
	redAlert = L"RedAlert",
	autoSurrender = L"AutoSurrender",
	rezzAccept = L"RezzAccept",
	autoSellTrash = L"AutoSellTrash",
	battleFatigueHeal = L"BattleFatigueHeal",
	travel = L"Travel",
	zoneQuests = L"Zone Quests",
	altTracker = L"AltTracker",
	actionOnDown = L"Action on down",
	oneClickGtAoe = L"One-click ground target",
	autoPotion = L"AutoPotion",
}

local m_lastFeatureState = {
	redAlert = nil,
	autoSurrender = nil,
	rezzAccept = nil,
	autoSellTrash = nil,
	battleFatigueHeal = nil,
	travel = nil,
	zoneQuests = nil,
	altTracker = nil,
	actionOnDown = nil,
	oneClickGtAoe = nil,
	autoPotion = nil,
}

function QoL.PrintSubFeatureMessage(featureName, message)
	if type(CustomUI.PrintMessage) ~= "function" then
		return
	end
	if type(featureName) == "string" then
		featureName = towstring(featureName)
	end
	if type(message) == "string" then
		message = towstring(message)
	end
	if (type(featureName) ~= "wstring" and type(featureName) ~= "string")
		or (type(message) ~= "wstring" and type(message) ~= "string") then
		return
	end
	CustomUI.PrintMessage(featureName .. L": " .. message)
end

local function seedFeatureState(settings)
	settings = settings or QoL.EnsureSettings()
	m_lastFeatureState.redAlert = settings.redAlert.enabled == true
	m_lastFeatureState.autoSurrender = settings.autoSurrender.enabled == true
	m_lastFeatureState.rezzAccept = settings.rezzAccept.enabled == true
	m_lastFeatureState.autoSellTrash = settings.autoSellTrash.enabled == true
	m_lastFeatureState.battleFatigueHeal = settings.battleFatigueHeal.enabled == true
	m_lastFeatureState.travel = settings.travel.enabled == true
	m_lastFeatureState.zoneQuests = settings.zoneQuests.enabled == true
	m_lastFeatureState.altTracker = settings.altTracker.enabled == true
	m_lastFeatureState.actionOnDown = settings.actionOnDown.enabled == true
	m_lastFeatureState.oneClickGtAoe = settings.oneClickGtAoe.enabled == true
	m_lastFeatureState.autoPotion = settings.autoPotion.enabled == true
end

local function announceFeatureStateIfChanged(key, enabled)
	local label = FEATURE_LABELS[key]
	if label == nil then
		return
	end
	enabled = enabled == true
	if m_lastFeatureState[key] == enabled then
		return
	end
	m_lastFeatureState[key] = enabled
	if type(CustomUI.PrintMessage) == "function" then
		CustomUI.PrintMessage(label .. (enabled and L": enabled" or L": disabled"))
	end
end

local function mergeDefaults(defaults, current)
	local merged = {}
	current = type(current) == "table" and current or {}
	for key, value in pairs(defaults) do
		if type(value) == "table" then
			merged[key] = mergeDefaults(value, current[key])
		elseif current[key] == nil then
			merged[key] = value
		else
			merged[key] = current[key]
		end
	end
	return merged
end

function QoL.EnsureSettings()
	CustomUI.Settings = CustomUI.Settings or { Components = {} }
	if type(CustomUI.Settings.QoL) ~= "table" then
		CustomUI.Settings.QoL = {}
	end
	CustomUI.Settings.QoL = mergeDefaults(DEFAULT_SETTINGS, CustomUI.Settings.QoL)
	CustomUI.Settings.QoL._migratedFromStandalone = nil
	if CustomUI.QoL.RedAlert and type(CustomUI.QoL.RedAlert.NormalizeSettings) == "function" then
		CustomUI.QoL.RedAlert.NormalizeSettings(CustomUI.Settings.QoL.redAlert)
	end
	return CustomUI.Settings.QoL
end

local function SetDriverShowing(show)
	if type(DoesWindowExist) ~= "function" or not DoesWindowExist(c_DRIVER) then
		return
	end
	if type(WindowSetShowing) == "function" then
		WindowSetShowing(c_DRIVER, show == true)
	end
end

local function NeedsDriver()
	local s = QoL.EnsureSettings()
	return s.redAlert.enabled == true
		or s.autoSurrender.enabled == true
		or s.altTracker.enabled == true
		or s.zoneQuests.enabled == true
		or s.autoPotion.enabled == true
end

function QoL.SyncSubFeatures(announceChanges)
	local s = QoL.EnsureSettings()
	local RA = CustomUI.QoL.RedAlert
	local AS = CustomUI.QoL.AutoSurrender
	local RZ = CustomUI.QoL.RezzAccept
	local AST = CustomUI.QoL.AutoSellTrash
	local BF = CustomUI.QoL.BattleFatigueHeal
	local TR = CustomUI.QoL.Travel
	local ZQ = CustomUI.QoL.ZoneQuests
	local ALT = CustomUI.QoL.AltTracker
	local BCS = CustomUI.QoL.ButtonClickSound
	local ACT = CustomUI.QoL.ActionButtons
	local APO = CustomUI.QoL.AutoPotion

	if s.redAlert.enabled then
		RA.Enable()
	else
		RA.Disable()
	end
	if announceChanges == true then
		announceFeatureStateIfChanged("redAlert", s.redAlert.enabled == true)
	end

	if s.autoSurrender.enabled then
		AS.Enable()
	else
		AS.Disable()
	end
	if announceChanges == true then
		announceFeatureStateIfChanged("autoSurrender", s.autoSurrender.enabled == true)
	end

	if s.rezzAccept.enabled then
		RZ.Enable()
	else
		RZ.Disable()
	end
	if announceChanges == true then
		announceFeatureStateIfChanged("rezzAccept", s.rezzAccept.enabled == true)
	end

	if AST then
		if s.autoSellTrash.enabled then
			AST.Enable()
		else
			AST.Disable()
		end
		if announceChanges == true then
			announceFeatureStateIfChanged("autoSellTrash", s.autoSellTrash.enabled == true)
		end
	end

	if BF then
		if s.battleFatigueHeal.enabled then
			BF.Enable()
		else
			BF.Disable()
		end
		if announceChanges == true then
			announceFeatureStateIfChanged("battleFatigueHeal", s.battleFatigueHeal.enabled == true)
		end
	end

	if TR then
		if s.travel.enabled then
			TR.Enable()
		else
			TR.Disable()
		end
		if announceChanges == true then
			announceFeatureStateIfChanged("travel", s.travel.enabled == true)
		end
	end

	if ZQ then
		if s.zoneQuests.enabled then
			ZQ.Enable()
		else
			ZQ.Disable()
		end
		if announceChanges == true then
			announceFeatureStateIfChanged("zoneQuests", s.zoneQuests.enabled == true)
		end
	end

	if ALT then
		if s.altTracker.enabled then
			ALT.Enable()
		else
			ALT.Disable()
		end
		if announceChanges == true then
			announceFeatureStateIfChanged("altTracker", s.altTracker.enabled == true)
		end
	end

	-- Always armed while QoL is on; checkbox sets Sound.BUTTON_CLICK to 0 vs stock.
	if BCS then
		BCS.Enable()
	end

	if ACT then
		ACT.Sync()
		if announceChanges == true then
			announceFeatureStateIfChanged("actionOnDown", s.actionOnDown.enabled == true)
			announceFeatureStateIfChanged("oneClickGtAoe", s.oneClickGtAoe.enabled == true)
		end
	end

	if APO then
		if s.autoPotion.enabled then
			APO.Enable()
		else
			APO.Disable()
		end
		if announceChanges == true then
			announceFeatureStateIfChanged("autoPotion", s.autoPotion.enabled == true)
		end
	end

	if announceChanges ~= true then
		seedFeatureState(s)
	end

	SetDriverShowing(NeedsDriver())
end

function QoL.OnUpdate(timePassed)
	if CustomUI.QoL.RedAlert then
		CustomUI.QoL.RedAlert.OnUpdate(timePassed)
	end
	if CustomUI.QoL.AutoSurrender then
		CustomUI.QoL.AutoSurrender.OnUpdate(timePassed)
	end
	if CustomUI.QoL.AltTracker then
		CustomUI.QoL.AltTracker.OnUpdate(timePassed)
	end
	if CustomUI.QoL.ZoneQuests and type(CustomUI.QoL.ZoneQuests.OnUpdate) == "function" then
		CustomUI.QoL.ZoneQuests.OnUpdate(timePassed)
	end
	if CustomUI.QoL.AutoPotion and type(CustomUI.QoL.AutoPotion.OnUpdate) == "function" then
		CustomUI.QoL.AutoPotion.OnUpdate(timePassed)
	end
end

function QoL.OnSettingsChanged()
	QoL.SyncSubFeatures(true)
end

function QoL.InitializeSubModules()
	QoL.EnsureSettings()
	if CustomUI.QoL.RedAlert then CustomUI.QoL.RedAlert.Initialize() end
	if CustomUI.QoL.AutoSurrender then CustomUI.QoL.AutoSurrender.Initialize() end
	if CustomUI.QoL.RezzAccept then CustomUI.QoL.RezzAccept.Initialize() end
	if CustomUI.QoL.AutoSellTrash then CustomUI.QoL.AutoSellTrash.Initialize() end
	if CustomUI.QoL.BattleFatigueHeal then CustomUI.QoL.BattleFatigueHeal.Initialize() end
	if CustomUI.QoL.Travel then CustomUI.QoL.Travel.Initialize() end
	if CustomUI.QoL.ZoneQuests then CustomUI.QoL.ZoneQuests.Initialize() end
	if CustomUI.QoL.AltTracker then CustomUI.QoL.AltTracker.Initialize() end
	if CustomUI.QoL.ButtonClickSound then CustomUI.QoL.ButtonClickSound.Initialize() end
	if CustomUI.QoL.ActionButtons then CustomUI.QoL.ActionButtons.Initialize() end
	if CustomUI.QoL.AutoPotion then CustomUI.QoL.AutoPotion.Initialize() end
	seedFeatureState()
end

function QoL.EnableSubModules()
	-- Set the component gate before Sync. EnableComponent writes
	-- Settings.Components.QoL only after Enable returns, so Sync cannot
	-- discover "QoL is on" from that flag during this call.
	if CustomUI.QoL.ActionButtons then
		CustomUI.QoL.ActionButtons.Enable()
	end
	QoL.SyncSubFeatures(false)
end

function QoL.DisableSubModules()
	if CustomUI.QoL.RedAlert then CustomUI.QoL.RedAlert.Disable() end
	if CustomUI.QoL.AutoSurrender then CustomUI.QoL.AutoSurrender.Disable() end
	if CustomUI.QoL.RezzAccept then CustomUI.QoL.RezzAccept.Disable() end
	if CustomUI.QoL.AutoSellTrash then CustomUI.QoL.AutoSellTrash.Disable() end
	if CustomUI.QoL.BattleFatigueHeal then CustomUI.QoL.BattleFatigueHeal.Disable() end
	if CustomUI.QoL.Travel then CustomUI.QoL.Travel.Disable() end
	if CustomUI.QoL.ZoneQuests then CustomUI.QoL.ZoneQuests.Disable() end
	if CustomUI.QoL.AltTracker then CustomUI.QoL.AltTracker.Disable() end
	if CustomUI.QoL.ButtonClickSound then CustomUI.QoL.ButtonClickSound.Disable() end
	if CustomUI.QoL.ActionButtons then CustomUI.QoL.ActionButtons.Disable() end
	if CustomUI.QoL.AutoPotion then CustomUI.QoL.AutoPotion.Disable() end
	m_lastFeatureState.redAlert = false
	m_lastFeatureState.autoSurrender = false
	m_lastFeatureState.rezzAccept = false
	m_lastFeatureState.autoSellTrash = false
	m_lastFeatureState.battleFatigueHeal = false
	m_lastFeatureState.travel = false
	m_lastFeatureState.zoneQuests = false
	m_lastFeatureState.altTracker = false
	m_lastFeatureState.actionOnDown = false
	m_lastFeatureState.oneClickGtAoe = false
	m_lastFeatureState.autoPotion = false
	SetDriverShowing(false)
end

function QoL.ShutdownSubModules()
	if CustomUI.QoL.RedAlert then CustomUI.QoL.RedAlert.Shutdown() end
	if CustomUI.QoL.AutoSurrender then CustomUI.QoL.AutoSurrender.Shutdown() end
	if CustomUI.QoL.RezzAccept then CustomUI.QoL.RezzAccept.Shutdown() end
	if CustomUI.QoL.AutoSellTrash then CustomUI.QoL.AutoSellTrash.Shutdown() end
	if CustomUI.QoL.BattleFatigueHeal then CustomUI.QoL.BattleFatigueHeal.Shutdown() end
	if CustomUI.QoL.Travel then CustomUI.QoL.Travel.Shutdown() end
	if CustomUI.QoL.ZoneQuests then CustomUI.QoL.ZoneQuests.Shutdown() end
	if CustomUI.QoL.AltTracker then CustomUI.QoL.AltTracker.Shutdown() end
	if CustomUI.QoL.ButtonClickSound then CustomUI.QoL.ButtonClickSound.Shutdown() end
	if CustomUI.QoL.ActionButtons then CustomUI.QoL.ActionButtons.Shutdown() end
	if CustomUI.QoL.AutoPotion then CustomUI.QoL.AutoPotion.Shutdown() end
	SetDriverShowing(false)
end

local QoLComponent = { Name = "QoL", DefaultEnabled = false }

function QoLComponent:Initialize()
	QoL.InitializeSubModules()
	SetDriverShowing(false)
	return true
end

function QoLComponent:Enable()
	if type(DoesWindowExist) == "function" and type(CreateWindow) == "function" and not DoesWindowExist(c_DRIVER) then
		CustomUI.TryCallQuiet("QoL.CreateDriver", CreateWindow, c_DRIVER, true)
	end
	QoL.EnableSubModules()
	return true
end

function QoLComponent:Disable()
	QoL.DisableSubModules()
	return true
end

function QoLComponent:Shutdown()
	QoL.ShutdownSubModules()
end

CustomUI.RegisterComponent("QoL", QoLComponent)
