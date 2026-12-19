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
local GCD_EPSILON = 0.05
-- Fire only when fully clear. Firing at ~0.04 (old epsilon) was rejected by the server.
local GCD_FIRE_CLEAR = 0.0
-- Detect miss quickly so we can retry on the next GCD gap.
local CONFIRM_TIMEOUT = 1.5
-- Refires for GCD-steal misses only. Heal pots often mirror CD slowly; 8 caused spam storms.
local MAX_REFIRES = 3
-- Soft lock after a miss: tiny by default; none when critical so we keep squeezing in.
local ABORT_BACKOFF = 0.25
local ABORT_BACKOFF_CRITICAL = 0.0
-- Brief local GCD after SendUseItem (avoid double-fire). Real GCD comes from hotbar sync.
local FIRE_GCD_SLACK = 0.2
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
local m_queued = nil
local m_pending = nil -- after SendUseItem, waiting for item CD
local m_groupCdUntil = {} -- shared CD group -> absolute nowTime() when ready
local m_recentPotionAbilityIds = {} -- abilityId -> expire time
-- Last confirmed HP pot (for cross-family Heal↔HoT / Heal↔Heal_RVR chaining).
local m_lastHpConfirm = nil -- { kind=, group=, at= }
-- Soft shared-CD lengths (seconds) matching AutoPot / typical RoR potion families.
local GROUP_CD_DEFAULT = {
	HEAL_STANDARD = 180,
	HEAL_RVR = 180,
	SHIELD = 300,
	AP = 60,
	AP_RVR = 60,
}
local m_rezDirty = true
local m_hasRezIllness = false
local m_groupHasHealer = false
local m_groupHealerDirty = true
local m_fleeState = nil
local m_fleeTimer = 0
local m_fleeInitialAp = 0
local m_conflictHintShown = false
local m_alertTimer = 0
local m_alertFading = false
local m_alertActive = false
local m_apFailUntil = 0 -- computer-time until which a recent low-AP ability fail is sticky
local m_decisionLog = {} -- ring buffer of recent decision traces
local m_decisionLogMax = 40
local m_lastDecisionLogKey = nil
local m_lastDecisionLogAt = 0
local m_lastEvalLogAt = 0
local m_gcdReadyPrev = true
local m_lastAggressiveCheckAt = 0
-- Debug probes (must be declared before OnUpdate closes over them).
local m_descOncePending = nil -- { ref=, level= }
local m_debugHotProbePending = false
local m_debugCdSelectPending = false
local runDebugHotProbe -- forward decl; assigned near DebugQueueHotProbe
local runDebugCdSelectProbe -- forward decl

local function getSettings()
	return CustomUI.QoL.EnsureSettings().autoPotion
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
	local now = 0
	if type(GetComputerTime) == "function" then
		now = GetComputerTime() or 0
	end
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
	local apCur = tonumber(ap.current) or 0
	local apMax = tonumber(ap.maximum) or 0
	return hpCur, hpMax, apCur, apMax
end

local function isRvrContext()
	local p = GameData and GameData.Player
	if not p then
		return false
	end
	return p.rvrZoneFlagged == true
		or p.rvrPermaFlagged == true
		or p.isInScenario == true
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
	if type(GetComputerTime) == "function" then
		return GetComputerTime()
	end
	return 0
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

-- Forward decls: shared-CD helpers call these before their definitions below.
local getInventoryData
local ensureCatalog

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

local function armGroupCooldown(group, remaining, total)
	group = tostring(group or "")
	if group == "" then
		return
	end
	remaining = tonumber(remaining) or 0
	total = tonumber(total) or 0
	local dur = remaining
	if dur <= 0 then
		dur = total
	end
	if dur <= 0 then
		dur = GROUP_CD_DEFAULT[group] or 60
	end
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
local function engineGroupCooldownRemaining(group)
	group = tostring(group or "")
	if group == "" then
		return 0
	end
	local best = 0
	ensureCatalog()
	local data = getInventoryData()
	for i = 1, #m_catalog do
		local e = m_catalog[i]
		if e and cooldownGroup(e.kind) == group then
			local item = data and data[e.slotNum]
			local cd = 0
			if item and tonumber(item.uniqueID) == e.uniqueID then
				cd = getItemCooldownLeft(item)
			else
				cd = tonumber(e.cooldownLeft) or 0
			end
			if cd > best then
				best = cd
			end
		end
	end
	return best
end

local function liveGroupCooldownRemaining(group)
	local soft = softGroupRemaining(group)
	local engine = engineGroupCooldownRemaining(group)
	if soft > engine then
		return soft
	end
	return engine
end

local function isGroupReady(group)
	return liveGroupCooldownRemaining(group) <= 0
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

getInventoryData = function()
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

local function rebuildCatalog()
	CustomUI.Perf.Begin("AP.Catalog")
	m_catalog = {}
	local data = getInventoryData()
	if type(data) ~= "table" then
		m_catalogDirty = false
		CustomUI.Perf.End("AP.Catalog")
		return
	end
	for slot, itemData in pairs(data) do
		local slotNum = tonumber(slot)
		if slotNum and type(itemData) == "table" and tonumber(itemData.type) == POTION_ITEM_TYPE then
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

