----------------------------------------------------------------
-- CustomUI.SCT.CombatChat — chat-only combat floats (gap-fill)
--
-- WORLD_OBJ event amounts are authoritative. This module only floats combat
-- TextLog lines that never pair with a world event (e.g. AoE into stealth).
-- Chat-parsed values are never used when an event exists for the hit.
--
-- Load after SCTHandlers.lua (+ SCTCombatSync.lua).
----------------------------------------------------------------
if not CustomUI.SCT then CustomUI.SCT = {} end

local Chat = {}
CustomUI.SCT.CombatChat = Chat

local m_registered = false
local m_combatLogEventId = nil
-- Pending chat lines wait on the monotonic CombatSync clock (not GetGameTime).
local m_pending = {}

local function syncNow()
	local Sync = CustomUI.SCT.CombatSync
	if Sync and type(Sync.Now) == "function" then
		return Sync.Now()
	end
	return 0
end

local function chatWaitForWorld()
	local Sync = CustomUI.SCT.CombatSync
	if Sync and type(Sync.GetChatWaitForWorld) == "function" then
		return Sync.GetChatWaitForWorld()
	end
	return 0.55
end

local function chatMaxWait()
	local Sync = CustomUI.SCT.CombatSync
	if Sync and type(Sync.GetChatMaxWait) == "function" then
		return Sync.GetChatMaxWait()
	end
	return 1.25
end

local function wToS(text)
	if type(text) == "string" then
		return text
	end
	if type(text) == "wstring" then
		if type(WStringToString) == "function" then
			local ok, s = pcall(WStringToString, text)
			if ok and type(s) == "string" then
				return s
			end
		end
		return tostring(text)
	end
	return ""
end

local function filterSet()
	local F = SystemData and SystemData.ChatLogFilters
	if type(F) ~= "table" then
		return nil
	end
	local set = {}
	local function add(id, kind)
		if id ~= nil then
			set[id] = kind
		end
	end
	-- Outgoing player damage (pet hits are normally WORLD_OBJ-driven already).
	add(F.YOUR_HITS, "out_hit")
	-- Heals (incoming on you or your outgoing heals).
	add(F.YOUR_HEALS, "heal")
	-- Incoming damage from combat chat (when worldobject events are missing).
	add(F.YOUR_DMG_FROM_PC, "in_hit")
	add(F.YOUR_DMG_FROM_NPC, "in_hit")
	return set
end

local function combatType(isCrit, isAutoAttack, preferAbility)
	local C = GameData and GameData.CombatEvent
	if not C then
		return isCrit and 2 or 0
	end
	if preferAbility or not isAutoAttack then
		if isCrit then
			return C.ABILITY_CRITICAL or C.CRITICAL or 3
		end
		return C.ABILITY_HIT or C.HIT or 1
	end
	if isCrit then
		return C.CRITICAL or 2
	end
	return C.HIT or 0
end

--- "Your <ability> [critically ]hits <target> for <n> damage"
local function parseOutgoingDamage(s)
	local ability, targetName, damageStr
	local isCrit = true

	ability, targetName, damageStr =
		string.match(s, "^Your (.+) critically hits (.+) for (%d+) damage")
	if ability == nil then
		isCrit = false
		ability, targetName, damageStr =
			string.match(s, "^Your (.+) hits (.+) for (%d+) damage")
	end
	if ability == nil then
		return nil
	end

	local damage = tonumber(damageStr)
	if damage == nil or damage <= 0 then
		return nil
	end

	local isAuto = (ability == "attack")
	return {
		incoming = false,
		amount = -damage,
		textType = combatType(isCrit, isAuto, not isAuto),
		abilityName = ability,
		targetName = targetName,
	}
end

