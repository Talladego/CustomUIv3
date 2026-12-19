----------------------------------------------------------------
-- CustomUI.QoL.Travel - compact flight-master list (from TravelAddon)
-- Opt-in via /cui -> QoL. Replaces EA_InteractionFlightMasterWindow while enabled.
-- Disable the standalone TravelAddon addon to avoid a double hook.
----------------------------------------------------------------
if not CustomUI then CustomUI = {} end
CustomUI.QoL = CustomUI.QoL or {}
CustomUI.QoL.Travel = CustomUI.QoL.Travel or {}

local Travel = CustomUI.QoL.Travel

-- ListBox ListData must be a top-level global name (XML table=).
CustomUIQoLTravelListData = CustomUIQoLTravelListData or {}

local c_WINDOW = "CustomUIQoLTravelWindow"
local c_SLASH = "cuitravel"

local ROW_HEIGHT = 31
local ROW_SPACING = 4
local WINDOW_WIDTH = 420
local LIST_WIDTH = 380
local HEADER_HEIGHT = 118
local BOTTOM_PAD = 18
local VISIBLE_ROWS = 16
local NAME_LEFT = 10
local NAME_WIDTH_DEST = 230
local NAME_WIDTH_SEP = 360
local CROWN_GAP = 4

local COLOR_DEFAULT = { r = 235, g = 235, b = 200 }
local COLOR_ORDER = { r = 107, g = 191, b = 255 }
local COLOR_DESTRO = { r = 255, g = 105, b = 105 }
local COLOR_SEPARATOR = { r = 200, g = 170, b = 100 }

local CAPITAL_ZONES = {
	[61] = true,  -- Karak Eight Peaks
	[62] = true,  -- Karaz-a-Karak
	[161] = true, -- Inevitable City
	[162] = true, -- Altdorf
}

local function TierLabel(tier)
	if tier == 100 then
		return L"Capitals"
	end
	if type(tier) == "number" and tier >= 1 and tier <= 4 then
		return L"Tier " .. towstring(tier)
	end
	return L"Other"
end

local function TextWidth(labelName)
	if type(LabelGetTextDimensions) ~= "function" then
		return 0
	end
	local w = LabelGetTextDimensions(labelName)
	if type(w) == "number" then
		return w
	end
	return 0
end

local function SetCrownAfterName(rowWindow, show)
	local crown = rowWindow .. "Crown"
	if type(DoesWindowExist) == "function" and not DoesWindowExist(crown) then
		return
	end
	if not show then
		WindowSetShowing(crown, false)
		return
	end
	local tw = TextWidth(rowWindow .. "Name")
	WindowClearAnchors(crown)
	WindowAddAnchor(crown, "left", rowWindow, "left", NAME_LEFT + tw + CROWN_GAP, 0)
	WindowSetShowing(crown, true)
end

local function LayoutNameLabel(rowWindow, isSeparator)
	local nameWin = rowWindow .. "Name"
	WindowClearAnchors(nameWin)
	if isSeparator then
		WindowSetDimensions(nameWin, NAME_WIDTH_SEP, 28)
		WindowAddAnchor(nameWin, "center", rowWindow, "center", 0, 0)
		if type(LabelSetTextAlign) == "function" then
			LabelSetTextAlign(nameWin, "center")
		end
	else
		WindowSetDimensions(nameWin, NAME_WIDTH_DEST, 28)
		WindowAddAnchor(nameWin, "left", rowWindow, "left", NAME_LEFT, 0)
		if type(LabelSetTextAlign) == "function" then
			LabelSetTextAlign(nameWin, "leftcenter")
		end
	end
end

