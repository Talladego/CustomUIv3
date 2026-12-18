----------------------------------------------------------------
-- CustomUI.SCT.CombatSync — correlate WORLD_OBJ combat with Combat chat
--
-- Authority: WORLD_OBJ combat event amounts are always trusted and always
-- floated. Combat chat is a gap-fill only when no corresponding world event
-- pairs (e.g. AoE into stealth). Chat-parsed numbers never replace event data.
--
-- Timing: monotonic clock from SCT OnUpdate (not GetGameTime). Pair within a
-- multi-second window by amount+direction, preferring smallest |tChat-tWorld|.
----------------------------------------------------------------
if not CustomUI.SCT then CustomUI.SCT = {} end

local Sync = {}
CustomUI.SCT.CombatSync = Sync

local c_RING_SIZE = 64
-- How long an unmatched event/chat stays eligible to pair (UnrealFX uses 3.0s).
local c_PAIR_WINDOW = 3.0
-- Max |Δt| between a chat stamp and a world stamp to still pair.
local c_MAX_SKEW = 2.5

local m_clock = 0
local m_world = {}
local m_chat = {}

function Sync.Now()
	return m_clock
end

--- Advance monotonic sync clock from SCT OnUpdate. dt is frame elapsed seconds.
function Sync.Advance(dt)
	dt = tonumber(dt) or 0
	if dt < 0 then
		dt = 0
	elseif dt > 1 then
		-- Clamp spikes so a hitch does not expire the whole ring at once.
		dt = 1
	end
	m_clock = m_clock + dt
end

local function normName(name)
	if type(name) ~= "string" then
		if type(name) == "wstring" and type(WStringToString) == "function" then
			local ok, s = pcall(WStringToString, name)
			name = ok and s or nil
		else
			return nil
		end
	end
	if name == nil or name == "" then
		return nil
	end
	return string.lower(name)
end