--- Incoming: "<src> [critically ]hits you for <n> damage"
--- Also: "<src>'s <ability> [critically ]hits you for <n> damage"
local function parseIncomingDamage(s)
	local isCrit = string.find(s, "critically hits you", 1, true) ~= nil
		or string.find(s, "critically hit you", 1, true) ~= nil

	local src, ability, damageStr
	-- Named ability on you: "X's Ability critically hits you for N damage"
	src, ability, damageStr =
		string.match(s, "^(.+)'s (.+) critically hits you for (%d+) damage")
	if src == nil then
		src, ability, damageStr =
			string.match(s, "^(.+)'s (.+) hits you for (%d+) damage")
	end
	if src ~= nil then
		local damage = tonumber(damageStr)
		if damage == nil or damage <= 0 then
			return nil
		end
		return {
			incoming = true,
			amount = -damage,
			textType = combatType(isCrit, false, true),
			abilityName = ability,
			targetName = "you",
		}
	end

	-- Generic: "Something hits you for N damage"
	src, damageStr = string.match(s, "^(.+) critically hits you for (%d+) damage")
	if src == nil then
		src, damageStr = string.match(s, "^(.+) hits you for (%d+) damage")
	end
	if src == nil then
		src, damageStr = string.match(s, "^(.+) critically hit you for (%d+) damage")
	end
	if src == nil then
		src, damageStr = string.match(s, "^(.+) hit you for (%d+) damage")
	end
	if src == nil then
		return nil
	end

	local damage = tonumber(damageStr)
	if damage == nil or damage <= 0 then
		return nil
	end
	return {
		incoming = true,
		amount = -damage,
		textType = combatType(isCrit, true, false),
		abilityName = src,
		targetName = "you",
	}
end

--- Heals: "… heals you for N" / "Your X heals Y for N".
--- Use the actual heal amount only (stock SCT). Ignore "(N overhealed)" — pure
--- overheal lines are "for 0 points" and must not float the overheal number.
local function parseHeal(s)
	local isCrit = string.find(s, "critically heals", 1, true) ~= nil
	local amount = nil
	local abilityName = nil
	local incoming = false

	local src, amtStr = string.match(s, "^(.+) heals you for (%d+) points")
	if src == nil then
		src, amtStr = string.match(s, "^(.+) critically heals you for (%d+) points")
	end
	if src ~= nil then
		amount = tonumber(amtStr)
		abilityName = src
		incoming = true
	else
		local ability, _target, a2
		if isCrit then
			ability, _target, a2 =
				string.match(s, "^Your (.+) critically heals (.+) for (%d+) points")
		else
			ability, _target, a2 =
				string.match(s, "^Your (.+) heals (.+) for (%d+) points")
		end
		if ability == nil then
			-- Fallbacks without requiring "Your" (group heals naming variants).
			ability, _target, a2 =
				string.match(s, "^(.+) critically heals (.+) for (%d+) points")
			if ability == nil then
				ability, _target, a2 =
					string.match(s, "^(.+) heals (.+) for (%d+) points")
			end
			-- YOUR_HEALS filter already scopes this.
		end
		if ability == nil then
			return nil
		end
		amount = tonumber(a2)
		abilityName = ability
		incoming = false
		if _target == "you" then
			incoming = true
		end
	end

	-- Stock combat text shows real heal gained, not overheal.
	if amount == nil or amount <= 0 then
		return nil
	end

	return {
		incoming = incoming,
		amount = amount,
		textType = combatType(isCrit, false, true),
		abilityName = abilityName,
	}
end

--- Try all player-relevant parsers; `kind` from filter biases order only.
local function parseCombatLine(text, kind)
	local s = wToS(text)
	if s == "" then
		return nil
	end

	local order
	if kind == "heal" then
		order = { "heal", "out_hit", "in_hit" }
	elseif kind == "in_hit" then
		order = { "in_hit", "heal", "out_hit" }
	else
		order = { "out_hit", "heal", "in_hit" }
	end

	for i = 1, #order do
		local k = order[i]
		local parsed
		if k == "heal" then
			parsed = parseHeal(s)
		elseif k == "in_hit" then
			parsed = parseIncomingDamage(s)
		else
			parsed = parseOutgoingDamage(s)
		end
		if parsed ~= nil then
			return parsed
		end
	end
	return nil
end

local function playerWorldObjNum()
	local wid = GameData and GameData.Player and tonumber(GameData.Player.worldObjNum)
	if wid and wid ~= 0 then
		return wid
	end
	return nil
end

local function resolveAbilityId(abilityName)
	if type(CustomUI.SCT.TryResolveAbilityIdByName) == "function" and abilityName then
		return tonumber(CustomUI.SCT.TryResolveAbilityIdByName(abilityName)) or 0
	end
	return 0
end