local function BuildPairings()
	local pairings = {}
	local abbrev = {}
	if type(GameData) ~= "table" or type(GameData.Pairing) ~= "table" then
		return pairings, abbrev
	end
	local gd = GameData.Pairing.GREENSKIN_DWARVES
	local ec = GameData.Pairing.EMPIRE_CHAOS
	local ed = GameData.Pairing.ELVES_DARKELVES
	if gd ~= nil then
		table.insert(pairings, gd)
		abbrev[gd] = L"GvD"
	end
	if ec ~= nil then
		table.insert(pairings, ec)
		abbrev[ec] = L"EvC"
	end
	if ed ~= nil then
		table.insert(pairings, ed)
		abbrev[ed] = L"HEvDE"
	end
	local lotd = type(GameData.ExpansionMapRegion) == "table" and GameData.ExpansionMapRegion.TOMB_KINGS or nil
	if lotd ~= nil then
		table.insert(pairings, lotd)
		abbrev[lotd] = L"LotD"
	end
	return pairings, abbrev
end

local PAIRINGS, PAIRING_ABBREV = BuildPairings()

Travel.listData = CustomUIQoLTravelListData
Travel.listOrder = Travel.listOrder or {}
Travel.selectedPairing = Travel.selectedPairing
	or (type(GameData) == "table" and type(GameData.Pairing) == "table" and GameData.Pairing.GREENSKIN_DWARVES)
	or PAIRINGS[1]

local m_enabled = false
local m_initialized = false
local m_hookInstalled = false
local m_stockFlightShow = nil
local m_eventsRegistered = false
local m_slashRegistered = false
local m_uiSeeded = false
-- True only after the flight-master Show hook opens the window. Slash and row
-- clicks stay inert otherwise so a later GetFlightMasterData() cannot be stale.
local m_openedByFlightMaster = false

local function getSettings()
	return CustomUI.QoL.EnsureSettings().travel
end

local function isFeatureEnabled()
	local s = getSettings()
	return s.enabled == true
end

local function ZoneTier(zoneNum)
	if CAPITAL_ZONES[zoneNum] then
		return 100
	end
	local campaign = GetCampaignZoneData(zoneNum)
	if campaign and campaign.tierId and campaign.tierId > 0 then
		return campaign.tierId
	end
	return 50
end

-- Open RvR zones from the server SOR feed on chat channel 9 (same packets SoR
-- reads). Standalone: own TextLog listener + local twin/fort maps — no SoR addon.
local OPEN_TTL = 12
local ZONE_ID_PATTERN = '"zoneId":(%d+)'

-- Fortress zone ids (mirrored from RoR campaign layout; not a SoR API call).
local FORT_ZONES = {
	[4] = true, [10] = true,
	[104] = true, [110] = true,
	[204] = true, [210] = true,
}

-- Twin flight destinations that share one open front (SoR banner pairs).
local ZONE_TWINS = {
	[1] = {1, 7}, [2] = {2, 8}, [3] = {3, 3}, [4] = {4, 4}, [5] = {5, 5},
	[6] = {6, 11}, [7] = {1, 7}, [8] = {2, 8}, [9] = {9, 9}, [10] = {10, 10},
	[11] = {6, 11},
	[100] = {100, 106}, [101] = {107, 101}, [102] = {102, 108}, [103] = {103, 103},
	[104] = {104, 108}, [105] = {105, 105}, [106] = {100, 106}, [107] = {107, 101},
	[108] = {102, 108}, [109] = {109, 109}, [110] = {110, 110},
	[200] = {200, 206}, [201] = {207, 201}, [202] = {202, 208}, [203] = {203, 203},
	[204] = {204, 204}, [205] = {205, 205}, [206] = {200, 206}, [207] = {207, 201},
	[208] = {202, 208}, [209] = {209, 209}, [210] = {210, 210},
}

local m_openZones = {} -- zoneId -> GetGameTime() expiry
local m_openFeedInstalled = false
local m_openMembershipDirty = false
local m_chatLogEventId = nil

local function Now()
	if type(GetGameTime) == "function" then
		return tonumber(GetGameTime()) or 0
	end
	return 0
end

