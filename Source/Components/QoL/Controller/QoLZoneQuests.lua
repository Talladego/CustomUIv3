----------------------------------------------------------------
-- CustomUI.QoL.ZoneQuests — auto HUD-track + map-pin quests for the current zone
-- Opt-in via /cui → QoL. Only clears tracks/pins this module set (manual ones stay).
----------------------------------------------------------------
if not CustomUI then CustomUI = {} end
CustomUI.QoL = CustomUI.QoL or {}
CustomUI.QoL.ZoneQuests = CustomUI.QoL.ZoneQuests or {}

local ZoneQuests = CustomUI.QoL.ZoneQuests

local c_MAX_HUD_TRACKED = 10
local m_handlersRegistered = false
local m_autoTracked = {} -- [questId] = true — only ids we SetTrackQuest(true)
local m_autoPinned = {}  -- [questId] = true — only ids we SetTrackQuestPin(true)
local m_syncQueued = false

local function getSettings()
	return CustomUI.QoL.EnsureSettings().zoneQuests
end

local function isFeatureEnabled()
	local s = getSettings()
	return s.enabled == true
end

local function MaxHudTracked()
	if type(EA_Window_QuestTracker) == "table"
		and tonumber(EA_Window_QuestTracker.MAX_TRACKED_QUESTS)
	then
		return tonumber(EA_Window_QuestTracker.MAX_TRACKED_QUESTS)
	end
	return c_MAX_HUD_TRACKED
end

local function GetQuestList()
	if type(DataUtils) == "table" and type(DataUtils.GetQuests) == "function" then
		local ok, quests = pcall(DataUtils.GetQuests)
		if ok and type(quests) == "table" then
			return quests
		end
	end
	if type(GetQuestData) == "function" then
		local ok, quests = pcall(GetQuestData)
		if ok and type(quests) == "table" then
			return quests
		end
	end
	return {}
end

local function GetQuestById(questId)
	if type(DataUtils) == "table" and type(DataUtils.GetQuestData) == "function" then
		local ok, data = pcall(DataUtils.GetQuestData, questId)
		if ok and type(data) == "table" then
			return data
		end
	end
	return nil
end

local function QuestMatchesZone(quest, zoneId)
	if quest == nil or zoneId == nil or type(quest.zones) ~= "table" then
		return false
	end
	for _, zoneData in ipairs(quest.zones) do
		if zoneData ~= nil and tonumber(zoneData.id) == zoneId then
			return true
		end
	end
	return false
end

local function CountHudTracked(quests)
	local count = 0
	for _, quest in ipairs(quests) do
		if quest ~= nil and quest.tracking == true then
			count = count + 1
		end
	end
	return count
end

local function ClearAutoManaged()
	for questId in pairs(m_autoTracked) do
		if type(SetTrackQuest) == "function" then
			pcall(SetTrackQuest, questId, false)
		end
		m_autoTracked[questId] = nil
	end
	for questId in pairs(m_autoPinned) do
		if type(SetTrackQuestPin) == "function" then
			pcall(SetTrackQuestPin, questId, false)
		end
		m_autoPinned[questId] = nil
	end
end

--- Sync HUD tracks + map pins to the player's current zone.
function ZoneQuests.Sync()
	m_syncQueued = false
	if not isFeatureEnabled() then
		return
	end
	if type(SetTrackQuest) ~= "function" or type(SetTrackQuestPin) ~= "function" then
		return
	end

	local zoneId = GameData and GameData.Player and tonumber(GameData.Player.zone)
	if zoneId == nil then
		return
	end

	local quests = GetQuestList()
	local desired = {}
	local desiredSet = {}
	for _, quest in ipairs(quests) do
		if quest ~= nil
			and quest.id ~= nil
			and quest.name ~= nil
			and quest.name ~= L""
			and QuestMatchesZone(quest, zoneId)
		then
			table.insert(desired, quest)
			desiredSet[quest.id] = true
		end
	end

	-- Drop auto tracks/pins that no longer belong to this zone.
	for questId in pairs(m_autoTracked) do
		if desiredSet[questId] ~= true then
			pcall(SetTrackQuest, questId, false)
			m_autoTracked[questId] = nil
		end
	end
	for questId in pairs(m_autoPinned) do
		if desiredSet[questId] ~= true then
			pcall(SetTrackQuestPin, questId, false)
			m_autoPinned[questId] = nil
		end
	end

	-- Incomplete first for the 10-slot HUD tracker.
	table.sort(desired, function(a, b)
		local aDone = a.complete == true
		local bDone = b.complete == true
		if aDone ~= bDone then
			return not aDone
		end
		return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
	end)

	quests = GetQuestList()
	local trackedCount = CountHudTracked(quests)
	local maxHud = MaxHudTracked()

	for _, quest in ipairs(desired) do
		local fresh = GetQuestById(quest.id) or quest

		-- Map pin: enable if off; only remember ids we flipped on.
		if fresh.trackingPin ~= true then
			pcall(SetTrackQuestPin, fresh.id, true)
			m_autoPinned[fresh.id] = true
		end

		-- HUD track: fill free slots only; never steal a manual track slot.
		if fresh.tracking == true then
			-- Already tracked (manual or ours) — leave alone.
		elseif trackedCount < maxHud then
			pcall(SetTrackQuest, fresh.id, true)
			m_autoTracked[fresh.id] = true
			trackedCount = trackedCount + 1
		end
	end
