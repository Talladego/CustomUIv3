----------------------------------------------------------------
-- CustomUI.QoL.AutoPotion — deficit/pressure potion automation
-- Independent of AutoPot / PotionBar. Bag scan + ability text.
----------------------------------------------------------------
if not CustomUI then CustomUI = {} end
CustomUI.QoL = CustomUI.QoL or {}
CustomUI.QoL.AutoPotion = CustomUI.QoL.AutoPotion or {}

local AP = CustomUI.QoL.AutoPotion

local KIND_HEAL = "HEAL"
local KIND_HEAL_RVR = "HEAL_RVR"
local KIND_HOT = "HOT"
local KIND_SHIELD = "SHIELD"
-- Not used for drinking — only tracks shared CD with absorb shields (armor buffs).
local KIND_SHIELD_CD = "SHIELD_CD"
local KIND_AP = "AP"
local KIND_AP_RVR = "AP_RVR"

local PRESSURE_WINDOW = 3.0
local GCD_LENGTH = 1.5
local CONFIRM_TIMEOUT = 1.5
local CHECK_INTERVAL = 0.10
local RECENT_HIT_WINDOW = 1.25
local FLEE_ABILITY_ID = 245
local REZ_ILLNESS_ID = 1497
local ITEM_USE_BONUS_TYPE = 3
local POTION_ITEM_TYPE = (GameData and GameData.ItemTypes and GameData.ItemTypes.POTION) or 31

local c_ALERT_WINDOW = "CustomUIQoLAutoPotionAlert"
local c_ALERT_LABEL = "CustomUIQoLAutoPotionAlertText"
local c_MSG_FADE_IN = 0.35
local c_MSG_DISPLAY = 2.2
local c_MSG_FADE_OUT = 0.8
local c_MSG_LIFE = c_MSG_DISPLAY + c_MSG_FADE_OUT
local c_MSG_COLOR = { r = 120, g = 210, b = 255 }
local c_MSG_FONT = "font_alert_outline_giant"

-- Currency ("RvR") potions: usable anywhere; separate shared CD from crafted.
-- HEAL_RVR / AP_RVR are CD families, not zone gates. (No Captain tier — PotionBar ghost IDs.)
local RVR_UNIQUE_ID = {
	[208251] = KIND_HEAL_RVR, [208252] = KIND_AP_RVR, -- Recruit
	[208261] = KIND_HEAL_RVR, [208262] = KIND_AP_RVR, -- Scout
	[208271] = KIND_HEAL_RVR, [208272] = KIND_AP_RVR, -- Soldier
	[208281] = KIND_HEAL_RVR, [208282] = KIND_AP_RVR, -- Officer
	[208291] = KIND_HEAL_RVR, [208292] = KIND_AP_RVR, -- Officer Reserve
	[208295] = KIND_HEAL_RVR, [208296] = KIND_AP_RVR, -- Conqueror
	[208297] = KIND_HEAL_RVR, [208298] = KIND_AP_RVR, -- Vanquisher
	[208299] = KIND_HEAL_RVR, [208300] = KIND_AP_RVR, -- Triumphant
}

local m_handlersRegistered = false
local m_catalog = {} -- array of candidates
local m_catalogDirty = true
local m_descCache = {} -- abilityRef|iLevel -> { kind, value, duration, abilityId }
local m_gcdRemaining = 0
local m_pressure = { dmg = {}, heal = {}, apSpend = {} } -- {t, amount} samples
local m_lastAp = nil
-- GetComputerTime is whole seconds and wraps at midnight. Use frame seconds
-- for pressure, retry and cooldown deadlines, including sub-second windows.
local m_now = 0
local m_nextCheck = 0
local m_pending = nil -- after SendUseItem, waiting for item CD
local m_misses = {}
local m_groupCdUntil = {} -- shared CD group -> absolute nowTime() when ready
local m_recentPotionAbilityIds = {} -- abilityId -> expire time
local m_lastHpConfirm = nil
local m_rezDirty = true
local m_hasRezIllness = false
local m_groupHasHealer = false
local m_groupHealerDirty = true
local m_fleeAt = nil
local m_conflictHintShown = false
local m_alertTimer = 0
local m_alertFading = false
local m_alertActive = false
local m_apFailUntil = 0
local m_decisionLog = {} -- ring buffer of recent decision traces
local m_decisionLogMax = 40
local m_lastDecisionLogKey = nil
local m_lastDecisionLogAt = 0
local m_lastEvalLogAt = 0
-- Debug probes (must be declared before OnUpdate closes over them).
local m_descOncePending = nil -- { ref=, level= }
local m_debugHotProbePending = false
local m_debugCdSelectPending = false
local runDebugHotProbe -- forward decl; assigned near DebugQueueHotProbe
local runDebugCdSelectProbe -- forward decl

local function getSettings()
	-- EnsureSettings merges every QoL default. The controller already calls
	-- it on enable/settings changes; avoid repeating that work on every hit.
	local qol = CustomUI.Settings and CustomUI.Settings.QoL
	return (qol and qol.autoPotion) or CustomUI.QoL.EnsureSettings().autoPotion
end

local function isFeatureEnabled()
	return getSettings().enabled == true
end

local function narrowString(value)
	if value == nil then
		return ""
	end
	if type(value) == "wstring" and type(WStringToString) == "function" then
		return WStringToString(value) or ""
	end
	return tostring(value)
end

local function decisionLoggingEnabled()
	return getSettings().decisionLog == true
end