local function TouchOpenZone(zoneId, expiry)
	if type(zoneId) ~= "number" or zoneId <= 0 then
		return
	end
	if m_openZones[zoneId] == nil then
		m_openMembershipDirty = true
	end
	m_openZones[zoneId] = expiry
	local twins = ZONE_TWINS[zoneId]
	if type(twins) == "table" then
		for i = 1, #twins do
			local twin = twins[i]
			if type(twin) == "number" and twin > 0 then
				if m_openZones[twin] == nil then
					m_openMembershipDirty = true
				end
				m_openZones[twin] = expiry
			end
		end
	end
end

local function PruneOpenZones(now)
	now = now or Now()
	for zoneId, expiry in pairs(m_openZones) do
		if type(expiry) ~= "number" or expiry <= now then
			m_openZones[zoneId] = nil
			m_openMembershipDirty = true
		end
	end
end

local function MaybeRefreshForOpenChange()
	if not m_openMembershipDirty then
		return
	end
	m_openMembershipDirty = false
	if m_openedByFlightMaster and m_enabled then
		Travel.RefreshList()
	end
end

local function NoteOpenPacket(text)
	if type(text) ~= "string" then
		return
	end
	if string.sub(text, 1, 10) == "SOR_STATUS" then
		local zoneId = tonumber(string.match(text, ZONE_ID_PATTERN))
		if zoneId == nil or FORT_ZONES[zoneId] then
			return
		end
		TouchOpenZone(zoneId, Now() + OPEN_TTL)
		MaybeRefreshForOpenChange()
		return
	end
	if string.sub(text, 1, 5) == "SOR_F" then
		local zoneId = tonumber(string.match(text, ZONE_ID_PATTERN))
		if zoneId == nil then
			return
		end
		TouchOpenZone(zoneId, Now() + OPEN_TTL)
		MaybeRefreshForOpenChange()
	end
end

function Travel.OnOpenZoneChat(updateType, filterType)
	if not m_enabled then
		return
	end
	local filters = SystemData and SystemData.ChatLogFilters
	local channel9 = filters and filters.CHANNEL_9
	if channel9 == nil or filterType ~= channel9 then
		return
	end
	if updateType ~= SystemData.TextLogUpdate.ADDED then
		return
	end
	if type(TextLogGetNumEntries) ~= "function" or type(TextLogGetEntry) ~= "function" then
		return
	end
	local n = TextLogGetNumEntries("Chat")
	if type(n) ~= "number" or n < 1 then
		return
	end
	local _, _, text = TextLogGetEntry("Chat", n - 1)
	NoteOpenPacket(tostring(text))
end

local function InstallOpenZoneFeed()
	if m_openFeedInstalled then
		return
	end
	if type(TextLogGetUpdateEventId) ~= "function" or type(RegisterEventHandler) ~= "function" then
		return
	end
	m_chatLogEventId = TextLogGetUpdateEventId("Chat")
	if m_chatLogEventId == nil then
		return
	end
	RegisterEventHandler(m_chatLogEventId, "CustomUI.QoL.Travel.OnOpenZoneChat")
	m_openFeedInstalled = true
end

local function RemoveOpenZoneFeed()
	if not m_openFeedInstalled then
		return
	end
	if m_chatLogEventId ~= nil and type(UnregisterEventHandler) == "function" then
		UnregisterEventHandler(m_chatLogEventId, "CustomUI.QoL.Travel.OnOpenZoneChat")
	end
	m_openFeedInstalled = false
	m_chatLogEventId = nil
	for zoneId in pairs(m_openZones) do
		m_openZones[zoneId] = nil
	end
	m_openMembershipDirty = false
end

-- Contested color = zone currently open on the live SOR feed.
local function IsZoneContested(zoneNum)
	if type(zoneNum) ~= "number" then
		return false
	end
	InstallOpenZoneFeed()
	PruneOpenZones()
	local expiry = m_openZones[zoneNum]
	return type(expiry) == "number" and expiry > Now()