end

function ZoneQuests.QueueSync()
	m_syncQueued = true
end

function ZoneQuests.OnZoneChanged()
	if not isFeatureEnabled() then
		return
	end
	ZoneQuests.Sync()
end

function ZoneQuests.OnQuestListUpdated()
	if not isFeatureEnabled() then
		return
	end
	ZoneQuests.Sync()
end

function ZoneQuests.OnQuestInfoUpdated()
	if not isFeatureEnabled() then
		return
	end
	-- Accept / condition churn: coalesce onto next driver tick when available.
	ZoneQuests.QueueSync()
end

function ZoneQuests.OnLoadingEnd()
	if not isFeatureEnabled() then
		return
	end
	ZoneQuests.Sync()
end

function ZoneQuests.OnUpdate(_timePassed)
	if m_syncQueued then
		ZoneQuests.Sync()
	end
end

function ZoneQuests.RegisterHandlers()
	if m_handlersRegistered then
		return
	end
	local e = SystemData and SystemData.Events
	if type(e) ~= "table" or type(RegisterEventHandler) ~= "function" then
		return
	end
	if e.PLAYER_ZONE_CHANGED then
		RegisterEventHandler(e.PLAYER_ZONE_CHANGED, "CustomUI.QoL.ZoneQuests.OnZoneChanged")
	end
	if e.QUEST_LIST_UPDATED then
		RegisterEventHandler(e.QUEST_LIST_UPDATED, "CustomUI.QoL.ZoneQuests.OnQuestListUpdated")
	end
	if e.QUEST_INFO_UPDATED then
		RegisterEventHandler(e.QUEST_INFO_UPDATED, "CustomUI.QoL.ZoneQuests.OnQuestInfoUpdated")
	end
	if e.LOADING_END then
		RegisterEventHandler(e.LOADING_END, "CustomUI.QoL.ZoneQuests.OnLoadingEnd")
	end
	m_handlersRegistered = true
end

function ZoneQuests.UnregisterHandlers()
	if not m_handlersRegistered then
		return
	end
	local e = SystemData and SystemData.Events
	if type(e) == "table" and type(UnregisterEventHandler) == "function" then
		if e.PLAYER_ZONE_CHANGED then
			pcall(UnregisterEventHandler, e.PLAYER_ZONE_CHANGED, "CustomUI.QoL.ZoneQuests.OnZoneChanged")
		end
		if e.QUEST_LIST_UPDATED then
			pcall(UnregisterEventHandler, e.QUEST_LIST_UPDATED, "CustomUI.QoL.ZoneQuests.OnQuestListUpdated")
		end
		if e.QUEST_INFO_UPDATED then
			pcall(UnregisterEventHandler, e.QUEST_INFO_UPDATED, "CustomUI.QoL.ZoneQuests.OnQuestInfoUpdated")
		end
		if e.LOADING_END then
			pcall(UnregisterEventHandler, e.LOADING_END, "CustomUI.QoL.ZoneQuests.OnLoadingEnd")
		end
	end
	m_handlersRegistered = false
end

function ZoneQuests.Enable()
	ZoneQuests.RegisterHandlers()
	ZoneQuests.Sync()
end

function ZoneQuests.Disable()
	ZoneQuests.UnregisterHandlers()
	m_syncQueued = false
	ClearAutoManaged()
end

function ZoneQuests.Initialize()
end

function ZoneQuests.Shutdown()
	ZoneQuests.Disable()
end