local function logDecision(event, detail)
	if not decisionLoggingEnabled() then
		return
	end
	detail = detail or ""
	local line = "[AutoPotion] " .. tostring(event or "?")
	if detail ~= "" then
		line = line .. " | " .. tostring(detail)
	end
	-- Dedupe identical lines within 0.4s (HP/AP events spam CheckAndUse).
	local now = m_now
	if line == m_lastDecisionLogKey and (now - (m_lastDecisionLogAt or 0)) < 0.4 then
		return
	end
	m_lastDecisionLogKey = line
	m_lastDecisionLogAt = now
	m_decisionLog[#m_decisionLog + 1] = { t = now, line = line }
	while #m_decisionLog > m_decisionLogMax do
		table.remove(m_decisionLog, 1)
	end
	if type(LogLuaMessage) == "function" and SystemData and SystemData.UiLogFilters then
		LogLuaMessage("Lua", SystemData.UiLogFilters.DEBUG, towstring(line))
	end
end

local function formatCandidate(entry)
	if not entry then
		return "none"
	end
	return string.format(
		"%s slot=%s uid=%s val=%s name=%s",
		tostring(entry.kind),
		tostring(entry.slotNum),
		tostring(entry.uniqueID),
		tostring(entry.value),
		narrowString(entry.name)
	)
end

local function printUsage(message)
	local s = getSettings()
	if s.chatAnnounce ~= true then
		return
	end
	if CustomUI.QoL and type(CustomUI.QoL.PrintSubFeatureMessage) == "function" then
		CustomUI.QoL.PrintSubFeatureMessage(L"AutoPotion", message)
	elseif type(CustomUI.PrintMessage) == "function" then
		CustomUI.PrintMessage(L"AutoPotion: " .. (type(message) == "wstring" and message or towstring(tostring(message))))
	end
end

local function maybeConflictHint()
	if m_conflictHintShown then
		return
	end
	m_conflictHintShown = true
	if type(AutoPot) == "table" and type(CustomUI.PrintMessage) == "function" then
		CustomUI.PrintMessage(L"AutoPotion: disable the standalone AutoPot addon to avoid double-firing.")
	end
end

----------------------------------------------------------------
-- On-screen alert (RedAlert-style center message)
----------------------------------------------------------------
local function alertWindowReady()
	return type(DoesWindowExist) == "function"
		and DoesWindowExist(c_ALERT_WINDOW)
		and DoesWindowExist(c_ALERT_LABEL)
end

local function ensureAlertWindow()
	if alertWindowReady() then
		return true
	end
	if type(DoesWindowExist) ~= "function" or type(CreateWindow) ~= "function" then
		return false
	end
	if not DoesWindowExist(c_ALERT_WINDOW) then
		CustomUI.TryCallQuiet("QoL.AutoPotion.CreateAlert", CreateWindow, c_ALERT_WINDOW, false)
	end
	return alertWindowReady()
end

local function stopAlert()
	m_alertTimer = 0
	m_alertFading = false
	m_alertActive = false
	if DoesWindowExist(c_ALERT_WINDOW) then
		if type(WindowStopAlphaAnimation) == "function" then
			CustomUI.TryCallQuiet("QoL.AutoPotion.StopAlertAlpha", WindowStopAlphaAnimation, c_ALERT_WINDOW)
		end
		WindowSetShowing(c_ALERT_WINDOW, false)
	end
end

local function showAlert(text)
	if getSettings().screenAlert ~= true then
		return
	end
	if not ensureAlertWindow() then
		return
	end
	local msg = text
	if msg == nil or msg == L"" then
		msg = L"Potion used"
	elseif type(msg) ~= "wstring" and type(towstring) == "function" then
		msg = towstring(tostring(msg))
	end
	LabelSetText(c_ALERT_LABEL, msg)
	if type(LabelSetFont) == "function" then
		local spacing = (WindowUtils and WindowUtils.FONT_DEFAULT_TEXT_LINESPACING) or 20
		LabelSetFont(c_ALERT_LABEL, c_MSG_FONT, spacing)
	end
	if type(LabelSetTextColor) == "function" then
		LabelSetTextColor(c_ALERT_LABEL, c_MSG_COLOR.r, c_MSG_COLOR.g, c_MSG_COLOR.b)
	end
	local animType = Window and Window.AnimationType and Window.AnimationType.SINGLE_NO_RESET
	if animType == nil then
		return
	end
	if type(WindowStopAlphaAnimation) == "function" then
		CustomUI.TryCallQuiet("QoL.AutoPotion.RestartAlertAlpha", WindowStopAlphaAnimation, c_ALERT_WINDOW)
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

local function tickAlert(timePassed)
	if not m_alertActive or type(timePassed) ~= "number" or timePassed <= 0 then
		return
	end
	m_alertTimer = m_alertTimer + timePassed
	local animType = Window and Window.AnimationType and Window.AnimationType.SINGLE_NO_RESET
	if animType == nil then
		stopAlert()
		return
	end
	if m_alertTimer > c_MSG_FADE_IN and m_alertTimer < c_MSG_DISPLAY and m_alertFading then
		m_alertFading = false
	elseif m_alertTimer > c_MSG_DISPLAY and not m_alertFading then
		WindowStartAlphaAnimation(c_ALERT_WINDOW, animType, 1, 0, c_MSG_FADE_OUT, true, 0, 0)
		m_alertFading = true
	elseif m_alertTimer > c_MSG_LIFE and m_alertFading then
		stopAlert()
	end
end

----------------------------------------------------------------
-- Player / context helpers
----------------------------------------------------------------
local function isPlayerDead()
	local p = GameData and GameData.Player
	if not p then
		return true
	end
	if p.isDead == true then
		return true
	end
	local hp = p.hitPoints
	return hp and (tonumber(hp.current) or 0) <= 0
end

local function getHpAp()
	local p = GameData and GameData.Player
	local hp = p and p.hitPoints or {}
	local ap = p and p.actionPoints or {}
	local hpCur = tonumber(hp.current) or 0
	local hpMax = tonumber(hp.maximum) or 0
	local apCur = tonumber(ap.current)
	local apMax = apCur and tonumber(ap.maximum) or 0
	return hpCur, hpMax, apCur or 0, apMax
end

local function isRvrContext()
	local p = GameData and GameData.Player
	if not p then
		return false
	end
	return p.isInRvRLake == true
		or p.rvrZoneFlagged == true
		or p.rvrPermaFlagged == true
		or p.isInScenario == true
		or p.isInCampaignScenario == true
		or p.isInSiege == true
end

local function contextAllows()
	local s = getSettings()
	if isRvrContext() then
		return s.useInRvr == true
	end
	return s.useInPve == true
end

local function updateRezIllness()
	m_hasRezIllness = false
	if type(GetBuffs) ~= "function" or not GameData or not GameData.BuffTargetType then
		m_rezDirty = false
		return
	end
	local effects = GetBuffs(GameData.BuffTargetType.SELF)
	if type(effects) == "table" then
		for _, effect in pairs(effects) do
			if effect and tonumber(effect.abilityId) == REZ_ILLNESS_ID then
				m_hasRezIllness = true
				break
			end
		end
	end
	m_rezDirty = false
end

local function hasRezIllness()
	if m_rezDirty then
		updateRezIllness()
	end
	return m_hasRezIllness
end

local function careerIsHealer(careerLine)
	careerLine = tonumber(careerLine)
	if not careerLine then
		return false
	end
	local Arch = CustomUI.Archetypes
	if type(Arch) == "table" and type(Arch.GetArchetypeForCareerLine) == "function" then
		return Arch.GetArchetypeForCareerLine(careerLine) == Arch.HEAL
	end
	return false
end

local function scanMemberListForHealer(list)
	if type(list) ~= "table" then
		return false
	end
	for _, member in pairs(list) do
		if type(member) == "table" and careerIsHealer(member.careerLine) then
			return true
		end
	end
	return false
end

local function refreshGroupHealer()
	m_groupHasHealer = false
	if type(PartyUtils) == "table" then
		if type(PartyUtils.GetWarbandData) == "function" and type(IsWarBandActive) == "function" and IsWarBandActive() then
			local ok, data = pcall(PartyUtils.GetWarbandData)
			if ok and type(data) == "table" then
				for _, party in pairs(data) do
					if scanMemberListForHealer(party) then
						m_groupHasHealer = true
						break
					end
				end
			end
		elseif type(PartyUtils.GetPartyData) == "function" then
			local ok, data = pcall(PartyUtils.GetPartyData)
			if ok and scanMemberListForHealer(data) then
				m_groupHasHealer = true
			end
		end
	elseif type(GetGroupData) == "function" then
		local ok, data = pcall(GetGroupData)
		if ok and scanMemberListForHealer(data) then
			m_groupHasHealer = true
		end
	end
	m_groupHealerDirty = false
end

local function groupHasHealer()
	if m_groupHealerDirty then
		refreshGroupHealer()
	end
	return m_groupHasHealer
end

----------------------------------------------------------------
-- Pressure window
----------------------------------------------------------------
local function nowTime()
	return m_now
end

local function pruneSamples(list, cutoff)
	local write = 1
	for i = 1, #list do
		local s = list[i]
		if s and s.t >= cutoff then
			list[write] = s
			write = write + 1
		end
	end
	for i = write, #list do
		list[i] = nil
	end
end

local function sumSamples(list)
	local total = 0
	for i = 1, #list do
		total = total + (list[i].amount or 0)
	end
	return total
end

local function pushSample(list, amount)
	amount = tonumber(amount) or 0
	if amount <= 0 then
		return
	end
	local t = nowTime()
	list[#list + 1] = { t = t, amount = amount }
	pruneSamples(list, t - PRESSURE_WINDOW)
end

local function pressureTotals()
	local t = nowTime()
	pruneSamples(m_pressure.dmg, t - PRESSURE_WINDOW)
	pruneSamples(m_pressure.heal, t - PRESSURE_WINDOW)
	pruneSamples(m_pressure.apSpend, t - PRESSURE_WINDOW)
	return sumSamples(m_pressure.dmg), sumSamples(m_pressure.heal), sumSamples(m_pressure.apSpend)
end

----------------------------------------------------------------
-- Classification
----------------------------------------------------------------
local function extractNumbers(text, count)
	count = count or 1
	local results = {}
	local pos = 1
	for i = 1, count do
		local x, y = string.find(text, "%d+", pos)
		if not x then
			return unpack(results)
		end
		results[i] = tonumber(string.sub(text, x, y))
		pos = y + 1
	end
	return unpack(results)
end

local function classifyDescription(desc)
	if type(desc) ~= "string" or desc == "" then
		return nil
	end
	-- Tooltips sometimes prefix with "Use: "; GetAbilityDesc usually does not.
	desc = string.gsub(desc, "^[Uu][Ss][Ee]:%s*", "")
	-- Stat / resistance hour-buffs (Power, typed Aversion, unguents, …).
	if string.find(desc, "Increases ") and string.find(desc, " for %d+ minutes") then
		return nil
	end
	local kind, value, duration
	local lower = string.lower(desc)

	if string.find(lower, "instantly restores %d+") then
		value = extractNumbers(desc, 1)
		if string.find(lower, "action points", 1, true) then
			kind = KIND_AP
		elseif string.find(lower, "health", 1, true) then
			kind = KIND_HEAL
		end
	elseif string.find(lower, "heals for %d+ every %d+ seconds, for %d+ seconds") then
		local tick, period, dur = extractNumbers(desc, 3)
		if tick and period and dur and period > 0 then
			value = tick * (dur / period)
			duration = dur
			kind = KIND_HOT
		end
	elseif string.find(lower, "gradually restores %d+ health over %d+ seconds") then
		value, duration = extractNumbers(desc, 2)
		kind = KIND_HOT
	elseif string.find(lower, "gradually restores %d+ action points over %d+ seconds") then
		value, duration = extractNumbers(desc, 2)
		kind = KIND_AP -- treat gradual AP as AP kind with duration
	elseif string.find(lower, "absorbs %d+ damage over the next %d+ seconds") then
		value, duration = extractNumbers(desc, 2)
		kind = KIND_SHIELD
	elseif string.find(lower, "absorb up to %d+ damage") then
		local a, b = extractNumbers(desc, 2)
		-- Aversion: "for up to X seconds which will absorb up to Y damage"
		if b then
			duration = a
			value = b
		else
			value = a
		end
		kind = KIND_SHIELD
	elseif string.find(lower, "magical barrier") and string.find(lower, "absorb") then
		-- Fallback shield wording if number order/punctuation varies slightly.
		local a, b = extractNumbers(desc, 2)
		if b then
			duration = a
			value = b
			kind = KIND_SHIELD
		elseif a then
			value = a
			kind = KIND_SHIELD
		end
	end

	if not kind or not value or value <= 0 then
		return nil
	end
	return kind, value, duration or 0
end

-- Stat / utility buffs that must never be treated as Heal/HoT/AP/Shield.
local function isIgnoredBuffPotionName(name)
	name = string.lower(name or "")
	if name == "" then
		return false
	end
	if string.find(name, "volatile", 1, true)
		or string.find(name, "unguent", 1, true)
		or string.find(name, "liniment", 1, true)
		or string.find(name, "acclaim", 1, true)
		or string.find(name, "renown", 1, true) then
		return true
	end
	-- "Potion of Power" family = Strength (or similar) duration buff, NOT AP.
	if string.find(name, "potion of power", 1, true)
		or string.find(name, "elixir of power", 1, true) then
		return true
	end
	-- Typed Aversion = resistance hour-buffs (Corporeal/Elemental/Spirit), not absorb shields.
	if string.find(name, "corporeal aversion", 1, true)
		or string.find(name, "elemental aversion", 1, true)
		or string.find(name, "spirit aversion", 1, true) then
		return true
	end
	-- Armor / toughness hour-buffs share the shield potion CD family — never auto-drink.
	if string.find(name, "potion of armor", 1, true)
		or string.find(name, "elixir of armor", 1, true)
		or string.find(name, "draught of armor", 1, true)
		or string.find(name, "potion of toughness", 1, true)
		or string.find(name, "elixir of toughness", 1, true) then
		return true
	end
	return false
end

-- Armor-stat buffs share engine CD with absorb shields; track for group CD only.
local function isShieldCdSiblingName(name)
	name = string.lower(name or "")
	if name == "" then
		return false
	end
	if string.find(name, "potion of armor", 1, true)
		or string.find(name, "elixir of armor", 1, true)
		or string.find(name, "draught of armor", 1, true)
		or string.find(name, "potion of toughness", 1, true)
		or string.find(name, "elixir of toughness", 1, true) then
		return true
	end
	return false
end

-- Last-resort when ability text is empty/unavailable (WarEmu often has empty potion descs).
-- Uses name families seen in waremu-craft + live bags; strength scaled by iLevel for best-fit.
local function classifyByNameFallback(name, iLevel)
	name = string.lower(name or "")
	if name == "" or isIgnoredBuffPotionName(name) then
		return nil
	end
	local lvl = tonumber(iLevel) or 40
	-- HoT: tooltip-calibrated (Lasting i40 = 3600/18s; Potent Lasting i50 = 4392/12s).
	if string.find(name, "lasting elixir of recovery", 1, true)
		or string.find(name, "elixir of recovery", 1, true)
		or string.find(name, "elixir of soothing", 1, true)
		or string.find(name, "lasting elixir of healing", 1, true) then
		local potent = string.find(name, "potent", 1, true) ~= nil
		local dur = potent and 12 or 18
		local val
		if potent then
			-- 3600 @ 40 → 4392 @ 50 (live tooltip), linear in iLevel.
			val = math.floor(3600 + (lvl - 40) * 79.2)
		else
			val = math.floor(3600 * (lvl / 40))
		end
		if val < 1 then
			val = 1
		end
		return KIND_HOT, val, dur
	end
	-- Instant heal: tooltip Draught of Recovery i40=1500; Potent i50=2748.
	if string.find(name, "draught of recovery", 1, true)
		or string.find(name, "draught of healing", 1, true)
		or string.find(name, "healing draught", 1, true)
		or string.find(name, "potion of aid", 1, true)
		or string.find(name, "healing elixir", 1, true)
		or string.find(name, "elixir of rejuvenation", 1, true) then
		local potent = string.find(name, "potent", 1, true) ~= nil
		local val
		if potent then
			val = math.floor(1500 + (lvl - 40) * 124.8)
		else
			val = math.floor(1500 * (lvl / 40))
		end
		if val < 1 then
			val = 1
		end
		return KIND_HEAL, val, 0
	end
	-- AP: tooltip Rejuvenating Draught i40=120; Potent i50=183. Never generic "power".
	if string.find(name, "rejuvenating draught", 1, true)
		or string.find(name, "quickening", 1, true)
		or string.find(name, "warming potion", 1, true)
		or string.find(name, "stimulant", 1, true)
		or string.find(name, "adrenaline", 1, true)
		or string.find(name, "alacritious", 1, true) then
		local potent = string.find(name, "potent", 1, true) ~= nil
		local val
		if potent then
			val = math.floor(120 + (lvl - 40) * 6.3)
		else
			val = math.max(1, math.floor(120 * (lvl / 40)))
		end
		return KIND_AP, val, 0
	end
	-- Absorb shield: plain Aversion (not Corporeal/Elemental/Spirit — those are buffs).
	if string.find(name, "aversion", 1, true)
		or string.find(name, "barrier", 1, true)
		or string.find(name, "bulwark potion", 1, true) then
		local potent = string.find(name, "potent", 1, true) ~= nil
		local fleeting = string.find(name, "fleeting", 1, true) ~= nil
		local lasting = string.find(name, "lasting", 1, true) ~= nil
		local dur = fleeting and 5 or (lasting and 30 or 15)
		-- Live AH: i40 absorb 1875; Potent i50 absorb 2290.
		local val = potent and math.floor(1875 + (lvl - 40) * 41.5) or math.floor(1875 * (lvl / 40))
		if val < 1 then
			val = 1
		end
		return KIND_SHIELD, val, dur
	end
	return nil
end

local function cacheKey(abilityRef, iLevel)
	return tostring(abilityRef) .. "|" .. tostring(iLevel or 0)
end

local function classifyItem(itemData)
	if type(itemData) ~= "table" then
		return nil
	end
	local uid = tonumber(itemData.uniqueID) or 0
	local bonus = itemData.bonus and itemData.bonus[1]
	if not bonus or tonumber(bonus.type) ~= ITEM_USE_BONUS_TYPE then
		return nil
	end
	local abilityRef = bonus.reference
	local iLevel = itemData.iLevel or itemData.level or 1
	-- Currency pots share abilityRef+iLevel with crafted (e.g. 7872|40). Keep CD
	-- families distinct by including the RvR kind in the desc cache key.
	local rvrKind = RVR_UNIQUE_ID[uid]
	local key = cacheKey(abilityRef, iLevel) .. (rvrKind and ("|" .. rvrKind) or "")
	local cached = m_descCache[key]
	-- false = known non-combat / ignore; never re-query (GetAbilityDescription can hang).
	if cached == false then
		return nil
	end
	if cached then
		return cached
	end

	local kind, value, duration
	local itemName = narrowString(itemData.name)
	if isIgnoredBuffPotionName(itemName) then
		m_descCache[key] = false
		return nil
	end
	-- Prefer Use text the same way tooltips do: GetAbilityDesc(ref, iLevel).
	-- Same call from /script often hangs; catalog rebuild is OnUpdate/UI-event
	-- driven (proven safe for Potent iLevel 50). Name families are fallback only.
	local desc = ""
	if abilityRef and type(GetAbilityDesc) == "function" then
		local ok, wdesc = pcall(GetAbilityDesc, abilityRef, tonumber(iLevel) or 40)
		if ok and wdesc then
			desc = narrowString(wdesc)
			if string.find(desc, "Increases ") and string.find(desc, " for %d+ minutes") then
				m_descCache[key] = false
				return nil
			end
			kind, value, duration = classifyDescription(desc)
		end
	end
	if not kind then
		kind, value, duration = classifyByNameFallback(itemName, iLevel)
	end
	if rvrKind and not kind then
		kind = rvrKind
		value = extractNumbers(desc, 1) or math.max(1, (tonumber(iLevel) or 40) * 20)
		duration = 0
	elseif rvrKind and kind then
		-- Prefer parsed numbers; tag currency CD family (usable in PvE and RvR).
		if kind == KIND_HEAL then
			kind = KIND_HEAL_RVR
		elseif kind == KIND_AP then
			kind = KIND_AP_RVR
		end
	end

	if not kind then
		m_descCache[key] = false
		return nil
	end

	local entry = {
		kind = kind,
		value = value or 0,
		duration = duration or 0,
		abilityId = tonumber(abilityRef),
	}
	m_descCache[key] = entry
	return entry
end

local function getItemCooldownInfo(itemData)
	local left, total = 0, 0
	if type(EA_Window_Backpack) == "table" and type(EA_Window_Backpack.GetItemCooldownTimers) == "function" then
		local ok, cdLeft, cdTotal = pcall(EA_Window_Backpack.GetItemCooldownTimers, itemData)
		if ok then
			left = tonumber(cdLeft) or 0
			total = tonumber(cdTotal) or 0
			if left > 0 or total > 0 then
				return left, total
			end
		end
	end
	if type(itemData) == "table" and type(itemData.bonus) == "table" then
		for _, b in pairs(itemData.bonus) do
			if b and (b.type == ITEM_USE_BONUS_TYPE or b.type == (GameDefs and GameDefs.ITEMBONUS_USE)) then
				left = tonumber(b.cooldownTimeLeft) or 0
				total = tonumber(b.totalCooldownTime) or 0
				return left, total
			end
		end
	end
	return 0, 0
end

local function getItemCooldownLeft(itemData)
	local left = getItemCooldownInfo(itemData)
	return left or 0
end

-- Shared CD families (AutoPot-compatible):
-- crafted Heal+HoT → HEAL_STANDARD; currency heal → HEAL_RVR (independent, usable anywhere);
-- crafted AP → AP; currency AP → AP_RVR; Shield separate.
local function cooldownGroup(kind)
	if kind == KIND_HEAL or kind == KIND_HOT then
		return "HEAL_STANDARD"
	elseif kind == KIND_HEAL_RVR then
		return "HEAL_RVR"
	elseif kind == KIND_SHIELD or kind == KIND_SHIELD_CD then
		-- Absorb shields + armor/toughness buffs share one engine CD family.
		return "SHIELD"
	elseif kind == KIND_AP then
		return "AP"
	elseif kind == KIND_AP_RVR then
		return "AP_RVR"
	end
	return nil
end

local function armGroupCooldown(group, dur)
	local untilAt = nowTime() + dur
	local prev = m_groupCdUntil[group] or 0
	if untilAt > prev then
		m_groupCdUntil[group] = untilAt
		logDecision("group_cd", string.format("group=%s dur=%.1f", group, dur))
	end
end

local function softGroupRemaining(group)
	group = tostring(group or "")
	if group == "" then
		return 0
	end
	local untilAt = m_groupCdUntil[group]
	if not untilAt then
		return 0
	end
	local left = untilAt - nowTime()
	if left <= 0 then
		m_groupCdUntil[group] = nil
		return 0
	end
	return left
end

-- Engine/item CD only (ignores our short soft-lock). Used to confirm a real use.
local function engineGroupCooldownRemaining(group, data)
	group = tostring(group or "")
	if group == "" or not data then
		return 0
	end
	local best = 0
	for i = 1, #m_catalog do
		local e = m_catalog[i]
		local item = data[e.slotNum]
		if e.cdGroup == group and item and tonumber(item.uniqueID) == e.uniqueID then
			best = math.max(best, getItemCooldownLeft(item))
		end
	end
	return best
end

local function itemUsableByPlayer(itemData)
	local p = GameData and GameData.Player
	if not p then
		return false
	end
	local battleLevel = tonumber(p.battleLevel) or tonumber(p.level) or 0
	local itemLevel = tonumber(itemData.level) or 0
	if itemLevel > battleLevel then
		return false
	end
	local renownReq = tonumber(itemData.renown) or 0
	local renownRank = 0
	if p.Renown and p.Renown.curRank then
		renownRank = tonumber(p.Renown.curRank) or 0
	end
	if renownReq > renownRank then
		return false
	end
	return true
end

local function getInventoryData()
	-- Prefer GetInventoryItemData (same as RoRBridge dump_bags). DataUtils.GetItems
	-- can stall or return stale data from /script and some OnUpdate edges.
	if type(GetInventoryItemData) == "function" then
		local ok, data = pcall(GetInventoryItemData)
		if ok and type(data) == "table" then
			return data
		end
	end
	if type(GameData) == "table" and type(GameData.Player) == "table" then
		GameData.Player.itemsDirty = true
	end
	if type(DataUtils) == "table" and type(DataUtils.GetItems) == "function" then
		local ok, data = pcall(DataUtils.GetItems)
		if ok and type(data) == "table" then
			return data
		end
	end
	return nil
end

local function rebuildCatalog(data)
	CustomUI.Perf.Begin("AP.Catalog")
	m_catalog = {}
	data = data or getInventoryData()
	-- Loading/zone changes can return an empty snapshot before bags populate.
	if type(data) ~= "table" or next(data) == nil then
		m_catalogDirty = true
		CustomUI.Perf.End("AP.Catalog")
		return
	end
	for slot, itemData in pairs(data) do
		local slotNum = tonumber(slot)
		if slotNum and type(itemData) == "table" and tonumber(itemData.type) == POTION_ITEM_TYPE
			and (tonumber(itemData.uniqueID) or 0) > 0 then
			if itemUsableByPlayer(itemData) then
				local cls = classifyItem(itemData)
				-- Armor/toughness buffs: not drinkable, but share shield CD — track for blockers.
				if (not cls or cls == false) and isShieldCdSiblingName(narrowString(itemData.name)) then
					cls = { kind = KIND_SHIELD_CD, value = 0, duration = 0, abilityId = nil }
				end
				if cls and cls ~= false then
					local cdLeft = getItemCooldownLeft(itemData)
					m_catalog[#m_catalog + 1] = {
						slotNum = slotNum,
						uniqueID = tonumber(itemData.uniqueID),
						name = itemData.name,
						iconNum = tonumber(itemData.iconNum) or 0,
						kind = cls.kind,
						value = cls.value,
						duration = cls.duration,
						abilityId = cls.abilityId,
						cooldownLeft = cdLeft,
						stackCount = tonumber(itemData.stackCount) or 1,
						cdGroup = cooldownGroup(cls.kind),
					}
				end
			end
		end
	end
	m_catalogDirty = false
	CustomUI.Perf.End("AP.Catalog")
end

local function ensureCatalog(data)
	-- Bag sorting can move a stack before the slot event arrives.
	if data and not m_catalogDirty then
		for i = 1, #m_catalog do
			local e = m_catalog[i]
			local item = data[e.slotNum]
			if not item or tonumber(item.uniqueID) ~= e.uniqueID then
				m_catalogDirty = true
				break
			end
		end
	end
	if m_catalogDirty then
		rebuildCatalog(data)
	end
end

local function kindCategory(kind)
	if kind == KIND_HEAL or kind == KIND_HEAL_RVR then
		return "heal"
	elseif kind == KIND_HOT then
		return "hot"
	elseif kind == KIND_SHIELD then
		return "shield"
	elseif kind == KIND_AP or kind == KIND_AP_RVR then
		return "ap"
	end
	return nil
end

local function categoryEnabled(kind, s)
	if kind == KIND_SHIELD_CD then
		return false -- CD sibling only; never selected for use
	end
	local cat = kindCategory(kind)
	if cat == "heal" then
		return s.useHeal ~= false
	elseif cat == "hot" then
		return s.useHot ~= false
	elseif cat == "shield" then
		return s.useShield ~= false
	elseif cat == "ap" then
		return s.useAp ~= false
	end
	return false
end

local function readyCandidates(kindFilter, data)
	data = data or getInventoryData()
	if not data then
		return {}, {}
	end
	ensureCatalog(data)
	local settings = getSettings()
	local blockedGroups = {}
	-- Soft + live shared CD: if any member of a group is cooling down, block the group.
	for i = 1, #m_catalog do
		local e = m_catalog[i]
		local item = data[e.slotNum]
		if item and tonumber(item.uniqueID) == e.uniqueID then
			e.cooldownLeft = getItemCooldownLeft(item)
			local remaining = math.max(e.cooldownLeft, softGroupRemaining(e.cdGroup))
			if remaining > (blockedGroups[e.cdGroup] or 0) then
				blockedGroups[e.cdGroup] = remaining
			end
		end
	end
	local ready = {}
	for i = 1, #m_catalog do
		local e = m_catalog[i]
		local item = data[e.slotNum]
		if not blockedGroups[e.cdGroup] and (not kindFilter or kindFilter[e.kind])
			and categoryEnabled(e.kind, settings) and item and tonumber(item.uniqueID) == e.uniqueID
			and (tonumber(item.stackCount) or 1) > 0 and itemUsableByPlayer(item) then
			ready[#ready + 1] = e
		end
	end
	return ready, blockedGroups
end

local function bestFit(candidates, deficit, preferAtLeast)
	if not candidates or #candidates == 0 then
		return nil
	end
	deficit = math.max(0, tonumber(deficit) or 0)
	local best, bestScore = nil, nil
	for i = 1, #candidates do
		local c = candidates[i]
		local v = tonumber(c.value) or 0
		local score
		if preferAtLeast and v >= deficit then
			score = (v - deficit) -- smaller overshoot better
		else
			score = math.abs(v - deficit) + (preferAtLeast and 100000 or 0)
		end
		if bestScore == nil or score < bestScore then
			bestScore = score
			best = c
		end
	end
	return best
end

-- HoT: calm matches total heal to deficit; under pressure prefer higher HPS (Potent).
local function bestFitHot(candidates, deficit, preferFast)
	if not candidates or #candidates == 0 then
		return nil
	end
	deficit = math.max(0, tonumber(deficit) or 0)
	local best, bestScore = nil, nil
	for i = 1, #candidates do
		local c = candidates[i]
		local v = tonumber(c.value) or 0
		local dur = tonumber(c.duration) or 0
		local hps = (dur > 0) and (v / dur) or v
		local score
		if preferFast then
			-- Time to deliver the needed heal (capped by pot duration).
			local deliver = math.min(deficit, v)
			score = (hps > 0) and (deliver / hps) or 9999
			-- Tiny tie-break: prefer covering more of the hole.
			score = score - (math.min(v, deficit) * 0.0001)
		else
			score = math.abs(v - deficit) + (hps * 0.05)
		end
		if bestScore == nil or score < bestScore then
			bestScore = score
			best = c
		end
	end
	return best
end

----------------------------------------------------------------
-- GCD
----------------------------------------------------------------
local function armGcd(seconds)
	local dur = tonumber(seconds) or GCD_LENGTH
	if dur > m_gcdRemaining then
		m_gcdRemaining = dur
	end
end

local function syncGcdFromHotbar()
	if type(GetHotbarCooldown) ~= "function" then
		return
	end
	-- Sample a few early ability slots; adopt longer GCD-like remaining.
	for slot = 1, 20 do
		local ok, rem, maxCd = pcall(GetHotbarCooldown, slot)
		if ok and type(rem) == "number" and type(maxCd) == "number" then
			if maxCd > 1.2 and maxCd < 1.8 and rem > m_gcdRemaining then
				m_gcdRemaining = rem
			end
		end
	end
end

----------------------------------------------------------------
-- Use / confirm
----------------------------------------------------------------
local function clearPending()
	m_pending = nil
end

local function kindLabel(kind)
	if kind == KIND_HEAL or kind == KIND_HEAL_RVR then
		return L"Heal"
	elseif kind == KIND_HOT then
		return L"HoT"
	elseif kind == KIND_SHIELD then
		return L"Shield"
	elseif kind == KIND_AP or kind == KIND_AP_RVR then
		return L"AP"
	end
	return L"Potion"
end

local function resolveEntryIconNum(entry)
	local iconNum = tonumber(entry and entry.iconNum) or 0
	if iconNum > 0 then
		return iconNum
	end
	local slotNum = entry and entry.slotNum
	if not slotNum then
		return 0
	end
	local data = getInventoryData()
	local item = data and data[slotNum]
	return tonumber(item and item.iconNum) or 0
end

-- RoR Label / chat markup: <iconNNNN> renders the item/ability atlas icon.
local function iconMarkup(iconNum)
	iconNum = tonumber(iconNum) or 0
	if iconNum <= 0 then
		return L""
	end
	return L"<icon" .. towstring(iconNum) .. L"> "
end

local function announceSuccess(entry)
	local name = narrowString(entry and entry.name)
	local label = kindLabel(entry and entry.kind)
	local text
	if name ~= "" then
		text = towstring(name)
	else
		text = label .. L" potion"
	end
	local withIcon = iconMarkup(resolveEntryIconNum(entry)) .. text
	showAlert(withIcon)
	printUsage(L"used " .. withIcon)
end

local function markPotionAbility(abilityId)
	abilityId = tonumber(abilityId)
	if not abilityId then
		return
	end
	m_recentPotionAbilityIds[abilityId] = nowTime() + PRESSURE_WINDOW + 1
end

local function isRecentPotionHeal(abilityId)
	abilityId = tonumber(abilityId)
	if not abilityId then
		return false
	end
	local exp = m_recentPotionAbilityIds[abilityId]
	if not exp then
		return false
	end
	if nowTime() > exp then
		m_recentPotionAbilityIds[abilityId] = nil
		return false
	end
	return true
end

local function fireSlot(entry, reason, data)
	local item = data[entry.slotNum]
	if not item or tonumber(item.uniqueID) ~= entry.uniqueID or type(SendUseItem) ~= "function" then
		return
	end
	local hpCur, hpMax, apCur, apMax = getHpAp()
	local _, healNow = pressureTotals()
	m_pending = {
		entry = entry,
		at = m_now,
		nextPoll = m_now,
		hpAtFire = hpCur,
		apAtFire = apCur,
		healAtFire = healNow,
	}
	logDecision("fire", string.format("why=%s hp=%d/%d ap=%d/%d %s",
		reason, hpCur, hpMax, apCur, apMax, formatCandidate(entry)))
	SendUseItem(GameData.ItemLocs.INVENTORY, entry.slotNum, 0, 0, 0)
end

-- Fallback when inventory CD is slow: HP/AP/heal-pressure jumped after fire.
local function effectLooksSuccessful(pending)
	if not pending or not pending.entry then
		return false, nil
	end
	local entry = pending.entry
	local cat = kindCategory(entry.kind)
	local hpCur, hpMax, apCur = getHpAp()
	if cat == "heal" or cat == "hot" then
		local gained = hpCur - (tonumber(pending.hpAtFire) or hpCur)
		local minGain = math.max(80, math.min((tonumber(entry.value) or 0) * 0.2, (hpMax or 0) * 0.08))
		if gained >= minGain then
			return true, "hp_gain"
		end
		local _, healNow = pressureTotals()
		local healDelta = healNow - (tonumber(pending.healAtFire) or 0)
		if healDelta >= math.max(120, (tonumber(entry.value) or 0) * 0.2) then
			return true, "heal_pressure"
		end
	elseif cat == "ap" then
		local gained = apCur - (tonumber(pending.apAtFire) or apCur)
		if gained >= math.max(15, (tonumber(entry.value) or 0) * 0.2) then
			return true, "ap_gain"
		end
	end
	return false, nil
end

local function confirmPending(entry, group, cd)
	-- A late inventory update must not start a second full GCD.
	armGcd(GCD_LENGTH - (m_now - m_pending.at))
	armGroupCooldown(group, cd)
	m_misses[group] = nil
	markPotionAbility(entry.abilityId)
	local cat = kindCategory(entry and entry.kind)
	if cat == "heal" or cat == "hot" or cat == "shield" then
		m_lastHpConfirm = m_now
		-- A small hit after the dose must not re-use the preceding burst to
		-- spend a second family. Critical HP still qualifies by itself.
		m_pressure.dmg = {}
		m_pressure.heal = {}
	elseif cat == "ap" then
		m_pressure.apSpend = {}
		m_apFailUntil = 0
		m_fleeAt = nil
	end
	logDecision("confirm", string.format("how=engine_cd cd=%.1f %s", cd, formatCandidate(entry)))
	m_catalogDirty = true
	clearPending()
	announceSuccess(entry)
end

local function tickPending()
	local pending = m_pending
	if not pending or m_now < pending.nextPoll then
		return
	end
	if isPlayerDead() then
		logDecision("abort", "died while pending")
		clearPending()
		return
	end
	pending.nextPoll = m_now + 0.05
	local entry = pending.entry
	local group = entry.cdGroup
	local data = getInventoryData()
	-- A different item in the old slot is not evidence of a successful drink.
	if data then
		ensureCatalog(data)
	end
	local cd = engineGroupCooldownRemaining(group, data)
	if cd > 0 then
		confirmPending(entry, group, cd)
		return
	end

	if not pending.hint then
		local _, hint = effectLooksSuccessful(pending)
		pending.hint = hint
	end
	if m_now - pending.at < CONFIRM_TIMEOUT then
		return
	end
	-- HP gains can be external heals. Give only this family grace for a late
	-- mirror. Never resend the old slot or let an AP miss hold up a heal.
	if pending.hint then
		armGroupCooldown(group, 2)
	elseif m_misses[group] and m_now - m_misses[group] < 6 then
		armGroupCooldown(group, 3)
	else
		m_misses[group] = m_now
	end
	logDecision("abort", "no cooldown: " .. (pending.hint or "timeout") .. " " .. formatCandidate(entry))
	clearPending()
	m_nextCheck = 0
end

----------------------------------------------------------------
-- Decision
----------------------------------------------------------------
local function isCritical(hpCur, hpMax, dmg, heal)
	if hpMax <= 0 then
		return false
	end
	local deficit = hpMax - hpCur
	local net = dmg - heal
	local frac = deficit / hpMax
	-- Would not survive another pressure window of net damage
	if frac >= 0.20 and net > 0 and hpCur <= net * 1.05 then
		return true
	end
	if frac >= 0.55 and net > 0 then
		return true
	end
	if frac >= 0.60 then
		return true
	end
	return false
end

-- Reserve the three-minute heal family for a real deficit. A burst can
-- justify acting earlier, but only while damage is fresh and outpacing heals.
local function hpNeed(critical, conserve, dmg, heal, missing, maxHp)
	local lastHit = m_pressure.dmg[#m_pressure.dmg]
	local underAttack = lastHit ~= nil and m_now - lastHit.t <= RECENT_HIT_WINDOW
	if critical then
		return "critical", underAttack
	end
	if conserve or missing < maxHp * 0.25 then
		return nil
	end
	if m_lastHpConfirm and m_now - m_lastHpConfirm < PRESSURE_WINDOW
		and (not underAttack or lastHit.t <= m_lastHpConfirm) then
		return nil
	end
	local net = dmg - heal
	if underAttack and net >= maxHp * 0.12 then
		return "burst", true
	end
	if missing >= maxHp * 0.45 and (heal < maxHp * 0.05 or net >= maxHp * 0.05) then
		return "low", underAttack
	end
	if underAttack and missing >= maxHp * 0.35 and net >= maxHp * 0.05 then
		return "sustained", true
	end
	return nil
end

local function pickHpAction(ready, need, underAttack, deficit, dmg)
	local heals, hots, shields = {}, {}, {}
	for i = 1, #ready do
		local e = ready[i]
		local cat = kindCategory(e.kind)
		if cat == "heal" then
			heals[#heals + 1] = e
		elseif cat == "hot" then
			hots[#hots + 1] = e
		elseif cat == "shield" and underAttack then
			shields[#shields + 1] = e
		end
	end
	local urgent = need == "critical" or need == "burst"
	local instant = bestFit(heals, deficit, urgent)
	local shield = bestFit(shields, dmg, true)
	local hot = bestFitHot(hots, deficit, urgent)
	if need == "sustained" and hot then
		return hot
	end
	if need == "burst" and shield and (not instant or shield.value >= instant.value) then
		return shield
	end
	return instant or shield or hot
end

local function hasRecentApFail()
	local now = nowTime()
	return m_apFailUntil > now
end

local function noteApAbilityFail(msg)
	m_apFailUntil = nowTime() + PRESSURE_WINDOW
	logDecision("ap_fail", msg or "ability error: low AP")
end

local function apNeed(s, apCur, apMax, spent)
	if s.useAp == false or apMax <= 0 or apCur < 0 then
		return nil
	end
	if m_fleeAt and s.fleeOverride ~= false then
		if m_now < m_fleeAt then
			return nil
		end
		if m_now - m_fleeAt <= PRESSURE_WINDOW and apCur <= apMax * 0.35 then
			return "flee"
		end
		m_fleeAt = nil
	end
	if apCur > apMax * 0.35 then
		m_apFailUntil = 0
		return nil
	end
	if hasRecentApFail() then
		return "ap_fail"
	end
	if apCur <= apMax * 0.15 and spent > 0 then
		return "ap"
	end
	return nil
end

-- Queue a check, never an item. Coalesce events until OnUpdate, when the HP,
-- combat text and bag updates for the frame are available together.
function AP.CheckAndUse()
	m_nextCheck = 0
end

local function decide()
	local s = getSettings()
	if isPlayerDead() or (s.combatOnly ~= false and not GameData.Player.inCombat)
		or not contextAllows() or hasRezIllness() then
		m_fleeAt = nil
		return
	end
	local hpCur, hpMax, apCur, apMax = getHpAp()
	if hpMax <= 0 then
		return
	end
	local dmg, heal, apSpend = pressureTotals()
	local hpDeficit = hpMax - hpCur
	local critical = isCritical(hpCur, hpMax, dmg, heal)
	local conserve = not isRvrContext() and s.pveConserveWithHealer ~= false and groupHasHealer()
	local hpReason, underAttack = hpNeed(critical, conserve, dmg, heal, hpDeficit, hpMax)
	local apReason = apNeed(s, apCur, apMax, apSpend)
	if not hpReason and not apReason then
		return
	end

	-- A cast can start before its event arrives. Never fire at the trailing
	-- edge of a GCD; retry the decision on the first fully clear frame.
	syncGcdFromHotbar()
	if m_gcdRemaining > 0 then
		m_nextCheck = 0
		return
	end
	local data = getInventoryData()
	if not data then
		return
	end
	local ready, blocked = readyCandidates(nil, data)
	local pick = hpReason and pickHpAction(ready, hpReason, underAttack, hpDeficit, dmg)
	if pick then
		fireSlot(pick, hpReason, data)
		return
	end
	if apReason and (not critical or apReason == "ap_fail" or apReason == "flee") then
		local pots = {}
		for i = 1, #ready do
			if kindCategory(ready[i].kind) == "ap" then
				pots[#pots + 1] = ready[i]
			end
		end
		pick = bestFit(pots, apMax - apCur, true)
		if pick then
			-- Keep the original short deadline until confirmed, not just sent.
			fireSlot(pick, apReason, data)
			return
		end
	end
	if s.decisionLog and m_now - m_lastEvalLogAt >= 0.5 then
		m_lastEvalLogAt = m_now
		local cooldowns = {}
		for group, remaining in pairs(blocked) do
			cooldowns[#cooldowns + 1] = string.format("%s:%.1f", group, remaining)
		end
		logDecision("idle", string.format("why=%s hp=%d/%d dmg=%.0f heal=%.0f ap=%d/%d ready=%d blocked=%s",
			hpReason or apReason, hpCur, hpMax, dmg, heal, apCur, apMax, #ready, table.concat(cooldowns, ",")))
	end
end

local function resetPressure()
	m_fleeAt = nil
	m_apFailUntil = 0
	m_lastAp = nil
	m_lastHpConfirm = nil
	m_pressure = { dmg = {}, heal = {}, apSpend = {} }
end

----------------------------------------------------------------
-- Events
----------------------------------------------------------------
function AP.OnCombatEvent(hitTargetObjectNumber, hitAmount, textType, abilityId)
	if not isFeatureEnabled() then
		return
	end
	local wid = GameData and GameData.Player and GameData.Player.worldObjNum
	if wid == nil or hitTargetObjectNumber ~= wid then
		return
	end
	local C = GameData and GameData.CombatEvent
	if type(C) == "table" then
		local t = textType
		if t ~= C.HIT and t ~= C.ABILITY_HIT and t ~= C.CRITICAL and t ~= C.ABILITY_CRITICAL then
			return
		end
	end
	local amt = tonumber(hitAmount)
	if amt == nil or amt ~= amt or amt == 0 then
		return
	end
	if amt > 0 then
		if not isRecentPotionHeal(abilityId) then
			pushSample(m_pressure.heal, amt)
		end
	else
		pushSample(m_pressure.dmg, -amt)
	end
	AP.CheckAndUse()
end

function AP.OnBeginCast(abilityId)
	armGcd()
	abilityId = tonumber(abilityId)
	if not isFeatureEnabled() then
		return
	end
	if abilityId ~= FLEE_ABILITY_ID then
		return
	end
	local s = getSettings()
	if s.fleeOverride == false or s.useAp == false then
		return
	end
	if not contextAllows() then
		return
	end
	m_fleeAt = m_now + 0.5 + GCD_LENGTH
	logDecision("flee", "cast detected; recheck AP after GCD")
end

local function chatTextLooksLikeLowAp(text)
	text = string.lower(narrowString(text))
	if text == "" then
		return false
	end
	-- English ability-error lines when a cast is rejected for AP.
	return string.find(text, "not enough ap", 1, true) ~= nil
		or (string.find(text, "action point", 1, true) ~= nil
			and (string.find(text, "not enough", 1, true) ~= nil
				or string.find(text, "insufficient", 1, true) ~= nil
				or string.find(text, "not have enough", 1, true) ~= nil))
end

function AP.OnChatTextArrived()
	if not isFeatureEnabled() then
		return
	end
	local cd = GameData and GameData.ChatData
	if type(cd) ~= "table" then
		return
	end
	local filters = SystemData and SystemData.ChatLogFilters
	local errType = filters and filters.ABILITY_ERROR
	if errType == nil or cd.type ~= errType then
		return
	end
	if not chatTextLooksLikeLowAp(cd.text) then
		return
	end
	noteApAbilityFail(narrowString(cd.text))
	AP.CheckAndUse()
end

function AP.OnHpUpdated()
	if isPlayerDead() then
		resetPressure()
		clearPending()
	end
	AP.CheckAndUse()
end

function AP.OnApUpdated()
	local _, _, apCur, apMax = getHpAp()
	if apMax <= 0 then
		m_lastAp = nil
		return
	end
	if m_lastAp ~= nil and apCur < m_lastAp then
		pushSample(m_pressure.apSpend, m_lastAp - apCur)
	end
	m_lastAp = apCur
	AP.CheckAndUse()
end

function AP.OnCombatFlag()
	if not (GameData and GameData.Player and GameData.Player.inCombat) then
		resetPressure()
	end
	local _, _, apCur = getHpAp()
	m_lastAp = apCur
	AP.CheckAndUse()
end

function AP.OnEffectsUpdated()
	m_rezDirty = true
	AP.CheckAndUse()
end

function AP.OnInventoryUpdated()
	m_catalogDirty = true
	AP.CheckAndUse()
end

function AP.OnGroupUpdated()
	m_groupHealerDirty = true
end

function AP.OnUpdate(timePassed)
	AP._updateTicks = (AP._updateTicks or 0) + 1
	if type(timePassed) ~= "number" then
		timePassed = 0
	end
	m_now = m_now + timePassed
	tickAlert(timePassed)
	if m_gcdRemaining > 0 then
		m_gcdRemaining = m_gcdRemaining - timePassed
		if m_gcdRemaining < 0 then
			m_gcdRemaining = 0
		end
	end
	if m_descOncePending then
		local req = m_descOncePending
		m_descOncePending = nil
		local ok, raw = pcall(GetAbilityDesc, req.ref, req.level)
		if ok and raw then
			AP._lastAbilityDesc = tostring(req.ref) .. "@" .. tostring(req.level) .. "=" .. narrowString(raw)
		else
			AP._lastAbilityDesc = "ERR:" .. tostring(raw)
		end
	end
	if m_debugHotProbePending then
		local ok, err = pcall(runDebugHotProbe)
		if not ok then
			m_debugHotProbePending = false
			AP._lastHotProbe = "ERR:" .. tostring(err)
			logDecision("probe_hot_err", tostring(err))
		end
	end
	if m_debugCdSelectPending then
		local ok, err = pcall(runDebugCdSelectProbe)
		if not ok then
			m_debugCdSelectPending = false
			AP._lastCdSelectProbe = "ERR:" .. tostring(err)
			logDecision("probe_cd_err", tostring(err))
		end
	end
	if not isFeatureEnabled() then
		return
	end
	tickPending()
	if not m_pending and m_gcdRemaining <= 0 and m_now >= m_nextCheck then
		m_nextCheck = m_now + CHECK_INTERVAL
		CustomUI.Perf.Begin("AP.Check")
		decide()
		CustomUI.Perf.End("AP.Check")
	end
end

----------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------
function AP.RegisterHandlers()
	if m_handlersRegistered then
		return
	end
	local e = SystemData and SystemData.Events
	if type(e) ~= "table" or type(RegisterEventHandler) ~= "function" then
		return
	end
	RegisterEventHandler(e.PLAYER_CUR_HIT_POINTS_UPDATED, "CustomUI.QoL.AutoPotion.OnHpUpdated")
	RegisterEventHandler(e.PLAYER_CUR_ACTION_POINTS_UPDATED, "CustomUI.QoL.AutoPotion.OnApUpdated")
	RegisterEventHandler(e.PLAYER_COMBAT_FLAG_UPDATED, "CustomUI.QoL.AutoPotion.OnCombatFlag")
	RegisterEventHandler(e.PLAYER_EFFECTS_UPDATED, "CustomUI.QoL.AutoPotion.OnEffectsUpdated")
	RegisterEventHandler(e.PLAYER_BEGIN_CAST, "CustomUI.QoL.AutoPotion.OnBeginCast")
	if e.PLAYER_INVENTORY_SLOT_UPDATED then
		RegisterEventHandler(e.PLAYER_INVENTORY_SLOT_UPDATED, "CustomUI.QoL.AutoPotion.OnInventoryUpdated")
	end
	if e.PLAYER_BATTLE_LEVEL_UPDATED then
		RegisterEventHandler(e.PLAYER_BATTLE_LEVEL_UPDATED, "CustomUI.QoL.AutoPotion.OnInventoryUpdated")
	end
	if e.GROUP_UPDATED then
		RegisterEventHandler(e.GROUP_UPDATED, "CustomUI.QoL.AutoPotion.OnGroupUpdated")
	end
	if e.BATTLEGROUP_UPDATED then
		RegisterEventHandler(e.BATTLEGROUP_UPDATED, "CustomUI.QoL.AutoPotion.OnGroupUpdated")
	end
	if e.WORLD_OBJ_COMBAT_EVENT then
		RegisterEventHandler(e.WORLD_OBJ_COMBAT_EVENT, "CustomUI.QoL.AutoPotion.OnCombatEvent")
	end
	if e.CHAT_TEXT_ARRIVED then
		RegisterEventHandler(e.CHAT_TEXT_ARRIVED, "CustomUI.QoL.AutoPotion.OnChatTextArrived")
	end
	m_handlersRegistered = true
end

function AP.UnregisterHandlers()
	if not m_handlersRegistered then
		return
	end
	local e = SystemData and SystemData.Events
	if type(e) == "table" and type(UnregisterEventHandler) == "function" then
		UnregisterEventHandler(e.PLAYER_CUR_HIT_POINTS_UPDATED, "CustomUI.QoL.AutoPotion.OnHpUpdated")
		UnregisterEventHandler(e.PLAYER_CUR_ACTION_POINTS_UPDATED, "CustomUI.QoL.AutoPotion.OnApUpdated")
		UnregisterEventHandler(e.PLAYER_COMBAT_FLAG_UPDATED, "CustomUI.QoL.AutoPotion.OnCombatFlag")
		UnregisterEventHandler(e.PLAYER_EFFECTS_UPDATED, "CustomUI.QoL.AutoPotion.OnEffectsUpdated")
		UnregisterEventHandler(e.PLAYER_BEGIN_CAST, "CustomUI.QoL.AutoPotion.OnBeginCast")
		if e.PLAYER_INVENTORY_SLOT_UPDATED then
			UnregisterEventHandler(e.PLAYER_INVENTORY_SLOT_UPDATED, "CustomUI.QoL.AutoPotion.OnInventoryUpdated")
		end
		if e.PLAYER_BATTLE_LEVEL_UPDATED then
			UnregisterEventHandler(e.PLAYER_BATTLE_LEVEL_UPDATED, "CustomUI.QoL.AutoPotion.OnInventoryUpdated")
		end
		if e.GROUP_UPDATED then
			UnregisterEventHandler(e.GROUP_UPDATED, "CustomUI.QoL.AutoPotion.OnGroupUpdated")
		end
		if e.BATTLEGROUP_UPDATED then
			UnregisterEventHandler(e.BATTLEGROUP_UPDATED, "CustomUI.QoL.AutoPotion.OnGroupUpdated")
		end
		if e.WORLD_OBJ_COMBAT_EVENT then
			UnregisterEventHandler(e.WORLD_OBJ_COMBAT_EVENT, "CustomUI.QoL.AutoPotion.OnCombatEvent")
		end
		if e.CHAT_TEXT_ARRIVED then
			UnregisterEventHandler(e.CHAT_TEXT_ARRIVED, "CustomUI.QoL.AutoPotion.OnChatTextArrived")
		end
	end
	m_handlersRegistered = false
end

function AP.Enable()
	AP.RegisterHandlers()
	local _, _, apCur = getHpAp()
	m_lastAp = apCur
	m_nextCheck = 0
	m_catalogDirty = true
	m_groupHealerDirty = true
	m_rezDirty = true
	maybeConflictHint()
	ensureAlertWindow()
end

function AP.Disable()
	AP.UnregisterHandlers()
	clearPending()
	resetPressure()
	m_misses = {}
	m_groupCdUntil = {}
	m_recentPotionAbilityIds = {}
	m_gcdRemaining = 0
	stopAlert()
end

function AP.Initialize()
end

function AP.Shutdown()
	AP.Disable()
end

-- Debug / rormcp helpers (avoid GetItems/GetAbilityDescription here — they can hang /script).
function AP.DebugSnapshot()
	local dmg, heal, apSpend = pressureTotals()
	local hpCur, hpMax, apCur, apMax = getHpAp()
	local sample = {}
	for i = 1, #m_catalog do
		local e = m_catalog[i]
		sample[#sample + 1] = {
			slot = e.slotNum,
			kind = e.kind,
			value = e.value,
			dur = e.duration,
			uid = e.uniqueID,
			name = narrowString(e.name),
			cd = e.cooldownLeft,
		}
	end
	local recent = {}
	for i = math.max(1, #m_decisionLog - 9), #m_decisionLog do
		recent[#recent + 1] = m_decisionLog[i] and m_decisionLog[i].line
	end
	local soft = {}
	for group, untilAt in pairs(m_groupCdUntil) do
		local left = (untilAt or 0) - nowTime()
		if left > 0 then
			soft[tostring(group)] = math.floor(left * 10 + 0.5) / 10
		end
	end
	-- Read only already classified slots; never run GetAbilityDesc in /script.
	local engineCd = engineGroupCooldownRemaining("HEAL_STANDARD", getInventoryData())
	return {
		enabled = isFeatureEnabled(),
		rvr = isRvrContext(),
		contextOk = contextAllows(),
		gcd = m_gcdRemaining,
		dmg = dmg,
		heal = heal,
		apSpend = apSpend,
		apFail = hasRecentApFail(),
		hp = hpCur,
		hpMax = hpMax,
		ap = apCur,
		apMax = apMax,
		healer = groupHasHealer(),
		nextCheck = math.max(0, m_nextCheck - m_now),
		pending = m_pending and true or false,
		softCd = soft,
		liveHealCd = math.max(softGroupRemaining("HEAL_STANDARD"), engineCd),
		engineHealCd = engineCd,
		catalog = sample,
		catalogN = #m_catalog,
		catalogDirty = m_catalogDirty and true or false,
		recentLog = recent,
	}
end

-- Wipe addon-side shared CD soft-locks (does not touch engine item CDs).
function AP.ClearSoftGroupCooldowns()
	m_groupCdUntil = {}
	m_catalogDirty = true
	logDecision("soft_cd_clear", "manual clear")
	return true
end

-- Name-only classification probe (safe for /script).
function AP.DebugNameKind(name, iLevel)
	name = tostring(name or "")
	if isIgnoredBuffPotionName(name) then
		return "IGNORE"
	end
	local kind, value, duration = classifyByNameFallback(name, iLevel or 40)
	if not kind then
		return "UNKNOWN"
	end
	return tostring(kind) .. ":" .. tostring(value) .. ":" .. tostring(duration or 0)
end

-- One-shot: call GetAbilityDesc from OnUpdate (tooltip context), not /script.
function AP.DebugQueueAbilityDesc(ref, level)
	m_descOncePending = { ref = tonumber(ref), level = tonumber(level) or 40 }
	AP._lastAbilityDesc = "pending"
	return true
end

-- Script-safe: classify the two live Recovery HoTs and run calm/fast best-fit.
function AP.DebugHotFitDemo()
	-- Matches live bag tooltips: 3600/18s vs 4392/12s.
	local specs = {
		{ name = "Lasting Elixir of Recovery", iLevel = 40 },
		{ name = "Potent Lasting Elixir of Recovery", iLevel = 50 },
	}
	local hots = {}
	local parts = {}
	for i = 1, #specs do
		local s = specs[i]
		local kind, value, duration = classifyByNameFallback(s.name, s.iLevel)
		parts[#parts + 1] = string.format("%s=>%s:%s:%s", s.name, tostring(kind), tostring(value), tostring(duration))
		if kind == KIND_HOT then
			hots[#hots + 1] = {
				name = s.name,
				kind = kind,
				value = value,
				duration = duration,
			}
		end
	end
	local trials = { 500, 1500, 3000, 3600, 4500, 8000 }
	for ti = 1, #trials do
		local def = trials[ti]
		local calm = bestFitHot(hots, def, false)
		local fast = bestFitHot(hots, def, true)
		parts[#parts + 1] = string.format(
			"def%d calm=%s fast=%s",
			def,
			calm and (calm.name .. "@" .. tostring(calm.value) .. "/" .. tostring(calm.duration)) or "nil",
			fast and (fast.name .. "@" .. tostring(fast.value) .. "/" .. tostring(fast.duration)) or "nil"
		)
	end
	local out = table.concat(parts, " || ")
	AP._lastHotProbe = out
	return out
end

-- Queue a one-shot catalog + HoT best-fit probe for the next OnUpdate
-- (GetItems / GetAbilityDescription are unsafe from /script).
function AP.DebugQueueHotProbe()
	m_debugHotProbePending = true
	m_catalogDirty = true
	return true
end

runDebugHotProbe = function()
	m_debugHotProbePending = false
	m_catalogDirty = true
	rebuildCatalog()
	local data = getInventoryData()
	local chunks = {}
	local function probeLog(event, detail)
		local line = tostring(event) .. ":" .. tostring(detail or "")
		chunks[#chunks + 1] = line
		logDecision(event, detail)
	end
	probeLog("probe_hot", "catalogN=" .. tostring(#m_catalog))
	local hots = {}
	for i = 1, #m_catalog do
		local e = m_catalog[i]
		if e and e.kind == KIND_HOT then
			hots[#hots + 1] = e
			local raw = data and data[e.slotNum]
			local iLevel = raw and (raw.iLevel or raw.level) or "?"
			local bonusRef = "?"
			if raw and raw.bonus and raw.bonus[1] then
				bonusRef = tostring(raw.bonus[1].reference)
			end
			-- Do not call GetAbilityDescription here (can hang). Name/iLevel only.
			probeLog(
				"probe_hot_item",
				string.format(
					"slot=%s uid=%s name=%s kind=%s val=%s dur=%s iLevel=%s ref=%s",
					tostring(e.slotNum),
					tostring(e.uniqueID),
					narrowString(e.name),
					tostring(e.kind),
					tostring(e.value),
					tostring(e.duration),
					tostring(iLevel),
					bonusRef
				)
			)
		end
	end
	-- Simulate calm vs pressure selection across deficit sizes.
	local trials = { 500, 1500, 3000, 3600, 5000, 8000 }
	for ti = 1, #trials do
		local def = trials[ti]
		local calm = bestFitHot(hots, def, false)
		local fast = bestFitHot(hots, def, true)
		probeLog(
			"probe_hot_fit",
			string.format(
				"deficit=%d calm=%s@%s/%ss fast=%s@%s/%ss",
				def,
				calm and narrowString(calm.name) or "nil",
				calm and tostring(calm.value) or "-",
				calm and tostring(calm.duration) or "-",
				fast and narrowString(fast.name) or "nil",
				fast and tostring(fast.value) or "-",
				fast and tostring(fast.duration) or "-"
			)
		)
	end
	AP._lastHotProbe = table.concat(chunks, " || ")
end

-- OnUpdate probe: currency vs crafted CD families + best-fit under soft locks.
function AP.DebugQueueCdSelectProbe()
	m_debugCdSelectPending = true
	m_catalogDirty = true
	return true
end

runDebugCdSelectProbe = function()
	m_debugCdSelectPending = false
	m_catalogDirty = true
	rebuildCatalog()
	local chunks = {}
	local function probeLog(event, detail)
		chunks[#chunks + 1] = tostring(event) .. ":" .. tostring(detail or "")
		logDecision(event, detail)
	end

	local nStd, nRvr, nAp, nApRvr = 0, 0, 0, 0
	local kindRows = {}
	for i = 1, #m_catalog do
		local e = m_catalog[i]
		if e then
			local g = cooldownGroup(e.kind)
			if e.kind == KIND_HEAL then
				nStd = nStd + 1
			elseif e.kind == KIND_HEAL_RVR then
				nRvr = nRvr + 1
			elseif e.kind == KIND_AP then
				nAp = nAp + 1
			elseif e.kind == KIND_AP_RVR then
				nApRvr = nApRvr + 1
			end
			if e.kind == KIND_HEAL or e.kind == KIND_HEAL_RVR or e.kind == KIND_AP or e.kind == KIND_AP_RVR then
				kindRows[#kindRows + 1] = string.format(
					"%s/%s/%s/%s",
					tostring(e.uniqueID),
					tostring(e.kind),
					tostring(g),
					tostring(e.value)
				)
			end
		end
	end
	probeLog(
		"probe_cd_counts",
		string.format(
			"healStd=%d healRvr=%d ap=%d apRvr=%d catalogN=%d",
			nStd,
			nRvr,
			nAp,
			nApRvr,
			#m_catalog
		)
	)
	probeLog("probe_cd_kinds", table.concat(kindRows, ";"))

	local function summarizeReady(label, filter)
		local ready = readyCandidates(filter)
		local parts = {}
		for i = 1, #ready do
			local e = ready[i]
			parts[#parts + 1] = string.format(
				"%s@%s(%s)",
				narrowString(e.name),
				tostring(e.value),
				tostring(e.kind)
			)
		end
		probeLog(label, (#parts > 0) and table.concat(parts, ",") or "none")
		return ready
	end

	local savedSoft = m_groupCdUntil
	m_groupCdUntil = {}

	local healFilter = { [KIND_HEAL] = true, [KIND_HEAL_RVR] = true }
	local apFilter = { [KIND_AP] = true, [KIND_AP_RVR] = true }

	summarizeReady("probe_cd_ready_heal", healFilter)
	summarizeReady("probe_cd_ready_ap", apFilter)

	local deficits = { 400, 900, 1400, 1800, 2200, 2800 }
	for i = 1, #deficits do
		local def = deficits[i]
		local pick = bestFit(readyCandidates(healFilter), def, true)
		probeLog(
			"probe_cd_fit_heal",
			string.format(
				"def=%d pick=%s@%s kind=%s",
				def,
				pick and narrowString(pick.name) or "nil",
				pick and tostring(pick.value) or "-",
				pick and tostring(pick.kind) or "-"
			)
		)
	end

	-- Crafted heal family soft-locked → currency heal should still be selectable.
	m_groupCdUntil = { HEAL_STANDARD = nowTime() + 120 }
	local afterCraftCd = readyCandidates(healFilter)
	local pickRvr = bestFit(afterCraftCd, 1600, true)
	probeLog(
		"probe_cd_block_crafted",
		string.format(
			"ready=%d pick=%s@%s kind=%s",
			#afterCraftCd,
			pickRvr and narrowString(pickRvr.name) or "nil",
			pickRvr and tostring(pickRvr.value) or "-",
			pickRvr and tostring(pickRvr.kind) or "-"
		)
	)

	-- Currency heal soft-locked → crafted heal still selectable.
	m_groupCdUntil = { HEAL_RVR = nowTime() + 120 }
	local afterRvrCd = readyCandidates(healFilter)
	local pickCraft = bestFit(afterRvrCd, 1600, true)
	probeLog(
		"probe_cd_block_rvr",
		string.format(
			"ready=%d pick=%s@%s kind=%s",
			#afterRvrCd,
			pickCraft and narrowString(pickCraft.name) or "nil",
			pickCraft and tostring(pickCraft.value) or "-",
			pickCraft and tostring(pickCraft.kind) or "-"
		)
	)

	-- Both heal families locked → none.
	m_groupCdUntil = {
		HEAL_STANDARD = nowTime() + 120,
		HEAL_RVR = nowTime() + 120,
	}
	local afterBoth = readyCandidates(healFilter)
	probeLog("probe_cd_block_both_heal", "ready=" .. tostring(#afterBoth))

	-- Same for AP families.
	m_groupCdUntil = { AP = nowTime() + 60 }
	local apAfterCraft = readyCandidates(apFilter)
	local apPick = bestFit(apAfterCraft, 150, true)
	probeLog(
		"probe_cd_block_ap_crafted",
		string.format(
			"ready=%d pick=%s@%s kind=%s",
			#apAfterCraft,
			apPick and narrowString(apPick.name) or "nil",
			apPick and tostring(apPick.value) or "-",
			apPick and tostring(apPick.kind) or "-"
		)
	)

	m_groupCdUntil = savedSoft
	local _, hpMax = getHpAp()
	local pick = pickHpAction(readyCandidates(), "critical", true, hpMax * 0.65, hpMax * 0.2)
	probeLog("probe_critical", formatCandidate(pick))
	AP._lastCdSelectProbe = table.concat(chunks, " || ")
end