end


local function EnsureWindow()
	if type(DoesWindowExist) ~= "function" or type(CreateWindow) ~= "function" then
		return false
	end
	if not DoesWindowExist(c_WINDOW) then
		if type(CustomUI.TryCallQuiet) == "function" then
			CustomUI.TryCallQuiet("QoL.Travel.CreateWindow", CreateWindow, c_WINDOW, false)
		else
			CreateWindow(c_WINDOW, false)
		end
	end
	return DoesWindowExist(c_WINDOW)
end

local function SeedUiChrome()
	if m_uiSeeded or not EnsureWindow() then
		return
	end
	LabelSetText(c_WINDOW .. "TitleBarText", L"Travel")
	LabelSetText(c_WINDOW .. "Status", L"Talk to a flight master to load destinations.")
	for index, pairing in ipairs(PAIRINGS) do
		local tabName = c_WINDOW .. "Tab" .. index
		WindowSetId(tabName, pairing)
		ButtonSetText(tabName, PAIRING_ABBREV[pairing] or towstring(pairing))
	end
	m_uiSeeded = true
end

local function RegisterSlash()
	if m_slashRegistered or LibSlash == nil or type(LibSlash.RegisterSlashCmd) ~= "function" then
		return
	end
	LibSlash.RegisterSlashCmd(c_SLASH, function()
		if not m_enabled or not isFeatureEnabled() then
			if type(CustomUI.PrintMessage) == "function" then
				CustomUI.PrintMessage(L"Travel: enable under /cui -> QoL.")
			end
			return
		end
		-- Do not open or refresh from slash unless the flight master just showed us.
		if not m_openedByFlightMaster then
			return
		end
		Travel.Toggle()
	end)
	m_slashRegistered = true
end

local function UnregisterSlash()
	if not m_slashRegistered or LibSlash == nil or type(LibSlash.UnregisterSlashCmd) ~= "function" then
		m_slashRegistered = false
		return
	end
	LibSlash.UnregisterSlashCmd(c_SLASH)
	m_slashRegistered = false
end

local function RegisterEvents()
	if m_eventsRegistered or type(RegisterEventHandler) ~= "function" then
		return
	end
	local e = SystemData and SystemData.Events
	if type(e) ~= "table" then
		return
	end
	RegisterEventHandler(e.LOADING_END, "CustomUI.QoL.Travel.OnSessionEnd")
	RegisterEventHandler(e.RELOAD_INTERFACE, "CustomUI.QoL.Travel.OnSessionEnd")
	if e.INTERACT_DONE ~= nil then
		RegisterEventHandler(e.INTERACT_DONE, "CustomUI.QoL.Travel.OnSessionEnd")
	end
	m_eventsRegistered = true
end

local function UnregisterEvents()
	if not m_eventsRegistered or type(UnregisterEventHandler) ~= "function" then
		m_eventsRegistered = false
		return
	end
	local e = SystemData and SystemData.Events
	if type(e) == "table" then
		UnregisterEventHandler(e.LOADING_END, "CustomUI.QoL.Travel.OnSessionEnd")
		UnregisterEventHandler(e.RELOAD_INTERFACE, "CustomUI.QoL.Travel.OnSessionEnd")
		if e.INTERACT_DONE ~= nil then
			UnregisterEventHandler(e.INTERACT_DONE, "CustomUI.QoL.Travel.OnSessionEnd")
		end
	end
	m_eventsRegistered = false
end

--- If standalone TravelAddon already wrapped Show, restore stock first so we own the hook.
local function DisarmStandaloneTravelAddon()
	if type(TravelAddon) ~= "table" then
		return
	end
	if type(TravelAddon.RestoreDefaultFlightMap) == "function" and TravelAddon._defaultFlightShow ~= nil then
		TravelAddon.RestoreDefaultFlightMap()
		if type(CustomUI.PrintMessage) == "function" then
			CustomUI.PrintMessage(L"Travel: disable the TravelAddon addon to avoid conflicts.")
		end
	end