--- Returns "shown", "paired", "wait", or "skip".
local function tryDispatchChatOnly(parsed, waitElapsed)
	local Sync = CustomUI.SCT.CombatSync
	if Sync == nil or type(Sync.ShouldShowChatOnly) ~= "function" then
		return "skip"
	end
	local abilityId = resolveAbilityId(parsed.abilityName)
	local show, why = Sync.ShouldShowChatOnly(
		parsed.incoming, parsed.amount, abilityId, parsed.abilityName, waitElapsed)
	if why == "wait" then
		return "wait"
	end
	if not show then
		return "paired"
	end
	if type(CustomUI.SCT.DispatchCombatFloat) ~= "function" then
		return "skip"
	end

	local playerWid = playerWorldObjNum()
	if not playerWid then
		return "skip"
	end

	-- skipRecentRecord: CombatSync already marked this chat line shown.
	if parsed.incoming then
		CustomUI.SCT.DispatchCombatFloat(playerWid, parsed.amount, parsed.textType, abilityId, {
			abilityName = parsed.abilityName,
			skipRecentRecord = true,
		})
	else
		local key = "chatOut_" .. tostring(playerWid)
		CustomUI.SCT.DispatchCombatFloat(playerWid, parsed.amount, parsed.textType, abilityId, {
			forceOutgoing = true,
			storageKey = key,
			attachWorldObjNum = playerWid,
			anchorName = CustomUI.SCT.SctAnchorName(key),
			abilityName = parsed.abilityName,
			skipRecentRecord = true,
		})
	end
	return "shown"
end

function Chat.OnCombatLogUpdated(updateType, filterType)
	if not CustomUI.SCT._handlersInstalled or CustomUI.SCT.loading then
		return
	end
	if type(CustomUI.SCT.GetChatGapFill) == "function" and not CustomUI.SCT.GetChatGapFill() then
		return
	end
	if updateType ~= SystemData.TextLogUpdate.ADDED then
		return
	end

	local kinds = filterSet()
	if kinds == nil then
		return
	end
	local kind = kinds[filterType]
	if kind == nil then
		return
	end

	if type(TextLogGetEnabled) == "function" and TextLogGetEnabled("Combat") == false then
		return
	end

	local n = TextLogGetNumEntries("Combat")
	if type(n) ~= "number" or n < 1 then
		return
	end

	local _ts, _ft, text = TextLogGetEntry("Combat", n - 1)
	local parsed = parseCombatLine(text, kind)
	if parsed == nil then
		return
	end

	local Sync = CustomUI.SCT.CombatSync
	if Sync and type(Sync.NoteChatObserved) == "function" then
		Sync.NoteChatObserved(parsed.incoming, parsed.amount, 0, parsed.abilityName)
	end

	local observedAt = syncNow()
	m_pending[#m_pending + 1] = {
		parsed = parsed,
		observedAt = observedAt,
		-- First check after min wait-for-world; may re-queue until max wait.
		due = observedAt + chatWaitForWorld(),
	}
end

function Chat.FlushPending()
	if #m_pending == 0 then
		return
	end
	local now = syncNow()
	local maxWait = chatMaxWait()
	local remain = {}
	for i = 1, #m_pending do
		local item = m_pending[i]
		if item == nil then
			-- drop
		elseif now < (item.due or 0) then
			remain[#remain + 1] = item
		else
			local waitElapsed = now - (item.observedAt or now)
			local result = tryDispatchChatOnly(item.parsed, waitElapsed)
			if result == "wait" and waitElapsed < maxWait then
				-- Late WORLD_OBJ still plausible — check again next frames.
				item.due = now + 0.1
				remain[#remain + 1] = item
			end
			-- shown / paired / skip / wait-expired → done
		end
	end
	m_pending = remain
end

function Chat.ClearPending()
	m_pending = {}
end

function Chat.Install()
	if m_registered then
		return
	end
	if type(TextLogGetUpdateEventId) ~= "function" or type(RegisterEventHandler) ~= "function" then
		return
	end
	local id = TextLogGetUpdateEventId("Combat")
	if id == nil then
		return
	end
	m_combatLogEventId = id
	RegisterEventHandler(id, "CustomUI.SCT.CombatChat.OnCombatLogUpdated")
	m_registered = true
end

function Chat.Uninstall()
	if not m_registered then
		return
	end
	if m_combatLogEventId ~= nil and type(UnregisterEventHandler) == "function" then
		UnregisterEventHandler(m_combatLogEventId, "CustomUI.SCT.CombatChat.OnCombatLogUpdated")
	end
	m_combatLogEventId = nil
	m_registered = false
	m_pending = {}
end