ensureCatalog = function()
	if m_catalogDirty then
		rebuildCatalog()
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

local function categoryEnabled(kind)
	if kind == KIND_SHIELD_CD then
		return false -- CD sibling only; never selected for use
	end
	local s = getSettings()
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

local function readyCandidates(kindFilter)
	ensureCatalog()
	local blockedGroups = {}
	-- Soft + live shared CD: if any member of a group is cooling down, block the group.
	for i = 1, #m_catalog do
		local e = m_catalog[i]
		local g = e and (e.cdGroup or cooldownGroup(e.kind))
		if g and blockedGroups[g] == nil then
			blockedGroups[g] = liveGroupCooldownRemaining(g) > 0
		end
	end
	local data = getInventoryData()
	local ready = {}
	for i = 1, #m_catalog do
		local e = m_catalog[i]
		if e and (not kindFilter or kindFilter[e.kind]) and categoryEnabled(e.kind) then
			local g = e.cdGroup or cooldownGroup(e.kind)
			if not g or not blockedGroups[g] then
				local item = data and data[e.slotNum]
				local cd = 0
				if item and tonumber(item.uniqueID) == e.uniqueID then
					cd = getItemCooldownLeft(item)
				else
					cd = tonumber(e.cooldownLeft) or 0
				end
				if cd <= 0 and item and tonumber(item.uniqueID) == e.uniqueID then
					ready[#ready + 1] = e
				end
			end
		end
	end
	return ready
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

local function gcdReady()
	return m_gcdRemaining <= GCD_EPSILON
end

local function gcdReadyToFire()
	return m_gcdRemaining <= GCD_FIRE_CLEAR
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
-- Use / queue / confirm
----------------------------------------------------------------
local function clearQueue()
	m_queued = nil
end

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

local function fireSlot(entry)
	if not entry or not entry.slotNum then
		return false
	end
	local invLoc = GameData.ItemLocs and GameData.ItemLocs.INVENTORY or 0
	if type(SendUseItem) ~= "function" then
		return false
	end
	logDecision("fire", string.format("gcd=%.2f %s", m_gcdRemaining, formatCandidate(entry)))
	SendUseItem(invLoc, entry.slotNum, 0, 0, 0)
	return true
end

local function beginPending(entry, reason, ignoreCondition)
	local hpCur, _, apCur = getHpAp()
	local _, healNow = pressureTotals()
	m_pending = {
		entry = entry,
		reason = reason,
		ignoreCondition = ignoreCondition == true,
		started = 0,
		fired = false,
		hpAtFire = hpCur,
		apAtFire = apCur,
		healAtFire = healNow,
	}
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

local function confirmPending(entry, group, cd, total, how)
	armGcd()
	local dur = tonumber(cd) or 0
	local tot = tonumber(total) or 0
	-- Only arm a long shared CD from real engine timers. Effect-only "success"
	-- (external heal/AP) must not fake a 180s lock while bags show ready.
	if dur <= 0 then
		dur = 0
		tot = 0
	end
	if dur > 0 then
		armGroupCooldown(group, dur, tot)
	end
	markPotionAbility(entry.abilityId)
	local cat = kindCategory(entry and entry.kind)
	if cat == "heal" or cat == "hot" or cat == "shield" then
		m_lastHpConfirm = {
			kind = entry.kind,
			group = group,
			at = nowTime(),
		}
	end
	logDecision(
		"confirm",
		string.format(
			"how=%s cd=%.1f total=%.1f %s",
			tostring(how or "cd"),
			dur,
			tot,
			formatCandidate(entry)
		)
	)
	announceSuccess(entry)
	m_catalogDirty = true
	clearPending()
	-- Separate CD families (crafted Heal+HoT vs currency Heal, Shield, …): after one
	-- lands, immediately re-evaluate so Heal→HoT / Heal→Shield / HoT→Heal_RVR can chain.
	AP.CheckAndUse()
end

local function queueUse(entry, reason, ignoreCondition)
	if not entry then
		return
	end
	m_queued = {
		entry = entry,
		reason = reason,
		ignoreCondition = ignoreCondition == true,
	}
	logDecision(
		"queue",
		string.format(
			"reason=%s gcdReady=%s %s",
			tostring(reason),
			tostring(gcdReady()),
			formatCandidate(entry)
		)
	)
end

local function conditionStillApplies(attempt)
	if attempt.ignoreCondition then
		return true
	end
	local hpCur, hpMax, apCur = getHpAp()
	local kind = attempt.entry and attempt.entry.kind
	local cat = kindCategory(kind)
	if cat == "heal" or cat == "hot" or cat == "shield" then
		if hpMax <= 0 then
			return false
		end
		-- Still need healing if any meaningful deficit remains.
		return (hpMax - hpCur) > (hpMax * 0.03)
	elseif cat == "ap" then
		return apCur < ((GameData.Player.actionPoints and GameData.Player.actionPoints.maximum) or 300) * 0.95
	end
	return true
end

local function resolveReadyEntry(want)
	if not want then
		return nil
	end
	local filter = { [want.kind] = true }
	local ready = readyCandidates(filter)
	local entry = nil
	for i = 1, #ready do
		if ready[i].uniqueID == want.uniqueID or ready[i].slotNum == want.slotNum then
			entry = ready[i]
			break
		end
	end
	if not entry then
		entry = bestFit(ready, want.value or 0, true) or ready[1]
	end
	return entry
end

local function tryFireQueued()
	if not m_queued or m_pending then
		return
	end
	-- Require fully clear GCD; edge fires (~0.04 left) are rejected by the server.
	if not gcdReadyToFire() then
		return
	end
	if isPlayerDead() or hasRezIllness() or not contextAllows() then
		logDecision("queue_drop", "dead/rez/context")
		clearQueue()
		return
	end
	if not conditionStillApplies(m_queued) then
		logDecision("queue_drop", "condition no longer applies")
		clearQueue()
		return
	end
	local entry = resolveReadyEntry(m_queued.entry)
	if not entry then
		logDecision("queue_drop", "no ready candidate")
		clearQueue()
		return
	end
	local reason = m_queued.reason
	local ignore = m_queued.ignoreCondition
	clearQueue()
	if fireSlot(entry) then
		beginPending(entry, reason, ignore)
		m_pending.fired = true
		m_pending.refireCount = 0
		-- Tiny slack only — full 1.5s arm on a rejected fire blocked retries vs ability spam.
		armGcd(FIRE_GCD_SLACK)
		-- Soft-lock siblings only for the confirm window (not a multi-second block).
		armGroupCooldown(cooldownGroup(entry.kind), CONFIRM_TIMEOUT + 0.5, 0)
	end
end

local function requeueAfterMiss(entry, reason, ignoreCondition)
	if not entry or isPlayerDead() or hasRezIllness() or not contextAllows() then
		return false
	end
	local fresh = resolveReadyEntry(entry)
	if not fresh then
		return false
	end
	local attempt = {
		entry = fresh,
		reason = reason or "retry",
		ignoreCondition = ignoreCondition == true,
	}
	if not conditionStillApplies(attempt) and not ignoreCondition then
		return false
	end
	queueUse(fresh, attempt.reason, attempt.ignoreCondition)
	logDecision("requeue", formatCandidate(fresh))
	return true
end

local function tickPending(elapsed)
	if not m_pending then
		return
	end
	m_pending.started = (m_pending.started or 0) + (elapsed or 0)
	if isPlayerDead() then
		logDecision("abort", "died while pending")
		clearPending()
		return
	end
	-- Once fired, keep waiting for engine CD even if HP briefly tops up.
	local entry = m_pending.entry
	local group = cooldownGroup(entry.kind)
	local data = getInventoryData()
	local item = data and data[entry.slotNum]
	local cd, total = 0, 0
	if item then
		cd, total = getItemCooldownInfo(item)
	end
	-- Shared CD may land on a sibling item before the fired slot updates.
	-- IMPORTANT: use engine CD only — soft-lock must not count as success.
	if cd <= 0 and group then
		local groupCd = engineGroupCooldownRemaining(group)
		if groupCd > 0 then
			cd = groupCd
		end
	end
	if cd <= 0 then
		-- Fired slot may have shifted; match uniqueID in live inventory.
		-- Do not dirty/rebuild the catalog every pending frame.
		local wantUid = tonumber(entry.uniqueID)
		if wantUid and type(data) == "table" then
			for _, itemData in pairs(data) do
				if type(itemData) == "table" and tonumber(itemData.uniqueID) == wantUid then
					local foundCd, foundTotal = getItemCooldownInfo(itemData)
					if foundCd > 0 then
						cd = foundCd
						if foundTotal > 0 then
							total = foundTotal
						end
						break
					end
				end
			end
		end
	end
	if cd > 0 then
		confirmPending(entry, group, cd, total, "engine_cd")
		return
	end

	local effectOk, effectHow = effectLooksSuccessful(m_pending)
	if effectOk and not m_pending.effectLogged then
		m_pending.effectLogged = true
		m_pending.effectHow = effectHow
		-- Do not confirm yet — external heals look identical. Wait for engine CD.
		logDecision("effect_hint", string.format("%s %s", tostring(effectHow), formatCandidate(entry)))
	end

	-- Extra grace after an effect hint for inventory CD to mirror.
	local waitLimit = CONFIRM_TIMEOUT
	if m_pending.effectLogged then
		waitLimit = CONFIRM_TIMEOUT + 2.0
	end

	if m_pending.started >= waitLimit then
		local refires = m_pending.refireCount or 0
		-- Never refire after an effect hint — likely already landed; wait/abort instead of spam.
		if (not m_pending.effectLogged) and refires < MAX_REFIRES then
			if not gcdReadyToFire() then
				-- Hold pending until GCD opens; do not abort.
				return
			end
			m_pending.refireCount = refires + 1
			m_pending.started = 0
			m_pending.effectLogged = false
			local hpCur, _, apCur = getHpAp()
			local _, healNow = pressureTotals()
			m_pending.hpAtFire = hpCur
			m_pending.apAtFire = apCur
			m_pending.healAtFire = healNow
			logDecision("refire", string.format("n=%d %s", m_pending.refireCount, formatCandidate(entry)))
			fireSlot(entry)
			armGcd(FIRE_GCD_SLACK)
			return
		end

		local hpCur, hpMax = getHpAp()
		local dmg, healAmt = pressureTotals()
		local critical = false
		if hpMax and hpMax > 0 then
			local deficit = hpMax - hpCur
			local net = dmg - healAmt
			critical = (net > 0 and hpCur <= net * 1.05)
				or (deficit / hpMax >= 0.55 and net > 0)
				or (deficit / hpMax >= 0.70)
		end

		if m_pending.effectLogged then
			logDecision(
				"abort",
				string.format("effect without engine CD (%s)", tostring(m_pending.effectHow))
			)
			clearPending()
			-- Likely used; short soft lock only — do not requeue into another fire storm.
			if group then
				armGroupCooldown(group, 2.0, 0)
			end
			return
		end

		logDecision("abort", "confirm timeout (no engine CD); will keep trying")
		local reason = m_pending.reason
		local ignore = m_pending.ignoreCondition or critical
		clearPending()
		-- Critical: no backoff. Otherwise tiny pause so we don't hot-loop SendUseItem.
		if group then
			local back = critical and ABORT_BACKOFF_CRITICAL or ABORT_BACKOFF
			if back > 0 then
				armGroupCooldown(group, back, 0)
			elseif m_groupCdUntil[group] then
				m_groupCdUntil[group] = nil
			end
		end
		-- Immediately re-queue so the next GCD gap is used.
		requeueAfterMiss(entry, reason, ignore)
	end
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
	if net > 0 and hpCur <= net * 1.05 then
		return true
	end
	if frac >= 0.55 and net > 0 then
		return true
	end
	if frac >= 0.70 then
		return true
	end
	return false
end

local function externalHealsCover(dmg, heal)
	if dmg <= 0 then
		return heal > 0
	end
	return heal >= dmg * 0.85
end

local function describeHpBlockers(critical, damageHeavy)
	local healCd = liveGroupCooldownRemaining("HEAL_STANDARD")
	local healRvrCd = liveGroupCooldownRemaining("HEAL_RVR")
	local shieldCd = liveGroupCooldownRemaining("SHIELD")
	local nHeal = #readyCandidates({ [KIND_HEAL] = true, [KIND_HEAL_RVR] = true })
	local nHot = #readyCandidates({ [KIND_HOT] = true })
	local nShield = #readyCandidates({ [KIND_SHIELD] = true })
	return string.format(
		"crit=%s heavy=%s ready heal=%d hot=%d shield=%d | cd heal=%.0f healRvr=%.0f shield=%.0f",
		tostring(critical),
		tostring(damageHeavy),
		nHeal,
		nHot,
		nShield,
		healCd,
		healRvrCd,
		shieldCd
	)
end

-- Baseline GCD tiers: combat HP pots beat AP. Heal vs Shield is value-based below.
local function potionPriority(kind)
	local cat = kindCategory(kind)
	if cat == "heal" or cat == "shield" then
		return 40
	elseif cat == "hot" then
		return 20
	elseif cat == "ap" then
		return 10
	end
	return 0
end

-- Shield does not raise current HP. Prefer it when absorb competes with the heal
-- and we are taking damage — unless another burst would kill us without raw HP.
local function preferShieldOverHeal(shield, healPick, hpCur, hpDeficit, dmg, critical)
	if not shield then
		return false
	end
	if not healPick then
		return true
	end
	local sVal = tonumber(shield.value) or 0
	local hVal = tonumber(healPick.value) or 0
	if sVal <= 0 then
		return false
	end
	if critical and dmg > 0 and hpCur <= (dmg * 1.1) then
		return false
	end
	if dmg <= 0 and not critical then
		return false
	end
	if sVal >= hVal then
		return true
	end
	-- Big shield relative to the hole / incoming pressure.
	if sVal >= hpDeficit * 0.85 and sVal >= hVal * 0.7 then
		return true
	end
	if dmg > 0 and sVal >= dmg * 0.9 and sVal >= hVal * 0.75 then
		return true
	end
	return false
end

local function recentHpConfirm(maxAge)
	local last = m_lastHpConfirm
	if not last or not last.at then
		return nil
	end
	if (nowTime() - last.at) > (tonumber(maxAge) or (GCD_LENGTH * 2.5)) then
		return nil
	end
	return last
end

local function pickHpAction(critical, conserveOnlyCritical, dmg, heal, hpDeficit, hpMax)
	if conserveOnlyCritical and not critical then
		return nil
	end
	if not critical and externalHealsCover(dmg, heal) then
		return nil
	end
	-- Keep in sync with conditionStillApplies (~3% stay-alive floor).
	if hpDeficit <= (hpMax * 0.03) then
		return nil
	end

	local damageHeavy = (dmg > (heal + (hpMax * 0.08))) or (dmg > (hpMax * 0.12))
	-- Instant crafted heal shares CD with HoT — only spend that family on a real hole.
	-- Currency HEAL_RVR is a separate CD and can pair with HoT (or a crafted heal).
	local deepHole = critical or (hpDeficit >= (hpMax * 0.18))
	local hpCur = hpMax - hpDeficit
	local lastHp = recentHpConfirm()
	local chainCombo = lastHp ~= nil and (critical or damageHeavy or dmg > 0)

	local function tryHeal(preferAtLeast, kinds)
		local heals = readyCandidates(kinds or { [KIND_HEAL] = true, [KIND_HEAL_RVR] = true })
		return bestFit(heals, hpDeficit, preferAtLeast == true)
	end
	local function tryHot(preferFast, allowSmallHole)
		local hots = readyCandidates({ [KIND_HOT] = true })
		local pick = bestFitHot(hots, hpDeficit, preferFast == true)
		if not pick then
			return nil
		end
		-- Avoid dumping a huge HoT into a tiny scratch — unless chaining after a
		-- cross-family heal while still under pressure.
		if not allowSmallHole
			and (pick.value or 0) > hpDeficit * 4
			and hpDeficit < (hpMax * 0.1)
		then
			return nil
		end
		return pick
	end
	local function tryShield(preferAtLeast)
		local shields = readyCandidates({ [KIND_SHIELD] = true })
		return bestFit(shields, math.max(dmg, hpDeficit * 0.5), preferAtLeast == true)
	end

	-- Cross-family follow-up right after a confirm (Heal_RVR↔HoT, Heal↔Heal_RVR, …).
	if chainCombo then
		local g = lastHp.group
		if g == "HEAL_RVR" then
			-- Currency instant landed → prefer crafted HoT next (Heal+HoT combo).
			-- Fall back to crafted instant if HoT unavailable.
			local hotPick = tryHot(true, true)
			if hotPick and (critical or damageHeavy or hpDeficit >= (hpMax * 0.05)) then
				return hotPick, "hot_chain"
			end
			local craftedHeal = tryHeal(true, { [KIND_HEAL] = true })
			if craftedHeal and (deepHole or hpDeficit >= (hpMax * 0.10)) then
				return craftedHeal, "heal_chain"
			end
		elseif g == "HEAL_STANDARD" then
			-- Crafted Heal or HoT landed → currency heal still free.
			local rvrHeal = tryHeal(true, { [KIND_HEAL_RVR] = true })
			if rvrHeal and (deepHole or hpDeficit >= (hpMax * 0.08) or critical) then
				return rvrHeal, "heal_rvr_chain"
			end
			if lastHp.kind == KIND_HEAL then
				local hotPick = tryHot(true, true)
				-- HoT shares CD with crafted heal — only available if we somehow
				-- confirmed heal without locking (shouldn't); keep for completeness.
				if hotPick then
					return hotPick, "hot_chain"
				end
			end
		elseif g == "SHIELD" then
			local healPick = tryHeal(true)
			if healPick and (deepHole or hpDeficit >= (hpMax * 0.10)) then
				return healPick, "heal_chain"
			end
			local hotPick = tryHot(true, true)
			if hotPick and (critical or damageHeavy) then
				return hotPick, "hot_chain"
			end
		end
	end

	-- Under pressure: compare Heal vs Shield by value, then HoT.
	-- Prefer currency heal when both heal families are up so crafted HoT can chain after.
	if critical or damageHeavy then
		local healPick = nil
		if deepHole or hpDeficit >= (hpMax * 0.12) then
			local rvrHeal = tryHeal(true, { [KIND_HEAL_RVR] = true })
			local craftedHeal = tryHeal(true, { [KIND_HEAL] = true })
			local hotReady = #readyCandidates({ [KIND_HOT] = true }) > 0
			if rvrHeal and hotReady then
				-- Heal_RVR + HoT is the only Heal+HoT combo (separate CDs).
				healPick = rvrHeal
			elseif rvrHeal and craftedHeal then
				local both = { rvrHeal, craftedHeal }
				healPick = bestFit(both, hpDeficit, true)
			else
				healPick = rvrHeal or craftedHeal
			end
		end
		local shieldPick = nil
		if dmg > 0 or critical then
			shieldPick = tryShield(true)
		end
		if preferShieldOverHeal(shieldPick, healPick, hpCur, hpDeficit, dmg, critical) then
			return shieldPick, "shield"
		end
		if healPick then
			return healPick, "heal"
		end
		if shieldPick then
			return shieldPick, "shield"
		end
		local hotPick = tryHot(true)
		if hotPick then
			return hotPick, "hot"
		end
		return nil
	end

	-- Calm path: Shield (if absorbing hits) → HoT → Heal.
	local pick
	if dmg > 0 then
		local shieldPick = tryShield(false)
		local healPick = nil
		if hpDeficit >= (hpMax * 0.12) then
			healPick = tryHeal(false)
		end
		if preferShieldOverHeal(shieldPick, healPick, hpCur, hpDeficit, dmg, false) then
			return shieldPick, "shield"
		end
		if shieldPick and not healPick then
			return shieldPick, "shield"
		end
	end
	pick = tryHot(false)
	if pick then
		return pick, "hot"
	end
	if hpDeficit >= (hpMax * 0.12) or damageHeavy then
		pick = tryHeal(false)
		if pick then
			return pick, "heal"
		end
	end
	if dmg > 0 then
		pick = tryShield(false)
		if pick then
			return pick, "shield"
		end
	end
	return nil
end

local function hasRecentApFail()
	local now = nowTime()
	return m_apFailUntil > now
end

local function noteApAbilityFail(msg)
	-- Sticky window so a single fail can drive an AP pot even if AP did not drop.
	m_apFailUntil = nowTime() + PRESSURE_WINDOW
	-- Synthetic spend pressure (~1/3 bar) so best-fit sees demand.
	local _, _, _, apMax = getHpAp()
	pushSample(m_pressure.apSpend, math.max(40, (apMax or 300) * 0.33))
	logDecision("ap_fail", msg or "ability error: low AP")
end

local function pickApAction(apDeficit, apSpend, apMax, force, hpCritical, hpDeficit, hpMax)
	local apFail = hasRecentApFail()
	apMax = math.max(1, tonumber(apMax) or 300)
	apDeficit = math.max(0, tonumber(apDeficit) or 0)
	local missing = apDeficit / apMax
	local remaining = 1 - missing
	if not force then
		-- Conservative: only when abilities are failing / AP is essentially empty.
		-- Flee passes force=true and bypasses this.
		if apFail then
			-- Recent "not enough AP" reject — still ignore if the bar is mostly full.
			if remaining > 0.35 then
				return nil
			end
		else
			-- No ability reject: only pot when AP is nearly gone (< ~15% left).
			if remaining > 0.15 then
				return nil
			end
		end
		-- Never spend the GCD on AP while dying unless AP is empty enough to matter.
		if hpCritical and remaining > 0.20 then
			return nil
		end
		if hpMax and hpDeficit and hpDeficit >= (hpMax * 0.22) and remaining > 0.20 then
			return nil
		end
	end
	local pots = readyCandidates({ [KIND_AP] = true, [KIND_AP_RVR] = true })
	local need = apDeficit
	if apFail and need < (apMax * 0.5) then
		need = math.max(need, apMax * 0.5)
	end
	return bestFit(pots, need, true)
end

function AP.CheckAndUse()
	if not isFeatureEnabled() then
		return
	end
	local s = getSettings()
	if s.combatOnly ~= false then
		if not (GameData and GameData.Player and GameData.Player.inCombat) then
			return
		end
	end
	if isPlayerDead() then
		return
	end
	if hasRezIllness() then
		logDecision("skip", "rez illness")
		return
	end
	if not contextAllows() then
		return
	end
	if m_pending then
		return
	end
	if m_fleeState then
		return -- Flee owns AP path while active
	end

	CustomUI.Perf.Begin("AP.Check")
	local hpCur, hpMax, apCur, apMax = getHpAp()
	if hpMax <= 0 then
		CustomUI.Perf.End("AP.Check")
		return
	end
	local dmg, heal, apSpend = pressureTotals()
	local hpDeficit = hpMax - hpCur
	local apDeficit = apMax - apCur
	local critical = isCritical(hpCur, hpMax, dmg, heal)
	local conserve = false
	if not isRvrContext() and s.pveConserveWithHealer ~= false and groupHasHealer() then
		conserve = true
	end
	local apFail = hasRecentApFail()
	local damageHeavy = (dmg > (heal + (hpMax * 0.08))) or (dmg > (hpMax * 0.12))

	-- While waiting on GCD: upgrade the queue, but do not bounce Heal↔HoT every tick.
	if m_queued then
		local qEntry = m_queued.entry
		local qCat = kindCategory(qEntry and qEntry.kind)
		local hpPick, hpWhy = pickHpAction(critical, conserve, dmg, heal, hpDeficit, hpMax)
		if hpPick then
			local newCat = kindCategory(hpPick.kind)
			local qVal = tonumber(qEntry.value) or 0
			local nVal = tonumber(hpPick.value) or 0
			local same = (hpPick.uniqueID == qEntry.uniqueID) and (hpPick.kind == qEntry.kind)
			local replace = false
			if same then
				replace = nVal > qVal + 50
			elseif qCat == "ap" then
				-- AP always yields to any HP pot.
				replace = true
			elseif qCat == newCat then
				-- Same family: only a clearly stronger pot.
				replace = nVal > qVal + 50
			elseif qCat == "hot" and newCat == "heal" then
				-- Escalate HoT → Heal only under real pressure.
				local deepHole = hpMax > 0 and hpDeficit >= (hpMax * 0.18)
				replace = critical or damageHeavy or deepHole
			elseif qCat == "heal" and newCat == "hot" then
				-- Stick with the heal commit; do not bounce back to HoT.
				replace = false
			elseif qCat == "shield" or newCat == "shield" then
				replace = critical or damageHeavy or nVal > qVal + 50
			end
			if replace then
				logDecision(
					"queue_preempt",
					string.format(
						"why=%s from=%s to=%s",
						tostring(hpWhy),
						formatCandidate(qEntry),
						formatCandidate(hpPick)
					)
				)
				m_queued.entry = hpPick
				m_queued.reason = hpWhy or m_queued.reason
				m_queued.ignoreCondition = critical == true
			end
		end
		CustomUI.Perf.End("AP.Check")
		return
	end

	local nowEval = nowTime()
	if (nowEval - (m_lastEvalLogAt or 0)) >= 0.5
		or dmg > 0 or apSpend > 0 or apFail or critical
	then
		m_lastEvalLogAt = nowEval
		logDecision(
			"eval",
			string.format(
				"hp=%d/%d def=%d dmg=%.0f heal=%.0f crit=%s conserve=%s | ap=%d/%d def=%d spend=%.0f apFail=%s gcd=%.2f",
				hpCur, hpMax, hpDeficit, dmg, heal, tostring(critical), tostring(conserve),
				apCur, apMax, apDeficit, apSpend, tostring(apFail), m_gcdRemaining
			)
		)
	end

	local pick, why = pickHpAction(critical, conserve, dmg, heal, hpDeficit, hpMax)
	if pick then
		logDecision("select_hp", string.format("why=%s %s", tostring(why), formatCandidate(pick)))
		-- Critical: ignore brief HP tops so we do not drop the queue mid-GCD wait.
		queueUse(pick, why or "hp", critical == true)
		tryFireQueued()
		CustomUI.Perf.End("AP.Check")
		return
	end

	local apPick = pickApAction(apDeficit, apSpend, apMax, false, critical, hpDeficit, hpMax)
	if apPick then
		logDecision(
			"select_ap",
			string.format(
				"missing=%.0f%% spend=%.0f %s",
				(apMax > 0) and (apDeficit * 100 / apMax) or 0,
				apSpend,
				formatCandidate(apPick)
			)
		)
		queueUse(apPick, apFail and "ap_fail" or "ap", false)
		tryFireQueued()
	elseif critical or damageHeavy or dmg > 0 or heal > 0 or apSpend > 0 or apFail
		or hpDeficit > (hpMax * 0.05) or apDeficit > (apMax * 0.15)
	then
		if critical or damageHeavy or hpDeficit > (hpMax * 0.10) then
			logDecision("idle", describeHpBlockers(critical, damageHeavy))
		else
			logDecision("idle", "no pot selected")
		end
	end
	CustomUI.Perf.End("AP.Check")
end

----------------------------------------------------------------
-- Flee
----------------------------------------------------------------
local function resetFlee()
	m_fleeState = nil
	m_fleeTimer = 0
	m_fleeInitialAp = 0
end

local function attemptFleeAp()
	local pick = pickApAction(9999, 9999, 300, true)
	if not pick then
		return false
	end
	queueUse(pick, "flee", true)
	tryFireQueued()
	return m_queued ~= nil or m_pending ~= nil
end

local function tickFlee(elapsed)
	if not m_fleeState then
		return
	end
	m_fleeTimer = m_fleeTimer - (elapsed or 0)
	if m_fleeState == "triggered" then
		if m_fleeTimer <= 0 then
			m_fleeState = "arming"
			m_fleeTimer = GCD_LENGTH
		end
	elseif m_fleeState == "arming" then
		if m_fleeTimer <= 0 then
			m_fleeState = "monitoring"
			local _, _, apCur = getHpAp()
			m_fleeInitialAp = apCur
			if not attemptFleeAp() then
				resetFlee()
			else
				m_fleeTimer = 0.5
			end
		end
	elseif m_fleeState == "monitoring" then
		if m_fleeTimer <= 0 then
			local _, _, apCur = getHpAp()
			if apCur > m_fleeInitialAp then
				resetFlee()
			else
				-- Try again once more if GCD ready and no pending
				if not m_pending and gcdReady() then
					if not attemptFleeAp() then
						resetFlee()
					else
						m_fleeTimer = 0.5
					end
				else
					resetFlee()
				end
			end
		end
	end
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
	if s.fleeOverride == false and s.useAp == false then
		return
	end
	if not contextAllows() then
		return
	end
	if not m_fleeState then
		m_fleeState = "triggered"
		m_fleeTimer = 0.5
		logDecision("flee", "cast detected; arming AP sequence")
	end
end

local function chatTextLooksLikeLowAp(text)
	text = string.lower(narrowString(text))
	if text == "" then
		return false
	end
	-- English ability-error lines when a cast is rejected for AP.
	if string.find(text, "action point", 1, true) then
		return true
	end
	if string.find(text, "not enough ap", 1, true) then
		return true
	end
	return false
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
	if errType ~= nil and cd.type ~= errType then
		return
	end
	if not chatTextLooksLikeLowAp(cd.text) then
		return
	end
	noteApAbilityFail(narrowString(cd.text))
	AP.CheckAndUse()
end

function AP.OnHpUpdated()
	AP.CheckAndUse()
end

function AP.OnApUpdated()
	local _, _, apCur = getHpAp()
	if m_lastAp ~= nil and apCur < m_lastAp then
		pushSample(m_pressure.apSpend, m_lastAp - apCur)
	end
	m_lastAp = apCur
	AP.CheckAndUse()
end

function AP.OnCombatFlag()
	if not (GameData and GameData.Player and GameData.Player.inCombat) then
		resetFlee()
		clearQueue()
	end
	AP.CheckAndUse()
end

function AP.OnEffectsUpdated()
	m_rezDirty = true
end

function AP.OnInventoryUpdated()
	m_catalogDirty = true
end

function AP.OnGroupUpdated()
	m_groupHealerDirty = true
end

function AP.OnUpdate(timePassed)
	AP._updateTicks = (AP._updateTicks or 0) + 1
	if type(timePassed) ~= "number" then
		timePassed = 0
	end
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
	-- Hotbar GCD sampling is 20 pcalls; skip it when AutoPotion cannot act.
	local s = getSettings()
	local inCombat = GameData and GameData.Player and GameData.Player.inCombat
	if inCombat or s.combatOnly == false or m_pending ~= nil or m_queued ~= nil or m_fleeState ~= nil then
		syncGcdFromHotbar()
	end
	local gcdClearNow = gcdReadyToFire()
	local gcdJustCleared = gcdClearNow and not m_gcdReadyPrev
	m_gcdReadyPrev = gcdClearNow

	tickPending(timePassed)
	tickFlee(timePassed)
	-- Fire on the first clear frame to beat the next ability keypress when possible.
	tryFireQueued()
	if gcdJustCleared and m_queued then
		tryFireQueued()
	end

	-- Keep deciding every frame while hurt / queued so we do not wait on HP events.
	if not m_pending then
		local now = nowTime()
		local hpCur, hpMax = getHpAp()
		local deficit = (hpMax or 0) > 0 and ((hpMax or 0) - (hpCur or 0)) or 0
		local urgent = m_queued ~= nil or deficit > ((hpMax or 0) * 0.08)
		if urgent and (now - (m_lastAggressiveCheckAt or 0)) >= 0.05 then
			m_lastAggressiveCheckAt = now
			if not m_queued then
				AP.CheckAndUse()
			else
				tryFireQueued()
			end
		end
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
	m_catalogDirty = true
	m_groupHealerDirty = true
	m_rezDirty = true
	maybeConflictHint()
	ensureAlertWindow()
end

function AP.Disable()
	AP.UnregisterHandlers()
	clearQueue()
	clearPending()
	resetFlee()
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
		queued = m_queued and m_queued.entry and m_queued.entry.kind or nil,
		pending = m_pending and true or false,
		softCd = soft,
		liveHealCd = liveGroupCooldownRemaining("HEAL_STANDARD"),
		engineHealCd = engineGroupCooldownRemaining("HEAL_STANDARD"),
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

	-- Combo preference: with HoT + both heal families free, pressure path should
	-- prefer HEAL_RVR so HoT can chain (crafted heal shares HoT's CD).
	m_groupCdUntil = {}
	m_lastHpConfirm = nil
	local _, _, _, hpMax = getHpAp()
	hpMax = math.max(1, hpMax or 8000)
	local pressureDef = math.floor(hpMax * 0.25)
	local firstPick, firstWhy = pickHpAction(true, false, hpMax * 0.2, 0, pressureDef, hpMax)
	probeLog(
		"probe_combo_first",
		string.format(
			"why=%s pick=%s@%s kind=%s",
			tostring(firstWhy),
			firstPick and narrowString(firstPick.name) or "nil",
			firstPick and tostring(firstPick.value) or "-",
			firstPick and tostring(firstPick.kind) or "-"
		)
	)
	if firstPick and firstPick.kind == KIND_HEAL_RVR then
		m_lastHpConfirm = { kind = firstPick.kind, group = "HEAL_RVR", at = nowTime() }
		m_groupCdUntil = { HEAL_RVR = nowTime() + 120 }
		-- Simulate remaining hole after a partial heal.
		local remain = math.max(math.floor(hpMax * 0.08), pressureDef - (tonumber(firstPick.value) or 0))
		local secondPick, secondWhy = pickHpAction(true, false, hpMax * 0.15, 0, remain, hpMax)
		probeLog(
			"probe_combo_second",
			string.format(
				"why=%s pick=%s@%s kind=%s remain=%d",
				tostring(secondWhy),
				secondPick and narrowString(secondPick.name) or "nil",
				secondPick and tostring(secondPick.value) or "-",
				secondPick and tostring(secondPick.kind) or "-",
				remain
			)
		)
	end

	m_groupCdUntil = savedSoft
	m_lastHpConfirm = nil
	AP._lastCdSelectProbe = table.concat(chunks, " || ")
end