end

local function InstallFlightMasterHook()
	if m_hookInstalled then
		return
	end
	if EA_InteractionFlightMasterWindow == nil or type(EA_InteractionFlightMasterWindow.Show) ~= "function" then
		return
	end
	DisarmStandaloneTravelAddon()
	m_stockFlightShow = EA_InteractionFlightMasterWindow.Show
	EA_InteractionFlightMasterWindow.Show = Travel.OnFlightMasterShow
	m_hookInstalled = true
end

local function RestoreFlightMasterHook()
	if not m_hookInstalled then
		return
	end
	if EA_InteractionFlightMasterWindow ~= nil and m_stockFlightShow ~= nil then
		EA_InteractionFlightMasterWindow.Show = m_stockFlightShow
	end
	m_stockFlightShow = nil
	m_hookInstalled = false
end

function Travel.OnShown()
	if type(WindowUtils) == "table" and type(WindowUtils.OnShown) == "function" then
		WindowUtils.OnShown(Travel.OnHidden, WindowUtils.Cascade.MODE_AUTOMATIC)
	end
end

function Travel.OnHidden()
	if type(WindowUtils) == "table" and type(WindowUtils.OnHidden) == "function" then
		WindowUtils.OnHidden()
	end
end

function Travel.Show()
	if not m_enabled or not m_openedByFlightMaster then
		return
	end
	if not EnsureWindow() then
		return
	end
	SeedUiChrome()
	WindowSetShowing(c_WINDOW, true)
	Travel.RefreshList()
end

function Travel.Hide()
	if type(DoesWindowExist) == "function" and DoesWindowExist(c_WINDOW) then
		WindowSetShowing(c_WINDOW, false)
	end
end

function Travel.Toggle()
	if not m_enabled or not m_openedByFlightMaster then
		return
	end
	if not EnsureWindow() then
		return
	end
	if WindowGetShowing(c_WINDOW) then
		Travel.Hide()
	else
		Travel.Show()
	end
end

function Travel.OnFlightMasterShow(...)
	if not m_enabled then
		if m_stockFlightShow then
			return m_stockFlightShow(...)
		end
		return
	end
	m_openedByFlightMaster = true
	Travel.selectedPairing = GetZonePairing() or Travel.selectedPairing
	Travel.UpdateTabs()
	Travel.Show()
	if DoesWindowExist("EA_InteractionFlightMasterWindow") then
		WindowSetShowing("EA_InteractionFlightMasterWindow", false)
	end
end

function Travel.OnTabClick()
	local pairing = WindowGetId(SystemData.ActiveWindow.name)
	if pairing == nil or pairing == 0 then
		return
	end
	Travel.selectedPairing = pairing
	Travel.UpdateTabs()
	Travel.RefreshList()
end

function Travel.UpdateTabs()
	if not EnsureWindow() then
		return
	end
	for index, pairing in ipairs(PAIRINGS) do
		ButtonSetPressedFlag(c_WINDOW .. "Tab" .. index, pairing == Travel.selectedPairing)
	end
end

function Travel.OnSessionEnd()
	m_openedByFlightMaster = false
	Travel.Hide()
end

function Travel.FitWindowToRows(count)
	if not EnsureWindow() then
		return
	end
	local rows = count or 0
	if rows < 1 then
		rows = 1
	elseif rows > VISIBLE_ROWS then
		rows = VISIBLE_ROWS
	end
	local listHeight = (rows * ROW_HEIGHT) + (math.max(rows - 1, 0) * ROW_SPACING)
	local windowHeight = HEADER_HEIGHT + listHeight + BOTTOM_PAD

	if ListBoxSetVisibleRowCount then
		ListBoxSetVisibleRowCount(c_WINDOW .. "List", rows)
	end

	WindowSetDimensions(c_WINDOW .. "List", LIST_WIDTH, listHeight)
	WindowSetDimensions(c_WINDOW, WINDOW_WIDTH, windowHeight)