local function push(ring, entry)
	ring[#ring + 1] = entry
	while #ring > c_RING_SIZE do
		table.remove(ring, 1)
	end
end

local function ageOf(entry, now)
	if entry == nil then
		return math.huge
	end
	return now - (tonumber(entry.t) or 0)
end

local function inWindow(entry, now)
	if entry == nil then
		return false
	end
	local age = ageOf(entry, now)
	return age >= 0 and age <= c_PAIR_WINDOW
end

local function amountDirectionMatch(a, b)
	return a ~= nil and b ~= nil
		and a.amount == b.amount
		and a.incoming == b.incoming
end

--- Ability disagreement only blocks a pair when both sides have identifying info.
local function abilityCompatible(a, b)
	local aId, bId = tonumber(a.abilityId) or 0, tonumber(b.abilityId) or 0
	if aId ~= 0 and bId ~= 0 and aId ~= bId then
		return false
	end
	local aName, bName = a.abilityName, b.abilityName
	if aName ~= nil and bName ~= nil and aName ~= bName then
		if aId == 0 and bId == 0 then
			return false
		end
	end
	return true
end

local function timeSkew(a, b)
	return math.abs((tonumber(a.t) or 0) - (tonumber(b.t) or 0))
end

--- Best unpaired/compatible match by smallest time skew, then newest.
local function findBestMatch(ring, probe, now, requireUnpaired)
	local best, bestIdx = nil, nil
	local bestSkew = nil
	for i = #ring, 1, -1 do
		local e = ring[i]
		if e and inWindow(e, now) and amountDirectionMatch(e, probe) and abilityCompatible(e, probe) then
			if not requireUnpaired or e.paired ~= true then
				local skew = timeSkew(e, probe)
				if skew <= c_MAX_SKEW then
					if best == nil or skew < bestSkew or (skew == bestSkew and i > bestIdx) then
						best, bestIdx, bestSkew = e, i, skew
					end
				end
			end
		end
	end
	return best, bestIdx, bestSkew
end

local function pruneRing(ring, now)
	local keep = {}
	for i = 1, #ring do
		local e = ring[i]
		if e and inWindow(e, now) then
			keep[#keep + 1] = e
		end
	end
	return keep
end

function Sync.Clear()
	m_world = {}
	m_chat = {}
	m_clock = 0
end

local function makeEntry(incoming, amount, abilityId, abilityName, source, shown)
	return {
		t = m_clock,
		incoming = incoming == true,
		amount = tonumber(amount),
		abilityId = tonumber(abilityId) or 0,
		abilityName = normName(abilityName),
		shown = shown == true,
		source = source,
		paired = false,
	}
end

--- Record a WORLD_OBJ float that will be shown. Always returns true: event
--- amounts are authoritative and must float even if chat already gap-filled.
--- Matching chat lines are marked paired so they will not also float.
function Sync.NoteWorldEvent(incoming, amount, abilityId, abilityName)
	local amt = tonumber(amount)
	if amt == nil then
		return true
	end
	local now = m_clock
	m_world = pruneRing(m_world, now)
	m_chat = pruneRing(m_chat, now)

	local entry = makeEntry(incoming, amt, abilityId, abilityName, "world", true)

	local chatMatch = findBestMatch(m_chat, entry, now, false)
	if chatMatch then
		chatMatch.paired = true
		entry.paired = true
		-- Event wins: suppress any pending/shown chat twin for this hit.
		chatMatch.shown = false
	end

	push(m_world, entry)
	return true
end

--- Record an observed combat-chat line (before defer). Pair immediately if a
--- world event already exists so Flush knows to skip.
function Sync.NoteChatObserved(incoming, amount, abilityId, abilityName)
	local amt = tonumber(amount)
	if amt == nil then
		return
	end
	local now = m_clock
	m_world = pruneRing(m_world, now)
	m_chat = pruneRing(m_chat, now)

	local entry = makeEntry(incoming, amt, abilityId, abilityName, "chat", false)

	local worldMatch = findBestMatch(m_world, entry, now, true)
	if worldMatch then
		worldMatch.paired = true
		entry.paired = true
	end
	push(m_chat, entry)
end

--- After defer: true only when no WORLD_OBJ event paired (chat-only gap-fill).
--- Chat-parsed amounts are used solely in that case. Returns false, "wait" while
--- a late world event is still plausible.
function Sync.ShouldShowChatOnly(incoming, amount, abilityId, abilityName, waitElapsed)
	local amt = tonumber(amount)
	if amt == nil then
		return false
	end
	local now = m_clock
	m_world = pruneRing(m_world, now)
	m_chat = pruneRing(m_chat, now)

	local probe = {
		t = now,
		incoming = incoming == true,
		amount = amt,
		abilityId = tonumber(abilityId) or 0,
		abilityName = normName(abilityName),
	}

	local worldMatch = findBestMatch(m_world, probe, now, false)
	if worldMatch then
		worldMatch.paired = true
		local chatMatch = findBestMatch(m_chat, probe, now, false)
		if chatMatch then
			chatMatch.paired = true
			chatMatch.shown = false
		end
		return false
	end

	-- World often arrives after TextLog. Hold chat-only until waitElapsed is enough,
	-- so we do not orphan a hit that still has an in-flight WORLD_OBJ event.
	waitElapsed = tonumber(waitElapsed) or 0
	local minWait = Sync.GetChatWaitForWorld and Sync.GetChatWaitForWorld() or 0.55
	if waitElapsed < minWait then
		return false, "wait"
	end

	local chatMatch = findBestMatch(m_chat, probe, now, false)
	if chatMatch and chatMatch.shown == true then
		return false
	end

	if chatMatch then
		chatMatch.shown = true
		chatMatch.source = "chat"
		chatMatch.paired = false
	else
		local e = makeEntry(incoming, amt, abilityId, abilityName, "chat", true)
		push(m_chat, e)
	end
	return true
end

function Sync.GetChatWaitForWorld()
	return 0.55
end

function Sync.GetChatMaxWait()
	return 1.25
end

function Sync.GetPairWindow()
	return c_PAIR_WINDOW
end

-- Back-compat aliases.
function CustomUI.SCT.ClearRecentCombatRing()
	Sync.Clear()
end

function CustomUI.SCT.RecordRecentCombat(incoming, amount, abilityId, abilityName)
	Sync.NoteWorldEvent(incoming, amount, abilityId, abilityName)
end

function CustomUI.SCT.WasRecentlyShown(incoming, amount, abilityId, abilityName)
	local amt = tonumber(amount)
	if amt == nil then
		return false
	end
	local probe = {
		t = m_clock,
		incoming = incoming == true,
		amount = amt,
		abilityId = tonumber(abilityId) or 0,
		abilityName = normName(abilityName),
	}
	return findBestMatch(m_world, probe, m_clock, false) ~= nil
end