end

function Travel.RefreshList()
	if not m_enabled or not m_openedByFlightMaster then
		return
	end
	if not EnsureWindow() then
		return
	end
	SeedUiChrome()
	InstallOpenZoneFeed()
	PruneOpenZones()
	m_openMembershipDirty = false

	for index in pairs(CustomUIQoLTravelListData) do
		CustomUIQoLTravelListData[index] = nil
	end
	Travel.listOrder = {}

	local raw = GetFlightMasterData()
	if raw == nil then
		LabelSetText(c_WINDOW .. "Status", L"No flight master data.")
		Travel.FitWindowToRows(0)
		ListBoxSetDisplayOrder(c_WINDOW .. "List", {})
		return
	end

	local count = 0
	for _, flight in ipairs(raw) do
		if flight.pairing == Travel.selectedPairing then
			count = count + 1
			CustomUIQoLTravelListData[count] = {
				name = GetZoneName(flight.zoneNum) or towstring("Zone " .. flight.zoneNum),
				zoneNum = flight.zoneNum,
				flightPointID = flight.flightPointID,
				cost = flight.cost or 0,
				zoneAvailable = flight.zoneAvailable and true or false,
				pairing = flight.pairing,
				tier = ZoneTier(flight.zoneNum),
				isCapital = CAPITAL_ZONES[flight.zoneNum] and true or false,
				isContested = IsZoneContested(flight.zoneNum),
			}
			table.insert(Travel.listOrder, count)
		end
	end

	-- Capitals (tier 100) first, then highest campaign tier down to lowest.
	table.sort(Travel.listOrder, function(a, b)
		local left = CustomUIQoLTravelListData[a]
		local right = CustomUIQoLTravelListData[b]
		if left.tier ~= right.tier then
			return left.tier > right.tier
		end
		return left.zoneNum < right.zoneNum
	end)

	-- Insert Tier / Capitals header rows between destination groups.
	local destOrder = Travel.listOrder
	local withSeparators = {}
	local lastTier = nil
	local sepCount = 0
	for _, dataIndex in ipairs(destOrder) do
		local entry = CustomUIQoLTravelListData[dataIndex]
		if entry ~= nil and lastTier ~= entry.tier then
			sepCount = sepCount + 1
			local sepIndex = count + sepCount
			CustomUIQoLTravelListData[sepIndex] = {
				isSeparator = true,
				tier = entry.tier,
				name = TierLabel(entry.tier),
				zoneAvailable = false,
			}
			table.insert(withSeparators, sepIndex)
			lastTier = entry.tier
		end
		table.insert(withSeparators, dataIndex)
	end
	Travel.listOrder = withSeparators

	if count == 0 then
		LabelSetText(c_WINDOW .. "Status", L"No destinations for this pairing.")
	else
		LabelSetText(c_WINDOW .. "Status", towstring(count) .. L" destinations")
	end

	Travel.FitWindowToRows(#Travel.listOrder)
	ListBoxSetDisplayOrder(c_WINDOW .. "List", Travel.listOrder)
end

local function RowChrome(rowWindow)
	return rowWindow .. "Chrome"
end

function Travel.PopulateList()
	local listBox = _G[c_WINDOW .. "List"]
	local indices = listBox and listBox.PopulatorIndices
	if indices == nil then
		return
	end

	for rowIndex, dataIndex in ipairs(indices) do
		local rowWindow = c_WINDOW .. "ListRow" .. rowIndex
		local chrome = RowChrome(rowWindow)
		local entry = CustomUIQoLTravelListData[dataIndex]
		if entry ~= nil then
			if DoesWindowExist(chrome) then
				ButtonSetText(chrome, L"")
			end

			if entry.isSeparator then
				-- Plain header: no ListSort button chrome or hover.
				if DoesWindowExist(chrome) then
					WindowSetShowing(chrome, false)
					ButtonSetDisabledFlag(chrome, true)
				end
				LayoutNameLabel(rowWindow, true)
				LabelSetText(rowWindow .. "Name", entry.name)
				LabelSetTextColor(rowWindow .. "Name", COLOR_SEPARATOR.r, COLOR_SEPARATOR.g, COLOR_SEPARATOR.b)
				WindowSetShowing(rowWindow .. "Cost", false)
				SetCrownAfterName(rowWindow, false)
			else
				if DoesWindowExist(chrome) then
					WindowSetShowing(chrome, true)
				end
				LayoutNameLabel(rowWindow, false)
				LabelSetText(rowWindow .. "Name", entry.name)
				WindowSetShowing(rowWindow .. "Cost", true)
				MoneyFrame.FormatMoney(rowWindow .. "Cost", entry.cost, MoneyFrame.HIDE_EMPTY_WINDOWS)

				local color = COLOR_DEFAULT
				if entry.isContested then
					if GameData.Player.realm == GameData.Realm.ORDER then
						color = COLOR_ORDER
					elseif GameData.Player.realm == GameData.Realm.DESTRUCTION then
						color = COLOR_DESTRO
					end
				end
				LabelSetTextColor(rowWindow .. "Name", color.r, color.g, color.b)
				SetCrownAfterName(rowWindow, entry.isCapital == true)

				local here = (entry.zoneNum == GameData.Player.zone)
				local disabled = (not entry.zoneAvailable) or here
				if DoesWindowExist(chrome) then
					ButtonSetDisabledFlag(chrome, disabled)
				end
			end
		end
	end
end

function Travel.OnDestinationClick()
	if not m_enabled or not m_openedByFlightMaster then
		return
	end
	local active = SystemData.ActiveWindow.name
	local chrome = active
	local rowWindow = active
	-- Click lands on Chrome; ListBox row id lives on the parent Window.
	if type(WindowGetParent) == "function" and string.find(active, "Chrome", 1, true) then
		rowWindow = WindowGetParent(active)
	else
		chrome = RowChrome(active)
	end
	if DoesWindowExist(chrome) and ButtonGetDisabledFlag(chrome) then
		return
	end

	local rowIndex = WindowGetId(rowWindow)
	local dataIndex = ListBoxGetDataIndex(c_WINDOW .. "List", rowIndex)
	local entry = CustomUIQoLTravelListData[dataIndex]
	if entry == nil or entry.isSeparator or not entry.zoneAvailable then
		return
	end

	SystemData.UserInput.SelectedFlightPoint = entry.flightPointID
	BroadcastEvent(SystemData.Events.INTERACT_SELECT_FLIGHT_POINT)
	if PlayInteractSound then
		PlayInteractSound("travel_accept")
	end
end

function Travel.Initialize()
	if m_initialized then
		return
	end
	m_initialized = true
	if #PAIRINGS == 0 then
		PAIRINGS, PAIRING_ABBREV = BuildPairings()
	end
	Travel.selectedPairing = (type(GetZonePairing) == "function" and GetZonePairing()) or Travel.selectedPairing or PAIRINGS[1]
end

function Travel.Enable()
	m_enabled = true
	EnsureWindow()
	SeedUiChrome()
	Travel.UpdateTabs()
	InstallFlightMasterHook()
	InstallOpenZoneFeed()
	RegisterEvents()
	RegisterSlash()
end

function Travel.Disable()
	m_enabled = false
	m_openedByFlightMaster = false
	Travel.Hide()
	RestoreFlightMasterHook()
	RemoveOpenZoneFeed()
	UnregisterEvents()
	UnregisterSlash()
end

function Travel.Shutdown()
	Travel.Disable()
	m_initialized = false
	m_uiSeeded = false
end
